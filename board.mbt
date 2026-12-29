///|
/// # Offline board document
///
/// A board is a set of cards.  Each card has three independent CRDT fields so
/// that concurrent edits to different fields are both preserved:
///
/// * `title`  — LWW-Register keyed `"title"`  (one write wins per timestamp);
/// * `column` — LWW-Register keyed `"column"` (moving a card is a write);
/// * `tags`   — OR-Set of tag names (add-wins, observed-remove).
///
/// Card identity is the map key.  Deleting a card records the id in
/// `deleted`; that tombstone is monotonic (it is merged by union), so a stale
/// snapshot that still contains the card — or a late field update that arrives
/// after the deletion — can never make the card visible again.  Creating a
/// new card with the same title produces a new id, so it is unaffected.
///
/// The `clock_hint` is the greatest logical write time the document has seen.
/// A replica session raises its clock to this value before the next write, so
/// receiving a snapshot with a later time makes the next local write strictly
/// later.
///|
/// A deletion tombstone with the deleting writer and its sequence number
/// (S3-2).  The writer is needed for the compaction reclaim check
/// `barrier[writer] >= seq`; tombstones read from a v1 snapshot have no
/// writer and are never reclaimable.
pub struct Tombstone {
  writer : String
  seq : Int64
}

///|
pub fn Tombstone::new(writer : String, seq : Int64) -> Tombstone {
  Tombstone::{ writer: writer, seq: seq }
}

///|
pub fn Tombstone::writer(self : Tombstone) -> String {
  self.writer
}

///|
pub fn Tombstone::seq(self : Tombstone) -> Int64 {
  self.seq
}

///|
/// Keeps the tombstone that is easier to reclaim: a known writer beats an
/// unknown one, then the larger sequence number, then the lexically larger
/// writer (deterministic tie-break).
fn Tombstone::merge(a : Tombstone, b : Tombstone) -> Tombstone {
  if a.writer == "" {
    return b
  }
  if b.writer == "" {
    return a
  }
  if b.seq > a.seq {
    return b
  }
  if a.seq > b.seq {
    return a
  }
  if b.writer > a.writer {
    return b
  }
  a
}

///|
pub struct Card {
  title : LWWRegister
  column : LWWRegister
  tags : ORSet
}

///|
pub fn Card::new(title : String, column : String, wall : Int64, node : String) -> Card {
  Card::{
    title: LWWRegister::new().set(node, "title", title, wall, 0L),
    column: LWWRegister::new().set(node, "column", column, wall, 0L),
    tags: ORSet::new(),
  }
}

///|
pub fn Card::title(self : Card) -> String {
  match self.title.get("title") {
    Some(v) => v
    None => ""
  }
}

///|
pub fn Card::column(self : Card) -> String {
  match self.column.get("column") {
    Some(v) => v
    None => ""
  }
}

///|
pub fn Card::with_title(self : Card, title : String, wall : Int64, node : String) -> Card {
  Card::{
    title: self.title.set(node, "title", title, wall, 0L),
    column: self.column,
    tags: self.tags,
  }
}

///|
pub fn Card::with_column(self : Card, column : String, wall : Int64, node : String) -> Card {
  Card::{
    title: self.title,
    column: self.column.set(node, "column", column, wall, 0L),
    tags: self.tags,
  }
}

///|
pub fn Card::with_tag_added(self : Card, node : String, tag : String) -> Card {
  Card::{ title: self.title, column: self.column, tags: self.tags.add(node, tag) }
}

///|
pub fn Card::with_tag_removed(self : Card, tag : String) -> Card {
  Card::{ title: self.title, column: self.column, tags: self.tags.remove(tag) }
}

///|
pub fn Card::merge(a : Card, b : Card) -> Card {
  Card::{
    title: LWWRegister::merge(a.title, b.title),
    column: LWWRegister::merge(a.column, b.column),
    tags: ORSet::merge(a.tags, b.tags),
  }
}

///|
pub struct Board {
  doc_id : String
  clock_hint : Int64
  cards : Map[String, Card]
  deleted : Map[String, Tombstone]
  compact : Map[String, Int64]
}

