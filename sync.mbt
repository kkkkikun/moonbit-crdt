///|
/// # Incremental sync (C02)
///
/// A `Session` records every local write in a small change log.  A change is
/// the **full card state** after the write (or just the delete tombstone), so
/// applying it is a plain CRDT merge and duplicate or out-of-order delivery is
/// harmless.  The change sequence number is the logical write time: it is
/// strictly increasing per writer and survives a restart through the saved
/// clock, so a resumed replica cannot reuse a sequence number.
///
/// The wire protocol is line oriented and versioned:
///
/// ```
/// moonboard-sync-request-v1
/// doc <doc>
/// have <writer> <seq>      (one line per writer this replica has seen)
/// end
/// ```
///
/// ```
/// moonboard-sync-reply-v1
/// doc <doc>
/// writer <responder>
/// clock <responder clock hint>
/// fallback <0|1>
/// change <mini snapshot>   (fallback 0; one per changed card, newest wins)
/// snapshot <full snapshot> (fallback 1)
/// end
/// ```
///
/// A mini snapshot is an ordinary v1 board snapshot containing one card (and
/// its tombstone when the card is deleted), with `clock` set to the change
/// sequence.  Reusing the snapshot codec keeps one tested card parser.
///
/// The responder only answers requests for **its own** writer: in a pairwise
/// exchange each side pulls the other side's changes.  When it cannot describe
/// what changed — the peer has no progress report (`have` 0), the history is
/// empty (restored from a recovery record), or the requested sequence falls
/// into a trimmed hole — it falls back to one full snapshot, and the peer
/// records the responder's clock as its new progress.

///|
const SYNC_REQUEST_HEADER : String = "moonboard-sync-request-v1"

///|
const SYNC_REPLY_HEADER : String = "moonboard-sync-reply-v1"

///|
/// The v2 reply (S3-1 RFC §8.2): same content as v1 plus `compact <writer>
/// <seq>` barrier lines, and the v2 snapshot on `fallback 1`, so a
/// regressed peer can detect and reset.  Requests stay v1; the host routes
/// v2-capable requesters to `answer_sync_v2`.
const SYNC_REPLY_V2_HEADER : String = "moonboard-sync-reply-v2"

///|
pub struct Change {
  seq : Int64
  card_id : String
  card : Card?
}

///|
pub enum SyncError {
  BadRequest
  BadReply
  WrongDocument(String)
  Recovering
}

///|
pub fn SyncError::message(self : SyncError) -> String {
  match self {
    SyncError::BadRequest => "bad sync request"
    SyncError::BadReply => "bad sync reply"
    SyncError::WrongDocument(doc) => "sync belongs to another document: " + doc
    SyncError::Recovering => "responder is recovering and cannot serve state"
  }
}

///|
pub enum SyncResult {
  Synced
  SyncFailed(SyncError)
}

///|
pub fn SyncResult::is_ok(self : SyncResult) -> Bool {
  match self {
    SyncResult::Synced => true
    SyncResult::SyncFailed(_) => false
  }
}

///|
pub fn SyncResult::error_message(self : SyncResult) -> String {
  match self {
    SyncResult::Synced => ""
    SyncResult::SyncFailed(e) => e.message()
  }
}

///|
/// Why a v2 answer is incremental or falls back (F02).  The precedence is the
/// one the responder applies, with the compaction barrier made explicit: a
/// requester with no progress at all gets a bootstrap snapshot; a requester
/// below the responder's certified barrier is a regression and resets even
/// when its own history hole would also force a fallback; otherwise a
/// trimmed history is the reason.
pub enum SyncDecision {
  SyncIncremental
  SyncNoProgress
  SyncRegression
  SyncHistoryGap
  SyncInvalid
  SyncForeignDocument
  SyncRecovering
}

///|
pub fn SyncDecision::label(self : SyncDecision) -> String {
  match self {
    SyncDecision::SyncIncremental => "incremental"
    SyncDecision::SyncNoProgress => "no-progress"
    SyncDecision::SyncRegression => "regression"
    SyncDecision::SyncHistoryGap => "history-gap"
    SyncDecision::SyncInvalid => "invalid"
    SyncDecision::SyncForeignDocument => "wrong-document"
    SyncDecision::SyncRecovering => "recovering"
  }
}

