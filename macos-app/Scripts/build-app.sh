#!/bin/sh
set -e

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
MACOS_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
ROOT_DIR=$(cd "$MACOS_DIR/.." && pwd)
OUT_DIR="$ROOT_DIR/dist/macos"
APP_BUNDLE="$OUT_DIR/Foliocask.app"
VERSION="0.1.13"
# macOS gives each user a private TMPDIR, unlike the shared /tmp.
CACHE_DIR="${TMPDIR:-/tmp}/foliocask-build"
SCRATCH_DIR="$CACHE_DIR/swift"

mkdir -p "$OUT_DIR"

echo "Building FoliocaskApp (Release)..."
cd "$MACOS_DIR"
CLANG_MODULE_CACHE_PATH="$CACHE_DIR/clang-cache" \
SWIFT_MODULECACHE_PATH="$CACHE_DIR/swift-cache" \
swift build -c release --disable-sandbox --scratch-path "$SCRATCH_DIR"

BIN_PATH="$SCRATCH_DIR/release/FoliocaskApp"
if [ ! -f "$BIN_PATH" ]; then
  echo "ERROR: Release binary not found at $BIN_PATH"
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/FoliocaskApp"
chmod +x "$APP_BUNDLE/Contents/MacOS/FoliocaskApp"

if [ -f "$SCRIPT_DIR/make-icns.mjs" ]; then
  node "$SCRIPT_DIR/make-icns.mjs" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>FoliocaskApp</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.crispvanelabs.foliocask.offline</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Foliocask</string>
  <key>CFBundleDisplayName</key>
  <string>Foliocask</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$VERSION</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>Foliocask reads visible notebook titles and links from your open Google Notebook browser tab only when you click Push all visible notebooks into Foliocask.</string>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
  </dict>
</dict>
</plist>
EOF

plutil -lint "$APP_BUNDLE/Contents/Info.plist"

# The bundle has no nested code, so --deep (deprecated for signing) is not needed.
codesign --force --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
lipo -info "$APP_BUNDLE/Contents/MacOS/FoliocaskApp"

echo "Built standalone offline macOS app bundle: $APP_BUNDLE"
