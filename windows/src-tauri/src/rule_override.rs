use crate::config_reader::default_hud_data_dir;
use crate::contracts::{OverrideMatchType, RouteLane, RuleOverride};
use crate::loopback_server::{LoopbackRuleServer, DEFAULT_LOOPBACK_PORT};
use crate::mihomo_client::{MihomoClientError, MihomoRuleApi};
use boa_engine::{Context, Source};
use chrono::{Local, SecondsFormat, Utc};
use regex::{Regex, RegexBuilder};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::fmt;
use std::fs;
use std::net::IpAddr;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Instant;

pub const BEGIN_MARKER: &str = "// BEGIN CLASH_VERGE_HUD";
pub const END_MARKER: &str = "// END CLASH_VERGE_HUD";
pub const MAX_UNDO_DEPTH: usize = 30;

static TMP_FILE_COUNTER: AtomicU64 = AtomicU64::new(0);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RerouteScope {
    /// Route by exact domain or IP CIDR.
    Domain,
    /// Route by application: prefers `PROCESS-NAME,foo.exe` on Windows (and `.app` regex on macOS).
    App,
    /// Route by strict Go RE2 escaped full executable path (`PROCESS-PATH-REGEX,^...$`) when
    /// disambiguating binaries with identical names across directories.
    AppPath,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RuleMountStatus {
    NotMounted,
    MountedPendingReload,
    Ready,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RerouteCommitSummary {
    pub description: String,
    pub elapsed_ms: u64,
    pub closed_connections: usize,
}

#[derive(Debug, Clone)]
pub struct UndoSnapshot {
    pub previous_rules: Vec<RuleOverride>,
    pub affected_lanes: HashSet<RouteLane>,
    pub target_overrides: Vec<RuleOverride>,
    pub description: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RerouteError {
    DedicatedListenerUnsupported(String),
    TunBypassUnsupported(String),
    MissingTargetIdentity(String),
    ScriptPathNotFound,
    ProvidersNotReady,
    LoopbackNotListening(String),
    PersistFailed(String),
    ReloadFailed(String),
    VerifyCountMismatch {
        provider: String,
        expected: usize,
        actual: Option<usize>,
    },
    ScriptPatchFailed(String),
    ScriptValidationFailed(String),
    NothingToUndo,
}

impl fmt::Display for RerouteError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::DedicatedListenerUnsupported(name) => write!(
                f,
                "This connection uses local listener ({name}) and bypasses routing rules."
            ),
            Self::TunBypassUnsupported(host) => write!(
                f,
                "{host} is in TUN route-exclude-address (always DIRECT)."
            ),
            Self::MissingTargetIdentity(reason) => write!(f, "{reason}"),
            Self::ScriptPathNotFound => write!(
                f,
                "No Clash Verge enhance script found (profile script or global Script.js)."
            ),
            Self::ProvidersNotReady => write!(
                f,
                "Hot-reroute providers not loaded yet. Click Enable and reload profile in Clash Verge once."
            ),
            Self::LoopbackNotListening(reason) => {
                write!(f, "Local rule server 127.0.0.1:17899 unavailable: {reason}")
            }
            Self::PersistFailed(detail) => write!(f, "Failed saving rules (aborted): {detail}"),
            Self::ReloadFailed(detail) => {
                write!(f, "Clash hot-reload failed (rolled back): {detail}")
            }
            Self::VerifyCountMismatch {
                provider,
                expected,
                actual,
            } => {
                let got = actual
                    .map(|n| n.to_string())
                    .unwrap_or_else(|| "missing".to_string());
                write!(
                    f,
                    "Verification mismatch ({provider}: expected {expected}, got {got}); rolled back."
                )
            }
            Self::ScriptPatchFailed(detail) => {
                write!(f, "Failed patching enhance script (unchanged): {detail}")
            }
            Self::ScriptValidationFailed(detail) => {
                write!(f, "Script validation failed (write blocked): {detail}")
            }
            Self::NothingToUndo => write!(f, "Nothing to undo."),
        }
    }
}

impl std::error::Error for RerouteError {}

struct ManagerState {
    overrides: Vec<RuleOverride>,
    undo_stack: Vec<UndoSnapshot>,
    active_provider_names: HashMap<RouteLane, String>,
}

impl ManagerState {
    fn new() -> Self {
        let mut active_provider_names = HashMap::new();
        for lane in RouteLane::ALL {
            active_provider_names.insert(lane, lane.provider_name().to_string());
        }
        Self {
            overrides: Vec::new(),
            undo_stack: Vec::new(),
            active_provider_names,
        }
    }
}

pub struct RuleOverrideManager {
    pub app_data_dir: PathBuf,
    pub rules_file_path: PathBuf,
    pub backups_dir_path: PathBuf,
    pub loopback_server: LoopbackRuleServer,
    mihomo_api: Arc<dyn MihomoRuleApi>,
    state: Mutex<ManagerState>,
}

impl RuleOverrideManager {
    pub fn new(
        app_data_dir: PathBuf,
        loopback_server: LoopbackRuleServer,
        mihomo_api: Arc<dyn MihomoRuleApi>,
    ) -> Self {
        let rules_file_path = app_data_dir.join("rules.json");
        let backups_dir_path = app_data_dir.join("backups");
        let manager = Self {
            app_data_dir,
            rules_file_path,
            backups_dir_path,
            loopback_server,
            mihomo_api,
            state: Mutex::new(ManagerState::new()),
        };
        manager.load_from_disk();
        let initial = manager.overrides();
        manager.sync_payloads_to_loopback(&initial);
        manager
    }

    pub fn with_default_dir(
        loopback_server: LoopbackRuleServer,
        mihomo_api: Arc<dyn MihomoRuleApi>,
    ) -> Self {
        Self::new(default_hud_data_dir(), loopback_server, mihomo_api)
    }

    pub fn overrides(&self) -> Vec<RuleOverride> {
        self.state
            .lock()
            .map(|s| s.overrides.clone())
            .unwrap_or_default()
    }

    pub fn can_undo(&self) -> bool {
        self.state
            .lock()
            .map(|s| !s.undo_stack.is_empty())
            .unwrap_or(false)
    }

    pub fn latest_undo_description(&self) -> Option<String> {
        self.state
            .lock()
            .ok()
            .and_then(|s| s.undo_stack.last().map(|u| u.description.clone()))
    }

    pub fn active_provider_name(&self, lane: RouteLane) -> String {
        self.state
            .lock()
            .ok()
            .and_then(|s| s.active_provider_names.get(&lane).cloned())
            .unwrap_or_else(|| lane.provider_name().to_string())
    }

    // MARK: - Pure Rule Builders & Helpers

    pub fn render_yaml(overrides: &[RuleOverride], lane: RouteLane) -> String {
        let lines: Vec<String> = overrides
            .iter()
            .filter(|o| o.lane == lane)
            .map(RuleOverride::mihomo_rule_line)
            .collect();
        if lines.is_empty() {
            return "payload: []\n".to_string();
        }
        let mut out = String::from("payload:\n");
        for line in lines {
            let escaped = line.replace('\'', "''");
            out.push_str(&format!("  - '{escaped}'\n"));
        }
        out
    }

    /// Escapes Go RE2 regex metacharacters without escaping `/` (Go RE2 rejects `\/`).
    pub fn escape_go_re2(literal: &str) -> String {
        let mut out = String::with_capacity(literal.len() + 8);
        for ch in literal.chars() {
            if matches!(
                ch,
                '\\' | '.' | '+' | '*' | '?' | '(' | ')' | '|' | '[' | ']' | '{' | '}' | '^' | '$'
            ) {
                out.push('\\');
            }
            out.push(ch);
        }
        out
    }

    pub fn now_iso_timestamp() -> String {
        Utc::now().to_rfc3339_opts(SecondsFormat::Secs, true)
    }

