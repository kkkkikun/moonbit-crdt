// Host-side compaction contract (G04).
//
// These tests drive the text contract the browser host and the JS/TS SDK
// share: device reports go into a roster, the roster becomes a certified
// barrier or a refusal, compaction reclaims or keeps the tombstone, a reply
// is chosen by the requester's capability, and a lagging replica recovers
// through one full snapshot and returns to incremental sync.  Assertions are
// on concrete fields (titles, columns, presence), on the barrier numbers and
// on byte-identical state after a refusal.

///|
fn g04_session(doc : String, writer : String) -> @moonbit-crdt.Session {
  @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new(doc),
    @moonbit-crdt.ReplicaIdentity::new(writer, 0L),
  )
}

///|
fn v2_report(s : @moonbit-crdt.Session) -> String {
  @entry.device_report(s, @moonbit-crdt.CompactionCapable)
}

///|
fn barrier_part(certified : String) -> String {
  // Drop the `authorized` line; what remains is the barrier text.
  let rest = []
  let mut first = true
  for line in certified.split("\n").iter() {
    if first {
      first = false
    } else {
      rest.push(line.to_owned())
    }
  }
  @moonbit-crdt.join_with(rest, "\n")
}

///|
struct G04World {
  a : @moonbit-crdt.Session
  b : @moonbit-crdt.Session
  c : @moonbit-crdt.Session
  x : String
  y : String
  w : String
  backup : String
  b_before_delete : String
}

///|
/// A creates X, B creates Y, C creates W, everything is synced, C's exchange
/// snapshot is captured as the old backup, then A deletes X and the delete
/// reaches B and C.
fn g04_world() -> G04World raise Error {
  let a = g04_session("g04", "A")
  let b = g04_session("g04", "B")
  let c = g04_session("g04", "C")
  let x = a.create_card("X", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(a, c))
  let y = b.create_card("Y", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(b, c))
  let w = c.create_card("W", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, c))
  assert_true(@moonbit-crdt.sync_pair(b, c))
  let backup = c.export_snapshot()
  let b_before_delete = v2_report(b)
  assert_true(a.delete_card(x))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(@moonbit-crdt.sync_pair(a, c))
  G04World::{
    a: a,
    b: b,
    c: c,
    x: x,
    y: y,
    w: w,
    backup: backup,
    b_before_delete: b_before_delete,
  }
}

///|
fn g04_full_roster(world : G04World) -> String {
  v2_report(world.a) + v2_report(world.b) + v2_report(world.c)
}

///|
fn tomb_writer(s : @moonbit-crdt.Session, id : String) -> String {
  match s.board().tombstone(id) {
    Some(tomb) => tomb.writer()
    None => "<no tombstone>"
  }
}

///|
fn lag_request(doc : String, writer : String, seq : Int64) -> String {
  "moonboard-sync-request-v1\ndoc " + doc + "\nhave " + writer + " " +
  "\{seq}\nend\n"
}

///|
/// Rebuilds a session the way a host does: local record, progress block,
/// retained change log.
fn host_restore(
  record : String,
  progress : String,
  history : String,
) -> @moonbit-crdt.Session {
  let saved = match @moonbit-crdt.decode_local(record).record() {
    Some(saved) => saved
    None => panic()
  }
  let session = @moonbit-crdt.Session::restore(saved)
  @entry.seed_progress(session, progress)
  @entry.seed_history(session, history)
  session
}

