#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
exec python3 -IB scripts/stage_runtime.py "$@"