    pub fn build_rule_override(
        scope: RerouteScope,
        host: &str,
        raw_process: &str,
        process_path: &str,
        app_display_name: &str,
        target_lane: RouteLane,
        now_iso: Option<&str>,
    ) -> Result<RuleOverride, RerouteError> {
        let timestamp = now_iso
            .map(str::to_string)
            .unwrap_or_else(Self::now_iso_timestamp);

        match scope {
            RerouteScope::Domain => {
                let clean_host = host.trim().to_ascii_lowercase();
                if clean_host.is_empty()
                    || clean_host == "未知目标"
                    || clean_host == "unknown"
                    || clean_host == "unknown host"
                {
                    return Err(RerouteError::MissingTargetIdentity(
                        "No domain or IP available for this connection.".to_string(),
                    ));
                }
                if is_ip_or_cidr(&clean_host) {
                    let normalized = if clean_host.contains('/') {
                        clean_host.clone()
                    } else if clean_host.contains(':') {
                        format!("{clean_host}/128")
                    } else {
                        format!("{clean_host}/32")
                    };
                    let id = RuleOverride::canonical_id(OverrideMatchType::IpCidr, &normalized);
                    Ok(RuleOverride {
                        id,
                        match_type: OverrideMatchType::IpCidr,
                        value: normalized,
                        display_label: clean_host,
                        lane: target_lane,
                        created_at: timestamp.clone(),
                        updated_at: timestamp,
                    })
                } else {
                    let id = RuleOverride::canonical_id(OverrideMatchType::Domain, &clean_host);
                    Ok(RuleOverride {
                        id,
                        match_type: OverrideMatchType::Domain,
                        value: clean_host.clone(),
                        display_label: clean_host,
                        lane: target_lane,
                        created_at: timestamp.clone(),
                        updated_at: timestamp,
                    })
                }
            }

            RerouteScope::App => {
                let clean_label = app_display_name
                    .split(" · ")
                    .next()
                    .unwrap_or(app_display_name)
                    .trim();

                // Preserve macOS `.app` bundle support for shared cross-platform tests & configs.
                if let Some(bundle_path) = extract_app_bundle_path(process_path) {
                    let escaped = Self::escape_go_re2(&bundle_path);
                    let regex_value = format!("^{escaped}/");
                    let id = RuleOverride::canonical_id(
                        OverrideMatchType::ProcessPathRegex,
                        &regex_value.to_ascii_lowercase(),
                    );
                    let display = if clean_label.is_empty() {
                        Path::new(&bundle_path)
                            .file_stem()
                            .and_then(|s| s.to_str())
                            .unwrap_or(&bundle_path)
                            .to_string()
                    } else {
                        clean_label.to_string()
                    };
                    return Ok(RuleOverride {
                        id,
                        match_type: OverrideMatchType::ProcessPathRegex,
                        value: regex_value,
                        display_label: display,
                        lane: target_lane,
                        created_at: timestamp.clone(),
                        updated_at: timestamp,
                    });
                }

                // On Windows, prefer `PROCESS-NAME,xxx.exe` to avoid fragile backslash regexes
                // unless the caller explicitly requests `RerouteScope::AppPath`.
                let proc_name = raw_process.trim();
                if !proc_name.is_empty() {
                    let id = RuleOverride::canonical_id(
                        OverrideMatchType::ProcessName,
                        &proc_name.to_ascii_lowercase(),
                    );
                    let display = if clean_label.is_empty() {
                        proc_name.to_string()
                    } else {
                        clean_label.to_string()
                    };
                    return Ok(RuleOverride {
                        id,
                        match_type: OverrideMatchType::ProcessName,
                        value: proc_name.to_string(),
                        display_label: display,
                        lane: target_lane,
                        created_at: timestamp.clone(),
                        updated_at: timestamp,
                    });
                }

                // Fallback when process name is missing but full `.exe` path is reported.
                let trimmed_path = process_path.trim();
                if !trimmed_path.is_empty() {
                    return Self::build_windows_path_regex_override(
                        trimmed_path,
                        clean_label,
                        target_lane,
                        Some(&timestamp),
                    );
                }

                Err(RerouteError::MissingTargetIdentity(
                    "No process metadata available; use Host Only instead.".to_string(),
                ))
            }

            RerouteScope::AppPath => {
                let clean_label = app_display_name
                    .split(" · ")
                    .next()
                    .unwrap_or(app_display_name)
                    .trim();
                Self::build_windows_path_regex_override(
                    process_path,
                    clean_label,
                    target_lane,
                    Some(&timestamp),
                )
            }
        }
    }

    /// Builds a Go RE2 strictly-escaped `PROCESS-PATH-REGEX` rule for an executable path
    /// (e.g. `^C:\\Users\\alice\\AppData\\Local\\Programs\\ExampleApp\\ExampleApp\.exe$`).
    pub fn build_windows_path_regex_override(
        process_path: &str,
        app_display_name: &str,
        target_lane: RouteLane,
        now_iso: Option<&str>,
    ) -> Result<RuleOverride, RerouteError> {
        let trimmed = process_path.trim();
        if trimmed.is_empty() {
            return Err(RerouteError::MissingTargetIdentity(
                "No executable path available for PROCESS-PATH-REGEX.".to_string(),
            ));
        }
        let timestamp = now_iso
            .map(str::to_string)
            .unwrap_or_else(Self::now_iso_timestamp);
        let escaped = Self::escape_go_re2(trimmed);
        let regex_value = format!("^{escaped}$");
        let id = RuleOverride::canonical_id(OverrideMatchType::ProcessPathRegex, &regex_value);
        let display = if !app_display_name.trim().is_empty() {
            app_display_name.trim().to_string()
        } else {
            extract_file_name_cross_platform(trimmed).unwrap_or_else(|| trimmed.to_string())
        };
        Ok(RuleOverride {
            id,
            match_type: OverrideMatchType::ProcessPathRegex,
            value: regex_value,
            display_label: display,
            lane: target_lane,
            created_at: timestamp.clone(),
            updated_at: timestamp,
        })
    }

    pub fn build_domain_suffix_override(
        parent_domain: &str,
        target_lane: RouteLane,
        now_iso: Option<&str>,
    ) -> Result<RuleOverride, RerouteError> {
        let clean = parent_domain.trim().to_ascii_lowercase();
        if clean.is_empty() || !clean.contains('.') || is_ip_or_cidr(&clean) {
            return Err(RerouteError::MissingTargetIdentity(
                "Invalid domain suffix for rerouting.".to_string(),
            ));
        }
        let timestamp = now_iso
            .map(str::to_string)
            .unwrap_or_else(Self::now_iso_timestamp);
        let id = RuleOverride::canonical_id(OverrideMatchType::DomainSuffix, &clean);
        Ok(RuleOverride {
            id,
            match_type: OverrideMatchType::DomainSuffix,
            value: clean.clone(),
            display_label: format!("*.{clean}"),
            lane: target_lane,
            created_at: timestamp.clone(),
            updated_at: timestamp,
        })
    }

    /// Deduplicates by canonical ID (case-insensitive for Windows paths/processes) so the same
    /// target can never appear in two lanes simultaneously. Also prunes exact `DOMAIN` rules on
    /// the same lane superseded by a newly inserted `DOMAIN-SUFFIX`.
    pub fn upsert(
        candidate: RuleOverride,
        list: &[RuleOverride],
    ) -> (Vec<RuleOverride>, HashSet<RouteLane>, Option<RouteLane>) {
        let mut next = list.to_vec();
        let mut affected = HashSet::new();
        affected.insert(candidate.lane);
        let mut previous_lane: Option<RouteLane> = None;

        if let Some(idx) = next.iter().position(|r| ids_equivalent(&r.id, &candidate.id)) {
            let old = next.remove(idx);
            previous_lane = Some(old.lane);
            affected.insert(old.lane);
            let merged = RuleOverride {
                id: old.id,
                match_type: candidate.match_type,
                value: candidate.value.clone(),
                display_label: candidate.display_label.clone(),
                lane: candidate.lane,
                created_at: old.created_at,
                updated_at: candidate.updated_at.clone(),
            };
            next.insert(0, merged);
        } else {
            next.insert(0, candidate.clone());
        }

        if candidate.match_type == OverrideMatchType::DomainSuffix {
            let suffix = candidate.value.to_ascii_lowercase();
            let dotted = format!(".{suffix}");
            next.retain(|existing| {
                !(existing.id != candidate.id
                    && existing.lane == candidate.lane
                    && existing.match_type == OverrideMatchType::Domain
                    && {
                        let v = existing.value.to_ascii_lowercase();
                        v == suffix || v.ends_with(&dotted)
                    })
            });
        }

        (next, affected, previous_lane)
    }

    /// Atomically applies multiple overrides into `list`, deduplicating by ID and pruning
    /// exact-domain rules superseded by any inserted `DOMAIN-SUFFIX` rule on the same lane.
    pub fn upsert_batch(
        candidates: &[RuleOverride],
        list: &[RuleOverride],
    ) -> (Vec<RuleOverride>, HashSet<RouteLane>) {
        let mut deduped: Vec<RuleOverride> = Vec::new();
        let mut seen_ids: HashSet<String> = HashSet::new();
        for candidate in candidates {
            let key = candidate.id.to_ascii_lowercase();
            if seen_ids.insert(key) {
                deduped.push(candidate.clone());
            }
        }
        let mut next = list.to_vec();
        let mut affected = HashSet::new();
        for candidate in deduped {
            let (updated, lanes, _) = Self::upsert(candidate, &next);
            next = updated;
            affected.extend(lanes);
        }
        (next, affected)
    }

    pub fn remove(id: &str, list: &[RuleOverride]) -> (Vec<RuleOverride>, Option<RuleOverride>) {
        let mut next = list.to_vec();
        let Some(idx) = next.iter().position(|r| ids_equivalent(&r.id, id)) else {
            return (next, None);
        };
        let removed = next.remove(idx);
        (next, Some(removed))
    }

