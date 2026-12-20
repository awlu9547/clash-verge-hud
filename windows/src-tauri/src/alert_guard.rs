use crate::config_reader::{
    default_hud_data_dir, is_ipv4_in_any_cidr, is_loopback_host, QuotaInfo,
};
use crate::contracts::{HudSettings, OverrideMatchType, RouteLane, RuleOverride};
use crate::exit_ip_checker::normalize_valid_ip;
use crate::mihomo_client::MihomoConnection;
use crate::rule_override::{atomic_write_string, RerouteScope, RuleMountStatus, RuleOverrideManager};
use chrono::{Datelike, Days, NaiveDate};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::PathBuf;

// MARK: - Persistent Settings Store

#[derive(Debug, Clone)]
pub struct HudSettingsStore {
    pub file_path: PathBuf,
}

impl Default for HudSettingsStore {
    fn default() -> Self {
        Self::new(default_hud_data_dir())
    }
}

impl HudSettingsStore {
    pub fn new(app_data_dir: PathBuf) -> Self {
        Self {
            file_path: app_data_dir.join("settings.json"),
        }
    }

    pub fn load(&self) -> HudSettings {
        let Ok(raw) = fs::read_to_string(&self.file_path) else {
            return HudSettings::default();
        };
        HudSettings::from_json_str_with_migration(&raw).unwrap_or_default()
    }

    pub fn save(&self, settings: &HudSettings) -> std::io::Result<()> {
        let json = serde_json::to_string_pretty(settings)
            .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
        atomic_write_string(&self.file_path, &json)
    }
}

// MARK: - Connection Classification & Pill Alert Priority

pub struct ConnectionClassifier;

impl ConnectionClassifier {
    pub fn is_inner_relay(connection: &MihomoConnection) -> bool {
        connection
            .metadata
            .conn_type
            .as_deref()
            .is_some_and(|t| t.eq_ignore_ascii_case("Inner"))
    }

