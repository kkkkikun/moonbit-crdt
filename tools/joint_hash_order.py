#!/usr/bin/env python3
"""Prove that a seed of the joint generator (`tools/joint_diff.py`) gives the
same trace in any process, and that the comparison catches a generator that
lets Python's set order decide anything (G05).

Python walks a set of names in an order that changes from one process to the
next.  The generator once took the devices waiting for their resync in that
order: with two rolled-back devices it decided who handed whom what first,
and one seed produced traces with different snapshot sizes from run to run
(`snapshot_bytes` of the fast layer moved between two runs of the same seed).
Three inputs are therefore generated under five `PYTHONHASHSEED` values and
the texts compared: the fast layer (12 traces, campaigns off), and a short
trace of the campaign schedule — a fleet-wide compaction after every full
exchange, the way the long layer runs — with 3 and with 10 replicas.  Then
the known regression is put back into a scratch copy of `tools/` and must
make the fast layer's texts differ; restored, the copy must be stable again:

  waiting devices — taken in set order instead of fleet order.

Usage:
    python3 tools/joint_hash_order.py
        The check above, about a minute; CI runs it.

    python3 tools/joint_hash_order.py --layers medium long [--recorded DIR]
        The same for every trace of the listed layers (ci, medium, long):
        each is generated a second time under two other hash seeds and the
        texts compared by their sha256.  The long layer takes about half an
        hour.  With --recorded, every digest must also be the `trace_sha256`
        of the case recorded in DIR/*.json — the recorded runs then came
        from the traces these seeds give today.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

SEEDS = (0, 1, 2, 3, 4)

DEEP_SEEDS = (0, 7)

# Both schedules the layers use, short enough for CI.  The first is the one
# the known regression is caught on.
SUITE = [
    {"label": "fast layer", "traces": 12,  # 6 + 4 + 2 cases
     "args": ["--layer", "ci"]},
    {"label": "campaigns, 3 replicas", "traces": 1,
     "args": ["--nodes", "3", "--steps", "2000", "--cases", "1", "--seed", "20261221",
              "--campaigns", "1"]},
    {"label": "campaigns, 10 replicas", "traces": 1,
     "args": ["--nodes", "10", "--steps", "2000", "--cases", "1", "--seed", "20261221",
              "--campaigns", "1"]},
]

REGRESSIONS = [
    {
        "name": "waiting-devices",
        "old": ("        waiting = [node for node in self.m.order\n"
                "                   if node in self.mesh_pending and node not in self.offline]"),
        "new": "        waiting = [node for node in self.mesh_pending if node not in self.offline]",
        "what": "devices waiting for their resync are taken in set order",
    },
]


def generate(tools: Path, extra: list, seed: int, label: str, timeout: int) -> str:
    """What `joint_diff.py` prints for one input under one hash seed."""
    proc = subprocess.run(
        [sys.executable, str(tools / "joint_diff.py"), "--no-build", *extra],
        cwd=ROOT,
        env=dict(os.environ, PYTHONHASHSEED=str(seed)),
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=timeout,
    )
    if proc.returncode != 0 or "[Traceback]" in proc.stdout:
        raise RuntimeError(f"PYTHONHASHSEED={seed}, {label}: the generator did not finish\n"
                           + "\n".join(proc.stdout.splitlines()[-12:]))
    return proc.stdout


def dump(tools: Path, entry: dict) -> list:
    """One input's trace text, generated under every hash seed."""
    label = entry["label"]
    return [generate(tools, entry["args"] + ["--dump-traces"], seed, label, 900)
            for seed in SEEDS]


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


def check(label: str, entry: dict, texts: list, must_differ: bool) -> bool:
    """Print the outcome; True when it is the expected one."""
    bad = differing(texts)
    lines = len(texts[0].split("\n")) - 1
    count = traces_in(texts[0])
    if not must_differ and count != entry["traces"]:
        print(f"[fail] {label}: {count} traces, not {entry['traces']} — keep this check "
              "pointed at every case", file=sys.stderr)
        return False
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
    print(f"[ok] {label}: {count} {'trace' if count == 1 else 'traces'}, {lines} lines, "
          f"identical under PYTHONHASHSEED={', '.join(map(str, SEEDS))}")
    return True


def fast_check() -> int:
    """The CI check: three inputs under five hash seeds, and the regression."""
    fast, *campaigns = SUITE
    current = [(entry["label"], dump(ROOT / "tools", entry)) for entry in SUITE]
    if not all(check("current generator: " + label, entry, texts, must_differ=False)
               for (label, texts), entry in zip(current, SUITE)):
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
                if check("fast layer, reverted: " + regression["name"], fast,
                         dump(tools, fast), must_differ=True):
                    caught += 1
            finally:
                path.write_text(original, encoding="utf-8")
            if not check("fast layer, restored: " + regression["name"], fast,
                         dump(tools, fast), must_differ=False):
                return 1
        print(f"[verdict] {caught}/{len(REGRESSIONS)} hash-order regressions caught; the "
              f"generator gives one trace per seed under {len(SEEDS)} hash seeds "
              f"({1 + len(campaigns)} inputs)")
        return 0 if caught == len(REGRESSIONS) else 1
    except RuntimeError as exc:
        print(f"[fail] {exc}", file=sys.stderr)
        return 2
    finally:
        shutil.rmtree(work, ignore_errors=True)


