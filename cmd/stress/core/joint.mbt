///|
/// # Joint-fault trace replay (`moonboard-trace-v3`)
///
/// G05.  One deterministic trace drives several replicas through the faults the
/// sync protocol claims to survive — offline periods, delayed, duplicated,
/// reordered and lost messages, graceful restarts and crashes, old backups,
/// independent devices importing a snapshot, a same-identity rollback to an
/// earlier saved state, history trimming and certified tombstone reclaim — and
/// checks concrete business fields at checkpoints along the way.  Every fault
/// is stated by the trace itself, so the same lines are replayed by
/// `cmd/stress` and by the independent Python model (`JointMachine` in
/// `tools/reference_v2.py`) and the two outputs are compared byte for byte.
///
/// Verbs (fields are separated by one tab):
///
/// ```text
/// doc <document id>
/// start <node> <clock>                    a device; it may join at any time
/// create <node> <title> <column>
/// rename <node> <card id> <title>
/// move   <node> <card id> <column>
/// tag    <node> <card id> <tag>
/// untag  <node> <card id> <tag>
/// delete <node> <card id>
/// pull   <to> <from> <slot>               `to` puts its request into `slot`
/// answer <slot> [v1|v2]                   the slot's answerer replies (v2 unless stated)
/// push   <from> <slot> [v1|v2]            `from` puts a whole snapshot into `slot`
/// apply  <to> <slot>                      `to` applies the slot's reply or snapshot
/// drop   <slot>                           the message is lost
/// dup    <slot> <slot2>                   the message is delivered a second time
/// restart <node>                          record, progress and history are saved and restored
/// crash  <node>                           only the local record survived
/// backup <node> <name>                    export an exchangeable snapshot
/// import <node> <name>                    merge that snapshot (a new or the same device)
/// save   <node> <name>                    save the device's stored state
/// rollback <node> <name>                  the stored state goes back to that save
/// drop-save <node> <name>                 the host deletes that save
/// drop-backup <name>                      the host deletes that backup file
/// trim   <node> <floor>                   drop own log entries up to `floor`
/// forget <node>                           drop the whole own change log
/// certify <node> <member>[@v1|@unknown]...   the host certifies on `node`
/// compact <node>                          reclaim with the node's last certification
/// expect-card <node> <column> <id> <title> <tags|->
/// expect-gone <node> <id>
/// expect-dropped <node> <n>
/// expect-converged <node> <node>...       the listed replicas show the same cards
/// expect-clock <node> <clock>
/// expect-history <node> <n>
/// expect-tombstones <node> <n>
/// expect-progress <node> <writer> <seq>
/// ```
///
/// Local writes that the engine rejects (an edit on a deleted or unknown card)
/// do not stop the replay; they are recorded as `rejected`.  A message stays in
/// its slot until the trace drops it, so `apply` twice is a duplicate delivery
/// and an older slot may be applied after a newer one.  A save or a backup
/// stays as long as the trace keeps it: a long run states the host's retention
/// with `drop-save` and `drop-backup`, so what the replay holds stays bounded.
///
/// The output is deterministic:
///
/// ```text
/// trace   moonboard-trace-v3
/// doc     <document id>
/// create  <node> <card id>
/// rejected <verb> <node> <card id>
/// push    <slot> <from> v=<1|2>
/// answer  <slot> <to> <from> v=<1|2> fallback=<0|1> reason=<...> changes=<n>
/// apply   <slot> <to> fallback=<0|1> regressed=<0|1> dropped=<n>
/// import  <node> <name> regressed=<0|1> dropped=<n>
/// restart | crash | rollback | backup | save | drop | dup | forget | drop-save | drop-backup ...
/// trim    <node> dropped=<n>
/// certify <node> ok=<0|1> <barrier | cause and writers>
/// compact <node> ok=<0|1> tombstones=<n> log_entries=<n>
/// node    <node> <clock>
/// state   <node> history=<n> tombstones=<n> barrier=<w:seq ...|->
/// progress <node> <w>:<seq> ...
/// view    <node>
/// <column>\t<card id>\t<title>\t<tags joined by ",">
/// ```
///
/// `size\t<event>\t<slot>\t<kind>\t<bytes>` lines are measurements of the
/// messages the engine built, written next to the event that built them
/// (`kind` is `request`, `reply`, `fallback` for a snapshot sent as a reply,
/// `snapshot` for a push, or `backup`).
/// `time\t<class>\t<count>\t<total ns>\t<max ns>` lines come last and sum the
/// wall time each class of event took (`restart`, `crash`, `rollback`,
/// `import`, `save`, `backup`, the message verbs, `write` for local edits,
/// `trim`, `forget`, `certify`, `compact`, `other`).  Both are the only lines
/// the Python model does not produce; `tools/joint_diff.py` strips them before
/// comparing and reports them as the byte counts and the recovery times of
/// the run.
///
/// A malformed event, a message that cannot be delivered or a failed checkpoint
/// stops the replay with `error <event number> <code>`.
pub fn replay_joint_trace(text : String) -> String {
  let lines = joint_lines(text)
  if lines.length() == 0 || lines[0] != "moonboard-trace-v3" {
    return "error\t0\tbad-header"
  }
  let joint = Joint::{
    doc_id: "",
    sessions: Map([]),
    order: [],
    slots: Map([]),
    backups: Map([]),
    saves: Map([]),
    barriers: Map([]),
    out: [],
    times: Map([]),
  }
  let mut index = 1
  while index < lines.length() {
    let parts = joint_fields(lines[index])
    let stamp = @bench.monotonic_clock_start()
    let code = joint_step(joint, index, parts)
    let elapsed = @bench.monotonic_clock_end(stamp)
    joint_time(joint, joint_class(parts[0]), elapsed)
    if code != "" {
      return "error\t\{index}\t" + code
    }
    index = index + 1
  }
  if joint.doc_id == "" {
    return "error\t0\tmissing-doc"
  }
  let out : Array[String] = ["trace\tmoonboard-trace-v3", "doc\t" + joint.doc_id]
  for line in joint.out.iter() {
    out.push(line)
  }
  for line in joint_render(joint.order, joint.sessions).iter() {
    out.push(line)
  }
  for line in joint_times_text(joint.times).iter() {
    out.push(line)
  }
  @moonbit-crdt.join_with(out, "\n")
}

