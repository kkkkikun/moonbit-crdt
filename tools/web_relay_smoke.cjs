// Relay smoke test for the S2-3 browser adapter (`?relay=ws://host/ws`).
//
// Requires `playwright-core`, a local Chrome/Edge, and a served `web/`
// directory plus a built relay binary (same prerequisites as web_smoke.cjs):
//
//   bash tools/build_web.sh
//   python3 -m http.server 8765 --directory web &
//   NODE_PATH=/path/to/node_modules node tools/web_relay_smoke.cjs \
//     http://localhost:8765 "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe"
//
// The script starts and kills a real relay process on 127.0.0.1:18091
// (through WSL, like the B04 check in web_smoke.cjs).  Assertions:
//   * two writers converge through relay frames (no BroadcastChannel involved:
//     the pages are loaded without `?sync=1`);
//   * a transport-offline edit is invisible to the other writer and converges
//     after reconnecting (rejoin re-broadcasts the request, RELAY_RFC §5);
//   * after a SIGKILL relay restart both pages observe the drop, reconnect
//     with backoff (the first delay is 0.5–1.5 s; the cap is 30 s in host.js)
//     and converge again;
//   * a passive reader that only joins (no edits) converges on its own —
//     the targeted pull answers the join broadcast and closes the pair;
//   * after the exchange settles the transport stays joined (a request/reply
//     ping-pong would hit the relay rate limit and force reconnects);
//   * a writer called `__proto__` converges in both directions (G04-B: what
//     a requester has applied is kept in an object without a prototype);
//   * the final views carry the expected concrete card rows on both sides.
//
// Diagnostic path (H12).  A run once timed out at `waitCards(pageP, 7)`
// below without saying why.  Each scenario can now be run on its own and
// repeated back to back, and a failure keeps the scene:
//
//   node tools/web_relay_smoke.cjs http://localhost:8765 "<chrome>" \
//     --only proto --repeat 20 --diag-dir /tmp/relay-smoke-diag
//
//   --only <name>    converge | offline | restart | passive | proto.  What
//                    the chosen scenario builds on runs first as a fixture
//                    (converge → offline → …); for `passive` and `proto` the
//                    relay restart is replaced by one more card of A, so the
//                    room holds the same five cards as in a full run.
//   --repeat N       N runs back to back (default 1).  Every run gets a fresh
//                    relay process and fresh browser contexts; a failed run
//                    is recorded and the next one starts — nothing is
//                    retried, and the summary reports the real counts and
//                    durations.  Exit code 1 if any run failed.
//   --diag-dir DIR   where a failure's scene is written (default: a directory
//                    under the system temp dir, printed when it is created).
//                    Each failure gets its own subdirectory `failure-NN`; an
//                    earlier one is never overwritten.
//
// A failure's scene, per page, collected before the browser closes: the
// writer, the status line and every change it and the transport status went
// through (with timestamps), the transport state, the online switch, how far
// the page has applied each writer (`moonSyncSeen` on the stored state), the
// sync report, the rendered view with its card count, the stored record's
// card and tombstone ids with the progress block (the engine's state next to
// what was rendered), every WebSocket frame sent or received with a
// timestamp (truncated bodies; for a reply whether it was a full snapshot and
// how many cards it carried) and the connection events, the browser's errors,
// every console line (the host reports a relay `error` frame by
// `console.log`), the test's own clicks with timestamps, and the relay's
// log.  The trace is recorded on every run, the plain one included, so the
// diagnostic path runs the same code it diagnoses.  Nothing here waits
// longer: a timeout is the same timeout.

const { chromium } = require("playwright-core");
const assert = require("assert");
const net = require("net");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");

const argv = process.argv.slice(2);
const VALUE_OPTIONS = ["--only", "--repeat", "--diag-dir"];
const positional = argv.filter((arg, index) => !arg.startsWith("--") && !VALUE_OPTIONS.includes(argv[index - 1]));
const base = positional[0] || "http://localhost:8765";
const executablePath =
  positional[1] || "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe";

function option(name, fallback) {
  const at = argv.indexOf(name);
  return at >= 0 && at + 1 < argv.length ? argv[at + 1] : fallback;
}

const RELAY_PORT = 18091;
const RELAY_TOKEN = "smoke-relay";
const RELAY_LOG = "/tmp/relay_" + RELAY_PORT + ".log";

// What each scenario builds on, in the order a full run has always had.
// `settleAdd` is not a scenario of its own: it gives the room the fifth card
// without the relay restart.
const FULL_RUN = ["converge", "offline", "restart", "passive", "proto"];
const PREREQUISITES = {
  converge: [],
  offline: ["converge"],
  restart: ["converge", "offline"],
  passive: ["converge", "offline", "settleAdd"],
  proto: ["converge", "offline", "settleAdd"],
};
const OK_LINES = {
  converge: "[ok] relay smoke: two writers converged through the relay",
  offline: "[ok] relay smoke: offline edit invisible, reconnect converged",
  restart: "[ok] relay smoke: SIGKILL restart, backoff reconnect, converged again",
  passive: "[ok] relay smoke: passive reader converged, exchange settled",
  proto: "[ok] relay smoke: a writer called __proto__ converges in both directions",
};
const ONLY_NAMES = Object.keys(PREREQUISITES);

