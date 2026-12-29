#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""reference_v2.py — independent Python model of the board session.

This is the second implementation for G03, extended for G05.  It replays the
`moonboard-trace-v2` format from the written contract (S3-1 RFC §4/§5/§8, G01
v2 delete metadata) and produces the same event log and final views as `moon
run cmd/trace --`; `JointMachine` at the bottom replays the joint-fault
format `moonboard-trace-v3` (G05) and matches `cmd/stress` byte for byte.  It
is deliberately separate from the MoonBit engine: it shares only the
reference CRDT primitives (`LWWRegister`, `ORSet`) with the v1 reference.

Modeled rules, implemented from the spec rather than transliterated:

* session identity, logical clock, local write history and per-writer
  progress (`seen`) with the trim floor;
* the lost range a record-only restore leaves (own operations up to the saved
  clock are in the board but not in the log; the gap test consults it before
  the floor; the change log carries an optional `lost` line) and the rule
  that the clock never stays below the own watermark (G05);
* operations of this writer handed back by a peer close the hole they leave
  in the log: they raise the own watermark and the floor (G05);
* host certification (`certify`): closed writer set, all members compaction
  capable, per-writer minimum applied progress;
* compaction (`compact`): local precondition, log trim, tombstone reclamation
  only when `barrier[delete_writer] >= delete_seq`, the source is known and
  the barrier covers the creation of the card as well (G05);
* v2 sync (`sync <to> <from>`): decision reason precedence, incremental change
  selection newest-per-card, fallback on no progress/regression/history gap,
  v2 delete metadata in change payloads, and the regression reset with delete
  wins and dropped-edit counting;
