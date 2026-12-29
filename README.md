# moonbit-crdt

**Conflict-free replicated data types (CRDTs) for MoonBit — with a cross-implementation differential testing harness.**

> Offline-first applications need data structures whose replicas can be edited
> independently and merged later **without a coordinator and without conflicts**.
> MoonBit's standard library has no such data structures. This package provides
> four of them — and, more importantly, a verification setup that checks they
> behave as specified, and that shows its own teeth when it does not.

[![license](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)
[![moon](https://img.shields.io/badge/moon-0.1.20261218-informational)](https://www.moonbitlang.com/download/)
[![moonc](https://img.shields.io/badge/moonc-1.0.0--rc3-informational)](https://www.moonbitlang.com/download/)
[![release](https://img.shields.io/badge/mooncakes.io-0.2.1-brightgreen)](https://github.com/kkkkikun/moonbit-crdt/releases/tag/v0.2.1)
[![author](https://img.shields.io/badge/author-kkkkikun-8250df)](https://github.com/kkkkikun)

### Quick Navigation (3-Minute Verification)

| What to inspect | Command / Link |
|---|---|
| Online Docs & Live Demo | [Documentation Site](https://kkkkikun.github.io/moonbit-crdt/) · [Offline Board Demo (`?compact=1`)](https://kkkkikun.github.io/moonbit-crdt/demo/?compact=1) |
| Install from `mooncakes.io` | `moon add kkkkikun/moonbit-crdt@0.2.1` ([Release v0.2.1](https://github.com/kkkkikun/moonbit-crdt/releases/tag/v0.2.1)) |
| Check & run core test suite | `moon check && moon test` (wasm-gc / JS / native suites in [CI](.github/workflows/ci.yml)) |
| Run end-to-end demos | `moon run cmd/main`, `moon run cmd/board`, `moon run cmd/sync`, `moon run cmd/certify`, `moon run cmd/examples` |
| Run JS/TS SDK examples | `bash tools/build_sdk.sh && node sdk/examples/minimal.mjs && node sdk/examples/compact.mjs` |
| Verify evidence & claims | `python3 tools/check_consistency.py` · [Proposal Alignment](docs/PROPOSAL_ALIGNMENT.md) · [Quickstart](docs/QUICKSTART.md) · [Changelog](CHANGELOG.md) |

---

## 1. What is in the box

| Type | Use case | Merge rule |
|---|---|---|
| `GCounter` | a counter that only ever grows (likes, views, events) | point-wise **max** over per-replica keys |
| `PNCounter` | a counter that also supports decrements | two grow-only counters, subtracted on read |
| `ORSet` | a replicated set where an element can be added *and* removed concurrently | **union of dots** + **union of tombstones**, minus every tombstoned dot + point-wise max of dot counters |
| `LWWRegister` | a replicated key/value map | keep the entry with the greater `(wall, counter, node)` |

The same package now also contains the v0.2 **offline board** built on these
primitives: `Board` (cards, columns, tags, deletion tombstones), `Session`
(injected writer identity, monotonic write clock, restart/restore), and a
versioned snapshot format with separate exchangeable and local-recovery
records.  `moon run cmd/board` walks the restart-and-exchange path; the
reproducible commands are in [docs/QUICKSTART.md](docs/QUICKSTART.md).

A JS/TS SDK ([`sdk/`](sdk/), S4-1) exposes the same `Session` semantics to
Node and browsers: one MoonBit bundle plus a thin stateful wrapper whose
stored state is exactly the three strings the browser host persists (local
record, per-writer progress, retained change log).  Building and running it
is in the Quick start below; the examples live in `sdk/examples/`.

The 0.2.0 cycle layers three more pieces on top of the board:

* **Incremental sync** (C02/S1): `sync_request` / `answer_sync` /
  `apply_sync_reply` exchange only the changes a replica is missing, with a
  full-snapshot fallback when history has been trimmed or the requester is
  behind an authenticated barrier.  Demos in `moon run cmd/sync` and §8 of
  [docs/QUICKSTART.md](docs/QUICKSTART.md).
* **Cross-device transport** (S2): a forwarding-only WebSocket relay
  (`cmd/relay`) that never parses board state; the browser host opts in with
  `?relay=ws://host:port/ws`.  Protocol and envelope in
  [docs/RELAY_RFC.md](docs/RELAY_RFC.md).
* **History compaction** (S3): hosts can certify a causally stable barrier
  and reclaim tombstones plus their own trimmed history; lagging replicas
  fall back to one full snapshot and reset.  Semantics and invariants I1–I8
  in [docs/HISTORY_COMPACTION_RFC.md](docs/HISTORY_COMPACTION_RFC.md).
* **Host certification** (F01): `certify_compaction` turns per-device
  progress and adapter-capability reports into a barrier, or refuses with a
  reason — a missing writer, a stale report, or an unknown/v1 adapter never
  reclaims a tombstone.  `certify_and_compact` is the default for a host
  (G04-A): it certifies and, in the same call, compacts under the barrier it
  has just certified, so nothing can change in between and a refusal changes
  nothing.  `moon run cmd/certify` walks the certified room, the stale-report
  contrast, an unknown adapter, an old-backup restore on a new device, and a
  device that joined after a certification was shown.
* **Certification in the SDK and the browser host** (G04): the same contract
  reaches JavaScript.  `Session.certifyAndCompact(reports)` takes an explicit
  roster of device reports, certifies and compacts in one operation on the
  state as it is at that call, and returns the reason instead of compacting
  when a known writer is missing or an adapter is unknown or v1 — the stored
  state stays as it was.  `certifyCompaction` only previews a barrier,
  `compactionCandidate` is what this device alone may assume, and `compact`
  is the trusted primitive that applies a barrier without asking where it
  came from; the three are kept apart because a barrier is good only for the
  state it was computed on, and a device that joined since the preview makes
  the same call refuse.  The browser panel's Compact and Trim certify again
  inside the transaction that writes, on the stored state and the roster as
  they are at the click.  `trimHistory`, `importSnapshot`, `diagnostics` and
  `applySyncReport` (fallback / regressed / dropped-edit count) complete the
  path.  The browser host answers a peer that announced
  v2 with the v2 reply and anyone else with the v1 reply, and never builds a
  roster from who is online.  `node sdk/examples/compact.mjs` and
  `?compact=1` on the board page walk the whole story; the contract itself is
  in [docs/SYNC_DELETE_METADATA.md §7](docs/SYNC_DELETE_METADATA.md).
  Any name the engine accepts may be a writer, `__proto__`, `constructor` or
  `toString` included: every writer-keyed value the SDK returns has no
  prototype, so such a name is an ordinary key.  Sequence numbers and clocks
  come back as JS Numbers only while they are exact (up to
  `Number.MAX_SAFE_INTEGER`); beyond that the SDK throws instead of
  rounding, and the `raw` text API keeps every digit.
  `sdk/examples/special_names_flow.js` pins both down and runs as part of
  `compact.mjs` and `compact.html`.
* **A writer that has run out of numbers** (G04-C): the logical clock, every
  sequence number and every count is a non-negative `Int64`, and nothing
  reads one with wrap-around any more — a record, snapshot, reply or trace
  whose clock is negative or beyond `Int64` is refused as malformed.  The
  largest clock is a legal state: it reads, exports and still receives, and
  every own write is refused.  The checked writes say why —
  `try_create_card`, `try_rename_card`, `try_move_card`, `try_add_tag`,
  `try_remove_tag` and `try_delete_card` return
  `Result[_, WriteRefusal]` (`ClockExhausted`, `ClockInvalid`,
  `CounterExhausted`, `MissingCard`, `DeletedCard`) — and the 0.2.0 writes
  keep their signatures and answer `""` or `false`.  Nothing is reset,
  renamed or dropped to keep a device writing: the browser host and the
  relay client leave a stored record they cannot read exactly as it is and
  say so, and the JS SDK throws
  `moonbit-crdt SDK operation failed: error clock exhausted: …` with the
  stored state untouched.  `sdk/examples/clock_flow.js` walks the public
  path and runs as part of `compact.mjs` and `compact.html`;
  `moon run cmd/certify` shows the MoonBit side.
* **Recovery trace replay** (F02): `moonboard-trace-v2` adds `certify`,
  `compact`, `sync` and field/count checkpoints; the replay records the trace
  version, the certified barrier, why a peer fell back (`no-progress`,
  `regression`, `history-gap`), how many edits the reset dropped, and the
  final fields.  The browser exports the same synthetic trace and previews
  the MoonBit replay; `Session::sync_decision` names the fallback reason
  without changing any state.

All four provide the three algebraic laws that make a CRDT usable:

* **commutative** — `merge(a, b) == merge(b, a)`
* **associative** — `merge(merge(a, b), c) == merge(a, merge(b, c))`
* **idempotent** — `merge(a, a) == a`

**These laws hold under two preconditions that the library does *not* enforce.**
They are the caller's responsibility, and §3.1 / §3.4 say exactly what breaks
when they are violated:

1. **Every replica writes only its own counter key.** `GCounter::inc` accepts
   any key. If two replicas write the same key concurrently, the point-wise
   maximum silently discards the smaller increment.
2. **Every node id is unique.** `LWWRegister::set` takes the node id as an
   argument. If two replicas use the same id with the same `(wall, counter)`,
   the tie-break cannot decide between them and `merge(a, b)` may differ from
   `merge(b, a)` — the library stops converging, silently.

They are checked by the verification layers in [§4](#4-how-do-we-know-it-works):
unit and property tests, a cross-implementation differential harness, fault
injection, and a coverage report.

---

## 2. Quick start

```bash
# 1. install the MoonBit toolchain
curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash
export PATH="$HOME/.moon/bin:$PATH"

# 2. run the demos
moon run cmd/main
moon run cmd/board
moon run cmd/trace
moon run cmd/sync      # C02/C04: incremental, full fallback, then incremental again

# 2b. build and run the JS/TS SDK examples (needs node ≥ 18 where they run)
bash tools/build_sdk.sh
node sdk/examples/minimal.mjs   # Node example; sdk/examples/minimal.html runs in a browser
node sdk/examples/compact.mjs   # G04: refused without a confirmation, reclaimed with one, old-backup recovery;
                                # G04-B: writer names a plain object cannot hold, sequence numbers beyond 2^53
                                # G04-C: a writer out of numbers refuses by name; a saved clock outside Int64 is not read
                                # sdk/examples/compact.html runs the same flows in a browser

# 2c. the three proposal scenarios as one executable (S4-2, quoted on the doc site)
moon run cmd/examples

# 2d. check the doc site skeleton (docs/site/): links, anchors, navigation
python3 tools/check_site_links.py

# 2e. host certification and old-backup recovery (F01): per-device confirmation,
#     barrier, stale/unknown-capability refusal, new-device restore + reset
moon run cmd/certify

# 2f. recovery trace replay (F02): the same artefact the browser exports,
#     with the recorded barrier, fallback reason, dropped count and fields
moon run cmd/trace -- --sample-recovery
moon run cmd/trace -- "$(cat samples/trace_recovery_v2.txt)"

# 2g. same-task ecosystem comparison (F03): two minimal consumers
#     (this library vs mizchi/converge@0.3.1); first run needs mooncakes.io
bash tools/ecosystem_compare.sh

# 2h. the G04 host contract over the stored triple: browser-entry and SDK
#     cores (js target; the CI asserts the SDK core count)
moon test --target js cmd/web/entry
moon test --target js cmd/sdk/core

# 3. run the test suite (132 tests: 46 unit + 10 property + 76 regression)
moon test

# 3c. the native suites (gated by tools/check_relay_tests.py, count asserted)
python3 tools/check_relay_tests.py                    # relay (S2-2)
python3 tools/check_relay_tests.py --suite stress     # joint-fault trace engine (G05)
python3 tools/check_relay_tests.py --suite relayclient  # relay client state model (S2-3, G04-C)

# 3b. candidate source archive + empty-directory install check (B05/H10)
bash tools/make_candidate.sh --commit HEAD   # explicit commit; fixed metadata + manifest + .sha256
bash tools/candidate_repro_test.sh HEAD      # untracked/dirty excluded; two clean clones identical
bash tools/candidate_install_smoke.sh HEAD   # empty dir install + consumer + packaged CLI

# 4. run the benchmarks
moon bench
moon run cmd/loads      # C01 full-state baselines (small/large/offline)
moon run cmd/growth -- --steps 1000 --policy reclaim   # F04 history-growth harness (none / trim / reclaim)

# 5. run the cross-implementation differential harness
python3 tools/fuzz_diff.py --cases 2500 --seed 20261124

# 6. check that the harness would actually catch a defect (fault injection)
python3 tools/fault_injection.py --project . --work /tmp/c05_fault_injection

# 6b. check that the sync tests catch a broken delete, a missing fallback,
#     a trimmed log judged by its first entry or a lost log taken for complete
python3 tools/sync_fault_injection.py

# 6c. check that the S3 compaction tests catch a reclaim-too-early or a
#     missing regression reset
python3 tools/compaction_fault_injection.py

# 6d. F04 history-growth matrix: 1k / 10k / 100k steps x none / trim /
#     reclaim, about 20 minutes (GROWTH_STEPS=1000 for a smoke run), then the
#     final view of the 1,000-step run against the independent board model
bash tools/growth_bench.sh

# 7. check that the generated traffic reaches the branches under test
python3 tools/coverage_report.py --cases 2500 --seed 20261124
```

Using it from another MoonBit project:

```sh
moon add kkkkikun/moonbit-crdt@0.2.1
```

[0.2.1](https://github.com/kkkkikun/moonbit-crdt/releases/tag/v0.2.1) is available on Mooncakes. See [CHANGELOG.md](CHANGELOG.md) for release notes and migration details from `0.1.0` (`Board.deleted`).

Tried it from a fresh directory? The ten-minute script is
[`docs/TRIAL.md`](docs/TRIAL.md); please tell us how long it took and where
you got stuck, using the
[trial report template](https://github.com/kkkkikun/moonbit-crdt/issues/new?template=trial-report.md).

```moonbit
import { "kkkkikun/moonbit-crdt" }

let counter = @moonbit-crdt.GCounter::new().inc("node-1", 1L)
let other = @moonbit-crdt.GCounter::new().inc("node-2", 1L)
let merged = @moonbit-crdt.GCounter::merge(counter, other)
println(merged.value())   // 2
```

If the registry is unreachable (offline or mirror-only environments), the
workspace fallback in [docs/QUICKSTART.md §2](docs/QUICKSTART.md) resolves the
same import from a local checkout.

---

## 3. The data structures

### 3.1 `GCounter` — grow-only counter

State is a map `replica → count`. A replica **only ever writes its own key**,
so two replicas never write the same key concurrently and no conflict can
arise. Merging therefore takes the point-wise maximum: the newest value of
each key wins, the stale one is discarded, and nothing is lost.

> **Caller guarantee.** "Only ever writes its own key" is *not* enforced by the
> library — `inc(replica, delta)` will happily write any key you name. If two
> replicas write the same key, the point-wise maximum keeps the larger of the
> two and the smaller increment is silently lost. The property is a precondition
> of the merge rule, not a guarantee the library provides.

### 3.2 `PNCounter` — counter with decrements

Built from two grow-only counters, one for increments and one for decrements.
The value is `positive.value() - negative.value()`.

A single *signed* counter would need a merge rule that decides which side
"won" — precisely the conflict a CRDT must avoid. Splitting the state removes
the conflict by construction: subtraction happens only at read time, on a
single replica.

### 3.3 `ORSet` — observed-remove set with **durable** removal

Every `add` mints a unique **dot** `<replica>#<seq>` and attaches it to the
element. The set therefore has three parts:

* `elems` — element → the dots that are currently **live**,
* `tombstones` — element → the dots that have been **removed**,
* `counters` — replica → the next sequence number for that replica.

`remove(elem)` moves every dot of `elem` that the removing replica has
**observed** from `elems` into `tombstones`. `merge` unions the dots *and* the
tombstones and then **drops every dot that some replica has tombstoned**. An
element is present iff at least one non-tombstoned dot is attached to it.

That gives the two halves of the observed-remove contract:

* **A removal that was observed is durable.** The tombstone travels with the
  state, so merging with a replica that still holds the old dot does **not**
  bring the element back — not in either merge direction, and not on the
  replica that performed the removal.
* **A concurrent add that was never observed wins.** A replica that adds the
  element while another replica removes it mints a *new* dot that the remover
  has never seen; a removal cannot tombstone a dot it does not know about, so
  the element survives. That is the add-wins behaviour, and it falls out of the
  representation rather than being special-cased.

Both halves are visible in the canonical form, which renders three sections:

```
<live dots>|<tombstoned dots>|<dot counters>
```

so a removal and its durability can be read straight out of the canonical
string (this is the demo in `cmd/main`):

```
A          = lamp=A#0,A#1||A=2        # A holds two live dots
B          = lamp=|lamp=A#0|A=1       # B removed the dot it had seen (tombstone)
merged     = lamp=A#1|lamp=A#0|A=2    # A#0 is dead; A#1, never observed, is alive
```

The per-replica dot counters are merged with a point-wise maximum as well: if
they could go backwards, the same dot could be minted twice after a merge and
the set would lose track of it. The counters are part of the canonical form
too, so that this invariant is *observable* rather than merely asserted.

### 3.4 `LWWRegister` — last-writer-wins register

Each key maps to `(wall, counter, node, value)`. The merge keeps the entry
with the greater timestamp, comparing `wall` first, then `counter`, then the
`node` id.

* **The timestamp is supplied by the caller.** `set(node, key, value, wall,
  counter)` takes both components; the library contains **no clock**. The
  `(wall, counter)` pair is the timestamp *format* a hybrid logical clock
  produces, but producing it — advancing the counter inside one millisecond,
  clamping `wall` to `max(local_wall, last_seen_wall)` — is the caller's job.
* **The node id is the last tie-break, and it must be unique.** The library
  does not check it. With distinct node ids, `(wall, counter, node)` is a
  **total** order, so concurrent writes resolve to the same winner on every
  replica. If two replicas use the *same* node id with the same
  `(wall, counter)`, the order is no longer total: `merge(a, b)` may differ
  from `merge(b, a)` and the replicas silently stop converging.
* **The node id is compared in plain code-unit order**, not with the host
  language's built-in string comparison. MoonBit's built-in `>` is
  *numeric-aware* (`"node-10" > "node-2"` is true in MoonBit, false in
  Python), so using it would make two implementations of the same
  specification elect **different** winners. The order is spelled out
  explicitly — see `lexical_cmp` in `canonical.mbt`.

`wall` and `counter` are `Int64`, not `Int`: MoonBit's `Int` is 32-bit, and a
millisecond timestamp does not fit in 32 bits.

---

## 4. How do we know it works?

Several layers, each able to catch what the others cannot — and each able to
say out loud when it *cannot* catch something.

All of them are wired into CI: `.github/workflows/ci.yml` runs `moon check`,
`moon test`, `moon bench`, the differential harness, the coverage report, the
fault injection and the demo on every push and pull request — with smaller
case counts, because CI is a smoke test rather than the measurement run.

The first run of this workflow on the branch that introduced it
([run 45397878777](https://github.com/kkkkikun/moonbit-crdt/actions/runs/45397878777))
went green in 28 s and reported, in that order:

```
Total tests: 33, passed: 33, failed: 0.
[summary] 1200 cases compared, 0 mismatch(es)
[lww]   node-decided conflicts : 236 / 300 cases
[ok] the generated traffic reaches both branches the harness claims to test
[verdict] 2/2 injected faults detected by the differential harness
```

(That run predates the three regression tests added by the fourth review —
**33 was the count at that time**; the current suite has **132**, and the number
in `evidence/moon_test.log` is the one that describes the current tree.)

The last two lines matter more than the first one: the coverage report and the
fault injection are the two steps that can turn a green run red — the first
when the generated traffic stops reaching the branch it claims to test, the
second when the harness stops catching defects it is supposed to catch.

**A green `moon test` is not enough on its own.** Measured on MoonBit
0.1.20261119: deleting `moon.pkg` makes `moon test` **and** `moon check` exit
**255**; deleting only the *test file* (leaving `moon.pkg` intact) makes
`moon test` exit **0** having found nothing at all. A green exit code is
therefore not, by itself, evidence that the suite ran — so the **test count**
is asserted against this README by **one** checker,
`tools/check_consistency.py`, which both `tools/regenerate_evidence.sh` and CI
call. Neither the script nor CI can drift from the other, and neither can
drift from this document.

### 4.1 Unit tests — `crdt_test.mbt`

Concrete semantics of every operation, pinned down one by one — **132 tests in
total** (46 unit, 10 property, 76 regression).  `crdt_test.mbt` covers the four
primitives; `board_test.mbt` covers the v0.2 session, card merge, tags,
deletion, snapshot v1, restart and clone paths (A02–A06) plus the B04
application trace replay; `sync_test.mbt` covers C02 incremental sync
(single-card payload, delete tombstone — including a concurrent tag add on the
deleted card — tag add/removal with a concurrent add-wins case,
duplicate/out-of-order replies, restart-gap fallback and rejected messages);
`compaction_test.mbt` covers S3-2 (a certified per-writer barrier trims the
change log and reclaims covered tombstones, refuses barriers above local
progress, round-trips the v2 snapshot, and falls back to a full snapshot once
after trimming), S3-3 (the v2 local recovery record keeps the barrier and
tombstone writers across a restart; a regressed replica resets to the
compacted world, keeps its post-barrier edits on live cards, drops and counts
edits on barrier-deleted cards, falls back once and returns to incremental,
and a past-barrier peer takes the unchanged path) and S3-4 (a requester below
the barrier in a foreign writer is reset; late renames and old snapshots
cannot resurrect a reclaimed card; concurrent deletes plus a long-offline
regressed replica converge with no resurrection; compaction without deletes
keeps the view and edits byte-identical; v1 answers degrade to the
no-compaction world).  `tools/compaction_fault_injection.py` proves those
tests can fail: a reclaim that ignores the barrier, a reclaim that ignores
whether the card's creation is covered (G05) and a removed regression
reset are injected into a scratch tree, and the covering tests (S3-2
not-covered tombstone, the G05 creation-coverage test, S3-3 I2 and I3)
must fail and be named;
`reclaim_test.mbt` covers the G05 creation-coverage rule for tombstone
reclaim: a tombstone whose delete the barrier covers but whose card creation
it does not (a member that received the card by a pushed snapshot has no
progress for its creator) is kept, so a backup taken before the deletion
cannot resurrect the card after the compaction, while a tombstone whose
creation is covered is reclaimed and the stale pre-barrier copy is dropped;
`integer_safety_test.mbt` covers G04-C: every number the engine reads is a
non-negative `Int64` (a local record's clock from 0 to the largest, anything
else refused as malformed; a sync request with an out-of-range watermark is a
bad request; a reply, a v2 snapshot or a change log carrying a negative or
wrapped number is refused or ignored; a negative barrier entry or confirmed
progress is refused by name; a tag counter at the largest `Int64` refuses one
more tag), the largest clock reads and exports while every write fails and
every stored artifact stays as it was, one below it issues the largest time
exactly once, legal clocks around 2^53 save and restart without losing a
digit, the checked writes name their refusal while the 0.2.0 ones answer `""`
or `false`, and the replay engine refuses a negative or out-of-range start
clock;
`certify_test.mbt` covers F01 host certification: a fully confirmed room
authorizes a barrier that reclaims the observed delete, a stale member report
keeps the tombstone, a missing member or an unknown/legacy adapter refuses
certification, an old backup restored on a new device keeps its own writer and
resets exactly once (one dropped edit, Y keeps both the offline title and the
`done` column), and a restored backup never reuses an old operation time;
`recovery_test.mbt` covers F02 trace replay: the sample's byte-exact output
(version, barrier, `no-progress`/`regression`/`incremental` reasons, dropped
count, final fields), an out-of-order stale pull that cannot resurrect the
reclaimed card, duplicate deliveries, v1 compatibility, and tampered
checkpoints that must fail the replay; `history_floor_test.mbt` covers the
F04 history floor: a compacted log whose first entry skips a sequence still
answers incrementally, an empty compacted log answers a caught-up peer
incrementally, a peer below the floor still gets the snapshot once, the
exported change log carries its floor and a rebuilt session keeps it, a wider
export lowers it while an import without a floor line never does, and
`forget_history` keeps lagging peers on the snapshot path; its five G05 cases
keep a log lost by a record-only restore (a crash) a gap through a regression
reset, a compaction, a trim and a host restart that stores the empty log —
`tools/sync_fault_injection.py` proves the first of these can fail by judging
a trimmed log by its first entry again, and that the G05 cases can fail by
dropping the lost range from the gap test; `reacquire_test.mbt` covers the G05
re-acquire rule: own operations recovered from a peer after a rollback close
the hole they leave in the log (a lagging peer gets the full snapshot, a
caught-up peer keeps the incremental path) while a larger clock hint alone
leaves the path alone, and the clock never stays below the raised watermark,
so a restart from the record alone keeps it (a peer inside the lost range
still gets the snapshot); `growth_test.mbt` covers log-only
trimming (`Session::trim_history`) and the tombstone metric: trimmed fields
and tombstones still reach a peer below the floor through one full snapshot
while a peer at the floor keeps getting incremental replies, and a skipped
own sequence after a trim is not a gap;
`upgrade_test.mbt` reads the
fixed v1 legacy snapshot and local record, catches up after a restart, and
covers the dropped-history fallback (D01 local matrix); `sync_stress_test.mbt`
runs a fixed-seed three-replica stress with restarts and stale replies,
checking every card's LWW winner, tombstones and final convergence.

### 4.2 Property tests — `crdt_test.mbt` (QuickCheck)

Every algebraic law is stated as a property over **random** inputs:

> `property: gcounter merge is commutative` ·
> `property: gcounter merge is associative` ·
> `property: gcounter merge is idempotent` ·
> `property: gcounter value never decreases when merging` ·
> `property: pncounter merge is commutative and idempotent` ·
> `property: orset merge is commutative` · `… idempotent` · `… convergence` ·
> `property: lwwregister merge is commutative and keeps the maximum` ·
> `property: world replay is deterministic`

**How large are these properties, exactly?** MoonBit's `quickcheck` driver
runs with `count = 100` and `seed = 37`, and both are fixed. Each of the ten
properties is therefore checked against **100 generated cases**, and because
the seed is fixed, **every run checks the same 100 cases**. That makes the
runs reproducible, but it also means the property suite explores *one* batch of
inputs rather than a growing sample: a defect that only shows up on inputs the
fixed seed does not produce will not be found here. Varying the traffic is the
job of the differential harness (§4.3), which takes the seed as a parameter
and was run with four different seeds.

### 4.3 Cross-implementation differential harness — `tools/`

A property test can only prove that the implementation does what the property
says. If the property and the implementation share a mistake, both are wrong
together. A **differential test** against a second implementation of the same
contract is the way to look for that — but only to the extent that the two
implementations are genuinely independent, and it is worth being precise about
where they are and are not.

```
tools/reference_crdt.py   the reference implementation (Python)
tools/fuzz_diff.py        generates random operation streams, replays each of
                          them through BOTH implementations, compares the
                          canonical output byte for byte, and shrinks any
                          disagreement down to a minimal reproduction
```

**Where the two implementations are independent — and where they are not.**
The independence is *not* uniform across the four types, so the harness's
proof power differs by type:

| Type | Python side | Independent? |
|---|---|---|
| `ORSet` | keeps a per-element **causal context** and computes liveness with the **ORSWOT / 2P-Set** rule `live = (live_a ∩ live_b) ∪ (live_a \ seen_b) ∪ (live_b \ seen_a)` | **Yes — a different algorithm.** The MoonBit side stores tombstones and filters the merged dot set by them. Two different formulations of the same contract, so a mistake on either side surfaces as a mismatch. |
| `GCounter` | point-wise max over per-replica keys | **No — the same rule**, re-implemented in another language with another data structure (`dict` vs `Map`). |
| `PNCounter` | two grow-only counters, subtracted on read | **No — the same rule.** |
| `LWWRegister` | keep the greater `(wall, counter, node)`, compared in UTF-16BE order | **No — the same rule.** The *order* is pinned down explicitly on both sides, so this is language-level independence only. |

So, precisely:

* for the **OR-Set**, the differential test is an **algorithmic** cross-check
  and can catch a semantic mistake in either implementation;
* for the **counters and the register**, it is a **language-level** cross-check
  and can catch differences in integer width, collation, argument-count guards
  and map iteration order — but it **cannot** catch a mistake that both sides
  make in the same way.

This is precisely why the harness was not left to carry the semantics on its
own: the first version of `reference_crdt.py` copied the MoonBit merge rule
verbatim, and therefore shared the MoonBit implementation's own bug — the
element came back after a removal on *both* sides, and no number of cases
could tell. The Python side was rewritten against the ORSWOT / 2P-Set
causal-context rule, and the removal bug is now caught by the harness (§4.4).

**Result on the development machine** — 18,000 randomly generated cases across
four seeds and four operation-length profiles, zero disagreements:

| seed | cases/family | max ops | cases compared | mismatches |
|---|---|---|---|---|
| 20261124 | 2500 | 12 | 10000 | 0 |
| 777 | 1000 | 12 | 4000 | 0 |
| 31337 | 400 | 40 | 1600 | 0 |
| 42 | 600 | 25 | 2400 | 0 |

**What that number does and does not mean.** The *volume* is the same before
and after the OR-Set rewrite, but the *proof power* is not:

* **before** the fix, the Python side used the MoonBit side's own merge rule,
  so for the OR-Set these 18,000 cases compared an implementation with a copy
  of itself — they could not have detected the removal bug;
* **after** the fix, the Python side computes liveness with a different
  algorithm, so the same 18,000 cases are a real cross-check of the removal
  contract, and the result is backed by the fault-injection evidence below.

The generator was also changed to produce the situations that matter: the
replica alphabet deliberately includes multi-character ids (`node-2`,
`node-10`), and a large share of the LWW streams contain a write conflict
that *only* the node id can decide.

(raw logs in [`evidence/`](evidence/))

#### Defects the verification setup actually found

Each one is pinned by a test, so it cannot come back silently.

| # | Defect | How it was found | Why it mattered | Fix | Pinned by |
|---|---|---|---|---|---|
| 1 | `LWWWorld::apply` required 5 tokens before applying an operation, but a `merge` operation has **3** — so **every merge was silently dropped** and the LWW world never merged anything | differential harness, minimal case `lww\|shrink\|merge A C` | the LWW path was completely dead; unit tests had not covered it because they exercised the type directly, not the world model | arity guard corrected to 3, `set` checked separately for 6 | `regression: lww world applies merge operations` |
| 2 | The two implementations disagreed on whether a merge **source** that does not exist becomes visible in the canonical output | differential harness, minimal case `lww\|shrink\|merge A B` | an ambiguous canonical form makes differential comparison unreliable — the spec was silent | spec tightened: a replica appears in the output iff some operation wrote to it or merged into it; both implementations follow it | `regression: merging from an unknown replica does not publish it` |
| 3 | A negative delta was accepted by `GCounter::inc`, which broke the **grow-only** invariant: the total value could *decrease* after a merge | property test (`gcounter value never decreases when merging`), counterexample `[0, 1159266240, 988463898]` | a silent violation of the type's central invariant | negative deltas are rejected and documented; regression test added | `regression: gcounter rejects negative deltas` |
| 4 | The LWW tie-break was ignored by one of the property statements | property test (`lwwregister merge is commutative …`) | the property was wrong, not the library — but it hid the fact that the tie-break is the *node id* | property corrected to mirror the library's total order | `regression: lww tie-break is the node id` |
| 5 | The canonical order used MoonBit's **built-in** string comparison, which is **numeric-aware** (`"C#10" < "C#2"` is *false* in MoonBit, *true* in Python) | differential harness, long-stream run (`max_ops=40`, seed 31337) — the two implementations ordered the same dots differently | a canonical form that is not language-independent cannot be compared across implementations; every long case with a double-digit dot number would mismatch | the order is now **defined explicitly** as UTF-16 code unit order on both sides (`lexical_cmp` in MoonBit, UTF-16BE sort key in Python) | `regression: canonical order is plain lexicographic, not numeric-aware` |
| 6 | The canonical encoding was **not injective**: the key sets `{a, b}` and `{a=1;b}` both rendered as `a=1;b=2`, so two different states compared equal | independent review probe | the harness compares canonical strings — states that render the same string are invisible to it | keys and values are percent-escaped (`;` `=` `|` `%`), on both sides | `regression: canonical pairs are escaped, so the encoding is injective` |
| 7 | **OR-Set removal was not durable**: `remove` dropped the dots instead of recording them, so merging with a replica that still held the old dots brought the element **back** — on the replica that had removed it | independent review probe; now reproduced on demand by fault injection | the observed-remove contract was broken: a removal that *was* observed could be undone | `ORSet` keeps `tombstones`; `remove` moves the observed dots into them; `merge` unions them and drops every tombstoned dot; the canonical form renders them | `orset: removal is durable — merging with a stale replica does not resurrect it` |
| 8 | The **LWW tie-break** used the host language's numeric-aware built-in comparison, so the MoonBit implementation and the Python reference elected **opposite winners** for the same concurrent write | independent review probe; now reproduced on demand by fault injection | the total order was not language-independent, so two implementations of the same specification disagreed on the winner | `ts_greater` compares the node id with `lexical_cmp` (UTF-16 code unit order); the Python side uses the UTF-16BE sort key | `lwwregister: the node tie-break is plain lexicographic, not numeric-aware` |

The classes are deliberately mixed: implementation defects (1, 3, 7, 8),
specification defects (2, 4) and canonical-format defects (5, 6) — and none of
them is visible from a single-implementation test suite.

**Application-level trace differential (B04).** The table above compares the
four primitives on generated operation streams. The board application is
compared on the artefact the browser demo downloads: a line-oriented
`moonboard-trace-v1` log of local operations and snapshot deliveries.
`cmd/trace` replays it through the public `Session` API (the `cmd/replay`
grammar is untouched), and `tools/reference_board.py` replays it from the
format contract with the independent board model. `tools/trace_diff.py`
generates multi-replica traces from a fixed seed, compares byte for byte, and
shrinks a failure to a minimal trace while printing the seed and rerun command.

Measured on 2026-12-04: 200 generated traces at seed 20261124, zero
mismatches; the fixed `samples/trace_v1.txt` is byte-identical across the
browser preview, the CLI and the Python model. The first run found a defect in
the *reference* board: a merged board shared `Card` objects and a local write
mutated the peer's state. The reference now replaces cards immutably, matching
the MoonBit value semantics.

### 4.4 Fault injection — can the harness actually fail?

"18,000 cases, 0 mismatches" is only evidence if the harness *would* have
reported a mismatch had the implementation been wrong. `tools/fault_injection.py`
answers exactly that question: it copies the project into a scratch directory,
injects a **known** semantic defect into the MoonBit implementation, and runs
the harness against the copy. The harness must fail, print the mismatching
case and shrink it to a minimal reproduction.

Two faults are injected — the two most serious defects in the table above
(7 and 8):

| Injected fault | Result | Minimal reproduction found |
|---|---|---|
| `S1` — the tombstone filter is neutered, so a removed element comes back | **DETECTED** (800 cases, **299** mismatches) | `orset\|shrink\|add node-2 x;merge node-10 node-2;rem node-2 x;merge node-2 node-10` |
| `S2` — the node tie-break falls back to MoonBit's numeric-aware built-in comparison | **DETECTED** (800 cases, 28 mismatches) | `lww\|shrink\|set node-2 k1 v3 h !;set node-10 k1 v2 h !;merge node-2 node-10` |

Note how much louder `S1` is now: **299 of 800 cases** diverge, where before the
generator was improved it was 1. That is the point of generating the removal
scenario deliberately instead of hoping for it — a harness that finds a defect
once in 800 runs is one typo away from missing it.

```
[verdict] 2/2 injected faults detected by the differential harness
```

The script never modifies the project it is given, and it exits non-zero if
any injected fault goes unnoticed.

(raw log: [`evidence/fault_injection.log`](evidence/fault_injection.log))

### 4.5 Coverage — did the traffic reach the branch under test?

A differential harness that never generates the situation it claims to test is
worse than no harness: it reports "0 mismatches" and the reader concludes the
property was verified. `tools/coverage_report.py` answers that question for
the two situations that decide this project's correctness:

| Branch | Why it matters | Measured (2500 cases/family, seed 20261124) |
|---|---|---|
| LWW conflict decided **only by the node id** | the exact case a wrong tie-break breaks (defect 8) | **1956 / 2500** cases |
| LWW conflict decided by the **counter** (same wall, different counter) | the middle layer of the `(wall, counter, node)` order — untested until the fourth review | **1983 / 2500** cases |
| OR-Set removal that is **resurrectable** — a removal followed by a merge with a replica that still holds the removed dots (the tool measures this at **element** level — see the note below) | the exact case a forgotten removal breaks (defect 7) | **5275** durable removals observed, of which **4360** are resurrectable |
| OR-Set removal of an element **that no other replica holds** | the case a removal that never propagates breaks — the removal has to reach every replica | **4448** removals |
| a **negative** value in the traffic | an implementation that accepted a negative increment would be invisible | **366 / 2500** cases |
| a value **above 26** in the traffic | an implementation that truncated a counter to 32 bits would be invisible | **2124 / 2500** cases |

The script **exits non-zero** when a branch is never reached, so "0
mismatches" can never be green for lack of coverage.

This layer is what keeps the volume honest: without it, "18,000 cases" could
mean "18,000 cases that never exercise the tie-break at all".

Two things about this table are worth stating plainly, because the fourth
review found both:

* **It measures the traffic the harness actually compares.** The report and
  the harness call the same `fuzz_diff.generate_cases()` with the same seed,
  case count and family order. An earlier version of this file generated its
  *own* stream, so its numbers described a different set of cases than the
  ones the "0 mismatches" claim rested on.
* **It implements the definition it claims.** "Resurrectable" means: a durable
  removal that is *followed* by a merge which brings the element back from a
  replica that still holds it. The earlier version counted any removal whose
  element was held by another replica at *some* point in the stream, without
  requiring the merge to happen after the removal — that over-counted by more
  than four times (343 against a true count of **77** for the same traffic).
* **It is an element-level proxy, and this is the honest caveat.** The wording
  in the table ("a replica that still holds the removed **dots**") describes
  the *dot-level* truth; what `tools/coverage_report.py` tracks is the
  **element**. The two do not coincide exactly: a merge can bring one dot of
  an element back while the element's other dots stay tombstoned — the
  element-level rule calls that "resurrectable", the dot-level rule does not.
  On the same traffic (2500 cases/family, seed 20261124) the gap between the
  two readings is small — of the order of a few percent — so the "4.4×
  over-count" defect the fourth review found is gone.
  **This file deliberately does not quote a dot-level number.** A dot-level
  count is not reproducible from this repository: it depends on how the
  simulation represents the causal context, and two independent
  implementations of the same prose definition produced noticeably different
  numbers (the reviews recorded ≈4084 and ≈4302 on the same traffic).
  A figure no one in this repository can re-run is not a verifiable figure, so
  the only number quoted here is the element-level one the tool produces and
  `evidence/coverage_report.log` contains.

The last two rows of the table exist because the operation grammar used to be
letters only (`a` = 1 … `z` = 26). That alphabet cannot express a negative
number or a number above 26, so an implementation that accepted a negative
increment, or one that truncated a counter to 32 bits, would have passed the
differential harness unnoticed. The value table now also carries `!` = -1,
`@` = -2, `A` … `Z` = 27 … 52, `[` = 2^31 - 1 and `]` = 2^31 — the last one
deliberately one past the signed 32-bit boundary.

(raw log: [`evidence/coverage_report.log`](evidence/coverage_report.log))

### 4.6 Regression tests

Every defect in the table in §4.3 has a test that pins it — defects 1–6 as
`regression:` tests, the two review-found ones (7 and 8) as named unit tests
(`orset: removal is durable …` and `lwwregister: the node tie-break is plain
lexicographic, not numeric-aware`). A seventh `regression:` test pins a design
decision rather than a found defect: `regression: counters and timestamps stay
inside Int64 at the 32-bit boundary`.

The fourth review added three more, each pinning a gap it found:

| Test | What it pins |
|---|---|
| `regression: lww counter arbitrates before the node id` | the **counter** layer of the `(wall, counter, node)` order — the node layer had a test, this one did not |
| `regression: a merge leaves the source replica untouched` | a merge writes into the target only; it must not publish the source or grow it |
| `regression: the operation grammar decodes negative and large values` | the extended value table (`!`, `@`, `A`…`Z`, `[`, `]`) — without it the harness cannot reach the negative and 32-bit-boundary paths |

The fifth review added one more, and it is worth spelling out **why** the
previous one was not enough:

| Test | What it pins |
|---|---|
| `regression: a merge does not publish a replica that never existed` | merging a replica that was **never created** must not bring it into existence |

The test above it (`… leaves the source replica untouched`) merges two
replicas that **already exist**, so it cannot see the defect the fourth
review's mutation actually was. That mutation added `replicas.set(source, s)`
to the merge branch — "publish the source as well". With an existing source
that line stores the source's own value back, i.e. it changes nothing, and
the suite stayed **green with the defect present**. The observable
consequence is only visible when the source **does not exist**: the world
then publishes a replica that was never there, and the canonical form grows
a line. The new test merges a replica named `ghost` that was never created
and asserts the canonical form is unchanged. Injecting the mutation again
makes that test fail — that is the point of adding it.

### 4.7 How a log is bound to the code that produced it

A log that only records *numbers* cannot prove *which* code produced them.
This is not hypothetical: after the value table grew and the generator changed,
the regenerated fuzz logs came out **byte-identical** to the previous ones (the
logs record counts, not cases), so the log carried no evidence that the new
code had been exercised at all.

Two mechanisms close that gap.

**A code fingerprint.** `tools/provenance.py` hashes every source file that
can influence a recorded run — the MoonBit sources, `moon.pkg`, the Python
reference, the harness and the test suite — and folds the hashes into one
digest. Every file **written by `tools/regenerate_evidence.sh`** — the 12
listed in §8 — carries it in its header, and `evidence/environment.txt` carries
it as `code-fp`. (The archived logs under `evidence/archive/` predate the
mechanism and carry no fingerprint — they are history, not evidence about the
current tree; each archive directory says so in its own README.)

```
# code fingerprint: <64 hex digits>
```

The exact digest is **not written here on purpose**: it changes with every
change to any participating file, so a value frozen into the README would be
stale (and unreproducible) the moment the tree changes. Print the one that
belongs to *your* tree with:

```
$ python3 tools/provenance.py --quiet
```

and compare it with the `# code fingerprint:` line of any log
(`grep -m1 'code fingerprint' evidence/bench.log`).

**The fingerprint is now *checked*, not just written.** Until the seventh review
it was recorded in every log and never compared with anything: editing one line
of `world.mbt` left all twelve logs stale while every gate stayed green. The
consistency gate now recomputes the digest of the current tree and refuses to
pass when a recorded log was produced by a different one:

```
$ printf '\n// probe\n' >> world.mbt     # MoonBit comments start with "//"
$ python3 tools/check_consistency.py --test-log evidence/moon_test.log --moon-exit 0
error: the recorded evidence and the README disagree:
  - evidence/bench.log was produced by a different source tree
    (recorded <recorded digest>…, current <current digest>…) — the evidence is
    stale, re-run tools/regenerate_evidence.sh
```

> The two digests above are shown as placeholders on purpose: they are
> recomputed on every run, so a frozen pair would be stale and unreproducible.
> The command above is the reproduction — the gate's exit code is the assertion.

A third mechanism protects the logs themselves. `evidence/MANIFEST.sha256`
lists the SHA-256 of every recorded log, and the consistency gate recomputes
those digests, so **editing a log without updating the manifest fails the
gate**. The limit is stated rather than hidden: a change that updates the log,
the manifest *and* the README consistently still passes — no check that
compares numbers can rule that out, because the benchmark figures are
load-dependent (see below) and therefore cannot be re-derived offline. What
the manifest does guarantee is that a log is bound to the tree state it was
committed with.

The G05 evidence under `evidence/g05/` is held to the same three standards,
with one file each: `PROVENANCE.txt` carries the code fingerprint (the gate
refuses a stale set), `SHA256SUMS` covers every file (the gate refuses an
edited or unlisted one), and the seven result tables of
[docs/G05_JOINT_RELIABILITY.md](docs/G05_JOINT_RELIABILITY.md) are generated
from the JSON by `tools/joint_fill_doc.py` (the gate refuses a document that
was not refilled). The gate also requires every `samples/joint_v3_*.txt` to
be replayed by the CI harness step and to appear as `[ok]` in
`evidence/g05/fixed_samples.log`. `tools/regenerate_g05_evidence.sh` writes
all of it in one run (about two hours) and stamps each stage with the
fingerprint it ran on, so a partial run can never mix two trees.

Two runs on the same tree produce the same digest, and any change to any
participating file changes it. The file list is enumerated explicitly on
purpose: a broad glob such as `**/moon.pkg` would also pick up the dependency
packages that `moon` downloads into `.mooncakes/`, which would make the
fingerprint change depending on whether the dependencies had been fetched yet.
`python3 tools/provenance.py --selftest` checks all of that (stability, no
forbidden directories, nothing outside the allowed set) and exits non-zero if
it regresses.

**An asserted test count.** What `moon test` actually does, measured on
MoonBit 0.1.20261119:

| Tree state | `moon test` | `moon check` |
|---|---|---|
| `moon.pkg` deleted | **exit 255** (`Cannot find import …`) | **exit 255** |
| only the *test file* deleted | **exit 0**, having found nothing at all | exit 0 |
| one assertion really fails | non-zero exit, **and the summary line is still printed** | exit 0 |

The summary line is therefore the only reliable signal, and a suite that
*fails* must not be able to hide behind a verdict of "nothing ran".
`tools/check_consistency.py` parses the summary and fails unless the count is
exactly what this README declares:

```
    [assert] moon test: 67 tests, 67 passed, 0 failed (README agrees)
```

It also fails if this README itself mentions a different count, so the document
and the suite cannot drift apart silently. **CI runs the same checker**
(`tools/check_consistency.py`), so the evidence script and CI cannot assert
different numbers — and the failure mode is a readable diagnostic, not a bare
non-zero exit:

```
error: 'moon test': total=52 passed=51 failed=1
       The suite did not pass — see the log for the failing test.
```

**What the checker now checks (all four, since the seventh review).** The
review found that each of these could be broken without turning any gate red,
so each now has its own failure:

| # | Check | What it stops |
|---|---|---|
| 1 | the suite's count vs. the declared count | a test file silently disappearing |
| 2 | the README's **prose** declaration vs. the declared count | rewriting the declaration into a form the scan does not see, and letting a fenced *example* stand in for a declaration |
| 3 | every recorded log's fingerprint vs. **this** tree | shipping stale evidence that was produced by older code |
| 4 | this README's benchmark and coverage numbers vs. the recorded logs | a table that no longer matches the logs it claims to summarise |

Check 2 is the subtle one: the gate used to scan the whole file, so a sample
output inside a fenced code block could satisfy it while the real sentence had been
rewritten. It now ignores fenced blocks and requires a declaration **in the
prose**; deleting or rewording that sentence is an error:

```
error: README drift: …/README.md declares no test count in its prose
       (no '<N> tests' phrase outside a fenced code block).
       A fenced example is not a declaration: the gate used to accept
       one, which let the real declaration be rewritten freely.
```

Checks 3 and 4 are what make the evidence a claim about *this* commit rather
than about some commit in the same repository.

> `moon.pkg` is **source**, not build output: it declares which imports belong
> to the `test` section, and it decides whether `moon test` finds the suite.
> Do not exclude it when copying the tree. (If it *is* missing, both `moon
> check` and `moon test` fail with exit 255 — they do not pass silently.)

### 4.8 The breakdown cross-check — and the regression that proves it can fail

§4.1 states the breakdown inside the sentence that declares the test count.
The gate checks that the three numbers of that breakdown add up to the number
the same sentence declares — and it does **not** depend on how the sentence is
written. Three independent probes do the work:

* the **anchor probe** (`ANCHOR_BREAKDOWN_RE`) reads the numbers out of the
  `N tests in total (...)` anchor itself, so re-writing the parentheses — with
  `+`, with `;`, or with `and` instead of commas — no longer hides the sum;
* the **whitelist probe** reads every three-number / three-category triple in
  the prose **whose category names are on the whitelist**
  (`unit`/`property`/`regression`/`tests`, optionally with a second word).
  Commas, `+`, `;`, `and`, `、` and `，` all count as separators — and so do
  `/`, `&` and the dashes (`–`, `—`, `~`), because the separator is the only
  way in: a triple written with a separator the gate does not know would be
  invisible, and an invisible breakdown is an unchecked breakdown. A two-word
  category name (`unit tests`) counts as a category — so a *second*,
  contradicting breakdown written in another style is checked too;
* the **generic probe** (`GENERIC_BREAKDOWN_RE`) reads the triples whose
  category names are **not** on the whitelist — up to three words per category
  name (`unit test cases`, `unit suites`, `units`), where the **last** word of
  a category name may not be a function word, so that a prose tail is not
  swallowed into the name (the third category of "… 1 test batch during
  development." is `test batch`, not `test batch during`) — and hands them to
  the sum-level judgement below.

A triple whose category names are **outside** the whitelist
(`unit`/`property`/`regression`/`tests`) is judged by its **sum**, not by the
sentence it happens to sit in:

* **sum == the declared count → it is a compliant statement, not an error.**
  "The 132 tests are organised as 46 unit suites, 10 property suites and 76
  regression suites." adds up to 132, so the gate leaves it alone even though
  the category names are not on the whitelist;
* **sum ≠ the declared count → it is a contradicting breakdown, and it is
  reported.** The scope of that rule is stated exactly, because it is bounded:
  * a triple whose three category names fall on **three different kinds of
    test** — `unit`, `property`, `regression`, `test`, `case`, in any word form,
    up to three words (`unit test cases`) — is reported **wherever** it
    appears, also when its own sentence declares no test count;
  * a triple whose category names are something else entirely (`benchmarks`,
    `suites`, `oracles`, `shards`, `replicas`, `zones`) is reported **only**
    when its own sentence declares a test count **outside the triple itself**,
    because that sentence is then inconsistent with itself. A count that is one
    of the triple's own items ("3 test cases, 2 test suites, 1 test batch") is
    *not* such a declaration — it is the triple itself.

**Three names of the same kind are not a breakdown.** The judgement above asks
for three *different* kinds of test, so prose that happens to mention a word
like `case`, `unit` or `regression` three times is not a breakdown and is not
reported:

```
The harness reports 3 case classes, 2 case groups and 1 case family.
The build has 3 unit variants, 2 unit flavors and 1 unit image.
The nightly job has 3 regression jobs, 2 regression stages and 1 regression slot.
```

The same holds for the Chinese spelling (`3 单元测试, 2 单元测试 and 1 单元测试`)
and for a triple whose names do not name a kind of test at all
(`16 benchmarks, 11 suites and 11 oracles`). A contradicting breakdown that
*does* name three different kinds is reported whichever separator it uses:

```
Historically the suite had 16 unit test cases / 11 property test cases / 11 regression test cases.
```

**What this check does *not* cover.** The judgement is a category-kind plus a
sum, so a contradicting breakdown whose category names are neither on the
whitelist nor test-related (`16 benchmarks, 11 suites and 11 oracles`) is
**not** reported unless the same sentence declares a test count outside the
triple. Prose that merely happens to contain three numbers and three nouns is
not a breakdown and is not an error — that is a deliberate trade-off, made so
that ordinary prose cannot turn the gate red.

`tools/consistency_selftest.py` is the negative regression: it runs the gate
over mutated copies of this README and requires every mutation to be caught.
Its decoy is a **legal** triple (it adds up to the declared count), so a
mutation can only be reported by the rule under test; and the mutations that
change the sentence's *shape* have to be reported by the **anchor** rule
specifically. Copied onto a tree without that rule the selftest **fails**
(exit 1) — which is what makes it a regression test instead of a tautology.
It asserts on **behaviour**, not on wording: each diagnostic carries a stable
machine code (`anchor-sum`, `anchor-missing`, `whitelist-sum`, `category-sum`,
`declared-sum`), the selftest checks the number of reported problems and the
code, and three **structural** probes re-run the whole matrix against copies
of the gate whose source has been rewritten — the verdicts must not move:

| probe | what it rewrites | expected |
|---|---|---|
| wording probe | every diagnostic **message** (found by AST, not by a phrase) | verdicts unchanged |
| comment probe | every **comment** in the gate's source | verdicts unchanged |
| control probe | the **declared test count** (a criterion change) | verdicts **must** change |

The probes are anchored on *structure* — a call's position, a comment token, a
module-level constant — and never on a phrase that the gate's source also
contains. So rewriting a message or a comment cannot turn CI red, and the
control probe proves that the first two are not tautological: a criterion
change is still seen.

### 4.9 Joint-fault stress — 3, 5 and 10 replicas in one trace (G05)

The tests above exercise one mechanism at a time. G05 puts the faults the sync
protocol claims to survive into **one deterministic trace** — offline periods
of three durations, requests answered and replies applied out of order,
duplicated or lost, graceful restarts, crashes, a same-identity rollback to an
old save, old backups imported, a device joining late from a backup file,
history trimming, certified tombstone reclaim — and checks concrete business
fields at every checkpoint. `cmd/stress` (native only) replays a
`moonboard-trace-v3` file through the public `Session` API;
`tools/reference_v2.py` (`JointMachine`) replays the same text from the written
contract; `tools/joint_diff.py` generates the trace by walking the model,
states every expectation from the model's state (never from the engine's
output), asserts three business invariants on the model itself, and compares
the two outputs byte for byte. The trace states every fault itself, so a
failure is reproducible from the file, and the tool shrinks it to a minimal
trace while printing the seed and the rerun command.

Three layers, fixed seeds (`seed = 20261221 + replicas × 1000 + case`): the
fast subset that CI runs on every push (`--layer ci`), the medium regression
set for a candidate (`--layer medium`), and the local long experiment
(`--layer long`; for a measurement the same three trajectories are run as
three parallel processes) whose lengths follow what a trajectory costs:
120,000 steps at 3 replicas, 48,000 at 5 and 24,000 at 10.
Eleven fixed traces under `samples/joint_v3_*.txt` pin each rule and each
boundary; `tools/joint_fault_injection.py` proves the harness catches a
premature reclaim, lost delete metadata and a reset that discards valid
edits; `tools/joint_summary.py` turns a layer's JSON into the full
measurement tables, and `tools/joint_fill_doc.py` writes the seven result
tables of [docs/G05_JOINT_RELIABILITY.md](docs/G05_JOINT_RELIABILITY.md)
from the same JSON (wall time, peak memory, message bytes and recovery
times; the consistency gate checks that they are current);
`tools/joint_progress.py` shows what a trajectory does while it is being
generated, `tools/joint_sweep.py` runs the generator alone over 58
trajectories, and `tools/joint_growth.sh` shows what the tombstones a fleet
carries cost. A seed gives the same trace in any process: nothing in the
generator may depend on the order Python happens to walk a set of names in.
`tools/joint_hash_order.py` (run by CI) generates the fast layer and a short
campaign-schedule trace with 3 and with 10 replicas under five `PYTHONHASHSEED`
values, compares the texts, and checks that the comparison catches the old way
of taking the devices waiting for a resync in set order; with `--layers` it
does the same for every medium and long trajectory, by digest. Everything under
`evidence/g05/` is written by `tools/regenerate_g05_evidence.sh` (about two
hours; `PROVENANCE.txt` carries the code fingerprint, `SHA256SUMS` covers
every file), and the consistency gate refuses G05 evidence that is stale,
edited, missing a fixed sample, or out of step with the document.

| # | Defect found by the joint traces | Trigger | Fix | Pinned by |
|---|---|---|---|---|
| 1 | A session rebuilt from a log trimmed down to its `floor` line lost the floor | compaction or `trim` leaves an empty log, then a restart | the floor of an empty log is imported too (`b8ee4e6`) | `history_floor_test.mbt` |
| 2 | Own operations recovered from a peer after a rollback left a hole the floor and the first entry could not see | same-identity rollback, then a full-snapshot resync | the watermark and the floor rise to the recovered operation (`reacquire.mbt`, `59538b3`) | `reacquire_test.mbt`, `samples/joint_v3_rollback_reacquire.txt` |
| 3 | A change log lost in a crash was treated as complete once a reset, a compaction or a trim raised the floor | crash, then any floor-raising operation | the session records the lost range (`lost_through`, the `lost` line) and tests it before the floor (`b977c6f`) | `sync_fault_injection.py` mutant 4, `reacquire_test.mbt` |
| 4 | A watermark raised through the regression reset path stayed above the clock, so a rebuild from the record lowered it again | recovered operations arriving via the reset path | the clock never stays below the own watermark (`7a0b478`) | `reacquire_test.mbt` |
| 5 | A tombstone was reclaimed although the barrier did not cover the card's **creation**, so an old backup resurrected the card on every compacted replica | a member that received the card by snapshot push or import has no progress for its creator | reclaim needs the delete *and* the creation covered (`7395fde`) | `reclaim_test.mbt`, `samples/joint_v3_reclaim_import.txt` |

What the traces showed the protocol does **not** cover by itself is written
down as host rules with a minimal trace each (RFC §5.5, §9): writing right
after a rollback reuses sequence numbers (`samples/joint_v3_rollback_reuse_seq.txt`:
both replicas show a different card under `A@2`), a stale backup brings a
discarded delete back, a pull-only host cannot recover its own lost edits
(`samples/joint_v3_rollback_pull_only.txt`: one incremental pull brings
nothing back, a pushed snapshot does), a roster
that omits a writer forgotten after a crash cannot be refused, and restoring
a save made **after** an earlier rollback point brings discarded operations
back — the host deletes those saves and backups with the rollback. And a
snapshot taken from a rolled-back device before its resync is complete
raises the puller's progress for that device past the operations it lost:
the puller never asks for them again, its certification covers them, and a
later regression reset drops the device's recovered cards while a third
replica keeps showing them (`samples/joint_v3_rollback_progress.txt`) — a
rolled-back device exchanges nothing until every replica has handed it its
state. The long trajectories added two findings that are limits rather than
defects. If every device is waiting for its clock to pass the highest number
it ever issued, nothing can raise a clock and the fleet never writes again,
so a host keeps one writable device. And compaction does not bound what a
fleet carries: tombstones merge by union, so a device that has reclaimed
them takes them back from the first peer that has not
(`samples/joint_v3_tombstone_returns.txt`); a certification is only as high
as the lowest member report; old backup files bring old tombstones back. The
number a long-lived fleet holds grows with every delete, and so does the
cost of every full-state sync (RFC §4.2, long-trajectory note). The long
layer therefore also states the host behaviour that does bring it down — a
full exchange followed by every device compacting under one certification
(`--campaigns`) — and its lengths are chosen by what a trajectory costs.

---

## 5. Benchmarks

`moon bench` (MoonBit 0.1.20261218, WSL2 x86-64, `wasm-gc` backend) measures
the merge paths — the operations that dominate the cost of a replicated
application, because a merge happens on every sync.

| Benchmark | Time (mean ± σ) |
|---|---|
| `gcounter merge` (1000 entries) | **81.60 µs ± 4.74 µs** |
| `orset merge` (1000 elements) | **193.70 µs ± 9.57 µs** |
| `orset add` (1000 sequential adds) | **8.18 ms ± 503.16 µs** |
| `lwwregister merge` (1000 keys) | **93.71 µs ± 6.31 µs** |

The benchmark names above are the ones `moon bench` prints. "1000 entries" means 1000
distinct replica keys (one increment each) — a counter with a single key would make the
merge O(1) and the benchmark meaningless. The measured values in this table are copied
verbatim from `evidence/bench.log`; regenerate them with `bash tools/regenerate_evidence.sh`.

> **Read them as one measurement, not as constants.** The machine is shared, and
> the absolute numbers move with its load — a re-run on a busy machine can come
> out more than twice as slow. The number that matters for a comparison is the
> one next to it in the *same* log: `evidence/bench.log` carries the run's code
> fingerprint, so a log can always be traced to the tree that produced it.
>
> The load the machine was under during this particular run is recorded in
> `evidence/environment.txt` as `load-average`; this run was taken at **0.06**
> on a 16-core WSL2 host. Earlier recorded runs on a shared 32-core server at a
> load average around 120 were roughly twice as slow for the same code, so the
> absolute numbers are only comparable within one log. **If you re-run
> `bash tools/regenerate_evidence.sh`, update these four numbers in the same
> commit**, or the README will no longer match `evidence/bench.log` — the
> consistency gate in `tools/check_consistency.py` now checks exactly that.


The OR-Set is the most expensive type to merge, and that is inherent: merging
a set means unioning the dot sets — and now also the tombstone sets — which is
proportional to the number of dots. The counter and register merges are flat
in the number of *keys* they have to merge.

Raw output: [`evidence/bench.log`](evidence/bench.log).

---

## 6. Design decisions worth knowing about

* **`Int64` for counters and timestamps.** MoonBit's `Int` is 32-bit; a
  millisecond timestamp (`~1.7 × 10¹²`) and a long-lived counter both overflow
  it. The type signatures are therefore `Int64` end to end, and the 32-bit
  boundary is pinned by a test (`regression: counters and timestamps stay
  inside Int64 at the 32-bit boundary`).
* **Negative increments are rejected, not clamped.** A G-Counter is grow-only
  by definition; accepting a decrement would let the value move *backwards*
  for reasons no replica can explain. Rejecting the input keeps the invariant
  true by construction.
* **A removal is recorded, not forgotten.** The first version of the OR-Set
  dropped the removed dots from the local table, so the removal did not travel
  with the state and the element came back on the next merge. The removed dots
  are kept as **tombstones**, which are merged like any other part of the
  state. This is the difference between "add-wins" and "the removal is
  durable", and both halves are part of the contract.
* **A canonical form instead of structural equality.** Several of these types
  are sets underneath. Two replicas that merged the same dots in a different
  order hold the same state but are not structurally equal, so equality is
  defined as equality of the canonical string. This also gives the differential
  harness something stable to compare. The encoding is **injective** — keys and
  values are percent-escaped, so two different states can never render the
  same string.
* **Dots are encoded as strings** (`"node-7#12"`) instead of a tuple. It keeps
  the canonical form readable, keeps the type hashable, and makes the wire
  format obvious.
* **The canonical order is explicit, not the language default.** MoonBit's
  built-in string comparison is numeric-aware, Python's is not; a canonical
  form that depends on the host language's collation is not comparable across
  implementations. The order is therefore defined as UTF-16 code unit order
  and implemented the same way on both sides. The same applies to the LWW node
  tie-break.
* **The operation grammar uses tokens instead of decimal numbers.** The value
  table has **57** entries: `0` = 0, the letters `a` … `z` = 1 … 26, the
  uppercase letters `A` … `Z` = 27 … 52, and four symbol tokens (`!` = -1,
  `@` = -2, `[` = 2^31 - 1, `]` = 2^31). This removes *all* text-to-number
  parsing from the implementation that the differential test is supposed to
  validate — one less place for a parser bug to hide. Unit tests use plain
  integer literals and therefore cover the full numeric range.

---

## 7. Reference and provenance

The algorithms implemented here are the standard, well-known CRDT constructions
from the literature:

* N. Preguiça, M. Shapiro et al., *A comprehensive study of Convergent and
  Commutative Replicated Data Types* (INRIA RR-7506, 2011) — the source of
  the G-Counter / PN-Counter / OR-Set (add-wins, observed-remove) definitions
  and of the `delta-state` merge rules used here.
* N. Preguiça, M. Shapiro, M. Baquero, M. Zawirski, *Conflict-free Replicated
  Data Types* (SSS 2011) — the causal-context construction behind the
  ORSWOT / 2P-Set liveness rule that the **Python reference implementation**
  uses for the OR-Set (`tools/reference_crdt.py`, see the rule quoted in
  §4.3). The MoonBit side expresses the same contract with tombstones
  instead.
* M. Kleppmann, *Designing Data-Intensive Applications* (O'Reilly, 2017),
  ch. 5 — the LWW register and the hybrid logical clock pattern. **Only the
  LWW register is implemented here**: the clock is not part of this package,
  the caller supplies the `(wall, counter)` timestamp (see §3.4).

No code was copied from either source; the implementations are written from
the definitions in this README. The MoonBit standard library is used only for
`Map`/`Array`/`QuickCheck`, and the `quickcheck` package is used as documented
in `moonbitlang/core`.

**AI usage.** The implementations were written with AI assistance (the
`moonbit-crdt` project, 2026-11-24) and then validated by the verification
layers above. The property tests and the differential harness found a series
of defects along the way; the two most serious ones — the OR-Set removal that
was not durable, and the LWW tie-break that fell back to the host language's
numeric-aware comparison — were found by an **independent review** of the
project rather than by the test suite, and are now pinned by fault injection
(§4.4) and by tests. The author can explain and defend every line of the
implementation and the reasoning behind each merge rule.

---

## 8. Layout

```
moonbit-crdt/
├── moon.mod / moon.pkg          module + package configuration
├── gcounter.mbt                 grow-only counter
├── pncounter.mbt                positive/negative counter
├── orset.mbt                    observed-remove set with durable removal (tombstones)
├── lwwregister.mbt              last-writer-wins register
├── canonical.mbt                canonical (order-independent) rendering
├── world.mbt                    replica-world model + operation grammar
├── board.mbt                    v0.2 board document, cards, view, full-state merge
├── session.mbt                  writer identity, write clock, restart/restore
├── snapshot.mbt                 snapshot v1/v2 + local recovery record (encode/decode)
├── certify.mbt                  host certification: member reports → barrier or refusal (F01)
├── reacquire.mbt                own operations recovered from a peer close the hole in the log (G05)
├── trace.mbt                    board-trace v1/v2 replay; v2 records recovery decisions (F02)
├── crdt_test.mbt                unit + property + regression tests
├── board_test.mbt               board/session/snapshot/trace integration tests (A02–A06, B04)
├── sync_test.mbt                C02 incremental sync, fallbacks, barriers (+ sync_stress_test.mbt)
├── compaction_test.mbt          S3 compaction, regressed replicas, invariants I1–I8
├── certify_test.mbt             F01 host certification + old-backup recovery on a new device
├── recovery_test.mbt            F02 recovery trace replay, checkpoints and tamper failure
├── history_floor_test.mbt       F04 history floor: trimmed logs are judged by their floor; G05 lost log
├── reacquire_test.mbt           G05 re-acquired own operations raise the watermark and the floor
├── reclaim_test.mbt             G05 a tombstone is reclaimed only when the barrier covers the card's creation too
├── integer_safety_test.mbt      G04-C non-negative Int64 everywhere, the largest clock, checked writes
├── growth_test.mbt              F04 log-only trimming and the tombstone metric
├── upgrade_test.mbt             D01 upgrade matrix incl. the real published 0.1.0 snapshot
├── crdt_bench_test.mbt          benchmarks
├── cmd/main/                    runnable demonstration of the four primitives
├── cmd/board/                   offline-board demo: edit, save, restart, exchange
├── cmd/web/                     browser entry (JS backend) for the same Session API
├── web/                         static page, IndexedDB host and service worker
├── cmd/sdk/                     JS/TS SDK entry: registers the bundle on globalThis
├── sdk/                         SDK wrapper (index.js + index.d.ts), built bundle, examples
├── cmd/examples/                the three proposal scenarios as one executable (S4-2)
├── docs/site/                   static doc site skeleton: install/quickstart/api/examples/limits/upgrade
├── cmd/sync/                    incremental → full fallback → incremental demo (C02/C04)
├── cmd/certify/                 host certification + old-backup recovery demo (F01)
├── cmd/relay/                   forwarding-only WebSocket relay, native only (S2)
├── cmd/relayclient/             CLI relay client with --record and render (S2-3); keeps an unreadable record file (G04-C)
├── cmd/replay/                  replay engine used by the differential harness
├── cmd/trace/                   replays a trace artefact; v1 (B04) and v2 recovery (F02)
├── cmd/loads/                   C01 full-state baselines + S3-5 compaction benchmarks
├── cmd/growth/                  F04 history-growth harness: none / trim / reclaim over 1k–100k steps
├── cmd/stress/                  G05 joint-fault trace engine (`moonboard-trace-v3`), native only
├── ecosystem/                   F03 minimal consumer sources for the same-task comparison
├── docs/ECOSYSTEM_TRIAL.md      F03 same-task comparison: environment, output, differences
├── docs/QUICKSTART.md           reproducible quick start, browser, relay and trace replay
├── docs/RELAY_RFC.md            S2 relay protocol: rooms, envelope, reconnect, deployment
├── docs/HISTORY_COMPACTION_RFC.md  S3 compaction semantics, barrier, invariants I1–I8
├── docs/UPGRADE.md              D01 upgrade and long-offline matrix
├── docs/BASELINE.md             C01 measured loads: environment, output, interpretation
├── docs/PHASE_C.md              C02/C04 economics and the annual optimization options
├── docs/STAGE_REPORT_F01_F04.md implementer's stage report for F01–F04 (for independent acceptance)
├── docs/G05_JOINT_RELIABILITY.md  G05 joint-fault stress: trace format, model, host rules, layers, results, boundaries
├── docs/TASKS.md                task checkboxes, acceptance records and the handoff state
├── docs/DEVLOG.md               development log, round by round
├── docs/ROADMAP.md              long-term roadmap (seasons, milestones, non-goals)
├── docs/CANDIDATE.md            candidate status: local vs. public, install, limits (B05)
├── docs/DEMO_SCRIPT.md          three-minute demo storyboard and narration
├── docs/TRIAL.md                external trial script, invite draft, feedback form
├── docs/PROPOSAL.md             approved competition proposal (contact details removed)
├── docs/PROPOSAL_ALIGNMENT.md   proposal vs. delivery, the three scenarios, this cycle's work
├── docs/PROVENANCE.md           originality, academic references, dependency licences
├── docs/ECOSYSTEM.md            registry overlap audit and differentiation
├── samples/snapshot_v1.txt      fixed v1 snapshot sample used by the compatibility test
├── samples/local_v1.txt         fixed v1 local recovery record (upgrade matrix)
├── samples/trace_v1.txt         fixed board-trace-v1 sample downloaded by the demo
├── samples/trace_recovery_v2.txt  fixed F02 recovery trace with field checkpoints
├── samples/joint_v3_*.txt        fixed G05 joint-fault traces: recovery, re-acquire, stale backup, roster after crash, reclaim, ghost saves, tombstones returning, rollback progress, reused sequence after a rollback, pull-only resync
├── samples/releases/0.1.0/      snapshot produced by the real published 0.1.0 (D01)
├── .github/ISSUE_TEMPLATE/trial-report.md  trial report template for external testers (B06)
├── .github/workflows/ci.yml     CI: check / build / test / bench / differential / coverage / fault injection
├── CHANGELOG.md                 the update record: what changed in which version
├── tools/
│   ├── reference_crdt.py        reference implementation (Python)
│   ├── reference_board.py       independent board replay of a trace (Python)
│   ├── fuzz_diff.py             differential fuzzing harness with shrinking
│   ├── trace_diff.py            fixed-seed application-trace differential + shrinking
│   ├── fault_injection.py       injects known defects, checks the harness fails
│   ├── sync_fault_injection.py  sync tests must catch a dropped delete / bad fallback / lost floor / lost log (C02, F04, G05)
│   ├── compaction_fault_injection.py  compaction tests must catch reclaim / reset defects (S3-4, G05)
│   ├── coverage_report.py       measures whether the traffic reaches the branches
│   ├── provenance.py            computes the code fingerprint every log carries
│   ├── check_consistency.py     the one test-count / README consistency gate
│   ├── consistency_selftest.py  negative regression: the gate must be able to fail
│   ├── make_candidate.sh        fixed-commit reproducible candidate archive + sha256 + manifest (B05/H10)
│   ├── candidate_repro_test.sh  negative regression: untracked/dirty excluded, clean clones identical
│   ├── candidate_install_smoke.sh  empty-directory install + consumer + packaged CLI
│   ├── build_sdk.sh             builds the SDK bundle into sdk/dist/sdk.js (S4-1)
│   ├── sdk_smoke.cjs            browser smoke for the SDK example pages (minimal + G04 compaction; CI, headless Chrome)
│   ├── build_web.sh             builds cmd/web into web/app.js (B01)
│   ├── web_smoke.cjs            browser smoke for the board host (B01–B03, S1-4, G04 certify panel)
│   ├── check_relay_tests.py     gates the relay, joint-fault engine and relay client suite test counts (S2-2, G05, G04-C)
│   ├── reference_v2.py          independent model of the board session and of the joint-fault trace (G03, G05)
│   ├── v2_diff.py               seeded v2 session differential + shrinking (G03)
│   ├── joint_diff.py            G05 seeded joint-fault generator: model-stated checkpoints, invariants, layers
│   ├── joint_summary.py         G05 layer JSON → wall time, peak memory, bytes, recovery times
│   ├── joint_fault_injection.py G05: the joint harness must catch premature reclaim / lost delete metadata / lost edits
│   ├── joint_progress.py         G05: writes, rollbacks and tombstones along a trajectory being generated
│   ├── joint_growth.sh           G05: what the tombstones a fleet carries cost, two compaction schedules
│   ├── joint_hash_order.py       G05: one trace per seed in any process (hash-order check and its regression)
│   ├── joint_sweep.py            G05: the generator alone over 58 trajectories, invariants only
│   ├── joint_fill_doc.py         G05: the seven result tables of the G05 document, filled from the JSON
│   ├── relay_manual_smoke.mjs   real-process relay smoke: auth/broadcast/replace/restart (S2-2)
│   ├── web_relay_smoke.cjs      browser ↔ relay convergence smoke (S2-3)
│   ├── web_cli_interop_smoke.cjs  browser ↔ CLI through one relay (S2-3)
│   ├── cross_device_smoke.cjs   browser ↔ CLI cross-device acceptance smoke (S2-4)
│   ├── check_site_links.py      doc site gate: every local link, anchor and nav target resolves (S4-2)
│   ├── b04_browser_check.sh     replays a downloaded v1 trace with the CLI + Python reference
│   ├── ecosystem_compare.sh     F03: builds/runs the two same-task consumers and asserts fields
│   ├── growth_bench.sh          F04 growth matrix (wall, peak memory, catch-up) + independent model check
│   ├── regenerate_evidence.sh   regenerates this round's raw logs in evidence/
│   └── regenerate_g05_evidence.sh  regenerates everything under evidence/g05/ (about two hours)
└── evidence/                    raw logs of the runs quoted above (+ growth/, the dated F04 matrix)
    ├── bench.log
    ├── coverage_report.log
    ├── demo.log
    ├── environment.txt
    ├── fault_injection.log
    ├── fuzz_diff.seed42.log
    ├── fuzz_diff.seed777.log
    ├── fuzz_diff.seed20261124.log
    ├── fuzz_diff.seed31337.log
    ├── fuzz_summary.txt
    ├── moon_check.log
    ├── moon_test.log
    ├── MANIFEST.sha256          SHA-256 of every log above; the gate checks it
    ├── g05/                     G05 joint-fault evidence: layers, sweep, fault injections, tombstone cost
    │   ├── PROVENANCE.txt       code fingerprint, engine and tool digests, stage exit codes; the gate checks it
    │   └── SHA256SUMS           SHA-256 of every file here; the gate checks it
    └── archive/                 superseded runs, kept as audit history only
        ├── pre-round4-20261124/
        └── pre-fix-20261124/
```

`tools/regenerate_evidence.sh` regenerates **this round's** raw logs — the
twelve files listed under `evidence/` above (plus `MANIFEST.sha256`), and
nothing else. It does not
write anything under `evidence/archive/`: those directories hold superseded
runs that are kept as audit history, each with its own README saying why every
file in it is obsolete. `evidence/environment.txt` also records the commit of
the checkout the tree was copied from, when it is run inside one; when the
tree is not a checkout (a plain copy on the build server), it says so and
points at the code fingerprint, which is the authoritative identity of the
tree either way.

**Three of the twelve files are not byte-reproducible by nature**, and the
difference is understood rather than mysterious:

| File | Why a re-run can differ |
|---|---|
| `bench.log` | the timings move with the machine's load (see §5) |
| `environment.txt` | it records the run's timestamp |
| `moon_check.log` | its last line depends on the build cache: `ran 2 tasks, now up to date` on a fresh copy, `no work to do` on a re-run in the same tree |

The other nine are byte-identical across runs on the same tree.

**Where the update record lives.** `CHANGELOG.md` is the version-by-version
record of what changed; the commit history, the issues and the pull requests
carry the rest of it.

## 9. Author / 贡献者

**[kkkkikun](https://github.com/kkkkikun)** — 本仓库全部代码、测试、差分测试 harness 与文档均由该作者独立完成。

## 10. License

Apache-2.0 — see [LICENSE](LICENSE).
