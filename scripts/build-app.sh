#!/bin/bash
# Builds MacIsland.app into ./build.
#
#   ./scripts/build-app.sh                 release build for this Mac, signed ad hoc
#   UNIVERSAL=1 ./scripts/build-app.sh     Apple silicon + Intel (needs Xcode, not just the CLT)
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh
#                                          hardened runtime build, ready to notarize
#   Without SIGN_IDENTITY it signs with this Mac's own "MacIsland Local Signing" certificate
#   (created once by scripts/local-signing.sh), so permissions survive every rebuild.
#   LOCAL_SIGN=0 falls back to an ad hoc signature.
#   MACISLAND_COMMIT=<sha> records the source commit, which the in-app updater compares.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP="$ROOT/build/MacIsland.app"

if [ "${UNIVERSAL:-0}" = "1" ]; then
  swift build -c release --arch arm64 --arch x86_64
  PRODUCTS="$ROOT/.build/apple/Products/Release"
else
  swift build -c release
  PRODUCTS="$(swift build -c release --show-bin-path)"
fi
BIN="$PRODUCTS/MacIsland"
BRIDGE="$PRODUCTS/libMediaRemoteBridge.dylib"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MacIsland"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$BRIDGE" ]; then
  cp "$BRIDGE" "$APP/Contents/Resources/libMediaRemoteBridge.dylib"
else
  echo "warning: libMediaRemoteBridge.dylib not found; Now Playing will cover Music and Spotify only" >&2
fi
# The updater ships inside the app too: Check for Updates runs it.
cp "$ROOT/scripts/update.sh" "$APP/Contents/Resources/update.sh"
# The AirPods meshes for the connection island (scripts/airpods/generate.py).
[ -d "$ROOT/Resources/AirPods" ] && cp -R "$ROOT/Resources/AirPods" "$APP/Contents/Resources/"
chmod +x "$APP/Contents/Resources/update.sh"
if [ -n "${MACISLAND_COMMIT:-}" ]; then
  /usr/libexec/PlistBuddy -c "Add :MacIslandCommit string $MACISLAND_COMMIT" "$APP/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :MacIslandCommit $MACISLAND_COMMIT" "$APP/Contents/Info.plist"
fi
# The command-line tool ships inside the app; Settings › Live Activities installs it.
cp "$ROOT/scripts/macisland" "$APP/Contents/Resources/macisland"
chmod +x "$APP/Contents/Resources/macisland"

if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
fi

if [ -n "${SIGN_IDENTITY:-}" ]; then
  [ -f "$APP/Contents/Resources/libMediaRemoteBridge.dylib" ] && codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP/Contents/Resources/libMediaRemoteBridge.dylib"
  codesign --force --options runtime --timestamp \
    --entitlements "$ROOT/Resources/MacIsland.entitlements" \
    --sign "$SIGN_IDENTITY" "$APP"
elif [ "${LOCAL_SIGN:-1}" = "1" ] && KEYCHAIN="$("$ROOT/scripts/local-signing.sh")"; then
  LOCAL="MacIsland Local Signing"
  [ -f "$APP/Contents/Resources/libMediaRemoteBridge.dylib" ] && codesign --force --keychain "$KEYCHAIN" --sign "$LOCAL" "$APP/Contents/Resources/libMediaRemoteBridge.dylib"
  codesign --force --keychain "$KEYCHAIN" --sign "$LOCAL" "$APP"
  echo "Signed with $LOCAL"
else
  [ -f "$APP/Contents/Resources/libMediaRemoteBridge.dylib" ] && codesign --force --sign - "$APP/Contents/Resources/libMediaRemoteBridge.dylib"
  codesign --force --sign - "$APP"
fi

echo "Built $APP"
echo "Run it with: open \"$APP\""