///|
pub fn Board::new(doc_id : String) -> Board {
  Board::{
    doc_id: doc_id,
    clock_hint: 0L,
    cards: Map([]),
    deleted: Map([]),
    compact: Map([]),
  }
}

///|
pub fn Board::doc_id(self : Board) -> String {
  self.doc_id
}

///|
pub fn Board::clock_hint(self : Board) -> Int64 {
  self.clock_hint
}

///|
pub fn Board::with_clock_hint(self : Board, hint : Int64) -> Board {
  Board::{
    doc_id: self.doc_id,
    clock_hint: hint,
    cards: self.cards,
    deleted: self.deleted,
    compact: self.compact,
  }
}

///|
pub fn Board::card(self : Board, id : String) -> Card? {
  self.cards.get(id)
}

///|
pub fn Board::has_card(self : Board, id : String) -> Bool {
  match self.cards.get(id) {
    Some(_) => true
    None => false
  }
}

///|
pub fn Board::is_deleted(self : Board, id : String) -> Bool {
  match self.deleted.get(id) {
    Some(_) => true
    None => false
  }
}

///|
pub fn Board::with_card(self : Board, id : String, card : Card) -> Board {
  let cards = self.cards.copy()
  cards.set(id, card)
  Board::{
    doc_id: self.doc_id,
    clock_hint: self.clock_hint,
    cards: cards,
    deleted: self.deleted,
    compact: self.compact,
  }
}

///|
/// Builds a board from maps the caller has already filled; the result owns
/// them (the decoder fills the maps in place instead of copying them per line).
fn Board::from_parts(
  doc_id : String,
  clock_hint : Int64,
  cards : Map[String, Card],
  deleted : Map[String, Tombstone],
  compact : Map[String, Int64],
) -> Board {
  Board::{
    doc_id: doc_id,
    clock_hint: clock_hint,
    cards: cards,
    deleted: deleted,
    compact: compact,
  }
}

///|
/// The old deletion primitive: a tombstone without a deleting writer, which
/// is never reclaimable by compaction.  New callers should use
/// `with_deleted_by`.
pub fn Board::with_deleted(self : Board, id : String) -> Board {
  self.with_tombstone(id, Tombstone::new("", 0L))
}

///|
/// Records a deletion with its writer and sequence number, so compaction
/// can reclaim it once a certified barrier covers it (S3-2).
pub fn Board::with_deleted_by(self : Board, id : String, writer : String, seq : Int64) -> Board {
  self.with_tombstone(id, Tombstone::new(writer, seq))
}

///|
fn Board::with_tombstone(self : Board, id : String, tomb : Tombstone) -> Board {
  let deleted = self.deleted.copy()
  deleted.set(id, tomb)
  Board::{
    doc_id: self.doc_id,
    clock_hint: self.clock_hint,
    cards: self.cards,
    deleted: deleted,
    compact: self.compact,
  }
}

///|
pub fn Board::tombstone(self : Board, id : String) -> Tombstone? {
  self.deleted.get(id)
}

///|
/// Number of deletion tombstones currently held (F04 load metrics).
pub fn Board::tombstone_count(self : Board) -> Int {
  self.deleted.length()
}

///|
/// The compaction barrier certified by the host: `barrier[writer]` is the
/// sequence number up to which every replica has applied `writer`'s
/// operations (S3-1 RFC §3).  Empty until the host certifies one.
pub fn Board::compact_barrier(self : Board) -> Map[String, Int64] {
  self.compact
}

///|
fn dot_writer(dot : String) -> String? {
  let parts = []
  for part in dot.split("#").iter() {
    parts.push(part.to_owned())
  }
  if parts.length() < 2 {
    return None
  }
  match parse_i64(parts[parts.length() - 1]) {
    Some(_) => {
      let prefix = []
      for i = 0; i < parts.length() - 1; i = i + 1 {
        prefix.push(parts[i])
      }
      let writer = join_with(prefix, "#")
      if writer != "" {
        Some(writer)
      } else {
        None
      }
    }
    None => None
  }
}

