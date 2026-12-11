///|
/// C01 full-state baselines.
///
/// Five fixed loads, all built from the public `Session` API:
///
/// * small board — 20 cards with renames, moves and tags; snapshot size and
///   snapshot-decode + session-start time;
/// * large board, single-card change — 2000 cards; full snapshot merge and the
///   merge of a snapshot that differs by one card;
/// * long offline catch-up — 500 shared cards, 1000 offline operations by each
///   of two replicas, then a full-snapshot exchange and a convergence check;
/// * incremental sync — the C02 equivalents of the three loads above;
/// * compaction — the S3-5 baseline: the same load before and after a
///   certified compaction (bytes, timings, and the regressed-peer fallback).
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
fn offline_pair(seed : Int64, sync_bootstrap : Bool) -> (
  @moonbit-crdt.Session,
  @moonbit-crdt.Session,
  Array[String],
) {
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
  if sync_bootstrap {
    let reply = a.answer_sync(b.sync_request())
    if !b.apply_sync_reply(reply).is_ok() {
      fail("offline_pair", "bootstrap sync failed")
    }
  } else {
    let _ = b.receive_snapshot(a.export_snapshot())
  }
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
  (a, b, ids)
}

///|
fn small_incremental() -> Unit {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-small-inc"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let ids = []
  let mut i = 0
  while i < 20 {
    ids.push(a.create_card("Card \{i}", "todo"))
    i = i + 1
  }
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-small-inc"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let bootstrap = a.answer_sync(b.sync_request())
  if !b.apply_sync_reply(bootstrap).is_ok() {
    fail("small_incremental", "bootstrap sync failed")
  }
  let full = a.export_snapshot()
  let _ = a.rename_card(ids[0], "Incremental")
  let reply = a.answer_sync(b.sync_request())
  if reply.contains("fallback 1") {
    fail("small_incremental", "single change fell back to a snapshot")
  }
  if !b.apply_sync_reply(reply).is_ok() {
    fail("small_incremental", "incremental reply was rejected")
  }
  match b.view().find(ids[0]) {
    Some(card) =>
      if card.title() != "Incremental" {
        fail("small_incremental", "incremental change did not apply")
      }
    None => fail("small_incremental", "changed card disappeared")
  }
  if a.export_snapshot() != b.export_snapshot() {
    fail("small_incremental", "replicas did not converge")
  }
  println(
    "scenario=small_incremental cards=20 full_snapshot_bytes=\{full.length()} incremental_reply_bytes=\{reply.length()} bootstrap_reply_bytes=\{bootstrap.length()} converged=true",
  )
}

///|
fn large_incremental() -> Unit {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-large-inc"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let ids = []
  let columns = ["todo", "doing", "done"]
  let mut i = 0
  while i < 2000 {
    let id = a.create_card("Card \{i}", columns[i % 3])
    ids.push(id)
    if i % 10 == 0 {
      let _ = a.add_tag(id, "bulk")
    }
    i = i + 1
  }
  let receiver = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-large-inc"),
    @moonbit-crdt.ReplicaIdentity::new("R", 0L),
  )
  let bootstrap = a.answer_sync(receiver.sync_request())
  if !receiver.apply_sync_reply(bootstrap).is_ok() {
    fail("large_incremental", "bootstrap sync failed")
  }
  let full = a.export_snapshot()
  let _ = a.rename_card(ids[1000], "Changed once")
  let _ = a.add_tag(ids[1000], "single-change")
  let reply = a.answer_sync(receiver.sync_request())
  if reply.contains("fallback 1") {
    fail("large_incremental", "single change fell back to a snapshot")
  }
  let apply_us = avg_us(60, fn() -> Unit {
    let _ = receiver.apply_sync_reply(reply)
  })
  let _ = receiver.apply_sync_reply(reply)
  match receiver.view().find(ids[1000]) {
    Some(card) =>
      if card.title() != "Changed once" || !card.has_tag("single-change") {
        fail("large_incremental", "single-card change did not apply")
      }
    None => fail("large_incremental", "changed card is missing")
  }
  if a.export_snapshot() != receiver.export_snapshot() {
    fail("large_incremental", "replicas did not converge")
  }
  println(
    "scenario=large_incremental cards=2000 full_snapshot_bytes=\{full.length()} bootstrap_reply_bytes=\{bootstrap.length()} incremental_reply_bytes=\{reply.length()} incremental_apply_avg_us=\{apply_us} converged=true",
  )
}

