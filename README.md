<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="assets/hero-light.svg" />
    <img alt="ClashVergeHUD — Native macOS &amp; Windows HUD for Clash Verge Rev" src="assets/hero-dark.svg" width="100%" />
  </picture>
</p>

<p align="center">
  <a href="https://github.com/awlu9547/clash-verge-hud/actions/workflows/ci.yml"><img alt="CI Checks" src="https://img.shields.io/github/actions/workflow/status/awlu9547/clash-verge-hud/ci.yml?branch=main&style=flat-square&label=checks&labelColor=111827&color=0d9488" /></a>
  <a href="https://github.com/awlu9547/clash-verge-hud/releases"><img alt="Latest Release" src="https://img.shields.io/github/v/release/awlu9547/clash-verge-hud?style=flat-square&label=release&labelColor=111827&color=2563eb" /></a>
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B%20Liquid%20Glass-334155?style=flat-square&labelColor=111827" />
  <img alt="Windows 10/11" src="https://img.shields.io/badge/Windows-10%2F11%20Tauri%20v2-334155?style=flat-square&labelColor=111827" />
  <img alt="Swift 6 &amp; Rust" src="https://img.shields.io/badge/Swift%206%20%C2%B7%20Rust-Local--First-334155?style=flat-square&labelColor=111827" />
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-334155?style=flat-square&labelColor=111827" /></a>
  <a href="README_ZH.md"><img alt="简体中文" src="https://img.shields.io/badge/lang-%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-4f46e5?style=flat-square&labelColor=111827" /></a>
</p>

<p align="center">
  <a href="#why-clashvergehud">Why HUD</a> &nbsp;&middot;&nbsp;
  <a href="#visual-tour">Visual Tour</a> &nbsp;&middot;&nbsp;
  <a href="#quick-start">Quick Start</a> &nbsp;&middot;&nbsp;
  <a href="#how-it-works">How It Works</a> &nbsp;&middot;&nbsp;
  <a href="#dedicated-exit-and-ai-guard">Dedicated Exit &amp; AI Guard</a> &nbsp;&middot;&nbsp;
  <a href="#privacy-and-security">Privacy</a> &nbsp;&middot;&nbsp;
  <a href="#build-from-source">Build from Source</a>
</p>

---

**ClashVergeHUD** is a lightweight, local-first **macOS & Windows** companion for [Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev). It docks as a tiny `84×30` translucent pill on your screen edge, unfolds into a hover summary card, and expands into a full routing console — letting you see **which app and domain go through which exit** and **hot-reroute traffic in milliseconds without restarting the Clash core**.

- **Works out of the box** with standard Clash Verge Rev setups (default clean 2-lane `Proxy` / `Direct` view, auto-discovers macOS Unix sockets & Windows Named Pipes, reads subscription quota, and auto-detects your active proxy group).
- **Zero restarts, zero network drops** when adding per-domain or per-app overrides — powered by a loopback classical `rule-provider` (`127.0.0.1:17899`) with atomic reload verification and 30-step undo.
- **Native craft on both platforms**:
  - **macOS**: Pure Swift 6 + AppKit/SwiftUI (`NSGlassEffectView` on macOS 26+, `NSVisualEffectView` on macOS 15+), 120Hz edge animations, zero third-party packages.
  - **Windows**: Tauri v2 (Rust + lightweight WebView2 UI), Win11 Mica/Acrylic blur (smooth Win10 translucent fallback), DPI scaling, system tray, and HKCU autostart.
  - Both share bilingual **English / 简体中文** live switching and fullscreen auto-hide (`⌥⇧G` / `Alt+Shift+G`).

---

## Why ClashVergeHUD

