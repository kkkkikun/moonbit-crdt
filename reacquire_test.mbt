// G05: operations of this writer handed back by a peer.  A device restored
// from an old save loses operations of its own; when a peer's state brings
// them back, the change log has a hole that neither the floor nor the first
// retained entry reveals.  Without a rule a peer pulling below the hole gets
// an incremental reply that omits it and records the writer as caught up.
// These tests pin the rule that closes the hole and the common path it must
// leave alone.

///|
fn g05_start(writer : String) -> @moonbit-crdt.Session {
  @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("reacquire"),
    @moonbit-crdt.ReplicaIdentity::new(writer, 0L),
  )
}

///|
// What the browser host and the SDK persist: the record, the per-writer
// progress and the retained change log.
fn g05_saved(
  session : @moonbit-crdt.Session,
) -> (String, Array[(String, Int64)], String) {
  let progress : Array[(String, Int64)] = []
  for writer in session.progress_writers().iter() {
    progress.push((writer, session.synced_through(writer)))
  }
  (session.save_local(), progress, session.export_history())
}

///|
fn g05_rebuild(
  saved : (String, Array[(String, Int64)], String),
) -> @moonbit-crdt.Session {
  let record = match @moonbit-crdt.decode_local(saved.0).record() {
    Some(r) => r
    None => panic()
  }
  let session = @moonbit-crdt.Session::restore(record)
  for pair in saved.1.iter() {
    session.note_progress(pair.0, pair.1)
  }
  session.import_history(saved.2)
  session
}

///|
test "G05: a peer below a re-acquired creation gets the full snapshot, not an incremental reply without it" {
  let a = g05_start("A")
  let b = g05_start("B")
  let d = g05_start("D")
  assert_eq(a.create_card("X", "todo"), "A@1")
  assert_true(d.apply_sync_reply(a.answer_sync(d.sync_request())).is_ok())
  assert_eq(d.synced_through("A"), 1L)
  let saved = g05_saved(a)
  assert_eq(a.create_card("Y", "todo"), "A@2")
  assert_true(b.apply_sync_reply(a.answer_sync_v2(b.sync_request())).is_ok())
  // The device is restored from the old save, then merges a peer's snapshot.
  let a = g05_rebuild(saved)
  assert_true(a.view().find("A@2") is None)
  assert_eq(a.synced_through("A"), 1L)
  assert_true(a.receive_snapshot(b.export_snapshot_v2()).is_ok())
  assert_true(a.view().find("A@2") is Some(_))
  // The writer's watermark moved to the re-acquired operation.
  assert_eq(a.synced_through("A"), 2L)
  assert_eq(a.create_card("Z", "todo"), "A@3")
  // D has A@1 only: it must not be told that the changes after it are Z alone.
  let behind = d.sync_request()
  assert_eq(a.sync_decision(behind).label(), "history-gap")
  let reply = a.answer_sync(behind)
  assert_true(reply.contains("fallback 1"))
  assert_true(d.apply_sync_reply(reply).is_ok())
  assert_true(d.view().find("A@2") is Some(_))
  assert_eq(d.view().render(), a.view().render())
  // A peer that already has the re-acquired operation keeps the incremental path.
  assert_eq(a.sync_decision(b.sync_request()).label(), "incremental")
}

///|
test "G05: a re-acquired field edit, tag add and delete each close the hole" {
  for kind in ["rename", "tag", "delete"].iter() {
    let a = g05_start("A")
    let b = g05_start("B")
    let d = g05_start("D")
    assert_eq(a.create_card("X", "todo"), "A@1")
    assert_true(d.apply_sync_reply(a.answer_sync(d.sync_request())).is_ok())
    let saved = g05_saved(a)
    if kind == "rename" {
      assert_true(a.rename_card("A@1", "New"))
    } else if kind == "tag" {
      assert_true(a.add_tag("A@1", "hot"))
    } else {
      assert_true(a.delete_card("A@1"))
    }
    assert_eq(a.clock(), 2L)
    assert_true(b.apply_sync_reply(a.answer_sync_v2(b.sync_request())).is_ok())
    let a = g05_rebuild(saved)
    assert_true(a.receive_snapshot(b.export_snapshot_v2()).is_ok())
    assert_eq(a.synced_through("A"), 2L)
    assert_eq(a.create_card("Z", "todo"), "A@3")
    let behind = d.sync_request()
    assert_eq(a.sync_decision(behind).label(), "history-gap")
    let reply = a.answer_sync(behind)
    assert_true(reply.contains("fallback 1"))
    assert_true(d.apply_sync_reply(reply).is_ok())
    assert_eq(d.view().render(), a.view().render())
    // B never received Z; on the re-acquired card itself all three agree.
    let describe = fn(card : @moonbit-crdt.CardView) {
      card.column() + "|" + card.title() + "|" + @moonbit-crdt.join_with(card.tags(), ",")
    }
    assert_eq(a.view().find("A@1").map(describe), b.view().find("A@1").map(describe))
    assert_eq(d.view().find("A@1").map(describe), b.view().find("A@1").map(describe))
    assert_eq(a.sync_decision(b.sync_request()).label(), "incremental")
  }
}

///|
test "G05: a clock raised by a peer's larger hint leaves the incremental path alone" {
  let a = g05_start("A")
  let c = g05_start("C")
  let d = g05_start("D")
  assert_eq(a.create_card("X", "todo"), "A@1")
  assert_true(d.apply_sync_reply(a.answer_sync(d.sync_request())).is_ok())
  assert_eq(a.create_card("Y", "todo"), "A@2")
  for i = 1; i <= 8; i = i + 1 {
    let _ = c.create_card("C\{i}", "todo")
  }
  // The exchange raises A's clock to 8 although A has issued only A@1, A@2;
  // nothing of A's own came back, so the numbers in between are unused.
  assert_true(@moonbit-crdt.sync_pair(a, c))
  assert_eq(a.clock(), 8L)
  assert_eq(a.synced_through("A"), 2L)
  assert_eq(a.create_card("Z", "todo"), "A@9")
  let behind = d.sync_request()
  assert_eq(a.sync_decision(behind).label(), "incremental")
  let reply = a.answer_sync(behind)
  assert_true(reply.contains("fallback 0"))
  assert_true(reply.contains("Y"))
  assert_true(d.apply_sync_reply(reply).is_ok())
  // D receives A's own changes only; C's cards are not A's to forward.
  assert_eq(d.view().length(), 3)
  assert_true(d.view().find("A@2") is Some(_))
  assert_true(d.view().find("A@9") is Some(_))
}
