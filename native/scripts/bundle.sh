#!/bin/bash
# Builds ScholarLens.app into native/build. Usage: scripts/bundle.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-release}"
swift build -c "$config" --product ScholarLens
bin="$(swift build -c "$config" --show-bin-path)"
app="build/ScholarLens.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/ScholarLens" "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
[ -f Support/AppIcon.icns ] && cp Support/AppIcon.icns "$app/Contents/Resources/"
find "$bin" -maxdepth 1 -name '*.bundle' -exec cp -R {} "$app/Contents/Resources/" \;
codesign --force --sign - "$app"
echo "$PWD/$app"
