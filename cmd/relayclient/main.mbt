///|
/// # Relay client executable (S2-3, Issue #12)
///
/// A CLI twin of the browser adapter (`web/host.js`): the same sync
/// protocol over the same relay (docs/RELAY_RFC.md §5–§6), the same
/// `Session` core.
///
/// ```text
/// moon run --target native cmd/relayclient -- --addr 127.0.0.1:8090 --room web-board --peer cli-a --token dev
/// printf 'add\nrename\nmove\nsync\nrender\n' | moon run --target native cmd/relayclient -- --linger 2000
/// ```
///
/// Commands on stdin: `add`, `rename`, `move` (the web demo's three
/// buttons), `sync` (broadcast a request now), `render`, `quit`.  With
/// `--record <file>` the state envelope is loaded at start and saved after
/// every change, so a restarted replica keeps its change log and answers
/// incrementally.  The run ends on stdin EOF or `quit`; with `--linger ms`
/// it also restarts after each quiet period (reconnect + rejoin + resync),
/// which keeps a scripted client alive long enough for a peer to exchange.

///|
struct Options {
  addr : String
  room : String
  peer : String
  token : String
  record : String
  linger : Int
}

///|
fn parse_options(args : Array[String]) -> Options {
  let mut addr = "127.0.0.1:8090"
  let mut room = "web-board"
  let mut peer = "cli-\{@env.now()}"
  let mut token = ""
  let mut record = ""
  let mut linger = 0
  let mut i = 0
  while i < args.length() {
    let arg = args[i]
    if arg.has_prefix("--") && i + 1 < args.length() {
      match arg {
        "--addr" => {
          addr = args[i + 1]
          i = i + 1
        }
        "--room" => {
          room = args[i + 1]
          i = i + 1
        }
        "--peer" => {
          peer = args[i + 1]
          i = i + 1
        }
        "--token" => {
          token = args[i + 1]
          i = i + 1
        }
        "--record" => {
          record = args[i + 1]
          i = i + 1
        }
        "--linger" => {
          match @clientcore.parse_i64(args[i + 1]) {
            Some(v) => linger = v.to_int()
            None => println("--linger expects milliseconds, ignored")
          }
          i = i + 1
        }
        other => println("unknown option: \{other}")
      }
    }
    i = i + 1
  }
  { addr: addr, room: room, peer: peer, token: token, record: record, linger: linger }
}

///|
async fn load_record(path : String) -> String {
  if path == "" {
    return ""
  }
  try {
    @fs.read_text(path)
  } catch {
    _ => ""
  }
}

///|
async fn main {
  let opts = parse_options(@env.args())
  let record = load_record(opts.record)
  let state = Ref(@clientcore.ClientState::from_envelope(opts.room, opts.peer, record))
  println(
    "relay client \{state.val.writer()} -> ws://\{opts.addr}/ws (room \{opts.room})",
  )
  let on_event = fn(event : String) -> Unit { println("client: " + event) }
  let on_output = fn(text : String) -> Unit { println(text) }
  let persist = async fn(envelope : String) -> Unit {
    if opts.record != "" {
      try {
        @fs.write_text(opts.record, envelope)
      } catch {
        _ => println("client: could not write the record file")
      }
    }
  }
  while true {
    match @clientcore.run_once(
      opts.addr,
      opts.room,
      opts.peer,
      opts.token,
      state,
      opts.linger,
      on_event,
      on_output,
      async fn() { @stdio.stdin.text.read_line() },
      persist,
    ) {
      None => return
      Some(_) => ()
    }
  } nobreak {
    ()
  }
}
