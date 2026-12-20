use regex::RegexBuilder;
use serde::{Deserialize, Deserializer, Serialize};

pub const SETTINGS_SCHEMA_VERSION: u32 = 2;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum AppLanguage {
    #[default]
    #[serde(rename = "system")]
    System,
    #[serde(rename = "en")]
    En,
    #[serde(rename = "zh-Hans")]
    ZhHans,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum RouteLane {
    Dedicated,
    Proxy,
    Direct,
}

impl<'de> Deserialize<'de> for RouteLane {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        let raw = String::deserialize(deserializer)?;
        Ok(match raw.as_str() {
            "dedicated" | "static" => Self::Dedicated,
            "direct" => Self::Direct,
            "proxy" => Self::Proxy,
            // Gracefully migrate any legacy custom main-proxy lane identifier to `Proxy`.
            _ => Self::Proxy,
        })
    }
}

impl RouteLane {
    pub const ALL: [Self; 3] = [Self::Dedicated, Self::Proxy, Self::Direct];

    pub fn as_str(self) -> &'static str {
        match self {
            Self::Dedicated => "dedicated",
            Self::Proxy => "proxy",
            Self::Direct => "direct",
        }
    }

    pub fn provider_name(self) -> &'static str {
        match self {
            Self::Dedicated => "cvh-dedicated",
            Self::Proxy => "cvh-proxy",
            Self::Direct => "cvh-direct",
        }
    }

    pub fn endpoint_file_name(self) -> &'static str {
        match self {
            Self::Dedicated => "dedicated.yaml",
            Self::Proxy => "proxy.yaml",
            Self::Direct => "direct.yaml",
        }
    }

    pub fn title_en(self) -> &'static str {
        match self {
            Self::Dedicated => "Dedicated",
            Self::Proxy => "Proxy",
            Self::Direct => "Direct",
        }
    }

    pub fn short_label_en(self) -> &'static str {
        self.title_en()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum OverrideMatchType {
    Domain,
    DomainSuffix,
    #[serde(rename = "ipCIDR")]
    IpCidr,
    ProcessPathRegex,
    ProcessName,
}

impl OverrideMatchType {
    pub fn as_id_prefix(self) -> &'static str {
        match self {
            Self::Domain => "domain",
            Self::DomainSuffix => "domainSuffix",
            Self::IpCidr => "ipCIDR",
            Self::ProcessPathRegex => "processPathRegex",
            Self::ProcessName => "processName",
        }
    }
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
            high_risk_keywords: Self::default_high_risk_keywords(),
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

impl HudSettings {
    pub fn default_high_risk_keywords() -> Vec<String> {
        vec![
            "openai.com".to_string(),
            "chatgpt.com".to_string(),
            "oaistatic.com".to_string(),
            "oaiusercontent.com".to_string(),
            "claude.ai".to_string(),
            "anthropic.com".to_string(),
            "gemini.google.com".to_string(),
            "chatgpt.app".to_string(),
            "claude.app".to_string(),
        ]
    }

    pub fn normalize_keyword(raw: &str) -> String {
        raw.trim().to_ascii_lowercase()
    }

