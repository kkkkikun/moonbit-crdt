#!/usr/bin/env bash
# Build the candidate source archive (B05).
#
# The package is not on the MoonBit registry, so the candidate is a source
# archive plus a workspace: extract it, put a consumer module next to it, and
# `moon.work` resolves `kkkkikun/moonbit-crdt` from the extracted directory.
#
# The archive mirrors every tracked (and untracked, non-ignored) file in the
# repository: sources, tests, demos, docs, samples, tools, evidence, SDK,
# ecosystem comparison material and license files.  Build output (`_build/`,
# `web/app.js`, generated `.mbti`) and VCS state are excluded.  It is written
# to `dist/` (git-ignored).
#
# Usage:
#   bash tools/make_candidate.sh            # prints the archive path on stdout
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' "$ROOT/moon.mod" | head -1)"
NAME="moonbit-crdt-${VERSION}-candidate"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/moonbit-crdt-candidate.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$STAGE/$NAME"
(
  cd "$ROOT"
  git ls-files -z --cached --others --exclude-standard |
    while IFS= read -r -d '' file; do
      [ -f "$file" ] || continue
      mkdir -p "$STAGE/$NAME/$(dirname "$file")"
      cp -a "$file" "$STAGE/$NAME/$file"
    done
)

rm -rf "$STAGE/$NAME/web/app.js"
find "$STAGE/$NAME" -name pkg.generated.mbti -delete
find "$STAGE/$NAME" -name __pycache__ -prune -exec rm -rf {} +

mkdir -p "$ROOT/dist"
ARCHIVE="$ROOT/dist/$NAME.tar.gz"
tar -C "$STAGE" -czf "$ARCHIVE" "$NAME"
( cd "$ROOT/dist" && sha256sum "$NAME.tar.gz" > "$NAME.tar.gz.sha256" )
echo "candidate archive: $ARCHIVE" >&2
echo "sha256: $(cut -d' ' -f1 "$ARCHIVE.sha256")" >&2
printf '%s\n' "$ARCHIVE"
