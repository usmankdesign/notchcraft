#!/bin/bash
# Updates MacIsland in place: downloads the newest source, builds it on this Mac, swaps the app in
# /Applications and opens it again. Settings and, with the local signing certificate, permissions stay.
#
#   update.sh [pid-of-running-app]     run by Check for Updates inside the app
set -uo pipefail

APP_PID="${1:-}"
LOG="$HOME/Library/Logs/MacIsland-update.log"
mkdir -p "$(dirname "$LOG")"
exec >"$LOG" 2>&1
echo "== MacIsland update $(date)"

notch() { /usr/bin/open -g "macisland://$1" 2>/dev/null || true; }
fail() {
  echo "update failed: $1"
  notch "activity?id=update&end=1"
  notch "notify?title=Update%20failed&detail=$(printf %s "$1" | /usr/bin/perl -pe 's/([^A-Za-z0-9])/sprintf("%%%02X", ord($1))/ge')&symbol=exclamationmark.triangle.fill"
  exit 1
}

command -v swift >/dev/null || fail "Install Xcode Command Line Tools: xcode-select --install"

notch "activity?id=update&title=Updating%20MacIsland&subtitle=Downloading&symbol=arrow.down.circle.fill&tint=blue&elapsed=1"
WORK="$HOME/Library/Caches/MacIslandBuild"
rm -rf "$WORK" && mkdir -p "$WORK" && cd "$WORK" || fail "Couldn't make a build folder"
COMMIT=$(/usr/bin/curl -fsSL "https://api.github.com/repos/usmankdesign/macisland/commits/main" | /usr/bin/sed -n 's/^  "sha": "\([0-9a-f]*\)".*/\1/p' | head -1)
/usr/bin/curl -fsSL --retry 3 -o src.tar.gz "https://codeload.github.com/usmankdesign/macisland/tar.gz/refs/heads/main?$(date +%s)" || fail "Couldn't download the update"
tar -xzf src.tar.gz && cd macisland-main || fail "The download was damaged"

notch "activity?id=update&title=Updating%20MacIsland&subtitle=Building%20on%20this%20Mac&symbol=hammer.fill&tint=blue&elapsed=1"
MACISLAND_COMMIT="$COMMIT" ./scripts/build-app.sh > "$WORK/build.log" 2>&1 || fail "The build didn't finish ($(grep -m1 'error:' "$WORK/build.log" | cut -c1-80))"

# Swap the app only now, so a failed build never leaves you without one.
[ -n "$APP_PID" ] && kill "$APP_PID" 2>/dev/null
/usr/bin/pkill -x MacIsland 2>/dev/null
sleep 1
TARGET="/Applications/MacIsland.app"
rm -rf "$TARGET.old" && [ -d "$TARGET" ] && mv "$TARGET" "$TARGET.old"
if /usr/bin/ditto "$WORK/macisland-main/build/MacIsland.app" "$TARGET"; then
  rm -rf "$TARGET.old"
else
  [ -d "$TARGET.old" ] && mv "$TARGET.old" "$TARGET"
  /usr/bin/open "$TARGET"
  fail "Couldn't replace the app in Applications"
fi
/usr/bin/xattr -cr "$TARGET"
# The app used to be called Notchcraft; take the old copy out so only one runs.
/usr/bin/pkill -x Notchcraft 2>/dev/null
rm -rf "/Applications/Notchcraft.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET"
/usr/bin/open "$TARGET"
sleep 3
notch "notify?title=MacIsland%20updated&detail=${COMMIT:0:7}&symbol=checkmark.seal.fill"
echo "== updated to $COMMIT"
