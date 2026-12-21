// Upgrade / long-offline matrix (D01).
//
// These tests pin the v1 artifacts released engines produced: synthetic legacy
// samples and the real 0.1.0 registry snapshot in `samples/releases/0.1.0/`.
// A new engine must read both, keep editing without reusing an operation time,
// catch up after a restart, and survive a dropped history.

const LEGACY_SNAPSHOT : String = "moonbit-crdt-board-snapshot\nversion 1\ndoc board-legacy\nclock 2\ncard L@1\ntitle 1 0 L Legacy\ncolumn 1 0 L todo\ntaglive old L#0\ntagcount L 1\nend\n"

const LEGACY_LOCAL : String = "moonbit-crdt-board-local\nversion 1\nwriter L\nclock 2\nsnapshot\n" + LEGACY_SNAPSHOT

///|
// Bytes produced by a consumer that installed kkkkikun/moonbit-crdt@0.1.0
// from the registry (see samples/releases/0.1.0/README.md).
const RELEASE_0_1_0_SNAPSHOT : String = "moonbit-crdt-board-snapshot\nversion 1\ndoc board-release-0.1.0\nclock 8\ndel R@5\ncard R@1\ntitle 2 0 R Released\ncolumn 3 0 R doing\ntaglive v0.1.0 R#0\ntagcount R 1\ncard R@5\ntitle 5 0 R Gone\ncolumn 5 0 R todo\ncard S@6\ntitle 6 0 S Peer%20card\ncolumn 6 0 S backlog\ntaglive peer S#0\ntagcount S 1\nend\n"

///|
fn upgrade_title(s : @moonbit-crdt.Session, id : String) -> String {
  match s.view().find(id) {
    Some(card) => card.title()
    None => "<missing>"
  }
}

