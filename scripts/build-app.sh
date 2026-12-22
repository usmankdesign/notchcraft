#!/bin/bash
# Builds Notchcraft.app into ./build.
#
#   ./scripts/build-app.sh                 release build for this Mac, signed ad hoc
#   UNIVERSAL=1 ./scripts/build-app.sh     Apple silicon + Intel (needs Xcode, not just the CLT)
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh
#                                          hardened runtime build, ready to notarize
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP="$ROOT/build/Notchcraft.app"

if [ "${UNIVERSAL:-0}" = "1" ]; then
  swift build -c release --arch arm64 --arch x86_64
  PRODUCTS="$ROOT/.build/apple/Products/Release"
else
  swift build -c release
  PRODUCTS="$(swift build -c release --show-bin-path)"
fi
BIN="$PRODUCTS/Notchcraft"
BRIDGE="$PRODUCTS/libMediaRemoteBridge.dylib"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Notchcraft"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$BRIDGE" ]; then
  cp "$BRIDGE" "$APP/Contents/Resources/libMediaRemoteBridge.dylib"
else
  echo "warning: libMediaRemoteBridge.dylib not found; Now Playing will cover Music and Spotify only" >&2
fi
# The command-line tool ships inside the app; Settings › Live Activities installs it.
cp "$ROOT/scripts/notchcraft" "$APP/Contents/Resources/notchcraft"
chmod +x "$APP/Contents/Resources/notchcraft"

if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
fi

if [ -n "${SIGN_IDENTITY:-}" ]; then
  [ -f "$APP/Contents/Resources/libMediaRemoteBridge.dylib" ] && codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP/Contents/Resources/libMediaRemoteBridge.dylib"
  codesign --force --options runtime --timestamp \
    --entitlements "$ROOT/Resources/Notchcraft.entitlements" \
    --sign "$SIGN_IDENTITY" "$APP"
else
  [ -f "$APP/Contents/Resources/libMediaRemoteBridge.dylib" ] && codesign --force --sign - "$APP/Contents/Resources/libMediaRemoteBridge.dylib"
  codesign --force --sign - "$APP"
fi

echo "Built $APP"
echo "Run it with: open \"$APP\""
