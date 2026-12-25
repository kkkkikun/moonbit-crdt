// Tests for the joint-fault trace engine (G05).
//
// The golden trace at the top is replayed and its comparable output — every
// line but the `size` and `time` measurements — is compared line by line, so
// the event log, the per-node state and the final views are pinned exactly.
// The other tests pin each refusal code with the event number it is reported
// at, and the behaviours the fixed samples `samples/joint_v3_*.txt` rely on
// (those files are themselves replayed against the Python model by
// `tools/joint_diff.py --trace`).

///|
// The comparable lines of an engine output: no `size` and no `time` lines.
fn plain(output : String) -> String {
  let kept : Array[String] = []
  for line in output.split("\n").iter() {
    if !line.has_prefix("size\t") && !line.has_prefix("time\t") {
      kept.push(line.to_owned())
    }
  }
  @core.join_lines(kept)
}

///|
// The opening every trace shares: a document, two devices, A's first card.
fn head() -> String {
  "moonboard-trace-v3\ndoc\tcodes\nstart\tA\t0\nstart\tB\t0\ncreate\tA\tAlpha\ttodo\n"
}

///|
test "G05: the golden trace replays to the recorded event log and views" {
  let lines : Array[String] = [
        "moonboard-trace-v3",
    "doc\tgolden",
    "start\tA\t0",
    "start\tB\t0",
    "create\tA\tAlpha\ttodo",
    "create\tB\tBeta\tdoing",
    "pull\tB\tA\tm1",
    "answer\tm1",
    "apply\tB\tm1",
    "rename\tA\tA@1\tAlfa",
    "pull\tB\tA\tm2",
    "answer\tm2",
    "apply\tB\tm2",
    "expect-card\tB\ttodo\tA@1\tAlfa\t-",
    "delete\tB\tA@1",
    "pull\tA\tB\tm3",
    "answer\tm3",
    "dup\tm3\tm4",
    "apply\tA\tm3",
    "expect-gone\tA\tA@1",
    "apply\tA\tm4",
    "expect-gone\tA\tA@1",
    "pull\tB\tA\tm5",
    "drop\tm5",
    "crash\tA",
    "expect-history\tA\t0",
    "pull\tB\tA\tm6",
    "answer\tm6",
    "apply\tB\tm6",
    "expect-gone\tB\tA@1",
    "expect-history\tB\t2",
    "save\tB\ts1",
    "create\tB\tGamma\tdone",
    "rollback\tB\ts1",
    "expect-history\tB\t2",
    "expect-gone\tB\tB@4",
    "expect-clock\tB\t3",
    "push\tA\tm7",
    "apply\tB\tm7",
    "expect-card\tB\tdoing\tB@1\tBeta\t-",
    "expect-converged\tA\tB",
  ]
  let expected : Array[String] = [
        "trace\tmoonboard-trace-v3",
    "doc\tgolden",
    "create\tA\tA@1",
    "create\tB\tB@1",
    "answer\tm1\tB\tA\tv=2\tfallback=1\treason=no-progress\tchanges=0",
    "apply\tm1\tB\tfallback=1\tregressed=0\tdropped=0",
    "answer\tm2\tB\tA\tv=2\tfallback=0\treason=incremental\tchanges=1",
    "apply\tm2\tB\tfallback=0\tregressed=0\tdropped=0",
    "answer\tm3\tA\tB\tv=2\tfallback=1\treason=no-progress\tchanges=0",
    "dup\tm3\tm4",
    "apply\tm3\tA\tfallback=1\tregressed=0\tdropped=0",
    "apply\tm4\tA\tfallback=1\tregressed=0\tdropped=0",
    "drop\tm5",
    "crash\tA",
    "answer\tm6\tB\tA\tv=2\tfallback=1\treason=history-gap\tchanges=0",
    "apply\tm6\tB\tfallback=1\tregressed=0\tdropped=0",
    "save\tB\ts1",
    "create\tB\tB@4",
    "rollback\tB\ts1",
    "push\tm7\tA\tv=2",
    "apply\tm7\tB\tfallback=1\tregressed=0\tdropped=0",
    "node\tA\t3",
    "state\tA\thistory=0\ttombstones=1\tbarrier=-",
    "progress\tA\tA:3",
    "view\tA",
    "doing\tB@1\tBeta\t",
    "node\tB\t3",
    "state\tB\thistory=2\ttombstones=1\tbarrier=-",
    "progress\tB\tA:3 B:3",
    "view\tB",
    "doing\tB@1\tBeta\t",
  ]
  let output = plain(@core.replay_joint_trace(@core.join_lines(lines)))
  assert_eq(output, @core.join_lines(expected))
}

