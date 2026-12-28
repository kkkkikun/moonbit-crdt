#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""reference_board.py — independent replay of a `moonboard-trace-v1` trace.

This is the third implementation compared by `tools/trace_diff.py`:

* the browser demo downloads the trace it ran,
* `moon run cmd/trace` replays it through the public MoonBit `Session` API,
* this file replays it from the written format contract using the reference
  CRDT primitives in `tools/reference_crdt.py` (an OR-Set with a causal
  context, a total-order LWW register, and a board written from the spec).

The board/session rules are implemented here directly — the MoonBit trace
engine is *not* transliterated.  The shared artefact is the text format and
the rendered view; a disagreement is a real semantic difference.

Usage
-----
    python3 tools/reference_board.py --trace samples/trace_v1.txt
    python3 tools/reference_board.py "$(cat samples/trace_v1.txt)"
"""

from __future__ import annotations

import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from reference_crdt import INT64_MAX, LWWRegister, ORSet, is_count, sort_key  # noqa: E402

TRACE_VERSION = "moonboard-trace-v1"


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
        return Card(_lww(node, "title", title, wall),
                    _lww(node, "column", column, wall), ORSet())

    def merge(self, other: "Card") -> "Card":
        return Card(self.title.merge(other.title),
                    self.column.merge(other.column),
                    self.tags.merge(other.tags))


class Board:
    def __init__(self, doc: str, cards: dict | None = None,
                 deleted: set | None = None, hint: int = 0):
        self.doc = doc
        self.cards = dict(cards or {})
        self.deleted = set(deleted or ())
        self.hint = hint

    def merge(self, other: "Board") -> "Board":
        if self.doc != other.doc:
            raise ValueError("wrong-document")
        cards = dict(self.cards)
        for card_id, card in other.cards.items():
            if card_id in cards:
                cards[card_id] = cards[card_id].merge(card)
            else:
                cards[card_id] = card
        return Board(self.doc, cards, self.deleted | other.deleted,
                     max(self.hint, other.hint))

    def view(self) -> list:
        rows = []
        for card_id, card in self.cards.items():
            if card_id in self.deleted:
                continue
            rows.append((card.column.get("column") or "",
                         card_id,
                         card.title.get("title") or "",
                         sorted(
                             (elem for elem, dots in card.tags.elems.items() if dots),
                             key=sort_key,
                         )))
        rows.sort(key=lambda row: (sort_key(row[0]), sort_key(row[1])))
        return rows


class Session:
    def __init__(self, doc: str, node: str, clock: int = 0):
        self.board = Board(doc)
        self.node = node
        self.clock = max(clock, self.board.hint)

    def reserve(self) -> int | None:
        # The next time, or `None` when this writer has none left (G04-C):
        # at the largest Int64 the engine refuses the write and nothing
        # changes.
        base = max(self.clock, self.board.hint)
        if base >= INT64_MAX:
            return None
        nxt = base + 1
        self.clock = nxt
        self.board.hint = nxt
        return nxt

    def card(self, card_id: str) -> Card | None:
        if card_id in self.board.deleted:
            return None
        return self.board.cards.get(card_id)

    def _replace(self, card_id: str, card: Card) -> None:
        # A merged board shares immutable cards with the peer; a local write
        # must copy the mapping and store a new Card instead of mutating the
        # shared object (the MoonBit side is immutable for the same reason).
        cards = dict(self.board.cards)
        cards[card_id] = card
        self.board.cards = cards

    def create(self, title: str, column: str) -> bool:
        time = self.reserve()
        if time is None:
            return False
        card_id = f"{self.node}@{time}"
        self._replace(card_id, Card.new(self.node, title, column, time))
        return True

    def rename(self, card_id: str, title: str) -> bool:
        card = self.card(card_id)
        time = self.reserve() if card is not None else None
        if card is None or time is None:
            return False
        title_reg = card.title.set(self.node, "title", title, time, 0)
        self._replace(card_id, Card(title_reg, card.column, card.tags))
        return True

    def move(self, card_id: str, column: str) -> bool:
        card = self.card(card_id)
        time = self.reserve() if card is not None else None
        if card is None or time is None:
            return False
        column_reg = card.column.set(self.node, "column", column, time, 0)
        self._replace(card_id, Card(card.title, column_reg, card.tags))
        return True

    def add_tag(self, card_id: str, tag: str) -> bool:
        card = self.card(card_id)
        time = self.reserve() if card is not None else None
        if card is None or time is None:
            return False
        self._replace(card_id, Card(card.title, card.column, card.tags.add(self.node, tag)))
        return True

    def remove_tag(self, card_id: str, tag: str) -> bool:
        card = self.card(card_id)
        time = self.reserve() if card is not None else None
        if card is None or time is None:
            return False
        self._replace(card_id, Card(card.title, card.column, card.tags.remove(tag)))
        return True

    def delete(self, card_id: str) -> bool:
        if card_id in self.board.deleted:
            return True
        if card_id not in self.board.cards:
            return False
        if self.reserve() is None:
            return False
        self.board.deleted.add(card_id)
        return True

    def deliver(self, source: "Session") -> bool:
        if source.board.doc != self.board.doc:
            return False
        self.board = self.board.merge(source.board)
        self.clock = max(self.clock, self.board.hint)
        return True

    def restart(self) -> None:
        # Save + restore keeps the writer id, the board and the clock.  The
        # in-memory value is already that record; restart must not reset it.
        self.clock = max(self.clock, self.board.hint)


def replay_trace(text: str) -> str:
    lines = [line.strip() for line in text.split("\n")]
    lines = [line for line in lines if line]
    if not lines or lines[0] != TRACE_VERSION:
        return _fail(0, "bad-header")

    doc = ""
    sessions: dict[str, Session] = {}
    order: list[str] = []

    for index in range(1, len(lines)):
        parts = lines[index].split("\t")
        verb = parts[0]

        if verb == "doc":
            if doc:
                return _fail(index, "duplicate-doc")
            if len(parts) != 2:
                return _fail(index, "bad-arity")
            doc = parts[1]
        elif verb == "start":
            if not doc:
                return _fail(index, "missing-doc")
            if len(parts) != 3:
                return _fail(index, "bad-arity")
            node = parts[1]
            if node in sessions:
                return _fail(index, "duplicate-node")
            # A clock is a non-negative Int64, as the engine reads one
            # (G04-C); `int()` alone would also take "-1" or " 12".
            if not is_count(parts[2]):
                return _fail(index, "bad-clock")
            sessions[node] = Session(doc, node, int(parts[2]))
            order.append(node)
        elif verb == "create":
            if len(parts) != 4:
                return _fail(index, "bad-arity")
            session = sessions.get(parts[1])
            if session is None:
                return _fail(index, "unknown-node")
            if not session.create(parts[2], parts[3]):
                return _fail(index, "op-rejected")
        elif verb in ("rename", "move", "tag", "untag"):
            if len(parts) != 4:
                return _fail(index, "bad-arity")
            session = sessions.get(parts[1])
            if session is None:
                return _fail(index, "unknown-node")
            ok = {
                "rename": session.rename,
                "move": session.move,
                "tag": session.add_tag,
                "untag": session.remove_tag,
            }[verb](parts[2], parts[3])
            if not ok:
                return _fail(index, "op-rejected")
        elif verb == "delete":
            if len(parts) != 3:
                return _fail(index, "bad-arity")
            session = sessions.get(parts[1])
            if session is None:
                return _fail(index, "unknown-node")
            if not session.delete(parts[2]):
                return _fail(index, "op-rejected")
        elif verb == "deliver":
            if len(parts) != 3:
                return _fail(index, "bad-arity")
            source = sessions.get(parts[2])
            target = sessions.get(parts[1])
            if source is None or target is None:
                return _fail(index, "unknown-node")
            if not target.deliver(source):
                return _fail(index, "merge-rejected")
        elif verb == "restart":
            if len(parts) != 2:
                return _fail(index, "bad-arity")
            session = sessions.get(parts[1])
            if session is None:
                return _fail(index, "unknown-node")
            session.restart()
        else:
            return _fail(index, "unknown-op")

    if not doc:
        return _fail(0, "missing-doc")

    out = [f"doc\t{doc}"]
    for node in order:
        session = sessions[node]
        out.append(f"node\t{node}\t{session.clock}")
        out.append(f"view\t{node}")
        for column, card_id, title, tags in session.board.view():
            out.append(f"{column}\t{card_id}\t{title}\t{','.join(tags)}")
    return "\n".join(out)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("trace", nargs="?", help="trace text")
    ap.add_argument("--trace", dest="trace_file", help="read the trace from a file")
    args = ap.parse_args()
    text = args.trace
    if args.trace_file:
        with open(args.trace_file, encoding="utf-8") as handle:
            text = handle.read()
    if text is None:
        ap.error("provide a trace argument or --trace FILE")
    print(replay_trace(text))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
