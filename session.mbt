///|
/// # Replica session
///
/// A session is the application-facing handle on one board document.  It owns
/// the local writer identity and the logical write clock, and it exposes the
/// operations a board UI needs:
///
/// * create a card, rename it, move it between columns, tag / untag it,
///   delete it;
/// * render the stable user view;
/// * export an exchangeable snapshot, save / restore a local recovery record;
/// * receive a remote snapshot and merge it with the local state.
///
/// ## Identity and clocks
///
/// The identity is injected (`ReplicaIdentity`), which makes tests
/// deterministic and lets a host choose a random id for a new device.  Two
/// replicas must use different writers; card ids and LWW tie-breaks rely on
/// it.
///
/// Every local write takes the next logical time (`max(local clock, document
/// clock hint) + 1`), so:
/// * a restarting replica resumes its persisted clock and never reuses a
///   time — or a card id, which embeds the time;
/// * receiving a remote snapshot with a later time raises the hint, and the
///   next local write is strictly later than the remote one.
///
/// Restoring a *local record* resumes both the document and the identity.
/// Importing an *exchangeable snapshot* into a fresh session with a new
/// identity keeps that new identity, so a copied data directory cannot produce
/// two writers with the same id.
pub struct ReplicaIdentity {
  writer : String
  clock : Int64
}

///|
pub fn ReplicaIdentity::new(writer : String, clock : Int64) -> ReplicaIdentity {
  ReplicaIdentity::{ writer: writer, clock: clock }
}

///|
pub fn ReplicaIdentity::writer(self : ReplicaIdentity) -> String {
  self.writer
}

///|
pub fn ReplicaIdentity::clock(self : ReplicaIdentity) -> Int64 {
  self.clock
}

///|
pub enum ReceiveResult {
  Merged
  Rejected(SnapshotError)
}

///|
pub fn ReceiveResult::is_ok(self : ReceiveResult) -> Bool {
  match self {
    ReceiveResult::Merged => true
    ReceiveResult::Rejected(_) => false
  }
}

///|
pub fn ReceiveResult::error_message(self : ReceiveResult) -> String {
  match self {
    ReceiveResult::Merged => ""
    ReceiveResult::Rejected(e) => e.message()
  }
}

///|
pub struct Session {
  mut board : Board
  writer : String
  mut clock : Int64
  mut history : Array[Change]
  seen : Map[String, Int64]
  mut reset_dropped : Int
  // The highest own sequence number known to have left `history`: the log is
  // complete above it.  See `Session::raise_history_floor` in sync.mbt.
  priv mut history_floor : Int64
  // Own sequence numbers up to this one may be missing from `history`: a
  // session restored from its record alone has its board but not its log
  // (G05).  The empty log already forces the full-snapshot fallback; this
  // keeps forcing it when a reset, a compaction or a trim later raises the
  // floor into the lost range.  Importing the stored log clears it.
  priv mut lost_through : Int64
  // True while this session is recovering from an old backup or saturated
  // clock under a new writer identity (G07-1/2/3/6, RFC §9 D1/D4/D8): local
  // writes, compaction and outgoing sync replies are refused until the host
  // completes full merges and calls `finish_recovery()`.
  priv mut recovering : Bool
}

///|
pub fn Session::start(board : Board, identity : ReplicaIdentity) -> Session {
  let hint = board.clock_hint
  let clock = if identity.clock > hint {
    identity.clock
  } else {
    hint
  }
  Session::{
    board: board,
    writer: identity.writer,
    clock: clock,
    history: [],
    seen: Map([]),
    reset_dropped: 0,
    history_floor: 0L,
    lost_through: 0L,
    recovering: false,
  }
}

///|
/// Restores a session from a local recovery record, keeping both the document
/// and the writer progress.
pub fn Session::restore(record : LocalRecord) -> Session {
  let session = Session::start(
    record.board,
    ReplicaIdentity::new(record.writer, record.clock),
  )
  // The saved board already contains every local change up to the saved
  // clock, so this is a safe progress watermark even though the change log
  // itself is not persisted.
  session.seen.set(record.writer, record.clock)
  session.lost_through = record.clock
  session
}

