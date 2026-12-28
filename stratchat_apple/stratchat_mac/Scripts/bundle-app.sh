#!/usr/bin/env bash
#
# Assembles build/StratChat.app from the SwiftPM executable and signs it.
# Modeled after stolnk_mac/Scripts/bundle.sh:
#   CONFIGURATION=debug|release
#   UNIVERSAL=1            expect an arm64 + x86_64 binary
#   RELEASE=1              Developer ID Application identity + --timestamp
#   CODESIGN_IDENTITY=...  override signing identity
set -euo pipefail

CONFIGURATION="${CONFIGURATION:-${1:-release}}"
MAKE_DMG="${2:-0}"

MAC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_DIR="$(cd "$MAC_DIR/../.." && pwd)"
BUILD_DIR="$MAC_DIR/build"
APP="$BUILD_DIR/StratChat.app"
BUNDLE_ID="com.nbtxy.stratchat.mac"
VERSION="${VERSION:-$(tr -d '[:space:]' < "$MAC_DIR/VERSION")}"
BUILD_NUMBER="${BUILD_NUMBER:-$VERSION}"

APPLE_DEV_IDENTITY="$(
	security find-identity -v -p codesigning 2>/dev/null |
		awk -F'"' '/"Apple Development: /{print $2; exit}'
)"

if [ -n "${CODESIGN_IDENTITY:-}" ]; then
	IDENTITY="$CODESIGN_IDENTITY"
elif [ "${RELEASE:-}" = "1" ]; then
	IDENTITY="$(
		security find-identity -v -p codesigning 2>/dev/null |
			awk -F'"' '/"Developer ID Application: /{print $2; exit}'
	)"
	if [ -z "$IDENTITY" ]; then
		echo "error: no 'Developer ID Application' certificate in the keychain." >&2
		exit 1
	fi
	echo "signing with $IDENTITY"
elif [ -n "$APPLE_DEV_IDENTITY" ]; then
	IDENTITY="$APPLE_DEV_IDENTITY"
	echo "signing with $IDENTITY"
else
	IDENTITY="-"
	echo "note: signing ad-hoc — no code signing certificate found." >&2
fi

ARCHS=()
if [ "${UNIVERSAL:-}" = "1" ]; then
	ARCHS=(--arch arm64 --arch x86_64)
fi

if [ -z "${SKIP_BUILD:-}" ]; then
	echo "==> Building StratChatMacApp ($CONFIGURATION${UNIVERSAL:+ universal})..."
	swift build --package-path "$MAC_DIR" -c "$CONFIGURATION" ${ARCHS[@]+"${ARCHS[@]}"}
fi

BIN_DIR="$(swift build --package-path "$MAC_DIR" -c "$CONFIGURATION" ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)"
BINARY="$BIN_DIR/StratChatMacApp"

if [ ! -x "$BINARY" ]; then
	echo "error: $BINARY not found" >&2
	exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BINARY" "$APP/Contents/MacOS/StratChatMacApp"

if [ -f "$MAC_DIR/Resources/AppIcon.icns" ]; then
	cp "$MAC_DIR/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
if [ -f "$MAC_DIR/Resources/Assets.xcassets/TrayIcon.imageset/TrayIcon.png" ]; then
	cp "$MAC_DIR/Resources/Assets.xcassets/TrayIcon.imageset/TrayIcon.png" "$APP/Contents/Resources/TrayIcon.png"
	cp "$MAC_DIR/Resources/Assets.xcassets/TrayIcon.imageset/TrayIcon@2x.png" "$APP/Contents/Resources/TrayIcon@2x.png"
fi

