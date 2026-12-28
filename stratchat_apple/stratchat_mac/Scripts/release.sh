#!/usr/bin/env bash
#
# Full macOS direct-distribution chain modeled after stolnk_mac/Scripts/release.sh:
# universal binary (arm64 + x86_64), Developer ID Application signature,
# notarisation, staple, signed DMG, verify.
#
#   ./Scripts/release.sh                  full build + sign + notarize + dmg
#   SKIP_NOTARIZE=1 ./Scripts/release.sh  package and sign without Apple notarisation
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/StratChat.app"
VERSION="${VERSION:-$(tr -d '[:space:]' < "$ROOT/VERSION")}"
DMG="$ROOT/build/StratChat-$VERSION-universal.dmg"
ZIP="$ROOT/build/StratChat.app.zip"
NOTARY_PROFILE="${NOTARY_PROFILE:-stolnk-notary}"

if [ -z "${SKIP_NOTARIZE:-}" ]; then
	if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
		echo "error: no stored notarytool credentials under profile '$NOTARY_PROFILE'." >&2
		echo "  (Run with SKIP_NOTARIZE=1 to package without notarising.)" >&2
		exit 1
	fi
fi

IDENTITY="${CODESIGN_IDENTITY:-$(
	security find-identity -v -p codesigning 2>/dev/null |
		awk -F'"' '/"Developer ID Application: /{print $2; exit}'
)}"
DEVELOPER_ID=1
if [ -z "$IDENTITY" ]; then
	if [ -n "${SKIP_NOTARIZE:-}" ]; then
		DEVELOPER_ID=""
		echo "warning: no 'Developer ID Application' certificate — using fallback identity." >&2
	else
		echo "error: no 'Developer ID Application' certificate in the keychain." >&2
		exit 1
	fi
fi

echo "==> StratChat $VERSION (com.nbtxy.stratchat.mac)"

echo "==> building universal (arm64 + x86_64)"
swift build --package-path "$ROOT" -c release --arch arm64 --arch x86_64

echo "==> assembling and signing $APP"
SKIP_BUILD=1 RELEASE="${DEVELOPER_ID:+1}" UNIVERSAL=1 CONFIGURATION=release VERSION="$VERSION" \
	CODESIGN_IDENTITY="${IDENTITY:-}" bash "$ROOT/Scripts/bundle-app.sh"

notarize() {
	local target="$1"
	local out
	if ! out="$(xcrun notarytool submit "$target" \
		--keychain-profile "$NOTARY_PROFILE" --wait 2>&1)"; then
		echo "$out" >&2
		echo "error: notarytool submit failed for $target" >&2
		exit 1
	fi
	echo "$out"
	if ! grep -q "status: Accepted" <<<"$out"; then
		local id
		id="$(grep -m1 -E '^ *id: ' <<<"$out" | awk '{print $2}')"
		echo "error: notarisation was not accepted for $target" >&2
		echo "  xcrun notarytool log $id --keychain-profile $NOTARY_PROFILE" >&2
		exit 1
	fi
}

if [ -z "${SKIP_NOTARIZE:-}" ]; then
	echo "==> notarising the app (1 of 2)"
	rm -f "$ZIP"
	ditto -c -k --keepParent "$APP" "$ZIP"
	notarize "$ZIP"
	xcrun stapler staple "$APP"
	rm -f "$ZIP"
fi

echo "==> building $DMG"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/StratChat.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "StratChat" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"

echo "==> signing the dmg"
if [ -n "$DEVELOPER_ID" ]; then
	codesign --force --sign "$IDENTITY" --timestamp "$DMG"
	codesign --verify --verbose=2 "$DMG"
else
	echo "note: unsigned dmg — no Developer ID certificate." >&2
fi

if [ -z "${SKIP_NOTARIZE:-}" ]; then
	echo "==> notarising the dmg (2 of 2)"
	notarize "$DMG"
	xcrun stapler staple "$DMG"
fi

echo "==> verifying"
lipo -archs "$APP/Contents/MacOS/StratChatMacApp"
codesign --verify --deep --strict --verbose=2 "$APP"
if [ -z "${SKIP_NOTARIZE:-}" ]; then
	xcrun stapler validate "$APP"
	xcrun stapler validate "$DMG"
	spctl -a -t exec -vv "$APP"
	spctl -a -t open --context context:primary-signature -vv "$DMG"
else
	echo "note: SKIP_NOTARIZE=1 — this dmg is signed but not notarised." >&2
fi

WORKSPACE_RELEASE_DIR="$(cd "$ROOT/../../.." && pwd)/release"
mkdir -p "$WORKSPACE_RELEASE_DIR"
cp -f "$DMG" "$WORKSPACE_RELEASE_DIR/"

echo
echo "$DMG"
echo "Copied to $WORKSPACE_RELEASE_DIR/$(basename "$DMG")"
shasum -a 256 "$DMG"
