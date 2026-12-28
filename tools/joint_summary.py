#!/usr/bin/env python3
"""joint_summary.py — the measurements of one or more `joint_diff.py --json`
files as Markdown tables (G05).

Usage:
    python3 tools/joint_summary.py evidence/g05/ci.json
    python3 tools/joint_summary.py evidence/g05/medium.json --by-nodes
    python3 tools/joint_summary.py evidence/g05/long_n3.json evidence/g05/long_n5.json

Every figure is summed or maximised over the cases of the file (or over the
cases of one fleet size with `--by-nodes`): cases, steps, engine and model
wall time, the engine's peak resident set, message counts and bytes,
lifecycle events, final history and tombstone counts, and — in the second
table — the recovery time per class (mean over all events of the class in
microseconds, and the longest single event).
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

RECOVERY_CLASSES = ("restart", "crash", "rollback", "import", "save", "backup")
SUMS = [
    "steps", "exchanges", "answered", "delivered", "lost", "duplicated",
    "fallback_answers", "incremental_answers", "answers_no-progress",
    "answers_regression", "answers_history-gap", "regressed_applies",
    "restarts", "crashes", "rollbacks", "saves", "saves_dropped",
    "ghost_saves_dropped", "backups",
    "backups_dropped", "stale_backups_dropped", "imports", "device_imports",
    "certified", "certify_refused", "compactions", "tombstones_reclaimed",
    "campaigns", "campaign_compactions", "import_compactions",
    "trims", "forgets", "offline_periods", "convergence_phases",
    "creates", "deletes", "edits", "rejected_ops",
    "request_bytes", "reply_bytes", "fallback_bytes", "snapshot_bytes",
    "backup_bytes", "engine_wall_measured", "generate_wall", "model_wall",
]
# `max_tombstones_any` and `max_cards_any` are counted on the model at every
# step (the largest board any replica carried at any moment);
# `max_tombstones_per_node` comes from the engine's final `state` lines.
MAXES = [
    "maxrss", "max_history_per_node", "max_tombstones_per_node",
    "max_tombstones_any", "max_cards_any",
    "final_history", "final_tombstones",
]


def total(cases: list) -> dict:
    out = {"cases": len(cases),
           "failed": sum(1 for case in cases if not case.get("ok"))}
    for key in SUMS:
        out[key] = sum(case.get(key, 0) for case in cases)
    for key in MAXES:
        out[key] = max((case.get(key, 0) for case in cases), default=0)
    for klass in RECOVERY_CLASSES:
        count = sum(case.get(f"time_{klass}_count", 0) for case in cases)
        if count:
            out[f"{klass}_count"] = count
            out[f"{klass}_mean_us"] = (
                sum(case.get(f"time_{klass}_total_ms", 0) for case in cases)
                * 1000 / count)
            out[f"{klass}_max_us"] = max(case.get(f"time_{klass}_max_us", 0)
                                         for case in cases)
    return out


def rows(path: Path, by_nodes: bool) -> list:
    cases = json.loads(path.read_text(encoding="utf-8"))
    if not by_nodes:
        return [("all", total(cases))]
    out = []
    for nodes in sorted({case["nodes"] for case in cases}):
        out.append((f"{nodes} replicas",
                    total([case for case in cases if case["nodes"] == nodes])))
    return out


def n(value: float) -> str:
    return f"{value:,.0f}"


COLUMNS = [
    ("cases", lambda s: f"{s['cases']} ({s['failed']} failed)"),
    ("steps", lambda s: n(s["steps"])),
    ("engine s", lambda s: f"{s['engine_wall_measured']:,.1f}"),
    ("engine ms/step", lambda s: f"{s['engine_wall_measured'] * 1000 / s['steps']:.3f}"),
    ("engine peak MB", lambda s: f"{s['maxrss'] / 1024:.1f}"),
    ("model+gen s", lambda s: f"{s['generate_wall'] + s['model_wall']:,.1f}"),
    ("exchanges", lambda s: n(s["exchanges"])),
    ("fallback / incremental", lambda s: f"{n(s['fallback_answers'])} / {n(s['incremental_answers'])}"),
    ("regressed applies", lambda s: n(s["regressed_applies"])),
    ("lost / dup", lambda s: f"{n(s['lost'])} / {n(s['duplicated'])}"),
    ("restarts / crashes", lambda s: f"{n(s['restarts'])} / {n(s['crashes'])}"),
    ("rollbacks", lambda s: n(s["rollbacks"])),
    ("saves (dropped)", lambda s: f"{n(s['saves'])} ({n(s['saves_dropped'] + s['ghost_saves_dropped'])})"),
    ("backups (dropped)", lambda s: f"{n(s['backups'])} ({n(s['backups_dropped'])})"),
    ("imports (+device)", lambda s: f"{n(s['imports'])} (+{s['device_imports']})"),
    ("compactions (cert. refused)", lambda s: f"{n(s['compactions'])} ({n(s['certify_refused'])})"),
    ("campaigns (devices compacted)", lambda s: f"{n(s['campaigns'])} ({n(s['campaign_compactions'] + s['import_compactions'])})"),
    ("tombstones reclaimed", lambda s: n(s["tombstones_reclaimed"])),
    ("trims / forgets", lambda s: f"{n(s['trims'])} / {n(s['forgets'])}"),
    ("offline periods", lambda s: n(s["offline_periods"])),
    ("convergence phases", lambda s: n(s["convergence_phases"])),
    ("max history / node", lambda s: n(s["max_history_per_node"])),
    ("final tombstones / node", lambda s: n(s["max_tombstones_per_node"])),
    ("peak tombstones (any node)", lambda s: n(s["max_tombstones_any"])),
    ("peak cards (any node)", lambda s: n(s["max_cards_any"])),
    ("snapshot MB", lambda s: f"{(s['fallback_bytes'] + s['snapshot_bytes']) / 1e6:,.1f}"),
    ("reply MB", lambda s: f"{s['reply_bytes'] / 1e6:,.2f}"),
    ("backup MB", lambda s: f"{s['backup_bytes'] / 1e6:,.2f}"),
]


def table(entries: list, title: str) -> None:
    print(f"\n{title}\n")
    print("| file | " + " | ".join(name for name, _fmt in COLUMNS) + " |")
    print("|---|" + "---|" * len(COLUMNS))
    for label, stats in entries:
        cells = []
        for _name, fmt in COLUMNS:
            try:
                cells.append(fmt(stats))
            except (KeyError, ZeroDivisionError, ValueError):
                cells.append("-")
        print(f"| {label} | " + " | ".join(cells) + " |")


def recovery(entries: list) -> None:
    print("\nRecovery time per event class (engine wall, µs): mean / longest"
          " [events]\n")
    print("| file | " + " | ".join(RECOVERY_CLASSES) + " |")
    print("|---|" + "---|" * len(RECOVERY_CLASSES))
    for label, stats in entries:
        cells = []
        for klass in RECOVERY_CLASSES:
            if stats.get(f"{klass}_count"):
                cells.append(f"{stats[klass + '_mean_us']:,.0f} / "
                             f"{stats[klass + '_max_us']:,.0f} [{n(stats[klass + '_count'])}]")
            else:
                cells.append("-")
        print(f"| {label} | " + " | ".join(cells) + " |")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("json", nargs="+")
    parser.add_argument("--by-nodes", action="store_true")
    args = parser.parse_args()
    entries = []
    for name in args.json:
        for label, stats in rows(Path(name), args.by_nodes):
            entries.append((f"{Path(name).name} {label}", stats))
    table(entries, "Joint-fault layer measurements")
    recovery(entries)
    return 0


if __name__ == "__main__":
    sys.exit(main())
