#!/bin/bash
# Verify a single binding provider with separate build products for each mode.
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-binary}
case "$mode" in
    binary) export SWIFTGODOT_FROM_SOURCE=0 ;;
    source) export SWIFTGODOT_FROM_SOURCE=1 ;;
    *) echo "Usage: $0 [binary|source]" >&2; exit 2 ;;
esac
: "${SIMULATOR_ID:?Supply the UDID of your test iPhone Simulator}"
if [[ ! -d ../../libgodot.xcframework ]]; then
    echo "Run scripts/stage-runtime.sh from SwiftGodotKit first." >&2
    exit 1
fi
./pack.sh
xcodegen generate --spec "$mode.yml"
# Build settings catch compiler diagnostics. Check the log too for warnings
# from packaging steps such as Info.plist generation.
build() {
    local log=".build/$mode-$1.log"
    shift
    if ! xcodebuild -project AppleHost.xcodeproj -scheme AppleHost \
        -derivedDataPath ".build/$mode" CODE_SIGNING_ALLOWED=NO "$@" >"$log" 2>&1; then
        grep -E 'error:|failed|Failure' "$log" | head -40 >&2 || true
        tail -20 "$log" >&2
        exit 1
    fi
    if grep -iE '(^|[[:space:]])warning:' "$log" >&2; then exit 1; fi
    tail -4 "$log"
}
echo "Building the unsigned iPhone application"
build iphone -destination 'generic/platform=iOS' -configuration Release build
echo "Testing the simulator host"
build simulator -destination "platform=iOS Simulator,id=$SIMULATOR_ID" -parallel-testing-enabled NO test
