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
///   after every device confirmed the delete — in one call,
///   `certify_and_compact`, the default for a host;
/// * the contrast run with C's stale report keeps the tombstone and reclaims
///   nothing;
/// * an unknown or v1 adapter is refused outright;
/// * C's old backup is restored on a new device D (new writer identity),
///   edited offline, restarted from the host's record + progress + change
///   log, and reconnected: X stays invisible, exactly one edit is reported
///   dropped, Y keeps both the offline title and A's column, and the next
///   exchange is incremental again;
/// * a device that joined the room after a certification was shown makes the
///   same call refuse: the barrier that is applied is always the one certified
///   on the state as it is (G04-A);
/// * a writer that has run out of numbers is refused by name: the checked
///   writes return the reason, the 0.2.0 writes say the same thing their own
///   way, the state is unchanged before and after a restart, and a stored
///   clock outside Int64 is not read (G04-C).
///
/// The command exits 1 on any mismatch.

///|
fn fail(message : String) -> Unit {
  println("error: " + message)
  @env.exit(1)
}

///|
/// G04-C: a write refusal with its name — what a host shows the operator.
fn refusal_text(refusal : @moonbit-crdt.WriteRefusal) -> String {
  let name = match refusal {
    ClockExhausted => "ClockExhausted"
    ClockInvalid => "ClockInvalid"
    CounterExhausted => "CounterExhausted"
    MissingCard => "MissingCard"
    DeletedCard => "DeletedCard"
    Recovering => "Recovering"
  }
  name + ": " + refusal.message()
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
  // Certify and compact in one call: the barrier that is applied is the one
  // certified here, on the state as it is.
  let outcome = world.a.certify_and_compact(members)
  if !outcome.is_compacted() {
    fail("complete certification was refused: " + outcome.refusal_reason())
  }
  println("barrier " + applied_text(outcome.barrier()))
  println(
    "compact tombstones=\{outcome.report().tombstones()} log_entries=\{outcome.report().log_entries()}",
  )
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
  let stale_outcome = stale_world.a.certify_and_compact(stale_members)
  if !stale_outcome.is_compacted() {
    fail("stale certification was refused: " + stale_outcome.refusal_reason())
  }
  println("barrier " + applied_text(stale_outcome.barrier()))
  if stale_outcome.report().tombstones() != 0 {
    fail("a stale report reclaimed a tombstone")
  }
  println(
    "compact tombstones=\{stale_outcome.report().tombstones()} log_entries=\{stale_outcome.report().log_entries()}",
  )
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
  let unknown_outcome = unknown_world.a.certify_and_compact([
    confirmation(unknown_world.a, @moonbit-crdt.CompactionCapable),
    confirmation(unknown_world.b, @moonbit-crdt.CompactionCapable),
    unknown_c,
  ])
  println("[mode] unknown capability")
  if unknown_outcome.is_compacted() {
    fail("an unknown adapter capability was compacted under")
  }
  println("refused " + unknown_outcome.refusal_reason())
  if unknown_outcome.report().tombstones() != 0 {
    fail("a refused call reported a reclaimed tombstone")
  }
  if !unknown_world.a.board().is_deleted(unknown_world.x) {
    fail("a refused call reclaimed the tombstone")
  }
  println("[ok] unknown capability refuses certification")

  // 4. The backup restored on a new device, restarted and reconnected.
  let restore_world = build_demo()
  assert_true(@moonbit-crdt.sync_pair(restore_world.a, restore_world.b))
  assert_true(@moonbit-crdt.sync_pair(restore_world.a, restore_world.c))
  let restore_outcome = restore_world.a.certify_and_compact([
    confirmation(restore_world.a, @moonbit-crdt.CompactionCapable),
    confirmation(restore_world.b, @moonbit-crdt.CompactionCapable),
    confirmation(restore_world.c, @moonbit-crdt.CompactionCapable),
  ])
  if !restore_outcome.is_compacted() {
    fail(
      "restore scenario certification was refused: " +
      restore_outcome.refusal_reason(),
    )
  }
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

  // 5. A device joined the room after a certification was shown (G04-A).
  let joined_world = build_demo()
  assert_true(@moonbit-crdt.sync_pair(joined_world.a, joined_world.b))
  assert_true(@moonbit-crdt.sync_pair(joined_world.a, joined_world.c))
  println("[mode] a device joined since the certification was shown")
  let shown_members = [
    confirmation(joined_world.a, @moonbit-crdt.CompactionCapable),
    confirmation(joined_world.b, @moonbit-crdt.CompactionCapable),
    confirmation(joined_world.c, @moonbit-crdt.CompactionCapable),
  ]
  let shown = joined_world.a.certify_compaction(shown_members)
  if !shown.is_authorized() {
    fail("the certification as shown was refused: " + shown.refusal_reason())
  }
  println("shown barrier " + applied_text(shown.barrier()))
  let joined_d = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("f01"),
    @moonbit-crdt.ReplicaIdentity::new("D", 0L),
  )
  let z = joined_d.create_card("Z", "todo")
  assert_true(@moonbit-crdt.sync_pair(joined_world.a, joined_d))
  // The roster as it was shown covers the delete and knows nothing about D:
  // applied as shown, it would reclaim the tombstone while D confirmed
  // nothing.  The same call refuses on the state as it is.
  let as_shown = joined_world.a.certify_and_compact(shown_members)
  if as_shown.is_compacted() {
    fail("the roster as shown was compacted after D joined")
  }
  println("refused " + as_shown.refusal_reason())
  if as_shown.report().tombstones() != 0 {
    fail("a refused call reported a reclaimed tombstone")
  }
  if !joined_world.a.board().is_deleted(joined_world.x) {
    fail("the tombstone was reclaimed by a refused call")
  }
  if !joined_world.a.view().render().contains(z) {
    fail("D's card is missing from the view")
  }
  // With D's confirmation the same call certifies and compacts.
  let joined_report = @moonbit-crdt.MemberConfirmation::new(
    "D",
    @moonbit-crdt.CompactionCapable,
    progress_map(joined_d),
  )
  record_confirmation(joined_report)
  shown_members.push(joined_report)
  let closed = joined_world.a.certify_and_compact(shown_members)
  if !closed.is_compacted() {
    fail("D's confirmation was not enough: " + closed.refusal_reason())
  }
  println("barrier " + applied_text(closed.barrier()))
  println(
    "compact tombstones=\{closed.report().tombstones()} log_entries=\{closed.report().log_entries()}",
  )
  if closed.report().tombstones() != 1 {
    fail("the confirmed delete was not reclaimed")
  }
  if joined_world.a.board().is_deleted(joined_world.x) {
    fail("the tombstone survived a closed roster")
  }
  println(
    "[ok] a device that joined since the certification was shown makes the same call refuse and change nothing",
  )

  // 6. A writer that has run out of numbers (G04-C).  The checked writes name
  //    the refusal; the 0.2.0 writes keep their signatures and answer "" or
  //    false for it; the state is exactly as it was, before and after a
  //    restart.  Nothing is reset and no identity changes.
  println("[mode] a writer at the largest clock")
  let clock_world = build_demo()
  let spent_board = match @moonbit-crdt.decode_snapshot(clock_world.a.export_snapshot()) {
    @moonbit-crdt.SnapshotResult::Decoded(board) => board
    @moonbit-crdt.SnapshotResult::Failed(_) => {
      fail("the snapshot did not decode")
      panic()
    }
  }
  let spent = @moonbit-crdt.Session::start(
    spent_board,
    @moonbit-crdt.ReplicaIdentity::new("A", 9223372036854775807L),
  )
  let spent_view = spent.view().render()
  let spent_record = spent.save_local()
  println("clock \{spent.clock()} cards=\{spent.view().length()}")
  match spent.try_create_card("X", "todo") {
    Ok(id) => fail("a card was created at the largest clock: " + id)
    Err(refusal) => println("try_create_card " + refusal_text(refusal))
  }
  match spent.try_rename_card(clock_world.y, "Y2") {
    Ok(_) => fail("a card was renamed at the largest clock")
    Err(refusal) => println("try_rename_card " + refusal_text(refusal))
  }
  match spent.try_delete_card(clock_world.y) {
    Ok(_) => fail("a card was deleted at the largest clock")
    Err(refusal) => println("try_delete_card " + refusal_text(refusal))
  }
  // A missing card is named too: it is not a clock problem.
  match spent.try_rename_card("A@999", "Y") {
    Ok(_) => fail("a missing card was renamed")
    Err(refusal) => println("try_rename_card(missing) " + refusal_text(refusal))
  }
  // The 0.2.0 writes: same signatures, the same refusal in their own idiom.
  if spent.create_card("X", "todo") != "" {
    fail("create_card returned an id at the largest clock")
  }
  if spent.rename_card(clock_world.y, "Y2") || spent.delete_card(clock_world.y) {
    fail("a 0.2.0 write went through at the largest clock")
  }
  println("unchecked create_card=\"\" rename_card=false delete_card=false")
  if spent.view().render() != spent_view ||
    spent.save_local() != spent_record ||
    spent.clock() != 9223372036854775807L {
    fail("a refused write changed the state")
  }
  println("view " + spent.view().render())
  // Restarted from the saved record: it still reads, and is still refused.
  let resumed_spent = match @moonbit-crdt.decode_local(spent_record).record() {
    Some(record) => @moonbit-crdt.Session::restore(record)
    None => {
      fail("the record at the largest clock did not decode")
      panic()
    }
  }
  if resumed_spent.view().render() != spent_view {
    fail("the record at the largest clock reads differently after a restart")
  }
  match resumed_spent.try_create_card("X", "todo") {
    Ok(id) => fail("after a restart a card was created: " + id)
    Err(refusal) => println("restarted try_create_card " + refusal_text(refusal))
  }
  // One below the largest clock: the largest time is issued exactly once.
  let last = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("f01"),
    @moonbit-crdt.ReplicaIdentity::new("E", 9223372036854775806L),
  )
  match last.try_create_card("Last", "todo") {
    Ok(id) =>
      if id != "E@9223372036854775807" {
        fail("the largest time was not issued: " + id)
      }
    Err(refusal) =>
      fail("one below the largest clock refused a write: " + refusal.message())
  }
  match last.try_create_card("Over", "todo") {
    Ok(id) => fail("a second write went through: " + id)
    Err(refusal) =>
      println("one below: E@9223372036854775807 issued once, then " + refusal_text(refusal))
  }
  // A stored clock outside Int64 is not a clock: the record does not decode.
  let beyond = spent_record.replace(
    old="clock 9223372036854775807",
    new="clock 9223372036854775808",
  )
  match @moonbit-crdt.decode_local(beyond) {
    @moonbit-crdt.LocalResult::Restored(_) => fail("a clock beyond Int64 was read")
    @moonbit-crdt.LocalResult::LocalFailed(e) =>
      println(
        "record with clock 9223372036854775808: undecodable (" + e.message() + ")",
      )
  }
  println(
    "[ok] a writer out of numbers is refused by name and the state is unchanged before and after a restart; a clock outside Int64 is not read",
  )
}
