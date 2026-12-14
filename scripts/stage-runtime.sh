#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
source_dir=${1:-../GodotApple/build/libgodot.xcframework}
for platform in ios-arm64 ios-arm64-simulator; do
    if [ ! -s "$source_dir/$platform/libgodotkit.a" ]; then
        echo "Missing $platform archive in $source_dir. Build GodotApple first." >&2
        exit 1
    fi
done
staging=$(mktemp -d ./.staging.XXXXXX)
trap 'rm -rf "$staging"' EXIT
cp -R "$source_dir" "$staging/libgodot.xcframework"
if [ -e libgodot.xcframework ]; then
    mv libgodot.xcframework "$staging/previous"
fi
mv "$staging/libgodot.xcframework" .
