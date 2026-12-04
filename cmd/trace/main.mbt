///|
/// Application trace replay CLI.
///
/// Each argument is one `moonboard-trace-v1` document (newlines included).
/// With no argument it replays the built-in sample and prints the final view
/// of every replica:
///
/// ```
/// moon run cmd/trace
/// moon run cmd/trace -- "$(cat samples/trace_v1.txt)"
/// moon run cmd/trace -- --sample-trace   # raw trace text
/// ```
///
/// The output is the byte-comparable artefact shared with
/// `tools/trace_diff.py`'s independent Python model and with the browser demo.
fn main {
  let args = @env.args()
  if args.length() == 2 && args[1] == "--sample-trace" {
    println(@moonbit-crdt.sample_trace())
  } else if args.length() <= 1 {
    println(@moonbit-crdt.replay_trace(@moonbit-crdt.sample_trace()))
  } else {
    let mut i = 1
    while i < args.length() {
      println(@moonbit-crdt.replay_trace(args[i]))
      i = i + 1
    }
  }
}