///|
fn start_recovery_session(
  board : Board,
  old_writer : String,
  old_clock : Int64,
  new_writer : String,
) -> Result[Session, String] {
  if new_writer == "" {
    return Err("recovery requires a non-empty new writer identity")
  }
  if new_writer == old_writer {
    return Err(
      "recovery requires a new writer identity distinct from " + old_writer,
    )
  }
  if board.known_writers().contains(new_writer) {
    return Err(
      "recovery writer " + new_writer +
      " is already present in the board; choose a fresh writer identity",
    )
  }
  let actual_max = board.max_recorded_time()
  if actual_max == INT64_MAX {
    return Err(
      "board already contains timestamps at Int64 max; start a new document to continue writing",
    )
  }
  let (next_board, start_clock) = if old_clock == INT64_MAX ||
    board.clock_hint == INT64_MAX {
    (board.with_clock_hint(actual_max), actual_max)
  } else {
    let base = if old_clock > board.clock_hint {
      old_clock
    } else {
      board.clock_hint
    }
    (board, base)
  }
  let session = Session::start(
    next_board,
    ReplicaIdentity::new(new_writer, start_clock),
  )
  session.recovering = true
  Ok(session)
}

///|
/// Restores an old local recovery record under a fresh writer identity and
/// enters recovery mode (G07-1 / D1, G07-2 / D4, G07-3 / D8, G07-6).
///
/// Unlike `Session::restore` (normal restart keeping the same identity), this
/// assigns `new_writer`, starts with empty `seen` so pull requests trigger
/// `no-progress` full-snapshot merges from peers, blocks local writes and
/// refuses outgoing sync replies until the host calls `finish_recovery()`.
pub fn Session::restore_as_recovery(
  record : LocalRecord,
  new_writer : String,
) -> Result[Session, String] {
  start_recovery_session(record.board, record.writer, record.clock, new_writer)
}

///|
/// Transitions an existing session (for example one whose logical clock was
/// saturated at `Int64` max by a peer reply, G07-6) to a fresh writer
/// identity in recovery mode.  Shares the same safety rules as
/// `Session::restore_as_recovery`.
pub fn Session::recover_with_new_writer(
  self : Session,
  new_writer : String,
) -> Result[Session, String] {
  start_recovery_session(self.board, self.writer, self.clock, new_writer)
}

///|
/// True while this session is in recovery mode (writes, compaction and
/// outgoing sync replies are blocked until `finish_recovery()`).
pub fn Session::is_recovering(self : Session) -> Bool {
  self.recovering
}

///|
/// Exits recovery mode after the host has completed full merges with peers
/// that may hold operations from the previous identity (G07-2 / D4).
pub fn Session::finish_recovery(self : Session) -> Unit {
  self.recovering = false
}

///|
pub fn Session::writer(self : Session) -> String {
  self.writer
}

///|
pub fn Session::clock(self : Session) -> Int64 {
  self.clock
}

///|
pub fn Session::board(self : Session) -> Board {
  self.board
}

///|
/// The largest time an `Int64` can hold.
const INT64_MAX : Int64 = 9223372036854775807L

///|
/// Why a write did not happen (`Session::try_create_card` and the other
/// `try_` writes).  A refusal leaves the session exactly as it was.
#derive(Eq, Debug)
pub(all) enum WriteRefusal {
  /// The logical clock is at the largest time an `Int64` can hold, so no
  /// later time exists for this writer.  The session still reads and exports.
  /// Nothing here resets the clock, changes the writer or discards data: a
  /// host decides what to do with a writer that has run out of times.
  ClockExhausted
  /// The logical clock is negative: the session was assembled from a board
  /// or an identity that carries a negative time.  No persisted format can
  /// hold one any more, so this is a programming error rather than stored
  /// data.
  ClockInvalid
  /// This writer's tag counter is at the largest `Int64`: one more tag would
  /// need a dot number that does not exist.
  CounterExhausted
  /// No card has this id.
  MissingCard
  /// The card is deleted; a deleted card does not come back.
  DeletedCard
  /// The session is recovering from an old backup or saturated clock under a
  /// new writer identity; writes are blocked until full merges complete and
  /// `finish_recovery()` is called (G07-2 / RFC §9 D4).
  Recovering
}

