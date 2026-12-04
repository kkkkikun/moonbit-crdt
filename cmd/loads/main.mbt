///|
/// C01 full-state baselines.
///
/// Three fixed loads, all built from the public `Session` API:
///
/// * small board — 20 cards with renames, moves and tags; snapshot size and
///   snapshot-decode + session-start time;
/// * large board, single-card change — 2000 cards; full snapshot merge and the
///   merge of a snapshot that differs by one card;
/// * long offline catch-up — 500 shared cards, 1000 offline operations by each
///   of two replicas, then a full-snapshot exchange and a convergence check.
///
/// The scenario construction is deterministic (`seed=20261204` drives an LCG
/// that chooses targets and operation kinds), so the printed numbers can be
/// reproduced with one command:
///
/// ```
/// moon run cmd/loads
/// ```
///
/// Times are wall-clock milliseconds from `@env.now()`; the averages are
/// printed in microseconds. The timer granularity is 1 ms, so short
/// scenarios use many iterations. Snapshot sizes are `String::length()` in
/// UTF-16 code units; the titles/ids/columns here are ASCII, so they equal
/// the UTF-8 byte counts.
///
/// Record the toolchain and hardware next to the output:
///
/// ```
/// moon version --all
/// nproc; uname -a
/// ```

///|
struct Lcg {
  mut state : Int64
}

///|
fn Lcg::new(seed : Int64) -> Lcg {
  Lcg::{ state: seed }
}

///|
fn Lcg::next(self : Lcg) -> Int64 {
  self.state = (self.state * 1103515245L + 12345L) % 2147483648L
  self.state
}

///|
fn Lcg::below(self : Lcg, bound : Int) -> Int {
  (self.next() % bound.to_int64()).to_int()
}

///|
fn now_ms() -> Int64 {
  @env.now().reinterpret_as_int64()
}

///|
fn avg_us(iterations : Int, run : () -> Unit) -> Int64 {
  let start = now_ms()
  let mut i = 0
  while i < iterations {
    run()
    i = i + 1
  }
  ((now_ms() - start) * 1000L) / iterations.to_int64()
}

///|
fn fail(scenario : String, message : String) -> Unit {
  println("error scenario=\{scenario} \{message}")
  @env.exit(1)
}

///|
fn small_board(seed : Int64) -> Unit {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-small"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let rng = Lcg::new(seed)
  let ids = []
  let columns = ["todo", "doing", "done"]
  let mut i = 0
  while i < 20 {
    let id = a.create_card("Card \{i}", columns[rng.below(3)])
    ids.push(id)
    if i % 3 == 0 {
      let _ = a.rename_card(id, "Renamed \{i}")
    }
    if i % 4 == 0 {
      let _ = a.add_tag(id, "tag-\{i % 2}")
    }
    if i % 5 == 0 {
      let _ = a.move_card(id, columns[(i + 1) % 3])
    }
    i = i + 1
  }
  let snapshot = a.export_snapshot()
  let cards = a.view().length()
  if cards != 20 {
    fail("small_board", "expected 20 cards, got \{cards}")
  }
  let recover_us = avg_us(300, fn() -> Unit {
    match @moonbit-crdt.decode_snapshot(snapshot) {
      @moonbit-crdt.SnapshotResult::Decoded(board) => {
        let _ = @moonbit-crdt.Session::start(
          board,
          @moonbit-crdt.ReplicaIdentity::new("R", 0L),
        )
        ()
      }
      @moonbit-crdt.SnapshotResult::Failed(_) => ()
    }
  })
  println(
    "scenario=small_board cards=\{cards} snapshot_bytes=\{snapshot.length()} recover_avg_us=\{recover_us}",
  )
}

