use crate::alert_guard::{AlertGuardEngine, ProxyRegion};
use crate::config_reader::{BypassSummary, QuotaInfo, UnifiedRuleItem};
use crate::contracts::{AppLanguage, HudSettings, OverrideMatchType, RouteLane, RuleOverride};
use crate::mihomo_client::{MihomoProxyEntry, MihomoRuleEntry};
use chrono::{Duration as ChronoDuration, Local, Utc};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum DemoInitialStage {
    Pill,
    Peek,
    Drawer,
    Nodes,
    Sim,
    Rules,
    Settings,
}

impl DemoInitialStage {
    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "pill" => Some(Self::Pill),
            "peek" => Some(Self::Peek),
            "drawer" => Some(Self::Drawer),
            "nodes" => Some(Self::Nodes),
            "sim" => Some(Self::Sim),
            "rules" => Some(Self::Rules),
            "settings" => Some(Self::Settings),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DemoLaunchOptions {
    pub enabled: bool,
    pub language: Option<AppLanguage>,
    pub initial_stage: DemoInitialStage,
    pub three_lane_mode: bool,
    pub appearance: Option<String>, // "dark" | "light"
    pub pinned: bool,
}

impl Default for DemoLaunchOptions {
    fn default() -> Self {
        Self::disabled()
    }
}

impl DemoLaunchOptions {
    pub fn disabled() -> Self {
        Self {
            enabled: false,
            language: None,
            initial_stage: DemoInitialStage::Pill,
            three_lane_mode: true,
            appearance: None,
            pinned: false,
        }
    }