///|
fn offline_incremental(seed : Int64) -> Unit {
  let (a, b, ids) = offline_pair(seed, true)
  let start = now_ms()
  let req_a = a.sync_request()
  let rep_a = b.answer_sync(req_a)
  let first = a.apply_sync_reply(rep_a)
  let req_b = b.sync_request()
  let rep_b = a.answer_sync(req_b)
  let second = b.apply_sync_reply(rep_b)
  let exchange_ms = now_ms() - start
  if !first.is_ok() || !second.is_ok() {
    fail("offline_incremental", "incremental exchange was rejected")
  }
  if a.view().length() != 500 || b.view().length() != 500 {
    fail("offline_incremental", "expected 500 visible cards on both replicas")
  }
  if a.export_snapshot() != b.export_snapshot() {
    fail("offline_incremental", "replicas did not converge")
  }
  match b.view().find(ids[0]) {
    Some(card) =>
      if !card.has_tag("baseline") {
        fail("offline_incremental", "baseline tag was lost")
      }
    None => fail("offline_incremental", "baseline card disappeared")
  }
  let bytes = req_a.length() + rep_a.length() + req_b.length() + rep_b.length()
  println(
    "scenario=offline_incremental base_cards=500 offline_ops_per_replica=1000 exchange_ms=\{exchange_ms} exchange_bytes=\{bytes} final_snapshot_bytes=\{a.export_snapshot().length()} converged=true",
  )
}

