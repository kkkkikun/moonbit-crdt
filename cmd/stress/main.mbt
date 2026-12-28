///|
/// Joint-fault trace replay CLI (G05).
///
/// Each argument is a `moonboard-trace-v3` trace file.  Traces are read from
/// files rather than from the command line because the long stress runs are
/// larger than a single argument may be; `cmd/trace` stays the entry for the
/// v1 and v2 documents passed inline.
///
/// ```
/// moon run cmd/stress --target native -- samples/joint_v3_recovery.txt
/// moon run cmd/stress --target native -- --plain samples/joint_v3_recovery.txt
/// ```
///
/// (The package is native-only, like the relay: the long runs are read from
/// files and timed.)
///
/// The output is the byte-comparable artefact shared with the independent
/// Python model (`tools/joint_diff.py`).  `size` lines are the engine's
/// measurements of the messages it built and `time` lines the wall time each
/// class of event took; `--plain` leaves both out, so the rest can be
/// compared with the model's output directly.  A trace that fails a
/// checkpoint or rejects an event exits with status 1.
async fn main {
  let args = @env.args()
  let mut measure = true
  let paths : Array[String] = []
  let mut i = 1
  while i < args.length() {
    if args[i] == "--plain" {
      measure = false
    } else {
      paths.push(args[i])
    }
    i = i + 1
  }
  if paths.length() == 0 {
    println("usage: moon run cmd/stress -- [--plain] <trace file>...")
    @env.exit(2)
  }
  let mut failed = false
  for path in paths.iter() {
    let text = try {
      Some(@fs.read_text(path))
    } catch {
      _ => None
    }
    match text {
      None => {
        println("error\t0\tunreadable-file\t" + path)
        failed = true
      }
      Some(content) => {
        let out = @core.replay_joint_trace(content)
        if out.has_prefix("error\t") {
          failed = true
        }
        if measure {
          println(out)
        } else {
          let kept : Array[String] = []
          for line in out.split("\n").iter() {
            if !line.has_prefix("size\t") && !line.has_prefix("time\t") {
              kept.push(line.to_owned())
            }
          }
          println(@moonbit-crdt.join_with(kept, "\n"))
        }
      }
    }
  }
  if failed {
    @env.exit(1)
  }
}
