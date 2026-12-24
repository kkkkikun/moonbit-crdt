#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""joint_diff.py — seeded joint-fault stress: the MoonBit engine against the
independent Python model (G05).

For every case a `moonboard-trace-v3` trace is generated with the Python
model (`JointMachine` in `tools/reference_v2.py`) while the generator walks
the same model: every checkpoint — concrete card fields, deleted cards gone,
dropped-edit counts, clocks, history lengths, tombstone counts, progress and
whole-fleet convergence — is computed by the model, never read from the
engine.  The trace is replayed by `cmd/stress` and by a fresh model replay of
the trace text, and the two outputs are compared byte for byte.

What a trace puts the replicas through (all of it stated by the trace):

* 3, 5 or 10 replicas, one of which joins late by importing a backup;
* offline periods of three durations, so replicas lag by different amounts;
* messages that are delayed, answered or applied out of order, duplicated
  and lost — a request is answered, its reply stays in flight until a later
  step applies it, delivers it twice or loses it; v1 replies for peers
  treated as legacy; snapshot broadcasts;
* graceful restarts (record, progress and history saved), crashes (only the
  record survived), old backups imported, a same-identity rollback to an
  earlier save followed by a full-snapshot resync; the host deletes old
  saves and backups (`drop-save`, `drop-backup`) by the retention in
  `KEPT_RANKS`;
* history trimming and forgetting, certified tombstone reclaim, refusals
  for a missing report or a v1 / unknown capability;
* re-writes and re-merges after every recovery, with a convergence phase
  every few hundred steps.

The generator also asserts three business invariants on the model itself and
stops with the trace saved if one breaks: a writer never reuses a sequence
number (every accepted write, not only card creation), a card deleted by a
replica that had seen it is invisible at every converged replica (unless a
rollback discarded that unsynced delete), and all online replicas show the
same cards after a convergence phase.

It also keeps to the host rules RFC §5.5 states for the boundaries the
protocol does not cover by itself, so that a generated trace stays inside
what the protocol guarantees: a rolled-back device writes again only after
the full-snapshot resync and after its clock passed every number it issued,
and until that resync is complete — every replica has handed it its whole
state — it exchanges nothing, because a snapshot of its incomplete board
would raise a peer's progress for it past the operations it lost
(`samples/joint_v3_rollback_progress.txt`); the host never rolls back the
one device left that can still write — a device whose lost operations left
no trace in any board gets a higher clock only from other devices' writes,
so with every device waiting the fleet would never write again (RFC §5.5,
second boundary); the saves a device made after the save it restores, and
the backups it exported after it, are deleted with the rollback (they hold
operations the device has just discarded); such a backup is never imported.

Compaction.  Devices certify and compact on their own at random moments.
That alone does not shrink what a fleet carries: tombstones merge by union,
so a device that has reclaimed them takes them back from the first peer it
exchanges with that has not, and a certification is only as high as the
lowest report — a device that was away, or crashed and lost its progress,
holds none for what it missed.  The number of tombstones a long-lived fleet
holds therefore grows with every delete it ever made
(`samples/joint_v3_tombstone_returns.txt`).  Every full-state sync costs
time in proportion to that number, so under the independent schedule alone
a trajectory costs time quadratic in its length (docs/
G05_JOINT_RELIABILITY.md, "Tombstones a fleet carries").  The long layer
therefore also states the host behaviour that does drain a fleet, after
every convergence phase: the devices that are away come back, every replica
pulls from every other, then each device certifies with the full roster and
compacts, one after the other, before anything else happens (`--campaigns`).
The fast and the medium layers keep the independent schedule, and so does
`--campaigns 0` at any length.

Usage:
    python3 tools/joint_diff.py --layer ci
    python3 tools/joint_diff.py --layer medium
    python3 tools/joint_diff.py --layer long
    python3 tools/joint_diff.py --nodes 5 --steps 2000 --cases 3 --seed 7
    python3 tools/joint_diff.py --nodes 5 --steps 20000 --campaigns 0
    python3 tools/joint_diff.py --trace samples/joint_v3_recovery.txt

A mismatch is saved as the raw trace and shrunk to a minimal trace that
reproduces the same class of difference; the seed and the rerun command are
printed.  `--json` writes the measurements of every case: wall time and peak
RSS of the engine, message counts and bytes (requests, incremental replies,
fallback snapshots, pushes, backups), final history and tombstone counts, and
the wall time the engine spent per class of event — restart, crash, rollback,
import, save and backup are the recovery times.

A seed gives the same trace in any process.  Python walks a set of names in
an order that changes from process to process, so nothing in the generator
may depend on it: the devices waiting for their resync are taken in fleet
order.  `--dump-traces` prints the generated traces instead of running the
engine; `tools/joint_hash_order.py` generates the fast layer and a short
campaign trace under several `PYTHONHASHSEED` values and compares the texts
(CI runs it).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import random
import shlex
import subprocess
import sys
import time
from collections import Counter
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from reference_v2 import (  # noqa: E402
    JOINT_REPLY, JOINT_REQUEST, JOINT_SNAPSHOT, JOINT_VERSION, JointMachine,
    replay_joint,
)

ROOT = Path(__file__).resolve().parent.parent
BINARY = ROOT / "_build" / "native" / "release" / "build" / "cmd" / "stress" / "stress.exe"
NODE_NAMES = "ABCDEFGHIJ"
TITLES = ["Alpha", "Beta", "Door", "Rack", "Mint", "Jade"]
COLUMNS = ["todo", "doing", "done"]
TAGS = ["cold", "hot", "leak", "ok"]
# The event classes whose wall time is a recovery time (a device's stored
# state written, read back or replaced).
RECOVERY_CLASSES = ("restart", "crash", "rollback", "import", "save", "backup")

# How long the host keeps what a device saved.  A device keeps its three
# newest saves and then every save whose rank is a power of two (4th, 8th,
# 16th, ...), so a rollback still reaches back an order of magnitude while
# what the engine and the model hold stays bounded; backups follow the same
# rule by age.  Whatever falls outside is deleted (`drop-save`,
# `drop-backup`) as soon as a newer one exists.  Without it every save and
# backup keeps a whole board for the rest of the trajectory: the first long
# run reached 5.5 GB of model memory twelve minutes into its first
# trajectory.
KEPT_RANKS = (1, 2, 3, 4, 8, 16, 32, 64, 128, 256)

