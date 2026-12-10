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
