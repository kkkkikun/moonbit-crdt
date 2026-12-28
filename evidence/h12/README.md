# H12 — relay smoke: failure diagnostics, the intermittent timeout, and the relay write race

Recorded on 2026-12-25 on the working tree that carries the H12 change (the
H12 entry in `docs/TASKS.md` quotes these files).  Nothing here is regenerated
by `tools/regenerate_evidence.sh`: these are transcripts of one diagnostic
series, kept so that every number in the task record, the changelog and the
stage report can be looked up.

Environment: WSL2 Ubuntu 22.04 (`moon 0.1.20261126`, Python 3.10.12), Windows 11
with Node v22.21.0, Google Chrome 159.0.8154.113 and playwright-core 1.65.2.
`web/` was built with `bash tools/build_web.sh` and served by
`python3 -m http.server 8765 --directory web`; the smoke starts a real relay in
WSL (`RELAY_TOKEN=smoke-relay moon run --target native cmd/relay -- --addr
127.0.0.1:18091`) and drives headless Chrome from the Windows side.

Two working-tree states are compared:

- **before**: `e6f768f` (G04-C) plus the H12 diagnostic changes that do not
  touch relay delivery — the rewritten `tools/web_relay_smoke.cjs`, the
  `web/host.js` transport status on connect, and `cmd/relay/main.mbt` printing
  its listening line after the bind.  `cmd/relay/core/server.mbt` is the
  pre-fix file;
- **after**: the same tree with `fb92128` (`fix(relay)`: a write lock per
  member connection in `cmd/relay/core/server.mbt`), plus the one-field rename
  of `relay up` to `relay port open` in the scene text (see below).

## What the runs found

| series | before the fix (`fb92128`) | after the fix |
|---|---|---|
| `--only proto --repeat 20` | 20 runs: **17 ok, 3 failed** (runs 5, 14, 19); total 330.8 s; per run 9.9–41.3 s | 20 runs: **20 ok, 0 failed**; total 248.7 s; per run 9.9–14.6 s |
| full run `--repeat 20` (all five scenarios) | 20 runs: **16 ok, 4 failed** (runs 3, 8, 14, 16); total 434.3 s; per run 13.2–47.9 s | 20 runs: **20 ok, 0 failed**; total 321.3 s; per run 12.1–18.3 s |

Every one of the seven failures is in the `proto` scenario at a `waitCards`
after one of the two fresh writers clicked Add: six at `waitCards(pageP, 7)`
(line 642; `relay-plain` has just clicked, the three older members answer
it), one — `full20/failure-04` — at `waitCards(pageQ, 6)` (line 640;
`__proto__` has just clicked, the three other members answer it).  The error
is `page.waitForFunction: Timeout 30000ms exceeded` and the run is not
retried.  A failed run takes about 41–48 s because the wait is 30 s on top of
the scenario's setup.

## What each failure scene shows

All seven scenes (`before_fix/proto20/failure-0{1,2,3}`,
`before_fix/full20/failure-0{1,2,3,4}`) carry the same facts:

- **the relay is gone when the scene is taken**: `relay up when the scene was
  taken: false` (the field is a TCP probe of port 18091; it was renamed `relay
  port open when the scene was taken` after these captures, see below), and the
  relay log tail ends in a panic;
