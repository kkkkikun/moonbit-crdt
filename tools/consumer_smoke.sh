#!/usr/bin/env bash
# Consumer smoke test (A07/A08).
#
# Builds a *separate* MoonBit module in a temporary directory, puts it in a
# workspace together with a clean copy of this repository, imports
# `kkkkikun/moonbit-crdt`, restarts a session from a local record and prints
# the resulting view.  This is the check that the public API — not just the
# in-repo `cmd/*` packages — is usable by an outside project.
#
# The package is not published to the MoonBit registry, so a registry import
# cannot resolve yet.  A workspace manifest is the supported local path:
# the module name is resolved from the sibling directory instead of
# mooncakes.io (see docs/QUICKSTART.md).
#
# Usage: bash tools/consumer_smoke.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/moonbit-crdt-consumer.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

cp -a "$ROOT" "$WORK/lib"
rm -rf "$WORK/lib/.git" "$WORK/lib/_build"

mkdir -p "$WORK/consumer"
cat > "$WORK/consumer/moon.mod" <<'EOF'
name = "kkkkikun/consumer-smoke"

version = "0.1.0"

license = "Apache-2.0"

import {
  "kkkkikun/moonbit-crdt@0.1.0",
}
EOF

cat > "$WORK/consumer/moon.pkg" <<'EOF'
import {
  "kkkkikun/moonbit-crdt",
}

pkgtype(kind: "executable")
EOF

cat > "$WORK/consumer/main.mbt" <<'EOF'
///|
fn main {
  let session = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("consumer-demo"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  let id = session.create_card("Consumer card", "todo")
  let record = match @moonbit-crdt.decode_local(session.save_local()).record() {
    Some(r) => r
    None => {
      println("consumer-failure: local record did not decode")
      return
    }
  }
  let restored = @moonbit-crdt.Session::restore(record)
  let _ = restored.rename_card(id, "Consumer card v2")
  println(restored.view().render())
}
EOF

cat > "$WORK/moon.work" <<'EOF'
members = [
  "./lib",
  "./consumer",
]
EOF

OUTPUT="$(moon -C "$WORK/consumer" run .)"
printf '%s\n' "$OUTPUT"
if [ "$OUTPUT" != "todo	C@1	Consumer card v2	" ]; then
  echo "error: consumer smoke produced an unexpected view" >&2
  exit 1
fi
echo "[ok] consumer smoke: separate module imported the local package and restored a session"