///|
/// The refusal in words, for a log or a status line.
pub fn WriteRefusal::message(self : WriteRefusal) -> String {
  match self {
    ClockExhausted =>
      "clock exhausted: the logical clock is at the largest Int64 and this writer has no later time"
    ClockInvalid => "clock invalid: the logical clock is negative"
    CounterExhausted =>
      "tag counter exhausted: this writer's tag counter is at the largest Int64"
    MissingCard => "no such card"
    DeletedCard => "the card is deleted"
    Recovering =>
      "session is recovering: complete full merges and call finish_recovery before writing or serving state"
  }
}

///|
/// Reserves the next logical write time and records it in the document's
/// clock hint, or says why none can be reserved: the clock is at the
/// largest `Int64` (`ClockExhausted`) or negative (`ClockInvalid`).  The
/// clock and the hint move only on success (G04-C).
fn Session::reserve_time(self : Session) -> Result[Int64, WriteRefusal] {
  let hint = self.board.clock_hint
  let base = if self.clock > hint {
    self.clock
  } else {
    hint
  }
  if base < 0L {
    return Err(WriteRefusal::ClockInvalid)
  }
  if base == INT64_MAX {
    return Err(WriteRefusal::ClockExhausted)
  }
  let next = base + 1L
  self.clock = next
  self.board = self.board.with_clock_hint(next)
  Ok(next)
}

///|
fn Session::record_card(self : Session, id : String, seq : Int64) -> Unit {
  match self.board.card(id) {
    Some(card) => {
      self.remember_local(id, seq, Some(card))
    }
    None => ()
  }
}

///|
fn Session::record_delete(self : Session, id : String, seq : Int64) -> Unit {
  self.remember_local(id, seq, None)
}

///|
/// Creates a card and returns its stable id (`writer@time`).  When no time
/// can be reserved the id is empty and nothing changed; `try_create_card`
/// says why (G04-C).
pub fn Session::create_card(self : Session, title : String, column : String) -> String {
  match self.try_create_card(title, column) {
    Ok(id) => id
    Err(_) => ""
  }
}

///|
/// Creates a card and returns its stable id (`writer@time`), or the reason
/// no card was created.  A refusal leaves the session exactly as it was.
pub fn Session::try_create_card(
  self : Session,
  title : String,
  column : String,
) -> Result[String, WriteRefusal] {
  if self.recovering {
    return Err(WriteRefusal::Recovering)
  }
  let time = match self.reserve_time() {
    Ok(t) => t
    Err(refusal) => return Err(refusal)
  }
  let id = self.writer + "@" + "\{time}"
  let card = Card::new(title, column, time, self.writer)
  self.board = self.board.with_card(id, card)
  self.record_card(id, time)
  Ok(id)
}

///|
/// Renames a card; false when the card is missing or deleted, or when no
/// time can be reserved (`try_rename_card` says which).
pub fn Session::rename_card(self : Session, id : String, title : String) -> Bool {
  self.try_rename_card(id, title) is Ok(_)
}

///|
/// Renames a card, or says why it was not renamed.  A refusal leaves the
/// session exactly as it was.
pub fn Session::try_rename_card(
  self : Session,
  id : String,
  title : String,
) -> Result[Unit, WriteRefusal] {
  if self.recovering {
    return Err(WriteRefusal::Recovering)
  }
  if self.board.is_deleted(id) {
    return Err(WriteRefusal::DeletedCard)
  }
  match self.board.card(id) {
    Some(card) => {
      let time = match self.reserve_time() {
        Ok(t) => t
        Err(refusal) => return Err(refusal)
      }
      self.board = self.board.with_card(id, card.with_title(title, time, self.writer))
      self.record_card(id, time)
      Ok(())
    }
    None => Err(WriteRefusal::MissingCard)
  }
}

///|
/// Moves a card to another column; false when the card is missing or
/// deleted, or when no time can be reserved.
pub fn Session::move_card(self : Session, id : String, column : String) -> Bool {
  self.try_move_card(id, column) is Ok(_)
}

