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

///|
// G05: the medium joint layer (3 replicas, 4,000 steps) found a session whose
// clock stayed at 93 while its own watermark had been raised to 204: the
// re-acquired operations arrived through a regression reset, which does not
// raise the clock to the board's hint.  The saved record carries the clock,
// so a restart from it read the watermark back as 93 and the lost range as
// (…, 93]: peers between 93 and 204 were answered incrementally, with an
// empty log, forever.  The rule: the clock never stays below the own
// watermark.
test "G05: a restart from the record alone keeps a watermark raised through a regression reset" {
  let a = g05_start("A")
  let b = g05_start("B")
  let d = g05_start("D")
  for title in ["X", "Y", "Z"].iter() {
    let _ = a.create_card(title, "todo")
  }
  assert_true(d.apply_sync_reply(a.answer_sync(d.sync_request())).is_ok())
  assert_eq(d.synced_through("A"), 3L)
  let saved = g05_saved(a)
  assert_eq(a.create_card("W", "todo"), "A@4")
  assert_true(b.apply_sync_reply(a.answer_sync_v2(b.sync_request())).is_ok())
  assert_eq(b.synced_through("A"), 4L)
  // B's host certifies with the report it holds for A, which was taken when
  // A had applied A@4; B compacts with the barrier.
  let cert = b.certify_compaction([
    @moonbit-crdt.MemberConfirmation::new(
      "A",
      @moonbit-crdt.CompactionCapable,
      Map([("A", 4L), ("B", 0L)]),
    ),
  ])
  assert_true(cert.is_authorized())
  assert_eq(cert.barrier().get("A"), Some(4L))
  assert_true(b.compact(cert.barrier()).is_ok())
  // The device is restored from the old save and merges B's compacted
  // snapshot: it is behind the barrier, so the reset path runs — the path
  // that leaves the clock where it was — and hands A@4 back.
  let a = g05_rebuild(saved)
  assert_eq(a.clock(), 3L)
  assert_eq(a.synced_through("A"), 3L)
  assert_true(a.receive_snapshot(b.export_snapshot_v2()).is_ok())
  assert_true(a.view().find("A@4") is Some(_))
  assert_eq(a.synced_through("A"), 4L)
  assert_true(a.clock() >= a.synced_through("A"))
  // A crash afterwards: only the record survives.
  let record = match @moonbit-crdt.decode_local(a.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  let a = @moonbit-crdt.Session::restore(record)
  assert_eq(a.history_length(), 0)
  assert_eq(a.synced_through("A"), 4L)
  assert_true(a.clock() >= 4L)
  // D has A@1..A@3 and lacks A@4: it must be answered by the snapshot (the
  // board A merged carries the barrier, so the decision reads `regression`).
  let behind = d.sync_request()
  assert_eq(a.sync_decision(behind).label(), "regression")
  let reply = a.answer_sync(behind)
  assert_true(reply.contains("fallback 1"))
  assert_true(d.apply_sync_reply(reply).is_ok())
  assert_true(d.view().find("A@4") is Some(_))
  assert_eq(d.view().render(), a.view().render())
  assert_eq(a.synced_through("A"), 4L)
  // A new write is dated above the watermark and survives its own restart.
  assert_eq(a.create_card("V", "todo"), "A@5")
  let stored = g05_saved(a)
  let a = g05_rebuild(stored)
  assert_eq(a.history_length(), 1)
  let reply = a.answer_sync_v2(d.sync_request())
  assert_true(reply.contains("fallback 0"))
  assert_true(reply.contains("V"))
  assert_true(d.apply_sync_reply(reply).is_ok())
  assert_true(d.view().find("A@5") is Some(_))
}

///|
test "G05: progress the host seeds for this writer keeps the clock at or above it" {
  let a = g05_start("A")
  assert_eq(a.create_card("X", "todo"), "A@1")
  // A host restoring progress for the device's own writer from a block that
  // is ahead of the record's clock.
  a.note_progress("A", 7L)
  assert_eq(a.synced_through("A"), 7L)
  assert_eq(a.clock(), 7L)
  assert_eq(a.create_card("Y", "todo"), "A@8")
  // Lower values never move either.
  a.note_progress("A", 3L)
  assert_eq(a.synced_through("A"), 8L)
  assert_eq(a.clock(), 8L)
}