///|
fn large_board(seed : Int64) -> Unit {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-large"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let rng = Lcg::new(seed)
  let ids = []
  let columns = ["todo", "doing", "done"]
  let mut i = 0
  while i < 2000 {
    let id = a.create_card("Card \{i}", columns[rng.below(3)])
    ids.push(id)
    if i % 10 == 0 {
      let _ = a.add_tag(id, "bulk")
    }
    i = i + 1
  }
  let before = a.export_snapshot()
  let full_us = avg_us(60, fn() -> Unit {
    let receiver = @moonbit-crdt.Session::start(
      @moonbit-crdt.Board::new("load-large"),
      @moonbit-crdt.ReplicaIdentity::new("R", 0L),
    )
    let _ = receiver.receive_snapshot(before)
  })

  let target = ids[1000]
  let _ = a.rename_card(target, "Changed once")
  let _ = a.add_tag(target, "single-change")
  let after = a.export_snapshot()

  let mut single_total_us = 0L
  let iterations = 60
  let mut k = 0
  while k < iterations {
    let receiver = @moonbit-crdt.Session::start(
      @moonbit-crdt.Board::new("load-large"),
      @moonbit-crdt.ReplicaIdentity::new("R", 0L),
    )
    let _ = receiver.receive_snapshot(before)
    let start = now_ms()
    let _ = receiver.receive_snapshot(after)
    single_total_us = single_total_us + (now_ms() - start) * 1000L
    k = k + 1
  }
  let single_us = single_total_us / iterations.to_int64()
  let check = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-large"),
    @moonbit-crdt.ReplicaIdentity::new("R", 0L),
  )
  let _ = check.receive_snapshot(after)
  match check.view().find(target) {
    Some(card) =>
      if card.title() != "Changed once" || !card.has_tag("single-change") {
        fail("large_board", "single-card change did not survive the merge")
      }
    None => fail("large_board", "changed card is missing after the merge")
  }
  println(
    "scenario=large_board cards=2000 snapshot_bytes=\{before.length()} changed_snapshot_bytes=\{after.length()} full_merge_avg_us=\{full_us} single_change_merge_avg_us=\{single_us}",
  )
}

///|
fn long_offline(seed : Int64) -> Unit {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-offline"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-offline"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let columns = ["todo", "doing", "done"]
  let ids = []
  let mut i = 0
  while i < 500 {
    let id = a.create_card("Card \{i}", columns[i % 3])
    ids.push(id)
    if i % 10 == 0 {
      let _ = a.add_tag(id, "seed")
    }
    i = i + 1
  }
  let _ = b.receive_snapshot(a.export_snapshot())
  let _ = a.add_tag(ids[0], "baseline")

  let rng_a = Lcg::new(seed)
  let rng_b = Lcg::new(seed + 1L)
  let mut k = 0
  while k < 1000 {
    let id_a = ids[rng_a.below(500)]
    if k % 4 == 0 {
      let _ = a.rename_card(id_a, "A \{k}")
    } else if k % 4 == 1 {
      let _ = a.move_card(id_a, columns[rng_a.below(3)])
    } else if k % 4 == 2 {
      let _ = a.add_tag(id_a, "t\{k % 3}")
    } else {
      let _ = a.remove_tag(id_a, "t\{k % 3}")
    }
    let id_b = ids[rng_b.below(500)]
    if k % 4 == 0 {
      let _ = b.rename_card(id_b, "B \{k}")
    } else if k % 4 == 1 {
      let _ = b.move_card(id_b, columns[rng_b.below(3)])
    } else if k % 4 == 2 {
      let _ = b.add_tag(id_b, "t\{k % 3}")
    } else {
      let _ = b.remove_tag(id_b, "t\{k % 3}")
    }
    k = k + 1
  }

  let start = now_ms()
  let _ = b.receive_snapshot(a.export_snapshot())
  let _ = a.receive_snapshot(b.export_snapshot())
  let exchange_ms = now_ms() - start

  let view_a = a.view()
  let view_b = b.view()
  if view_a.length() != 500 || view_b.length() != 500 {
    fail("long_offline", "expected 500 visible cards on both replicas")
  }
  if a.export_snapshot() != b.export_snapshot() {
    fail("long_offline", "replicas did not converge")
  }
  match view_b.find(ids[0]) {
    Some(card) =>
      if !card.has_tag("baseline") {
        fail("long_offline", "baseline tag was lost")
      }
    None => fail("long_offline", "baseline card disappeared")
  }
  println(
    "scenario=long_offline base_cards=500 offline_ops_per_replica=1000 exchange_ms=\{exchange_ms} final_snapshot_bytes=\{a.export_snapshot().length()} converged=true",
  )
}

///|
fn main {
  println("# moonbit-crdt C01 board load baseline")
  println("# seed=20261204 (deterministic LCG; times are wall-clock on this host)")
  small_board(20261204L)
  large_board(20261204L)
  long_offline(20261204L)
}