///|
test "G05: measurement lines sit next to the comparable output and are the only extra lines" {
  let trace = head() + "pull\tB\tA\tm1\nanswer\tm1\napply\tB\tm1\nrestart\tA\ncrash\tB\n"
  let output = @core.replay_joint_trace(trace)
  assert_true(output.contains("size\t5\tm1\trequest\t"))
  assert_true(output.contains("size\t6\tm1\tfallback\t"))
  assert_true(output.contains("\ntime\tanswer\t1\t"))
  assert_true(output.contains("\ntime\trestart\t1\t"))
  assert_true(output.contains("\ntime\tcrash\t1\t"))
  assert_true(output.contains("\ntime\twrite\t1\t"))
  assert_true(output.contains("\ntime\tother\t"))
  // Every line is either a comparable one (an event, a state line, or a
  // board row under the `view` it belongs to) or a measurement.
  let mut in_view = false
  for line in output.split("\n").iter() {
    let fields = line.split("\t").collect()
    let first = if fields.length() > 0 { fields[0].to_owned() } else { "" }
    let measurement = first == "size" || first == "time"
    let known =
      first == "trace" ||
      first == "doc" ||
      first == "create" ||
      first == "answer" ||
      first == "apply" ||
      first == "restart" ||
      first == "crash" ||
      first == "node" ||
      first == "state" ||
      first == "progress" ||
      first == "view" ||
      measurement
    if known {
      in_view = first == "view"
    } else {
      assert_true(in_view, msg=line)
      assert_true(fields.length() >= 3, msg=line)
    }
  }
  assert_false(plain(output).contains("\nsize\t"))
  assert_false(plain(output).contains("\ntime\t"))
}