///|
test "G04: a complete v2 roster authorizes the barrier and reclaims the covered tombstone" {
  let world = g04_world()
  assert_eq(world.a.board().tombstone_count(), 1)
  let roster = g04_full_roster(world)
  assert_true(roster.contains("member B v2\nprogress A 4\nprogress B 2\nprogress C 3\n"))
  let certified = @entry.certify(world.a, roster)
  assert_eq(certified, "authorized\nbarrier A 4\nbarrier B 2\nbarrier C 3")
  let before = world.a.export_snapshot_v2()
  match @entry.compact(world.a, barrier_part(certified)) {
    HostCompacted(tombstones, log_entries) => {
      assert_eq(tombstones, 1)
      assert_eq(log_entries, 2)
    }
    HostRefused(reason) => fail("compaction was refused: " + reason)
  }
  // The tombstone is gone, not merely hidden; the live cards remain.
  assert_eq(world.a.board().tombstone_count(), 0)
  assert_true(!world.a.board().is_deleted(world.x))
  assert_eq(
    world.a.view().render(),
    "todo\t" + world.y + "\tY\t\ntodo\t" + world.w + "\tW\t",
  )
  assert_true(before.contains("del " + world.x + " A 4"))
  assert_true(!world.a.export_snapshot_v2().contains("del " + world.x))
  // The diagnostics expose what the operator needs to judge the next round.
  assert_eq(
    @entry.diagnostics_text(world.a),
    "writer A\nclock 4\ntombstones 0\nhistory 0\n" +
    "progress A 4\nprogress B 2\nprogress C 3\n" +
    "barrier A 4\nbarrier B 2\nbarrier C 3\n",
  )
  assert_eq(@entry.candidate_text(world.a), "barrier A 4\nbarrier B 2\nbarrier C 3")
}

///|
test "G04: a missing report, a legacy or unknown adapter and a typo all refuse without changing a byte" {
  let world = g04_world()
  let before = world.a.export_snapshot_v2()
  // B wrote Y, so a roster without B leaves the writer set open.
  let without_b = @entry.certify(world.a, v2_report(world.a) + v2_report(world.c))
  assert_true(without_b.has_prefix("refused no confirmation from writer B"))
  let legacy_b = v2_report(world.a) +
    @entry.device_report(world.b, @moonbit-crdt.CompactionLegacyV1) +
    v2_report(world.c)
  let legacy = @entry.certify(world.a, legacy_b)
  assert_true(legacy.has_prefix("refused member B runs a v1 adapter"))
  let unknown_b = v2_report(world.a) +
    @entry.device_report(world.b, @moonbit-crdt.CompactionCapabilityUnknown) +
    v2_report(world.c)
  let unknown = @entry.certify(world.a, unknown_b)
  assert_eq(unknown, "refused adapter capability unknown for member B")
  // A label that is not one of the three is invalid, never "capable".
  let typo = @entry.certify(world.a, "member A v3\nprogress A 4\n")
  assert_true(typo.has_prefix("refused invalid roster"))
  // So are malformed lines and a progress line before any member header.
  assert_true(@entry.certify(world.a, "progress A 4\n").has_prefix("refused invalid roster"))
  assert_true(@entry.certify(world.a, "member A v2\nprogress A x\n").has_prefix("refused invalid roster"))
  assert_true(@entry.certify(world.a, "member A v2\nmember A v2\n").has_prefix("refused invalid roster"))
  // A garbage barrier is refused by compact itself.
  match @entry.compact(world.a, "barrier A four") {
    HostCompacted(_, _) => fail("a garbage barrier was compacted")
    HostRefused(reason) => assert_true(reason.contains("invalid barrier text"))
  }
  // A barrier this replica has not reached is refused by the engine.
  match @entry.compact(world.a, "barrier C 99") {
    HostCompacted(_, _) => fail("an unreachable barrier was compacted")
    HostRefused(reason) => assert_true(reason.contains("C"))
  }
  assert_eq(world.a.export_snapshot_v2(), before)
  assert_eq(world.a.board().tombstone_count(), 1)
  assert_eq(@entry.diagnostics_text(world.a).contains("tombstones 1"), true)
}

