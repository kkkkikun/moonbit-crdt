///|
/// JS/TS SDK core (S4-1).
///
/// The SDK mirrors the browser host contract: board state lives in three
/// strings the caller owns — the local record, the per-writer progress
/// block and the retained change log (see `cmd/web/entry`).  Every SDK
/// function is pure over those strings; nothing here touches the DOM or
/// any Node API, so the same bundle runs in a browser page and in Node.
///
/// Envelopes (same grammar the browser host uses):
///
/// * mutations — `ok` / `error undecodable record` first line, then the
///   progress block, a `history <payload>` line and `record` + the updated
///   local record; `create` adds one `card <id>` line right after `ok`;
/// * `sync_apply` — `ok` + progress + record, or `error <reason>` alone
///   (the caller keeps its record and progress untouched).
///
/// All functions go through the public `Session` API; the core library is
/// unchanged.

///|
pub fn restore(record : String) -> @moonbit-crdt.Session? {
  match @moonbit-crdt.decode_local(record) {
    @moonbit-crdt.LocalResult::Restored(saved) => Some(@moonbit-crdt.Session::restore(saved))
    @moonbit-crdt.LocalResult::LocalFailed(_) => None
  }
}

///|
pub fn prepare(
  record : String,
  progress : String,
  history : String,
) -> @moonbit-crdt.Session? {
  match restore(record) {
    Some(session) => {
      @entry.seed_progress(session, progress)
      @entry.seed_history(session, history)
      Some(session)
    }
    None => None
  }
}

///|
pub fn new_session(doc : String, writer : String) -> String {
  @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new(doc),
    @moonbit-crdt.ReplicaIdentity::new(writer, 0L),
  ).save_local()
}

///|
fn envelope(prefix : String, session : @moonbit-crdt.Session) -> String {
  prefix +
    @entry.progress_text(session) +
    "history " + @entry.history_payload(session) + "\n" +
    "record\n" + session.save_local()
}

///|
fn mutate_envelope(
  record : String,
  progress : String,
  history : String,
  op : (@moonbit-crdt.Session) -> Unit,
) -> String {
  match prepare(record, progress, history) {
    Some(session) => {
      op(session)
      envelope("ok\n", session)
    }
    None => "error undecodable record\n"
  }
}

///|
pub fn create(
  record : String,
  progress : String,
  history : String,
  title : String,
  column : String,
) -> String {
  match prepare(record, progress, history) {
    Some(session) => {
      let id = session.create_card(title, column)
      envelope("ok\ncard " + id + "\n", session)
    }
    None => "error undecodable record\n"
  }
}

///|
pub fn rename(
  record : String,
  progress : String,
  history : String,
  id : String,
  title : String,
) -> String {
  mutate_envelope(record, progress, history, fn(session) {
    let _ = session.rename_card(id, title)
  })
}

///|
pub fn delete(record : String, progress : String, history : String, id : String) -> String {
  mutate_envelope(record, progress, history, fn(session) {
    let _ = session.delete_card(id)
  })
}

///|
pub fn move_card(
  record : String,
  progress : String,
  history : String,
  id : String,
  column : String,
) -> String {
  mutate_envelope(record, progress, history, fn(session) {
    let _ = session.move_card(id, column)
  })
}

///|
pub fn add_tag(
  record : String,
  progress : String,
  history : String,
  id : String,
  tag : String,
) -> String {
  mutate_envelope(record, progress, history, fn(session) {
    let _ = session.add_tag(id, tag)
  })
}

///|
pub fn remove_tag(
  record : String,
  progress : String,
  history : String,
  id : String,
  tag : String,
) -> String {
  mutate_envelope(record, progress, history, fn(session) {
    let _ = session.remove_tag(id, tag)
  })
}

///|
pub fn render(record : String) -> String {
  match restore(record) {
    Some(session) => session.view().render()
    None => ""
  }
}

///|
pub fn card_count(record : String) -> Int {
  match restore(record) {
    Some(session) => session.view().length()
    None => 0
  }
}

///|
pub fn snapshot(record : String) -> String {
  match restore(record) {
    Some(session) => session.export_snapshot()
    None => ""
  }
}

///|
pub fn sync_request(record : String, progress : String) -> String {
  match prepare(record, progress, "") {
    Some(session) => session.sync_request()
    None => ""
  }
}

///|
pub fn sync_answer(
  record : String,
  progress : String,
  history : String,
  request : String,
) -> String {
  match prepare(record, progress, history) {
    Some(session) => session.answer_sync_v2(request)
    None => ""
  }
}

///|
pub fn sync_apply(record : String, progress : String, reply : String) -> String {
  match restore(record) {
    Some(session) => {
      @entry.seed_progress(session, progress)
      match session.apply_sync_reply(reply) {
        @moonbit-crdt.SyncResult::Synced =>
          "ok\n" + @entry.progress_text(session) + "record\n" + session.save_local()
        @moonbit-crdt.SyncResult::SyncFailed(e) => "error " + e.message() + "\n"
      }
    }
    None => "error undecodable record\n"
  }
}
