#!/bin/bash
# Export a portable resource pack from an isolated copy to avoid stale imports.
set -euo pipefail
cd "$(dirname "$0")"
editor="${GODOT_BIN:-$(command -v godot || true)}"
expected=4.8.stable.official.6b1d9928d
if [[ ! -x "$editor" || "$("$editor" --version)" != "$expected" ]]; then
    echo "Set GODOT_BIN to the official $expected editor executable." >&2
    exit 1
fi
mkdir -p .build
work=$(mktemp -d "$PWD/.build/export.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cp Scene/{project.godot,export_presets.cfg,Signal.tscn,signal.gd} "$work"
run_editor() {
    "$editor" --headless --path "$work" "$@" 2>&1 | tee "$work/editor.log"
    if grep -Eq '(SCRIPT ERROR|ERROR):|handle_crash:|BACKTRACE' "$work/editor.log"; then
        echo "Godot reported a resource or script error." >&2
        exit 1
    fi
}
run_editor --import
run_editor --check-only --script res://signal.gd
run_editor --export-pack Host "$work/Signal.pck"
[[ "$(head -c 4 "$work/Signal.pck")" == GDPC ]]
mv "$work/Signal.pck" .build/Signal.pck