///|
test "G05: a malformed or undeliverable event stops the replay with its number and code" {
  let cases : Array[(String, String)] = [
    ("moonboard-trace-v2\ndoc\tx\n", "error\t0\tbad-header"),
    ("moonboard-trace-v3\nstart\tA\t0\n", "error\t1\tmissing-doc"),
    ("moonboard-trace-v3\ndoc\tx\ndoc\ty\n", "error\t2\tduplicate-doc"),
    ("moonboard-trace-v3\ndoc\tx\nstart\tA\tzero\n", "error\t2\tbad-clock"),
    // G04-C: a clock is a non-negative Int64.  A negative one (which the
    // engine used to start), one past the largest and 2^64 + 1 (which used
    // to wrap to 1) all stop the replay.
    ("moonboard-trace-v3\ndoc\tx\nstart\tA\t-1\n", "error\t2\tbad-clock"),
    (
      "moonboard-trace-v3\ndoc\tx\nstart\tA\t9223372036854775808\n",
      "error\t2\tbad-clock",
    ),
    (
      "moonboard-trace-v3\ndoc\tx\nstart\tA\t18446744073709551617\n",
      "error\t2\tbad-clock",
    ),
    ("moonboard-trace-v3\ndoc\tx\nstart\tA\t0\nstart\tB\n", "error\t3\tbad-arity"),
    (
      "moonboard-trace-v3\ndoc\tx\nstart\tA\t0\nstart\tA\t0\n",
      "error\t3\tduplicate-node",
    ),
    (head() + "fly\tA\n", "error\t5\tunknown-op"),
    (head() + "create\tA\tAlpha\n", "error\t5\tbad-arity"),
    (head() + "create\tZ\tAlpha\ttodo\n", "error\t5\tunknown-node"),
    (head() + "rename\tZ\tA@1\tBeta\n", "error\t5\tunknown-node"),
    (head() + "delete\tZ\tA@1\n", "error\t5\tunknown-node"),
    (head() + "pull\tA\tZ\tm1\n", "error\t5\tunknown-node"),
    (head() + "pull\tB\tA\tm1\npull\tB\tA\tm1\n", "error\t6\tslot-in-use"),
    (head() + "answer\tm9\n", "error\t5\tunknown-slot"),
    (head() + "pull\tB\tA\tm1\nanswer\tm1\tv3\n", "error\t6\tbad-version"),
    (head() + "pull\tB\tA\tm1\nanswer\tm1\nanswer\tm1\n", "error\t7\tnot-a-request"),
    (head() + "pull\tB\tA\tm1\napply\tB\tm1\n", "error\t6\tnot-deliverable"),
    (head() + "pull\tB\tA\tm1\nanswer\tm1\napply\tA\tm1\n", "error\t7\twrong-destination"),
    (
      head() + "pull\tB\tA\tm1\nanswer\tm1\napply\tB\tm1\napply\tB\tm1\n",
      "error\t8\tunknown-slot",
    ),
    (head() + "drop\tm7\n", "error\t5\tunknown-slot"),
    (head() + "dup\tm7\tm8\n", "error\t5\tunknown-slot"),
    (
      head() + "pull\tB\tA\tm1\npull\tB\tA\tm2\ndup\tm1\tm2\n",
      "error\t7\tslot-in-use",
    ),
    (head() + "push\tA\tm1\tv9\n", "error\t5\tbad-version"),
    (head() + "backup\tA\tb1\nbackup\tA\tb1\n", "error\t6\tduplicate-name"),
    (head() + "import\tA\tnope\n", "error\t5\tunknown-backup"),
    (head() + "save\tA\ts1\nsave\tA\ts1\n", "error\t6\tduplicate-name"),
    (head() + "rollback\tA\tnope\n", "error\t5\tunknown-save"),
    (head() + "drop-save\tZ\ts1\n", "error\t5\tunknown-node"),
    (head() + "drop-save\tA\ts1\n", "error\t5\tunknown-save"),
    (head() + "drop-save\tA\n", "error\t5\tbad-arity"),
    (head() + "drop-backup\tnope\n", "error\t5\tunknown-backup"),
    (head() + "drop-backup\tb1\textra\n", "error\t5\tbad-arity"),
    (head() + "trim\tA\tx\n", "error\t5\tbad-floor"),
    (head() + "trim\tA\t-1\n", "error\t5\tbad-floor"),
    // G04-C: one past the largest Int64 is not a floor either.
    (head() + "trim\tA\t9223372036854775808\n", "error\t5\tbad-floor"),
    (head() + "forget\tZ\n", "error\t5\tunknown-node"),
    (head() + "certify\tA\tB@v3\n", "error\t5\tbad-capability"),
    (head() + "certify\tA\tZ\n", "error\t5\tunknown-node"),
    (head() + "certify\tZ\tB\n", "error\t5\tunknown-node"),
    (head() + "compact\tZ\n", "error\t5\tunknown-node"),
    (head() + "expect-card\tA\ttodo\tA@9\tAlpha\t-\n", "error\t5\texpect-card-missing"),
    (
      head() + "expect-card\tA\ttodo\tA@1\tBeta\t-\n",
      "error\t5\texpect-card-mismatch",
    ),
    (head() + "expect-card\tA\ttodo\tA@1\tAlpha\n", "error\t5\tbad-arity"),
    (
      head() + "expect-card\tA\ttodo\tA@1\tAlpha\thot\n",
      "error\t5\texpect-card-mismatch",
    ),
    (head() + "expect-gone\tA\tA@1\n", "error\t5\texpect-gone-visible"),
    (head() + "expect-dropped\tA\t5\n", "error\t5\texpect-dropped-mismatch"),
    (head() + "expect-dropped\tA\tx\n", "error\t5\tbad-count"),
    // G04-C: a count is a non-negative Int64 — not negative, not one that
    // used to wrap around.
    (head() + "expect-dropped\tA\t-1\n", "error\t5\tbad-count"),
    (
      head() + "expect-dropped\tA\t18446744073709551617\n",
      "error\t5\tbad-count",
    ),
    (head() + "expect-clock\tA\t5\n", "error\t5\texpect-clock-mismatch"),
    (head() + "expect-history\tA\t5\n", "error\t5\texpect-history-mismatch"),
    (head() + "expect-tombstones\tA\t5\n", "error\t5\texpect-tombstones-mismatch"),
    (head() + "expect-progress\tA\tA\t5\n", "error\t5\texpect-progress-mismatch"),
    (head() + "expect-progress\tZ\tA\t1\n", "error\t5\tunknown-node"),
    (head() + "expect-converged\tA\tB\n", "error\t5\tnot-converged"),
    (head() + "expect-converged\tA\tZ\n", "error\t5\tunknown-node"),
    (head() + "expect-converged\tA\n", "error\t5\tbad-arity"),
  ]
  for (trace, expected) in cases {
    assert_eq(@core.replay_joint_trace(trace), expected)
  }
}

