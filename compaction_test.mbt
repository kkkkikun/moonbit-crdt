// Compaction tests (S3-2/S3-3/S3-4, Issues #15/#16/#17).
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
/// The S3-3 world: A creates X, B creates Y (both synced everywhere), A
/// deletes X and compacts with the certified barrier `(A:3, B:2)`, then
/// creates Z.  R joined before the deletion and went offline; while
/// offline it renamed X (deleted in the compacted world), renamed Y
/// (alive) and created K.
fn regressed_world() -> (@moonbit-crdt.Session, @moonbit-crdt.Session, @moonbit-crdt.Session) raise Error {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-3"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-3"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let r = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-3"),
    @moonbit-crdt.ReplicaIdentity::new("R", 0L),
  )
  let x = a.create_card("X", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(a, r))
  let y = b.create_card("Y", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(b, r))
  assert_true(a.delete_card(x))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let barrier : Map[String, Int64] = Map([("A", 3L), ("B", 2L)])
  let _ = a.compact(barrier)
  let _ = a.create_card("Z", "todo")
  // R's offline edits: one on a card deleted in the compacted world, one
  // on a live card, one brand-new card.
  assert_true(r.rename_card(x, "X2"))
  assert_true(r.rename_card(y, "Y2"))
  let _ = r.create_card("K", "todo")
  (a, b, r)
}

///|
/// The foreign-writer regression world: A, B and C each create a card, B
/// deletes its card locally, C then writes at wall 2 so that R can reach
/// progress A:2 without ever learning B's delete, and A compacts with the
/// barrier `(A:2, B:2, C:2)` and writes Z.  R is below the barrier only in
/// B's writer, so the responder can detect the regression only from the
/// request's `have` lines, not from its own trimmed history.
fn foreign_regression_world() -> (@moonbit-crdt.Session, @moonbit-crdt.Session, @moonbit-crdt.Session) raise Error {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-4"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-4"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let c = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-4"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  let r = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-4"),
    @moonbit-crdt.ReplicaIdentity::new("R", 0L),
  )
  let _ = a.create_card("X", "todo")
  let y = b.create_card("Y", "todo")
  let _ = c.create_card("W", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(a, c))
  assert_true(b.delete_card(y))
  let _ = c.create_card("V", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, c))
  // R joins here: it receives A's snapshot (Y still alive) and its
  // progress with A advances to 2 without ever seeing B's delete.
  assert_true(@moonbit-crdt.sync_pair(a, r))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let _ = a.create_card("Z", "todo")
  let barrier : Map[String, Int64] = Map([("A", 2L), ("B", 2L), ("C", 2L)])
  assert_true(a.compact(barrier).is_ok())
  (a, b, r)
}

///|
/// The S3-4 matrix world: A, B and C each create a card, sync everywhere
/// including R, then each deletes its own card concurrently; after the
/// deletes are synced A compacts with the barrier `(A:2, B:2, C:2)` and
/// creates Z.  R went offline before the deletes; while offline it renamed
/// the three deleted cards and created K.
fn matrix_world() -> (@moonbit-crdt.Session, @moonbit-crdt.Session, @moonbit-crdt.Session, @moonbit-crdt.Session) raise Error {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-4"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-4"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let c = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-4"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  let r = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-4"),
    @moonbit-crdt.ReplicaIdentity::new("R", 0L),
  )
  let x = a.create_card("X", "todo")
  let y = b.create_card("Y", "todo")
  let w = c.create_card("W", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(a, c))
  assert_true(@moonbit-crdt.sync_pair(a, r))
  // Concurrent deletes: each replica deletes its own card, then the
  // deletes are synced across A/B/C before the compaction.
  assert_true(a.delete_card(x))
  assert_true(b.delete_card(y))
  assert_true(c.delete_card(w))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(a, c))
  assert_true(@moonbit-crdt.sync_pair(b, c))
  let barrier : Map[String, Int64] = Map([("A", 2L), ("B", 2L), ("C", 2L)])
  let result = a.compact(barrier)
  assert_true(result.is_ok())
  match result.report() {
    Some(report) => {
      // Only A's own tombstone carries a writer; B's and C's deletes
      // reached A through v1 change payloads, so those tombstones are
      // old-style and never reclaimable (RFC §8.2).
      assert_eq(report.tombstones(), 1)
      assert_eq(report.log_entries(), 2)
    }
    None => assert_true(false)
  }
  let _ = a.create_card("Z", "todo")
  // R's offline edits: renames of the three deleted cards plus a new card.
  assert_true(r.rename_card(x, "X2"))
  assert_true(r.rename_card(y, "Y2"))
  assert_true(r.rename_card(w, "W2"))
  let _ = r.create_card("K", "todo")
  (a, b, c, r)
}