// A wrong option is a usage error, not a failed run: no repro hint.
function usageError(text) {
  const error = new Error(text);
  error.usage = true;
  return error;
}

function parseOptions() {
  // Every option is known and has its value; anything else is a typo and
  // would otherwise silently select another run.
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (!arg.startsWith("--")) continue;
    if (!VALUE_OPTIONS.includes(arg)) throw usageError(`unknown option ${JSON.stringify(arg)}`);
    const value = argv[i + 1];
    if (value === undefined || value.startsWith("--")) {
      throw usageError(`option ${arg} needs a value`);
    }
    i += 1;
  }
  const onlyText = option("--only", null);
  if (onlyText !== null && !ONLY_NAMES.includes(onlyText)) {
    throw usageError(
      `--only must be one of ${ONLY_NAMES.join(", ")}, got ${JSON.stringify(onlyText)}`
    );
  }
  const repeatText = option("--repeat", "1");
  const repeat = Number(repeatText);
  if (!Number.isInteger(repeat) || repeat < 1) {
    throw usageError(`--repeat must be a positive integer, got ${JSON.stringify(repeatText)}`);
  }
  return {
    only: onlyText,
    repeat,
    steps: onlyText === null ? FULL_RUN : [...PREREQUISITES[onlyText], onlyText],
    diagDir: option("--diag-dir", path.join(os.tmpdir(), "relay-smoke-diag")),
  };
}

function cardIds(view) {
  return view
    .split("\n")
    .filter((line) => line.trim() !== "")
    .map((line) => line.split("\t")[1]);
}

function cardRows(view) {
  return view
    .split("\n")
    .filter((line) => line.trim() !== "")
    .map((line) => {
      const [column, id, title] = line.split("\t");
      return { column, id, title };
    });
}

function portOpen(port, host = "127.0.0.1") {
  return new Promise((resolve) => {
    const socket = net.connect({ host, port });
    socket.once("connect", () => { socket.destroy(); resolve(true); });
    socket.once("error", () => resolve(false));
  });
}

async function waitFor(check, timeoutMs, label) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (await check()) return;
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  throw new Error("timeout waiting for " + label);
}

function startRelay() {
  const script = [
    "cd /home/kikun/Competition/moonbit-crdt",
    "RELAY_TOKEN=" + RELAY_TOKEN + " nohup moon run --target native cmd/relay" +
      " -- --addr 127.0.0.1:" + RELAY_PORT +
      " > " + RELAY_LOG + " 2>&1 &",
    "echo started",
  ].join("\n");
  // `bash -lic` keeps the backgrounded `moon run` alive after the wrapper
  // exits (a plain `bash -c` session tears it down).
  const result = spawnSync(
    "wsl.exe",
    ["-d", "Ubuntu-22.04", "--", "bash", "-lic", script],
    { encoding: "utf8", timeout: 60000 }
  );
  assert.strictEqual(result.status, 0, "relay start failed: " + (result.stderr || result.stdout));
}

// The [a] bracket pattern keeps the pkill command from matching itself.
function stopRelay() {
  const script = 'pkill -9 -f "[a]ddr 127.0.0.1:' + RELAY_PORT + '" || true';
  const result = spawnSync(
    "wsl.exe",
    ["-d", "Ubuntu-22.04", "--", "bash", "-c", script],
    { encoding: "utf8", timeout: 30000 }
  );
  assert.strictEqual(result.status, 0, "relay stop failed: " + (result.stderr || result.stdout));
}

function relayLogTail(lines) {
  const result = spawnSync(
    "wsl.exe",
    ["-d", "Ubuntu-22.04", "--", "bash", "-c", `tail -n ${lines} ${RELAY_LOG} 2>/dev/null`],
    { encoding: "utf8", timeout: 30000 }
  );
  return result.stdout || "";
}

// ---------------------------------------------------------------- the scene
// Recorded from the moment a page is opened, so a failure can say what each
// page had, what it showed and what went over the wire.

