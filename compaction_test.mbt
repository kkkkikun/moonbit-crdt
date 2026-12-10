// Compaction tests (S3-2/S3-3, Issues #15/#16).
//
// These assert the engine mechanics of the S3-1 RFC: a host-certified
// per-writer barrier reclaims only tombstones it covers, trims the own
// change log, refuses barriers this replica has not reached, and the v2
// snapshot carries the barrier and tombstone metadata so regression can be
// detected.  The v2 local recovery record keeps the same metadata across a
// restart.  Invisibility of deleted cards is asserted on concrete card
// data, and convergence byte-for-byte.

///|
fn compact_pair_of_board() -> (@moonbit-crdt.Session, @moonbit-crdt.Session) {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-2"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-2"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  (a, b)
}

///|
/// A deletes X (the third op on the board), B creates Y in between; after
/// two exchanges both replicas have applied everything.
fn compact_pair_with_deleted() -> (@moonbit-crdt.Session, @moonbit-crdt.Session) {
  let (a, b) = compact_pair_of_board()
  let _ = a.create_card("X", "todo")
  let _ = @moonbit-crdt.sync_pair(a, b)
  let _ = b.create_card("Y", "todo")
  let _ = @moonbit-crdt.sync_pair(a, b)
  let _ = a.delete_card("A@1")
  let _ = @moonbit-crdt.sync_pair(a, b)
  (a, b)
}