///|
pub fn SyncDecision::is_fallback(self : SyncDecision) -> Bool {
  match self {
    SyncDecision::SyncIncremental => false
    SyncDecision::SyncNoProgress => true
    SyncDecision::SyncRegression => true
    SyncDecision::SyncHistoryGap => true
    SyncDecision::SyncInvalid => false
    SyncDecision::SyncForeignDocument => false
    SyncDecision::SyncRecovering => false
  }
}

///|
/// Explains the decision the v2 answer would take for `request` without
/// changing any state (F02).  The reply itself stays the wire contract; this
/// is the human-readable cause a host records next to a fallback.
pub fn Session::sync_decision(self : Session, request : String) -> SyncDecision {
  if self.recovering {
    return SyncDecision::SyncRecovering
  }
  let parsed = match parse_sync_request(request) {
    Some(v) => v
    None => return SyncDecision::SyncInvalid
  }
  if parsed.doc != self.board.doc_id {
    return SyncDecision::SyncForeignDocument
  }
  let n = match parsed.haves.get(self.writer) {
    Some(v) => v
    None => 0L
  }
  if n == 0L {
    return SyncDecision::SyncNoProgress
  }
  if self.requester_below_barrier(parsed.haves) {
    return SyncDecision::SyncRegression
  }
  if self.history_has_gap(n) {
    return SyncDecision::SyncHistoryGap
  }
  SyncDecision::SyncIncremental
}

///|
fn Session::synced_through_value(self : Session, writer : String) -> Int64 {
  match self.seen.get(writer) {
    Some(v) => v
    None => 0L
  }
}

///|
/// The highest change sequence this replica has applied from `writer`
/// (0 means it has no progress information).
pub fn Session::synced_through(self : Session, writer : String) -> Int64 {
  self.synced_through_value(writer)
}

///|
/// Records progress for `writer` as if its changes up to `seq` had been
/// applied.  A host that persists per-writer progress outside the local record
/// restores it with this before building a request or applying a reply.
pub fn Session::note_progress(self : Session, writer : String, seq : Int64) -> Unit {
  self.advance_seen(writer, seq)
}

///|
/// The writers this replica has progress for, in lexical order.
pub fn Session::progress_writers(self : Session) -> Array[String] {
  let writers = []
  for (writer, _) in self.seen.iter() {
    writers.push(writer)
  }
  sort_strings(writers)
}

///|
/// Number of changes kept for peers.  Local writes append; applying a reply
/// does not, because the receiver does not forward another writer's history.
pub fn Session::history_length(self : Session) -> Int {
  self.history.length()
}

///|
/// Drops retained change-log entries with `seq <= floor` (F04; S3-1 RFC
/// §4.1) and returns how many were dropped.  This needs no barrier: a peer
/// whose watermark is below the floor gets the existing full-snapshot
/// fallback, and peers at or above it keep getting incremental replies.  The
/// board, tombstones and progress are untouched — use `compact` for tombstone
/// reclamation.  Pass only what the peers have confirmed: entries the floor
/// covers are gone for every replica that has not applied them yet.
pub fn Session::trim_history(self : Session, floor : Int64) -> Int {
  let kept = []
  for change in self.history.iter() {
    if change.seq > floor {
      kept.push(change)
    }
  }
  let dropped = self.history.length() - kept.length()
  self.history = kept
  self.raise_history_floor(floor)
  dropped
}

///|
/// Drops the retained change log while keeping the merged board and the
/// per-writer progress.  A later request that needs the dropped range is
/// answered with a full snapshot instead; a peer that already has every
/// change keeps getting incremental (possibly empty) replies.
pub fn Session::forget_history(self : Session) -> Unit {
  self.history = []
  self.raise_history_floor(self.synced_through_value(self.writer))
}