// Runs before every page's own scripts: every WebSocket the host opens is
// traced — frames both ways, and the connection events.  `send` is wrapped
// on the instance, which does not depend on how the browser chains a
// subclass of a native constructor.
const FRAME_TRACE = () => {
  const frames = [];
  Object.defineProperty(window, "__relayFrames", { value: frames, writable: false });
  // Every socket the host opened, kept with the socket itself so the scene
  // can say what state each one is in — a handshake that never completes
  // produces no event at all.
  const sockets = [];
  Object.defineProperty(window, "__relaySockets", { value: sockets, writable: false });
  const truncate = (text) =>
    text.length > 4000 ? text.slice(0, 4000) + `…[truncated, ${text.length} chars]` : text;
  window.WebSocket = class TracedWebSocket extends WebSocket {
    constructor(...args) {
      super(...args);
      const url = String(args[0]);
      const createdAt = Date.now();
      sockets.push({ url, createdAt, socket: this });
      frames.push({ at: createdAt, event: "connecting", url });
      this.addEventListener("open", () => frames.push({ at: Date.now(), event: "open" }));
      this.addEventListener("close", (event) =>
        frames.push({ at: Date.now(), event: "close", code: event.code, reason: event.reason })
      );
      this.addEventListener("error", () => frames.push({ at: Date.now(), event: "socket error" }));
      this.addEventListener("message", (event) =>
        frames.push({ at: Date.now(), dir: "in", data: truncate(String(event.data)) })
      );
      const send = this.send.bind(this);
      this.send = (data) => {
        frames.push({ at: Date.now(), dir: "out", data: truncate(String(data)) });
        return send(data);
      };
    }
  };

  // The status line and the transport status keep only their latest text;
  // every change is noted here, so the scene can show how they moved.
  const trail = [];
  Object.defineProperty(window, "__relayStatusTrail", { value: trail, writable: false });
  let lastTrailKey = null;
  new MutationObserver(() => {
    const status = document.querySelector("#status");
    const transport = document.querySelector("#transport-status");
    const statusText = status ? status.textContent : "";
    const transportText = transport ? transport.textContent : "";
    const key = statusText + "\u0001" + transportText;
    if (key === lastTrailKey) return;
    const firstLook = lastTrailKey === null;
    lastTrailKey = key;
    if (firstLook && key === "\u0001") return; // the two elements appeared: not a change
    trail.push({ at: Date.now(), status: statusText, transport: transportText });
  }).observe(document, { subtree: true, childList: true, characterData: true });
};

// The page as it is right now: what it says and what it shows.
const PAGE_STATE = () => {
  const text = (selector) => {
    const el = document.querySelector(selector);
    return el ? el.textContent : null;
  };
  const online = document.querySelector("#online");
  const states = ["CONNECTING", "OPEN", "CLOSING", "CLOSED"];
  return {
    status: text("#status"),
    transport: text("#transport-status"),
    online: online ? online.checked : null,
    syncReport: text("#sync-report"),
    view: text("#view"),
    frames: window.__relayFrames || [],
    statusTrail: window.__relayStatusTrail || [],
    sockets: (window.__relaySockets || []).map((entry) => ({
      url: entry.url,
      ageMs: Date.now() - entry.createdAt,
      readyState: entry.socket.readyState,
      state: states[entry.socket.readyState] || String(entry.socket.readyState),
    })),
  };
};

// The stored triple of the page's writer, read from IndexedDB — the state
// the host would restart from.
const STORED_STATE = () =>
  new Promise((resolve, reject) => {
    const writer = document.querySelector("#writer").textContent;
    const request = indexedDB.open("moonbit-crdt-web-" + writer);
    request.onerror = () => reject(request.error);
    request.onsuccess = () => {
      const tx = request.result.transaction("state", "readonly");
      const store = tx.objectStore("state");
      const stored = {};
      for (const key of ["record", "progress", "history"]) {
        const get = store.get(key);
        get.onsuccess = () => { stored[key] = get.result || ""; };
        get.onerror = () => reject(get.error);
      }
      tx.oncomplete = () => {
        const record = stored.record || "";
        const progress = stored.progress || "";
        // How far this page has applied each writer it knows, by the engine's
        // own reading of its stored state — the number the host compares a
        // requester's `have` lines against.  A writer may be called
        // `__proto__`, so the result has no prototype.
        const names = [writer];
        for (const line of record.split("\n")) {
          if (!line.startsWith("card ") && !line.startsWith("del ")) continue;
          const id = line.slice(line.indexOf(" ") + 1);
          const name = id.slice(0, id.lastIndexOf("@"));
          if (!names.includes(name)) names.push(name);
        }
        const applied = Object.create(null);
        for (const name of names) {
          try {
            applied[name] = String(globalThis.moonSyncSeen(record, "", name, progress));
          } catch (error) {
            applied[name] = "unreadable: " + String(error && error.message ? error.message : error);
          }
        }
        resolve({ record, progress, history: stored.history || "", applied });
      };
      tx.onerror = () => reject(tx.error);
    };
  });

// A page that does not answer a read must not keep the scene from being
// written: the read gives up and says so.
const READ_TIMEOUT_MS = 8000;
async function read(page, fn) {
  let timer = null;
  const guard = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`no answer within ${READ_TIMEOUT_MS} ms`)), READ_TIMEOUT_MS);
  });
  try {
    return { value: await Promise.race([page.evaluate(fn), guard]) };
  } catch (error) {
    return { error: String(error && error.message ? error.message : error) };
  } finally {
    clearTimeout(timer);
  }
}

