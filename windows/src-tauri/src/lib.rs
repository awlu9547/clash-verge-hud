pub mod alert_guard;
pub mod config_reader;
pub mod contracts;
pub mod demo_mode;
pub mod exit_ip_checker;
pub mod hud_state;
pub mod loopback_server;
pub mod mihomo_client;
pub mod route_simulator;
pub mod rule_override;
pub mod windows_platform;

use crate::alert_guard::ProxyRegion;
use crate::contracts::{AppLanguage, HudSettings, RouteLane};
use crate::demo_mode::DemoLaunchOptions;
use crate::hud_state::{HudService, HudSnapshot};
use crate::route_simulator::RouteSimulationResult;
use crate::rule_override::RerouteScope;
use crate::windows_platform::{
    apply_window_backdrop, capture_anchor_from_current_window, launch_clash_verge_process,
    position_window_for_stage, query_user_notification_state, should_hide_pill_in_fullscreen,
    DisplayStage, DockAnchor, GLOBAL_HOTKEY_ACCELERATOR,
};
use std::sync::Arc;
use std::time::Duration;
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, Manager, State};
use tauri_plugin_autostart::{MacosLauncher, ManagerExt as AutostartExt};
use tauri_plugin_global_shortcut::{Code, Modifiers, ShortcutState};
use tauri_plugin_notification::NotificationExt;

const SNAPSHOT_EVENT: &str = "hud-snapshot";

fn is_dark_for_snapshot(snap: &HudSnapshot) -> bool {
    snap.demo.appearance.as_deref() != Some("light")
}

fn sync_window_for_snapshot(app: &AppHandle, service: &HudService, snap: &HudSnapshot) {
    if let Some(window) = app.get_webview_window("main") {
        let mode = apply_window_backdrop(&window, snap.stage, is_dark_for_snapshot(snap));
        service.set_backdrop_mode(mode);
        position_window_for_stage(
            &window,
            snap.stage,
            snap.dock_anchor,
            snap.settings.quiet_edge_peeking_mode,
            snap.alert_mode,
        );
    }
}

fn emit_snapshot(app: &AppHandle, snap: &HudSnapshot) {
    let _ = app.emit(SNAPSHOT_EVENT, snap);
}

fn send_native_toast(app: &AppHandle, is_demo: bool, title: &str, body: &str) {
    if is_demo {
        return;
    }
    let _ = app.notification().builder().title(title).body(body).show();
}

fn toggle_drawer_from_system(app: &AppHandle, service: &HudService) {
    let next_stage = match service.current_stage() {
        DisplayStage::Pill => DisplayStage::Drawer,
        DisplayStage::Peek | DisplayStage::Drawer => DisplayStage::Pill,
    };
    service.set_stage(next_stage);
    let snap = service.snapshot();
    sync_window_for_snapshot(app, service, &snap);
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.show();
        if next_stage == DisplayStage::Drawer {
            let _ = window.set_focus();
        }
    }
    let updated = service.snapshot();
    emit_snapshot(app, &updated);
}

fn open_drawer_from_system(app: &AppHandle, service: &HudService) {
    service.set_stage(DisplayStage::Drawer);
    let snap = service.snapshot();
    sync_window_for_snapshot(app, service, &snap);
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.show();
        let _ = window.set_focus();
    }
    let updated = service.snapshot();
    emit_snapshot(app, &updated);
}

fn collapse_pill_from_system(app: &AppHandle, service: &HudService) {
    service.set_stage(DisplayStage::Pill);
    let snap = service.snapshot();
    sync_window_for_snapshot(app, service, &snap);
    let updated = service.snapshot();
    emit_snapshot(app, &updated);
}

fn tray_labels(lang: AppLanguage) -> (&'static str, &'static str, &'static str) {
    match lang {
        AppLanguage::ZhHans => ("打开悬浮面板", "收起到边缘胶囊", "退出 ClashVergeHUD"),
        AppLanguage::En | AppLanguage::System => {
            ("Open HUD Drawer", "Collapse to Edge Pill", "Quit ClashVergeHUD")
        }
    }
}

