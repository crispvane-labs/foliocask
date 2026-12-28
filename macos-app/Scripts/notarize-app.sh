#!/bin/sh
# Signs dist/macos/Foliocask.app with Developer ID Application + Hardened Runtime,
# submits to Apple Notary Service, staples the ticket, verifies Gatekeeper, and
# builds a stapled DMG.
# Usage: NOTARY_PROFILE=foliocask-notary sh macos-app/Scripts/notarize-app.sh
set -e

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
MACOS_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
ROOT_DIR=$(cd "$MACOS_DIR/.." && pwd)
APP_BUNDLE="$ROOT_DIR/dist/macos/Foliocask.app"
ENTITLEMENTS="$MACOS_DIR/Entitlements/Foliocask.entitlements"
NOTARY_PROFILE="${NOTARY_PROFILE:-foliocask-notary}"

if [ ! -d "$APP_BUNDLE" ]; then
  sh "$SCRIPT_DIR/build-app.sh"
fi

if [ -z "$DEVELOPER_ID_APP" ]; then
  DEVELOPER_ID_APP=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application:/ { print $2; exit }')
fi

if [ -z "$DEVELOPER_ID_APP" ]; then
  echo "ERROR: No valid 'Developer ID Application' certificate found in Keychain." >&2
  exit 1
fi

echo "Signing $APP_BUNDLE with Hardened Runtime + Secure Timestamp..."
codesign --force --options runtime --timestamp \
  --entitlements "$ENTITLEMENTS" \
  --sign "$DEVELOPER_ID_APP" \
  "$APP_BUNDLE"

codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

ZIP_PATH="${TMPDIR:-/tmp}/Foliocask-notarize-$$.zip"
trap 'rm -f "$ZIP_PATH"' EXIT
ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "Submitting $ZIP_PATH to Apple Notary Service (profile: $NOTARY_PROFILE)..."
xcrun notarytool submit "$ZIP_PATH" \
  --keychain-profile "$NOTARY_PROFILE" \
  --wait

echo "Stapling notarisation ticket to $APP_BUNDLE..."
xcrun stapler staple "$APP_BUNDLE"
xcrun stapler validate "$APP_BUNDLE"

echo "Verifying Gatekeeper assessment..."
spctl --assess --type execute -vv "$APP_BUNDLE"

echo "Packaging and notarising DMG..."
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP_BUNDLE/Contents/Info.plist")
OUT_DMG="$ROOT_DIR/dist/macos/Foliocask-$VERSION-macOS-$(uname -m).dmg"
sh "$SCRIPT_DIR/build-dmg.sh" "$OUT_DMG"

codesign --force --timestamp --sign "$DEVELOPER_ID_APP" "$OUT_DMG"
xcrun notarytool submit "$OUT_DMG" \
  --keychain-profile "$NOTARY_PROFILE" \
  --wait
xcrun stapler staple "$OUT_DMG"
xcrun stapler validate "$OUT_DMG"
spctl --assess --type open --context context:primary-signature -vv "$OUT_DMG"

echo "Notarisation complete:"
echo "  App: $APP_BUNDLE"
echo "  DMG: $OUT_DMG"
