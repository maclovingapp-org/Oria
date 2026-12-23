#!/bin/zsh
# Builds Oria from the command line. Usage: Scripts/build.sh [Debug|Release]
# MLX ships a package plugin and macros; xcodebuild needs explicit trust flags
# (in Xcode you'll be asked once to "Trust & Enable").
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-Debug}
command -v xcodegen >/dev/null && xcodegen generate --quiet
# Show only errors, warnings and the result, but keep xcodebuild's exit status: a failed
# build must fail this script (install.sh relies on it).
set +e
xcodebuild -project Oria.xcodeproj -scheme Oria -configuration "$CONFIG" \
  -derivedDataPath build/DerivedData -destination 'platform=macOS,arch=arm64' \
  -skipPackagePluginValidation -skipMacroValidation build | grep -E "error:|warning:|\*\* BUILD"
STATUS=${pipestatus[1]}
set -e
[[ $STATUS -eq 0 ]] || { echo "error: build failed (xcodebuild exit $STATUS)" >&2; exit $STATUS; }
echo "App: build/DerivedData/Build/Products/$CONFIG/Oria.app"
