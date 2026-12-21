// F04: the history floor.  Once a change log has been trimmed — by `compact`,
// by a regression reset or by `forget_history` — a request must be judged by
// the floor, not by the first retained entry: own sequence numbers skip
// values after a sync raises the session clock to the peer's clock hint.

///|
fn f04_pair() -> (@moonbit-crdt.Session, @moonbit-crdt.Session) {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("floor"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("floor"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  (a, b)
}

///|
test "F04: a compacted log whose first entry skips a sequence still answers incrementally" {
  let (a, b) = f04_pair()
  let x = a.create_card("X", "todo")
  let y = a.create_card("Y", "todo")
  let z = b.create_card("Z", "todo")
  assert_eq(x, "A@1")
  assert_eq(y, "A@2")
  assert_eq(z, "B@1")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  // The exchange raised B's clock to A's hint, so B's next write is B@3:
  // sequence 2 is never issued.
  let w = b.create_card("W", "todo")
  assert_eq(w, "B@3")
  // A certified barrier at what A has applied leaves only B@3 in B's log.
  let barrier : Map[String, Int64] = Map([("A", 2L), ("B", 1L)])
  assert_true(b.compact(barrier).is_ok())
  assert_eq(b.history_length(), 1)
  let request = a.sync_request()
  assert_eq(b.sync_decision(request).label(), "incremental")
  let reply = b.answer_sync(request)
  assert_true(reply.contains("fallback 0"))
  assert_true(!reply.contains("snapshot "))
  assert_true(a.apply_sync_reply(reply).is_ok())
  // A receives exactly the missing card and keeps the earlier ones.
  assert_eq(a.view().length(), 4)
  assert_true(a.view().find(w) is Some(_))
  assert_true(a.view().find(x) is Some(_))
  assert_eq(a.view().render(), b.view().render())
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "F04: a compacted replica with an empty log answers a caught-up peer incrementally" {
  let (a, b) = f04_pair()
  let x = a.create_card("X", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_eq(b.synced_through("A"), 1L)
  let barrier : Map[String, Int64] = Map([("A", 1L)])
  assert_true(a.compact(barrier).is_ok())
  assert_eq(a.history_length(), 0)
  let request = b.sync_request()
  assert_eq(a.sync_decision(request).label(), "incremental")
  let reply = a.answer_sync(request)
  assert_true(reply.contains("fallback 0"))
  assert_true(!reply.contains("snapshot "))
  assert_true(!reply.contains("change "))
  assert_true(b.apply_sync_reply(reply).is_ok())
  assert_true(b.view().find(x) is Some(_))
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "F04: a peer below the floor still gets the full snapshot, once" {
  let (a, b) = f04_pair()
  let x = a.create_card("X", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let y = a.create_card("Y", "todo")
  let z = a.create_card("Z", "todo")
  let barrier : Map[String, Int64] = Map([("A", 2L)])
  assert_true(a.compact(barrier).is_ok())
  assert_eq(a.history_length(), 1)
  // B is missing A@2, which the log no longer holds.  B is below the
  // certified barrier as well, and the barrier takes priority.
  let behind = b.sync_request()
  assert_eq(a.sync_decision(behind).label(), "regression")
  let reply = a.answer_sync(behind)
  assert_true(reply.contains("fallback 1"))
  assert_true(reply.contains("snapshot "))
  assert_true(b.apply_sync_reply(reply).is_ok())
  assert_true(b.view().find(x) is Some(_))
  assert_true(b.view().find(y) is Some(_))
  assert_true(b.view().find(z) is Some(_))
  // Caught up: the next answer is incremental and carries nothing.
  let caught_up = b.sync_request()
  assert_eq(a.sync_decision(caught_up).label(), "incremental")
  let next = a.answer_sync(caught_up)
  assert_true(next.contains("fallback 0"))
  assert_true(!next.contains("snapshot "))
  assert_true(b.apply_sync_reply(next).is_ok())
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "F04: the exported change log carries its floor and a rebuilt session keeps it" {
  let (a, b) = f04_pair()
  assert_eq(a.create_card("X", "todo"), "A@1")
  assert_eq(a.create_card("Y", "todo"), "A@2")
  assert_eq(b.create_card("Z", "todo"), "B@1")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let w = b.create_card("W", "todo")
  assert_eq(w, "B@3")
  let barrier : Map[String, Int64] = Map([("A", 2L), ("B", 1L)])
  assert_true(b.compact(barrier).is_ok())
  let history_text = b.export_history()
  assert_true(history_text.contains("\nfloor 1\n"))
  // The host rebuilds the session from the record and the stored log.
  let record = match @moonbit-crdt.decode_local(b.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  let rebuilt = @moonbit-crdt.Session::restore(record)
  rebuilt.import_history(history_text)
  assert_eq(rebuilt.history_length(), 1)
  assert_eq(rebuilt.export_history(), history_text)
  let request = a.sync_request()
  assert_eq(rebuilt.sync_decision(request).label(), "incremental")
  let reply = rebuilt.answer_sync(request)
  assert_true(reply.contains("fallback 0"))
  assert_true(!reply.contains("snapshot "))
  assert_true(a.apply_sync_reply(reply).is_ok())
  assert_true(a.view().find(w) is Some(_))
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "F04: a rebuilt session keeps the floor of a log that was trimmed to nothing" {
  let (a, b) = f04_pair()
  assert_eq(a.create_card("X", "todo"), "A@1")
  assert_eq(a.create_card("Y", "todo"), "A@2")
  assert_eq(a.create_card("Z", "todo"), "A@3")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let barrier : Map[String, Int64] = Map([("A", 3L)])
  assert_true(a.compact(barrier).is_ok())
  assert_eq(a.history_length(), 0)
  let history_text = a.export_history()
  assert_true(history_text.contains("\nfloor 3\n"))
  // The host rebuilds the session from the record and the stored log.
  let record = match @moonbit-crdt.decode_local(a.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  let rebuilt = @moonbit-crdt.Session::restore(record)
  rebuilt.import_history(history_text)
  // The stored log is all there is, so its floor is exact.
  assert_eq(rebuilt.export_history(), history_text)
  let request = b.sync_request()
  assert_eq(rebuilt.sync_decision(request).label(), "incremental")
  let reply = rebuilt.answer_sync(request)
  assert_true(reply.contains("fallback 0"))
  assert_true(!reply.contains("snapshot "))
  assert_true(b.apply_sync_reply(reply).is_ok())
  // A peer that has not reached the floor still gets the full snapshot.
  let lagging = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("floor"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  lagging.note_progress("A", 2L)
  assert_true(rebuilt.sync_decision(lagging.sync_request()).is_fallback())
}

///|
test "F04: a wider export that carries a lower floor and reaches the current one lowers it" {
  let (a, b) = f04_pair()
  assert_eq(a.create_card("X", "todo"), "A@1")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let y = a.create_card("Y", "todo")
  let z = a.create_card("Z", "todo")
  let first : Map[String, Int64] = Map([("A", 1L)])
  assert_true(a.compact(first).is_ok())
  let wider = a.export_history()
  assert_true(wider.contains("\nfloor 1\n"))
  let second : Map[String, Int64] = Map([("A", 2L)])
  assert_true(a.compact(second).is_ok())
  assert_eq(a.history_length(), 1)
  let behind = b.sync_request()
  assert_true(a.answer_sync(behind).contains("fallback 1"))
  // The host merges back an export that still holds A@2.  The barrier keeps
  // labelling B as regressed, but the v1 reply is incremental again.
  a.import_history(wider)
  assert_eq(a.history_length(), 2)
  assert_true(a.export_history().contains("\nfloor 1\n"))
  let reply = a.answer_sync(behind)
  assert_true(reply.contains("fallback 0"))
  assert_true(reply.contains(y))
  assert_true(reply.contains(z))
  assert_true(b.apply_sync_reply(reply).is_ok())
  assert_true(b.view().find(y) is Some(_))
  assert_true(b.view().find(z) is Some(_))
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "F04: an import without a floor line never lowers the floor" {
  let (a, b) = f04_pair()
  assert_eq(a.create_card("X", "todo"), "A@1")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let y = a.create_card("Y", "todo")
  let z = a.create_card("Z", "todo")
  // Taken before anything was trimmed: complete, but it carries no floor.
  let legacy = a.export_history()
  assert_true(!legacy.contains("floor "))
  let barrier : Map[String, Int64] = Map([("A", 2L)])
  assert_true(a.compact(barrier).is_ok())
  a.import_history(legacy)
  assert_eq(a.history_length(), 3)
  assert_true(a.export_history().contains("\nfloor 2\n"))
  // Conservative on purpose: the importer cannot tell a complete log from a
  // suffix written before floors existed.
  let behind = b.sync_request()
  assert_eq(a.sync_decision(behind).label(), "regression")
  let reply = a.answer_sync(behind)
  assert_true(reply.contains("fallback 1"))
  assert_true(b.apply_sync_reply(reply).is_ok())
  assert_true(b.view().find(y) is Some(_))
  assert_true(b.view().find(z) is Some(_))
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "F04: after forget_history a lagging peer gets the snapshot and a caught-up one an empty reply" {
  let (a, b) = f04_pair()
  assert_eq(a.create_card("X", "todo"), "A@1")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let y = a.create_card("Y", "todo")
  a.forget_history()
  assert_eq(a.history_length(), 0)
  let behind = b.sync_request()
  assert_eq(a.sync_decision(behind).label(), "history-gap")
  let reply = a.answer_sync(behind)
  assert_true(reply.contains("fallback 1"))
  assert_true(b.apply_sync_reply(reply).is_ok())
  assert_true(b.view().find(y) is Some(_))
  // Caught up: the next reply is incremental and empty.
  let caught_up = b.sync_request()
  assert_eq(a.sync_decision(caught_up).label(), "incremental")
  let empty = a.answer_sync(caught_up)
  assert_true(empty.contains("fallback 0"))
  assert_true(!empty.contains("snapshot "))
  assert_true(!empty.contains("change "))
  assert_true(b.apply_sync_reply(empty).is_ok())
  assert_eq(a.export_snapshot(), b.export_snapshot())
}