| Daily Clash Verge Rev Pain Point | How ClashVergeHUD Solves It |
|---|---|
| Opening the full Electron window just to check remaining quota or active node | Always-glanceable `84×30` edge pill (`⌥⇧G` / `Alt+Shift+G`) that auto-hides in fullscreen and expands on `100ms` hover |
| Raw connection logs bury actual apps under hundreds of CDN/relay sockets | Groups live traffic by desktop App & browser domain, filters out inner proxy relays, and shows human-readable match reasons |
| Editing YAML rules manually and reloading drops every active connection | 1-click **Route** override writes a loopback rule provider, hot-reloads Mihomo, verifies rule count, and closes only matching old sockets |
| Guessing where a new domain will route before you open it | Built-in **Route Simulator** predicts the exact Mihomo rule and proxy chain for any pasted URL, domain, or IP — with 1-click rule preset |
| Checking node latency & switching regions takes too many clicks | Inline **Node Picker** extracts region chips dynamically from your subscription, benchmarks concurrently, and switches to the fastest node |
| High-value AI / work accounts silently leaking to shared proxy nodes | Optional **Dedicated / Static Exit** 3rd lane with instant leak alerts, optional auto-heal, silent health probe, and billing-cycle reminders |

---

## Visual Tour

### Three-State Liquid Glass HUD & Node Fast Switch

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/showcase-en-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/showcase-en-light.png" />
    <img alt="ClashVergeHUD 3-State Liquid Glass HUD and Node Fast Switch" src="assets/screenshots/showcase-en-dark.png" width="100%" />
  </picture>
</p>

### Route Simulator & Atomic Top-Priority Rules

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/simulator-en-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/simulator-en-light.png" />
    <img alt="ClashVergeHUD Route Simulator and Top-Priority Rules" src="assets/screenshots/simulator-en-dark.png" width="100%" />
  </picture>
</p>

> All macOS screenshots above are captured natively at 2x Retina directly from SwiftUI views using built-in `--demo` mode (zero real user data).

<details>
<summary><strong>Windows 10/11 (Tauri v2) Demo Screenshots</strong></summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/win-showcase-en-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/win-showcase-en-light.png" />
    <img alt="ClashVergeHUD Windows 3-State HUD and Node Fast Switch" src="assets/screenshots/win-showcase-en-dark.png" width="100%" />
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/win-simulator-en-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/win-simulator-en-light.png" />
    <img alt="ClashVergeHUD Windows Route Simulator and Top-Priority Rules" src="assets/screenshots/win-simulator-en-dark.png" width="100%" />
  </picture>
</p>

> Rendered at 2x directly from the Windows `windows/dist` UI in `--demo` mode (zero real user data).

</details>

---

## Quick Start

### macOS

**Requirements**: macOS 15.0+ (Apple Silicon or Intel; hardware Liquid Glass activates automatically on macOS 26+) and Clash Verge Rev (Service or Sidecar Mode).

#### Option 1: Download Prebuilt Release