///|
/// Moves a card to another column, or says why it was not moved.  A refusal
/// leaves the session exactly as it was.
pub fn Session::try_move_card(
  self : Session,
  id : String,
  column : String,
) -> Result[Unit, WriteRefusal] {
  if self.recovering {
    return Err(WriteRefusal::Recovering)
  }
  if self.board.is_deleted(id) {
    return Err(WriteRefusal::DeletedCard)
  }
  match self.board.card(id) {
    Some(card) => {
      let time = match self.reserve_time() {
        Ok(t) => t
        Err(refusal) => return Err(refusal)
      }
      self.board = self.board.with_card(id, card.with_column(column, time, self.writer))
      self.record_card(id, time)
      Ok(())
    }
    None => Err(WriteRefusal::MissingCard)
  }
}

///|
/// Adds a tag; false when the card is missing or deleted, when no time can
/// be reserved, or when this writer's tag counter is at the largest `Int64`.
pub fn Session::add_tag(self : Session, id : String, tag : String) -> Bool {
  self.try_add_tag(id, tag) is Ok(_)
}

///|
/// Adds a tag, or says why it was not added.  A tag dot is numbered by this
/// writer's tag counter, so that counter is checked before a time is
/// reserved.  A refusal leaves the session exactly as it was.
pub fn Session::try_add_tag(
  self : Session,
  id : String,
  tag : String,
) -> Result[Unit, WriteRefusal] {
  if self.recovering {
    return Err(WriteRefusal::Recovering)
  }
  if self.board.is_deleted(id) {
    return Err(WriteRefusal::DeletedCard)
  }
  match self.board.card(id) {
    Some(card) => {
      match card.tags.counters.get(self.writer) {
        Some(counter) => if counter == INT64_MAX {
          return Err(WriteRefusal::CounterExhausted)
        }
        None => ()
      }
      let time = match self.reserve_time() {
        Ok(t) => t
        Err(refusal) => return Err(refusal)
      }
      self.board = self.board.with_card(id, card.with_tag_added(self.writer, tag))
      self.record_card(id, time)
      Ok(())
    }
    None => Err(WriteRefusal::MissingCard)
  }
}

///|
/// Removes a tag; false when the card is missing or deleted, or when no
/// time can be reserved.
pub fn Session::remove_tag(self : Session, id : String, tag : String) -> Bool {
  self.try_remove_tag(id, tag) is Ok(_)
}

///|
/// Removes a tag, or says why it was not removed.  A refusal leaves the
/// session exactly as it was.
pub fn Session::try_remove_tag(
  self : Session,
  id : String,
  tag : String,
) -> Result[Unit, WriteRefusal] {
  if self.recovering {
    return Err(WriteRefusal::Recovering)
  }
  if self.board.is_deleted(id) {
    return Err(WriteRefusal::DeletedCard)
  }
  match self.board.card(id) {
    Some(card) => {
      let time = match self.reserve_time() {
        Ok(t) => t
        Err(refusal) => return Err(refusal)
      }
      self.board = self.board.with_card(id, card.with_tag_removed(tag))
      self.record_card(id, time)
      Ok(())
    }
    None => Err(WriteRefusal::MissingCard)
  }
}

///|
/// Permanently hides a card.  The tombstone is part of the merged state, so
/// later merges cannot bring the card back.  False when the card is missing
/// or when no time can be reserved; an already deleted card stays deleted.
pub fn Session::delete_card(self : Session, id : String) -> Bool {
  self.try_delete_card(id) is Ok(_)
}

///|
/// Permanently hides a card, or says why it was not deleted.  Deleting a
/// card that is already deleted is not a refusal: nothing needs to happen.  A
/// refusal leaves the session exactly as it was.
pub fn Session::try_delete_card(
  self : Session,
  id : String,
) -> Result[Unit, WriteRefusal] {
  if self.recovering {
    return Err(WriteRefusal::Recovering)
  }
  if self.board.is_deleted(id) {
    return Ok(())
  }
  match self.board.card(id) {
    Some(_) => {
      let time = match self.reserve_time() {
        Ok(t) => t
        Err(refusal) => return Err(refusal)
      }
      self.board = self.board.with_deleted_by(id, self.writer, time)
      self.record_delete(id, time)
      Ok(())
    }
    None => Err(WriteRefusal::MissingCard)
  }
}

