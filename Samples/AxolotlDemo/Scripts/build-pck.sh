#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
editor="${GODOT_BIN:-$(command -v godot || true)}"
[[ -x "$editor" && "$("$editor" --version)" = 4.8.stable.official.6b1d9928d ]] || {
    echo "Set GODOT_BIN to the official Godot 4.8 stable editor." >&2
    exit 1
}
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
mv "$work/main.pck" Resources/main.pck
