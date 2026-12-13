// S2-3 step 3: one browser replica and one CLI replica exchange through the
// same real relay (the CLI joins the browser's fixed room `web-board`).
// Run from a tree containing BOTH S2-3 branches (the web pull-frame fix from
// feat/s2-3-web-relay and cmd/relayclient from feat/s2-3-cli-relay).
//
// Requires `playwright-core`, a local Chrome/Edge, a served `web/` directory,
// the relay binary and the CLI binary (same prerequisites as
// web_relay_smoke.cjs; the relay is started by this script on 127.0.0.1):
//
//   bash tools/build_web.sh
//   python3 -m http.server 8765 --directory web &
//   NODE_PATH=/path/to/node_modules node tools/web_cli_interop_smoke.cjs \
//     http://localhost:8765 "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe"
//
// Assertions:
//   * the page's card reaches the CLI (visible in the CLI's `render` output);
//   * the CLI's edits (add, then rename + move) reach the page;
//   * both sides converge to the same concrete card rows;
//   * no page errors, and the CLI exits 0.

const { chromium } = require("playwright-core");
const assert = require("assert");
const net = require("net");
const { spawn, spawnSync } = require("child_process");

const base = process.argv[2] || "http://localhost:8765";
const executablePath =
  process.argv[3] || "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe";

const RELAY_PORT = 18093;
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
    await new Promise((resolve) => setTimeout(resolve, 250));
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

function runCli() {
  // The CLI joins the browser's fixed room.  The first add waits for the
  // join exchange, so the CLI has already converged the page's card when it
  // writes — its clock adopts the page's clock hint (same as two browsers:
  // the second writer's first card is `relay-b@2` in web_relay_smoke.cjs),
  // so the CLI's own card is cli-x@2, and the rename/move apply to it (the
  // view is sorted by id, cli-x@2 < web-x@1).
  const commands =
    "sleep 2; printf 'add\\n'; sleep 2; printf 'render\\n'; sleep 2; " +
    "printf 'rename\\n'; printf 'move\\n'; sleep 3; printf 'render\\n'; " +
    "sleep 2; printf 'quit\\n'";
  const script = [
    "cd /home/kikun/Competition/moonbit-crdt",
    "(" + commands + ") | timeout 40 moon run --target native cmd/relayclient --" +
      " --addr 127.0.0.1:" + RELAY_PORT +
      " --room web-board --peer cli-x --token " + RELAY_TOKEN,
  ].join("\n");
  return spawn(
    "wsl.exe",
    ["-d", "Ubuntu-22.04", "--", "bash", "-lic", script],
    { stdio: ["ignore", "pipe", "pipe"] }
  );
}

function cliRender(stdout) {
  // The last render block: card rows (`column<TAB>id<TAB>title`) near the
  // end of the output, after the final "render" command.
  const lines = stdout.split("\n");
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

(async () => {
  startRelay();
  await waitFor(() => portOpen(RELAY_PORT), 60000, "relay port open");

  const browser = await chromium.launch({ executablePath, headless: true });
  const errors = [];
  let cli = null;
  let cliStdout = "";

  try {
    const ctx = await browser.newContext();
    const page = await ctx.newPage();
    page.on("pageerror", (error) => errors.push(String(error)));

    const relayParams =
      "&relay=ws://127.0.0.1:" + RELAY_PORT + "/ws&relaytoken=" + RELAY_TOKEN;
    await page.goto(`${base}/?writer=web-x${relayParams}`, { waitUntil: "load" });
    await page.waitForFunction(() => document.querySelector("#writer").textContent === "web-x");
    await page.waitForFunction(
      () => document.querySelector("#transport-status").textContent === "relay joined",
      null,
      { timeout: 60000 }
    );

    // The page writes one card, then the CLI joins the same room.
    await page.click("#add");
    await page.waitForFunction(
      () =>
        document.querySelector("#view").textContent
          .split("\n")
          .filter((line) => line.trim() !== "").length === 1
    );

    cli = runCli();
    cli.stdout.on("data", (chunk) => { cliStdout += chunk; });
    const cliExit = await new Promise((resolve) => {
      cli.on("exit", (code, signal) => resolve({ code, signal }));
    });
    assert.strictEqual(
      cliExit.code, 0,
      "CLI must exit 0 (signal " + cliExit.signal + ")\n" + cliStdout
    );

    // The CLI's own render must already show the page's card.
    const render = cliRender(cliStdout);
    assert.deepStrictEqual(render, [
      { column: "doing", id: "cli-x@2", title: "Renamed" },
      { column: "todo", id: "web-x@1", title: "Card 1" },
    ], "CLI render must show its own renamed/moved card and the page's card\n" + cliStdout);

    // And the page must converge to the same rows.
    await page.waitForFunction(
      () => document.querySelector("#view").textContent.includes("doing\tcli-x@2\tRenamed"),
      null,
      { timeout: 30000 }
    );
    assert.deepStrictEqual(
      cardRows(await page.textContent("#view")),
      render,
      "page and CLI must converge to the same card rows"
    );

    assert.deepStrictEqual(errors, [], `page errors: ${errors.join(" | ")}`);
    console.log("[ok] interop smoke: page card reached the CLI");
    console.log("[ok] interop smoke: CLI add/rename/move reached the page");
    console.log("[ok] interop smoke: browser and CLI converged to the same rows");
    console.log("     rows: " + JSON.stringify(render));
  } finally {
    await browser.close();
    if (cli && cli.exitCode === null) cli.kill("SIGKILL");
    stopRelay();
  }
})().catch((error) => {
  console.error(error);
  stopRelay();
  console.error(
    "repro: bash tools/build_web.sh && (python3 -m http.server 8765 --directory web &) && " +
      "NODE_PATH=<node_modules> node tools/web_cli_interop_smoke.cjs http://localhost:8765 <chrome>"
  );
  process.exit(1);
});
