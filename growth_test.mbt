// F04: log-only trimming (S3-1 RFC §4.1) and the tombstone metric.  A trimmed
// log is judged by its floor: peers at or above it keep getting incremental
// replies, only a peer below it gets the full snapshot.

///|
fn f04_trim_pair() -> (@moonbit-crdt.Session, @moonbit-crdt.Session) {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("f04"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("f04"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  (a, b)
}

///|
test "F04: trimming keeps fields and tombstones; only a peer below the floor falls back" {
  let (a, b) = f04_trim_pair()
  // Stays at the first two changes, below the later floor.
  let lagging = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("f04"),
    @moonbit-crdt.ReplicaIdentity::new("L", 0L),
  )
  let x = a.create_card("X", "todo")
  let y = a.create_card("Y", "todo")
  assert_eq(x, "A@1")
  assert_eq(y, "A@2")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(a, lagging))
  assert_true(a.delete_card(x))
  assert_true(a.delete_card(y))
  let before = a.export_snapshot()
  assert_eq(a.board().tombstone_count(), 2)
  assert_eq(b.board().tombstone_count(), 0)
  // Drop the two creates: B sits at the floor, so the next answer is still
  // incremental and carries the two deletes.
  assert_eq(a.trim_history(2L), 2)
  assert_eq(a.history_length(), 2)
  assert_eq(a.export_snapshot(), before)
  assert_eq(a.board().tombstone_count(), 2)
  let first = a.answer_sync_v2(b.sync_request())
  assert_true(first.contains("fallback 0"))
  assert_true(!first.contains("snapshot "))
  assert_true(b.apply_sync_reply(first).is_ok())
  assert_eq(b.view().render(), "")
  assert_eq(b.board().tombstone_count(), 2)
  // Drop the rest: B sits at the new floor, so its next answer is an empty
  // incremental reply rather than a full snapshot.
  assert_eq(a.trim_history(4L), 2)
  assert_eq(a.history_length(), 0)
  assert_eq(a.board().tombstone_count(), 2)
  let caught_up = a.answer_sync_v2(b.sync_request())
  assert_true(caught_up.contains("fallback 0"))
  assert_true(!caught_up.contains("snapshot "))
  assert_true(b.apply_sync_reply(caught_up).is_ok())
  // The lagging replica is below the floor and gets one full snapshot; the
  // trimmed fields and tombstones still arrive.
  assert_eq(lagging.synced_through("A"), 2L)
  let behind = a.answer_sync_v2(lagging.sync_request())
  assert_true(behind.contains("fallback 1"))
  assert_true(behind.contains("snapshot "))
  assert_true(lagging.apply_sync_reply(behind).is_ok())
  assert_eq(lagging.view().render(), "")
  assert_eq(lagging.board().tombstone_count(), 2)
  assert_eq(a.export_snapshot(), b.export_snapshot())
  assert_eq(a.export_snapshot(), lagging.export_snapshot())
  assert_eq(a.export_snapshot(), before)
}

///|
test "F04: trim_history records the floor, so a skipped own sequence is not a gap" {
  let (a, b) = f04_trim_pair()
  assert_eq(a.create_card("X", "todo"), "A@1")
  assert_eq(a.create_card("Y", "todo"), "A@2")
  assert_eq(b.create_card("Z", "todo"), "B@1")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  // The exchange raised B's clock to A's hint, so B's next write is B@3.
  let w = b.create_card("W", "todo")
  assert_eq(w, "B@3")
  assert_eq(a.synced_through("B"), 1L)
  assert_eq(b.trim_history(a.synced_through("B")), 1)
  assert_eq(b.history_length(), 1)
  let request = a.sync_request()
  assert_eq(b.sync_decision(request).label(), "incremental")
  let reply = b.answer_sync(request)
  assert_true(reply.contains("fallback 0"))
  assert_true(!reply.contains("snapshot "))
  assert_true(a.apply_sync_reply(reply).is_ok())
  assert_true(a.view().find(w) is Some(_))
  assert_eq(a.export_snapshot(), b.export_snapshot())
  // The floor travels with the exported change log.
  assert_true(b.export_history().contains("\nfloor 1\n"))
}
