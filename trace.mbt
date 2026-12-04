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
  let lines : Array[String] = []
  for raw in text.split("\n").iter() {
    let line = raw.trim()
    if line != "" {
      lines.push(line.to_owned())
    }
  }
  if lines.length() == 0 || lines[0] != "moonboard-trace-v1" {
    return "error\t0\tbad-header"
  }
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
        Some(session) => {
          let _ = session.create_card(parts[2], parts[3])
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
  join_with(out, "\n")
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
fn parse_trace_i64(text : String) -> Int64? {
  let units = text.code_units()
  if units.length() == 0 {
    return None
  }
  let mut i = 0
  let mut negative = false
  if units[0] == 45 {
    negative = true
    i = 1
  }
  if i >= units.length() {
    return None
  }
  let mut value = 0L
  while i < units.length() {
    let d = units[i]
    if d < 48 || d > 57 {
      return None
    }
    value = value * 10L + (d.to_int64() - 48L)
    i = i + 1
  }
  if negative {
    Some(-value)
  } else {
    Some(value)
  }
}
