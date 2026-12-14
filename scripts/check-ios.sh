#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

case "${SWIFTGODOT_FROM_SOURCE:-0}" in
    0) mode=binary ;;
    1) mode=source ;;
    *) echo "SWIFTGODOT_FROM_SOURCE must be 0 or 1" >&2; exit 2 ;;
esac
destination="build/check-$mode"
mkdir -p "$destination"
run() {
    local log="$destination/$1.log"
    shift
    if ! xcodebuild -scheme SwiftGodotKit -derivedDataPath "$destination" \
        ARCHS=arm64 CODE_SIGNING_ALLOWED=NO LM_SKIP_METADATA_EXTRACTION=YES -enableCodeCoverage NO \
        "$@" > "$log" 2>&1; then
        tail -80 "$log" >&2
        exit 1
    fi
    if [[ "$mode" == source ]]; then
        grep -Fq "SwiftGodot: $(cd ../SwiftGodot && pwd -P) @ local" "$log" || {
            echo "Expected the sibling SwiftGodot checkout in $log" >&2
            exit 1
        }
    else
        grep -Fq "SwiftGodotBinary @ 0.99.2" "$log" || {
            echo "Expected SwiftGodotBinary 0.99.2 in $log" >&2
            exit 1
        }
    fi
    if grep -E '(^|: )warning:' "$log" >&2; then
        echo "Unexpected build warnings in $log" >&2
        exit 1
    fi
    grep -E '^\*\* (BUILD|TEST) SUCCEEDED|Test run with' "$log"
}
id=$(xcrun simctl create "SwiftGodotKit tests $$" "${DEVICE_TYPE:-com.apple.CoreSimulator.SimDeviceType.iPhone-17e}")
trap 'xcrun simctl delete "$id"' EXIT
run simulator -destination "platform=iOS Simulator,id=$id" -configuration Debug \
    -parallel-testing-enabled NO test
run device -destination 'generic/platform=iOS' -configuration Release build