///|
/// What one compaction reclaimed.
pub struct CompactReport {
  tombstones : Int
  log_entries : Int
}

///|
pub fn CompactReport::tombstones(self : CompactReport) -> Int {
  self.tombstones
}

///|
pub fn CompactReport::log_entries(self : CompactReport) -> Int {
  self.log_entries
}

///|
pub enum CompactResult {
  Compacted(CompactReport)
  Refused(String)
}

///|
pub fn CompactResult::is_ok(self : CompactResult) -> Bool {
  match self {
    CompactResult::Compacted(_) => true
    CompactResult::Refused(_) => false
  }
}

///|
pub fn CompactResult::report(self : CompactResult) -> CompactReport? {
  match self {
    CompactResult::Compacted(report) => Some(report)
    CompactResult::Refused(_) => None
  }
}

///|
pub fn CompactResult::refusal_reason(self : CompactResult) -> String {
  match self {
    CompactResult::Compacted(_) => ""
    CompactResult::Refused(reason) => reason
  }
}

///|
/// Compacts the retained change log and the tombstones up to a certified
/// barrier (S3-1 RFC §4, S3-2).  `barrier[writer]` certifies that every
/// current and future replica has applied `writer`'s operations up to that
/// sequence number; the host owns that certification, the engine only
/// checks the local precondition (this replica must itself be past every
/// barrier entry, otherwise the barrier is refused and nothing changes).
///
/// The own change log is trimmed to entries with `seq > barrier[self]`
/// (peers below that floor get the existing `fallback 1` full snapshot);
/// tombstones `(writer, seq)` with `barrier[writer] >= seq` are reclaimed
/// together with the hidden card data.
pub fn Session::compact(self : Session, barrier : Map[String, Int64]) -> CompactResult {
  if self.recovering {
    return CompactResult::Refused(
      "session is recovering: finish recovery before compacting",
    )
  }
  for (writer, seq) in barrier.iter() {
    // A negative entry would be written into the v2 snapshot, where no
    // reader accepts it (G04-C): refuse it before anything changes.
    if seq < 0L {
      return CompactResult::Refused(
        "compaction barrier must not be negative for " + writer,
      )
    }
    if self.synced_through_value(writer) < seq {
      return CompactResult::Refused(
        "compaction barrier not satisfied for " + writer + ": " + "\{seq}" +
        " > local progress " + "\{self.synced_through_value(writer)}",
      )
    }
  }
  let own_floor = match barrier.get(self.writer) {
    Some(v) => v
    None => 0L
  }
  let kept = []
  for change in self.history.iter() {
    if change.seq > own_floor {
      kept.push(change)
    }
  }
  let dropped_log = self.history.length() - kept.length()
  self.history = kept
  self.raise_history_floor(own_floor)
  let (board, reclaimed) = self.board.reclaim_tombstones(barrier)
  self.board = board.with_compact_barrier(barrier)
  CompactResult::Compacted(CompactReport::{ tombstones: reclaimed, log_entries: dropped_log })
}

///|
/// The exchangeable snapshot in v2 format: carries the compaction barrier
/// and tombstone writers, so a receiving replica can detect regression
/// (S3-1 RFC §8.1).
pub fn Session::export_snapshot_v2(self : Session) -> String {
  self.board.encode_snapshot_v2()
}

///|
pub fn Session::view(self : Session) -> BoardView {
  self.board.view()
}

///|
pub fn Session::export_snapshot(self : Session) -> String {
  self.board.encode_snapshot()
}

///|
/// Exports an exchangeable v1 snapshot only when the session is not in
/// recovery mode (G07-3 / RFC §9 D8).
pub fn Session::try_export_snapshot(
  self : Session,
) -> Result[String, WriteRefusal] {
  if self.recovering {
    return Err(WriteRefusal::Recovering)
  }
  Ok(self.board.encode_snapshot())
}

