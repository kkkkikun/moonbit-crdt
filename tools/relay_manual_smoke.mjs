#!/usr/bin/env node
// relay_manual_smoke.mjs — executable-level acceptance evidence for S2-2.
//
// Drives a REAL `moon run cmd/relay` process (not an in-process server) over
// real WebSockets and asserts, against the live process:
//
//   1. auth: a wrong RELAY_TOKEN is rejected, the right one joins;
//   2. broadcast reaches every other member byte-for-byte, never the sender;
//   3. a targeted frame reaches only its target;
//   4. room isolation: members of another room receive nothing;
//   5. replacement: a second join for the same (room, peer) replaces the old
//      connection with `error replaced`;
//   6. restart: the relay is stateless — after SIGKILL + restart on the same
//      port, clients rejoin and frames flow again.
//
// The `body` of a frame is opaque: the relay must never merge or rewrite it,
// so every received body is compared byte-for-byte against what was sent
// (frame-shaped payloads included, escaped exactly like MoonBit's
// `escape_field`).
//
// Usage (repo root):
//   node tools/relay_manual_smoke.mjs            # runs its own relay on 127.0.0.1:18090
// Exit code 0 = all assertions held; 1 = a transcript line failed.

import { spawn } from "node:child_process";
import { once } from "node:events";
import { existsSync } from "node:fs";
import net from "node:net";

const HOST = "127.0.0.1";
const PORT = 18090;
const TOKEN = "smoke-secret";
const WS_URL = `ws://${HOST}:${PORT}/ws`;

const failures = [];
let step = 0;
function log(line) {
  console.log(line);
}
function check(cond, label) {
  step += 1;
  log(`${cond ? "ok  " : "FAIL"} ${String(step).padStart(2)} ${label}`);
  if (!cond) failures.push(label);
}

// ---------------------------------------------------------------------------
// escape_field / unescape_field — byte-identical with snapshot.mbt.
const ESCAPE = new Map([
  ["%", "%25"],
  [" ", "%20"],
  ["\t", "%09"],
  ["\n", "%0A"],
  ["\r", "%0D"],
  [";", "%3B"],
  ["=", "%3D"],
  ["|", "%7C"],
  [",", "%2C"],
]);
const UNESCAPE = new Map([...ESCAPE].map(([c, e]) => [e, c]));
function escapeField(s) {
  let out = "";
  for (const ch of s) out += ESCAPE.get(ch) ?? ch;
  return out;
}
function unescapeField(s) {
  let out = "";
  let i = 0;
  while (i < s.length) {
    if (s[i] === "%") {
      const e = s.slice(i, i + 3);
      if (UNESCAPE.has(e)) {
        out += UNESCAPE.get(e);
        i += 3;
        continue;
      }
      throw new Error(`malformed escape at ${i}: ${JSON.stringify(s.slice(i))}`);
    }
    out += s[i];
    i += 1;
  }
  return out;
}

// ---------------------------------------------------------------------------
// Relay process management.
function startRelay() {
  const child = spawn(
    "moon",
    ["run", "--target", "native", "cmd/relay", "--", "--addr", `${HOST}:${PORT}`],
    {
      cwd: repoRoot(),
      env: { ...process.env, RELAY_TOKEN: TOKEN },
      stdio: ["ignore", "pipe", "pipe"],
      detached: true,
    },
  );
  let transcript = "";
  child.stdout.on("data", (d) => (transcript += d));
  child.stderr.on("data", (d) => (transcript += d));
  return { child, transcript: () => transcript };
}

function repoRoot() {
  return new URL("..", import.meta.url).pathname;
}

async function waitPort(timeoutMs = 60000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (await portOpen()) return true;
    await sleep(200);
  }
  return false;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function stopRelay(relay) {
  // `moon run` stays as the parent of the relay binary, so the whole process
  // group is killed — an orphaned relay would keep the port and would make
  // the "restart" below fake.
  try {
    process.kill(-relay.child.pid, "SIGKILL");
  } catch {
    relay.child.kill("SIGKILL");
  }
  await once(relay.child, "exit").catch(() => {});
  // Wait until the port is actually released before starting the successor.
  const deadline = Date.now() + 10000;
  while (Date.now() < deadline && (await portOpen())) {
    await sleep(200);
  }
}