    pub fn diff_affected_lanes(
        old_list: &[RuleOverride],
        new_list: &[RuleOverride],
    ) -> HashSet<RouteLane> {
        let mut lanes = HashSet::new();
        for lane in RouteLane::ALL {
            let old_lines: Vec<String> = old_list
                .iter()
                .filter(|r| r.lane == lane)
                .map(RuleOverride::mihomo_rule_line)
                .collect();
            let new_lines: Vec<String> = new_list
                .iter()
                .filter(|r| r.lane == lane)
                .map(RuleOverride::mihomo_rule_line)
                .collect();
            if old_lines != new_lines {
                lanes.insert(lane);
            }
        }
        lanes
    }

    // MARK: - Live Mount Status Detection (Canonical + Legacy Compatibility)

    pub fn check_mount_status(&self, script_path: Option<&Path>) -> RuleMountStatus {
        let providers_loaded = match self.mihomo_api.fetch_rule_providers() {
            Ok(providers) => {
                if providers.contains_key(RouteLane::Dedicated.provider_name())
                    && providers.contains_key(RouteLane::Proxy.provider_name())
                    && providers.contains_key(RouteLane::Direct.provider_name())
                {
                    if let Ok(mut guard) = self.state.lock() {
                        guard.active_provider_names.insert(
                            RouteLane::Dedicated,
                            RouteLane::Dedicated.provider_name().to_string(),
                        );
                        guard.active_provider_names.insert(
                            RouteLane::Proxy,
                            RouteLane::Proxy.provider_name().to_string(),
                        );
                        guard.active_provider_names.insert(
                            RouteLane::Direct,
                            RouteLane::Direct.provider_name().to_string(),
                        );
                    }
                    self.loopback_server.set_legacy_proxy_alias_path(None);
                    true
                } else if providers.contains_key("cvh-static")
                    && providers.contains_key("cvh-direct")
                {
                    let mut keys: Vec<&String> = providers.keys().collect();
                    keys.sort();
                    if let Some(legacy_proxy) = keys.into_iter().find(|k| {
                        k.starts_with("cvh-")
                            && k.as_str() != "cvh-static"
                            && k.as_str() != "cvh-direct"
                            && k.as_str() != "cvh-dedicated"
                    }) {
                        let legacy_proxy_owned = legacy_proxy.clone();
                        if let Ok(mut guard) = self.state.lock() {
                            guard
                                .active_provider_names
                                .insert(RouteLane::Dedicated, "cvh-static".to_string());
                            guard
                                .active_provider_names
                                .insert(RouteLane::Proxy, legacy_proxy_owned.clone());
                            guard
                                .active_provider_names
                                .insert(RouteLane::Direct, "cvh-direct".to_string());
                        }
                        let slug = legacy_proxy_owned
                            .strip_prefix("cvh-")
                            .unwrap_or(&legacy_proxy_owned);
                        self.loopback_server
                            .set_legacy_proxy_alias_path(Some(format!("/rules/{slug}.yaml")));
                        true
                    } else {
                        false
                    }
                } else {
                    false
                }
            }
            Err(_) => false,
        };

        if providers_loaded {
            return RuleMountStatus::Ready;
        }
        if let Some(sp) = script_path {
            if let Ok(text) = fs::read_to_string(sp) {
                if Self::contains_fenced_block(&text) {
                    return RuleMountStatus::MountedPendingReload;
                }
            }
        }
        RuleMountStatus::NotMounted
    }

    // MARK: - Enhance Script Injection / Restoration / Embedded Boa JS Sandbox

    pub fn contains_fenced_block(script_content: &str) -> bool {
        script_content.contains(BEGIN_MARKER) && script_content.contains(END_MARKER)
    }

    /// Synchronously extracts any legacy pre-v1.0 proxy rule URL (`/rules/<slug>.yaml`) inside a
    /// mounted fenced block so `LoopbackRuleServer` can register the alias before listening.
    pub fn extract_legacy_proxy_alias_path(script_path: Option<&Path>) -> Option<String> {
        let content = fs::read_to_string(script_path?).ok()?;
        let start = content.find(BEGIN_MARKER)?;
        let end_rel = content[start + BEGIN_MARKER.len()..].find(END_MARKER)?;
        let end = start + BEGIN_MARKER.len() + end_rel + END_MARKER.len();
        let block = &content[start..end];

        static ALIAS_RE: OnceLock<Regex> = OnceLock::new();
        let re = ALIAS_RE.get_or_init(|| {
            Regex::new(r"127\.0\.0\.1:\d+/rules/([A-Za-z0-9_-]+)\.yaml")
                .expect("valid legacy alias regex")
        });

        for cap in re.captures_iter(block) {
            if let Some(m) = cap.get(1) {
                let slug = m.as_str();
                if !matches!(slug, "dedicated" | "static" | "direct" | "proxy") {
                    return Some(format!("/rules/{slug}.yaml"));
                }
            }
        }
        None
    }

    /// Detects whether a mounted v1 fenced block is stale relative to current settings.
    pub fn mounted_script_needs_update(
        script_path: Option<&Path>,
        main_group_hint: &str,
        dedicated_proxy_name: &str,
        block_dedicated_udp: bool,
        enable_dedicated_lane: bool,
    ) -> bool {
        let Some(path) = script_path else {
            return false;
        };
        let Ok(content) = fs::read_to_string(path) else {
            return false;
        };
        let Some(start) = content.find(BEGIN_MARKER) else {
            return false;
        };
        let Some(end_rel) = content[start + BEGIN_MARKER.len()..].find(END_MARKER) else {
            return false;
        };
        let block = &content[start..start + BEGIN_MARKER.len() + end_rel + END_MARKER.len()];

        // Legacy pre-v1.0 blocks don't contain `cvhDedicatedHint`; leave untouched unless re-mounted.
        if !block.contains("const cvhDedicatedHint =") {
            return false;
        }

        let dedicated_val = if enable_dedicated_lane {
            dedicated_proxy_name
        } else {
            ""
        };
        let expected_dedicated = format!(
            "const cvhDedicatedHint = {};",
            js_string_literal(dedicated_val)
        );
        if !block.contains(&expected_dedicated) {
            return true;
        }
        if !main_group_hint.is_empty() {
            let expected_group = format!(
                "const cvhHintGroup = {};",
                js_string_literal(main_group_hint)
            );
            if !block.contains(&expected_group) {
                return true;
            }
        }
        let has_udp_block = block.contains("AND,((RULE-SET,cvh-dedicated),(NETWORK,UDP)),REJECT");
        let should_block_udp = enable_dedicated_lane && block_dedicated_udp;
        has_udp_block != should_block_udp
    }

    pub fn fenced_js_block(
        port: u16,
        main_group_hint: &str,
        dedicated_proxy_name: &str,
        block_dedicated_udp: bool,
    ) -> String {
        let effective_port = if port == 0 {
            DEFAULT_LOOPBACK_PORT
        } else {
            port
        };
        let group_hint_js = js_string_literal(main_group_hint);
        let dedicated_hint_js = js_string_literal(dedicated_proxy_name);
        let udp_rule_line = if block_dedicated_udp {
            "\n    \"AND,((RULE-SET,cvh-dedicated),(NETWORK,UDP)),REJECT\","
        } else {
            ""
        };

        format!(
            r#"  {BEGIN_MARKER}
  // Managed by ClashVergeHUD (127.0.0.1:{effective_port}). Remove or restore anytime in ClashVergeHUD.
  const cvhGroups = Array.isArray(config["proxy-groups"]) ? config["proxy-groups"] : [];
  const cvhHintGroup = {group_hint_js};
  const cvhAutoSelectGroup =
    cvhGroups.find((g) => g && cvhHintGroup && g.name === cvhHintGroup) ||
    cvhGroups.find((g) => g && g.type === "select" && g.name !== "GLOBAL" && /proxy|select|node|选择|节点|代理/i.test(g.name || "")) ||
    cvhGroups.find((g) => g && g.type === "select" && g.name !== "GLOBAL");
  const cvhMainGroupName =
    (cvhAutoSelectGroup && cvhAutoSelectGroup.name) ||
    (typeof mainGroup !== "undefined" && mainGroup && mainGroup.name) ||
    (cvhGroups.find((g) => g && g.name && String(g.name).toUpperCase() !== "GLOBAL") || {{}}).name ||
    (Array.isArray(config.proxies) && config.proxies[0] && config.proxies[0].name) ||
    "DIRECT";
  const cvhDedicatedHint = {dedicated_hint_js};
  const cvhHasDedicated =
    Boolean(cvhDedicatedHint) &&
    ((Array.isArray(config.proxies) && config.proxies.some((p) => p && p.name === cvhDedicatedHint)) ||
     cvhGroups.some((g) => g && g.name === cvhDedicatedHint));
  const cvhDedicatedProxy = cvhHasDedicated ? cvhDedicatedHint : cvhMainGroupName;
  config["rule-providers"] = Object.assign({{}}, config["rule-providers"] || {{}}, {{
    "cvh-dedicated": {{
      type: "http",
      behavior: "classical",
      format: "yaml",
      url: "http://127.0.0.1:{effective_port}/rules/dedicated.yaml",
      path: "./rules/cvh-dedicated.yaml",
      proxy: "DIRECT",
      interval: 86400,
    }},
    "cvh-direct": {{
      type: "http",
      behavior: "classical",
      format: "yaml",
      url: "http://127.0.0.1:{effective_port}/rules/direct.yaml",
      path: "./rules/cvh-direct.yaml",
      proxy: "DIRECT",
      interval: 86400,
    }},
    "cvh-proxy": {{
      type: "http",
      behavior: "classical",
      format: "yaml",
      url: "http://127.0.0.1:{effective_port}/rules/proxy.yaml",
      path: "./rules/cvh-proxy.yaml",
      proxy: "DIRECT",
      interval: 86400,
    }},
  }});
  const cvhPrependRules = [{udp_rule_line}
    `RULE-SET,cvh-dedicated,${{cvhDedicatedProxy}}`,
    "RULE-SET,cvh-direct,DIRECT",
    `RULE-SET,cvh-proxy,${{cvhMainGroupName}}`,
  ];
  const cvhExistingRules = Array.isArray(config.rules) ? config.rules : [];
  config.rules = [
    ...cvhPrependRules,
    ...cvhExistingRules.filter((r) => !cvhPrependRules.includes(r)),
  ];
  {END_MARKER}"#
        )
    }

