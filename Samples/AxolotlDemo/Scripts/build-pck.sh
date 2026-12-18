#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
editor="$(../../scripts/sample-editor)"
mkdir -p Resources
work=$(mktemp -d "$PWD/Resources/export.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
rsync -a --exclude=.godot GodotProject/ "$work/"
run() {
    "$editor" --headless --path "$work" "$@" 2>&1 | tee "$work/export.log"
    if grep -Eq '(SCRIPT ERROR|ERROR):|handle_crash:|BACKTRACE' "$work/export.log"; then exit 1; fi
}
run --import
run --export-pack PCK "$work/main.pck"
python3.15 -IB ../../scripts/runtime_product.py "$work/main.pck"
mv "$work/main.pck" Resources/main.pck