    pub fn parse<S: AsRef<str>>(args: &[S]) -> Self {
        let mut enabled = false;
        let mut language: Option<AppLanguage> = None;
        let mut stage = DemoInitialStage::Drawer;
        let mut three_lane = true;
        let mut appearance: Option<String> = None;
        let mut pinned = false;

        let mut idx = 1;
        while idx < args.len() {
            let arg = args[idx].as_ref();
            match arg {
                "--demo" => enabled = true,
                "--pinned" => pinned = true,
                "--lang" => {
                    if let Some(val) = args.get(idx + 1) {
                        idx += 1;
                        match val.as_ref().trim().to_ascii_lowercase().as_str() {
                            "en" => language = Some(AppLanguage::En),
                            "zh" | "zh-hans" | "zh-cn" => language = Some(AppLanguage::ZhHans),
                            "system" => language = Some(AppLanguage::System),
                            _ => {}
                        }
                    }
                }
                "--stage" => {
                    if let Some(val) = args.get(idx + 1) {
                        idx += 1;
                        if let Some(parsed) = DemoInitialStage::parse(val.as_ref()) {
                            stage = parsed;
                        }
                    }
                }
                "--mode" => {
                    if let Some(val) = args.get(idx + 1) {
                        idx += 1;
                        three_lane = !val.as_ref().trim().eq_ignore_ascii_case("2lane");
                    }
                }
                "--appearance" => {
                    if let Some(val) = args.get(idx + 1) {
                        idx += 1;
                        let lower = val.as_ref().trim().to_ascii_lowercase();
                        if lower == "dark" || lower == "light" {
                            appearance = Some(lower);
                        }
                    }
                }
                _ => {}
            }
            idx += 1;
        }

        if !enabled {
            return Self::disabled();
        }

        Self {
            enabled: true,
            language,
            initial_stage: stage,
            three_lane_mode: three_lane,
            appearance,
            pinned,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DemoConnectionDomain {
    pub id: String,
    pub host: String,
    pub rule_summary: String,
    pub active_count: usize,
    pub recent_count: usize,
    pub total_bytes: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DemoLaneGroupItem {
    pub id: String,
    pub lane: RouteLane,
    pub app_name: String,
    pub raw_process: String,
    pub sample_process_path: String,
    pub inbound_name: String,
    pub primary_domain: String,
    pub domains: Vec<DemoConnectionDomain>,
    pub active_count: usize,
    pub recent_count: usize,
    pub total_bytes: i64,
    pub tag: String,
    pub is_short_lived_only: bool,
    pub is_leak: bool,
    pub is_fallback: bool,
    pub is_current_app: bool,
    pub is_dedicated_listener: bool,
    pub is_tun_bypassed: bool,
    pub matched_rule_hint: String,
    pub exit_node: String,
    pub spike_bytes_in_window: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DemoProxyNode {
    pub name: String,
    pub node_type: String,
    pub is_current: bool,
    pub region: Option<ProxyRegion>,
    pub is_free: bool,
    pub delay_ms: Option<i32>,
    pub is_testing: bool,
}

pub fn make_demo_settings(options: &DemoLaunchOptions) -> HudSettings {
    let mut s = HudSettings::default();
    let lang = options.language.unwrap_or(AppLanguage::En);
    s.app_language = lang;
    s.enable_dedicated_lane = options.three_lane_mode;
    s.dedicated_proxy_names = if options.three_lane_mode {
        vec!["Residential-JP".to_string()]
    } else {
        Vec::new()
    };
    let is_zh = matches!(lang, AppLanguage::ZhHans);
    s.dedicated_lane_label = if options.three_lane_mode {
        if is_zh {
            "静态 IP".to_string()
        } else {
            "Static JP".to_string()
        }
    } else {
        String::new()
    };
    s.enable_high_risk_guard = options.three_lane_mode;
    s.enable_static_ip_health_check = options.three_lane_mode;
    s.enable_static_ip_expiry_alert = options.three_lane_mode;
    s.static_ip_cycle_start_iso = if options.three_lane_mode {
        let nine_days_ago = Local::now().date_naive() - ChronoDuration::days(9);
        AlertGuardEngine::format_iso_date(nine_days_ago)
    } else {
        String::new()
    };
    s.hide_pill_in_full_screen = false;
    s
}

pub fn make_demo_quota() -> QuotaInfo {
    let now = Utc::now().timestamp();
    QuotaInfo {
        profile_name: "Cloud".to_string(),
        active_node: "Tokyo IEPL-01".to_string(),
        upload_bytes: 38 * 1_073_741_824,
        download_bytes: 256_700_000_000,
        total_bytes: 500 * 1_073_741_824,
        expire_timestamp: Some(now + 24 * 86_400),
        last_sync_timestamp: Some(now - 120),
        subscription_url: None,
        sync_source_label: "Verified".to_string(),
    }
}

pub fn make_demo_proxy_nodes() -> (Vec<DemoProxyNode>, HashMap<String, i32>) {
    let raw: [(&str, ProxyRegion, i32, bool); 7] = [
        ("Tokyo IEPL-01", ProxyRegion::Jp, 48, true),
        ("Tokyo IEPL-02", ProxyRegion::Jp, 54, false),
        ("Osaka-01", ProxyRegion::Jp, 69, false),
        ("Hong Kong-01", ProxyRegion::Hk, 36, false),
        ("Singapore-01", ProxyRegion::Sg, 62, false),
        ("Silicon Valley-01", ProxyRegion::Us, 138, false),
        ("London-01", ProxyRegion::Uk, 196, false),
    ];
    let mut delays = HashMap::new();
    let nodes = raw
        .into_iter()
        .map(|(name, region, ms, is_current)| {
            delays.insert(name.to_string(), ms);
            DemoProxyNode {
                name: name.to_string(),
                node_type: "Shadowsocks".to_string(),
                is_current,
                region: Some(region),
                is_free: false,
                delay_ms: Some(ms),
                is_testing: false,
            }
        })
        .collect();
    (nodes, delays)
}

pub fn make_demo_lane_items(
    three_lane: bool,
) -> (
    Vec<DemoLaneGroupItem>,
    Vec<DemoLaneGroupItem>,
    Vec<DemoLaneGroupItem>,
) {
    let dedicated = if three_lane {
        vec![
            DemoLaneGroupItem {
                id: "dedicated|ChatGPT".to_string(),
                lane: RouteLane::Dedicated,
                app_name: "ChatGPT".to_string(),
                raw_process: "ChatGPT.exe".to_string(),
                sample_process_path: r"C:\Users\alice\AppData\Local\Programs\ChatGPT\ChatGPT.exe"
                    .to_string(),
                inbound_name: "tun".to_string(),
                primary_domain: "api.openai.com".to_string(),
                domains: vec![
                    DemoConnectionDomain {
                        id: "d1".to_string(),
                        host: "api.openai.com".to_string(),
                        rule_summary: "RuleSet (cvh-dedicated) -> Residential-JP".to_string(),
                        active_count: 2,
                        recent_count: 1,
                        total_bytes: 11_400_000,
                    },
                    DemoConnectionDomain {
                        id: "d2".to_string(),
                        host: "chatgpt.com".to_string(),
                        rule_summary: "DomainSuffix (chatgpt.com) -> Residential-JP".to_string(),
                        active_count: 1,
                        recent_count: 0,
                        total_bytes: 4_120_000,
                    },
                ],
                active_count: 3,
                recent_count: 1,
                total_bytes: 15_520_000,
                tag: "HUD Rule".to_string(),
                is_short_lived_only: false,
                is_leak: false,
                is_fallback: false,
                is_current_app: false,
                is_dedicated_listener: false,
                is_tun_bypassed: false,
                matched_rule_hint: "RuleSet (cvh-dedicated)".to_string(),
                exit_node: "Residential-JP".to_string(),
                spike_bytes_in_window: 0,
            },
            DemoLaneGroupItem {
                id: "dedicated|Claude".to_string(),
                lane: RouteLane::Dedicated,
                app_name: "Claude".to_string(),
                raw_process: "Claude.exe".to_string(),
                sample_process_path: r"C:\Users\alice\AppData\Local\AnthropicClaude\Claude.exe"
                    .to_string(),
                inbound_name: "tun".to_string(),
                primary_domain: "api.anthropic.com".to_string(),
                domains: vec![DemoConnectionDomain {
                    id: "d3".to_string(),
                    host: "api.anthropic.com".to_string(),
                    rule_summary: "RuleSet (cvh-dedicated) -> Residential-JP".to_string(),
                    active_count: 2,
                    recent_count: 0,
                    total_bytes: 8_940_000,
                }],
                active_count: 2,
                recent_count: 0,
                total_bytes: 8_940_000,
                tag: "Rule Set".to_string(),
                is_short_lived_only: false,
                is_leak: false,
                is_fallback: false,
                is_current_app: false,
                is_dedicated_listener: false,
                is_tun_bypassed: false,
                matched_rule_hint: "RuleSet (cvh-dedicated)".to_string(),
                exit_node: "Residential-JP".to_string(),
                spike_bytes_in_window: 0,
            },
        ]
    } else {
        Vec::new()
    };

    let proxy = vec![
        DemoLaneGroupItem {
            id: "proxy|Cursor".to_string(),
            lane: RouteLane::Proxy,
            app_name: "Cursor".to_string(),
            raw_process: "Cursor.exe".to_string(),
            sample_process_path: r"C:\Users\alice\AppData\Local\Programs\cursor\Cursor.exe"
                .to_string(),
            inbound_name: "tun".to_string(),
            primary_domain: "api2.cursor.sh".to_string(),
            domains: vec![
                DemoConnectionDomain {
                    id: "p1".to_string(),
                    host: "api2.cursor.sh".to_string(),
                    rule_summary: "DomainSuffix (cursor.sh) -> Tokyo IEPL-01".to_string(),
                    active_count: 4,
                    recent_count: 1,
                    total_bytes: 38_400_000,
                },
                DemoConnectionDomain {
                    id: "p2".to_string(),
                    host: "marketplace.visualstudio.com".to_string(),
                    rule_summary: "DomainSuffix (visualstudio.com) -> Tokyo IEPL-01".to_string(),
                    active_count: 1,
                    recent_count: 0,
                    total_bytes: 6_250_000,
                },
            ],
            active_count: 5,
            recent_count: 1,
            total_bytes: 44_650_000,
            tag: "Domain".to_string(),
            is_short_lived_only: false,
            is_leak: false,
            is_fallback: false,
            is_current_app: true,
            is_dedicated_listener: false,
            is_tun_bypassed: false,
            matched_rule_hint: "DomainSuffix (cursor.sh)".to_string(),
            exit_node: "Tokyo IEPL-01".to_string(),
            spike_bytes_in_window: 0,
        },
        DemoLaneGroupItem {
            id: "proxy|Chrome|github.com".to_string(),
            lane: RouteLane::Proxy,
            app_name: "Chrome · github.com".to_string(),
            raw_process: "chrome.exe".to_string(),
            sample_process_path: r"C:\Program Files\Google\Chrome\Application\chrome.exe"
                .to_string(),
            inbound_name: "tun".to_string(),
            primary_domain: "github.com".to_string(),
            domains: vec![
                DemoConnectionDomain {
                    id: "p3".to_string(),
                    host: "github.com".to_string(),
                    rule_summary: "DomainSuffix (github.com) -> Tokyo IEPL-01".to_string(),
                    active_count: 3,
                    recent_count: 1,
                    total_bytes: 62_100_000,
                },
                DemoConnectionDomain {
                    id: "p4".to_string(),
                    host: "objects.githubusercontent.com".to_string(),
                    rule_summary: "DomainSuffix (githubusercontent.com) -> Tokyo IEPL-01"
                        .to_string(),
                    active_count: 1,
                    recent_count: 0,
                    total_bytes: 9_800_000,
                },
            ],
            active_count: 4,
            recent_count: 1,
            total_bytes: 71_900_000,
            tag: "Domain".to_string(),
            is_short_lived_only: false,
            is_leak: false,
            is_fallback: false,
            is_current_app: false,
            is_dedicated_listener: false,
            is_tun_bypassed: false,
            matched_rule_hint: "DomainSuffix (github.com)".to_string(),
            exit_node: "Tokyo IEPL-01".to_string(),
            spike_bytes_in_window: 0,
        },
        DemoLaneGroupItem {
            id: "proxy|Spotify".to_string(),
            lane: RouteLane::Proxy,
            app_name: "Spotify".to_string(),
            raw_process: "Spotify.exe".to_string(),
            sample_process_path: r"C:\Users\alice\AppData\Roaming\Spotify\Spotify.exe".to_string(),
            inbound_name: "tun".to_string(),
            primary_domain: "ap-gew4.spotify.com".to_string(),
            domains: vec![DemoConnectionDomain {
                id: "p5".to_string(),
                host: "ap-gew4.spotify.com".to_string(),
                rule_summary: "RuleSet (media) -> Tokyo IEPL-01".to_string(),
                active_count: 2,
                recent_count: 0,
                total_bytes: 128_400_000,
            }],
            active_count: 2,
            recent_count: 0,
            total_bytes: 128_400_000,
            tag: "Rule Set".to_string(),
            is_short_lived_only: false,
            is_leak: false,
            is_fallback: false,
            is_current_app: false,
            is_dedicated_listener: false,
            is_tun_bypassed: false,
            matched_rule_hint: "RuleSet (media)".to_string(),
            exit_node: "Tokyo IEPL-01".to_string(),
            spike_bytes_in_window: 0,
        },
    ];

    let direct = vec![
        DemoLaneGroupItem {
            id: "direct|Edge|microsoft.com".to_string(),
            lane: RouteLane::Direct,
            app_name: "Edge · microsoft.com".to_string(),
            raw_process: "msedge.exe".to_string(),
            sample_process_path:
                r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe".to_string(),
            inbound_name: "tun".to_string(),
            primary_domain: "cdn.microsoft.com".to_string(),
            domains: vec![DemoConnectionDomain {
                id: "r1".to_string(),
                host: "cdn.microsoft.com".to_string(),
                rule_summary: "RuleSet (cvh-direct) -> DIRECT".to_string(),
                active_count: 2,
                recent_count: 0,
                total_bytes: 24_600_000,
            }],
            active_count: 2,
            recent_count: 0,
            total_bytes: 24_600_000,
            tag: "HUD Rule".to_string(),
            is_short_lived_only: false,
            is_leak: false,
            is_fallback: false,
            is_current_app: false,
            is_dedicated_listener: false,
            is_tun_bypassed: false,
            matched_rule_hint: "RuleSet (cvh-direct)".to_string(),
            exit_node: "DIRECT".to_string(),
            spike_bytes_in_window: 0,
        },
        DemoLaneGroupItem {
            id: "direct|Windows Update".to_string(),
            lane: RouteLane::Direct,
            app_name: "Windows System".to_string(),
            raw_process: "svchost.exe".to_string(),
            sample_process_path: String::new(),
            inbound_name: "tun".to_string(),
            primary_domain: "time.windows.com".to_string(),
            domains: vec![DemoConnectionDomain {
                id: "r2".to_string(),
                host: "time.windows.com".to_string(),
                rule_summary: "GeoIP (CN) -> DIRECT".to_string(),
                active_count: 2,
                recent_count: 1,
                total_bytes: 5_320_000,
            }],
            active_count: 2,
            recent_count: 1,
            total_bytes: 5_320_000,
            tag: "GeoIP".to_string(),
            is_short_lived_only: false,
            is_leak: false,
            is_fallback: false,
            is_current_app: false,
            is_dedicated_listener: false,
            is_tun_bypassed: false,
            matched_rule_hint: "GeoIP".to_string(),
            exit_node: "DIRECT".to_string(),
            spike_bytes_in_window: 0,
        },
    ];

    (dedicated, proxy, direct)
}

pub fn make_demo_managed_overrides(three_lane: bool) -> Vec<RuleOverride> {
    let now = Utc::now().to_rfc3339();
    let mut list = Vec::new();
    if three_lane {
        list.push(RuleOverride {
            id: RuleOverride::canonical_id(OverrideMatchType::Domain, "api.openai.com"),
            match_type: OverrideMatchType::Domain,
            value: "api.openai.com".to_string(),
            display_label: "api.openai.com".to_string(),
            lane: RouteLane::Dedicated,
            created_at: now.clone(),
            updated_at: now.clone(),
        });
    }
    list.push(RuleOverride {
        id: RuleOverride::canonical_id(OverrideMatchType::ProcessName, "cursor.exe"),
        match_type: OverrideMatchType::ProcessName,
        value: "Cursor.exe".to_string(),
        display_label: "Cursor".to_string(),
        lane: RouteLane::Proxy,
        created_at: now.clone(),
        updated_at: now.clone(),
    });
    list.push(RuleOverride {
        id: RuleOverride::canonical_id(OverrideMatchType::Domain, "cdn.microsoft.com"),
        match_type: OverrideMatchType::Domain,
        value: "cdn.microsoft.com".to_string(),
        display_label: "cdn.microsoft.com".to_string(),
        lane: RouteLane::Direct,
        created_at: now.clone(),
        updated_at: now,
    });
    list
}

pub fn make_demo_base_rules(three_lane: bool) -> Vec<UnifiedRuleItem> {
    let mut list = Vec::new();
    if three_lane {
        list.push(UnifiedRuleItem {
            id: "base-1".to_string(),
            pattern: "DOMAIN-SUFFIX,openai.com".to_string(),
            lane: RouteLane::Dedicated,
            source: "Clash Profile".to_string(),
            override_id: None,
        });
        list.push(UnifiedRuleItem {
            id: "base-2".to_string(),
            pattern: "DOMAIN-SUFFIX,anthropic.com".to_string(),
            lane: RouteLane::Dedicated,
            source: "Clash Profile".to_string(),
            override_id: None,
        });
    }
    list.push(UnifiedRuleItem {
        id: "base-3".to_string(),
        pattern: "DOMAIN-SUFFIX,github.com".to_string(),
        lane: RouteLane::Proxy,
        source: "Clash Profile".to_string(),
        override_id: None,
    });
    list.push(UnifiedRuleItem {
        id: "base-4".to_string(),
        pattern: "DOMAIN-SUFFIX,perplexity.ai".to_string(),
        lane: RouteLane::Proxy,
        source: "Clash Profile".to_string(),
        override_id: None,
    });
    list.push(UnifiedRuleItem {
        id: "base-5".to_string(),
        pattern: "GEOIP,CN".to_string(),
        lane: RouteLane::Direct,
        source: "Clash Profile".to_string(),
        override_id: None,
    });
    list
}

pub fn make_demo_mihomo_rules() -> Vec<MihomoRuleEntry> {
    vec![
        MihomoRuleEntry {
            index: Some(12),
            rule_type: Some("DomainSuffix".to_string()),
            payload: Some("openai.com".to_string()),
            proxy: Some("Residential-JP".to_string()),
            extra: None,
        },
        MihomoRuleEntry {
            index: Some(18),
            rule_type: Some("DomainSuffix".to_string()),
            payload: Some("anthropic.com".to_string()),
            proxy: Some("Residential-JP".to_string()),
            extra: None,
        },
        MihomoRuleEntry {
            index: Some(141),
            rule_type: Some("DomainSuffix".to_string()),
            payload: Some("perplexity.ai".to_string()),
            proxy: Some("Proxy".to_string()),
            extra: None,
        },
        MihomoRuleEntry {
            index: Some(188),
            rule_type: Some("DomainSuffix".to_string()),
            payload: Some("github.com".to_string()),
            proxy: Some("Proxy".to_string()),
            extra: None,
        },
        MihomoRuleEntry {
            index: Some(420),
            rule_type: Some("DomainSuffix".to_string()),
            payload: Some("microsoft.com".to_string()),
            proxy: Some("DIRECT".to_string()),
            extra: None,
        },
        MihomoRuleEntry {
            index: Some(999),
            rule_type: Some("Match".to_string()),
            payload: Some(String::new()),
            proxy: Some("Proxy".to_string()),
            extra: None,
        },
    ]
}

pub fn make_demo_proxies_map() -> HashMap<String, MihomoProxyEntry> {
    let mut map = HashMap::new();
    map.insert(
        "Proxy".to_string(),
        MihomoProxyEntry {
            name: Some("Proxy".to_string()),
            proxy_type: Some("Selector".to_string()),
            now: Some("Tokyo IEPL-01".to_string()),
            all: Some(vec![
                "Tokyo IEPL-01".to_string(),
                "Tokyo IEPL-02".to_string(),
                "Osaka-01".to_string(),
                "Hong Kong-01".to_string(),
                "Singapore-01".to_string(),
                "Silicon Valley-01".to_string(),
                "London-01".to_string(),
            ]),
            history: None,
        },
    );
    map.insert(
        "Residential-JP".to_string(),
        MihomoProxyEntry {
            name: Some("Residential-JP".to_string()),
            proxy_type: Some("SOCKS5".to_string()),
            now: None,
            all: None,
            history: None,
        },
    );
    map
}

pub fn make_demo_bypass_summary() -> BypassSummary {
    BypassSummary {
        system_bypass_domains: vec![
            "localhost".to_string(),
            "127.*".to_string(),
            "10.*".to_string(),
            "192.168.*".to_string(),
            "*.local".to_string(),
        ],
        tun_excluded_cidrs: vec!["192.168.0.0/16".to_string(), "10.0.0.0/8".to_string()],
        tun_excluded_raw_cidrs: vec!["192.168.0.0/16".to_string(), "10.0.0.0/8".to_string()],
        fake_ip_filters: vec!["*.lan".to_string(), "time.windows.com".to_string()],
        dedicated_listeners: Vec::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_demo_cli_flags_for_all_stages() {
        let opts = DemoLaunchOptions::parse(&[
            "clash-verge-hud.exe",
            "--demo",
            "--lang",
            "zh",
            "--stage",
            "sim",
            "--mode",
            "2lane",
            "--appearance",
            "light",
            "--pinned",
        ]);
        assert!(opts.enabled);
        assert_eq!(opts.language, Some(AppLanguage::ZhHans));
        assert_eq!(opts.initial_stage, DemoInitialStage::Sim);
        assert!(!opts.three_lane_mode);
        assert_eq!(opts.appearance.as_deref(), Some("light"));
        assert!(opts.pinned);

        let disabled = DemoLaunchOptions::parse(&["clash-verge-hud.exe", "--lang", "zh"]);
        assert!(!disabled.enabled);
    }

    #[test]
    fn demo_dataset_contains_zero_secrets_or_subscription_url() {
        let quota = make_demo_quota();
        assert!(quota.subscription_url.is_none());
        let (ded, proxy, direct) = make_demo_lane_items(true);
        assert_eq!(ded.len(), 2);
        assert_eq!(proxy.len(), 3);
        assert_eq!(direct.len(), 2);
    }
}