fn refresh_tray_menu(app: &AppHandle, lang: AppLanguage) {
    let (open_lbl, collapse_lbl, quit_lbl) = tray_labels(lang);
    if let Some(tray) = app.tray_by_id("main-tray") {
        if let (Ok(open_item), Ok(collapse_item), Ok(quit_item)) = (
            MenuItem::with_id(app, "open_drawer", open_lbl, true, None::<&str>),
            MenuItem::with_id(app, "collapse_pill", collapse_lbl, true, None::<&str>),
            MenuItem::with_id(app, "quit", quit_lbl, true, None::<&str>),
        ) {
            if let Ok(menu) = Menu::with_items(app, &[&open_item, &collapse_item, &quit_item]) {
                let _ = tray.set_menu(Some(menu));
            }
        }
    }
}

// MARK: - Tauri Commands

#[tauri::command]
fn app_version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}

#[tauri::command]
fn get_hud_snapshot(service: State<'_, Arc<HudService>>) -> HudSnapshot {
    service.snapshot()
}

#[tauri::command]
fn set_display_stage(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
    stage: DisplayStage,
) -> HudSnapshot {
    service.set_stage(stage);
    let snap = service.snapshot();
    sync_window_for_snapshot(&app, &service, &snap);
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.show();
        if stage == DisplayStage::Drawer {
            let _ = window.set_focus();
        }
    }
    let updated = service.snapshot();
    emit_snapshot(&app, &updated);
    updated
}

#[tauri::command]
fn sync_dock_anchor_from_window(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
) -> HudSnapshot {
    if let Some(window) = app.get_webview_window("main") {
        if let Some(anchor) = capture_anchor_from_current_window(&window) {
            service.set_dock_anchor(anchor);
        }
    }
    let snap = service.snapshot();
    if snap.stage == DisplayStage::Pill {
        sync_window_for_snapshot(&app, &service, &snap);
    }
    let updated = service.snapshot();
    emit_snapshot(&app, &updated);
    updated
}

#[tauri::command]
fn set_dock_anchor(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
    anchor: DockAnchor,
) -> HudSnapshot {
    service.set_dock_anchor(anchor);
    let snap = service.snapshot();
    sync_window_for_snapshot(&app, &service, &snap);
    let updated = service.snapshot();
    emit_snapshot(&app, &updated);
    updated
}

#[tauri::command]
fn update_settings(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
    settings: HudSettings,
) -> Result<HudSnapshot, String> {
    let lang = settings.app_language;
    let snap = service.update_settings(settings)?;
    refresh_tray_menu(&app, lang);
    sync_window_for_snapshot(&app, &service, &snap);
    let updated = service.snapshot();
    emit_snapshot(&app, &updated);
    Ok(updated)
}