    pub fn inject_fenced_block(
        script_content: &str,
        port: u16,
        main_group_hint: &str,
        dedicated_proxy_name: &str,
        block_dedicated_udp: bool,
    ) -> Result<String, RerouteError> {
        let cleaned = Self::remove_fenced_block(script_content);
        static RETURN_RE: OnceLock<Regex> = OnceLock::new();
        let re = RETURN_RE.get_or_init(|| {
            RegexBuilder::new(r"^[ \t]*return\s+config\s*;?[ \t]*\r?$")
                .multi_line(true)
                .build()
                .expect("valid return config regex")
        });

        let Some(last_match) = re.find_iter(&cleaned).last() else {
            return Err(RerouteError::ScriptPatchFailed(
                "No `return config;` statement found in enhancement script. Aborted for safety."
                    .to_string(),
            ));
        };

        let block = format!(
            "{}\n\n",
            Self::fenced_js_block(
                port,
                main_group_hint,
                dedicated_proxy_name,
                block_dedicated_udp,
            )
        );
        let mut out = String::with_capacity(cleaned.len() + block.len());
        out.push_str(&cleaned[..last_match.start()]);
        out.push_str(&block);
        out.push_str(&cleaned[last_match.start()..]);
        Ok(out)
    }

    pub fn remove_fenced_block(script_content: &str) -> String {
        let Some(start_idx) = script_content.find(BEGIN_MARKER) else {
            return script_content.to_string();
        };
        let search_from = start_idx + BEGIN_MARKER.len();
        let Some(end_rel) = script_content[search_from..].find(END_MARKER) else {
            return script_content.to_string();
        };
        let end_idx = search_from + end_rel + END_MARKER.len();

        let bytes = script_content.as_bytes();
        let mut cut_start = start_idx;
        while cut_start > 0 && matches!(bytes[cut_start - 1], b' ' | b'\t') {
            cut_start -= 1;
        }

        let mut cut_end = end_idx;
        let mut consumed_newlines = 0;
        while cut_end < bytes.len() && consumed_newlines < 2 {
            match bytes[cut_end] {
                b'\n' => {
                    cut_end += 1;
                    consumed_newlines += 1;
                }
                b'\r' => {
                    cut_end += 1;
                }
                _ => break,
            }
        }

        let mut result = String::with_capacity(script_content.len() - (cut_end - cut_start));
        result.push_str(&script_content[..cut_start]);
        result.push_str(&script_content[cut_end..]);
        result
    }

    /// Dry-runs the Clash Verge enhancement script inside an embedded pure-Rust Boa JS sandbox
    /// (zero external Node.js requirement), verifying syntax, `main(config, "test")`, and the
    /// generated `cvh-*` rule providers before writing to disk.
    pub fn validate_js_script(
        script_content: &str,
        expect_mounted_providers: bool,
    ) -> Result<(), RerouteError> {
        let mut context = Context::default();
        context
            .eval(Source::from_bytes(script_content.as_bytes()))
            .map_err(|err| {
                RerouteError::ScriptValidationFailed(format!("JS parse/eval error: {err}"))
            })?;

        let probe = r#"
        (function() {
          if (typeof main !== "function") return "missing main()";
          const out = main({
            proxies: [{ name: "Node-A" }, { name: "Dedicated-Exit" }],
            "proxy-groups": [{ name: "Proxy", type: "select", proxies: ["Node-A", "Dedicated-Exit"] }],
            rules: ["MATCH,DIRECT"]
          }, "test");
          if (!out || typeof out !== "object") return "main() did not return config object";
          const rp = out["rule-providers"] || {};
          const hasAll = Boolean(rp["cvh-dedicated"] && rp["cvh-direct"] && rp["cvh-proxy"]);
          return hasAll ? "OK_MOUNTED" : "OK_PLAIN";
        })();
        "#;

        let probe_val = context
            .eval(Source::from_bytes(probe.as_bytes()))
            .map_err(|err| {
                RerouteError::ScriptValidationFailed(format!("main() dry-run error: {err}"))
            })?;
        let probe_result = probe_val
            .to_string(&mut context)
            .map_err(|err| {
                RerouteError::ScriptValidationFailed(format!(
                    "main() dry-run stringify error: {err}"
                ))
            })?
            .to_std_string_escaped();

        if expect_mounted_providers {
            if probe_result != "OK_MOUNTED" {
                return Err(RerouteError::ScriptValidationFailed(format!(
                    "Dry-run did not generate complete cvh-* rule providers (result: {probe_result})"
                )));
            }
        } else if probe_result != "OK_PLAIN" && probe_result != "OK_MOUNTED" {
            return Err(RerouteError::ScriptValidationFailed(format!(
                "Restored script dry-run failed (result: {probe_result})"
            )));
        }

        Ok(())
    }

    pub fn mount_enhance_script(
        &self,
        script_path: &Path,
        main_group_hint: &str,
        dedicated_proxy_name: &str,
        block_dedicated_udp: bool,
    ) -> Result<PathBuf, RerouteError> {
        let current_content = fs::read_to_string(script_path).map_err(|err| {
            RerouteError::ScriptPatchFailed(format!(
                "Unable to read enhancement script {}: {err}",
                script_path.display()
            ))
        })?;

        fs::create_dir_all(&self.backups_dir_path)
            .map_err(|e| RerouteError::ScriptPatchFailed(e.to_string()))?;

        let base_name = script_path
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("Script.js");
        let original_backup_path = self.backups_dir_path.join(format!("{base_name}.original"));
        if !original_backup_path.exists() && !Self::contains_fenced_block(&current_content) {
            atomic_write_string(&original_backup_path, &current_content)
                .map_err(|e| RerouteError::ScriptPatchFailed(e.to_string()))?;
        }

        let stamp = backup_timestamp();
        let versioned_backup_path = self
            .backups_dir_path
            .join(format!("{base_name}.bak-{stamp}"));
        atomic_write_string(&versioned_backup_path, &current_content)
            .map_err(|e| RerouteError::ScriptPatchFailed(e.to_string()))?;

        let patched = Self::inject_fenced_block(
            &current_content,
            self.loopback_server.port(),
            main_group_hint,
            dedicated_proxy_name,
            block_dedicated_udp,
        )?;
        Self::validate_js_script(&patched, true)?;
        atomic_write_string(script_path, &patched)
            .map_err(|e| RerouteError::ScriptPatchFailed(e.to_string()))?;

        Ok(versioned_backup_path)
    }

