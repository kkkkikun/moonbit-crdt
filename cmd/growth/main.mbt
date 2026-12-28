///|
/// F04 history-growth harness.
///
/// One deterministic workload, three retention policies and a horizon chosen
/// with `--steps`:
///
/// * 2,000 cards are created up-front and synced; then `steps` operations
///   (6 renames, 2 moves, 2 delete-and-recreate per 10 steps, chosen by a
///   fixed LCG seed) alternate between writers A and B, with a pairwise sync
///   every 50 steps.  A deletion is immediately replaced by a new card, so
///   exactly 2,000 cards stay alive and the history keeps growing instead of
///   the workload running out of live cards.
/// * `none` keeps every retained change; `trim` drops, every 500 steps, the
///   own log prefix the peer has confirmed (S3-1 RFC §4.1); `reclaim`
///   compacts with the barrier the peer certifies (`certify_compaction`),
///   which also reclaims covered tombstones.
/// * Pairwise syncs use the v1 reply, as the browser host does.  A third
///   replica pulls once at setup and once at the end over the v2 reply: it
///   stands for a long-offline device, measures the catch-up bytes and must
///   converge.  It only ever pulls, so A and B never learn it as a writer and
///   the host certifies a two-writer room.
/// * The report lists visible cards, tombstones (after the last policy run
///   and at the end), reclaimed tombstones, log entries, snapshot bytes
///   (v1/v2), the catch-up bytes a replica that synced at setup needs, the
///   fallback flag of those replies, how many pairwise replies fell back to a
///   full snapshot, and the median decode+start time.
///
/// Usage:
///
/// ```
/// moon run cmd/growth -- --steps 1000 --policy none
/// moon run cmd/growth -- --steps 1000 --emit-trace > /tmp/growth_trace.txt
/// moon run cmd/growth -- --steps 1000 --print-view-a > /tmp/growth_view.txt
/// ```
///
/// `--emit-trace` writes the same operations and deliveries as a
/// `moonboard-trace-v1` artefact, so `tools/reference_board.py` can check the
/// final fields with the independent Python model.  Wall time and peak memory
/// are measured by `tools/growth_bench.sh`, not by this program; the decode
/// times come from a debug build (`moon run`).

///|
struct Lcg {
  mut state : Int64
}

///|
fn Lcg::new(seed : Int64) -> Lcg {
  Lcg::{ state: seed }
}

///|
fn Lcg::next(self : Lcg) -> Int64 {
  self.state = (self.state * 1103515245L + 12345L) % 2147483648L
  self.state
}

///|
fn Lcg::below(self : Lcg, bound : Int) -> Int {
  (self.next() % bound.to_int64()).to_int()
}

///|
fn now_ms() -> Int64 {
  @env.now().reinterpret_as_int64()
}

///|
fn fail(message : String) -> Unit {
  println("error: " + message)
  @env.exit(1)
}

///|
const CARDS : Int = 2000

///|
/// Decode+start runs per cell; the median is the middle one.
const RECOVERY_SAMPLES : Int = 7

///|
enum Policy {
  NoRetention
  TrimLog
  Reclaim
}

///|
fn policy_of(name : String) -> Policy? {
  if name == "none" {
    Some(NoRetention)
  } else if name == "trim" {
    Some(TrimLog)
  } else if name == "reclaim" {
    Some(Reclaim)
  } else {
    None
  }
}

///|
fn policy_label(p : Policy) -> String {
  match p {
    NoRetention => "none"
    TrimLog => "trim"
    Reclaim => "reclaim"
  }
}

///|
fn column_at(i : Int) -> String {
  if i % 3 == 0 {
    "todo"
  } else if i % 3 == 1 {
    "doing"
  } else {
    "done"
  }
}

///|
/// The progress one replica reports for certification: every writer it has
/// progress for.
fn progress_of(peer : @moonbit-crdt.Session) -> Map[String, Int64] {
  let applied : Map[String, Int64] = Map([])
  for writer in peer.progress_writers().iter() {
    applied.set(writer, peer.synced_through(writer))
  }
  applied
}