///|
fn long_offline(seed : Int64) -> Unit {
  let (a, b, ids) = offline_pair(seed, false)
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
/// S3-5 compaction baseline: one load, measured before and after a certified
/// compaction (deterministic, same seed as the other scenarios).
///
/// A builds 2000 cards, renames three survivors and deletes ~40% of the rest.
/// Measured before compaction: the v1 snapshot bytes, the change-log length,
/// the decode+start and full-merge times, and the incremental catch-up reply
/// for a peer that saw only the creates.  After `compact({A: clock})`: the v2
/// snapshot bytes, the same timings, the compaction report, and the same
/// peer's catch-up reply — the peer is now below the barrier, so the reply is
/// forced to a full fallback (the documented worse case) — plus a fresh-peer
/// bootstrap reply and a single-card-change reply for a peer that synced
/// before compaction (stays incremental, I5).
fn compaction_bench(seed : Int64) -> Unit {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-compact"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let rng = Lcg::new(seed)
  let columns = ["todo", "doing", "done"]
  let ids = []
  let mut i = 0
  while i < 2000 {
    ids.push(a.create_card("Card \{i}", columns[rng.below(3)]))
    i = i + 1
  }
  // The catch-up peer saw only the creates; its later request must travel
  // incrementally before the compaction and fall back after it.
  let r = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-compact"),
    @moonbit-crdt.ReplicaIdentity::new("R", 0L),
  )
  let bootstrap = a.answer_sync(r.sync_request())
  if !r.apply_sync_reply(bootstrap).is_ok() {
    fail("compaction_bench", "catch-up peer bootstrap failed")
  }
  let _ = a.rename_card(ids[3], "Survivor 3")
  let _ = a.rename_card(ids[7], "Survivor 7")
  let _ = a.rename_card(ids[11], "Survivor 11")
  let doomed = []
  let mut k = 0
  while k < 2000 {
    if k != 3 && k != 5 && k != 7 && k != 11 && rng.below(100) < 40 {
      doomed.push(k)
    }
    k = k + 1
  }
  let deleted = doomed.length()
  if deleted < 2 {
    fail("compaction_bench", "deterministic load produced too few deletes")
  }
  // All deletes but the last one.  Peer E then bootstraps: it is missing
  // exactly one delete — the near-barrier lag that compaction makes worse.
  let mut di = 0
  while di < deleted - 1 {
    if !a.delete_card(ids[doomed[di]]) {
      fail("compaction_bench", "deterministic delete failed")
    }
    di = di + 1
  }
  let e = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-compact"),
    @moonbit-crdt.ReplicaIdentity::new("E", 0L),
  )
  if !e.apply_sync_reply(a.answer_sync_v2(e.sync_request())).is_ok() {
    fail("compaction_bench", "near-barrier peer bootstrap failed")
  }
  if !a.delete_card(ids[doomed[deleted - 1]]) {
    fail("compaction_bench", "last deterministic delete failed")
  }
  let v1_before = a.export_snapshot()
  let history_before = a.history_length()
  let pre_reply = a.answer_sync(r.sync_request())
  if pre_reply.contains("fallback 1") {
    fail("compaction_bench", "pre-compaction catch-up fell back to a snapshot")
  }
  let near_pre_reply = a.answer_sync(e.sync_request())
  if near_pre_reply.contains("fallback 1") {
    fail("compaction_bench", "pre-compaction near catch-up fell back to a snapshot")
  }
  // The past-barrier peer: synced with everything that exists before the
  // compaction, so its later request must stay incremental (I5).
  let c = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-compact"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  if !c.apply_sync_reply(a.answer_sync_v2(c.sync_request())).is_ok() {
    fail("compaction_bench", "past-barrier peer bootstrap failed")
  }
  let barrier : Map[String, Int64] = Map([("A", a.clock())])
  let start = now_ms()
  let result = a.compact(barrier)
  let compact_ms = now_ms() - start
  let mut reclaimed = -1
  let mut trimmed = -1
  match result.report() {
    Some(report) => {
      reclaimed = report.tombstones()
      trimmed = report.log_entries()
    }
    None => fail("compaction_bench", "compaction was refused")
  }
  if reclaimed != deleted || trimmed != history_before {
    fail("compaction_bench", "unexpected compaction report")
  }
  let _ = a.rename_card(ids[5], "Post-compact edit")
  let v2_after = a.export_snapshot_v2()
  let v1_after = a.export_snapshot()
  let history_after = a.history_length()
  if history_after != 1 {
    fail("compaction_bench", "post-compaction log should hold one entry")
  }
  let post_reply = a.answer_sync_v2(r.sync_request())
  if !post_reply.contains("fallback 1") || !post_reply.contains("compact A") {
    fail("compaction_bench", "regressed catch-up was not forced to fall back")
  }
  let near_post_reply = a.answer_sync_v2(e.sync_request())
  if !near_post_reply.contains("fallback 1") {
    fail("compaction_bench", "near-barrier lag was not forced to fall back")
  }
  let fresh = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("load-compact"),
    @moonbit-crdt.ReplicaIdentity::new("F", 0L),
  )
  let fresh_reply = a.answer_sync_v2(fresh.sync_request())
  if !fresh.apply_sync_reply(fresh_reply).is_ok() {
    fail("compaction_bench", "fresh-peer bootstrap failed")
  }
  let single_reply = a.answer_sync_v2(c.sync_request())
  if single_reply.contains("fallback 1") {
    fail("compaction_bench", "past-barrier peer lost the incremental path")
  }
  if !c.apply_sync_reply(single_reply).is_ok() {
    fail("compaction_bench", "single-change reply was rejected")
  }
  if c.view().render() != a.view().render() {
    fail("compaction_bench", "past-barrier peer did not converge")
  }
  let expected_view = 2000 - deleted
  if a.view().length() != expected_view || fresh.view().length() != expected_view {
    fail("compaction_bench", "wrong visible-card count after compaction")
  }
  let recover_v1_us = avg_us(300, fn() -> Unit {
    match @moonbit-crdt.decode_snapshot(v1_before) {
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
  let recover_v2_us = avg_us(300, fn() -> Unit {
    match @moonbit-crdt.decode_snapshot(v2_after) {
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
  let merge_v1_us = avg_us(60, fn() -> Unit {
    let receiver = @moonbit-crdt.Session::start(
      @moonbit-crdt.Board::new("load-compact"),
      @moonbit-crdt.ReplicaIdentity::new("R", 0L),
    )
    let _ = receiver.receive_snapshot(v1_before)
  })
  let merge_v2_us = avg_us(60, fn() -> Unit {
    let receiver = @moonbit-crdt.Session::start(
      @moonbit-crdt.Board::new("load-compact"),
      @moonbit-crdt.ReplicaIdentity::new("R", 0L),
    )
    let _ = receiver.receive_snapshot(v2_after)
  })
  println(
    "scenario=compaction_bench cards=2000 deleted=\{deleted} snapshot_v1_bytes=\{v1_before.length()} snapshot_v1_after_bytes=\{v1_after.length()} snapshot_v2_bytes=\{v2_after.length()} history_before=\{history_before} history_after=\{history_after} tombstones_reclaimed=\{reclaimed} log_entries_trimmed=\{trimmed} compact_ms=\{compact_ms} recover_v1_avg_us=\{recover_v1_us} recover_v2_avg_us=\{recover_v2_us} merge_v1_avg_us=\{merge_v1_us} merge_v2_avg_us=\{merge_v2_us}",
  )
  println(
    "scenario=compaction_sync_bench pre_catchup_incremental_reply_bytes=\{pre_reply.length()} pre_near_catchup_reply_bytes=\{near_pre_reply.length()} post_catchup_fallback_reply_bytes=\{post_reply.length()} post_near_catchup_fallback_reply_bytes=\{near_post_reply.length()} post_bootstrap_reply_bytes=\{fresh_reply.length()} post_single_change_reply_bytes=\{single_reply.length()} converged=true",
  )
}

///|
fn main {
  println("# moonbit-crdt C01 board load baseline")
  println("# seed=20261204 (deterministic LCG; times are wall-clock on this host)")
  small_board(20261204L)
  large_board(20261204L)
  long_offline(20261204L)
  println("# moonbit-crdt C02 incremental sync baseline")
  small_incremental()
  large_incremental()
  offline_incremental(20261204L)
  println("# moonbit-crdt S3-5 compaction baseline")
  compaction_bench(20261204L)
}