    /// Deserializes `settings.json` with automatic pre-v2 legacy migration, matching macOS behavior.
    pub fn from_json_str_with_migration(raw: &str) -> Result<Self, serde_json::Error> {
        let value: serde_json::Value = serde_json::from_str(raw)?;
        let (
            is_legacy_pre_v2,
            has_high_risk_guard,
            has_static_expiry,
            has_static_health,
            has_dedicated_lane,
        ) = match value.as_object() {
            Some(map) => (
                !map.contains_key("settingsSchemaVersion"),
                map.contains_key("enableHighRiskGuard"),
                map.contains_key("enableStaticIPExpiryAlert"),
                map.contains_key("enableStaticIPHealthCheck"),
                map.contains_key("enableDedicatedLane"),
            ),
            None => (false, false, false, false, false),
        };

        let mut settings: Self = serde_json::from_value(value)?;
        settings.settings_schema_version = SETTINGS_SCHEMA_VERSION;

        if is_legacy_pre_v2 {
            if !has_high_risk_guard {
                settings.enable_high_risk_guard = true;
            }
            if !has_static_expiry {
                settings.enable_static_ip_expiry_alert = true;
            }
            if !has_static_health {
                settings.enable_static_ip_health_check = true;
            }
            if !has_dedicated_lane {
                settings.enable_dedicated_lane = settings.enable_high_risk_guard
                    || settings.enable_static_ip_expiry_alert
                    || settings.enable_static_ip_health_check
                    || !settings.static_ip_cycle_start_iso.is_empty()
                    || !settings.dedicated_proxy_names.is_empty();
            }
        }

        Ok(settings)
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

impl RuleOverride {
    pub fn canonical_id(match_type: OverrideMatchType, normalized_value: &str) -> String {
        format!("{}|{normalized_value}", match_type.as_id_prefix())
    }

    pub fn mihomo_rule_line(&self) -> String {
        match self.match_type {
            OverrideMatchType::Domain => format!("DOMAIN,{}", self.value),
            OverrideMatchType::DomainSuffix => format!("DOMAIN-SUFFIX,{}", self.value),
            OverrideMatchType::IpCidr => {
                if self.value.contains(':') {
                    if self.value.contains('/') {
                        format!("IP-CIDR6,{},no-resolve", self.value)
                    } else {
                        format!("IP-CIDR6,{}/128,no-resolve", self.value)
                    }
                } else if self.value.contains('/') {
                    format!("IP-CIDR,{},no-resolve", self.value)
                } else {
                    format!("IP-CIDR,{}/32,no-resolve", self.value)
                }
            }
            OverrideMatchType::ProcessPathRegex => format!("PROCESS-PATH-REGEX,{}", self.value),
            OverrideMatchType::ProcessName => format!("PROCESS-NAME,{}", self.value),
        }
    }

    pub fn matches(&self, host: &str, raw_process: &str, process_path: &str) -> bool {
        match self.match_type {
            OverrideMatchType::Domain => host.eq_ignore_ascii_case(&self.value),
            OverrideMatchType::DomainSuffix => {
                let h = host.to_ascii_lowercase();
                let v = self.value.to_ascii_lowercase();
                h == v || h.ends_with(&format!(".{v}"))
            }
            OverrideMatchType::IpCidr => {
                let ip = self.value.split('/').next().unwrap_or(&self.value);
                host.eq_ignore_ascii_case(ip)
                    || crate::config_reader::is_ipv4_in_any_cidr(host, std::slice::from_ref(&self.value))
            }
            OverrideMatchType::ProcessPathRegex => RegexBuilder::new(&self.value)
                .case_insensitive(true)
                .build()
                .map(|re| re.is_match(process_path))
                .unwrap_or(false),
            OverrideMatchType::ProcessName => raw_process.eq_ignore_ascii_case(&self.value),
        }
    }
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
        let decoded =
            HudSettings::from_json_str_with_migration(&raw).expect("deserialize partial HudSettings");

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
    fn legacy_v1_settings_fixture_migrates_to_v2() {
        let path = shared_schemas_dir()
            .join("fixtures")
            .join("settings-legacy-v1.json");
        let raw = fs::read_to_string(&path).expect("read settings-legacy-v1.json");
        let migrated =
            HudSettings::from_json_str_with_migration(&raw).expect("migrate legacy v1 settings");

        assert_eq!(migrated.settings_schema_version, SETTINGS_SCHEMA_VERSION);
        assert!(migrated.enable_dedicated_lane);
        assert!(migrated.enable_high_risk_guard);
        assert!(migrated.enable_static_ip_expiry_alert);
        assert!(migrated.enable_static_ip_health_check);
        assert_eq!(migrated.dedicated_proxy_names, vec!["Dedicated-Residential-01"]);
        assert_eq!(migrated.static_ip_cycle_start_iso, "2026-01-01");
    }

    #[test]
    fn legacy_route_lanes_deserialize_gracefully() {
        let raw = r#"["static", "legacy_provider", "direct"]"#;
        let decoded: Vec<RouteLane> = serde_json::from_str(raw).expect("decode legacy lanes");
        assert_eq!(
            decoded,
            vec![RouteLane::Dedicated, RouteLane::Proxy, RouteLane::Direct]
        );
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
        assert_eq!(rules[0].mihomo_rule_line(), "DOMAIN,api.openai.com");
        assert_eq!(rules[1].match_type, OverrideMatchType::DomainSuffix);
        assert_eq!(rules[1].mihomo_rule_line(), "DOMAIN-SUFFIX,example.com");
        assert_eq!(rules[2].match_type, OverrideMatchType::IpCidr);
        assert_eq!(
            rules[2].mihomo_rule_line(),
            "IP-CIDR,203.0.113.10/32,no-resolve"
        );
        assert_eq!(rules[3].match_type, OverrideMatchType::ProcessName);
        assert_eq!(rules[3].mihomo_rule_line(), "PROCESS-NAME,claude.exe");
        assert_eq!(rules[4].match_type, OverrideMatchType::ProcessPathRegex);
        assert!(rules[4].matches(
            "",
            "ExampleApp.exe",
            r"C:\Users\alice\AppData\Local\Programs\ExampleApp\ExampleApp.exe"
        ));
        assert_eq!(
            serde_json::to_value(&rules).expect("serialize rules"),
            expected_json
        );
    }
}