///|
test "G05: a restart keeps the log, a crash loses it, and peers are answered accordingly" {
  let trace =
    head() +
    "start\tC\t0\n" +
    "pull\tC\tA\tm0\n" +
    "answer\tm0\n" +
    "apply\tC\tm0\n" +
    "create\tA\tBeta\tdoing\n" +
    "pull\tB\tA\tm1\n" +
    "answer\tm1\n" +
    "apply\tB\tm1\n" +
    "expect-history\tA\t2\n" +
    "restart\tA\n" +
    "expect-history\tA\t2\n" +
    "expect-clock\tA\t2\n" +
    "rename\tA\tA@1\tAlfa\n" +
    "pull\tB\tA\tm2\n" +
    "answer\tm2\n" +
    "apply\tB\tm2\n" +
    "expect-card\tB\ttodo\tA@1\tAlfa\t-\n" +
    "crash\tA\n" +
    "expect-history\tA\t0\n" +
    "expect-clock\tA\t3\n" +
    "pull\tC\tA\tm3\n" +
    "answer\tm3\n" +
    "apply\tC\tm3\n" +
    "pull\tB\tA\tm4\n" +
    "answer\tm4\n" +
    "apply\tB\tm4\n" +
    "expect-card\tC\ttodo\tA@1\tAlfa\t-\n" +
    "expect-card\tC\tdoing\tA@2\tBeta\t-\n"
  let output = plain(@core.replay_joint_trace(trace))
  assert_false(output.contains("error\t"), msg=output)
  // After the restart B lacks one change and gets exactly it.
  assert_true(
    output.contains("answer\tm2\tB\tA\tv=2\tfallback=0\treason=incremental\tchanges=1"),
    msg=output,
  )
  // After the crash a peer inside the lost range gets the full snapshot,
  // a peer that has everything up to the record clock keeps the path.
  assert_true(
    output.contains("answer\tm3\tC\tA\tv=2\tfallback=1\treason=history-gap\tchanges=0"),
    msg=output,
  )
  assert_true(
    output.contains("answer\tm4\tB\tA\tv=2\tfallback=0\treason=incremental\tchanges=0"),
    msg=output,
  )
  assert_true(output.contains("apply\tm3\tC\tfallback=1\tregressed=0\tdropped=0"))
}

///|
test "G05: certification refusals name the cause and the writers, and only a fresh one compacts" {
  let base =
    head() +
    "start\tC\t0\n" +
    "create\tB\tBeta\tdoing\n" +
    "pull\tA\tB\tm1\n" +
    "answer\tm1\n" +
    "apply\tA\tm1\n" +
    "pull\tC\tA\tm2\n" +
    "answer\tm2\n" +
    "apply\tC\tm2\n" +
    "pull\tC\tB\tm3\n" +
    "answer\tm3\n" +
    "apply\tC\tm3\n"
  let output = plain(
    @core.replay_joint_trace(
      base +
      "compact\tA\n" +
      "certify\tA\n" +
      "certify\tA\tB\n" +
      "certify\tA\tB@v1\n" +
      "certify\tA\tB\tC@unknown\n" +
      "certify\tA\tC@v1\tB@unknown\n" +
      "certify\tA\tB\tC\n" +
      "compact\tA\n" +
      "certify\tC\tA\tB\n" +
      "certify\tC\tB\n" +
      "restart\tC\n" +
      "compact\tC\n",
    ),
  )
  let expected : Array[String] = [
        "compact\tA\tok=0\tno-certification",
    "certify\tA\tok=0\tno-members\t",
    "certify\tA\tok=1\tB:1",
    "certify\tA\tok=0\tv1\tB",
    "certify\tA\tok=0\tunknown\tC",
    "certify\tA\tok=0\tv1\tC",
    "certify\tA\tok=1\tB:1",
    "compact\tA\tok=1\ttombstones=0\tlog_entries=0",
    "certify\tC\tok=1\tB:1",
    "certify\tC\tok=0\tno-confirmation\tA",
    "restart\tC",
    "compact\tC\tok=0\tno-certification",
  ]
  for line in expected.iter() {
    assert_true(output.contains(line), msg=line)
  }
  assert_false(output.contains("error\t"), msg=output)
}

