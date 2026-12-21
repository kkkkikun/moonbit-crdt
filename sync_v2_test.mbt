// G01: v2 incremental delete metadata (A3).  The v1 reply keeps its exact
// legacy payload (`del <id>`, unknown source, never reclaimable); the v2
// reply carries `del <id> <writer> <seq>` so a v2 peer can reclaim the
// tombstone after host certification.  Fixed samples pin both wire forms.

///|
// Fixed reply bytes for doc `sync-sample`, writer A, A creates X at A@1,
// B applies the create, A deletes X at A@2.  `change`/`snapshot` payloads
// are percent-encoded by `escape_field`.
const SYNC_REPLY_V1_DELETE_SAMPLE : String = "moonboard-sync-reply-v1\ndoc sync-sample\nwriter A\nclock 2\nfallback 0\nchange moonbit-crdt-board-snapshot%0Aversion%201%0Adoc%20sync-sample%0Aclock%202%0Adel%20A@1%0Acard%20A@1%0Atitle%201%200%20A%20X%0Acolumn%201%200%20A%20todo%0Aend%0A\nend\n"

///|
const SYNC_REPLY_V2_DELETE_SAMPLE : String = "moonboard-sync-reply-v2\ndoc sync-sample\nwriter A\nclock 2\nfallback 0\nchange moonbit-crdt-board-snapshot%0Aversion%202%0Adoc%20sync-sample%0Aclock%202%0Adel%20A@1%20A%202%0Acard%20A@1%0Atitle%201%200%20A%20X%0Acolumn%201%200%20A%20todo%0Aend%0A\nend\n"

///|
fn g01_pair(doc : String, an : String, bn : String) -> (
  @moonbit-crdt.Session,
  @moonbit-crdt.Session,
) {
  (
    @moonbit-crdt.Session::start(
      @moonbit-crdt.Board::new(doc),
      @moonbit-crdt.ReplicaIdentity::new(an, 0L),
    ),
    @moonbit-crdt.Session::start(
      @moonbit-crdt.Board::new(doc),
      @moonbit-crdt.ReplicaIdentity::new(bn, 0L),
    ),
  )
}

///|
/// One v2 exchange in both directions: both sides are v2-capable.
fn g01_sync_v2(a : @moonbit-crdt.Session, b : @moonbit-crdt.Session) -> Bool {
  let reply_for_a = b.answer_sync_v2(a.sync_request())
  let first = a.apply_sync_reply(reply_for_a).is_ok()
  let reply_for_b = a.answer_sync_v2(b.sync_request())
  let second = b.apply_sync_reply(reply_for_b).is_ok()
  first && second
}

///|
fn g01_progress(s : @moonbit-crdt.Session) -> Map[String, Int64] {
  let m : Map[String, Int64] = Map([])
  for writer in s.progress_writers().iter() {
    m.set(writer, s.synced_through(writer))
  }
  m
}

///|
fn g01_confirm(
  s : @moonbit-crdt.Session,
  capability : @moonbit-crdt.AdapterCapability,
) -> @moonbit-crdt.MemberConfirmation {
  @moonbit-crdt.MemberConfirmation::new(s.writer(), capability, g01_progress(s))
}

///|
test "G01: fixed v1 and v2 incremental delete replies match the wire samples" {
  let (a, b) = g01_pair("sync-sample", "A", "B")
  let x = a.create_card("X", "todo")
  assert_eq(x, "A@1")
  let boot = a.answer_sync(b.sync_request())
  assert_true(b.apply_sync_reply(boot).is_ok())
  assert_true(a.delete_card(x))
  // Both replies are generated from the same state; only the deletion
  // payload differs (and only the v2 one carries writer and sequence).
  assert_eq(a.answer_sync(b.sync_request()), SYNC_REPLY_V1_DELETE_SAMPLE)
  assert_eq(
    a.answer_sync_v2(b.sync_request()),
    SYNC_REPLY_V2_DELETE_SAMPLE,
  )
  // Applying the v1 sample records a tombstone from an unknown source.
  assert_true(b.apply_sync_reply(SYNC_REPLY_V1_DELETE_SAMPLE).is_ok())
  assert_true(b.view().render() == "")
  match b.board().tombstone(x) {
    Some(t) => {
      assert_eq(t.writer(), "")
      assert_eq(t.seq(), 0L)
    }
    None => assert_true(false)
  }
  // Applying the v2 sample records the real deleting writer and sequence.
  let (a2, b2) = g01_pair("sync-sample", "A", "B")
  let x2 = a2.create_card("X", "todo")
  assert_true(b2.apply_sync_reply(a2.answer_sync(b2.sync_request())).is_ok())
  assert_true(a2.delete_card(x2))
  assert_true(b2.apply_sync_reply(SYNC_REPLY_V2_DELETE_SAMPLE).is_ok())
  match b2.board().tombstone(x2) {
    Some(t) => {
      assert_eq(t.writer(), "A")
      assert_eq(t.seq(), 2L)
    }
    None => assert_true(false)
  }
}