///|
/// Trace lines joined the way the CLI reads a file: one event per line.
pub fn join_lines(lines : Array[String]) -> String {
  @moonbit-crdt.join_with(lines, "\n")
}

///|
// One in-flight message.  A request, a reply or a pushed snapshot stays in its
// slot until the trace answers, applies, duplicates or drops it.
priv struct Slot {
  kind : Int // 0 request, 1 reply, 2 snapshot
  to : String
  from : String
  text : String
}

///|
// What a device persists: the local record, the per-writer progress and the
// retained change log — the triple the browser host and the SDK store.
priv struct Stored {
  record : String
  progress : Array[(String, Int64)]
  history : String
}

///|
priv struct Joint {
  mut doc_id : String
  sessions : Map[String, @moonbit-crdt.Session]
  order : Array[String]
  slots : Map[String, Slot]
  backups : Map[String, String]
  saves : Map[String, Stored]
  // The barrier each node's host certified last; a refused certification,
  // a restart, a crash or a rollback drops it, so a stale authorization is
  // never compacted with.
  barriers : Map[String, Map[String, Int64]]
  out : Array[String]
  // Per class of event: how many, total nanoseconds, longest.
  times : Map[String, (Int, Int64, Int64)]
}

///|
fn joint_step(joint : Joint, index : Int, parts : Array[String]) -> String {
  let verb = parts[0]
  if verb == "doc" {
    if joint.doc_id != "" {
      return "duplicate-doc"
    }
    if parts.length() != 2 {
      return "bad-arity"
    }
    joint.doc_id = parts[1]
  } else if verb == "start" {
    if joint.doc_id == "" {
      return "missing-doc"
    }
    if parts.length() != 3 {
      return "bad-arity"
    }
    if joint.sessions.get(parts[1]) is Some(_) {
      return "duplicate-node"
    }
    let clock = match joint_i64(parts[2]) {
      Some(value) => value
      None => return "bad-clock"
    }
    joint.sessions.set(
      parts[1],
      @moonbit-crdt.Session::start(
        @moonbit-crdt.Board::new(joint.doc_id),
        @moonbit-crdt.ReplicaIdentity::new(parts[1], clock),
      ),
    )
    joint.order.push(parts[1])
  } else if verb == "create" {
    if parts.length() != 4 {
      return "bad-arity"
    }
    match joint.sessions.get(parts[1]) {
      None => return "unknown-node"
      Some(session) => {
        let id = session.create_card(parts[2], parts[3])
        if id == "" {
          // G04-C: the writer has no number left.  The write is logged as
          // refused, like any other the engine did not make — never as a
          // card with an empty id.
          joint.out.push("rejected\tcreate\t" + parts[1] + "\t" + parts[2])
        } else {
          joint.out.push("create\t" + parts[1] + "\t" + id)
        }
      }
    }
  } else if verb == "rename" || verb == "move" || verb == "tag" || verb == "untag" {
    if parts.length() != 4 {
      return "bad-arity"
    }
    let session = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    let accepted = if verb == "rename" {
      session.rename_card(parts[2], parts[3])
    } else if verb == "move" {
      session.move_card(parts[2], parts[3])
    } else if verb == "tag" {
      session.add_tag(parts[2], parts[3])
    } else {
      session.remove_tag(parts[2], parts[3])
    }
    if !accepted {
      joint.out.push("rejected\t" + verb + "\t" + parts[1] + "\t" + parts[2])
    }
  } else if verb == "delete" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    match joint.sessions.get(parts[1]) {
      None => return "unknown-node"
      Some(session) =>
        if !session.delete_card(parts[2]) {
          joint.out.push("rejected\tdelete\t" + parts[1] + "\t" + parts[2])
        }
    }
  } else if verb == "pull" {
    if parts.length() != 4 {
      return "bad-arity"
    }
    let to = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    if joint.sessions.get(parts[2]) is None {
      return "unknown-node"
    }
    if joint.slots.contains(parts[3]) {
      return "slot-in-use"
    }
    let request = to.sync_request()
    joint_measure(joint, index, parts[3], "request", request)
    joint.slots.set(
      parts[3],
      Slot::{ kind: 0, to: parts[1], from: parts[2], text: request },
    )
  } else if verb == "answer" {
    if parts.length() != 2 && parts.length() != 3 {
      return "bad-arity"
    }
    let v2 = if parts.length() == 2 {
      true
    } else if parts[2] == "v2" {
      true
    } else if parts[2] == "v1" {
      false
    } else {
      return "bad-version"
    }
    let slot = match joint.slots.get(parts[1]) {
      Some(v) => v
      None => return "unknown-slot"
    }
    if slot.kind != 0 {
      return "not-a-request"
    }
    let from = match joint.sessions.get(slot.from) {
      Some(v) => v
      None => return "unknown-node"
    }
    let decision = from.sync_decision(slot.text)
    let reply = if v2 {
      from.answer_sync_v2(slot.text)
    } else {
      from.answer_sync(slot.text)
    }
    joint.out.push(
      "answer\t" +
      parts[1] +
      "\t" +
      slot.to +
      "\t" +
      slot.from +
      "\tv=" +
      (if v2 { "2" } else { "1" }) +
      "\tfallback=" +
      (if joint_flag(reply, "fallback") { "1" } else { "0" }) +
      "\treason=" +
      decision.label() +
      "\tchanges=" +
      "\{joint_count(reply, "change")}",
    )
    // A fallback reply is a whole snapshot in reply form; it is counted apart
    // from the incremental replies.
    joint_measure(
      joint,
      index,
      parts[1],
      if joint_flag(reply, "fallback") { "fallback" } else { "reply" },
      reply,
    )
    joint.slots.set(
      parts[1],
      Slot::{ kind: 1, to: slot.to, from: slot.from, text: reply },
    )
  } else if verb == "push" {
    if parts.length() != 3 && parts.length() != 4 {
      return "bad-arity"
    }
    let v2 = if parts.length() == 3 {
      true
    } else if parts[3] == "v2" {
      true
    } else if parts[3] == "v1" {
      false
    } else {
      return "bad-version"
    }
    let from = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    if joint.slots.contains(parts[2]) {
      return "slot-in-use"
    }
    let snapshot = if v2 { from.export_snapshot_v2() } else { from.export_snapshot() }
    joint.out.push(
      "push\t" + parts[2] + "\t" + parts[1] + "\tv=" + (if v2 { "2" } else { "1" }),
    )
    joint_measure(joint, index, parts[2], "snapshot", snapshot)
    joint.slots.set(
      parts[2],
      Slot::{ kind: 2, to: "", from: parts[1], text: snapshot },
    )
  } else if verb == "apply" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    let slot = match joint.slots.get(parts[2]) {
      Some(v) => v
      None => return "unknown-slot"
    }
    if slot.kind == 0 {
      return "not-deliverable"
    }
    if slot.kind == 1 && slot.to != parts[1] {
      return "wrong-destination"
    }
    let to = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    let fallback = slot.kind == 2 || joint_flag(slot.text, "fallback")
    let regressed = fallback && !joint_past(to, joint_barrier(slot.text))
    let before = to.reset_dropped_edits()
    if slot.kind == 1 {
      if !to.apply_sync_reply(slot.text).is_ok() {
        return "apply-rejected"
      }
    } else {
      match to.receive_snapshot(slot.text) {
        @moonbit-crdt.ReceiveResult::Merged => ()
        @moonbit-crdt.ReceiveResult::Rejected(_) => return "apply-rejected"
      }
    }
    joint.out.push(
      "apply\t" +
      parts[2] +
      "\t" +
      parts[1] +
      "\tfallback=" +
      (if fallback { "1" } else { "0" }) +
      "\tregressed=" +
      (if regressed { "1" } else { "0" }) +
      "\tdropped=\{to.reset_dropped_edits() - before}",
    )
    // Delivered: the slot is emptied, so a `dup` beforehand is what states a
    // duplicate delivery, and a long run keeps only in-flight messages.
    joint.slots.remove(parts[2])
  } else if verb == "drop" {
    if parts.length() != 2 {
      return "bad-arity"
    }
    if joint.slots.get(parts[1]) is None {
      return "unknown-slot"
    }
    joint.slots.remove(parts[1])
    joint.out.push("drop\t" + parts[1])
  } else if verb == "dup" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    let slot = match joint.slots.get(parts[1]) {
      Some(v) => v
      None => return "unknown-slot"
    }
    if joint.slots.contains(parts[2]) {
      return "slot-in-use"
    }
    joint.slots.set(parts[2], slot)
    joint.out.push("dup\t" + parts[1] + "\t" + parts[2])
  } else if verb == "restart" || verb == "crash" {
    if parts.length() != 2 {
      return "bad-arity"
    }
    let session = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    let stored = if verb == "restart" {
      joint_store(session)
    } else {
      Stored::{ record: session.save_local(), progress: [], history: "" }
    }
    match joint_restore(stored) {
      Some(restored) => {
        joint.sessions.set(parts[1], restored)
        joint.barriers.remove(parts[1])
        joint.out.push(verb + "\t" + parts[1])
      }
      None => return "decode-failed"
    }
  } else if verb == "backup" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    let session = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    if joint.backups.contains(parts[2]) {
      return "duplicate-name"
    }
    let snapshot = session.export_snapshot_v2()
    joint_measure(joint, index, parts[2], "backup", snapshot)
    joint.backups.set(parts[2], snapshot)
    joint.out.push("backup\t" + parts[1] + "\t" + parts[2])
  } else if verb == "import" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    let session = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    let snapshot = match joint.backups.get(parts[2]) {
      Some(v) => v
      None => return "unknown-backup"
    }
    let regressed = !joint_past(session, joint_barrier(snapshot))
    let before = session.reset_dropped_edits()
    match session.receive_snapshot(snapshot) {
      @moonbit-crdt.ReceiveResult::Merged => ()
      @moonbit-crdt.ReceiveResult::Rejected(_) => return "import-rejected"
    }
    joint.out.push(
      "import\t" +
      parts[1] +
      "\t" +
      parts[2] +
      "\tregressed=" +
      (if regressed { "1" } else { "0" }) +
      "\tdropped=\{session.reset_dropped_edits() - before}",
    )
  } else if verb == "save" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    let session = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    if joint.saves.contains(parts[2]) {
      return "duplicate-name"
    }
    joint.saves.set(parts[2], joint_store(session))
    joint.out.push("save\t" + parts[1] + "\t" + parts[2])
  } else if verb == "rollback" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    if joint.sessions.get(parts[1]) is None {
      return "unknown-node"
    }
    let stored = match joint.saves.get(parts[2]) {
      Some(v) => v
      None => return "unknown-save"
    }
    match joint_restore(stored) {
      Some(restored) => {
        joint.sessions.set(parts[1], restored)
        joint.barriers.remove(parts[1])
        joint.out.push("rollback\t" + parts[1] + "\t" + parts[2])
      }
      None => return "decode-failed"
    }
  } else if verb == "drop-save" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    if joint.sessions.get(parts[1]) is None {
      return "unknown-node"
    }
    if joint.saves.get(parts[2]) is None {
      return "unknown-save"
    }
    joint.saves.remove(parts[2])
    joint.out.push("drop-save\t" + parts[1] + "\t" + parts[2])
  } else if verb == "drop-backup" {
    if parts.length() != 2 {
      return "bad-arity"
    }
    if joint.backups.get(parts[1]) is None {
      return "unknown-backup"
    }
    joint.backups.remove(parts[1])
    joint.out.push("drop-backup\t" + parts[1])
  } else if verb == "trim" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    let session = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    let floor = match joint_i64(parts[2]) {
      Some(value) => value
      None => return "bad-floor"
    }
    if floor < 0L {
      return "bad-floor"
    }
    joint.out.push("trim\t" + parts[1] + "\tdropped=\{session.trim_history(floor)}")
  } else if verb == "forget" {
    if parts.length() != 2 {
      return "bad-arity"
    }
    match joint.sessions.get(parts[1]) {
      None => return "unknown-node"
      Some(session) => {
        session.forget_history()
        joint.out.push("forget\t" + parts[1])
      }
    }
  } else if verb == "certify" {
    return joint_certify(joint, parts)
  } else if verb == "compact" {
    if parts.length() != 2 {
      return "bad-arity"
    }
    let session = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    match joint.barriers.get(parts[1]) {
      None => joint.out.push("compact\t" + parts[1] + "\tok=0\tno-certification")
      Some(barrier) =>
        match session.compact(barrier) {
          @moonbit-crdt.CompactResult::Compacted(report) =>
            joint.out.push(
              "compact\t" +
              parts[1] +
              "\tok=1\ttombstones=\{report.tombstones()}" +
              "\tlog_entries=\{report.log_entries()}",
            )
          @moonbit-crdt.CompactResult::Refused(_) => joint.out.push("compact\t" + parts[1] + "\tok=0\trefused")
        }
    }
  } else if verb == "expect-card" {
    if parts.length() != 6 {
      return "bad-arity"
    }
    let session = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    let expected_tags = if parts[5] == "-" { "" } else { parts[5] }
    match session.view().find(parts[3]) {
      Some(card) => {
        let actual_tags = @moonbit-crdt.join_with(card.tags(), ",")
        if card.column() != parts[2] ||
          card.title() != parts[4] ||
          actual_tags != expected_tags {
          return "expect-card-mismatch"
        }
      }
      None => return "expect-card-missing"
    }
  } else if verb == "expect-gone" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    let session = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    if session.view().find(parts[2]) is Some(_) {
      return "expect-gone-visible"
    }
  } else if verb == "expect-dropped" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    return joint_expect(joint, parts[1], parts[2], "expect-dropped-mismatch", fn(
      session,
    ) { session.reset_dropped_edits().to_int64() })
  } else if verb == "expect-clock" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    return joint_expect(joint, parts[1], parts[2], "expect-clock-mismatch", fn(
      session,
    ) { session.clock() })
  } else if verb == "expect-history" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    return joint_expect(joint, parts[1], parts[2], "expect-history-mismatch", fn(
      session,
    ) { session.history_length().to_int64() })
  } else if verb == "expect-tombstones" {
    if parts.length() != 3 {
      return "bad-arity"
    }
    return joint_expect(joint, parts[1], parts[2], "expect-tombstones-mismatch", fn(
      session,
    ) { session.board().tombstone_count().to_int64() })
  } else if verb == "expect-progress" {
    if parts.length() != 4 {
      return "bad-arity"
    }
    return joint_expect(joint, parts[1], parts[3], "expect-progress-mismatch", fn(
      session,
    ) { session.synced_through(parts[2]) })
  } else if verb == "expect-converged" {
    if parts.length() < 3 {
      return "bad-arity"
    }
    let first = match joint.sessions.get(parts[1]) {
      Some(v) => v
      None => return "unknown-node"
    }
    let expected = first.view().render()
    let mut i = 2
    while i < parts.length() {
      let session = match joint.sessions.get(parts[i]) {
        Some(v) => v
        None => return "unknown-node"
      }
      if session.view().render() != expected {
        return "not-converged"
      }
      i = i + 1
    }
  } else {
    return "unknown-op"
  }
  ""
}