    pub fn classify_lane(
        chains: &[String],
        inbound_name: &str,
        dedicated_proxy_names: &HashSet<String>,
        dedicated_listener_names: &HashSet<String>,
        dedicated_enabled: bool,
    ) -> RouteLane {
        if dedicated_enabled
            && (!dedicated_proxy_names.is_empty() || !dedicated_listener_names.is_empty())
            && (dedicated_listener_names.contains(inbound_name)
                || chains.iter().any(|c| dedicated_proxy_names.contains(c)))
        {
            return RouteLane::Dedicated;
        }
        if chains.iter().any(|c| c.eq_ignore_ascii_case("DIRECT")) {
            return RouteLane::Direct;
        }
        RouteLane::Proxy
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum HandleAlertMode {
    None,
    LeakRed,
    IpDriftRed,
    GuardDegradedRed,
    StaticDownRed,
    QuotaAmber,
}

impl HandleAlertMode {
    pub fn is_critical(self) -> bool {
        matches!(
            self,
            Self::LeakRed | Self::IpDriftRed | Self::GuardDegradedRed | Self::StaticDownRed
        )
    }

    /// Strict 5-state pill alert priority:
    /// `leak > ipDrift > guardDegraded > staticDown > quotaAmber > none`.
    pub fn resolve(
        has_active_leak: bool,
        has_persistent_auto_heal_failure: bool,
        is_exit_ip_drifted: bool,
        is_guard_degraded: bool,
        is_static_ip_unhealthy: bool,
        has_amber_warning: bool,
    ) -> Self {
        if has_active_leak || has_persistent_auto_heal_failure {
            return Self::LeakRed;
        }
        if is_exit_ip_drifted {
            return Self::IpDriftRed;
        }
        if is_guard_degraded {
            return Self::GuardDegradedRed;
        }
        if is_static_ip_unhealthy {
            return Self::StaticDownRed;
        }
        if has_amber_warning {
            return Self::QuotaAmber;
        }
        Self::None
    }
}

pub fn compute_guard_degraded(
    enable_dedicated_lane: bool,
    enable_high_risk_guard: bool,
    is_connected: bool,
    mount_status: RuleMountStatus,
    has_completed_initial_check: bool,
) -> bool {
    if !enable_dedicated_lane || !enable_high_risk_guard || !has_completed_initial_check {
        return false;
    }
    !is_connected || mount_status != RuleMountStatus::Ready
}

// MARK: - Universal Region-Aware Proxy Node Sorter

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum ProxyRegion {
    #[serde(rename = "JP")]
    Jp,
    #[serde(rename = "HK")]
    Hk,
    #[serde(rename = "SG")]
    Sg,
    #[serde(rename = "US")]
    Us,
    #[serde(rename = "TW")]
    Tw,
    #[serde(rename = "KR")]
    Kr,
    #[serde(rename = "UK")]
    Uk,
    #[serde(rename = "DE")]
    De,
}

impl ProxyRegion {
    pub const ALL: [Self; 8] = [
        Self::Jp,
        Self::Hk,
        Self::Sg,
        Self::Us,
        Self::Tw,
        Self::Kr,
        Self::Uk,
        Self::De,
    ];
}

pub struct ProxyNodeSorter;

impl ProxyNodeSorter {
    const INFO_KEYWORDS: &'static [&'static str] = &[
        "剩余流量",
        "套餐到期",
        "距离下次重置",
        "过期时间",
        "官网",
        "更新订阅",
        "traffic",
        "expire",
        "remaining",
        "reset",
    ];

    pub fn detect_region(name: &str) -> Option<ProxyRegion> {
        let lower = name.to_lowercase();
        if name.contains("🇯🇵")
            || name.contains("日本")
            || lower.contains("japan")
            || lower.contains("tokyo")
            || lower.contains("osaka")
            || matches_region_code(name, "JP")
        {
            return Some(ProxyRegion::Jp);
        }
        if name.contains("🇭🇰")
            || name.contains("香港")
            || lower.contains("hong kong")
            || lower.contains("hongkong")
            || matches_region_code(name, "HK")
        {
            return Some(ProxyRegion::Hk);
        }
        if name.contains("🇸🇬")
            || name.contains("新加坡")
            || name.contains("狮城")
            || lower.contains("singapore")
            || matches_region_code(name, "SG")
        {
            return Some(ProxyRegion::Sg);
        }
        if name.contains("🇺🇸")
            || name.contains("🇺🇲")
            || name.contains("美国")
            || lower.contains("united states")
            || lower.contains("america")
            || lower.contains("silicon")
            || lower.contains("los angeles")
            || lower.contains("seattle")
            || matches_region_code(name, "US")
        {
            return Some(ProxyRegion::Us);
        }
        if name.contains("🇹🇼")
            || name.contains("台湾")
            || name.contains("台北")
            || lower.contains("taiwan")
            || matches_region_code(name, "TW")
        {
            return Some(ProxyRegion::Tw);
        }
        if name.contains("🇰🇷")
            || name.contains("韩国")
            || lower.contains("korea")
            || lower.contains("seoul")
            || matches_region_code(name, "KR")
        {
            return Some(ProxyRegion::Kr);
        }
        if name.contains("🇬🇧")
            || name.contains("英国")
            || lower.contains("united kingdom")
            || lower.contains("london")
            || matches_region_code(name, "UK")
            || matches_region_code(name, "GB")
        {
            return Some(ProxyRegion::Uk);
        }
        if name.contains("🇩🇪")
            || name.contains("德国")
            || lower.contains("germany")
            || lower.contains("frankfurt")
            || matches_region_code(name, "DE")
        {
            return Some(ProxyRegion::De);
        }
        None
    }

    pub fn is_info_or_meta_node(name: &str) -> bool {
        let lower = name.to_lowercase();
        Self::INFO_KEYWORDS.iter().any(|kw| lower.contains(kw))
    }

    pub fn is_free_node(name: &str) -> bool {
        name.contains("免费") || name.to_lowercase().contains("free")
    }

    pub fn is_download_only_node(name: &str) -> bool {
        let lower = name.to_lowercase();
        name.contains("下载专用") || lower.contains("x0.01") || lower.contains("download")
    }

    pub fn available_regions(raw_names: &[String]) -> Vec<ProxyRegion> {
        let mut present = HashSet::new();
        for name in raw_names {
            if name.eq_ignore_ascii_case("DIRECT")
                || name.eq_ignore_ascii_case("REJECT")
                || Self::is_info_or_meta_node(name)
            {
                continue;
            }
            if let Some(region) = Self::detect_region(name) {
                present.insert(region);
            }
        }
        ProxyRegion::ALL
            .into_iter()
            .filter(|r| present.contains(r))
            .collect()
    }

    pub fn eligible_fastest_candidates(
        raw_names: &[String],
        region: Option<ProxyRegion>,
    ) -> Vec<String> {
        let valid: Vec<String> = raw_names
            .iter()
            .filter(|name| {
                if name.eq_ignore_ascii_case("DIRECT")
                    || name.eq_ignore_ascii_case("REJECT")
                    || Self::is_info_or_meta_node(name)
                {
                    return false;
                }
                if let Some(target_region) = region {
                    Self::detect_region(name) == Some(target_region)
                } else {
                    true
                }
            })
            .cloned()
            .collect();

        let non_free: Vec<String> = valid
            .iter()
            .filter(|n| !Self::is_free_node(n))
            .cloned()
            .collect();
        let prime: Vec<String> = non_free
            .iter()
            .filter(|n| !Self::is_download_only_node(n))
            .cloned()
            .collect();

        if !prime.is_empty() {
            return prime.into_iter().take(24).collect();
        }
        if !non_free.is_empty() {
            return non_free.into_iter().take(24).collect();
        }
        valid.into_iter().take(24).collect()
    }

    pub fn sort_candidate_names(
        raw_names: &[String],
        current_node: &str,
        preferred_region: Option<ProxyRegion>,
    ) -> Vec<String> {
        let filtered: Vec<String> = raw_names
            .iter()
            .filter(|name| {
                if name.eq_ignore_ascii_case("REJECT") {
                    return false;
                }
                if name.eq_ignore_ascii_case("DIRECT") && name.as_str() != current_node {
                    return false;
                }
                if Self::is_info_or_meta_node(name) && name.as_str() != current_node {
                    return false;
                }
                true
            })
            .cloned()
            .collect();

        let mut ordered = if let Some(pref) = preferred_region {
            let mut region_paid = Vec::new();
            let mut region_free = Vec::new();
            let mut others = Vec::new();
            for name in filtered {
                if Self::detect_region(&name) == Some(pref) {
                    if Self::is_free_node(&name) {
                        region_free.push(name);
                    } else {
                        region_paid.push(name);
                    }
                } else {
                    others.push(name);
                }
            }
            region_paid.extend(region_free);
            region_paid.extend(others);
            region_paid
        } else {
            filtered
        };

        if let Some(idx) = ordered.iter().position(|n| n == current_node) {
            if idx >= 5 {
                let cur = ordered.remove(idx);
                ordered.insert(0, cur);
            }
        }
        ordered
    }
}

fn matches_region_code(name: &str, code: &str) -> bool {
    let bytes = name.as_bytes();
    let code_bytes = code.as_bytes();
    if bytes.len() < code_bytes.len() {
        return false;
    }
    for i in 0..=bytes.len() - code_bytes.len() {
        let slice = &bytes[i..i + code_bytes.len()];
        if slice.eq_ignore_ascii_case(code_bytes) {
            let left_ok = i == 0 || !bytes[i - 1].is_ascii_alphabetic();
            let right_idx = i + code_bytes.len();
            let right_ok = right_idx == bytes.len() || !bytes[right_idx].is_ascii_alphabetic();
            if left_ok && right_ok {
                return true;
            }
        }
    }
    false
}

// MARK: - Auto-Pullback Short-Backoff Retry & Verification State Machine

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum AutoPullbackEligibility {
    Allowed,
    PendingVerification,
    InBackoff { remaining_secs: i64 },
    Exhausted,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct AutoPullbackVerificationOutcome {
    pub verified_healed_ids: Vec<String>,
    pub still_leaking_will_retry_ids: Vec<String>,
    pub persistently_failed_ids: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AutoPullbackEntry {
    pub display_label: String,
    pub attempts: u32,
    pub last_attempt_ts: i64,
    pub next_retry_ts: i64,
    pub pending_verification: bool,
    pub is_persistently_failed: bool,
}

#[derive(Debug, Clone)]
pub struct AutoPullbackRetryTracker {
    entries: HashMap<String, AutoPullbackEntry>,
    pub backoff_intervals_secs: Vec<i64>,
    pub max_attempts: u32,
}

impl Default for AutoPullbackRetryTracker {
    fn default() -> Self {
        Self {
            entries: HashMap::new(),
            backoff_intervals_secs: Self::DEFAULT_BACKOFF_SECS.to_vec(),
            max_attempts: Self::DEFAULT_MAX_ATTEMPTS,
        }
    }
}

impl AutoPullbackRetryTracker {
    pub const DEFAULT_BACKOFF_SECS: [i64; 3] = [15, 60, 300];
    pub const DEFAULT_MAX_ATTEMPTS: u32 = 3;

    pub fn entries(&self) -> &HashMap<String, AutoPullbackEntry> {
        &self.entries
    }

    pub fn has_persistent_failures(&self) -> bool {
        self.entries.values().any(|e| e.is_persistently_failed)
    }

    pub fn primary_persistent_failure_label(&self) -> Option<String> {
        self.entries
            .values()
            .filter(|e| e.is_persistently_failed)
            .max_by_key(|e| e.last_attempt_ts)
            .map(|e| e.display_label.clone())
    }

    pub fn eligibility(&self, target_id: &str, now_ts: i64) -> AutoPullbackEligibility {
        let Some(entry) = self.entries.get(target_id) else {
            return AutoPullbackEligibility::Allowed;
        };
        if entry.pending_verification {
            return AutoPullbackEligibility::PendingVerification;
        }
        if entry.is_persistently_failed || entry.attempts >= self.max_attempts {
            return AutoPullbackEligibility::Exhausted;
        }
        let remaining = entry.next_retry_ts - now_ts;
        if remaining > 0 {
            return AutoPullbackEligibility::InBackoff {
                remaining_secs: remaining,
            };
        }
        AutoPullbackEligibility::Allowed
    }

    pub fn record_attempt_started(&mut self, target_id: &str, display_label: &str, now_ts: i64) {
        let next_attempts = self
            .entries
            .get(target_id)
            .map(|e| e.attempts)
            .unwrap_or(0)
            + 1;
        let idx = (next_attempts.saturating_sub(1) as usize)
            .min(self.backoff_intervals_secs.len().saturating_sub(1));
        let backoff = self
            .backoff_intervals_secs
            .get(idx)
            .copied()
            .unwrap_or(15);
        self.entries.insert(
            target_id.to_string(),
            AutoPullbackEntry {
                display_label: display_label.to_string(),
                attempts: next_attempts,
                last_attempt_ts: now_ts,
                next_retry_ts: now_ts + backoff,
                pending_verification: false,
                is_persistently_failed: false,
            },
        );
    }

    pub fn mark_pending_verification(&mut self, target_id: &str) {
        if let Some(entry) = self.entries.get_mut(target_id) {
            entry.pending_verification = true;
        }
    }

    pub fn mark_commit_failed(&mut self, target_id: &str) -> bool {
        let Some(entry) = self.entries.get_mut(target_id) else {
            return false;
        };
        entry.pending_verification = false;
        if entry.attempts >= self.max_attempts {
            entry.is_persistently_failed = true;
        }
        entry.is_persistently_failed
    }

    /// Verifies targets that finished an auto-pullback commit against the live leaking set
    /// observed on the subsequent `/connections` poll.
    pub fn verify_pending(
        &mut self,
        active_leaking_target_ids: &HashSet<String>,
        now_ts: i64,
    ) -> AutoPullbackVerificationOutcome {
        let mut outcome = AutoPullbackVerificationOutcome::default();
        let mut pending_ids: Vec<String> = self
            .entries
            .iter()
            .filter_map(|(k, v)| v.pending_verification.then(|| k.clone()))
            .collect();
        pending_ids.sort();

        for id in pending_ids {
            let still_leaking = active_leaking_target_ids.contains(&id);
            if still_leaking {
                if let Some(entry) = self.entries.get_mut(&id) {
                    entry.pending_verification = false;
                    if entry.attempts >= self.max_attempts {
                        entry.is_persistently_failed = true;
                        outcome.persistently_failed_ids.push(id);
                    } else {
                        outcome.still_leaking_will_retry_ids.push(id);
                    }
                }
            } else {
                self.entries.remove(&id);
                outcome.verified_healed_ids.push(id);
            }
        }

        if self.entries.len() > 48 {
            self.entries.retain(|_, e| {
                e.is_persistently_failed
                    || e.pending_verification
                    || (now_ts - e.last_attempt_ts) < 1800
            });
        }
        outcome
    }

    pub fn clear(&mut self, target_id: &str) {
        self.entries.remove(target_id);
    }

    pub fn clear_all(&mut self) {
        self.entries.clear();
    }
}

// MARK: - Dedicated Proxy 2-Strike Health Tracker (Zero False Alarm on Single Jitter)

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StaticIpHealthCheckOutcome {
    pub is_unhealthy: bool,
    pub latest_latency_ms: Option<i32>,
    pub should_retry_soon: bool,
    pub should_notify_outage: bool,
}

#[derive(Debug, Clone)]
pub struct StaticIpHealthTracker {
    consecutive_failures: u32,
    is_unhealthy: bool,
    latest_latency_ms: Option<i32>,
    last_outage_notification_ts: Option<i64>,
    pub outage_notification_cooldown_secs: i64,
}

impl Default for StaticIpHealthTracker {
    fn default() -> Self {
        Self {
            consecutive_failures: 0,
            is_unhealthy: false,
            latest_latency_ms: None,
            last_outage_notification_ts: None,
            outage_notification_cooldown_secs: 1800,
        }
    }
}

impl StaticIpHealthTracker {
    pub fn consecutive_failures(&self) -> u32 {
        self.consecutive_failures
    }

    pub fn is_unhealthy(&self) -> bool {
        self.is_unhealthy
    }

    pub fn latest_latency_ms(&self) -> Option<i32> {
        self.latest_latency_ms
    }

    pub fn reset(&mut self) {
        self.consecutive_failures = 0;
        self.is_unhealthy = false;
        self.latest_latency_ms = None;
    }

    pub fn clear_failure_streak(&mut self) {
        self.consecutive_failures = 0;
    }

    pub fn record_probe(
        &mut self,
        delay_ms: Option<i32>,
        now_ts: i64,
    ) -> StaticIpHealthCheckOutcome {
        if let Some(ms) = delay_ms {
            if ms > 0 {
                self.consecutive_failures = 0;
                self.is_unhealthy = false;
                self.latest_latency_ms = Some(ms);
                return StaticIpHealthCheckOutcome {
                    is_unhealthy: false,
                    latest_latency_ms: Some(ms),
                    should_retry_soon: false,
                    should_notify_outage: false,
                };
            }
        }

        self.consecutive_failures += 1;
        if self.consecutive_failures == 1 {
            return StaticIpHealthCheckOutcome {
                is_unhealthy: self.is_unhealthy,
                latest_latency_ms: self.latest_latency_ms,
                should_retry_soon: true,
                should_notify_outage: false,
            };
        }

        self.is_unhealthy = true;
        self.latest_latency_ms = Some(-1);
        let should_notify = match self.last_outage_notification_ts {
            Some(last) => (now_ts - last) >= self.outage_notification_cooldown_secs,
            None => true,
        };
        if should_notify {
            self.last_outage_notification_ts = Some(now_ts);
        }
        StaticIpHealthCheckOutcome {
            is_unhealthy: true,
            latest_latency_ms: Some(-1),
            should_retry_soon: false,
            should_notify_outage: should_notify,
        }
    }
}

// MARK: - Triple Active Alert Guard Engine

#[derive(Debug, Clone, PartialEq)]
pub enum AlertEventKind {
    HighRiskLeak {
        app_name: String,
        host: String,
        exit_node: String,
    },
    LowQuota {
        remaining_gb: f64,
        remaining_percent: i32,
    },
    ExpiringSoon {
        days_remaining: i64,
    },
    ProxyTrafficSpike {
        app_name: String,
        bytes_in_window: i64,
    },
    StaticIpExpiringSoon {
        days_remaining: i64,
        expire_date_text: String,
    },
    StaticIpExpired {
        expire_date_text: String,
    },
}

#[derive(Debug, Clone, PartialEq)]
pub struct AlertEvent {
    pub kind: AlertEventKind,
    pub title: String,
    pub body: String,
    pub is_critical: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StaticIpExpiryStatus {
    pub cycle_start_iso: String,
    pub cycle_end_iso: String,
    pub end_date_short_text: String,
    pub days_remaining: i64,
    pub is_warning_soon: bool,
    pub is_expired: bool,
    pub needs_alive_probe_for_rollover: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QuotaGuardStatus {
    pub is_low_quota: bool,
    pub is_expiring_soon: bool,
    pub days_until_expiry: Option<i64>,
    pub static_ip_status: Option<StaticIpExpiryStatus>,
}

impl QuotaGuardStatus {
    pub fn has_warning(&self) -> bool {
        self.is_low_quota
            || self.is_expiring_soon
            || self
                .static_ip_status
                .as_ref()
                .is_some_and(|s| s.is_warning_soon || s.is_expired)
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProxyConnectionSample {
    pub id: String,
    pub base_app_name: String,
    pub host: String,
    pub process_path: String,
    pub raw_process: String,
    pub lane: RouteLane,
    pub is_rejected: bool,
    pub exit_node: String,
    pub total_bytes: i64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct AlertEvaluationResult {
    pub events: Vec<AlertEvent>,
    pub leaking_connection_ids: HashSet<String>,
    pub spiking_app_bytes: HashMap<String, i64>,
    pub quota_status: QuotaGuardStatus,
}

#[derive(Debug, Clone, Default)]
pub struct AutoPullbackBatchResolution {
    pub candidate_by_connection_id: HashMap<String, RuleOverride>,
    pub blocked_reason_by_connection_id: HashMap<String, String>,
}

#[derive(Debug, Clone)]
struct TimeBucket {
    epoch_second: i64,
    bytes: i64,
}

pub const PUBLIC_DOMAIN_SUFFIXES: &[&str] = &[
    "co.jp",
    "ne.jp",
    "or.jp",
    "ac.jp",
    "go.jp",
    "com.cn",
    "net.cn",
    "org.cn",
    "gov.cn",
    "edu.cn",
    "co.uk",
    "org.uk",
    "ac.uk",
    "gov.uk",
    "com.au",
    "net.au",
    "org.au",
    "com.hk",
    "com.tw",
    "com.sg",
    "co.kr",
    "com.br",
    "com.in",
    "com.mx",
    "com.nz",
    "cloud.goog",
    "appspot.com",
    "cloudfront.net",
    "amazonaws.com",
    "azureedge.net",
    "azurefd.net",
    "github.io",
    "pages.dev",
    "workers.dev",
    "vercel.app",
    "netlify.app",
];

const GENERIC_SHARED_RUNTIMES: &[&str] = &[
    "python",
    "python3",
    "node",
    "nodejs",
    "curl",
    "wget",
    "bash",
    "zsh",
    "sh",
    "cmd",
    "powershell",
    "pwsh",
    "ruby",
    "java",
    "javaw",
    "go",
    "git",
    "ssh",
    "uv",
    "deno",
    "bun",
    "perl",
    "php",
    "osascript",
    "swift",
];

#[derive(Debug, Clone)]
pub struct AlertGuardEngine {
    pub settings: HudSettings,
    pub leak_cooldown_secs: i64,
    pub quota_cooldown_secs: i64,
    pub spike_cooldown_secs: i64,
    has_recorded_initial_baseline: bool,
    last_bytes_by_conn_id: HashMap<String, i64>,
    last_seen_by_conn_id: HashMap<String, i64>,
    app_buckets: HashMap<String, Vec<TimeBucket>>,
    cooldown_until_by_key: HashMap<String, i64>,
}

impl Default for AlertGuardEngine {
    fn default() -> Self {
        Self::new(HudSettings::default())
    }
}

impl AlertGuardEngine {
    pub fn new(settings: HudSettings) -> Self {
        Self {
            settings,
            leak_cooldown_secs: 600,
            quota_cooldown_secs: 21_600,
            spike_cooldown_secs: 900,
            has_recorded_initial_baseline: false,
            last_bytes_by_conn_id: HashMap::new(),
            last_seen_by_conn_id: HashMap::new(),
            app_buckets: HashMap::new(),
            cooldown_until_by_key: HashMap::new(),
        }
    }

    pub fn update_settings(&mut self, next: HudSettings) {
        let quota_changed = next.low_quota_percent_threshold
            != self.settings.low_quota_percent_threshold
            || (next.low_quota_gb_threshold - self.settings.low_quota_gb_threshold).abs()
                > f64::EPSILON
            || next.expiry_warning_days != self.settings.expiry_warning_days
            || next.static_ip_cycle_start_iso != self.settings.static_ip_cycle_start_iso
            || next.static_ip_cycle_days != self.settings.static_ip_cycle_days
            || next.static_ip_warning_days != self.settings.static_ip_warning_days
            || next.enable_static_ip_expiry_alert != self.settings.enable_static_ip_expiry_alert
            || next.enable_dedicated_lane != self.settings.enable_dedicated_lane;

        let spike_changed = next.spike_threshold_mb != self.settings.spike_threshold_mb
            || next.spike_window_seconds != self.settings.spike_window_seconds;

        let guard_changed = next.high_risk_keywords != self.settings.high_risk_keywords
            || next.enable_dedicated_lane != self.settings.enable_dedicated_lane
            || (next.enable_high_risk_guard && !self.settings.enable_high_risk_guard);

        self.settings = next;

        if quota_changed {
            self.cooldown_until_by_key.remove("quota|low");
            self.cooldown_until_by_key.remove("quota|expire");
            self.cooldown_until_by_key.remove("staticip|expire");
        }
        if spike_changed {
            self.cooldown_until_by_key
                .retain(|k, _| !k.starts_with("spike|"));
        }
        if guard_changed {
            self.cooldown_until_by_key
                .retain(|k, _| !k.starts_with("leak|"));
        }
    }

    pub fn clear_leak_cooldown(&mut self, app_name: &str, host: &str) {
        let key = format!("leak|{app_name}|{}", host.to_ascii_lowercase());
        self.cooldown_until_by_key.remove(&key);
    }

    /// Returns the most specific high-risk parent domain from the user's watchlist that safely
    /// covers `host` for automatic `DOMAIN-SUFFIX` escalation. Never returns public suffixes,
    /// single-label TLDs, app bundle names (`.app`), or raw IP literals.
    pub fn safe_high_risk_parent_domain(host: &str, keywords: &[String]) -> Option<String> {
        let h = host.trim().to_ascii_lowercase();
        if h.is_empty() || normalize_valid_ip(&h).is_some() {
            return None;
        }

        let mut best_match: Option<String> = None;
        for raw_kw in keywords {
            let kw = HudSettings::normalize_keyword(raw_kw);
            if kw.is_empty() || kw.contains('/') || kw.ends_with(".app") || !kw.contains('.') {
                continue;
            }
            let labels: Vec<&str> = kw.split('.').collect();
            if labels.len() < 2
                || labels.iter().any(|l| l.is_empty())
                || PUBLIC_DOMAIN_SUFFIXES.contains(&kw.as_str())
            {
                continue;
            }
            if h == kw || h.ends_with(&format!(".{kw}")) {
                match &best_match {
                    Some(current) if kw.len() <= current.len() => {}
                    _ => best_match = Some(kw),
                }
            }
        }
        best_match
    }

    /// Selects active leaking connection IDs that should be immediately terminated (Fail-Closed)
    /// because they are not being atomically pulled back in the current tick.
    pub fn select_strict_kill_connection_ids(
        leaking_connection_ids: &HashSet<String>,
        scheduled_auto_pullback_connection_ids: &HashSet<String>,
        guard_active: bool,
        strict_kill_enabled: bool,
    ) -> Vec<String> {
        if !guard_active || !strict_kill_enabled || leaking_connection_ids.is_empty() {
            return Vec::new();
        }
        let mut ids: Vec<String> = leaking_connection_ids
            .difference(scheduled_auto_pullback_connection_ids)
            .cloned()
            .collect();
        ids.sort();
        ids
    }

    /// Strict exact/subdomain match used before silently auto-writing a permanent Dedicated rule.
    pub fn is_strict_high_risk_domain(host: &str, keywords: &[String]) -> bool {
        let h = host.trim().to_ascii_lowercase();
        if h.is_empty() {
            return false;
        }
        for raw_kw in keywords {
            let kw = HudSettings::normalize_keyword(raw_kw);
            if kw.is_empty() || kw.contains('/') {
                continue;
            }
            if kw.contains('.') {
                if h == kw || h.ends_with(&format!(".{kw}")) {
                    return true;
                }
            } else if kw.contains('-') {
                let first_label = h.split('.').next().unwrap_or("");
                if first_label == kw
                    || first_label.ends_with(&format!("-{kw}"))
                    || first_label.starts_with(&format!("{kw}-"))
                {
                    return true;
                }
            }
        }
        false
    }

    /// Safe process check for automatic app pullback: allows dedicated `.app` bundles and
    /// dedicated AI binaries (`.exe` / bare process) while blocking generic shared runtimes
    /// like `python3`/`node`/`powershell`.
    pub fn is_safe_auto_app_process(
        raw_process: &str,
        process_path: &str,
        keywords: &[String],
    ) -> bool {
        let pp = normalize_path_separators(process_path.trim()).to_ascii_lowercase();
        if pp.contains(".app/") || pp.ends_with(".app") {
            return true;
        }
        let rp = raw_process.trim().to_ascii_lowercase();
        if rp.is_empty() {
            return false;
        }
        let rp_bare = rp.strip_suffix(".exe").unwrap_or(&rp);
        if GENERIC_SHARED_RUNTIMES.contains(&rp_bare)
            || rp_bare.starts_with("python3.")
            || rp_bare.starts_with("python2.")
        {
            return false;
        }
        for raw_kw in keywords {
            let kw = HudSettings::normalize_keyword(raw_kw);
            if kw.is_empty() {
                continue;
            }
            if let Some(bare) = kw.strip_suffix(".app").or_else(|| kw.strip_suffix(".exe")) {
                if !bare.is_empty() && rp_bare == bare {
                    return true;
                }
            } else if kw.contains('/') {
                if pp.contains(&kw) {
                    return true;
                }
            } else if !kw.contains('.')
                && (rp_bare == kw
                    || pp.contains(&format!("/{kw}/"))
                    || pp.contains(&format!("/.{kw}/")))
            {
                return true;
            }
        }
        false
    }

    pub fn is_high_risk_target(
        host: &str,
        process_path: &str,
        raw_process: &str,
        keywords: &[String],
    ) -> bool {
        let h = host.to_ascii_lowercase();
        let pp = normalize_path_separators(process_path).to_ascii_lowercase();
        let rp = raw_process.to_ascii_lowercase();
        let rp_bare = rp.strip_suffix(".exe").unwrap_or(&rp);

        for raw_kw in keywords {
            let kw = HudSettings::normalize_keyword(raw_kw);
            if kw.is_empty() {
                continue;
            }

            if let Some(bare_app) = kw.strip_suffix(".app").or_else(|| kw.strip_suffix(".exe")) {
                if pp.contains(&format!("/{kw}/"))
                    || pp.ends_with(&format!("/{kw}"))
                    || (!bare_app.is_empty()
                        && (rp_bare == bare_app || pp.ends_with(&format!("/{bare_app}.exe"))))
                    || h == kw
                    || h.ends_with(&format!(".{kw}"))
                {
                    return true;
                }
            } else if kw.contains('/') {
                if pp.contains(&kw) {
                    return true;
                }
            } else if kw.contains('.') {
                if h == kw || h.ends_with(&format!(".{kw}")) || h.contains(&kw) {
                    return true;
                }
            } else if rp_bare == kw
                || pp.contains(&format!("/{kw}/"))
                || pp.contains(&format!("/.{kw}/"))
                || pp.contains(&format!("/{kw}.app/"))
                || pp.contains(&kw)
                || h == kw
                || h.starts_with(&format!("{kw}."))
                || h.contains(&format!(".{kw}."))
                || (kw.contains('-') && h.contains(&kw))
            {
                return true;
            }
        }
        false
    }

    /// Sanitizes user-entered guard keywords so full URLs with query tokens/credentials are
    /// never persisted into `settings.json`.
    pub fn sanitize_high_risk_keyword(raw: &str) -> Option<String> {
        let trimmed = HudSettings::normalize_keyword(raw);
        if trimmed.is_empty() {
            return None;
        }
        if trimmed.contains("://")
            || trimmed.contains('?')
            || trimmed.contains('#')
            || trimmed.contains('@')
        {
            return extract_queryable_host(&trimmed);
        }
        Some(trimmed)
    }

    /// Resolves a tick's leaking connections into deduplicated `RuleOverride` candidates.
    /// Automatically upgrades to `DOMAIN-SUFFIX,<parent>` when >= 2 distinct subdomains under
    /// a whitelisted, non-public-suffix high-risk parent domain have been observed leaking.
    pub fn resolve_auto_pullback_batch(
        samples: &[ProxyConnectionSample],
        keywords: &[String],
        tun_excluded_raw_cidrs: &[String],
        current_overrides: &[RuleOverride],
        observed_subdomains_by_parent: &mut HashMap<String, HashSet<String>>,
        now_iso: Option<&str>,
    ) -> AutoPullbackBatchResolution {
        let mut result = AutoPullbackBatchResolution::default();
        if samples.is_empty() {
            return result;
        }

        // Pass 1: Seed observed subdomains from existing dedicated exact-domain overrides + current leaks.
        for sample in samples {
            if is_ipv4_in_any_cidr(&sample.host, tun_excluded_raw_cidrs)
                || is_loopback_host(&sample.host)
            {
                continue;
            }
            let matched_by_process =
                Self::is_high_risk_target("", &sample.process_path, &sample.raw_process, keywords);
            let safe_for_app_rule =
                Self::is_safe_auto_app_process(&sample.raw_process, &sample.process_path, keywords);
            if matched_by_process && safe_for_app_rule {
                continue;
            }
            if let Some(parent) = Self::safe_high_risk_parent_domain(&sample.host, keywords) {
                let entry = observed_subdomains_by_parent
                    .entry(parent.clone())
                    .or_default();
                let dotted = format!(".{parent}");
                for existing in current_overrides {
                    if existing.lane == RouteLane::Dedicated
                        && existing.match_type == OverrideMatchType::Domain
                    {
                        let h = existing.value.to_ascii_lowercase();
                        if h == parent || h.ends_with(&dotted) {
                            entry.insert(h);
                        }
                    }
                }
                entry.insert(sample.host.trim().to_ascii_lowercase());
            }
        }

        let existing_dedicated_suffixes: HashSet<String> = current_overrides
            .iter()
            .filter(|r| {
                r.lane == RouteLane::Dedicated && r.match_type == OverrideMatchType::DomainSuffix
            })
            .map(|r| r.value.to_ascii_lowercase())
            .collect();

        for sample in samples {
            if is_ipv4_in_any_cidr(&sample.host, tun_excluded_raw_cidrs)
                || is_loopback_host(&sample.host)
            {
                result.blocked_reason_by_connection_id.insert(
                    sample.id.clone(),
                    "Address bypasses Clash rule engine".to_string(),
                );
                continue;
            }

            let matched_by_process =
                Self::is_high_risk_target("", &sample.process_path, &sample.raw_process, keywords);
            let safe_for_app_rule =
                Self::is_safe_auto_app_process(&sample.raw_process, &sample.process_path, keywords);

            let built = if matched_by_process && safe_for_app_rule {
                RuleOverrideManager::build_rule_override(
                    RerouteScope::App,
                    &sample.host,
                    &sample.raw_process,
                    &sample.process_path,
                    &sample.base_app_name,
                    RouteLane::Dedicated,
                    now_iso,
                )
            } else if Self::is_strict_high_risk_domain(&sample.host, keywords) {
                let upgrade_parent =
                    Self::safe_high_risk_parent_domain(&sample.host, keywords).filter(|parent| {
                        existing_dedicated_suffixes.contains(parent)
                            || observed_subdomains_by_parent
                                .get(parent)
                                .is_some_and(|s| s.len() >= 2)
                    });
                if let Some(parent) = upgrade_parent {
                    RuleOverrideManager::build_domain_suffix_override(
                        &parent,
                        RouteLane::Dedicated,
                        now_iso,
                    )
                } else {
                    RuleOverrideManager::build_rule_override(
                        RerouteScope::Domain,
                        &sample.host,
                        &sample.raw_process,
                        &sample.process_path,
                        &sample.base_app_name,
                        RouteLane::Dedicated,
                        now_iso,
                    )
                }
            } else {
                result.blocked_reason_by_connection_id.insert(
                    sample.id.clone(),
                    "Generic runtime or fuzzy keyword; confirm manually".to_string(),
                );
                continue;
            };

            match built {
                Ok(candidate) => {
                    result
                        .candidate_by_connection_id
                        .insert(sample.id.clone(), candidate);
                }
                Err(_) => {
                    result.blocked_reason_by_connection_id.insert(
                        sample.id.clone(),
                        "Missing process or domain identity".to_string(),
                    );
                }
            }
        }

        result
    }

    // MARK: - Dedicated Proxy Cycle & Auto-Rollover Helpers

    pub fn parse_iso_date(iso: &str) -> Option<NaiveDate> {
        let parts: Vec<&str> = iso.trim().split('-').collect();
        if parts.len() != 3 {
            return None;
        }
        let y: i32 = parts[0].parse().ok()?;
        let m: u32 = parts[1].parse().ok()?;
        let d: u32 = parts[2].parse().ok()?;
        if !(2020..=2100).contains(&y) {
            return None;
        }
        NaiveDate::from_ymd_opt(y, m, d)
    }

    pub fn format_iso_date(date: NaiveDate) -> String {
        format!("{:04}-{:02}-{:02}", date.year(), date.month(), date.day())
    }

    pub fn format_short_month_day(date: NaiveDate) -> String {
        format!("{:02}-{:02}", date.month(), date.day())
    }

    pub fn compute_static_ip_status(
        settings: &HudSettings,
        today: NaiveDate,
    ) -> Option<StaticIpExpiryStatus> {
        if !settings.enable_dedicated_lane {
            return None;
        }
        let start_date = Self::parse_iso_date(&settings.static_ip_cycle_start_iso)?;
        let cycle_days = u64::from(settings.static_ip_cycle_days.max(1));
        let end_date = start_date.checked_add_days(Days::new(cycle_days))?;

        let days_left = end_date.signed_duration_since(today).num_days();
        let is_expired = today >= end_date;
        let warning_days = i64::from(settings.static_ip_warning_days.max(1));
        let is_warning_soon =
            settings.enable_static_ip_expiry_alert && !is_expired && days_left <= warning_days;
        let needs_probe = settings.enable_static_ip_expiry_alert
            && settings.static_ip_auto_rollover_if_alive
            && is_expired;

        Some(StaticIpExpiryStatus {
            cycle_start_iso: Self::format_iso_date(start_date),
            cycle_end_iso: Self::format_iso_date(end_date),
            end_date_short_text: Self::format_short_month_day(end_date),
            days_remaining: days_left,
            is_warning_soon,
            is_expired: settings.enable_static_ip_expiry_alert && is_expired,
            needs_alive_probe_for_rollover: needs_probe,
        })
    }

    /// Advances the cycle start date in exact `cycle_days` increments so the new cycle end is
    /// strictly after `today`.
    pub fn rolled_over_cycle_start_iso(
        current_start_iso: &str,
        cycle_days: u32,
        today: NaiveDate,
    ) -> Option<String> {
        let start = Self::parse_iso_date(current_start_iso)?;
        let step = i64::from(cycle_days.max(1));
        let elapsed = today.signed_duration_since(start).num_days();
        if elapsed < step {
            return Some(Self::format_iso_date(start));
        }
        let cycles_to_advance = elapsed / step;
        let advance_days = u64::try_from(cycles_to_advance.checked_mul(step)?).ok()?;
        let mut next_start = start.checked_add_days(Days::new(advance_days))?;
        let step_days = Days::new(u64::from(cycle_days.max(1)));
        while let Some(end) = next_start.checked_add_days(step_days) {
            if end <= today {
                next_start = end;
            } else {
                break;
            }
        }
        Some(Self::format_iso_date(next_start))
    }

    // MARK: - Live Tick Evaluation

    fn dedicated_label(&self) -> String {
        let trimmed = self.settings.dedicated_lane_label.trim();
        if trimmed.is_empty() {
            RouteLane::Dedicated.title_en().to_string()
        } else {
            trimmed.to_string()
        }
    }

    pub fn evaluate(
        &mut self,
        connections: &[ProxyConnectionSample],
        quota: &QuotaInfo,
        now_ts: i64,
        today: NaiveDate,
    ) -> AlertEvaluationResult {
        let mut events: Vec<AlertEvent> = Vec::new();
        let mut leaking_ids: HashSet<String> = HashSet::new();

        // 1) High-Risk AI Route Leak Guard (active only when Dedicated Lane + Guard are enabled)
        let guard_active =
            self.settings.enable_dedicated_lane && self.settings.enable_high_risk_guard;
        let ded_label = self.dedicated_label();
        let leak_cooldown = self.leak_cooldown_secs;

        for sample in connections {
            let is_leak = guard_active
                && !sample.is_rejected
                && sample.lane != RouteLane::Dedicated
                && Self::is_high_risk_target(
                    &sample.host,
                    &sample.process_path,
                    &sample.raw_process,
                    &self.settings.high_risk_keywords,
                );
            if is_leak {
                leaking_ids.insert(sample.id.clone());
                let key = format!(
                    "leak|{}|{}",
                    sample.base_app_name,
                    sample.host.to_ascii_lowercase()
                );
                if self.should_fire(&key, now_ts, leak_cooldown) {
                    events.push(AlertEvent {
                        kind: AlertEventKind::HighRiskLeak {
                            app_name: sample.base_app_name.clone(),
                            host: sample.host.clone(),
                            exit_node: sample.exit_node.clone(),
                        },
                        title: "AI Route Leak Alert".to_string(),
                        body: format!(
                            "{} accessed {} via {} instead of {}.",
                            sample.base_app_name, sample.host, sample.exit_node, ded_label
                        ),
                        is_critical: true,
                    });
                }
            }
        }

        // 2) Rolling 5-Minute Proxy Traffic Spike Guard
        let spiking_app_bytes = self.record_traffic_and_detect_spikes(connections, now_ts, &mut events);

        // 3) Low Quota (< pct% OR < GB), Subscription Expiry & Static IP 30-Day Cycle Guard
        let quota_status = self.evaluate_quota(quota, now_ts, today, &mut events);

        AlertEvaluationResult {
            events,
            leaking_connection_ids: leaking_ids,
            spiking_app_bytes,
            quota_status,
        }
    }

    pub fn evaluate_quota_only(
        &mut self,
        quota: &QuotaInfo,
        now_ts: i64,
        today: NaiveDate,
    ) -> (QuotaGuardStatus, Vec<AlertEvent>) {
        let mut events = Vec::new();
        let status = self.evaluate_quota(quota, now_ts, today, &mut events);
        (status, events)
    }

    fn record_traffic_and_detect_spikes(
        &mut self,
        connections: &[ProxyConnectionSample],
        now_ts: i64,
        emitted_events: &mut Vec<AlertEvent>,
    ) -> HashMap<String, i64> {
        let window_sec = i64::from(self.settings.spike_window_seconds.max(30));
        let cutoff_sec = now_ts - window_sec;

        if !self.has_recorded_initial_baseline {
            self.has_recorded_initial_baseline = true;
            for sample in connections {
                self.last_bytes_by_conn_id
                    .insert(sample.id.clone(), sample.total_bytes.max(0));
                self.last_seen_by_conn_id.insert(sample.id.clone(), now_ts);
            }
            return HashMap::new();
        }

        for sample in connections {
            let current_bytes = sample.total_bytes.max(0);
            let prev_bytes = self
                .last_bytes_by_conn_id
                .get(&sample.id)
                .copied()
                .unwrap_or(0);
            let delta = (current_bytes - prev_bytes).max(0);
            self.last_bytes_by_conn_id
                .insert(sample.id.clone(), prev_bytes.max(current_bytes));
            self.last_seen_by_conn_id.insert(sample.id.clone(), now_ts);

            if delta > 0 && sample.lane != RouteLane::Direct && !sample.is_rejected {
                let buckets = self
                    .app_buckets
                    .entry(sample.base_app_name.clone())
                    .or_default();
                if let Some(last) = buckets.last_mut().filter(|b| b.epoch_second == now_ts) {
                    last.bytes = last.bytes.saturating_add(delta);
                } else {
                    buckets.push(TimeBucket {
                        epoch_second: now_ts,
                        bytes: delta,
                    });
                }
            }
        }

        // Prune stale connection byte watermarks (>10 min inactive)
        let stale_ids: Vec<String> = self
            .last_seen_by_conn_id
            .iter()
            .filter_map(|(id, &seen)| ((now_ts - seen) > 600).then(|| id.clone()))
            .collect();
        for id in stale_ids {
            self.last_seen_by_conn_id.remove(&id);
            self.last_bytes_by_conn_id.remove(&id);
        }

        let threshold_bytes = i64::from(self.settings.spike_threshold_mb.max(1)) * 1_048_576;
        let enable_spike = self.settings.enable_spike_alert;
        let window_min = (self.settings.spike_window_seconds / 60).max(1);
        let spike_cooldown = self.spike_cooldown_secs;

        let mut spiking: HashMap<String, i64> = HashMap::new();
        let mut app_names: Vec<String> = self.app_buckets.keys().cloned().collect();
        app_names.sort();

        for app in app_names {
            let is_empty = match self.app_buckets.get_mut(&app) {
                Some(buckets) => {
                    buckets.retain(|b| b.epoch_second > cutoff_sec);
                    buckets.is_empty()
                }
                None => continue,
            };
            if is_empty {
                self.app_buckets.remove(&app);
                continue;
            }
            let active_total = self
                .app_buckets
                .get(&app)
                .map(|buckets| buckets.iter().fold(0i64, |acc, b| acc.saturating_add(b.bytes)))
                .unwrap_or(0);

            if enable_spike && active_total > threshold_bytes {
                spiking.insert(app.clone(), active_total);
                let key = format!("spike|{app}");
                if self.should_fire(&key, now_ts, spike_cooldown) {
                    emitted_events.push(AlertEvent {
                        kind: AlertEventKind::ProxyTrafficSpike {
                            app_name: app.clone(),
                            bytes_in_window: active_total,
                        },
                        title: "Proxy Traffic Spike".to_string(),
                        body: format!(
                            "{app} used {} over proxy in {window_min} min.",
                            format_bytes(active_total)
                        ),
                        is_critical: false,
                    });
                }
            }
        }

        spiking
    }

    fn evaluate_quota(
        &mut self,
        quota: &QuotaInfo,
        now_ts: i64,
        today: NaiveDate,
        emitted_events: &mut Vec<AlertEvent>,
    ) -> QuotaGuardStatus {
        let mut status = QuotaGuardStatus::default();
        let sub_name = if quota.profile_name.trim().is_empty() {
            "Proxy"
        } else {
            quota.profile_name.trim()
        };
        let quota_cooldown = self.quota_cooldown_secs;

        if let Some(exp_ts) = quota.expire_timestamp {
            let remaining_secs = exp_ts - now_ts;
            let days = ((remaining_secs as f64) / 86_400.0).ceil() as i64;
            status.days_until_expiry = Some(days);
            if self.settings.enable_quota_alert
                && (remaining_secs as f64) < f64::from(self.settings.expiry_warning_days) * 86_400.0
            {
                status.is_expiring_soon = true;
            }
        }

        if self.settings.enable_quota_alert && quota.total_bytes > 0 {
            let pct = quota.remaining_ratio() * 100.0;
            if pct < f64::from(self.settings.low_quota_percent_threshold)
                || quota.remaining_gb() < self.settings.low_quota_gb_threshold
            {
                status.is_low_quota = true;
            }
        }

        if status.is_low_quota {
            let pct_int = (quota.remaining_ratio() * 100.0).round() as i32;
            if self.should_fire("quota|low", now_ts, quota_cooldown) {
                emitted_events.push(AlertEvent {
                    kind: AlertEventKind::LowQuota {
                        remaining_gb: quota.remaining_gb(),
                        remaining_percent: pct_int,
                    },
                    title: format!("{sub_name} Low Data Quota"),
                    body: format!(
                        "Only {:.1} GB ({pct_int}%) remaining, below your alert threshold.",
                        quota.remaining_gb()
                    ),
                    is_critical: false,
                });
            }
        }

        if status.is_expiring_soon {
            if let Some(days) = status.days_until_expiry {
                if self.should_fire("quota|expire", now_ts, quota_cooldown) {
                    let body = if days <= 0 {
                        format!("{sub_name} subscription has expired.")
                    } else {
                        format!("{sub_name} expires in {days} day(s).")
                    };
                    emitted_events.push(AlertEvent {
                        kind: AlertEventKind::ExpiringSoon {
                            days_remaining: days,
                        },
                        title: format!("{sub_name} Expiring Soon"),
                        body,
                        is_critical: false,
                    });
                }
            }
        }

        if let Some(static_status) = Self::compute_static_ip_status(&self.settings, today) {
            let ded_label = self.dedicated_label();
            let cycle_days = self.settings.static_ip_cycle_days;
            if static_status.is_warning_soon {
                if self.should_fire("staticip|expire", now_ts, quota_cooldown) {
                    emitted_events.push(AlertEvent {
                        kind: AlertEventKind::StaticIpExpiringSoon {
                            days_remaining: static_status.days_remaining,
                            expire_date_text: static_status.cycle_end_iso.clone(),
                        },
                        title: format!("{ded_label} Renewal Reminder"),
                        body: format!(
                            "{ded_label} expires on {} ({}d left).",
                            static_status.cycle_end_iso, static_status.days_remaining
                        ),
                        is_critical: false,
                    });
                }
            } else if static_status.is_expired && !static_status.needs_alive_probe_for_rollover {
                if self.should_fire("staticip|expire", now_ts, quota_cooldown) {
                    emitted_events.push(AlertEvent {
                        kind: AlertEventKind::StaticIpExpired {
                            expire_date_text: static_status.cycle_end_iso.clone(),
                        },
                        title: format!("{ded_label} Cycle Expired"),
                        body: format!(
                            "{ded_label} reached its {cycle_days}-day cycle on {}.",
                            static_status.cycle_end_iso
                        ),
                        is_critical: false,
                    });
                }
            }
            status.static_ip_status = Some(static_status);
        }

        status
    }

    fn should_fire(&mut self, key: &str, now_ts: i64, cooldown: i64) -> bool {
        if self.cooldown_until_by_key.len() > 64 {
            self.cooldown_until_by_key.retain(|_, until| *until > now_ts);
        }
        if let Some(&until) = self.cooldown_until_by_key.get(key) {
            if now_ts < until {
                return false;
            }
        }
        self.cooldown_until_by_key
            .insert(key.to_string(), now_ts + cooldown);
        true
    }
}

fn normalize_path_separators(path: &str) -> String {
    path.replace('\\', "/")
}

fn format_bytes(bytes: i64) -> String {
    const GB: f64 = 1_073_741_824.0;
    const MB: f64 = 1_048_576.0;
    const KB: f64 = 1024.0;
    let b = bytes.max(0) as f64;
    if b >= GB {
        format!("{:.2} GB", b / GB)
    } else if b >= MB {
        format!("{:.1} MB", b / MB)
    } else if b >= KB {
        format!("{:.0} KB", b / KB)
    } else {
        format!("{bytes} B")
    }
}

/// Extracts and validates a domain name or IP literal from a URL or host string.
pub fn extract_queryable_host(raw_input: &str) -> Option<String> {
    let trimmed = raw_input.trim();
    if trimmed.is_empty() || trimmed.chars().any(char::is_whitespace) {
        return None;
    }

    let mut working = trimmed;
    if let Some((scheme, rest)) = working.split_once("://") {
        if !scheme.is_empty()
            && scheme
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.'))
        {
            working = rest;
        }
    }
    if let Some(idx) = working.find(['/', '?', '#']) {
        working = &working[..idx];
    }
    if let Some((_, after_at)) = working.rsplit_once('@') {
        working = after_at;
    }

    if let Some(inner) = working.strip_prefix('[') {
        if let Some((ipv6, _)) = inner.split_once(']') {
            working = ipv6;
        }
    } else if working.bytes().filter(|&b| b == b':').count() == 1 {
        if let Some((h, port_part)) = working.split_once(':') {
            if !port_part.is_empty() && port_part.bytes().all(|b| b.is_ascii_digit()) {
                working = h;
            }
        }
    }

    let host = working.trim_end_matches('.').to_ascii_lowercase();
    if host.is_empty() {
        return None;
    }
    if host == "localhost" || normalize_valid_ip(&host).is_some() {
        return Some(host);
    }

    if !host.contains('.') || host.contains("..") {
        return None;
    }
    let labels: Vec<&str> = host.split('.').collect();
    if labels.len() < 2 {
        return None;
    }
    for label in &labels {
        if label.is_empty()
            || label.starts_with('-')
            || label.ends_with('-')
            || !label
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
        {
            return None;
        }
    }
    let tld = labels.last()?;
    if tld.len() < 2 || !tld.bytes().any(|b| b.is_ascii_alphabetic()) {
        return None;
    }
    Some(host)
}

/// Helper to read a shared schema JSON file relative to `CARGO_MANIFEST_DIR` (used by tests).
#[cfg(test)]
fn shared_schemas_path(file: &str) -> PathBuf {
    std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join("..")
        .join("shared")
        .join("schemas")
        .join(file)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mihomo_client::MihomoMetadata;
    use std::sync::atomic::{AtomicU64, Ordering};

    static TEST_COUNTER: AtomicU64 = AtomicU64::new(0);

    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct PublicSuffixAllowlistFixture {
        public_domain_suffixes: Vec<String>,
        watchlist: Vec<String>,
        cases: Vec<ParentDomainCase>,
    }

    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct ParentDomainCase {
        host: String,
        expected_parent: Option<String>,
        reason: String,
    }

    #[test]
    fn shared_public_suffix_allowlist_and_cases_match_exactly() {
        let raw = fs::read_to_string(shared_schemas_path("public-suffix-allowlist.json"))
            .expect("read public-suffix-allowlist.json");
        let fixture: PublicSuffixAllowlistFixture =
            serde_json::from_str(&raw).expect("parse public-suffix-allowlist.json");

        let expected_set: HashSet<&str> = fixture
            .public_domain_suffixes
            .iter()
            .map(String::as_str)
            .collect();
        let actual_set: HashSet<&str> = PUBLIC_DOMAIN_SUFFIXES.iter().copied().collect();
        assert_eq!(actual_set, expected_set);

        for case in &fixture.cases {
            let actual =
                AlertGuardEngine::safe_high_risk_parent_domain(&case.host, &fixture.watchlist);
            assert_eq!(
                actual, case.expected_parent,
                "case {:?} failed ({})",
                case.host, case.reason
            );
        }
    }

    #[test]
    fn inner_relay_filter_and_2lane_3lane_classification() {
        let inner_conn = MihomoConnection {
            id: "inner-1".to_string(),
            metadata: MihomoMetadata {
                network: Some("tcp".to_string()),
                conn_type: Some("Inner".to_string()),
                destination_ip: Some("203.0.113.10".to_string()),
                destination_port: Some("443".to_string()),
                ..Default::default()
            },
            upload: Some(100),
            download: Some(200),
            chains: Some(vec!["🇯🇵 Tokyo-01".to_string(), "Proxy".to_string()]),
            rule: Some("Match".to_string()),
            rule_payload: Some(String::new()),
        };
        assert!(ConnectionClassifier::is_inner_relay(&inner_conn));

        let dedicated_proxies = HashSet::from([
            "Residential-JP".to_string(),
            "Static-US".to_string(),
        ]);
        let dedicated_listeners = HashSet::from(["local-static-listener".to_string()]);

        assert_eq!(
            ConnectionClassifier::classify_lane(
                &["Residential-JP".to_string()],
                "",
                &dedicated_proxies,
                &dedicated_listeners,
                true,
            ),
            RouteLane::Dedicated
        );
        assert_eq!(
            ConnectionClassifier::classify_lane(
                &["Proxy".to_string()],
                "local-static-listener",
                &dedicated_proxies,
                &dedicated_listeners,
                true,
            ),
            RouteLane::Dedicated
        );
        assert_eq!(
            ConnectionClassifier::classify_lane(
                &["Residential-JP".to_string()],
                "",
                &dedicated_proxies,
                &dedicated_listeners,
                false,
            ),
            RouteLane::Proxy
        );
        assert_eq!(
            ConnectionClassifier::classify_lane(
                &["DIRECT".to_string()],
                "mixed-in",
                &dedicated_proxies,
                &dedicated_listeners,
                true,
            ),
            RouteLane::Direct
        );
        assert_eq!(
            ConnectionClassifier::classify_lane(
                &["🇯🇵 Tokyo-01".to_string(), "Proxy".to_string()],
                "mixed-in",
                &dedicated_proxies,
                &dedicated_listeners,
                true,
            ),
            RouteLane::Proxy
        );
    }

    #[test]
    fn alert_guard_leak_custom_list_quota_and_traffic_spike_cooldown() {
        let t0: i64 = 1_760_000_000;
        let today = AlertGuardEngine::parse_iso_date("2025-10-10").unwrap();
        let mut settings = HudSettings {
            enable_dedicated_lane: true,
            enable_high_risk_guard: true,
            ..HudSettings::default()
        };
        settings.high_risk_keywords.push("perplexity.ai".to_string());
        let mut engine = AlertGuardEngine::new(settings.clone());

        let mut normal_quota = QuotaInfo {
            profile_name: "CloudSub".to_string(),
            active_node: "🇯🇵 Tokyo-04".to_string(),
            upload_bytes: 10 * 1_073_741_824,
            download_bytes: 90 * 1_073_741_824,
            total_bytes: 500 * 1_073_741_824,
            expire_timestamp: Some(t0 + 30 * 86_400),
            ..Default::default()
        };

        let poll0 = engine.evaluate(
            &[
                ProxyConnectionSample {
                    id: "old-chrome".to_string(),
                    base_app_name: "Chrome".to_string(),
                    host: "cdn.video.example".to_string(),
                    process_path: r"C:\Program Files\Google\Chrome\Application\chrome.exe"
                        .to_string(),
                    raw_process: "chrome.exe".to_string(),
                    lane: RouteLane::Proxy,
                    is_rejected: false,
                    exit_node: "🇯🇵 Tokyo-04".to_string(),
                    total_bytes: 900 * 1_048_576,
                },
                ProxyConnectionSample {
                    id: "leak-ai".to_string(),
                    base_app_name: "Cursor".to_string(),
                    host: "perplexity.ai".to_string(),
                    process_path: r"C:\Users\alice\AppData\Local\Programs\cursor\Cursor.exe"
                        .to_string(),
                    raw_process: "Cursor.exe".to_string(),
                    lane: RouteLane::Proxy,
                    is_rejected: false,
                    exit_node: "🇯🇵 Tokyo-04".to_string(),
                    total_bytes: 1024,
                },
            ],
            &normal_quota,
            t0,
            today,
        );
        assert!(poll0.leaking_connection_ids.contains("leak-ai"));
        assert!(poll0.spiking_app_bytes.is_empty());
        assert_eq!(poll0.events.len(), 1);
        assert!(poll0.events[0].is_critical);

        let poll1 = engine.evaluate(
            &[
                ProxyConnectionSample {
                    id: "old-chrome".to_string(),
                    base_app_name: "Chrome".to_string(),
                    host: "cdn.video.example".to_string(),
                    process_path: String::new(),
                    raw_process: "chrome.exe".to_string(),
                    lane: RouteLane::Proxy,
                    is_rejected: false,
                    exit_node: "🇯🇵 Tokyo-04".to_string(),
                    total_bytes: (900 + 320) * 1_048_576,
                },
                ProxyConnectionSample {
                    id: "new-chrome".to_string(),
                    base_app_name: "Chrome".to_string(),
                    host: "dl.assets.example".to_string(),
                    process_path: String::new(),
                    raw_process: "chrome.exe".to_string(),
                    lane: RouteLane::Proxy,
                    is_rejected: false,
                    exit_node: "🇯🇵 Tokyo-04".to_string(),
                    total_bytes: 210 * 1_048_576,
                },
                ProxyConnectionSample {
                    id: "direct-dl".to_string(),
                    base_app_name: "Edge".to_string(),
                    host: "mirror.example.org".to_string(),
                    process_path: String::new(),
                    raw_process: "msedge.exe".to_string(),
                    lane: RouteLane::Direct,
                    is_rejected: false,
                    exit_node: "DIRECT".to_string(),
                    total_bytes: 1200 * 1_048_576,
                },
            ],
            &normal_quota,
            t0 + 60,
            today,
        );
        assert_eq!(poll1.spiking_app_bytes.get("Chrome"), Some(&(530 * 1_048_576)));
        assert!(!poll1.spiking_app_bytes.contains_key("Edge"));
        assert_eq!(poll1.events.len(), 1);

        // 2-lane mode must NOT fire high-risk leak alerts
        let two_lane = HudSettings {
            enable_dedicated_lane: false,
            enable_high_risk_guard: true,
            ..HudSettings::default()
        };
        let mut two_lane_engine = AlertGuardEngine::new(two_lane);
        let two_lane_eval = two_lane_engine.evaluate(
            &[ProxyConnectionSample {
                id: "oai-2lane".to_string(),
                base_app_name: "ChatGPT".to_string(),
                host: "api.openai.com".to_string(),
                process_path: String::new(),
                raw_process: "chatgpt.exe".to_string(),
                lane: RouteLane::Proxy,
                is_rejected: false,
                exit_node: "🇯🇵 Tokyo-04".to_string(),
                total_bytes: 2048,
            }],
            &normal_quota,
            t0,
            today,
        );
        assert!(two_lane_eval.leaking_connection_ids.is_empty());
        assert!(two_lane_eval.events.is_empty());

        // Low quota + expiring soon
        normal_quota.total_bytes = 150 * 1_073_741_824;
        normal_quota.upload_bytes = 0;
        normal_quota.download_bytes = 125 * 1_073_741_824;
        normal_quota.expire_timestamp = Some(t0 + 450 + 5 * 86_400);
        let poll3 = engine.evaluate(&[], &normal_quota, t0 + 450, today);
        assert!(poll3.quota_status.is_low_quota);
        assert!(poll3.quota_status.is_expiring_soon);
        assert_eq!(poll3.events.len(), 2);
        assert!(poll3.events[0].title.contains("CloudSub"));

        // Settings store persistence & URL keyword sanitization
        let n = TEST_COUNTER.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!("cvh-settings-{}-{n}", std::process::id()));
        let store = HudSettingsStore::new(dir.clone());
        store.save(&settings).expect("save settings");
        assert_eq!(store.load(), settings);
        let _ = fs::remove_dir_all(&dir);

        assert_eq!(
            AlertGuardEngine::sanitize_high_risk_keyword(
                "https://sub.example.com/api/v1/client/subscribe?token=secret123"
            )
            .as_deref(),
            Some("sub.example.com")
        );
    }

    #[test]
    fn proxy_node_sorter_regions_info_filtering_and_fastest_candidates() {
        let raw: Vec<String> = vec![
            "剩余流量：200 GB",
            "🇭🇰 HongKong-01",
            "🇯🇵 Tokyo-01",
            "🇸🇬 Singapore-01",
            "🇯🇵 Tokyo-02 | Download x0.01",
            "🇯🇵 Free-JP-01",
            "🇺🇸 SiliconValley-01",
            "DIRECT",
            "REJECT",
        ]
        .into_iter()
        .map(str::to_string)
        .collect();

        assert_eq!(
            ProxyNodeSorter::available_regions(&raw),
            vec![
                ProxyRegion::Jp,
                ProxyRegion::Hk,
                ProxyRegion::Sg,
                ProxyRegion::Us
            ]
        );

        let sorted_default = ProxyNodeSorter::sort_candidate_names(&raw, "🇯🇵 Tokyo-01", None);
        assert!(!sorted_default.contains(&"剩余流量：200 GB".to_string()));
        assert!(!sorted_default.contains(&"REJECT".to_string()));
        assert_eq!(sorted_default.first().map(String::as_str), Some("🇭🇰 HongKong-01"));

        let sorted_jp =
            ProxyNodeSorter::sort_candidate_names(&raw, "🇯🇵 Tokyo-01", Some(ProxyRegion::Jp));
        assert_eq!(
            &sorted_jp[..3],
            &[
                "🇯🇵 Tokyo-01".to_string(),
                "🇯🇵 Tokyo-02 | Download x0.01".to_string(),
                "🇯🇵 Free-JP-01".to_string(),
            ]
        );

        let sorted_us = ProxyNodeSorter::sort_candidate_names(&raw, "🇺🇸 SiliconValley-01", None);
        assert_eq!(
            sorted_us.first().map(String::as_str),
            Some("🇺🇸 SiliconValley-01")
        );

        assert_eq!(
            ProxyNodeSorter::eligible_fastest_candidates(&raw, Some(ProxyRegion::Jp)),
            vec!["🇯🇵 Tokyo-01".to_string()]
        );
        assert_eq!(
            ProxyNodeSorter::eligible_fastest_candidates(&raw, None),
            vec![
                "🇭🇰 HongKong-01".to_string(),
                "🇯🇵 Tokyo-01".to_string(),
                "🇸🇬 Singapore-01".to_string(),
                "🇺🇸 SiliconValley-01".to_string(),
            ]
        );
    }

    #[test]
    fn static_ip_expiry_warning_and_auto_rollover_cycle() {
        let settings = HudSettings {
            enable_dedicated_lane: true,
            enable_static_ip_expiry_alert: true,
            static_ip_cycle_start_iso: "2026-01-10".to_string(),
            static_ip_cycle_days: 30,
            static_ip_warning_days: 3,
            static_ip_auto_rollover_if_alive: true,
            ..HudSettings::default()
        };

        let mut engine = AlertGuardEngine::new(settings.clone());
        let normal_quota = QuotaInfo {
            total_bytes: 500 * 1_073_741_824,
            ..Default::default()
        };

        let jan20 = AlertGuardEngine::parse_iso_date("2026-01-20").unwrap();
        let (s1, e1) = engine.evaluate_quota_only(&normal_quota, 1_768_867_200, jan20);
        assert_eq!(
            s1.static_ip_status.as_ref().map(|s| s.cycle_end_iso.as_str()),
            Some("2026-02-09")
        );
        assert_eq!(s1.static_ip_status.as_ref().map(|s| s.days_remaining), Some(20));
        assert_eq!(
            s1.static_ip_status.as_ref().map(|s| s.is_warning_soon),
            Some(false)
        );
        assert!(e1.is_empty());

        let feb07 = AlertGuardEngine::parse_iso_date("2026-02-07").unwrap();
        let (s2, e2) = engine.evaluate_quota_only(&normal_quota, 1_770_422_400, feb07);
        assert_eq!(s2.static_ip_status.as_ref().map(|s| s.days_remaining), Some(2));
        assert_eq!(
            s2.static_ip_status.as_ref().map(|s| s.is_warning_soon),
            Some(true)
        );
        assert_eq!(e2.len(), 1);

        let feb10 = AlertGuardEngine::parse_iso_date("2026-02-10").unwrap();
        let s3 = AlertGuardEngine::compute_static_ip_status(&settings, feb10).unwrap();
        assert!(s3.is_expired);
        assert!(s3.needs_alive_probe_for_rollover);

        let next_start = AlertGuardEngine::rolled_over_cycle_start_iso(
            &settings.static_ip_cycle_start_iso,
            30,
            feb10,
        );
        assert_eq!(next_start.as_deref(), Some("2026-02-09"));
    }

    #[test]
    fn two_strike_health_tracker_and_stability_hardening() {
        assert!(AlertGuardEngine::parse_iso_date("2026-02-31").is_none());
        assert!(AlertGuardEngine::parse_iso_date("2025-02-29").is_none());
        assert!(AlertGuardEngine::parse_iso_date("2028-02-29").is_some());

        let year_2040 = AlertGuardEngine::parse_iso_date("2040-05-10").unwrap();
        assert!(AlertGuardEngine::rolled_over_cycle_start_iso("2026-01-10", 30, year_2040).is_some());

        let defaults = HudSettings::default_high_risk_keywords();
        assert!(AlertGuardEngine::is_strict_high_risk_domain("api.openai.com", &defaults));
        assert!(!AlertGuardEngine::is_strict_high_risk_domain("openai.com.evil.org", &defaults));
        assert!(!AlertGuardEngine::is_strict_high_risk_domain("myopenai.com", &defaults));

        // Dedicated AI app allowed (both macOS .app and Windows .exe), shared runtimes blocked
        assert!(AlertGuardEngine::is_safe_auto_app_process(
            "claude.exe",
            r"C:\Users\alice\AppData\Local\Programs\Claude\claude.exe",
            &defaults
        ));
        assert!(AlertGuardEngine::is_safe_auto_app_process(
            "ChatGPT",
            "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT",
            &defaults
        ));
        assert!(!AlertGuardEngine::is_safe_auto_app_process(
            "python3.exe",
            r"C:\Users\alice\.venv\Scripts\python3.exe",
            &defaults
        ));
        assert!(!AlertGuardEngine::is_safe_auto_app_process(
            "node.exe",
            r"C:\Program Files\nodejs\node.exe",
            &defaults
        ));
        assert!(!AlertGuardEngine::is_safe_auto_app_process(
            "powershell.exe",
            r"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe",
            &defaults
        ));

        let mut tracker = StaticIpHealthTracker::default();
        let t0: i64 = 1_760_000_000;
        let f1 = tracker.record_probe(None, t0);
        assert!(!f1.is_unhealthy);
        assert!(f1.should_retry_soon);
        assert!(!f1.should_notify_outage);

        let f2 = tracker.record_probe(None, t0 + 10);
        assert!(f2.is_unhealthy);
        assert!(f2.should_notify_outage);

        let ok = tracker.record_probe(Some(145), t0 + 130);
        assert!(!ok.is_unhealthy);
        assert_eq!(ok.latest_latency_ms, Some(145));

        let _ = tracker.record_probe(None, t0 + 200);
        tracker.clear_failure_streak();
        assert_eq!(tracker.consecutive_failures(), 0);
    }

    #[test]
    fn auto_pullback_retry_tracker_backoff_verification_and_persistent_failure() {
        let t0: i64 = 1_760_000_000;
        let mut tracker = AutoPullbackRetryTracker::default();

        // Target A heals on first attempt
        assert_eq!(
            tracker.eligibility("domain|a.google.com", t0),
            AutoPullbackEligibility::Allowed
        );
        tracker.record_attempt_started("domain|a.google.com", "a.google.com", t0);
        tracker.mark_pending_verification("domain|a.google.com");
        assert_eq!(
            tracker.eligibility("domain|a.google.com", t0 + 1),
            AutoPullbackEligibility::PendingVerification
        );

        let healed = tracker.verify_pending(&HashSet::new(), t0 + 2);
        assert_eq!(healed.verified_healed_ids, vec!["domain|a.google.com"]);
        assert!(!tracker.has_persistent_failures());
        assert_eq!(
            tracker.eligibility("domain|a.google.com", t0 + 2),
            AutoPullbackEligibility::Allowed
        );

        // Target B keeps leaking across 3 retries (15s -> 60s -> 300s) -> persistent red failure
        let id_b = "domain|stubborn.openai.com";
        let leaking_b = HashSet::from([id_b.to_string()]);

        tracker.record_attempt_started(id_b, "stubborn.openai.com", t0);
        tracker.mark_pending_verification(id_b);
        let v1 = tracker.verify_pending(&leaking_b, t0 + 1);
        assert_eq!(v1.still_leaking_will_retry_ids, vec![id_b]);
        assert!(!tracker.has_persistent_failures());
        assert_eq!(
            tracker.eligibility(id_b, t0 + 5),
            AutoPullbackEligibility::InBackoff { remaining_secs: 10 }
        );
        assert_eq!(
            tracker.eligibility(id_b, t0 + 15),
            AutoPullbackEligibility::Allowed
        );

        let t2 = t0 + 15;
        tracker.record_attempt_started(id_b, "stubborn.openai.com", t2);
        tracker.mark_pending_verification(id_b);
        let v2 = tracker.verify_pending(&leaking_b, t2 + 2);
        assert_eq!(v2.still_leaking_will_retry_ids, vec![id_b]);
        assert_eq!(
            tracker.eligibility(id_b, t2 + 20),
            AutoPullbackEligibility::InBackoff { remaining_secs: 40 }
        );
        assert_eq!(
            tracker.eligibility(id_b, t2 + 60),
            AutoPullbackEligibility::Allowed
        );

        let t3 = t2 + 60;
        tracker.record_attempt_started(id_b, "stubborn.openai.com", t3);
        tracker.mark_pending_verification(id_b);
        let v3 = tracker.verify_pending(&leaking_b, t3 + 2);
        assert_eq!(v3.persistently_failed_ids, vec![id_b]);
        assert!(tracker.has_persistent_failures());
        assert_eq!(
            tracker.primary_persistent_failure_label().as_deref(),
            Some("stubborn.openai.com")
        );
        assert_eq!(
            tracker.eligibility(id_b, t3 + 500),
            AutoPullbackEligibility::Exhausted
        );
    }

    #[test]
    fn domain_suffix_auto_upgrade_and_prune_superseded_exact_domain() {
        let keywords: Vec<String> = vec![
            "googleapis.com",
            "google.com",
            "aistudio.google.com",
            "google.co.jp",
            "co.jp",
            "com.cn",
            "com",
            "chatgpt.app",
        ]
        .into_iter()
        .map(str::to_string)
        .collect();

        let mut observed: HashMap<String, HashSet<String>> = HashMap::new();
        let s1 = ProxyConnectionSample {
            id: "c1".to_string(),
            base_app_name: "Chrome".to_string(),
            host: "a.googleapis.com".to_string(),
            process_path: r"C:\Program Files\Google\Chrome\Application\chrome.exe".to_string(),
            raw_process: "chrome.exe".to_string(),
            lane: RouteLane::Proxy,
            is_rejected: false,
            exit_node: "JP-01".to_string(),
            total_bytes: 100,
        };
        let res1 = AlertGuardEngine::resolve_auto_pullback_batch(
            &[s1],
            &keywords,
            &[],
            &[],
            &mut observed,
            None,
        );
        let existing_exact = res1
            .candidate_by_connection_id
            .get("c1")
            .cloned()
            .expect("c1 candidate");
        assert_eq!(existing_exact.match_type, OverrideMatchType::Domain);
        assert_eq!(existing_exact.mihomo_rule_line(), "DOMAIN,a.googleapis.com");

        // Second distinct subdomain triggers automatic DOMAIN-SUFFIX upgrade
        let s2 = ProxyConnectionSample {
            id: "c2".to_string(),
            base_app_name: "Chrome".to_string(),
            host: "b.googleapis.com".to_string(),
            process_path: r"C:\Program Files\Google\Chrome\Application\chrome.exe".to_string(),
            raw_process: "chrome.exe".to_string(),
            lane: RouteLane::Proxy,
            is_rejected: false,
            exit_node: "JP-01".to_string(),
            total_bytes: 100,
        };
        let res2 = AlertGuardEngine::resolve_auto_pullback_batch(
            &[s2],
            &keywords,
            &[],
            std::slice::from_ref(&existing_exact),
            &mut observed,
            None,
        );
        let upgraded = res2
            .candidate_by_connection_id
            .get("c2")
            .cloned()
            .expect("c2 upgraded candidate");
        assert_eq!(upgraded.match_type, OverrideMatchType::DomainSuffix);
        assert_eq!(upgraded.mihomo_rule_line(), "DOMAIN-SUFFIX,googleapis.com");

        let (merged, affected) =
            RuleOverrideManager::upsert_batch(&[upgraded], &[existing_exact]);
        assert_eq!(affected, HashSet::from([RouteLane::Dedicated]));
        assert_eq!(merged.len(), 1);
        assert_eq!(merged[0].match_type, OverrideMatchType::DomainSuffix);
        assert_eq!(merged[0].value, "googleapis.com");
    }

    #[test]
    fn guard_degraded_pill_priority_and_fail_closed_strict_kill() {
        assert!(!compute_guard_degraded(
            true,
            true,
            false,
            RuleMountStatus::NotMounted,
            false,
        ));
        assert!(compute_guard_degraded(
            true,
            true,
            false,
            RuleMountStatus::Ready,
            true,
        ));
        assert!(compute_guard_degraded(
            true,
            true,
            true,
            RuleMountStatus::MountedPendingReload,
            true,
        ));
        assert!(!compute_guard_degraded(
            true,
            true,
            true,
            RuleMountStatus::Ready,
            true,
        ));
        assert!(!compute_guard_degraded(
            true,
            false,
            false,
            RuleMountStatus::NotMounted,
            true,
        ));

        // 5-state pill alert priority
        assert_eq!(
            HandleAlertMode::resolve(true, false, true, true, true, true),
            HandleAlertMode::LeakRed
        );
        assert_eq!(
            HandleAlertMode::resolve(false, true, true, false, false, false),
            HandleAlertMode::LeakRed
        );
        assert_eq!(
            HandleAlertMode::resolve(false, false, true, true, false, false),
            HandleAlertMode::IpDriftRed
        );
        assert_eq!(
            HandleAlertMode::resolve(false, false, false, true, true, false),
            HandleAlertMode::GuardDegradedRed
        );
        assert_eq!(
            HandleAlertMode::resolve(false, false, false, false, true, true),
            HandleAlertMode::StaticDownRed
        );
        assert_eq!(
            HandleAlertMode::resolve(false, false, false, false, false, true),
            HandleAlertMode::QuotaAmber
        );
        assert!(HandleAlertMode::IpDriftRed.is_critical());
        assert!(HandleAlertMode::GuardDegradedRed.is_critical());

        // Fail-Closed strict kill selection
        let leaking = HashSet::from(["c1".to_string(), "c2".to_string(), "c3".to_string()]);
        let scheduled = HashSet::from(["c2".to_string()]);
        assert_eq!(
            AlertGuardEngine::select_strict_kill_connection_ids(&leaking, &scheduled, true, true),
            vec!["c1".to_string(), "c3".to_string()]
        );
        assert!(AlertGuardEngine::select_strict_kill_connection_ids(
            &HashSet::from(["c1".to_string()]),
            &HashSet::new(),
            true,
            false,
        )
        .is_empty());
    }
}
