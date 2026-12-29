// Recovery safety (G07-1 / D1, G07-2 / D4, G07-3 / D8, G07-6).
//
// Each test walks a concrete multi-replica recovery scenario — including the
// failure modes captured by the G05 minimal traces — and asserts concrete
// user-visible fields, tombstones, progress watermarks, and refusals.

///|
fn decode_local_record(text : String) -> @moonbit-crdt.LocalRecord raise Error {
  match @moonbit-crdt.decode_local(text).record() {
    Some(r) => r
    None => fail("expected valid local record")
  }
}

///|
/// G07-1 (D1) + G07-2 (D4): corresponds to `samples/joint_v3_rollback_reuse_seq.txt`.
/// Under the old rule, rolling A back to `s1` under the same writer reused
/// `A@2` for a different card Z while B already held `A@2` = Y.
/// Restoring `s1` via `restore_as_recovery` under a new writer `A2` blocks
/// writes until full merge from B recovers `A@2` (Y), and then creating Z
/// allocates a fresh id `A2@3` so both Y and Z survive on both replicas.
test "G07-1/G07-2: backup recovery assigns a new writer and prevents sequence reuse" {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-reuse"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-reuse"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let x = a.create_card("X", "todo")
  assert_eq(x, "A@1")
  let saved_s1 = a.save_local()
  let y = a.create_card("Y", "todo")
  assert_eq(y, "A@2")
  // B pulls A's operations up to A@2.
  assert_true(b.apply_sync_reply(a.answer_sync_v2(b.sync_request())).is_ok())
  assert_eq(b.synced_through("A"), 2L)

  // A restores old backup s1 using the safe recovery entry with a fresh identity A2.
  let rec_s1 = decode_local_record(saved_s1)
  // Reusing the old writer or an empty/existing writer is refused.
  assert_true(@moonbit-crdt.Session::restore_as_recovery(rec_s1, "") is Err(_))
  assert_true(@moonbit-crdt.Session::restore_as_recovery(rec_s1, "A") is Err(_))
  let a_rec = match @moonbit-crdt.Session::restore_as_recovery(rec_s1, "A2") {
    Ok(s) => s
    Err(e) => fail("unexpected recovery error: " + e)
  }
  assert_true(a_rec.is_recovering())
  assert_eq(a_rec.writer(), "A2")

  // G07-2: writes are blocked while recovering and leave state untouched.
  let snap_before = a_rec.export_snapshot_v2()
  assert_eq(
    a_rec.try_create_card("Z", "todo"),
    Err(@moonbit-crdt.WriteRefusal::Recovering),
  )
  assert_eq(a_rec.create_card("Z", "todo"), "")
  assert_eq(
    a_rec.try_rename_card(x, "X2"),
    Err(@moonbit-crdt.WriteRefusal::Recovering),
  )
  assert_eq(
    a_rec.try_move_card(x, "doing"),
    Err(@moonbit-crdt.WriteRefusal::Recovering),
  )
  assert_eq(
    a_rec.try_add_tag(x, "t"),
    Err(@moonbit-crdt.WriteRefusal::Recovering),
  )
  assert_eq(
    a_rec.try_remove_tag(x, "t"),
    Err(@moonbit-crdt.WriteRefusal::Recovering),
  )
  assert_eq(
    a_rec.try_delete_card(x),
    Err(@moonbit-crdt.WriteRefusal::Recovering),
  )
  assert_eq(a_rec.export_snapshot_v2(), snap_before)

  // Full merge via pull-only request (empty `have` -> `no-progress` fallback).
  let req = a_rec.sync_request()
  assert_false(req.contains("have "))
  assert_eq(b.sync_decision(req).label(), "no-progress")
  let reply = b.answer_sync_v2(req)
  assert_true(reply.contains("fallback 1"))
  assert_true(a_rec.apply_sync_reply(reply).is_ok())
  // A@2 (Y) is recovered before any new write happens.
  assert_eq(
    a_rec.view().render(),
    "todo\tA@1\tX\t\ntodo\tA@2\tY\t",
  )

  // Exit recovery and write Z: gets fresh id A2@3 (never collides with A@2).
  a_rec.finish_recovery()
  assert_false(a_rec.is_recovering())
  let z = match a_rec.try_create_card("Z", "todo") {
    Ok(id) => id
    Err(e) => fail("write after recovery failed: " + e.message())
  }
  assert_eq(z, "A2@3")
  // Sync both ways: both replicas show X, Y, and Z identically.
  assert_true(b.apply_sync_reply(a_rec.answer_sync_v2(b.sync_request())).is_ok())
  assert_true(a_rec.apply_sync_reply(b.answer_sync_v2(a_rec.sync_request())).is_ok())
  let expected = "todo\tA2@3\tZ\t\ntodo\tA@1\tX\t\ntodo\tA@2\tY\t"
  assert_eq(a_rec.view().render(), expected)
  assert_eq(b.view().render(), expected)
  assert_eq(a_rec.export_snapshot_v2(), b.export_snapshot_v2())
}

