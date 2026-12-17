#!/bin/bash
set -euo pipefail
export PATH="/opt/homebrew/bin:$PATH"
cd "$(dirname "$0")"
[[ $# == 0 ]] || { echo 'Usage: ./verify.sh' >&2; exit 2; }
if [[ -z "${SIMULATOR_ID:-}" ]]; then
    exec ../../scripts/with-simulator ./verify.sh
fi
../../scripts/stage-runtime.sh --check
./generate.sh
output="$(../../scripts/build-root)/AppleHost"
mkdir -p "$output"
lock=AppleHost.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
build() {
    local log="$output/$1.log" products="$output/Build/Products/$2" slice="$3"
    shift 3
    if ! xcodebuild -project AppleHost.xcodeproj -scheme AppleHost \
        -derivedDataPath "$output" -jobs "${JOBS:-4}" -onlyUsePackageVersionsFromResolvedFile \
        ARCHS=arm64 CODE_SIGNING_ALLOWED=NO "$@" >"$log" 2>&1; then
        grep -E 'error:|failed|Failure' "$log" | head -20 >&2 || true
        tail -10 "$log" >&2
        exit 1
    fi
    cmp Package.resolved "$lock"
    python3.15 -IB ../../scripts/check_graph.py --derived-data "$output" --log "$log" \
        --lock "$lock" --product-dir "$products" --slice "$slice" --app "$products/AppleHost.app"
    python3.15 -IB check_product.py "$products/AppleHost.app"
}
build simulator Debug-iphonesimulator ios-arm64-simulator \
    -destination "platform=iOS Simulator,id=$SIMULATOR_ID" -parallel-testing-enabled NO -enableCodeCoverage NO build-for-testing
xcodebuild -project AppleHost.xcodeproj -scheme AppleHost -derivedDataPath "$output" \
    -onlyUsePackageVersionsFromResolvedFile ARCHS=arm64 CODE_SIGNING_ALLOWED=NO \
    -destination "platform=iOS Simulator,id=$SIMULATOR_ID" -parallel-testing-enabled NO \
    -enableCodeCoverage NO test-without-building >"$output/ui.log" 2>&1 || { tail -35 "$output/ui.log"; exit 1; }
if grep -E '(^|: )warning:|LLVM Profile Error:|^error:|: error:' "$output/ui.log" >&2; then exit 1; fi
for test in testMissingPack testTouchAndResetAfterResume testNativeSurface testHalfSurface; do
    grep -F "Test Case '-[SignalTests.SignalTests $test]' passed" "$output/ui.log"
done
grep -Fq '** TEST EXECUTE SUCCEEDED **' "$output/ui.log"
build iphone Release-iphoneos ios-arm64 -destination 'generic/platform=iOS' -configuration Release build
