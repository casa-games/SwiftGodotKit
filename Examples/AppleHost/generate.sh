#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./pack.sh
xcodegen generate
lock=AppleHost.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
mkdir -p "$(dirname "$lock")"
cp Package.resolved "$lock"
