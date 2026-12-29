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
/// * a write the engine could not make because this writer has no number
///   left — `error <reason>` alone (G04-C): the caller's record, progress
///   and history stay as they are.  A missing or deleted card is not such a
///   failure: that write returns `ok` with an unchanged record, as before;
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
/// `Some("error <reason>")` for a write this writer has no number left for
/// (G04-C); `None` when the write simply had nothing to do — the card is
/// missing or deleted — which keeps the `ok` envelope the 0.2.0 SDK returned.
fn write_error(refusal : @moonbit-crdt.WriteRefusal) -> String? {
  match refusal {
    ClockExhausted | ClockInvalid | CounterExhausted | Recovering =>
      Some("error " + refusal.message() + "\n")
    MissingCard | DeletedCard => None
  }
}

///|
fn mutate_envelope(
  record : String,
  progress : String,
  history : String,
  op : (@moonbit-crdt.Session) -> Result[Unit, @moonbit-crdt.WriteRefusal],
) -> String {
  match prepare(record, progress, history) {
    Some(session) =>
      match op(session) {
        Ok(_) => envelope("ok\n", session)
        Err(refusal) =>
          match write_error(refusal) {
            Some(error) => error
            None => envelope("ok\n", session)
          }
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
    Some(session) =>
      match session.try_create_card(title, column) {
        Ok(id) => envelope("ok\ncard " + id + "\n", session)
        Err(refusal) =>
          match write_error(refusal) {
            Some(error) => error
            None => envelope("ok\n", session)
          }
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
  mutate_envelope(record, progress, history, fn(session) -> Result[Unit, @moonbit-crdt.WriteRefusal] {
    return session.try_rename_card(id, title)
  })
}

///|
pub fn delete(record : String, progress : String, history : String, id : String) -> String {
  mutate_envelope(record, progress, history, fn(session) -> Result[Unit, @moonbit-crdt.WriteRefusal] {
    return session.try_delete_card(id)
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
  mutate_envelope(record, progress, history, fn(session) -> Result[Unit, @moonbit-crdt.WriteRefusal] {
    return session.try_move_card(id, column)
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
  mutate_envelope(record, progress, history, fn(session) -> Result[Unit, @moonbit-crdt.WriteRefusal] {
    return session.try_add_tag(id, tag)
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
  mutate_envelope(record, progress, history, fn(session) -> Result[Unit, @moonbit-crdt.WriteRefusal] {
    return session.try_remove_tag(id, tag)
  })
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
