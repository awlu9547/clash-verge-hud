use crate::alert_guard::{
    compute_guard_degraded, AlertEvent, AlertGuardEngine, AutoPullbackEligibility,
    AutoPullbackRetryTracker, ConnectionClassifier, HandleAlertMode, HudSettingsStore,
    ProxyConnectionSample, ProxyNodeSorter, ProxyRegion, QuotaGuardStatus, StaticIpHealthTracker,
};
use crate::config_reader::{
    default_hud_data_dir, fetch_subscription_userinfo, is_preferred_selector_group_name,
    BypassSummary, ClashConfigReader, QuotaInfo, UnifiedRuleItem,
};
use crate::contracts::{HudSettings, RouteLane, RuleOverride};
use crate::demo_mode::{
    make_demo_base_rules, make_demo_bypass_summary, make_demo_lane_items,
    make_demo_managed_overrides, make_demo_mihomo_rules, make_demo_proxies_map,
    make_demo_proxy_nodes, make_demo_quota, make_demo_settings, DemoInitialStage,
    DemoLaunchOptions,
};
use crate::exit_ip_checker::{
    evaluate as evaluate_exit_ip, normalize_valid_ip, parse_proxy_endpoint, probe_exit_ip,
    ExitIpDriftVerdict, DEFAULT_PROBE_ENDPOINTS,
};
use crate::loopback_server::{LoopbackRuleServer, DEFAULT_LOOPBACK_PORT};
use crate::mihomo_client::{
    MihomoClient, MihomoConnection, MihomoProxyEntry, MihomoRuleApi, MihomoRuleEntry,
};
use crate::route_simulator::{simulate_route, RouteSimulationResult};
use crate::rule_override::{RerouteScope, RuleMountStatus, RuleOverrideManager};
use crate::windows_platform::{DisplayStage, DockAnchor, WindowBackdropMode};
use chrono::{Local, Utc};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ConnectionDomainDetail {
    pub id: String,
    pub host: String,
    pub rule_summary: String,
    pub active_count: usize,
    pub recent_count: usize,
    pub total_bytes: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LaneGroupItem {
    pub id: String,
    pub lane: RouteLane,
    pub app_name: String,
    pub raw_process: String,
    pub sample_process_path: String,
    pub inbound_name: String,
    pub primary_domain: String,
    pub domains: Vec<ConnectionDomainDetail>,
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
pub struct ProxyNodeItem {
    pub name: String,
    pub node_type: String,
    pub is_current: bool,
    pub region: Option<ProxyRegion>,
    pub is_free: bool,
    pub delay_ms: Option<i32>,
    pub is_testing: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ActionFeedbackToast {
    pub message: String,
    pub is_error: bool,
    pub show_undo: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SpikeBannerInfo {
    pub app_name: String,
    pub bytes: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RecentAutoHealInfo {
    pub target_label: String,
    pub can_undo: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DemoUiHint {
    pub enabled: bool,
    pub initial_stage: DemoInitialStage,
    pub appearance: Option<String>,
    pub pinned: bool,
}

/// Complete serializable snapshot sent to the WebView frontend.
/// Privacy guarantee: `QuotaInfo.subscription_url` is `#[serde(skip)]` and controller `secret`
/// is never stored here; only `has_subscription_url: bool` is surfaced for UI button visibility.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HudSnapshot {
    pub app_version: String,
    pub demo: DemoUiHint,
    pub stage: DisplayStage,
    pub dock_anchor: DockAnchor,
    pub backdrop_mode: WindowBackdropMode,
    pub settings: HudSettings,
    pub autostart_enabled: bool,
    pub is_connected: bool,
    pub last_poll_error: Option<String>,
    pub quota: QuotaInfo,
    pub has_subscription_url: bool,
    pub is_refreshing_quota: bool,
    pub upload_speed_bps: f64,
    pub download_speed_bps: f64,
    pub main_selector_group_name: String,
    pub proxy_lane_short_name: String,
    pub dedicated_lane_display_name: String,
    pub available_selector_groups: Vec<String>,
    pub available_dedicated_proxy_candidates: Vec<String>,
    pub primary_dedicated_proxy_name: Option<String>,
    pub proxy_nodes: Vec<ProxyNodeItem>,
    pub available_regions: Vec<ProxyRegion>,
    pub current_active_node_delay_ms: Option<i32>,
    pub is_switching_proxy_node: bool,
    pub switching_node_name: Option<String>,
    pub is_batch_testing_delays: bool,
    pub is_auto_selecting_fastest_node: bool,
    pub dedicated_items: Vec<LaneGroupItem>,
    pub proxy_items: Vec<LaneGroupItem>,
    pub direct_items: Vec<LaneGroupItem>,
    pub inner_filtered_count: usize,
    pub rejected_count: usize,
    pub managed_overrides: Vec<RuleOverride>,
    pub clash_base_rules: Vec<UnifiedRuleItem>,
    pub total_rules_count: usize,
    pub bypass_summary: BypassSummary,
    pub mount_status: RuleMountStatus,
    pub active_script_is_global_fallback: bool,
    pub is_mounted_script_outdated: bool,
    pub loopback_listening: bool,
    pub loopback_error: Option<String>,
    pub is_applying_rule_change: bool,
    pub can_undo: bool,
    pub latest_undo_description: Option<String>,
    pub alert_mode: HandleAlertMode,
    pub quota_guard_status: QuotaGuardStatus,
    pub active_leak_item: Option<LaneGroupItem>,
    pub persistent_auto_heal_failure_label: Option<String>,
    pub is_guard_degraded: bool,
    pub guard_degraded_summary: Option<String>,
    pub is_static_ip_unhealthy: bool,
    pub static_ip_latency_ms: Option<i32>,
    pub is_probing_static_ip_health: bool,
    pub is_exit_ip_drifted: bool,
    pub detected_dedicated_exit_ip: Option<String>,
    pub exit_ip_probe_error: Option<String>,
    pub auto_detected_exit_probe_proxy: Option<String>,
    pub is_probing_exit_ip: bool,
    pub active_spike_banner: Option<SpikeBannerInfo>,
    pub recent_auto_heal: Option<RecentAutoHealInfo>,
    pub feedback_toast: Option<ActionFeedbackToast>,
}

struct DemoMutableState {
    overrides: Vec<RuleOverride>,
    undo_stack: Vec<(Vec<RuleOverride>, String)>,
    proxy_nodes: Vec<ProxyNodeItem>,
}

struct LiveRuntimeState {
    stage: DisplayStage,
    dock_anchor: DockAnchor,
    backdrop_mode: WindowBackdropMode,
    settings: HudSettings,
    autostart_enabled: bool,
    is_connected: bool,
    has_completed_initial_check: bool,
    last_poll_error: Option<String>,
    quota: QuotaInfo,
    is_refreshing_quota: bool,
    upload_speed_bps: f64,
    download_speed_bps: f64,
    prev_upload_total: Option<i64>,
    prev_download_total: Option<i64>,
    prev_speed_ts: Option<i64>,
    main_selector_group_name: String,
    available_selector_groups: Vec<String>,
    custom_proxy_names: Vec<String>,
    dedicated_listener_names: HashSet<String>,
    active_script_path: Option<PathBuf>,
    active_script_is_global_fallback: bool,
    proxies: HashMap<String, MihomoProxyEntry>,
    mihomo_rules: Vec<MihomoRuleEntry>,
    node_delays: HashMap<String, i32>,
    testing_nodes: HashSet<String>,
    is_switching_proxy_node: bool,
    switching_node_name: Option<String>,
    is_batch_testing_delays: bool,
    is_auto_selecting_fastest_node: bool,
    last_live_connections: Vec<MihomoConnection>,
    dedicated_items: Vec<LaneGroupItem>,
    proxy_items: Vec<LaneGroupItem>,
    direct_items: Vec<LaneGroupItem>,
    inner_filtered_count: usize,
    rejected_count: usize,
    clash_base_rules: Vec<UnifiedRuleItem>,
    bypass_summary: BypassSummary,
    mount_status: RuleMountStatus,
    is_applying_rule_change: bool,
    alert_engine: AlertGuardEngine,
    retry_tracker: AutoPullbackRetryTracker,
    observed_subdomains_by_parent: HashMap<String, HashSet<String>>,
    static_health_tracker: StaticIpHealthTracker,
    is_probing_static_ip_health: bool,
    last_static_probe_ts: i64,
    is_exit_ip_drifted: bool,
    detected_dedicated_exit_ip: Option<String>,
    exit_ip_probe_error: Option<String>,
    is_probing_exit_ip: bool,
    last_exit_ip_probe_ts: i64,
    quota_guard_status: QuotaGuardStatus,
    active_spike_banner: Option<SpikeBannerInfo>,
    recent_auto_heal: Option<RecentAutoHealInfo>,
    feedback_toast: Option<ActionFeedbackToast>,
    last_config_refresh_ts: i64,
    last_rules_refresh_ts: i64,
    demo_state: Option<DemoMutableState>,
}

pub struct HudService {
    pub demo_options: DemoLaunchOptions,
    settings_store: Option<HudSettingsStore>,
    config_reader: ClashConfigReader,
    mihomo: Arc<MihomoClient>,
    loopback: LoopbackRuleServer,
    rule_manager: Option<RuleOverrideManager>,
    state: Mutex<LiveRuntimeState>,
}

impl HudService {
    pub fn new(demo_options: DemoLaunchOptions) -> Self {
        let initial_stage = if demo_options.enabled {
            match demo_options.initial_stage {
                DemoInitialStage::Pill => DisplayStage::Pill,
                DemoInitialStage::Peek => DisplayStage::Peek,
                DemoInitialStage::Drawer
                | DemoInitialStage::Nodes
                | DemoInitialStage::Sim
                | DemoInitialStage::Rules
                | DemoInitialStage::Settings => DisplayStage::Drawer,
            }
        } else {
            DisplayStage::Pill
        };

        if demo_options.enabled {
            let settings = make_demo_settings(&demo_options);
            let quota = make_demo_quota();
            let (raw_nodes, node_delays) = make_demo_proxy_nodes();
            let proxy_nodes = raw_nodes
                .into_iter()
                .map(|n| ProxyNodeItem {
                    name: n.name,
                    node_type: n.node_type,
                    is_current: n.is_current,
                    region: n.region,
                    is_free: n.is_free,
                    delay_ms: n.delay_ms,
                    is_testing: n.is_testing,
                })
                .collect();
            let (d_raw, p_raw, r_raw) = make_demo_lane_items(demo_options.three_lane_mode);
            let convert_items = |items: Vec<crate::demo_mode::DemoLaneGroupItem>| -> Vec<LaneGroupItem> {
                items
                    .into_iter()
                    .map(|i| LaneGroupItem {
                        id: i.id,
                        lane: i.lane,
                        app_name: i.app_name,
                        raw_process: i.raw_process,
                        sample_process_path: i.sample_process_path,
                        inbound_name: i.inbound_name,
                        primary_domain: i.primary_domain,
                        domains: i
                            .domains
                            .into_iter()
                            .map(|d| ConnectionDomainDetail {
                                id: d.id,
                                host: d.host,
                                rule_summary: d.rule_summary,
                                active_count: d.active_count,
                                recent_count: d.recent_count,
                                total_bytes: d.total_bytes,
                            })
                            .collect(),
                        active_count: i.active_count,
                        recent_count: i.recent_count,
                        total_bytes: i.total_bytes,
                        tag: i.tag,
                        is_short_lived_only: i.is_short_lived_only,
                        is_leak: i.is_leak,
                        is_fallback: i.is_fallback,
                        is_current_app: i.is_current_app,
                        is_dedicated_listener: i.is_dedicated_listener,
                        is_tun_bypassed: i.is_tun_bypassed,
                        matched_rule_hint: i.matched_rule_hint,
                        exit_node: i.exit_node,
                        spike_bytes_in_window: i.spike_bytes_in_window,
                    })
                    .collect()
            };
            let dedicated_items = convert_items(d_raw);
            let proxy_items = convert_items(p_raw);
            let direct_items = convert_items(r_raw);
            let overrides = make_demo_managed_overrides(demo_options.three_lane_mode);
            let base_rules = make_demo_base_rules(demo_options.three_lane_mode);
            let mihomo_rules = make_demo_mihomo_rules();
            let proxies = make_demo_proxies_map();
            let bypass_summary = make_demo_bypass_summary();

            let mut alert_engine = AlertGuardEngine::new(settings.clone());
            let (quota_guard_status, _) = alert_engine.evaluate_quota_only(
                &quota,
                Utc::now().timestamp(),
                Local::now().date_naive(),
            );
            let mut static_health_tracker = StaticIpHealthTracker::default();
            if demo_options.three_lane_mode {
                let _ = static_health_tracker.record_probe(Some(82), Utc::now().timestamp());
            }

            let runtime = LiveRuntimeState {
                stage: initial_stage,
                dock_anchor: DockAnchor::default(),
                backdrop_mode: WindowBackdropMode::Fallback,
                settings,
                autostart_enabled: false,
                is_connected: true,
                has_completed_initial_check: true,
                last_poll_error: None,
                quota,
                is_refreshing_quota: false,
                upload_speed_bps: 38_400.0,
                download_speed_bps: 2_640_000.0,
                prev_upload_total: None,
                prev_download_total: None,
                prev_speed_ts: None,
                main_selector_group_name: "Proxy".to_string(),
                available_selector_groups: vec!["Proxy".to_string(), "Streaming".to_string()],
                custom_proxy_names: vec!["Residential-JP".to_string()],
                dedicated_listener_names: HashSet::new(),
                active_script_path: None,
                active_script_is_global_fallback: false,
                proxies: proxies.clone(),
                mihomo_rules: mihomo_rules.clone(),
                node_delays: node_delays.clone(),
                testing_nodes: HashSet::new(),
                is_switching_proxy_node: false,
                switching_node_name: None,
                is_batch_testing_delays: false,
                is_auto_selecting_fastest_node: false,
                last_live_connections: Vec::new(),
                dedicated_items: dedicated_items.clone(),
                proxy_items: proxy_items.clone(),
                direct_items: direct_items.clone(),
                inner_filtered_count: 1,
                rejected_count: 4,
                clash_base_rules: base_rules.clone(),
                bypass_summary: bypass_summary.clone(),
                mount_status: RuleMountStatus::Ready,
                is_applying_rule_change: false,
                alert_engine,
                retry_tracker: AutoPullbackRetryTracker::default(),
                observed_subdomains_by_parent: HashMap::new(),
                static_health_tracker,
                is_probing_static_ip_health: false,
                last_static_probe_ts: 0,
                is_exit_ip_drifted: false,
                detected_dedicated_exit_ip: Some("203.0.113.10".to_string()),
                exit_ip_probe_error: None,
                is_probing_exit_ip: false,
                last_exit_ip_probe_ts: 0,
                quota_guard_status,
                active_spike_banner: None,
                recent_auto_heal: None,
                feedback_toast: None,
                last_config_refresh_ts: 0,
                last_rules_refresh_ts: 0,
                demo_state: Some(DemoMutableState {
                    overrides,
                    undo_stack: Vec::new(),
                    proxy_nodes,
                }),
            };

            return Self {
                demo_options,
                settings_store: None,
                config_reader: ClashConfigReader::default(),
                mihomo: Arc::new(MihomoClient::default()),
                loopback: LoopbackRuleServer::new(0),
                rule_manager: None,
                state: Mutex::new(runtime),
            };
        }

        // Live Windows runtime initialization
        let data_dir = default_hud_data_dir();
        let settings_store = HudSettingsStore::new(data_dir.clone());
        let settings = settings_store.load();
        let mihomo = Arc::new(MihomoClient::default());
        mihomo.set_custom_socket_path(&settings.custom_socket_path);

        let loopback = LoopbackRuleServer::new(DEFAULT_LOOPBACK_PORT);
        let config_reader = ClashConfigReader::default();
        let configured_ded: HashSet<String> = settings
            .dedicated_proxy_names
            .iter()
            .filter(|s| !s.trim().is_empty())
            .cloned()
            .collect();
        let initial_cfg = config_reader.load_snapshot(QuotaInfo::default(), &configured_ded);

        if let Some(legacy_alias) =
            RuleOverrideManager::extract_legacy_proxy_alias_path(initial_cfg.active_script_path.as_deref())
        {
            loopback.set_legacy_proxy_alias_path(Some(legacy_alias));
        }
        let mihomo_rule_api: Arc<dyn MihomoRuleApi> = mihomo.clone();
        let rule_manager = RuleOverrideManager::new(data_dir, loopback.clone(), mihomo_rule_api);

        let mut alert_engine = AlertGuardEngine::new(settings.clone());
        let (quota_guard_status, _) = alert_engine.evaluate_quota_only(
            &initial_cfg.quota,
            Utc::now().timestamp(),
            Local::now().date_naive(),
        );
        let main_group = if !settings.main_selector_group_override.trim().is_empty() {
            settings.main_selector_group_override.trim().to_string()
        } else if !initial_cfg.main_selector_group_name.is_empty() {
            initial_cfg.main_selector_group_name.clone()
        } else {
            "Proxy".to_string()
        };

        let runtime = LiveRuntimeState {
            stage: initial_stage,
            dock_anchor: DockAnchor::default(),
            backdrop_mode: WindowBackdropMode::Fallback,
            settings,
            autostart_enabled: false,
            is_connected: false,
            has_completed_initial_check: false,
            last_poll_error: Some("Connecting to Clash Verge Rev…".to_string()),
            quota: initial_cfg.quota,
            is_refreshing_quota: false,
            upload_speed_bps: 0.0,
            download_speed_bps: 0.0,
            prev_upload_total: None,
            prev_download_total: None,
            prev_speed_ts: None,
            main_selector_group_name: main_group,
            available_selector_groups: Vec::new(),
            custom_proxy_names: initial_cfg.custom_proxy_names,
            dedicated_listener_names: initial_cfg.dedicated_listener_names,
            active_script_path: initial_cfg.active_script_path,
            active_script_is_global_fallback: initial_cfg.active_script_is_global_fallback,
            proxies: HashMap::new(),
            mihomo_rules: Vec::new(),
            node_delays: HashMap::new(),
            testing_nodes: HashSet::new(),
            is_switching_proxy_node: false,
            switching_node_name: None,
            is_batch_testing_delays: false,
            is_auto_selecting_fastest_node: false,
            last_live_connections: Vec::new(),
            dedicated_items: Vec::new(),
            proxy_items: Vec::new(),
            direct_items: Vec::new(),
            inner_filtered_count: 0,
            rejected_count: 0,
            clash_base_rules: initial_cfg.unified_rules,
            bypass_summary: initial_cfg.bypass_summary,
            mount_status: RuleMountStatus::NotMounted,
            is_applying_rule_change: false,
            alert_engine,
            retry_tracker: AutoPullbackRetryTracker::default(),
            observed_subdomains_by_parent: HashMap::new(),
            static_health_tracker: StaticIpHealthTracker::default(),
            is_probing_static_ip_health: false,
            last_static_probe_ts: 0,
            is_exit_ip_drifted: false,
            detected_dedicated_exit_ip: None,
            exit_ip_probe_error: None,
            is_probing_exit_ip: false,
            last_exit_ip_probe_ts: 0,
            quota_guard_status,
            active_spike_banner: None,
            recent_auto_heal: None,
            feedback_toast: None,
            last_config_refresh_ts: Utc::now().timestamp(),
            last_rules_refresh_ts: 0,
            demo_state: None,
        };

        Self {
            demo_options,
            settings_store: Some(settings_store),
            config_reader,
            mihomo,
            loopback,
            rule_manager: Some(rule_manager),
            state: Mutex::new(runtime),
        }
    }

    pub fn start_loopback_if_live(&self) {
        if !self.demo_options.enabled {
            self.loopback.start();
        }
    }

    pub fn shutdown(&self) {
        if !self.demo_options.enabled {
            self.loopback.stop();
        }
    }

    pub fn set_stage(&self, stage: DisplayStage) {
        if let Ok(mut s) = self.state.lock() {
            s.stage = stage;
        }
    }

    pub fn current_stage(&self) -> DisplayStage {
        self.state
            .lock()
            .map(|s| s.stage)
            .unwrap_or(DisplayStage::Pill)
    }

    pub fn set_backdrop_mode(&self, mode: WindowBackdropMode) {
        if let Ok(mut s) = self.state.lock() {
            s.backdrop_mode = mode;
        }
    }

    pub fn set_dock_anchor(&self, anchor: DockAnchor) {
        if let Ok(mut s) = self.state.lock() {
            s.dock_anchor = anchor;
        }
    }

    pub fn dock_anchor(&self) -> DockAnchor {
        self.state
            .lock()
            .map(|s| s.dock_anchor)
            .unwrap_or_default()
    }

    pub fn set_autostart_flag(&self, enabled: bool) {
        if let Ok(mut s) = self.state.lock() {
            s.autostart_enabled = enabled;
        }
    }

    pub fn snapshot(&self) -> HudSnapshot {
        let s = self.state.lock().expect("hud state lock");
        let managed_overrides = if let Some(ref d) = s.demo_state {
            d.overrides.clone()
        } else if let Some(ref rm) = self.rule_manager {
            rm.overrides()
        } else {
            Vec::new()
        };

        let can_undo = if let Some(ref d) = s.demo_state {
            !d.undo_stack.is_empty()
        } else if let Some(ref rm) = self.rule_manager {
            rm.can_undo()
        } else {
            false
        };

        let latest_undo_description = if let Some(ref d) = s.demo_state {
            d.undo_stack.last().map(|(_, desc)| desc.clone())
        } else if let Some(ref rm) = self.rule_manager {
            rm.latest_undo_description()
        } else {
            None
        };

        let dedicated_display = resolved_dedicated_label(&s.settings);
        let proxy_short = resolved_proxy_short_name(&s.quota.profile_name);
        let effective_ded_names = effective_dedicated_proxy_names(&s);
        let primary_ded = primary_dedicated_proxy_name(&s, &effective_ded_names);

        let proxy_nodes = if let Some(ref d) = s.demo_state {
            d.proxy_nodes.clone()
        } else {
            build_live_proxy_nodes(&s)
        };
        let raw_node_names: Vec<String> = proxy_nodes.iter().map(|n| n.name.clone()).collect();
        let available_regions = ProxyNodeSorter::available_regions(&raw_node_names);
        let current_active_node_delay_ms = s.node_delays.get(&s.quota.active_node).copied();

        let active_leak_item = s
            .proxy_items
            .iter()
            .chain(s.direct_items.iter())
            .find(|i| i.is_leak)
            .cloned();
        let persistent_failure_label = s.retry_tracker.primary_persistent_failure_label();

        let is_guard_degraded = compute_guard_degraded(
            s.settings.enable_dedicated_lane,
            s.settings.enable_high_risk_guard,
            s.is_connected,
            s.mount_status,
            s.has_completed_initial_check,
        );
        let guard_degraded_summary = if !is_guard_degraded {
            None
        } else if !s.is_connected {
            Some("Clash core disconnected".to_string())
        } else if s.mount_status == RuleMountStatus::MountedPendingReload {
            Some("Reload profile in Clash Verge to activate guard".to_string())
        } else {
            Some("Enable Hot-Reroute to activate AI Guard".to_string())
        };

        let is_static_unhealthy =
            s.settings.enable_dedicated_lane && s.static_health_tracker.is_unhealthy();
        let is_drifted = s.settings.enable_dedicated_lane
            && s.settings.enable_exit_ip_drift_check
            && s.is_exit_ip_drifted;

        let has_amber = s.quota_guard_status.has_warning() || s.active_spike_banner.is_some();
        let alert_mode = HandleAlertMode::resolve(
            active_leak_item.is_some(),
            persistent_failure_label.is_some(),
            is_drifted,
            is_guard_degraded,
            is_static_unhealthy,
            has_amber,
        );

        let is_mounted_script_outdated = if self.demo_options.enabled {
            false
        } else {
            RuleOverrideManager::mounted_script_needs_update(
                s.active_script_path.as_deref(),
                &s.main_selector_group_name,
                primary_ded.as_deref().unwrap_or(""),
                s.settings.dedicated_block_udp,
                s.settings.enable_dedicated_lane,
            )
        };

        let auto_detected_probe_proxy = s
            .bypass_summary
            .dedicated_listeners
            .first()
            .map(|l| format!("http://127.0.0.1:{}", l.port));

        let mut ded_candidates = s.custom_proxy_names.clone();
        for name in &s.settings.dedicated_proxy_names {
            if !name.is_empty() && !ded_candidates.contains(name) {
                ded_candidates.push(name.clone());
            }
        }
        ded_candidates.sort();

        let total_rules_count = managed_overrides.len() + s.clash_base_rules.len();

        HudSnapshot {
            app_version: env!("CARGO_PKG_VERSION").to_string(),
            demo: DemoUiHint {
                enabled: self.demo_options.enabled,
                initial_stage: self.demo_options.initial_stage,
                appearance: self.demo_options.appearance.clone(),
                pinned: self.demo_options.pinned,
            },
            stage: s.stage,
            dock_anchor: s.dock_anchor,
            backdrop_mode: s.backdrop_mode,
            settings: s.settings.clone(),
            autostart_enabled: s.autostart_enabled,
            is_connected: s.is_connected,
            last_poll_error: s.last_poll_error.clone(),
            quota: s.quota.clone(),
            has_subscription_url: s.quota.subscription_url.is_some(),
            is_refreshing_quota: s.is_refreshing_quota,
            upload_speed_bps: s.upload_speed_bps,
            download_speed_bps: s.download_speed_bps,
            main_selector_group_name: s.main_selector_group_name.clone(),
            proxy_lane_short_name: proxy_short,
            dedicated_lane_display_name: dedicated_display,
            available_selector_groups: s.available_selector_groups.clone(),
            available_dedicated_proxy_candidates: ded_candidates,
            primary_dedicated_proxy_name: primary_ded,
            proxy_nodes,
            available_regions,
            current_active_node_delay_ms,
            is_switching_proxy_node: s.is_switching_proxy_node,
            switching_node_name: s.switching_node_name.clone(),
            is_batch_testing_delays: s.is_batch_testing_delays,
            is_auto_selecting_fastest_node: s.is_auto_selecting_fastest_node,
            dedicated_items: s.dedicated_items.clone(),
            proxy_items: s.proxy_items.clone(),
            direct_items: s.direct_items.clone(),
            inner_filtered_count: s.inner_filtered_count,
            rejected_count: s.rejected_count,
            managed_overrides,
            clash_base_rules: s.clash_base_rules.clone(),
            total_rules_count,
            bypass_summary: s.bypass_summary.clone(),
            mount_status: s.mount_status,
            active_script_is_global_fallback: s.active_script_is_global_fallback,
            is_mounted_script_outdated,
            loopback_listening: if self.demo_options.enabled {
                true
            } else {
                self.loopback.is_listening()
            },
            loopback_error: if self.demo_options.enabled {
                None
            } else {
                self.loopback.last_error()
            },
            is_applying_rule_change: s.is_applying_rule_change,
            can_undo,
            latest_undo_description,
            alert_mode,
            quota_guard_status: s.quota_guard_status.clone(),
            active_leak_item,
            persistent_auto_heal_failure_label: persistent_failure_label,
            is_guard_degraded,
            guard_degraded_summary,
            is_static_ip_unhealthy: is_static_unhealthy,
            static_ip_latency_ms: s.static_health_tracker.latest_latency_ms(),
            is_probing_static_ip_health: s.is_probing_static_ip_health,
            is_exit_ip_drifted: is_drifted,
            detected_dedicated_exit_ip: s.detected_dedicated_exit_ip.clone(),
            exit_ip_probe_error: s.exit_ip_probe_error.clone(),
            auto_detected_exit_probe_proxy: auto_detected_probe_proxy,
            is_probing_exit_ip: s.is_probing_exit_ip,
            active_spike_banner: s.active_spike_banner.clone(),
            recent_auto_heal: s.recent_auto_heal.clone(),
            feedback_toast: s.feedback_toast.clone(),
        }
    }

    pub fn update_settings(&self, mut next: HudSettings) -> Result<HudSnapshot, String> {
        // Sanitize high-risk keywords so URLs with query tokens are never persisted.
        let mut clean_kws = Vec::new();
        for raw in &next.high_risk_keywords {
            if let Some(clean) = AlertGuardEngine::sanitize_high_risk_keyword(raw) {
                if !clean_kws.contains(&clean) {
                    clean_kws.push(clean);
                }
            }
        }
        next.high_risk_keywords = clean_kws;

        if !next.expected_dedicated_exit_ip.trim().is_empty() {
            match normalize_valid_ip(&next.expected_dedicated_exit_ip) {
                Some(ip) => next.expected_dedicated_exit_ip = ip,
                None => return Err("Invalid expected exit IP address (IPv4 or IPv6).".to_string()),
            }
        }
        if !next.dedicated_exit_probe_proxy.trim().is_empty() {
            match parse_proxy_endpoint(&next.dedicated_exit_probe_proxy) {
                Some(ep) => next.dedicated_exit_probe_proxy = ep.display_string(),
                None => {
                    return Err(
                        "Invalid probe proxy URL (use http://host:port or socks5://host:port)."
                            .to_string(),
                    );
                }
            }
        }
        if !next.static_ip_cycle_start_iso.trim().is_empty()
            && AlertGuardEngine::parse_iso_date(&next.static_ip_cycle_start_iso).is_none()
        {
            return Err("Invalid start date (expected YYYY-MM-DD).".to_string());
        }

        if let Some(ref store) = self.settings_store {
            store
                .save(&next)
                .map_err(|e| format!("Failed to save settings: {e}"))?;
        }
        if !self.demo_options.enabled {
            self.mihomo.set_custom_socket_path(&next.custom_socket_path);
        }

        {
            let mut s = self.state.lock().expect("hud state lock");
            let prev_socket = s.settings.custom_socket_path.clone();
            let prev_ded_enabled = s.settings.enable_dedicated_lane;
            s.settings = next.clone();
            if !next.main_selector_group_override.trim().is_empty() {
                s.main_selector_group_name = next.main_selector_group_override.trim().to_string();
            }
            s.alert_engine.update_settings(next.clone());
            let quota_snapshot = s.quota.clone();
            let (q_status, _) = s.alert_engine.evaluate_quota_only(
                &quota_snapshot,
                Utc::now().timestamp(),
                Local::now().date_naive(),
            );
            s.quota_guard_status = q_status;
            if !next.enable_dedicated_lane {
                s.is_exit_ip_drifted = false;
                s.static_health_tracker.reset();
                s.retry_tracker.clear_all();
            }
            if prev_socket != next.custom_socket_path || prev_ded_enabled != next.enable_dedicated_lane
            {
                s.last_config_refresh_ts = 0;
            }
        }

        Ok(self.snapshot())
    }

    pub fn renew_static_ip_cycle_now(&self) -> Result<HudSnapshot, String> {
        let mut next = self.state.lock().expect("hud state lock").settings.clone();
        let today = Local::now().date_naive();
        if let Some(rolled) = AlertGuardEngine::rolled_over_cycle_start_iso(
            &next.static_ip_cycle_start_iso,
            next.static_ip_cycle_days,
            today,
        ) {
            let today_iso = AlertGuardEngine::format_iso_date(today);
            next.static_ip_cycle_start_iso = if rolled == next.static_ip_cycle_start_iso {
                today_iso
            } else {
                rolled
            };
        } else {
            next.static_ip_cycle_start_iso = AlertGuardEngine::format_iso_date(today);
        }
        let _ = self.update_settings(next)?;
        self.set_toast(ActionFeedbackToast {
            message: "Static IP renewal cycle updated.".to_string(),
            is_error: false,
            show_undo: false,
        });
        Ok(self.snapshot())
    }

    pub fn simulate_route_query(&self, raw_query: &str) -> Option<RouteSimulationResult> {
        let s = self.state.lock().expect("hud state lock");
        let overrides = if let Some(ref d) = s.demo_state {
            d.overrides.clone()
        } else if let Some(ref rm) = self.rule_manager {
            rm.overrides()
        } else {
            Vec::new()
        };
        let ded_names = effective_dedicated_proxy_names(&s);
        let primary_ded = primary_dedicated_proxy_name(&s, &ded_names);
        simulate_route(
            raw_query,
            &overrides,
            s.mount_status,
            &s.mihomo_rules,
            &s.proxies,
            &ded_names,
            primary_ded.as_deref(),
            s.settings.dedicated_block_udp,
            &s.bypass_summary,
            &s.quota.active_node,
            &s.main_selector_group_name,
        )
    }

    pub async fn select_proxy_node(&self, node_name: String) -> Result<HudSnapshot, String> {
        if self.demo_options.enabled {
            let mut s = self.state.lock().expect("hud state lock");
            s.quota.active_node = node_name.clone();
            if let Some(entry) = s.proxies.get_mut("Proxy") {
                entry.now = Some(node_name.clone());
            }
            if let Some(ref mut d) = s.demo_state {
                for n in &mut d.proxy_nodes {
                    n.is_current = n.name == node_name;
                }
            }
            s.feedback_toast = Some(ActionFeedbackToast {
                message: format!("Switched to {node_name}"),
                is_error: false,
                show_undo: false,
            });
            drop(s);
            return Ok(self.snapshot());
        }

        let group = {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_switching_proxy_node = true;
            s.switching_node_name = Some(node_name.clone());
            s.main_selector_group_name.clone()
        };

        let res = self.mihomo.select_proxy_async(&group, &node_name).await;
        {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_switching_proxy_node = false;
            s.switching_node_name = None;
            match res {
                Ok(()) => {
                    s.quota.active_node = node_name.clone();
                    if let Some(entry) = s.proxies.get_mut(&group) {
                        entry.now = Some(node_name.clone());
                    }
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: format!("Switched to {node_name}"),
                        is_error: false,
                        show_undo: false,
                    });
                }
                Err(err) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: format!("Switch failed: {err}"),
                        is_error: true,
                        show_undo: false,
                    });
                }
            }
        }
        Ok(self.snapshot())
    }

    pub async fn test_single_node_delay(&self, node_name: String) -> Result<HudSnapshot, String> {
        if self.demo_options.enabled {
            let mut s = self.state.lock().expect("hud state lock");
            let next_ms = s
                .node_delays
                .get(&node_name)
                .copied()
                .map(|ms| (ms - 3).max(24))
                .unwrap_or(58);
            s.node_delays.insert(node_name.clone(), next_ms);
            if let Some(ref mut d) = s.demo_state {
                if let Some(item) = d.proxy_nodes.iter_mut().find(|n| n.name == node_name) {
                    item.delay_ms = Some(next_ms);
                }
            }
            drop(s);
            return Ok(self.snapshot());
        }

        {
            let mut s = self.state.lock().expect("hud state lock");
            s.testing_nodes.insert(node_name.clone());
        }
        let delay = self
            .mihomo
            .test_proxy_delay_async(
                &node_name,
                "https://www.gstatic.com/generate_204",
                3500,
            )
            .await;
        {
            let mut s = self.state.lock().expect("hud state lock");
            s.testing_nodes.remove(&node_name);
            let ms = match delay {
                Ok(v) => v as i32,
                Err(_) => -1,
            };
            s.node_delays.insert(node_name, ms);
        }
        Ok(self.snapshot())
    }

    pub async fn test_region_node_delays(
        &self,
        region: Option<ProxyRegion>,
    ) -> Result<HudSnapshot, String> {
        if self.demo_options.enabled {
            let mut s = self.state.lock().expect("hud state lock");
            s.feedback_toast = Some(ActionFeedbackToast {
                message: "Node latency benchmark complete.".to_string(),
                is_error: false,
                show_undo: false,
            });
            drop(s);
            return Ok(self.snapshot());
        }

        let targets: Vec<String> = {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_batch_testing_delays = true;
            build_live_proxy_nodes(&s)
                .into_iter()
                .filter(|n| region.is_none() || n.region == region)
                .take(16)
                .map(|n| n.name)
                .collect()
        };

        let mut handles = Vec::new();
        for name in targets {
            let client = self.mihomo.clone();
            handles.push(tokio::spawn(async move {
                let res = client
                    .test_proxy_delay_async(
                        &name,
                        "https://www.gstatic.com/generate_204",
                        3500,
                    )
                    .await;
                (name, res.map(|v| v as i32).unwrap_or(-1))
            }));
        }

        let mut results = Vec::new();
        for handle in handles {
            if let Ok(pair) = handle.await {
                results.push(pair);
            }
        }

        {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_batch_testing_delays = false;
            for (name, ms) in results {
                s.node_delays.insert(name, ms);
            }
        }
        Ok(self.snapshot())
    }

    pub async fn switch_to_fastest_node(
        &self,
        region: Option<ProxyRegion>,
    ) -> Result<HudSnapshot, String> {
        if self.demo_options.enabled {
            let best_name = {
                let s = self.state.lock().expect("hud state lock");
                s.demo_state
                    .as_ref()
                    .and_then(|d| {
                        d.proxy_nodes
                            .iter()
                            .filter(|n| region.is_none() || n.region == region)
                            .min_by_key(|n| n.delay_ms.unwrap_or(i32::MAX))
                            .map(|n| (n.name.clone(), n.delay_ms.unwrap_or(36)))
                    })
            };
            if let Some((best, ms)) = best_name {
                let _ = self.select_proxy_node(best.clone()).await?;
                self.set_toast(ActionFeedbackToast {
                    message: format!("Switched to fastest: {best} ({ms} ms)"),
                    is_error: false,
                    show_undo: false,
                });
            }
            return Ok(self.snapshot());
        }

        let candidates: Vec<String> = {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_auto_selecting_fastest_node = true;
            let raw_names = s
                .proxies
                .get(&s.main_selector_group_name)
                .and_then(|g| g.all.clone())
                .unwrap_or_default();
            let ded = effective_dedicated_proxy_names(&s);
            let non_ded: Vec<String> = raw_names
                .into_iter()
                .filter(|n| !ded.contains(n))
                .collect();
            ProxyNodeSorter::eligible_fastest_candidates(&non_ded, region)
        };

        let mut handles = Vec::new();
        for name in candidates {
            let client = self.mihomo.clone();
            handles.push(tokio::spawn(async move {
                let res = client
                    .test_proxy_delay_async(
                        &name,
                        "https://www.gstatic.com/generate_204",
                        3500,
                    )
                    .await;
                (name, res.ok().map(|v| v as i32))
            }));
        }

        let mut best: Option<(String, i32)> = None;
        let mut all_delays = Vec::new();
        for handle in handles {
            if let Ok((name, delay_opt)) = handle.await {
                if let Some(ms) = delay_opt {
                    all_delays.push((name.clone(), ms));
                    if best.as_ref().map_or(true, |(_, b_ms)| ms < *b_ms) {
                        best = Some((name, ms));
                    }
                } else {
                    all_delays.push((name, -1));
                }
            }
        }

        let group = {
            let mut s = self.state.lock().expect("hud state lock");
            for (name, ms) in all_delays {
                s.node_delays.insert(name, ms);
            }
            s.main_selector_group_name.clone()
        };

        if let Some((best_name, best_ms)) = best {
            let res = self.mihomo.select_proxy_async(&group, &best_name).await;
            let mut s = self.state.lock().expect("hud state lock");
            s.is_auto_selecting_fastest_node = false;
            match res {
                Ok(()) => {
                    s.quota.active_node = best_name.clone();
                    if let Some(entry) = s.proxies.get_mut(&group) {
                        entry.now = Some(best_name.clone());
                    }
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: format!("Switched to fastest: {best_name} ({best_ms} ms)"),
                        is_error: false,
                        show_undo: false,
                    });
                }
                Err(err) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: format!("Switch fastest failed: {err}"),
                        is_error: true,
                        show_undo: false,
                    });
                }
            }
        } else {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_auto_selecting_fastest_node = false;
            s.feedback_toast = Some(ActionFeedbackToast {
                message: "All tested nodes timed out.".to_string(),
                is_error: true,
                show_undo: false,
            });
        }

        Ok(self.snapshot())
    }

    pub async fn apply_reroute(
        &self,
        scope: RerouteScope,
        host: String,
        raw_process: String,
        process_path: String,
        app_name: String,
        target_lane: RouteLane,
    ) -> Result<HudSnapshot, String> {
        let candidate = RuleOverrideManager::build_rule_override(
            scope,
            &host,
            &raw_process,
            &process_path,
            &app_name,
            target_lane,
            None,
        )
        .map_err(|e| e.to_string())?;

        if self.demo_options.enabled {
            let mut s = self.state.lock().expect("hud state lock");
            let lane_label = lane_display_name(&s.settings, &s.quota.profile_name, target_lane);
            let active_node = s.quota.active_node.clone();
            if let Some(ref mut d) = s.demo_state {
                let prev = d.overrides.clone();
                let (next, _, _) = RuleOverrideManager::upsert(candidate.clone(), &prev);
                d.undo_stack.push((
                    prev,
                    format!("Routed {} → {lane_label}", candidate.display_label),
                ));
                d.overrides = next;
            }
            demo_move_matching_items(&mut s, &candidate, target_lane, &active_node);
            s.feedback_toast = Some(ActionFeedbackToast {
                message: format!("Routed {} → {lane_label}", candidate.display_label),
                is_error: false,
                show_undo: true,
            });
            drop(s);
            return Ok(self.snapshot());
        }

        let Some(ref rm) = self.rule_manager else {
            return Err("Rule override manager unavailable.".to_string());
        };
        let (matching_ids, lane_label, block_udp) = {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = true;
            let ids = matching_connection_ids_for_rule(&s.last_live_connections, &candidate);
            let label = lane_display_name(&s.settings, &s.quota.profile_name, target_lane);
            (ids, label, s.settings.dedicated_block_udp)
        };

        let result = rm.apply_reroute(candidate, &matching_ids, Some(&lane_label), block_udp);
        {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = false;
            match result {
                Ok(summary) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: format!(
                            "{} ({} ms)",
                            summary.description, summary.elapsed_ms
                        ),
                        is_error: false,
                        show_undo: true,
                    });
                }
                Err(err) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: err.to_string(),
                        is_error: true,
                        show_undo: false,
                    });
                }
            }
        }
        Ok(self.snapshot())
    }

    pub async fn apply_simulated_domain_rule(
        &self,
        host: String,
        target_lane: RouteLane,
    ) -> Result<HudSnapshot, String> {
        self.apply_reroute(
            RerouteScope::Domain,
            host.clone(),
            String::new(),
            String::new(),
            host,
            target_lane,
        )
        .await
    }

    pub async fn delete_managed_override(&self, id: String) -> Result<HudSnapshot, String> {
        if self.demo_options.enabled {
            let mut s = self.state.lock().expect("hud state lock");
            if let Some(ref mut d) = s.demo_state {
                let prev = d.overrides.clone();
                let (next, removed) = RuleOverrideManager::remove(&id, &prev);
                if let Some(rem) = removed {
                    d.undo_stack
                        .push((prev, format!("Removed rule {}", rem.display_label)));
                    d.overrides = next;
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: format!("Removed rule {}", rem.display_label),
                        is_error: false,
                        show_undo: true,
                    });
                }
            }
            drop(s);
            return Ok(self.snapshot());
        }

        let Some(ref rm) = self.rule_manager else {
            return Err("Rule override manager unavailable.".to_string());
        };
        let (matching_ids, lane_label) = {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = true;
            let rule_opt = rm.overrides().into_iter().find(|r| r.id == id);
            let ids = rule_opt
                .as_ref()
                .map(|r| matching_connection_ids_for_rule(&s.last_live_connections, r))
                .unwrap_or_default();
            let label = rule_opt
                .map(|r| lane_display_name(&s.settings, &s.quota.profile_name, r.lane))
                .unwrap_or_else(|| "Rule".to_string());
            (ids, label)
        };

        let result = rm.delete_override(&id, &matching_ids, Some(&lane_label));
        {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = false;
            match result {
                Ok(summary) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: summary.description,
                        is_error: false,
                        show_undo: true,
                    });
                }
                Err(err) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: err.to_string(),
                        is_error: true,
                        show_undo: false,
                    });
                }
            }
        }
        Ok(self.snapshot())
    }

    pub async fn undo_last_rule_action(&self) -> Result<HudSnapshot, String> {
        if self.demo_options.enabled {
            let mut s = self.state.lock().expect("hud state lock");
            if let Some(ref mut d) = s.demo_state {
                if let Some((prev, desc)) = d.undo_stack.pop() {
                    d.overrides = prev;
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: format!("Undone: {desc}"),
                        is_error: false,
                        show_undo: !d.undo_stack.is_empty(),
                    });
                }
            }
            s.recent_auto_heal = None;
            drop(s);
            return Ok(self.snapshot());
        }

        let Some(ref rm) = self.rule_manager else {
            return Err("Rule override manager unavailable.".to_string());
        };
        let live_conns = {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = true;
            s.last_live_connections.clone()
        };

        let result = rm.undo_last_action(|targets| {
            let mut ids = Vec::new();
            for rule in targets {
                ids.extend(matching_connection_ids_for_rule(&live_conns, rule));
            }
            ids
        });
        {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = false;
            s.recent_auto_heal = None;
            match result {
                Ok(summary) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: summary.description,
                        is_error: false,
                        show_undo: rm.can_undo(),
                    });
                }
                Err(err) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: err.to_string(),
                        is_error: true,
                        show_undo: false,
                    });
                }
            }
        }
        Ok(self.snapshot())
    }

    pub fn enable_one_click_reroute(&self) -> Result<HudSnapshot, String> {
        if self.demo_options.enabled {
            let mut s = self.state.lock().expect("hud state lock");
            s.mount_status = RuleMountStatus::Ready;
            s.feedback_toast = Some(ActionFeedbackToast {
                message: "Hot-reroute rules mounted (demo mode).".to_string(),
                is_error: false,
                show_undo: false,
            });
            drop(s);
            return Ok(self.snapshot());
        }

        let Some(ref rm) = self.rule_manager else {
            return Err("Rule override manager unavailable.".to_string());
        };
        let (script_path, main_group, ded_proxy, block_udp) = {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = true;
            let ded_names = effective_dedicated_proxy_names(&s);
            let primary_ded = primary_dedicated_proxy_name(&s, &ded_names).unwrap_or_default();
            (
                s.active_script_path.clone(),
                s.main_selector_group_name.clone(),
                if s.settings.enable_dedicated_lane {
                    primary_ded
                } else {
                    String::new()
                },
                s.settings.enable_dedicated_lane && s.settings.dedicated_block_udp,
            )
        };

        let Some(path) = script_path else {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = false;
            s.feedback_toast = Some(ActionFeedbackToast {
                message: "Clash Verge enhancement script not found.".to_string(),
                is_error: true,
                show_undo: false,
            });
            drop(s);
            return Ok(self.snapshot());
        };

        let res = rm.mount_enhance_script(&path, &main_group, &ded_proxy, block_udp);
        let new_mount = rm.check_mount_status(Some(&path));
        {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = false;
            s.mount_status = new_mount;
            match res {
                Ok(_) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: "Backed up and mounted script. Reload profile once in Clash Verge."
                            .to_string(),
                        is_error: false,
                        show_undo: false,
                    });
                }
                Err(err) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: err.to_string(),
                        is_error: true,
                        show_undo: false,
                    });
                }
            }
        }
        Ok(self.snapshot())
    }

    pub fn restore_original_clash_script(&self) -> Result<HudSnapshot, String> {
        if self.demo_options.enabled {
            let mut s = self.state.lock().expect("hud state lock");
            s.feedback_toast = Some(ActionFeedbackToast {
                message: "Demo mode: restore simulated without touching disk.".to_string(),
                is_error: false,
                show_undo: false,
            });
            drop(s);
            return Ok(self.snapshot());
        }

        let Some(ref rm) = self.rule_manager else {
            return Err("Rule override manager unavailable.".to_string());
        };
        let script_path = {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = true;
            s.active_script_path.clone()
        };
        let Some(path) = script_path else {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = false;
            drop(s);
            return Ok(self.snapshot());
        };

        let res = rm.restore_original_script(&path);
        let new_mount = rm.check_mount_status(Some(&path));
        {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_applying_rule_change = false;
            s.mount_status = new_mount;
            match res {
                Ok(note) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: format!("{note}. Reload profile in Clash Verge."),
                        is_error: false,
                        show_undo: false,
                    });
                }
                Err(err) => {
                    s.feedback_toast = Some(ActionFeedbackToast {
                        message: err.to_string(),
                        is_error: true,
                        show_undo: false,
                    });
                }
            }
        }
        Ok(self.snapshot())
    }

    pub fn refresh_mount_status(&self) -> HudSnapshot {
        if !self.demo_options.enabled {
            if let Some(ref rm) = self.rule_manager {
                let script_path = self.state.lock().expect("hud state lock").active_script_path.clone();
                let next = rm.check_mount_status(script_path.as_deref());
                let mut s = self.state.lock().expect("hud state lock");
                s.mount_status = next;
                s.has_completed_initial_check = true;
            }
        }
        self.snapshot()
    }

    pub async fn refresh_quota_now(&self) -> HudSnapshot {
        if self.demo_options.enabled {
            let mut s = self.state.lock().expect("hud state lock");
            s.quota.last_sync_timestamp = Some(Utc::now().timestamp());
            s.feedback_toast = Some(ActionFeedbackToast {
                message: "Quota synced (demo mode).".to_string(),
                is_error: false,
                show_undo: false,
            });
            drop(s);
            return self.snapshot();
        }

        let url = {
            let mut s = self.state.lock().expect("hud state lock");
            let Some(u) = s.quota.subscription_url.clone() else {
                drop(s);
                return self.snapshot();
            };
            s.is_refreshing_quota = true;
            u
        };

        let fetched = fetch_subscription_userinfo(&url).await;
        {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_refreshing_quota = false;
            if let Some(info) = fetched {
                if let Some(up) = info.upload_bytes {
                    s.quota.upload_bytes = up;
                }
                if let Some(down) = info.download_bytes {
                    s.quota.download_bytes = down;
                }
                s.quota.total_bytes = info.total_bytes;
                if let Some(exp) = info.expire_timestamp {
                    s.quota.expire_timestamp = Some(exp);
                }
                s.quota.last_sync_timestamp = Some(Utc::now().timestamp());
                s.quota.sync_source_label = "Verified".to_string();
                let quota_snapshot = s.quota.clone();
                let (q_status, _) = s.alert_engine.evaluate_quota_only(
                    &quota_snapshot,
                    Utc::now().timestamp(),
                    Local::now().date_naive(),
                );
                s.quota_guard_status = q_status;
                s.feedback_toast = Some(ActionFeedbackToast {
                    message: "Subscription quota synced.".to_string(),
                    is_error: false,
                    show_undo: false,
                });
            } else {
                s.feedback_toast = Some(ActionFeedbackToast {
                    message: "Quota HEAD sync timed out or returned no header.".to_string(),
                    is_error: true,
                    show_undo: false,
                });
            }
        }
        self.snapshot()
    }

    pub async fn recheck_static_ip_health(&self) -> (HudSnapshot, Option<(String, String, bool)>) {
        if self.demo_options.enabled {
            let mut s = self.state.lock().expect("hud state lock");
            let _ = s.static_health_tracker.record_probe(Some(78), Utc::now().timestamp());
            s.feedback_toast = Some(ActionFeedbackToast {
                message: "Dedicated exit healthy (78 ms).".to_string(),
                is_error: false,
                show_undo: false,
            });
            drop(s);
            return (self.snapshot(), None);
        }

        let target_proxy = {
            let mut s = self.state.lock().expect("hud state lock");
            let ded_names = effective_dedicated_proxy_names(&s);
            let Some(primary) = primary_dedicated_proxy_name(&s, &ded_names) else {
                drop(s);
                return (self.snapshot(), None);
            };
            s.is_probing_static_ip_health = true;
            primary
        };

        let delay = self
            .mihomo
            .test_proxy_delay_async(
                &target_proxy,
                "https://www.gstatic.com/generate_204",
                4000,
            )
            .await
            .ok()
            .map(|v| v as i32);

        let now_ts = Utc::now().timestamp();
        let notification = {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_probing_static_ip_health = false;
            s.last_static_probe_ts = now_ts;
            let outcome = s.static_health_tracker.record_probe(delay, now_ts);
            if outcome.should_notify_outage {
                Some((
                    format!("{} Unreachable", resolved_dedicated_label(&s.settings)),
                    "Dedicated proxy timed out twice in a row. Try switching relay.".to_string(),
                    true,
                ))
            } else {
                None
            }
        };

        (self.snapshot(), notification)
    }

    pub async fn recheck_exit_ip(&self) -> (HudSnapshot, Option<(String, String, bool)>) {
        if self.demo_options.enabled {
            let mut s = self.state.lock().expect("hud state lock");
            s.detected_dedicated_exit_ip = Some("203.0.113.10".to_string());
            s.is_exit_ip_drifted = false;
            s.exit_ip_probe_error = None;
            s.feedback_toast = Some(ActionFeedbackToast {
                message: "Exit IP verified: 203.0.113.10".to_string(),
                is_error: false,
                show_undo: false,
            });
            drop(s);
            return (self.snapshot(), None);
        }

        let (expected, proxy_raw) = {
            let mut s = self.state.lock().expect("hud state lock");
            let expected = s.settings.expected_dedicated_exit_ip.clone();
            let configured = s.settings.dedicated_exit_probe_proxy.clone();
            let auto_proxy = s
                .bypass_summary
                .dedicated_listeners
                .first()
                .map(|l| format!("http://127.0.0.1:{}", l.port))
                .unwrap_or_default();
            let chosen = if !configured.trim().is_empty() {
                configured
            } else {
                auto_proxy
            };
            s.is_probing_exit_ip = true;
            (expected, chosen)
        };

        let Some(proxy_ep) = parse_proxy_endpoint(&proxy_raw) else {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_probing_exit_ip = false;
            s.exit_ip_probe_error = Some("Configure a dedicated probe proxy first.".to_string());
            drop(s);
            return (self.snapshot(), None);
        };

        let detected = probe_exit_ip(&proxy_ep, DEFAULT_PROBE_ENDPOINTS, Duration::from_secs(6)).await;
        let verdict = evaluate_exit_ip(&expected, detected.as_deref());
        let now_ts = Utc::now().timestamp();

        let notification = {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_probing_exit_ip = false;
            s.last_exit_ip_probe_ts = now_ts;
            match verdict {
                ExitIpDriftVerdict::Matched { ip } => {
                    s.detected_dedicated_exit_ip = Some(ip);
                    s.is_exit_ip_drifted = false;
                    s.exit_ip_probe_error = None;
                    None
                }
                ExitIpDriftVerdict::Drifted { expected, actual } => {
                    s.detected_dedicated_exit_ip = Some(actual.clone());
                    s.is_exit_ip_drifted = true;
                    s.exit_ip_probe_error = None;
                    Some((
                        format!("{} Exit IP Drifted", resolved_dedicated_label(&s.settings)),
                        format!("Observed {actual} instead of expected {expected}."),
                        true,
                    ))
                }
                ExitIpDriftVerdict::ProbeFailed => {
                    s.exit_ip_probe_error = Some("Exit IP probe failed or timed out.".to_string());
                    None
                }
                ExitIpDriftVerdict::Unconfigured => {
                    s.is_exit_ip_drifted = false;
                    s.exit_ip_probe_error = Some("Set Expected IP in Settings first.".to_string());
                    None
                }
            }
        };

        (self.snapshot(), notification)
    }

    pub fn dismiss_toast(&self) -> HudSnapshot {
        if let Ok(mut s) = self.state.lock() {
            s.feedback_toast = None;
        }
        self.snapshot()
    }

    pub fn dismiss_recent_auto_heal(&self) -> HudSnapshot {
        if let Ok(mut s) = self.state.lock() {
            s.recent_auto_heal = None;
        }
        self.snapshot()
    }

    fn set_toast(&self, toast: ActionFeedbackToast) {
        if let Ok(mut s) = self.state.lock() {
            s.feedback_toast = Some(toast);
        }
    }

    /// One background live polling tick. Completely no-op in `--demo` mode.
    /// Returns any native Toast notifications `(title, body, is_critical)` to emit.
    pub async fn poll_live_tick(&self) -> Vec<(String, String, bool)> {
        if self.demo_options.enabled {
            return Vec::new();
        }

        let now_ts = Utc::now().timestamp();
        let today = Local::now().date_naive();
        let mut notifications: Vec<(String, String, bool)> = Vec::new();

        // Periodically refresh local Clash Verge config every 45s
        let should_refresh_cfg = {
            let s = self.state.lock().expect("hud state lock");
            (now_ts - s.last_config_refresh_ts) >= 45
        };
        if should_refresh_cfg {
            let (existing_quota, configured_ded) = {
                let s = self.state.lock().expect("hud state lock");
                let ded: HashSet<String> = s
                    .settings
                    .dedicated_proxy_names
                    .iter()
                    .filter(|n| !n.trim().is_empty())
                    .cloned()
                    .collect();
                (s.quota.clone(), ded)
            };
            let cfg = self.config_reader.load_snapshot(existing_quota, &configured_ded);
            let mut s = self.state.lock().expect("hud state lock");
            s.quota = cfg.quota;
            s.custom_proxy_names = cfg.custom_proxy_names;
            s.dedicated_listener_names = cfg.dedicated_listener_names;
            s.clash_base_rules = cfg.unified_rules;
            s.bypass_summary = cfg.bypass_summary;
            s.active_script_path = cfg.active_script_path;
            s.active_script_is_global_fallback = cfg.active_script_is_global_fallback;
            if s.settings.main_selector_group_override.trim().is_empty()
                && !cfg.main_selector_group_name.is_empty()
            {
                s.main_selector_group_name = cfg.main_selector_group_name;
            }
            s.last_config_refresh_ts = now_ts;
        }

        let conns_opt = self.mihomo.fetch_connections_async().await;
        let proxies_res = self.mihomo.fetch_proxies_result_async().await;

        let Some(conns_resp) = conns_opt else {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_connected = false;
            s.has_completed_initial_check = true;
            s.upload_speed_bps = 0.0;
            s.download_speed_bps = 0.0;
            s.last_poll_error = Some(
                "Unable to connect to Clash Verge Rev Mihomo controller (Named Pipe / TCP)."
                    .to_string(),
            );
            return notifications;
        };

        // Refresh `/rules` & mount status every 15s (or on first connect)
        let should_refresh_rules = {
            let s = self.state.lock().expect("hud state lock");
            !s.is_connected || (now_ts - s.last_rules_refresh_ts) >= 15
        };
        let fresh_rules = if should_refresh_rules {
            self.mihomo.fetch_rules_async().await
        } else {
            None
        };
        let fresh_mount = if should_refresh_rules {
            self.rule_manager.as_ref().map(|rm| {
                let sp = self.state.lock().expect("hud state lock").active_script_path.clone();
                rm.check_mount_status(sp.as_deref())
            })
        } else {
            None
        };

        let mut auto_pullback_batch: Vec<(String, RuleOverride, Vec<String>)> = Vec::new();
        let mut strict_kill_ids: Vec<String> = Vec::new();
        let mut should_probe_static_health = false;
        let mut should_probe_exit_ip = false;

        {
            let mut s = self.state.lock().expect("hud state lock");
            s.is_connected = true;
            s.has_completed_initial_check = true;
            s.last_poll_error = None;

            if let Ok(proxies_map) = proxies_res {
                let mut selectors: Vec<String> = proxies_map
                    .iter()
                    .filter(|(k, v)| {
                        v.proxy_type
                            .as_deref()
                            .is_some_and(|t| t.eq_ignore_ascii_case("Selector"))
                            && !k.eq_ignore_ascii_case("GLOBAL")
                    })
                    .map(|(k, _)| k.clone())
                    .collect();
                selectors.sort();
                s.available_selector_groups = selectors.clone();

                if s.settings.main_selector_group_override.trim().is_empty()
                    && !proxies_map.contains_key(&s.main_selector_group_name)
                {
                    if let Some(pref) = selectors
                        .iter()
                        .find(|n| is_preferred_selector_group_name(n))
                        .or_else(|| selectors.first())
                    {
                        s.main_selector_group_name = pref.clone();
                    }
                }
                if let Some(active) = proxies_map
                    .get(&s.main_selector_group_name)
                    .and_then(|g| g.now.as_deref())
                    .filter(|n| !n.is_empty())
                {
                    s.quota.active_node = active.to_string();
                }
                for (name, entry) in &proxies_map {
                    if let Some(ms) = entry.latest_valid_delay_ms() {
                        s.node_delays.entry(name.clone()).or_insert(ms as i32);
                    }
                }
                s.proxies = proxies_map;
            }

            if let Some(rules) = fresh_rules {
                s.mihomo_rules = rules;
                s.last_rules_refresh_ts = now_ts;
            }
            if let Some(m) = fresh_mount {
                s.mount_status = m;
            }

            // Live speed delta
            let up_total = conns_resp.upload_total.unwrap_or(0);
            let down_total = conns_resp.download_total.unwrap_or(0);
            if let (Some(prev_u), Some(prev_d), Some(prev_ts)) =
                (s.prev_upload_total, s.prev_download_total, s.prev_speed_ts)
            {
                let dt = (now_ts - prev_ts).max(1) as f64;
                s.upload_speed_bps = ((up_total - prev_u).max(0) as f64) / dt;
                s.download_speed_bps = ((down_total - prev_d).max(0) as f64) / dt;
            }
            s.prev_upload_total = Some(up_total);
            s.prev_download_total = Some(down_total);
            s.prev_speed_ts = Some(now_ts);

            let live_conns = conns_resp.connections.unwrap_or_default();
            let ded_names = effective_dedicated_proxy_names(&s);
            let mut inner_filtered = 0usize;
            let mut rejected_count = 0usize;
            let mut samples: Vec<ProxyConnectionSample> = Vec::new();

            for conn in &live_conns {
                if ConnectionClassifier::is_inner_relay(conn) {
                    inner_filtered += 1;
                    continue;
                }
                let is_rejected = conn
                    .chains
                    .as_ref()
                    .is_some_and(|c| c.iter().any(|x| x.to_ascii_uppercase().starts_with("REJECT")));
                if is_rejected {
                    rejected_count += 1;
                }
                let chains = conn.chains.as_deref().unwrap_or(&[]);
                let inbound_name = conn.metadata.inbound_name.as_deref().unwrap_or("");
                let lane = if s.settings.enable_dedicated_lane {
                    ConnectionClassifier::classify_lane(
                        chains,
                        inbound_name,
                        &ded_names,
                        &s.dedicated_listener_names,
                        true,
                    )
                } else {
                    match ConnectionClassifier::classify_lane(
                        chains,
                        inbound_name,
                        &HashSet::new(),
                        &HashSet::new(),
                        false,
                    ) {
                        RouteLane::Direct => RouteLane::Direct,
                        _ => RouteLane::Proxy,
                    }
                };
                let host = resolved_conn_host(conn);
                let raw_proc = conn.metadata.process.clone().unwrap_or_default();
                let proc_path = conn.metadata.process_path.clone().unwrap_or_default();
                let app_name = friendly_app_name(&raw_proc, &proc_path);
                let exit_node = conn
                    .chains
                    .as_ref()
                    .and_then(|c| c.first())
                    .cloned()
                    .unwrap_or_else(|| "DIRECT".to_string());
                let total_bytes = conn.upload.unwrap_or(0) + conn.download.unwrap_or(0);

                samples.push(ProxyConnectionSample {
                    id: conn.id.clone(),
                    base_app_name: app_name,
                    host,
                    process_path: proc_path,
                    raw_process: raw_proc,
                    lane,
                    is_rejected,
                    exit_node,
                    total_bytes,
                });
            }

            let quota_clone = s.quota.clone();
            let eval = s.alert_engine.evaluate(&samples, &quota_clone, now_ts, today);
            s.quota_guard_status = eval.quota_status;
            s.active_spike_banner = eval
                .spiking_app_bytes
                .iter()
                .max_by_key(|(_, b)| **b)
                .map(|(app, bytes)| SpikeBannerInfo {
                    app_name: app.clone(),
                    bytes: *bytes,
                });

            for ev in eval.events {
                notifications.push(alert_event_to_toast(ev));
            }

            // Auto-pullback & Fail-Closed strict disconnect
            let guard_active =
                s.settings.enable_dedicated_lane && s.settings.enable_high_risk_guard;
            let leaking_samples: Vec<ProxyConnectionSample> = samples
                .iter()
                .filter(|sm| eval.leaking_connection_ids.contains(&sm.id))
                .cloned()
                .collect();

            let current_overrides = self
                .rule_manager
                .as_ref()
                .map(|rm| rm.overrides())
                .unwrap_or_default();
            let keywords_clone = s.settings.high_risk_keywords.clone();
            let tun_cidrs_clone = s.bypass_summary.tun_excluded_raw_cidrs.clone();
            let mut obs_map = std::mem::take(&mut s.observed_subdomains_by_parent);
            let batch_res = AlertGuardEngine::resolve_auto_pullback_batch(
                &leaking_samples,
                &keywords_clone,
                &tun_cidrs_clone,
                &current_overrides,
                &mut obs_map,
                None,
            );
            s.observed_subdomains_by_parent = obs_map;

            let active_leaking_target_ids: HashSet<String> = batch_res
                .candidate_by_connection_id
                .values()
                .map(|c| c.id.clone())
                .collect();
            let _verify_outcome = s
                .retry_tracker
                .verify_pending(&active_leaking_target_ids, now_ts);

            let mut scheduled_conn_ids: HashSet<String> = HashSet::new();
            if guard_active
                && s.settings.auto_pullback_high_risk_leaks
                && s.mount_status == RuleMountStatus::Ready
                && !s.is_applying_rule_change
            {
                let mut by_rule_id: HashMap<String, (RuleOverride, Vec<String>)> = HashMap::new();
                for (conn_id, cand) in &batch_res.candidate_by_connection_id {
                    if s.retry_tracker.eligibility(&cand.id, now_ts)
                        == AutoPullbackEligibility::Allowed
                    {
                        scheduled_conn_ids.insert(conn_id.clone());
                        by_rule_id
                            .entry(cand.id.clone())
                            .or_insert_with(|| (cand.clone(), Vec::new()))
                            .1
                            .push(conn_id.clone());
                    }
                }
                for (rule_id, (cand, cids)) in by_rule_id {
                    s.retry_tracker
                        .record_attempt_started(&rule_id, &cand.display_label, now_ts);
                    auto_pullback_batch.push((rule_id, cand, cids));
                }
            }

            strict_kill_ids = AlertGuardEngine::select_strict_kill_connection_ids(
                &eval.leaking_connection_ids,
                &scheduled_conn_ids,
                guard_active,
                s.settings.strict_kill_unresolved_leaks,
            );

            // Build grouped lane items for UI
            let (ded_items, proxy_items, direct_items) = group_connections_into_lanes(
                &live_conns,
                &samples,
                &eval.leaking_connection_ids,
                &eval.spiking_app_bytes,
                &s.bypass_summary,
                &s.dedicated_listener_names,
            );
            s.dedicated_items = ded_items;
            s.proxy_items = proxy_items;
            s.direct_items = direct_items;
            s.inner_filtered_count = inner_filtered;
            s.rejected_count = rejected_count;
            s.last_live_connections = live_conns;

            if s.settings.enable_dedicated_lane
                && s.settings.enable_static_ip_health_check
                && !s.is_probing_static_ip_health
                && (now_ts - s.last_static_probe_ts) >= 180
            {
                should_probe_static_health = true;
            }
            if s.settings.enable_dedicated_lane
                && s.settings.enable_exit_ip_drift_check
                && !s.settings.expected_dedicated_exit_ip.is_empty()
                && !s.is_probing_exit_ip
                && (now_ts - s.last_exit_ip_probe_ts) >= 600
            {
                should_probe_exit_ip = true;
            }
        }

        // Execute atomic auto-pullback batch outside state lock
        if !auto_pullback_batch.is_empty() {
            if let Some(ref rm) = self.rule_manager {
                let candidates: Vec<RuleOverride> = auto_pullback_batch
                    .iter()
                    .map(|(_, c, _)| c.clone())
                    .collect();
                let all_cids: Vec<String> = auto_pullback_batch
                    .iter()
                    .flat_map(|(_, _, ids)| ids.iter().cloned())
                    .collect();
                let (lane_label, block_udp) = {
                    let s = self.state.lock().expect("hud state lock");
                    (
                        resolved_dedicated_label(&s.settings),
                        s.settings.dedicated_block_udp,
                    )
                };
                let commit_res = rm.apply_reroutes(
                    &candidates,
                    &all_cids,
                    Some(&lane_label),
                    block_udp,
                    None,
                );
                let mut s = self.state.lock().expect("hud state lock");
                match commit_res {
                    Ok(_) => {
                        for (rule_id, _, _) in &auto_pullback_batch {
                            s.retry_tracker.mark_pending_verification(rule_id);
                        }
                        if let Some((_, first, _)) = auto_pullback_batch.first() {
                            s.recent_auto_heal = Some(RecentAutoHealInfo {
                                target_label: first.display_label.clone(),
                                can_undo: rm.can_undo(),
                            });
                        }
                    }
                    Err(_) => {
                        for (rule_id, _, _) in &auto_pullback_batch {
                            s.retry_tracker.mark_commit_failed(rule_id);
                        }
                    }
                }
            }
        }

        // Execute Fail-Closed strict disconnect for unresolved leaks
        for conn_id in strict_kill_ids {
            let _ = self.mihomo.close_connection_async(&conn_id).await;
        }

        // Background low-frequency probes
        if should_probe_static_health {
            let (_, maybe_note) = self.recheck_static_ip_health().await;
            if let Some(note) = maybe_note {
                notifications.push(note);
            }
        }
        if should_probe_exit_ip {
            let (_, maybe_note) = self.recheck_exit_ip().await;
            if let Some(note) = maybe_note {
                notifications.push(note);
            }
        }

        notifications
    }
}

