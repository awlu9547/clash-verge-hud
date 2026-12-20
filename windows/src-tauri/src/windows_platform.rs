use crate::alert_guard::HandleAlertMode;
use serde::{Deserialize, Serialize};
use tauri::{LogicalPosition, LogicalSize, Position, Size, WebviewWindow};

pub const PILL_WIDTH: f64 = 84.0;
pub const PILL_HEIGHT: f64 = 30.0;
pub const PEEK_WIDTH: f64 = 296.0;
pub const PEEK_HEIGHT: f64 = 158.0;
pub const DRAWER_WIDTH: f64 = 416.0;
pub const DRAWER_HEIGHT: f64 = 632.0;

pub const GLOBAL_HOTKEY_ACCELERATOR: &str = "Alt+Shift+G";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum DisplayStage {
    Pill,
    Peek,
    Drawer,
}

impl DisplayStage {
    pub fn logical_size(self) -> (f64, f64) {
        match self {
            Self::Pill => (PILL_WIDTH, PILL_HEIGHT),
            Self::Peek => (PEEK_WIDTH, PEEK_HEIGHT),
            Self::Drawer => (DRAWER_WIDTH, DRAWER_HEIGHT),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum WindowBackdropMode {
    Mica,
    Acrylic,
    Fallback,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DockAnchor {
    pub docked_left: bool,
    pub center_y_ratio: f64,
}

impl Default for DockAnchor {
    fn default() -> Self {
        Self {
            docked_left: false,
            center_y_ratio: 0.14,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LogicalRect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl LogicalRect {
    pub fn max_x(self) -> f64 {
        self.x + self.width
    }

    pub fn max_y(self) -> f64 {
        self.y + self.height
    }

    pub fn mid_x(self) -> f64 {
        self.x + self.width / 2.0
    }

    pub fn mid_y(self) -> f64 {
        self.y + self.height / 2.0
    }
}

/// Converts a physical monitor rect + DPI scale factor (1.0 / 1.25 / 1.5 / 2.0) into logical DIPs.
pub fn monitor_logical_rect(
    phys_x: i32,
    phys_y: i32,
    phys_width: u32,
    phys_height: u32,
    scale_factor: f64,
) -> LogicalRect {
    let sf = if scale_factor.is_finite() && scale_factor > 0.25 {
        scale_factor
    } else {
        1.0
    };
    LogicalRect {
        x: f64::from(phys_x) / sf,
        y: f64::from(phys_y) / sf,
        width: f64::from(phys_width) / sf,
        height: f64::from(phys_height) / sf,
    }
}

/// Computes the exact DPI-independent logical origin & size for the current HUD stage.
/// Top-left origin coordinate system (Windows / Tauri standard).
pub fn compute_stage_frame(
    stage: DisplayStage,
    anchor: DockAnchor,
    monitor: LogicalRect,
    quiet_edge_peeking: bool,
    alert_mode: HandleAlertMode,
) -> LogicalRect {
    let (w, h) = stage.logical_size();
    let ratio = anchor.center_y_ratio.clamp(0.0, 1.0);
    // Reserve ~48 logical px at the bottom for Windows taskbar so the HUD never hides behind it.
    let usable_bottom = (monitor.max_y() - 48.0).max(monitor.y + h + 16.0);
    let usable_height = (usable_bottom - monitor.y).max(h);

    let anchor_pill_y = monitor.y + (usable_height - PILL_HEIGHT) * ratio;
    let anchor_mid_y = anchor_pill_y + PILL_HEIGHT / 2.0;

    let margin_y = match stage {
        DisplayStage::Pill => 18.0,
        DisplayStage::Peek | DisplayStage::Drawer => 14.0,
    };
    let min_y = monitor.y + margin_y;
    let max_y = (usable_bottom - h - margin_y).max(min_y);
    let y = (anchor_mid_y - h / 2.0).clamp(min_y, max_y);

    let x = match stage {
        DisplayStage::Pill => {
            let quiet = quiet_edge_peeking && alert_mode == HandleAlertMode::None;
            if quiet {
                let exposed = 20.0;
                if anchor.docked_left {
                    monitor.x - (w - exposed)
                } else {
                    monitor.max_x() - exposed
                }
            } else if anchor.docked_left {
                monitor.x + 12.0
            } else {
                monitor.max_x() - w - 12.0
            }
        }
        DisplayStage::Peek | DisplayStage::Drawer => {
            if anchor.docked_left {
                monitor.x + 12.0
            } else {
                monitor.max_x() - w - 12.0
            }
        }
    };

    LogicalRect {
        x: x.round(),
        y: y.round(),
        width: w,
        height: h,
    }
}

/// Recomputes dock side (left/right) and vertical Y ratio after the user drags the pill or card.
pub fn compute_anchor_from_window(window_rect: LogicalRect, monitor: LogicalRect) -> DockAnchor {
    let docked_left = window_rect.mid_x() < monitor.mid_x();
    let usable_bottom = (monitor.max_y() - 48.0).max(monitor.y + PILL_HEIGHT + 36.0);
    let usable_span = (usable_bottom - monitor.y - PILL_HEIGHT).max(1.0);
    let min_pill_y = monitor.y + 18.0;
    let max_pill_y = (usable_bottom - PILL_HEIGHT - 18.0).max(min_pill_y);

    let target_pill_y = if window_rect.y <= monitor.y + 16.0 {
        min_pill_y
    } else if window_rect.max_y() >= usable_bottom - 16.0 {
        max_pill_y
    } else {
        (window_rect.mid_y() - PILL_HEIGHT / 2.0).clamp(min_pill_y, max_pill_y)
    };

    let ratio = ((target_pill_y - monitor.y) / usable_span).clamp(0.0, 1.0);
    DockAnchor {
        docked_left,
        center_y_ratio: ratio,
    }
}

/// Cross-platform mirror of Win32 `QUERY_USER_NOTIFICATION_STATE` (`SHQueryUserNotificationState`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UserNotificationState {
    NotPresent,
    Busy,
    RunningD3dFullScreen,
    PresentationMode,
    AcceptsNotifications,
    QuietTime,
    App,
    Unknown,
}

impl UserNotificationState {
    pub fn from_raw_quns(raw: i32) -> Self {
        match raw {
            1 => Self::NotPresent,
            2 => Self::Busy,
            3 => Self::RunningD3dFullScreen,
            4 => Self::PresentationMode,
            5 => Self::AcceptsNotifications,
            6 => Self::QuietTime,
            7 => Self::App,
            _ => Self::Unknown,
        }
    }

    pub fn is_fullscreen_or_presenting(self) -> bool {
        matches!(
            self,
            Self::Busy | Self::RunningD3dFullScreen | Self::PresentationMode
        )
    }
}

/// Queries Windows `SHQueryUserNotificationState` to detect fullscreen video, games, or presentations.
pub fn query_user_notification_state() -> UserNotificationState {
    #[cfg(windows)]
    {
        use windows_sys::Win32::UI::Shell::{
            SHQueryUserNotificationState, QUERY_USER_NOTIFICATION_STATE,
        };
        let mut raw: QUERY_USER_NOTIFICATION_STATE = 0;
        let hr = unsafe { SHQueryUserNotificationState(&mut raw) };
        if hr == 0 {
            return UserNotificationState::from_raw_quns(raw);
        }
        UserNotificationState::Unknown
    }
    #[cfg(not(windows))]
    {
        UserNotificationState::AcceptsNotifications
    }
}

/// Pure full-screen visibility decision:
/// - Hides the collapsed pill during fullscreen video/games/presentations when enabled.
/// - Critical red alerts (`leakRed`, `ipDriftRed`, `guardDegradedRed`, `staticDownRed`) ALWAYS override
///   full-screen hide so the user never misses a high-risk security alert.
pub fn should_hide_pill_in_fullscreen(
    stage: DisplayStage,
    hide_pill_in_full_screen: bool,
    alert_mode: HandleAlertMode,
    notification_state: UserNotificationState,
) -> bool {
    stage == DisplayStage::Pill
        && hide_pill_in_full_screen
        && !alert_mode.is_critical()
        && notification_state.is_fullscreen_or_presenting()
}

/// Applies native Win11 DWM Acrylic/Mica backdrop & rounded corners when supported, smoothly falling
/// back to `WindowBackdropMode::Fallback` on Win10 or non-Windows platforms.
///
/// For the `Pill` stage we disable rectangular DWM backdrop so the CSS capsule renders with crisp
/// fully-rounded ends and zero square frame artifact.
pub fn apply_window_backdrop(
    window: &WebviewWindow,
    stage: DisplayStage,
    is_dark: bool,
) -> WindowBackdropMode {
    #[cfg(windows)]
    {
        use std::ffi::c_void;
        use windows_sys::Win32::Foundation::HWND;
        use windows_sys::Win32::Graphics::Dwm::DwmSetWindowAttribute;

        const DWMWA_USE_IMMERSIVE_DARK_MODE: u32 = 20;
        const DWMWA_WINDOW_CORNER_PREFERENCE: u32 = 33;
        const DWMWA_SYSTEMBACKDROP_TYPE: u32 = 38;

        const DWMWCP_DONOTROUND: i32 = 1;
        const DWMWCP_ROUND: i32 = 2;

        const DWMSBT_NONE: i32 = 1;
        const DWMSBT_MAINWINDOW: i32 = 2; // Mica
        const DWMSBT_TRANSIENTWINDOW: i32 = 3; // Acrylic

        let Ok(raw_hwnd) = window.hwnd() else {
            return WindowBackdropMode::Fallback;
        };
        let hwnd = raw_hwnd.0 as usize as HWND;

        unsafe {
            let dark_val: i32 = if is_dark { 1 } else { 0 };
            let _ = DwmSetWindowAttribute(
                hwnd,
                DWMWA_USE_IMMERSIVE_DARK_MODE,
                &dark_val as *const i32 as *const c_void,
                std::mem::size_of::<i32>() as u32,
            );

            if stage == DisplayStage::Pill {
                let corner = DWMWCP_DONOTROUND;
                let _ = DwmSetWindowAttribute(
                    hwnd,
                    DWMWA_WINDOW_CORNER_PREFERENCE,
                    &corner as *const i32 as *const c_void,
                    std::mem::size_of::<i32>() as u32,
                );
                let backdrop = DWMSBT_NONE;
                let _ = DwmSetWindowAttribute(
                    hwnd,
                    DWMWA_SYSTEMBACKDROP_TYPE,
                    &backdrop as *const i32 as *const c_void,
                    std::mem::size_of::<i32>() as u32,
                );
                return WindowBackdropMode::Fallback;
            }

            let corner = DWMWCP_ROUND;
            let _ = DwmSetWindowAttribute(
                hwnd,
                DWMWA_WINDOW_CORNER_PREFERENCE,
                &corner as *const i32 as *const c_void,
                std::mem::size_of::<i32>() as u32,
            );

            // Prefer Win11 Acrylic (`DWMSBT_TRANSIENTWINDOW`) for floating popovers; fall back to Mica,
            // and if DWM returns non-zero HRESULT (Windows 10), return `Fallback` so CSS takes over.
            let acrylic = DWMSBT_TRANSIENTWINDOW;
            if DwmSetWindowAttribute(
                hwnd,
                DWMWA_SYSTEMBACKDROP_TYPE,
                &acrylic as *const i32 as *const c_void,
                std::mem::size_of::<i32>() as u32,
            ) == 0
            {
                return WindowBackdropMode::Acrylic;
            }

            let mica = DWMSBT_MAINWINDOW;
            if DwmSetWindowAttribute(
                hwnd,
                DWMWA_SYSTEMBACKDROP_TYPE,
                &mica as *const i32 as *const c_void,
                std::mem::size_of::<i32>() as u32,
            ) == 0
            {
                return WindowBackdropMode::Mica;
            }
        }
        WindowBackdropMode::Fallback
    }
    #[cfg(not(windows))]
    {
        let _ = (window, stage, is_dark);
        WindowBackdropMode::Fallback
    }
}

/// Resizes and repositions the Tauri window using DPI-aware logical coordinates.
pub fn position_window_for_stage(
    window: &WebviewWindow,
    stage: DisplayStage,
    anchor: DockAnchor,
    quiet_edge_peeking: bool,
    alert_mode: HandleAlertMode,
) {
    let monitor_rect = current_monitor_logical_rect(window).unwrap_or(LogicalRect {
        x: 0.0,
        y: 0.0,
        width: 1920.0,
        height: 1080.0,
    });
    let frame = compute_stage_frame(stage, anchor, monitor_rect, quiet_edge_peeking, alert_mode);
    let _ = window.set_size(Size::Logical(LogicalSize::new(frame.width, frame.height)));
    let _ = window.set_position(Position::Logical(LogicalPosition::new(frame.x, frame.y)));
}

pub fn current_monitor_logical_rect(window: &WebviewWindow) -> Option<LogicalRect> {
    let monitor = window
        .current_monitor()
        .ok()
        .flatten()
        .or_else(|| window.primary_monitor().ok().flatten())?;
    let pos = monitor.position();
    let size = monitor.size();
    Some(monitor_logical_rect(
        pos.x,
        pos.y,
        size.width,
        size.height,
        monitor.scale_factor(),
    ))
}

pub fn capture_anchor_from_current_window(window: &WebviewWindow) -> Option<DockAnchor> {
    let monitor = window
        .current_monitor()
        .ok()
        .flatten()
        .or_else(|| window.primary_monitor().ok().flatten())?;
    let sf = monitor.scale_factor();
    let mon_pos = monitor.position();
    let mon_size = monitor.size();
    let mon_rect = monitor_logical_rect(mon_pos.x, mon_pos.y, mon_size.width, mon_size.height, sf);

    let win_pos = window.outer_position().ok()?;
    let win_size = window.outer_size().ok()?;
    let win_rect = monitor_logical_rect(win_pos.x, win_pos.y, win_size.width, win_size.height, sf);

    Some(compute_anchor_from_window(win_rect, mon_rect))
}

/// Launches Clash Verge Rev on Windows by checking standard per-user & system install paths.
pub fn launch_clash_verge_process() -> Result<(), String> {
    #[cfg(windows)]
    {
        use std::path::PathBuf;
        use std::process::Command;

        let mut candidates: Vec<PathBuf> = Vec::new();
        if let Ok(local_app) = std::env::var("LOCALAPPDATA") {
            candidates.push(
                PathBuf::from(&local_app)
                    .join("Programs")
                    .join("Clash Verge")
                    .join("clash-verge.exe"),
            );
            candidates.push(
                PathBuf::from(&local_app)
                    .join("Clash Verge")
                    .join("clash-verge.exe"),
            );
        }
        if let Ok(pf) = std::env::var("ProgramFiles") {
            candidates.push(PathBuf::from(pf).join("Clash Verge").join("clash-verge.exe"));
        }

        for exe in &candidates {
            if exe.is_file() {
                return Command::new(exe)
                    .spawn()
                    .map(|_| ())
                    .map_err(|e| format!("Failed to launch {}: {e}", exe.display()));
            }
        }
        Err("Clash Verge Rev executable not found in standard install paths.".to_string())
    }
    #[cfg(not(windows))]
    {
        Err("Launching Clash Verge Rev from Windows HUD is only supported on Windows.".to_string())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn computes_dpi_scaled_frames_for_100_125_150_200_percent() {
        for (phys_w, phys_h, scale) in [
            (1920u32, 1080u32, 1.0),
            (2560, 1440, 1.25),
            (3840, 2160, 1.5),
            (3840, 2160, 2.0),
        ] {
            let mon = monitor_logical_rect(0, 0, phys_w, phys_h, scale);
            let anchor = DockAnchor {
                docked_left: false,
                center_y_ratio: 0.2,
            };
            let pill = compute_stage_frame(
                DisplayStage::Pill,
                anchor,
                mon,
                false,
                HandleAlertMode::None,
            );
            assert_eq!(pill.width, PILL_WIDTH);
            assert_eq!(pill.height, PILL_HEIGHT);
            assert!((pill.max_x() - (mon.width - 12.0)).abs() <= 1.0);
            assert!(pill.y >= 18.0 && pill.max_y() <= mon.height - 48.0);

            let drawer = compute_stage_frame(
                DisplayStage::Drawer,
                anchor,
                mon,
                false,
                HandleAlertMode::None,
            );
            assert_eq!(drawer.width, DRAWER_WIDTH);
            assert_eq!(drawer.height, DRAWER_HEIGHT);
            assert!(drawer.x >= 0.0 && drawer.max_x() <= mon.width);
            assert!(drawer.y >= 14.0 && drawer.max_y() <= mon.height - 48.0);
        }
    }

    #[test]
    fn quiet_edge_peeking_tucks_pill_only_when_no_alert() {
        let mon = monitor_logical_rect(0, 0, 1920, 1080, 1.0);
        let anchor = DockAnchor {
            docked_left: false,
            center_y_ratio: 0.2,
        };
        let tucked = compute_stage_frame(
            DisplayStage::Pill,
            anchor,
            mon,
            true,
            HandleAlertMode::None,
        );
        assert!(tucked.max_x() > mon.max_x());

        let alerted = compute_stage_frame(
            DisplayStage::Pill,
            anchor,
            mon,
            true,
            HandleAlertMode::LeakRed,
        );
        assert!(alerted.max_x() <= mon.max_x());
    }

    #[test]
    fn fullscreen_auto_hide_reappears_on_critical_red_alerts() {
        assert!(should_hide_pill_in_fullscreen(
            DisplayStage::Pill,
            true,
            HandleAlertMode::None,
            UserNotificationState::RunningD3dFullScreen
        ));
        assert!(should_hide_pill_in_fullscreen(
            DisplayStage::Pill,
            true,
            HandleAlertMode::QuotaAmber,
            UserNotificationState::PresentationMode
        ));
        // Critical red alerts must break through fullscreen hide
        for critical in [
            HandleAlertMode::LeakRed,
            HandleAlertMode::IpDriftRed,
            HandleAlertMode::GuardDegradedRed,
            HandleAlertMode::StaticDownRed,
        ] {
            assert!(!should_hide_pill_in_fullscreen(
                DisplayStage::Pill,
                true,
                critical,
                UserNotificationState::RunningD3dFullScreen
            ));
        }
        // Drawer / Peek never auto-hide via pill fullscreen guard
        assert!(!should_hide_pill_in_fullscreen(
            DisplayStage::Drawer,
            true,
            HandleAlertMode::None,
            UserNotificationState::RunningD3dFullScreen
        ));
    }

    #[test]
    fn anchor_calculator_snaps_to_nearest_horizontal_edge() {
        let mon = monitor_logical_rect(0, 0, 1920, 1080, 1.0);
        let left_card = LogicalRect {
            x: 100.0,
            y: 300.0,
            width: PEEK_WIDTH,
            height: PEEK_HEIGHT,
        };
        assert!(compute_anchor_from_window(left_card, mon).docked_left);

        let right_card = LogicalRect {
            x: 1500.0,
            y: 300.0,
            width: PEEK_WIDTH,
            height: PEEK_HEIGHT,
        };
        assert!(!compute_anchor_from_window(right_card, mon).docked_left);
    }
}
