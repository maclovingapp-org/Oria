#!/bin/zsh
# Builds Oria (Release), installs it to /Applications and relaunches it from there.
# This is the standard way to update the app on this Mac; every run gets a new build number.
#
# Usage: Scripts/install.sh [--no-launch]
#
# The app is signed with the Apple Development identity from Config/Local.xcconfig, so macOS
# keeps its Microphone and Accessibility permissions across updates. It is always launched
# through Launch Services (`open`), so permissions are checked against Oria itself.
set -euo pipefail
cd "$(dirname "$0")/.."

DEST=/Applications/Oria.app
STAGING=/Applications/.Oria-installing.app
BUILT=build/DerivedData/Build/Products/Release/Oria.app
LAUNCH=true
[[ "${1:-}" == "--no-launch" ]] && LAUNCH=false

Scripts/build.sh Release
[[ -d "$BUILT" ]] || { echo "error: build produced no app at $BUILT"; exit 1; }
# Never install a leftover app from an earlier build.
EXPECTED=$(tr -d '[:space:]' < Config/BuildNumber)
ACTUAL=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$BUILT/Contents/Info.plist")
[[ "$ACTUAL" == "$EXPECTED" ]] || { echo "error: built app is build $ACTUAL, expected $EXPECTED"; exit 1; }
codesign --verify --deep --strict "$BUILT" || { echo "error: the built app's signature is invalid"; exit 1; }
SIGNATURE=$(codesign -dvv "$BUILT" 2>&1 || true)
if [[ "$SIGNATURE" != *"Authority=Apple Development"* ]]; then
  echo "warning: not signed with an Apple Development identity (see Config/Local.xcconfig);"
  echo "         macOS may ask for Accessibility again after this update."
fi

# Copy first, so a failed copy never leaves /Applications without Oria.
[[ -e "$STAGING" ]] && rm -rf "$STAGING"
ditto "$BUILT" "$STAGING"

# Quit the running copy (any location) and wait for it to exit.
if pgrep -x Oria >/dev/null; then
  pkill -TERM -x Oria || true
  for _ in {1..50}; do pgrep -x Oria >/dev/null || break; sleep 0.1; done
  pgrep -x Oria >/dev/null && { pkill -KILL -x Oria || true; sleep 0.3; }
fi

# Swap in the new version.
[[ -e "$DEST" ]] && rm -rf "$DEST"
mv "$STAGING" "$DEST"
codesign --verify --deep --strict "$DEST"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$DEST/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$DEST/Contents/Info.plist")
echo "Installed Oria $VERSION ($BUILD) at $DEST"

if $LAUNCH; then
  open "$DEST"
  echo "Launched from $DEST"
fi
