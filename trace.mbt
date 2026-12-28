///|
/// # Application-level board trace
///
/// A trace is a line-oriented, tab-separated log of the operations and
/// snapshot deliveries that a pair of board replicas performed.  Replaying it
/// drives the same public `Session` API the UI uses, so the CLI, the browser
/// demo and an independent reference model can be compared on one artefact.
///
/// Format (`moonboard-trace-v1`):
///
/// ```text
/// moonboard-trace-v1
/// doc <document id>
/// start  <node> <clock>
/// create <node> <title> <column>
/// rename <node> <card id> <title>
/// move   <node> <card id> <column>
/// tag    <node> <card id> <tag>
/// untag  <node> <card id> <tag>
/// delete <node> <card id>
/// deliver <to> <from>
/// restart <node>
/// ```
///
/// Fields are separated by one tab; titles and tags may contain spaces but not
/// tabs or newlines.  `deliver` imports the sender's current exchangeable
/// snapshot, so offline periods are simply the absence of deliveries.
/// `restart` saves the local recovery record and restores it immediately,
/// which checks that the writer identity and logical clock survive.
///
/// The replay output is deterministic:
///
/// ```text
/// doc <document id>
/// node <node> <clock>
/// view <node>
/// <column>\t<card id>\t<title>\t<tags joined by ",">
/// ```
///
/// A malformed or rejected event stops the replay with
/// `error <event number> <code>`.
pub fn replay_trace(text : String) -> String {
  let lines = trace_lines(text)
  if lines.length() == 0 {
    return "error\t0\tbad-header"
  }
  if lines[0] == "moonboard-trace-v2" {
    return replay_recovery_trace(text)
  }
  if lines[0] != "moonboard-trace-v1" {
    return "error\t0\tbad-header"
  }
  return replay_trace_v1(lines)
}

