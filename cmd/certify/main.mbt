///|
/// F01 host certification demo.
///
/// One command walks the roadmap's three-minute recovery story through the
/// host path:
///
/// ```
/// moon run cmd/certify
/// ```
///
/// * A, B and C each report their progress and adapter capability; the host
///   certifies the barrier `(A:4, B:2, C:3)` and reclaims the tombstone only
///   after every device confirmed the delete;
/// * the contrast run with C's stale report keeps the tombstone and reclaims
///   nothing;
/// * an unknown or v1 adapter is refused outright;
/// * C's old backup is restored on a new device D (new writer identity),
///   edited offline, restarted from the host's record + progress + change
///   log, and reconnected: X stays invisible, exactly one edit is reported
///   dropped, Y keeps both the offline title and A's column, and the next
///   exchange is incremental again.
///
/// The command exits 1 on any mismatch.

///|
fn fail(message : String) -> Unit {
  println("error: " + message)
  @env.exit(1)
}

///|
struct Demo {
  a : @moonbit-crdt.Session
  b : @moonbit-crdt.Session
  c : @moonbit-crdt.Session
  x : String
  y : String
  w : String
  backup : String
  backup_progress : Map[String, Int64]
  c_clock : Int64
  c_history : Int
}

///|
fn progress_map(s : @moonbit-crdt.Session) -> Map[String, Int64] {
  let m : Map[String, Int64] = Map([])
  for writer in s.progress_writers().iter() {
    m.set(writer, s.synced_through(writer))
  }
  m
}

///|
fn applied_text(applied : Map[String, Int64]) -> String {
  let writers = []
  for (writer, _) in applied.iter() {
    writers.push(writer)
  }
  let parts = []
  for writer in @moonbit-crdt.sort_strings(writers).iter() {
    let seq = match applied.get(writer) {
      Some(v) => v
      None => 0L
    }
    parts.push(writer + ":" + "\{seq}")
  }
  @moonbit-crdt.join_with(parts, " ")
}

///|
fn confirmation(
  s : @moonbit-crdt.Session,
  capability : @moonbit-crdt.AdapterCapability,
) -> @moonbit-crdt.MemberConfirmation {
  @moonbit-crdt.MemberConfirmation::new(s.writer(), capability, progress_map(s))
}

///|
fn record_confirmation(entry : @moonbit-crdt.MemberConfirmation) -> Unit {
  println(
    "confirm " + entry.writer() + " " + entry.capability().label() + " " +
    applied_text(entry.applied()),
  )
}