fn alert_event_to_toast(ev: AlertEvent) -> (String, String, bool) {
    (ev.title, ev.body, ev.is_critical)
}

fn resolved_dedicated_label(settings: &HudSettings) -> String {
    let t = settings.dedicated_lane_label.trim();
    if t.is_empty() {
        "Dedicated".to_string()
    } else {
        t.to_string()
    }
}

fn resolved_proxy_short_name(profile_name: &str) -> String {
    let t = profile_name.trim();
    if t.is_empty() {
        "Proxy".to_string()
    } else {
        t.to_string()
    }
}

fn lane_display_name(settings: &HudSettings, profile_name: &str, lane: RouteLane) -> String {
    match lane {
        RouteLane::Dedicated => resolved_dedicated_label(settings),
        RouteLane::Proxy => resolved_proxy_short_name(profile_name),
        RouteLane::Direct => "Direct".to_string(),
    }
}

fn effective_dedicated_proxy_names(s: &LiveRuntimeState) -> HashSet<String> {
    if !s.settings.enable_dedicated_lane {
        return HashSet::new();
    }
    let configured: HashSet<String> = s
        .settings
        .dedicated_proxy_names
        .iter()
        .filter(|n| !n.trim().is_empty())
        .cloned()
        .collect();
    if !configured.is_empty() {
        return configured;
    }
    s.custom_proxy_names.iter().cloned().collect()
}

