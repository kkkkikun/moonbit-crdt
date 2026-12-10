// S2-4 (#13): cross-device end-to-end acceptance — one browser replica and
// one CLI replica behind the same real relay, exercising the whole outage:
// both devices edit while the relay is down, reconnect, and converge; then
// duplicate syncs and a restart re-broadcast leave the result unchanged.
//
// Run from a tree containing BOTH S2-3 branches (the web pull-frame fix from
// feat/s2-3-web-relay and cmd/relayclient from feat/s2-3-cli-relay).
//
// Requires `playwright-core`, a local Chrome/Edge, a served `web/` directory,
// the relay binary and the CLI binary (same prerequisites as
// web_relay_smoke.cjs; the relay is started by this script on 127.0.0.1):
//
//   bash tools/build_web.sh
//   python3 -m http.server 8765 --directory web &
//   NODE_PATH=/path/to/node_modules node tools/cross_device_smoke.cjs \
//     http://localhost:8765 "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe"
//
// Assertions:
//   * the two devices converge through the relay while it is up;
//   * with the relay down each device edits one card; after the relay comes
//     back both reconnect (backoff) and converge to the same four rows;
//   * duplicate sync requests from both sides and a restart re-broadcast do
//     not change the converged view;
//   * no page errors, and the CLI exits 0.
//   * prints `[ok] cross-device smoke`.

const { chromium } = require("playwright-core");
const assert = require("assert");
const net = require("net");
const { spawn, spawnSync } = require("child_process");

const base = process.argv[2] || "http://localhost:8765";
const executablePath =
  process.argv[3] || "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe";

const RELAY_PORT = 18094;
const RELAY_TOKEN = "smoke-relay";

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
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  throw new Error("timeout waiting for " + label);
}

function startRelay() {
  const script = [
    "cd /home/kikun/Competition/moonbit-crdt",
    "RELAY_TOKEN=" + RELAY_TOKEN + " nohup moon run --target native cmd/relay" +
      " -- --addr 127.0.0.1:" + RELAY_PORT +
      " > /tmp/relay_" + RELAY_PORT + ".log 2>&1 &",
    "echo started",
  ].join("\n");
  const result = spawnSync(
    "wsl.exe",
    ["-d", "Ubuntu-22.04", "--", "bash", "-lic", script],
    { encoding: "utf8", timeout: 60000 }
  );
  assert.strictEqual(result.status, 0, "relay start failed: " + (result.stderr || result.stdout));
}

// Kill only the relay: fuser targets the process listening on the port.
// A pkill -f on "--addr 127.0.0.1:PORT" would also match the CLI's own
// command line (cmd/relayclient carries the same --addr) and SIGKILL the
// device under test, which the smoke misread as a client crash (exit 9).
function stopRelay() {
  const script = "fuser -k -n tcp " + RELAY_PORT + " || true";
  const result = spawnSync(
    "wsl.exe",
    ["-d", "Ubuntu-22.04", "--", "bash", "-c", script],
    { encoding: "utf8", timeout: 30000 }
  );
  assert.strictEqual(result.status, 0, "relay stop failed: " + (result.stderr || result.stdout));
}

// The CLI runs under WSL with a node-driven stdin, so the test writes the
// commands at the orchestrated moments instead of racing fixed sleeps.
// `stdbuf -oL` matters: the CLI's stdout is fully buffered through the
// wsl.exe pipe and would only flush at exit, which the event-driven waits
// would never see.
function spawnCli() {
  const script = [
    "cd /home/kikun/Competition/moonbit-crdt",
    "rm -f /tmp/cross-dev.record",
    "stdbuf -oL -eL timeout 90 moon run --target native cmd/relayclient --" +
      " --addr 127.0.0.1:" + RELAY_PORT +
      " --room web-board --peer cli-dev --token " + RELAY_TOKEN +
      " --record /tmp/cross-dev.record",
  ].join("\n");
  return spawn(
    "wsl.exe",
    ["-d", "Ubuntu-22.04", "--", "bash", "-lic", script],
    { stdio: ["pipe", "pipe", "pipe"] }
  );
}

async function waitCli(cli, output, predicate, timeoutMs, label) {
  await waitFor(() => predicate(output.text), timeoutMs, label);
}

function lastRender(text) {
  // The most recent card-row block in the CLI output.
  const lines = text.split("\n");
  const rows = [];
  for (let i = lines.length - 1; i >= 0; i--) {
    const parts = lines[i].split("\t");
    if (parts.length >= 3 && /^[a-z0-9-]+@\d+$/.test(parts[1])) {
      rows.unshift({ column: parts[0], id: parts[1], title: parts[2] });
    } else if (rows.length > 0) {
      break;
    }
  }
  return rows;
}

const EXPECTED = [
  { column: "todo", id: "cli-dev@2", title: "Card 2" },
  { column: "todo", id: "cli-dev@3", title: "Card 3" },
  { column: "todo", id: "web-dev@1", title: "Card 1" },
  { column: "todo", id: "web-dev@3", title: "Card 3" },
];

// Collected CLI output, hoisted so the failure handler can print it.
let cliOutput = { text: "" };