///|
fn record_known_writer(writers : Map[String, Bool], writer : String) -> Unit {
  if writer != "" {
    writers.set(writer, true)
  }
}

///|
/// Every historical writer provably present in this board (G07-4, RFC §9 D5):
/// card creators (`writer@time`), LWW title/column timestamp writers, OR-Set
/// tag dot counters and dots/tombstones, v2 deletion tombstone writers, and
/// inherited compaction barrier entries.  Returned in lexical order.
pub fn Board::known_writers(self : Board) -> Array[String] {
  let found : Map[String, Bool] = Map([])
  for (id, card) in self.cards.iter() {
    match Board::card_created(id) {
      Some((writer, _)) => record_known_writer(found, writer)
      None => ()
    }
    for (_, ts) in card.title.entries.iter() {
      record_known_writer(found, ts.2)
    }
    for (_, ts) in card.column.entries.iter() {
      record_known_writer(found, ts.2)
    }
    for (writer, _) in card.tags.counters.iter() {
      record_known_writer(found, writer)
    }
    for (_, dots) in card.tags.elems.iter() {
      for dot in dots.iter() {
        match dot_writer(dot) {
          Some(writer) => record_known_writer(found, writer)
          None => ()
        }
      }
    }
    for (_, dots) in card.tags.tombstones.iter() {
      for dot in dots.iter() {
        match dot_writer(dot) {
          Some(writer) => record_known_writer(found, writer)
          None => ()
        }
      }
    }
  }
  for (id, tomb) in self.deleted.iter() {
    match Board::card_created(id) {
      Some((writer, _)) => record_known_writer(found, writer)
      None => ()
    }
    record_known_writer(found, tomb.writer)
  }
  for (writer, _) in self.compact.iter() {
    record_known_writer(found, writer)
  }
  let out = []
  for (writer, _) in found.iter() {
    out.push(writer)
  }
  sort_strings(out)
}

///|
/// The largest logical timestamp actually recorded on any card or tombstone
/// in this board (0 when the board is empty).  Used by recovery (G07-6) to
/// distinguish an inflated `clock_hint` from a board whose own card or
/// tombstone timestamps have reached `Int64` max.
pub fn Board::max_recorded_time(self : Board) -> Int64 {
  let mut max_t = 0L
  for (id, card) in self.cards.iter() {
    match Board::card_created(id) {
      Some((_, t)) => if t > max_t { max_t = t }
      None => ()
    }
    for (_, ts) in card.title.entries.iter() {
      if ts.0 > max_t {
        max_t = ts.0
      }
    }
    for (_, ts) in card.column.entries.iter() {
      if ts.0 > max_t {
        max_t = ts.0
      }
    }
  }
  for (id, tomb) in self.deleted.iter() {
    match Board::card_created(id) {
      Some((_, t)) => if t > max_t { max_t = t }
      None => ()
    }
    if tomb.seq > max_t {
      max_t = tomb.seq
    }
  }
  max_t
}

///|
/// Merges a certified barrier into the board's barrier (per-writer max;
/// barriers are monotonic knowledge).
pub fn Board::with_compact_barrier(self : Board, barrier : Map[String, Int64]) -> Board {
  let merged = self.compact.copy()
  for (writer, seq) in barrier.iter() {
    match merged.get(writer) {
      Some(current) => if seq > current {
        merged.set(writer, seq)
      }
      None => merged.set(writer, seq)
    }
  }
  Board::{
    doc_id: self.doc_id,
    clock_hint: self.clock_hint,
    cards: self.cards,
    deleted: self.deleted,
    compact: merged,
  }
}