///|
/// G07-2 (D4): corresponds to `samples/joint_v3_rollback_pull_only.txt` and
/// `samples/joint_v3_rollback_stale_backup.txt`.  Even a pull-only host (no
/// push channel) recovers both lost live cards and lost tombstones from peers
/// because `sync_request()` during recovery omits `have` lines and forces a
/// `no-progress` full snapshot from every peer.
test "G07-2: pull-only host recovers lost cards and tombstones via empty-progress full merge" {
  // Part 1: pull-only recovery of lost card A@3 (Y) held by B.
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-pull"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-pull"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let w = b.create_card("W", "todo")
  assert_true(a.apply_sync_reply(b.answer_sync_v2(a.sync_request())).is_ok())
  let x = a.create_card("X", "todo")
  let saved_s1 = a.save_local()
  let y = a.create_card("Y", "todo")
  assert_eq(y, "A@3")
  assert_true(b.apply_sync_reply(a.answer_sync_v2(b.sync_request())).is_ok())

  let a_rec = match
    @moonbit-crdt.Session::restore_as_recovery(decode_local_record(saved_s1), "A2") {
    Ok(s) => s
    Err(e) => fail(e)
  }
  assert_false(a_rec.board().has_card(y))
  let reply = b.answer_sync_v2(a_rec.sync_request())
  assert_true(reply.contains("fallback 1"))
  assert_true(a_rec.apply_sync_reply(reply).is_ok())
  a_rec.finish_recovery()
  assert_eq(
    a_rec.view().render(),
    "todo\t" + x + "\tX\t\ntodo\t" + y + "\tY\t\ntodo\t" + w + "\tW\t",
  )

  // Part 2: stale-backup scenario — B deleted A@1, saved a backup that A
  // imported, then B rolled back to s1.  Under G07-2 B recovers as B2 and
  // pulls full state from A, re-acquiring the delete tombstone of A@1.
  let a2 = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-stale"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b2 = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-stale"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let alpha = a2.create_card("Alpha", "todo")
  let beta = b2.create_card("Beta", "doing")
  assert_true(a2.apply_sync_reply(b2.answer_sync_v2(a2.sync_request())).is_ok())
  assert_true(b2.apply_sync_reply(a2.answer_sync_v2(b2.sync_request())).is_ok())
  let b_s1 = b2.save_local()
  assert_true(b2.delete_card(alpha))
  let b_snap = b2.export_snapshot_v2()
  assert_true(a2.receive_snapshot(b_snap).is_ok())
  assert_true(a2.board().is_deleted(alpha))

  let b_rec = match
    @moonbit-crdt.Session::restore_as_recovery(decode_local_record(b_s1), "B2") {
    Ok(s) => s
    Err(e) => fail(e)
  }
  // Before full merge, b_rec still sees Alpha.
  assert_true(b_rec.view().render().contains(alpha))
  let from_a = a2.answer_sync_v2(b_rec.sync_request())
  assert_true(from_a.contains("fallback 1"))
  assert_true(b_rec.apply_sync_reply(from_a).is_ok())
  b_rec.finish_recovery()
  // After full merge, Alpha is deleted on B2 too and Beta remains intact.
  assert_true(b_rec.board().is_deleted(alpha))
  assert_eq(b_rec.board().tombstone_count(), 1)
  assert_eq(b_rec.view().render(), "doing\t" + beta + "\tBeta\t")
  assert_eq(a2.view().render(), "doing\t" + beta + "\tBeta\t")
}

