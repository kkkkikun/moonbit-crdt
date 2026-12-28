#!/usr/bin/env python3
"""joint_sweep.py — the model-only sweep of the joint generator (G05).

The generator (`tools/joint_diff.py`) walks the independent model and asserts
three business invariants on every step.  This tool runs it — the model
only, no engine — for many seeds and reports every trajectory that broke an
invariant, and how many local writes each trajectory still makes: a
trajectory in which every device waits for a clock nobody raises (the
generator stall of G05) shows up as a low minimum.

The recorded sweep (`evidence/g05/generator_sweep.log`) is 58 trajectories:
the independent compaction schedule at the medium layer's length for every
fleet size, and the campaign schedule at 20,000 steps.

Usage:
    python3 tools/joint_sweep.py
    python3 tools/joint_sweep.py --nodes 5 --steps 4000 --cases 16 --campaigns 0

One `[sweep]` line per group of trajectories, the groups run side by side.
Exit 1 when a trajectory broke an invariant.
"""

from __future__ import annotations

import argparse
import random
import sys
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import joint_diff  # noqa: E402

# (nodes, steps, cases, campaigns): the seeds are the layer's, so the first
# eight 4,000-step trajectories of each fleet size are the medium layer's.
RECORDED = [(nodes, 4000, 16, 0) for nodes in (3, 5, 10)] + [
    (3, 20000, 4, 1), (5, 20000, 3, 1), (10, 20000, 3, 1)]


def sweep(spec: tuple) -> str:
    """One group: every `[FAIL]` line, then the group's `[sweep]` line."""
    nodes, steps, cases, campaigns, base = spec
    started = time.perf_counter()
    failures: list[str] = []
    writes: list[int] = []
    for case in range(cases):
        seed = base + nodes * 1000 + case
        generator = joint_diff.Generator(random.Random(seed), nodes, steps, campaigns)
        try:
            generator.run()
        except joint_diff.InvariantViolation as exc:
            failures.append(f"[FAIL] nodes={nodes} steps={steps} seed={seed}: {exc}")
        writes.append(generator.stats["local_ops"])
    low = base + nodes * 1000
    line = (f"[sweep] nodes={nodes} steps={steps} campaigns={campaigns} "
            f"seeds {low}..{low + cases - 1}: "
            f"{cases - len(failures)}/{cases} kept the invariants, "
            f"local writes per trajectory min {min(writes)} max {max(writes)}, "
            f"{time.perf_counter() - started:.0f} s")
    return "\n".join(failures + [line])


def main() -> int:
    parser = argparse.ArgumentParser(description="Model-only sweep of the joint generator.")
    parser.add_argument("--nodes", type=int, default=None)
    parser.add_argument("--steps", type=int, default=None)
    parser.add_argument("--cases", type=int, default=16)
    parser.add_argument("--seed", type=int, default=joint_diff.DEFAULT_SEED,
                        help="the base seed; a trajectory's seed is base + nodes*1000 + case")
    parser.add_argument("--campaigns", type=int, default=None,
                        help="0 or 1 (default: 1 from "
                             f"{joint_diff.CAMPAIGN_FROM_STEPS} steps on, else 0)")
    args = parser.parse_args()
    if (args.nodes is None) != (args.steps is None):
        parser.error("--nodes and --steps go together")
    if args.nodes is not None:
        campaigns = (args.campaigns if args.campaigns is not None
                     else int(args.steps >= joint_diff.CAMPAIGN_FROM_STEPS))
        specs = [(args.nodes, args.steps, args.cases, campaigns, args.seed)]
    elif args.campaigns is not None:
        parser.error("--campaigns needs --nodes and --steps")
    else:
        specs = [(nodes, steps, cases, campaigns, args.seed)
                 for nodes, steps, cases, campaigns in RECORDED]
    with ProcessPoolExecutor(max_workers=len(specs)) as pool:
        blocks = list(pool.map(sweep, specs))
    print("\n".join(blocks))
    failed = sum(block.count("[FAIL]") for block in blocks)
    trajectories = sum(spec[2] for spec in specs)
    print(f"[verdict] {trajectories - failed}/{trajectories} trajectories kept the invariants")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
