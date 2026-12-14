#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:$PATH"
exec python3.15 -IB scripts/stage_runtime.py "$@"
