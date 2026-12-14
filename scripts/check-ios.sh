#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/stage-runtime.sh --check
if [[ -z "${SIMULATOR_ID:-}" ]]; then
    exec scripts/with-simulator scripts/check-ios.sh
fi
destination="$(scripts/build-root)/check-source"
mkdir -p "$destination"
run() {
    local log="$destination/$1.log"
    shift
    if ! xcodebuild -scheme SwiftGodotKit -derivedDataPath "$destination" \
        -onlyUsePackageVersionsFromResolvedFile -jobs "${JOBS:-4}" \
        -enableCodeCoverage NO ARCHS=arm64 CODE_SIGNING_ALLOWED=NO LM_SKIP_METADATA_EXTRACTION=YES \
        "$@" > "$log" 2>&1; then
        tail -30 "$log" >&2
        exit 1
    fi
    grep -Fq "SwiftGodot: $(cd ../SwiftGodot && pwd -P)" "$log" || {
        echo "Expected the sibling SwiftGodot checkout in $log" >&2
        exit 1
    }
    # An invalid startup fixture logs an application warning during XCTest.
    if grep -E '(^|: )warning:|LLVM Profile Error:|^error:|: error:' "$log" >&2; then exit 1; fi
    if [[ "$log" == */simulator.log ]]; then
        grep -E 'Test run with [1-9][0-9]* tests .* passed' "$log"
    fi
    grep -E '^\*\* (TEST BUILD|TEST) SUCCEEDED' "$log"
}
run simulator -destination "platform=iOS Simulator,id=$SIMULATOR_ID" -configuration Debug \
    -parallel-testing-enabled NO test
# Swift packages default to coverage, including the sandboxed generator.
# Xcode accepts the opt-out only on a test action. Build without installing.
run device -destination 'generic/platform=iOS' -configuration Release build-for-testing
