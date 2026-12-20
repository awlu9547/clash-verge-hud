# Security Policy

## Architectural Guarantees

ClashVergeHUD is designed as a strictly local companion for Clash Verge Rev on **macOS** and **Windows**:

- **Zero Telemetry & Minimal Attack Surface**: No analytics, crash uploaders, or remote update pings on either platform. The macOS app uses pure Swift 6 and Apple system frameworks (`AppKit`, `SwiftUI`, `Carbon`, `Network`, `JavaScriptCore`, `UserNotifications`, `ServiceManagement`) with zero third-party packages. The Windows app uses Tauri v2 (Rust + lightweight WebView2 TypeScript UI) with local-only plugins (`autostart`, `global-shortcut`, `notification`) and an embedded pure-Rust JS engine (`boa_engine`).
- **Local-Only IPC**:
  - **macOS**: Communicates with Mihomo exclusively via Clash Verge Rev's local Unix Domain Socket (auto-discovered or user-configured).
  - **Windows**: Connects via Clash Verge Rev's local Named Pipe (dynamically reading `external-controller-pipe` from `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml`, falling back to `\\.\pipe\verge-mihomo`). If a user explicitly falls back to a local TCP `external-controller` with `secret`, the secret is held in memory only (`#[serde(skip)]` with redacted `Debug` formatting) and never logged or sent to the frontend UI.
- **Loopback-Only Rule Provider**: Both platforms bind the local classical YAML rule server strictly to `127.0.0.1` (default port `17899`), avoiding LAN exposure and Windows Firewall inbound prompts.
- **Safe Script Mounting & Storage Boundaries**:
  - **macOS**: Stores settings, rules, and timestamped script backups under `~/Library/Application Support/ClashVergeHUD/` and validates merged enhancement scripts in Apple's `JavaScriptCore` sandbox before writing.
  - **Windows**: Stores settings, rules, and timestamped script backups strictly under `%APPDATA%\ClashVergeHUD\` (per-user roaming profile, no administrator privileges required) and dry-runs merged enhancement scripts inside the embedded `boa_engine` sandbox before writing.
  - Both platforms inject strictly within explicit `// BEGIN CLASH_VERGE_HUD` / `// END CLASH_VERGE_HUD` markers and provide 1-click full restore.
- **Atomic Rule Updates & Fail-Closed Guard**: Rule overrides are persisted only after verifying Mihomo reloads the expected rule count; mismatches trigger automatic rollback. When Dedicated Exit guard is enabled, failed reloads perform short-backoff retries, surface persistent red-light degradation alerts, and optionally close leaked connections.
- **Transparent Outbound Boundary**: Normal monitoring and hot-rerouting use local IPC (Unix Socket / Named Pipe) and loopback `127.0.0.1` only. Outbound requests occur only when explicitly triggered or enabled by the user: manual subscription quota refresh sends a `HEAD` request directly to the user's own subscription URL to read `subscription-userinfo`; node latency tests delegate standard `generate_204` probes to local Mihomo; and optional Exit IP drift detection checks the configured exit via the local proxy endpoint. Subscription URLs and controller secrets are never logged or sent to any third party.
- **Release Integrity**: Unsigned/ad-hoc community builds are accompanied by `SHA256SUMS.txt` so users can verify download integrity before clearing macOS quarantine (`xattr -cr`) or Windows SmartScreen prompts.

## Supported Versions

| Version | Supported |
|---|---|
| `1.x` | Yes |

## Reporting a Vulnerability

If you discover a security or privacy issue (for example, loopback exposure, Named Pipe / socket handling, script injection edge cases, or unintended data persistence):

1. Please do **not** open a public GitHub issue with exploit details.
2. Use GitHub's **Private Vulnerability Reporting** ("Security" → "Advisories" → "Report a vulnerability") on `awlu9547/clash-verge-hud`, or email `luanwen06@gmail.com` with steps to reproduce and affected OS (macOS / Windows) and Clash Verge Rev versions.
3. We aim to acknowledge reports within 48 hours and publish a fix promptly once verified.
