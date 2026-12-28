///|
/// # Operations of this writer handed back by a peer (G05)
///
/// A device restored from an old save has lost operations of its own.  When it
/// then merges a peer's state that still carries them — a full snapshot in the
/// browser host, a fallback reply in pull mode — its board again shows cards,
/// field edits, tag adds and deletes that its change log has no entry for.
///
/// That leaves a hole the existing guards cannot see: the log's first entry
/// is old and the floor is low, so a peer pulling with a watermark below the
/// hole is answered incrementally with everything *except* the hole, and it
/// records the writer as caught up.  The change is never delivered again.
///
/// The rule here: when a merge brings in an effect of this writer dated above
/// its own watermark, the numbers up to that effect are gone for this
/// replica.  Its own watermark and the history floor move to that sequence,
/// so peers below it get the full-snapshot fallback and peers at or above it
/// keep getting incremental replies.  Such effects cannot appear in ordinary
/// operation — a session only ever holds its own operations up to its own
/// watermark — so the rule costs nothing on the common path beyond a scan of
/// the ids the merge touched, and that scan is skipped unless an incoming
/// board is dated above the watermark.
///
/// Tag adds carry no sequence number; a tag-dot count of this writer that
/// grew in the merge is dated by the session clock, which the merge has
/// already raised past the lost add.

///|
// What one merge might hand back: this writer's watermark before it, the
// card ids worth checking afterwards, this writer's tag-dot count on each of
// them before the merge, and the ids whose incoming tombstone is this
// writer's and above the watermark.
priv struct Reacquire {
  own : Int64
  cards : Array[String]
  counts : Map[String, Int64]
  tombstones : Array[String]
}

///|
fn Session::watch_reacquired(
  self : Session,
  incoming : Array[Board],
) -> Reacquire? {
  let own = self.synced_through_value(self.writer)
  let mut dated = false
  for board in incoming.iter() {
    if board.clock_hint > own {
      dated = true
    }
  }
  if !dated {
    return None
  }
  let cards : Array[String] = []
  let counts : Map[String, Int64] = Map([])
  let tombstones : Array[String] = []
  for board in incoming.iter() {
    for (id, tomb) in board.deleted.iter() {
      if tomb.writer() == self.writer && tomb.seq() > own {
        tombstones.push(id)
      }
    }
    for (id, card) in board.cards.iter() {
      let here = self.board.card(id)
      let mut candidate = here is None
      match card.title.entries.get("title") {
        Some(stamp) =>
          if stamp.2 == self.writer && stamp.0 > own {
            candidate = true
          }
        None => ()
      }
      match card.column.entries.get("column") {
        Some(stamp) =>
          if stamp.2 == self.writer && stamp.0 > own {
            candidate = true
          }
        None => ()
      }
      let mut before = 0L
      match here {
        Some(previous) =>
          match previous.tags.counters.get(self.writer) {
            Some(v) => before = v
            None => ()
          }
        None => ()
      }
      match card.tags.counters.get(self.writer) {
        Some(v) => if v > before { candidate = true }
        None => ()
      }
      if candidate {
        cards.push(id)
        counts.set(id, before)
      }
    }
  }
  Some(
    Reacquire::{
      own: own,
      cards: cards,
      counts: counts,
      tombstones: tombstones,
    },
  )
}

///|
// Called after the merge: only what survived it counts (a stale creation the
// barrier filter dropped is not evidence).
fn Session::note_reacquired(self : Session, watch : Reacquire?) -> Unit {
  let watched = match watch {
    Some(v) => v
    None => return
  }
  let own = watched.own
  let mut newest = 0L
  for id in watched.tombstones.iter() {
    match self.board.tombstone(id) {
      Some(tomb) =>
        if tomb.writer() == self.writer && tomb.seq() > own && tomb.seq() > newest {
          newest = tomb.seq()
        }
      None => ()
    }
  }
  for id in watched.cards.iter() {
    match self.board.card(id) {
      Some(card) => {
        match Board::card_created(id) {
          Some((writer, time)) =>
            if writer == self.writer && time > own && time > newest {
              newest = time
            }
          None => ()
        }
        for key in ["title", "column"].iter() {
          let register = if key == "title" { card.title } else { card.column }
          match register.entries.get(key) {
            Some(stamp) =>
              if stamp.2 == self.writer && stamp.0 > own && stamp.0 > newest {
                newest = stamp.0
              }
            None => ()
          }
        }
        match card.tags.counters.get(self.writer) {
          Some(count) =>
            match watched.counts.get(id) {
              Some(before) =>
                if count > before && self.clock > newest {
                  newest = self.clock
                }
              None => ()
            }
          None => ()
        }
      }
      None => ()
    }
  }
  if newest > own {
    self.advance_seen(self.writer, newest)
    self.raise_history_floor(newest)
  }
}
