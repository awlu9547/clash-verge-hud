#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ClashVergeHUD"
BUNDLE_ID="io.github.awlu9547.clashvergehud"
VERSION="${VERSION:-1.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONFIG="release"
UNIVERSAL=false
RUN_AFTER=false
INSTALL_APPLICATIONS=false

for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG="debug" ;;
    --universal) UNIVERSAL=true ;;
    --run) RUN_AFTER=true ;;
    --install) INSTALL_APPLICATIONS=true ;;
    *)
      echo "Unknown option: $arg" >&2
      echo "Usage: $0 [--debug] [--universal] [--run] [--install]" >&2
      exit 1
      ;;
  esac
done

cd "$ROOT_DIR"

if [[ "$UNIVERSAL" == "true" ]]; then
  echo "==> Building $APP_NAME ($CONFIG, universal arm64 + x86_64)..."
  swift build -c "$CONFIG" --arch arm64 --arch x86_64
  BIN_PATH="$ROOT_DIR/.build/apple/Products/$(tr '[:lower:]' '[:upper:]' <<< "${CONFIG:0:1}")${CONFIG:1}/$APP_NAME"
  if [[ ! -x "$BIN_PATH" ]]; then
    BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --arch x86_64 --show-bin-path)"
    BIN_PATH="$BIN_DIR/$APP_NAME"
  fi
else
  echo "==> Building $APP_NAME ($CONFIG)..."
  swift build -c "$CONFIG"
  BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
  BIN_PATH="$BIN_DIR/$APP_NAME"
fi

if [[ ! -x "$BIN_PATH" ]]; then
  echo "ERROR: Built binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$DIST_DIR"
touch "$DIST_DIR/.metadata_never_index"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

MASTER_PNG_ASSET="$ROOT_DIR/Resources/AppIcon-1024.png"
SVG_ICON="$ROOT_DIR/Resources/AppIcon.svg"
if [[ -f "$MASTER_PNG_ASSET" || -f "$SVG_ICON" ]]; then
  echo "==> Generating AppIcon.icns..."
  ICON_TMP="$(mktemp -d)"
  ICONSET_DIR="$ICON_TMP/AppIcon.iconset"
  mkdir -p "$ICONSET_DIR"
  MASTER_PNG="$MASTER_PNG_ASSET"
  if [[ ! -f "$MASTER_PNG" ]]; then
    qlmanage -t -s 1024 -o "$ICON_TMP" "$SVG_ICON" >/dev/null 2>&1 || true
    MASTER_PNG="$ICON_TMP/AppIcon.svg.png"
  fi
  if [[ ! -f "$MASTER_PNG" ]]; then
    rm -rf "$ICON_TMP"
    echo "ERROR: Could not locate or render 1024x1024 AppIcon PNG." >&2
    exit 1
  fi
  for sz in 16 32 128 256 512; do
    sips -z "$sz" "$sz" "$MASTER_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z "$sz2" "$sz2" "$MASTER_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
  rm -rf "$ICON_TMP"
fi
if [[ ! -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
  echo "ERROR: AppIcon.icns was not generated in $APP_BUNDLE/Contents/Resources/" >&2
  exit 1
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>ClashVergeHUD</string>
  <key>CFBundleExecutable</key>
  <string>ClashVergeHUD</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>ClashVergeHUD</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key>
  <string>15.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>MDItemKeywords</key>
  <array>
    <string>Clash</string>
    <string>ClashVerge</string>
    <string>Mihomo</string>
    <string>Proxy</string>
    <string>Traffic</string>
    <string>HUD</string>
    <string>分流</string>
    <string>代理</string>
  </array>
</dict>
</plist>
EOF

apply_spotlight_metadata() {
  local target_bundle="$1"
  python3 - "$target_bundle" <<'PY'
import plistlib, subprocess, sys
target = sys.argv[1]
kw_plist = plistlib.dumps(["Clash", "ClashVerge", "Mihomo", "Proxy", "Traffic", "HUD", "分流", "代理"], fmt=plistlib.FMT_BINARY)
comment_plist = plistlib.dumps("ClashVergeHUD — Native macOS Liquid Glass HUD for Clash Verge Rev", fmt=plistlib.FMT_BINARY)
subprocess.run(["xattr", "-wx", "com.apple.metadata:kMDItemKeywords", kw_plist.hex(), target], check=False)
subprocess.run(["xattr", "-wx", "com.apple.metadata:kMDItemFinderComment", comment_plist.hex(), target], check=False)
PY
}

apply_spotlight_metadata "$APP_BUNDLE"
echo "==> Ad-hoc signing $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"

SIZE_STR="$(du -sh "$APP_BUNDLE" | awk '{print $1}')"
echo "==> Done: $APP_BUNDLE ($SIZE_STR)"

if [[ "$INSTALL_APPLICATIONS" == "true" ]]; then
  echo "==> Installing to /Applications/$APP_NAME.app..."
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP_BUNDLE" "/Applications/$APP_NAME.app"
  rm -rf "$APP_BUNDLE"
  apply_spotlight_metadata "/Applications/$APP_NAME.app"
  mdimport "/Applications/$APP_NAME.app" >/dev/null 2>&1 || true
  echo "==> Installed: /Applications/$APP_NAME.app ($(du -sh "/Applications/$APP_NAME.app" | awk '{print $1}'))"
fi

if [[ "$RUN_AFTER" == "true" ]]; then
  TARGET_APP="$APP_BUNDLE"
  if [[ "$INSTALL_APPLICATIONS" == "true" ]]; then
    TARGET_APP="/Applications/$APP_NAME.app"
  fi
  echo "==> Launching $TARGET_APP..."
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true
  sleep 0.3
  open "$TARGET_APP"
fi