///|
test "G05: a v1 reply or snapshot carries no barrier, so a regressed replica is not reset" {
  let base =
    head() +
    "create\tB\tBeta\tdoing\n" +
    "pull\tB\tA\tm1\n" +
    "answer\tm1\n" +
    "apply\tB\tm1\n" +
    "start\tC\t0\n" +
    "pull\tC\tB\tm2\n" +
    "answer\tm2\n" +
    "apply\tC\tm2\n" +
    "delete\tB\tA@1\n" +
    "delete\tB\tB@1\n" +
    "pull\tA\tB\tm3\n" +
    "answer\tm3\n" +
    "apply\tA\tm3\n" +
    "pull\tB\tA\tm4\n" +
    "answer\tm4\n" +
    "apply\tB\tm4\n" +
    "certify\tA\tB\n" +
    "compact\tA\n"
  let v2 = plain(@core.replay_joint_trace(base + "pull\tC\tA\tm5\nanswer\tm5\napply\tC\tm5\n"))
  assert_true(v2.contains("apply\tm5\tC\tfallback=1\tregressed=1\tdropped=0"), msg=v2)
  assert_true(v2.contains("answer\tm5\tC\tA\tv=2\tfallback=1\treason=no-progress\tchanges=0"))
  // The two cards were deleted inside the barrier: the reset drops them.
  assert_false(v2.contains("doing\tB@1\tBeta"), msg=v2)
  assert_false(v2.contains("todo\tA@1\tAlpha"), msg=v2)
  let v1 = plain(@core.replay_joint_trace(base + "push\tA\tm5\tv1\napply\tC\tm5\n"))
  assert_true(v1.contains("push\tm5\tA\tv=1"))
  assert_true(v1.contains("apply\tm5\tC\tfallback=1\tregressed=0\tdropped=0"), msg=v1)
  // A v1 snapshot has no barrier and no tombstones: an absent card is not a
  // deletion, so C keeps the two cards it still held — the v1 adapter
  // degrades to the no-compaction world.
  assert_true(v1.contains("doing\tB@1\tBeta"), msg=v1)
  assert_true(v1.contains("todo\tA@1\tAlpha"), msg=v1)
  let legacy = plain(
    @core.replay_joint_trace(base + "pull\tC\tA\tm5\nanswer\tm5\tv1\napply\tC\tm5\n"),
  )
  assert_true(
    legacy.contains("answer\tm5\tC\tA\tv=1\tfallback=1\treason=no-progress\tchanges=0"),
  )
  assert_true(legacy.contains("apply\tm5\tC\tfallback=1\tregressed=0\tdropped=0"))
  assert_true(legacy.contains("doing\tB@1\tBeta"), msg=legacy)
}

///|
test "G05: trimming keeps a caught-up peer on the incremental path and a lagging one on the snapshot" {
  let trace =
    head() +
    "start\tC\t0\n" +
    "pull\tC\tA\tm2\n" +
    "answer\tm2\n" +
    "apply\tC\tm2\n" +
    "create\tA\tBeta\tdoing\n" +
    "pull\tB\tA\tm1\n" +
    "answer\tm1\n" +
    "apply\tB\tm1\n" +
    "trim\tA\t2\n" +
    "expect-history\tA\t0\n" +
    "pull\tB\tA\tm3\n" +
    "answer\tm3\n" +
    "rename\tA\tA@2\tAlfa\n" +
    "expect-history\tA\t1\n" +
    "pull\tC\tA\tm4\n" +
    "answer\tm4\n" +
    "apply\tC\tm4\n" +
    "expect-card\tC\tdoing\tA@2\tAlfa\t-\n"
  let output = plain(@core.replay_joint_trace(trace))
  assert_true(output.contains("trim\tA\tdropped=2"), msg=output)
  assert_true(
    output.contains("answer\tm3\tB\tA\tv=2\tfallback=0\treason=incremental\tchanges=0"),
    msg=output,
  )
  assert_true(
    output.contains("answer\tm4\tC\tA\tv=2\tfallback=1\treason=history-gap\tchanges=0"),
    msg=output,
  )
  assert_false(output.contains("error\t"), msg=output)
}

