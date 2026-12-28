///|
/// # Snapshot and local-record formats (v1)
///
/// Two different artifacts are defined here on purpose:
///
/// * an **exchangeable document snapshot** (`Board::encode_snapshot`), which
///   contains only replicated document state and can be sent to another
///   replica or imported on a new device;
/// * a **local recovery record** (`encode_local`), which additionally stores
///   the local writer identity and its write clock.  Copying this record to a
///   new device would copy the identity, so it is explicitly *not* the format
///   to share.
///
/// Both are line oriented, versioned and deterministic.  Fields are
/// percent-encoded for the structural characters, so values may contain
/// spaces, tabs, newlines, `;`, `=`, `|`, `,` or `%` without breaking the
/// format.

const SNAPSHOT_HEADER : String = "moonbit-crdt-board-snapshot"

///|
const SNAPSHOT_VERSION : String = "1"

///|
const LOCAL_HEADER : String = "moonbit-crdt-board-local"

///|
pub enum SnapshotError {
  NotSnapshot
  UnknownVersion(String)
  Truncated
  WrongDocument(String)
  NotLocalRecord
}

///|
pub fn SnapshotError::message(self : SnapshotError) -> String {
  match self {
    SnapshotError::NotSnapshot => "not a board snapshot"
    SnapshotError::UnknownVersion(v) => "unknown snapshot version: " + v
    SnapshotError::Truncated => "snapshot is truncated or malformed"
    SnapshotError::WrongDocument(doc) => "snapshot belongs to another document: " + doc
    SnapshotError::NotLocalRecord => "not a local recovery record"
  }
}

///|
pub enum SnapshotResult {
  Decoded(Board)
  Failed(SnapshotError)
}

///|
pub enum LocalResult {
  Restored(LocalRecord)
  LocalFailed(SnapshotError)
}

///|
pub fn SnapshotResult::board(self : SnapshotResult) -> Board? {
  match self {
    SnapshotResult::Decoded(board) => Some(board)
    SnapshotResult::Failed(_) => None
  }
}

///|
pub fn SnapshotResult::error_message(self : SnapshotResult) -> String {
  match self {
    SnapshotResult::Decoded(_) => ""
    SnapshotResult::Failed(e) => e.message()
  }
}

///|
pub fn SnapshotResult::is_failed(self : SnapshotResult) -> Bool {
  match self {
    SnapshotResult::Decoded(_) => false
    SnapshotResult::Failed(_) => true
  }
}

///|
pub fn LocalResult::record(self : LocalResult) -> LocalRecord? {
  match self {
    LocalResult::Restored(record) => Some(record)
    LocalResult::LocalFailed(_) => None
  }
}

///|
pub fn LocalResult::error_message(self : LocalResult) -> String {
  match self {
    LocalResult::Restored(_) => ""
    LocalResult::LocalFailed(e) => e.message()
  }
}

///|
/// The result of decoding a local recovery record.
pub struct LocalRecord {
  writer : String
  clock : Int64
  board : Board
}

///|
pub fn LocalRecord::writer(self : LocalRecord) -> String {
  self.writer
}

///|
pub fn LocalRecord::clock(self : LocalRecord) -> Int64 {
  self.clock
}

///|
pub fn LocalRecord::board(self : LocalRecord) -> Board {
  self.board
}

///|
fn hex_digit(ch : Char) -> Int32? {
  let v = ch.to_int()
  if v >= 48 && v <= 57 {
    Some(v - 48)
  } else if v >= 65 && v <= 70 {
    Some(v - 55)
  } else if v >= 97 && v <= 102 {
    Some(v - 87)
  } else {
    None
  }
}

///|
fn escape_char(ch : Char) -> String {
  if ch == '%' {
    "%25"
  } else if ch == ' ' {
    "%20"
  } else if ch == '\t' {
    "%09"
  } else if ch == '\n' {
    "%0A"
  } else if ch == '\r' {
    "%0D"
  } else if ch == ';' {
    "%3B"
  } else if ch == '=' {
    "%3D"
  } else if ch == '|' {
    "%7C"
  } else if ch == ',' {
    "%2C"
  } else {
    ch.to_string()
  }
}

