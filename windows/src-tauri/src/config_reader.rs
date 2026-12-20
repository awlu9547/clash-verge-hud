use crate::contracts::RouteLane;
use regex::Regex;
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::fmt;
use std::fs;
use std::net::Ipv4Addr;
use std::path::PathBuf;
use std::sync::OnceLock;
use std::time::Duration;

/// Controller connection settings discovered from Clash Verge Rev's `clash-verge.yaml`.
#[derive(Clone, Default, PartialEq, Eq)]
pub struct ClashControllerConfig {
    pub pipe_name: Option<String>,
    pub tcp_addr: Option<String>,
    /// Kept strictly in memory; never logged or serialized.
    pub secret: Option<String>,
}

impl fmt::Debug for ClashControllerConfig {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ClashControllerConfig")
            .field("pipe_name", &self.pipe_name)
            .field("tcp_addr", &self.tcp_addr)
            .field(
                "secret",
                &self.secret.as_ref().map(|_| "<redacted>"),
            )
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QuotaInfo {
    pub profile_name: String,
    pub active_node: String,
    pub upload_bytes: i64,
    pub download_bytes: i64,
    pub total_bytes: i64,
    pub expire_timestamp: Option<i64>,
    pub last_sync_timestamp: Option<i64>,
    /// Kept strictly in memory for HEAD quota checks; never logged, persisted, or serialized.
    #[serde(skip)]
    pub subscription_url: Option<String>,
    pub sync_source_label: String,
}

impl Default for QuotaInfo {
    fn default() -> Self {
        Self {
            profile_name: "Proxy".to_string(),
            active_node: "…".to_string(),
            upload_bytes: 0,
            download_bytes: 0,
            total_bytes: 0,
            expire_timestamp: None,
            last_sync_timestamp: None,
            subscription_url: None,
            sync_source_label: "Clash cache".to_string(),
        }
    }
}

impl fmt::Debug for QuotaInfo {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("QuotaInfo")
            .field("profile_name", &self.profile_name)
            .field("active_node", &self.active_node)
            .field("upload_bytes", &self.upload_bytes)
            .field("download_bytes", &self.download_bytes)
            .field("total_bytes", &self.total_bytes)
            .field("expire_timestamp", &self.expire_timestamp)
            .field("last_sync_timestamp", &self.last_sync_timestamp)
            .field(
                "subscription_url",
                &self.subscription_url.as_ref().map(|_| "<redacted>"),
            )
            .field("sync_source_label", &self.sync_source_label)
            .finish()
    }
}

impl QuotaInfo {
    pub fn used_bytes(&self) -> i64 {
        self.upload_bytes.saturating_add(self.download_bytes)
    }

    pub fn remaining_bytes(&self) -> i64 {
        self.total_bytes.saturating_sub(self.used_bytes()).max(0)
    }

    pub fn remaining_ratio(&self) -> f64 {
        if self.total_bytes <= 0 {
            return 0.0;
        }
        self.remaining_bytes() as f64 / self.total_bytes as f64
    }

    pub fn remaining_gb(&self) -> f64 {
        self.remaining_bytes() as f64 / 1_073_741_824.0
    }