///|
/// The same op sequence as `regressed_world` without the compaction.
fn uncompacted_world() -> (@moonbit-crdt.Session, @moonbit-crdt.Session) raise Error {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-3"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-3"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let x = a.create_card("X", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let _ = b.create_card("Y", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(a.delete_card(x))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let _ = a.create_card("Z", "todo")
  (a, b)
}

///|
/// Extracts the escaped payload of the first `change` line of a reply
/// (fields are percent-encoded, so the payload runs to the end of the
/// line).
fn change_payload_of(reply : String) -> String {
  let parts = []
  for part in reply.split("change ").iter() {
    parts.push(part.to_owned())
  }
  if parts.length() != 2 {
    return ""
  }
  let lines = []
  for part in parts[1].split("\n").iter() {
    lines.push(part.to_owned())
  }
  lines[0]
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
  // an uncompacted peer re-adds the tombstone but never the reclaimed card
  // data (I1).
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(!a.board().is_deleted("A@1"))
  assert_eq(a.view().render(), "todo\tB@2\tY\t")
  assert_true(a.receive_snapshot(b.export_snapshot()).is_ok())
  assert_true(a.board().is_deleted("A@1"))
  assert_eq(a.view().render(), "todo\tB@2\tY\t")
  assert_true(!a.export_snapshot().contains("card A@1"))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_eq(a.view().render(), b.view().render())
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

///|
test "S3-3: a regressed replica resets and keeps its post-barrier edits (I2)" {
  let (a, _, r) = regressed_world()
  let first = a.answer_sync_v2(r.sync_request())
  assert_true(first.contains("fallback 1"))
  assert_true(first.contains("snapshot "))
  assert_true(first.contains("compact A 3"))
  assert_true(first.contains("compact B 2"))
  assert_true(r.apply_sync_reply(first).is_ok())
  // The card deleted before the barrier is invisible; the offline edit on
  // the live card, the offline card and the compacted world's card are all
  // there.
  assert_true(!r.view().render().contains("X"))
  assert_eq(r.view().render(), "todo\tA@4\tZ\t\ntodo\tB@2\tY2\t\ntodo\tR@5\tK\t")
  // Progress advanced to the barrier (and to the responder's clock).
  assert_eq(r.synced_through("A"), 4L)
  assert_eq(r.synced_through("B"), 2L)
  // The normal exchange then converges both replicas byte-for-byte.
  assert_true(@moonbit-crdt.sync_pair(a, r))
  assert_eq(a.export_snapshot(), r.export_snapshot())
  assert_eq(a.view().render(), r.view().render())
}

///|
test "S3-3: post-barrier edits on deleted cards are dropped and counted (I3)" {
  let (a, b, r) = regressed_world()
  let first = a.answer_sync_v2(r.sync_request())
  assert_true(r.apply_sync_reply(first).is_ok())
  // Exactly the offline rename of the deleted card was dropped.
  assert_eq(r.reset_dropped_edits(), 1)
  assert_true(!r.view().render().contains("X"))
  assert_true(!r.export_snapshot().contains("X2"))
  // A peer past the barrier applying the same reply drops nothing.
  let reply_for_b = a.answer_sync_v2(b.sync_request())
  assert_true(reply_for_b.contains("fallback 0"))
  assert_true(b.apply_sync_reply(reply_for_b).is_ok())
  assert_eq(b.reset_dropped_edits(), 0)
}

///|
test "S3-3: a peer below the barrier falls back once, then incremental (I4)" {
  let (a, _, r) = regressed_world()
  let first = a.answer_sync_v2(r.sync_request())
  assert_true(first.contains("fallback 1"))
  assert_true(r.apply_sync_reply(first).is_ok())
  let second = a.answer_sync_v2(r.sync_request())
  assert_true(second.contains("fallback 0"))
  assert_true(!second.contains("snapshot "))
  assert_true(r.apply_sync_reply(second).is_ok())
  // The second exchange delivered no changes and changed nothing: the
  // fallback happened exactly once, and r's own edits are untouched.
  assert_eq(r.view().render(), "todo\tA@4\tZ\t\ntodo\tB@2\tY2\t\ntodo\tR@5\tK\t")
  // The next exchange in the other direction then converges normally.
  assert_true(@moonbit-crdt.sync_pair(a, r))
  assert_eq(r.view().render(), a.view().render())
  assert_eq(r.export_snapshot(), a.export_snapshot())
}

///|
test "S3-3: a peer past the barrier takes the unchanged incremental path (I5)" {
  let (a, b, _) = regressed_world()
  let (ua, ub) = uncompacted_world()
  let reply_c = a.answer_sync_v2(b.sync_request())
  let reply_u = ua.answer_sync_v2(ub.sync_request())
  assert_true(reply_c.contains("fallback 0"))
  assert_true(!reply_c.contains("snapshot "))
  // The delivered change payload is byte-identical to the uncompacted
  // flow; only the barrier hint line differs.
  assert_eq(change_payload_of(reply_c), change_payload_of(reply_u))
  assert_true(b.apply_sync_reply(reply_c).is_ok())
  assert_true(ub.apply_sync_reply(reply_u).is_ok())
  assert_eq(b.reset_dropped_edits(), 0)
  assert_eq(b.export_snapshot(), ub.export_snapshot())
  assert_eq(b.view().render(), ub.view().render())
}

///|
/// R is below the compaction barrier only in B's writer: its own history
/// hole check passes (have[A] reaches the oldest retained entry), but the
/// responder must still force the fallback so R resets and B's deleted
/// card becomes invisible (S3-1 RFC §5.1, I4).
test "S3-4: a requester below the barrier in a foreign writer is reset (I4)" {
  let (a, b, r) = foreign_regression_world()
  // Without the barrier-aware check this reply would be `fallback 0` and
  // R would keep B's deleted card visible forever.
  let first = a.answer_sync_v2(r.sync_request())
  assert_true(first.contains("fallback 1"))
  assert_true(first.contains("snapshot "))
  assert_true(first.contains("compact A 2"))
  assert_true(first.contains("compact B 2"))
  assert_true(first.contains("compact C 2"))
  assert_true(r.apply_sync_reply(first).is_ok())
  // B's deleted card is invisible; A's, C's and R's cards are all there.
  assert_true(!r.view().render().contains("B@1"))
  assert_eq(r.view().render(), "todo\tA@1\tX\t\ntodo\tA@3\tZ\t\ntodo\tC@1\tW\t\ntodo\tC@2\tV\t")
  assert_eq(r.synced_through("A"), 3L)
  assert_eq(r.synced_through("B"), 2L)
  assert_eq(r.synced_through("C"), 2L)
  assert_eq(r.reset_dropped_edits(), 0)
  // The second exchange is incremental again and changes nothing.
  let second = a.answer_sync_v2(r.sync_request())
  assert_true(second.contains("fallback 0"))
  assert_true(!second.contains("snapshot "))
  assert_true(r.apply_sync_reply(second).is_ok())
  assert_eq(r.view().render(), "todo\tA@1\tX\t\ntodo\tA@3\tZ\t\ntodo\tC@1\tW\t\ntodo\tC@2\tV\t")
  // Normal exchanges then converge everything byte-for-byte; B, which is
  // below the barrier in C's writer, resets through the same path.
  assert_true(@moonbit-crdt.sync_pair(a, r))
  assert_eq(a.export_snapshot(), r.export_snapshot())
  assert_eq(a.view().render(), r.view().render())
  let reply_b = a.answer_sync_v2(b.sync_request())
  assert_true(reply_b.contains("fallback 1"))
  assert_true(b.apply_sync_reply(reply_b).is_ok())
  assert_eq(b.view().render(), a.view().render())
}

///|
/// Stale state re-delivered to the compacted replica — a change stream
/// that still contains the reclaimed card, and old v1 snapshots from the
/// regressed peer — must not resurrect a reclaimed card (S3-1 RFC I1).
test "S3-4: late renames and old snapshots cannot resurrect a reclaimed card (I1)" {
  let (a, _, r) = regressed_world()
  // The regressed peer's snapshot still carries the reclaimed card with
  // its late rename.
  let stale_reply = r.answer_sync_v2(a.sync_request())
  assert_true(stale_reply.contains("fallback 1"))
  assert_true(a.apply_sync_reply(stale_reply).is_ok())
  assert_true(!a.view().render().contains("A@1"))
  assert_eq(a.view().render(), "todo\tA@4\tZ\t\ntodo\tB@2\tY2\t\ntodo\tR@5\tK\t")
  // A change stream touching the reclaimed card is dropped too, while the
  // live edits on the other cards are applied.
  assert_true(r.rename_card("R@5", "K2"))
  let stale_changes = r.answer_sync_v2(a.sync_request())
  assert_true(stale_changes.contains("fallback 0"))
  assert_true(a.apply_sync_reply(stale_changes).is_ok())
  assert_true(!a.view().render().contains("A@1"))
  assert_true(a.view().render().contains("K2"))
  // The same holds for an old v1 snapshot received out of band.
  let stale_snapshot = r.export_snapshot()
  assert_true(a.receive_snapshot(stale_snapshot).is_ok())
  assert_true(!a.view().render().contains("A@1"))
  assert_true(!a.export_snapshot().contains("A@1"))
  // Once the regressed peer resets through the compacted world, both
  // replicas converge byte-for-byte.
  let reset_reply = a.answer_sync_v2(r.sync_request())
  assert_true(reset_reply.contains("fallback 1"))
  assert_true(r.apply_sync_reply(reset_reply).is_ok())
  assert_eq(r.view().render(), a.view().render())
  assert_eq(r.export_snapshot(), a.export_snapshot())
  assert_eq(r.reset_dropped_edits(), 1)
  assert_true(@moonbit-crdt.sync_pair(a, r))
  assert_eq(r.view().render(), a.view().render())
}

///|
/// Three replicas delete their own cards concurrently; A then compacts
/// while R was offline.  R's stale state (renames of the three deleted
/// cards plus a new card) reaches A through every entry point, and R
/// resets; the whole matrix converges with no resurrection (Issue #17).
test "S3-4: concurrent deletes plus a regressed replica converge with no resurrection" {
  let (a, b, c, r) = matrix_world()
  // Stale state arrives at the compacted replica through both the v2
  // change path and the public v1 snapshot primitive.
  let stale_reply = r.answer_sync_v2(a.sync_request())
  assert_true(a.apply_sync_reply(stale_reply).is_ok())
  assert_true(!a.view().render().contains("A@1"))
  assert_true(!a.view().render().contains("B@1"))
  assert_true(!a.view().render().contains("C@1"))
  assert_eq(a.view().render(), "todo\tA@3\tZ\t\ntodo\tR@5\tK\t")
  assert_true(a.receive_snapshot(r.export_snapshot()).is_ok())
  assert_true(!a.view().render().contains("A@1"))
  assert_true(!a.view().render().contains("B@1"))
  assert_true(!a.view().render().contains("C@1"))
  assert_eq(a.view().render(), "todo\tA@3\tZ\t\ntodo\tR@5\tK\t")
  // The regressed replica resets: all three offline renames of deleted
  // cards are dropped and counted, the offline card survives.
  let first = a.answer_sync_v2(r.sync_request())
  assert_true(first.contains("fallback 1"))
  assert_true(first.contains("compact A 2"))
  assert_true(first.contains("compact B 2"))
  assert_true(first.contains("compact C 2"))
  assert_true(r.apply_sync_reply(first).is_ok())
  assert_eq(r.reset_dropped_edits(), 3)
  assert_eq(r.view().render(), "todo\tA@3\tZ\t\ntodo\tR@5\tK\t")
  // Progress with A advances to the responder's clock hint, which R's own
  // stale K@5 has legitimately raised to 5.
  assert_eq(r.synced_through("A"), 5L)
  assert_eq(r.synced_through("B"), 2L)
  assert_eq(r.synced_through("C"), 2L)
  let second = a.answer_sync_v2(r.sync_request())
  assert_true(second.contains("fallback 0"))
  assert_true(!second.contains("snapshot "))
  assert_true(r.apply_sync_reply(second).is_ok())
  // The peers past the barrier take the unchanged incremental path.
  let reply_b = a.answer_sync_v2(b.sync_request())
  assert_true(reply_b.contains("fallback 0"))
  assert_true(b.apply_sync_reply(reply_b).is_ok())
  let reply_c = a.answer_sync_v2(c.sync_request())
  assert_true(reply_c.contains("fallback 0"))
  assert_true(c.apply_sync_reply(reply_c).is_ok())
  // Everyone exchanges normally until the full matrix converges.
  assert_true(@moonbit-crdt.sync_pair(a, r))
  assert_true(@moonbit-crdt.sync_pair(b, r))
  assert_true(@moonbit-crdt.sync_pair(c, r))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(a, c))
  assert_eq(a.view().render(), "todo\tA@3\tZ\t\ntodo\tR@5\tK\t")
  assert_eq(b.view().render(), a.view().render())
  assert_eq(c.view().render(), a.view().render())
  assert_eq(r.view().render(), a.view().render())
  // No replica shows the deleted cards.  X's tombstone was reclaimed, so
  // its card data is gone from the compacted world; Y's and W's tombstones
  // reached A through v1 change payloads and are old-style (never
  // reclaimable, RFC §8.2), so their hidden data may persist.
  for session in [a, b, c, r].iter() {
    assert_true(!session.view().render().contains("A@1"))
    assert_true(!session.view().render().contains("B@1"))
    assert_true(!session.view().render().contains("C@1"))
  }
  assert_true(!r.export_snapshot().contains("card A@1"))
  assert_true(!a.export_snapshot().contains("card A@1"))
}

///|
/// Compaction without deletes must not change the visible board, and
/// editing on a session restored from the v2 snapshot must match the
/// uncompacted trajectory byte-for-byte (S3-1 RFC I6).
test "S3-4: compaction without deletes keeps the view and edits (I6)" {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-4"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("s3-4"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let _ = a.create_card("X", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let _ = b.create_card("Y", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let before_view = a.view().render()
  let before_v1 = a.export_snapshot()
  let barrier : Map[String, Int64] = Map([("A", 1L), ("B", 2L)])
  let result = a.compact(barrier)
  assert_true(result.is_ok())
  match result.report() {
    Some(report) => {
      assert_eq(report.tombstones(), 0)
      assert_eq(report.log_entries(), 1)
    }
    None => assert_true(false)
  }
  // Nothing visible changed and the v1 snapshot is byte-identical.
  assert_eq(a.view().render(), before_view)
  assert_eq(a.export_snapshot(), before_v1)
  // The v2 snapshot carries the barrier.
  let v2 = a.export_snapshot_v2()
  assert_true(v2.contains("compact A 1"))
  assert_true(v2.contains("compact B 2"))
  // Editing a session restored from the compacted snapshot equals the
  // uncompacted trajectory.
  let compacted = match @moonbit-crdt.decode_snapshot(v2) {
    @moonbit-crdt.SnapshotResult::Decoded(board) => board
    @moonbit-crdt.SnapshotResult::Failed(_) => panic()
  }
  let s = @moonbit-crdt.Session::start(
    compacted,
    @moonbit-crdt.ReplicaIdentity::new("S", 0L),
  )
  let u = @moonbit-crdt.Session::start(
    b.board(),
    @moonbit-crdt.ReplicaIdentity::new("S", 0L),
  )
  assert_true(s.rename_card("A@1", "X2"))
  assert_true(u.rename_card("A@1", "X2"))
  assert_eq(s.view().render(), u.view().render())
  assert_eq(s.export_snapshot(), u.export_snapshot())
  assert_eq(s.view().render(), "todo\tA@1\tX2\t\ntodo\tB@2\tY\t")
}

///|
/// A v1 reply carries no barrier metadata: a regressed v1 requester is
/// not reset and the v1 degradation is explicit (S3-1 RFC I7, §8.2).
test "S3-4: v1 answers degrade to the no-compaction world (I7)" {
  let (a, b, r) = regressed_world()
  let old_reply = a.answer_sync(r.sync_request())
  assert_true(old_reply.contains("moonboard-sync-reply-v1\n"))
  assert_true(!old_reply.contains("compact "))
  assert_true(old_reply.contains("fallback 1"))
  // Without the barrier lines the reset cannot happen: the requester
  // keeps its view of the reclaimed card (documented v1 degradation).
  assert_true(r.apply_sync_reply(old_reply).is_ok())
  assert_eq(r.reset_dropped_edits(), 0)
  assert_true(r.view().render().contains("A@1"))
  assert_true(r.view().render().contains("X2"))
  // A peer past the barrier served over v1 also gets no barrier lines.
  let old_reply_b = a.answer_sync(b.sync_request())
  assert_true(old_reply_b.contains("moonboard-sync-reply-v1\n"))
  assert_true(!old_reply_b.contains("compact "))
  assert_true(old_reply_b.contains("fallback 0"))
  assert_true(b.apply_sync_reply(old_reply_b).is_ok())
  assert_eq(b.view().render(), a.view().render())
}
