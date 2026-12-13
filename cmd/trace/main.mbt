///|
/// Application trace replay CLI.
///
/// Each argument is one trace document (newlines included), either
/// `moonboard-trace-v1` or the recovery format `moonboard-trace-v2`.
/// With no argument it replays the built-in v1 sample and prints the final
/// view of every replica:
///
/// ```
/// moon run cmd/trace
/// moon run cmd/trace -- "$(cat samples/trace_v1.txt)"
/// moon run cmd/trace -- "$(cat samples/trace_recovery_v2.txt)"
/// moon run cmd/trace -- --sample-trace      # raw v1 trace text
/// moon run cmd/trace -- --sample-recovery   # raw F02 recovery trace text
/// ```
///
/// The output is the byte-comparable artefact shared with
/// `tools/trace_diff.py`'s independent Python model and with the browser demo.
/// A trace that fails a checkpoint or rejects an event exits with status 1, so
/// a third party who edits an expected field sees a failing command.
fn main {
  let args = @env.args()
  if args.length() == 2 && args[1] == "--sample-trace" {
    println(@moonbit-crdt.sample_trace())
  } else if args.length() == 2 && args[1] == "--sample-recovery" {
    println(@moonbit-crdt.sample_recovery_trace())
  } else if args.length() <= 1 {
    report(@moonbit-crdt.replay_trace(@moonbit-crdt.sample_trace()))
  } else {
    let mut i = 1
    while i < args.length() {
      report(@moonbit-crdt.replay_trace(args[i]))
      i = i + 1
    }
  }
}

///|
fn report(out : String) -> Unit {
  println(out)
  if out.has_prefix("error\t") {
    @env.exit(1)
  }
}
