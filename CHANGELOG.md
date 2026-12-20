# Changelog

All notable changes to **ClashVergeHUD** are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.1.0] - 2026-12-20

### Added
- **[Windows]** Complete Tauri v2 companion app (`windows/`): Rust core engine + lightweight TypeScript HUD with Win11 Mica/Acrylic blur (Win10 translucent fallback), DPI scaling, system tray, `Alt+Shift+G` global hotkey, HKCU autostart, fullscreen auto-hide (`SHQueryUserNotificationState`), native Toast notifications, and red-alert fullscreen override.
- **[Windows]** Named Pipe IPC client (auto-discovers `external-controller-pipe` from Clash Verge Rev's `clash-verge.yaml`, falls back to `\\.\pipe\verge-mihomo`, plus optional TCP + `secret` with in-memory `#[serde(skip)]` isolation), `%APPDATA%\ClashVergeHUD\` storage & backups, loopback-only rule server (`127.0.0.1:17899`), embedded `boa_engine` JS sandbox validation, and Go RE2-escaped `PROCESS-PATH-REGEX` / `PROCESS-NAME` rules.
- **[Windows]** Full `--demo` mode (CLI flags and Vite browser query preview `?demo=1&lang=en|zh&stage=...&mode=2lane|3lane&appearance=dark|light`) plus 8 sanitized 2x showcase/simulator screenshots under `assets/screenshots/win-*.png`.
- **[Shared]** Cross-platform contract schemas and fixtures under `shared/schemas/` (`settings.schema.json`, `rules.schema.json`, `public-suffix-allowlist.json`, `exit-ip-drift-cases.json`) and upgraded `scripts/check-privacy.sh` with Windows user path checks.
- **[Shared]** Upgraded `scripts/validate.py` to enforce strict version alignment across `scripts/build-app.sh`, `windows/package.json`, `windows/src-tauri/tauri.conf.json`, `windows/src-tauri/Cargo.toml`, and `CHANGELOG.md`, and to validate all Windows visual assets and documentation links.
- **[Shared]** Added Windows `windows-latest` CI job in `.github/workflows/ci.yml` and updated bilingual `README.md`, `README_ZH.md`, `CONTRIBUTING.md`, and `SECURITY.md` for macOS + Windows dual-platform usage.

### Changed
- **[macOS]** Hardened Dedicated Exit & AI leak guard (`4a6fa8c`): race-condition connection pullback after reload, atomic batch revert, `DOMAIN-SUFFIX` auto-escalation with public suffix allowlist protection, `15s → 60s → 300s` short-backoff retry with persistent red alert after 3 failures, guard degradation alert, fail-closed kill switch, and real exit IP drift detection.

### Fixed
- **[macOS]** Fixed Swift 6.0 strict concurrency warning in `runExitIPProbe` using `WeakStoreRef` (`95ec04d`).

## [1.0.0] - 2026-12-18

### Added
- **3-State Native Liquid Glass HUD**: Edge Micro-Pill (`84×30`), Hover Peek Card (`296×158`), and Full Glass Drawer (`416×632`) with 120Hz animation, fullscreen auto-hide, half-hidden edge docking, and global hotkey (`⌥⇧G`).
- **Out-of-the-Box 2-Lane Monitoring (`Proxy` / `Direct`)**: Auto-discovers Clash Verge Rev Unix sockets (Service & Sidecar modes, plus custom socket override), subscription remaining quota, real-time upload/download speed, and per-app/per-domain live connections.
- **Zero-Restart Hot Rerouting**: Local `127.0.0.1` classical `rule-provider` server + fenced JS script mounting (supports both per-profile scripts and Clash Verge Rev's built-in global `profiles/Script.js`), automatic backup, `JavaScriptCore` syntax & execution verification, atomic reload verification, rollback on mismatch, and 30-step undo history.
- **Live Route Simulator**: Paste any domain, URL, or IP to inspect the exact Mihomo rule and full proxy chain before connecting, with 1-click preset override.
- **Node Benchmark & Fast Switch**: Auto-detects active `Selector` proxy group, dynamically extracts region filter chips, runs concurrent latency tests, and switches to the fastest node in one click.
- **Optional Dedicated / Static IP Exit & AI Leak Guard**: Enable a 3rd dedicated lane for any residential or static proxy node with leak detection, optional auto-heal, two-strike silent health probe, and 30-day billing cycle reminders.
- **Native EN / ZH Bilingual UI**: Defaults to macOS system language with instant live switching (`System` / `English` / `简体中文`) in Settings.
- **Zero-Privacy `--demo` Mode & Offscreen 2x Snapshot Renderer**: Preview all HUD states cleanly without local Clash Verge config or network traffic.
- **Automated Quality Gates**: `scripts/check-privacy.sh`, `scripts/validate.py`, GitHub Actions macOS CI, and tagged Release packaging.