///|
test "G04: a stale report authorizes a lower barrier that keeps the tombstone" {
  let world = g04_world()
  // B's report predates the delete: its A watermark is 1, the delete is A@4.
  let certified = @entry.certify(
    world.a,
    v2_report(world.a) + world.b_before_delete + v2_report(world.c),
  )
  assert_eq(certified, "authorized\nbarrier A 1\nbarrier B 2\nbarrier C 3")
  match @entry.compact(world.a, barrier_part(certified)) {
    HostCompacted(tombstones, log_entries) => {
      assert_eq(tombstones, 0)
      assert_eq(log_entries, 1)
    }
    HostRefused(reason) => fail("compaction was refused: " + reason)
  }
  // The delete is outside the barrier: its tombstone stays and X stays hidden.
  assert_eq(world.a.board().tombstone_count(), 1)
  assert_true(world.a.board().is_deleted(world.x))
  assert_true(world.a.export_snapshot_v2().contains("del " + world.x + " A 4"))
  assert_true(!world.a.view().render().contains(world.x))
  // The barrier only covers A@1 now; the later complete certification still
  // works and raises it (per-writer maximum, never lowered).
  let again = @entry.certify(world.a, g04_full_roster(world))
  assert_eq(again, "authorized\nbarrier A 4\nbarrier B 2\nbarrier C 3")
  match @entry.compact(world.a, barrier_part(again)) {
    HostCompacted(tombstones, log_entries) => {
      assert_eq(tombstones, 1)
      assert_eq(log_entries, 1)
    }
    HostRefused(reason) => fail("second compaction was refused: " + reason)
  }
  assert_eq(world.a.board().tombstone_count(), 0)
  // An empty barrier cannot withdraw the protection already established.
  match @entry.compact(world.a, "") {
    HostCompacted(tombstones, log_entries) => {
      assert_eq(tombstones, 0)
      assert_eq(log_entries, 0)
    }
    HostRefused(reason) => fail("empty compaction was refused: " + reason)
  }
  assert_true(@entry.diagnostics_text(world.a).contains("barrier A 4\nbarrier B 2\nbarrier C 3"))
}

///|
test "G04: an unknown or v1 requester gets the v1 reply, a verified v2 requester the v2 reply" {
  let world = g04_world()
  let lagging = g04_session("g04", "L")
  let request = lagging.sync_request()
  let reply_v1 = @entry.sync_answer_for(
    world.a,
    request,
    @moonbit-crdt.CompactionCapabilityUnknown,
  )
  assert_true(reply_v1.has_prefix("moonboard-sync-reply-v1\n"))
  assert_true(!reply_v1.contains("compact "))
  assert_true(!reply_v1.contains("del " + world.x + " A 4"))
  let reply_legacy = @entry.sync_answer_for(
    world.a,
    request,
    @moonbit-crdt.CompactionLegacyV1,
  )
  assert_eq(reply_legacy, reply_v1)
  let reply_v2 = @entry.sync_answer_for(
    world.a,
    request,
    @moonbit-crdt.CompactionCapable,
  )
  assert_true(reply_v2.has_prefix("moonboard-sync-reply-v2\n"))
  assert_true(reply_v2.contains("del%20" + world.x + "%20A%204"))
  // A peer that already applied A@1 gets the delete incrementally.  The v2
  // change names the deleting writer and its sequence; the v1 change cannot.
  let incremental_request = lag_request("g04", "A", 1L)
  let incremental_v2 = @entry.sync_answer_for(
    world.a,
    incremental_request,
    @moonbit-crdt.CompactionCapable,
  )
  assert_true(incremental_v2.contains("fallback 0"))
  assert_true(incremental_v2.contains("del%20" + world.x + "%20A%204"))
  let incremental_v1 = @entry.sync_answer_for(
    world.a,
    incremental_request,
    @moonbit-crdt.CompactionCapabilityUnknown,
  )
  assert_true(incremental_v1.has_prefix("moonboard-sync-reply-v1\n"))
  assert_true(incremental_v1.contains("del%20" + world.x + "%0A"))
  assert_true(!incremental_v1.contains("%20A%204"))
  // The degraded path still converges: L applies the v1 reply, sees no X and
  // can never resurrect it through the tombstone it received.
  assert_true(lagging.apply_sync_reply(reply_v1).is_ok())
  assert_true(!lagging.view().render().contains(world.x))
  assert_eq(lagging.view().render(), world.a.view().render())
  assert_true(lagging.rename_card(world.x, "late edit") == false)
  assert_true(@moonbit-crdt.sync_pair(world.a, lagging))
  assert_true(!world.a.view().render().contains(world.x))
}

