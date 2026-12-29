#!/usr/bin/env python3
"""Independent-model self-check for F01 / F02 / G01 counterexamples.

These assertions exercise `tools/reference_v2.py` directly (no MoonBit
process) to pin the expected results the differential harness relies on:
certification refusal cases (missing member, unknown capability, stale
member), tombstones with unknown source, G01 A/B delete reclamation, and the
F01 old-backup restore with delete-wins drop counting.

Usage: python3 tools/v2_model_selftest.py
"""

from __future__ import annotations

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from reference_v2 import Session, replay_trace  # noqa: E402


def sync_to(to: Session, source: Session):
    haves = dict(to.seen)
    reason, fallback = source.sync_decision(haves)
    reply = source.answer_sync_v2(haves)
    to.apply_sync_reply(reply)
    return reason, fallback


def pair(a: Session, b: Session):
    sync_to(a, b)
    sync_to(b, a)


def confirm(session: Session, capability: str = "v2"):
    applied = {
        writer: session.synced_through(writer)
        for writer in session.progress_writers()
    }
    return (session.writer, capability, applied)


def check(condition: bool, message: str):
    if not condition:
        raise AssertionError(message)


def check_f01():
    doc = "f01-model"
    a = Session(doc, "A")
    b = Session(doc, "B")
    c = Session(doc, "C")
    x = a.create_card("X", "todo")
    pair(a, b)
    pair(a, c)
    y = b.create_card("Y", "todo")
    pair(a, b)
    pair(b, c)
    w = c.create_card("W", "todo")
    pair(a, c)
    pair(b, c)
    backup = c.board.v1_snapshot_view()
    backup_clock = c.clock
    backup_progress = {
        writer: c.synced_through(writer) for writer in c.progress_writers()
    }
    check(a.delete_card(x), "delete X")
    pair(a, b)
    pair(a, c)
    # Missing member C refuses certification.
    missing = a.certify([confirm(a), confirm(b)])
    check(missing is None, "F01 missing C must refuse certification")
    # Unknown adapter capability refuses.
    unknown = a.certify([
        confirm(a), confirm(b),
        (c.writer, "unknown", {w: c.synced_through(w)
                              for w in c.progress_writers()}),
    ])
    check(unknown is None, "F01 unknown capability must refuse")
    # Stale C report authorizes a lower barrier that does not cover the delete.
    stale = a.certify([
        confirm(a), confirm(b),
        ("C", "v2", backup_progress),
    ])
    check(stale is not None, "F01 stale member still authorizes a barrier")
    check(stale.get("A", 0) < a.clock,
          "F01 stale barrier must be below the delete")
    a_compact_barrier = a.certify([confirm(a), confirm(b), confirm(c)])
    check(a_compact_barrier is not None, "F01 full certification")
    reclaimed, log_entries = a.compact(a_compact_barrier)
    check(reclaimed == 1, f"F01 expected 1 reclaimed, got {reclaimed}")
    check(log_entries == 2, f"F01 expected log_entries 2, got {log_entries}")
    check(not a.board.is_deleted(x), "F01 X tombstone should be reclaimed")
    # Old backup restored on a new identity D.
    d = Session(doc, "D")
    d.receive_snapshot(backup)
    check(d.clock == backup_clock,
          f"F01 backup clock {d.clock} != {backup_clock}")
    check(a.move_card(y, "done"), "F01 move Y")
    check(d.rename_card(x, "X2"), "F01 rename X2")
    check(d.rename_card(y, "Y2"), "F01 rename Y2")
    reason, fallback = sync_to(d, a)
    check(reason == "no-progress" and fallback, "F01 first exchange fallback")
    check(d.reset_dropped == 1, f"F01 dropped {d.reset_dropped} != 1")
    check(d.board.view() == [
        ("done", y, "Y2", []),
        ("todo", w, "W", []),
    ], f"F01 D view {d.board.view()}")
    reason2, fallback2 = sync_to(d, a)
    check(reason2 == "incremental" and not fallback2,
          f"F01 second exchange incremental, got {reason2}")
    check(d.reset_dropped == 1, "F01 dropped stays 1")
    check(not any(row[1] == x for row in d.board.view()),
          "F01 X must not resurrect")
    # A stale C confirmation leaves the tombstone in place.
    a2 = Session(doc, "A")
    b2 = Session(doc, "B")
    c2 = Session(doc, "C")
    x2 = a2.create_card("X", "todo")
    pair(a2, b2)
    pair(a2, c2)
    y2 = b2.create_card("Y", "todo")
    pair(a2, b2)
    pair(b2, c2)
    c2.create_card("W", "todo")
    pair(a2, c2)
    pair(b2, c2)
    backup_progress2 = {
        writer: c2.synced_through(writer) for writer in c2.progress_writers()
    }
    a2.delete_card(x2)
    pair(a2, b2)
    pair(a2, c2)
    stale_barrier = a2.certify([
        confirm(a2), confirm(b2), ("C", "v2", backup_progress2),
    ])
    check(stale_barrier is not None, "F01 stale certify")
    reclaimed_stale, _ = a2.compact(stale_barrier)
    check(reclaimed_stale == 0,
          f"F01 stale barrier must reclaim 0, got {reclaimed_stale}")
    check(a2.board.is_deleted(x2), "F01 stale barrier keeps tombstone")
    check(not any(row[1] == x2 for row in a2.board.view()),
          "F01 X stays hidden")


