#!/bin/bash
# Builds ScholarLens.app into native/build. Usage: scripts/bundle.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-release}"
# The default build system makes packages look for their resources beside Contents, where a signed app may
# not keep anything, and falls back to this machine's build folder. SwiftMath then crashes on other machines.
# The swiftbuild system looks in Contents/Resources.
build=(swift build -c "$config" --build-system swiftbuild --scratch-path .build/bundle)
"${build[@]}" --product ScholarLens
bin="$("${build[@]}" --show-bin-path)"
app="build/ScholarLens.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/ScholarLens" "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
# The accent colour, which selected rows and buttons take.
xcrun actool Support/Assets.xcassets --compile "$app/Contents/Resources" --platform macosx --minimum-deployment-target 15.0 \
    --accent-color AccentColor --output-partial-info-plist .build/assets.plist > .build/actool.log || { cat .build/actool.log >&2; exit 1; }
[ -f Support/AppIcon.icns ] && cp Support/AppIcon.icns "$app/Contents/Resources/"
find "$bin" -maxdepth 1 -name '*.bundle' -exec cp -R {} "$app/Contents/Resources/" \;
[ -d "$app/Contents/Resources/SwiftMath_SwiftMath.bundle" ] || { echo "The maths fonts are missing from $bin" >&2; exit 1; }
[ -d "$app/Contents/Resources/AstryxNative_Astryx.bundle" ] || { echo "The theme package's resources are missing from $bin" >&2; exit 1; }
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