///|
test "G04: after compaction a lagging replica gets one full snapshot, resets and is incremental again" {
  let world = g04_world()
  let certified = @entry.certify(world.a, g04_full_roster(world))
  match @entry.compact(world.a, barrier_part(certified)) {
    HostCompacted(tombstones, _) => assert_eq(tombstones, 1)
    HostRefused(reason) => fail("compaction was refused: " + reason)
  }
  // A moves the live card Y while the backup device is away.
  assert_true(world.a.move_card(world.y, "done"))
  // A replica that never applied the delete: it only knows the first change.
  let lagging = g04_session("g04", "L")
  assert_true(lagging.receive_snapshot(world.backup).is_ok())
  @entry.seed_progress(lagging, "progress A 1\nprogress B 2\nprogress C 3\n")
  let first = world.a.answer_sync_v2(lagging.sync_request())
  assert_true(first.contains("fallback 1"))
  assert_true(first.contains("snapshot "))
  assert_true(first.contains("compact A 4"))
  let report = match @entry.sync_apply_report(lagging, first) {
    ReportApplied(report) => report
    ReportRejected(reason) => fail("the full snapshot was rejected: " + reason)
  }
  assert_true(report.fallback)
  assert_true(report.regressed)
  assert_eq(report.dropped_edits, 0)
  assert_eq(
    lagging.view().render(),
    "done\t" + world.y + "\tY\t\ntodo\t" + world.w + "\tW\t",
  )
  // The host persists the triple and rebuilds the session for the next call.
  let progress = @entry.progress_text(lagging)
  let history = @entry.history_payload(lagging)
  let resumed = host_restore(report.record, progress, history)
  assert_eq(resumed.view().render(), lagging.view().render())
  assert_eq(resumed.reset_dropped_edits(), 0)
  let second = @entry.sync_answer_for(
    world.a,
    resumed.sync_request(),
    @moonbit-crdt.CompactionCapable,
  )
  assert_true(second.contains("fallback 0"))
  assert_true(!second.contains("snapshot "))
  let again = match @entry.sync_apply_report(resumed, second) {
    ReportApplied(report) => report
    ReportRejected(reason) => fail("the incremental reply was rejected: " + reason)
  }
  assert_false(again.fallback)
  assert_false(again.regressed)
  assert_eq(again.dropped_edits, 0)
  assert_true(@moonbit-crdt.sync_pair(world.a, resumed))
  assert_eq(world.a.export_snapshot_v2(), resumed.export_snapshot_v2())
}

///|
test "G04: an old backup restored on a new device does not resurrect the deleted card and reports the dropped edit" {
  let world = g04_world()
  let certified = @entry.certify(world.a, g04_full_roster(world))
  match @entry.compact(world.a, barrier_part(certified)) {
    HostCompacted(tombstones, _) => assert_eq(tombstones, 1)
    HostRefused(reason) => fail("compaction was refused: " + reason)
  }
  assert_true(world.a.move_card(world.y, "done"))
  // The backup is restored on a new device with its own identity, which then
  // edits the deleted card and the live card while offline.
  let backup_board = match @moonbit-crdt.decode_snapshot(world.backup) {
    @moonbit-crdt.SnapshotResult::Decoded(board) => board
    @moonbit-crdt.SnapshotResult::Failed(_) => panic()
  }
  let d = @moonbit-crdt.Session::start(
    backup_board,
    @moonbit-crdt.ReplicaIdentity::new("D", 0L),
  )
  assert_eq(d.writer(), "D")
  assert_true(d.rename_card(world.x, "X2"))
  assert_true(d.rename_card(world.y, "Y2"))
  assert_true(d.view().render().contains("X2"))
  let record = d.save_local()
  let history = @entry.history_payload(d)
  // Restart from what the host persisted: same identity, log intact.
  let restarted = host_restore(record, @entry.progress_text(d), history)
  assert_eq(restarted.writer(), "D")
  assert_eq(restarted.history_length(), 2)
  let first = world.a.answer_sync_v2(restarted.sync_request())
  assert_true(first.contains("fallback 1"))
  let report = match @entry.sync_apply_report(restarted, first) {
    ReportApplied(report) => report
    ReportRejected(reason) => fail("the fallback reply was rejected: " + reason)
  }
  assert_true(report.regressed)
  assert_eq(report.dropped_edits, 1)
  // X stays invisible; the live card keeps both the offline title and A's column.
  assert_true(!restarted.view().render().contains(world.x))
  assert_false(restarted.rename_card(world.x, "still gone"))
  assert_eq(
    restarted.view().render(),
    "done\t" + world.y + "\tY2\t\ntodo\t" + world.w + "\tW\t",
  )
  // The persisted record carries the barrier, so a restart keeps the reset.
  let after = host_restore(report.record, @entry.progress_text(restarted), @entry.history_payload(restarted))
  assert_eq(after.view().render(), restarted.view().render())
  assert_true(after.export_snapshot_v2().contains("compact A 4"))
  // A rejected reply is reported as such and changes nothing.
  let before = after.export_snapshot_v2()
  assert_eq(
    match @entry.sync_apply_report(after, "not a reply") {
      ReportApplied(_) => "applied"
      ReportRejected(reason) => reason
    },
    "bad sync reply",
  )
  assert_eq(after.export_snapshot_v2(), before)
}

