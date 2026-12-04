#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""trace_diff.py — fixed-seed differential replay of application traces.

Three implementations are compared on one `moonboard-trace-v1` artefact:

* the browser demo downloads the trace it produced (`--trace FILE`);
* `moon run cmd/trace -- <trace>` replays it through the public MoonBit
  `Session` API (the same code the UI uses);
* `tools/reference_board.py` replays it from the format contract with the
  independent Python primitives.

With no `--trace`, the tool generates multi-replica traces from a fixed seed,
compares every one, and on a mismatch shrinks the event list (keeping the
header, `doc` and `start` lines) to a minimal reproduction.  It then prints
the seed, the minimal trace and the exact rerun command.

Usage
-----
    python3 tools/trace_diff.py --cases 200 --seed 20261124
    python3 tools/trace_diff.py --trace samples/trace_v1.txt
    python3 tools/trace_diff.py --moon-cmd "moon run cmd/trace --"
"""

from __future__ import annotations

import argparse
import os
import random
import shlex
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from reference_board import replay_trace  # noqa: E402

NODES = ["A", "B", "node-2", "node-10"]
TITLES = ["T1", "T2", "Card 1", "Card 2", "x y"]
COLUMNS = ["todo", "doing", "done"]
TAGS = ["red", "blue", "urgent"]


def _moon_replay(moon_cmd: str, trace: str) -> str:
    proc = subprocess.run(
        shlex.split(moon_cmd) + [trace], capture_output=True, text=True
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"moon replay failed ({proc.returncode}): {proc.stderr.strip()[:2000]}"
        )
    return proc.stdout.rstrip("\n")


def generate_trace(rng: random.Random) -> str:
    """Build a valid trace: targets are cards the acting replica has seen."""
    nodes = rng.sample(NODES, rng.randint(2, 3))
    lines = ["moonboard-trace-v1", "doc\tgen"]
    known: dict[str, set] = {}
    all_ids: set = set()
    for node in nodes:
        lines.append(f"start\t{node}\t{rng.randint(0, 2)}")
        known[node] = set()

    def try_append(line: str) -> bool:
        lines.append(line)
        if replay_trace("\n".join(lines)).startswith("error"):
            lines.pop()
            return False
        return True

    events = rng.randint(8, 22)
    for _ in range(events):
        roll = rng.random()
        if roll < 0.30 or not all_ids:
            node = rng.choice(nodes)
            title = rng.choice(TITLES)
            column = rng.choice(COLUMNS)
            if not try_append(f"create\t{node}\t{title}\t{column}"):
                continue
            # The id is writer@time and the time depends on the replica's
            # clock/hint history, so ask the reference model for the id
            # rather than duplicating the rule in the generator.
            out = replay_trace("\n".join(lines))
            made = [line.split("\t")[1] for line in out.split("\n")
                    if "\t" in line and "@" in line]
            for card_id in made:
                if card_id not in all_ids:
                    all_ids.add(card_id)
                    known[node].add(card_id)
        elif roll < 0.55 and len(nodes) >= 2:
            source, target = rng.sample(nodes, 2)
            if try_append(f"deliver\t{target}\t{source}"):
                known[target] |= known[source]
        elif roll < 0.62:
            node = rng.choice(nodes)
            if known[node]:
                card_id = rng.choice(sorted(known[node]))
                if try_append(f"delete\t{node}\t{card_id}"):
                    all_ids.discard(card_id)
                    for peer in known:
                        known[peer].discard(card_id)
        elif roll < 0.68:
            try_append(f"restart\t{rng.choice(nodes)}")
        else:
            node = rng.choice(nodes)
            live = sorted(known[node])
            if not live:
                continue
            card_id = rng.choice(live)
            verb = rng.choice(["rename", "move", "tag", "untag"])
            if verb == "rename":
                try_append(f"rename\t{node}\t{card_id}\t{rng.choice(TITLES)}")
            elif verb == "move":
                try_append(f"move\t{node}\t{card_id}\t{rng.choice(COLUMNS)}")
            elif verb == "tag":
                try_append(f"tag\t{node}\t{card_id}\t{rng.choice(TAGS)}")
            else:
                try_append(f"untag\t{node}\t{card_id}\t{rng.choice(TAGS)}")

    for _ in range(2):
        if len(nodes) >= 2:
            source, target = rng.sample(nodes, 2)
            lines.append(f"deliver\t{target}\t{source}")
            known[target] |= known[source]
    return "\n".join(lines)


def _structural(line: str) -> bool:
    return line.startswith(("moonboard-trace-v1", "doc\t", "start\t"))


def shrink(trace: str, moon_cmd: str) -> str:
    """Remove non-structural events while the two sides still disagree."""
    lines = trace.split("\n")
    index = 0
    while index < len(lines):
        if _structural(lines[index]):
            index += 1
            continue
        candidate = lines[:index] + lines[index + 1:]
        text = "\n".join(candidate)
        try:
            if _moon_replay(moon_cmd, text) != replay_trace(text):
                lines = candidate
                continue
        except RuntimeError:
            pass
        index += 1
    return "\n".join(lines)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cases", type=int, default=200)
    ap.add_argument("--seed", type=int, default=20261124)
    ap.add_argument("--moon-cmd", default="moon run cmd/trace --")
    ap.add_argument("--trace", help="compare one downloaded trace file")
    ap.add_argument("--keep-going", action="store_true")
    args = ap.parse_args()

    if args.trace:
        with open(args.trace, encoding="utf-8") as handle:
            text = handle.read()
        moon = _moon_replay(args.moon_cmd, text)
        ref = replay_trace(text)
        if moon == ref:
            print(f"[ok] {args.trace}: MoonBit and the Python reference agree")
            return 0
        print(f"[FAIL] {args.trace}")
        print("  moonbit:", moon)
        print("  python :", ref)
        return 1

    rng = random.Random(args.seed)
    failures = 0
    for case in range(args.cases):
        text = generate_trace(rng)
        moon = _moon_replay(args.moon_cmd, text)
        ref = replay_trace(text)
        if moon == ref:
            continue
        failures += 1
        minimal = shrink(text, args.moon_cmd)
        path = f"/tmp/trace_min_seed{args.seed}_case{case}.txt"
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(minimal + "\n")
        print(f"[FAIL] seed={args.seed} case={case}")
        print("  trace  :", repr(text))
        print("  moonbit:", moon)
        print("  python :", ref)
        print("  minimal:", repr(minimal))
        print(f"  rerun  : python3 tools/trace_diff.py --seed {args.seed} "
              f"--cases {case + 1}")
        print(f"  file   : python3 tools/trace_diff.py --trace {path}")
        if not args.keep_going:
            break

    if failures:
        print(f"[summary] {failures} mismatching case(s) (seed={args.seed})")
        return 1
    print(f"[ok] {args.cases} generated traces (seed={args.seed}): "
          "MoonBit and the Python reference agree")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