///|
// `certify <node> <member>[@v1|@unknown]...`: the members are the devices whose
// reports the host holds, with the capability the host verified for each.  The
// refusal cause is classified here from the written rules and cross-checked
// against the engine's own decision, so the record names every writer that
// blocked certification instead of whichever the engine happened to visit
// first.
fn joint_certify(joint : Joint, parts : Array[String]) -> String {
  if parts.length() < 2 {
    return "bad-arity"
  }
  let node = parts[1]
  let session = match joint.sessions.get(node) {
    Some(v) => v
    None => return "unknown-node"
  }
  let members : Array[@moonbit-crdt.MemberConfirmation] = []
  let names : Array[String] = []
  let caps : Array[Int] = [] // 2 v2, 1 v1, 0 unknown
  let mut i = 2
  while i < parts.length() {
    let spec = parts[i]
    let (name, capability) = match spec.split_once("@") {
      None => (spec, 2)
      Some((head, tag)) =>
        if tag == "v2" {
          (head.to_owned(), 2)
        } else if tag == "v1" {
          (head.to_owned(), 1)
        } else if tag == "unknown" {
          (head.to_owned(), 0)
        } else {
          return "bad-capability"
        }
    }
    let device = match joint.sessions.get(name) {
      Some(v) => v
      None => return "unknown-node"
    }
    let applied : Map[String, Int64] = Map([])
    for writer in device.progress_writers().iter() {
      applied.set(writer, device.synced_through(writer))
    }
    members.push(
      @moonbit-crdt.MemberConfirmation::new(
        device.writer(),
        if capability == 2 {
          @moonbit-crdt.CompactionCapable
        } else if capability == 1 {
          @moonbit-crdt.CompactionLegacyV1
        } else {
          @moonbit-crdt.CompactionCapabilityUnknown
        },
        applied,
      ),
    )
    names.push(name)
    caps.push(capability)
    i = i + 1
  }
  // The written rules, in the engine's order of precedence.
  let mut cause = ""
  let writers : Array[String] = []
  if names.length() == 0 {
    cause = "no-members"
  } else {
    // -1 while every member so far is compaction capable.
    let mut blocking = -1
    for capability in caps.iter() {
      if capability != 2 && blocking < 0 {
        blocking = capability
      }
    }
    if blocking >= 0 {
      cause = if blocking == 1 { "v1" } else { "unknown" }
      let mut k = 0
      while k < names.length() {
        if caps[k] == blocking {
          writers.push(names[k])
        }
        k = k + 1
      }
    } else {
      // G07-4 (RFC §9 D5): the known writer set includes the node's own
      // progress plus every historical writer provably present in its board
      // (cards, LWW timestamps, tag dot counters/dots, v2 tombstones, barriers).
      let known = session.progress_writers()
      for writer in session.board().known_writers().iter() {
        if !known.contains(writer) {
          known.push(writer)
        }
      }
      for writer in known.iter() {
        if writer != node && !names.contains(writer) {
          writers.push(writer)
        }
      }
      if writers.length() > 0 {
        cause = "no-confirmation"
      }
    }
  }
  let sorted = @moonbit-crdt.sort_strings(writers)
  let listed = @moonbit-crdt.join_with(sorted, " ")
  let cert = session.certify_compaction(members)
  if cause == "" {
    if !cert.is_authorized() {
      return "certify-disagrees"
    }
    let barrier = cert.barrier()
    joint.barriers.set(node, barrier)
    let text = joint_barrier_text(barrier)
    joint.out.push("certify\t" + node + "\tok=1\t" + (if text == "" { "-" } else { text }))
  } else {
    if cert.is_authorized() {
      return "certify-disagrees"
    }
    joint.barriers.remove(node)
    joint.out.push(
      "certify\t" + node + "\tok=0\t" + cause + "\t" + listed,
    )
  }
  ""
}