///|
test "G04: a restarted device keeps its identity and an imported backup writes under the new one" {
  let world = g04_world()
  // Same device: save, restart, write — the next operation time is new.
  let stored = world.a.save_local()
  let progress = @entry.progress_text(world.a)
  let history = @entry.history_payload(world.a)
  let restarted = host_restore(stored, progress, history)
  assert_eq(restarted.writer(), "A")
  assert_eq(restarted.create_card("After restart", "todo"), "A@5")
  assert_eq(restarted.clock(), 5L)
  // The retired device keeps its own writer, and the backup taken before
  // the delete still shows X and W as they were.
  assert_eq(world.c.writer(), "C")
  assert_true(world.backup.contains("card " + world.x + "\n"))
  assert_true(world.backup.contains("card " + world.w + "\n"))
  assert_true(!world.backup.contains("del "))
  // New device from the backup: its own writer, strictly later times.
  let backup_board = match @moonbit-crdt.decode_snapshot(world.backup) {
    @moonbit-crdt.SnapshotResult::Decoded(board) => board
    @moonbit-crdt.SnapshotResult::Failed(_) => panic()
  }
  let e = @moonbit-crdt.Session::start(
    backup_board,
    @moonbit-crdt.ReplicaIdentity::new("E", 0L),
  )
  assert_eq(e.writer(), "E")
  assert_eq(e.create_card("From the new device", "todo"), "E@4")
  // Both keep writing after the merge and the edits survive on both sides.
  assert_true(@moonbit-crdt.sync_pair(restarted, e))
  assert_true(e.rename_card(world.w, "W renamed on E"))
  assert_true(restarted.rename_card(world.y, "Y renamed on A"))
  assert_true(@moonbit-crdt.sync_pair(restarted, e))
  let view = restarted.view().render()
  assert_true(view.contains("Y renamed on A"))
  assert_true(view.contains("W renamed on E"))
  assert_true(view.contains("After restart"))
  assert_true(view.contains("From the new device"))
  assert_eq(e.view().render(), view)
  // `sync_pair` answers with v1 replies, and the v1 path carries a tombstone
  // without its writer (G01 residue), so the v1 snapshots match while the v2
  // forms differ in tombstone metadata only: E can never reclaim on it.
  assert_eq(e.export_snapshot(), restarted.export_snapshot())
  assert_true(e.board().is_deleted(world.x))
  assert_eq(tomb_writer(restarted, world.x), "A")
  assert_eq(tomb_writer(e, world.x), "")
  assert_false(view.contains(world.x))
  assert_false(e.view().render().contains(world.x))
}