///|
test "D01: a v1 legacy snapshot is read by a new writer and survives a restart" {
  let board = match @moonbit-crdt.decode_snapshot(LEGACY_SNAPSHOT).board() {
    Some(b) => b
    None => panic()
  }
  assert_eq(board.view().render(), "todo\tL@1\tLegacy\told")
  let fresh = @moonbit-crdt.Session::start(
    board,
    @moonbit-crdt.ReplicaIdentity::new("N", 0L),
  )
  let new_id = fresh.create_card("New", "todo")
  assert_eq(new_id, "N@3")
  assert_eq(upgrade_title(fresh, "L@1"), "Legacy")
  assert_eq(fresh.view().length(), 2)
  // Re-reading the legacy snapshot must not change either card.
  assert_true(fresh.receive_snapshot(LEGACY_SNAPSHOT).is_ok())
  assert_eq(fresh.view().length(), 2)
  let record = match @moonbit-crdt.decode_local(fresh.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  let resumed = @moonbit-crdt.Session::restore(record)
  assert_eq(resumed.writer(), "N")
  assert_eq(resumed.clock(), 3L)
  let later = resumed.create_card("Later", "doing")
  assert_eq(later, "N@4")
  assert_eq(upgrade_title(resumed, new_id), "New")
  assert_eq(upgrade_title(resumed, "L@1"), "Legacy")
  // A snapshot re-read by the same v1 codec is byte-stable.
  let encoded = resumed.export_snapshot()
  let again = match @moonbit-crdt.decode_snapshot(encoded).board() {
    Some(b) => b
    None => panic()
  }
  assert_eq(again.encode_snapshot(), encoded)
  // Public 0.2.0 registry export, samples/releases/0.2.0/board_snapshot_v2.txt.
  let published = "moonbit-crdt-board-snapshot\nversion 2\ndoc registry-demo\nclock 2\ncard A@1\ntitle 2 0 A Registry%20v2\ncolumn 1 0 A todo\ntaglive formal B#0\ntagcount B 1\nend\n"
  let board_v2 = match @moonbit-crdt.decode_snapshot(published).board() {
    Some(b) => b
    None => panic()
  }
  let imported = @moonbit-crdt.Session::start(
    board_v2,
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  assert_eq(imported.view().render(), "todo\tA@1\tRegistry v2\tformal")
  assert_true(imported.move_card("A@1", "done"))
  let saved = match @moonbit-crdt.decode_local(imported.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  let restored = @moonbit-crdt.Session::restore(saved)
  assert_true(restored.receive_snapshot(published).is_ok())
  assert_eq(restored.view().render(), "done\tA@1\tRegistry v2\tformal")
  assert_eq(restored.create_card("Next", "todo"), "C@4")
  // The real 0.1.0 registry snapshot decodes to the same user-visible state.
  let release = match @moonbit-crdt.decode_snapshot(RELEASE_0_1_0_SNAPSHOT).board() {
    Some(b) => b
    None => panic()
  }
  assert_eq(
    release.view().render(),
    "backlog\tS@6\tPeer card\tpeer\ndoing\tR@1\tReleased\tv0.1.0",
  )
  match release.view().find("R@5") {
    None => ()
    Some(_) => panic()
  }
  let upgraded = @moonbit-crdt.Session::start(
    release,
    @moonbit-crdt.ReplicaIdentity::new("U", 0L),
  )
  assert_eq(upgraded.clock(), 8L)
  assert_eq(upgraded.create_card("After release", "todo"), "U@9")
  assert_true(upgraded.rename_card("R@1", "Released v2"))
  assert_eq(upgrade_title(upgraded, "R@1"), "Released v2")
  assert_eq(upgrade_title(upgraded, "S@6"), "Peer card")
  assert_true(upgraded.receive_snapshot(RELEASE_0_1_0_SNAPSHOT).is_ok())
  match upgraded.view().find("R@5") {
    None => ()
    Some(_) => panic()
  }
  let release_record = match @moonbit-crdt.decode_local(upgraded.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  let release_restart = @moonbit-crdt.Session::restore(release_record)
  assert_eq(release_restart.clock(), 10L)
  assert_eq(release_restart.create_card("Next", "doing"), "U@11")
  assert_eq(upgrade_title(release_restart, "R@1"), "Released v2")
}

///|
test "D01: an old local record resumes its clock and catches up offline" {
  let record = match @moonbit-crdt.decode_local(LEGACY_LOCAL).record() {
    Some(r) => r
    None => panic()
  }
  let resumed = @moonbit-crdt.Session::restore(record)
  assert_eq(resumed.writer(), "L")
  assert_eq(resumed.clock(), 2L)
  let peer = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-legacy"),
    @moonbit-crdt.ReplicaIdentity::new("P", 0L),
  )
  assert_true(peer.receive_snapshot(LEGACY_SNAPSHOT).is_ok())
  assert_eq(peer.clock(), 2L)
  assert_true(resumed.rename_card("L@1", "Legacy v2"))
  let peer_card = peer.create_card("Peer card", "doing")
  assert_eq(peer_card, "P@3")
  assert_true(@moonbit-crdt.sync_pair(resumed, peer))
  assert_eq(upgrade_title(resumed, "L@1"), "Legacy v2")
  assert_eq(upgrade_title(peer, "L@1"), "Legacy v2")
  assert_eq(upgrade_title(resumed, peer_card), "Peer card")
  assert_eq(upgrade_title(peer, peer_card), "Peer card")
  assert_eq(resumed.export_snapshot(), peer.export_snapshot())
  // Restarting again continues after the highest observed write time.
  let record2 = match @moonbit-crdt.decode_local(resumed.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  let again = @moonbit-crdt.Session::restore(record2)
  assert_eq(again.clock(), 3L)
  assert_eq(again.create_card("Again", "todo"), "L@4")
  assert_eq(upgrade_title(again, "L@1"), "Legacy v2")
}

///|
test "D01: a long history that is dropped falls back and then resumes incrementally" {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-growth"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-growth"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let id = a.create_card("Card", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_eq(b.synced_through("A"), 1L)
  let mut k = 0
  while k < 300 {
    assert_true(a.rename_card(id, "v\{k}"))
    k = k + 1
  }
  let first = a.answer_sync(b.sync_request())
  assert_true(first.contains("fallback 0"))
  assert_true(b.apply_sync_reply(first).is_ok())
  assert_eq(upgrade_title(b, id), "v299")
  assert_eq(b.synced_through("A"), 301L)
  k = 0
  while k < 200 {
    assert_true(a.rename_card(id, "w\{k}"))
    k = k + 1
  }
  // The peer is 200 changes behind and the retained log is discarded.
  a.forget_history()
  assert_eq(a.history_length(), 0)
  let second = a.answer_sync(b.sync_request())
  assert_true(second.contains("fallback 1"))
  assert_true(b.apply_sync_reply(second).is_ok())
  assert_eq(upgrade_title(b, id), "w199")
  assert_eq(a.export_snapshot(), b.export_snapshot())
  assert_eq(b.synced_through("A"), a.clock())
  // The next change is contiguous with the fallback watermark.
  assert_true(a.rename_card(id, "after growth"))
  let third = a.answer_sync(b.sync_request())
  assert_true(third.contains("fallback 0"))
  assert_true(b.apply_sync_reply(third).is_ok())
  assert_eq(upgrade_title(b, id), "after growth")
  assert_eq(a.export_snapshot(), b.export_snapshot())
}
