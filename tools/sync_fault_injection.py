#!/usr/bin/env python3
"""Prove the C02 tests fail when incremental sync is broken.

The repo already injects defects into the CRDT primitives and requires the
differential harness to catch them.  This is the same idea for the sync layer:
real defects are applied to a scratch copy of the tree and `moon test`
must go red *and name the test that covers the broken path*.

Mutants:
  * delete propagation — `delete_card` no longer records the tombstone, so an
    incremental reply cannot tell the peer that the card disappeared;
  * history-gap fallback — the reply no longer falls back to a snapshot when
    the requested sequence is older than the retained log;
  * history floor — a trimmed log is judged by its first entry again instead
    of its floor.  Own sequence numbers skip values once a sync raises the
    session clock, so that test reports a gap where there is none and sends
    a full snapshot to a peer that only lacks one change (F04).
  * lost log — the range a record-only restore (a crash) leaves without a
    log no longer counts as a gap.  A reset, a compaction or a trim then
    raises the floor into it and a peer inside the range is answered as if
    it were up to date (G05).

Usage:
    python3 tools/sync_fault_injection.py
    python3 tools/sync_fault_injection.py --keep   # keep the scratch tree

Exit 0 only if every mutant is caught by the expected test.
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
        "name": "delete propagation",
        "file": "session.mbt",
        "old": "self.record_delete(id, time)",
        "new": "let _ = time",
        "test": "C02: deletes travel incrementally and stale snapshots cannot revive them",
    },
    {
        "name": "history-gap fallback",
        "file": "sync.mbt",
        "old": "let mut fallback = n == 0L || self.history_has_gap(n)",
        "new": "let mut fallback = n == 0L",
        "test": "C02: a restarted replica with a history gap falls back to a snapshot",
    },
    {
        "name": "history floor",
        "file": "sync.mbt",
        "old": "    return n < self.history_floor",
        "new": "    return self.history.length() == 0 || self.history[0].seq > n + 1L",
        "test": "F04: a compacted log whose first entry skips a sequence still answers incrementally",
    },
    {
        "name": "lost log",
        "file": "sync.mbt",
        "old": "    if n < self.lost_through {",
        "new": "    if n < 0L {",
        "test": "G05: a regression reset after a crash does not hide the lost log",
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

    work = Path(tempfile.mkdtemp(prefix="moonbit-sync-fault."))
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
            named = mutant["test"] in output
            if failed and named:
                caught += 1
                print(f"[ok] {mutant['name']}: caught by \"{mutant['test']}\"")
            else:
                print(
                    f"[fail] {mutant['name']}: rc={rc} summary={counts} "
                    f"named_test={named}",
                    file=sys.stderr,
                )
                print(tail(output), file=sys.stderr)

        expected = len(MUTANTS)
        print(f"[verdict] {caught}/{expected} sync faults detected")
        return 0 if caught == expected else 1
    finally:
        if args.keep:
            print(f"[kept] {work}")
        else:
            shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
