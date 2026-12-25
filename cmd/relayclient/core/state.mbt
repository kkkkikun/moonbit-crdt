///|
/// Relay-client state and command model (S2-3, Issue #12).
///
/// One `ClientState` wraps the same `Session` core the browser host uses.
/// The local record envelope is the same text `cmd/web`'s mutate entry point
/// produces — `ok`, a progress block, `history <payload>`, `record`, then
/// the record — so a restarted CLI keeps its per-writer progress and change
/// log and answers incrementally (S1-4) instead of falling back to a full
/// snapshot.  The wire texts stay the core's own formats, so a CLI replica
/// and a browser replica exchange without translation.

///|
pub struct ClientState {
  session : @moonbit-crdt.Session
  writer : String
}

///|
fn to_lines(text : String) -> Array[String] {
  let out = []
  for part in text.split("\n").iter() {
    out.push(part.to_owned())
  }
  out
}

///|
fn split_fields(line : String) -> Array[String] {
  let out = []
  for part in line.split(" ").iter() {
    out.push(part.to_owned())
  }
  out
}

///|
/// A non-negative decimal integer that fits an `Int64`, or `None` for
/// anything else.  A number beyond the largest Int64 used to wrap around
/// here as it did in the engine (G04-C): a `have` or `progress` field
/// carrying one is now ignored rather than read as a smaller number.
pub fn parse_i64(text : String) -> Int64? {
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
    let add = digit.to_int64() - 48L
    if value > (9223372036854775807L - add) / 10L {
      return None
    }
    value = value * 10L + add
    i = i + 1
  }
  Some(value)
}

///|
/// Why a stored envelope must be left as it is (G04-C): empty when there is
/// nothing to object to — the file is blank, or its record decodes — and
/// otherwise what is wrong with it.  A file without the `record` marker is
/// judged as a whole, so a bare record from an older client still loads and
/// damaged text is still named.  The executable checks this before it
/// starts, because it saves over the file after every change.
pub fn record_refusal(envelope : String) -> String {
  if envelope.trim() == "" {
    return ""
  }
  let (record, _, _) = parse_envelope(envelope)
  let stored = if record == "" { envelope } else { record }
  match @moonbit-crdt.decode_local(stored) {
    @moonbit-crdt.LocalResult::Restored(_) => ""
    @moonbit-crdt.LocalResult::LocalFailed(e) =>
      "undecodable record (" + e.message() + ")"
  }
}

///|
/// Starts a replica.  A non-empty `record` restores the stored session and
/// its writer wins; otherwise a fresh board starts for `peer`.  A non-empty
/// record that does not decode also starts a fresh board — the signature
/// has no way to say otherwise — so anything that saves the state
/// afterwards must call `record_refusal` first and stop, as the executable
/// does (G04-C).
pub fn ClientState::start(room : String, peer : String, record : String) -> ClientState {
  let fresh = fn() -> ClientState {
    {
      session: @moonbit-crdt.Session::start(
        @moonbit-crdt.Board::new(room),
        @moonbit-crdt.ReplicaIdentity::new(peer, 0L),
      ),
      writer: peer,
    }
  }
  if record == "" {
    return fresh()
  }
  match @moonbit-crdt.decode_local(record) {
    @moonbit-crdt.LocalResult::Restored(saved) => {
      let session = @moonbit-crdt.Session::restore(saved)
      { session: session, writer: session.writer() }
    }
    @moonbit-crdt.LocalResult::LocalFailed(_) => fresh()
  }
}

///|
pub fn ClientState::writer(self : ClientState) -> String {
  self.writer
}

///|
pub fn ClientState::render(self : ClientState) -> String {
  self.session.view().render()
}

///|
pub fn ClientState::card_count(self : ClientState) -> Int {
  self.session.view().cards().length()
}

///|
pub fn ClientState::add_card(self : ClientState, title : String, column : String) -> Unit {
  let _ = self.session.create_card(title, column)
}

///|
pub fn ClientState::request(self : ClientState) -> String {
  self.session.sync_request()
}

///|
pub fn ClientState::answer(self : ClientState, request : String) -> String {
  self.session.answer_sync(request)
}

///|
/// `true` when the reply was applied.
pub fn ClientState::apply_reply(self : ClientState, reply : String) -> Bool {
  match self.session.apply_sync_reply(reply) {
    @moonbit-crdt.SyncResult::Synced => true
    @moonbit-crdt.SyncResult::SyncFailed(_) => false
  }
}

///|
/// Whether the peer's request shows changes of some *other* writer this
/// replica has not applied yet — then a targeted pull is worth sending.
pub fn ClientState::needs_pull(self : ClientState, request : String) -> Bool {
  for line in request.split("\n").iter() {
    let fields = split_fields(line.to_owned())
    if fields.length() == 3 && fields[0] == "have" {
      match @moonbit-crdt.unescape_field(fields[1]) {
        Some(writer) => {
          if writer != self.writer {
            match parse_i64(fields[2]) {
              Some(seq) => {
                if seq > self.session.synced_through(writer) {
                  return true
                }
              }
              None => ()
            }
          }
        }
        None => ()
      }
    }
  }
  false
}