///|
/// True when the retained change log may be missing changes the requester
/// has not applied, so that it cannot be answered incrementally.  Own
/// sequence numbers are not contiguous — a sync can raise the session clock
/// to the peer's clock hint, so the next write skips numbers — so once
/// anything was trimmed the first retained entry says nothing about what is
/// gone: only the floor does.
///
/// A session restored from its record alone has no log for its own sequence
/// numbers up to `lost_through` (G05): a requester below that line may be
/// missing any of them, whatever a later reset, compaction or trim did to the
/// floor.
fn Session::history_has_gap(self : Session, n : Int64) -> Bool {
  if self.lost_through > 0L {
    if n < self.lost_through {
      return true
    }
    if self.history_floor == 0L {
      return false
    }
  }
  if self.history_floor > 0L {
    return n < self.history_floor
  }
  // No floor is known: nothing was trimmed in this session, or a host
  // restored the log.  Judge by the first retained entry, as before.  The
  // subtraction keeps the largest watermark from wrapping `n + 1` (G04-C).
  if self.history.length() == 0 {
    return true
  }
  self.history[0].seq - 1L > n
}

///|
/// Records that every own change up to `floor` has left the change log, so
/// the log is complete above it.  The floor never passes this writer's
/// latest sequence: later writes always land above it.
fn Session::raise_history_floor(self : Session, floor : Int64) -> Unit {
  let latest = self.synced_through_value(self.writer)
  let bound = if floor > latest { latest } else { floor }
  if bound > self.history_floor {
    self.history_floor = bound
  }
}

///|
const CHANGE_LOG_HEADER : String = "moonbit-crdt-change-log-v1"

///|
/// Encodes the retained change log so a host that rebuilds its session from
/// stored text (a browser tab, a daemon) can restore it before answering a
/// sync request.  Without this a restarted replica always falls back to full
/// snapshots.
///
/// Besides the optional `floor` line, a session restored from its record
/// alone writes `lost <seq>`: its own operations up to that sequence are in
/// the board but not in this log, and a later host restart must not mistake
/// the log for a complete one (G05).  Readers that do not know the line skip
/// it.
pub fn Session::export_history(self : Session) -> String {
  let lines = [CHANGE_LOG_HEADER, "writer " + escape_field(self.writer)]
  if self.history_floor > 0L {
    lines.push("floor " + "\{self.history_floor}")
  }
  if self.lost_through > 0L {
    lines.push("lost " + "\{self.lost_through}")
  }
  for change in self.history.iter() {
    match change.card {
      Some(card) => lines.push(
        "change " + "\{change.seq}" + " " + escape_field(change.card_id) + " " +
        escape_field(
          mini_card_snapshot(
            self.board.doc_id,
            change.seq,
            change.card_id,
            card,
            false,
          ),
        ),
      )
      None => lines.push("drop " + "\{change.seq}" + " " + escape_field(change.card_id))
    }
  }
  lines.push("end")
  join_with(lines, "\n") + "\n"
}

///|
fn parse_history_change(line : String, doc : String) -> Change? {
  let fields = split_fields(line)
  if fields.length() == 4 && fields[0] == "change" {
    let seq = match parse_i64(fields[1]) {
      Some(v) => v
      None => return None
    }
    let id = match unescape_field(fields[2]) {
      Some(v) => v
      None => return None
    }
    let snapshot = match unescape_field(fields[3]) {
      Some(v) => v
      None => return None
    }
    let board = match decode_snapshot_for(snapshot, doc) {
      SnapshotResult::Decoded(b) => b
      SnapshotResult::Failed(_) => return None
    }
    match board.card(id) {
      Some(card) => return Some(Change::{ seq: seq, card_id: id, card: Some(card) })
      None => return None
    }
  }
  if fields.length() == 3 && fields[0] == "drop" {
    let seq = match parse_i64(fields[1]) {
      Some(v) => v
      None => return None
    }
    let id = match unescape_field(fields[2]) {
      Some(v) => v
      None => return None
    }
    return Some(Change::{ seq: seq, card_id: id, card: None })
  }
  None
}

