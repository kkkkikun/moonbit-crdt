#!/usr/bin/env bash
# F03 ecosystem comparison runner.
#
# Builds two minimal, independent consumers in a temporary workspace:
#
#   * `our`    — imports this repository (local workspace member),
#   * `theirs` — imports mizchi/converge@0.3.1 from mooncakes.io,
#
# runs the same offline-edit / reconnect / save / restore task in each, and
# asserts the concrete fields both report.  It prints the environment and the
# raw consumer output so the report in docs/ECOSYSTEM_TRIAL.md can be checked.
#
# Network: the first run fetches mizchi/converge@0.3.1.  No server or browser
# is involved; both consumers are plain MoonBit executables.
#
# Usage: bash tools/ecosystem_compare.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/moonbit-crdt-ecosystem.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

export PATH="$HOME/.moon/bin:$PATH"

cp -a "$ROOT" "$WORK/lib"
rm -rf "$WORK/lib/.git" "$WORK/lib/_build" "$WORK/lib/dist" "$WORK/lib/.mooncakes"

mkdir -p "$WORK/our" "$WORK/theirs"

cat > "$WORK/our/moon.mod" <<'EOF'
name = "kkkkikun/ecosystem-moonbit-crdt"

version = "0.1.0"

license = "Apache-2.0"

import {
  "kkkkikun/moonbit-crdt@0.2.0",
}
EOF

cat > "$WORK/our/moon.pkg" <<'EOF'
import {
  "kkkkikun/moonbit-crdt",
  "moonbitlang/core/env",
}

pkgtype(kind: "executable")
EOF

cp "$ROOT/ecosystem/moonbit_crdt_main.mbt.in" "$WORK/our/main.mbt"

cat > "$WORK/theirs/moon.mod" <<'EOF'
name = "kkkkikun/ecosystem-converge"

version = "0.1.0"

license = "Apache-2.0"

import {
  "mizchi/converge@0.3.1",
}
EOF

cat > "$WORK/theirs/moon.pkg" <<'EOF'
import {
  "mizchi/converge/doc",
  "mizchi/converge/merge",
  "mizchi/converge/types",
  "moonbitlang/core/env",
}

pkgtype(kind: "executable")
EOF

cp "$ROOT/ecosystem/converge_main.mbt.in" "$WORK/theirs/main.mbt"

cat > "$WORK/moon.work" <<'EOF'
members = [
  "./lib",
  "./our",
  "./theirs",
]
EOF

echo "== environment =="
moon version
echo "lib moon.mod version: $(grep '^version' "$WORK/lib/moon.mod")"
echo "converge version: mizchi/converge@0.3.1"
echo

echo "== moonbit-crdt consumer (moon -C our run .) =="
OUR_OUT="$(moon -C "$WORK/our" run .)"
printf '%s\n' "$OUR_OUT"
case "$OUR_OUT" in
  *"merged title=Draft v2 column=doing"*) ;;
  *) echo "error: moonbit-crdt consumer did not report the merged fields" >&2; exit 1 ;;
esac
case "$OUR_OUT" in
  *"restored_peer=A clock_before=2 continued_title=Draft v3"*) ;;
  *) echo "error: moonbit-crdt consumer did not resume its identity" >&2; exit 1 ;;
esac
echo

echo "== converge consumer (moon -C theirs run .) =="
THEIR_OUT="$(moon -C "$WORK/theirs" run .)"
printf '%s\n' "$THEIR_OUT"
case "$THEIR_OUT" in
  *"merged title=Draft v2 column=doing"*) ;;
  *) echo "error: converge consumer did not report the merged fields" >&2; exit 1 ;;
esac
case "$THEIR_OUT" in
  *"restored_peer=A2 restored_title=Draft v2 continued_title=Draft v3"*) ;;
  *) echo "error: converge consumer did not continue after restore" >&2; exit 1 ;;
esac
echo

echo "[ok] ecosystem compare: both consumers kept title+column across concurrent offline edits; both continued after save+restore and reconnect"
