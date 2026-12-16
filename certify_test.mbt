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
