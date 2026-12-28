#!/bin/sh
# Packages dist/macos/Foliocask.app into a compressed DMG. Run build-app.sh first.
# Usage: build-dmg.sh [output.dmg]
set -e

ROOT_DIR=$(cd "$(dirname "$0")/../.." && pwd)
APP_BUNDLE="$ROOT_DIR/dist/macos/Foliocask.app"
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP_BUNDLE/Contents/Info.plist")
OUT_DMG=${1:-"$ROOT_DIR/dist/macos/Foliocask-$VERSION-macOS-$(uname -m).dmg"}

codesign --verify --deep --strict "$APP_BUNDLE"

STAGE=$(mktemp -d)
chmod 755 "$STAGE" # becomes the permissions of the volume root
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP_BUNDLE" "$STAGE/Foliocask.app"
ln -s /Applications "$STAGE/Applications"

hdiutil create -volname "Foliocask" -srcfolder "$STAGE" -format UDZO -fs HFS+ -ov "$OUT_DMG"
hdiutil verify "$OUT_DMG"
echo "Built $OUT_DMG"