///|
test "G04: trimming the change log sends a lagging peer one full snapshot and keeps incremental for the rest" {
  let a = g04_session("g04-trim", "A")
  let _ = a.create_card("First", "todo")
  let _ = a.create_card("Second", "todo")
  let _ = a.create_card("Third", "todo")
  let b = g04_session("g04-trim", "B")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let before = a.export_snapshot_v2()
  match @entry.trim(a, "x") {
    HostTrimmed(_) => fail("a malformed floor was trimmed")
    HostTrimRefused(reason) => assert_true(reason.contains("invalid history floor"))
  }
  assert_eq(a.history_length(), 3)
  match @entry.trim(a, "") {
    HostTrimmed(_) => fail("an empty floor was trimmed")
    HostTrimRefused(reason) => assert_true(reason.contains("invalid history floor"))
  }
  // The peers confirmed A@2: entries up to it may go.
  match @entry.trim(a, "2") {
    HostTrimmed(dropped) => assert_eq(dropped, 2)
    HostTrimRefused(reason) => fail("trim was refused: " + reason)
  }
  assert_eq(a.history_length(), 1)
  assert_eq(a.export_snapshot_v2(), before)
  assert_true(@entry.diagnostics_text(a).contains("history 1"))
  let _ = a.create_card("Fourth", "todo")
  let behind = world_a_answer_for_lag(a, 1L)
  assert_true(behind.contains("fallback 1"))
  assert_true(behind.contains("snapshot "))
  let caught_up = world_a_answer_for_lag(a, 3L)
  assert_true(caught_up.contains("fallback 0"))
  assert_true(!caught_up.contains("snapshot "))
  // The peer at the confirmed watermark keeps receiving incremental replies.
  let reply = a.answer_sync_v2(b.sync_request())
  assert_true(reply.contains("fallback 0"))
  assert_true(reply.contains("Fourth"))
  assert_true(b.apply_sync_reply(reply).is_ok())
  assert_eq(b.view().render(), a.view().render())
}

///|
fn world_a_answer_for_lag(a : @moonbit-crdt.Session, seq : Int64) -> String {
  a.answer_sync_v2(lag_request("g04-trim", "A", seq))
}

///|
/// G04-B: a number beyond `Int64` is invalid text for a roster, a barrier and
/// a history floor.  It used to wrap around: 2^64 + 4 read as 4, which looks
/// like a valid watermark.  `Int64`'s maximum is still a valid number, and
/// nothing changes on a refusal.
test "G04: a number beyond Int64 is invalid text for a roster, a barrier and a history floor" {
  let world = g04_world()
  let before = world.a.export_snapshot_v2()
  let beyond = ["9223372036854775808", "18446744073709551620", "99999999999999999999"]
  for i = 0; i < beyond.length(); i = i + 1 {
    // Wrapped, the middle one confirms A through 4 — the delete itself.
    let roster = "member A v2\nprogress A " + beyond[i] + "\n" +
      v2_report(world.b) +
      v2_report(world.c)
    assert_true(@entry.certify(world.a, roster).has_prefix("refused invalid roster"))
    match @entry.parse_barrier("barrier A " + beyond[i]) {
      Some(_) => fail("a barrier entry beyond Int64 was accepted: " + beyond[i])
      None => ()
    }
    match @entry.trim(world.a, beyond[i]) {
      HostTrimmed(_) => fail("a history floor beyond Int64 was accepted: " + beyond[i])
      HostTrimRefused(reason) => assert_true(reason.contains("invalid history floor"))
    }
    match @entry.compact(world.a, "barrier A " + beyond[i]) {
      HostCompacted(_, _) => fail("a barrier beyond Int64 was compacted: " + beyond[i])
      HostRefused(reason) => assert_true(reason.contains("invalid barrier text"))
    }
  }
  // Int64's maximum is a valid number; the engine then judges it as usual.
  match @entry.parse_barrier("barrier A 9223372036854775807") {
    Some(barrier) => assert_eq(barrier.get("A"), Some(9223372036854775807L))
    None => fail("Int64's maximum must parse")
  }
  match @entry.trim(world.a, "9223372036854775807") {
    HostTrimRefused(reason) => fail("Int64's maximum must be a valid floor: " + reason)
    HostTrimmed(dropped) => assert_eq(dropped, 2)
  }
  assert_eq(world.a.export_snapshot_v2(), before)
  assert_eq(world.a.board().tombstone_count(), 1)
}

