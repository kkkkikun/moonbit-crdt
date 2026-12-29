// Host certification and old-backup recovery (F01).
//
// These tests drive the host path the roadmap's three-minute demo uses: each
// device reports its progress and adapter capability, the host certifies a
// barrier (or refuses), and a backup restored on a new device resets through
// the compacted world.  Assertions are on concrete user-visible fields
// (titles, columns, presence) and on convergence.

///|
struct F01World {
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
fn confirm(
  s : @moonbit-crdt.Session,
  capability : @moonbit-crdt.AdapterCapability,
) -> @moonbit-crdt.MemberConfirmation {
  @moonbit-crdt.MemberConfirmation::new(s.writer(), capability, progress_map(s))
}

///|
/// The F01 world: A creates X, B creates Y, C creates W; all three are
/// synced, then C's old backup is captured and A deletes X.  The caller
/// decides who confirms the delete.
fn f01_shared_world() -> F01World raise Error {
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
  F01World::{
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
test "F01: a fully confirmed room authorizes the barrier and reclaims" {
  let world = f01_shared_world()
  assert_true(@moonbit-crdt.sync_pair(world.a, world.b))
  assert_true(@moonbit-crdt.sync_pair(world.a, world.c))
  // C only receives during the confirmation window: it mints no new own
  // operation and its retained log does not grow.
  assert_eq(world.c.history_length(), world.c_history)
  let members = [
    confirm(world.a, @moonbit-crdt.CompactionCapable),
    confirm(world.b, @moonbit-crdt.CompactionCapable),
    confirm(world.c, @moonbit-crdt.CompactionCapable),
  ]
  let cert = world.a.certify_compaction(members)
  assert_true(cert.is_authorized())
  let barrier = cert.barrier()
  match barrier.get("A") {
    Some(seq) => assert_eq(seq, world.a.synced_through("A"))
    None => assert_true(false)
  }
  match barrier.get("B") {
    Some(seq) => assert_eq(seq, world.b.synced_through("B"))
    None => assert_true(false)
  }
  match barrier.get("C") {
    Some(seq) => assert_eq(seq, world.c.synced_through("C"))
    None => assert_true(false)
  }
  let result = world.a.compact(barrier)
  assert_true(result.is_ok())
  match result.report() {
    Some(report) => {
      assert_eq(report.tombstones(), 1)
      assert_eq(report.log_entries(), 2)
    }
    None => assert_true(false)
  }
  // X is gone from the compacted world, not merely hidden; Y and W remain.
  assert_true(!world.a.board().is_deleted(world.x))
  assert_true(!world.a.view().render().contains(world.x))
  let expected = "todo\t" + world.y + "\tY\t\ntodo\t" + world.w + "\tW\t"
  assert_eq(world.a.view().render(), expected)
  // The uncompacted peer still carries the tombstone and cannot resurrect X.
  assert_true(world.b.board().is_deleted(world.x))
  assert_true(@moonbit-crdt.sync_pair(world.a, world.b))
  assert_eq(world.a.view().render(), expected)
  assert_true(!world.a.view().render().contains(world.x))
}

///|
test "F01: a stale member report keeps the tombstone (no reclamation)" {
  let world = f01_shared_world()
  assert_true(@moonbit-crdt.sync_pair(world.a, world.b))
  // C's confirmation is the report it sent before the delete: its A
  // watermark is below the delete's sequence number.
  let stale_c = @moonbit-crdt.MemberConfirmation::new(
    "C",
    @moonbit-crdt.CompactionCapable,
    world.backup_progress,
  )
  let cert = world.a.certify_compaction([
    confirm(world.a, @moonbit-crdt.CompactionCapable),
    confirm(world.b, @moonbit-crdt.CompactionCapable),
    stale_c,
  ])
  assert_true(cert.is_authorized())
  let barrier = cert.barrier()
  match barrier.get("A") {
    Some(seq) => assert_true(seq < world.a.clock())
    None => assert_true(false)
  }
  let result = world.a.compact(barrier)
  assert_true(result.is_ok())
  match result.report() {
    Some(report) => assert_eq(report.tombstones(), 0)
    None => assert_true(false)
  }
  // The delete predates the barrier floor, so the tombstone stays; X is
  // still invisible, and the v2 snapshot still records the delete.
  assert_true(world.a.board().is_deleted(world.x))
  assert_true(!world.a.view().render().contains(world.x))
  assert_true(world.a.export_snapshot_v2().contains("del " + world.x))
  assert_eq(
    world.a.view().render(),
    "todo\t" + world.y + "\tY\t\ntodo\t" + world.w + "\tW\t",
  )
}

///|
test "F01: a missing member report refuses certification" {
  let world = f01_shared_world()
  assert_true(@moonbit-crdt.sync_pair(world.a, world.b))
  assert_true(@moonbit-crdt.sync_pair(world.a, world.c))
  let before = world.a.export_snapshot_v2()
  // C wrote W, so omitting it leaves the writer set open.
  let cert = world.a.certify_compaction([
    confirm(world.a, @moonbit-crdt.CompactionCapable),
    confirm(world.b, @moonbit-crdt.CompactionCapable),
  ])
  assert_true(!cert.is_authorized())
  assert_true(cert.refusal_reason().contains("C"))
  assert_eq(world.a.export_snapshot_v2(), before)
  assert_true(world.a.board().is_deleted(world.x))
}

///|
test "F01: an unknown adapter capability refuses certification" {
  let world = f01_shared_world()
  assert_true(@moonbit-crdt.sync_pair(world.a, world.b))
  assert_true(@moonbit-crdt.sync_pair(world.a, world.c))
  let before = world.a.export_snapshot_v2()
  let unknown_c = @moonbit-crdt.MemberConfirmation::new(
    "C",
    @moonbit-crdt.CompactionCapabilityUnknown,
    progress_map(world.c),
  )
  let cert = world.a.certify_compaction([
    confirm(world.a, @moonbit-crdt.CompactionCapable),
    confirm(world.b, @moonbit-crdt.CompactionCapable),
    unknown_c,
  ])
  assert_true(!cert.is_authorized())
  assert_true(cert.refusal_reason().contains("C"))
  assert_true(cert.refusal_reason().contains("unknown"))
  assert_eq(world.a.export_snapshot_v2(), before)
  // The reason is also returned for a verified legacy adapter.
  let legacy_c = @moonbit-crdt.MemberConfirmation::new(
    "C",
    @moonbit-crdt.CompactionLegacyV1,
    progress_map(world.c),
  )
  let cert_v1 = world.a.certify_compaction([
    confirm(world.a, @moonbit-crdt.CompactionCapable),
    confirm(world.b, @moonbit-crdt.CompactionCapable),
    legacy_c,
  ])
  assert_true(!cert_v1.is_authorized())
  assert_true(cert_v1.refusal_reason().contains("v1"))
}

///|
test "F01: an old backup restored on a new device resets once and keeps the live edits" {
  let world = f01_shared_world()
  assert_true(@moonbit-crdt.sync_pair(world.a, world.b))
  assert_true(@moonbit-crdt.sync_pair(world.a, world.c))
  let cert = world.a.certify_compaction([
    confirm(world.a, @moonbit-crdt.CompactionCapable),
    confirm(world.b, @moonbit-crdt.CompactionCapable),
    confirm(world.c, @moonbit-crdt.CompactionCapable),
  ])
  assert_true(cert.is_authorized())
  assert_true(world.a.compact(cert.barrier()).is_ok())
  // A moves Y while the backup device is offline.
  assert_true(world.a.move_card(world.y, "done"))
  // The backup is restored on a new device with its own identity.
  let backup_board = match @moonbit-crdt.decode_snapshot(world.backup) {
    @moonbit-crdt.SnapshotResult::Decoded(board) => board
    @moonbit-crdt.SnapshotResult::Failed(_) => panic()
  }
  let d = @moonbit-crdt.Session::start(
    backup_board,
    @moonbit-crdt.ReplicaIdentity::new("D", 0L),
  )
  assert_eq(d.writer(), "D")
  assert_eq(d.clock(), world.c_clock)
  assert_true(d.rename_card(world.x, "X2"))
  assert_true(d.rename_card(world.y, "Y2"))
  // The host persists all three pieces (record, progress, change log) and
  // restarts the device offline.
  let record_text = d.save_local()
  let history_text = d.export_history()
  let record = match @moonbit-crdt.decode_local(record_text).record() {
    Some(r) => r
    None => panic()
  }
  let resumed = @moonbit-crdt.Session::restore(record)
  resumed.import_history(history_text)
  assert_eq(resumed.writer(), "D")
  assert_eq(resumed.clock(), d.clock())
  assert_eq(resumed.history_length(), 2)
  // First exchange: the regressed device falls back once and resets.
  let first = world.a.answer_sync_v2(resumed.sync_request())
  assert_true(first.contains("fallback 1"))
  assert_true(first.contains("snapshot "))
  assert_true(resumed.apply_sync_reply(first).is_ok())
  assert_eq(resumed.reset_dropped_edits(), 1)
  assert_true(!resumed.view().render().contains(world.x))
  let expected = "done\t" + world.y + "\tY2\t\ntodo\t" + world.w + "\tW\t"
  assert_eq(resumed.view().render(), expected)
  // The next exchange is incremental again and changes nothing.
  let second = world.a.answer_sync_v2(resumed.sync_request())
  assert_true(second.contains("fallback 0"))
  assert_true(!second.contains("snapshot "))
  assert_true(resumed.apply_sync_reply(second).is_ok())
  assert_eq(resumed.view().render(), expected)
  // A normal exchange then converges both replicas byte-for-byte.
  assert_true(@moonbit-crdt.sync_pair(world.a, resumed))
  assert_eq(world.a.view().render(), expected)
  assert_eq(world.a.export_snapshot(), resumed.export_snapshot())
}

///|
test "F01: a restored backup writes under the new device identity" {
  let world = f01_shared_world()
  let backup_board = match @moonbit-crdt.decode_snapshot(world.backup) {
    @moonbit-crdt.SnapshotResult::Decoded(board) => board
    @moonbit-crdt.SnapshotResult::Failed(_) => panic()
  }
  let e = @moonbit-crdt.Session::start(
    backup_board,
    @moonbit-crdt.ReplicaIdentity::new("E", 0L),
  )
  let id = e.create_card("E card", "todo")
  // The new device's first operation is strictly later than the backup's
  // clock and carries its own writer, so no operation time is reused.
  assert_eq(e.writer(), "E")
  assert_eq(id, "E@" + "\{e.clock()}")
  assert_eq(e.clock(), world.c_clock + 1L)
  assert_true(e.view().render().contains(id))
  // The retired device's backup is untouched and keeps its own writers.
  assert_eq(world.c.writer(), "C")
  assert_eq(world.c.export_snapshot(), world.backup)
  assert_true(world.backup.contains(world.x))
  assert_true(world.backup.contains(world.w))
}

///|
/// The whole stored state of a session, to compare before and after a call
/// that must change nothing (G04-A).
struct G04aState {
  snapshot : String
  record : String
  history : Int
  writers : Array[String]
  progress : Array[Int64]
  tombstones : Int
}

///|
fn g04a_state(s : @moonbit-crdt.Session) -> G04aState {
  let writers = s.progress_writers()
  let progress = []
  for writer in writers.iter() {
    progress.push(s.synced_through(writer))
  }
  G04aState::{
    snapshot: s.export_snapshot_v2(),
    record: s.save_local(),
    history: s.history_length(),
    writers: writers,
    progress: progress,
    tombstones: s.board().tombstone_count(),
  }
}

///|
fn g04a_unchanged(s : @moonbit-crdt.Session, before : G04aState) -> Unit raise Error {
  assert_eq(s.export_snapshot_v2(), before.snapshot)
  assert_eq(s.save_local(), before.record)
  assert_eq(s.history_length(), before.history)
  assert_eq(s.board().tombstone_count(), before.tombstones)
  let writers = s.progress_writers()
  assert_eq(writers.length(), before.writers.length())
  for i = 0; i < writers.length(); i = i + 1 {
    assert_eq(writers[i], before.writers[i])
    assert_eq(s.synced_through(writers[i]), before.progress[i])
  }
}

///|
/// Everyone's confirmation as the host would collect it.  `stale` keeps the
/// reports of B and C from before they saw the delete.
fn g04a_members(
  world : F01World,
  b : @moonbit-crdt.AdapterCapability,
  c : @moonbit-crdt.AdapterCapability,
) -> Array[@moonbit-crdt.MemberConfirmation] {
  [
    confirm(world.a, @moonbit-crdt.CompactionCapable),
    confirm(world.b, b),
    confirm(world.c, c),
  ]
}

///|
/// G04-A: the case the acceptance reproduced.  Alice deletes X, Bob has not
/// confirmed; nothing may be reclaimed and not one byte may change — for a
/// missing confirmation, an unknown adapter and a v1 adapter alike.
test "G04-A: certify_and_compact refuses a missing, unknown or v1 confirmation and changes nothing" {
  let world = f01_shared_world()
  let capable = @moonbit-crdt.CompactionCapable
  let before = g04a_state(world.a)
  assert_eq(before.tombstones, 1)
  // B and C both wrote cards, so a roster of A alone leaves the writer set open.
  let missing = world.a.certify_and_compact([
    confirm(world.a, capable),
  ])
  assert_false(missing.is_compacted())
  assert_eq(
    missing.refusal_reason(),
    "no confirmation from writer B: the confirmed writer set is not closed",
  )
  assert_eq(missing.barrier().length(), 0)
  assert_eq(missing.report().tombstones(), 0)
  assert_eq(missing.report().log_entries(), 0)
  g04a_unchanged(world.a, before)
  let unknown = world.a.certify_and_compact(
    g04a_members(world, @moonbit-crdt.CompactionCapabilityUnknown, capable),
  )
  assert_false(unknown.is_compacted())
  assert_eq(unknown.refusal_reason(), "adapter capability unknown for member B")
  let legacy = world.a.certify_and_compact(
    g04a_members(world, @moonbit-crdt.CompactionLegacyV1, capable),
  )
  assert_false(legacy.is_compacted())
  assert_eq(
    legacy.refusal_reason(),
    "member B runs a v1 adapter that cannot apply compaction barriers",
  )
  let nobody = world.a.certify_and_compact([])
  assert_true(nobody.refusal_reason().has_prefix("no member confirmation"))
  g04a_unchanged(world.a, before)
  // The candidate is what A alone may assume — through its own delete,
  // which is A@4 after the merges; it confirms nothing.
  assert_eq(world.a.compaction_candidate().get("A"), Some(4L))
  // `compact` stays the trusted primitive and still does not certify: handed
  // that candidate, it reclaims the delete nobody confirmed.  That is why a
  // host's default is `certify_and_compact`, and why `compact` is only for a
  // host that certifies elsewhere.
  let unconfirmed = world.a.compact(world.a.compaction_candidate())
  assert_true(unconfirmed.is_ok())
  match unconfirmed.report() {
    Some(report) => {
      assert_eq(report.tombstones(), 1)
      assert_eq(report.log_entries(), 2)
    }
    None => fail("the trusted primitive did not compact")
  }
}

///|
/// G04-A: a stale report lowers the barrier inside the same call — the
/// delete outside it is kept — and a complete report reclaims it.
test "G04-A: a stale report keeps the tombstone and a complete one reclaims it, each in one call" {
  let world = f01_shared_world()
  let capable = @moonbit-crdt.CompactionCapable
  // B and C have not seen the delete: their A watermark is 1, the delete is A@4.
  let stale = world.a.certify_and_compact(g04a_members(world, capable, capable))
  assert_true(stale.is_compacted())
  assert_eq(stale.refusal_reason(), "")
  assert_eq(stale.barrier().get("A"), Some(1L))
  assert_eq(stale.report().tombstones(), 0)
  // Only the change below the barrier (the creation of X) leaves the log.
  assert_eq(stale.report().log_entries(), 1)
  assert_eq(world.a.board().tombstone_count(), 1)
  assert_true(world.a.board().is_deleted(world.x))
  assert_eq(world.a.history_length(), 1)
  // Everyone has the delete: the tombstone is reclaimed and the log is empty.
  assert_true(@moonbit-crdt.sync_pair(world.a, world.b))
  assert_true(@moonbit-crdt.sync_pair(world.a, world.c))
  let complete = world.a.certify_and_compact(g04a_members(world, capable, capable))
  assert_true(complete.is_compacted())
  assert_eq(complete.barrier().get("A"), Some(4L))
  assert_eq(complete.report().tombstones(), 1)
  assert_eq(complete.report().log_entries(), 1)
  assert_eq(world.a.board().tombstone_count(), 0)
  assert_eq(world.a.history_length(), 0)
  assert_false(world.a.board().is_deleted(world.x))
  assert_eq(
    world.a.view().render(),
    "todo\t" + world.y + "\tY\t\ntodo\t" + world.w + "\tW\t",
  )
  // Y and W are intact on the peer that has not compacted.
  assert_true(@moonbit-crdt.sync_pair(world.a, world.b))
  assert_eq(world.b.view().render(), world.a.view().render())
  assert_false(world.b.view().render().contains(world.x))
}

///|
/// G04-A: what a certification showed earlier is not applied later.  A writer
/// this replica has learned about since makes the same call refuse; with that
/// writer's confirmation it reclaims.
test "G04-A: a writer learned after a certification was shown makes the next call refuse" {
  let world = f01_shared_world()
  let capable = @moonbit-crdt.CompactionCapable
  assert_true(@moonbit-crdt.sync_pair(world.a, world.b))
  assert_true(@moonbit-crdt.sync_pair(world.a, world.c))
  let shown = world.a.certify_compaction(g04a_members(world, capable, capable))
  assert_true(shown.is_authorized())
  // A learns a fourth writer after that.
  let d = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("f01"),
    @moonbit-crdt.ReplicaIdentity::new("D", 0L),
  )
  let z = d.create_card("Z", "todo")
  assert_true(@moonbit-crdt.sync_pair(world.a, d))
  let before = g04a_state(world.a)
  assert_eq(before.tombstones, 1)
  let refused = world.a.certify_and_compact(
    g04a_members(world, capable, capable),
  )
  assert_false(refused.is_compacted())
  assert_eq(
    refused.refusal_reason(),
    "no confirmation from writer D: the confirmed writer set is not closed",
  )
  g04a_unchanged(world.a, before)
  // With D's confirmation the same call reclaims.  B and C have not seen D,
  // so the barrier has no entry for D; the delete is A's, and A@4 is covered.
  let complete = world.a.certify_and_compact([
    confirm(world.a, capable),
    confirm(world.b, capable),
    confirm(world.c, capable),
    confirm(d, capable),
  ])
  assert_true(complete.is_compacted())
  // B and C have not seen D, so no entry covers D; the delete is A's and A@4
  // is covered.
  assert_eq(complete.barrier().get("D"), None)
  assert_eq(complete.barrier().get("A"), Some(4L))
  assert_eq(complete.report().tombstones(), 1)
  assert_eq(world.a.board().tombstone_count(), 0)
  assert_eq(
    world.a.view().render(),
    "todo\t" + world.y + "\tY\t\ntodo\t" + world.w + "\tW\t\ntodo\t" + z + "\tZ\t",
  )
}

///|
/// G07-4 (RFC §9 D5): after a crash (record-only restore) or snapshot import,
/// the progress map no longer mentions writers whose cards, field edits, tags
/// or v2 tombstones are still provably in the board.  Certification must refuse
/// when the roster omits any of them and leave the session untouched.
test "G07-4: certification refuses when a writer provably in the board is omitted from the roster" {
  let capable = @moonbit-crdt.CompactionCapable
  // 1. Card creator present only in the board after a crash (record-only restore).
  let world = f01_shared_world()
  assert_true(@moonbit-crdt.sync_pair(world.a, world.b))
  assert_true(@moonbit-crdt.sync_pair(world.a, world.c))
  let a_rec = match @moonbit-crdt.decode_local(world.a.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  let a_crashed = @moonbit-crdt.Session::restore(a_rec)
  // After crash, A only has progress for itself; B and C are provably in the board.
  assert_eq(a_crashed.progress_writers(), ["A"])
  assert_eq(a_crashed.board().known_writers(), ["A", "B", "C"])
  let before = g04a_state(a_crashed)
  let refused_b = a_crashed.certify_and_compact([
    confirm(world.a, capable),
    confirm(world.c, capable),
  ])
  assert_false(refused_b.is_compacted())
  assert_eq(
    refused_b.refusal_reason(),
    "no confirmation from writer B: the confirmed writer set is not closed",
  )
  g04a_unchanged(a_crashed, before)

  // 2. Field editor (LWW title writer), tag writer (OR-Set), and v2 tombstone writer
  //    learned solely via snapshot import (never added to `seen`).
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-4"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-4"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let c = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-4"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  let d = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-4"),
    @moonbit-crdt.ReplicaIdentity::new("D", 0L),
  )
  let x = a.create_card("X", "todo")
  let y = a.create_card("Y", "todo")
  assert_true(b.receive_snapshot(a.export_snapshot_v2()).is_ok())
  assert_true(b.rename_card(y, "Y-by-B"))
  assert_true(c.receive_snapshot(b.export_snapshot_v2()).is_ok())
  assert_true(c.add_tag(y, "urgent"))
  assert_true(d.receive_snapshot(c.export_snapshot_v2()).is_ok())
  assert_true(d.delete_card(x))
  // A imports D's v2 snapshot directly: A has progress only for A, yet B (title),
  // C (tag) and D (tombstone) are provably present in A's board.
  assert_true(a.receive_snapshot(d.export_snapshot_v2()).is_ok())
  assert_eq(a.progress_writers(), ["A"])
  assert_eq(a.board().known_writers(), ["A", "B", "C", "D"])
  let snap_before = a.export_snapshot_v2()
  let miss_b = a.certify_compaction([
    confirm(a, capable),
    confirm(c, capable),
    confirm(d, capable),
  ])
  assert_false(miss_b.is_authorized())
  assert_true(miss_b.refusal_reason().contains("writer B"))
  let miss_c = a.certify_compaction([
    confirm(a, capable),
    confirm(b, capable),
    confirm(d, capable),
  ])
  assert_false(miss_c.is_authorized())
  assert_true(miss_c.refusal_reason().contains("writer C"))
  let miss_d = a.certify_compaction([
    confirm(a, capable),
    confirm(b, capable),
    confirm(c, capable),
  ])
  assert_false(miss_d.is_authorized())
  assert_true(miss_d.refusal_reason().contains("writer D"))
  assert_eq(a.export_snapshot_v2(), snap_before)
  // Providing all four reports authorizes certification cleanly.
  let ok = a.certify_compaction([
    confirm(a, capable),
    confirm(b, capable),
    confirm(c, capable),
    confirm(d, capable),
  ])
  assert_true(ok.is_authorized())
}
