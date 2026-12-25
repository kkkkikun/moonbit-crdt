///|
/// # Relay client protocol loop (S2-3, Issue #12)
///
/// One `run_once` connects (RFC §5 backoff), joins the room, re-broadcasts
/// the own sync request, and then mirrors the browser adapter's relay
/// mapping:
///
/// * a broadcast request is answered with a targeted reply, plus one
///   targeted pull when the requester has seen changes of some other writer
///   we have not;
/// * a targeted pull is answered with a plain reply and nothing else;
/// * a reply is applied and triggers nothing.
///
/// Because a pull never begets another pull and a reply never begets a
/// request, two connected replicas settle after a bounded exchange — the
/// relay version of the BroadcastChannel three-message handshake.  stdin
/// commands are served meanwhile, so the CLI stays usable while offline.

///|
/// Body prefix of a targeted pull frame.
pub const PULL_HEADER : String = "moonboard-pull-v1\n"

///|
priv enum Poll {
  Line(String)
  Eof
  Timeout
}

///|
priv enum WsPoll {
  Frame(@websocket.Message)
  Closed
  Timeout
}

///|
#derive(Eq)
enum FrameOutcome {
  None
  Joined
  Replaced(String)
  Drop(String)
  Payload(String, String)
}

///|
async fn poll_line(read_line : async () -> String?) -> Poll {
  try {
    match @async.with_timeout_opt(150, read_line) {
      Some(Some(line)) => Poll::Line(line)
      Some(None) => Poll::Eof
      None => Poll::Timeout
    }
  } catch {
    _ => Poll::Eof
  }
}

///|
async fn poll_frame(conn : @websocket.Conn) -> WsPoll {
  try {
    match @async.with_timeout_opt(150, async fn() { conn.recv() }) {
      Some(msg) => WsPoll::Frame(msg)
      None => WsPoll::Timeout
    }
  } catch {
    _ => WsPoll::Closed
  }
}

///|
async fn send_frame_text(conn : @websocket.Conn, frame : String) -> Bool {
  try {
    conn.send_text(frame)
    true
  } catch {
    _ => false
  }
}

///|
async fn connect(addr : String) -> @websocket.Conn? {
  try {
    Some(@websocket.connect("ws://" + addr + "/ws"))
  } catch {
    _ => None
  }
}

///|
/// Deterministic backoff for tests: the base doubles from 1 s to the 30 s
/// cap, the jitter factor 0.5–1.0 comes from the attempt number (RFC §5).
fn backoff_ms(attempt : Int) -> Int {
  let base = if attempt <= 1 {
    1000
  } else if attempt > 5 {
    30000
  } else {
    1000 << (attempt - 1)
  }
  let factor = 50 + attempt * 17 % 51
  base * factor / 100
}

///|
fn broadcast_request(state : ClientState) -> String {
  encode_send(@moonbit-crdt.escape_field(state.request()), to=None)
}

///|
fn handle_frame(text : String) -> FrameOutcome {
  match @relaycore.decode_frame(text) {
    @relaycore.Decoded(@relaycore.Ack) => FrameOutcome::Joined
    @relaycore.Decoded(@relaycore.Error(reason=reason)) =>
      if reason == "replaced" {
        FrameOutcome::Replaced(reason)
      } else {
        FrameOutcome::Drop(reason)
      }
    @relaycore.Decoded(@relaycore.From(from=from, body=body)) =>
      match @moonbit-crdt.unescape_field(body) {
        Some(payload) => FrameOutcome::Payload(from, payload)
        None => FrameOutcome::None
      }
    _ => FrameOutcome::None
  }
}

///|
fn handle_payload(
  payload : String,
  from : String,
  state : Ref[ClientState],
  outbound : Ref[Array[String]],
  on_event : (String) -> Unit,
) -> Unit {
  if payload.has_prefix("moonboard-sync-request-v1") {
    on_event("answered request from " + from)
    outbound
      .val
      .push(encode_send(@moonbit-crdt.escape_field(state.val.answer(payload)), to=Some(from)))
    if state.val.needs_pull(payload) {
      on_event("pull from " + from)
      outbound.val.push(
        encode_send(
          @moonbit-crdt.escape_field(PULL_HEADER + state.val.request()),
          to=Some(from),
        ),
      )
    }
  } else if payload.has_prefix(PULL_HEADER) {
    on_event("answered pull from " + from)
    let request = payload[PULL_HEADER.length():].to_owned()
    outbound
      .val
      .push(encode_send(@moonbit-crdt.escape_field(state.val.answer(request)), to=Some(from)))
  } else if payload.has_prefix("moonboard-sync-reply-v1") {
    if state.val.apply_reply(payload) {
      on_event("applied reply from " + from)
    } else {
      on_event("rejected reply from " + from)
    }
  } else {
    on_event("ignored unknown payload from " + from)
  }
}

