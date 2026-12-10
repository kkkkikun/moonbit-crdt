// Incremental-sync tests (C02).
//
// Every scenario asserts the concrete card data the user should see *and*
// byte-for-byte convergence of the two boards.  Payload sizes are only
// asserted where they express the point of the test: a single-card change
// must not resend the whole board.

///|
fn sync_title(s : @moonbit-crdt.Session, id : String) -> String {
  match s.view().find(id) {
    Some(card) => card.title()
    None => "<missing>"
  }
}

///|
fn sync_pair_of_board() -> (@moonbit-crdt.Session, @moonbit-crdt.Session) {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-1"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-1"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  (a, b)
}

///|
test "C02: one incremental reply carries only the changed card" {
  let (a, b) = sync_pair_of_board()
  let ids = []
  let mut i = 0
  while i < 20 {
    ids.push(a.create_card("Card \{i}", "todo"))
    i = i + 1
  }
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_eq(b.synced_through("A"), a.clock())
  assert_eq(sync_title(b, ids[0]), "Card 0")
  let full = a.export_snapshot()
  assert_true(a.rename_card(ids[0], "Card 0 v2"))
  let reply = a.answer_sync(b.sync_request())
  assert_true(reply.contains("fallback 0"))
  assert_true(!reply.contains("snapshot "))
  // The reply must be far smaller than the full document: one card, not 20.
  assert_true(reply.length() * 3 < full.length())
  let applied = b.apply_sync_reply(reply)
  assert_true(applied.is_ok())
  assert_eq(sync_title(b, ids[0]), "Card 0 v2")
  assert_eq(sync_title(b, ids[19]), "Card 19")
  assert_eq(b.synced_through("A"), a.clock())
  assert_eq(a.export_snapshot(), b.export_snapshot())
  // A duplicated reply is idempotent and does not accumulate history.
  assert_true(b.apply_sync_reply(reply).is_ok())
  assert_eq(a.export_snapshot(), b.export_snapshot())
  assert_eq(b.history_length(), 0)
  // Tags are part of the per-card change, so they travel incrementally too.
  assert_true(a.add_tag(ids[1], "hot"))
  let tag_reply = a.answer_sync(b.sync_request())
  assert_true(tag_reply.contains("fallback 0"))
  assert_true(b.apply_sync_reply(tag_reply).is_ok())
  match b.view().find(ids[1]) {
    Some(card) => assert_true(card.has_tag("hot"))
    None => panic()
  }
  assert_eq(a.export_snapshot(), b.export_snapshot())
  assert_true(a.remove_tag(ids[1], "hot"))
  let untag_reply = a.answer_sync(b.sync_request())
  assert_true(untag_reply.contains("fallback 0"))
  assert_true(b.apply_sync_reply(untag_reply).is_ok())
  match b.view().find(ids[1]) {
    Some(card) => assert_false(card.has_tag("hot"))
    None => panic()
  }
  assert_eq(a.export_snapshot(), b.export_snapshot())
  // A concurrent fresh add survives A's removal of the dot it observed.
  assert_true(a.add_tag(ids[1], "hot"))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(a.remove_tag(ids[1], "hot"))
  assert_true(b.add_tag(ids[1], "hot"))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let mut s = 0
  while s < 2 {
    let session = if s == 0 {
      a
    } else {
      b
    }
    match session.view().find(ids[1]) {
      Some(card) => assert_true(card.has_tag("hot"))
      None => panic()
    }
    s = s + 1
  }
  assert_eq(a.export_snapshot(), b.export_snapshot())
  assert_true(a.remove_tag(ids[1], "hot"))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  match b.view().find(ids[1]) {
    Some(card) => assert_false(card.has_tag("hot"))
    None => panic()
  }
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "C02: deletes travel incrementally and stale snapshots cannot revive them" {
  let (a, b) = sync_pair_of_board()
  let id = a.create_card("Roadmap", "backlog")
  assert_true(a.add_tag(id, "urgent"))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let before = a.export_snapshot()
  assert_true(a.delete_card(id))
  let reply = a.answer_sync(b.sync_request())
  assert_true(reply.contains("fallback 0"))
  // B adds a tag without knowing about the delete; the tombstone must win.
  assert_true(b.add_tag(id, "late"))
  assert_true(b.apply_sync_reply(reply).is_ok())
  let late_reply = b.answer_sync(a.sync_request())
  assert_true(a.apply_sync_reply(late_reply).is_ok())
  assert_eq(b.view().length(), 0)
  assert_eq(a.view().length(), 0)
  assert_eq(a.export_snapshot(), b.export_snapshot())
  // Re-delivering the pre-deletion full snapshot must not resurrect the card.
  assert_true(b.receive_snapshot(before).is_ok())
  assert_eq(b.view().length(), 0)
  assert_eq(a.export_snapshot(), b.export_snapshot())
  // A same-title successor is a new card and is visible.
  let new_id = a.create_card("Roadmap", "backlog")
  assert_true(new_id != id)
  let reply2 = a.answer_sync(b.sync_request())
  assert_true(reply2.contains("fallback 0"))
  assert_true(b.apply_sync_reply(reply2).is_ok())
  assert_eq(sync_title(b, new_id), "Roadmap")
  assert_eq(b.view().length(), 1)
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "C02: duplicate and out-of-order replies keep the newest title" {
  let (a, b) = sync_pair_of_board()
  let keep = a.create_card("Stable", "todo")
  let target = a.create_card("Draft", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(a.rename_card(target, "Version 2"))
  let first = a.answer_sync(b.sync_request())
  assert_true(a.rename_card(target, "Version 3"))
  let second = a.answer_sync(b.sync_request())
  // Deliver the newer reply first, then the stale one.
  assert_true(b.apply_sync_reply(second).is_ok())
  assert_eq(sync_title(b, target), "Version 3")
  assert_true(b.apply_sync_reply(first).is_ok())
  assert_eq(sync_title(b, target), "Version 3")
  assert_eq(sync_title(b, keep), "Stable")
  assert_eq(a.export_snapshot(), b.export_snapshot())
  // Out-of-order on the other replica too.
  assert_true(a.apply_sync_reply(first).is_ok())
  assert_eq(sync_title(a, target), "Version 3")
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "C02: a restarted replica with a history gap falls back to a snapshot" {
  let (a, b) = sync_pair_of_board()
  let first = a.create_card("One", "todo")
  let second = a.create_card("Two", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_eq(b.synced_through("A"), 2L)
  // Advance past B's watermark without syncing, then restart from a record
  // that deliberately does not retain the change log.
  assert_true(a.rename_card(first, "One v2"))
  assert_true(a.rename_card(second, "Two v2"))
  let record = match @moonbit-crdt.decode_local(a.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  let resumed = @moonbit-crdt.Session::restore(record)
  assert_eq(resumed.history_length(), 0)
  assert_true(resumed.rename_card(first, "After restart"))
  // B still reports progress 2, but the retained history only knows seq 5.
  let reply = resumed.answer_sync(b.sync_request())
  assert_true(reply.contains("fallback 1"))
  assert_true(b.apply_sync_reply(reply).is_ok())
  assert_eq(sync_title(b, first), "After restart")
  assert_eq(sync_title(b, second), "Two v2")
  assert_eq(resumed.export_snapshot(), b.export_snapshot())
  assert_eq(b.synced_through("A"), resumed.clock())
  // The next change is contiguous with the fallback watermark and is sent
  // incrementally again.
  assert_true(resumed.rename_card(second, "Two v3"))
  let next = resumed.answer_sync(b.sync_request())
  assert_true(next.contains("fallback 0"))
  assert_true(b.apply_sync_reply(next).is_ok())
  assert_eq(sync_title(b, second), "Two v3")
  assert_eq(resumed.export_snapshot(), b.export_snapshot())
  // When the retained change log is persisted too (S1-4), the same restart
  // answers incrementally instead of falling back.
  let log = resumed.export_history()
  assert_true(log.contains("moonbit-crdt-change-log-v1"))
  assert_true(log.contains("change "))
  let record2 = match @moonbit-crdt.decode_local(resumed.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  let rehydrated = @moonbit-crdt.Session::restore(record2)
  assert_eq(rehydrated.history_length(), 0)
  rehydrated.import_history(log)
  assert_eq(rehydrated.export_history(), log)
  assert_true(rehydrated.rename_card(first, "After rehydrate"))
  let rehydrated_reply = rehydrated.answer_sync(b.sync_request())
  assert_true(rehydrated_reply.contains("fallback 0"))
  assert_true(!rehydrated_reply.contains("snapshot "))
  assert_true(b.apply_sync_reply(rehydrated_reply).is_ok())
  assert_eq(sync_title(b, first), "After rehydrate")
  assert_eq(rehydrated.export_snapshot(), b.export_snapshot())
  // A delete entry round-trips and travels incrementally too.
  assert_true(rehydrated.delete_card(second))
  let with_drop = rehydrated.export_history()
  assert_true(with_drop.contains("drop "))
  let record3 = match @moonbit-crdt.decode_local(rehydrated.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  let rehydrated2 = @moonbit-crdt.Session::restore(record3)
  rehydrated2.import_history(with_drop)
  assert_eq(rehydrated2.export_history(), with_drop)
  let del_reply = rehydrated2.answer_sync(b.sync_request())
  assert_true(del_reply.contains("fallback 0"))
  assert_true(b.apply_sync_reply(del_reply).is_ok())
  assert_eq(b.view().length(), 1)
  assert_eq(rehydrated2.export_snapshot(), b.export_snapshot())
}

///|
test "C02: wrong-document and malformed sync messages are rejected untouched" {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-1"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let other = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-2"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  let mine = other.create_card("Mine", "todo")
  let before = other.export_snapshot()
  let wrong = a.answer_sync(other.sync_request())
  assert_true(wrong.contains("error wrong-document"))
  let rejected = other.apply_sync_reply(wrong)
  assert_true(!rejected.is_ok())
  assert_true(rejected.error_message().contains("another document: board-2"))
  assert_eq(other.export_snapshot(), before)
  assert_eq(sync_title(other, mine), "Mine")
  // Malformed request and reply are reported, not merged.
  let bad_request = a.answer_sync("not-a-request\n")
  assert_true(bad_request.contains("error bad-request"))
  assert_true(!a.apply_sync_reply(bad_request).is_ok())
  let bad_reply = "moonboard-sync-reply-v1\n"
  assert_true(!a.apply_sync_reply(bad_reply).is_ok())
  assert_eq(a.view().length(), 0)
}
