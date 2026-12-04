#!/usr/bin/env bash
# Builds the browser entry and copies the bundle next to the static page.
#
# Usage:
#   bash tools/build_web.sh          # debug bundle -> web/app.js
#   bash tools/build_web.sh --release
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PROFILE=debug
MOON_FLAGS=()
if [ "${1:-}" = "--release" ]; then
  PROFILE=release
  MOON_FLAGS+=(--release)
fi

moon build --target js "${MOON_FLAGS[@]}" cmd/web
cp "_build/js/${PROFILE}/build/cmd/web/web.js" web/app.js
echo "[ok] web/app.js written from _build/js/${PROFILE}/build/cmd/web/web.js"