///|
/// Restores a retained change log from `export_history`.  Only entries by this
/// replica's own writer and within its clock are accepted; malformed lines and
/// foreign logs are ignored, and entries are kept in ascending sequence order.
/// A `floor` line — written by `export_history` once the log was trimmed —
/// restores the floor when the imported log is all there is, or when a wider
/// export reaches the current floor; an import without one never lowers it.
pub fn Session::import_history(self : Session, text : String) -> Unit {
  let lines = snapshot_lines_of(text)
  if lines.length() < 3 || lines[0] != CHANGE_LOG_HEADER {
    return
  }
  let writer_fields = split_fields(lines[1])
  if writer_fields.length() != 2 || writer_fields[0] != "writer" {
    return
  }
  match unescape_field(writer_fields[1]) {
    Some(writer) => if writer != self.writer {
      return
    }
    None => return
  }
  let had_entries = self.history.length() > 0
  let mut imported_floor : Int64? = None
  let mut imported_lost : Int64? = None
  let mut i = 2
  if i < lines.length() {
    let fields = split_fields(lines[i])
    if fields.length() == 2 && fields[0] == "floor" {
      match parse_i64(fields[1]) {
        Some(v) => if v >= 0L && v <= self.clock {
          imported_floor = Some(v)
        }
        None => ()
      }
      i = i + 1
    }
  }
  if i < lines.length() {
    let fields = split_fields(lines[i])
    if fields.length() == 2 && fields[0] == "lost" {
      match parse_i64(fields[1]) {
        Some(v) => if v >= 0L && v <= self.clock {
          imported_lost = Some(v)
        }
        None => ()
      }
      i = i + 1
    }
  }
  let entries = []
  while i < lines.length() && lines[i] != "end" {
    match parse_history_change(lines[i], self.board.doc_id) {
      Some(change) => {
        if change.seq > 0L && change.seq <= self.clock {
          entries.push(change)
        }
      }
      None => ()
    }
    i = i + 1
  }
  let merged = []
  for change in self.history.iter() {
    merged.push(change)
  }
  for entry in entries.iter() {
    let mut pos = merged.length()
    while pos > 0 && merged[pos - 1].seq > entry.seq {
      pos = pos - 1
    }
    if pos > 0 && merged[pos - 1].seq == entry.seq {
      merged[pos - 1] = entry
    } else {
      merged.insert(pos, entry)
    }
  }
  let newest = if merged.length() > 0 {
    Some(merged[merged.length() - 1].seq)
  } else {
    None
  }
  self.history = merged
  match (imported_floor, newest) {
    (Some(floor), Some(last)) => {
      // An empty log before the import means the imported log is all there
      // is (a host restored it, or it was trimmed to nothing), so its floor
      // is exact.  Otherwise only a wider export that reaches the current
      // floor may lower it: anything else could leave a hole in between.
      if !had_entries ||
        (floor < self.history_floor && last >= self.history_floor) {
        self.history_floor = floor
      }
    }
    // A log trimmed to nothing carries its floor and no entry at all; when
    // it is all there is, that floor is exact just the same.
    (Some(floor), None) => if !had_entries { self.history_floor = floor }
    _ => ()
  }
  // The imported log is all there is — the host restored it next to the
  // record — so above its floor the log is trusted again, minus the range
  // the log itself says it lost.  An empty log cannot be complete while own
  // operations exist above the floor, whatever it says: those are lost.
  if !had_entries {
    self.lost_through = match imported_lost {
      Some(v) => v
      None => 0L
    }
    let own = self.synced_through_value(self.writer)
    if merged.length() == 0 &&
      own > self.history_floor &&
      own > self.lost_through {
      self.lost_through = own
    }
  }
}

///|
fn Session::advance_seen(self : Session, writer : String, seq : Int64) -> Unit {
  let current = self.synced_through_value(writer)
  if seq > current {
    self.seen.set(writer, seq)
    // The clock never stays below the own watermark (G05).  A peer handing
    // back this writer's operations, or a barrier naming them, raises the
    // watermark; the next write must not take a number at or below it, and
    // the saved record carries the clock a restore reads the watermark from.
    if writer == self.writer && seq > self.clock {
      self.clock = seq
    }
  }
}

///|
fn Session::remember_local(self : Session, id : String, seq : Int64, card : Card?) -> Unit {
  self.history.push(Change::{ seq: seq, card_id: id, card: card })
  self.advance_seen(self.writer, seq)
}

///|
fn sync_error_reply(error : SyncError) -> String {
  let lines = [SYNC_REPLY_HEADER]
  match error {
    SyncError::WrongDocument(doc) => lines.push(
      "error wrong-document " + escape_field(doc),
    )
    SyncError::BadRequest => lines.push("error bad-request")
    SyncError::BadReply => lines.push("error bad-reply")
    SyncError::Recovering => lines.push("error recovering")
  }
  lines.push("end")
  join_with(lines, "\n") + "\n"
}

