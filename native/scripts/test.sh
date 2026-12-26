#!/bin/bash
# Runs the tests without a sound. Usage: scripts/test.sh [regex of the tests to run]
#
# The window tests send real key presses, and macOS beeps at each one that nothing handles. Here the tests run in a sandbox that
# cannot reach the sound server. Everything else is as in `swift test`: the same events, windows and code. Without a regex
# the suites run in five processes at once, each with a library folder of its own.
set -uo pipefail
cd "$(dirname "$0")/.."
swift build --build-tests || exit 1

bundle="$(swift build --show-bin-path)/ScholarLensPackageTests.xctest"
helper="$(dirname "$(xcrun --find swift)")/../libexec/swift/pm/swiftpm-testing-helper"
developer="$(xcode-select -p)/Platforms/MacOSX.platform/Developer"
silent='(version 1)(allow default)(deny mach-lookup (global-name-regex #"^com\.apple\.audio\."))'
work="$(mktemp -d "${TMPDIR:-/tmp}/scholarlens-tests.XXXXXX")"
trap 'kill $(jobs -p) 2>/dev/null' EXIT

run() {
    local name="$1"; shift
    mkdir -p "$work/$name"
    # macOS clears the DYLD settings when a system tool starts, so `env` sets them last.
    sandbox-exec -p "$silent" /usr/bin/env SCHOLARLENS_HOME="$work/$name" \
        DYLD_FRAMEWORK_PATH="$developer/Library/Frameworks" DYLD_LIBRARY_PATH="$developer/usr/lib" "$helper" --test-bundle-path "$bundle/Contents/MacOS/ScholarLensPackageTests" \
        --testing-library swift-testing --no-parallel "$@" > "$work/$name.log" 2>&1
    local result=$?
    # A run that ends early must not count as a success.
    grep -q "Test run with" "$work/$name.log" || result=1
    grep -E "✘ Test .* recorded an issue|Test run with|Fatal error" "$work/$name.log" | cut -c1-300 | sed "s/^/[$name] /"
    return $result
}

if [ $# -gt 0 ]; then
    run chosen --filter "$1"; failed=$?
else
    windows='PDFWindowTests|ReaderRowsTests|OtherReadersTests'
    pages='PDFAnnotationControllerTests|RealPDFTests|PDFReaderTests|LatencyTests'
    screens='ReaderDocumentTests|ReaderWindowTests|SettingsSnapshotTests|ContrastTests|AccessibilityTests|TutorSnapshots|LookSnapshots'
    pids=()
    run core --filter '^ScholarCoreTests' & pids+=($!)
    run windows --filter "$windows" & pids+=($!)
    run pages --filter "$pages" & pids+=($!)
    run screens --filter "$screens" & pids+=($!)
    run rest --filter '^ScholarUITests' --skip "$windows" --skip "$pages" --skip "$screens" & pids+=($!)
    failed=0
    for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
fi
echo "Logs: $work"
exit $failed