///|
test "S3-2: a certified barrier reclaims tombstones and trims the change log" {
  let (a, b) = compact_pair_with_deleted()
  let barrier : Map[String, Int64] = Map([("A", 3L), ("B", 2L)])
  let result = a.compact(barrier)
  assert_true(result.is_ok())
  match result.report() {
    Some(report) => {
      assert_eq(report.tombstones(), 1)
      assert_eq(report.log_entries(), 2)
    }
    None => assert_true(false)
  }
  // The deleted card is gone from the board, not just hidden.
  assert_true(!a.board().is_deleted("A@1"))
  assert_eq(a.view().render(), "todo\tB@2\tY\t")
  assert_eq(a.synced_through("A"), 3L)
  assert_eq(a.synced_through("B"), 2L)
  // Incremental sync never re-delivers foreign state; a full snapshot from
  // an uncompacted peer re-adds the tombstone but never the card (I1).
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(!a.board().is_deleted("A@1"))
  assert_eq(a.view().render(), "todo\tB@2\tY\t")
  assert_true(a.receive_snapshot(b.export_snapshot()).is_ok())
  assert_true(a.board().is_deleted("A@1"))
  assert_eq(a.view().render(), "todo\tB@2\tY\t")
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "S3-2: a barrier that does not cover a delete keeps the tombstone" {
  let (a, _) = compact_pair_with_deleted()
  let barrier : Map[String, Int64] = Map([("A", 2L), ("B", 2L)])
  let result = a.compact(barrier)
  assert_true(result.is_ok())
  match result.report() {
    Some(report) => {
      assert_eq(report.tombstones(), 0)
      // The create (seq 1) is trimmed, the delete (seq 3) is kept.
      assert_eq(report.log_entries(), 1)
    }
    None => assert_true(false)
  }
  assert_true(a.board().is_deleted("A@1"))
  assert_eq(a.view().render(), "todo\tB@2\tY\t")
}

///|
test "S3-2: a barrier above local progress is refused and changes nothing" {
  let (a, b) = compact_pair_with_deleted()
  let before = a.export_snapshot()
  let history_before = a.history_length()
  let barrier : Map[String, Int64] = Map([("A", 99L)])
  let result = a.compact(barrier)
  assert_true(!result.is_ok())
  assert_true(result.refusal_reason().contains("A"))
  assert_eq(a.export_snapshot(), before)
  assert_eq(a.history_length(), history_before)
  assert_true(a.board().is_deleted("A@1"))
  // Still fully syncable afterwards.
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_eq(a.view().render(), "todo\tB@2\tY\t")
}

///|
test "S3-2: snapshot v2 round-trips the barrier and tombstone metadata" {
  let (a, _) = compact_pair_with_deleted()
  let barrier : Map[String, Int64] = Map([("A", 2L), ("B", 2L)])
  let _ = a.compact(barrier)
  let text = a.export_snapshot_v2()
  assert_true(text.contains("version 2"))
  assert_true(text.contains("compact A 2"))
  assert_true(text.contains("compact B 2"))
  assert_true(text.contains("del A@1 A 3"))
  let decoded = @moonbit-crdt.decode_snapshot(text)
  match decoded {
    @moonbit-crdt.SnapshotResult::Decoded(board) => {
      match board.compact_barrier().get("A") {
        Some(v) => assert_eq(v, 2L)
        None => assert_true(false)
      }
      match board.tombstone("A@1") {
        Some(tomb) => {
          assert_eq(tomb.writer(), "A")
          assert_eq(tomb.seq(), 3L)
        }
        None => assert_true(false)
      }
      assert_true(board.is_deleted("A@1"))
    }
    @moonbit-crdt.SnapshotResult::Failed(_) => assert_true(false)
  }
  // The v1 snapshot stays conservative: no barrier, no tombstone writer.
  let v1 = a.export_snapshot()
  assert_true(v1.contains("version 1"))
  assert_true(!v1.contains("compact "))
  match @moonbit-crdt.decode_snapshot(v1) {
    @moonbit-crdt.SnapshotResult::Decoded(board) => {
      match board.tombstone("A@1") {
        Some(tomb) => assert_eq(tomb.writer(), "")
        None => assert_true(false)
      }
      assert_true(board.is_deleted("A@1"))
    }
    @moonbit-crdt.SnapshotResult::Failed(_) => assert_true(false)
  }
}

///|
test "S3-2: tombstone merge keeps the reclaimable metadata" {
  let base = @moonbit-crdt.Board::new("s3-2")
  let known = base.with_deleted_by("A@1", "A", 3L)
  let unknown = base.with_deleted("A@1")
  let merged = @moonbit-crdt.Board::merge(known, unknown)
  match merged.tombstone("A@1") {
    Some(tomb) => {
      assert_eq(tomb.writer(), "A")
      assert_eq(tomb.seq(), 3L)
    }
    None => assert_true(false)
  }
  let newer = base.with_deleted_by("A@1", "B", 5L)
  let merged_newer = @moonbit-crdt.Board::merge(known, newer)
  match merged_newer.tombstone("A@1") {
    Some(tomb) => {
      assert_eq(tomb.writer(), "B")
      assert_eq(tomb.seq(), 5L)
    }
    None => assert_true(false)
  }
}

///|
test "S3-2: a trimmed log falls back once and then returns to incremental" {
  let (a, b) = compact_pair_with_deleted()
  let barrier : Map[String, Int64] = Map([("A", 3L), ("B", 2L)])
  let _ = a.compact(barrier)
  let _ = a.create_card("Z", "todo")
  let c = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-2"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  // First exchange: C has no progress at all -> one full snapshot.
  let first = a.answer_sync(c.sync_request())
  assert_true(first.contains("fallback 1"))
  assert_true(first.contains("snapshot "))
  assert_true(c.apply_sync_reply(first).is_ok())
  // Second exchange: C's progress is the responder's clock -> incremental.
  let second = a.answer_sync(c.sync_request())
  assert_true(second.contains("fallback 0"))
  assert_true(!second.contains("snapshot "))
  assert_true(c.apply_sync_reply(second).is_ok())
  assert_eq(c.view().render(), "todo\tA@4\tZ\t\ntodo\tB@2\tY\t")
  assert_eq(c.view().render(), a.view().render())
  // Compaction made the compacted replica's snapshot smaller than the
  // uncompacted peer's: the reclaimed tombstone and card data are gone.
  assert_true(b.export_snapshot().contains("A@1"))
  assert_true(!a.export_snapshot().contains("A@1"))
  assert_true(a.export_snapshot().length() < b.export_snapshot().length())
}

///|
test "S3-3: the v2 local record restores the barrier and tombstone writers" {
  let (a, b) = compact_pair_with_deleted()
  // A replica without compaction state still writes the v1 record.
  let v1 = b.save_local()
  assert_true(v1.contains("version 1\n"))
  assert_true(!v1.contains("compact "))
  // After compaction the record upgrades to v2 and keeps the barrier and
  // the tombstone writer, so a restart cannot lose them.  The barrier
  // covers seq 2 but not the delete at seq 3, so the tombstone survives.
  let barrier : Map[String, Int64] = Map([("A", 2L), ("B", 2L)])
  let _ = a.compact(barrier)
  let v2 = a.save_local()
  assert_true(v2.contains("version 2\n"))
  assert_true(v2.contains("compact A 2"))
  assert_true(v2.contains("compact B 2"))
  assert_true(v2.contains("del A@1 A 3"))
  let restored = match @moonbit-crdt.decode_local(v2).record() {
    Some(r) => r
    None => panic()
  }
  match restored.board().compact_barrier().get("A") {
    Some(v) => assert_eq(v, 2L)
    None => assert_true(false)
  }
  match restored.board().tombstone("A@1") {
    Some(tomb) => {
      assert_eq(tomb.writer(), "A")
      assert_eq(tomb.seq(), 3L)
    }
    None => assert_true(false)
  }
  assert_eq(restored.writer(), "A")
  assert_eq(restored.clock(), 3L)
  // The user-visible board survives the restart unchanged.
  assert_eq(restored.board().view().render(), "todo\tB@2\tY\t")
  assert_eq(restored.board().view().render(), a.view().render())
  // Restarting from the record keeps the v2 encoding stable.
  let resumed = @moonbit-crdt.Session::restore(restored)
  assert_eq(resumed.save_local(), v2)
}
