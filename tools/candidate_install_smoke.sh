#!/usr/bin/env bash
# Candidate install smoke test (B05).
#
# Builds the source archive, extracts it into a fresh directory, verifies the
# SHA-256, creates an independent consumer module in a workspace, and runs:
#
#   * a two-replica merge through the public API (concrete final fields),
#   * the packaged `cmd/trace` demo (the same trace CLI from B04),
#
# from a directory that contains nothing but the archive before extraction.
#
# Usage: bash tools/candidate_install_smoke.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMMIT_REV="${CANDIDATE_COMMIT:-${1:-HEAD}}"
ARCHIVE="$(bash "$ROOT/tools/make_candidate.sh" --commit "$COMMIT_REV")"
SHA="$(dirname "$ARCHIVE")/$(basename "$ARCHIVE").sha256"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/moonbit-crdt-install.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# 1. The empty directory receives exactly the archive + checksum.
cp "$ARCHIVE" "$SHA" "$WORK/"
( cd "$WORK" && sha256sum -c "$(basename "$SHA")" >/dev/null )
tar -xzf "$WORK/$(basename "$ARCHIVE")" -C "$WORK"
LIB="$(find "$WORK" -maxdepth 1 -type d -name 'moonbit-crdt-*-candidate')"
if [ -z "$LIB" ]; then
  echo "error: candidate archive did not contain the module directory" >&2
  exit 1
fi

# 2. An independent consumer project in the same workspace.
mkdir -p "$WORK/consumer"
cat > "$WORK/consumer/moon.mod" <<'EOF'
name = "kkkkikun/candidate-consumer"

version = "0.1.0"

license = "Apache-2.0"

import {
  "kkkkikun/moonbit-crdt@0.2.0",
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
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("candidate-demo"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("candidate-demo"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let id = a.create_card("Candidate", "todo")
  let _ = b.receive_snapshot(a.export_snapshot())
  let _ = a.rename_card(id, "Candidate v2")
  let _ = b.add_tag(id, "trial")
  let _ = a.receive_snapshot(b.export_snapshot())
  let _ = b.receive_snapshot(a.export_snapshot())
  println(a.view().render())
  println(b.view().render())
  println("snapshots equal: " + (a.export_snapshot() == b.export_snapshot()).to_string())
}
EOF

cat > "$WORK/moon.work" <<EOF
members = [
  "./$(basename "$LIB")",
  "./consumer",
]
EOF

OUTPUT="$(moon -C "$WORK/consumer" run .)"
printf '%s\n' "$OUTPUT"
EXPECTED="todo	A@1	Candidate v2	trial"
if ! printf '%s\n' "$OUTPUT" | grep -Fxq "$EXPECTED"; then
  echo "error: candidate consumer view is wrong" >&2
  exit 1
fi
if ! printf '%s\n' "$OUTPUT" | grep -Fxq "snapshots equal: true"; then
  echo "error: candidate replicas did not converge" >&2
  exit 1
fi

# 3. The packaged CLI still replays the B04 trace.
TRACE_OUT="$(moon -C "$LIB" run cmd/trace)"
if ! printf '%s\n' "$TRACE_OUT" | grep -q "doing	node-a@1	Card 1 from-b	urgent"; then
  echo "error: packaged cmd/trace did not print the expected field" >&2
  exit 1
fi

echo "[ok] candidate install: extracted from an empty directory, consumer merged independently, packaged cmd/trace replayed the sample"
