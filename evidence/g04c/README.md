# G04-C — integer parsing and the logical clock: acceptance transcripts

Recorded on 2026-12-25 on the working tree that carries the G04-C change
(the G04 entry in `docs/TASKS.md` quotes them).  Nothing here is regenerated
by `tools/regenerate_evidence.sh`: these are transcripts of one acceptance
run, kept so that every "before" and "after" in the task record and in the
changelog can be looked up.  The "before" side was produced from `5b20de0`
— the commit the planner accepted G04-A on — built in a detached worktree;
the "after" side is the working tree with the fix.

| file | what it holds |
|---|---|
| `before_fix_root_tests.log` | `moon test integer_safety_test.mbt` on the pre-fix engine: 12 tests, 1 passed, 11 failed, each with the value it produced.  The file grew to 15 tests afterwards; the three added later (the checked writes' named refusals and success path, the reasons for a negative barrier or progress) have no pre-fix run, because they call API that did not exist yet. |
| `sdk_public_path_before_after.log` | `Session.fromJSON(saved).createCard("test")` in Node on the pre-fix SDK bundle and on the rebuilt one, for a record whose clock line was replaced. |
| `browser_host_before_after.log` | the board page with a stored IndexedDB record whose clock line was seeded: the pre-fix host build served on 127.0.0.1:8767, the fixed build on 127.0.0.1:8765. |
| `relay_client_record_file.log` | `moon run --target native cmd/relayclient -- --record <file>` on a record file whose clock line was replaced by `9223372036854775808`: the pre-fix and the fixed executable. |
| `boundary_traces.log` | the replay engines against the independent Python models on traces at the Int64 edge: v1 is diffed directly (a refused trace makes `cmd/trace` exit 1, which `trace_diff.py` treats as a failure), v2 and the joint format go through `tools/v2_diff.py` and `tools/joint_diff.py`. |
| `checks.log` | check / build / test / demo / gate / harness commands and their exit codes on the working tree, each under a heading with the command line. |
| `browser_smokes.log` | the five Playwright smokes against the rebuilt bundles, with the static servers started by hand. |

## Reproducing the public-path comparison

"Before": in a detached worktree of `5b20de0`, `bash tools/build_sdk.sh`, then
from that `sdk/` directory in Node:

```js
import { Session } from "./index.js";
const seed = new Session("probe", "alice");
seed.createCard("Card", "todo");
const savedAt = (clock) => {
  const stored = JSON.parse(JSON.stringify(seed.toJSON()));
  return { ...stored, record: stored.record.replace(/^clock \d+$/m, `clock ${clock}`) };
};
for (const clock of ["9223372036854775807", "9223372036854775808", "18446744073709551617"]) {
  const session = Session.fromJSON(savedAt(clock));
  try {
    console.log(clock, session.createCard("test"), session.toJSON().record.match(/^clock .*$/m)[0]);
  } catch (error) {
    console.log(clock, "throws", error.message, session.toJSON().record.match(/^clock .*$/m)[0]);
  }
}
```

`5b20de0` answers `alice@-9223372036854775808` with the clock line saved as
`clock -9223372036854775808`, then `alice@2` twice with `clock 2`; the fixed
tree throws for all three and the record is unchanged.  "After": the same
script against the working tree, or `node sdk/examples/compact.mjs`, whose
last flow (`sdk/examples/clock_flow.js`) asserts the fixed answers.
