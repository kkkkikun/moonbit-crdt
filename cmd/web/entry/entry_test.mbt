// Entry-layer tests for the browser sync wrappers (S1-1).

///|
fn entry_session(writer : String) -> @moonbit-crdt.Session {
  @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("web-board"),
    @moonbit-crdt.ReplicaIdentity::new(writer, 0L),
  )
}

///|
fn entry_view(record : String) -> String {
  match @moonbit-crdt.decode_local(record) {
    @moonbit-crdt.LocalResult::Restored(saved) =>
      @moonbit-crdt.Session::restore(saved).view().render()
    @moonbit-crdt.LocalResult::LocalFailed(_) => "<undecodable>"
  }
}

///|
test "S1-1: request, answer and apply carry a new card to the peer" {
  let a = entry_session("web-a")
  let _ = a.create_card("From A", "todo")
  let b = entry_session("web-b")
  let request = @entry.sync_request(b)
  assert_true(request.contains("moonboard-sync-request-v1"))
  let reply = @entry.sync_answer(a, request)
  assert_true(reply.contains("moonboard-sync-reply-v1"))
  match @entry.sync_apply(b, reply) {
    @entry.ApplyOutcome::Applied(record) =>
      assert_true(entry_view(record).contains("From A"))
    @entry.ApplyOutcome::Rejected(_) => panic()
  }
}

///|
test "S1-1: a rejected reply leaves the session untouched" {
  let b = entry_session("web-b")
  let _ = b.create_card("Mine", "todo")
  let before = b.export_snapshot()
  match @entry.sync_apply(b, "moonboard-sync-reply-v1\n") {
    @entry.ApplyOutcome::Rejected(message) => assert_true(message.contains("bad sync reply"))
    @entry.ApplyOutcome::Applied(_) => panic()
  }
  assert_eq(b.export_snapshot(), before)
}

///|
test "S1-1: progress reading reports the local watermark" {
  let a = entry_session("web-a")
  let _ = a.create_card("Card", "todo")
  assert_eq(@entry.sync_seen(a, "web-a"), 1L)
  assert_eq(@entry.sync_seen(a, "web-z"), 0L)
}

///|
test "S1-2: a seeded progress block restores the request watermarks" {
  let a = entry_session("web-a")
  let _ = a.create_card("Card", "todo")
  let text = @entry.progress_text(a)
  assert_true(text.contains("progress web-a 1"))
  let b = entry_session("web-b")
  @entry.seed_progress(b, text)
  assert_eq(@entry.sync_seen(b, "web-a"), 1L)
  assert_true(@entry.sync_request(b).contains("have web-a 1"))
}

///|
test "S1-2: progress follows an applied reply and malformed lines are ignored" {
  let a = entry_session("web-a")
  let _ = a.create_card("From A", "todo")
  let b = entry_session("web-b")
  let reply = @entry.sync_answer(a, @entry.sync_request(b))
  match @entry.sync_apply(b, reply) {
    @entry.ApplyOutcome::Applied(_) => ()
    @entry.ApplyOutcome::Rejected(_) => panic()
  }
  assert_true(@entry.progress_text(b).contains("progress web-a 1"))
  let c = entry_session("web-c")
  @entry.seed_progress(
    c, "garbage\nprogress web-a notanumber\nprogress web-a 4\n",
  )
  assert_eq(@entry.sync_seen(c, "web-a"), 4L)
}

///|
fn entry_restored(a : @moonbit-crdt.Session) -> @moonbit-crdt.Session {
  match @moonbit-crdt.decode_local(a.save_local()) {
    @moonbit-crdt.LocalResult::Restored(saved) =>
      @moonbit-crdt.Session::restore(saved)
    @moonbit-crdt.LocalResult::LocalFailed(_) => panic()
  }
}

///|
test "S1-4: a seeded history block restores incremental answers" {
  let a = entry_session("web-a")
  let _ = a.create_card("First", "todo")
  let _ = a.create_card("Second", "todo")
  let b = entry_session("web-b")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  // The host rebuilds A from stored text for every operation.
  let restored = entry_restored(a)
  @entry.seed_history(restored, @entry.history_payload(a))
  assert_eq(@entry.history_payload(restored), @entry.history_payload(a))
  let _ = restored.create_card("Third", "todo")
  let reply = @entry.sync_answer(restored, @entry.sync_request(b))
  assert_true(reply.contains("fallback 0"))
  assert_true(!reply.contains("snapshot "))
  match @entry.sync_apply(b, reply) {
    @entry.ApplyOutcome::Applied(record) =>
      assert_true(entry_view(record).contains("Third"))
    @entry.ApplyOutcome::Rejected(_) => panic()
  }
  assert_eq(b.export_snapshot(), restored.export_snapshot())
}

///|
test "S1-4: without a seeded history a peer behind the saved clock falls back to a snapshot" {
  let a = entry_session("web-a")
  let _ = a.create_card("First", "todo")
  let _ = a.create_card("Second", "todo")
  let b = entry_session("web-b")
  // B has applied the first change only.
  @entry.seed_progress(b, "progress web-a 1\n")
  let restored = entry_restored(a)
  let reply = @entry.sync_answer(restored, @entry.sync_request(b))
  assert_true(reply.contains("fallback 1"))
  assert_true(reply.contains("snapshot "))
  // A peer that has applied everything up to the saved clock already has
  // every change the lost log held: it keeps the incremental path (G05).
  let caught_up = entry_session("web-c")
  @entry.seed_progress(caught_up, @entry.progress_text(a))
  let empty = @entry.sync_answer(restored, @entry.sync_request(caught_up))
  assert_true(empty.contains("fallback 0"))
  assert_true(!empty.contains("snapshot "))
  // A malformed payload is ignored and the history stays empty.
  @entry.seed_history(restored, "not-a-log")
  let again = @entry.sync_answer(restored, @entry.sync_request(b))
  assert_true(again.contains("fallback 1"))
  // A log written by another writer is ignored too.
  let foreign = entry_session("web-z")
  let _ = foreign.create_card("Foreign", "todo")
  @entry.seed_history(restored, @entry.history_payload(foreign))
  let still = @entry.sync_answer(restored, @entry.sync_request(b))
  assert_true(still.contains("fallback 1"))
}