# Copy SwiftPM resource bundles (e.g. StratChatAppleShared localization resources)
for bundle in "$BIN_DIR"/*.bundle; do
	[ -d "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done

# Embed headless stratchat-cli alongside the macOS app if built
CLI_BIN="$ROOT_DIR/stratchat_core/build/macos-debug/stratchat-cli"
if [ -x "$CLI_BIN" ]; then
	cp "$CLI_BIN" "$APP/Contents/MacOS/stratchat-cli"
	chmod +x "$APP/Contents/MacOS/stratchat-cli"
fi

if [ "${UNIVERSAL:-}" = "1" ]; then
	SLICES="$(lipo -archs "$APP/Contents/MacOS/StratChatMacApp")"
	for want in arm64 x86_64; do
		case " $SLICES " in
			*" $want "*) ;;
			*) echo "error: StratChatMacApp has no $want slice — built $SLICES" >&2; exit 1 ;;
		esac
	done
	echo "architectures: StratChatMacApp $SLICES"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>zh-Hans</string>
	<key>CFBundleDisplayName</key>
	<string>StratChat</string>
	<key>CFBundleExecutable</key>
	<string>StratChatMacApp</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIconName</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>$BUNDLE_ID</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>StratChat</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleURLTypes</key>
	<array>
		<dict>
			<key>CFBundleTypeRole</key>
			<string>Editor</string>
			<key>CFBundleURLName</key>
			<string>app.stratchat.deeplink</string>
			<key>CFBundleURLSchemes</key>
			<array>
				<string>stratchat</string>
			</array>
		</dict>
	</array>
	<key>CFBundleVersion</key>
	<string>$BUILD_NUMBER</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSAppTransportSecurity</key>
	<dict>
		<key>NSAllowsLocalNetworking</key>
		<true/>
	</dict>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSMicrophoneUsageDescription</key>
	<string>在聊天中录制并发送语音消息</string>
	<key>STRATCHAT_API_URL</key>
	<string>https://stratchat.app</string>
</dict>
</plist>
PLIST

ENTITLEMENTS="$BUILD_DIR/StratChat.entitlements"
cat > "$ENTITLEMENTS" <<'ENTITLEMENTS_PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.app-sandbox</key>
	<false/>
	<key>com.apple.security.device.audio-input</key>
	<true/>
</dict>
</plist>
ENTITLEMENTS_PLIST

if [ "$IDENTITY" = "-" ]; then
	if [ -x "$APP/Contents/MacOS/stratchat-cli" ]; then
		codesign --force --sign - "$APP/Contents/MacOS/stratchat-cli"
	fi
	codesign --force --sign - \
		--identifier "$BUNDLE_ID" \
		--entitlements "$ENTITLEMENTS" \
		"$APP"
elif [ "${RELEASE:-}" = "1" ]; then
	if [ -x "$APP/Contents/MacOS/stratchat-cli" ]; then
		codesign --force --sign "$IDENTITY" \
			--identifier "${BUNDLE_ID}.cli" \
			--options runtime \
			--timestamp \
			"$APP/Contents/MacOS/stratchat-cli"
	fi
	codesign --force --sign "$IDENTITY" \
		--identifier "$BUNDLE_ID" \
		--entitlements "$ENTITLEMENTS" \
		--options runtime \
		--timestamp \
		"$APP"
else
	if [ -x "$APP/Contents/MacOS/stratchat-cli" ]; then
		codesign --force --sign "$IDENTITY" \
			--identifier "${BUNDLE_ID}.cli" \
			--options runtime \
			--timestamp=none \
			"$APP/Contents/MacOS/stratchat-cli"
	fi
	codesign --force --sign "$IDENTITY" \
		--identifier "$BUNDLE_ID" \
		--entitlements "$ENTITLEMENTS" \
		--options runtime \
		--timestamp=none \
		"$APP"
fi

codesign --verify --deep --strict --verbose=2 "$APP"
echo "==> Packaged $APP"
codesign -dv "$APP" 2>&1 | sed -n '1,4p'

if [ "$MAKE_DMG" = "1" ]; then
	DMG_PATH="$BUILD_DIR/StratChat-$VERSION.dmg"
	STAGE="$(mktemp -d)"
	trap 'rm -rf "$STAGE"' EXIT
	ditto "$APP" "$STAGE/StratChat.app"
	ln -s /Applications "$STAGE/Applications"
	rm -f "$DMG_PATH"
	hdiutil create -volname "StratChat" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG_PATH"
	if [ "$IDENTITY" != "-" ]; then
		codesign --force --sign "$IDENTITY" --timestamp "$DMG_PATH"
		codesign --verify --verbose=2 "$DMG_PATH"
	fi
	echo "==> Created $DMG_PATH"
fi
