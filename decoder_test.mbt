// G02: snapshot decoder in-place maps (B2).  The decoder writes the cards,
// deleted and compact maps once and assembles the board at the end; the wire
// format and all failure paths stay unchanged.  These tests pin the
// duplicate-line behaviour and the reject-without-mutation contract.

///|
test "G02: duplicate card, del and compact lines keep the documented result" {
  // Duplicate card id: the last card block wins (Map.set overwrite).
  // Duplicate del id: the last del line wins.
  // Duplicate compact writer: the larger sequence wins (same as the merge).
  let text = "moonbit-crdt-board-snapshot\nversion 2\ndoc g02-dup\nclock 3\n" +
    "compact A 2\ncompact A 5\ncompact A 3\n" +
    "del A@2 A 2\ndel A@2 B 9\n" +
    "card A@1\ntitle 1 0 A First\ncolumn 1 0 A todo\n" +
    "card A@1\ntitle 3 0 A Second\ncolumn 2 0 A done\n" +
    "end\n"
  match @moonbit-crdt.decode_snapshot(text) {
    @moonbit-crdt.SnapshotResult::Decoded(board) => {
      match board.compact_barrier().get("A") {
        Some(seq) => assert_eq(seq, 5L)
        None => assert_true(false)
      }
      match board.tombstone("A@2") {
        Some(t) => {
          assert_eq(t.writer(), "B")
          assert_eq(t.seq(), 9L)
        }
        None => assert_true(false)
      }
      assert_eq(board.view().render(), "done\tA@1\tSecond\t")
    }
    @moonbit-crdt.SnapshotResult::Failed(_) => assert_true(false)
  }
  // A duplicate v1 del line also keeps the last entry (unknown source).
  let v1 = "moonbit-crdt-board-snapshot\nversion 1\ndoc g02-dup\nclock 1\n" +
    "del X\ndel X\ncard S@1\ntitle 1 0 S Stay\ncolumn 1 0 S todo\nend\n"
  match @moonbit-crdt.decode_snapshot(v1) {
    @moonbit-crdt.SnapshotResult::Decoded(board) => {
      match board.tombstone("X") {
        Some(t) => assert_eq(t.writer(), "")
        None => assert_true(false)
      }
      assert_eq(board.view().render(), "todo\tS@1\tStay\t")
    }
    @moonbit-crdt.SnapshotResult::Failed(_) => assert_true(false)
  }
}

///|
test "G02: malformed snapshots are rejected and leave the session untouched" {
  let session = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g02-err"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let id = session.create_card("Keep", "todo")
  let _ = session.add_tag(id, "stable")
  let before = session.export_snapshot()
  let malformed = [
    "moonbit-crdt-board-snapshot\nversion 3\ndoc g02-err\nclock 1\nend\n",
    "moonbit-crdt-board-snapshot\nversion 2\ndoc g02-err\nclock 1\ncompact A\nend\n",
    "moonbit-crdt-board-snapshot\nversion 2\ndoc g02-err\nclock 1\ndel X A 1\n",
    "moonbit-crdt-board-snapshot\nversion 2\ndoc g02-err\nclock 1\ncard A@9\ntitle 1 0 A Bad\n",
    "moonbit-crdt-board-snapshot\nversion 1\ndoc g02-err\nclock 1\ndel X A 1\nend\n",
  ]
  for text in malformed.iter() {
    match @moonbit-crdt.decode_snapshot(text) {
      @moonbit-crdt.SnapshotResult::Failed(_) => ()
      @moonbit-crdt.SnapshotResult::Decoded(_) => assert_true(false)
    }
    assert_true(!session.receive_snapshot(text).is_ok())
    assert_eq(session.export_snapshot(), before)
    assert_eq(session.view().render(), "todo\tA@1\tKeep\tstable")
  }
}