    pub fn restore_original_script(&self, script_path: &Path) -> Result<String, RerouteError> {
        let current_content = fs::read_to_string(script_path).map_err(|err| {
            RerouteError::ScriptPatchFailed(format!(
                "Unable to read enhancement script {}: {err}",
                script_path.display()
            ))
        })?;

        fs::create_dir_all(&self.backups_dir_path)
            .map_err(|e| RerouteError::ScriptPatchFailed(e.to_string()))?;

        let base_name = script_path
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("Script.js");
        let safety_backup_path = self
            .backups_dir_path
            .join(format!("{base_name}.bak-pre-restore-{}", backup_timestamp()));
        atomic_write_string(&safety_backup_path, &current_content)
            .map_err(|e| RerouteError::ScriptPatchFailed(e.to_string()))?;

        let original_backup_path = self.backups_dir_path.join(format!("{base_name}.original"));
        let (restored_content, source_note) = if original_backup_path.is_file() {
            if let Ok(orig) = fs::read_to_string(&original_backup_path) {
                (
                    orig,
                    format!("Restored {base_name} from original backup"),
                )
            } else {
                (
                    Self::remove_fenced_block(&current_content),
                    "Removed ClashVergeHUD injected block".to_string(),
                )
            }
        } else {
            (
                Self::remove_fenced_block(&current_content),
                "Removed ClashVergeHUD injected block".to_string(),
            )
        };

        Self::validate_js_script(&restored_content, false)?;
        atomic_write_string(script_path, &restored_content)
            .map_err(|e| RerouteError::ScriptPatchFailed(e.to_string()))?;

        Ok(source_note)
    }

    // MARK: - Live Reroute / Batch Atomic Commit / Delete / 30-Step Undo

    pub fn apply_reroute(
        &self,
        candidate: RuleOverride,
        matching_connection_ids: &[String],
        lane_label: Option<&str>,
        block_dedicated_udp: bool,
    ) -> Result<RerouteCommitSummary, RerouteError> {
        self.apply_reroutes(
            &[candidate],
            matching_connection_ids,
            lane_label,
            block_dedicated_udp,
            None,
        )
    }

    pub fn apply_reroutes(
        &self,
        candidates: &[RuleOverride],
        matching_connection_ids: &[String],
        lane_label: Option<&str>,
        block_dedicated_udp: bool,
        custom_description: Option<&str>,
    ) -> Result<RerouteCommitSummary, RerouteError> {
        let mut unique_candidates: Vec<RuleOverride> = Vec::new();
        let mut seen_ids: HashSet<String> = HashSet::new();
        for c in candidates {
            if seen_ids.insert(c.id.to_ascii_lowercase()) {
                unique_candidates.push(c.clone());
            }
        }
        let Some(first) = unique_candidates.first() else {
            return Err(RerouteError::MissingTargetIdentity(
                "No rules provided to apply.".to_string(),
            ));
        };

        let current = self.overrides();
        let (next, affected_lanes) = Self::upsert_batch(&unique_candidates, &current);
        let udp_hint = if first.lane == RouteLane::Dedicated && block_dedicated_udp {
            " (UDP blocked)"
        } else {
            ""
        };
        let target_name = lane_label.unwrap_or_else(|| first.lane.title_en());
        let desc = match custom_description {
            Some(custom) if !custom.is_empty() => custom.to_string(),
            _ if unique_candidates.len() == 1 => {
                format!(
                    "Routed {} → {target_name}{udp_hint}",
                    first.display_label
                )
            }
            _ => format!(
                "Routed {} targets ({}…) → {target_name}{udp_hint}",
                unique_candidates.len(),
                first.display_label
            ),
        };

        self.commit_mutation(
            current,
            next,
            affected_lanes,
            unique_candidates,
            desc,
            true,
            matching_connection_ids,
            true,
        )
    }

    pub fn delete_override(
        &self,
        id: &str,
        matching_connection_ids: &[String],
        lane_label: Option<&str>,
    ) -> Result<RerouteCommitSummary, RerouteError> {
        let current = self.overrides();
        let (next, removed) = Self::remove(id, &current);
        let Some(removed) = removed else {
            return Err(RerouteError::MissingTargetIdentity(
                "Rule record to delete was not found.".to_string(),
            ));
        };
        let target_name = lane_label.unwrap_or_else(|| removed.lane.short_label_en());
        let desc = format!(
            "Removed {target_name} rule for {}",
            removed.display_label
        );
        let mut affected = HashSet::new();
        affected.insert(removed.lane);
        self.commit_mutation(
            current,
            next,
            affected,
            vec![removed],
            desc,
            true,
            matching_connection_ids,
            false,
        )
    }

    pub fn undo_last_action<F>(
        &self,
        connection_ids_resolver: F,
    ) -> Result<RerouteCommitSummary, RerouteError>
    where
        F: FnOnce(&[RuleOverride]) -> Vec<String>,
    {
        let (snapshot, current) = {
            let guard = self.state.lock().map_err(|_| RerouteError::NothingToUndo)?;
            let Some(snap) = guard.undo_stack.last().cloned() else {
                return Err(RerouteError::NothingToUndo);
            };
            (snap, guard.overrides.clone())
        };

        let mut affected_lanes = Self::diff_affected_lanes(&current, &snapshot.previous_rules);
        affected_lanes.extend(snapshot.affected_lanes.iter().copied());
        let conn_ids = connection_ids_resolver(&snapshot.target_overrides);

        let result = self.commit_mutation(
            current,
            snapshot.previous_rules,
            affected_lanes,
            snapshot.target_overrides,
            format!("Undone: {}", snapshot.description),
            false,
            &conn_ids,
            false,
        );

        if result.is_ok() {
            if let Ok(mut guard) = self.state.lock() {
                guard.undo_stack.pop();
            }
        }
        result
    }

    #[allow(clippy::too_many_arguments)]
    fn commit_mutation(
        &self,
        previous_rules: Vec<RuleOverride>,
        next_rules: Vec<RuleOverride>,
        affected_lanes: HashSet<RouteLane>,
        target_overrides: Vec<RuleOverride>,
        undo_description: String,
        record_undo: bool,
        matching_connection_ids: &[String],
        skip_already_routed_by_target_rule: bool,
    ) -> Result<RerouteCommitSummary, RerouteError> {
        let start = Instant::now();

        if self.loopback_server.configured_port() != 0 && !self.loopback_server.is_listening() {
            self.loopback_server.start();
        }

        // Step 1: Persist atomically to disk and refresh loopback YAML cache
        if let Err(err) = self.save_to_disk(&next_rules) {
            return Err(RerouteError::PersistFailed(err.to_string()));
        }
        self.sync_payloads_to_loopback(&next_rules);

        // Step 2: Hot-reload every affected rule provider in Mihomo (auto-sync legacy names once on 404)
        let mut sorted_lanes: Vec<RouteLane> = affected_lanes.iter().copied().collect();
        sorted_lanes.sort_by_key(|l| l.as_str());

        let mut did_sync_providers = false;
        for &lane in &sorted_lanes {
            let mut provider = self.active_provider_name(lane);
            if let Err(err) = self.mihomo_api.reload_rule_provider(&provider) {
                if matches!(err, MihomoClientError::HttpStatus(404, _)) && !did_sync_providers {
                    did_sync_providers = true;
                    if self.check_mount_status(None) == RuleMountStatus::Ready {
                        provider = self.active_provider_name(lane);
                        if self.mihomo_api.reload_rule_provider(&provider).is_ok() {
                            continue;
                        }
                    }
                }
                self.rollback(&previous_rules, &sorted_lanes);
                if matches!(err, MihomoClientError::HttpStatus(404, _)) {
                    return Err(RerouteError::ProvidersNotReady);
                }
                return Err(RerouteError::ReloadFailed(err.to_string()));
            }
        }

        // Step 3: Double-check via GET /providers/rules that ruleCount matches expected count
        match self.mihomo_api.fetch_rule_providers() {
            Err(err) => {
                self.rollback(&previous_rules, &sorted_lanes);
                return Err(RerouteError::ReloadFailed(format!(
                    "Verification read failed: {err}"
                )));
            }
            Ok(providers) => {
                for &lane in &sorted_lanes {
                    let provider = self.active_provider_name(lane);
                    let expected = next_rules.iter().filter(|r| r.lane == lane).count();
                    let actual = providers.get(&provider).and_then(|p| p.rule_count);
                    if actual != Some(expected) {
                        self.rollback(&previous_rules, &sorted_lanes);
                        return Err(RerouteError::VerifyCountMismatch {
                            provider,
                            expected,
                            actual,
                        });
                    }
                }
            }
        }

        // Step 4: Commit in-memory state + bounded 30-step undo history
        if let Ok(mut guard) = self.state.lock() {
            guard.overrides = next_rules;
            if record_undo {
                guard.undo_stack.push(UndoSnapshot {
                    previous_rules,
                    affected_lanes,
                    target_overrides: target_overrides.clone(),
                    description: undo_description.clone(),
                });
                if guard.undo_stack.len() > MAX_UNDO_DEPTH {
                    let excess = guard.undo_stack.len() - MAX_UNDO_DEPTH;
                    guard.undo_stack.drain(0..excess);
                }
            }
        }

        // Step 5: Surgically close old connections + re-query live /connections after reload to
        // eliminate the race window for sockets opened mid-reload.
        let mut ids_to_close: HashSet<String> = matching_connection_ids.iter().cloned().collect();
        if let Some(live_conns) = self.mihomo_api.fetch_active_connections() {
            for conn in &live_conns {
                if crate::alert_guard::ConnectionClassifier::is_inner_relay(conn) {
                    continue;
                }
                let meta = &conn.metadata;
                let host = [
                    meta.host.as_deref(),
                    meta.sniff_host.as_deref(),
                    meta.destination_ip.as_deref(),
                ]
                .into_iter()
                .flatten()
                .map(str::trim)
                .find(|s| !s.is_empty())
                .unwrap_or("");
                let raw_process = meta.process.as_deref().unwrap_or("");
                let process_path = meta.process_path.as_deref().unwrap_or("");

                for rule in &target_overrides {
                    if !rule.matches(host, raw_process, process_path) {
                        continue;
                    }
                    if skip_already_routed_by_target_rule
                        && conn.rule.as_deref() == Some("RuleSet")
                        && conn.rule_payload.as_deref()
                            == Some(self.active_provider_name(rule.lane).as_str())
                    {
                        continue;
                    }
                    ids_to_close.insert(conn.id.clone());
                    break;
                }
            }
        }

        let mut closed_count: usize = 0;
        let mut ordered_ids: Vec<String> = ids_to_close.into_iter().collect();
        ordered_ids.sort();
        for conn_id in ordered_ids {
            if self.mihomo_api.close_connection(&conn_id).is_ok() {
                closed_count += 1;
            }
        }

        let elapsed_ms = (start.elapsed().as_millis() as u64).max(1);
        Ok(RerouteCommitSummary {
            description: undo_description,
            elapsed_ms,
            closed_connections: closed_count,
        })
    }

