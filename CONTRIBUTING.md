# Contributing to ClashVergeHUD

Thank you for helping make ClashVergeHUD better! This repository is a monorepo hosting both the native **macOS** app (repository root) and the **Windows** Tauri v2 app (`windows/`), sharing cross-platform schemas and fixtures under `shared/schemas/`.

## Requirements

### macOS (Repository Root)

- macOS 15.0+ (macOS 26+ enables hardware `NSGlassEffectView` Liquid Glass; macOS 15 falls back seamlessly to `NSVisualEffectView`)
- Xcode 16+ / Swift 6.0+ toolchain
- Clash Verge Rev installed locally (optional if developing UI with `--demo` mode)

### Windows (`windows/`)

- Windows 10/11 (x64) with Microsoft Edge WebView2 Runtime
- Rust 1.77.2+ (`rustup`) and Visual Studio C++ Build Tools (MSVC)
- Node.js 22+ and npm
- Clash Verge Rev v2.x installed locally (optional if developing UI with `--demo` mode)

## Development Workflow

### macOS

```bash
# 1. Clone and run tests
git clone https://github.com/awlu9547/clash-verge-hud.git
cd clash-verge-hud
swift test

# 2. Preview UI without touching your local Clash Verge Rev config
swift build
.build/debug/ClashVergeHUD --demo --lang en --stage drawer
.build/debug/ClashVergeHUD --demo --lang zh --stage nodes

# 3. Build a standalone .app bundle
./scripts/build-app.sh
```

### Windows

```bash
# 1. Install frontend dependencies and run contract/UI checks
cd windows
npm ci
npm run typecheck
npm test
npm run build

# 2. Run Rust core unit tests and clippy checks
cd src-tauri
cargo test
cargo clippy --all-targets

# 3. Preview UI in browser demo mode (zero Clash Verge config required)
cd ..
npm run dev
# Open http://localhost:1420/?demo=1&lang=en&stage=drawer&mode=3lane&appearance=dark

# 4. Run or package the desktop Tauri v2 app
npx tauri dev
npx tauri build
```

## Before Opening a Pull Request

Run the applicable local quality gates before submitting:

```bash
# macOS
swift test

# Windows (when modifying windows/ or shared/schemas/)
cd windows && npm run typecheck && npm test && npm run build && cd src-tauri && cargo test && cd ../..

# Shared gates (always run)
bash scripts/check-privacy.sh
python3 scripts/validate.py
```

Please keep these principles in mind:

1. **Keep macOS zero-dependency**: Keep root `Package.swift` free of external packages unless there is a compelling reason discussed in an issue first. In `windows/`, prefer pure-Rust crates that build cleanly on `windows-latest` without extra CMake/bindgen toolchains.
2. **Bilingual parity**: Any user-visible string should go through `L10n.t("English", "简体中文")` (macOS) or `windows/src/i18n.ts` (Windows) and fit cleanly in both `84×30` Micro-Pill and `296×158` Hover Peek Card without truncation.
3. **Never hardcode personal or provider-specific topology**: Avoid hardcoding proxy provider names, fixed region rules, static IPs, or local user paths (`C:\Users\<name>\` or `/Users/<name>/`). Use RFC 5737 test IPs (`203.0.113.x`), `example.com`, and placeholder usernames in unit tests.
4. **Shared contracts & aligned versions**: Keep `shared/schemas/` aligned with both Swift and Rust/TS models. Both platforms share a single `vX.Y.Z` version enforced by `scripts/validate.py` and `windows/tests/schemas.test.ts`.
5. **Safe script & rule transactions**: Any change touching `RuleOverrideManager` / `LoopbackRuleServer` (macOS) or `rule_override.rs` / `loopback_server.rs` (Windows) must preserve backup, sandbox validation (`JavaScriptCore` / `boa_engine`), and rollback tests.

## Commit Style

We follow Conventional Commits (`feat:`, `fix:`, `docs:`, `refactor:`, `test:`, `chore:`).
