pub mod alert_guard;
pub mod config_reader;
pub mod contracts;
pub mod exit_ip_checker;
pub mod loopback_server;
pub mod mihomo_client;
pub mod rule_override;

#[tauri::command]
fn app_version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}

pub fn run() {
    tauri::Builder::default()
        .invoke_handler(tauri::generate_handler![app_version])
        .run(tauri::generate_context!())
        .expect("error while running tauri application");
}