1. Download `ClashVergeHUD-v1.1.0-macos-universal.zip` and `SHA256SUMS.txt` from [GitHub Releases](https://github.com/awlu9547/clash-verge-hud/releases/latest).
2. Verify the download checksum (optional but recommended), unzip, and move `ClashVergeHUD.app` into `/Applications`.
3. Because community releases are ad-hoc signed (no paid Apple Developer ID notarization yet), clear macOS quarantine once before launching:

```bash
shasum -a 256 ClashVergeHUD-v1.1.0-macos-universal.zip
xattr -cr /Applications/ClashVergeHUD.app
open /Applications/ClashVergeHUD.app
```

#### Option 2: Build & Install from Source (Zero Gatekeeper Prompt)

Requires Xcode Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/awlu9547/clash-verge-hud.git && cd clash-verge-hud && ./scripts/build-app.sh --install --run
```

### Windows

**Requirements**: Windows 10/11 (x64), Microsoft Edge WebView2 Runtime (preinstalled on Win11), and Clash Verge Rev v2.x (Service or Sidecar Mode).

#### Installer vs Portable

Download your preferred package and `SHA256SUMS.txt` from [GitHub Releases](https://github.com/awlu9547/clash-verge-hud/releases/latest):

| Package | File | Best For |
|---|---|---|
| **NSIS Installer** | `ClashVergeHUD-v1.1.0-windows-x64-setup.exe` | Standard per-user install (no admin privileges required, Start Menu shortcut, easy uninstall) |
| **Portable Zip** | `ClashVergeHUD-v1.1.0-windows-x64-portable.zip` | Unzip and run anywhere with zero installer footprint |

#### Verify SHA-256 & Bypass SmartScreen (Unsigned Community Build)

Windows releases are currently unsigned (free open-source code signing is planned after v1.1.0 stabilizes). Verify the SHA-256 checksum in PowerShell against `SHA256SUMS.txt` before running:

```powershell
Get-FileHash .\ClashVergeHUD-v1.1.0-windows-x64-setup.exe -Algorithm SHA256
# Or for the portable zip:
Get-FileHash .\ClashVergeHUD-v1.1.0-windows-x64-portable.zip -Algorithm SHA256
```

On first launch, if Microsoft Defender SmartScreen shows *"Windows protected your PC"*, click **More info** → **Run anyway**.

### First-Launch Experience

- **Out of the box**: Automatically connects to Clash Verge Rev's local IPC (**macOS**: Unix Socket; **Windows**: Named Pipe `external-controller-pipe` with `\\.\pipe\verge-mihomo` fallback) and displays your live **Proxy / Direct** lanes, remaining subscription quota, speed, and active node.
- **Enabling 1-click Hot Reroute**: Open the **Rules** tab and click **Enable** → **Confirm**. ClashVergeHUD backs up your active profile script (or Clash Verge Rev's built-in global `profiles/Script.js`), injects a fenced rule-provider block validated in a local JS sandbox (`JavaScriptCore` on macOS, embedded `boa_engine` on Windows), and prompts you to **reload your active profile once in Clash Verge Rev** to activate — reversible anytime with **Restore**.
- **Global Hotkey & Language**: Press `⌥⇧G` (macOS) or `Alt+Shift+G` (Windows) anytime to toggle the HUD drawer. UI language follows your OS by default and can be switched live between **System / English / 简体中文** in **Settings**.

---

## How It Works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/architecture-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="assets/architecture-light.svg" />
    <img alt="ClashVergeHUD Architecture — Observe, Simulate, Hot-Reroute, Verify" src="assets/architecture-dark.svg" width="100%" />
  </picture>
</p>

1. **Observe via Local IPC**:
   - **macOS**: Connects directly to Clash Verge Rev's local Mihomo Unix socket (`/var/run/clash-verge-service/users/<uid>/verge-mihomo.sock`, Sidecar fallback paths, or a custom socket path in Settings).
   - **Windows**: Reads `external-controller-pipe` from `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml` (falling back to `\\.\pipe\verge-mihomo`, or optional local TCP `external-controller` + in-memory `secret`).
2. **Simulate Before Connecting**: Mirrors Clash's routing precedence locally — checking loopback bypass (`localhost`, `127.0.0.0/8`, `::1`), TUN `route-exclude-address` (including LAN CIDRs), HUD top-priority overrides (`DOMAIN` / `DOMAIN-SUFFIX` / `IP-CIDR` / `PROCESS-NAME` / Go RE2-escaped `PROCESS-PATH-REGEX`), and live `/rules` + `/proxies` chains.
3. **Hot-Reroute via Loopback Provider**: Serves generated classical YAML lists exclusively on `127.0.0.1` (default port `17899`) and injects top-priority `RULE-SET` references into your Clash Verge enhancement script. Clicking **Route** updates the YAML and invokes `PUT /providers/rules/<name>` without touching your main subscription or restarting the core.
4. **Atomic Verification & Selective Socket Close**: Confirms Mihomo's loaded `ruleCount` matches expected rules before showing a success toast (automatically rolling back on mismatch), then closes only existing connections for that specific host/process — plus a post-reload race-condition sweep — so the new route takes effect immediately.

---

## Dedicated Exit and AI Guard

Most users only need the default **2-lane (`Proxy` / `Direct`)** workspace. If you maintain a dedicated residential / static IP proxy (for example, to protect ChatGPT, Claude, or Gemini sessions from shared-node risk flags), enable **Dedicated / Static Exit** in **Settings**:

- **3rd Dedicated Lane**: Select one or more proxy nodes from your Clash Verge config (including custom `proxies` entries) and customize the lane label (e.g., `Static JP`).
- **Hardened AI / High-Risk Leak Guard (v1.1.0)**: Watches your configured high-risk domains and apps with:
  - Immediate micro-pill red alerts (`leakRed`, `ipDriftRed`, `guardDegradedRed`, `staticDownRed`) that stay visible even over fullscreen apps.
  - Optional **Auto-Heal** with race-condition post-reload pullback, atomic batch revert, and `DOMAIN-SUFFIX` auto-escalation (protected by a public suffix allowlist so domains like `.co.jp` or `.vercel.app` are never over-matched).
  - Short-backoff retry (`15s → 60s → 300s`) transitioning to a persistent guard-degradation red alert after 3 failures, plus optional fail-closed connection killing.
  - Optional real **Exit IP Drift Detection** through your local HTTP/SOCKS5 proxy endpoint.
- **Silent Two-Strike Health Probe**: Periodically probes dedicated exit reachability without false alarms on sleep/wake; surfaces a 1-click relay switch button if two consecutive probes fail.
- **30-Day Billing Cycle Reminder**: Optionally enter your renewal anchor date to receive gentle advance reminders with automatic cycle rollover.

---

## Privacy and Security

- **Local-First & Zero Telemetry**: Zero analytics, zero crash uploaders, and zero remote update pings on both macOS and Windows.
- **Transparent Network Boundary**: All routing, monitoring, and rule reloads stay strictly on local IPC (Unix Socket / Named Pipe) and loopback `127.0.0.1:17899` (no inbound LAN exposure or Windows Firewall prompt). Outbound requests occur only when explicitly triggered/enabled: manual subscription quota refresh sends a `HEAD` request directly to your own subscription URL (`subscription-userinfo` header), node latency tests ask local Mihomo to probe `generate_204`, and optional Exit IP drift detection checks via your local proxy. Subscription URLs and controller secrets are never logged or sent to any third party.
- **Non-Destructive Script Mounting**: Always writes a timestamped backup (`~/Library/Application Support/ClashVergeHUD/backups/` on macOS, `%APPDATA%\ClashVergeHUD\backups\` on Windows) before editing any JS script, verifies the resulting script in a local sandbox (`JavaScriptCore` / `boa_engine`) before writing, and supports 1-click full restore.
- **Privacy Gate in CI**: Every commit and pull request is checked by [`scripts/check-privacy.sh`](scripts/check-privacy.sh) to block accidental local user paths, hardcoded public IPs, or private credentials.

See [SECURITY.md](SECURITY.md) for full details and vulnerability reporting.

---

## Build from Source

### macOS (Swift 6)

```bash
# Run the full unit test suite
swift test

# Run privacy & asset/doc validation gates
bash scripts/check-privacy.sh
python3 scripts/validate.py

# Preview the UI in zero-privacy Demo Mode (no Clash Verge required)
swift build
.build/debug/ClashVergeHUD --demo --lang en --stage drawer
.build/debug/ClashVergeHUD --demo --lang zh --stage nodes

# Build a Universal macOS .app bundle (arm64 + x86_64)
./scripts/build-app.sh --universal
```

### Windows (Tauri v2 · Rust + Node 22)

```powershell
cd windows
npm ci
npm run typecheck
npm test
npm run build

# Run Rust core tests
cd src-tauri
cargo test
cargo clippy --all-targets

# Build NSIS installer & binary
cd ..
npx tauri build
```

You can also preview the Windows UI in any browser without Rust or Clash Verge:

```bash
cd windows && npm run dev
# Visit http://localhost:1420/?demo=1&lang=en&stage=drawer&mode=3lane&appearance=dark
```

### Key CLI Flags (`--demo`)

| Flag | Values | Description |
|---|---|---|
| `--demo` | — | Launches pure in-memory showcase mode (zero disk/socket/network access) |
| `--lang` | `en`, `zh`, `system` | Overrides UI language for the demo session |
| `--stage` | `pill`, `peek`, `drawer`, `nodes`, `sim`, `rules`, `settings` | Opens directly to a specific HUD stage |
| `--mode` | `2lane`, `3lane` | Switches between 2-lane and 3-lane Dedicated Exit demo (defaults to `3lane` in `--demo`; live app defaults to `2lane`) |
| `--appearance` | `dark`, `light` | Forces dark or light macOS appearance |
| `--snapshot <dir>` | Path | Renders offscreen 2x Retina PNGs of the 6 primary HUD stages (`pill`, `peek`, `drawer`, `nodes`, `sim`, `rules`) and exits |

---

## FAQ and Troubleshooting

<details>
<summary><strong>ClashVergeHUD shows "Clash core disconnected" even though Clash Verge Rev is running</strong></summary>

1. Verify Clash Verge Rev's core is running (Service Mode or Sidecar Mode).
2. Open **Settings**, scroll to **Mihomo Unix Socket (leave blank to auto-detect)**, and inspect which socket exists on your Mac:
   ```bash
   ls -la /var/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock /tmp/verge/verge-mihomo.sock /tmp/verge-mihomo.sock 2>/dev/null
   ```
3. Paste the exact socket path into **Mihomo Unix Socket** and click **Save**.

</details>

<details>
<summary><strong>Does enabling Hot Reroute break my existing Clash Verge Rev profile or custom script?</strong></summary>

No. ClashVergeHUD wraps its snippet in explicit `// BEGIN CLASH_VERGE_HUD` / `// END CLASH_VERGE_HUD` markers, validates the merged JavaScript in a local sandbox (`JavaScriptCore` on macOS, `boa_engine` on Windows) before saving, and keeps a timestamped backup under `~/Library/Application Support/ClashVergeHUD/backups/` (macOS) or `%APPDATA%\ClashVergeHUD\backups\` (Windows). Clicking **Restore** in the **Rules** tab cleanly removes the injected block and restores your original file (reload your profile once in Clash Verge Rev to complete restoration).

</details>

<details>
<summary><strong>Windows shows "Clash core disconnected" even though Clash Verge Rev is running</strong></summary>

1. Verify Clash Verge Rev v2.x is running (Service Mode or Sidecar Mode).
2. ClashVergeHUD automatically reads `external-controller-pipe` from `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml` and falls back to `\\.\pipe\verge-mihomo`.
3. If you use a custom pipe name or local TCP `external-controller` + `secret`, open **Settings** and enter it explicitly.

</details>

<details>
<summary><strong>Why do macOS Gatekeeper or Windows SmartScreen warn on first launch?</strong></summary>

Community release binaries are not yet signed with paid Apple Developer ID / Windows EV certificates. Verify `SHA256SUMS.txt` first, then on macOS run `xattr -cr /Applications/ClashVergeHUD.app` once (or build locally with `./scripts/build-app.sh --install --run`), and on Windows click **More info** → **Run anyway** in the SmartScreen dialog.

</details>

---

## Disclaimer and License

ClashVergeHUD is an independent open-source companion project and is **not affiliated with, endorsed by, or officially connected to** Clash Verge Rev or Mihomo.

Released under the [MIT License](LICENSE) &copy; 2026 [evan](https://github.com/awlu9547).
