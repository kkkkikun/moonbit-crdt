#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""joint_progress.py — what a generated trajectory does while it is being
generated: writes, rollbacks, campaigns and the tombstones each replica
carries, sampled every N steps (model side only, no engine).

Two things the long layer depends on were found with it (G05): a trajectory
in which every device waits for a clock no device will raise, so that no
write happens any more; and the number of tombstones a fleet carries growing
with every delete under the independent compaction schedule.

Usage:
    python3 tools/joint_progress.py 3 24000 20267221 0
    python3 tools/joint_progress.py 5 24000 20266221 1 1500

Arguments: nodes, steps, seed, campaigns (0 or 1, as for joint_diff.py),
and optionally the sampling interval in steps (default 1000).
"""

from __future__ import annotations

import random
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import joint_diff  # noqa: E402


def main() -> int:
    if len(sys.argv) < 5:
        print(__doc__)
        return 2
    nodes, steps, seed, campaigns = (int(a) for a in sys.argv[1:5])
    every = int(sys.argv[5]) if len(sys.argv) > 5 else 1000
    generator = joint_diff.Generator(random.Random(seed), nodes, steps,
                                     campaigns)
    started = time.perf_counter()
    last = [-1]
    original = generator.update_offline

    def sample() -> None:
        tombstones = [len(generator.session(n).board.deleted)
                      for n in generator.m.order]
        live = [len([c for c in generator.session(n).board.cards
                     if c not in generator.session(n).board.deleted])
                for n in generator.m.order]
        print(f"step={generator.step:6d} t={time.perf_counter() - started:7.1f}s "
              f"creates={generator.stats['creates']} "
              f"deletes={generator.stats['deletes']} "
              f"rollbacks={generator.stats['rollbacks']} "
              f"skipped={generator.stats['rollback_skipped']} "
              f"campaigns={generator.stats['campaigns']} "
              f"tombstones={min(tombstones)}..{max(tombstones)} "
              f"live={min(live)}..{max(live)} lines={len(generator.lines)} "
              f"pending={len(generator.pending)}", flush=True)

    def update_offline() -> None:
        original()
        if generator.step - last[0] >= every:
            last[0] = generator.step
            sample()

    generator.update_offline = update_offline
    generator.run()
    sample()
    keys = ("local_ops", "creates", "deletes", "edits", "rollbacks",
            "rollback_skipped", "campaigns", "campaign_compactions",
            "import_compactions", "certified", "certify_refused",
            "compactions", "max_tombstones_any",
            "offline_periods", "convergence_phases")
    print(f"done: lines={len(generator.lines)} "
          f"wall={time.perf_counter() - started:.1f}s "
          + " ".join(f"{key}={generator.stats[key]}" for key in keys))
    return 0


if __name__ == "__main__":
    sys.exit(main())
