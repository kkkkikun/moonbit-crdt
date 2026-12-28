#!/usr/bin/env python3
"""Prove the compaction tests fail when the S3 compaction invariants break.

Three real defects are applied to a scratch copy of the tree and `moon test`
must go red *and name every test that covers the broken path*:

  * reclaim-too-early — `reclaim_tombstones` drops the barrier-cover check, so
    a tombstone whose writer is not covered by the barrier is reclaimed
    anyway.  The S3-2 test "a barrier that does not cover a delete keeps the
    tombstone" must fail.
  * reclaim before the creation is covered — `reclaim_tombstones` drops the
    creation-cover check (G05).  A member that received a card by snapshot
    push or import holds no progress for its creator, so the barrier can sit
    below the creation; once the tombstone is gone, an old backup resurrects
    the card.  The G05 test "a tombstone whose card creation the barrier does
    not cover is kept" must fail.
  * reset removal — `apply_sync_reply` no longer resets a regressed replica
    before merging a fallback snapshot.  The S3-3 tests I2 (post-barrier
    edits survive) and I3 (edits on deleted cards are dropped and counted)
    must fail.

Usage:
    python3 tools/compaction_fault_injection.py
    python3 tools/compaction_fault_injection.py --keep   # keep the scratch tree

Exit 0 only if every mutant is caught by all of its named tests.
"""

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOTAL_RE = re.compile(
    r"Total tests:\s*(\d+),\s*passed:\s*(\d+),\s*failed:\s*(\d+)"
)

MUTANTS = [
    {
        "name": "reclaim-too-early",
        "file": "board.mbt",
        "old": "    if covered && created && tomb.seq > 0L {",
        "new": (
            "    let _ = covered\n"
            "    if created && tomb.seq > 0L {"
        ),
        "tests": [
            "S3-2: a barrier that does not cover a delete keeps the tombstone",
        ],
    },
    {
        "name": "reclaim-before-creation-covered",
        "file": "board.mbt",
        "old": "    if covered && created && tomb.seq > 0L {",
        "new": (
            "    let _ = created\n"
            "    if covered && tomb.seq > 0L {"
        ),
        "tests": [
            "G05: a tombstone whose card creation the barrier does not cover is kept",
        ],
    },
    {
        "name": "regression reset removal",
        "file": "sync.mbt",
        "old": (
            "  if parsed.fallback && !self.is_past_barrier(parsed.compact) {\n"
            "    self.reset_for_barrier(parsed.compact, parsed.boards[0])\n"
            "  }"
        ),
        "new": "",
        "tests": [
            "S3-3: a regressed replica resets and keeps its post-barrier edits (I2)",
            "S3-3: post-barrier edits on deleted cards are dropped and counted (I3)",
        ],
    },
]


def copy_tree(dst: Path) -> None:
    shutil.copytree(
        ROOT,
        dst,
        ignore=shutil.ignore_patterns(
            ".git", "_build", "dist", "evidence", "__pycache__"
        ),
    )


def run_tests(tree: Path):
    proc = subprocess.run(
        ["moon", "test"],
        cwd=tree,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=300,
    )
    return proc.returncode, proc.stdout


def summary(output: str):
    found = TOTAL_RE.findall(output)
    if not found:
        return None
    return tuple(int(part) for part in found[-1])


def tail(output: str, lines: int = 8) -> str:
    picked = [ln for ln in output.splitlines() if ln.strip()][-lines:]
    return "\n".join("    " + ln for ln in picked)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--keep", action="store_true")
    args = parser.parse_args()

    work = Path(tempfile.mkdtemp(prefix="moonbit-compaction-fault."))
    tree = work / "tree"
    try:
        copy_tree(tree)
        rc, output = run_tests(tree)
        baseline = summary(output)
        if rc != 0 or baseline is None or baseline[2] != 0:
            print("[fail] baseline tree did not pass", file=sys.stderr)
            print(tail(output), file=sys.stderr)
            return 2
        print(f"[baseline] {baseline[0]} tests, 0 failed")

        caught = 0
        for mutant in MUTANTS:
            path = tree / mutant["file"]
            original = path.read_text(encoding="utf-8")
            if mutant["old"] not in original:
                print(
                    f"[fail] {mutant['name']}: mutation site not found in "
                    f"{mutant['file']}",
                    file=sys.stderr,
                )
                return 2
            try:
                path.write_text(
                    original.replace(mutant["old"], mutant["new"], 1),
                    encoding="utf-8",
                )
                rc, output = run_tests(tree)
            finally:
                path.write_text(original, encoding="utf-8")
            counts = summary(output)
            failed = rc != 0 or (counts is not None and counts[2] > 0)
            missing = [t for t in mutant["tests"] if t not in output]
            if failed and not missing:
                caught += 1
                names = ", ".join(mutant["tests"])
                print(f"[ok] {mutant['name']}: caught by \"{names}\"")
            else:
                print(
                    f"[fail] {mutant['name']}: rc={rc} summary={counts} "
                    f"missing_named_tests={missing}",
                    file=sys.stderr,
                )
                print(tail(output), file=sys.stderr)

        expected = len(MUTANTS)
        print(f"[verdict] {caught}/{expected} compaction faults detected")
        return 0 if caught == expected else 1
    finally:
        if args.keep:
            print(f"[kept] {work}")
        else:
            shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