# The three layers.  `ci` is the fast subset that runs on every push; `medium`
# is the regression set for a candidate; `long` holds one trajectory per fleet
# size, as long as its cost allows (docs/G05_JOINT_RELIABILITY.md, "Tombstones
# and what they cost"): 120,000 steps at 3 replicas is the trajectory of a
# hundred thousand steps and more, 5 and 10 replicas get 48,000 and 24,000
# (the Python model, not the engine, sets the pace: minutes per case).
# `campaigns` is the number of convergence phases between two fleet-wide
# compaction campaigns (module docstring); 0 means none.
LAYERS = {
    "ci": {"cases": [(3, 400, 6), (5, 400, 4), (10, 400, 2)], "campaigns": 0},
    "medium": {"cases": [(3, 4000, 8), (5, 4000, 8), (10, 4000, 8)],
               "campaigns": 0},
    "long": {"cases": [(3, 120000, 1), (5, 48000, 1), (10, 24000, 1)],
             "campaigns": 1},
}
DEFAULT_SEED = 20261221
# A custom `--nodes/--steps` run gets a campaign after every phase from this
# length on (the long layer's schedule); shorter runs keep the independent
# schedule of the fast and the medium layers.
CAMPAIGN_FROM_STEPS = 12000


class InvariantViolation(Exception):
    """The model itself broke a business invariant the generator asserts."""