///|
fn trace_lines(text : String) -> Array[String] {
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
fn replay_trace_v1(lines : Array[String]) -> String {
  let mut doc_id = ""
  let sessions : Map[String, Session] = Map([])
  let order : Array[String] = []
  let mut index = 1
  while index < lines.length() {
    let parts = split_tab(lines[index])
    let verb = parts[0]
    if verb == "doc" {
      if doc_id != "" {
        return trace_error(index, "duplicate-doc")
      }
      if parts.length() != 2 {
        return trace_error(index, "bad-arity")
      }
      doc_id = parts[1]
    } else if verb == "start" {
      if doc_id == "" {
        return trace_error(index, "missing-doc")
      }
      if parts.length() != 3 {
        return trace_error(index, "bad-arity")
      }
      let node = parts[1]
      if sessions.get(node) is Some(_) {
        return trace_error(index, "duplicate-node")
      }
      let clock = match parse_trace_i64(parts[2]) {
        Some(value) => value
        None => return trace_error(index, "bad-clock")
      }
      sessions.set(
        node,
        Session::start(Board::new(doc_id), ReplicaIdentity::new(node, clock)),
      )
      order.push(node)
    } else if verb == "create" {
      if parts.length() != 4 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          // G04-C: a writer with no number left refuses the write; an empty
          // id is that refusal, not a card.
          if session.create_card(parts[2], parts[3]) == "" {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "rename" {
      if parts.length() != 4 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          if !session.rename_card(parts[2], parts[3]) {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "move" {
      if parts.length() != 4 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          if !session.move_card(parts[2], parts[3]) {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "tag" {
      if parts.length() != 4 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          if !session.add_tag(parts[2], parts[3]) {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "untag" {
      if parts.length() != 4 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          if !session.remove_tag(parts[2], parts[3]) {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "delete" {
      if parts.length() != 3 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          if !session.delete_card(parts[2]) {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "deliver" {
      if parts.length() != 3 {
        return trace_error(index, "bad-arity")
      }
      let from = match sessions.get(parts[2]) {
        Some(session) => session
        None => return trace_error(index, "unknown-node")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          match session.receive_snapshot(from.export_snapshot()) {
            ReceiveResult::Merged => ()
            ReceiveResult::Rejected(_) =>
              return trace_error(index, "merge-rejected")
          }
      }
    } else if verb == "restart" {
      if parts.length() != 2 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          match decode_local(session.save_local()) {
            LocalResult::Restored(saved) => {
              sessions.set(parts[1], Session::restore(saved))
            }
            LocalResult::LocalFailed(_) =>
              return trace_error(index, "decode-failed")
          }
      }
    } else {
      return trace_error(index, "unknown-op")
    }
    index = index + 1
  }
  if doc_id == "" {
    return trace_error(0, "missing-doc")
  }
  trace_render(doc_id, order, sessions)
}

///|
/// The trace the browser demo downloads.  It performs the B03 convergence
/// story plus concurrent title edits, a tag, a move and a deletion; the
/// expected view is asserted by `B04: the sample trace replays to both
/// replicas' final fields`.
pub fn sample_trace() -> String {
  join_with(
    [
      "moonboard-trace-v1",
      "doc\tweb-board",
      "start\tnode-a\t0",
      "start\tnode-b\t0",
      "create\tnode-a\tCard 1\ttodo",
      "tag\tnode-a\tnode-a@1\turgent",
      "deliver\tnode-b\tnode-a",
      "create\tnode-b\tCard 2\ttodo",
      "rename\tnode-a\tnode-a@1\tCard 1 edited",
      "deliver\tnode-b\tnode-a",
      "rename\tnode-b\tnode-a@1\tCard 1 from-b",
      "deliver\tnode-a\tnode-b",
      "create\tnode-a\tCard 3\ttodo",
      "create\tnode-b\tCard 3\ttodo",
      "restart\tnode-b",
      "deliver\tnode-b\tnode-a",
      "deliver\tnode-a\tnode-b",
      "move\tnode-a\tnode-a@1\tdoing",
      "deliver\tnode-b\tnode-a",
      "delete\tnode-b\tnode-b@3",
      "deliver\tnode-a\tnode-b",
    ],
    "\n",
  )
}

///|
/// The recovery trace the browser exports (F02): a minimal synthetic board
/// whose old backup is not involved — a replica goes offline before the
/// delete, its edits are kept only where the card still exists, and the
/// v2 exchange resets it once.  Every interesting fact is checkpointed with
/// `expect-card` / `expect-dropped`, so a third party who edits an expected
/// field gets a failing replay instead of a silent pass.
///
/// The replay output records the barrier, the fallback reason, the dropped
/// count and the final fields (see `replay_recovery_trace`).
pub fn sample_recovery_trace() -> String {
  join_with(
    [
      "moonboard-trace-v2",
      "doc\trecovery-demo",
      "start\tA\t0",
      "start\tB\t0",
      "start\tR\t0",
      "create\tA\talpha\ttodo",
      "sync\tB\tA",
      "sync\tR\tA",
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
      "sync\tR\tA",
      "expect-card\tR\tdone\tB@2\tY2\t-",
      "sync\tA\tR",
      "expect-card\tA\tdone\tB@2\tY2\t-",
      "sync\tR\tA",
      "sync\tA\tR",
      "deliver\tA\tR",
      "expect-card\tA\tdone\tB@2\tY2\t-",
      "sync\tB\tR",
      "sync\tB\tA",
      "expect-card\tB\tdone\tB@2\tY2\t-",
      "expect-dropped\tR\t1",
      "expect-dropped\tA\t0",
    ],
    "\n",
  )
}

///|
/// Replays a `moonboard-trace-v2` document (F02).  It accepts the v1 verbs
/// unchanged and adds the recovery inputs and checkpoints:
///
/// ```text
/// certify <node> <member>...      confirm the listed members' current progress
/// compact <node>                  compact with the node's certified barrier
/// sync    <to> <from>             one v2 request/answer/apply, recorded
/// expect-card <node> <column> <id> <title> <tags|->  checkpoint one visible card
/// expect-dropped <node> <n>       checkpoint the cumulative dropped-edit count
/// ```
///
/// The output starts with the trace version and every recorded decision:
///
/// ```text
/// trace    moonboard-trace-v2
/// doc      <document id>
/// certify  <node> <w>:<seq> ...
/// compact  <node> tombstones=<n> log_entries=<n>
/// sync     <to> <from> fallback=<0|1> reason=<...> dropped=<n> barrier=<...>
/// node     <node> <clock>
/// view     <node>
/// <column>\t<card id>\t<title>\t<tags>
/// ```
///
/// A malformed event, a refused certification/compaction, a rejected reply or
/// a failed checkpoint stops the replay with `error <event> <code>`.
pub fn replay_recovery_trace(text : String) -> String {
  let lines = trace_lines(text)
  if lines.length() == 0 || lines[0] != "moonboard-trace-v2" {
    return "error\t0\tbad-header"
  }
  let mut doc_id = ""
  let sessions : Map[String, Session] = Map([])
  let order : Array[String] = []
  let last_barrier : Map[String, Map[String, Int64]] = Map([])
  let events : Array[String] = []
  let mut index = 1
  while index < lines.length() {
    let parts = split_tab(lines[index])
    let verb = parts[0]
    if verb == "doc" {
      if doc_id != "" {
        return trace_error(index, "duplicate-doc")
      }
      if parts.length() != 2 {
        return trace_error(index, "bad-arity")
      }
      doc_id = parts[1]
    } else if verb == "start" {
      if doc_id == "" {
        return trace_error(index, "missing-doc")
      }
      if parts.length() != 3 {
        return trace_error(index, "bad-arity")
      }
      let node = parts[1]
      if sessions.get(node) is Some(_) {
        return trace_error(index, "duplicate-node")
      }
      let clock = match parse_trace_i64(parts[2]) {
        Some(value) => value
        None => return trace_error(index, "bad-clock")
      }
      sessions.set(
        node,
        Session::start(Board::new(doc_id), ReplicaIdentity::new(node, clock)),
      )
      order.push(node)
    } else if verb == "create" {
      if parts.length() != 4 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          // G04-C: a writer with no number left refuses the write; an empty
          // id is that refusal, not a card.
          if session.create_card(parts[2], parts[3]) == "" {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "rename" {
      if parts.length() != 4 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          if !session.rename_card(parts[2], parts[3]) {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "move" {
      if parts.length() != 4 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          if !session.move_card(parts[2], parts[3]) {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "tag" {
      if parts.length() != 4 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          if !session.add_tag(parts[2], parts[3]) {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "untag" {
      if parts.length() != 4 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          if !session.remove_tag(parts[2], parts[3]) {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "delete" {
      if parts.length() != 3 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          if !session.delete_card(parts[2]) {
            return trace_error(index, "op-rejected")
          }
      }
    } else if verb == "deliver" {
      if parts.length() != 3 {
        return trace_error(index, "bad-arity")
      }
      let from = match sessions.get(parts[2]) {
        Some(session) => session
        None => return trace_error(index, "unknown-node")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          match session.receive_snapshot(from.export_snapshot()) {
            ReceiveResult::Merged => ()
            ReceiveResult::Rejected(_) =>
              return trace_error(index, "merge-rejected")
          }
      }
    } else if verb == "restart" {
      if parts.length() != 2 {
        return trace_error(index, "bad-arity")
      }
      match sessions.get(parts[1]) {
        None => return trace_error(index, "unknown-node")
        Some(session) =>
          match decode_local(session.save_local()) {
            LocalResult::Restored(saved) => {
              sessions.set(parts[1], Session::restore(saved))
            }
            LocalResult::LocalFailed(_) =>
              return trace_error(index, "decode-failed")
          }
      }
    } else if verb == "certify" {
      if parts.length() < 3 {
        return trace_error(index, "bad-arity")
      }
      let node = parts[1]
      let session = match sessions.get(node) {
        Some(v) => v
        None => return trace_error(index, "unknown-node")
      }
      let members : Array[MemberConfirmation] = []
      let mut i = 2
      while i < parts.length() {
        let device = match sessions.get(parts[i]) {
          Some(v) => v
          None => return trace_error(index, "unknown-node")
        }
        let applied : Map[String, Int64] = Map([])
        for writer in device.progress_writers().iter() {
          applied.set(writer, device.synced_through(writer))
        }
        members.push(
          MemberConfirmation::new(
            device.writer(),
            CompactionCapable,
            applied,
          ),
        )
        i = i + 1
      }
      let cert = session.certify_compaction(members)
      if !cert.is_authorized() {
        return trace_error(index, "certify-refused")
      }
      let barrier = cert.barrier()
      last_barrier.set(node, barrier)
      events.push("certify\t" + node + "\t" + barrier_text(barrier))
    } else if verb == "compact" {
      if parts.length() != 2 {
        return trace_error(index, "bad-arity")
      }
      let node = parts[1]
      let session = match sessions.get(node) {
        Some(v) => v
        None => return trace_error(index, "unknown-node")
      }
      let barrier = match last_barrier.get(node) {
        Some(v) => v
        None => return trace_error(index, "no-certification")
      }
      let result = session.compact(barrier)
      if !result.is_ok() {
        return trace_error(index, "compact-refused")
      }
      match result.report() {
        Some(report) => events.push(
          "compact\t" + node + "\ttombstones=\{report.tombstones()}" +
          "\tlog_entries=\{report.log_entries()}",
        )
        None => return trace_error(index, "compact-refused")
      }
    } else if verb == "sync" {
      if parts.length() != 3 {
        return trace_error(index, "bad-arity")
      }
      let to = match sessions.get(parts[1]) {
        Some(v) => v
        None => return trace_error(index, "unknown-node")
      }
      let from = match sessions.get(parts[2]) {
        Some(v) => v
        None => return trace_error(index, "unknown-node")
      }
      let request = to.sync_request()
      let decision = from.sync_decision(request)
      let reply = from.answer_sync_v2(request)
      if !to.apply_sync_reply(reply).is_ok() {
        return trace_error(index, "sync-rejected")
      }
      let fallback = if decision.is_fallback() { "1" } else { "0" }
      events.push(
        "sync\t" + parts[1] + "\t" + parts[2] + "\tfallback=" + fallback +
        "\treason=" + decision.label() + "\tdropped=\{to.reset_dropped_edits()}" +
        "\tbarrier=" + barrier_text(from.board().compact_barrier()),
      )
    } else if verb == "expect-card" {
      if parts.length() != 6 {
        return trace_error(index, "bad-arity")
      }
      let session = match sessions.get(parts[1]) {
        Some(v) => v
        None => return trace_error(index, "unknown-node")
      }
      let expected_tags = if parts[5] == "-" { "" } else { parts[5] }
      match session.view().find(parts[3]) {
        Some(card) => {
          let actual_tags = join_with(card.tags(), ",")
          if card.column() != parts[2] || card.title() != parts[4] ||
            actual_tags != expected_tags {
            return trace_error(index, "expect-card-mismatch")
          }
        }
        None => return trace_error(index, "expect-card-missing")
      }
    } else if verb == "expect-dropped" {
      if parts.length() != 3 {
        return trace_error(index, "bad-arity")
      }
      let session = match sessions.get(parts[1]) {
        Some(v) => v
        None => return trace_error(index, "unknown-node")
      }
      let expected = match parse_trace_i64(parts[2]) {
        Some(v) => v
        None => return trace_error(index, "bad-count")
      }
      if session.reset_dropped_edits().to_int64() != expected {
        return trace_error(index, "expect-dropped-mismatch")
      }
    } else {
      return trace_error(index, "unknown-op")
    }
    index = index + 1
  }
  if doc_id == "" {
    return trace_error(0, "missing-doc")
  }
  let out : Array[String] = ["trace\tmoonboard-trace-v2", "doc\t" + doc_id]
  for event in events.iter() {
    out.push(event)
  }
  for line in trace_render_body(order, sessions).iter() {
    out.push(line)
  }
  join_with(out, "\n")
}

///|
fn barrier_text(barrier : Map[String, Int64]) -> String {
  let writers = []
  for (writer, _) in barrier.iter() {
    writers.push(writer)
  }
  let parts = []
  for writer in sort_strings(writers).iter() {
    let seq = match barrier.get(writer) {
      Some(v) => v
      None => 0L
    }
    parts.push(writer + ":" + "\{seq}")
  }
  join_with(parts, " ")
}

///|
fn trace_error(event : Int, code : String) -> String {
  "error\t" + "\{event}" + "\t" + code
}

///|
fn trace_render(
  doc_id : String,
  order : Array[String],
  sessions : Map[String, Session],
) -> String {
  let out : Array[String] = ["doc\t" + doc_id]
  for line in trace_render_body(order, sessions).iter() {
    out.push(line)
  }
  join_with(out, "\n")
}

///|
fn trace_render_body(
  order : Array[String],
  sessions : Map[String, Session],
) -> Array[String] {
  let out : Array[String] = []
  for node in order.iter() {
    match sessions.get(node) {
      Some(session) => {
        out.push("node\t" + node + "\t" + "\{session.clock()}")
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
fn split_tab(line : String) -> Array[String] {
  let out = []
  for part in line.split("\t").iter() {
    out.push(part.to_owned())
  }
  out
}

///|
/// A non-negative decimal integer that fits an `Int64`, or `None` for
/// anything else.  A `start` clock used to wrap around the way the persisted
/// formats did (G04-C); now such a clock is `bad-clock`.
fn parse_trace_i64(text : String) -> Int64? {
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
    if value > (9223372036854775807L - (d.to_int64() - 48L)) / 10L {
      return None
    }
    value = value * 10L + (d.to_int64() - 48L)
    i = i + 1
  }
  Some(value)
}
