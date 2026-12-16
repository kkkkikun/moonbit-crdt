// F02: replayable recovery traces.
//
// The browser exports one synthetic minimal trace; the CLI replays it with the
// same MoonBit engine and records the trace version, the certified barrier,
// the fallback reason, the dropped-edit count and the final fields.  The
// checkpoints make a tampered expectation fail the replay instead of passing
// silently.

///|
test "F02: the recovery sample replays with the recorded barrier, reason and fields" {
  let expected = @moonbit-crdt.join_with(
    [
      "trace\tmoonboard-trace-v2",
      "doc\trecovery-demo",
      "sync\tB\tA\tfallback=1\treason=no-progress\tdropped=0\tbarrier=",
      "sync\tR\tA\tfallback=1\treason=no-progress\tdropped=0\tbarrier=",
      "sync\tA\tB\tfallback=1\treason=no-progress\tdropped=0\tbarrier=",
      "sync\tR\tB\tfallback=1\treason=no-progress\tdropped=0\tbarrier=",
      "sync\tB\tA\tfallback=0\treason=incremental\tdropped=0\tbarrier=",
      "certify\tA\tA:3 B:2",
      "compact\tA\ttombstones=1\tlog_entries=2",
      "sync\tR\tA\tfallback=1\treason=regression\tdropped=1\tbarrier=A:3 B:2",
      "sync\tA\tR\tfallback=1\treason=no-progress\tdropped=0\tbarrier=A:3 B:2",
      "sync\tR\tA\tfallback=0\treason=incremental\tdropped=1\tbarrier=A:3 B:2",
      "sync\tA\tR\tfallback=0\treason=incremental\tdropped=0\tbarrier=A:3 B:2",
      "sync\tB\tR\tfallback=1\treason=no-progress\tdropped=0\tbarrier=A:3 B:2",
      "sync\tB\tA\tfallback=0\treason=incremental\tdropped=0\tbarrier=A:3 B:2",
      "node\tA\t4",
      "view\tA",
      "done\tB@2\tY2\t",
      "node\tB\t4",
      "view\tB",
      "done\tB@2\tY2\t",
      "node\tR\t4",
      "view\tR",
      "done\tB@2\tY2\t",
    ],
    "\n",
  )
  assert_eq(
    @moonbit-crdt.replay_trace(@moonbit-crdt.sample_recovery_trace()),
    expected,
  )
}

///|
test "F02: out-of-order and duplicate delivery keep the checkpointed fields" {
  let trace = @moonbit-crdt.join_with(
    [
      "moonboard-trace-v2",
      "doc\trecovery-demo",
      "start\tA\t0",
      "start\tB\t0",
      "start\tR\t0",
      "create\tA\talpha\ttodo",
      "sync\tR\tA",
      "sync\tB\tA",
      "create\tB\tbeta\ttodo",
      "sync\tA\tB",
      "sync\tR\tB",
      "delete\tA\tA@1",
      "sync\tB\tA",
      "certify\tA\tA\tB",
      "compact\tA",
      "move\tA\tB@2\tdone",
      "rename\tR\tA@1\tX2",
      "rename\tR\tB@2\tY2",
      // The stale snapshot reaches the compacted replica before the reset:
      // the reclaimed card must not come back.
      "sync\tA\tR",
      "expect-card\tA\tdone\tB@2\tY2\t-",
      "sync\tR\tA",
      "expect-card\tR\tdone\tB@2\tY2\t-",
      // Duplicate delivery and a repeated pull change nothing.
      "sync\tR\tA",
      "deliver\tA\tR",
      "sync\tA\tR",
      "expect-card\tA\tdone\tB@2\tY2\t-",
      "expect-dropped\tR\t1",
      "expect-dropped\tA\t0",
    ],
    "\n",
  )
  let out = @moonbit-crdt.replay_trace(trace)
  assert_true(!out.has_prefix("error\t"))
  assert_true(out.contains("sync\tA\tR\tfallback=1\treason=no-progress\tdropped=0"))
  assert_true(out.contains("sync\tR\tA\tfallback=1\treason=regression\tdropped=1"))
  assert_true(out.contains("done\tB@2\tY2\t"))
  assert_true(!out.contains("A@1"))
  // The v1 sample keeps its byte-identical output and the dispatcher still
  // stops a malformed v2 trace at the offending event.
  assert_true(@moonbit-crdt.replay_trace(@moonbit-crdt.sample_trace()).has_prefix("doc\tweb-board"))
  assert_eq(
    @moonbit-crdt.replay_trace("moonboard-trace-v2\ndoc\td\nbogus\tx"),
    "error\t2\tunknown-op",
  )
}

///|
test "F02: a tampered checkpoint fails the replay" {
  let tampered_card = @moonbit-crdt.sample_recovery_trace() +
    "\nexpect-card\tA\tdone\tB@2\tWrong\t-"
  let out = @moonbit-crdt.replay_trace(tampered_card)
  assert_true(out.has_prefix("error\t"))
  assert_true(out.contains("expect-card-mismatch"))
  let tampered_count = @moonbit-crdt.sample_recovery_trace() +
    "\nexpect-dropped\tR\t0"
  let out_count = @moonbit-crdt.replay_trace(tampered_count)
  assert_true(out_count.has_prefix("error\t"))
  assert_true(out_count.contains("expect-dropped-mismatch"))
}
