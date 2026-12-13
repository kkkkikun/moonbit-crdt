#!/usr/bin/env bash
# Builds the SDK bundle into sdk/dist/sdk.js.
#
# Usage:
#   bash tools/build_sdk.sh          # debug bundle -> sdk/dist/sdk.js
#   bash tools/build_sdk.sh --release
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PROFILE=debug
MOON_FLAGS=()
if [ "${1:-}" = "--release" ]; then
  PROFILE=release
  MOON_FLAGS+=(--release)
fi

moon build --target js "${MOON_FLAGS[@]}" cmd/sdk
mkdir -p sdk/dist
cp "_build/js/${PROFILE}/build/cmd/sdk/sdk.js" sdk/dist/sdk.js
echo "[ok] sdk/dist/sdk.js written from _build/js/${PROFILE}/build/cmd/sdk/sdk.js"
