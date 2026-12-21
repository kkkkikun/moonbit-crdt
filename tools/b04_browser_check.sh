#!/usr/bin/env bash
# Replays a downloaded v1 trace with both the MoonBit CLI and the independent
# Python reference, and prints the shared output only when they agree.
#
# Usage: bash tools/b04_browser_check.sh <trace file>
set -euo pipefail

TRACE_FILE="$1"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
export PATH="$HOME/.moon/bin:$PATH"

CLI="$(moon run cmd/trace -- "$(cat "$TRACE_FILE")")"
REF="$(python3 tools/reference_board.py --trace "$TRACE_FILE")"
if [ "$CLI" != "$REF" ]; then
  echo "error: MoonBit CLI and the Python reference disagree" >&2
  diff <(printf '%s\n' "$CLI") <(printf '%s\n' "$REF") >&2 || true
  exit 1
fi
printf '%s\n' "$CLI"