* legacy `deliver` via a v1 snapshot (no barrier, unknown tombstone source);
* `restart` through the local recovery record (identity and board survive,
  history and foreign progress do not; the clock is the larger of the saved
  clock and the board's hint, the own watermark is the saved clock);
* the joint-fault trace: several replicas in one trace, in-flight message
  slots that are delayed, duplicated, reordered or lost, graceful restarts,
  crashes, saves and rollbacks, backup export and import, the host deleting
  a save or a backup, trimming and forgetting, certification refusals, and
  the checkpoints the trace states.
"""

from __future__ import annotations

import copy
import re
from dataclasses import dataclass, field

from reference_crdt import INT64_MAX, LWWRegister, ORSet, is_count, sort_key

TRACE_VERSION = "moonboard-trace-v2"


def _fail(event: int, code: str) -> str:
    return f"error\t{event}\t{code}"


def _lww(node: str, key: str, value: str, wall: int) -> LWWRegister:
    return LWWRegister().set(node, key, value, wall, 0)


class Card:
    def __init__(self, title: LWWRegister, column: LWWRegister, tags: ORSet):
        self.title = title
        self.column = column
        self.tags = tags

    @staticmethod
    def new(node: str, title: str, column: str, wall: int) -> "Card":
        return Card(
            _lww(node, "title", title, wall),
            _lww(node, "column", column, wall),
            ORSet(),
        )

    def title_text(self) -> str:
        return self.title.get("title") or ""

    def column_text(self) -> str:
        return self.column.get("column") or ""

    def with_title(self, title: str, wall: int, node: str) -> "Card":
        return Card(self.title.set(node, "title", title, wall, 0),
                    self.column, self.tags)

    def with_column(self, column: str, wall: int, node: str) -> "Card":
        return Card(self.title, self.column.set(node, "column", column, wall, 0),
                    self.tags)

    def with_tag_added(self, node: str, tag: str) -> "Card":
        return Card(self.title, self.column, self.tags.add(node, tag))

    def with_tag_removed(self, tag: str) -> "Card":
        return Card(self.title, self.column, self.tags.remove(tag))

    @staticmethod
    def merge(a: "Card", b: "Card") -> "Card":
        return Card(a.title.merge(b.title), a.column.merge(b.column),
                    a.tags.merge(b.tags))

    def live_tags(self) -> list:
        return sorted(
            (elem for elem, dots in self.tags.elems.items() if dots),
            key=sort_key,
        )


@dataclass(frozen=True)
class Tombstone:
    writer: str = ""
    seq: int = 0

    def known(self) -> bool:
        return self.writer != "" and self.seq > 0


def tombstone_merge(a: Tombstone, b: Tombstone) -> Tombstone:
    if a.writer == "":
        return b
    if b.writer == "":
        return a
    if b.seq > a.seq:
        return b
    if a.seq > b.seq:
        return a
    if sort_key(b.writer) > sort_key(a.writer):
        return b
    return a


_CREATED_RE = re.compile(r"^([^@]+)@(-?\d+)$")


def card_created(card_id: str):
    match = _CREATED_RE.match(card_id)
    if not match or "@" in match.group(1):
        parts = card_id.split("@")
        if len(parts) != 2:
            return None
        writer, time_text = parts
        if not re.fullmatch(r"-?\d+", time_text):
            return None
        return writer, int(time_text)
    return match.group(1), int(match.group(2))


def covered_by_barrier(barrier: dict, writer: str, wall: int) -> bool:
    if writer not in barrier:
        return False
    return wall <= barrier[writer]


class Board:
    """Compaction-aware board state (S3-1 RFC §5/I1)."""

    def __init__(self, doc: str, hint: int = 0, cards: dict | None = None,
                 deleted: dict | None = None, compact: dict | None = None):
        self.doc = doc
        self.hint = hint
        self.cards = dict(cards or {})
        self.deleted = dict(deleted or {})
        self.compact = dict(compact or {})

    def clone(self) -> "Board":
        return Board(self.doc, self.hint, self.cards, self.deleted, self.compact)

    def card(self, card_id: str):
        return self.cards.get(card_id)

    def is_deleted(self, card_id: str) -> bool:
        return card_id in self.deleted

    def tombstone(self, card_id: str):
        return self.deleted.get(card_id)

    def with_card(self, card_id: str, card: Card) -> "Board":
        cards = dict(self.cards)
        cards[card_id] = card
        return Board(self.doc, self.hint, cards, self.deleted, self.compact)

    def with_tombstone(self, card_id: str, tomb: Tombstone) -> "Board":
        deleted = dict(self.deleted)
        deleted[card_id] = tomb
        return Board(self.doc, self.hint, self.cards, deleted, self.compact)

    def with_deleted(self, card_id: str) -> "Board":
        return self.with_tombstone(card_id, Tombstone())

    def with_deleted_by(self, card_id: str, writer: str, seq: int) -> "Board":
        return self.with_tombstone(card_id, Tombstone(writer, seq))

    def with_compact_barrier(self, barrier: dict) -> "Board":
        merged = dict(self.compact)
        for writer, seq in barrier.items():
            if writer not in merged or seq > merged[writer]:
                merged[writer] = seq
        return Board(self.doc, self.hint, self.cards, self.deleted, merged)

    def with_hint(self, hint: int) -> "Board":
        return Board(self.doc, hint, self.cards, self.deleted, self.compact)

    def known_writers(self) -> list:
        """Every writer provably present in this board (G07-4 / RFC §9 D5)."""
        found = set()

        def add(writer: str) -> None:
            if writer:
                found.add(writer)

        def add_dot(dot: str) -> None:
            pos = dot.rfind("#")
            if pos > 0 and is_count(dot[pos + 1:]):
                add(dot[:pos])

        for card_id, card in self.cards.items():
            created = card_created(card_id)
            if created is not None:
                add(created[0])
            for _k, ts in card.title.entries.items():
                add(ts[2])
            for _k, ts in card.column.entries.items():
                add(ts[2])
            for writer in card.tags.counters:
                add(writer)
            for dots in card.tags.elems.values():
                for dot in dots:
                    add_dot(dot)
            for dots in card.tags.seen.values():
                for dot in dots:
                    add_dot(dot)
        for card_id, tomb in self.deleted.items():
            created = card_created(card_id)
            if created is not None:
                add(created[0])
            add(tomb.writer)
        for writer in self.compact:
            add(writer)
        return sorted(found, key=sort_key)

    def merge(self, other: "Board") -> "Board":
        if self.doc != other.doc:
            return self
        cards = dict(self.cards)
        for card_id, card in other.cards.items():
            if card_id in cards:
                cards[card_id] = Card.merge(cards[card_id], card)
            else:
                created = card_created(card_id)
                stale = False
                if created is not None:
                    writer, wall = created
                    stale = (covered_by_barrier(self.compact, writer, wall)
                             and card_id not in self.deleted)
                if not stale:
                    cards[card_id] = card
        deleted = dict(self.deleted)
        for card_id, tomb in other.deleted.items():
            if card_id in deleted:
                deleted[card_id] = tombstone_merge(deleted[card_id], tomb)
            else:
                deleted[card_id] = tomb
        compact = dict(self.compact)
        for writer, seq in other.compact.items():
            if writer not in compact or seq > compact[writer]:
                compact[writer] = seq
        hint = max(self.hint, other.hint)
        return Board(self.doc, hint, cards, deleted, compact)

    def reclaim_tombstones(self, barrier: dict):
        deleted = dict(self.deleted)
        cards = dict(self.cards)
        reclaimed = 0
        for card_id, tomb in self.deleted.items():
            covered = barrier.get(tomb.writer, None)
            # The card's creation must be covered as well (G05): once the
            # tombstone is gone, the merge recognises a stale live copy only
            # by its creation time against the barrier.
            created = card_created(card_id)
            born_covered = (created is not None
                            and covered_by_barrier(barrier, created[0], created[1]))
            if (covered is not None and covered >= tomb.seq and tomb.seq > 0
                    and born_covered):
                deleted.pop(card_id, None)
                cards.pop(card_id, None)
                reclaimed += 1
        return Board(self.doc, self.hint, cards, deleted, self.compact), reclaimed

    def filtered_for_barrier(self, barrier: dict, snapshot: "Board"):
        board, _ = self.reclaim_tombstones(barrier)
        cards = dict(board.cards)
        dropped = []
        for card_id in list(board.cards):
            created = card_created(card_id)
            covered = False
            if created is not None:
                covered = covered_by_barrier(barrier, created[0], created[1])
            visible_there = card_id in snapshot.cards and not snapshot.is_deleted(card_id)
            if covered and not visible_there:
                cards.pop(card_id, None)
                dropped.append(card_id)
        return Board(board.doc, board.hint, cards, board.deleted, board.compact), dropped

    def v1_snapshot_view(self) -> "Board":
        """What a v1 snapshot carries: cards + ids only, no barrier or writers."""
        deleted = {card_id: Tombstone() for card_id in self.deleted}
        return Board(self.doc, self.hint, self.cards, deleted, {})

    def view(self) -> list:
        rows = []
        for card_id, card in self.cards.items():
            if self.is_deleted(card_id):
                continue
            rows.append((card.column_text(), card_id, card.title_text(),
                         card.live_tags()))
        rows.sort(key=lambda row: (sort_key(row[0]), sort_key(row[1])))
        return rows


@dataclass
class Change:
    seq: int
    card_id: str
    card: Card | None


@dataclass
class Reply:
    writer: str
    clock: int
    fallback: bool
    compact: dict = field(default_factory=dict)
    boards: list = field(default_factory=list)


class Session:
    def __init__(self, doc: str, writer: str, clock: int = 0):
        self.board = Board(doc)
        self.writer = writer
        self.clock = max(clock, self.board.hint)
        self.history: list[Change] = []
        self.seen: dict[str, int] = {}
        self.reset_dropped = 0
        self.history_floor = 0
        self.lost_through = 0

    # --- views / progress ------------------------------------------------
    def synced_through(self, writer: str) -> int:
        return self.seen.get(writer, 0)

    def progress_writers(self) -> list:
        return sorted(self.seen.keys(), key=sort_key)

    def advance_seen(self, writer: str, seq: int) -> None:
        if seq > self.seen.get(writer, 0):
            self.seen[writer] = seq
            # The clock never stays below the own watermark (G05): the saved
            # record carries the clock and a restore reads the watermark from it.
            if writer == self.writer and seq > self.clock:
                self.clock = seq

    def is_past_barrier(self, barrier: dict) -> bool:
        for writer, seq in barrier.items():
            if self.synced_through(writer) < seq:
                return False
        return True

    def raise_history_floor(self, floor: int) -> None:
        latest = self.synced_through(self.writer)
        bound = min(floor, latest)
        if bound > self.history_floor:
            self.history_floor = bound

    # --- local operations -------------------------------------------------
    def reserve_time(self) -> int | None:
        # The next time, or `None` when this writer has none left (G04-C):
        # at the largest Int64 the engine refuses the write and nothing
        # changes.
        base = max(self.clock, self.board.hint)
        if base >= INT64_MAX:
            return None
        nxt = base + 1
        self.clock = nxt
        self.board = self.board.with_hint(nxt)
        return nxt

    def remember_local(self, card_id: str, seq: int, card: Card | None) -> None:
        self.history.append(Change(seq, card_id, card))
        self.advance_seen(self.writer, seq)

    def record_card(self, card_id: str, seq: int) -> None:
        card = self.board.card(card_id)
        if card is not None:
            self.remember_local(card_id, seq, card)

    def create_card(self, title: str, column: str) -> str:
        time = self.reserve_time()
        if time is None:
            return ""
        card_id = f"{self.writer}@{time}"
        card = Card.new(self.writer, title, column, time)
        self.board = self.board.with_card(card_id, card)
        self.record_card(card_id, time)
        return card_id

    def rename_card(self, card_id: str, title: str) -> bool:
        if self.board.is_deleted(card_id):
            return False
        card = self.board.card(card_id)
        if card is None:
            return False
        time = self.reserve_time()
        if time is None:
            return False
        self.board = self.board.with_card(
            card_id, card.with_title(title, time, self.writer))
        self.record_card(card_id, time)
        return True

    def move_card(self, card_id: str, column: str) -> bool:
        if self.board.is_deleted(card_id):
            return False
        card = self.board.card(card_id)
        if card is None:
            return False
        time = self.reserve_time()
        if time is None:
            return False
        self.board = self.board.with_card(
            card_id, card.with_column(column, time, self.writer))
        self.record_card(card_id, time)
        return True

    def add_tag(self, card_id: str, tag: str) -> bool:
        if self.board.is_deleted(card_id):
            return False
        card = self.board.card(card_id)
        if card is None:
            return False
        time = self.reserve_time()
        if time is None:
            return False
        self.board = self.board.with_card(
            card_id, card.with_tag_added(self.writer, tag))
        self.record_card(card_id, time)
        return True

    def remove_tag(self, card_id: str, tag: str) -> bool:
        if self.board.is_deleted(card_id):
            return False
        card = self.board.card(card_id)
        if card is None:
            return False
        time = self.reserve_time()
        if time is None:
            return False
        self.board = self.board.with_card(
            card_id, card.with_tag_removed(tag))
        self.record_card(card_id, time)
        return True

    def delete_card(self, card_id: str) -> bool:
        if self.board.is_deleted(card_id):
            return True
        if self.board.card(card_id) is None:
            return False
        time = self.reserve_time()
        if time is None:
            return False
        self.board = self.board.with_deleted_by(card_id, self.writer, time)
        self.remember_local(card_id, time, None)
        return True

    # --- restart ----------------------------------------------------------
    def restart(self) -> None:
        # The engine's `Session::restore`: the clock is the larger of the
        # saved clock and the board's hint, the own watermark is the saved
        # clock, and own operations up to it may be missing from the log
        # (G05).  The engine keeps the clock at or above the own watermark,
        # so a watermark raised before the save survives the restore.
        saved = self.clock
        self.clock = max(saved, self.board.hint)
        self.history = []
        self.seen = {self.writer: saved}
        self.reset_dropped = 0
        self.history_floor = 0
        self.lost_through = saved

    # --- stored state (G05) ------------------------------------------------
    def stored(self) -> dict:
        """What a device keeps: board, clock, log (with its floor and its
        lost range), progress."""
        return {"board": copy.deepcopy(self.board), "clock": self.clock,
                "history": list(self.history), "seen": dict(self.seen),
                "history_floor": self.history_floor,
                "lost_through": self.lost_through}

    def crash_state(self) -> dict:
        """Only the local recovery record survived: no stored log."""
        return {"board": copy.deepcopy(self.board), "clock": self.clock,
                "history": None, "seen": {}, "history_floor": 0,
                "lost_through": 0}

    def rebuild(self, stored: dict) -> None:
        """The host rebuilds a session: record first, then the stored
        progress, then the stored change log with its floor (if any)."""
        self.board = copy.deepcopy(stored["board"])
        self.clock = stored["clock"]
        self.restart()
        for writer, seq in stored["seen"].items():
            self.advance_seen(writer, seq)
        if stored["history"] is not None:
            self.import_own_log(stored["history"], stored["history_floor"],
                                stored["lost_through"])

    def import_own_log(self, entries: list, floor: int, lost: int) -> None:
        # `export_history` writes the floor only once something was trimmed
        # and `lost` only for a session restored from its record alone, and
        # only entries within the clock are accepted.  A log that was empty
        # before the import makes the imported floor exact — with or without
        # entries; otherwise only a wider export that reaches the current
        # floor may lower it.
        had_entries = len(self.history) > 0
        merged = sorted(
            self.history + [c for c in entries if 0 < c.seq <= self.clock],
            key=lambda change: change.seq)
        self.history = merged
        newest = merged[-1].seq if merged else None
        if floor > 0 and floor <= self.clock:
            if not had_entries:
                self.history_floor = floor
            elif (newest is not None and floor < self.history_floor
                  and newest >= self.history_floor):
                self.history_floor = floor
        # The imported log is all there is: above its floor it is trusted,
        # minus the range it says it lost.  An empty log cannot be complete
        # while own operations exist above the floor: those are lost.
        if not had_entries:
            self.lost_through = lost
            own = self.synced_through(self.writer)
            if not merged and own > self.history_floor and own > self.lost_through:
                self.lost_through = own

    def trim_history(self, floor: int) -> int:
        kept = [change for change in self.history if change.seq > floor]
        dropped = len(self.history) - len(kept)
        self.history = kept
        self.raise_history_floor(floor)
        return dropped

    def forget_history(self) -> None:
        self.history = []
        self.raise_history_floor(self.synced_through(self.writer))

    def certify_faults(self, members: list):
        """`(ok, cause, writers)`: the refusal cause from the written rules in
        the engine's order of precedence, naming every writer that blocked
        certification, or the barrier when nothing did."""
        if not members:
            return False, "no-members", []
        blocking = next((cap for _w, cap, _a in members if cap != "v2"), None)
        if blocking is not None:
            return (False, "v1" if blocking == "v1" else "unknown",
                    sorted({w for w, cap, _a in members if cap == blocking},
                           key=sort_key))
        reported = {member[0] for member in members}
        known = list(self.progress_writers())
        for writer in self.board.known_writers():
            if writer not in known:
                known.append(writer)
        known.sort(key=sort_key)
        missing = sorted({writer for writer in known
                          if writer != self.writer and writer not in reported},
                         key=sort_key)
        if missing:
            return False, "no-confirmation", missing
        return True, self.certify(members), []

    # --- compaction -------------------------------------------------------
    def certify(self, members: list):
        if not members:
            return None
        for _writer, capability, _applied in members:
            if capability != "v2":
                return None
        known = list(self.progress_writers())
        for writer in self.board.known_writers():
            if writer not in known:
                known.append(writer)
        known.sort(key=sort_key)
        for writer in known:
            if writer != self.writer:
                if not any(report[0] == writer for report in members):
                    return None
        barrier = {}
        for writer in known:
            floor = self.synced_through(writer)
            for _mwriter, _cap, applied in members:
                applied_seq = applied.get(writer, 0)
                if applied_seq < floor:
                    floor = applied_seq
            if floor > 0:
                barrier[writer] = floor
        return barrier

    def compact(self, barrier: dict):
        for writer, seq in barrier.items():
            if self.synced_through(writer) < seq:
                return None
        own_floor = barrier.get(self.writer, 0)
        kept = [change for change in self.history if change.seq > own_floor]
        dropped_log = len(self.history) - len(kept)
        self.history = kept
        self.raise_history_floor(own_floor)
        board, reclaimed = self.board.reclaim_tombstones(barrier)
        self.board = board.with_compact_barrier(barrier)
        return reclaimed, dropped_log

    # --- v2 sync ----------------------------------------------------------
    def requester_below_barrier(self, haves: dict) -> bool:
        for writer, seq in self.board.compact.items():
            if haves.get(writer, 0) < seq:
                return True
        return False

    def history_has_gap(self, n: int) -> bool:
        # A session restored from its record alone has no log for its own
        # sequence numbers up to `lost_through`; a requester below that line
        # may be missing any of them, whatever a later reset, compaction or
        # trim did to the floor (G05).
        if self.lost_through > 0:
            if n < self.lost_through:
                return True
            if self.history_floor == 0:
                return False
        if self.history_floor > 0:
            return n < self.history_floor
        if not self.history:
            return True
        return self.history[0].seq > n + 1

    def sync_decision(self, haves: dict):
        n = haves.get(self.writer, 0)
        if n == 0:
            return "no-progress", True
        if self.requester_below_barrier(haves):
            return "regression", True
        if self.history_has_gap(n):
            return "history-gap", True
        return "incremental", False

    def answer_sync_v2(self, haves: dict) -> Reply:
        n = haves.get(self.writer, 0)
        fallback = n == 0 or self.history_has_gap(n)
        if not fallback:
            fallback = self.requester_below_barrier(haves)
        clock_header = self.board.hint
        if fallback:
            snapshot = Board(
                self.board.doc,
                self.board.hint,
                dict(self.board.cards),
                dict(self.board.deleted),
                dict(self.board.compact),
            )
            return Reply(self.writer, clock_header, True,
                         dict(self.board.compact), [snapshot])
        compact = {}
        if self.writer in self.board.compact:
            compact[self.writer] = self.board.compact[self.writer]
        return Reply(self.writer, clock_header, False, compact,
                     self._incremental(n, True))

    def answer_sync_v1(self, haves: dict) -> Reply:
        """The legacy reply: no barrier lines and no tombstone writers, and a
        regressed requester is not forced onto the snapshot path (G05)."""
        n = haves.get(self.writer, 0)
        fallback = n == 0 or self.history_has_gap(n)
        clock_header = self.board.hint
        if fallback:
            return Reply(self.writer, clock_header, True, {},
                         [self.board.v1_snapshot_view()])
        return Reply(self.writer, clock_header, False, {},
                     self._incremental(n, False))

    def _incremental(self, n: int, v2: bool) -> list:
        """One mini board per card the requester is missing: the newest
        retained change of the answerer above `n`, carrying the card's merged
        state and (v2 only) the deleting writer and sequence."""
        latest: dict[str, Change] = {}
        deleted_at: dict[str, int] = {}
        for change in reversed(self.history):
            if change.seq <= n:
                break
            if change.card is not None:
                if change.card_id not in latest:
                    latest[change.card_id] = change
            else:
                if change.card_id not in deleted_at:
                    deleted_at[change.card_id] = change.seq
        ids = list(latest.keys())
        for card_id in deleted_at:
            if card_id not in ids:
                ids.append(card_id)
        ids.sort(key=sort_key)
        boards = []
        for card_id in ids:
            deleted = self.board.is_deleted(card_id)
            card = self.board.card(card_id)
            if card is not None:
                card_seq = latest[card_id].seq if card_id in latest else 0
                delete_seq = deleted_at.get(card_id, 0)
                seq = max(card_seq, delete_seq)
                mini_deleted = {}
                if deleted:
                    mini_deleted[card_id] = self._tombstone(card_id, v2)
                boards.append(Board(self.board.doc, seq, {card_id: card},
                                    mini_deleted, {}))
            elif deleted:
                delete_seq = deleted_at.get(card_id, 0)
                mini_deleted = {card_id: self._tombstone(card_id, v2)}
                boards.append(Board(self.board.doc, delete_seq, {},
                                    mini_deleted, {}))
        return boards

    def _tombstone(self, card_id: str, v2: bool) -> Tombstone:
        tomb = self.board.tombstone(card_id) or Tombstone()
        if v2 and tomb.known():
            return tomb
        return Tombstone()

    def apply_sync_reply(self, reply: Reply, requester_progress=None) -> None:
        # `requester_progress` is unused by the engine contract; kept out so
        # the model only uses the reply payload and local state.
        watch = self.watch_reacquired(reply.boards)
        if reply.fallback and not self.is_past_barrier(reply.compact):
            self.reset_for_barrier(reply.compact, reply.boards[0])
        for board in reply.boards:
            self.board = self.board.merge(board)
        if reply.clock > self.clock:
            self.clock = reply.clock
        if reply.fallback:
            self.advance_seen(reply.writer, reply.clock)
        else:
            for board in reply.boards:
                self.advance_seen(reply.writer, board.hint)
        self.note_reacquired(watch)

    # --- operations of this writer handed back by a peer (G05) -------------
    def watch_reacquired(self, incoming: list):
        """What a merge may hand back: effects of this writer dated above its
        own watermark.  `None` unless an incoming board is dated above it;
        otherwise `(own watermark, candidate card ids, this writer's tag-dot
        count on each before the merge, ids with an incoming tombstone of
        this writer above the watermark)`."""
        own = self.synced_through(self.writer)
        if not any(board.hint > own for board in incoming):
            return None
        cards: list = []
        counts: dict = {}
        tombstones: list = []
        for board in incoming:
            for card_id, tomb in board.deleted.items():
                if tomb.writer == self.writer and tomb.seq > own:
                    tombstones.append(card_id)
            for card_id, card in board.cards.items():
                local = self.board.card(card_id)
                candidate = local is None
                for register, key in ((card.title, "title"),
                                      (card.column, "column")):
                    stamp = register.entries.get(key)
                    if (stamp is not None and stamp[2] == self.writer
                            and stamp[0] > own):
                        candidate = True
                before = 0
                if local is not None:
                    before = local.tags.counters.get(self.writer, 0)
                if card.tags.counters.get(self.writer, 0) > before:
                    candidate = True
                if candidate:
                    cards.append(card_id)
                    counts[card_id] = before
        return own, cards, counts, tombstones

    def note_reacquired(self, watch) -> None:
        """After the merge: an effect of this writer above the watermark that
        survived means the numbers up to it are gone for this replica."""
        if watch is None:
            return
        own, cards, counts, tombstones = watch
        newest = 0
        for card_id in tombstones:
            tomb = self.board.tombstone(card_id)
            if tomb is not None and tomb.writer == self.writer and tomb.seq > own:
                newest = max(newest, tomb.seq)
        for card_id in cards:
            card = self.board.card(card_id)
            if card is None:
                continue
            created = card_created(card_id)
            if created is not None and created[0] == self.writer and created[1] > own:
                newest = max(newest, created[1])
            for register, key in ((card.title, "title"), (card.column, "column")):
                stamp = register.entries.get(key)
                if stamp is not None and stamp[2] == self.writer and stamp[0] > own:
                    newest = max(newest, stamp[0])
            # Tag adds carry no sequence: the session clock, already raised
            # past the lost add, dates them.
            if card.tags.counters.get(self.writer, 0) > counts.get(card_id, 0):
                newest = max(newest, self.clock)
        if newest > own:
            self.advance_seen(self.writer, newest)
            self.raise_history_floor(newest)

    # --- regression reset -------------------------------------------------
    def reset_for_barrier(self, barrier: dict, snapshot: Board) -> None:
        filtered, dropped_ids = self.board.filtered_for_barrier(barrier, snapshot)
        own_floor = barrier.get(self.writer, 0)
        dropped_edits = 0
        for change in self.history:
            if (change.seq > own_floor
                    and change.card_id in dropped_ids
                    and change.card is not None):
                dropped_edits += 1
        self.reset_dropped += dropped_edits
        self.history = [c for c in self.history if c.seq > own_floor]
        self.raise_history_floor(own_floor)
        self.board = filtered.merge(snapshot)
        for writer, seq in barrier.items():
            self.advance_seen(writer, seq)

    # --- legacy v1 snapshot delivery --------------------------------------
    def receive_snapshot(self, text_board: Board) -> bool:
        remote = text_board
        if remote.doc != self.board.doc:
            return False
        watch = self.watch_reacquired([remote])
        barrier = remote.compact
        if not self.is_past_barrier(barrier):
            self.reset_for_barrier(barrier, remote)
            self.note_reacquired(watch)
            return True
        self.board = self.board.merge(remote)
        hint = self.board.hint
        if hint > self.clock:
            self.clock = hint
        self.note_reacquired(watch)
        return True


def barrier_text(barrier: dict) -> str:
    return " ".join(
        f"{writer}:{barrier[writer]}"
        for writer in sorted(barrier.keys(), key=sort_key)
    )


class TraceMachine:
    """Executes `moonboard-trace-v2` events on the independent model."""

    def __init__(self):
        self.doc = ""
        self.sessions: dict[str, Session] = {}
        self.order: list[str] = []
        self.last_barrier: dict[str, dict] = {}
        self.events: list[str] = []
        self.index = 0

    def clone(self) -> "TraceMachine":
        return copy.deepcopy(self)

    def apply_line(self, line: str):
        parts = line.split("\t")
        verb = parts[0]
        index = self.index
        if verb == "doc":
            if self.doc:
                return "duplicate-doc"
            if len(parts) != 2:
                return "bad-arity"
            self.doc = parts[1]
        elif verb == "start":
            if not self.doc:
                return "missing-doc"
            if len(parts) != 3:
                return "bad-arity"
            node = parts[1]
            if node in self.sessions:
                return "duplicate-node"
            if not is_count(parts[2]):
                return "bad-clock"
            self.sessions[node] = Session(self.doc, node, int(parts[2]))
            self.order.append(node)
        elif verb == "create":
            if len(parts) != 4:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if session.create_card(parts[2], parts[3]) == "":
                return "op-rejected"
        elif verb == "rename":
            if len(parts) != 4:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if not session.rename_card(parts[2], parts[3]):
                return "op-rejected"
        elif verb == "move":
            if len(parts) != 4:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if not session.move_card(parts[2], parts[3]):
                return "op-rejected"
        elif verb == "tag":
            if len(parts) != 4:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if not session.add_tag(parts[2], parts[3]):
                return "op-rejected"
        elif verb == "untag":
            if len(parts) != 4:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if not session.remove_tag(parts[2], parts[3]):
                return "op-rejected"
        elif verb == "delete":
            if len(parts) != 3:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if not session.delete_card(parts[2]):
                return "op-rejected"
        elif verb == "deliver":
            if len(parts) != 3:
                return "bad-arity"
            source = self.sessions.get(parts[2])
            target = self.sessions.get(parts[1])
            if source is None or target is None:
                return "unknown-node"
            if not target.receive_snapshot(source.board.v1_snapshot_view()):
                return "merge-rejected"
        elif verb == "restart":
            if len(parts) != 2:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            session.restart()
        elif verb == "certify":
            if len(parts) < 3:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            members = []
            for device_name in parts[2:]:
                device = self.sessions.get(device_name)
                if device is None:
                    return "unknown-node"
                applied = {
                    writer: device.synced_through(writer)
                    for writer in device.progress_writers()
                }
                members.append((device.writer, "v2", applied))
            barrier = session.certify(members)
            if barrier is None:
                return "certify-refused"
            self.last_barrier[parts[1]] = barrier
            self.events.append(
                f"certify\t{parts[1]}\t{barrier_text(barrier)}")
        elif verb == "compact":
            if len(parts) != 2:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            barrier = self.last_barrier.get(parts[1])
            if barrier is None:
                return "no-certification"
            result = session.compact(barrier)
            if result is None:
                return "compact-refused"
            tombstones, log_entries = result
            self.events.append(
                f"compact\t{parts[1]}\ttombstones={tombstones}"
                f"\tlog_entries={log_entries}")
        elif verb == "sync":
            if len(parts) != 3:
                return "bad-arity"
            to = self.sessions.get(parts[1])
            source = self.sessions.get(parts[2])
            if to is None or source is None:
                return "unknown-node"
            haves = dict(to.seen)
            reason, is_fallback = source.sync_decision(haves)
            reply = source.answer_sync_v2(haves)
            to.apply_sync_reply(reply)
            self.events.append(
                f"sync\t{parts[1]}\t{parts[2]}"
                f"\tfallback={'1' if is_fallback else '0'}"
                f"\treason={reason}"
                f"\tdropped={to.reset_dropped}"
                f"\tbarrier={barrier_text(source.board.compact)}")
        elif verb == "expect-card":
            if len(parts) != 6:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            expected_tags = "" if parts[5] == "-" else parts[5]
            found = None
            for column, card_id, title, tags in session.board.view():
                if card_id == parts[3]:
                    found = (column, card_id, title, ",".join(tags))
                    break
            if found is None:
                return "expect-card-missing"
            if (found[0] != parts[2] or found[2] != parts[4]
                    or found[3] != expected_tags):
                return "expect-card-mismatch"
        elif verb == "expect-dropped":
            if len(parts) != 3:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if not is_count(parts[2]):
                return "bad-count"
            if session.reset_dropped != int(parts[2]):
                return "expect-dropped-mismatch"
        else:
            return "unknown-op"
        self.index += 1
        return None

    def render(self) -> str:
        out = ["trace\tmoonboard-trace-v2", f"doc\t{self.doc}"]
        out.extend(self.events)
        for node in self.order:
            session = self.sessions[node]
            out.append(f"node\t{node}\t{session.clock}")
            out.append(f"view\t{node}")
            for column, card_id, title, tags in session.board.view():
                out.append(f"{column}\t{card_id}\t{title}\t{','.join(tags)}")
        return "\n".join(out)


def replay_trace(text: str) -> str:
    lines = [line.strip() for line in text.split("\n")]
    lines = [line for line in lines if line]
    if not lines or lines[0] != TRACE_VERSION:
        return _fail(0, "bad-header")
    machine = TraceMachine()
    for index in range(1, len(lines)):
        machine.index = index
        error = machine.apply_line(lines[index])
        if error is not None:
            return _fail(index, error)
    if not machine.doc:
        return _fail(0, "missing-doc")
    return machine.render()


# ---------------------------------------------------------------------------
# G05: the joint-fault trace (`moonboard-trace-v3`)
# ---------------------------------------------------------------------------

JOINT_VERSION = "moonboard-trace-v3"
JOINT_REQUEST, JOINT_REPLY, JOINT_SNAPSHOT = 0, 1, 2


class JointMachine:
    """Executes `moonboard-trace-v3` events on the independent model.

    A trace states every fault itself: a message sits in its slot until the
    trace answers, applies, duplicates or drops it, and the lifecycle verbs
    say exactly what a device persisted.  The event log and the final state
    are what `moon run cmd/stress -- --no-size <trace>` prints.  Messages are
    modeled as their meaning (a progress report, a `Reply`, a `Board`); the
    byte counts of the wire form are the engine's measurement, not a
    model-checked expectation.
    """

    def __init__(self):
        self.doc = ""
        self.sessions: dict[str, Session] = {}
        self.order: list[str] = []
        self.slots: dict[str, dict] = {}
        self.backups: dict[str, Board] = {}
        self.saves: dict[str, dict] = {}
        # The barrier each node's host certified last; a refused
        # certification, a restart, a crash or a rollback drops it.
        self.barriers: dict[str, dict] = {}
        self.events: list[str] = []
        self.index = 0

    def clone(self) -> "JointMachine":
        return copy.deepcopy(self)

    def visible(self, node: str) -> list:
        session = self.sessions.get(node)
        if session is None:
            return []
        return session.board.view()

    def _deliver(self, session: Session, fallback: bool, barrier: dict,
                 apply) -> str:
        """Applies a message and returns its `regressed` / `dropped` text."""
        regressed = fallback and not session.is_past_barrier(barrier)
        before = session.reset_dropped
        apply()
        return (f"regressed={1 if regressed else 0}"
                f"\tdropped={session.reset_dropped - before}")

    def apply_line(self, line: str):
        parts = line.split("\t")
        verb = parts[0]
        index = self.index
        if verb == "doc":
            if self.doc:
                return "duplicate-doc"
            if len(parts) != 2:
                return "bad-arity"
            self.doc = parts[1]
        elif verb == "start":
            if not self.doc:
                return "missing-doc"
            if len(parts) != 3:
                return "bad-arity"
            if parts[1] in self.sessions:
                return "duplicate-node"
            if not is_count(parts[2]):
                return "bad-clock"
            self.sessions[parts[1]] = Session(self.doc, parts[1], int(parts[2]))
            self.order.append(parts[1])
        elif verb == "create":
            if len(parts) != 4:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            card_id = session.create_card(parts[2], parts[3])
            if card_id == "":
                # G04-C: the writer has no number left; the engine logs the
                # write as refused, with the title where a card id would be.
                self.events.append(f"rejected\tcreate\t{parts[1]}\t{parts[2]}")
            else:
                self.events.append(f"create\t{parts[1]}\t{card_id}")
        elif verb in ("rename", "move", "tag", "untag"):
            if len(parts) != 4:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if verb == "rename":
                accepted = session.rename_card(parts[2], parts[3])
            elif verb == "move":
                accepted = session.move_card(parts[2], parts[3])
            elif verb == "tag":
                accepted = session.add_tag(parts[2], parts[3])
            else:
                accepted = session.remove_tag(parts[2], parts[3])
            if not accepted:
                self.events.append(f"rejected\t{verb}\t{parts[1]}\t{parts[2]}")
        elif verb == "delete":
            if len(parts) != 3:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if not session.delete_card(parts[2]):
                self.events.append(f"rejected\tdelete\t{parts[1]}\t{parts[2]}")
        elif verb == "pull":
            if len(parts) != 4:
                return "bad-arity"
            requester = self.sessions.get(parts[1])
            if requester is None or parts[2] not in self.sessions:
                return "unknown-node"
            if parts[3] in self.slots:
                return "slot-in-use"
            self.slots[parts[3]] = {
                "kind": JOINT_REQUEST, "to": parts[1], "from": parts[2],
                "haves": dict(requester.seen),
            }
        elif verb == "answer":
            if len(parts) not in (2, 3):
                return "bad-arity"
            version = parts[2] if len(parts) == 3 else "v2"
            if version not in ("v1", "v2"):
                return "bad-version"
            slot = self.slots.get(parts[1])
            if slot is None:
                return "unknown-slot"
            if slot["kind"] != JOINT_REQUEST:
                return "not-a-request"
            answerer = self.sessions.get(slot["from"])
            if answerer is None:
                return "unknown-node"
            reason, _fallback = answerer.sync_decision(slot["haves"])
            reply = (answerer.answer_sync_v2(slot["haves"]) if version == "v2"
                     else answerer.answer_sync_v1(slot["haves"]))
            changes = 0 if reply.fallback else len(reply.boards)
            self.events.append(
                f"answer\t{parts[1]}\t{slot['to']}\t{slot['from']}"
                f"\tv={2 if version == 'v2' else 1}"
                f"\tfallback={1 if reply.fallback else 0}\treason={reason}"
                f"\tchanges={changes}")
            self.slots[parts[1]] = {"kind": JOINT_REPLY, "to": slot["to"],
                                    "from": slot["from"], "reply": reply}
        elif verb == "push":
            if len(parts) not in (3, 4):
                return "bad-arity"
            version = parts[3] if len(parts) == 4 else "v2"
            if version not in ("v1", "v2"):
                return "bad-version"
            sender = self.sessions.get(parts[1])
            if sender is None:
                return "unknown-node"
            if parts[2] in self.slots:
                return "slot-in-use"
            board = copy.deepcopy(sender.board)
            if version == "v1":
                board = board.v1_snapshot_view()
            self.events.append(
                f"push\t{parts[2]}\t{parts[1]}\tv={2 if version == 'v2' else 1}")
            self.slots[parts[2]] = {"kind": JOINT_SNAPSHOT, "to": "",
                                    "from": parts[1], "board": board}
        elif verb == "apply":
            if len(parts) != 3:
                return "bad-arity"
            slot = self.slots.get(parts[2])
            if slot is None:
                return "unknown-slot"
            if slot["kind"] == JOINT_REQUEST:
                return "not-deliverable"
            if slot["kind"] == JOINT_REPLY and slot["to"] != parts[1]:
                return "wrong-destination"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if slot["kind"] == JOINT_REPLY:
                reply = slot["reply"]
                fallback = reply.fallback
                outcome = self._deliver(
                    session, fallback, reply.compact,
                    lambda: session.apply_sync_reply(reply))
            else:
                board = slot["board"]
                fallback = True
                outcome = self._deliver(
                    session, True, board.compact,
                    lambda: session.receive_snapshot(board))
            self.events.append(
                f"apply\t{parts[2]}\t{parts[1]}\tfallback={1 if fallback else 0}"
                f"\t{outcome}")
            # Delivered: the slot is emptied (a duplicate delivery is a `dup`
            # beforehand), so only in-flight messages are kept.
            del self.slots[parts[2]]
        elif verb == "drop":
            if len(parts) != 2:
                return "bad-arity"
            if parts[1] not in self.slots:
                return "unknown-slot"
            del self.slots[parts[1]]
            self.events.append(f"drop\t{parts[1]}")
        elif verb == "dup":
            if len(parts) != 3:
                return "bad-arity"
            if parts[1] not in self.slots:
                return "unknown-slot"
            if parts[2] in self.slots:
                return "slot-in-use"
            self.slots[parts[2]] = self.slots[parts[1]]
            self.events.append(f"dup\t{parts[1]}\t{parts[2]}")
        elif verb in ("restart", "crash"):
            if len(parts) != 2:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            session.rebuild(session.stored() if verb == "restart"
                            else session.crash_state())
            self.barriers.pop(parts[1], None)
            self.events.append(f"{verb}\t{parts[1]}")
        elif verb == "backup":
            if len(parts) != 3:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if parts[2] in self.backups:
                return "duplicate-name"
            self.backups[parts[2]] = copy.deepcopy(session.board)
            self.events.append(f"backup\t{parts[1]}\t{parts[2]}")
        elif verb == "import":
            if len(parts) != 3:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if parts[2] not in self.backups:
                return "unknown-backup"
            board = self.backups[parts[2]]
            outcome = self._deliver(
                session, True, board.compact,
                lambda: session.receive_snapshot(board))
            self.events.append(f"import\t{parts[1]}\t{parts[2]}\t{outcome}")
        elif verb == "save":
            if len(parts) != 3:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            if parts[2] in self.saves:
                return "duplicate-name"
            self.saves[parts[2]] = session.stored()
            self.events.append(f"save\t{parts[1]}\t{parts[2]}")
        elif verb == "rollback":
            if len(parts) != 3:
                return "bad-arity"
            if parts[1] not in self.sessions:
                return "unknown-node"
            if parts[2] not in self.saves:
                return "unknown-save"
            self.sessions[parts[1]].rebuild(self.saves[parts[2]])
            self.barriers.pop(parts[1], None)
            self.events.append(f"rollback\t{parts[1]}\t{parts[2]}")
        elif verb == "drop-save":
            if len(parts) != 3:
                return "bad-arity"
            if parts[1] not in self.sessions:
                return "unknown-node"
            if parts[2] not in self.saves:
                return "unknown-save"
            del self.saves[parts[2]]
            self.events.append(f"drop-save\t{parts[1]}\t{parts[2]}")
        elif verb == "drop-backup":
            if len(parts) != 2:
                return "bad-arity"
            if parts[1] not in self.backups:
                return "unknown-backup"
            del self.backups[parts[1]]
            self.events.append(f"drop-backup\t{parts[1]}")
        elif verb == "trim":
            if len(parts) != 3:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None or not is_count(parts[2]):
                return "unknown-node" if session is None else "bad-floor"
            self.events.append(
                f"trim\t{parts[1]}\tdropped={session.trim_history(int(parts[2]))}")
        elif verb == "forget":
            if len(parts) != 2:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            session.forget_history()
            self.events.append(f"forget\t{parts[1]}")
        elif verb == "certify":
            if len(parts) < 2:
                return "bad-arity"
            node = parts[1]
            session = self.sessions.get(node)
            if session is None:
                return "unknown-node"
            members = []
            for spec in parts[2:]:
                name, _, tag = spec.partition("@")
                if tag not in ("", "v2", "v1", "unknown"):
                    return "bad-capability"
                device = self.sessions.get(name)
                if device is None:
                    return "unknown-node"
                members.append((device.writer, tag or "v2", {
                    writer: device.synced_through(writer)
                    for writer in device.progress_writers()}))
            authorized, outcome, writers = session.certify_faults(members)
            if authorized:
                self.barriers[node] = outcome
                self.events.append(
                    f"certify\t{node}\tok=1\t{barrier_text(outcome) or '-'}")
            else:
                self.barriers.pop(node, None)
                self.events.append(
                    f"certify\t{node}\tok=0\t{outcome}\t{' '.join(writers)}")
        elif verb == "compact":
            if len(parts) != 2:
                return "bad-arity"
            node = parts[1]
            session = self.sessions.get(node)
            if session is None:
                return "unknown-node"
            barrier = self.barriers.get(node)
            if barrier is None:
                self.events.append(f"compact\t{node}\tok=0\tno-certification")
            else:
                result = session.compact(barrier)
                if result is None:
                    self.events.append(f"compact\t{node}\tok=0\trefused")
                else:
                    tombstones, log_entries = result
                    self.events.append(
                        f"compact\t{node}\tok=1\ttombstones={tombstones}"
                        f"\tlog_entries={log_entries}")
        elif verb == "expect-card":
            if len(parts) != 6:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            card = session.board.card(parts[3])
            if card is None or session.board.is_deleted(parts[3]):
                return "expect-card-missing"
            if (card.column_text() != parts[2] or card.title_text() != parts[4]
                    or ",".join(card.live_tags()) != ("" if parts[5] == "-" else parts[5])):
                return "expect-card-mismatch"
        elif verb == "expect-gone":
            if len(parts) != 3:
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            card = session.board.card(parts[2])
            if card is not None and not session.board.is_deleted(parts[2]):
                return "expect-gone-visible"
        elif verb == "expect-converged":
            if len(parts) < 3:
                return "bad-arity"
            if any(node not in self.sessions for node in parts[1:]):
                return "unknown-node"
            views = [self.visible(node) for node in parts[1:]]
            if any(view != views[0] for view in views[1:]):
                return "not-converged"
        elif verb in ("expect-dropped", "expect-clock", "expect-history",
                      "expect-tombstones", "expect-progress"):
            if len(parts) != (4 if verb == "expect-progress" else 3):
                return "bad-arity"
            session = self.sessions.get(parts[1])
            if session is None:
                return "unknown-node"
            expected = parts[3] if verb == "expect-progress" else parts[2]
            if not is_count(expected):
                return "bad-count"
            if verb == "expect-dropped":
                actual = session.reset_dropped
            elif verb == "expect-clock":
                actual = session.clock
            elif verb == "expect-history":
                actual = len(session.history)
            elif verb == "expect-tombstones":
                actual = len(session.board.deleted)
            else:
                actual = session.synced_through(parts[2])
            if actual != int(expected):
                return verb + "-mismatch"
        else:
            return "unknown-op"
        self.index += 1
        return None

    def render(self) -> str:
        out = [f"trace\t{JOINT_VERSION}", f"doc\t{self.doc}"]
        out.extend(self.events)
        for node in self.order:
            session = self.sessions[node]
            out.append(f"node\t{node}\t{session.clock}")
            barrier = barrier_text(session.board.compact) or "-"
            out.append(
                f"state\t{node}\thistory={len(session.history)}"
                f"\ttombstones={len(session.board.deleted)}"
                f"\tbarrier={barrier}")
            progress = " ".join(
                f"{writer}:{session.synced_through(writer)}"
                for writer in session.progress_writers())
            out.append(f"progress\t{node}\t{progress}")
            out.append(f"view\t{node}")
            for column, card_id, title, tags in session.board.view():
                out.append(f"{column}\t{card_id}\t{title}\t{','.join(tags)}")
        return "\n".join(out)


def replay_joint(text: str) -> str:
    lines = [line.strip() for line in text.split("\n")]
    lines = [line for line in lines if line]
    if not lines or lines[0] != JOINT_VERSION:
        return _fail(0, "bad-header")
    machine = JointMachine()
    for index in range(1, len(lines)):
        machine.index = index
        error = machine.apply_line(lines[index])
        if error is not None:
            return _fail(index, error)
    if not machine.doc:
        return _fail(0, "missing-doc")
    return machine.render()