///|
/// G04-B: a writer is an ordinary string all along the text contract, also
/// when it is spelled like a property every plain object inherits.
test "G04: a writer named like an Object.prototype property certifies and compacts under its own name" {
  let names = ["__proto__", "constructor", "toString", "hasOwnProperty", "小林-①"]
  for i = 0; i < names.length(); i = i + 1 {
    let name = names[i]
    let device = g04_session("g04-names", name)
    let peer = g04_session("g04-names", "peer")
    let card = device.create_card("card", "todo")
    assert_eq(card, name + "@1")
    assert_true(@moonbit-crdt.sync_pair(device, peer))
    assert_true(device.delete_card(card))
    assert_true(@moonbit-crdt.sync_pair(device, peer))
    let report = @entry.device_report(device, @moonbit-crdt.CompactionCapable)
    assert_true(report.has_prefix("member " + name + " v2\n"))
    assert_true(report.contains("progress " + name + " 2\n"))
    assert_true(report.contains("progress peer 1\n"))
    let certified = @entry.certify(device, v2_report(peer))
    assert_true(certified.has_prefix("authorized\n"))
    assert_true(certified.contains("barrier " + name + " 2"))
    match @entry.compact(device, barrier_part(certified)) {
      HostCompacted(tombstones, log_entries) => {
        assert_eq(tombstones, 1)
        assert_eq(log_entries, 2)
      }
      HostRefused(reason) => fail("compaction under " + name + "'s barrier was refused: " + reason)
    }
    assert_eq(device.board().tombstone_count(), 0)
    assert_true(
      @entry.diagnostics_text(device).contains("barrier " + name + " 2\n"),
    )
    // The engine's own barrier map keeps the name as well.
    assert_eq(device.board().compact_barrier().get(name), Some(2L))
  }
}

///|
/// G04-A: the host's default certifies and compacts in one operation, on the
/// session as it is given.  Every refusal — an invalid roster, a missing
/// confirmation, an unknown or a v1 adapter — carries the certification's own
/// reason, `compact` is never reached, and the session is exactly as it was.
test "G04-A: certify_and_compact refuses an invalid, incomplete, unknown or v1 roster without changing a byte" {
  let world = g04_world()
  let before = world.a.export_snapshot_v2()
  let history_before = world.a.history_length()
  let refusals = [
    ("member A v3\nprogress A 4\n", "invalid roster: expected member <writer> <v2|v1|unknown> lines each followed by progress <writer> <seq> lines"),
    (
      v2_report(world.a) + v2_report(world.c),
      "no confirmation from writer B: the confirmed writer set is not closed",
    ),
    (
      v2_report(world.a) +
      @entry.device_report(world.b, @moonbit-crdt.CompactionCapabilityUnknown) +
      v2_report(world.c),
      "adapter capability unknown for member B",
    ),
    (
      v2_report(world.a) +
      @entry.device_report(world.b, @moonbit-crdt.CompactionLegacyV1) +
      v2_report(world.c),
      "member B runs a v1 adapter that cannot apply compaction barriers",
    ),
  ]
  for i = 0; i < refusals.length(); i = i + 1 {
    let (roster, reason) = refusals[i]
    match @entry.certify_and_compact(world.a, roster) {
      HostCertifyRefused(got) => {
        if got != reason {
          fail("roster " + i.to_string() + " was refused as '" + got + "', not '" + reason + "'")
        }
      }
      HostCertifiedCompaction(barrier, _, _) =>
        fail("roster " + i.to_string() + " was compacted under " + barrier)
    }
    assert_eq(world.a.export_snapshot_v2(), before)
    assert_eq(world.a.history_length(), history_before)
    assert_eq(world.a.board().tombstone_count(), 1)
    assert_eq(@entry.diagnostics_text(world.a).contains("barrier "), false)
  }
  // A complete roster certifies and applies in the same call, and the
  // barrier handed back is the one that ran.
  match @entry.certify_and_compact(world.a, g04_full_roster(world)) {
    HostCertifiedCompaction(barrier, tombstones, log_entries) => {
      assert_eq(barrier, "barrier A 4\nbarrier B 2\nbarrier C 3")
      assert_eq(tombstones, 1)
      assert_eq(log_entries, 2)
    }
    HostCertifyRefused(reason) => fail("the complete roster was refused: " + reason)
  }
  assert_eq(world.a.board().tombstone_count(), 0)
  assert_eq(
    world.a.view().render(),
    "todo\t" + world.y + "\tY\t\ntodo\t" + world.w + "\tW\t",
  )
  assert_eq(
    @entry.diagnostics_text(world.a).contains("barrier A 4\nbarrier B 2\nbarrier C 3\n"),
    true,
  )
}