def layer_jobs(layer: str) -> list:
    """One job per fleet size of a layer: the arguments that generate exactly
    what `--layer <layer>` generates, taken from the generator's own table."""
    sys.path.insert(0, str(ROOT / "tools"))
    import joint_diff  # noqa: E402  — only its table is read here

    table = joint_diff.LAYERS[layer]
    jobs = []
    for nodes, steps, cases in table["cases"]:
        jobs.append({
            "label": f"{layer} layer, {nodes} replicas",
            "nodes": nodes, "cases": cases,
            "args": ["--nodes", str(nodes), "--steps", str(steps), "--cases", str(cases),
                     "--seed", str(joint_diff.DEFAULT_SEED),
                     "--campaigns", str(table["campaigns"]), "--trace-digests"],
        })
    return jobs


def digest_job(job: dict, seed: int) -> list:
    """(seed, lines, sha256) of every trace one job generates under one hash
    seed."""
    out = generate(ROOT / "tools", job["args"], seed, job["label"], 7_200)
    rows = []
    for line in out.split("\n"):
        if line.startswith("trace\t"):
            _nodes, _steps, case_seed, lines, digest = line.split("\t")[1:]
            rows.append((int(case_seed), int(lines), digest))
    if len(rows) != job["cases"]:
        raise RuntimeError(f"{job['label']}: {len(rows)} digests, expected {job['cases']}")
    return rows


def recorded_digests(directory: Path) -> dict:
    """(nodes, trace length, seed) -> trace_sha256 of every recorded case.

    Two things about the key.  The `steps` a JSON case carries is the length
    of the trace it produced, not the length that was asked for, so it is
    compared with the length the digest line reports.  And the layers share
    their seeds — the first medium trace of a fleet size has the same seed as
    its long trace — so the fleet size and the seed alone cannot tell them
    apart."""
    index = {}
    for path in sorted(directory.glob("*.json")):
        for case in json.loads(path.read_text(encoding="utf-8")):
            if case.get("trace_sha256"):
                index[(case["nodes"], case["steps"], case["seed"])] = case["trace_sha256"]
    return index


def deep_check(layers: list, recorded: str) -> int:
    """Every trace of the layers under two hash seeds, compared by digest."""
    jobs = [job for layer in layers for job in layer_jobs(layer)]
    try:
        # All at once: the long layer's traces are the slow ones.
        with ThreadPoolExecutor(max_workers=len(jobs) * len(DEEP_SEEDS)) as pool:
            runs = list(pool.map(lambda item: digest_job(*item),
                                 [(job, seed) for job in jobs for seed in DEEP_SEEDS]))
    except RuntimeError as exc:
        print(f"[fail] {exc}", file=sys.stderr)
        return 2
    known = recorded_digests(Path(recorded)) if recorded else {}
    ok = True
    for number, job in enumerate(jobs):
        first = runs[number * len(DEEP_SEEDS)]
        traces = len(first)
        lines = sum(row[1] for row in first)
        same = all(runs[number * len(DEEP_SEEDS) + index] == first
                   for index in range(1, len(DEEP_SEEDS)))
        seeds = ", ".join(map(str, DEEP_SEEDS))
        if not same:
            ok = False
            other = runs[number * len(DEEP_SEEDS) + 1]
            print(f"[fail] {job['label']}: the same seeds give different traces under "
                  f"PYTHONHASHSEED={seeds}", file=sys.stderr)
            continue
        if recorded:
            keys = [(job["nodes"], row[1], row[0]) for row in first]
            unrecorded = [key[2] for key in keys if key not in known]
            changed = [key[2] for key, row in zip(keys, first)
                       if known.get(key) not in (None, row[2])]
            if unrecorded or changed:
                ok = False
                print(f"[fail] {job['label']}: {len(changed)} of {traces} traces differ from "
                      f"the trace_sha256 recorded in {recorded} (seeds {changed}); "
                      f"{len(unrecorded)} traces have no record (seeds {unrecorded})",
                      file=sys.stderr)
                continue
            print(f"[ok] {job['label']}: {traces} traces, {lines} lines, identical under "
                  f"PYTHONHASHSEED={seeds}, and the recorded trace_sha256")
            continue
        print(f"[ok] {job['label']}: {traces} traces, {lines} lines, identical under "
              f"PYTHONHASHSEED={seeds}")
    if ok:
        print(f"[verdict] every trace of the {', '.join(layers)} layer(s) is the same in "
              f"another process" + (" and in the recorded runs" if recorded else ""))
    return 0 if ok else 1


def main() -> int:
    parser = argparse.ArgumentParser(
        description="One trace per seed in any process (G05).")
    parser.add_argument("--layers", nargs="*", default=[], metavar="LAYER",
                        help="also compare every trace of these layers (ci, medium, "
                             "long) across two hash seeds by digest; the long layer "
                             "takes about half an hour")
    parser.add_argument("--recorded", default="", metavar="DIR",
                        help="with --layers: every digest must also be the "
                             "trace_sha256 of the case recorded in DIR/*.json")
    args = parser.parse_args()
    unknown = [layer for layer in args.layers if layer not in ("ci", "medium", "long")]
    if unknown or (args.recorded and not args.layers):
        parser.error("--layers takes ci, medium and long; --recorded needs --layers")
    code = fast_check()
    if args.layers and code == 0:
        code = deep_check(args.layers, args.recorded)
    return code


if __name__ == "__main__":
    raise SystemExit(main())