///|
fn build_demo() -> Demo raise Error {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("f01"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("f01"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let c = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("f01"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  let x = a.create_card("X", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(a, c))
  let y = b.create_card("Y", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(b, c))
  let w = c.create_card("W", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, c))
  assert_true(@moonbit-crdt.sync_pair(b, c))
  let backup = c.export_snapshot()
  let backup_progress = progress_map(c)
  let c_clock = c.clock()
  let c_history = c.history_length()
  assert_true(a.delete_card(x))
  Demo::{
    a: a,
    b: b,
    c: c,
    x: x,
    y: y,
    w: w,
    backup: backup,
    backup_progress: backup_progress,
    c_clock: c_clock,
    c_history: c_history,
  }
}

///|
fn main {
  // 1. Complete certification: every writer confirmed the delete.
  let world = build_demo()
  assert_true(@moonbit-crdt.sync_pair(world.a, world.b))
  assert_true(@moonbit-crdt.sync_pair(world.a, world.c))
  println("[mode] complete certification")
  if world.c.history_length() != world.c_history {
    fail("C wrote while it was supposed to only receive")
  }
  println(
    "receive_only=true history_before=\{world.c_history} history_after=\{world.c.history_length()}",
  )
  let members = [
    confirmation(world.a, @moonbit-crdt.CompactionCapable),
    confirmation(world.b, @moonbit-crdt.CompactionCapable),
    confirmation(world.c, @moonbit-crdt.CompactionCapable),
  ]
  for report in members.iter() {
    record_confirmation(report)
  }
  let cert = world.a.certify_compaction(members)
  if !cert.is_authorized() {
    fail("complete certification was refused: " + cert.refusal_reason())
  }
  let barrier = cert.barrier()
  println("barrier " + applied_text(barrier))
  let result = world.a.compact(barrier)
  if !result.is_ok() {
    fail("compaction was refused: " + result.refusal_reason())
  }
  match result.report() {
    Some(report) => println(
      "compact tombstones=\{report.tombstones()} log_entries=\{report.log_entries()}",
    )
    None => fail("compaction produced no report")
  }
  let expected = "todo\t" + world.y + "\tY\t\ntodo\t" + world.w + "\tW\t"
  if world.a.view().render() != expected {
    fail("compacted view: " + world.a.view().render())
  }
  if world.a.board().is_deleted(world.x) {
    fail("the certified delete was not reclaimed")
  }
  println("view " + world.a.view().render())
  println("[ok] complete certification reclaims the deleted card")

  // 2. Contrast: C's report predates the delete, so the tombstone stays.
  let stale_world = build_demo()
  assert_true(@moonbit-crdt.sync_pair(stale_world.a, stale_world.b))
  println("[mode] stale confirmation")
  let stale_c = @moonbit-crdt.MemberConfirmation::new(
    "C",
    @moonbit-crdt.CompactionCapable,
    stale_world.backup_progress,
  )
  let stale_members = [
    confirmation(stale_world.a, @moonbit-crdt.CompactionCapable),
    confirmation(stale_world.b, @moonbit-crdt.CompactionCapable),
    stale_c,
  ]
  for report in stale_members.iter() {
    record_confirmation(report)
  }
  let stale_cert = stale_world.a.certify_compaction(stale_members)
  if !stale_cert.is_authorized() {
    fail("stale certification was refused: " + stale_cert.refusal_reason())
  }
  let stale_barrier = stale_cert.barrier()
  println("barrier " + applied_text(stale_barrier))
  let stale_result = stale_world.a.compact(stale_barrier)
  if !stale_result.is_ok() {
    fail("stale compaction was refused: " + stale_result.refusal_reason())
  }
  match stale_result.report() {
    Some(report) => {
      if report.tombstones() != 0 {
        fail("a stale report reclaimed a tombstone")
      }
      println(
        "compact tombstones=\{report.tombstones()} log_entries=\{report.log_entries()}",
      )
    }
    None => fail("stale compaction produced no report")
  }
  if !stale_world.a.board().is_deleted(stale_world.x) {
    fail("the tombstone was lost under a stale report")
  }
  if stale_world.a.view().render().contains(stale_world.x) {
    fail("the deleted card became visible")
  }
  println("tombstone_kept=true")
  println("[ok] stale confirmation keeps the tombstone")

  // 3. An unknown adapter capability is refused before any state changes.
  let unknown_world = build_demo()
  assert_true(@moonbit-crdt.sync_pair(unknown_world.a, unknown_world.b))
  assert_true(@moonbit-crdt.sync_pair(unknown_world.a, unknown_world.c))
  let unknown_c = @moonbit-crdt.MemberConfirmation::new(
    "C",
    @moonbit-crdt.CompactionCapabilityUnknown,
    progress_map(unknown_world.c),
  )
  let unknown_cert = unknown_world.a.certify_compaction([
    confirmation(unknown_world.a, @moonbit-crdt.CompactionCapable),
    confirmation(unknown_world.b, @moonbit-crdt.CompactionCapable),
    unknown_c,
  ])
  if unknown_cert.is_authorized() {
    fail("an unknown adapter capability was authorized")
  }
  println("[mode] unknown capability")
  println("refused " + unknown_cert.refusal_reason())
  println("[ok] unknown capability refuses certification")

  // 4. The backup restored on a new device, restarted and reconnected.
  let restore_world = build_demo()
  assert_true(@moonbit-crdt.sync_pair(restore_world.a, restore_world.b))
  assert_true(@moonbit-crdt.sync_pair(restore_world.a, restore_world.c))
  let restore_cert = restore_world.a.certify_compaction([
    confirmation(restore_world.a, @moonbit-crdt.CompactionCapable),
    confirmation(restore_world.b, @moonbit-crdt.CompactionCapable),
    confirmation(restore_world.c, @moonbit-crdt.CompactionCapable),
  ])
  if !restore_cert.is_authorized() {
    fail("restore scenario certification was refused")
  }
  let _ = restore_world.a.compact(restore_cert.barrier())
  assert_true(restore_world.a.move_card(restore_world.y, "done"))
  let backup_board = match @moonbit-crdt.decode_snapshot(restore_world.backup) {
    @moonbit-crdt.SnapshotResult::Decoded(board) => board
    @moonbit-crdt.SnapshotResult::Failed(_) => {
      fail("the backup did not decode")
      panic()
    }
  }
  let d = @moonbit-crdt.Session::start(
    backup_board,
    @moonbit-crdt.ReplicaIdentity::new("D", 0L),
  )
  println("[mode] old backup restored on a new device")
  println(
    "restored writer=" + d.writer() + " clock=\{d.clock()}" + " backup_clock=\{restore_world.c_clock}",
  )
  assert_true(d.rename_card(restore_world.x, "X2"))
  assert_true(d.rename_card(restore_world.y, "Y2"))
  let record_text = d.save_local()
  let history_text = d.export_history()
  let record = match @moonbit-crdt.decode_local(record_text).record() {
    Some(r) => r
    None => {
      fail("the local record did not decode")
      panic()
    }
  }
  let resumed = @moonbit-crdt.Session::restore(record)
  resumed.import_history(history_text)
  if resumed.history_length() != 2 {
    fail("the host change log was not restored")
  }
  let first = restore_world.a.answer_sync_v2(resumed.sync_request())
  if !first.contains("fallback 1") {
    fail("the regressed device did not fall back")
  }
  if !resumed.apply_sync_reply(first).is_ok() {
    fail("the fallback reply was rejected")
  }
  let expected_restored = "done\t" + restore_world.y + "\tY2\t\ntodo\t" +
    restore_world.w + "\tW\t"
  if resumed.view().render() != expected_restored {
    fail("restored view: " + resumed.view().render())
  }
  if resumed.reset_dropped_edits() != 1 {
    fail("expected exactly one dropped edit, got \{resumed.reset_dropped_edits()}")
  }
  if resumed.view().render().contains(restore_world.x) {
    fail("the reclaimed card came back through the backup")
  }
  println(
    "first_exchange fallback=1 dropped=\{resumed.reset_dropped_edits()} view=" +
    resumed.view().render(),
  )
  let second = restore_world.a.answer_sync_v2(resumed.sync_request())
  if !second.contains("fallback 0") || second.contains("snapshot ") {
    fail("the second exchange was not incremental")
  }
  if !resumed.apply_sync_reply(second).is_ok() {
    fail("the incremental reply was rejected")
  }
  println("second_exchange fallback=0 dropped=\{resumed.reset_dropped_edits()}")
  if !@moonbit-crdt.sync_pair(restore_world.a, resumed) {
    fail("the final exchange failed")
  }
  if restore_world.a.export_snapshot() != resumed.export_snapshot() {
    fail("the converged snapshots differ")
  }
  if restore_world.a.view().render() != expected_restored {
    fail("the source device view: " + restore_world.a.view().render())
  }
  println("converged=true")
  println("[ok] the restored backup keeps the live edits and drops only the deleted card")
}