// The frame's kind: for a body-carrying frame the board payload's header
// word (`sync-request`, `sync-reply`, `pull`, `hello`), else the envelope's
// verb (`join`, `bye`, `ok`, `error`).
function envelopeOf(data) {
  return (data.split("\n")[1] || "").trim();
}

function bodyOf(data) {
  const line = data.split("\n").find((text) => text.startsWith("body "));
  return line ? unescapeRelay(line.slice(5)) : "";
}

function frameKind(data) {
  const verb = envelopeOf(data).split(/\s/)[0];
  if (verb === "send" || verb === "from") {
    const board = /^moonboard-(sync-request|sync-reply|pull|hello)-v\d/.exec(bodyOf(data));
    return board ? board[1] : verb;
  }
  return verb || "other";
}

class Scene {
  constructor() {
    this.contexts = [];
    this.pages = [];
    this.ops = [];
    this.startedAt = Date.now();
  }

  // A browser context whose pages trace their sockets.
  async context(browser, name) {
    const ctx = await browser.newContext();
    await ctx.addInitScript(FRAME_TRACE);
    this.contexts.push({ name, ctx });
    return ctx;
  }

  watch(page, name) {
    const entry = { name, page, pageErrors: [], console: [] };
    page.on("pageerror", (error) => entry.pageErrors.push({ at: Date.now(), text: String(error) }));
    page.on("console", (message) => {
      // Everything the page logs, `console.log` included: the host reports a
      // relay `error` frame that way.
      if (entry.console.length < 100) {
        entry.console.push({
          at: Date.now(),
          type: message.type(),
          text: message.text(),
          url: message.location() ? message.location().url : "",
        });
      }
    });
    page.on("close", () => { entry.closedAt = Date.now(); });
    this.pages.push(entry);
    return page;
  }

  // What the test did, and when.
  op(name, what) {
    this.ops.push({ at: Date.now(), page: name, op: what });
  }

  pageErrors() {
    const out = [];
    for (const entry of this.pages) {
      for (const error of entry.pageErrors) out.push(`${entry.name}: ${error.text}`);
    }
    return out;
  }

  // The scene as it is now — taken before anything is closed.
  async snapshot() {
    const pages = [];
    for (const entry of this.pages) {
      const base = { page: entry.name, pageErrors: entry.pageErrors, console: entry.console };
      if (entry.page.isClosed()) {
        pages.push({ ...base, closedAt: entry.closedAt || null });
        continue;
      }
      const state = await read(entry.page, PAGE_STATE);
      const stored = await read(entry.page, STORED_STATE);
      const record = stored.value ? stored.value.record : "";
      const view = state.value ? state.value.view || "" : "";
      pages.push({
        ...base,
        url: entry.page.url(),
        readErrors: [state.error, stored.error].filter(Boolean),
        status: state.value ? state.value.status : null,
        statusTrail: state.value ? state.value.statusTrail || [] : [],
        applied: stored.value ? stored.value.applied : null,
        sockets: state.value ? state.value.sockets || [] : [],
        transport: state.value ? state.value.transport : null,
        online: state.value ? state.value.online : null,
        syncReport: state.value ? state.value.syncReport : null,
        renderedCards: cardIds(view).length,
        renderedRows: cardRows(view),
        // The engine's state next to what was rendered.
        storedCards: record.split("\n").filter((line) => line.startsWith("card ")).map((line) => line.slice(5)),
        storedTombstones: record.split("\n").filter((line) => line.startsWith("del ")).map((line) => line.slice(4)),
        storedClock: (record.match(/^clock (\d+)$/m) || [null, null])[1],
        storedProgress: stored.value ? stored.value.progress : null,
        storedHistoryChars: stored.value ? stored.value.history.length : null,
        frames: (state.value ? state.value.frames : []).map((frame) => ({
          ...frame,
          kind: frame.data === undefined ? undefined : frameKind(frame.data),
        })),
      });
    }
    return { startedAt: this.startedAt, takenAt: Date.now(), ops: this.ops, pages };
  }

  async close() {
    for (const { ctx } of this.contexts) {
      await ctx.close().catch(() => {});
    }
  }
}

// ------------------------------------------------------------ the scenarios
// Each one asserts what it always asserted; the room is the pair of writers
// A and B the first scenario opens.

async function joined(page) {
  return page.waitForFunction(
    () => document.querySelector("#transport-status").textContent === "relay joined",
    null,
    { timeout: 60000 }
  );
}

function waitCards(page, count) {
  return page.waitForFunction(
    (n) =>
      document.querySelector("#view").textContent
        .split("\n")
        .filter((line) => line.trim() !== "").length === n,
    count
  );
}

const view = (page) => page.textContent("#view");