///|
/// Exports an exchangeable v2 snapshot only when the session is not in
/// recovery mode (G07-3 / RFC §9 D8).
pub fn Session::try_export_snapshot_v2(
  self : Session,
) -> Result[String, WriteRefusal] {
  if self.recovering {
    return Err(WriteRefusal::Recovering)
  }
  Ok(self.board.encode_snapshot_v2())
}

///|
pub fn Session::save_local(self : Session) -> String {
  encode_local(self.board, self.writer, self.clock)
}

///|
/// Merges a full remote board.  Documents with different ids are never
/// merged; that is reported as `WrongDocument`.  A remote board carrying a
/// compaction barrier this replica has not reached means regression: the
/// session resets per S3-1 RFC §5.2 before merging (delete wins, §5.3).
pub fn Session::merge_board(self : Session, remote : Board) -> ReceiveResult {
  if remote.doc_id != self.board.doc_id {
    return ReceiveResult::Rejected(SnapshotError::WrongDocument(remote.doc_id))
  }
  let watch = self.watch_reacquired([remote])
  let barrier = remote.compact_barrier()
  if !self.is_past_barrier(barrier) {
    self.reset_for_barrier(barrier, remote)
    self.note_reacquired(watch)
    return ReceiveResult::Merged
  }
  self.board = Board::merge(self.board, remote)
  let hint = self.board.clock_hint
  if hint > self.clock {
    self.clock = hint
  }
  self.note_reacquired(watch)
  ReceiveResult::Merged
}

///|
/// True when this replica has applied every operation the barrier covers
/// (S3-1 RFC §5.1).  An empty barrier is trivially satisfied.
fn Session::is_past_barrier(self : Session, barrier : Map[String, Int64]) -> Bool {
  for (writer, seq) in barrier.iter() {
    if self.synced_through_value(writer) < seq {
      return false
    }
  }
  true
}

///|
/// Number of own post-barrier edits a regression reset dropped because they
/// touched cards the compacted world no longer shows (S3-1 RFC §5.3, delete
/// wins).  Cumulative across resets.
pub fn Session::reset_dropped_edits(self : Session) -> Int {
  self.reset_dropped
}

///|
/// The regression reset (S3-1 RFC §5.2/§5.3): `barrier` is certified, but
/// this replica has not applied everything it covers.  Effects the barrier
/// covers are dropped — they exist in `snapshot` — and post-barrier effects
/// are kept and merged with the snapshot; progress advances to the barrier
/// and the own change log is trimmed to post-barrier entries.  Own
/// post-barrier field edits on cards the snapshot no longer shows are
/// dropped (delete wins) and counted.
fn Session::reset_for_barrier(
  self : Session,
  barrier : Map[String, Int64],
  snapshot : Board,
) -> Unit {
  let (filtered, dropped_ids) = self.board.filtered_for_barrier(barrier, snapshot)
  let own_floor = match barrier.get(self.writer) {
    Some(v) => v
    None => 0L
  }
  let mut dropped_edits = 0
  for change in self.history.iter() {
    if change.seq > own_floor && dropped_ids.contains(change.card_id) {
      match change.card {
        Some(_) => dropped_edits = dropped_edits + 1
        None => ()
      }
    }
  }
  self.reset_dropped = self.reset_dropped + dropped_edits
  let kept = []
  for change in self.history.iter() {
    if change.seq > own_floor {
      kept.push(change)
    }
  }
  self.history = kept
  self.raise_history_floor(own_floor)
  self.board = Board::merge(filtered, snapshot)
  for (writer, seq) in barrier.iter() {
    self.advance_seen(writer, seq)
  }
}

///|
/// Decodes and merges an exchangeable snapshot.  A failed decode leaves the
/// local document untouched.
pub fn Session::receive_snapshot(self : Session, text : String) -> ReceiveResult {
  match decode_snapshot_for(text, self.board.doc_id) {
    SnapshotResult::Decoded(remote) => self.merge_board(remote)
    SnapshotResult::Failed(e) => ReceiveResult::Rejected(e)
  }
}