///|
priv struct SyncRequest {
  doc : String
  haves : Map[String, Int64]
}

///|
fn parse_sync_request(text : String) -> SyncRequest? {
  let lines = snapshot_lines_of(text)
  if lines.length() < 3 || lines[0] != SYNC_REQUEST_HEADER {
    return None
  }
  let mut doc = ""
  let mut saw_doc = false
  let haves : Map[String, Int64] = Map([])
  let mut saw_end = false
  let mut i = 1
  while i < lines.length() {
    let line = lines[i]
    if line.length() == 0 {
      i = i + 1
      continue
    }
    let fields = split_fields(line)
    if fields.length() == 1 && fields[0] == "end" {
      saw_end = true
      i = i + 1
      break
    } else if fields.length() == 2 && fields[0] == "doc" {
      match unescape_field(fields[1]) {
        Some(v) => {
          doc = v
          saw_doc = true
        }
        None => return None
      }
    } else if fields.length() == 3 && fields[0] == "have" {
      let writer = match unescape_field(fields[1]) {
        Some(v) => v
        None => return None
      }
      let seq = match parse_i64(fields[2]) {
        Some(v) => v
        None => return None
      }
      let current = match haves.get(writer) {
        Some(v) => v
        None => 0L
      }
      if seq > current {
        haves.set(writer, seq)
      }
    } else {
      return None
    }
    i = i + 1
  }
  if !saw_end || !saw_doc {
    return None
  }
  while i < lines.length() {
    if lines[i].length() != 0 {
      return None
    }
    i = i + 1
  }
  Some(SyncRequest::{ doc: doc, haves: haves })
}

///|
/// Builds the progress report this replica sends to a peer.  While recovering
/// (G07-2 / RFC §9 D4), omits all `have` lines so every peer answers with a
/// `no-progress` full-snapshot fallback, allowing pull-only hosts to complete
/// full merges without changing the wire format.
pub fn Session::sync_request(self : Session) -> String {
  let lines = [SYNC_REQUEST_HEADER]
  lines.push("doc " + escape_field(self.board.doc_id))
  if !self.recovering {
    let writers = []
    for (writer, _) in self.seen.iter() {
      writers.push(writer)
    }
    for writer in sort_strings(writers).iter() {
      let seq = self.synced_through_value(writer)
      lines.push("have " + escape_field(writer) + " " + "\{seq}")
    }
  }
  lines.push("end")
  join_with(lines, "\n") + "\n"
}

///|
fn mini_card_snapshot(
  doc : String,
  seq : Int64,
  id : String,
  card : Card,
  deleted : Bool,
) -> String {
  let mut board = Board::new(doc).with_clock_hint(seq).with_card(id, card)
  if deleted {
    board = board.with_deleted(id)
  }
  board.encode_snapshot()
}

///|
/// A one-card change payload.  The v2 reply carries tombstone metadata
/// (`del <id> <writer> <seq>`, A3) so a v2 requester can later reclaim the
/// tombstone; the v1 reply keeps the exact v1 payload (`del <id>`, unknown
/// source, never reclaimable).
fn mini_change_snapshot(
  doc : String,
  seq : Int64,
  id : String,
  card : Card?,
  deleted : Bool,
  tomb : Tombstone?,
  v2 : Bool,
) -> String {
  let mut board = Board::new(doc).with_clock_hint(seq)
  match card {
    Some(c) => {
      board = board.with_card(id, c)
    }
    None => ()
  }
  if deleted {
    match tomb {
      Some(t) =>
        if t.writer() != "" && t.seq() > 0L {
          board = board.with_deleted_by(id, t.writer(), t.seq())
        } else {
          board = board.with_deleted(id)
        }
      None => board = board.with_deleted(id)
    }
  }
  if v2 {
    board.encode_snapshot_v2()
  } else {
    board.encode_snapshot()
  }
}

///|
/// Answers a progress report.  Read-only: the responder's board and history
/// are not modified.
pub fn Session::answer_sync(self : Session, request : String) -> String {
  self.answer_sync_impl(request, false)
}