async function click(scene, page, name, selector) {
  scene.op(name, "click " + selector);
  await page.click(selector);
}

async function converge(room) {
  const { scene, pageA, pageB } = room;
  await joined(pageA);
  await joined(pageB);

  // Two writers converge through relay frames (no BroadcastChannel).
  await click(scene, pageA, "relay-a", "#add");
  await waitCards(pageB, 1);
  await click(scene, pageB, "relay-b", "#add");
  await waitCards(pageA, 2);
  await waitCards(pageB, 2);
  assert.strictEqual(await view(pageA), await view(pageB));
}

async function offline(room) {
  const { scene, pageA, pageB } = room;
  // Transport-offline edits are invisible, reconnecting converges.
  scene.op("relay-b", "uncheck #online");
  await pageB.uncheck("#online");
  await pageB.waitForFunction(
    () => document.querySelector("#transport-status").textContent === "transport offline"
  );
  await click(scene, pageA, "relay-a", "#add");
  await waitCards(pageA, 3);
  await click(scene, pageB, "relay-b", "#add");
  await waitCards(pageB, 3);
  assert.deepStrictEqual(
    cardIds(await view(pageB)).sort(),
    ["relay-a@1", "relay-b@2", "relay-b@3"],
    "B must not see A's offline-period card"
  );
  scene.op("relay-b", "check #online");
  await pageB.check("#online");
  await joined(pageB);
  await waitCards(pageA, 4);
  await waitCards(pageB, 4);
  assert.strictEqual(await view(pageA), await view(pageB));
}

async function restart(room) {
  const { scene, pageA, pageB } = room;
  // Relay SIGKILL + restart: both pages observe the drop, reconnect with
  // backoff, and converge again after the rejoin broadcast.
  scene.op("relay", "SIGKILL the relay");
  stopRelay();
  await waitFor(async () => !(await portOpen(RELAY_PORT)), 30000, "relay port closed");
  for (const page of [pageA, pageB]) {
    await page.waitForFunction(() =>
      document.querySelector("#status").textContent.startsWith("relay: reconnecting in")
    );
    const status = await page.textContent("#status");
    const delay = Number(/reconnecting in ([0-9.]+)s/.exec(status)[1]);
    assert.ok(
      delay >= 0.5 && delay <= 1.5,
      "first reconnect delay must be the 1 s base with jitter, got " + status
    );
  }
  scene.op("relay", "restart the relay");
  startRelay();
  await waitFor(() => portOpen(RELAY_PORT), 60000, "relay restarted");
  await joined(pageA);
  await joined(pageB);
  await click(scene, pageA, "relay-a", "#add");
  await waitCards(pageB, 5);
  await waitCards(pageA, 5);
  assert.strictEqual(await view(pageA), await view(pageB));
}

// Not a scenario: the fifth card without the relay restart, for the rooms
// `passive` and `proto` build on when they run on their own.
async function settleAdd(room) {
  const { scene, pageA, pageB } = room;
  await click(scene, pageA, "relay-a", "#add");
  await waitCards(pageB, 5);
  await waitCards(pageA, 5);
  assert.strictEqual(await view(pageA), await view(pageB));
}

async function passive(room) {
  const { scene, browser, pageA, pageB, relayParams } = room;
  // Passive reader: a fresh replica that only joins must converge without
  // any local edit — its join broadcast is answered, and each answer may
  // carry one targeted pull, so both directions settle by themselves.
  const ctxC = await scene.context(browser, "relay-c");
  const pageC = await scene.watch(await ctxC.newPage(), "relay-c");
  await pageC.goto(`${base}/?writer=relay-c${relayParams}`, { waitUntil: "load" });
  await pageC.waitForFunction(() => document.querySelector("#writer").textContent === "relay-c");
  await joined(pageC);
  await waitCards(pageC, 5);
  assert.strictEqual(await view(pageC), await view(pageA));
  assert.strictEqual(await view(pageC), await view(pageB));

  // The exchange must settle: with the pair closed, no frames keep flowing,
  // so the transport stays joined instead of hitting the relay rate limit.
  await new Promise((resolve) => setTimeout(resolve, 1500));
  for (const page of [pageA, pageB, pageC]) {
    assert.strictEqual(
      await page.textContent("#transport-status"),
      "relay joined",
      "transport must stay joined after the exchange settles"
    );
  }
  await ctxC.close();
}