#[tauri::command]
fn set_autostart_enabled(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
    enabled: bool,
) -> Result<HudSnapshot, String> {
    if !service.demo_options.enabled {
        let manager = app.autolaunch();
        if enabled {
            manager
                .enable()
                .map_err(|e| format!("Failed to enable launch at login: {e}"))?;
        } else {
            manager
                .disable()
                .map_err(|e| format!("Failed to disable launch at login: {e}"))?;
        }
    }
    service.set_autostart_flag(enabled);
    let snap = service.snapshot();
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
fn simulate_route_query(
    service: State<'_, Arc<HudService>>,
    query: String,
) -> Option<RouteSimulationResult> {
    service.simulate_route_query(&query)
}

#[tauri::command]
async fn select_proxy_node(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
    node_name: String,
) -> Result<HudSnapshot, String> {
    let snap = service.select_proxy_node(node_name).await?;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
async fn test_single_node_delay(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
    node_name: String,
) -> Result<HudSnapshot, String> {
    let snap = service.test_single_node_delay(node_name).await?;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
async fn test_region_node_delays(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
    region: Option<ProxyRegion>,
) -> Result<HudSnapshot, String> {
    let snap = service.test_region_node_delays(region).await?;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
async fn switch_to_fastest_node(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
    region: Option<ProxyRegion>,
) -> Result<HudSnapshot, String> {
    let snap = service.switch_to_fastest_node(region).await?;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
#[allow(clippy::too_many_arguments)]
async fn apply_reroute(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
    scope: RerouteScope,
    host: String,
    raw_process: String,
    process_path: String,
    app_name: String,
    target_lane: RouteLane,
) -> Result<HudSnapshot, String> {
    let snap = service
        .apply_reroute(scope, host, raw_process, process_path, app_name, target_lane)
        .await?;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
async fn apply_simulated_domain_rule(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
    host: String,
    target_lane: RouteLane,
) -> Result<HudSnapshot, String> {
    let snap = service
        .apply_simulated_domain_rule(host, target_lane)
        .await?;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
async fn delete_managed_override(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
    id: String,
) -> Result<HudSnapshot, String> {
    let snap = service.delete_managed_override(id).await?;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
async fn undo_last_rule_action(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
) -> Result<HudSnapshot, String> {
    let snap = service.undo_last_rule_action().await?;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
fn enable_one_click_reroute(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
) -> Result<HudSnapshot, String> {
    let snap = service.enable_one_click_reroute()?;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
fn restore_original_clash_script(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
) -> Result<HudSnapshot, String> {
    let snap = service.restore_original_clash_script()?;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
fn refresh_mount_status(app: AppHandle, service: State<'_, Arc<HudService>>) -> HudSnapshot {
    let snap = service.refresh_mount_status();
    emit_snapshot(&app, &snap);
    snap
}

#[tauri::command]
async fn refresh_quota_now(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
) -> Result<HudSnapshot, String> {
    let snap = service.refresh_quota_now().await;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
async fn recheck_static_ip_health(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
) -> Result<HudSnapshot, String> {
    let (snap, note) = service.recheck_static_ip_health().await;
    if let Some((title, body, _)) = note {
        send_native_toast(&app, service.demo_options.enabled, &title, &body);
    }
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
async fn recheck_exit_ip(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
) -> Result<HudSnapshot, String> {
    let (snap, note) = service.recheck_exit_ip().await;
    if let Some((title, body, _)) = note {
        send_native_toast(&app, service.demo_options.enabled, &title, &body);
    }
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
fn renew_static_ip_cycle(
    app: AppHandle,
    service: State<'_, Arc<HudService>>,
) -> Result<HudSnapshot, String> {
    let snap = service.renew_static_ip_cycle_now()?;
    emit_snapshot(&app, &snap);
    Ok(snap)
}

#[tauri::command]
fn dismiss_toast(app: AppHandle, service: State<'_, Arc<HudService>>) -> HudSnapshot {
    let snap = service.dismiss_toast();
    emit_snapshot(&app, &snap);
    snap
}

#[tauri::command]
fn dismiss_recent_auto_heal(app: AppHandle, service: State<'_, Arc<HudService>>) -> HudSnapshot {
    let snap = service.dismiss_recent_auto_heal();
    emit_snapshot(&app, &snap);
    snap
}

#[tauri::command]
fn launch_clash_verge(service: State<'_, Arc<HudService>>) -> Result<(), String> {
    if service.demo_options.enabled {
        return Ok(());
    }
    launch_clash_verge_process()
}

#[tauri::command]
fn quit_app(app: AppHandle, service: State<'_, Arc<HudService>>) {
    service.shutdown();
    app.exit(0);
}

pub fn run() {
    let args: Vec<String> = std::env::args().collect();
    let demo_options = DemoLaunchOptions::parse(&args);
    let service = Arc::new(HudService::new(demo_options.clone()));
    let service_for_setup = Arc::clone(&service);

    tauri::Builder::default()
        .plugin(tauri_plugin_autostart::init(
            MacosLauncher::LaunchAgent,
            None,
        ))
        .plugin(tauri_plugin_notification::init())
        .manage(service)
        .setup(move |app| {
            // Query HKCU launch-at-login state in live mode (never touch registry in --demo mode)
            if !service_for_setup.demo_options.enabled {
                let enabled = app.autolaunch().is_enabled().unwrap_or(false);
                service_for_setup.set_autostart_flag(enabled);
                service_for_setup.start_loopback_if_live();
            }

            // Build system tray (Open Drawer / Collapse to Pill / Quit)
            let initial_snap = service_for_setup.snapshot();
            let (open_lbl, collapse_lbl, quit_lbl) = tray_labels(initial_snap.settings.app_language);
            let open_item = MenuItem::with_id(app, "open_drawer", open_lbl, true, None::<&str>)?;
            let collapse_item =
                MenuItem::with_id(app, "collapse_pill", collapse_lbl, true, None::<&str>)?;
            let quit_item = MenuItem::with_id(app, "quit", quit_lbl, true, None::<&str>)?;
            let tray_menu = Menu::with_items(app, &[&open_item, &collapse_item, &quit_item])?;

            let mut tray_builder = TrayIconBuilder::with_id("main-tray")
                .tooltip("ClashVergeHUD")
                .menu(&tray_menu)
                .show_menu_on_left_click(false)
                .on_menu_event(|app_handle, event| {
                    let svc = app_handle.state::<Arc<HudService>>();
                    match event.id.as_ref() {
                        "open_drawer" => open_drawer_from_system(app_handle, svc.inner().as_ref()),
                        "collapse_pill" => {
                            collapse_pill_from_system(app_handle, svc.inner().as_ref())
                        }
                        "quit" => {
                            svc.shutdown();
                            app_handle.exit(0);
                        }
                        _ => {}
                    }
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    } = event
                    {
                        let app_handle = tray.app_handle();
                        let svc = app_handle.state::<Arc<HudService>>();
                        toggle_drawer_from_system(app_handle, svc.inner().as_ref());
                    }
                });
            if let Some(icon) = app.default_window_icon().cloned() {
                tray_builder = tray_builder.icon(icon);
            }
            let _tray = tray_builder.build(app)?;

            // Register global hotkey Alt+Shift+G in live mode
            if !service_for_setup.demo_options.enabled {
                if let Ok(builder) = tauri_plugin_global_shortcut::Builder::new()
                    .with_shortcuts([GLOBAL_HOTKEY_ACCELERATOR])
                {
                    let shortcut_plugin = builder
                        .with_handler(|app_handle, shortcut, event| {
                            if event.state == ShortcutState::Pressed
                                && shortcut.matches(Modifiers::ALT | Modifiers::SHIFT, Code::KeyG)
                            {
                                let svc = app_handle.state::<Arc<HudService>>();
                                toggle_drawer_from_system(app_handle, svc.inner().as_ref());
                            }
                        })
                        .build();
                    let _ = app.handle().plugin(shortcut_plugin);
                }
            }

            // Apply initial Win11 Mica/Acrylic (or Win10 fallback) & DPI-aware stage positioning
            sync_window_for_snapshot(app.handle(), &service_for_setup, &initial_snap);

            // Spawn live background polling + fullscreen auto-hide monitor (strictly disabled in --demo)
            if !service_for_setup.demo_options.enabled {
                let bg_handle = app.handle().clone();
                let bg_service = Arc::clone(&service_for_setup);
                tauri::async_runtime::spawn(async move {
                    let mut hidden_for_fullscreen = false;
                    loop {
                        let notes = bg_service.poll_live_tick().await;
                        for (title, body, _is_critical) in notes {
                            send_native_toast(&bg_handle, false, &title, &body);
                        }
                        let snap = bg_service.snapshot();

                        // Full-screen auto-hide check (critical red alerts break through immediately)
                        let quns = query_user_notification_state();
                        let should_hide = should_hide_pill_in_fullscreen(
                            snap.stage,
                            snap.settings.hide_pill_in_full_screen,
                            snap.alert_mode,
                            quns,
                        );
                        if let Some(window) = bg_handle.get_webview_window("main") {
                            if should_hide && !hidden_for_fullscreen {
                                let _ = window.hide();
                                hidden_for_fullscreen = true;
                            } else if !should_hide && hidden_for_fullscreen {
                                let _ = window.show();
                                hidden_for_fullscreen = false;
                            }
                        }

                        emit_snapshot(&bg_handle, &snap);

                        let sleep_ms = match snap.stage {
                            DisplayStage::Pill => 3500,
                            DisplayStage::Peek | DisplayStage::Drawer => 2000,
                        };
                        tokio::time::sleep(Duration::from_millis(sleep_ms)).await;
                    }
                });
            }

            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            app_version,
            get_hud_snapshot,
            set_display_stage,
            sync_dock_anchor_from_window,
            set_dock_anchor,
            update_settings,
            set_autostart_enabled,
            simulate_route_query,
            select_proxy_node,
            test_single_node_delay,
            test_region_node_delays,
            switch_to_fastest_node,
            apply_reroute,
            apply_simulated_domain_rule,
            delete_managed_override,
            undo_last_rule_action,
            enable_one_click_reroute,
            restore_original_clash_script,
            refresh_mount_status,
            refresh_quota_now,
            recheck_static_ip_health,
            recheck_exit_ip,
            renew_static_ip_cycle,
            dismiss_toast,
            dismiss_recent_auto_heal,
            launch_clash_verge,
            quit_app
        ])
        .run(tauri::generate_context!())
        .expect("error while running tauri application");
}