///|
/// Full-state merge.  Documents with different ids are never merged; the
/// session layer reports that as an error before calling this function.
///
/// The merge is compaction-aware (S3-1 RFC I1): an incoming card whose id
/// is covered by the local barrier and which this board no longer holds —
/// neither alive nor as a tombstone — was reclaimed here, so its incoming
/// active state is stale (a late rename, an old snapshot from a regressed
/// peer) and is dropped instead of resurrecting the card.  Incoming card
/// data for ids still present locally (alive or tombstoned) merges as
/// usual; tombstones themselves still merge by union.
pub fn Board::merge(a : Board, b : Board) -> Board {
  if a.doc_id != b.doc_id {
    return a
  }
  let cards = a.cards.copy()
  for (id, other) in b.cards.iter() {
    match cards.get(id) {
      Some(mine) => cards.set(id, Card::merge(mine, other))
      None => {
        let stale = match Board::card_created(id) {
          Some((writer, time)) =>
            covered_by_barrier(a.compact, writer, time) && !a.deleted.contains(id)
          None => false
        }
        if !stale {
          cards.set(id, other)
        }
      }
    }
  }
  let deleted = a.deleted.copy()
  for (id, other) in b.deleted.iter() {
    match deleted.get(id) {
      Some(mine) => deleted.set(id, Tombstone::merge(mine, other))
      None => deleted.set(id, other)
    }
  }
  let compact = a.compact.copy()
  for (writer, seq) in b.compact.iter() {
    match compact.get(writer) {
      Some(current) => if seq > current {
        compact.set(writer, seq)
      }
      None => compact.set(writer, seq)
    }
  }
  let hint = if b.clock_hint > a.clock_hint {
    b.clock_hint
  } else {
    a.clock_hint
  }
  Board::{
    doc_id: a.doc_id,
    clock_hint: hint,
    cards: cards,
    deleted: deleted,
    compact: compact,
  }
}

///|
/// Reclaims tombstones covered by the certified barrier: a tombstone
/// `(writer, seq)` is removed — together with the card data it was hiding —
/// when `barrier[writer] >= seq` *and* the barrier also covers the creation
/// of the card it hides (`barrier[creator] >= creation time`; G05).  Tombstones
/// without a known writer (v1 imports) are never reclaimable.  Returns the new
/// board and the number of reclaimed tombstones.
pub fn Board::reclaim_tombstones(
  self : Board,
  barrier : Map[String, Int64]
) -> (Board, Int) {
  let deleted = self.deleted.copy()
  let cards = self.cards.copy()
  let mut reclaimed = 0
  for (id, tomb) in self.deleted.iter() {
    let covered = match barrier.get(tomb.writer) {
      Some(s) => s >= tomb.seq
      None => false
    }
    // The card's creation must be covered as well (G05).  Once the tombstone
    // is gone, `Board::merge` recognises a stale live copy of the card only
    // by its creation time against the barrier; a barrier that sits below
    // the creation — a member that received the card by snapshot push or
    // import holds it without progress for its creator — would let an old
    // backup resurrect the card after the reclaim.
    let created = match Board::card_created(id) {
      Some((writer, time)) => covered_by_barrier(barrier, writer, time)
      None => false
    }
    if covered && created && tomb.seq > 0L {
      deleted.remove(id)
      cards.remove(id)
      reclaimed = reclaimed + 1
    }
  }
  (
    Board::{
      doc_id: self.doc_id,
      clock_hint: self.clock_hint,
      cards: cards,
      deleted: deleted,
      compact: self.compact,
    },
    reclaimed,
  )
}

///|
/// Splits a card id `writer@time` into its writer and creation time.  A
/// writer id containing `@` cannot be split unambiguously and returns None
/// (the caller treats such a card as post-barrier, i.e. keeps it).
pub fn Board::card_created(id : String) -> (String, Int64)? {
  let parts = []
  for part in id.split("@").iter() {
    parts.push(part.to_owned())
  }
  if parts.length() != 2 {
    return None
  }
  match parse_i64(parts[1]) {
    Some(time) => Some((parts[0], time))
    None => None
  }
}

///|
fn covered_by_barrier(barrier : Map[String, Int64], node : String, wall : Int64) -> Bool {
  match barrier.get(node) {
    Some(seq) => wall <= seq
    None => false
  }
}

