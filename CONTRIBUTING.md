# Contributing to ClashVergeHUD

Thank you for helping make ClashVergeHUD better!

## Requirements

- macOS 15.0+ (macOS 26+ enables hardware `NSGlassEffectView` Liquid Glass; macOS 15 falls back seamlessly to `NSVisualEffectView`)
- Xcode 16+ / Swift 6.0+ toolchain
- Clash Verge Rev installed locally (optional if developing UI with `--demo` mode)

## Development Workflow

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

## Before Opening a Pull Request

Run the full local quality gate before submitting:

```bash
swift test
bash scripts/check-privacy.sh
python3 scripts/validate.py
```

Please keep these principles in mind:

1. **Zero third-party dependencies**: Keep `Package.swift` free of external packages unless there is a compelling reason discussed in an issue first.
2. **Bilingual parity**: Any user-visible string should go through `L10n.t("English", "简体中文")` and fit cleanly in both `84×30` Micro-Pill and `296×158` Hover Peek Card without truncation.
3. **Never hardcode personal or provider-specific topology**: Avoid hardcoding proxy provider names, fixed region rules, static IPs, or local user paths. Use RFC 5737 test IPs (`203.0.113.x`) and `example.com` in unit tests.
4. **Safe script & rule transactions**: Any change touching `RuleOverrideManager` or `LoopbackRuleServer` must preserve backup/JSC validation/rollback tests.

## Commit Style

We follow Conventional Commits (`feat:`, `fix:`, `docs:`, `refactor:`, `test:`, `chore:`).
