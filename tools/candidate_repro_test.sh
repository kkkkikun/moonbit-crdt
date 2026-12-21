#!/usr/bin/env bash
# H10 negative regression for reproducible candidate packaging.
#
# Builds the candidate from one explicit commit in two different temporary
# clones.  The first clone receives an untracked file and a modified tracked
# file; neither may enter the archive.  Both clean directories must produce
# byte-identical archives (same SHA-256), with fixed tar/gzip metadata and a
# manifest that matches the archive and the committed tree.
#
# Usage: bash tools/candidate_repro_test.sh [commit]
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMMIT_REV="${1:-HEAD}"

if ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "error: candidate_repro_test.sh requires a Git checkout" >&2
  exit 1
fi
COMMIT="$(git -C "$ROOT" rev-parse --verify "${COMMIT_REV}^{commit}")"
VERSION="$(git -C "$ROOT" show "$COMMIT:moon.mod" | sed -n 's/^version = "\(.*\)"/\1/p' | head -n 1)"
NAME="moonbit-crdt-${VERSION}-candidate"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/moonbit-crdt-repro.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

for dir in clean-a clean-b; do
  git clone --quiet --no-hardlinks "$ROOT" "$TMP/$dir"
  git -C "$TMP/$dir" checkout --quiet "$COMMIT"
done

# Negative fixture: untracked file and uncommitted change in clean-a only.
printf 'review-untracked must never enter a candidate archive\n' > "$TMP/clean-a/review-untracked.txt"
printf '\nUNCOMMITTED-WORKTREE-MARKER must not enter a candidate archive\n' >> "$TMP/clean-a/README.md"

# Build in two different clean directories from the same explicit commit.
LOG_A="$TMP/build-a.log"
LOG_B="$TMP/build-b.log"
ARCHIVE_A="$(bash "$TMP/clean-a/tools/make_candidate.sh" --commit "$COMMIT" --output-dir "$TMP/out-a" 2> "$LOG_A")"
ARCHIVE_B="$(bash "$TMP/clean-b/tools/make_candidate.sh" --commit "$COMMIT" --output-dir "$TMP/out-b" 2> "$LOG_B")"

[ -f "$ARCHIVE_A" ] || { echo "missing archive A" >&2; exit 1; }
[ -f "$ARCHIVE_B" ] || { echo "missing archive B" >&2; exit 1; }
SHA_A="$(sha256sum "$ARCHIVE_A" | cut -d' ' -f1)"
SHA_B="$(sha256sum "$ARCHIVE_B" | cut -d' ' -f1)"
if [ "$SHA_A" != "$SHA_B" ]; then
  echo "error: archives differ between clean directories: $SHA_A vs $SHA_B" >&2
  exit 1
fi
if ! cmp -s "$ARCHIVE_A" "$ARCHIVE_B"; then
  echo "error: archives are not byte-identical" >&2
  exit 1
fi
if ! cmp -s "$TMP/out-a/$NAME.manifest.txt" "$TMP/out-b/$NAME.manifest.txt"; then
  echo "error: manifests differ between clean directories" >&2
  exit 1
fi

# Negative assertions on the archive built from the dirty clean-a clone.
if tar -tzf "$ARCHIVE_A" | grep -q 'review-untracked.txt'; then
  echo "error: untracked review-untracked.txt entered the candidate archive" >&2
  exit 1
fi
if tar -xOzf "$ARCHIVE_A" "$NAME/README.md" | grep -q 'UNCOMMITTED-WORKTREE-MARKER'; then
  echo "error: uncommitted working-tree README change entered the candidate archive" >&2
  exit 1
fi
if ! tar -xOzf "$ARCHIVE_A" "$NAME/README.md" | cmp -s - <(git -C "$ROOT" show "$COMMIT:README.md"); then
  echo "error: archived README differs from committed README.md" >&2
  exit 1
fi