///|
/// Percent-encodes every character that is structural in the snapshot and
/// local-record formats.  Unescaped `%` is encoded first, so decoding is
/// unambiguous.
pub fn escape_field(s : String) -> String {
  let buf = StringBuilder(capacity=s.length() + 8)
  for ch in s.iter() {
    buf.write_string(escape_char(ch))
  }
  buf.to_string()
}

///|
/// Inverse of `escape_field`.  Only the characters that `escape_field` can
/// produce are accepted; any other escape makes the input malformed.
pub fn unescape_field(s : String) -> String? {
  let chars = []
  for ch in s.iter() {
    chars.push(ch)
  }
  let buf = StringBuilder(capacity=chars.length() + 1)
  let mut i = 0
  while i < chars.length() {
    let ch = chars[i]
    if ch == '%' {
      if i + 2 >= chars.length() {
        return None
      }
      let hi = match hex_digit(chars[i + 1]) {
        Some(v) => v
        None => return None
      }
      let lo = match hex_digit(chars[i + 2]) {
        Some(v) => v
        None => return None
      }
      let code = hi * 16 + lo
      if code == 37 {
        buf.write_char('%')
      } else if code == 32 {
        buf.write_char(' ')
      } else if code == 9 {
        buf.write_char('\t')
      } else if code == 10 {
        buf.write_char('\n')
      } else if code == 13 {
        buf.write_char('\r')
      } else if code == 59 {
        buf.write_char(';')
      } else if code == 61 {
        buf.write_char('=')
      } else if code == 124 {
        buf.write_char('|')
      } else if code == 44 {
        buf.write_char(',')
      } else {
        return None
      }
      i = i + 3
    } else {
      buf.write_char(ch)
      i = i + 1
    }
  }
  Some(buf.to_string())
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
/// anything else: a minus sign, a value beyond `9223372036854775807`, another
/// character or an empty text.  Until G04-C the digits accumulated with
/// wrap-around, so 2^63 read as the negative minimum and 2^64 + 1 as 1.
/// Every number in the snapshot, local-record, change-log and sync formats
/// is a time, a sequence number or a count, so one strict parser covers them
/// all and each caller reports the malformed text through its own error.
fn parse_i64(s : String) -> Int64? {
  let units = s.code_units()
  if units.length() == 0 {
    return None
  }
  let mut i = 0
  let mut value = 0L
  while i < units.length() {
    let d = units[i]
    if d < 48 || d > 57 {
      return None
    }
    // `value * 10 + digit` must stay within Int64: refuse the digit that
    // would carry past the maximum instead of letting it wrap.
    if value > (9223372036854775807L - (d.to_int64() - 48L)) / 10L {
      return None
    }
    value = value * 10L + (d.to_int64() - 48L)
    i = i + 1
  }
  Some(value)
}

///|
fn join_from(lines : Array[String], start : Int, sep : String) -> String {
  let buf = StringBuilder()
  let mut first = true
  let mut i = start
  while i < lines.length() {
    if first {
      first = false
    } else {
      buf.write_string(sep)
    }
    buf.write_string(lines[i])
    i = i + 1
  }
  buf.to_string()
}

///|
fn snapshot_lines_of(text : String) -> Array[String] {
  let lines = []
  for line in text.split("\n").iter() {
    lines.push(line.to_owned())
  }
  lines
}

///|
fn emit_card(lines : Array[String], id : String, card : Card) -> Unit {
  lines.push("card " + escape_field(id))
  match card.title.entries.get("title") {
    Some(ts) => lines.push(
      "title " + "\{ts.0}" + " " + "\{ts.1}" + " " + escape_field(ts.2) + " " +
      escape_field(ts.3),
    )
    None => ()
  }
  match card.column.entries.get("column") {
    Some(ts) => lines.push(
      "column " + "\{ts.0}" + " " + "\{ts.1}" + " " + escape_field(ts.2) + " " +
      escape_field(ts.3),
    )
    None => ()
  }
  let elems = []
  for (elem, _) in card.tags.elems.iter() {
    elems.push(elem)
  }
  for elem in sort_strings(elems).iter() {
    let dots = match card.tags.elems.get(elem) {
      Some(d) => d
      None => []
    }
    if dots.length() > 0 {
      let parts = ["taglive", escape_field(elem)]
      for dot in sort_strings(dots).iter() {
        parts.push(escape_field(dot))
      }
      lines.push(join_with(parts, " "))
    }
  }
  let dead_elems = []
  for (elem, _) in card.tags.tombstones.iter() {
    dead_elems.push(elem)
  }
  for elem in sort_strings(dead_elems).iter() {
    let dots = match card.tags.tombstones.get(elem) {
      Some(d) => d
      None => []
    }
    if dots.length() > 0 {
      let parts = ["tagdead", escape_field(elem)]
      for dot in sort_strings(dots).iter() {
        parts.push(escape_field(dot))
      }
      lines.push(join_with(parts, " "))
    }
  }
  let replicas = []
  for (replica, _) in card.tags.counters.iter() {
    replicas.push(replica)
  }
  for replica in sort_strings(replicas).iter() {
    let n = match card.tags.counters.get(replica) {
      Some(v) => v
      None => 0L
    }
    lines.push("tagcount " + escape_field(replica) + " " + "\{n}")
  }
}

///|
/// Encodes the exchangeable document snapshot.  The output is deterministic:
/// cards, deleted ids, live elements, tombstones, dots and counters are all
/// emitted in sorted order.
pub fn Board::encode_snapshot(self : Board) -> String {
  let lines = []
  lines.push(SNAPSHOT_HEADER)
  lines.push("version " + SNAPSHOT_VERSION)
  lines.push("doc " + escape_field(self.doc_id))
  lines.push("clock " + "\{self.clock_hint}")
  let deleted_ids = []
  for (id, _) in self.deleted.iter() {
    deleted_ids.push(id)
  }
  for id in sort_strings(deleted_ids).iter() {
    lines.push("del " + escape_field(id))
  }
  let card_ids = []
  for (id, _) in self.cards.iter() {
    card_ids.push(id)
  }
  for id in sort_strings(card_ids).iter() {
    match self.cards.get(id) {
      Some(card) => emit_card(lines, id, card)
      None => ()
    }
  }
  lines.push("end")
  join_with(lines, "\n") + "\n"
}

///|
/// The v2 exchangeable snapshot (S3-1 RFC §8.1): same content as v1 plus
/// the compaction barrier (`compact` lines) and tombstone writers and
/// sequence numbers (`del <id> <writer> <seq>`), so a receiving replica can
/// detect regression.  Tombstones without a known writer (v1 imports) are
/// emitted in the plain v1 `del <id>` form.
pub fn Board::encode_snapshot_v2(self : Board) -> String {
  let lines = []
  lines.push(SNAPSHOT_HEADER)
  lines.push("version 2")
  lines.push("doc " + escape_field(self.doc_id))
  lines.push("clock " + "\{self.clock_hint}")
  let barrier_writers = []
  for (writer, _) in self.compact.iter() {
    barrier_writers.push(writer)
  }
  for writer in sort_strings(barrier_writers).iter() {
    match self.compact.get(writer) {
      Some(seq) => lines.push("compact " + escape_field(writer) + " " + "\{seq}")
      None => ()
    }
  }
  let deleted_ids = []
  for (id, _) in self.deleted.iter() {
    deleted_ids.push(id)
  }
  for id in sort_strings(deleted_ids).iter() {
    match self.deleted.get(id) {
      Some(tomb) =>
        if tomb.writer != "" && tomb.seq > 0L {
          lines.push(
            "del " + escape_field(id) + " " + escape_field(tomb.writer) + " " + "\{tomb.seq}",
          )
        } else {
          lines.push("del " + escape_field(id))
        }
      None => ()
    }
  }
  let card_ids = []
  for (id, _) in self.cards.iter() {
    card_ids.push(id)
  }
  for id in sort_strings(card_ids).iter() {
    match self.cards.get(id) {
      Some(card) => emit_card(lines, id, card)
      None => ()
    }
  }
  lines.push("end")
  join_with(lines, "\n") + "\n"
}

///|
/// Decodes an exchangeable document snapshot.  Unknown versions, truncated
/// input and malformed fields are reported as errors; the function never
/// mutates existing state.
pub fn decode_snapshot(text : String) -> SnapshotResult {
  let lines = snapshot_lines_of(text)
  if lines.length() < 2 {
    return SnapshotResult::Failed(SnapshotError::Truncated)
  }
  if lines[0] != SNAPSHOT_HEADER {
    return SnapshotResult::Failed(SnapshotError::NotSnapshot)
  }
  let version_fields = split_fields(lines[1])
  if version_fields.length() != 2 || version_fields[0] != "version" {
    return SnapshotResult::Failed(SnapshotError::Truncated)
  }
  if version_fields[1] != "1" && version_fields[1] != "2" {
    return SnapshotResult::Failed(SnapshotError::UnknownVersion(version_fields[1]))
  }
  let v2 = version_fields[1] == "2"
  if lines.length() < 4 {
    return SnapshotResult::Failed(SnapshotError::Truncated)
  }
  let doc_fields = split_fields(lines[2])
  if doc_fields.length() != 2 || doc_fields[0] != "doc" {
    return SnapshotResult::Failed(SnapshotError::Truncated)
  }
  let doc_id = match unescape_field(doc_fields[1]) {
    Some(v) => v
    None => return SnapshotResult::Failed(SnapshotError::Truncated)
  }
  let clock_fields = split_fields(lines[3])
  if clock_fields.length() != 2 || clock_fields[0] != "clock" {
    return SnapshotResult::Failed(SnapshotError::Truncated)
  }
  let clock_hint = match parse_i64(clock_fields[1]) {
    Some(v) => v
    None => return SnapshotResult::Failed(SnapshotError::Truncated)
  }
  let cards : Map[String, Card] = Map([])
  let deleted : Map[String, Tombstone] = Map([])
  let compact : Map[String, Int64] = Map([])
  let mut i = 4
  let mut saw_end = false
  while i < lines.length() {
    let line = lines[i]
    if line.length() == 0 {
      i = i + 1
      continue
    }
    if line == "end" {
      saw_end = true
      i = i + 1
      break
    }
    let fields = split_fields(line)
    if fields.length() == 0 {
      return SnapshotResult::Failed(SnapshotError::Truncated)
    }
    if fields[0] == "del" {
      if fields.length() != 2 && fields.length() != 4 {
        return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      if fields.length() == 4 && !v2 {
        return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let id = match unescape_field(fields[1]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      if fields.length() == 4 {
        let writer = match unescape_field(fields[2]) {
          Some(v) => v
          None => return SnapshotResult::Failed(SnapshotError::Truncated)
        }
        let seq = match parse_i64(fields[3]) {
          Some(v) => v
          None => return SnapshotResult::Failed(SnapshotError::Truncated)
        }
        deleted.set(id, Tombstone::new(writer, seq))
      } else {
        deleted.set(id, Tombstone::new("", 0L))
      }
      i = i + 1
    } else if fields[0] == "compact" {
      if !v2 || fields.length() != 3 {
        return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let writer = match unescape_field(fields[1]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let seq = match parse_i64(fields[2]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      match compact.get(writer) {
        Some(current) => if seq > current {
          compact.set(writer, seq)
        }
        None => compact.set(writer, seq)
      }
      i = i + 1
    } else if fields[0] == "card" {
      if fields.length() != 2 {
        return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let id = match unescape_field(fields[1]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      i = i + 1
      if i >= lines.length() {
        return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let title_fields = split_fields(lines[i])
      if title_fields.length() != 5 || title_fields[0] != "title" {
        return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let tw = match parse_i64(title_fields[1]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let tc = match parse_i64(title_fields[2]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let tn = match unescape_field(title_fields[3]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let tv = match unescape_field(title_fields[4]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      i = i + 1
      if i >= lines.length() {
        return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let column_fields = split_fields(lines[i])
      if column_fields.length() != 5 || column_fields[0] != "column" {
        return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let cw = match parse_i64(column_fields[1]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let cc = match parse_i64(column_fields[2]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let cn = match unescape_field(column_fields[3]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      let cv = match unescape_field(column_fields[4]) {
        Some(v) => v
        None => return SnapshotResult::Failed(SnapshotError::Truncated)
      }
      i = i + 1
      let live : Array[(String, Array[String])] = []
      let dead : Array[(String, Array[String])] = []
      let counters : Array[(String, Int64)] = []
      while i < lines.length() {
        let tag_fields = split_fields(lines[i])
        if tag_fields.length() == 0 ||
          (tag_fields[0] != "taglive" && tag_fields[0] != "tagdead" &&
          tag_fields[0] != "tagcount") {
          break
        }
        if tag_fields[0] == "taglive" || tag_fields[0] == "tagdead" {
          if tag_fields.length() < 3 {
            return SnapshotResult::Failed(SnapshotError::Truncated)
          }
          let elem = match unescape_field(tag_fields[1]) {
            Some(v) => v
            None => return SnapshotResult::Failed(SnapshotError::Truncated)
          }
          let dots = []
          let mut j = 2
          while j < tag_fields.length() {
            match unescape_field(tag_fields[j]) {
              Some(v) => dots.push(v)
              None => return SnapshotResult::Failed(SnapshotError::Truncated)
            }
            j = j + 1
          }
          if tag_fields[0] == "taglive" {
            live.push((elem, dots))
          } else {
            dead.push((elem, dots))
          }
        } else {
          if tag_fields.length() != 3 {
            return SnapshotResult::Failed(SnapshotError::Truncated)
          }
          let replica = match unescape_field(tag_fields[1]) {
            Some(v) => v
            None => return SnapshotResult::Failed(SnapshotError::Truncated)
          }
          let n = match parse_i64(tag_fields[2]) {
            Some(v) => v
            None => return SnapshotResult::Failed(SnapshotError::Truncated)
          }
          counters.push((replica, n))
        }
        i = i + 1
      }
      let card = Card::{
        title: LWWRegister::{ entries: Map([("title", (tw, tc, tn, tv))]) },
        column: LWWRegister::{ entries: Map([("column", (cw, cc, cn, cv))]) },
        tags: ORSet::{ elems: Map(live), counters: Map(counters), tombstones: Map(dead) },
      }
      cards.set(id, card)
    } else {
      return SnapshotResult::Failed(SnapshotError::Truncated)
    }
  }
  if !saw_end {
    return SnapshotResult::Failed(SnapshotError::Truncated)
  }
  while i < lines.length() {
    if lines[i].length() != 0 {
      return SnapshotResult::Failed(SnapshotError::Truncated)
    }
    i = i + 1
  }
  SnapshotResult::Decoded(
    Board::from_parts(doc_id, clock_hint, cards, deleted, compact),
  )
}

///|
/// Decodes a snapshot and additionally checks that it belongs to
/// `expected_doc`.
pub fn decode_snapshot_for(text : String, expected_doc : String) -> SnapshotResult {
  match decode_snapshot(text) {
    SnapshotResult::Decoded(board) => if board.doc_id == expected_doc {
      SnapshotResult::Decoded(board)
    } else {
      SnapshotResult::Failed(SnapshotError::WrongDocument(board.doc_id))
    }
    SnapshotResult::Failed(e) => SnapshotResult::Failed(e)
  }
}

///|
/// True when the board carries state a v1 record cannot express: a certified
/// compaction barrier or a tombstone with a known writer.
fn Board::has_compaction_state(self : Board) -> Bool {
  for (_, _) in self.compact.iter() {
    return true
  }
  for (_, tomb) in self.deleted.iter() {
    if tomb.writer != "" {
      return true
    }
  }
  false
}

///|
/// Encodes the local recovery record: the document snapshot plus the local
/// writer identity and its next-write clock.
///
/// A board without compaction state is written in the v1 format exactly as
/// before.  A board with compaction state is written as a v2 record (S3-1
/// RFC §8.3): the envelope carries `compact <writer> <seq>` lines and the
/// embedded snapshot is the v2 form, so the barrier and the tombstone
/// writers survive a restart.  Old readers reject v2 records with
/// `UnknownVersion` instead of silently dropping the barrier.
pub fn encode_local(board : Board, writer : String, clock : Int64) -> String {
  if !board.has_compaction_state() {
    let mut out = LOCAL_HEADER + "\n"
    out = out + "version " + SNAPSHOT_VERSION + "\n"
    out = out + "writer " + escape_field(writer) + "\n"
    out = out + "clock " + "\{clock}" + "\n"
    out = out + "snapshot\n"
    return out + board.encode_snapshot()
  }
  let mut out = LOCAL_HEADER + "\n"
  out = out + "version 2\n"
  out = out + "writer " + escape_field(writer) + "\n"
  out = out + "clock " + "\{clock}" + "\n"
  let barrier = board.compact_barrier()
  let writers = []
  for (w, _) in barrier.iter() {
    writers.push(w)
  }
  for w in sort_strings(writers).iter() {
    match barrier.get(w) {
      Some(seq) => out = out + "compact " + escape_field(w) + " " + "\{seq}" + "\n"
      None => ()
    }
  }
  out = out + "snapshot\n"
  out + board.encode_snapshot_v2()
}

///|
pub fn decode_local(text : String) -> LocalResult {
  let lines = snapshot_lines_of(text)
  if lines.length() < 6 {
    return LocalResult::LocalFailed(SnapshotError::Truncated)
  }
  if lines[0] != LOCAL_HEADER {
    return LocalResult::LocalFailed(SnapshotError::NotLocalRecord)
  }
  let version_fields = split_fields(lines[1])
  if version_fields.length() != 2 || version_fields[0] != "version" {
    return LocalResult::LocalFailed(SnapshotError::Truncated)
  }
  let v2 = version_fields[1] == "2"
  if !v2 && version_fields[1] != SNAPSHOT_VERSION {
    return LocalResult::LocalFailed(SnapshotError::UnknownVersion(version_fields[1]))
  }
  let writer_fields = split_fields(lines[2])
  if writer_fields.length() != 2 || writer_fields[0] != "writer" {
    return LocalResult::LocalFailed(SnapshotError::Truncated)
  }
  let writer = match unescape_field(writer_fields[1]) {
    Some(v) => v
    None => return LocalResult::LocalFailed(SnapshotError::Truncated)
  }
  let clock_fields = split_fields(lines[3])
  if clock_fields.length() != 2 || clock_fields[0] != "clock" {
    return LocalResult::LocalFailed(SnapshotError::Truncated)
  }
  let clock = match parse_i64(clock_fields[1]) {
    Some(v) => v
    None => return LocalResult::LocalFailed(SnapshotError::Truncated)
  }
  let mut snapshot_at = 4
  let barrier : Map[String, Int64] = Map([])
  if v2 {
    while snapshot_at < lines.length() {
      let fields = split_fields(lines[snapshot_at])
      if fields.length() == 3 && fields[0] == "compact" {
        let w = match unescape_field(fields[1]) {
          Some(v) => v
          None => return LocalResult::LocalFailed(SnapshotError::Truncated)
        }
        let seq = match parse_i64(fields[2]) {
          Some(v) => v
          None => return LocalResult::LocalFailed(SnapshotError::Truncated)
        }
        barrier.set(w, seq)
        snapshot_at = snapshot_at + 1
      } else {
        break
      }
    }
  }
  if snapshot_at >= lines.length() || lines[snapshot_at] != "snapshot" {
    return LocalResult::LocalFailed(SnapshotError::Truncated)
  }
  let embedded = join_from(lines, snapshot_at + 1, "\n")
  match decode_snapshot(embedded) {
    SnapshotResult::Decoded(board) => {
      let board = if v2 {
        board.with_compact_barrier(barrier)
      } else {
        board
      }
      LocalResult::Restored(LocalRecord::{ writer: writer, clock: clock, board: board })
    }
    SnapshotResult::Failed(e) => LocalResult::LocalFailed(e)
  }
}