async function proto(room) {
  const { scene, browser, relayParams } = room;
  // A writer named `__proto__` (G04-B): the host used to keep what a
  // requester has applied in a plain object, so that one key was dropped
  // and the edit of a writer with that name was never pulled.  Two fresh
  // replicas in the same room, one of them called `__proto__`: both first
  // receive the room's five cards, then each edit of theirs must reach the
  // other — including the one by the writer called `__proto__`, which only
  // a targeted pull delivers.
  const ctxD = await scene.context(browser, "proto-pair");
  const pageP = await scene.watch(await ctxD.newPage(), "__proto__");
  const pageQ = await scene.watch(await ctxD.newPage(), "relay-plain");
  await pageP.goto(`${base}/?writer=${encodeURIComponent("__proto__")}${relayParams}`, { waitUntil: "load" });
  await pageQ.goto(`${base}/?writer=relay-plain${relayParams}`, { waitUntil: "load" });
  await pageP.waitForFunction(() => document.querySelector("#writer").textContent === "__proto__");
  await pageQ.waitForFunction(() => document.querySelector("#writer").textContent === "relay-plain");
  await joined(pageP);
  await joined(pageQ);
  await waitCards(pageP, 5);
  await waitCards(pageQ, 5);
  await click(scene, pageP, "__proto__", "#add");
  await waitCards(pageP, 6);
  await waitCards(pageQ, 6);
  await click(scene, pageQ, "relay-plain", "#add");
  await waitCards(pageP, 7);
  await waitCards(pageQ, 7);
  assert.strictEqual(await view(pageP), await view(pageQ));
  const idsD = cardIds(await view(pageP));
  assert.strictEqual(idsD.filter((id) => id.startsWith("__proto__@")).length, 1, `the card of the writer called __proto__: ${idsD}`);
  assert.strictEqual(idsD.filter((id) => id.startsWith("relay-plain@")).length, 1, `the other fresh replica's card: ${idsD}`);
  await ctxD.close();
}

const STEPS = { converge, offline, restart, settleAdd, passive, proto };

const FIVE_CARDS = [
  { column: "todo", id: "relay-a@1", title: "Card 1" },
  { column: "todo", id: "relay-a@3", title: "Card 3" },
  { column: "todo", id: "relay-a@4", title: "Card 5" },
  { column: "todo", id: "relay-b@2", title: "Card 2" },
  { column: "todo", id: "relay-b@3", title: "Card 3" },
];

// One run: a fresh relay, a fresh browser, the chosen scenarios.  When a
// scenario fails, the scene is taken and the relay log read before anything
// is closed, and both travel with the error.
async function runOnce(options) {
  let browser = null;
  const scene = new Scene();
  try {
    startRelay();
    await waitFor(() => portOpen(RELAY_PORT), 60000, "relay port open");
    browser = await chromium.launch({ executablePath, headless: true });
    const ctx = await scene.context(browser, "relay-pair");
    const pageA = await scene.watch(await ctx.newPage(), "relay-a");
    const pageB = await scene.watch(await ctx.newPage(), "relay-b");

    const relayParams =
      "&relay=ws://127.0.0.1:" + RELAY_PORT + "/ws&relaytoken=" + RELAY_TOKEN;
    await pageA.goto(`${base}/?writer=relay-a${relayParams}`, { waitUntil: "load" });
    await pageB.goto(`${base}/?writer=relay-b${relayParams}`, { waitUntil: "load" });
    await pageA.waitForFunction(() => document.querySelector("#writer").textContent === "relay-a");
    await pageB.waitForFunction(() => document.querySelector("#writer").textContent === "relay-b");

    const room = { scene, browser, pageA, pageB, relayParams };
    const ran = [];
    for (const step of options.steps) {
      try {
        await STEPS[step](room);
      } catch (error) {
        error.step = step;
        throw error;
      }
      if (step !== "settleAdd") ran.push(step);
      // After the fifth card — by the restart or by the fixture — the two
      // writers hold exactly these rows.
      if (step === "restart" || step === "settleAdd") {
        assert.deepStrictEqual(cardRows(await view(pageA)), FIVE_CARDS, "A's rows after the fifth card");
        assert.deepStrictEqual(cardRows(await view(pageB)), FIVE_CARDS, "B's rows after the fifth card");
      }
    }
    const pageErrors = scene.pageErrors();
    assert.deepStrictEqual(pageErrors, [], `page errors: ${pageErrors.join(" | ")}`);
    return { ran, ids: cardIds(await view(pageA)) };
  } catch (error) {
    // The scene while every page is still open, and the relay's log while
    // the relay still runs.
    error.scene = await scene.snapshot();
    // Whether anything accepts a TCP connection on the relay port — in the
    // normal case that is the relay; the relay's log says more.
    error.relayPortOpen = await portOpen(RELAY_PORT);
    error.relayLog = relayLogTail(200);
    throw error;
  } finally {
    await scene.close();
    if (browser) await browser.close();
    stopRelay();
  }
}

// ------------------------------------------------------------- diagnostics
const seconds = (at, since) => ((at - since) / 1000).toFixed(3).padStart(8) + "s";

// A relay frame is `moonbit-crdt-relay-v1`, an envelope line (`join …`,
// `send [<to>]`, `from <peer>`, `ok`, `error …`) and, for `send` and `from`,
// a `body <escaped payload>` line.  The payload is read only as far as the
// facts that explain an exchange: its kind, and for a reply whether it was a
// full snapshot, why, and how many changes it carried.
function unescapeRelay(text) {
  try {
    return decodeURIComponent(text);
  } catch (_) {
    return text;
  }
}