fn primary_dedicated_proxy_name(
    s: &LiveRuntimeState,
    effective: &HashSet<String>,
) -> Option<String> {
    if let Some(first) = s
        .settings
        .dedicated_proxy_names
        .iter()
        .find(|n| !n.trim().is_empty())
    {
        return Some(first.clone());
    }
    let mut sorted: Vec<&String> = effective.iter().collect();
    sorted.sort();
    sorted.first().map(|s| (*s).clone())
}

fn build_live_proxy_nodes(s: &LiveRuntimeState) -> Vec<ProxyNodeItem> {
    let raw_names = s
        .proxies
        .get(&s.main_selector_group_name)
        .and_then(|g| g.all.clone())
        .unwrap_or_default();
    let preferred_region = ProxyRegion::ALL
        .iter()
        .copied()
        .find(|r| format!("{r:?}").eq_ignore_ascii_case(&s.settings.preferred_region_filter));
    let sorted = ProxyNodeSorter::sort_candidate_names(
        &raw_names,
        &s.quota.active_node,
        preferred_region,
    );
    sorted
        .into_iter()
        .map(|name| {
            let ptype = s
                .proxies
                .get(&name)
                .and_then(|e| e.proxy_type.clone())
                .unwrap_or_else(|| "Proxy".to_string());
            let delay_ms = s.node_delays.get(&name).copied();
            ProxyNodeItem {
                is_current: name == s.quota.active_node,
                region: ProxyNodeSorter::detect_region(&name),
                is_free: ProxyNodeSorter::is_free_node(&name),
                delay_ms,
                is_testing: s.testing_nodes.contains(&name),
                node_type: ptype,
                name,
            }
        })
        .collect()
}