///|
/// G07-3 (D8): corresponds to `samples/joint_v3_rollback_progress.txt`.
/// While C is recovering, C refuses to serve sync replies (`error recovering`)
/// or guarded snapshots (`try_export_snapshot`), so peer A pulling from C
/// cannot advance A's progress watermark past C's lost operations or compact
/// based on incomplete state.
test "G07-3: a recovering session refuses to serve sync replies or guarded snapshots" {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-serve"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-serve"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let c = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-serve"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  let p = a.create_card("P", "todo")
  assert_true(c.apply_sync_reply(a.answer_sync_v2(c.sync_request())).is_ok())
  let c_s1 = c.save_local()
  let x = c.create_card("X", "todo")
  assert_eq(x, "C@2")
  assert_true(b.apply_sync_reply(c.answer_sync_v2(b.sync_request())).is_ok())
  assert_true(b.board().has_card(x))

  // C recovers from s1 as C2.
  let c_rec = match
    @moonbit-crdt.Session::restore_as_recovery(decode_local_record(c_s1), "C2") {
    Ok(s) => s
    Err(e) => fail(e)
  }
  // C2 refuses guarded snapshot export, sync_decision, answer_sync, and compaction.
  assert_eq(
    c_rec.try_export_snapshot(),
    Err(@moonbit-crdt.WriteRefusal::Recovering),
  )
  assert_eq(
    c_rec.try_export_snapshot_v2(),
    Err(@moonbit-crdt.WriteRefusal::Recovering),
  )
  let a_req = a.sync_request()
  assert_eq(c_rec.sync_decision(a_req).label(), "recovering")
  let reply_v1 = c_rec.answer_sync(a_req)
  let reply_v2 = c_rec.answer_sync_v2(a_req)
  assert_true(reply_v1.contains("error recovering"))
  assert_true(reply_v2.contains("error recovering"))
  // Peer A applying the refusal gets SyncFailed and its state/progress do not move.
  let a_before = a.export_snapshot_v2()
  let a_seen_c = a.synced_through("C")
  let a_seen_c2 = a.synced_through("C2")
  let res = a.apply_sync_reply(reply_v2)
  assert_false(res.is_ok())
  assert_true(res.error_message().contains("recovering"))
  assert_eq(a.export_snapshot_v2(), a_before)
  assert_eq(a.synced_through("C"), a_seen_c)
  assert_eq(a.synced_through("C2"), a_seen_c2)
  // Compaction & certification are also refused while recovering.
  assert_false(c_rec.compact(Map([])).is_ok())
  assert_false(
    c_rec
      .certify_compaction([
        @moonbit-crdt.MemberConfirmation::new(
          "A",
          @moonbit-crdt.CompactionCapable,
          Map([]),
        ),
      ])
      .is_authorized(),
  )

  // Once C2 completes full merges from A and B and finishes recovery,
  // C2 recovers C@2 (X) and can serve A cleanly so all three converge.
  assert_true(c_rec.apply_sync_reply(a.answer_sync_v2(c_rec.sync_request())).is_ok())
  assert_true(c_rec.apply_sync_reply(b.answer_sync_v2(c_rec.sync_request())).is_ok())
  c_rec.finish_recovery()
  assert_true(c_rec.try_export_snapshot_v2() is Ok(_))
  assert_true(a.apply_sync_reply(c_rec.answer_sync_v2(a.sync_request())).is_ok())
  assert_true(b.apply_sync_reply(a.answer_sync_v2(b.sync_request())).is_ok())
  let expected = "todo\t" + p + "\tP\t\ntodo\t" + x + "\tX\t"
  assert_eq(a.view().render(), expected)
  assert_eq(b.view().render(), expected)
  assert_eq(c_rec.view().render(), expected)
}

///|
/// G07-6: a session whose logical clock was saturated at Int64 max (e.g. by a
/// saturated peer reply or saved record with inflated clock_hint) recovers
/// writability by switching to a fresh writer identity via the same recovery
/// mechanism; a board whose actual card timestamps already sit at Int64 max
/// refuses cleanly instead of silently losing LWW updates.
test "G07-6: saturated-clock session recovers under a new writer when card timestamps are below max" {
  let max_i64 = 9223372036854775807L
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-clock"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let x = a.create_card("X", "todo")
  assert_eq(x, "A@1")

  // Simulate a saturated peer reply lifting A's clock to Int64 max while the
  // card timestamps themselves stay at 1.
  let peer_reply = "moonboard-sync-reply-v2\ndoc g07-clock\nwriter P\nclock 9223372036854775807\nfallback 0\nend\n"
  assert_true(a.apply_sync_reply(peer_reply).is_ok())
  assert_eq(a.clock(), max_i64)
  assert_eq(
    a.try_create_card("Blocked", "todo"),
    Err(@moonbit-crdt.WriteRefusal::ClockExhausted),
  )

  // Recover via new writer identity A2 (same mechanism as D1).
  let a2 = match a.recover_with_new_writer("A2") {
    Ok(s) => s
    Err(e) => fail("unexpected recovery error: " + e)
  }
  assert_true(a2.is_recovering())
  assert_eq(a2.writer(), "A2")
  assert_eq(a2.clock(), 1L)
  // Exit recovery and verify both new card creation and LWW rename win cleanly.
  a2.finish_recovery()
  let y = match a2.try_create_card("Y", "doing") {
    Ok(id) => id
    Err(e) => fail(e.message())
  }
  assert_eq(y, "A2@2")
  assert_true(a2.try_rename_card(x, "X-updated") is Ok(_))
  assert_eq(
    a2.view().render(),
    "doing\tA2@2\tY\t\ntodo\tA@1\tX-updated\t",
  )

  // Contrast: if a card itself was created at Int64 max, switching writer
  // cannot allocate a strictly later LWW wall clock and must refuse explicitly.
  let sat = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g07-clock-sat"),
    @moonbit-crdt.ReplicaIdentity::new("S", max_i64 - 1L),
  )
  let sat_id = match sat.try_create_card("AtMax", "todo") {
    Ok(id) => id
    Err(e) => fail(e.message())
  }
  assert_eq(sat_id, "S@9223372036854775807")
  assert_true(sat.recover_with_new_writer("S2") is Err(_))
}
