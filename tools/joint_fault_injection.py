#!/usr/bin/env python3
"""Prove the joint-fault harness (`tools/joint_diff.py`) can catch real
protocol defects in the engine behind the trace replay, and passes again once
the correct implementation returns (G05).

Three defects are injected into a scratch copy of the tree, one at a time,
and the stress engine is rebuilt there:

  1. premature reclaim    — `reclaim_tombstones` ignores the barrier cover;
  2. delete metadata loss — v2 incremental change payloads drop the tombstone
                            writer/seq (the G01 A3 regression);
  3. valid edit loss      — the regression reset replaces the filtered local
                            board with the snapshot, discarding post-barrier
                            edits on live cards.

Each must be caught with the difference class it is expected to produce, by
the fixed joint samples (the checkpoints the trace states: a card that must
still be there, a tombstone count) and by the fast seeded layer (engine
against the independent Python model).  A replay that fails a checkpoint
stops with `error <event> <code>` and nothing else, so a sample reports the
class `error:<code>`; the seeded generator states its checkpoints from the
model after the fact, so there a wrong compaction report is seen first as
`compact:tombstones`.  After restoring the file and rebuilding, both must
pass again.

Usage:
    python3 tools/joint_fault_injection.py
    python3 tools/joint_fault_injection.py --keep
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

FIXED = [
    "samples/joint_v3_recovery.txt",
    "samples/joint_v3_rollback_reacquire.txt",
    "samples/joint_v3_rollback_stale_backup.txt",
    "samples/joint_v3_roster_after_crash.txt",
    "samples/joint_v3_reclaim_import.txt",
    "samples/joint_v3_ghost_save.txt",
    "samples/joint_v3_ghost_save_diverged.txt",
    "samples/joint_v3_tombstone_returns.txt",
    "samples/joint_v3_rollback_progress.txt",
    "samples/joint_v3_rollback_reuse_seq.txt",
    "samples/joint_v3_rollback_pull_only.txt",
]

TOMBSTONE_CLASSES = ["compact:tombstones", "error:expect-tombstones-mismatch"]

# `routes` maps a route (`samples` or `layer`) to the difference classes that
# count as "caught for this defect" there.
MUTANTS = [
    {
        "name": "premature-reclaim",
        "file": "board.mbt",
        "old": "    if covered && created && tomb.seq > 0L {",
        "new": "    let _ = covered\n    let _ = created\n    if tomb.seq > 0L {",
        "routes": {
            "samples": ["error:expect-tombstones-mismatch"],
            "layer": TOMBSTONE_CLASSES + ["error:expect-gone-visible"],
        },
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
        "routes": {"layer": TOMBSTONE_CLASSES},
        "what": "v2 incremental changes forget the deleting writer and sequence",
    },
    {
        "name": "valid-edit-loss",
        "file": "session.mbt",
        "old": "  self.board = Board::merge(filtered, snapshot)",
        "new": "  self.board = snapshot",
        "routes": {"samples": ["error:expect-card-missing"]},
        "what": "the regression reset discards post-barrier edits on live cards",
    },
]


def copy_tree(dst: Path) -> None:
    shutil.copytree(
        ROOT,
        dst,
        ignore=shutil.ignore_patterns(
            ".git", "_build", "dist", "evidence", "__pycache__", "node_modules"
        ),
    )


def env_with_moon() -> dict:
    env = dict(os.environ)
    moon_bin = os.path.expanduser("~/.moon/bin")
    if moon_bin not in env.get("PATH", ""):
        env["PATH"] = moon_bin + os.pathsep + env.get("PATH", "")
    return env


def build(tree: Path) -> tuple:
    proc = subprocess.run(
        ["moon", "build", "--release", "--target", "native", "cmd/stress"],
        cwd=tree,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=1800,
        env=env_with_moon(),
    )
    return proc.returncode, proc.stdout


def run_joint(tree: Path, artifacts: Path, traces: list, layer: str = "") -> tuple:
    engine = tree / "_build" / "native" / "release" / "build" / "cmd" / "stress" / "stress.exe"
    cmd = [sys.executable, "tools/joint_diff.py", "--engine", str(engine),
           "--no-build", "--no-shrink", "--keep-going",
           "--save-dir", str(artifacts)]
    for trace in traces:
        cmd.extend(["--trace", trace])
    if layer:
        cmd.extend(["--layer", layer])
    proc = subprocess.run(
        cmd,
        cwd=tree,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=1800,
        env=env_with_moon(),
    )
    return proc.returncode, proc.stdout


def tail(output: str, lines: int = 12) -> str:
    picked = [ln for ln in output.splitlines() if ln.strip()][-lines:]
    return "\n".join("    " + ln for ln in picked)


def passes(output: str) -> bool:
    return "[FAIL]" not in output and "[ok]" in output


def run_route(tree: Path, artifacts: Path, route: str) -> tuple:
    """The fixed samples, or the fast seeded layer.  They are two invocations:
    given traces, `joint_diff.py` does not run a layer."""
    if route == "samples":
        return run_joint(tree, artifacts, FIXED)
    return run_joint(tree, artifacts, [], layer="ci")


def caught(output: str, classes: list) -> tuple:
    """(True, class) when a case failed with one of the expected classes."""
    if "[FAIL]" not in output:
        return False, ""
    for klass in classes:
        if f"class={klass}" in output:
            return True, klass
    return False, ""


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--keep", action="store_true")
    args = parser.parse_args()
    work = Path(tempfile.mkdtemp(prefix="moonbit-joint-fault."))
    tree = work / "tree"
    artifacts = work / "artifacts"
    artifacts.mkdir(parents=True, exist_ok=True)
    try:
        copy_tree(tree)
        rc, output = build(tree)
        if rc != 0:
            print("[fail] could not build the stress engine in the scratch tree",
                  file=sys.stderr)
            print(tail(output), file=sys.stderr)
            return 2
        for route in ("samples", "layer"):
            rc, output = run_route(tree, artifacts, route)
            if rc != 0 or not passes(output):
                print(f"[fail] pristine baseline did not pass the {route}",
                      file=sys.stderr)
                print(tail(output), file=sys.stderr)
                return 2
        print("[baseline] the fixed joint samples and the fast seeded layer agree "
              "with the independent model")

        caught_all = 0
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
            results = {}
            try:
                path.write_text(
                    original.replace(mutant["old"], mutant["new"], 1),
                    encoding="utf-8",
                )
                rc, output = build(tree)
                if rc != 0:
                    print(f"[fail] {mutant['name']}: the mutant does not build",
                          file=sys.stderr)
                    print(tail(output), file=sys.stderr)
                    return 2
                for route, classes in mutant["routes"].items():
                    rc, output = run_route(tree, artifacts, route)
                    results[route] = caught(output, classes) + (output,)
            finally:
                path.write_text(original, encoding="utf-8")
            if all(ok for ok, _klass, _out in results.values()):
                caught_all += 1
                print(f"[ok] {mutant['name']}: detected ({mutant['what']})")
                for route, (_ok, klass, output) in results.items():
                    print(f"    {route}: class={klass}")
                    for line in output.splitlines():
                        if line.strip().startswith("[FAIL]"):
                            print("      " + line.strip()[:200])
                            break
            else:
                for route, (ok, klass, output) in results.items():
                    print(
                        f"[fail] {mutant['name']}: {route} detected={ok} "
                        f"class={klass or 'none'} expected one of "
                        f"{mutant['routes'][route]}",
                        file=sys.stderr,
                    )
                    print(tail(output), file=sys.stderr)

            rc, output = build(tree)
            if rc != 0:
                print(f"[fail] {mutant['name']}: restored tree does not build",
                      file=sys.stderr)
                return 2
            for route in ("samples", "layer"):
                rc, output = run_route(tree, artifacts, route)
                if rc != 0 or not passes(output):
                    print(f"[fail] {mutant['name']}: restored tree still fails "
                          f"({route})", file=sys.stderr)
                    print(tail(output), file=sys.stderr)
                    return 1
            print(f"[restored] {mutant['name']}: correct implementation passes again")

        expected = len(MUTANTS)
        print(f"[verdict] {caught_all}/{expected} injected joint faults detected "
              "and restored")
        return 0 if caught_all == expected else 1
    finally:
        if args.keep:
            print(f"[kept] {work}")
        else:
            shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
