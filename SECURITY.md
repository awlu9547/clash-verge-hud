# Security Policy

## Architectural Guarantees

ClashVergeHUD is designed as a strictly local macOS companion for Clash Verge Rev:

- **Zero Telemetry & Zero Third-Party Dependencies**: Built with pure Swift 6 and Apple system frameworks (`AppKit`, `SwiftUI`, `Carbon`, `Network`, `JavaScriptCore`, `UserNotifications`, `ServiceManagement`). No analytics, crash uploaders, or remote update pings.
- **Local-Only IPC**: Communicates with the local Mihomo core exclusively via Clash Verge Rev's Unix Domain Socket (auto-discovered or user-configured) and serves generated rule YAML only on loopback `127.0.0.1`.
- **Safe Script Mounting**: Before modifying any Clash Verge Rev enhancement script (`Script.js` or profile script), ClashVergeHUD creates a timestamped backup in `~/Library/Application Support/ClashVergeHUD/backups/`, injects strictly within fenced markers, validates syntax and execution via `JavaScriptCore`, and exposes 1-click restore.
- **Atomic Rule Updates**: Rule overrides are persisted only after verifying Mihomo reloads the expected rule count; mismatches trigger automatic rollback.
- **Transparent Outbound Boundary**: Normal monitoring and hot-rerouting use local Unix Socket and loopback `127.0.0.1` only. The only optional outbound request initiated by ClashVergeHUD itself is a user-triggered `HEAD` request directly to the user's own Clash subscription URL (when clicking manual quota refresh) to read the `subscription-userinfo` HTTP header; node latency probes are executed by the local Mihomo core. Subscription URLs and tokens are never logged, persisted outside Clash Verge Rev's own config directory, or transmitted to any third party.

## Supported Versions

| Version | Supported |
|---|---|
| `1.x` | Yes |

## Reporting a Vulnerability

If you discover a security or privacy issue (for example, loopback exposure, script injection edge cases, or unintended data persistence):

1. Please do **not** open a public GitHub issue with exploit details.
2. Use GitHub's **Private Vulnerability Reporting** ("Security" → "Advisories" → "Report a vulnerability") on `awlu9547/clash-verge-hud`, or email `luanwen06@gmail.com` with steps to reproduce and affected macOS / Clash Verge Rev versions.
3. We aim to acknowledge reports within 48 hours and publish a fix promptly once verified.
