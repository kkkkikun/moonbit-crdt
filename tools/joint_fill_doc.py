#!/usr/bin/env python3
"""joint_fill_doc.py — the result tables of docs/G05_JOINT_RELIABILITY.md are
generated from the evidence, never typed (G05).

Seven tables of the document come from here: for each layer (fast, medium,
long) a measurement table with the columns the document discusses — the full
27 columns are in evidence/g05/summary.md, written by tools/joint_summary.py
— and the recovery time per event class; and the tombstone cost table of
§9, copied from evidence/g05/tombstone_growth.txt (tools/joint_growth.sh).

    python3 tools/joint_fill_doc.py           # rewrite the seven tables
    python3 tools/joint_fill_doc.py --check   # exit 1 when a table differs
    python3 tools/joint_fill_doc.py --print   # write the seven tables to stdout

The consistency gate (tools/check_consistency.py) runs the check, so JSON
regenerated without the document following fails CI.  A table is found by
its header and by the file names in its rows: a measurement table starts
with "| file | cases | steps |", a recovery table with "| file | restart |
crash |", the cost table with "| replicas | steps | schedule |"; the layers
are told apart by "ci.json", "medium.json" and "long_n" in the rows.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import joint_summary  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent

# (the file name prefix that marks a table's layer, JSON files, per fleet
# size or over all cases)
LAYERS = [
    ("ci.json", ["ci.json"], True),
    ("medium.json", ["medium.json"], True),
    ("long_n", ["long_n3.json", "long_n5.json", "long_n10.json"], False),
]

# The columns of the measurement tables, by the names joint_summary.py uses.
DOC_COLUMNS = [
    "cases", "steps", "engine s", "engine ms/step", "engine peak MB", "model+gen s",
    "exchanges", "fallback / incremental", "regressed applies", "lost / dup",
    "restarts / crashes", "rollbacks", "imports (+device)",
    "compactions (cert. refused)", "campaigns (devices compacted)",
    "tombstones reclaimed", "convergence phases", "peak tombstones (any node)",
    "peak cards (any node)", "snapshot MB", "reply MB",
]

HEADS = {"measure": "| file | cases | steps |",
         "recovery": "| file | restart | crash |",
         "growth": "| replicas | steps | schedule |"}
ORDER = [(kind, token) for token, _files, _by_nodes in LAYERS
         for kind in ("measure", "recovery")] + [("growth", "")]
LAYER_NAME = {"ci.json": "fast", "medium.json": "medium", "long_n": "long"}


def blocks(lines: list) -> list:
    """(start, end) of every run of table lines."""
    out, start = [], None
    for index, line in enumerate(lines):
        if line.startswith("|"):
            if start is None:
                start = index
        elif start is not None:
            out.append((start, index))
            start = None
    if start is not None:
        out.append((start, len(lines)))
    return out


def measurement(entries: list) -> list:
    formatters = dict(joint_summary.COLUMNS)
    rows = ["| file | " + " | ".join(DOC_COLUMNS) + " |",
            "|---|" + "---|" * len(DOC_COLUMNS)]
    for label, stats in entries:
        cells = []
        for name in DOC_COLUMNS:
            try:
                cells.append(formatters[name](stats))
            except (KeyError, ZeroDivisionError, ValueError):
                cells.append("-")
        rows.append(f"| {label} | " + " | ".join(cells) + " |")
    return rows


def recovery(entries: list) -> list:
    classes = joint_summary.RECOVERY_CLASSES
    rows = ["| file | " + " | ".join(classes) + " |", "|---|" + "---|" * len(classes)]
    for label, stats in entries:
        cells = []
        for klass in classes:
            if stats.get(f"{klass}_count"):
                cells.append(f"{stats[klass + '_mean_us']:,.0f} / "
                             f"{stats[klass + '_max_us']:,.0f} "
                             f"[{joint_summary.n(stats[klass + '_count'])}]")
            else:
                cells.append("-")
        rows.append(f"| {label} | " + " | ".join(cells) + " |")
    return rows


def generated(evidence: Path) -> dict:
    """The seven tables as they should be: {(kind, token): lines}."""
    out = {}
    for token, names, by_nodes in LAYERS:
        entries = []
        for name in names:
            for label, stats in joint_summary.rows(evidence / name, by_nodes):
                entries.append((f"{name} {label}" if label != "all" else name, stats))
        out[("measure", token)] = measurement(entries)
        out[("recovery", token)] = recovery(entries)
    growth = (evidence / "tombstone_growth.txt").read_text(encoding="utf-8").split("\n")
    tables = blocks(growth)
    if len(tables) != 1:
        raise SystemExit(f"evidence/g05/tombstone_growth.txt has {len(tables)} tables, "
                         "expected one — run bash tools/joint_growth.sh")
    out[("growth", "")] = growth[tables[0][0]:tables[0][1]]
    return out


def classify(block: list):
    for kind, head in HEADS.items():
        if block[0].startswith(head):
            break
    else:
        return None
    if kind == "growth":
        return kind, ""
    for token, _names, _by_nodes in LAYERS:
        if any(token in row for row in block[2:]):
            return kind, token
    return None


def located(doc: list) -> tuple:
    """([(start, end, key)], stray table starts): every result table of the
    document with the key of the table that belongs there."""
    found, stray = [], []
    for start, end in blocks(doc):
        key = classify(doc[start:end])
        if key is None:
            if doc[start].startswith(tuple(HEADS.values())):
                stray.append(doc[start][:60])
            continue
        found.append((start, end, key))
    return found, stray


def name(key: tuple) -> str:
    kind, token = key
    if kind == "growth":
        return "tombstone cost table"
    return f"{kind} table of the {LAYER_NAME[token]} layer"


def problems(root: Path = ROOT) -> list:
    try:
        doc = (root / "docs" / "G05_JOINT_RELIABILITY.md").read_text(
            encoding="utf-8").split("\n")
        tables = generated(root / "evidence" / "g05")
    except (OSError, SystemExit, ValueError, KeyError) as exc:
        return [f"docs/G05_JOINT_RELIABILITY.md: the tables cannot be generated from "
                f"evidence/g05 ({exc})"]
    found, stray = located(doc)
    out = [f"docs/G05_JOINT_RELIABILITY.md: a result table the filler does not know "
           f"(no layer in its rows): {head}" for head in stray]
    seen = {}
    for start, end, key in found:
        if key in seen:
            out.append(f"docs/G05_JOINT_RELIABILITY.md: the {name(key)} appears twice "
                       f"(lines {seen[key] + 1} and {start + 1})")
        seen[key] = start
        if key in tables and doc[start:end] != tables[key]:
            out.append(f"docs/G05_JOINT_RELIABILITY.md line {start + 1}: the {name(key)} "
                       "is not what the evidence says — run python3 tools/joint_fill_doc.py")
    for key in ORDER:
        if key not in seen:
            out.append(f"docs/G05_JOINT_RELIABILITY.md: the {name(key)} is missing")
    return out


def refill(root: Path = ROOT) -> int:
    path = root / "docs" / "G05_JOINT_RELIABILITY.md"
    doc = path.read_text(encoding="utf-8").split("\n")
    tables = generated(root / "evidence" / "g05")
    found, stray = located(doc)
    keys = [key for _s, _e, key in found]
    if stray or sorted(keys) != sorted(ORDER):
        print("docs/G05_JOINT_RELIABILITY.md does not have the seven result tables where "
              "the filler expects them (a measurement and a recovery table per layer, "
              "then the tombstone cost table):", file=sys.stderr)
        for head in stray:
            print(f"  - unknown result table: {head}", file=sys.stderr)
        print("  - found: " + (", ".join(name(key) for key in keys) or "none"),
              file=sys.stderr)
        return 2
    for start, end, key in sorted(found, reverse=True):
        doc[start:end] = tables[key]
    path.write_text("\n".join(doc), encoding="utf-8")
    print(f"tables refilled: {len(found)}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Fill or check the result tables of docs/G05_JOINT_RELIABILITY.md.")
    parser.add_argument("--check", action="store_true",
                        help="exit 1 when a table differs from the evidence")
    parser.add_argument("--print", action="store_true", dest="show",
                        help="write the seven tables to stdout")
    parser.add_argument("--root", default=str(ROOT), help=argparse.SUPPRESS)
    args = parser.parse_args()
    root = Path(args.root)
    if args.show:
        for key in ORDER:
            print("\n".join(generated(root / "evidence" / "g05")[key]))
            print()
        return 0
    if args.check:
        found = problems(root)
        for line in found:
            print(line, file=sys.stderr)
        if not found:
            print("[ok] the seven result tables of docs/G05_JOINT_RELIABILITY.md are "
                  "the evidence's")
        return 1 if found else 0
    return refill(root)


if __name__ == "__main__":
    raise SystemExit(main())