///|
// One numeric checkpoint: the expected text is parsed here so both an
// unparsable expectation and a wrong value are reported.
fn joint_expect(
  joint : Joint,
  node : String,
  expected : String,
  mismatch : String,
  actual : (@moonbit-crdt.Session) -> Int64,
) -> String {
  let session = match joint.sessions.get(node) {
    Some(v) => v
    None => return "unknown-node"
  }
  let wanted = match joint_i64(expected) {
    Some(v) => v
    None => return "bad-count"
  }
  if actual(session) != wanted {
    return mismatch
  }
  ""
}

///|
// The device's stored state: the record, the progress block and the retained
// change log.
fn joint_store(session : @moonbit-crdt.Session) -> Stored {
  let progress : Array[(String, Int64)] = []
  for writer in session.progress_writers().iter() {
    progress.push((writer, session.synced_through(writer)))
  }
  Stored::{
    record: session.save_local(),
    progress: progress,
    history: session.export_history(),
  }
}

///|
// Rebuilds a session the way the browser host and the SDK do: the record
// first, then the stored progress, then the stored change log.
fn joint_restore(stored : Stored) -> @moonbit-crdt.Session? {
  match @moonbit-crdt.decode_local(stored.record) {
    @moonbit-crdt.LocalResult::Restored(record) => {
      let session = @moonbit-crdt.Session::restore(record)
      for pair in stored.progress.iter() {
        session.note_progress(pair.0, pair.1)
      }
      session.import_history(stored.history)
      Some(session)
    }
    @moonbit-crdt.LocalResult::LocalFailed(_) => None
  }
}