# Metadata, manifest, ordering, gzip and committed-tree assertions.
python3 - "$ROOT" "$COMMIT" "$VERSION" "$NAME" "$ARCHIVE_A" "$TMP/out-a/$NAME.manifest.txt" "$SHA_A" "$LOG_A" <<'PY'
import hashlib
import subprocess
import sys
import tarfile
from pathlib import Path

root, commit, version, name, archive, manifest, sha, log_path = sys.argv[1:]
root = Path(root)
archive = Path(archive)
manifest = Path(manifest)
FIXED_MTIME = 315532800

def git(*args):
    return subprocess.check_output(["git", "-C", str(root), *args])

raw_tree = git("ls-tree", "-r", "-z", "--full-tree", commit)
expected = {}
for record in raw_tree.split(b"\0"):
    if not record:
        continue
    meta, raw_path = record.split(b"\t", 1)
    mode, kind, obj = meta.decode("ascii").split()
    if kind != "blob" or mode not in ("100644", "100755"):
        raise SystemExit(f"unexpected tree entry: {meta!r} {raw_path!r}")
    path = raw_path.decode("utf-8")
    expected[path] = (0o755 if mode == "100755" else 0o644, obj)

raw = archive.read_bytes()
if raw[:2] != b"\x1f\x8b":
    raise SystemExit("archive is not gzip")
if int.from_bytes(raw[4:8], "little") != 0:
    raise SystemExit("gzip mtime field is not fixed at 0")

manifest_lines = manifest.read_text(encoding="utf-8").splitlines()
manifest_map = {}
for line in manifest_lines:
    digest, rel = line.split("  ", 1)
    manifest_map[rel] = digest
if list(manifest_map) != sorted(expected):
    raise SystemExit("manifest paths do not equal the sorted committed file list")

with tarfile.open(archive, "r:gz") as tf:
    members = tf.getmembers()
    names = [m.name for m in members]
    want_names = [f"{name}/{rel}" for rel in sorted(expected)]
    if names != want_names:
        raise SystemExit("archive members do not equal sorted committed tree")
    seen = {}
    for member in members:
        rel = member.name[len(name) + 1 :]
        if not member.isfile():
            raise SystemExit(f"non-file member: {member.name}")
        if member.mtime != FIXED_MTIME:
            raise SystemExit(f"non-fixed mtime for {member.name}: {member.mtime}")
        if member.uid != 0 or member.gid != 0 or member.uname != "" or member.gname != "":
            raise SystemExit(f"non-fixed ownership metadata for {member.name}")
        expected_mode, _ = expected[rel]
        if member.mode != expected_mode:
            raise SystemExit(f"mode mismatch for {member.name}: {oct(member.mode)} vs {oct(expected_mode)}")
        data = tf.extractfile(member).read()
        digest = hashlib.sha256(data).hexdigest()
        if manifest_map.get(rel) != digest:
            raise SystemExit(f"manifest digest mismatch for {rel}")
        seen[rel] = digest
    if seen != manifest_map:
        raise SystemExit("manifest entries were not all present in the archive")

log = Path(log_path).read_text(encoding="utf-8")
for needle in (
    f"candidate version: {version}",
    f"candidate commit: {commit}",
    f"candidate sha256: {sha}",
    "candidate manifest:",
    f"candidate files: {len(expected)}",
    f"reproduce: bash tools/make_candidate.sh --commit {commit}",
):
    if needle not in log:
        raise SystemExit(f"metadata output missing: {needle}")

print(f"metadata/tar/manifest checked: {len(expected)} files, mtime={FIXED_MTIME}, gzip_mtime=0")
PY

FILES="$(wc -l < "$TMP/out-a/$NAME.manifest.txt" | tr -d ' ')"
echo "[ok] candidate reproducible packaging: commit=$COMMIT version=$VERSION sha256=$SHA_A files=$FILES"
echo "[ok] negative fixture review-untracked.txt and dirty README excluded; two clean directories identical"