def check_g01():
    doc = "g01-model"
    a = Session(doc, "A")
    b = Session(doc, "B")
    c = Session(doc, "C")
    x = a.create_card("X", "todo")
    pair(a, b)
    pair(a, c)
    y = b.create_card("Y", "todo")
    pair(a, b)
    pair(b, c)
    z = c.create_card("Z", "todo")
    pair(a, c)
    pair(b, c)
    a.delete_card(x)
    b.delete_card(y)
    pair(a, b)
    pair(a, c)
    pair(b, c)
    check(a.board.tombstone(y).known() and b.board.tombstone(x).known(),
          "G01 v2 delete metadata must reach the peer")
    barrier = a.certify([confirm(a), confirm(b), confirm(c)])
    check(barrier is not None, "G01 certify A")
    reclaimed, _ = a.compact(barrier)
    check(reclaimed == 2, f"G01 A should reclaim 2 tombstones, got {reclaimed}")
    check(a.board.view() == [("todo", z, "Z", [])],
          f"G01 A view {a.board.view()}")
    barrier_b = b.certify([confirm(a), confirm(b), confirm(c)])
    check(barrier_b is not None, "G01 certify B")
    reclaimed_b, _ = b.compact(barrier_b)
    check(reclaimed_b == 2,
          f"G01 B should reclaim 2 tombstones, got {reclaimed_b}")
    # A tombstone that arrived via a v1 snapshot has unknown source and is
    # never reclaimable, even after its own writer compacts.  Under G07-4 (D5)
    # E's board provably contains C's card Z, so certifying without C refuses.
    e = Session(doc, "E")
    e.receive_snapshot(a.board.v1_snapshot_view())
    w = e.create_card("W", "todo")
    check(e.certify([confirm(e)]) is None,
          "G07-4 certify E without C must refuse")
    c_report = ("C", "v2", {"C": c.synced_through("C"), "E": e.clock})
    barrier_e = e.certify([confirm(e), c_report])
    check(barrier_e is not None, "G01 certify E with C")
    reclaimed_e, log_e = e.compact(barrier_e)
    check(reclaimed_e == 0,
          f"G01 unknown-source tombstones reclaim must be 0, got {reclaimed_e}")
    check(log_e == 1, f"G01 E log_entries expected 1, got {log_e}")
    check(w in e.board.cards, "G01 E own card remains")
    # F02 fixed sample replay agrees with the model's expected event lines.
    sample = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "samples", "trace_recovery_v2.txt",
    )
    out = replay_trace(open(sample, encoding="utf-8").read())
    check("sync\tR\tA\tfallback=1\treason=regression\tdropped=1"
          in out, "F02 regression reset counted")
    check("done\tB@2\tY2\t" in out and "A@1" not in out,
          "F02 Y2/done survives and X2 is gone")


def main() -> int:
    check_f01()
    check_g01()
    print("[ok] v2 model selftest: F01 refusals/backup, G01 metadata/reclaim, F02 sample")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