///|
test "G05: a save or a backup the host dropped is gone, and a later one may reuse the name" {
  let trace =
    head() +
    "save\tB\ts1\n" +
    "backup\tB\tb1\n" +
    "create\tB\tBeta\tdoing\n" +
    "drop-save\tB\ts1\n" +
    "drop-backup\tb1\n" +
    "rollback\tB\ts1\n"
  assert_eq(@core.replay_joint_trace(trace), "error\t10\tunknown-save")
  assert_eq(
    @core.replay_joint_trace(head() + "backup\tB\tb1\nimport\tB\tb1\ndrop-backup\tb1\nimport\tB\tb1\n"),
    "error\t8\tunknown-backup",
  )
  // The names are free again: a new save under the old name rolls back to
  // the new state, a new backup under the old name carries the new cards.
  let reuse = plain(
    @core.replay_joint_trace(
      head() +
      "save\tB\ts1\n" +
      "drop-save\tB\ts1\n" +
      "create\tB\tBeta\tdoing\n" +
      "save\tB\ts1\n" +
      "backup\tB\tb1\n" +
      "drop-backup\tb1\n" +
      "create\tB\tGamma\tdone\n" +
      "backup\tB\tb1\n" +
      "rollback\tB\ts1\n" +
      "expect-gone\tB\tB@2\n" +
      "expect-card\tB\tdoing\tB@1\tBeta\t-\n" +
      "start\tC\t0\n" +
      "import\tC\tb1\n" +
      // The file was written before the rollback, so it still holds it.
      "expect-card\tC\tdone\tB@2\tGamma\t-\n",
    ),
  )
  assert_false(reuse.contains("error\t"), msg=reuse)
  assert_true(reuse.contains("drop-save\tB\ts1\n"), msg=reuse)
  assert_true(reuse.contains("drop-backup\tb1\n"), msg=reuse)
}

///|
test "G05: own operations recovered from a peer after a rollback close the hole in the log" {
  // `samples/joint_v3_rollback_reacquire.txt`: A rolls back to a save, gets
  // its lost card back from B's snapshot, and a peer below the hole is
  // answered by a full snapshot instead of an incremental reply without it.
  let lines : Array[String] = [
        "moonboard-trace-v3",
    "doc\treacquire",
    "start\tA\t0",
    "start\tB\t0",
    "start\tD\t0",
    "create\tA\tX\ttodo",
    "pull\tD\tA\tm1",
    "answer\tm1",
    "apply\tD\tm1",
    "save\tA\ts1",
    "create\tA\tY\ttodo",
    "pull\tB\tA\tm2",
    "answer\tm2",
    "apply\tB\tm2",
    "rollback\tA\ts1",
    "expect-card\tA\ttodo\tA@1\tX\t-",
    "expect-gone\tA\tA@2",
    "push\tB\tm3",
    "apply\tA\tm3",
    "expect-progress\tA\tA\t2",
    "create\tA\tZ\ttodo",
    "expect-clock\tA\t3",
    "pull\tD\tA\tm4",
    "answer\tm4",
    "apply\tD\tm4",
    "expect-converged\tA\tD",
    "expect-card\tB\ttodo\tA@2\tY\t-",
    "expect-card\tD\ttodo\tA@2\tY\t-",
  ]
  let output = plain(@core.replay_joint_trace(@core.join_lines(lines)))
  assert_true(
    output.contains("answer\tm4\tD\tA\tv=2\tfallback=1\treason=history-gap\tchanges=0"),
    msg=output,
  )
  assert_true(output.contains("progress\tA\tA:3"), msg=output)
  assert_true(output.contains("progress\tB\tA:2"), msg=output)
  assert_true(output.contains("todo\tA@2\tY\t"), msg=output)
  assert_false(output.contains("error\t"), msg=output)
}

