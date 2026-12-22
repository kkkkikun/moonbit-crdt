#!/usr/bin/env python3
"""Prove that a seed of the joint generator (`tools/joint_diff.py`) gives the
same trace in any process, and that the comparison catches a generator that
lets Python's set order decide anything (G05).

Python walks a set of names in an order that changes from one process to the
next.  The generator once took the devices waiting for their resync in that
order: with two rolled-back devices it decided who handed whom what first,
and one seed produced traces with different snapshot sizes from run to run
(`snapshot_bytes` of the fast layer moved between two runs of the same seed).
The fast layer is therefore generated under five `PYTHONHASHSEED` values and
the texts compared.  Then the known regression is put back into a scratch
copy of `tools/` and must make the texts differ; restored, the copy must be
stable again:

  waiting devices — taken in set order instead of fleet order.

Usage:
    python3 tools/joint_hash_order.py
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

SEEDS = (0, 1, 2, 3, 4)

TRACES = 12  # the fast layer: 6 + 4 + 2 cases

REGRESSIONS = [
    {
        "name": "waiting-devices",
        "old": ("        waiting = [node for node in self.m.order\n"
                "                   if node in self.mesh_pending and node not in self.offline]"),
        "new": "        waiting = [node for node in self.mesh_pending if node not in self.offline]",
        "what": "devices waiting for their resync are taken in set order",
    },
]


def dump(tools: Path) -> list:
    """The fast layer's traces, generated under every hash seed."""
    texts = []
    for seed in SEEDS:
        proc = subprocess.run(
            [sys.executable, str(tools / "joint_diff.py"), "--no-build", "--layer", "ci",
             "--dump-traces"],
            cwd=ROOT,
            env=dict(os.environ, PYTHONHASHSEED=str(seed)),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            timeout=900,
        )
        if proc.returncode != 0 or "[Traceback]" in proc.stdout:
            raise RuntimeError(f"PYTHONHASHSEED={seed}: the generator did not finish\n"
                               + "\n".join(proc.stdout.splitlines()[-12:]))
        texts.append(proc.stdout)
    return texts


def differing(texts: list) -> list:
    """Indexes of the runs whose text is not the first run's."""
    return [index for index in range(1, len(texts)) if texts[index] != texts[0]]


def first_difference(a: str, b: str) -> str:
    for number, (line_a, line_b) in enumerate(zip(a.split("\n"), b.split("\n")), 1):
        if line_a != line_b:
            return f"line {number}: {line_a[:90]!r} vs {line_b[:90]!r}"
    return f"lengths {len(a)} vs {len(b)}"


def traces_in(text: str) -> int:
    return sum(1 for line in text.split("\n") if line == "moonboard-trace-v3")


def check(label: str, texts: list, must_differ: bool) -> bool:
    """Print the outcome; True when it is the expected one."""
    bad = differing(texts)
    lines = len(texts[0].split("\n")) - 1
    if must_differ:
        if bad:
            print(f"[ok] {label}: caught — {len(bad)} of {len(SEEDS) - 1} comparisons "
                  f"with PYTHONHASHSEED={SEEDS[0]} differ; "
                  f"{first_difference(texts[0], texts[bad[0]])}")
            return True
        print(f"[fail] {label}: not caught — identical under PYTHONHASHSEED "
              f"{', '.join(map(str, SEEDS))}", file=sys.stderr)
        return False
    if bad:
        print(f"[fail] {label}: the same seeds give different traces "
              f"(PYTHONHASHSEED={SEEDS[0]} vs {[SEEDS[i] for i in bad]}); "
              f"{first_difference(texts[0], texts[bad[0]])}", file=sys.stderr)
        return False
    print(f"[ok] {label}: {traces_in(texts[0])} traces, {lines} lines, identical under "
          f"PYTHONHASHSEED={', '.join(map(str, SEEDS))}")
    return True


def main() -> int:
    current = dump(ROOT / "tools")
    if traces_in(current[0]) != TRACES:
        print(f"[fail] the fast layer no longer has {TRACES} cases — keep this check "
              "pointed at every case", file=sys.stderr)
        return 2
    if not check("current generator", current, must_differ=False):
        return 1
    work = Path(tempfile.mkdtemp(prefix="moonbit-joint-hash-order."))
    try:
        tools = work / "tools"
        shutil.copytree(ROOT / "tools", tools,
                        ignore=shutil.ignore_patterns("__pycache__"))
        caught = 0
        for regression in REGRESSIONS:
            path = tools / "joint_diff.py"
            original = path.read_text(encoding="utf-8")
            if regression["old"] not in original:
                print(f"[fail] {regression['name']}: the fixed line is not in "
                      "tools/joint_diff.py any more", file=sys.stderr)
                return 2
            path.write_text(original.replace(regression["old"], regression["new"], 1),
                            encoding="utf-8")
            try:
                if check("reverted: " + regression["name"], dump(tools), must_differ=True):
                    caught += 1
            finally:
                path.write_text(original, encoding="utf-8")
            if not check("restored: " + regression["name"], dump(tools), must_differ=False):
                return 1
        print(f"[verdict] {caught}/{len(REGRESSIONS)} hash-order regressions caught; the "
              f"generator gives one trace per seed under {len(SEEDS)} hash seeds")
        return 0 if caught == len(REGRESSIONS) else 1
    except RuntimeError as exc:
        print(f"[fail] {exc}", file=sys.stderr)
        return 2
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