///|
/// The regression-reset filter (S3-1 RFC §5.2/§5.3): drops tombstones the
/// barrier covers, then drops cards created before the barrier that the
/// compacted snapshot no longer shows (deleted there — delete wins), and
/// returns the ids of the dropped cards.  Field-level effects need no
/// filtering: the session merges the filtered board with the snapshot, and
/// the LWW/ORSet merges already prefer post-barrier values.
pub fn Board::filtered_for_barrier(
  self : Board,
  barrier : Map[String, Int64],
  snapshot : Board,
) -> (Board, Array[String]) {
  let (board, _) = self.reclaim_tombstones(barrier)
  let cards = board.cards.copy()
  let dropped = []
  for (id, _) in board.cards.iter() {
    let covered = match Board::card_created(id) {
      Some((writer, time)) => covered_by_barrier(barrier, writer, time)
      None => false
    }
    let visible_there = snapshot.has_card(id) && !snapshot.is_deleted(id)
    if covered && !visible_there {
      cards.remove(id)
      dropped.push(id)
    }
  }
  (
    Board::{
      doc_id: board.doc_id,
      clock_hint: board.clock_hint,
      cards: cards,
      deleted: board.deleted,
      compact: board.compact,
    },
    dropped,
  )
}

///|
/// A card as the user sees it: the two register values plus the live tags.
pub struct CardView {
  id : String
  title : String
  column : String
  tags : Array[String]
}

///|
pub fn CardView::id(self : CardView) -> String {
  self.id
}

///|
pub fn CardView::title(self : CardView) -> String {
  self.title
}

///|
pub fn CardView::column(self : CardView) -> String {
  self.column
}

///|
pub fn CardView::tags(self : CardView) -> Array[String] {
  self.tags.copy()
}

///|
pub fn CardView::has_tag(self : CardView, tag : String) -> Bool {
  self.tags.contains(tag)
}

///|
/// The visible board, sorted by `(column, card id)`.  This is the stable order
/// promised for v0.2; precise drag-and-drop ordering is deliberately not part
/// of this version.
pub struct BoardView {
  cards : Array[CardView]
}

///|
pub fn BoardView::cards(self : BoardView) -> Array[CardView] {
  self.cards.copy()
}

///|
pub fn BoardView::length(self : BoardView) -> Int {
  self.cards.length()
}

///|
pub fn BoardView::find(self : BoardView, id : String) -> CardView? {
  for card in self.cards.iter() {
    if card.id == id {
      return Some(card)
    }
  }
  None
}

///|
/// One line per visible card: `column<TAB>id<TAB>title<TAB>tag,tag`.
/// This is a display rendering (it keeps spaces and punctuation readable);
/// convergence is checked on `Board::encode_snapshot`, which is injective.
pub fn BoardView::render(self : BoardView) -> String {
  let buf = StringBuilder()
  let mut first = true
  for card in self.cards.iter() {
    if first {
      first = false
    } else {
      buf.write_char('\n')
    }
    buf.write_string(card.column)
    buf.write_char('\t')
    buf.write_string(card.id)
    buf.write_char('\t')
    buf.write_string(card.title)
    buf.write_char('\t')
    let mut first_tag = true
    for tag in card.tags.iter() {
      if first_tag {
        first_tag = false
      } else {
        buf.write_char(',')
      }
      buf.write_string(tag)
    }
  }
  buf.to_string()
}

///|
pub fn Board::view(self : Board) -> BoardView {
  let order = []
  for (id, card) in self.cards.iter() {
    if !self.is_deleted(id) {
      order.push((card.column(), id))
    }
  }
  order.sort_by(fn(a : (String, String), b : (String, String)) -> Int32 {
    let by_column = lexical_cmp(a.0, b.0)
    if by_column != 0 {
      by_column
    } else {
      lexical_cmp(a.1, b.1)
    }
  })
  let cards = []
  for (column, id) in order.iter() {
    match self.cards.get(id) {
      Some(card) => cards.push(CardView::{
        id: id,
        title: card.title(),
        column: column,
        tags: card.tags.elements(),
      })
      None => ()
    }
  }
  BoardView::{ cards: cards }
}