///|
test "G05: a backup its author rolled back past is a stale replica that pulls cannot bring back" {
  // `samples/joint_v3_rollback_stale_backup.txt` pins the fourth boundary of
  // RFC §5.5: the engine and the model agree, and the two replicas still
  // show different cards after a complete pull exchange.  A snapshot push —
  // the browser host's transport — carries the tombstone back.
  let lines : Array[String] = [
        "moonboard-trace-v3",
    "doc\tstale-backup",
    "start\tA\t0",
    "start\tB\t0",
    "create\tA\tAlpha\ttodo",
    "create\tB\tBeta\tdoing",
    "pull\tA\tB\tm1",
    "answer\tm1",
    "apply\tA\tm1",
    "expect-card\tA\tdoing\tB@1\tBeta\t-",
    "pull\tB\tA\tm2",
    "answer\tm2",
    "apply\tB\tm2",
    "expect-card\tB\ttodo\tA@1\tAlpha\t-",
    "save\tB\ts1",
    "delete\tB\tA@1",
    "backup\tB\tb1",
    "expect-gone\tB\tA@1",
    "rollback\tB\ts1",
    "expect-card\tB\ttodo\tA@1\tAlpha\t-",
    "import\tA\tb1",
    "expect-gone\tA\tA@1",
    "pull\tB\tA\tm3",
    "answer\tm3",
    "apply\tB\tm3",
    "pull\tA\tB\tm4",
    "answer\tm4",
    "apply\tA\tm4",
    "expect-card\tB\ttodo\tA@1\tAlpha\t-",
    "expect-gone\tA\tA@1",
    "expect-progress\tB\tA\t1",
    "expect-progress\tA\tB\t1",
    "expect-tombstones\tA\t1",
    "expect-tombstones\tB\t0",
  ]
  let pulled = plain(@core.replay_joint_trace(@core.join_lines(lines)))
  assert_false(pulled.contains("error\t"), msg=pulled)
  assert_true(pulled.contains("state\tA\thistory=1\ttombstones=1\tbarrier=-"), msg=pulled)
  assert_true(pulled.contains("state\tB\thistory=1\ttombstones=0\tbarrier=-"), msg=pulled)
  assert_true(
    pulled.contains("answer\tm3\tB\tA\tv=2\tfallback=0\treason=incremental\tchanges=0"),
  )
  assert_true(
    pulled.contains("answer\tm4\tA\tB\tv=2\tfallback=0\treason=incremental\tchanges=0"),
  )
  let pushed = plain(
    @core.replay_joint_trace(
      head() +
      "create\tB\tBeta\tdoing\n" +
      "pull\tA\tB\tm1\n" +
      "answer\tm1\n" +
      "apply\tA\tm1\n" +
      "pull\tB\tA\tm2\n" +
      "answer\tm2\n" +
      "apply\tB\tm2\n" +
      "save\tB\ts1\n" +
      "delete\tB\tA@1\n" +
      "backup\tB\tb1\n" +
      "rollback\tB\ts1\n" +
      "import\tA\tb1\n" +
      "push\tA\tm3\n" +
      "apply\tB\tm3\n" +
      "expect-converged\tA\tB\n",
    ),
  )
  assert_false(pushed.contains("error\t"), msg=pushed)
  assert_true(pushed.contains("state\tB\thistory=1\ttombstones=1\tbarrier=-"), msg=pushed)
}

///|
test "G04-C: a replica started one below the largest clock issues the largest time once, then every write is logged as refused" {
  let last = "A@9223372036854775807"
  let trace =
    "moonboard-trace-v3\ndoc\tcodes\nstart\tA\t9223372036854775806\nstart\tB\t0\n" +
    "create\tA\tLast\ttodo\n" +
    "create\tA\tOver\ttodo\n" +
    "rename\tA\t" +
    last +
    "\tRenamed\n" +
    "move\tA\t" +
    last +
    "\tdoing\n" +
    "tag\tA\t" +
    last +
    "\thot\n" +
    "delete\tA\t" +
    last +
    "\n" +
    "expect-card\tA\ttodo\t" +
    last +
    "\tLast\t-\n" +
    "expect-clock\tA\t9223372036854775807\n" +
    "pull\tB\tA\tm1\n" +
    "answer\tm1\n" +
    "apply\tB\tm1\n" +
    "expect-card\tB\ttodo\t" +
    last +
    "\tLast\t-\n"
  let output = plain(@core.replay_joint_trace(trace))
  assert_false(output.contains("error\t"), msg=output)
  assert_true(output.contains("create\tA\t" + last + "\n"), msg=output)
  for verb in ["create", "rename", "move", "tag", "delete"].iter() {
    let target = if verb == "create" { "Over" } else { last }
    assert_true(
      output.contains("rejected\t" + verb + "\tA\t" + target + "\n"),
      msg=verb + ": " + output,
    )
  }
  // The refused writes left exactly one card, titled as created.
  assert_false(output.contains("Over\t"), msg=output)
  assert_false(output.contains("Renamed\t"), msg=output)
  assert_false(output.contains("hot"), msg=output)
}
