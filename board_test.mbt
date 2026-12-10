// Integration tests for the v0.2 offline board (A02–A06).
//
// Every test asserts concrete user-visible data (a title, a column, a tag, a
// card id) *and* final convergence (the two replicas' snapshots are equal).
// Comparing convergence alone would miss the case where both replicas lose the
// same edit.

///|
fn must_merge(s : @moonbit-crdt.Session, snapshot : String) -> Unit raise Error {
  let result = s.receive_snapshot(snapshot)
  assert_true(result.is_ok())
}

///|
fn title_of(s : @moonbit-crdt.Session, id : String) -> String {
  match s.view().find(id) {
    Some(card) => card.title()
    None => "<missing>"
  }
}

///|
fn column_of(s : @moonbit-crdt.Session, id : String) -> String {
  match s.view().find(id) {
    Some(card) => card.column()
    None => "<missing>"
  }
}

///|
fn tags_of(s : @moonbit-crdt.Session, id : String) -> Array[String] {
  match s.view().find(id) {
    Some(card) => card.tags()
    None => []
  }
}

///|
fn has_tag(s : @moonbit-crdt.Session, id : String, tag : String) -> Bool {
  match s.view().find(id) {
    Some(card) => card.has_tag(tag)
    None => false
  }
}

///|
fn fresh_boards() -> (@moonbit-crdt.Session, @moonbit-crdt.Session) {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-1"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-1"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  (a, b)
}

