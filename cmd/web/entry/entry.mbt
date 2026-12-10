///|
/// Incremental-sync entry points for the browser host (S1-1).
///
/// The host owns storage and transport; this package only turns a `Session`
/// into the wire texts the sync protocol defines, and reports whether a reply
/// was applied.  Keeping it out of the executable package lets the behaviour
/// be tested without a DOM.

///|
pub enum ApplyOutcome {
  Applied(String)
  Rejected(String)
}

///|
pub fn sync_request(session : @moonbit-crdt.Session) -> String {
  session.sync_request()
}

///|
pub fn sync_answer(session : @moonbit-crdt.Session, request : String) -> String {
  session.answer_sync(request)
}

///|
/// Applies a reply and returns the local record to store.  A rejected reply
/// leaves the session untouched and reports the reason.
pub fn sync_apply(
  session : @moonbit-crdt.Session,
  reply : String,
) -> ApplyOutcome {
  match session.apply_sync_reply(reply) {
    @moonbit-crdt.SyncResult::Synced => ApplyOutcome::Applied(session.save_local())
    @moonbit-crdt.SyncResult::SyncFailed(e) => ApplyOutcome::Rejected(e.message())
  }
}

///|
pub fn sync_seen(session : @moonbit-crdt.Session, writer : String) -> Int64 {
  session.synced_through(writer)
}
