#!/usr/bin/env python3
"""Prove the v2 differential harness (`tools/v2_diff.py`) can catch real
protocol defects and passes again once the correct implementation returns.

Three defects are injected into a scratch copy of the tree, one at a time:

  1. premature reclaim   — `reclaim_tombstones` ignores the barrier cover;
  2. delete metadata loss — v2 incremental change payloads drop the tombstone
                            writer/seq (the G01 A3 regression);
  3. valid edit loss      — the regression reset replaces the filtered local
                            board with the snapshot, discarding post-barrier
                            edits on live cards.

For each fault the fixed trace must fail with a diff against the independent
Python v2 model; after restoring the file the same trace must pass again.

Usage:
    python3 tools/v2_fault_injection.py
    python3 tools/v2_fault_injection.py --keep
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

MUTANTS = [
    {
        "name": "premature-reclaim",
        "file": "board.mbt",
        "old": "    if covered && created && tomb.seq > 0L {",
        "new": "    let _ = covered\n    let _ = created\n    if tomb.seq > 0L {",
        "trace": "samples/trace_v2_uncovered_delete.txt",
        "expect_class": "compact:tombstones",
        "what": "a barrier that does not cover a delete reclaims it anyway",
    },
    {
        "name": "delete-metadata-loss",
        "file": "sync.mbt",
        "old": (
            "      Some(t) =>\n"
            "        if t.writer() != \"\" && t.seq() > 0L {\n"
            "          board = board.with_deleted_by(id, t.writer(), t.seq())\n"
        ),
        "new": (
            "      Some(t) =>\n"
            "        if false {\n"
            "          board = board.with_deleted_by(id, t.writer(), t.seq())\n"
        ),
        "trace": "samples/trace_v2_g01_metadata.txt",
        "expect_class": "compact:tombstones",
        "what": "v2 incremental changes forget the deleting writer and sequence",
    },
    {
        "name": "valid-edit-loss",
        "file": "session.mbt",
        "old": "  self.board = Board::merge(filtered, snapshot)",
        "new": "  self.board = snapshot",
        "trace": "samples/trace_recovery_v2.txt",
        "expect_class": "error:expect-card-mismatch",
        "what": "the regression reset discards post-barrier edits on live cards",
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


def env_with_moon() -> dict:
    env = dict(os.environ)
    moon_bin = os.path.expanduser("~/.moon/bin")
    if moon_bin not in env.get("PATH", ""):
        env["PATH"] = moon_bin + os.pathsep + env.get("PATH", "")
    return env


def run_v2_diff(tree: Path, traces: list, shrink: bool = False):
    cmd = [sys.executable, "tools/v2_diff.py"]
    for trace in traces:
        cmd.extend(["--trace", trace])
    if shrink:
        cmd.append("--shrink")
    cmd.extend(["--save-dir", str(tree.parent / "artifacts")])
    proc = subprocess.run(
        cmd,
        cwd=tree,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=900,
        env=env_with_moon(),
    )
    return proc.returncode, proc.stdout


def tail(output: str, lines: int = 12) -> str:
    picked = [ln for ln in output.splitlines() if ln.strip()][-lines:]
    return "\n".join("    " + ln for ln in picked)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--keep", action="store_true")
    args = parser.parse_args()

    work = Path(tempfile.mkdtemp(prefix="moonbit-v2-fault."))
    tree = work / "tree"
    artifacts = work / "artifacts"
    artifacts.mkdir(parents=True, exist_ok=True)
    fixed = [
        "samples/trace_recovery_v2.txt",
        "samples/trace_v2_f01_backup.txt",
        "samples/trace_v2_g01_metadata.txt",
        "samples/trace_v2_uncovered_delete.txt",
    ]
    try:
        copy_tree(tree)
        rc, output = run_v2_diff(tree, fixed)
        if rc != 0 or "[ok]" not in output:
            print("[fail] pristine baseline did not pass fixed v2 traces",
                  file=sys.stderr)
            print(tail(output), file=sys.stderr)
            return 2
        print("[baseline] all fixed v2 traces agree with the independent model")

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
            detected = False
            class_ok = False
            minimal_ok = False
            minimal_path = None
            minimal_output = ""
            rc = 1
            output = ""
            try:
                path.write_text(
                    original.replace(mutant["old"], mutant["new"], 1),
                    encoding="utf-8",
                )
                rc, output = run_v2_diff(
                    tree, [mutant["trace"]], shrink=True
                )
                detected = rc != 0 and "[FAIL]" in output
                class_ok = mutant["expect_class"] in output
                for line in output.splitlines():
                    if line.strip().startswith("minimal:"):
                        minimal_path = line.split("minimal:", 1)[1].strip()
                        break
                if detected and minimal_path and os.path.exists(minimal_path):
                    rc_min, minimal_output = run_v2_diff(tree, [minimal_path])
                    minimal_ok = (rc_min != 0 and "[FAIL]" in minimal_output
                                  and mutant["expect_class"] in minimal_output)
            finally:
                path.write_text(original, encoding="utf-8")
            if detected and class_ok and minimal_ok:
                caught += 1
                print(f"[ok] {mutant['name']}: detected ({mutant['what']}) "
                      f"class={mutant['expect_class']}")
                for line in output.splitlines():
                    if line.strip().startswith(("raw", "minimal", "class")):
                        print("    " + line.strip())
                print(f"    [minimal] {minimal_path} reproduces "
                      f"{mutant['expect_class']} on the mutated tree")
            else:
                print(
                    f"[fail] {mutant['name']}: rc={rc} "
                    f"expected_class={mutant['expect_class']} "
                    f"minimal_ok={minimal_ok}",
                    file=sys.stderr,
                )
                print(tail(output), file=sys.stderr)
                if minimal_output:
                    print(tail(minimal_output), file=sys.stderr)

            rc_restored, output_restored = run_v2_diff(
                tree, [mutant["trace"]]
            )
            if rc_restored != 0 or "[ok]" not in output_restored:
                print(
                    f"[fail] {mutant['name']}: restored tree still fails",
                    file=sys.stderr,
                )
                print(tail(output_restored), file=sys.stderr)
                return 1
            print(f"[restored] {mutant['name']}: correct implementation "
                  "passes again")

        expected = len(MUTANTS)
        print(f"[verdict] {caught}/{expected} injected v2 faults detected "
              "and restored")
        return 0 if caught == expected else 1
    finally:
        if args.keep:
            print(f"[kept] {work}")
        else:
            shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
