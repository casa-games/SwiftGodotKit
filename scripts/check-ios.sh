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
        ARCHS=arm64 CODE_SIGNING_ALLOWED=NO LM_SKIP_METADATA_EXTRACTION=YES \
        "$@" > "$log" 2>&1; then
        tail -30 "$log" >&2
        exit 1
    fi
    python3.15 -EBs - "$log" <<'PY'
from pathlib import Path
import sys
from scripts.check_graph import verify_sources

try:
    verify_sources(Path(sys.argv[1]).read_text(errors="replace"))
except ValueError as error:
    sys.exit(f"{error} in {sys.argv[1]}")
PY
    # An invalid startup fixture logs an application warning during XCTest.
    if grep -E '(^|: )warning:|LLVM Profile Error:|^error:|: error:' "$log" >&2; then exit 1; fi
    if [[ "$log" == */simulator.log ]]; then
        grep -E 'Test run with [1-9][0-9]* tests .* passed' "$log"
    fi
    grep -E '^\*\* (BUILD|TEST) SUCCEEDED' "$log"
}
run simulator -destination "platform=iOS Simulator,id=$SIMULATOR_ID" -configuration Debug \
    -parallel-testing-enabled NO -enableCodeCoverage NO test
# Release uses a regular build. The test-only coverage flag is invalid here,
# and build-for-testing would require exposing internals to @testable imports.
run device -destination 'generic/platform=iOS' -configuration Release \
    CLANG_ENABLE_CODE_COVERAGE=NO ENABLE_CODE_COVERAGE=NO build