///|
/// The progress block: one `progress <writer> <seq>` line per known writer,
/// the same text `cmd/web/entry`'s `progress_text` produces.
fn progress_text(state : ClientState) -> String {
  let lines = []
  for writer in state.session.progress_writers().iter() {
    if !writer.contains(" ") && !writer.contains("\n") {
      lines.push("progress " + writer + " " + "\{state.session.synced_through(writer)}")
    }
  }
  if lines.length() == 0 {
    return ""
  }
  @moonbit-crdt.join_with(lines, "\n") + "\n"
}

///|
/// The stored envelope: same shape as `cmd/web`'s mutate output, so one
/// parser serves both adapters.
pub fn ClientState::envelope(self : ClientState) -> String {
  "ok\n" +
    progress_text(self) +
    "history " + @moonbit-crdt.escape_field(self.session.export_history()) + "\n" +
    "record\n" +
    self.session.save_local()
}

///|
/// Splits the envelope into (record, progress block, history payload).
/// Lines before the `record` marker are progress/history; the rest is the
/// record text, which may span lines.
fn parse_envelope(envelope : String) -> (String, String, String) {
  let mut record = ""
  let mut progress = ""
  let mut history = ""
  let lines = to_lines(envelope)
  let mut i = 0
  while i < lines.length() {
    let line = lines[i]
    if line.has_prefix("progress ") {
      progress = progress + line + "\n"
    } else if line.has_prefix("history ") {
      history = line[8:].to_owned()
    } else if line == "record" {
      let rest = []
      let mut j = i + 1
      while j < lines.length() {
        rest.push(lines[j])
        j = j + 1
      }
      record = @moonbit-crdt.join_with(rest, "\n")
      break
    }
    i = i + 1
  }
  (record, progress, history)
}

///|
/// Restores a state from a stored envelope (or an empty one: a fresh
/// replica for `peer`).
pub fn ClientState::from_envelope(room : String, peer : String, envelope : String) -> ClientState {
  let (record, progress, history) = parse_envelope(envelope)
  let state = ClientState::start(room, peer, record)
  for line in progress.split("\n").iter() {
    let fields = split_fields(line.to_owned())
    if fields.length() == 3 && fields[0] == "progress" {
      match parse_i64(fields[2]) {
        Some(seq) => state.session.note_progress(fields[1], seq)
        None => ()
      }
    }
  }
  match @moonbit-crdt.unescape_field(history) {
    Some(text) => state.session.import_history(text)
    None => ()
  }
  state
}

///|
/// The stdin command set mirrors the web demo's three buttons plus `sync`
/// (broadcast a request now), `render` and `quit`.
#derive(Eq, Debug)
pub enum Command {
  Add
  Rename
  Move
  Sync
  Render
  Quit
  Unknown(String)
}

///|
pub fn parse_command(line : String) -> Command {
  match line.trim() {
    "add" => Command::Add
    "rename" => Command::Rename
    "move" => Command::Move
    "sync" => Command::Sync
    "render" => Command::Render
    "quit" => Command::Quit
    other => Command::Unknown(other.to_owned())
  }
}

///|
#derive(Eq, Debug)
pub enum ExecOutcome {
  Changed
  Request
  Render
  Nothing
  Quit
  /// G04-C: the engine refused the write by name — this writer has no
  /// number left — and nothing changed; the reason is the engine's.
  Refused(String)
}

///|
pub impl Show for ExecOutcome with fn to_string(self : ExecOutcome) -> String {
  match self {
    Changed => "Changed"
    Request => "Request"
    Render => "Render"
    Nothing => "Nothing"
    Quit => "Quit"
    Refused(_) => "Refused"
  }
}

///|
/// Executes one command line against the state.  The session is mutated in
/// place (its internals are shared), so the returned state is the same
/// value.  The writes go through the checked API (G04-C): a writer with no
/// number left gets `Refused` with the engine's reason and nothing changes.
pub fn execute(state : ClientState, line : String) -> (ClientState, ExecOutcome) {
  match parse_command(line) {
    Command::Add => {
      let next = state.session.view().length() + 1
      match state.session.try_create_card("Card \{next}", "todo") {
        Ok(_) => (state, ExecOutcome::Changed)
        Err(refusal) => (state, ExecOutcome::Refused(refusal.message()))
      }
    }
    Command::Rename => {
      let cards = state.session.view().cards()
      if cards.length() > 0 {
        match state.session.try_rename_card(cards[0].id(), "Renamed") {
          Ok(_) => (state, ExecOutcome::Changed)
          Err(refusal) => (state, ExecOutcome::Refused(refusal.message()))
        }
      } else {
        (state, ExecOutcome::Nothing)
      }
    }
    Command::Move => {
      let cards = state.session.view().cards()
      if cards.length() > 0 {
        let next_column = if cards[0].column() == "doing" {
          "todo"
        } else {
          "doing"
        }
        match state.session.try_move_card(cards[0].id(), next_column) {
          Ok(_) => (state, ExecOutcome::Changed)
          Err(refusal) => (state, ExecOutcome::Refused(refusal.message()))
        }
      } else {
        (state, ExecOutcome::Nothing)
      }
    }
    Command::Sync => (state, ExecOutcome::Request)
    Command::Render => (state, ExecOutcome::Render)
    Command::Quit => (state, ExecOutcome::Quit)
    Command::Unknown(_) => (state, ExecOutcome::Nothing)
  }
}