function describeFrame(frame, since) {
  const at = seconds(frame.at, since);
  if (frame.event) {
    const code = frame.code === undefined ? "" : ` (code ${frame.code}${frame.reason ? ", " + frame.reason : ""})`;
    const url = frame.url ? " " + frame.url : "";
    return `  ${at}  ${frame.event}${url}${code}`;
  }
  const envelope = envelopeOf(frame.data);
  const bodyLines = bodyOf(frame.data).split("\n");
  const count = (prefix) => bodyLines.filter((line) => line.startsWith(prefix)).length;
  const facts = [];
  if (frame.kind === "sync-request" || frame.kind === "pull") {
    const haves = bodyLines.filter((line) => line.startsWith("have "));
    if (haves.length > 0) facts.push(haves.map((line) => line.slice(5).replace(" ", "=")).join(","));
  }
  if (frame.kind === "sync-reply") {
    const field = (name) => {
      const line = bodyLines.find((text) => text.startsWith(name + " "));
      return line ? line.slice(name.length + 1) : null;
    };
    const version = /^moonboard-sync-reply-(v\d)/.exec(bodyLines[0] || "");
    const fallback = field("fallback");
    if (version) facts.push(version[1]);
    if (fallback !== null) facts.push("fallback=" + fallback);
    const clock = field("clock");
    if (clock !== null) facts.push("clock=" + clock);
    if (count("compact ") > 0) facts.push("compact=" + count("compact "));
    const snapshot = field("snapshot");
    if (snapshot !== null) facts.push(`snapshot ${snapshot.length} chars`);
    if (count("card ") > 0) facts.push("cards=" + count("card "));
    if (count("del ") > 0) facts.push("dels=" + count("del "));
    const error = bodyLines.find((text) => text.startsWith("error "));
    if (error) facts.push(error);
  }
  // Who a frame went to or came from: a target after `send`, the sender
  // after `from`; a broadcast has no target.
  const words = envelope.split(/\s+/);
  let peer = "";
  if (words[0] === "send") peer = "→ " + (words[1] || "everyone");
  if (words[0] === "from") peer = "← " + words[1];
  if (words[0] === "error") peer = words.slice(1).join(" ");
  const pad = " ".repeat(Math.max(1, 18 - frame.kind.length - peer.length));
  return `  ${at}  ${frame.dir === "out" ? "sent" : "recv"} ${frame.kind} ${peer}${pad}${facts.join(" ")}`.trimEnd();
}

function renderScene(snapshot) {
  const since = snapshot.startedAt;
  const out = [];
  out.push(`run started ${new Date(since).toISOString()}; scene taken ${new Date(snapshot.takenAt).toISOString()} (${((snapshot.takenAt - since) / 1000).toFixed(1)} s later)`);
  out.push("");
  out.push("operations (what the test did):");
  for (const op of snapshot.ops) out.push(`  ${seconds(op.at, since)}  ${op.page}: ${op.op}`);
  for (const page of snapshot.pages) {
    out.push("");
    const closed = page.closedAt ? " (closed " + new Date(page.closedAt).toISOString() + ")" : "";
    out.push(`=== page ${page.page}${closed}${page.url ? "  " + page.url : ""}`);
    for (const problem of page.readErrors || []) out.push(`  could not read: ${problem}`);
    if (!page.closedAt) {
      out.push(`  status       : ${JSON.stringify(page.status)}`);
      out.push(`  transport    : ${JSON.stringify(page.transport)}   online switch: ${page.online}`);
      out.push(`  applied      : ${page.applied ? JSON.stringify(page.applied) : "(not read)"}   (changes applied per writer, by moonSyncSeen)`);
      out.push(`  sync report  : ${JSON.stringify(page.syncReport)}`);
      out.push(`  rendered     : ${page.renderedCards} card(s) ${JSON.stringify(page.renderedRows)}`);
      out.push(`  stored record: ${page.storedCards.length} card(s) ${JSON.stringify(page.storedCards)}`);
      out.push(`                 tombstones ${JSON.stringify(page.storedTombstones)}  clock ${page.storedClock}  history ${page.storedHistoryChars} chars`);
      out.push(`  progress     : ${JSON.stringify(page.storedProgress)}`);
      const trail = page.statusTrail || [];
      out.push(`  status trail : ${trail.length} change(s)`);
      for (const change of trail) {
        out.push(`    ${seconds(change.at, since)}  [${change.transport}] ${JSON.stringify(change.status)}`);
      }
    }
    out.push(`  page errors  : ${page.pageErrors.length}`);
    for (const error of page.pageErrors) out.push(`    ${seconds(error.at, since)}  ${error.text}`);
    out.push(`  console      : ${page.console.length} line(s)`);
    for (const line of page.console.slice(0, 40)) {
      const where = line.url && /404|Failed to load/.test(line.text) ? ` (${line.url})` : "";
      out.push(`    ${seconds(line.at, since)}  [${line.type}] ${line.text.slice(0, 200)}${where}`);
    }
    if (page.console.length > 40) out.push(`  … ${page.console.length - 40} more`);
    const sockets = page.sockets || [];
    out.push(`  sockets      : ${sockets.length} opened by the page`);
    for (const socket of sockets) {
      out.push(`    ${socket.url}  ${socket.state} for ${(socket.ageMs / 1000).toFixed(1)} s`);
    }
    const frames = page.frames || [];
    out.push(`  socket frames: ${frames.length}`);
    for (const frame of frames.slice(0, 400)) out.push(describeFrame(frame, since));
    if (frames.length > 400) out.push(`  … ${frames.length - 400} more`);
  }
  return out.join("\n");
}