fn resolved_conn_host(conn: &MihomoConnection) -> String {
    conn.metadata
        .host
        .as_deref()
        .filter(|h| !h.trim().is_empty())
        .or_else(|| {
            conn.metadata
                .sniff_host
                .as_deref()
                .filter(|h| !h.trim().is_empty())
        })
        .or_else(|| {
            conn.metadata
                .destination_ip
                .as_deref()
                .filter(|h| !h.trim().is_empty())
        })
        .unwrap_or("unknown")
        .trim()
        .to_string()
}

fn friendly_app_name(raw_process: &str, process_path: &str) -> String {
    let raw = raw_process.trim();
    let base = if !raw.is_empty() {
        raw
    } else {
        process_path
            .rsplit(['\\', '/'])
            .next()
            .unwrap_or("System")
    };
    let stripped = base
        .strip_suffix(".exe")
        .or_else(|| base.strip_suffix(".EXE"))
        .unwrap_or(base);
    if stripped.is_empty() {
        "System".to_string()
    } else {
        stripped.to_string()
    }
}

fn matching_connection_ids_for_rule(
    connections: &[MihomoConnection],
    rule: &RuleOverride,
) -> Vec<String> {
    connections
        .iter()
        .filter(|c| {
            let host = resolved_conn_host(c);
            let proc_name = c.metadata.process.as_deref().unwrap_or("");
            let proc_path = c.metadata.process_path.as_deref().unwrap_or("");
            rule.matches(&host, proc_name, proc_path)
        })
        .map(|c| c.id.clone())
        .collect()
}