- **the relay log** (tail of the relay process's stdout+stderr, captured while
  the process still existed):

  ```
  cannot start a new message before the last message end
  relay listening on 127.0.0.1:18091, token required
  PanicError
      at @moonbitlang/core/async/websocket.Conn::start_message (.../websocket/conn.mbt:674)
      at @moonbitlang/core/async/websocket.Conn::send_text (.../websocket/conn.mbt:771)
      at @kkkkikun/moonbit-crdt/cmd/relay/core.send_frame.*async_driver (.../cmd/relay/core/server.mbt:39)
      at @kkkkikun/moonbit-crdt/cmd/relay/core.send_frame (.../cmd/relay/core/server.mbt:36)
      at @kkkkikun/moonbit-crdt/cmd/relay/core.serve_with.*async_driver (.../cmd/relay/core/server.mbt:211)
      at @kkkkikun/moonbit-crdt/cmd/relay/core.serve_with.anon (.../cmd/relay/core/server.mbt:107)
      …
  ```

  (`server.mbt:39` is `conn.send_text(frame)` in `send_frame`; `server.mbt:211`
  is the targeted-delivery loop of `serve_with`.  The "relay listening" line
  precedes the panic in time; it appears after it in the file because stdout
  was buffered while stderr was not.)
- **the trigger is a burst of answers to one requester**.  In
  `before_fix/proto20/failure-01`: the last click is `relay-plain: click #add`
  at 10.694 s; at 10.733 s relay-plain broadcasts its `sync-request`; at
  10.734–10.735 s relay-a, relay-b and `__proto__` each receive it and at
  10.736–10.737 s each sends a `sync-reply` **and** a targeted `pull` to
  relay-plain — six frames to that one connection within two milliseconds.
  relay-plain receives only one of them (relay-a's reply, 10.737 s).  The
  same happens in `full20/failure-04` for `__proto__`'s broadcast at 14.117 s
  (relay-a, relay-b and relay-plain each send a reply and a pull to
  `__proto__` at 14.120–14.122 s).  At 16.552–16.553 s (failure-01) all four
  pages see `close (code 1006)` on their sockets; every reconnect attempt
  after that gets `net::ERR_CONNECTION_REFUSED` (17.3 s, 18.9 s, 21.1 s,
  32.5 s on the `__proto__` page) because the relay process is dead.  The
  host's backoff has reached 10–24 s by 30 s, so the wait cannot recover
  inside the test's 30 s.  (The 5–6 s between the burst and the close is the
  relay process going away; the log has no timestamps, so the scene shows the
  two ends: the last frame and the first close.)
- **the pages' own state at the deadline** says the same thing.  In the six
  `waitCards(pageP, 7)` scenes, `__proto__`, relay-a and relay-b show 6 cards
  (the room's five plus `__proto__@5`) and relay-plain 7 (also its own
  `relay-plain@6`); in `full20/failure-04` (the `waitCards(pageQ, 6)` one)
  `__proto__` shows 6 cards while relay-a, relay-b and relay-plain still show
  5.  Every page's status line is `relay: reconnecting in …` at the deadline.

The trigger is normal traffic: the `proto` scenario is the only one with a
room of four members where three answer the same requester.  `relay` starts
one task per connection, and every task forwards frames to any member with a
direct `conn.send_text`.  `@websocket.Conn::send_text` must not overlap with
another `send_text` on one connection: `start_message` sets `write_opcode`, and `end_message`
clears it only after taking the connection's internal write lock
(`conn.mbt:674`, `771`, `690–700`); a second `start_message` on the same
connection aborts the process.  The fix serialises all sends to a connection
with one `@async.Mutex` per member slot.

Regression test (before the fix, first round): `moon test --target native
cmd/relay/core` aborts with the same panic and `signal: 6 (SIGABRT)` while
running `cmd/relay/core/integration_test.mbt` "S2-2 integration: three members
answer one requester at once" (`before_fix/relay_tests.log`).  After the fix
the relay suite is 13/13 (`after_fix/relay_tests.log`).

The one timeout the planner saw earlier left no scene.  What this series
shows is that the same wait (`waitCards(pageP, 7)` in the `proto` scenario)
fails reproducibly (7 of 40 runs) and why in this tree; the original timeout
itself cannot be re-examined.

## Files