    pub fn total_gb(&self) -> f64 {
        self.total_bytes as f64 / 1_073_741_824.0
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UnifiedRuleItem {
    pub id: String,
    pub pattern: String,
    pub lane: RouteLane,
    pub source: String,
    pub override_id: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DedicatedListenerInfo {
    pub name: String,
    pub port: u16,
    pub proxy: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BypassSummary {
    pub system_bypass_domains: Vec<String>,
    pub tun_excluded_cidrs: Vec<String>,
    pub tun_excluded_raw_cidrs: Vec<String>,
    pub fake_ip_filters: Vec<String>,
    pub dedicated_listeners: Vec<DedicatedListenerInfo>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct ClashConfigSnapshot {
    pub quota: QuotaInfo,
    pub custom_proxy_names: Vec<String>,
    pub dedicated_proxy_names: HashSet<String>,
    pub dedicated_listener_names: HashSet<String>,
    pub unified_rules: Vec<UnifiedRuleItem>,
    pub bypass_summary: BypassSummary,
    pub active_script_path: Option<PathBuf>,
    pub active_script_is_global_fallback: bool,
    pub main_selector_group_name: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SubscriptionUserInfo {
    pub upload_bytes: Option<i64>,
    pub download_bytes: Option<i64>,
    pub total_bytes: i64,
    pub expire_timestamp: Option<i64>,
}

pub fn default_clash_base_dir() -> PathBuf {
    if let Some(appdata) = std::env::var_os("APPDATA") {
        if !appdata.is_empty() {
            return PathBuf::from(appdata).join("io.github.clash-verge-rev.clash-verge-rev");
        }
    }
    if let Some(userprofile) = std::env::var_os("USERPROFILE") {
        if !userprofile.is_empty() {
            return PathBuf::from(userprofile)
                .join("AppData")
                .join("Roaming")
                .join("io.github.clash-verge-rev.clash-verge-rev");
        }
    }
    if let Some(home) = std::env::var_os("HOME") {
        if !home.is_empty() {
            return PathBuf::from(home)
                .join("Library")
                .join("Application Support")
                .join("io.github.clash-verge-rev.clash-verge-rev");
        }
    }
    PathBuf::from("io.github.clash-verge-rev.clash-verge-rev")
}

pub fn default_hud_data_dir() -> PathBuf {
    if let Some(appdata) = std::env::var_os("APPDATA") {
        if !appdata.is_empty() {
            return PathBuf::from(appdata).join("ClashVergeHUD");
        }
    }
    if let Some(userprofile) = std::env::var_os("USERPROFILE") {
        if !userprofile.is_empty() {
            return PathBuf::from(userprofile)
                .join("AppData")
                .join("Roaming")
                .join("ClashVergeHUD");
        }
    }
    if let Some(home) = std::env::var_os("HOME") {
        if !home.is_empty() {
            return PathBuf::from(home).join(".clash-verge-hud");
        }
    }
    PathBuf::from("ClashVergeHUD")
}

pub fn is_preferred_selector_group_name(name: &str) -> bool {
    let lower = name.to_lowercase();
    let ignored = [
        "global",
        "direct",
        "reject",
        "adblock",
        "广告",
        "拦截",
        "国内",
        "domestic",
        "fallback",
        "final",
        "漏网之鱼",
    ];
    if ignored.iter().any(|kw| lower.contains(kw)) {
        return false;
    }
    let preferred = [
        "proxy",
        "select",
        "node",
        "选择",
        "节点",
        "代理",
        "手动",
        "manual",
    ];
    preferred.iter().any(|kw| lower.contains(kw))
}

#[derive(Debug, Clone)]
pub struct ClashConfigReader {
    pub clash_base_dir: PathBuf,
}

impl Default for ClashConfigReader {
    fn default() -> Self {
        Self::new(default_clash_base_dir())
    }
}

impl ClashConfigReader {
    pub fn new(clash_base_dir: PathBuf) -> Self {
        Self { clash_base_dir }
    }

    /// Reads `external-controller-pipe`, optional `external-controller`, and `secret` from
    /// Clash Verge Rev's `clash-verge.yaml` (with `config.yaml` as secondary fallback).
    pub fn read_controller_config(&self) -> ClashControllerConfig {
        let mut cfg = ClashControllerConfig::default();
        for filename in ["clash-verge.yaml", "config.yaml"] {
            let path = self.clash_base_dir.join(filename);
            let Ok(text) = fs::read_to_string(&path) else {
                continue;
            };
            parse_controller_yaml_into(&text, &mut cfg);
            if cfg.pipe_name.is_some() || cfg.tcp_addr.is_some() {
                break;
            }
        }
        cfg
    }

    pub fn load_snapshot(
        &self,
        existing_quota: QuotaInfo,
        configured_dedicated_proxies: &HashSet<String>,
    ) -> ClashConfigSnapshot {
        let profiles_path = self.clash_base_dir.join("profiles.yaml");
        let verge_path = self.clash_base_dir.join("verge.yaml");
        let profiles_dir = self.clash_base_dir.join("profiles");

        let mut quota = existing_quota;
        let mut custom_proxy_names: Vec<String> = Vec::new();
        let dedicated_proxy_names = configured_dedicated_proxies.clone();
        let mut dedicated_listener_names: HashSet<String> = HashSet::new();
        let mut main_selector_group_name = String::new();
        let mut first_non_utility_selected_group = String::new();
        let mut first_non_utility_selected_now = String::new();

        let mut rules_file: Option<String> = None;
        let mut script_file: Option<String> = None;
        let mut merge_file: Option<String> = None;
        let mut proxies_file: Option<String> = None;

        if let Ok(text) = fs::read_to_string(&profiles_path) {
            let lines: Vec<&str> = text.lines().collect();
            let mut current_uid = String::new();
            for line in &lines {
                let t = line.trim();
                if let Some(rest) = t.strip_prefix("current:") {
                    current_uid = clean_yaml_value(rest);
                    break;
                }
            }

            let mut in_target = false;
            let mut item_indent: usize = 0;
            let mut in_extra = false;
            let mut in_option = false;
            let mut in_selected = false;
            let mut selected_group_name = String::new();

            for raw in &lines {
                let trimmed = raw.trim();
                let indent = leading_spaces(raw);

                if let Some(rest) = trimmed.strip_prefix("- uid:") {
                    let uid = clean_yaml_value(rest);
                    in_target = !current_uid.is_empty() && uid == current_uid;
                    item_indent = indent;
                    in_extra = false;
                    in_option = false;
                    in_selected = false;
                    selected_group_name.clear();
                    continue;
                }
                if !in_target {
                    continue;
                }

                // Direct property of the target profile item (2 spaces deeper than `- uid:`)
                if indent >= item_indent + 2 && indent < item_indent + 4 {
                    in_extra = trimmed == "extra:";
                    in_option = trimmed == "option:";
                    in_selected = trimmed == "selected:";
                    if let Some(rest) = trimmed.strip_prefix("name:") {
                        let v = clean_yaml_value(rest);
                        if !v.is_empty() {
                            quota.profile_name = v;
                        }
                    } else if let Some(rest) = trimmed.strip_prefix("url:") {
                        let v = clean_yaml_value(rest);
                        if !v.is_empty() {
                            quota.subscription_url = Some(v);
                        }
                    } else if let Some(rest) = trimmed.strip_prefix("updated:") {
                        if let Ok(ts) = clean_yaml_value(rest).parse::<i64>() {
                            if quota.sync_source_label == "Clash cache"
                                || quota.last_sync_timestamp.is_none()
                            {
                                quota.last_sync_timestamp = Some(ts);
                            }
                        }
                    }
                    continue;
                }

                if in_extra {
                    if let Some(rest) = trimmed.strip_prefix("upload:") {
                        if let Ok(v) = clean_yaml_value(rest).parse::<i64>() {
                            quota.upload_bytes = v;
                        }
                    } else if let Some(rest) = trimmed.strip_prefix("download:") {
                        if let Ok(v) = clean_yaml_value(rest).parse::<i64>() {
                            quota.download_bytes = v;
                        }
                    } else if let Some(rest) = trimmed.strip_prefix("total:") {
                        if let Ok(v) = clean_yaml_value(rest).parse::<i64>() {
                            quota.total_bytes = v;
                        }
                    } else if let Some(rest) = trimmed.strip_prefix("expire:") {
                        if let Ok(ts) = clean_yaml_value(rest).parse::<i64>() {
                            if ts > 0 {
                                quota.expire_timestamp = Some(ts);
                            }
                        }
                    }
                } else if in_selected {
                    if let Some(rest) = trimmed.strip_prefix("- name:") {
                        selected_group_name = clean_yaml_value(rest);
                        if main_selector_group_name.is_empty()
                            && is_preferred_selector_group_name(&selected_group_name)
                        {
                            main_selector_group_name = selected_group_name.clone();
                        } else if first_non_utility_selected_group.is_empty()
                            && !selected_group_name.is_empty()
                            && !selected_group_name.eq_ignore_ascii_case("GLOBAL")
                        {
                            first_non_utility_selected_group = selected_group_name.clone();
                        }
                    } else if let Some(rest) = trimmed.strip_prefix("now:") {
                        let v = clean_yaml_value(rest);
                        if !v.is_empty() {
                            if selected_group_name == main_selector_group_name
                                && (quota.active_node == "…" || quota.active_node.is_empty())
                            {
                                quota.active_node = v;
                            } else if selected_group_name == first_non_utility_selected_group
                                && first_non_utility_selected_now.is_empty()
                            {
                                first_non_utility_selected_now = v;
                            }
                        }
                    }
                } else if in_option {
                    if let Some(rest) = trimmed.strip_prefix("rules:") {
                        let v = append_extension_if_needed(&clean_yaml_value(rest), ".yaml");
                        if !v.is_empty() {
                            rules_file = Some(v);
                        }
                    } else if let Some(rest) = trimmed.strip_prefix("script:") {
                        let v = append_extension_if_needed(&clean_yaml_value(rest), ".js");
                        if !v.is_empty() {
                            script_file = Some(v);
                        }
                    } else if let Some(rest) = trimmed.strip_prefix("merge:") {
                        let v = append_extension_if_needed(&clean_yaml_value(rest), ".yaml");
                        if !v.is_empty() {
                            merge_file = Some(v);
                        }
                    } else if let Some(rest) = trimmed.strip_prefix("proxies:") {
                        let v = append_extension_if_needed(&clean_yaml_value(rest), ".yaml");
                        if !v.is_empty() {
                            proxies_file = Some(v);
                        }
                    }
                }
            }
        }

        if main_selector_group_name.is_empty() {
            main_selector_group_name = first_non_utility_selected_group;
            if (quota.active_node == "…" || quota.active_node.is_empty())
                && !first_non_utility_selected_now.is_empty()
            {
                quota.active_node = first_non_utility_selected_now;
            }
        }

        // Custom proxies from profiles/<proxies_file>
        if let Some(pf) = proxies_file {
            if let Ok(ptxt) = fs::read_to_string(profiles_dir.join(pf)) {
                let mut seen: HashSet<String> = HashSet::new();
                for line in ptxt.lines() {
                    let t = line.trim();
                    if let Some(rest) = t.strip_prefix("- name:") {
                        let n = clean_yaml_value(rest);
                        if !n.is_empty() && seen.insert(n.clone()) {
                            custom_proxy_names.push(n);
                        }
                    }
                }
            }
        }

        let mut collected_rules: Vec<UnifiedRuleItem> = Vec::new();
        let mut bypass = BypassSummary::default();

        // 1) Dedicated listeners from merge file
        if let Some(mf) = merge_file {
            if let Ok(mtxt) = fs::read_to_string(profiles_dir.join(mf)) {
                let mut cur_name = String::new();
                let mut cur_port: u16 = 0;
                for line in mtxt.lines() {
                    let t = line.trim();
                    if let Some(rest) = t.strip_prefix("- name:") {
                        cur_name = clean_yaml_value(rest);
                        cur_port = 0;
                    } else if let Some(rest) = t.strip_prefix("port:") {
                        if let Ok(p) = clean_yaml_value(rest).parse::<u16>() {
                            cur_port = p;
                        }
                    } else if let Some(rest) = t.strip_prefix("proxy:") {
                        let cur_proxy = clean_yaml_value(rest);
                        if !cur_name.is_empty() && cur_port > 0 {
                            bypass.dedicated_listeners.push(DedicatedListenerInfo {
                                name: cur_name.clone(),
                                port: cur_port,
                                proxy: cur_proxy.clone(),
                            });
                            let is_dedicated = dedicated_proxy_names.contains(&cur_proxy);
                            if is_dedicated {
                                dedicated_listener_names.insert(cur_name.clone());
                            }
                            collected_rules.push(UnifiedRuleItem {
                                id: format!("listener-{cur_port}"),
                                pattern: format!("127.0.0.1:{cur_port} ({cur_name})"),
                                lane: if is_dedicated {
                                    RouteLane::Dedicated
                                } else {
                                    RouteLane::Proxy
                                },
                                source: format!("Local Listener → {cur_proxy}"),
                                override_id: None,
                            });
                        }
                    }
                }
            }
        }

        // 2) Custom prepend rules
        if let Some(rf) = rules_file {
            if let Ok(rtxt) = fs::read_to_string(profiles_dir.join(rf)) {
                let mut idx: usize = 0;
                for line in rtxt.lines() {
                    let t = line.trim();
                    let Some(after_dash) = t.strip_prefix("- ") else {
                        continue;
                    };
                    let rule_body = clean_yaml_value(after_dash);
                    if rule_body.ends_with(",REJECT") {
                        continue;
                    }
                    let parts: Vec<&str> = rule_body.split(',').collect();
                    if parts.len() < 3 {
                        continue;
                    }
                    let rule_type = parts[0];
                    let payload = parts[1];
                    let target = parts[2];
                    let lane = if dedicated_proxy_names.contains(target) {
                        RouteLane::Dedicated
                    } else if target.eq_ignore_ascii_case("DIRECT") {
                        RouteLane::Direct
                    } else {
                        RouteLane::Proxy
                    };
                    idx += 1;
                    let pretty_payload = payload
                        .replace('^', "")
                        .replace("[.]", ".")
                        .replace(".*", "*");
                    collected_rules.push(UnifiedRuleItem {
                        id: format!("rule-{idx}"),
                        pattern: pretty_payload,
                        lane,
                        source: format!("Clash Custom Rule · {rule_type}"),
                        override_id: None,
                    });
                }
            }
        }

        // 3) Resolve active enhance script (prefer per-profile script; fallback to global Script.js)
        let mut active_script_path: Option<PathBuf> = None;
        let mut active_script_is_global_fallback = false;
        if let Some(sf) = script_file {
            let candidate = profiles_dir.join(sf);
            if candidate.is_file() {
                active_script_path = Some(candidate);
            }
        }
        if active_script_path.is_none() {
            let global_script = profiles_dir.join("Script.js");
            if global_script.is_file() {
                active_script_path = Some(global_script);
                active_script_is_global_fallback = true;
            }
        }

        // Parse TUN route-exclude & fake-ip-filter from enhance script (privacy-safe summaries)
        if let Some(ref sp) = active_script_path {
            if let Ok(stxt) = fs::read_to_string(sp) {
                parse_script_bypass_hints(&stxt, &mut bypass);
            }
        }

        // 4) system_proxy_bypass from verge.yaml
        if let Ok(vtxt) = fs::read_to_string(&verge_path) {
            for line in vtxt.lines() {
                let t = line.trim();
                if let Some(rest) = t.strip_prefix("system_proxy_bypass:") {
                    let raw = clean_yaml_value(rest);
                    bypass.system_bypass_domains = raw
                        .split([',', ';'])
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(str::to_string)
                        .collect();
                    break;
                }
            }
        }

        if !bypass.tun_excluded_cidrs.is_empty() {
            collected_rules.push(UnifiedRuleItem {
                id: "bypass-tun".to_string(),
                pattern: bypass.tun_excluded_cidrs.join(", "),
                lane: RouteLane::Direct,
                source: "TUN route-exclude-address".to_string(),
                override_id: None,
            });
        }
        if !bypass.system_bypass_domains.is_empty() {
            let preview: Vec<&str> = bypass
                .system_bypass_domains
                .iter()
                .take(5)
                .map(String::as_str)
                .collect();
            let extra = if bypass.system_bypass_domains.len() > 5 {
                format!(" (+{})", bypass.system_bypass_domains.len() - 5)
            } else {
                String::new()
            };
            collected_rules.push(UnifiedRuleItem {
                id: "bypass-sys".to_string(),
                pattern: format!("{}{}", preview.join(", "), extra),
                lane: RouteLane::Direct,
                source: "system_proxy_bypass (verge.yaml)".to_string(),
                override_id: None,
            });
        }

        ClashConfigSnapshot {
            quota,
            custom_proxy_names,
            dedicated_proxy_names,
            dedicated_listener_names,
            unified_rules: collected_rules,
            bypass_summary: bypass,
            active_script_path,
            active_script_is_global_fallback,
            main_selector_group_name,
        }
    }
}

fn parse_controller_yaml_into(text: &str, cfg: &mut ClashControllerConfig) {
    for raw in text.lines() {
        // Only inspect top-level keys (no leading indentation)
        if raw.starts_with(' ') || raw.starts_with('\t') {
            continue;
        }
        let trimmed = raw.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if let Some(rest) = trimmed.strip_prefix("external-controller-pipe:") {
            let v = clean_yaml_value(rest);
            if !v.is_empty() && cfg.pipe_name.is_none() {
                cfg.pipe_name = Some(v);
            }
        } else if let Some(rest) = trimmed.strip_prefix("external-controller:") {
            let v = clean_yaml_value(rest);
            if !v.is_empty() && cfg.tcp_addr.is_none() {
                cfg.tcp_addr = Some(v);
            }
        } else if let Some(rest) = trimmed.strip_prefix("secret:") {
            let v = clean_yaml_value(rest);
            if !v.is_empty() && cfg.secret.is_none() {
                cfg.secret = Some(v);
            }
        }
    }
}

fn parse_script_bypass_hints(script_text: &str, bypass: &mut BypassSummary) {
    static CIDR_RE: OnceLock<Regex> = OnceLock::new();
    static DOMAIN_RE: OnceLock<Regex> = OnceLock::new();

    let cidr_re = CIDR_RE.get_or_init(|| {
        Regex::new(r#""([0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}/[0-9]{1,2})""#)
            .expect("valid CIDR regex")
    });
    let dom_re = DOMAIN_RE.get_or_init(|| {
        Regex::new(r#""([*+a-zA-Z0-9._-]+\.(?:com|cn|local|lan|net|org))""#)
            .expect("valid domain regex")
    });

    let mut custom_host_ip_count: usize = 0;
    for cap in cidr_re.captures_iter(script_text) {
        let Some(m) = cap.get(1) else { continue };
        let cidr = m.as_str();
        if !bypass.tun_excluded_raw_cidrs.iter().any(|c| c == cidr) {
            bypass.tun_excluded_raw_cidrs.push(cidr.to_string());
        }
        if cidr.starts_with("192.168.")
            || cidr.starts_with("10.")
            || cidr.starts_with("172.16.")
        {
            if !bypass
                .tun_excluded_cidrs
                .iter()
                .any(|c| c == "RFC1918 LAN")
            {
                bypass.tun_excluded_cidrs.push("RFC1918 LAN".to_string());
            }
        } else if cidr.ends_with("/32") {
            custom_host_ip_count += 1;
        } else if !bypass.tun_excluded_cidrs.iter().any(|c| c == cidr) {
            bypass.tun_excluded_cidrs.push(cidr.to_string());
        }
    }
    if custom_host_ip_count > 0 {
        bypass
            .tun_excluded_cidrs
            .push(format!("Custom /32 Direct IPs ({custom_host_ip_count})"));
    }

    for cap in dom_re.captures_iter(script_text) {
        let Some(m) = cap.get(1) else { continue };
        let d = m.as_str();
        if !bypass.fake_ip_filters.iter().any(|item| item == d) {
            bypass.fake_ip_filters.push(d.to_string());
        }
    }
}

pub fn parse_subscription_userinfo(header: &str) -> Option<SubscriptionUserInfo> {
    let mut upload: Option<i64> = None;
    let mut download: Option<i64> = None;
    let mut total: Option<i64> = None;
    let mut expire: Option<i64> = None;

    for part in header.split(';') {
        let Some((k, v)) = part.split_once('=') else {
            continue;
        };
        let key = k.trim().to_ascii_lowercase();
        let val_str = v.trim();
        let parsed = val_str
            .parse::<i64>()
            .ok()
            .or_else(|| val_str.parse::<f64>().ok().map(|f| f as i64));
        let Some(num) = parsed else { continue };

        match key.as_str() {
            "upload" => upload = Some(num),
            "download" => download = Some(num),
            "total" => total = Some(num),
            "expire" => {
                if num > 0 {
                    expire = Some(num);
                }
            }
            _ => {}
        }
    }

    let total_bytes = total.filter(|&t| t > 0)?;
    Some(SubscriptionUserInfo {
        upload_bytes: upload,
        download_bytes: download,
        total_bytes,
        expire_timestamp: expire,
    })
}

/// Issues a HEAD request to fetch only the `subscription-userinfo` response header.
/// The URL is consumed in memory and never logged or written to disk.
pub async fn fetch_subscription_userinfo(url_str: &str) -> Option<SubscriptionUserInfo> {
    let trimmed = url_str.trim();
    if trimmed.is_empty() {
        return None;
    }
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(8))
        .build()
        .ok()?;
    let resp = client
        .head(trimmed)
        .header(reqwest::header::USER_AGENT, "clash-verge/v2")
        .send()
        .await
        .ok()?;
    let header_val = resp
        .headers()
        .get("subscription-userinfo")?
        .to_str()
        .ok()?;
    parse_subscription_userinfo(header_val)
}

/// Checks whether an IPv4 address falls inside any CIDR in `cidrs` (used for honest TUN-bypass hints).
pub fn is_ipv4_in_any_cidr(ip: &str, cidrs: &[String]) -> bool {
    let Ok(ip_addr) = ip.trim().parse::<Ipv4Addr>() else {
        return false;
    };
    let ip_val = u32::from(ip_addr);

    for cidr in cidrs {
        let Some((net_str, prefix_str)) = cidr.trim().split_once('/') else {
            continue;
        };
        let Ok(net_addr) = net_str.parse::<Ipv4Addr>() else {
            continue;
        };
        let Ok(prefix) = prefix_str.parse::<u32>() else {
            continue;
        };
        if prefix > 32 {
            continue;
        }
        let mask: u32 = if prefix == 0 {
            0
        } else {
            u32::MAX << (32 - prefix)
        };
        if (ip_val & mask) == (u32::from(net_addr) & mask) {
            return true;
        }
    }
    false
}

pub fn is_loopback_host(raw_host: &str) -> bool {
    let host = raw_host.trim().to_ascii_lowercase();
    if host == "localhost" || host == "::1" {
        return true;
    }
    is_ipv4_in_any_cidr(&host, &["127.0.0.0/8".to_string()])
}

fn leading_spaces(line: &str) -> usize {
    line.bytes().take_while(|&b| b == b' ').count()
}

fn append_extension_if_needed(name: &str, ext: &str) -> String {
    if name.is_empty() || name.ends_with(ext) {
        name.to_string()
    } else {
        format!("{name}{ext}")
    }
}

/// Strips matching YAML quotes and unescapes double-quoted Windows backslash paths
/// (e.g. `"\\\\.\\pipe\\verge-mihomo"` -> `\\.\pipe\verge-mihomo`).
pub fn clean_yaml_value(raw: &str) -> String {
    let s = raw.trim();
    if s.len() >= 2 && s.starts_with('\'') && s.ends_with('\'') {
        return s[1..s.len() - 1].replace("''", "'");
    }
    if s.len() >= 2 && s.starts_with('"') && s.ends_with('"') {
        let inner = &s[1..s.len() - 1];
        let mut out = String::with_capacity(inner.len());
        let mut chars = inner.chars();
        while let Some(ch) = chars.next() {
            if ch == '\\' {
                match chars.next() {
                    Some('\\') => out.push('\\'),
                    Some('"') => out.push('"'),
                    Some('n') => out.push('\n'),
                    Some('r') => out.push('\r'),
                    Some('t') => out.push('\t'),
                    Some(other) => {
                        out.push('\\');
                        out.push(other);
                    }
                    None => out.push('\\'),
                }
            } else {
                out.push(ch);
            }
        }
        return out;
    }
    s.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;
    use std::sync::atomic::{AtomicU64, Ordering};

    static TEST_COUNTER: AtomicU64 = AtomicU64::new(0);

    struct TempDirGuard {
        path: PathBuf,
    }

    impl TempDirGuard {
        fn new(prefix: &str) -> Self {
            let n = TEST_COUNTER.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "cvh-cfg-{prefix}-{}-{n}",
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

    #[test]
    fn reads_windows_named_pipe_and_tcp_secret_from_clash_verge_yaml() {
        let dir = TempDirGuard::new("ctrl");
        // Double-quoted YAML backslash escaping
        fs::write(
            dir.path.join("clash-verge.yaml"),
            "mixed-port: 7897\r\nexternal-controller-pipe: \"\\\\\\\\.\\\\pipe\\\\verge-mihomo\"\r\nexternal-controller: \"127.0.0.1:9097\"\r\nsecret: 'demo-secret-123'\r\n",
        )
        .expect("write clash-verge.yaml");

        let reader = ClashConfigReader::new(dir.path.clone());
        let cfg = reader.read_controller_config();
        assert_eq!(cfg.pipe_name.as_deref(), Some(r"\\.\pipe\verge-mihomo"));
        assert_eq!(cfg.tcp_addr.as_deref(), Some("127.0.0.1:9097"));
        assert_eq!(cfg.secret.as_deref(), Some("demo-secret-123"));

        // Debug output must never leak the secret
        let debug_text = format!("{cfg:?}");
        assert!(!debug_text.contains("demo-secret-123"));
        assert!(debug_text.contains("<redacted>"));

        // Single-quoted and bare pipe syntax also normalize identically
        assert_eq!(
            clean_yaml_value(r"'\\.\pipe\verge-mihomo'"),
            r"\\.\pipe\verge-mihomo"
        );
        assert_eq!(
            clean_yaml_value(r"\\.\pipe\verge-mihomo"),
            r"\\.\pipe\verge-mihomo"
        );
    }

    #[test]
    fn config_reader_falls_back_to_global_script_js_and_redacts_subscription_url() {
        let dir = TempDirGuard::new("fallback");
        let profiles_dir = dir.path.join("profiles");
        fs::create_dir_all(&profiles_dir).expect("create profiles dir");

        let profiles_yaml = "\
current: demo-profile
items:
- uid: Script
  type: script
  file: Script.js
- uid: demo-profile
  type: remote
  name: DemoSub
  url: https://sub.example.com/api/v1/subscribe?token=secret-token
  extra:
    upload: 1073741824
    download: 2147483648
    total: 10737418240
    expire: 1893456000
  selected:
    - name: Proxy
      now: Tokyo-01
";
        fs::write(dir.path.join("profiles.yaml"), profiles_yaml).expect("write profiles.yaml");
        fs::write(
            profiles_dir.join("Script.js"),
            "function main(config) {\n  const x = [\"192.168.0.0/16\", \"203.0.113.10/32\", \"*.corp.example.com\"];\n  return config;\n}\n",
        )
        .expect("write Script.js");
        fs::write(
            dir.path.join("verge.yaml"),
            "system_proxy_bypass: 'localhost;127.0.0.1;*.local'\r\n",
        )
        .expect("write verge.yaml");

        let reader = ClashConfigReader::new(dir.path.clone());
        let snapshot = reader.load_snapshot(QuotaInfo::default(), &HashSet::new());

        assert_eq!(snapshot.quota.profile_name, "DemoSub");
        assert_eq!(snapshot.quota.active_node, "Tokyo-01");
        assert_eq!(snapshot.main_selector_group_name, "Proxy");
        assert!(snapshot.active_script_is_global_fallback);
        assert!(snapshot
            .active_script_path
            .as_ref()
            .is_some_and(|p| p.ends_with(Path::new("profiles").join("Script.js"))));
        assert_eq!(
            snapshot.bypass_summary.tun_excluded_raw_cidrs,
            vec!["192.168.0.0/16", "203.0.113.10/32"]
        );
        assert_eq!(
            snapshot.bypass_summary.system_bypass_domains,
            vec!["localhost", "127.0.0.1", "*.local"]
        );

        // Subscription URL stays strictly in memory: never serialized or printed in Debug
        assert!(snapshot.quota.subscription_url.is_some());
        let serialized = serde_json::to_string(&snapshot.quota).expect("serialize quota");
        assert!(!serialized.contains("secret-token"));
        assert!(!serialized.contains("subscriptionUrl"));
        let debug_quota = format!("{:?}", snapshot.quota);
        assert!(!debug_quota.contains("secret-token"));
    }

    #[test]
    fn subscription_userinfo_and_ipv4_cidr_matching() {
        let parsed = parse_subscription_userinfo(
            "upload=100; download=250.5; total=1000; expire=1893456000",
        )
        .expect("parse valid header");
        assert_eq!(parsed.upload_bytes, Some(100));
        assert_eq!(parsed.download_bytes, Some(250));
        assert_eq!(parsed.total_bytes, 1000);
        assert_eq!(parsed.expire_timestamp, Some(1893456000));
        assert!(parse_subscription_userinfo("upload=10; total=0").is_none());

        let cidrs = vec![
            "192.168.0.0/16".to_string(),
            "203.0.113.10/32".to_string(),
        ];
        assert!(is_ipv4_in_any_cidr("192.168.1.50", &cidrs));
        assert!(is_ipv4_in_any_cidr("203.0.113.10", &cidrs));
        assert!(!is_ipv4_in_any_cidr("8.8.8.8", &cidrs));
        assert!(is_ipv4_in_any_cidr("198.51.100.42", &["0.0.0.0/0".to_string()]));

        assert!(is_loopback_host("localhost"));
        assert!(is_loopback_host("127.0.0.1"));
        assert!(is_loopback_host("::1"));
        assert!(!is_loopback_host("203.0.113.10"));
    }
}