///|
/// Answers a progress report with the v2 reply (S3-1 RFC §8.2): the reply
/// carries `compact` barrier lines and, on `fallback 1`, the v2 snapshot, so
/// a regressed peer can reset.  The host routes only requesters whose
/// adapter supports the v2 reply here; v1 requesters must keep getting
/// `answer_sync`.
pub fn Session::answer_sync_v2(self : Session, request : String) -> String {
  self.answer_sync_impl(request, true)
}

///|
///|
/// True when the requester's `have` watermarks fall below this replica's
/// compaction barrier in at least one writer: such a replica has not
/// applied everything the barrier certifies and must be reset before it
/// can take the incremental path (S3-1 RFC §5.1, I4).
fn Session::requester_below_barrier(
  self : Session,
  haves : Map[String, Int64],
) -> Bool {
  for (writer, seq) in self.board.compact_barrier().iter() {
    let have = match haves.get(writer) {
      Some(v) => v
      None => 0L
    }
    if have < seq {
      return true
    }
  }
  false
}

fn Session::answer_sync_impl(self : Session, request : String, v2 : Bool) -> String {
  if self.recovering {
    return sync_error_reply(SyncError::Recovering)
  }
  let parsed = match parse_sync_request(request) {
    Some(v) => v
    None => return sync_error_reply(SyncError::BadRequest)
  }
  if parsed.doc != self.board.doc_id {
    return sync_error_reply(SyncError::WrongDocument(parsed.doc))
  }
  let n = match parsed.haves.get(self.writer) {
    Some(v) => v
    None => 0L
  }
  let mut fallback = n == 0L || self.history_has_gap(n)
  // A requester whose progress falls below this replica's compaction
  // barrier in any writer is regressed; its own history hole may not
  // reveal it, because the hole check only covers the responder's own
  // writer (S3-1 RFC §5.1, I4).  Such a requester must be reset, so the
  // fallback — which carries the full barrier — is forced.
  if v2 && !fallback {
    fallback = self.requester_below_barrier(parsed.haves)
  }
  let lines = [
    if v2 { SYNC_REPLY_V2_HEADER } else { SYNC_REPLY_HEADER },
    "doc " + escape_field(self.board.doc_id),
    "writer " + escape_field(self.writer),
    "clock " + "\{self.board.clock_hint}",
  ]
  if fallback {
    lines.push("fallback 1")
    if v2 {
      let barrier = self.board.compact_barrier()
      let writers = []
      for (w, _) in barrier.iter() {
        writers.push(w)
      }
      for w in sort_strings(writers).iter() {
        match barrier.get(w) {
          Some(seq) => lines.push("compact " + escape_field(w) + " " + "\{seq}")
          None => ()
        }
      }
    }
    lines.push(
      "snapshot " +
      escape_field(
        if v2 {
          self.board.encode_snapshot_v2()
        } else {
          self.board.encode_snapshot()
        },
      ),
    )
  } else {
    lines.push("fallback 0")
    if v2 {
      match self.board.compact_barrier().get(self.writer) {
        Some(seq) => lines.push("compact " + escape_field(self.writer) + " " + "\{seq}")
        None => ()
      }
    }
    let latest : Map[String, Change] = Map([])
    let deleted_at : Map[String, Int64] = Map([])
    // The own change log is kept in ascending sequence order (trim and reset
    // keep suffixes, import inserts in order), so everything the requester
    // already has is a prefix.  Scanning backwards from the tail keeps the
    // reply cost proportional to the missing changes instead of the whole
    // retained history — otherwise periodic sync is quadratic in step count.
    let mut k = self.history.length()
    while k > 0 {
      k = k - 1
      let change = self.history[k]
      if change.seq <= n {
        break
      }
      match change.card {
        Some(_) => if !latest.contains(change.card_id) {
          latest.set(change.card_id, change)
        }
        None => if !deleted_at.contains(change.card_id) {
          deleted_at.set(change.card_id, change.seq)
        }
      }
    }
    let ids = []
    for (id, _) in latest.iter() {
      ids.push(id)
    }
    for (id, _) in deleted_at.iter() {
      if !ids.contains(id) {
        ids.push(id)
      }
    }
    for id in sort_strings(ids).iter() {
      let deleted = self.board.is_deleted(id)
      match self.board.card(id) {
        Some(card) => {
          let card_seq = match latest.get(id) {
            Some(change) => change.seq
            None => 0L
          }
          let delete_seq = match deleted_at.get(id) {
            Some(v) => v
            None => 0L
          }
          let seq = if card_seq > delete_seq {
            card_seq
          } else {
            delete_seq
          }
          lines.push(
            "change " +
            escape_field(
              mini_change_snapshot(
                self.board.doc_id,
                seq,
                id,
                Some(card),
                deleted,
                self.board.tombstone(id),
                v2,
              ),
            ),
          )
        }
        None => {
          if deleted {
            let delete_seq = match deleted_at.get(id) {
              Some(v) => v
              None => 0L
            }
            lines.push(
              "change " +
              escape_field(
                mini_change_snapshot(
                  self.board.doc_id,
                  delete_seq,
                  id,
                  None,
                  true,
                  self.board.tombstone(id),
                  v2,
                ),
              ),
            )
          }
        }
      }
    }
  }
  lines.push("end")
  join_with(lines, "\n") + "\n"
}

