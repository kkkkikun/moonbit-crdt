// Fixed-seed sync stress test (C02/D01).
//
// Three replicas perform random offline edits, restarts and pairwise syncs,
// with duplicate and out-of-order replies injected along the way.  The final
// views must match an independently tracked LWW winner for every card, every
// deleted card must stay invisible, and all three snapshots must agree.

struct StressRng {
  mut state : Int64
}

///|
fn StressRng::new(seed : Int64) -> StressRng {
  StressRng::{ state: seed }
}

///|
fn StressRng::next(self : StressRng) -> Int64 {
  self.state = (self.state * 1103515245L + 12345L) % 2147483648L
  self.state
}

///|
fn StressRng::below(self : StressRng, bound : Int) -> Int {
  (self.next() % bound.to_int64()).to_int()
}

///|
fn stress_better(aw : Int64, an : String, bw : Int64, bn : String) -> Bool {
  if aw != bw {
    aw > bw
  } else {
    @moonbit-crdt.lexical_cmp(an, bn) > 0
  }
}

///|
fn stress_track_title(
  winners : Map[String, (Int64, String, String)],
  id : String,
  wall : Int64,
  node : String,
  value : String,
) -> Unit {
  match winners.get(id) {
    Some((ow, on, _)) =>
      if stress_better(wall, node, ow, on) {
        winners.set(id, (wall, node, value))
      }
    None => winners.set(id, (wall, node, value))
  }
}

///|
test "C02 stress: three replicas with restarts and stale replies keep concrete fields" {
  let columns = ["todo", "doing", "done"]
  let sessions : Array[@moonbit-crdt.Session] = [
    @moonbit-crdt.Session::start(
      @moonbit-crdt.Board::new("stress-board"),
      @moonbit-crdt.ReplicaIdentity::new("A", 0L),
    ),
    @moonbit-crdt.Session::start(
      @moonbit-crdt.Board::new("stress-board"),
      @moonbit-crdt.ReplicaIdentity::new("B", 0L),
    ),
    @moonbit-crdt.Session::start(
      @moonbit-crdt.Board::new("stress-board"),
      @moonbit-crdt.ReplicaIdentity::new("C", 0L),
    ),
  ]
  let ids = []
  let title_win : Map[String, (Int64, String, String)] = Map([])
  let column_win : Map[String, (Int64, String, String)] = Map([])
  let tagged : Map[String, Bool] = Map([])
  let deleted : Map[String, Bool] = Map([])
  // A reply is computed against the requester's progress.  Replaying it to a
  // different replica would advance that replica's watermark past changes it
  // never received, so every stale reply is delivered only to its requester.
  let stale : Array[(String, Int)] = []
  let rng = StressRng::new(20261204L)
  let mut step = 0
  while step < 150 {
    let op = rng.below(11)
    let i = rng.below(3)
    if ids.length() == 0 || op < 2 {
      let column = columns[rng.below(3)]
      let title = "Card \{step}"
      let id = sessions[i].create_card(title, column)
      ids.push(id)
      let wall = sessions[i].clock()
      let node = sessions[i].writer()
      title_win.set(id, (wall, node, title))
      column_win.set(id, (wall, node, column))
    } else if op < 4 {
      let id = ids[rng.below(ids.length())]
      let value = "T\{step}"
      if sessions[i].rename_card(id, value) {
        stress_track_title(title_win, id, sessions[i].clock(), sessions[i].writer(), value)
      }
    } else if op < 6 {
      let id = ids[rng.below(ids.length())]
      let column = columns[rng.below(3)]
      if sessions[i].move_card(id, column) {
        stress_track_title(column_win, id, sessions[i].clock(), sessions[i].writer(), column)
      }
    } else if op < 7 {
      let id = ids[rng.below(ids.length())]
      if sessions[i].add_tag(id, "hot") {
        tagged.set(id, true)
      }
    } else if op < 8 {
      let id = ids[rng.below(ids.length())]
      if sessions[i].delete_card(id) {
        deleted.set(id, true)
      }
    } else if op < 9 {
      let j = (i + 1 + rng.below(2)) % 3
      let request_ij = sessions[j].sync_request()
      let reply_ij = sessions[i].answer_sync(request_ij)
      assert_true(sessions[j].apply_sync_reply(reply_ij).is_ok())
      let request_ji = sessions[i].sync_request()
      let reply_ji = sessions[j].answer_sync(request_ji)
      assert_true(sessions[i].apply_sync_reply(reply_ji).is_ok())
      stale.push((reply_ij, j))
      stale.push((reply_ji, i))
    } else if op == 9 {
      let record = match @moonbit-crdt.decode_local(sessions[i].save_local()).record() {
        Some(r) => r
        None => panic()
      }
      sessions[i] = @moonbit-crdt.Session::restore(record)
    } else if stale.length() > 0 {
      // Re-deliver an old reply, possibly after newer state was merged.
      let picked = stale[rng.below(stale.length())]
      let _ = sessions[picked.1].apply_sync_reply(picked.0)
    }
    step = step + 1
  }
  // Bring every pair up to date several times, then compare.
  let mut round = 0
  while round < 3 {
    assert_true(@moonbit-crdt.sync_pair(sessions[0], sessions[1]))
    assert_true(@moonbit-crdt.sync_pair(sessions[1], sessions[2]))
    assert_true(@moonbit-crdt.sync_pair(sessions[0], sessions[2]))
    round = round + 1
  }
  assert_true(ids.length() > 10)
  for id in ids.iter() {
    if deleted.get(id) is Some(_) {
      let mut s = 0
      while s < 3 {
        assert_true(sessions[s].view().find(id) is None)
        s = s + 1
      }
    } else {
      let expected_title = match title_win.get(id) {
        Some((_, _, v)) => v
        None => panic()
      }
      let expected_column = match column_win.get(id) {
        Some((_, _, v)) => v
        None => panic()
      }
      let mut s = 0
      while s < 3 {
        match sessions[s].view().find(id) {
          Some(card) => {
            assert_eq(card.title(), expected_title)
            assert_eq(card.column(), expected_column)
            if tagged.get(id) is Some(_) {
              assert_true(card.has_tag("hot"))
            }
          }
          None => panic()
        }
        s = s + 1
      }
    }
  }
  assert_eq(sessions[0].export_snapshot(), sessions[1].export_snapshot())
  assert_eq(sessions[1].export_snapshot(), sessions[2].export_snapshot())
}