| file | what it holds |
|---|---|
| `before_fix/proto20/run.log` | `--only proto --repeat 20` before the fix: 17 ok, 3 failed; per-run durations |
| `before_fix/proto20/failure-01…03/{scene.txt,scene.json}` | the three failure scenes (run 5 is the first) |
| `before_fix/full20/run.log` | full run `--repeat 20` before the fix: 16 ok, 4 failed |
| `before_fix/full20/failure-01…04/{scene.txt,scene.json}` | the four failure scenes (run 3 is the first) |
| `before_fix/relay_tests.log` | `moon test --target native cmd/relay/core` on the pre-fix server: compile warning about a `StringBuilder::new` deprecation in the new test (fixed right after, no effect on logic) and SIGABRT with the panic above |
| `after_fix/proto20/run.log` | `--only proto --repeat 20` after the fix: 20 ok, 0 failed |
| `after_fix/full20/run.log` | full run `--repeat 20` after the fix: 20 ok, 0 failed |
| `after_fix/relay_tests.log` | `moon test --target native cmd/relay/core` after the fix: 13 passed, 0 failed |
| `validation/plain_run.log` | the plain invocation (no options) after the fix: the five `[ok]` lines and `ids`, 15.6 s |
| `validation/option_rejection.log` | six bad invocations (`--only bogus`, `--repeat 0`, `--repeat x`, `--only` without a value, `--bogus 1`, `--repeat 2.5`): one error line each, exit code 2, nothing started |
| `validation/old_host/{run.log,failure-01/}` | the diagnostic path against a known-bad host: `02d88b0` (before the G04-B host fix, built in a detached worktree) served on 127.0.0.1:8768, `--only proto` fails after 41.8 s.  The scene shows `__proto__` at 6 cards while relay-a / relay-b / relay-plain have 5 and no pull towards the writer called `__proto__` in the other pages' frame traces — a different, already-fixed defect, used only to check that a failing run keeps its scene |
| `validation/port_occupied/{run.log,failure-01/}` | the diagnostic path when the relay cannot run: a plain TCP listener holds 127.0.0.1:18091 (`/tmp/h12_dummy.py`), `--only converge` fails after 61.8 s.  The scene shows pages `relay connecting`, `ws://127.0.0.1:18091/ws  CONNECTING for 60.1 s`, and the relay log `@socket.TcpServer::new(): Address already in use`.  Synthetic setup; it also shows that the host neither times out nor reconnects a handshake that never completes (unchanged behaviour, noted in TASKS) |

`scene.json` is the structured form of `scene.txt`: the failed step, the error,
`relayPortOpen` (named `relayUp` in the seven `before_fix` captures), every
page's state including the raw frame data (bodies truncated at 4000 chars),
the operation list and the relay log tail.

The two small diagnostic corrections that came out of the validation runs are
part of the same commit: `web/host.js` calls `transportStatus()` when a socket
is created (a handshake that never completes raises no event, and the page
used to stay at `transport online`), and `cmd/relay/main.mbt` prints its
`relay listening on …` line only after the port is bound (before, a bind that
failed still printed the line).

## Reproducing

```sh
bash tools/build_web.sh
python3 -m http.server 8765 --directory web &
# plain run (five [ok] lines, as before):
NODE_PATH=<node_modules> node tools/web_relay_smoke.cjs http://localhost:8765 "<chrome.exe>"
# one scenario, 20 times, scenes kept on failure:
NODE_PATH=<node_modules> node tools/web_relay_smoke.cjs http://localhost:8765 "<chrome.exe>" \
  --only proto --repeat 20 --diag-dir /tmp/relay-smoke-diag
# the relay server's own suite (13 tests; asserts the count):
python3 tools/check_relay_tests.py
```

`--only <converge|offline|restart|passive|proto>` runs the chosen scenario
after the fixtures it builds on (for `passive` and `proto` the relay restart is
replaced by one more card of A, so the room holds the same five cards as in a
full run).  Each run starts a fresh relay process on port 18091 and fresh
browser contexts and never retries; the summary prints the real counts and
per-run durations and the exit code is 1 if any run failed.