class Generator:
    """Walks the model and writes the trace that led there."""

    def __init__(self, rng: random.Random, nodes: int, steps: int,
                 campaign_every: int = 0):
        self.rng = rng
        self.steps = steps
        self.m = JointMachine()
        self.lines: list[str] = []
        self.pending: list[str] = []  # in-flight slots, oldest first
        self.slot_no = 0
        self.offline: dict[str, int] = {}  # node -> step it returns at
        self.step = 0
        self.known: list[str] = []  # every card id any replica created
        self.max_seq: dict[str, int] = {}  # node -> highest sequence it issued
        self.saves: dict[str, list[str]] = {}
        self.save_clock: dict[str, int] = {}
        self.backups: list[str] = []
        self.backup_node: dict[str, str] = {}
        self.backup_clock: dict[str, int] = {}
        # A backup its own device exported and then rolled back past holds
        # operations that device has discarded.  Once it is imported
        # elsewhere, pulls cannot carry them back to the author and a
        # pull-only fleet diverges (RFC §5.5, fourth boundary; the fixed
        # trace `samples/joint_v3_rollback_stale_backup.txt` pins it).
        # The rollback deletes such backups at once (see `rollback`).
        self.save_no = 0
        self.backup_no = 0
        self.deleted: set[str] = set()
        self.stats: Counter = Counter()
        self.late = NODE_NAMES[nodes - 1] if nodes >= 3 else None
        self.initial = nodes - (1 if self.late else 0)
        self.phase_every = max(200, min(1500, steps // 8))
        # A device that rolled back does not write again until every replica
        # has handed it its whole state (RFC §5.5: write after the resync)
        # and its clock has passed the highest number it issued before: an
        # operation that left no trace in any board (a rename overwritten
        # later, a removed tag) is not handed back, so a write right after
        # the resync would reuse its number — a peer that had applied the
        # old operation then never receives the new one (RFC §5.5, second
        # boundary; the generator refuses to write such traces).  Both
        # conditions are checked whenever a write is picked, not once: a
        # device whose clock is still too low after the resync becomes
        # writable as soon as other devices' writes have raised it
        # (`writable`).
        self.mesh_pending: set[str] = set()
        self.write_floor: dict[str, int] = {}
        self.campaign_every = campaign_every
        self.phases = 0
        # Tombstones each rolled-back device lost, until its resync is complete.
        self.lost_tombstones: dict[str, set[str]] = {}

    # --- trace writing ----------------------------------------------------
    def emit(self, line: str) -> None:
        self.m.index = len(self.lines)
        error = self.m.apply_line(line)
        if error is not None:
            raise InvariantViolation(f"the model rejected {line!r}: {error}")
        self.lines.append(line)

    def new_slot(self) -> str:
        self.slot_no += 1
        return f"m{self.slot_no}"

    def session(self, node: str):
        return self.m.sessions[node]

    def online(self) -> list:
        return [node for node in self.m.order if node not in self.offline]

    def reachable(self) -> list:
        """Online, and not a rolled-back device waiting for its resync: such a
        device exchanges nothing until every replica has handed it its state
        (`snapshot_mesh`)."""
        return [node for node in self.online() if node not in self.mesh_pending]

    # --- the run ----------------------------------------------------------
    def run(self) -> str:
        self.lines = [JOINT_VERSION]
        self.emit("doc\tjoint")
        for index in range(self.initial):
            self.emit(f"start\t{NODE_NAMES[index]}\t{self.rng.randint(0, 2)}")
        while self.step < self.steps:
            self.update_offline()
            roll = self.rng.random()
            if roll < 0.34:
                self.local_op()
            elif roll < 0.66:
                self.message_step()
            elif roll < 0.76:
                self.lifecycle_step()
            elif roll < 0.86:
                self.maintenance_step()
            else:
                self.checkpoint()
            self.step += 1
            self.peak_sizes()
            if self.step % self.phase_every == 0:
                self.converge()
        self.converge(final=True)
        self.peak_sizes()
        return "\n".join(self.lines) + "\n"

    def peak_sizes(self) -> None:
        """The largest board any replica has carried so far, counted on the
        model (the engine's final counts are compared with the model's)."""
        for node in self.m.order:
            board = self.session(node).board
            self.stats["max_tombstones_any"] = max(
                self.stats["max_tombstones_any"], len(board.deleted))
            self.stats["max_cards_any"] = max(
                self.stats["max_cards_any"], len(board.cards))

    def update_offline(self) -> None:
        # Three durations with probabilities that keep the time a replica
        # spends away balanced: short blips, a medium stretch, and a long one
        # that leaves a replica far behind.
        plan = ((0.004, 3, 15), (0.0015, 20, 120), (0.0002, 200, 1000))
        for node in self.m.order:
            if node in self.offline:
                if self.step >= self.offline[node]:
                    del self.offline[node]
                    self.stats["offline_periods"] += 1
                continue
            for probability, low, high in plan:
                if self.rng.random() < probability:
                    self.offline[node] = self.step + self.rng.randint(low, high)
                    self.stats["max_offline"] = max(self.stats["max_offline"],
                                                    high)
                    break
        # A rolled-back device waits for the last replica to come back
        # before it may hold operations nobody else has a copy of.
        if self.mesh_pending and not self.offline:
            self.snapshot_mesh()

    # --- local writes -----------------------------------------------------
    def local_op(self) -> None:
        writers = [node for node in self.m.order if self.writable(node)]
        if not writers:
            if self.pending:
                self.progress(list(self.pending))
            return
        node = self.rng.choice(writers)
        board = self.session(node).board
        live = [card_id for card_id in board.cards if card_id not in board.deleted]
        roll = self.rng.random()
        delete_share = 0.45 if len(live) > 120 else 0.18
        if not live or roll < 0.28:
            self.create(node)
        elif roll < 0.28 + delete_share:
            self.delete(node, live)
        else:
            self.edit(node, live)
        self.stats["local_ops"] += 1

    def create(self, node: str) -> None:
        before = len(self.m.events)
        clock = self.session(node).clock
        self.emit(f"create\t{node}\t{self.rng.choice(TITLES)}\t{self.rng.choice(COLUMNS)}")
        card_id = self.m.events[before].split("\t")[2]
        writer, _, _seq = card_id.rpartition("@")
        if writer != node:
            raise InvariantViolation(
                f"step {self.step}: {node} issued {card_id} (wrong writer)")
        self.note_sequence(node, clock)
        self.known.append(card_id)
        self.stats["creates"] += 1

    def note_sequence(self, node: str, before: int) -> None:
        """Every accepted write that changes something issues the clock it
        moves to, and that number must never have been issued before.  The
        clock may skip numbers (the board's hint can be ahead of it); an
        accepted no-op (the tag was already there) issues nothing."""
        seq = self.session(node).clock
        if seq == before:
            return
        if seq <= self.max_seq.get(node, 0):
            raise InvariantViolation(
                f"step {self.step}: {node} issued sequence {seq} after "
                f"{self.max_seq.get(node, 0)} (sequence reuse)")
        self.max_seq[node] = seq

    def delete(self, node: str, live: list) -> None:
        card_id = self.pick(live, 0.85)
        before = len(self.m.events)
        clock = self.session(node).clock
        self.emit(f"delete\t{node}\t{card_id}")
        if len(self.m.events) == before:
            self.note_sequence(node, clock)
            self.deleted.add(card_id)
            self.stats["deletes"] += 1
        else:
            self.stats["rejected"] += 1

    def edit(self, node: str, live: list) -> None:
        card_id = self.pick(live, 0.80)
        verb = self.rng.choice(["rename", "move", "tag", "untag"])
        if verb == "rename":
            argument = self.rng.choice(TITLES)
        elif verb == "move":
            argument = self.rng.choice(COLUMNS)
        else:
            argument = self.rng.choice(TAGS)
        before = len(self.m.events)
        clock = self.session(node).clock
        self.emit(f"{verb}\t{node}\t{card_id}\t{argument}")
        if len(self.m.events) == before:
            self.note_sequence(node, clock)
            self.stats["edits"] += 1
        else:
            self.stats["rejected"] += 1

    def pick(self, live: list, from_live: float) -> str:
        if live and self.rng.random() < from_live:
            return self.rng.choice(live)
        return self.rng.choice(self.known)

    # --- messaging --------------------------------------------------------
    def ready(self, slot: str) -> bool:
        info = self.m.slots[slot]
        away = info["from"] if info["kind"] == JOINT_REQUEST else info.get("to", "")
        return info["kind"] == JOINT_SNAPSHOT or not away or away not in self.offline

    def message_step(self) -> None:
        online = self.reachable()
        if len(online) < 2:
            self.local_op()
            return
        deliverable = [slot for slot in self.pending if self.ready(slot)]
        cap = 2 * len(self.m.order) + 4
        wants_progress = self.pending and (len(self.pending) >= cap
                                           or self.rng.random() < 0.55)
        if wants_progress and deliverable:
            self.progress(deliverable)
        elif wants_progress:
            # Nothing can move: everyone who could receive is away.  Start
            # nothing new, let the replicas write.
            self.local_op()
        else:
            self.start_exchange(online)

    def start_exchange(self, online: list) -> None:
        slot = self.new_slot()
        if self.rng.random() < 0.08:
            # A snapshot broadcast, the browser host's default transport.
            self.emit(f"push\t{self.rng.choice(online)}\t{slot}")
        else:
            requester, answerer = self.rng.sample(online, 2)
            self.emit(f"pull\t{requester}\t{answerer}\t{slot}")
        self.pending.append(slot)
        self.stats["exchanges"] += 1

    def progress(self, deliverable: list) -> None:
        # Usually the oldest ready message goes first; sometimes the newest,
        # which is what puts an older reply behind a newer one on the wire.
        slot = deliverable[0] if self.rng.random() < 0.7 else deliverable[-1]
        info = self.m.slots[slot]
        roll = self.rng.random()
        if roll < 0.06:
            self.emit(f"drop\t{slot}")
            self.pending.remove(slot)
            self.stats["lost"] += 1
            return
        copy = None
        if roll < 0.12 and len(self.pending) < 2 * len(self.m.order) + 8:
            copy = self.new_slot()
            self.emit(f"dup\t{slot}\t{copy}")
            self.stats["duplicated"] += 1
        if info["kind"] == JOINT_REQUEST:
            legacy = self.rng.random() < 0.04
            self.emit(f"answer\t{slot}\tv1" if legacy else f"answer\t{slot}")
            if copy:
                self.pending.insert(self.pending.index(slot) + 1, copy)
            # The reply stays in flight like any other message: a later step
            # applies it to its destination, delivers it a second time or
            # loses it.  (Taking it out of the queue here left almost every
            # reply answered and never applied, and every one of them held a
            # whole snapshot in the model.)
            self.stats["answered"] += 1
            return
        else:
            if info["kind"] == JOINT_REPLY:
                target = info["to"]
            else:
                others = [node for node in self.reachable()
                          if node != info["from"]]
                target = self.rng.choice(others) if others else info["from"]
            if copy:
                self.pending.insert(self.pending.index(slot) + 1, copy)
            self.emit(f"apply\t{target}\t{slot}")
        self.pending.remove(slot)
        self.stats["delivered"] += 1

    # --- lifecycle --------------------------------------------------------
    def lifecycle_step(self) -> None:
        roll = self.rng.random()
        node = self.rng.choice(self.m.order)
        if roll < 0.36:
            self.emit(f"restart\t{node}")
            self.stats["restarts"] += 1
        elif roll < 0.58:
            self.emit(f"crash\t{node}")
            self.stats["crashes"] += 1
        elif roll < 0.68:
            self.save_no += 1
            name = f"s{self.save_no}"
            self.emit(f"save\t{node}\t{name}")
            self.saves.setdefault(node, []).append(name)
            self.save_clock[name] = self.session(node).clock
            self.stats["saves"] += 1
            self.trim_saves(node)
        elif roll < 0.78:
            self.rollback()
        elif roll < 0.88:
            if self.rng.random() < 0.5 or not self.backups:
                self.backup_no += 1
                name = f"b{self.backup_no}"
                self.emit(f"backup\t{node}\t{name}")
                self.backups.append(name)
                self.backup_node[name] = node
                self.backup_clock[name] = self.session(node).clock
                self.stats["backups"] += 1
                self.trim_backups()
            self.import_backup()
        else:
            self.import_backup()

    def trim_saves(self, node: str) -> None:
        """The host deletes the device's saves that fell outside `KEPT_RANKS`."""
        kept = []
        names = self.saves[node]
        for index, name in enumerate(names):
            if len(names) - index in KEPT_RANKS:
                kept.append(name)
            else:
                self.emit(f"drop-save\t{node}\t{name}")
                self.save_clock.pop(name, None)
                self.stats["saves_dropped"] += 1
        self.saves[node] = kept

    def trim_backups(self) -> None:
        """The same retention for backup files, by age over the whole fleet."""
        kept = []
        names = self.backups
        for index, name in enumerate(names):
            if len(names) - index in KEPT_RANKS:
                kept.append(name)
            else:
                self.emit(f"drop-backup\t{name}")
                self.backup_node.pop(name, None)
                self.backup_clock.pop(name, None)
                self.stats["backups_dropped"] += 1
        self.backups = kept

    def rollback(self) -> None:
        """The device's stored state goes back to an earlier save.

        Its lost operations may sit in other replicas' boards and nowhere
        else, so every online replica hands it a full snapshot at once and the
        device writes nothing more until the offline ones have done the same
        (RFC §5.5).  Nothing in flight may involve the device: a message that
        carries its state away, or back to it, is older than the rollback, so
        the queue is delivered (or lost) first."""
        self.drain()
        candidates = [node for node in self.m.order
                      if self.saves.get(node) and node not in self.offline
                      and self.writable(node)]
        # Rolling a device back makes it wait for the resync and for a clock
        # past what it issued.  A device whose lost operations left no trace
        # in any board gets that clock only from other devices' writes, so
        # the host never rolls back the last device that can still write:
        # with every device waiting, the fleet would never write again.
        candidates = [node for node in candidates
                      if any(self.writable(other) for other in self.m.order
                             if other != node)]
        if not candidates:
            self.stats["rollback_skipped"] += 1
            self.local_op()
            return
        node = self.rng.choice(candidates)
        names = self.saves[node]
        name = self.rng.choice(names)
        tombstoned = set(self.session(node).board.deleted)
        self.emit(f"rollback\t{node}\t{name}")
        self.stats["rollbacks"] += 1
        # Everything the device saved after that point records a future it
        # has just discarded: a tombstone or an edit that no other replica
        # ever received.  Restoring one of those saves later brings the
        # operation back as if it had happened, and the resync that follows
        # can then reclaim the only copy of its tombstone — the replicas
        # that still show the card never learn of the delete (RFC §5.5,
        # fifth boundary; `samples/joint_v3_ghost_save.txt`).  The host
        # deletes them, and the backups the device exported after that save
        # for the same reason (the fourth boundary).
        kept = names.index(name) + 1
        for later in names[kept:]:
            self.emit(f"drop-save\t{node}\t{later}")
            self.save_clock.pop(later, None)
            self.stats["ghost_saves_dropped"] += 1
        self.saves[node] = names[:kept]
        for backup in list(self.backups):
            if (self.backup_node[backup] == node
                    and self.backup_clock[backup] > self.save_clock[name]):
                self.emit(f"drop-backup\t{backup}")
                self.backups.remove(backup)
                self.backup_node.pop(backup, None)
                self.backup_clock.pop(backup, None)
                self.stats["stale_backups_dropped"] += 1
        self.write_floor[node] = self.max_seq.get(node, 0)
        self.mesh_pending.add(node)
        # Tombstones the device lost with the rollback.  Once its resync is
        # complete they are gone for good unless another replica holds them:
        # that delete was discarded, the card is alive again wherever it is
        # still held, and the convergence check may no longer expect it to be
        # invisible (`snapshot_mesh` settles this when everyone has handed
        # the device their state).
        self.lost_tombstones[node] = (tombstoned
                                      - set(self.session(node).board.deleted))
        self.snapshot_mesh()

    def may_write(self, node: str) -> bool:
        """A rolled-back device writes again only once its clock is past the
        highest number it ever issued (syncs raise the clock to the fleet's)."""
        return self.session(node).clock > self.write_floor.get(node, -1)

    def writable(self, node: str) -> bool:
        """Every replica has handed the device its whole state since its last
        rollback, and its clock is past what it issued (RFC §5.5)."""
        return node not in self.mesh_pending and self.may_write(node)

    def fresh_backups(self) -> list:
        return list(self.backups)

    def snapshot_mesh(self) -> None:
        """The resync of a rolled-back device (RFC §5.5): every replica hands
        it its whole state.  Until every replica has done so the device is
        quarantined — it exchanges nothing, so that no peer takes a snapshot
        of its incomplete board: that would raise the peer's progress for the
        device past the operations the device lost, and the peer would never
        ask for them again (`samples/joint_v3_rollback_progress.txt`).  Once
        everyone has contributed, the device hands its complete state back.
        Devices waiting at the same time are taken in fleet order: Python
        iterates a set of names in a per-process hash order, and with two
        rolled-back devices that order decided who handed whom what first —
        the same seed then produced traces with different snapshot sizes."""
        waiting = [node for node in self.m.order
                   if node in self.mesh_pending and node not in self.offline]
        for node in waiting:
            for other in self.m.order:
                if other != node and other not in self.offline:
                    self.hand_over(other, node)
        self.stats["snapshot_meshes"] += 1
        if self.offline:
            # Someone is still away; the devices waiting keep their state in.
            return
        # Devices that were both waiting hand each other what they have now.
        for node in waiting:
            for other in waiting:
                if other != node:
                    self.hand_over(other, node)
        for node in waiting:
            for other in self.m.order:
                if other != node:
                    self.hand_over(node, other)
        for node in waiting:
            # A tombstone the device lost that no replica holds was a delete
            # the rollback discarded: the card is alive again wherever it is
            # still held, and convergence may no longer expect it invisible.
            for card_id in self.lost_tombstones.pop(node, set()):
                if not any(card_id in self.session(other).board.deleted
                           for other in self.m.order):
                    self.deleted.discard(card_id)
        self.mesh_pending.clear()

    def hand_over(self, source: str, target: str) -> None:
        """One whole-state exchange, delivered at once."""
        slot = self.new_slot()
        self.emit(f"push\t{source}\t{slot}")
        self.emit(f"apply\t{target}\t{slot}")

    def import_backup(self) -> None:
        fresh = self.fresh_backups()
        if not fresh:
            self.local_op()
            return
        if self.late and self.late not in self.m.sessions:
            # An independent device starts from a backup file.
            self.emit(f"start\t{self.late}\t{self.rng.randint(0, 2)}")
            self.emit(f"import\t{self.late}\t{self.rng.choice(fresh)}")
            self.stats["device_imports"] += 1
            return
        reachable = self.reachable()
        if not reachable:
            return
        node = self.rng.choice(reachable)
        self.emit(f"import\t{node}\t{self.rng.choice(fresh)}")
        self.stats["imports"] += 1
        if self.campaign_every:
            # A file can be as old as the host's retention and brings back
            # tombstones the fleet has reclaimed.  A host that runs campaigns
            # certifies and compacts right after an import, before the device
            # hands its state to anyone.
            if self.certify(node, strict=True):
                self.stats["import_compactions"] += 1
            self.expect_tombstones(node)

    # --- maintenance ------------------------------------------------------
    def maintenance_step(self) -> None:
        roll = self.rng.random()
        if roll < 0.70:
            self.certify(self.rng.choice(self.m.order))
            if self.rng.random() < 0.35:
                self.certify(self.rng.choice(self.m.order))
        elif roll < 0.88:
            node = self.rng.choice(self.m.order)
            clock = self.session(node).clock
            if self.rng.random() < 0.25:
                floor = self.rng.randint(0, clock)  # aggressive on purpose
            else:
                # What the other replicas have confirmed they applied.
                floor = min(self.session(other).synced_through(node)
                            for other in self.m.order if other != node)
            self.emit(f"trim\t{node}\t{floor}")
            self.stats["trims"] += 1
        else:
            self.emit(f"forget\t{self.rng.choice(self.m.order)}")
            self.stats["forgets"] += 1

    def certify(self, node: str, strict: bool = False) -> bool:
        # The host names every device in the room.  A report may be missing
        # only for a device the node itself remembers (in its progress or in
        # its barrier): then the engine must refuse.  After a crash or a
        # rollback a node may have forgotten a writer whose cards it still
        # holds, and the engine cannot refuse a roster that omits it — the
        # certified barrier then ignores that device and a compaction can
        # reclaim a delete it never applied (`samples/
        # joint_v3_roster_after_crash.txt`, RFC §4.2); a correct host does
        # not issue such a roster, and neither does the generator.  A
        # campaign certifies the way a careful host does: the full roster,
        # no legacy member, and a compaction whenever it is authorized.
        members = [other for other in self.m.order if other != node]
        session = self.session(node)
        known = set(session.progress_writers()) | set(session.board.compact)
        remembered = [member for member in members if member in known]
        roll = self.rng.random()
        if strict:
            pass
        elif roll < 0.12 and members:
            # A member whose adapter the host knows to be legacy or unknown.
            index = self.rng.randrange(len(members))
            members[index] += self.rng.choice(["@v1", "@unknown"])
        elif roll < 0.24 and len(remembered) > 1:
            members.remove(self.rng.choice(remembered))
        self.emit("certify\t" + node + "".join(f"\t{member}" for member in members))
        if node not in self.m.barriers:
            self.stats["certify_refused"] += 1
            return False
        self.stats["certified"] += 1
        if strict or self.rng.random() < 0.85:
            self.emit(f"compact\t{node}")
            self.stats["compactions"] += 1
        return True

    def campaign(self, online: list) -> None:
        """The host compacts the whole fleet at once, right after a full
        exchange and before anything else happens: a device that has
        reclaimed tombstones takes them back from the first peer that has
        not, so only a compaction of the whole fleet at once brings the
        number it carries down."""
        for node in online:
            if self.certify(node, strict=True):
                self.stats["campaign_compactions"] += 1
            self.expect_tombstones(node)
        self.stats["campaigns"] += 1

    def expect_tombstones(self, node: str) -> None:
        # What a compaction left behind is part of its result.
        self.emit(f"expect-tombstones\t{node}\t"
                  f"{len(self.session(node).board.deleted)}")
        self.stats["expect_tombstones"] += 1

    # --- checkpoints ------------------------------------------------------
    def checkpoint(self) -> None:
        roll = self.rng.random()
        node = self.rng.choice(self.m.order)
        if roll < 0.45:
            rows = self.m.visible(node)
            if rows:
                column, card_id, title, tags = self.rng.choice(rows)
                self.emit(f"expect-card\t{node}\t{column}\t{card_id}\t{title}\t"
                          f"{','.join(tags) if tags else '-'}")
                self.stats["expect_card"] += 1
        elif roll < 0.65:
            gone = list(self.session(node).board.deleted)
            if gone:
                self.emit(f"expect-gone\t{node}\t{self.rng.choice(gone)}")
                self.stats["expect_gone"] += 1
        elif roll < 0.82:
            self.emit(f"expect-dropped\t{node}\t{self.session(node).reset_dropped}")
            self.stats["expect_dropped"] += 1
        else:
            session = self.session(node)
            kind = self.rng.choice(["clock", "history", "tombstones", "progress"])
            if kind == "progress":
                writers = session.progress_writers()
                if not writers:
                    return
                writer = self.rng.choice(writers)
                self.emit(f"expect-progress\t{node}\t{writer}\t"
                          f"{session.synced_through(writer)}")
            else:
                value = {"clock": session.clock, "history": len(session.history),
                         "tombstones": len(session.board.deleted)}[kind]
                self.emit(f"expect-{kind}\t{node}\t{value}")
            self.stats[f"expect_{kind}"] += 1

    def converge(self, final: bool = False) -> None:
        # A replica serves only its own changes, so the online replicas hold
        # the same cards once every author is there to hand its changes out.
        # With someone away the exchange still runs as workload, but only the
        # closing phase (everyone back) and all-online phases are asserted.
        #
        # With campaigns on every phase is a full one: the devices that are
        # away come back for it, as for the closing phase.  A campaign needs
        # that — a certification is only as high as the lowest report, and a
        # device that was away holds no progress for what it missed — so the
        # host's fleet-wide compaction is a scheduled full exchange.
        full = final or bool(self.campaign_every)
        strict = full or not self.offline
        if full:
            self.offline.clear()
        self.drain()
        if self.mesh_pending and not self.offline:
            # Everyone is here: a rolled-back device's resync completes first.
            self.snapshot_mesh()
        online = self.reachable()
        # A device still waiting for its resync is left out, and its state is
        # not asserted.
        strict = strict and not self.mesh_pending
        for _round in range(2):
            for requester in online:
                for answerer in online:
                    if requester == answerer:
                        continue
                    slot = self.new_slot()
                    self.emit(f"pull\t{requester}\t{answerer}\t{slot}")
                    self.emit(f"answer\t{slot}")
                    self.emit(f"apply\t{requester}\t{slot}")
        if self.campaign_every:
            self.phases += 1
            if self.phases % self.campaign_every == 0:
                # Before the checks below, so that they also hold for the
                # state a fleet-wide compaction leaves behind.
                self.campaign(online)
        if not strict or len(online) < 2:
            return
        views = {node: self.m.visible(node) for node in online}
        if any(view != views[online[0]] for view in views.values()):
            self.save_on_failure("not-converged-in-model")
            raise InvariantViolation(
                f"step {self.step}: the replicas {online} do not converge "
                f"after a full exchange in the model itself")
        visible = {card_id for _column, card_id, _title, _tags in views[online[0]]}
        resurrected = sorted(visible & self.deleted)
        if resurrected:
            self.save_on_failure("deleted-card-visible")
            raise InvariantViolation(
                f"step {self.step}: deleted cards are visible after convergence: "
                f"{resurrected[:5]}")
        self.emit("expect-converged\t" + "\t".join(online))
        for node in online:
            self.emit(f"expect-dropped\t{node}\t{self.session(node).reset_dropped}")
        self.stats["convergence_phases"] += 1

    def drain(self) -> None:
        """Delivers what can be delivered and loses the rest."""
        while self.pending:
            deliverable = [slot for slot in self.pending if self.ready(slot)]
            if not deliverable:
                for slot in list(self.pending):
                    self.emit(f"drop\t{slot}")
                    self.pending.remove(slot)
                    self.stats["lost"] += 1
                return
            self.progress(deliverable)

    def save_on_failure(self, label: str) -> None:
        path = Path(os.environ.get("JOINT_SAVE_DIR", "/tmp")) / f"joint_model_{label}.txt"
        path.write_text("\n".join(self.lines) + "\n", encoding="utf-8")


# ---------------------------------------------------------------------------
# Engine
# ---------------------------------------------------------------------------

def env_with_moon() -> dict:
    env = dict(os.environ)
    moon_bin = os.path.expanduser("~/.moon/bin")
    if moon_bin not in env.get("PATH", ""):
        env["PATH"] = moon_bin + os.pathsep + env.get("PATH", "")
    return env


def engine_command(engine: str, no_build: bool) -> list:
    if engine:
        return shlex.split(engine)
    if not BINARY.exists() and not no_build:
        subprocess.run(["moon", "build", "--release", "--target", "native",
                        "cmd/stress"], cwd=ROOT, check=True, env=env_with_moon())
    if BINARY.exists():
        return [str(BINARY)]
    return ["moon", "run", "--target", "native", "cmd/stress", "--"]


def run_engine(cmd: list, path: str) -> tuple:
    """Runs the engine in a fresh child so that `ru_maxrss` is this run's
    peak resident set (the largest process of the run, in kilobytes)."""
    wrapper = (
        "import json, resource, subprocess, sys, time\n"
        "start = time.perf_counter()\n"
        "proc = subprocess.run(sys.argv[1:], stdin=subprocess.DEVNULL,\n"
        "                      capture_output=True, text=True)\n"
        "wall = time.perf_counter() - start\n"
        "usage = resource.getrusage(resource.RUSAGE_CHILDREN)\n"
        "sys.stdout.write(json.dumps({'rc': proc.returncode, 'wall': wall,\n"
        "    'cpu': usage.ru_utime + usage.ru_stime,\n"
        "    'maxrss': usage.ru_maxrss}) + '\\n' + proc.stdout)\n"
        "sys.stderr.write(proc.stderr)\n"
    )
    proc = subprocess.run([sys.executable, "-c", wrapper] + cmd + [path],
                          capture_output=True, text=True, timeout=1800)
    if proc.returncode != 0:
        raise RuntimeError(f"engine run failed ({proc.returncode}): "
                           f"{(proc.stderr or proc.stdout).strip()[:2000]}")
    head, _, output = proc.stdout.partition("\n")
    return json.loads(head), output.rstrip("\n")


def split_output(text: str) -> tuple:
    """The comparable lines, the engine's `size` lines and its `time` lines."""
    compared, sizes, times = [], [], []
    for line in text.split("\n"):
        if not line:
            continue
        if line.startswith("size\t"):
            sizes.append(line)
        elif line.startswith("time\t"):
            times.append(line)
        else:
            compared.append(line)
    return compared, sizes, times


def measure(sizes: list, times: list, compared: list) -> dict:
    out = Counter()
    for line in sizes:
        _tag, _event, _slot, kind, bytes_text = line.split("\t")
        out[f"{kind}_bytes"] += int(bytes_text)
        out[f"{kind}_count"] += 1
    for line in times:
        _tag, klass, count, total_ns, max_ns = line.split("\t")
        count, total_ns, max_ns = int(count), int(total_ns), int(max_ns)
        out[f"time_{klass}_count"] = count
        out[f"time_{klass}_total_ms"] = total_ns / 1e6
        out[f"time_{klass}_mean_us"] = total_ns / 1e3 / count
        out[f"time_{klass}_max_us"] = max_ns / 1e3
    for line in compared:
        if line.startswith("answer\t"):
            fields = dict(kv.split("=", 1) for kv in line.split("\t")[4:]
                          if "=" in kv)
            out[f"answers_{fields['reason']}"] += 1
            if fields["fallback"] == "1":
                out["fallback_answers"] += 1
            else:
                out["incremental_answers"] += 1
        elif line.startswith("apply\t"):
            fields = dict(kv.split("=", 1) for kv in line.split("\t")[3:]
                          if "=" in kv)
            if fields["regressed"] == "1":
                out["regressed_applies"] += 1
            out["dropped_total"] += int(fields["dropped"])
        elif line.startswith("state\t"):
            parts = line.split("\t")
            history = int(parts[2].split("=")[1])
            tombstones = int(parts[3].split("=")[1])
            out["final_history"] += history
            out["final_tombstones"] += tombstones
            out["max_history_per_node"] = max(out["max_history_per_node"], history)
            out["max_tombstones_per_node"] = max(out["max_tombstones_per_node"], tombstones)
        elif line.startswith("certify\t"):
            out["certified" if "\tok=1\t" in line else "certify_refused"] += 1
        elif line.startswith("compact\t"):
            out["compactions" if "\tok=1\t" in line else "compaction_refused"] += 1
            out["tombstones_reclaimed"] += sum(
                int(kv.split("=")[1]) for kv in line.split("\t")
                if kv.startswith("tombstones="))
        elif line.startswith("expect-converged\t"):
            out["converged_checks"] += 1
        elif line.startswith("rejected\t"):
            out["rejected_ops"] += 1
    return dict(out)


def recovery_times(stats: dict) -> dict:
    """Mean and longest wall time per recovery class, in microseconds."""
    out = {}
    for klass in RECOVERY_CLASSES:
        if stats.get(f"time_{klass}_count"):
            out[klass] = {
                "count": stats[f"time_{klass}_count"],
                "mean_us": round(stats[f"time_{klass}_mean_us"], 1),
                "max_us": round(stats[f"time_{klass}_max_us"], 1),
            }
    return out


def diff_class(moon: list, ref: list) -> str:
    for index in range(max(len(moon), len(ref))):
        a = moon[index] if index < len(moon) else "<missing>"
        b = ref[index] if index < len(ref) else "<missing>"
        if a == b:
            continue
        if a == "<missing>" or b == "<missing>":
            return "line:" + (a if b == "<missing>" else b).split("\t")[0]
        pa, pb = a.split("\t"), b.split("\t")
        if pa[0] == "error" or pb[0] == "error":
            return f"error:{pa[2] if pa[0] == 'error' else 'none'}:{pb[2] if pb[0] == 'error' else 'none'}"
        verb = pa[0] if pa[0] == pb[0] else f"line:{pa[0]}:{pb[0]}"
        if verb in ("answer", "apply", "import", "certify", "compact", "state"):
            fa = {kv.split("=", 1)[0]: kv.split("=", 1)[1]
                  for kv in pa if "=" in kv}
            fb = {kv.split("=", 1)[0]: kv.split("=", 1)[1]
                  for kv in pb if "=" in kv}
            if pa[:3] != pb[:3]:
                return f"{verb}:route"
            for key in sorted(set(fa) | set(fb)):
                if fa.get(key) != fb.get(key):
                    return f"{verb}:{key}"
            return f"{verb}:line"
        if verb in ("node", "progress", "view"):
            return f"{verb}:line"
        # a board row or any other line
        return f"row:{verb}"
    return "unknown"


def compare(text: str, cmd: list, work: Path) -> tuple:
    path = work / "joint_trace.txt"
    path.write_text(text, encoding="utf-8")
    start = time.perf_counter()
    stats, output = run_engine(cmd, str(path))
    stats["engine_wall_measured"] = stats["wall"]
    stats["wall"] = time.perf_counter() - start
    moon, sizes, times = split_output(output)
    start = time.perf_counter()
    ref = [line for line in replay_joint(text).split("\n") if line]
    model_wall = time.perf_counter() - start
    stats["model_wall"] = model_wall
    stats["size_lines"] = len(sizes)
    stats["output_lines"] = len(moon)
    stats.update(measure(sizes, times, moon))
    stats["recovery_us"] = recovery_times(stats)
    stats["trace_bytes"] = len(text.encode("utf-8"))
    return moon, ref, moon == ref, stats, sizes


def shrink(text: str, cmd: list, work: Path) -> str:
    """Delta debugging: remove chunks of events while engine and model keep
    differing in the same class (the same field of the same kind of line).
    The chunk starts at half the trace and halves whenever nothing can go,
    down to single events; the header and the `doc` line always stay."""
    def klass(trace: str):
        moon, _sizes, _times = split_output(run_engine(cmd, write(trace))[1])
        ref = [line for line in replay_joint(trace).split("\n") if line]
        return diff_class(moon, ref)

    def write(trace: str) -> str:
        path = work / "joint_shrink.txt"
        path.write_text(trace, encoding="utf-8")
        return str(path)

    target = klass(text)
    lines = [line for line in text.split("\n") if line.strip()]
    size = max(1, (len(lines) - 2) // 2)
    while size >= 1 and len(lines) > 2:
        removed = False
        start = 2
        while start < len(lines):
            candidate = lines[:start] + lines[start + size:]
            try:
                if klass("\n".join(candidate) + "\n") == target:
                    lines = candidate
                    removed = True
                    continue  # the next chunk now begins where this one was
            except RuntimeError:
                pass
            start += size
        if not removed:
            size //= 2
    return "\n".join(lines) + "\n"


def generate(seed: int, nodes: int, steps: int,
             campaign_every: int = 0) -> tuple:
    generator = Generator(random.Random(seed), nodes, steps, campaign_every)
    text = generator.run()
    return text, generator.stats


def run_case(cmd: list, seed: int, nodes: int, steps: int, save_dir: Path,
             work: Path, do_shrink: bool, campaign_every: int = 0) -> dict:
    start = time.perf_counter()
    generator = Generator(random.Random(seed), nodes, steps, campaign_every)
    try:
        text = generator.run()
    except InvariantViolation:
        # Keep the trace that led the model into the broken invariant.
        (save_dir / f"joint_model_seed{seed}_n{nodes}.txt").write_text(
            "\n".join(generator.lines) + "\n", encoding="utf-8")
        raise
    stats = generator.stats
    stats["campaign_every"] = campaign_every
    stats["generate_wall"] = time.perf_counter() - start
    stats["steps"] = len([line for line in text.split("\n") if line]) - 2
    stats["nodes"] = nodes
    stats["seed"] = seed
    # The identity of the generated text.  Another process must produce the
    # same text for the seed (`tools/joint_hash_order.py --layers` compares
    # these digests across hash seeds); `--trace-digests` prints them without
    # running the engine.
    stats["trace_sha256"] = hashlib.sha256(text.encode("utf-8")).hexdigest()
    moon, ref, equal, measured, sizes = compare(text, cmd, work)
    for key, value in measured.items():
        stats[key] = value
    stats["ok"] = equal
    if not equal:
        target = diff_class(moon, ref)
        raw = save_dir / f"joint_raw_seed{seed}_n{nodes}.txt"
        raw.write_text(text, encoding="utf-8")
        minimal = shrink(text, cmd, work) if do_shrink else text
        small = save_dir / f"joint_min_seed{seed}_n{nodes}.txt"
        small.write_text(minimal, encoding="utf-8")
        stats["class"] = target
        stats["raw"] = str(raw)
        stats["minimal"] = str(small)
    return stats


def fixed_traces(cmd: list, traces: list, save_dir: Path, work: Path,
                 do_shrink: bool) -> int:
    failures = 0
    for path in traces:
        text = Path(path).read_text(encoding="utf-8")
        moon, ref, equal, stats, _sizes = compare(text, cmd, work)
        if equal:
            print(f"[ok] {path}: MoonBit and the Python joint model agree "
                  f"({stats['output_lines']} lines)")
            continue
        failures += 1
        target = diff_class(moon, ref)
        raw = save_dir / ("joint_raw_" + os.path.basename(path))
        raw.write_text(text, encoding="utf-8")
        minimal = shrink(text, cmd, work) if do_shrink else text
        small = save_dir / ("joint_min_" + os.path.basename(path))
        small.write_text(minimal, encoding="utf-8")
        print(f"[FAIL] {path} class={target}")
        print(f"  raw    : {raw}")
        print(f"  minimal: {small}")
        print("  first differing lines:")
        for index, (a, b) in enumerate(zip(moon, ref)):
            if a != b:
                print(f"  {index}: moonbit: {a[:200]}")
                print(f"  {index}: python : {b[:200]}")
                break
    return failures


def describe(stats: dict) -> str:
    recovery = " ".join(f"{klass}={info['mean_us']:.0f}us" for klass, info
                        in sorted(stats.get("recovery_us", {}).items()))
    return (f"steps={stats['steps']} engine={stats['engine_wall_measured']:.2f}s/"
            f"{stats['maxrss'] / 1024:.1f}MB model={stats['model_wall']:.2f}s "
            f"exchanges={stats.get('exchanges', 0)} "
            f"fallback={stats.get('fallback_answers', 0)} "
            f"incremental={stats.get('incremental_answers', 0)} "
            f"snapshot_bytes={stats.get('snapshot_bytes', 0)} "
            f"reply_bytes={stats.get('reply_bytes', 0)} "
            f"fallback_bytes={stats.get('fallback_bytes', 0)} "
            f"regressed={stats.get('regressed_applies', 0)} "
            f"restarts={stats.get('restarts', 0)} crashes={stats.get('crashes', 0)} "
            f"rollbacks={stats.get('rollbacks', 0)} "
            f"compactions={stats.get('compactions', 0)} "
            f"campaigns={stats.get('campaigns', 0)} "
            f"max_tombstones={stats.get('max_tombstones_any', 0)} "
            f"phases={stats.get('convergence_phases', 0)} "
            f"imports={stats.get('device_imports', 0)} "
            f"trims={stats.get('trims', 0)} "
            f"history={stats.get('final_history', 0)} "
            f"tombstones={stats.get('final_tombstones', 0)} "
            f"[{recovery}]")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--layer", choices=sorted(LAYERS), default=None)
    ap.add_argument("--nodes", type=int, default=None)
    ap.add_argument("--steps", type=int, default=None)
    ap.add_argument("--cases", type=int, default=None)
    ap.add_argument("--seed", type=int, default=DEFAULT_SEED)
    ap.add_argument("--trace", action="append", default=[])
    ap.add_argument("--engine", default="", help='e.g. "moon run cmd/stress --"')
    ap.add_argument("--no-build", action="store_true")
    ap.add_argument("--no-shrink", action="store_true")
    ap.add_argument("--save-dir", default="/tmp")
    ap.add_argument("--work", default="")
    ap.add_argument("--json", default="")
    ap.add_argument("--keep-going", action="store_true")
    ap.add_argument("--dump-traces", action="store_true",
                    help="print every generated trace and do not run the engine")
    ap.add_argument("--trace-digests", action="store_true",
                    help="print nodes, steps, seed, lines and the sha256 of every "
                         "generated trace instead of running the engine")
    ap.add_argument("--campaigns", type=int, default=None,
                    help="after every N convergence phases, a full phase "
                         "(everyone back, two pull rounds) followed by a "
                         "fleet-wide compaction campaign (0: none; default is "
                         "the layer's setting, and for --nodes/--steps 1 from "
                         f"{CAMPAIGN_FROM_STEPS} steps on, else 0)")
    args = ap.parse_args()

    cmd = engine_command(args.engine, args.no_build)
    save_dir = Path(args.save_dir)
    save_dir.mkdir(parents=True, exist_ok=True)
    work = Path(args.work or save_dir / ("joint_work_%d" % os.getpid()))
    work.mkdir(parents=True, exist_ok=True)
    os.environ["JOINT_SAVE_DIR"] = str(save_dir)
    print(f"engine: {' '.join(cmd)}")

    if args.trace:
        return 1 if fixed_traces(cmd, args.trace, save_dir, work,
                                 not args.no_shrink) else 0

    if args.nodes and args.steps:
        plan = [(args.nodes, args.steps, args.cases or 1)]
        default_campaigns = int(args.steps >= CAMPAIGN_FROM_STEPS)
    else:
        layer = LAYERS[args.layer or "ci"]
        plan = layer["cases"]
        default_campaigns = layer["campaigns"]
    campaign_every = (args.campaigns if args.campaigns is not None
                      else default_campaigns)
    print(f"compaction campaigns: after every {campaign_every} convergence phase"
          if campaign_every else "compaction campaigns: none")
    results = []
    failures = 0
    for nodes, steps, cases in plan:
        for case in range(cases):
            seed = args.seed + nodes * 1000 + case
            if args.dump_traces or args.trace_digests:
                text, _stats = generate(seed, nodes, steps, campaign_every)
                if args.dump_traces:
                    sys.stdout.write(text)
                else:
                    print(f"trace\t{nodes}\t{steps}\t{seed}\t"
                          f"{len([line for line in text.split(chr(10)) if line]) - 2}\t"
                          f"{hashlib.sha256(text.encode('utf-8')).hexdigest()}",
                          flush=True)
                continue
            try:
                stats = run_case(cmd, seed, nodes, steps, save_dir, work,
                                 not args.no_shrink, campaign_every)
            except InvariantViolation as exc:
                failures += 1
                print(f"[FAIL] nodes={nodes} steps={steps} seed={seed}: the model "
                      f"broke an invariant: {exc}")
                results.append({"nodes": nodes, "steps": steps, "seed": seed,
                                "ok": False, "invariant": str(exc)})
                if not args.keep_going:
                    break
                continue
            results.append(stats)
            if stats["ok"]:
                print(f"[ok] nodes={nodes} seed={seed} {describe(stats)}")
            else:
                failures += 1
                print(f"[FAIL] nodes={nodes} steps={steps} seed={seed} "
                      f"class={stats['class']}")
                print(f"  raw    : {stats['raw']}")
                print(f"  minimal: {stats['minimal']}")
                print(f"  rerun  : python3 tools/joint_diff.py --nodes {nodes} "
                      f"--steps {steps} --cases 1 --seed {seed}"
                      + (f" --campaigns {campaign_every}" if campaign_every else ""))
                if not args.keep_going:
                    break
        if failures and not args.keep_going:
            break
    if args.dump_traces or args.trace_digests:
        return 0
    if args.json:
        Path(args.json).write_text(json.dumps(results, indent=1, sort_keys=True),
                                   encoding="utf-8")
    total_steps = sum(r.get("steps", 0) for r in results if r.get("ok"))
    if failures:
        print(f"[summary] {failures} failing case(s); "
              f"{total_steps} steps passed before that")
        return 1
    print(f"[summary] {len(results)} joint traces, {total_steps} steps in all: "
          f"MoonBit and the Python joint model agree")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
