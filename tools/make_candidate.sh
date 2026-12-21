#!/usr/bin/env bash
# Build the candidate source archive from an explicit Git commit (B05/H10).
#
# The archive contains exactly the tracked files of the requested commit:
# uncommitted worktree edits, untracked files, build output (.git, _build,
# dist, node_modules, web/app.js, generated .mbti) are never read.
#
# Reproducibility: files are sorted by path, tar metadata is fixed (mtime
# 1980-01-01T00:00:00Z, uid/gid 0, empty user/group names, mode from the Git
# tree), and the gzip header uses mtime 0 with no filename.  Building the same
# commit in different clean directories yields the same archive SHA-256.
#
# Usage:
#   bash tools/make_candidate.sh --commit <commit-sha|HEAD> [--output-dir <dir>]
#
# stdout: absolute archive path (for existing callers).
# stderr: version, commit SHA, archive SHA-256, manifest path, file count and
#         a reproduction command.  The manifest and .sha256 sidecar are written
#         next to the archive.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMMIT_REV=""
OUT_DIR="$ROOT/dist"

usage() {
  cat >&2 <<'EOF'
usage: bash tools/make_candidate.sh --commit <commit-sha|HEAD> [--output-dir <dir>]
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --commit)
      [ "$#" -ge 2 ] || { usage; exit 2; }
      COMMIT_REV="$2"
      shift 2
      ;;
    --commit=*)
      COMMIT_REV="${1#--commit=}"
      shift
      ;;
    --output-dir)
      [ "$#" -ge 2 ] || { usage; exit 2; }
      OUT_DIR="$2"
      shift 2
      ;;
    --output-dir=*)
      OUT_DIR="${1#--output-dir=}"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage
      exit 2
      ;;
  esac
done

if [ -z "$COMMIT_REV" ]; then
  echo "error: --commit is required; formal candidates must name an explicit Git commit" >&2
  usage
  exit 2
fi

if ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "error: candidate packaging requires a Git checkout (commit object $COMMIT_REV)" >&2
  exit 1
fi
COMMIT="$(git -C "$ROOT" rev-parse --verify "${COMMIT_REV}^{commit}")"
VERSION="$(git -C "$ROOT" show "$COMMIT:moon.mod" | sed -n 's/^version = "\(.*\)"/\1/p' | head -n 1)"
if [ -z "$VERSION" ]; then
  echo "error: cannot read version from $COMMIT:moon.mod" >&2
  exit 1
fi
NAME="moonbit-crdt-${VERSION}-candidate"
mkdir -p "$OUT_DIR"

python3 - "$ROOT" "$COMMIT" "$VERSION" "$NAME" "$OUT_DIR" <<'PY'
import gzip
import hashlib
import io
import os
import subprocess
import sys
import tarfile
from pathlib import Path

root = Path(sys.argv[1])
commit = sys.argv[2]
version = sys.argv[3]
name = sys.argv[4]
out_dir = Path(sys.argv[5]).resolve()
out_dir.mkdir(parents=True, exist_ok=True)
archive = out_dir / f"{name}.tar.gz"
manifest_path = out_dir / f"{name}.manifest.txt"
sidecar_path = out_dir / f"{name}.tar.gz.sha256"
FIXED_MTIME = 315532800  # 1980-01-01T00:00:00Z

def git(*args, input_bytes=None):
    return subprocess.run(
        ["git", "-C", str(root), *args],
        input=input_bytes,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=True,
    ).stdout

raw_tree = git("ls-tree", "-r", "-z", "--full-tree", commit)
entries = []
for record in raw_tree.split(b"\0"):
    if not record:
        continue
    meta, raw_path = record.split(b"\t", 1)
    mode, kind, obj = meta.decode("ascii").split()
    path = raw_path.decode("utf-8")
    if kind != "blob":
        raise SystemExit(f"unsupported tree entry kind {kind}: {path}")
    if mode not in ("100644", "100755"):
        raise SystemExit(f"unsupported file mode {mode}: {path}")
    entries.append((path, 0o755 if mode == "100755" else 0o644, obj))
entries.sort(key=lambda item: item[0])

proc = subprocess.Popen(
    ["git", "-C", str(root), "cat-file", "--batch"],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
)
manifest_lines = []
try:
    with open(archive, "wb") as raw_out:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw_out, mtime=0, compresslevel=9) as gz:
            with tarfile.open(fileobj=gz, mode="w", format=tarfile.GNU_FORMAT) as tf:
                for path, mode, obj in entries:
                    proc.stdin.write((obj + "\n").encode("ascii"))
                    proc.stdin.flush()
                    header = proc.stdout.readline().split()
                    if len(header) != 3 or header[1] != b"blob":
                        raise SystemExit(f"cannot read blob for {path}")
                    size = int(header[2])
                    data = proc.stdout.read(size)
                    if len(data) != size:
                        raise SystemExit(f"short blob read for {path}")
                    proc.stdout.read(1)
                    info = tarfile.TarInfo(name=f"{name}/{path}")
                    info.size = len(data)
                    info.mtime = FIXED_MTIME
                    info.mode = mode
                    info.uid = 0
                    info.gid = 0
                    info.uname = ""
                    info.gname = ""
                    info.type = tarfile.REGTYPE
                    tf.addfile(info, io.BytesIO(data))
                    manifest_lines.append(f"{hashlib.sha256(data).hexdigest()}  {path}\n")
finally:
    if proc.stdin:
        proc.stdin.close()
    proc.wait()

sha256 = hashlib.sha256(archive.read_bytes()).hexdigest()
manifest_path.write_text("".join(manifest_lines), encoding="utf-8")
sidecar_path.write_text(f"{sha256}  {archive.name}\n", encoding="utf-8")

print(f"candidate version: {version}", file=sys.stderr)
print(f"candidate commit: {commit}", file=sys.stderr)
print(f"candidate archive: {archive}", file=sys.stderr)
print(f"candidate sha256: {sha256}", file=sys.stderr)
print(f"candidate manifest: {manifest_path}", file=sys.stderr)
print(f"candidate files: {len(entries)}", file=sys.stderr)
print(
    f"reproduce: bash tools/make_candidate.sh --commit {commit} --output-dir {out_dir}",
    file=sys.stderr,
)
print(archive)
PY
