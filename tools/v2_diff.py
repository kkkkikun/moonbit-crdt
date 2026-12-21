#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v2_diff.py — seeded differential replay between the MoonBit engine and the
independent Python v2 model (`tools/reference_v2.py`).

For every case it generates a valid `moonboard-trace-v2` trace using the
Python model (including `expect-card` / `expect-dropped` checkpoints whose
expected values come from the model, never from the engine), replays it with
`moon run cmd/trace --`, and compares the complete output: certified barriers,
compaction reclamation counts, sync fallback reasons, dropped-edit counts and
final fields/views.  A mismatch is saved as the raw trace and shrunk to a
minimal trace that reproduces the same class of difference.

Usage:
    python3 tools/v2_diff.py --trace samples/trace_recovery_v2.txt
    python3 tools/v2_diff.py --cases 40 --seed 20261221 --max-events 60
    python3 tools/v2_diff.py --cases 12 --seed 20261221 --max-events 40
"""

from __future__ import annotations

import argparse
import os
import random
import shlex
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from reference_v2 import TraceMachine, replay_trace  # noqa: E402

NODES = ["A", "B", "C", "D"]
TITLES = ["Alpha", "Beta", "Door", "Rack"]
COLUMNS = ["todo", "doing", "done"]
TAGS = ["cold", "hot", "leak", "ok"]


def _moon_replay(moon_cmd: str, trace: str) -> str:
    proc = subprocess.run(
        shlex.split(moon_cmd) + [trace],
        capture_output=True,
        text=True,
        timeout=180,
    )
    if proc.returncode not in (0, 1) or not proc.stdout.strip():
        raise RuntimeError(
            f"moon replay failed ({proc.returncode}): "
            f"{(proc.stderr or proc.stdout).strip()[:2000]}"
        )
    return proc.stdout.rstrip("\n")


def _new_machine():
    machine = TraceMachine()
    return machine


def _apply(lines: list, machine: TraceMachine, line: str):
    trial = machine.clone()
    trial.index = len(lines)
    error = trial.apply_line(line)
    if error is not None:
        return None
    lines.append(line)
    return trial


def _visible_cards(machine: TraceMachine, node: str) -> list:
    session = machine.sessions.get(node)
    if session is None:
        return []
    return session.board.view()


def _add_checkpoints(rng: random.Random, lines: list,
                     machine: TraceMachine) -> TraceMachine:
    nodes = list(machine.order)
    if not nodes:
        return machine
    node = rng.choice(nodes)
    rows = _visible_cards(machine, node)
    if rows and rng.random() < 0.7:
        column, card_id, title, tags = rng.choice(rows)
        tag_text = ",".join(tags) if tags else "-"
        line = f"expect-card\t{node}\t{column}\t{card_id}\t{title}\t{tag_text}"
        trial = _apply(lines, machine, line)
        if trial is not None:
            machine = trial
    if rng.random() < 0.4:
        line = f"expect-dropped\t{node}\t{machine.sessions[node].reset_dropped}"
        trial = _apply(lines, machine, line)
        if trial is not None:
            machine = trial
    return machine


def generate_trace(rng: random.Random, max_events: int = 60) -> str:
    nodes = rng.sample(NODES, rng.randint(2, 4))
    lines = ["moonboard-trace-v2", "doc\tgen-v2"]
    machine = _new_machine()
    machine.index = 0
    machine.apply_line(lines[0])
    machine.index = 1
    machine.apply_line(lines[1])
    for node in nodes:
        line = f"start\t{node}\t{rng.randint(0, 2)}"
        machine.index = len(lines)
        error = machine.apply_line(line)
        assert error is None
        lines.append(line)

    steps = 0
    event_budget = max_events
    while steps < event_budget:
        roll = rng.random()
        node = rng.choice(nodes)
        rows = _visible_cards(machine, node)
        line = None
        if roll < 0.20 or not rows:
            line = (f"create\t{node}\t{rng.choice(TITLES)}\t"
                    f"{rng.choice(COLUMNS)}")
        elif roll < 0.36 and rows:
            column, card_id, _title, _tags = rng.choice(rows)
            verb = rng.choice(["rename", "move", "tag", "untag"])
            if verb == "rename":
                line = f"rename\t{node}\t{card_id}\t{rng.choice(TITLES)}"
            elif verb == "move":
                line = f"move\t{node}\t{card_id}\t{rng.choice(COLUMNS)}"
            elif verb == "tag":
                line = f"tag\t{node}\t{card_id}\t{rng.choice(TAGS)}"
            else:
                line = f"untag\t{node}\t{card_id}\t{rng.choice(TAGS)}"
        elif roll < 0.46 and rows:
            _column, card_id, _title, _tags = rng.choice(rows)
            line = f"delete\t{node}\t{card_id}"
        elif roll < 0.70 and len(nodes) >= 2:
            to, source = rng.sample(nodes, 2)
            line = f"sync\t{to}\t{source}"
        elif roll < 0.75 and len(nodes) >= 2:
            to, source = rng.sample(nodes, 2)
            line = f"deliver\t{to}\t{source}"
        elif roll < 0.80:
            line = f"restart\t{node}"
        elif roll < 0.90:
            # certify + compact: confirm every started node so the writer set
            # is closed; the model and engine both decide what is covered.
            members = " ".join([node] + [n for n in nodes if n != node])
            line = f"certify\t{node}\t{members}"
            trial = _apply(lines, machine, line)
            if trial is None:
                steps += 1
                continue
            machine = trial
            compact_line = f"compact\t{node}"
            trial = _apply(lines, machine, compact_line)
            if trial is not None:
                machine = trial
            steps += 1
            if rng.random() < 0.5:
                machine = _add_checkpoints(rng, lines, machine)
            continue
        else:
            # occasional legacy v1 snapshot delivery or sync
            if len(nodes) >= 2:
                to, source = rng.sample(nodes, 2)
                line = f"deliver\t{to}\t{source}"
            else:
                line = f"create\t{node}\t{rng.choice(TITLES)}\t{rng.choice(COLUMNS)}"
        trial = _apply(lines, machine, line)
        if trial is not None:
            machine = trial
        steps += 1
        if rng.random() < 0.30:
            machine = _add_checkpoints(rng, lines, machine)

    # Final convergence attempts and final checkpoints from the model.
    for _ in range(3):
        if len(nodes) < 2:
            break
        to, source = rng.sample(nodes, 2)
        line = f"sync\t{to}\t{source}"
        trial = _apply(lines, machine, line)
        if trial is not None:
            machine = trial
    for node in machine.order:
        for column, card_id, title, tags in _visible_cards(machine, node):
            tag_text = ",".join(tags) if tags else "-"
            line = (f"expect-card\t{node}\t{column}\t{card_id}\t"
                    f"{title}\t{tag_text}")
            trial = _apply(lines, machine, line)
            if trial is not None:
                machine = trial
        line = f"expect-dropped\t{node}\t{machine.sessions[node].reset_dropped}"
        trial = _apply(lines, machine, line)
        if trial is not None:
            machine = trial
    return "\n".join(lines)


def _line_diff_class(a: str, b: str) -> str:
    pa = a.split("\t")
    pb = b.split("\t")
    if a.startswith("error\t") or b.startswith("error\t"):
        ca = pa[2] if len(pa) > 2 and pa[0] == "error" else "none"
        cb = pb[2] if len(pb) > 2 and pb[0] == "error" else "none"
        return f"error:{ca}:{cb}"
    verb = pa[0] if pa[0] == pb[0] else "mixed"
    if verb == "sync":
        fa = {kv.split("=", 1)[0]: kv.split("=", 1)[1]
              for kv in pa[3:] if "=" in kv}
        fb = {kv.split("=", 1)[0]: kv.split("=", 1)[1]
              for kv in pb[3:] if "=" in kv}
        if pa[1:3] != pb[1:3]:
            return "sync:route"
        for key in sorted(set(fa) | set(fb)):
            if fa.get(key) != fb.get(key):
                return f"sync:{key}"
        return "sync:line"
    if verb == "compact":
        if pa[1:2] != pb[1:2]:
            return "compact:node"
        for key in ("tombstones", "log_entries"):
            va = [x for x in pa if x.startswith(key + "=")]
            vb = [x for x in pb if x.startswith(key + "=")]
            if va != vb:
                return f"compact:{key}"
        return "compact:line"
    if verb == "certify":
        return "certify:barrier"
    if verb in ("node",):
        return "node:clock"
    if verb == "view":
        return "view:header"
    if verb == "mixed":
        return f"line:{pa[0]}:{pb[0]}"
    return f"line:{verb}"


def diff_class(moon: str, ref: str):
    if moon == ref:
        return None
    ml = moon.split("\n")
    rl = ref.split("\n")
    for index in range(max(len(ml), len(rl))):
        a = ml[index] if index < len(ml) else "<missing>"
        b = rl[index] if index < len(rl) else "<missing>"
        if a == b:
            continue
        if a == "<missing>" or b == "<missing>":
            present = a if b == "<missing>" else b
            return "line:" + present.split("\t")[0]
        return _line_diff_class(a, b)
    return "unknown"


def _structural(line: str) -> bool:
    return line.startswith(("moonboard-trace-v2", "doc\t", "start\t"))


def shrink(trace: str, moon_cmd: str) -> str:
    """Greedily remove events while MoonBit and the model still differ in the
    same class (e.g. the same view/sync/compact field or error code)."""
    target = diff_class(_moon_replay(moon_cmd, trace), replay_trace(trace))
    lines = trace.split("\n")
    index = 0
    while index < len(lines):
        if _structural(lines[index]):
            index += 1
            continue
        candidate = lines[:index] + lines[index + 1:]
        text = "\n".join(candidate)
        try:
            moon = _moon_replay(moon_cmd, text)
            ref = replay_trace(text)
            if diff_class(moon, ref) == target:
                lines = candidate
                continue
        except RuntimeError:
            pass
        index += 1
    return "\n".join(lines)


def compare_trace(text: str, moon_cmd: str):
    moon = _moon_replay(moon_cmd, text)
    ref = replay_trace(text)
    return moon, ref, moon == ref


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cases", type=int, default=40)
    ap.add_argument("--seed", type=int, default=20261221)
    ap.add_argument("--max-events", type=int, default=60)
    ap.add_argument("--moon-cmd", default="moon run cmd/trace --")
    ap.add_argument("--trace", action="append", default=[],
                    help="compare one or more fixed trace files")
    ap.add_argument("--shrink", action="store_true",
                    help="also shrink fixed-trace mismatches")
    ap.add_argument("--save-dir", default="/tmp")
    ap.add_argument("--keep-going", action="store_true")
    args = ap.parse_args()

    failures = 0
    if args.trace:
        for path in args.trace:
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
            moon, ref, equal = compare_trace(text, args.moon_cmd)
            if equal:
                print(f"[ok] {path}: MoonBit and the Python v2 model agree")
                continue
            failures += 1
            raw_path = os.path.join(
                args.save_dir,
                "v2_trace_raw_" + os.path.basename(path),
            )
            with open(raw_path, "w", encoding="utf-8") as handle:
                handle.write(text)
            minimal = shrink(text, args.moon_cmd) if args.shrink else text
            min_path = os.path.join(
                args.save_dir,
                "v2_trace_min_" + os.path.basename(path),
            )
            with open(min_path, "w", encoding="utf-8") as handle:
                handle.write(minimal)
            print(f"[FAIL] {path} class={diff_class(moon, ref)}")
            print(f"  raw    : {raw_path}")
            print(f"  minimal: {min_path}")
            print("  moonbit:", moon)
            print("  python :", ref)
            if not args.keep_going:
                break
        if failures:
            print(f"[summary] {failures} mismatching trace(s)")
            return 1
        print(f"[ok] {len(args.trace)} fixed trace(s): MoonBit and the Python v2 model agree")
        return 0

    rng = random.Random(args.seed)
    for case in range(args.cases):
        text = generate_trace(rng, args.max_events)
        moon, ref, equal = compare_trace(text, args.moon_cmd)
        if equal:
            continue
        failures += 1
        target = diff_class(moon, ref)
        raw_path = os.path.join(
            args.save_dir, f"v2_trace_raw_seed{args.seed}_case{case}.txt")
        with open(raw_path, "w", encoding="utf-8") as handle:
            handle.write(text + "\n")
        minimal = shrink(text, args.moon_cmd)
        min_path = os.path.join(
            args.save_dir, f"v2_trace_min_seed{args.seed}_case{case}.txt")
        with open(min_path, "w", encoding="utf-8") as handle:
            handle.write(minimal + "\n")
        print(f"[FAIL] seed={args.seed} case={case} class={target}")
        print(f"  raw    : {raw_path}")
        print(f"  minimal: {min_path}")
        print("  moonbit:", moon)
        print("  python :", ref)
        print("  rerun  : python3 tools/v2_diff.py --seed "
              f"{args.seed} --cases {case + 1} --max-events {args.max_events}")
        if not args.keep_going:
            break
    if failures:
        print(f"[summary] {failures} mismatching case(s) (seed={args.seed})")
        return 1
    print(f"[ok] {args.cases} generated v2 traces (seed={args.seed}, "
          f"max_events={args.max_events}): MoonBit and the Python v2 model agree")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