fn demo_move_matching_items(
    s: &mut LiveRuntimeState,
    rule: &RuleOverride,
    target_lane: RouteLane,
    active_node: &str,
) {
    let all = std::mem::take(&mut s.dedicated_items)
        .into_iter()
        .chain(std::mem::take(&mut s.proxy_items))
        .chain(std::mem::take(&mut s.direct_items));

    for mut item in all {
        let matched = rule.matches(
            &item.primary_domain,
            &item.raw_process,
            &item.sample_process_path,
        );
        if matched {
            item.lane = target_lane;
            item.tag = "HUD Rule".to_string();
            item.is_leak = false;
            item.exit_node = match target_lane {
                RouteLane::Dedicated => "Residential-JP".to_string(),
                RouteLane::Proxy => active_node.to_string(),
                RouteLane::Direct => "DIRECT".to_string(),
            };
        }
        match item.lane {
            RouteLane::Dedicated => s.dedicated_items.push(item),
            RouteLane::Proxy => s.proxy_items.push(item),
            RouteLane::Direct => s.direct_items.push(item),
        }
    }
}

fn group_connections_into_lanes(
    live_conns: &[MihomoConnection],
    samples: &[ProxyConnectionSample],
    leaking_ids: &HashSet<String>,
    spiking_app_bytes: &HashMap<String, i64>,
    bypass_summary: &BypassSummary,
    dedicated_listener_names: &HashSet<String>,
) -> (Vec<LaneGroupItem>, Vec<LaneGroupItem>, Vec<LaneGroupItem>) {
    let mut conn_by_id: HashMap<&str, &MihomoConnection> = HashMap::new();
    for c in live_conns {
        conn_by_id.insert(c.id.as_str(), c);
    }

    let mut groups: HashMap<(RouteLane, String), LaneGroupItem> = HashMap::new();
    for sample in samples {
        if sample.is_rejected {
            continue;
        }
        let key = (sample.lane, sample.base_app_name.clone());
        let conn = conn_by_id.get(sample.id.as_str()).copied();
        let rule_type = conn
            .and_then(|c| c.rule.as_deref())
            .unwrap_or("Match")
            .to_string();
        let rule_payload = conn
            .and_then(|c| c.rule_payload.as_deref())
            .unwrap_or("")
            .to_string();
        let rule_hint = if rule_payload.is_empty() {
            rule_type.clone()
        } else {
            format!("{rule_type} ({rule_payload})")
        };
        let inbound_name = conn
            .and_then(|c| c.metadata.inbound_name.clone())
            .unwrap_or_else(|| "tun".to_string());
        let is_leak = leaking_ids.contains(&sample.id);
        let is_hud_rule = rule_payload.starts_with("cvh-");
        let is_fallback = rule_type.eq_ignore_ascii_case("Match");
        let is_ded_listener = dedicated_listener_names.contains(&inbound_name);
        let is_tun_bypassed = crate::config_reader::is_ipv4_in_any_cidr(
            &sample.host,
            &bypass_summary.tun_excluded_raw_cidrs,
        );
        let spike_bytes = spiking_app_bytes
            .get(&sample.base_app_name)
            .copied()
            .unwrap_or(0);
        let tag = if is_leak {
            "Leak".to_string()
        } else if spike_bytes > 0 {
            "Spike".to_string()
        } else if is_hud_rule {
            "HUD Rule".to_string()
        } else if is_fallback {
            "Fallback".to_string()
        } else if rule_type.to_ascii_lowercase().contains("ruleset") {
            "Rule Set".to_string()
        } else if rule_type.to_ascii_lowercase().contains("geoip") {
            "GeoIP".to_string()
        } else {
            "Domain".to_string()
        };

        let entry = groups.entry(key).or_insert_with(|| LaneGroupItem {
            id: format!("{}|{}", sample.lane.as_str(), sample.base_app_name),
            lane: sample.lane,
            app_name: sample.base_app_name.clone(),
            raw_process: sample.raw_process.clone(),
            sample_process_path: sample.process_path.clone(),
            inbound_name: inbound_name.clone(),
            primary_domain: sample.host.clone(),
            domains: Vec::new(),
            active_count: 0,
            recent_count: 0,
            total_bytes: 0,
            tag: tag.clone(),
            is_short_lived_only: false,
            is_leak,
            is_fallback,
            is_current_app: false,
            is_dedicated_listener: is_ded_listener,
            is_tun_bypassed,
            matched_rule_hint: rule_hint.clone(),
            exit_node: sample.exit_node.clone(),
            spike_bytes_in_window: spike_bytes,
        });

        entry.active_count += 1;
        entry.total_bytes = entry.total_bytes.saturating_add(sample.total_bytes);
        if is_leak {
            entry.is_leak = true;
            entry.tag = "Leak".to_string();
        }
        if let Some(dom) = entry.domains.iter_mut().find(|d| d.host == sample.host) {
            dom.active_count += 1;
            dom.total_bytes = dom.total_bytes.saturating_add(sample.total_bytes);
        } else {
            entry.domains.push(ConnectionDomainDetail {
                id: format!("{}|{}", entry.id, sample.host),
                host: sample.host.clone(),
                rule_summary: format!("{rule_hint} -> {}", sample.exit_node),
                active_count: 1,
                recent_count: 0,
                total_bytes: sample.total_bytes,
            });
        }
    }

    let mut dedicated = Vec::new();
    let mut proxy = Vec::new();
    let mut direct = Vec::new();
    for mut item in groups.into_values() {
        item.domains.sort_by(|a, b| b.total_bytes.cmp(&a.total_bytes));
        if let Some(top) = item.domains.first() {
            item.primary_domain = top.host.clone();
        }
        match item.lane {
            RouteLane::Dedicated => dedicated.push(item),
            RouteLane::Proxy => proxy.push(item),
            RouteLane::Direct => direct.push(item),
        }
    }

    let sort_fn = |a: &LaneGroupItem, b: &LaneGroupItem| {
        b.is_leak
            .cmp(&a.is_leak)
            .then_with(|| b.spike_bytes_in_window.cmp(&a.spike_bytes_in_window))
            .then_with(|| b.total_bytes.cmp(&a.total_bytes))
            .then_with(|| a.app_name.cmp(&b.app_name))
    };
    dedicated.sort_by(sort_fn);
    proxy.sort_by(sort_fn);
    direct.sort_by(sort_fn);

    (dedicated, proxy, direct)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn demo_service_is_zero_io_and_supports_reroute_and_undo() {
        let opts = DemoLaunchOptions::parse(&[
            "clash-verge-hud.exe",
            "--demo",
            "--lang",
            "zh",
            "--stage",
            "drawer",
        ]);
        let service = HudService::new(opts);
        let initial = service.snapshot();
        assert!(initial.demo.enabled);
        assert_eq!(initial.stage, DisplayStage::Drawer);
        assert!(!initial.has_subscription_url);
        assert!(initial.quota.subscription_url.is_none());
        assert_eq!(initial.dedicated_items.len(), 2);

        let rt = tokio::runtime::Runtime::new().expect("tokio runtime");
        let after_rule = rt
            .block_on(service.apply_simulated_domain_rule(
                "api.perplexity.ai".to_string(),
                RouteLane::Dedicated,
            ))
            .expect("apply simulated rule");
        assert!(after_rule.can_undo);
        assert!(after_rule
            .managed_overrides
            .iter()
            .any(|r| r.value == "api.perplexity.ai" && r.lane == RouteLane::Dedicated));

        let sim = service
            .simulate_route_query("api.perplexity.ai")
            .expect("simulate after preset");
        assert_eq!(sim.predicted_lane, Some(RouteLane::Dedicated));

        let after_undo = rt
            .block_on(service.undo_last_rule_action())
            .expect("undo rule");
        assert!(!after_undo.can_undo);
        assert!(!after_undo
            .managed_overrides
            .iter()
            .any(|r| r.value == "api.perplexity.ai"));
    }
}
