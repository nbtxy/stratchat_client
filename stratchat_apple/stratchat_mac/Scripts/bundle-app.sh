#!/usr/bin/env bash
set -euo pipefail

CONFIG="${1:-release}"
MAKE_DMG="${2:-0}"

MAC_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ROOT_DIR="$(cd "$MAC_DIR/../.." && pwd)"
BUILD_DIR="$MAC_DIR/build"
APP_BUNDLE="$BUILD_DIR/StratChat.app"
DMG_PATH="$BUILD_DIR/StratChat.dmg"

echo "==> Building StratChatMacApp ($CONFIG)..."
swift build --package-path "$MAC_DIR" -c "$CONFIG"
BIN_DIR="$(swift build --package-path "$MAC_DIR" -c "$CONFIG" --show-bin-path)"
BIN_PATH="$BIN_DIR/StratChatMacApp"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/StratChatMacApp"
cp "$MAC_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [[ -f "$MAC_DIR/Resources/AppIcon.icns" ]]; then
  cp "$MAC_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
if [[ -f "$MAC_DIR/Resources/Assets.xcassets/TrayIcon.imageset/TrayIcon.png" ]]; then
  cp "$MAC_DIR/Resources/Assets.xcassets/TrayIcon.imageset/TrayIcon.png" "$APP_BUNDLE/Contents/Resources/TrayIcon.png"
  cp "$MAC_DIR/Resources/Assets.xcassets/TrayIcon.imageset/TrayIcon@2x.png" "$APP_BUNDLE/Contents/Resources/TrayIcon@2x.png"
fi

# Embed headless stratchat-cli alongside the macOS app if built
CLI_BIN="$ROOT_DIR/stratchat_core/build/macos-debug/stratchat-cli"
if [[ -f "$CLI_BIN" ]]; then
  cp "$CLI_BIN" "$APP_BUNDLE/Contents/MacOS/stratchat-cli"
fi

# Ad-hoc sign so Gatekeeper / local Keychain work smoothly during dev
codesign --force --deep --sign - "$APP_BUNDLE"
echo "==> Packaged $APP_BUNDLE"

if [[ "$MAKE_DMG" == "1" ]]; then
  rm -f "$DMG_PATH"
  STAGING="$BUILD_DIR/dmg-staging"
  rm -rf "$STAGING"
  mkdir -p "$STAGING"
  cp -R "$APP_BUNDLE" "$STAGING/"
  ln -s /Applications "$STAGING/Applications"
  hdiutil create -volname "StratChat" -srcfolder "$STAGING" -ov -format UDZO "$DMG_PATH"
  rm -rf "$STAGING"
  echo "==> Created $DMG_PATH"
fi
