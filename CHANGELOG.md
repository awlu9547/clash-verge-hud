# Changelog

All notable changes to **ClashVergeHUD** are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