///|
/// The peer's confirmation: a v2-capable member reporting its own progress.
/// The compacting replica is trusted for its own progress and is left out.
fn confirmation(
  peer : @moonbit-crdt.Session,
) -> Array[@moonbit-crdt.MemberConfirmation] {
  [
    @moonbit-crdt.MemberConfirmation::new(
      peer.writer(),
      @moonbit-crdt.AdapterCapability::CompactionCapable,
      progress_of(peer),
    ),
  ]
}

///|
struct World {
  a : @moonbit-crdt.Session
  b : @moonbit-crdt.Session
  lagging : @moonbit-crdt.Session
  alive : Array[String]
  exchange_v2 : Bool
  mut next_label : Int
  mut pair_replies : Int
  mut pair_fallbacks : Int
  mut reclaimed_a : Int
  mut reclaimed_b : Int
  // Tombstones each replica held right after the last policy run, before any
  // later exchange could bring some back.
  mut after_policy_a : Int
  mut after_policy_b : Int
}

///|
fn build_world(cards : Int, emit : Bool, trace : Array[String], exchange_v2 : Bool) -> World {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("growth"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("growth"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let lagging = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("growth"),
    @moonbit-crdt.ReplicaIdentity::new("L", 0L),
  )
  if emit {
    trace.push("moonboard-trace-v1")
    trace.push("doc\tgrowth-demo")
    trace.push("start\tA\t0")
    trace.push("start\tB\t0")
  }
  let ids = []
  let mut i = 0
  while i < cards {
    let id = a.create_card("card " + "\{i}", "todo")
    if emit {
      trace.push("create\tA\tcard " + "\{i}" + "\ttodo")
    }
    ids.push(id)
    i = i + 1
  }
  if !@moonbit-crdt.sync_pair(a, b) {
    fail("initial sync failed")
  }
  if !pull(a, lagging) {
    fail("initial lagging pull (A) failed")
  }
  if !pull(b, lagging) {
    fail("initial lagging pull (B) failed")
  }
  if emit {
    trace.push("deliver\tB\tA")
  }
  World::{
    a: a,
    b: b,
    lagging: lagging,
    alive: ids,
    exchange_v2: exchange_v2,
    next_label: cards,
    pair_replies: 0,
    pair_fallbacks: 0,
    reclaimed_a: 0,
    reclaimed_b: 0,
    after_policy_a: 0,
    after_policy_b: 0,
  }
}

///|
/// One pairwise exchange in the order of `sync_pair`, counting the replies
/// that fell back to a full snapshot.
fn exchange(world : World) -> Bool {
  let a = world.a
  let b = world.b
  let reply_for_a = if world.exchange_v2 {
    b.answer_sync_v2(a.sync_request())
  } else {
    b.answer_sync(a.sync_request())
  }
  let first = a.apply_sync_reply(reply_for_a).is_ok()
  let reply_for_b = if world.exchange_v2 {
    a.answer_sync_v2(b.sync_request())
  } else {
    a.answer_sync(b.sync_request())
  }
  let second = b.apply_sync_reply(reply_for_b).is_ok()
  world.pair_replies = world.pair_replies + 2
  if reply_for_a.contains("fallback 1") {
    world.pair_fallbacks = world.pair_fallbacks + 1
  }
  if reply_for_b.contains("fallback 1") {
    world.pair_fallbacks = world.pair_fallbacks + 1
  }
  first && second
}

///|
/// One directed pull over the v2 reply: `into` reports its progress and
/// applies `from`'s answer.  With a barrier in play the answer resets a
/// replica that has fallen behind it.
fn pull(from : @moonbit-crdt.Session, into : @moonbit-crdt.Session) -> Bool {
  into.apply_sync_reply(from.answer_sync_v2(into.sync_request())).is_ok()
}

///|
/// Compacts `session` with the barrier its peer certifies.  `is_a` only says
/// which reclaimed counter to add to.
fn compact(
  world : World,
  session : @moonbit-crdt.Session,
  members : Array[@moonbit-crdt.MemberConfirmation],
  is_a : Bool,
) -> Unit {
  let certified = session.certify_compaction(members)
  if !certified.is_authorized() {
    fail(
      "certification refused on " + session.writer() + ": " +
      certified.refusal_reason(),
    )
  }
  match session.compact(certified.barrier()) {
    @moonbit-crdt.CompactResult::Compacted(report) =>
      if is_a {
        world.reclaimed_a = world.reclaimed_a + report.tombstones()
      } else {
        world.reclaimed_b = world.reclaimed_b + report.tombstones()
      }
    @moonbit-crdt.CompactResult::Refused(reason) =>
      fail("compaction refused on " + session.writer() + ": " + reason)
  }
}

///|
fn apply_policy(world : World, policy : Policy) -> Unit {
  let a = world.a
  let b = world.b
  match policy {
    NoRetention => ()
    TrimLog => {
      // Each writer drops what the peer has confirmed it applied.
      let _ = a.trim_history(b.synced_through("A"))
      let _ = b.trim_history(a.synced_through("B"))
    }
    Reclaim => {
      compact(world, a, confirmation(b), true)
      compact(world, b, confirmation(a), false)
    }
  }
  world.after_policy_a = a.board().tombstone_count()
  world.after_policy_b = b.board().tombstone_count()
}

///|
fn run_steps(
  world : World,
  steps : Int,
  policy : Policy,
  emit : Bool,
  trace : Array[String],
) -> Unit {
  let lcg = Lcg::new(20261213L)
  let mut step = 0
  while step < steps {
    let even = step % 2 == 0
    let writer = if even { world.a } else { world.b }
    let node = if even { "A" } else { "B" }
    let kind = lcg.below(10)
    let slot = lcg.below(world.alive.length())
    let id = world.alive[slot]
    if kind < 6 {
      let title = "v\{step}"
      if writer.rename_card(id, title) {
        if emit {
          trace.push("rename\t" + node + "\t" + id + "\t" + title)
        }
      }
    } else if kind < 8 {
      let column = column_at(lcg.below(3))
      if writer.move_card(id, column) {
        if emit {
          trace.push("move\t" + node + "\t" + id + "\t" + column)
        }
      }
    } else {
      if writer.delete_card(id) {
        if emit {
          trace.push("delete\t" + node + "\t" + id)
        }
        let label = "card \{world.next_label}"
        let fresh_column = column_at(world.next_label)
        world.next_label = world.next_label + 1
        let fresh = writer.create_card(label, fresh_column)
        if emit {
          trace.push("create\t" + node + "\t" + label + "\t" + fresh_column)
        }
        world.alive[slot] = fresh
      }
    }
    step = step + 1
    if step % 50 == 0 {
      if !exchange(world) {
        fail("periodic sync failed at step \{step}")
      }
      if emit {
        trace.push("deliver\tB\tA")
        trace.push("deliver\tA\tB")
      }
    }
    if step % 500 == 0 {
      apply_policy(world, policy)
    }
  }
  if !exchange(world) {
    fail("final sync failed")
  }
}

///|
fn sort_ints(values : Array[Int64]) -> Unit {
  let mut i = 1
  while i < values.length() {
    let key = values[i]
    let mut j = i
    while j > 0 && values[j - 1] > key {
      values[j] = values[j - 1]
      j = j - 1
    }
    values[j] = key
    i = i + 1
  }
}

///|
/// Median of `RECOVERY_SAMPLES` decode+start runs of the v2 snapshot.
fn recovery_median_ms(snapshot : String) -> Int64 {
  let times = []
  let mut i = 0
  while i < RECOVERY_SAMPLES {
    let start = now_ms()
    match @moonbit-crdt.decode_snapshot(snapshot) {
      @moonbit-crdt.SnapshotResult::Decoded(board) => {
        let _ = @moonbit-crdt.Session::start(
          board,
          @moonbit-crdt.ReplicaIdentity::new("R", 0L),
        )
      }
      @moonbit-crdt.SnapshotResult::Failed(_) => fail("snapshot decode failed")
    }
    times.push(now_ms() - start)
    i = i + 1
  }
  sort_ints(times)
  times[RECOVERY_SAMPLES / 2]
}

///|
fn report(world : World, steps : Int, policy : Policy) -> Unit {
  let a = world.a
  let b = world.b
  if a.view().render() != b.view().render() {
    fail("replicas diverged")
  }
  let alive = a.view().length()
  let tombstones_a = a.board().tombstone_count()
  let tombstones_b = b.board().tombstone_count()
  let log_a = a.history_length()
  let log_b = b.history_length()
  let v1 = a.export_snapshot()
  let v2 = a.export_snapshot_v2()
  let reply_a = a.answer_sync_v2(world.lagging.sync_request())
  let reply_b = b.answer_sync_v2(world.lagging.sync_request())
  let fallback = reply_a.contains("fallback 1") ||
    reply_b.contains("fallback 1")
  let catchup_bytes = reply_a.length() + reply_b.length()
  if !world.lagging.apply_sync_reply(reply_a).is_ok() {
    fail("lagging replica rejected A's reply")
  }
  if !world.lagging.apply_sync_reply(reply_b).is_ok() {
    fail("lagging replica rejected B's reply")
  }
  if world.lagging.view().render() != a.view().render() {
    fail("lagging replica did not converge")
  }
  let recovery = recovery_median_ms(v2)
  println(
    "growth exchange=" + (if world.exchange_v2 { "v2" } else { "v1" }) +
    " steps=\{steps} policy=" + policy_label(policy) +
    " alive=\{alive} tombstones_a=\{tombstones_a} tombstones_b=\{tombstones_b}" +
    " tombstones_after_policy_a=\{world.after_policy_a}" +
    " tombstones_after_policy_b=\{world.after_policy_b}" +
    " reclaimed_a=\{world.reclaimed_a} reclaimed_b=\{world.reclaimed_b}" +
    " log_a=\{log_a} log_b=\{log_b} snapshot_v1_bytes=\{v1.length()}" +
    " snapshot_v2_bytes=\{v2.length()} catchup_bytes=\{catchup_bytes}" +
    " catchup_fallback=\{fallback} pair_replies=\{world.pair_replies}" +
    " pair_fallbacks=\{world.pair_fallbacks} recovery_median_ms=\{recovery}" +
    " recovery_samples=\{RECOVERY_SAMPLES} converged=true",
  )
}

///|
/// A non-negative decimal integer that fits an `Int`, or `fallback`.  A
/// number too large for an `Int` used to wrap around here (G04-C); it is the
/// fallback now, like any other text that is not a number.
fn parse_int(text : String, fallback : Int) -> Int {
  if text.length() == 0 {
    return fallback
  }
  let units = text.code_units()
  let mut value = 0
  let mut i = 0
  while i < units.length() {
    let d = units[i]
    if d < 48 || d > 57 {
      return fallback
    }
    let add = d.to_int() - 48
    if value > (2147483647 - add) / 10 {
      return fallback
    }
    value = value * 10 + add
    i = i + 1
  }
  value
}

///|
fn main {
  let args = @env.args()
  let mut steps = 1000
  let mut cards = CARDS
  let mut policy = Policy::NoRetention
  let mut exchange_v2 = false
  let mut emit = false
  let mut view_only = false
  let mut i = 1
  while i < args.length() {
    if args[i] == "--steps" && i + 1 < args.length() {
      steps = parse_int(args[i + 1], steps)
      i = i + 2
    } else if args[i] == "--cards" && i + 1 < args.length() {
      cards = parse_int(args[i + 1], cards)
      i = i + 2
    } else if args[i] == "--policy" && i + 1 < args.length() {
      policy = match policy_of(args[i + 1]) {
        Some(p) => p
        None => {
          fail("unknown policy: " + args[i + 1])
          panic()
        }
      }
      i = i + 2
    } else if args[i] == "--exchange" && i + 1 < args.length() {
      if args[i + 1] == "v1" {
        exchange_v2 = false
      } else if args[i + 1] == "v2" {
        exchange_v2 = true
      } else {
        fail("unknown exchange mode: " + args[i + 1])
      }
      i = i + 2
    } else if args[i] == "--emit-trace" {
      emit = true
      i = i + 1
    } else if args[i] == "--print-view-a" {
      view_only = true
      i = i + 1
    } else {
      fail("unknown argument: " + args[i])
      i = i + 1
    }
  }
  let trace : Array[String] = []
  let world = build_world(cards, emit, trace, exchange_v2)
  run_steps(world, steps, policy, emit, trace)
  if emit {
    println(@moonbit-crdt.join_with(trace, "\n"))
  } else if view_only {
    println(world.a.view().render())
  } else {
    report(world, steps, policy)
  }
}