///|
test "G01: upgraded v1 snapshot rejects v2 tombstone fields and failure keeps state" {
  let (a, b) = g01_pair("g01-strict", "A", "B")
  let x = a.create_card("X", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  // A v1 header cannot carry the v2 `del <id> <writer> <seq>` field: it is
  // an unknown field for v1 and must be rejected without partial decoding.
  let mixed = "moonbit-crdt-board-snapshot\nversion 1\ndoc g01-strict\nclock 2\ndel " +
    x +
    " A 2\nend\n"
  match @moonbit-crdt.decode_snapshot(mixed) {
    @moonbit-crdt.SnapshotResult::Failed(_) => ()
    @moonbit-crdt.SnapshotResult::Decoded(_) => assert_true(false)
  }
  // The same field is valid in a v2 snapshot and keeps the writer/seq.
  let v2 = "moonbit-crdt-board-snapshot\nversion 2\ndoc g01-strict\nclock 2\ndel " +
    x +
    " A 2\nend\n"
  match @moonbit-crdt.decode_snapshot(v2) {
    @moonbit-crdt.SnapshotResult::Decoded(board) =>
      match board.tombstone(x) {
        Some(t) => {
          assert_eq(t.writer(), "A")
          assert_eq(t.seq(), 2L)
        }
        None => assert_true(false)
      }
    @moonbit-crdt.SnapshotResult::Failed(_) => assert_true(false)
  }
  // A rejected snapshot leaves the receiving session untouched.
  let before = b.export_snapshot()
  assert_true(!b.receive_snapshot(mixed).is_ok())
  assert_eq(b.export_snapshot(), before)
  assert_eq(b.view().render(), "todo\t" + x + "\tX\t")
}

///|
test "G01: old and new replicas interchange in every direction and converge" {
  // old-old and new-responder + old-requester both use the v1 reply.
  let (a, b) = g01_pair("g01-compat", "A", "B")
  let x = a.create_card("X", "todo")
  assert_true(@moonbit-crdt.sync_pair(a, b))
  assert_true(a.delete_card(x))
  // New responder asked through the legacy path: exact v1 wire form, no
  // barrier and no tombstone metadata.
  let v1_reply = a.answer_sync(b.sync_request())
  assert_true(v1_reply.contains("moonboard-sync-reply-v1\n"))
  assert_true(!v1_reply.contains("compact "))
  assert_true(!v1_reply.contains("version%202"))
  assert_true(b.apply_sync_reply(v1_reply).is_ok())
  assert_eq(a.view().render(), b.view().render())
  match b.board().tombstone(x) {
    Some(t) => assert_eq(t.writer(), "")
    None => assert_true(false)
  }
  // Old responder + new requester (new parser accepts the v1 reply).
  let (c, d) = g01_pair("g01-compat", "A", "B")
  let y = c.create_card("Y", "todo")
  assert_true(@moonbit-crdt.sync_pair(c, d))
  assert_true(c.delete_card(y))
  let old_reply = c.answer_sync(d.sync_request())
  assert_true(d.apply_sync_reply(old_reply).is_ok())
  assert_eq(c.export_snapshot(), d.export_snapshot())
  match d.board().tombstone(y) {
    Some(t) => assert_eq(t.writer(), "")
    None => assert_true(false)
  }
  // New-new goes through answer_sync_v2 and carries the delete source.
  let (e, f) = g01_pair("g01-compat", "A", "B")
  let z = e.create_card("Z", "todo")
  assert_true(g01_sync_v2(e, f))
  assert_true(e.delete_card(z))
  assert_true(f.apply_sync_reply(e.answer_sync_v2(f.sync_request())).is_ok())
  assert_eq(e.export_snapshot(), f.export_snapshot())
  match f.board().tombstone(z) {
    Some(t) => {
      assert_eq(t.writer(), "A")
      assert_eq(t.seq(), 2L)
    }
    None => assert_true(false)
  }
  // Unknown-source tombstones are never reclaimed: the same barrier that
  // would cover the known v2 tombstone leaves the v1 tombstone in place.
  let barrier_unknown : Map[String, Int64] = Map([("A", 2L)])
  match b.compact(barrier_unknown).report() {
    Some(report) => assert_eq(report.tombstones(), 0)
    None => assert_true(false)
  }
  assert_true(b.board().is_deleted(x))
  let barrier_known : Map[String, Int64] = Map([("A", 2L)])
  match f.compact(barrier_known).report() {
    Some(report) => assert_eq(report.tombstones(), 1)
    None => assert_true(false)
  }
  assert_true(!f.board().is_deleted(z))
  assert_eq(f.view().render(), "")
}

///|
test "G01: A and B delete different cards, certification reclaims both, missing or unknown member refuses" {
  let (a, b) = g01_pair("g01-reclaim", "A", "B")
  let c = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g01-reclaim"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  let x = a.create_card("X", "todo")
  assert_true(g01_sync_v2(a, b))
  assert_true(g01_sync_v2(a, c))
  let y = b.create_card("Y", "todo")
  assert_true(g01_sync_v2(a, b))
  assert_true(g01_sync_v2(b, c))
  let z = c.create_card("Z", "todo")
  assert_true(g01_sync_v2(a, c))
  assert_true(g01_sync_v2(b, c))
  // A deletes X, B deletes Y; both deletes travel over v2 replies, and both
  // replicas see the other's deleting writer and sequence.
  assert_true(a.delete_card(x))
  let delete_seq_a = a.clock()
  assert_true(b.delete_card(y))
  let delete_seq_b = b.clock()
  assert_true(g01_sync_v2(a, b))
  assert_true(g01_sync_v2(a, c))
  assert_true(g01_sync_v2(b, c))
  match a.board().tombstone(y) {
    Some(t) => {
      assert_eq(t.writer(), "B")
      assert_eq(t.seq(), delete_seq_b)
    }
    None => assert_true(false)
  }
  match b.board().tombstone(x) {
    Some(t) => {
      assert_eq(t.writer(), "A")
      assert_eq(t.seq(), delete_seq_a)
    }
    None => assert_true(false)
  }
  // Missing member C refuses and leaves A untouched.
  let before = a.export_snapshot_v2()
  let missing = a.certify_compaction([
    g01_confirm(a, @moonbit-crdt.CompactionCapable),
    g01_confirm(b, @moonbit-crdt.CompactionCapable),
  ])
  assert_true(!missing.is_authorized())
  assert_true(missing.refusal_reason().contains("C"))
  assert_eq(a.export_snapshot_v2(), before)
  // Unknown adapter capability refuses too.
  let unknown = a.certify_compaction([
    g01_confirm(a, @moonbit-crdt.CompactionCapable),
    g01_confirm(b, @moonbit-crdt.CompactionCapable),
    g01_confirm(c, @moonbit-crdt.CompactionCapabilityUnknown),
  ])
  assert_true(!unknown.is_authorized())
  assert_true(unknown.refusal_reason().contains("unknown"))
  assert_eq(a.export_snapshot_v2(), before)
  // Full certification authorizes; both A and B reclaim both covered
  // tombstones (their own and the peer's known source).
  let cert_a = a.certify_compaction([
    g01_confirm(a, @moonbit-crdt.CompactionCapable),
    g01_confirm(b, @moonbit-crdt.CompactionCapable),
    g01_confirm(c, @moonbit-crdt.CompactionCapable),
  ])
  assert_true(cert_a.is_authorized())
  match a.compact(cert_a.barrier()).report() {
    Some(report) => assert_eq(report.tombstones(), 2)
    None => assert_true(false)
  }
  assert_true(!a.board().is_deleted(x))
  assert_true(!a.board().is_deleted(y))
  assert_eq(a.view().render(), "todo\t" + z + "\tZ\t")
  let cert_b = b.certify_compaction([
    g01_confirm(a, @moonbit-crdt.CompactionCapable),
    g01_confirm(b, @moonbit-crdt.CompactionCapable),
    g01_confirm(c, @moonbit-crdt.CompactionCapable),
  ])
  assert_true(cert_b.is_authorized())
  match b.compact(cert_b.barrier()).report() {
    Some(report) => assert_eq(report.tombstones(), 2)
    None => assert_true(false)
  }
  assert_true(!b.board().is_deleted(x))
  assert_true(!b.board().is_deleted(y))
  assert_eq(b.view().render(), "todo\t" + z + "\tZ\t")
  // The uncompacted member still shows the same live card and converges.
  assert_true(g01_sync_v2(a, b))
  assert_true(g01_sync_v2(a, c))
  assert_eq(c.view().render(), a.view().render())
  assert_eq(a.export_snapshot(), b.export_snapshot())
}