///|
test "A02: two replicas creating the same title get distinct stable ids" {
  let (a, b) = fresh_boards()
  let id_a = a.create_card("Roadmap", "backlog")
  assert_eq(id_a, "A@1")
  must_merge(b, a.export_snapshot())
  let id_b = b.create_card("Roadmap", "backlog")
  assert_eq(id_b, "B@2")
  assert_true(id_a != id_b)
  assert_eq(a.view().length(), 1)
  assert_eq(b.view().length(), 2)
  assert_eq(title_of(b, id_a), "Roadmap")
  assert_eq(title_of(b, id_b), "Roadmap")
  must_merge(a, b.export_snapshot())
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "A02: after receiving a later time the next write is strictly later" {
  let (a, b) = fresh_boards()
  let id = a.create_card("Roadmap", "backlog")
  must_merge(b, a.export_snapshot())
  assert_true(b.rename_card(id, "v2"))
  assert_true(b.rename_card(id, "v3"))
  assert_true(b.rename_card(id, "v4"))
  assert_eq(b.clock(), 4L)
  must_merge(a, b.export_snapshot())
  assert_eq(a.clock(), 4L)
  let later = a.create_card("Later", "todo")
  assert_eq(later, "A@5")
  assert_eq(a.clock(), 5L)
  assert_eq(title_of(a, id), "v4")
  assert_eq(title_of(a, later), "Later")
}

///|
test "A03 story 1: concurrent title and column edits are both preserved" {
  let (a, b) = fresh_boards()
  let id = a.create_card("Roadmap", "backlog")
  must_merge(b, a.export_snapshot())
  assert_true(a.rename_card(id, "Roadmap Q1"))
  assert_true(b.move_card(id, "doing"))
  let snap_a = a.export_snapshot()
  let snap_b = b.export_snapshot()
  must_merge(a, snap_b)
  must_merge(b, snap_a)
  assert_eq(title_of(a, id), "Roadmap Q1")
  assert_eq(column_of(a, id), "doing")
  assert_eq(title_of(b, id), "Roadmap Q1")
  assert_eq(column_of(b, id), "doing")
  assert_eq(a.view().render(), "doing\tA@1\tRoadmap Q1\t")
  assert_eq(a.export_snapshot(), b.export_snapshot())
  // Duplicate and re-ordered delivery must not change anything.
  must_merge(a, snap_a)
  must_merge(a, snap_b)
  must_merge(b, snap_b)
  must_merge(b, snap_a)
  assert_eq(a.view().render(), "doing\tA@1\tRoadmap Q1\t")
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "A03 story 2a: a later timestamp wins the same title" {
  let (a, b) = fresh_boards()
  let id = a.create_card("Roadmap", "backlog")
  must_merge(b, a.export_snapshot())
  // B's injected clock is ahead: its next write is at wall 5.
  let b_late = @moonbit-crdt.Session::start(
    b.board(),
    @moonbit-crdt.ReplicaIdentity::new("B", 4L),
  )
  assert_true(b_late.rename_card(id, "Beta"))
  assert_true(a.rename_card(id, "Alpha"))
  must_merge(a, b_late.export_snapshot())
  must_merge(b_late, a.export_snapshot())
  assert_eq(title_of(a, id), "Beta")
  assert_eq(title_of(b_late, id), "Beta")
  assert_eq(a.export_snapshot(), b_late.export_snapshot())
}

///|
test "A03 story 2b: an equal wall time is broken by the writer id" {
  let (a, b) = fresh_boards()
  let id = a.create_card("Roadmap", "backlog")
  must_merge(b, a.export_snapshot())
  assert_true(a.rename_card(id, "Alpha"))
  assert_true(b.rename_card(id, "Beta"))
  must_merge(a, b.export_snapshot())
  must_merge(b, a.export_snapshot())
  // (2,0,"B") > (2,0,"A") in plain lexical order.
  assert_eq(title_of(a, id), "Beta")
  assert_eq(title_of(b, id), "Beta")
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "A04: a concurrent tag add survives an observed tag removal" {
  let (a, b) = fresh_boards()
  let id = a.create_card("Roadmap", "backlog")
  must_merge(b, a.export_snapshot())
  assert_true(a.add_tag(id, "urgent"))
  must_merge(b, a.export_snapshot())
  assert_true(has_tag(b, id, "urgent"))
  // A removes the dot it has observed; B concurrently adds a fresh dot.
  assert_true(a.remove_tag(id, "urgent"))
  assert_true(b.add_tag(id, "urgent"))
  must_merge(a, b.export_snapshot())
  must_merge(b, a.export_snapshot())
  assert_eq(tags_of(a, id), ["urgent"])
  assert_eq(tags_of(b, id), ["urgent"])
  assert_eq(a.export_snapshot(), b.export_snapshot())
  // Once A has observed B's dot, removing again is durable on both sides.
  assert_true(a.remove_tag(id, "urgent"))
  must_merge(b, a.export_snapshot())
  assert_eq(tags_of(a, id), [])
  assert_eq(tags_of(b, id), [])
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "A04: a deleted card is not resurrected by late edits or old snapshots" {
  let (a, b) = fresh_boards()
  let id = a.create_card("Roadmap", "backlog")
  let initial = a.export_snapshot()
  must_merge(b, initial)
  assert_true(a.delete_card(id))
  assert_true(b.rename_card(id, "Roadmap Q1"))
  must_merge(a, b.export_snapshot())
  must_merge(b, a.export_snapshot())
  assert_eq(a.view().length(), 0)
  assert_eq(b.view().length(), 0)
  assert_eq(a.export_snapshot(), b.export_snapshot())
  // A same-title card gets a new id and is visible.
  let new_id = b.create_card("Roadmap", "backlog")
  assert_eq(new_id, "B@3")
  assert_true(new_id != id)
  must_merge(a, b.export_snapshot())
  must_merge(b, a.export_snapshot())
  assert_eq(a.view().render(), "backlog\tB@3\tRoadmap\t")
  assert_eq(b.view().render(), "backlog\tB@3\tRoadmap\t")
  assert_eq(a.export_snapshot(), b.export_snapshot())
  // Re-delivering the pre-deletion snapshot must not bring the old card back.
  must_merge(a, initial)
  must_merge(b, initial)
  assert_eq(a.view().render(), "backlog\tB@3\tRoadmap\t")
  assert_eq(b.view().render(), "backlog\tB@3\tRoadmap\t")
}

///|
test "A05: snapshot round-trip then editing equals the uninterrupted path" {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-1"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let id = a.create_card("Roadmap", "backlog")
  assert_true(a.rename_card(id, "Roadmap v2"))
  assert_true(a.add_tag(id, "urgent"))
  assert_true(a.move_card(id, "doing"))
  let decoded = @moonbit-crdt.decode_snapshot(a.export_snapshot())
  let board = match decoded.board() {
    Some(b) => b
    None => panic()
  }
  let restored = @moonbit-crdt.Session::start(
    board,
    @moonbit-crdt.ReplicaIdentity::new("A", a.clock()),
  )
  assert_true(a.rename_card(id, "Next"))
  assert_true(restored.rename_card(id, "Next"))
  assert_eq(a.export_snapshot(), restored.export_snapshot())
  assert_eq(restored.view().render(), "doing\tA@1\tNext\turgent")
  assert_eq(column_of(restored, id), "doing")
  assert_true(has_tag(restored, id, "urgent"))
}

const SAMPLE_SNAPSHOT : String = "moonbit-crdt-board-snapshot\nversion 1\ndoc board-1\nclock 2\ncard A@1\ntitle 1 0 A Roadmap\ncolumn 1 0 A backlog\ntaglive urgent A#0\ntagcount A 1\nend\n"

///|
test "A05: the fixed v1 sample decodes and the encoder reproduces it" {
  let decoded = @moonbit-crdt.decode_snapshot(SAMPLE_SNAPSHOT)
  let board = match decoded.board() {
    Some(b) => b
    None => panic()
  }
  assert_eq(board.view().render(), "backlog\tA@1\tRoadmap\turgent")
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-1"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let id = a.create_card("Roadmap", "backlog")
  assert_true(a.add_tag(id, "urgent"))
  assert_eq(a.export_snapshot(), SAMPLE_SNAPSHOT)
}

///|
test "A05: unknown version, truncation and wrong document are errors" {
  let sample = SAMPLE_SNAPSHOT
  let bad_version = "moonbit-crdt-board-snapshot\nversion 99\ndoc board-1\nclock 0\nend\n"
  let truncated = "moonbit-crdt-board-snapshot\nversion 1\ndoc board-1\nclock 2\ncard A@1\n"
  let version_result = @moonbit-crdt.decode_snapshot(bad_version)
  assert_true(version_result.is_failed())
  assert_true(version_result.error_message().contains("unknown snapshot version: 99"))
  let truncated_result = @moonbit-crdt.decode_snapshot(truncated)
  assert_true(truncated_result.is_failed())
  assert_true(truncated_result.error_message().contains("truncated"))
  let wrong = @moonbit-crdt.decode_snapshot_for(sample, "board-2")
  assert_true(wrong.is_failed())
  assert_true(wrong.error_message().contains("another document: board-1"))
  // A rejected snapshot leaves the local document byte-for-byte intact.
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-1"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let _ = a.create_card("Roadmap", "backlog")
  let before = a.export_snapshot()
  let rejected = a.receive_snapshot(bad_version)
  assert_true(!rejected.is_ok())
  assert_true(rejected.error_message().contains("unknown snapshot version"))
  assert_eq(a.export_snapshot(), before)
  assert_eq(a.view().length(), 1)
}

///|
test "A06: a restart resumes the clock and never reuses operation times" {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-1"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let first = a.create_card("Roadmap", "backlog")
  assert_true(a.rename_card(first, "Roadmap v2"))
  let record = match @moonbit-crdt.decode_local(a.save_local()).record() {
    Some(r) => r
    None => panic()
  }
  assert_eq(record.writer(), "A")
  assert_eq(record.clock(), 2L)
  let resumed = @moonbit-crdt.Session::restore(record)
  assert_eq(resumed.writer(), "A")
  assert_eq(resumed.clock(), 2L)
  let second = resumed.create_card("Second", "todo")
  assert_eq(second, "A@3")
  assert_true(second != first)
  assert_eq(resumed.view().length(), 2)
  assert_eq(title_of(resumed, first), "Roadmap v2")
  assert_eq(title_of(resumed, second), "Second")
}

///|
test "A06: two clones write independently and both edits survive a merge" {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-1"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let id = a.create_card("Roadmap", "backlog")
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("board-1"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  must_merge(b, a.export_snapshot())
  // Importing an exchangeable snapshot must not adopt the peer's identity.
  assert_eq(b.writer(), "B")
  assert_true(a.rename_card(id, "from A"))
  assert_true(b.add_tag(id, "from B"))
  must_merge(a, b.export_snapshot())
  must_merge(b, a.export_snapshot())
  assert_eq(title_of(a, id), "from A")
  assert_eq(title_of(b, id), "from A")
  assert_true(has_tag(a, id, "from B"))
  assert_true(has_tag(b, id, "from B"))
  assert_eq(a.export_snapshot(), b.export_snapshot())
  let b_card = b.create_card("B's card", "todo")
  assert_eq(b_card, "B@3")
  must_merge(a, b.export_snapshot())
  assert_eq(title_of(a, b_card), "B's card")
  assert_eq(a.export_snapshot(), b.export_snapshot())
}

///|
test "B04: the sample trace replays to both replicas' final fields" {
  let expected = @moonbit-crdt.join_with(
    [
      "doc\tweb-board",
      "node\tnode-a\t7",
      "view\tnode-a",
      "doing\tnode-a@1\tCard 1 from-b\turgent",
      "todo\tnode-a@5\tCard 3\t",
      "todo\tnode-b@5\tCard 3\t",
      "node\tnode-b\t7",
      "view\tnode-b",
      "doing\tnode-a@1\tCard 1 from-b\turgent",
      "todo\tnode-a@5\tCard 3\t",
      "todo\tnode-b@5\tCard 3\t",
    ],
    "\n",
  )
  assert_eq(@moonbit-crdt.replay_trace(@moonbit-crdt.sample_trace()), expected)
}

///|
test "B04: a tag removed on one side stays removed after a stale delivery" {
  let trace = @moonbit-crdt.join_with(
    [
      "moonboard-trace-v1",
      "doc\td",
      "start\tA\t0",
      "start\tB\t0",
      "create\tA\tT1\ttodo",
      "tag\tA\tA@1\tred",
      "deliver\tB\tA",
      "untag\tA\tA@1\tred",
      "deliver\tA\tB",
      "deliver\tB\tA",
    ],
    "\n",
  )
  let expected = @moonbit-crdt.join_with(
    [
      "doc\td",
      "node\tA\t3",
      "view\tA",
      "todo\tA@1\tT1\t",
      "node\tB\t3",
      "view\tB",
      "todo\tA@1\tT1\t",
    ],
    "\n",
  )
  assert_eq(@moonbit-crdt.replay_trace(trace), expected)
  assert_true(!expected.contains("red"))
}

///|
test "B04: malformed traces stop at the offending event" {
  assert_eq(@moonbit-crdt.replay_trace(""), "error\t0\tbad-header")
  assert_eq(
    @moonbit-crdt.replay_trace("moonboard-trace-v1"),
    "error\t0\tmissing-doc",
  )
  assert_eq(
    @moonbit-crdt.replay_trace("moonboard-trace-v1\ndoc\td\nstart\tA\t0\nstart\tA\t0"),
    "error\t3\tduplicate-node",
  )
  assert_eq(
    @moonbit-crdt.replay_trace("moonboard-trace-v1\ndoc\td\nstart\tA\tx"),
    "error\t2\tbad-clock",
  )
  assert_eq(
    @moonbit-crdt.replay_trace("moonboard-trace-v1\ndoc\td\ncreate\tA\tT\ttodo"),
    "error\t2\tunknown-node",
  )
  assert_eq(
    @moonbit-crdt.replay_trace("moonboard-trace-v1\ndoc\td\nstart\tA\t0\ncreate\tA"),
    "error\t3\tbad-arity",
  )
  assert_eq(
    @moonbit-crdt.replay_trace("moonboard-trace-v1\ndoc\td\nstart\tA\t0\nfrobnicate\tA"),
    "error\t3\tunknown-op",
  )
  assert_eq(
    @moonbit-crdt.replay_trace("moonboard-trace-v1\ndoc\td\nstart\tA\t0\nrename\tA\tA@1\tX"),
    "error\t3\top-rejected",
  )
  assert_eq(
    @moonbit-crdt.replay_trace("moonboard-trace-v1\ndoc\td\nstart\tA\t0\ndeliver\tA\tB"),
    "error\t3\tunknown-node",
  )
}