    fn rollback(&self, previous_rules: &[RuleOverride], lanes_to_resync: &[RouteLane]) {
        let _ = self.save_to_disk(previous_rules);
        self.sync_payloads_to_loopback(previous_rules);
        for &lane in lanes_to_resync {
            let provider = self.active_provider_name(lane);
            let _ = self.mihomo_api.reload_rule_provider(&provider);
        }
    }

    fn load_from_disk(&self) {
        let Ok(raw) = fs::read_to_string(&self.rules_file_path) else {
            return;
        };
        if let Ok(decoded) = serde_json::from_str::<Vec<RuleOverride>>(&raw) {
            if let Ok(mut guard) = self.state.lock() {
                guard.overrides = decoded;
            }
        }
    }

    fn save_to_disk(&self, list: &[RuleOverride]) -> std::io::Result<()> {
        fs::create_dir_all(&self.app_data_dir)?;
        let json = serde_json::to_string_pretty(list)
            .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
        atomic_write_string(&self.rules_file_path, &json)
    }

    fn sync_payloads_to_loopback(&self, list: &[RuleOverride]) {
        let mut map = HashMap::new();
        for lane in RouteLane::ALL {
            map.insert(lane, Self::render_yaml(list, lane));
        }
        self.loopback_server.update_payloads(map);
    }
}

fn ids_equivalent(a: &str, b: &str) -> bool {
    a.eq_ignore_ascii_case(b)
}

fn js_string_literal(value: &str) -> String {
    serde_json::to_string(value).unwrap_or_else(|_| {
        let escaped = value
            .replace('\\', "\\\\")
            .replace('"', "\\\"")
            .replace('\n', "\\n");
        format!("\"{escaped}\"")
    })
}

fn is_ip_or_cidr(host: &str) -> bool {
    let stripped = host.split('/').next().unwrap_or(host);
    stripped.parse::<IpAddr>().is_ok()
}

fn extract_app_bundle_path(path: &str) -> Option<String> {
    if path.is_empty() {
        return None;
    }
    let lower = path.to_ascii_lowercase();
    if let Some(pos) = lower.find(".app/") {
        return Some(path[..pos + 4].to_string());
    }
    if lower.ends_with(".app") {
        return Some(path.to_string());
    }
    None
}

fn extract_file_name_cross_platform(path: &str) -> Option<String> {
    path.rsplit(['\\', '/'])
        .find(|seg| !seg.is_empty())
        .map(str::to_string)
}

fn backup_timestamp() -> String {
    Local::now().format("%Y%m%d-%H%M%S").to_string()
}