///|
fn joint_past(session : @moonbit-crdt.Session, barrier : Map[String, Int64]) -> Bool {
  let mut past = true
  for (writer, seq) in barrier.iter() {
    if session.synced_through(writer) < seq {
      past = false
    }
  }
  past
}

///|
// The space-separated fields of a protocol line (requests, replies and
// snapshots); trace lines themselves are tab-separated.
fn joint_words(line : String) -> Array[String] {
  let out = []
  for part in line.split(" ").iter() {
    out.push(part.to_owned())
  }
  out
}

///|
// The barrier a message carries: the `compact` lines of a v2 reply or of a v2
// snapshot.  A v1 message has none, so it never resets the receiver.
fn joint_barrier(text : String) -> Map[String, Int64] {
  let barrier : Map[String, Int64] = Map([])
  for raw in text.split("\n").iter() {
    let fields = joint_words(raw.to_owned())
    if fields.length() == 3 && fields[0] == "compact" {
      match @moonbit-crdt.unescape_field(fields[1]) {
        Some(writer) =>
          match joint_i64(fields[2]) {
            Some(seq) => barrier.set(writer, seq)
            None => ()
          }
        None => ()
      }
    }
  }
  barrier
}

///|
fn joint_barrier_text(barrier : Map[String, Int64]) -> String {
  let writers = []
  for (writer, _) in barrier.iter() {
    writers.push(writer)
  }
  let parts = []
  for writer in @moonbit-crdt.sort_strings(writers).iter() {
    let seq = match barrier.get(writer) {
      Some(v) => v
      None => 0L
    }
    parts.push(writer + ":" + "\{seq}")
  }
  @moonbit-crdt.join_with(parts, " ")
}

