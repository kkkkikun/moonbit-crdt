///|
/// C04 fallback demo.
///
/// One command shows incremental sync, a complete full-snapshot fallback and
/// the return to incremental sync, with the user-visible card asserted at each
/// step:
///
/// ```
/// moon run cmd/sync
/// ```
///
/// * the first sync bootstraps both replicas with a full snapshot;
/// * one rename travels as a small per-card change;
/// * after the writer drops its history, a lagging replica forces one full
///   snapshot (`fallback 1`), which restores the latest title/column/tag;
/// * the next rename travels incrementally again (`fallback 0`).
///
/// The command exits 1 on any mismatch. Payload gain is asserted on this
/// 20-card board; the much larger effect on a 2,000-card board is measured by
/// `moon run cmd/loads`.

///|
fn fail(message : String) -> Unit {
  println("error: " + message)
  @env.exit(1)
}

///|
fn card_line(s : @moonbit-crdt.Session, id : String) -> String {
  match s.view().find(id) {
    Some(card) =>
      card.column() + "\t" + id + "\t" + card.title() + "\t" +
      @moonbit-crdt.join_with(card.tags(), ",")
    None => "<missing>"
  }
}

///|
fn expect_card(
  s : @moonbit-crdt.Session,
  id : String,
  expected : String,
  cards : Int,
) -> Unit {
  let actual = card_line(s, id)
  if actual != expected {
    fail("expected card \{expected}, got \{actual}")
  }
  if s.view().length() != cards {
    fail("expected \{cards} cards, got \{s.view().length()}")
  }
}

///|
fn main {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("sync-demo"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("sync-demo"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let id = a.create_card("Roadmap", "backlog")
  let _ = a.add_tag(id, "urgent")
  let mut i = 1
  while i < 20 {
    let _ = a.create_card("Card \{i}", "todo")
    i = i + 1
  }
  if !@moonbit-crdt.sync_pair(a, b) {
    fail("bootstrap sync failed")
  }
  let base = "backlog\tA@1\tRoadmap\turgent"
  expect_card(a, id, base, 20)
  expect_card(b, id, base, 20)
  let full_bytes = a.export_snapshot().length()

  let _ = a.rename_card(id, "Roadmap v2")
  let incremental = a.answer_sync(b.sync_request())
  if incremental.contains("fallback 1") {
    fail("a one-card change unexpectedly fell back")
  }
  if !b.apply_sync_reply(incremental).is_ok() {
    fail("incremental reply was rejected")
  }
  let after_incremental = "backlog\tA@1\tRoadmap v2\turgent"
  expect_card(b, id, after_incremental, 20)
  if incremental.length() >= full_bytes {
    fail("incremental reply was not smaller than the full snapshot")
  }
  println(
    "incremental reply_bytes=\{incremental.length()} full_snapshot_bytes=\{full_bytes} card=\{after_incremental}",
  )

  // A moves on while B stays behind, then A discards its change log.
  let _ = a.move_card(id, "doing")
  a.forget_history()
  let _ = a.rename_card(id, "Roadmap v3")
  let fallback = a.answer_sync(b.sync_request())
  if !fallback.contains("fallback 1") {
    fail("a dropped history did not fall back to a snapshot")
  }
  if !b.apply_sync_reply(fallback).is_ok() {
    fail("fallback reply was rejected")
  }
  let after_fallback = "doing\tA@1\tRoadmap v3\turgent"
  expect_card(b, id, after_fallback, 20)
  if a.export_snapshot() != b.export_snapshot() {
    fail("fallback did not converge")
  }
  println(
    "fallback reply_bytes=\{fallback.length()} card=\{after_fallback} converged=true",
  )

  // The next change is contiguous with the fallback watermark.
  let _ = a.rename_card(id, "Roadmap v4")
  let resumed = a.answer_sync(b.sync_request())
  if resumed.contains("fallback 1") {
    fail("sync did not resume incrementally after the fallback")
  }
  if !b.apply_sync_reply(resumed).is_ok() {
    fail("resumed reply was rejected")
  }
  let after_resume = "doing\tA@1\tRoadmap v4\turgent"
  expect_card(b, id, after_resume, 20)
  if a.export_snapshot() != b.export_snapshot() {
    fail("resumed sync did not converge")
  }
  println(
    "resumed reply_bytes=\{resumed.length()} card=\{after_resume} converged=true",
  )
}
