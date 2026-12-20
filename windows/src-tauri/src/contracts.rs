use serde::{Deserialize, Serialize};

pub const SETTINGS_SCHEMA_VERSION: u32 = 2;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum AppLanguage {
    #[serde(rename = "system")]
    System,
    #[serde(rename = "en")]
    En,
    #[serde(rename = "zh-Hans")]
    ZhHans,
}

impl Default for AppLanguage {
    fn default() -> Self {
        Self::System
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RouteLane {
    Dedicated,
    Proxy,
    Direct,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum OverrideMatchType {
    Domain,
    DomainSuffix,
    #[serde(rename = "ipCIDR")]
    IpCidr,
    ProcessPathRegex,
    ProcessName,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct HudSettings {
    pub settings_schema_version: u32,
    pub app_language: AppLanguage,
    pub enable_dedicated_lane: bool,
    pub dedicated_proxy_names: Vec<String>,
    pub dedicated_lane_label: String,
    #[serde(rename = "dedicatedBlockUDP")]
    pub dedicated_block_udp: bool,
    pub main_selector_group_override: String,
    pub preferred_region_filter: String,
    pub custom_socket_path: String,
    pub enable_high_risk_guard: bool,
    pub auto_pullback_high_risk_leaks: bool,
    pub strict_kill_unresolved_leaks: bool,
    pub high_risk_keywords: Vec<String>,
    #[serde(rename = "enableExitIPDriftCheck")]
    pub enable_exit_ip_drift_check: bool,
    #[serde(rename = "expectedDedicatedExitIP")]
    pub expected_dedicated_exit_ip: String,
    pub dedicated_exit_probe_proxy: String,
    pub enable_quota_alert: bool,
    pub low_quota_percent_threshold: u32,
    #[serde(rename = "lowQuotaGBThreshold")]
    pub low_quota_gb_threshold: f64,
    pub expiry_warning_days: u32,
    pub enable_spike_alert: bool,
    pub spike_window_seconds: u32,
    #[serde(rename = "spikeThresholdMB")]
    pub spike_threshold_mb: u32,
    #[serde(rename = "enableStaticIPExpiryAlert")]
    pub enable_static_ip_expiry_alert: bool,
    #[serde(rename = "staticIPCycleStartISO")]
    pub static_ip_cycle_start_iso: String,
    #[serde(rename = "staticIPCycleDays")]
    pub static_ip_cycle_days: u32,
    #[serde(rename = "staticIPWarningDays")]
    pub static_ip_warning_days: u32,
    #[serde(rename = "staticIPAutoRolloverIfAlive")]
    pub static_ip_auto_rollover_if_alive: bool,
    #[serde(rename = "enableStaticIPHealthCheck")]
    pub enable_static_ip_health_check: bool,
    pub hide_pill_in_full_screen: bool,
    pub quiet_edge_peeking_mode: bool,
}

impl Default for HudSettings {
    fn default() -> Self {
        Self {
            settings_schema_version: SETTINGS_SCHEMA_VERSION,
            app_language: AppLanguage::System,
            enable_dedicated_lane: false,
            dedicated_proxy_names: Vec::new(),
            dedicated_lane_label: String::new(),
            dedicated_block_udp: true,
            main_selector_group_override: String::new(),
            preferred_region_filter: String::new(),
            custom_socket_path: String::new(),
            enable_high_risk_guard: false,
            auto_pullback_high_risk_leaks: true,
            strict_kill_unresolved_leaks: true,
            high_risk_keywords: vec![
                "openai.com".to_string(),
                "chatgpt.com".to_string(),
                "oaistatic.com".to_string(),
                "oaiusercontent.com".to_string(),
                "claude.ai".to_string(),
                "anthropic.com".to_string(),
                "gemini.google.com".to_string(),
                "chatgpt.app".to_string(),
                "claude.app".to_string(),
            ],
            enable_exit_ip_drift_check: false,
            expected_dedicated_exit_ip: String::new(),
            dedicated_exit_probe_proxy: String::new(),
            enable_quota_alert: true,
            low_quota_percent_threshold: 15,
            low_quota_gb_threshold: 30.0,
            expiry_warning_days: 7,
            enable_spike_alert: true,
            spike_window_seconds: 300,
            spike_threshold_mb: 500,
            enable_static_ip_expiry_alert: false,
            static_ip_cycle_start_iso: String::new(),
            static_ip_cycle_days: 30,
            static_ip_warning_days: 3,
            static_ip_auto_rollover_if_alive: true,
            enable_static_ip_health_check: false,
            hide_pill_in_full_screen: true,
            quiet_edge_peeking_mode: false,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RuleOverride {
    pub id: String,
    pub match_type: OverrideMatchType,
    pub value: String,
    pub display_label: String,
    pub lane: RouteLane,
    pub created_at: String,
    pub updated_at: String,
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::path::{Path, PathBuf};

    fn shared_schemas_dir() -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("..")
            .join("..")
            .join("shared")
            .join("schemas")
    }

    #[test]
    fn default_settings_match_shared_v2_fixture() {
        let path = shared_schemas_dir()
            .join("fixtures")
            .join("settings-v2-default.json");
        let raw = fs::read_to_string(&path).expect("read settings-v2-default.json");
        let expected_json: serde_json::Value =
            serde_json::from_str(&raw).expect("parse fixture json");
        let decoded: HudSettings =
            serde_json::from_str(&raw).expect("deserialize default HudSettings");

        assert_eq!(decoded, HudSettings::default());
        assert_eq!(
            serde_json::to_value(&decoded).expect("serialize HudSettings"),
            expected_json
        );
    }

    #[test]
    fn partial_v2_settings_fill_hardening_defaults() {
        let path = shared_schemas_dir()
            .join("fixtures")
            .join("settings-v2-partial.json");
        let raw = fs::read_to_string(&path).expect("read settings-v2-partial.json");
        let decoded: HudSettings =
            serde_json::from_str(&raw).expect("deserialize partial HudSettings");

        assert_eq!(decoded.settings_schema_version, SETTINGS_SCHEMA_VERSION);
        assert!(decoded.enable_dedicated_lane);
        assert!(decoded.enable_high_risk_guard);
        assert!(decoded.auto_pullback_high_risk_leaks);
        assert!(decoded.strict_kill_unresolved_leaks);
        assert!(!decoded.enable_exit_ip_drift_check);
        assert_eq!(decoded.expected_dedicated_exit_ip, "");
        assert_eq!(decoded.dedicated_exit_probe_proxy, "");
    }

    #[test]
    fn rules_sample_fixture_roundtrips_cleanly() {
        let path = shared_schemas_dir()
            .join("fixtures")
            .join("rules-sample.json");
        let raw = fs::read_to_string(&path).expect("read rules-sample.json");
        let expected_json: serde_json::Value =
            serde_json::from_str(&raw).expect("parse rules fixture json");
        let rules: Vec<RuleOverride> =
            serde_json::from_str(&raw).expect("deserialize rules-sample.json");

        assert_eq!(rules.len(), 5);
        assert_eq!(rules[0].match_type, OverrideMatchType::Domain);
        assert_eq!(rules[1].match_type, OverrideMatchType::DomainSuffix);
        assert_eq!(rules[2].match_type, OverrideMatchType::IpCidr);
        assert_eq!(rules[3].match_type, OverrideMatchType::ProcessName);
        assert_eq!(rules[4].match_type, OverrideMatchType::ProcessPathRegex);
        assert_eq!(
            serde_json::to_value(&rules).expect("serialize rules"),
            expected_json
        );
    }
}