///|
fn joint_measure(
  joint : Joint,
  index : Int,
  slot : String,
  kind : String,
  text : String,
) -> Unit {
  joint.out.push(
    "size\t\{index}\t" + slot + "\t" + kind + "\t\{@utf8.encode(text).length()}",
  )
}

///|
// What an event costs: a recovery rebuilds a session, a message is encoded,
// delivered or applied, a write changes the board.
fn joint_class(verb : String) -> String {
  match verb {
    "restart" | "crash" | "rollback" | "import" | "save" | "backup" |
    "pull" | "answer" | "apply" | "push" | "trim" | "forget" | "certify" |
    "compact"
      => verb
    "create" | "rename" | "move" | "tag" | "untag" | "delete" => "write"
    _ => "other"
  }
}

///|
fn joint_time(joint : Joint, class : String, elapsed_us : Double) -> Unit {
  let elapsed_ns = (elapsed_us * 1000.0 + 0.5).to_int64()
  match joint.times.get(class) {
    None => joint.times.set(class, (1, elapsed_ns, elapsed_ns))
    Some((count, total, longest)) =>
      joint.times.set(
        class,
        (count + 1, total + elapsed_ns, if elapsed_ns > longest { elapsed_ns } else { longest }),
      )
  }
}

///|
fn joint_times_text(times : Map[String, (Int, Int64, Int64)]) -> Array[String] {
  let classes = []
  for (class, _) in times.iter() {
    classes.push(class)
  }
  let out = []
  for class in @moonbit-crdt.sort_strings(classes).iter() {
    let (count, total, longest) = match times.get(class) {
      Some(v) => v
      None => (0, 0L, 0L)
    }
    out.push("time\t" + class + "\t\{count}\t\{total}\t\{longest}")
  }
  out
}