///|
/// G04-A: a barrier is good only for the state it was computed on.  A learns
/// writer D after a complete certification was shown.  The same roster, handed
/// to `certify_and_compact`, is refused on the state as it is now and changes
/// nothing — while the trusted `compact` still applies the barrier as it was
/// shown.  With D's confirmation the same call compacts.
test "G04-A: a writer learned after a certification was shown makes the next certify_and_compact refuse" {
  // The refusal, then the contrast with the trusted primitive.
  let world = g04_world()
  let roster = g04_full_roster(world)
  let shown = @entry.certify(world.a, roster)
  assert_eq(shown, "authorized\nbarrier A 4\nbarrier B 2\nbarrier C 3")
  let d = g04_session("g04", "D")
  let z = d.create_card("Z", "todo")
  assert_true(@moonbit-crdt.sync_pair(world.a, d))
  let before = world.a.export_snapshot_v2()
  match @entry.certify_and_compact(world.a, roster) {
    HostCertifyRefused(reason) =>
      assert_eq(
        reason,
        "no confirmation from writer D: the confirmed writer set is not closed",
      )
    HostCertifiedCompaction(barrier, _, _) =>
      fail("the roster as shown was compacted under " + barrier)
  }
  assert_eq(world.a.export_snapshot_v2(), before)
  assert_eq(world.a.board().tombstone_count(), 1)
  assert_true(world.a.view().render().contains(z))
  // The trusted primitive does not ask: applied as shown, the barrier
  // reclaims the tombstone while D confirmed nothing.
  match @entry.compact(world.a, barrier_part(shown)) {
    HostCompacted(tombstones, _) => assert_eq(tombstones, 1)
    HostRefused(reason) => fail("the barrier as shown was refused: " + reason)
  }
  assert_eq(world.a.board().tombstone_count(), 0)
  // The refusal, then the same call with the new device's confirmation.
  let fresh = g04_world()
  assert_true(@moonbit-crdt.sync_pair(fresh.a, d))
  match @entry.certify_and_compact(fresh.a, g04_full_roster(fresh)) {
    HostCertifyRefused(reason) =>
      assert_eq(reason, "no confirmation from writer D: the confirmed writer set is not closed")
    HostCertifiedCompaction(barrier, _, _) =>
      fail("the roster without D was compacted under " + barrier)
  }
  assert_eq(fresh.a.board().tombstone_count(), 1)
  match @entry.certify_and_compact(fresh.a, g04_full_roster(fresh) + v2_report(d)) {
    HostCertifiedCompaction(barrier, tombstones, log_entries) => {
      // D confirms A through the delete and nothing of B's or C's own writes
      // (it has only ever pulled from A), so the barrier holds that entry —
      // enough for the delete, and no wider than every report agrees.
      assert_eq(barrier, "barrier A 4")
      assert_eq(tombstones, 1)
      assert_eq(log_entries, 2)
    }
    HostCertifyRefused(reason) => fail("D's confirmation was not enough: " + reason)
  }
  assert_eq(fresh.a.board().tombstone_count(), 0)
  assert_true(fresh.a.view().render().contains(z))
}

///|
test "regression: sync_apply_report reports regressed=false on a non-fallback v2 reply" {
  let a = g04_session("g04-reg", "A")
  let b = g04_session("g04-reg", "B")
  let x = a.create_card("X", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(a.delete_card(x))
  assert_true(@moonbit-crdt.sync_pair(a, b))
  let roster = v2_report(a) + v2_report(b)
  match @entry.certify_and_compact(a, roster) {
    HostCertifiedCompaction(_, tombstones, _) => assert_eq(tombstones, 1)
    HostCertifyRefused(reason) => fail("compaction was refused: " + reason)
  }
  let y = a.create_card("Y", "todo")
  // B is already past the barrier and receives a non-fallback incremental v2 reply.
  let inc_reply = a.answer_sync_v2(b.sync_request())
  assert_true(inc_reply.contains("fallback 0"))
  assert_true(inc_reply.contains("compact A 2"))
  let report = match @entry.sync_apply_report(b, inc_reply) {
    ReportApplied(r) => r
    ReportRejected(reason) => fail("incremental reply was rejected: " + reason)
  }
  assert_false(report.fallback)
  assert_false(report.regressed)
  assert_eq(report.dropped_edits, 0)
  assert_true(b.view().render().contains(y))
}