// Writes the scene of one failure; returns the directory.  `index` counts
// the failures of this process, so the first one is never overwritten.
function writeScene(diagDir, index, error) {
  const dir = path.join(diagDir, `failure-${String(index).padStart(2, "0")}`);
  fs.mkdirSync(dir, { recursive: true });
  const failure = `scenario: ${error.step || "(before any scenario)"}\n${error.stack || String(error)}`;
  fs.writeFileSync(
    path.join(dir, "scene.txt"),
    `# what failed\n${failure}\n\n# the scene\nrelay port open when the scene was taken: ${error.relayPortOpen}\n${renderScene(error.scene)}\n\n# relay log (tail)\n${error.relayLog.trimEnd()}\n`
  );
  fs.writeFileSync(
    path.join(dir, "scene.json"),
    JSON.stringify(
      { step: error.step || null, error: String(error && error.message ? error.message : error), relayPortOpen: error.relayPortOpen, scene: error.scene, relayLog: error.relayLog },
      null,
      1
    )
  );
  return dir;
}

// -------------------------------------------------------------------- main
(async () => {
  const options = parseOptions();
  const runs = [];
  let failures = 0;
  let firstFailure = null;

  for (let run = 1; run <= options.repeat; run += 1) {
    const started = Date.now();
    const label = `[run ${run}/${options.repeat}]`;
    try {
      const result = await runOnce(options);
      const took = (Date.now() - started) / 1000;
      runs.push({ run, ok: true, seconds: took });
      if (options.repeat > 1 || options.only !== null) {
        console.log(`${label} ok (${took.toFixed(1)} s)  ${options.steps.filter((step) => step !== "settleAdd").join(" + ")}`);
      } else {
        for (const step of result.ran) console.log(OK_LINES[step]);
        console.log("     ids: " + JSON.stringify(result.ids));
      }
    } catch (error) {
      const took = (Date.now() - started) / 1000;
      failures += 1;
      runs.push({ run, ok: false, seconds: took });
      let dir = null;
      if (error.scene) dir = writeScene(options.diagDir, failures, error);
      if (!firstFailure) firstFailure = { run, dir, message: error.message };
      console.log(`${label} FAILED (${took.toFixed(1)} s) at ${error.step || "startup"}: ${error.message}`);
      if (dir) console.log(`     scene kept in ${dir}`);
      if (options.repeat === 1 && options.only === null) {
        // The plain run fails as it always did — after the scene was kept
        // and shown.
        if (error.scene) console.error(renderScene(error.scene));
        throw error;
      }
    }
  }

  const times = runs.map((run) => run.seconds);
  const total = times.reduce((sum, value) => sum + value, 0);
  console.log(
    `[summary] ${options.only === null ? "full run" : "--only " + options.only}: ` +
    `${runs.length} run(s), ${runs.length - failures} ok, ${failures} failed; ` +
    `total ${total.toFixed(1)} s, per run ${Math.min(...times).toFixed(1)}–${Math.max(...times).toFixed(1)} s`
  );
  if (firstFailure) {
    console.log(`[summary] first failure: run ${firstFailure.run}${firstFailure.dir ? ", scene in " + firstFailure.dir : ""}`);
    process.exit(1);
  }
  process.exit(0);
})().catch((error) => {
  // The message and where it was thrown; a scene already kept and shown by
  // the plain run is not printed a second time.
  if (error && error.usage) {
    console.error(String(error.message));
    process.exit(2);
  }
  console.error(error && error.stack ? error.stack : String(error));
  stopRelay();
  console.error(
    "repro: bash tools/build_web.sh && (python3 -m http.server 8765 --directory web &) && " +
      "NODE_PATH=<node_modules> node tools/web_relay_smoke.cjs http://localhost:8765 <chrome>" +
      " [--only <scenario>] [--repeat N] [--diag-dir DIR]"
  );
  process.exit(1);
});