///|
priv struct ParsedReply {
  doc : String
  writer : String
  clock : Int64
  fallback : Bool
  boards : Array[Board]
  compact : Map[String, Int64]
}

///|
priv enum ReplyParse {
  Parsed(ParsedReply)
  ReplyFailed(SyncError)
}

///|
fn parse_sync_reply(text : String) -> ReplyParse {
  let lines = snapshot_lines_of(text)
  if lines.length() < 4 {
    return ReplyFailed(SyncError::BadReply)
  }
  let v2 = lines[0] == SYNC_REPLY_V2_HEADER
  if !v2 && lines[0] != SYNC_REPLY_HEADER {
    return ReplyFailed(SyncError::BadReply)
  }
  let mut doc = ""
  let mut saw_doc = false
  let mut writer = ""
  let mut saw_writer = false
  let mut clock = 0L
  let mut saw_clock = false
  let mut fallback = false
  let mut saw_fallback = false
  let raw_changes : Array[String] = []
  let raw_snapshot : Array[String] = []
  let compact : Map[String, Int64] = Map([])
  let mut saw_end = false
  let mut i = 1
  while i < lines.length() {
    let line = lines[i]
    if line.length() == 0 {
      i = i + 1
      continue
    }
    let fields = split_fields(line)
    if fields.length() == 1 && fields[0] == "end" {
      saw_end = true
      i = i + 1
      break
    } else if fields.length() >= 2 && fields[0] == "error" {
      if fields[1] == "bad-request" {
        return ReplyFailed(SyncError::BadRequest)
      } else if fields[1] == "recovering" {
        return ReplyFailed(SyncError::Recovering)
      } else if fields[1] == "wrong-document" && fields.length() == 3 {
        let doc = match unescape_field(fields[2]) {
          Some(v) => v
          None => return ReplyFailed(SyncError::BadReply)
        }
        return ReplyFailed(SyncError::WrongDocument(doc))
      }
      return ReplyFailed(SyncError::BadReply)
    } else if fields.length() == 2 && fields[0] == "doc" {
      match unescape_field(fields[1]) {
        Some(v) => {
          doc = v
          saw_doc = true
        }
        None => return ReplyFailed(SyncError::BadReply)
      }
    } else if fields.length() == 2 && fields[0] == "writer" {
      match unescape_field(fields[1]) {
        Some(v) => {
          writer = v
          saw_writer = true
        }
        None => return ReplyFailed(SyncError::BadReply)
      }
    } else if fields.length() == 2 && fields[0] == "clock" {
      clock = match parse_i64(fields[1]) {
        Some(v) => v
        None => return ReplyFailed(SyncError::BadReply)
      }
      saw_clock = true
    } else if fields.length() == 2 && fields[0] == "fallback" {
      fallback = match parse_i64(fields[1]) {
        Some(v) => v != 0L
        None => return ReplyFailed(SyncError::BadReply)
      }
      saw_fallback = true
    } else if v2 && fields.length() == 3 && fields[0] == "compact" {
      let w = match unescape_field(fields[1]) {
        Some(v) => v
        None => return ReplyFailed(SyncError::BadReply)
      }
      let seq = match parse_i64(fields[2]) {
        Some(v) => v
        None => return ReplyFailed(SyncError::BadReply)
      }
      let current = match compact.get(w) {
        Some(v) => v
        None => 0L
      }
      if seq > current {
        compact.set(w, seq)
      }
    } else if fields.length() == 2 && fields[0] == "snapshot" {
      match unescape_field(fields[1]) {
        Some(v) => raw_snapshot.push(v)
        None => return ReplyFailed(SyncError::BadReply)
      }
    } else if fields.length() == 2 && fields[0] == "change" {
      match unescape_field(fields[1]) {
        Some(v) => raw_changes.push(v)
        None => return ReplyFailed(SyncError::BadReply)
      }
    } else {
      return ReplyFailed(SyncError::BadReply)
    }
    i = i + 1
  }
  if !saw_end || !saw_doc || !saw_writer || !saw_clock || !saw_fallback {
    return ReplyFailed(SyncError::BadReply)
  }
  while i < lines.length() {
    if lines[i].length() != 0 {
      return ReplyFailed(SyncError::BadReply)
    }
    i = i + 1
  }
  if fallback && (raw_snapshot.length() != 1 || raw_changes.length() != 0) {
    return ReplyFailed(SyncError::BadReply)
  }
  if !fallback && raw_snapshot.length() != 0 {
    return ReplyFailed(SyncError::BadReply)
  }
  let boards : Array[Board] = []
  for raw in raw_snapshot.iter() {
    match decode_snapshot_for(raw, doc) {
      SnapshotResult::Decoded(board) => boards.push(board)
      SnapshotResult::Failed(_) => return ReplyFailed(SyncError::BadReply)
    }
  }
  for raw in raw_changes.iter() {
    match decode_snapshot_for(raw, doc) {
      SnapshotResult::Decoded(board) => boards.push(board)
      SnapshotResult::Failed(_) => return ReplyFailed(SyncError::BadReply)
    }
  }
  Parsed(ParsedReply::{
    doc: doc,
    writer: writer,
    clock: clock,
    fallback: fallback,
    boards: boards,
    compact: compact,
  })
}