pub(crate) fn atomic_write_string(path: &Path, content: &str) -> std::io::Result<()> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }
    let n = TMP_FILE_COUNTER.fetch_add(1, Ordering::Relaxed);
    let file_name = path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("file");
    let tmp_path = path.with_file_name(format!(".{file_name}.cvh-tmp-{}-{n}", std::process::id()));
    fs::write(&tmp_path, content.as_bytes())?;
    if fs::rename(&tmp_path, path).is_err() {
        let write_res = fs::write(path, content.as_bytes());
        let _ = fs::remove_file(&tmp_path);
        write_res?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mihomo_client::{MihomoConnection, MihomoMetadata, MihomoRuleProvider};

    static TEST_DIR_COUNTER: AtomicU64 = AtomicU64::new(0);

    struct TempDirGuard {
        path: PathBuf,
    }

    impl TempDirGuard {
        fn new(prefix: &str) -> Self {
            let n = TEST_DIR_COUNTER.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "cvh-rule-{prefix}-{}-{n}",
                std::process::id()
            ));
            fs::create_dir_all(&path).expect("create temp dir");
            Self { path }
        }
    }

    impl Drop for TempDirGuard {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.path);
        }
    }

    struct MockMihomoState {
        reload_results: HashMap<String, Result<(), MihomoClientError>>,
        fetch_providers_override:
            Option<Result<HashMap<String, MihomoRuleProvider>, MihomoClientError>>,
        reloaded_providers: Vec<String>,
        closed_connection_ids: Vec<String>,
        live_connections_after_reload: Option<Vec<MihomoConnection>>,
    }

    struct MockMihomoRuleApi {
        loopback: LoopbackRuleServer,
        state: Mutex<MockMihomoState>,
    }

    impl MockMihomoRuleApi {
        fn new(loopback: LoopbackRuleServer) -> Self {
            Self {
                loopback,
                state: Mutex::new(MockMihomoState {
                    reload_results: HashMap::new(),
                    fetch_providers_override: None,
                    reloaded_providers: Vec::new(),
                    closed_connection_ids: Vec::new(),
                    live_connections_after_reload: None,
                }),
            }
        }
    }

    impl MihomoRuleApi for MockMihomoRuleApi {
        fn fetch_rule_providers(
            &self,
        ) -> Result<HashMap<String, MihomoRuleProvider>, MihomoClientError> {
            if let Some(over) = self.state.lock().unwrap().fetch_providers_override.clone() {
                return over;
            }
            let mut providers = HashMap::new();
            for lane in RouteLane::ALL {
                let raw = self.loopback.payload_data(lane);
                let text = String::from_utf8_lossy(&raw);
                let count = text
                    .lines()
                    .filter(|l| l.trim().starts_with("- "))
                    .count();
                providers.insert(
                    lane.provider_name().to_string(),
                    MihomoRuleProvider {
                        name: Some(lane.provider_name().to_string()),
                        provider_type: Some("Rule".to_string()),
                        vehicle_type: Some("HTTP".to_string()),
                        behavior: Some("classical".to_string()),
                        rule_count: Some(count),
                        updated_at: None,
                    },
                );
            }
            Ok(providers)
        }

        fn reload_rule_provider(&self, name: &str) -> Result<(), MihomoClientError> {
            let mut guard = self.state.lock().unwrap();
            guard.reloaded_providers.push(name.to_string());
            guard
                .reload_results
                .get(name)
                .cloned()
                .unwrap_or(Ok(()))
        }

        fn close_connection(&self, id: &str) -> Result<(), MihomoClientError> {
            self.state
                .lock()
                .unwrap()
                .closed_connection_ids
                .push(id.to_string());
            Ok(())
        }

        fn fetch_active_connections(&self) -> Option<Vec<MihomoConnection>> {
            self.state
                .lock()
                .unwrap()
                .live_connections_after_reload
                .clone()
        }
    }

    #[test]
    fn rule_override_mutual_exclusion_undo_30_depth_and_rollback() {
        let dir = TempDirGuard::new("lifecycle");
        let server = LoopbackRuleServer::new(0);
        let mock_api = Arc::new(MockMihomoRuleApi::new(server.clone()));
        let manager = RuleOverrideManager::new(dir.path.clone(), server.clone(), mock_api.clone());

        // 1) Add example.com -> direct
        let r1 = RuleOverrideManager::build_rule_override(
            RerouteScope::Domain,
            "Example.COM",
            "curl.exe",
            "",
            "curl",
            RouteLane::Direct,
            None,
        )
        .unwrap();
        let summary1 = manager
            .apply_reroute(r1, &["conn-1".to_string()], None, true)
            .unwrap();
        assert_eq!(summary1.closed_connections, 1);
        assert_eq!(mock_api.state.lock().unwrap().closed_connection_ids, vec!["conn-1"]);
        assert_eq!(manager.overrides().len(), 1);
        assert_eq!(manager.overrides()[0].lane, RouteLane::Direct);
        assert!(String::from_utf8(server.payload_data(RouteLane::Direct))
            .unwrap()
            .contains("DOMAIN,example.com"));

        // 2) Move same example.com -> dedicated: deduplicates and reloads BOTH direct & dedicated
        mock_api.state.lock().unwrap().reloaded_providers.clear();
        let r2 = RuleOverrideManager::build_rule_override(
            RerouteScope::Domain,
            "example.com",
            "curl.exe",
            "",
            "curl",
            RouteLane::Dedicated,
            None,
        )
        .unwrap();
        manager
            .apply_reroute(r2, &["conn-2".to_string()], None, true)
            .unwrap();
        assert_eq!(manager.overrides().len(), 1);
        assert_eq!(manager.overrides()[0].lane, RouteLane::Dedicated);
        let reloaded_set: HashSet<String> = mock_api
            .state
            .lock()
            .unwrap()
            .reloaded_providers
            .iter()
            .cloned()
            .collect();
        assert_eq!(
            reloaded_set,
            HashSet::from(["cvh-direct".to_string(), "cvh-dedicated".to_string()])
        );
        assert_eq!(
            String::from_utf8(server.payload_data(RouteLane::Direct)).unwrap(),
            "payload: []\n"
        );
        assert!(String::from_utf8(server.payload_data(RouteLane::Dedicated))
            .unwrap()
            .contains("DOMAIN,example.com"));

        // 3) Undo step 2 -> returns example.com to direct
        manager
            .undo_last_action(|_| vec!["conn-3".to_string()])
            .unwrap();
        assert_eq!(manager.overrides().len(), 1);
        assert_eq!(manager.overrides()[0].lane, RouteLane::Direct);
        assert!(mock_api
            .state
            .lock()
            .unwrap()
            .closed_connection_ids
            .contains(&"conn-3".to_string()));

        // 4) Simulate verification mismatch -> must rollback cleanly
        let mut mismatch = HashMap::new();
        mismatch.insert(
            "cvh-proxy".to_string(),
            MihomoRuleProvider {
                name: Some("cvh-proxy".to_string()),
                rule_count: Some(99),
                ..Default::default()
            },
        );
        mock_api.state.lock().unwrap().fetch_providers_override = Some(Ok(mismatch));

        let r3 = RuleOverrideManager::build_rule_override(
            RerouteScope::Domain,
            "other.dev",
            "curl.exe",
            "",
            "curl",
            RouteLane::Proxy,
            None,
        )
        .unwrap();
        let failed = manager.apply_reroute(r3, &["conn-4".to_string()], None, true);
        assert!(matches!(failed, Err(RerouteError::VerifyCountMismatch { .. })));
        assert_eq!(manager.overrides().len(), 1);
        assert_eq!(manager.overrides()[0].value, "example.com");
        assert_eq!(
            String::from_utf8(server.payload_data(RouteLane::Proxy)).unwrap(),
            "payload: []\n"
        );

        // 5) Simulate reload HTTP 500 error -> must rollback cleanly
        mock_api.state.lock().unwrap().fetch_providers_override = None;
        mock_api.state.lock().unwrap().reload_results.insert(
            "cvh-proxy".to_string(),
            Err(MihomoClientError::HttpStatus(
                500,
                "reload failed".to_string(),
            )),
        );
        let r_reload_fail = RuleOverrideManager::build_rule_override(
            RerouteScope::Domain,
            "fail.example.org",
            "",
            "",
            "fail",
            RouteLane::Proxy,
            None,
        )
        .unwrap();
        let reload_err = manager.apply_reroute(r_reload_fail, &[], None, true);
        assert!(matches!(reload_err, Err(RerouteError::ReloadFailed(_))));
        assert_eq!(manager.overrides().len(), 1);
        assert_eq!(manager.overrides()[0].value, "example.com");
        mock_api.state.lock().unwrap().reload_results.clear();

        // 6) Undo step 1 -> empty rules again
        manager.undo_last_action(|_| Vec::new()).unwrap();
        assert!(manager.overrides().is_empty());
        assert!(!manager.can_undo());

        // 7) Verify 30-step undo cap
        for i in 0..35 {
            let rule = RuleOverrideManager::build_rule_override(
                RerouteScope::Domain,
                &format!("host-{i}.example.com"),
                "",
                "",
                "test",
                RouteLane::Proxy,
                None,
            )
            .unwrap();
            manager.apply_reroute(rule, &[], None, true).unwrap();
        }
        let mut undone_count = 0;
        while manager.can_undo() {
            manager.undo_last_action(|_| Vec::new()).unwrap();
            undone_count += 1;
        }
        assert_eq!(undone_count, MAX_UNDO_DEPTH);
    }

    #[test]
    fn enhance_script_mount_idempotency_boa_validation_and_restore() {
        let dir = TempDirGuard::new("script");
        let sample_script = "function main(config, profileName) {\n  return config;\n}\n";
        let script_path = dir.path.join("Script.js");
        fs::write(&script_path, sample_script).unwrap();

        let server = LoopbackRuleServer::new(DEFAULT_LOOPBACK_PORT);
        let mock_api = Arc::new(MockMihomoRuleApi::new(server.clone()));
        let manager = RuleOverrideManager::new(dir.path.join("support"), server, mock_api);

        // Mount once
        let backup1 = manager
            .mount_enhance_script(&script_path, "Proxy", "Dedicated-Exit", true)
            .unwrap();
        assert!(backup1.is_file());
        let mounted_once = fs::read_to_string(&script_path).unwrap();
        assert!(RuleOverrideManager::contains_fenced_block(&mounted_once));
        assert!(mounted_once.contains("http://127.0.0.1:17899/rules/dedicated.yaml"));
        assert!(mounted_once.contains("http://127.0.0.1:17899/rules/proxy.yaml"));
        assert!(mounted_once.contains("AND,((RULE-SET,cvh-dedicated),(NETWORK,UDP)),REJECT"));

        // Mount twice -> strictly idempotent
        manager
            .mount_enhance_script(&script_path, "Proxy", "Dedicated-Exit", true)
            .unwrap();
        let mounted_twice = fs::read_to_string(&script_path).unwrap();
        assert_eq!(mounted_once, mounted_twice);
        assert_eq!(mounted_twice.matches(BEGIN_MARKER).count(), 1);

        // Pure removal recovers exact original content
        let stripped = RuleOverrideManager::remove_fenced_block(&mounted_twice);
        assert_eq!(stripped, sample_script);

        // Restore recovers exact original file from .original backup
        manager.restore_original_script(&script_path).unwrap();
        let restored = fs::read_to_string(&script_path).unwrap();
        assert_eq!(restored, sample_script);
        assert!(!RuleOverrideManager::contains_fenced_block(&restored));

        // Boa sandbox rejects syntax errors and scripts missing main()
        assert!(RuleOverrideManager::validate_js_script("function main( { return;", true).is_err());
        assert!(RuleOverrideManager::validate_js_script("const x = 1;", false).is_err());
        assert!(RuleOverrideManager::validate_js_script(sample_script, true).is_err());
        assert!(RuleOverrideManager::validate_js_script(sample_script, false).is_ok());
    }

    #[test]
    fn windows_go_re2_escaping_and_rule_builders() {
        // Windows App scope prefers PROCESS-NAME
        let win_proc = RuleOverrideManager::build_rule_override(
            RerouteScope::App,
            "api.anthropic.com",
            "claude.exe",
            r"C:\Users\alice\AppData\Local\Programs\Claude\claude.exe",
            "Claude",
            RouteLane::Dedicated,
            None,
        )
        .unwrap();
        assert_eq!(win_proc.match_type, OverrideMatchType::ProcessName);
        assert_eq!(win_proc.mihomo_rule_line(), "PROCESS-NAME,claude.exe");

        // Explicit AppPath uses Go RE2 escaped PROCESS-PATH-REGEX (matches shared rules-sample.json)
        let win_path = RuleOverrideManager::build_rule_override(
            RerouteScope::AppPath,
            "example.com",
            "ExampleApp.exe",
            r"C:\Users\alice\AppData\Local\Programs\ExampleApp\ExampleApp.exe",
            "ExampleApp.exe",
            RouteLane::Proxy,
            None,
        )
        .unwrap();
        assert_eq!(win_path.match_type, OverrideMatchType::ProcessPathRegex);
        assert_eq!(
            win_path.value,
            r"^C:\\Users\\alice\\AppData\\Local\\Programs\\ExampleApp\\ExampleApp\.exe$"
        );
        assert_eq!(
            win_path.mihomo_rule_line(),
            r"PROCESS-PATH-REGEX,^C:\\Users\\alice\\AppData\\Local\\Programs\\ExampleApp\\ExampleApp\.exe$"
        );
        assert!(win_path.matches(
            "",
            "ExampleApp.exe",
            r"C:\Users\alice\AppData\Local\Programs\ExampleApp\ExampleApp.exe"
        ));

        // macOS .app bundle compatibility (never escapes `/`)
        let mac_app = RuleOverrideManager::build_rule_override(
            RerouteScope::App,
            "update.code.visualstudio.com",
            "Code Helper",
            "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/Contents/MacOS/Code Helper",
            "VS Code",
            RouteLane::Direct,
            None,
        )
        .unwrap();
        assert_eq!(mac_app.match_type, OverrideMatchType::ProcessPathRegex);
        assert_eq!(
            mac_app.mihomo_rule_line(),
            r"PROCESS-PATH-REGEX,^/Applications/Visual Studio Code\.app/"
        );

        // IPv4 rule builder
        let ipv4_rule = RuleOverrideManager::build_rule_override(
            RerouteScope::Domain,
            "203.0.113.10",
            "",
            "",
            "curl",
            RouteLane::Proxy,
            None,
        )
        .unwrap();
        assert_eq!(ipv4_rule.match_type, OverrideMatchType::IpCidr);
        assert_eq!(
            ipv4_rule.mihomo_rule_line(),
            "IP-CIDR,203.0.113.10/32,no-resolve"
        );
    }

    #[test]
    fn stale_script_detection_legacy_alias_and_404_auto_sync() {
        let dir = TempDirGuard::new("legacy");

        // 1) Legacy pre-v1.0 script alias extraction
        let legacy_script = dir.path.join("legacy.js");
        fs::write(
            &legacy_script,
            "function main(config) {\n  // BEGIN CLASH_VERGE_HUD\n  config[\"rule-providers\"][\"cvh-oldprovider\"] = { url: \"http://127.0.0.1:17899/rules/oldprovider.yaml\" };\n  // END CLASH_VERGE_HUD\n  return config;\n}\n",
        )
        .unwrap();
        assert_eq!(
            RuleOverrideManager::extract_legacy_proxy_alias_path(Some(&legacy_script)).as_deref(),
            Some("/rules/oldprovider.yaml")
        );

        // 2) 2-lane mount -> enabling dedicated lane flags mounted script outdated
        let v1_script = dir.path.join("v1.js");
        let two_lane = RuleOverrideManager::inject_fenced_block(
            "function main(config) {\n  return config;\n}\n",
            DEFAULT_LOOPBACK_PORT,
            "Proxy",
            "",
            false,
        )
        .unwrap();
        fs::write(&v1_script, &two_lane).unwrap();
        assert!(RuleOverrideManager::extract_legacy_proxy_alias_path(Some(&v1_script)).is_none());
        assert!(!RuleOverrideManager::mounted_script_needs_update(
            Some(&v1_script),
            "Proxy",
            "",
            false,
            false,
        ));
        assert!(RuleOverrideManager::mounted_script_needs_update(
            Some(&v1_script),
            "Proxy",
            "Residential-JP",
            true,
            true,
        ));

        // 3) url-test-only config must not fall back to non-existent "PROXY"
        assert!(!two_lane.contains("\"PROXY\""));

        // 4) Legacy 404 auto-sync during commit_mutation
        struct Legacy404SyncMockApi {
            state: Mutex<(Vec<String>, HashMap<String, usize>)>,
        }
        impl MihomoRuleApi for Legacy404SyncMockApi {
            fn fetch_rule_providers(
                &self,
            ) -> Result<HashMap<String, MihomoRuleProvider>, MihomoClientError> {
                let guard = self.state.lock().unwrap();
                Ok(guard
                    .1
                    .iter()
                    .map(|(k, &cnt)| {
                        (
                            k.clone(),
                            MihomoRuleProvider {
                                rule_count: Some(cnt),
                                ..Default::default()
                            },
                        )
                    })
                    .collect())
            }
            fn reload_rule_provider(&self, name: &str) -> Result<(), MihomoClientError> {
                let mut guard = self.state.lock().unwrap();
                guard.0.push(name.to_string());
                if !guard.1.contains_key(name) {
                    return Err(MihomoClientError::HttpStatus(
                        404,
                        "provider not found".to_string(),
                    ));
                }
                guard.1.insert(name.to_string(), 1);
                Ok(())
            }
            fn close_connection(&self, _id: &str) -> Result<(), MihomoClientError> {
                Ok(())
            }
        }

        let api = Arc::new(Legacy404SyncMockApi {
            state: Mutex::new((
                Vec::new(),
                HashMap::from([
                    ("cvh-static".to_string(), 0),
                    ("cvh-oldprovider".to_string(), 0),
                    ("cvh-direct".to_string(), 0),
                ]),
            )),
        });
        let server = LoopbackRuleServer::new(0);
        let manager = RuleOverrideManager::new(dir.path.join("sync"), server.clone(), api.clone());
        let candidate = RuleOverrideManager::build_rule_override(
            RerouteScope::Domain,
            "example.org",
            "",
            "",
            "example.org",
            RouteLane::Proxy,
            None,
        )
        .unwrap();
        manager
            .apply_reroute(candidate, &[], None, true)
            .expect("legacy 404 auto-sync should succeed");
        assert_eq!(
            api.state.lock().unwrap().0,
            vec!["cvh-proxy".to_string(), "cvh-oldprovider".to_string()]
        );
        let alias_resp = String::from_utf8(
            server.build_http_response(b"GET /rules/oldprovider.yaml HTTP/1.1\r\n\r\n"),
        )
        .unwrap();
        assert!(alias_resp.starts_with("HTTP/1.1 200 OK"));
        assert!(alias_resp.contains("DOMAIN,example.org"));
    }

    #[test]
    fn post_reload_race_sweep_and_atomic_batch_reroute() {
        let dir = TempDirGuard::new("race");
        let server = LoopbackRuleServer::new(0);
        let mock_api = Arc::new(MockMihomoRuleApi::new(server.clone()));
        let manager = RuleOverrideManager::new(dir.path.clone(), server, mock_api.clone());

        let make_conn = |id: &str, host: &str, rule: &str, payload: &str| MihomoConnection {
            id: id.to_string(),
            metadata: MihomoMetadata {
                network: Some("tcp".to_string()),
                conn_type: Some("HTTPS".to_string()),
                destination_ip: Some("203.0.113.10".to_string()),
                destination_port: Some("443".to_string()),
                inbound_port: Some("7897".to_string()),
                inbound_name: Some("mixed-in".to_string()),
                host: Some(host.to_string()),
                process: Some("chrome.exe".to_string()),
                process_path: Some(r"C:\Program Files\Google\Chrome\Application\chrome.exe".to_string()),
                sniff_host: Some(host.to_string()),
            },
            upload: Some(100),
            download: Some(200),
            chains: Some(vec!["Proxy".to_string()]),
            rule: Some(rule.to_string()),
            rule_payload: Some(payload.to_string()),
        };

        mock_api.state.lock().unwrap().live_connections_after_reload = Some(vec![
            make_conn("race-conn", "a.googleapis.com", "Match", ""),
            make_conn("already-routed", "a.googleapis.com", "RuleSet", "cvh-dedicated"),
            make_conn("unrelated-conn", "example.org", "Match", ""),
        ]);

        let c1 = RuleOverrideManager::build_rule_override(
            RerouteScope::Domain,
            "a.googleapis.com",
            "chrome.exe",
            "",
            "Chrome",
            RouteLane::Dedicated,
            None,
        )
        .unwrap();
        let c2 = RuleOverrideManager::build_rule_override(
            RerouteScope::Domain,
            "b.youtube.com",
            "chrome.exe",
            "",
            "Chrome",
            RouteLane::Dedicated,
            None,
        )
        .unwrap();

        let summary = manager
            .apply_reroutes(
                &[c1.clone(), c2, c1],
                &["pre-conn-1".to_string()],
                Some("Dedicated"),
                true,
                None,
            )
            .unwrap();

        assert_eq!(mock_api.state.lock().unwrap().reloaded_providers, vec!["cvh-dedicated"]);
        assert_eq!(manager.overrides().len(), 2);
        let closed_set: HashSet<String> = mock_api
            .state
            .lock()
            .unwrap()
            .closed_connection_ids
            .iter()
            .cloned()
            .collect();
        assert_eq!(
            closed_set,
            HashSet::from(["pre-conn-1".to_string(), "race-conn".to_string()])
        );
        assert_eq!(summary.closed_connections, 2);
        assert!(!closed_set.contains("already-routed"));
        assert!(!closed_set.contains("unrelated-conn"));
    }
}