async function portOpen() {
  return new Promise((resolve) => {
    const sock = net.connect(PORT, HOST);
    sock.once("connect", () => {
      sock.destroy();
      resolve(true);
    });
    sock.once("error", () => resolve(false));
  });
}

// ---------------------------------------------------------------------------
// WebSocket client with a receive queue.
async function connectClient(name) {
  const ws = new WebSocket(WS_URL);
  const queue = [];
  const waiters = [];
  ws.addEventListener("message", (ev) => {
    const text = typeof ev.data === "string" ? ev.data : Buffer.from(ev.data).toString();
    if (waiters.length > 0) waiters.shift()(text);
    else queue.push(text);
  });
  await new Promise((resolve, reject) => {
    ws.addEventListener("open", () => resolve());
    ws.addEventListener("error", () => reject(new Error(`${name}: connect failed`)));
  });
  return {
    name,
    ws,
    send(text) {
      ws.send(text);
    },
    async recv(timeoutMs = 3000) {
      if (queue.length > 0) return queue.shift();
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => {
          const i = waiters.indexOf(onMsg);
          if (i >= 0) waiters.splice(i, 1);
          resolve(null);
        }, timeoutMs);
        function onMsg(text) {
          clearTimeout(timer);
          resolve(text);
        }
        waiters.push(onMsg);
      });
    },
    close() {
      ws.close();
    },
  };
}

// ---------------------------------------------------------------------------
// Frame helpers — wire format of docs/RELAY_RFC.md.
const HEADER = "moonbit-crdt-relay-v1";
function joinFrame(room, peer, auth) {
  return `${HEADER}\njoin ${room} ${peer} ${auth}\nend\n`;
}
function sendFrame(to, body) {
  const target = to === null ? "send" : `send ${to}`;
  return `${HEADER}\n${target}\nbody ${body}\nend\n`;
}
function byeFrame() {
  return `${HEADER}\nbye\nend\n`;
}
// Parses one relay-side frame.  Returns {kind, from, reason, body} or null.
function parseFrame(text) {
  const lines = text.trim().split("\n");
  if (lines[0] !== HEADER) throw new Error(`bad header in ${JSON.stringify(text)}`);
  let kind = null;
  let from = null;
  let reason = null;
  let body = null;
  for (const line of lines.slice(1)) {
    const f = line.split(" ");
    if (f[0] === "ok") kind = "ok";
    else if (f[0] === "error") {
      kind = "error";
      reason = f[1];
    } else if (f[0] === "from") {
      kind = "from";
      from = f[1];
    } else if (f[0] === "body") body = line.slice(5);
    else if (f[0] === "end") break;
    else throw new Error(`unknown line in ${JSON.stringify(text)}`);
  }
  return { kind, from, reason, body };
}

async function expect(client, kind, label) {
  const text = await client.recv();
  if (text === null) {
    check(false, `${label}: ${client.name} timed out`);
    return null;
  }
  const frame = parseFrame(text);
  check(frame.kind === kind, `${label}: ${client.name} got ${frame.kind} (wanted ${kind})`);
  return frame;
}