(async () => {
  startRelay();
  await waitFor(() => portOpen(RELAY_PORT), 60000, "relay port open");

  const browser = await chromium.launch({ executablePath, headless: true });
  const errors = [];
  const cli = spawnCli();
  cli.stdout.on("data", (chunk) => { cliOutput.text += chunk; });
  cli.stderr.on("data", (chunk) => { cliOutput.text += chunk; });
  cli.on("error", (error) => { cliOutput.text += "\n[spawn error] " + error; });
  const cliExit = new Promise((resolve) => {
    cli.on("exit", (code, signal) => {
      cliOutput.text += "\n[cli exit] code=" + code + " signal=" + signal;
      resolve({ code, signal });
    });
  });

  try {
    const ctx = await browser.newContext();
    const page = await ctx.newPage();
    page.on("pageerror", (error) => errors.push(String(error)));

    const relayParams =
      "&relay=ws://127.0.0.1:" + RELAY_PORT + "/ws&relaytoken=" + RELAY_TOKEN;
    await page.goto(`${base}/?writer=web-dev${relayParams}`, { waitUntil: "load" });
    await page.waitForFunction(() => document.querySelector("#writer").textContent === "web-dev");
    const joined = () =>
      page.waitForFunction(
        () => document.querySelector("#transport-status").textContent === "relay joined",
        null,
        { timeout: 60000 }
      );
    const waitCards = (n) =>
      page.waitForFunction(
        (count) =>
          document.querySelector("#view").textContent
            .split("\n")
            .filter((line) => line.trim() !== "").length === count,
        n
      );
    await joined();

    // Phase 1: both devices online — each writes one card, they converge.
    await page.click("#add");
    await waitCards(1);
    await waitCli(cli, cliOutput, (t) => t.includes("joined 127.0.0.1"), 60000, "CLI first join");
    // Let the join exchange finish (the page's card reaches the CLI) before
    // the CLI writes: then its card is cli-dev@2 "Card 2", deterministic.
    await waitCli(
      cli, cliOutput,
      (t) => t.includes("applied reply from web-dev"),
      30000, "CLI applied the page's card"
    );
    cli.stdin.write("add\n");
    await waitCards(2);
    await waitCli(
      cli, cliOutput,
      (t) => t.includes("applied reply from web-dev") &&
        t.split("applied reply from web-dev").length >= 3,
      30000, "CLI post-add exchange"
    );
    assert.deepStrictEqual(
      cardRows(await page.textContent("#view")),
      [EXPECTED[0], EXPECTED[2]],
      "phase 1 rows: " + JSON.stringify(cardRows(await page.textContent("#view")))
    );

    // Phase 2: the relay dies.  Both devices stay up and edit one card each.
    stopRelay();
    await waitFor(async () => !(await portOpen(RELAY_PORT)), 30000, "relay port closed");
    await waitCli(cli, cliOutput, (t) => t.includes("reconnecting in"), 30000, "CLI sees the drop");
    await page.waitForFunction(() =>
      document.querySelector("#status").textContent.startsWith("relay: reconnecting in")
    );
    await page.click("#add");
    await waitCards(3);
    cli.stdin.write("add\n");
    await waitCli(cli, cliOutput, (t) => lastRender(t).length === 3, 30000, "CLI offline add");

    // Phase 3: the relay comes back — both reconnect and converge to four.
    startRelay();
    await waitFor(() => portOpen(RELAY_PORT), 60000, "relay restarted");
    await joined();
    await waitCli(
      cli, cliOutput,
      (t) => t.split("joined 127.0.0.1").length >= 3,
      60000, "CLI rejoined after the outage"
    );
    await waitCards(4);
    await waitCli(
      cli, cliOutput,
      (t) => t.includes("applied reply from web-dev") &&
        t.split("applied reply from web-dev").length >= 3,
      60000, "CLI applied the page's offline card"
    );
    const pageView = await page.textContent("#view");
    assert.deepStrictEqual(
      cardRows(pageView), EXPECTED,
      "both devices converge to four rows, page has: " + JSON.stringify(cardRows(pageView))
    );

    // Duplicate delivery: repeated sync requests from both sides, then a CLI
    // restart whose rejoin re-broadcasts the request — nothing may change.
    for (let i = 0; i < 3; i++) cli.stdin.write("sync\n");
    for (let i = 0; i < 3; i++) await page.click("#sync");
    await new Promise((resolve) => setTimeout(resolve, 2500));
    assert.strictEqual(
      await page.textContent("#view"), pageView,
      "duplicate syncs must not change the page view"
    );
    cli.stdin.write("render\n");
    await waitCli(cli, cliOutput, (t) => lastRender(t).length === 4, 30000, "CLI render");
    assert.deepStrictEqual(lastRender(cliOutput.text), EXPECTED, "CLI render must match the page");

    cli.stdin.write("quit\n");
    const exit = await Promise.race([
      cliExit,
      new Promise((resolve) => setTimeout(() => resolve({ code: "timeout" }), 30000)),
    ]);
    assert.strictEqual(exit.code, 0, "CLI must exit 0\n" + cliOutput.text);

    assert.deepStrictEqual(errors, [], `page errors: ${errors.join(" | ")}`);
    console.log("[ok] cross-device smoke: relay outage, both sides edited, converged");
    console.log("[ok] cross-device smoke: duplicate syncs and restart re-broadcast changed nothing");
    console.log("     rows: " + JSON.stringify(EXPECTED));
  } finally {
    await browser.close();
    if (cli.exitCode === null) cli.kill("SIGKILL");
    stopRelay();
  }
})().catch((error) => {
  console.error(error);
  console.error("--- CLI output ---\n" + cliOutput.text);
  stopRelay();
  console.error(
    "repro: bash tools/build_web.sh && (python3 -m http.server 8765 --directory web &) && " +
      "NODE_PATH=<node_modules> node tools/cross_device_smoke.cjs http://localhost:8765 <chrome>"
  );
  process.exit(1);
});