///|
// `key 1` / `key 0` anywhere in a message.
fn joint_flag(text : String, key : String) -> Bool {
  for raw in text.split("\n").iter() {
    let fields = joint_words(raw.to_owned())
    if fields.length() == 2 && fields[0] == key {
      return fields[1] != "0"
    }
  }
  false
}

///|
fn joint_count(text : String, key : String) -> Int {
  let mut count = 0
  for raw in text.split("\n").iter() {
    let fields = joint_words(raw.to_owned())
    if fields.length() >= 1 && fields[0] == key {
      count = count + 1
    }
  }
  count
}

///|
fn joint_render(order : Array[String], sessions : Map[String, @moonbit-crdt.Session]) -> Array[String] {
  let out : Array[String] = []
  for node in order.iter() {
    match sessions.get(node) {
      Some(session) => {
        out.push("node\t" + node + "\t" + "\{session.clock()}")
        let barrier = joint_barrier_text(session.board().compact_barrier())
        out.push(
          "state\t" +
          node +
          "\thistory=\{session.history_length()}" +
          "\ttombstones=\{session.board().tombstone_count()}" +
          "\tbarrier=" +
          (if barrier == "" { "-" } else { barrier }),
        )
        let progress = []
        for writer in session.progress_writers().iter() {
          progress.push(writer + ":" + "\{session.synced_through(writer)}")
        }
        out.push("progress\t" + node + "\t" + @moonbit-crdt.join_with(progress, " "))
        out.push("view\t" + node)
        for line in session.view().render().split("\n").iter() {
          if line != "" {
            out.push(line.to_owned())
          }
        }
      }
      None => ()
    }
  }
  out
}

///|
fn joint_lines(text : String) -> Array[String] {
  let lines : Array[String] = []
  for raw in text.split("\n").iter() {
    let line = raw.trim()
    if line != "" {
      lines.push(line.to_owned())
    }
  }
  lines
}

///|
// The tab-separated fields of a trace line.
fn joint_fields(line : String) -> Array[String] {
  let out = []
  for part in line.split("\t").iter() {
    out.push(part.to_owned())
  }
  out
}

///|
/// A non-negative decimal integer that fits an `Int64`, or `None` for
/// anything else — a clock, a floor or a count of the joint trace, read the
/// way the engine's own formats read one (G04-C).  This used to wrap around
/// past the largest Int64 and to take a negative clock; such a number now
/// stops the replay with the event's own refusal code.
fn joint_i64(text : String) -> Int64? {
  let units = text.code_units()
  if units.length() == 0 {
    return None
  }
  let mut i = 0
  let mut value = 0L
  while i < units.length() {
    let d = units[i]
    if d < 48 || d > 57 {
      return None
    }
    let add = d.to_int64() - 48L
    if value > (9223372036854775807L - add) / 10L {
      return None
    }
    value = value * 10L + add
    i = i + 1
  }
  Some(value)
}