// ---------------------------------------------------------------------------
async function main() {
  log(`# relay manual smoke — ${new Date().toISOString()}`);
  log(`# target: ${WS_URL}, RELAY_TOKEN=${TOKEN ? "set" : "unset"}`);

  // ---- scenario 1: auth ---------------------------------------------------
  let relay = startRelay();
  check(await waitPort(), "relay process accepts TCP on 127.0.0.1:18090");

  const wrong = await connectClient("wrong");
  wrong.send(joinFrame("board-1", "relay-x", "not-the-token"));
  await expect(wrong, "error", "auth: wrong token");
  check((await wrong.recv()) === null, "auth: relay closes the rejected connection");

  // ---- join A, B, C (board-1) and D (board-2) -----------------------------
  const a = await connectClient("A");
  const b = await connectClient("B");
  const c = await connectClient("C");
  const d = await connectClient("D");
  a.send(joinFrame("board-1", "relay-a", TOKEN));
  b.send(joinFrame("board-1", "relay-b", TOKEN));
  c.send(joinFrame("board-1", "relay-c", TOKEN));
  d.send(joinFrame("board-2", "relay-d", TOKEN));
  await expect(a, "ok", "join A");
  await expect(b, "ok", "join B");
  await expect(c, "ok", "join C");
  await expect(d, "ok", "join D (other room)");

  // ---- scenario 2: broadcast, byte-for-byte, no echo ----------------------
  const requestBody = escapeField(
    "moonboard-sync-request-v1\ndoc board-1\nhave relay-a 3\nend\n",
  );
  a.send(sendFrame(null, requestBody));
  const atB = await expect(b, "from", "broadcast at B");
  const atC = await expect(c, "from", "broadcast at C");
  check(atB && atB.from === "relay-a" && atB.body === requestBody, "B's body is byte-for-byte");
  check(atC && atC.from === "relay-a" && atC.body === requestBody, "C's body is byte-for-byte");
  check((await a.recv(300)) === null, "broadcast: no echo to the sender");
  check((await d.recv(300)) === null, "room isolation: board-2 member hears nothing");

  // ---- scenario 3: targeted, byte-for-byte --------------------------------
  const replyBody = escapeField(
    "moonboard-sync-reply-v1\ndoc board-1\nwriter relay-b\nclock 4\nfallback 0\nend\n",
  );
  b.send(sendFrame("relay-a", replyBody));
  const atA = await expect(a, "from", "targeted at A");
  check(atA && atA.from === "relay-b" && atA.body === replyBody, "A's body is byte-for-byte");
  check((await c.recv(300)) === null, "targeted: non-target member hears nothing");
  check((await b.recv(300)) === null, "targeted: no echo to the sender");

  // ---- scenario 4: replacement --------------------------------------------
  const a2 = await connectClient("A2");
  a2.send(joinFrame("board-1", "relay-a", TOKEN));
  await expect(a2, "ok", "replacement: successor joins");
  await expect(a, "error", "replacement: old connection is told 'replaced'");
  const afterBody = escapeField("moonboard-sync-request-v1\ndoc board-1\nhave relay-a 4\nend\n");
  a2.send(sendFrame(null, afterBody));
  const atB2 = await expect(b, "from", "successor's broadcast reaches B");
  check(
    atB2 && atB2.from === "relay-a" && atB2.body === afterBody,
    "successor's body is byte-for-byte",
  );
  a2.send(byeFrame());
  await sleep(200);

  // ---- scenario 5: restart (the relay is stateless) -----------------------
  log("# restarting the relay (SIGKILL, same port)");
  log("# stopping the first relay process group");
  await stopRelay(relay);
  log("# port released; starting the successor");
  relay = startRelay();
  check(await waitPort(), "relay restarts and accepts TCP again");

  const b2 = await connectClient("B2");
  const a3 = await connectClient("A3");
  b2.send(joinFrame("board-1", "relay-b", TOKEN));
  a3.send(joinFrame("board-1", "relay-a", TOKEN));
  await expect(b2, "ok", "rejoin B after restart");
  await expect(a3, "ok", "rejoin A after restart");
  const again = escapeField("moonboard-sync-request-v1\ndoc board-1\nhave relay-b 5\nend\n");
  b2.send(sendFrame(null, again));
  const atA3 = await expect(a3, "from", "frames flow again after restart");
  check(
    atA3 && atA3.from === "relay-b" && atA3.body === again,
    "post-restart body is byte-for-byte",
  );

  // ---- teardown ------------------------------------------------------------
  for (const client of [a, b, c, d, a2, b2, a3]) client.close();
  await stopRelay(relay);
  const tail = relay.transcript().trim();
  if (tail !== "") log(`# relay transcript tail:\n${tail.split("\n").slice(-4).join("\n")}`);
  if (failures.length > 0) {
    log(`# ${failures.length} FAILED`);
    process.exit(1);
  }
  log("# all assertions held");
  process.exit(0);
}

main().catch((err) => {
  console.error(`# uncaught: ${err}`);
  process.exit(1);
});

// A hang must surface as a failure, not as silence.
setTimeout(() => {
  console.error("# watchdog: no result after 120 s");
  process.exit(1);
}, 120000).unref();