///|
/// Returns `true` when `linger_ms` elapsed, `false` when the run must end
/// (stdin EOF, `quit`, or the relay answered `replaced`).
async fn run_loop(
  addr : String,
  room : String,
  peer : String,
  token : String,
  state : Ref[ClientState],
  linger_ms : Int,
  on_event : (String) -> Unit,
  on_output : (String) -> Unit,
  read_line : async () -> String?,
  persist : async (String) -> Unit,
) -> Bool {
  let outbound : Ref[Array[String]] = Ref([])
  let mut ws : @websocket.Conn? = None
  let mut joined = false
  let mut attempt = 0
  let mut replaced = false
  // One iteration polls stdin and the socket (~300 ms idle); the budget is
  // an iteration count so `linger_ms = 0` (interactive) runs until EOF.
  let budget = if linger_ms <= 0 { 2_000_000_000 } else { linger_ms / 300 + 1 }
  let mut iterations = 0
  while true {
    if replaced {
      return false
    }
    if iterations >= budget {
      return true
    }
    iterations = iterations + 1
    match poll_line(read_line) {
      Poll::Line(line) => {
        let (next, outcome) = execute(state.val, line)
        state.val = next
        match outcome {
          ExecOutcome::Changed => {
            persist(state.val.envelope())
            on_output(state.val.render())
            outbound.val.push(broadcast_request(state.val))
          }
          ExecOutcome::Request => {
            if joined {
              outbound.val.push(broadcast_request(state.val))
            } else {
              on_output("sync: not connected yet (the request goes out on join)")
            }
          }
          ExecOutcome::Render => on_output(state.val.render())
          ExecOutcome::Quit => return false
          ExecOutcome::Nothing => ()
          // G04-C: said, and nothing saved — the stored envelope is the one
          // the client started from.
          ExecOutcome::Refused(reason) => on_output("not saved: " + reason)
        }
      }
      Poll::Eof => return false
      Poll::Timeout => ()
    }
    if ws is None {
      match connect(addr) {
        Some(conn) => {
          ws = Some(conn)
          joined = false
          let _ = try {
            conn.send_text(encode_join(room, peer, token))
          } catch {
            _ => ()
          }
        }
        None => {
          attempt = attempt + 1
          let wait = backoff_ms(attempt)
          on_event("reconnecting in \{wait / 1000}.\{wait % 1000 / 100}s")
          if wait > (budget - iterations) * 300 + 1500 {
            return true
          }
          @async.sleep(wait)
          continue
        }
      }
    }
    match ws {
      Some(conn) => {
        if outbound.val.length() > 0 {
          let frames = outbound.val
          outbound.val = []
          for frame in frames.iter() {
            if !send_frame_text(conn, frame) {
              ws = None
              joined = false
              break
            }
          }
        }
      }
      None => ()
    }
    match ws {
      Some(conn) => match poll_frame(conn) {
        WsPoll::Frame(msg) => {
          let text = msg.text.read_all()
          match handle_frame(text) {
            FrameOutcome::Joined => {
              joined = true
              attempt = 0
              on_event("joined " + addr)
              outbound.val.push(broadcast_request(state.val))
            }
            FrameOutcome::Replaced(reason) => {
              on_event("relay error: " + reason + " (transport stopped)")
              replaced = true
            }
            FrameOutcome::Drop(reason) => {
              on_event("relay error: " + reason)
              conn.close()
              ws = None
              joined = false
              attempt = attempt + 1
              let wait = backoff_ms(attempt)
              on_event("reconnecting in \{wait / 1000}.\{wait % 1000 / 100}s")
              if wait > (budget - iterations) * 300 + 1500 {
                return true
              }
              @async.sleep(wait)
            }
            FrameOutcome::Payload(from, payload) =>
              handle_payload(payload, from, state, outbound, on_event)
            FrameOutcome::None => ()
          }
        }
        WsPoll::Closed => {
          conn.close()
          ws = None
          joined = false
          attempt = attempt + 1
          let wait = backoff_ms(attempt)
          on_event("reconnecting in \{wait / 1000}.\{wait % 1000 / 100}s")
          if wait > (budget - iterations) * 300 + 1500 {
            return true
          }
          @async.sleep(wait)
        }
        WsPoll::Timeout => ()
      }
      None => ()
    }
  } nobreak {
    false
  }
}

///|
/// Runs one connected session.  `None` = the run must end (stdin EOF,
/// `quit`, or the relay answered `replaced`); `Some(true)` = `linger_ms`
/// elapsed, the caller restarts the run (reconnect + rejoin + resync).
pub async fn run_once(
  addr : String,
  room : String,
  peer : String,
  token : String,
  state : Ref[ClientState],
  linger_ms : Int,
  on_event : (String) -> Unit,
  on_output : (String) -> Unit,
  read_line : async () -> String?,
  persist : async (String) -> Unit,
) -> Bool? {
  if run_loop(addr, room, peer, token, state, linger_ms, on_event, on_output, read_line, persist) {
    Some(true)
  } else {
    None
  }
}
