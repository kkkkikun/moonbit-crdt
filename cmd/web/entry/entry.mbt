///|
/// Incremental-sync entry points for the browser host (S1-1 / S1-2).
///
/// The host owns storage and transport; this package only turns a `Session`
/// into the wire texts the sync protocol defines, reports whether a reply was
/// applied, and reads or restores the per-writer progress a host keeps next to
/// its local record.  Keeping it out of the executable package lets the
/// behaviour be tested without a DOM.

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

///|
fn entry_fields(line : String) -> Array[String] {
  let out = []
  for part in line.split(" ").iter() {
    out.push(part.to_owned())
  }
  out
}

///|
/// A non-negative decimal integer, or `None` for anything else — including a
/// value beyond `Int64`, which used to wrap around (2^64 + 4 read as 4, which
/// looks like a valid watermark).
fn entry_parse_i64(text : String) -> Int64? {
  let units = text.code_units()
  if units.length() == 0 {
    return None
  }
  let mut i = 0
  let mut value = 0L
  while i < units.length() {
    let digit = units[i]
    if digit < 48 || digit > 57 {
      return None
    }
    // `value * 10 + digit` must stay within Int64: refuse the digit that
    // would carry past 9223372036854775807 instead of letting it wrap.
    if value > (9223372036854775807L - (digit.to_int64() - 48L)) / 10L {
      return None
    }
    value = value * 10L + (digit.to_int64() - 48L)
    i = i + 1
  }
  Some(value)
}

///|
/// Restores per-writer progress from a block produced by `progress_text`.
/// Malformed lines are ignored, and progress only ever moves forward because
/// the core keeps the highest sequence it has seen.
pub fn seed_progress(session : @moonbit-crdt.Session, text : String) -> Unit {
  for line in text.split("\n").iter() {
    let fields = entry_fields(line.to_owned())
    if fields.length() == 3 && fields[0] == "progress" {
      match entry_parse_i64(fields[2]) {
        Some(seq) => session.note_progress(fields[1], seq)
        None => ()
      }
    }
  }
}

///|
/// The progress block for a session: one `progress <writer> <seq>` line per
/// known writer, sorted.  Writers containing a space are skipped because the
/// block is parsed by splitting on spaces.
pub fn progress_text(session : @moonbit-crdt.Session) -> String {
  let lines = []
  for writer in session.progress_writers().iter() {
    if !writer.contains(" ") && !writer.contains("\n") {
      lines.push("progress " + writer + " " + "\{session.synced_through(writer)}")
    }
  }
  if lines.length() == 0 {
    return ""
  }
  @moonbit-crdt.join_with(lines, "\n") + "\n"
}

///|
/// The retained change log as one escaped line the host can store next to its
/// record.  Without it, a session rebuilt from storage has an empty history
/// and every answer falls back to a full snapshot.
pub fn history_payload(session : @moonbit-crdt.Session) -> String {
  @moonbit-crdt.escape_field(session.export_history())
}

///|
/// Restores a retained change log stored as `history_payload`.  A payload
/// that is not a valid own-writer log is ignored by the core.
pub fn seed_history(session : @moonbit-crdt.Session, payload : String) -> Unit {
  match @moonbit-crdt.unescape_field(payload) {
    Some(text) => session.import_history(text)
    None => ()
  }
}
