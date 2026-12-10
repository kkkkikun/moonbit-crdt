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