///|
/// Applies a reply produced by `Session::answer_sync` or
/// `Session::answer_sync_v2`.  The reply is fully decoded before the local
/// board changes, so a malformed reply leaves the document untouched.  A v2
/// fallback snapshot carrying a barrier this replica has not reached means
/// regression: the session resets (S3-1 RFC §5.1/§5.2) before merging.
pub fn Session::apply_sync_reply(self : Session, text : String) -> SyncResult {
  let parsed = match parse_sync_reply(text) {
    Parsed(v) => v
    ReplyFailed(e) => return SyncResult::SyncFailed(e)
  }
  if parsed.doc != self.board.doc_id {
    return SyncResult::SyncFailed(SyncError::WrongDocument(parsed.doc))
  }
  let watch = self.watch_reacquired(parsed.boards)
  if parsed.fallback && !self.is_past_barrier(parsed.compact) {
    self.reset_for_barrier(parsed.compact, parsed.boards[0])
  }
  for board in parsed.boards.iter() {
    self.board = Board::merge(self.board, board)
  }
  if parsed.clock > self.clock {
    self.clock = parsed.clock
  }
  if parsed.fallback {
    // The snapshot carries the responder's whole state, so the responder's
    // clock is a safe (possibly conservative) progress watermark.
    self.advance_seen(parsed.writer, parsed.clock)
  } else {
    for board in parsed.boards.iter() {
      self.advance_seen(parsed.writer, board.clock_hint)
    }
  }
  self.note_reacquired(watch)
  SyncResult::Synced
}

///|
/// Exchanges progress in both directions.  The first pull is `a` from `b`,
/// the second is `b` from `a`; returns true only if both replies apply.
pub fn sync_pair(a : Session, b : Session) -> Bool {
  let reply_for_a = b.answer_sync(a.sync_request())
  let first = a.apply_sync_reply(reply_for_a).is_ok()
  let reply_for_b = a.answer_sync(b.sync_request())
  let second = b.apply_sync_reply(reply_for_b).is_ok()
  first && second
}
