#!/bin/bash
# Export a portable resource pack from an isolated copy to avoid stale imports.
set -euo pipefail
cd "$(dirname "$0")"
editor="$(../../scripts/sample-editor)"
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
python3.15 -IB ../../scripts/runtime_product.py "$work/Signal.pck"
mv "$work/Signal.pck" .build/Signal.pck
