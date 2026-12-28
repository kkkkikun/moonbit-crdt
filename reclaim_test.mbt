// G05: a certified compaction must not reclaim a tombstone whose card the
// barrier does not cover the creation of.  The compaction-aware merge
// recognises a stale live copy of a reclaimed card only by its creation time
// against the barrier; a member that received the card by a pushed snapshot
// or an import holds it without progress for its creator, so the barrier can
// sit below the creation — and an old backup then resurrects the card.  The
// joint-fault medium layer found it (seed 20264223, 3 replicas x 4,000
// steps); `samples/joint_v3_reclaim_import.txt` is the 39-event form.

///|
fn g05_reclaim_session(writer : String) -> @moonbit-crdt.Session {
  @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("reclaim"),
    @moonbit-crdt.ReplicaIdentity::new(writer, 0L),
  )
}

///|
test "G05: a tombstone whose card creation the barrier does not cover is kept" {
  let c = g05_reclaim_session("C")
  let b = g05_reclaim_session("B")
  assert_eq(c.create_card("Gamma", "todo"), "C@1")
  // B receives the card by a pushed snapshot: it holds the card and has no
  // progress for C.
  assert_true(b.receive_snapshot(c.export_snapshot_v2()).is_ok())
  assert_true(b.view().find("C@1") is Some(_))
  assert_eq(b.synced_through("C"), 0L)
  let backup = c.export_snapshot_v2()
  assert_true(b.delete_card("C@1"))
  assert_eq(b.synced_through("B"), 2L)
  assert_true(c.apply_sync_reply(b.answer_sync_v2(c.sync_request())).is_ok())
  assert_eq(c.synced_through("B"), 2L)
  assert_true(c.view().find("C@1") is None)
  // C's host certifies with the report it holds for B, the only other writer
  // C knows; B's report has no progress for C, so the barrier names B only.
  let cert = c.certify_compaction([
    @moonbit-crdt.MemberConfirmation::new(
      "B",
      @moonbit-crdt.CompactionCapable,
      Map([("B", 2L)]),
    ),
  ])
  assert_true(cert.is_authorized())
  assert_eq(cert.barrier().get("C"), None)
  assert_eq(cert.barrier().get("B"), Some(2L))
  match c.compact(cert.barrier()) {
    @moonbit-crdt.CompactResult::Compacted(report) => {
      // The delete is covered, the creation of the card is not: kept.
      assert_eq(report.tombstones(), 0)
    }
    @moonbit-crdt.CompactResult::Refused(_) => panic()
  }
  assert_eq(c.board().tombstone_count(), 1)
  // The backup taken before the deletion merges as any stale state: the
  // tombstone wins and the card stays gone.
  assert_true(c.receive_snapshot(backup).is_ok())
  assert_true(c.view().find("C@1") is None)
  assert_eq(c.board().tombstone_count(), 1)
}

///|
test "G05: a tombstone whose creation the barrier covers is reclaimed and stays reclaimed" {
  let c = g05_reclaim_session("C")
  let b = g05_reclaim_session("B")
  assert_eq(c.create_card("Gamma", "todo"), "C@1")
  // B pulls: it holds the card and has progress for C.
  assert_true(b.apply_sync_reply(c.answer_sync_v2(b.sync_request())).is_ok())
  assert_eq(b.synced_through("C"), 1L)
  let backup = c.export_snapshot_v2()
  assert_true(b.delete_card("C@1"))
  assert_eq(b.synced_through("B"), 2L)
  assert_true(c.apply_sync_reply(b.answer_sync_v2(c.sync_request())).is_ok())
  // B's report confirms it applied C's change and its own delete.
  let cert = c.certify_compaction([
    @moonbit-crdt.MemberConfirmation::new(
      "B",
      @moonbit-crdt.CompactionCapable,
      Map([("B", 2L), ("C", 1L)]),
    ),
  ])
  assert_true(cert.is_authorized())
  assert_eq(cert.barrier().get("C"), Some(1L))
  assert_eq(cert.barrier().get("B"), Some(2L))
  match c.compact(cert.barrier()) {
    @moonbit-crdt.CompactResult::Compacted(report) => assert_eq(report.tombstones(), 1)
    @moonbit-crdt.CompactResult::Refused(_) => panic()
  }
  assert_eq(c.board().tombstone_count(), 0)
  // The old backup is a stale pre-barrier state: its live copy is dropped.
  assert_true(c.receive_snapshot(backup).is_ok())
  assert_true(c.view().find("C@1") is None)
  assert_eq(c.board().tombstone_count(), 0)
}
