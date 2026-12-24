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

const { chromium } = require("playwright-core");
const assert = require("assert");
const net = require("net");
const { spawnSync } = require("child_process");

const base = process.argv[2] || "http://localhost:8765";
const executablePath =
  process.argv[3] || "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe";

const RELAY_PORT = 18091;
const RELAY_TOKEN = "smoke-relay";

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
      " > /tmp/relay_" + RELAY_PORT + ".log 2>&1 &",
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

(async () => {
  startRelay();
  await waitFor(() => portOpen(RELAY_PORT), 60000, "relay port open");

  const browser = await chromium.launch({ executablePath, headless: true });
  const errors = [];
  const watch = (page) => page.on("pageerror", (error) => errors.push(String(error)));

  try {
    const ctx = await browser.newContext();
    const pageA = await ctx.newPage();
    const pageB = await ctx.newPage();
    watch(pageA);
    watch(pageB);

    const relayParams =
      "&relay=ws://127.0.0.1:" + RELAY_PORT + "/ws&relaytoken=" + RELAY_TOKEN;
    await pageA.goto(`${base}/?writer=relay-a${relayParams}`, { waitUntil: "load" });
    await pageB.goto(`${base}/?writer=relay-b${relayParams}`, { waitUntil: "load" });
    await pageA.waitForFunction(() => document.querySelector("#writer").textContent === "relay-a");
    await pageB.waitForFunction(() => document.querySelector("#writer").textContent === "relay-b");

    const joined = (page) =>
      page.waitForFunction(
        () => document.querySelector("#transport-status").textContent === "relay joined",
        null,
        { timeout: 60000 }
      );
    const waitCards = (page, count) =>
      page.waitForFunction(
        (n) =>
          document.querySelector("#view").textContent
            .split("\n")
            .filter((line) => line.trim() !== "").length === n,
        count
      );
    const view = (page) => page.textContent("#view");

    await joined(pageA);
    await joined(pageB);

    // Two writers converge through relay frames (no BroadcastChannel).
    await pageA.click("#add");
    await waitCards(pageB, 1);
    await pageB.click("#add");
    await waitCards(pageA, 2);
    await waitCards(pageB, 2);
    assert.strictEqual(await view(pageA), await view(pageB));

    // Transport-offline edits are invisible, reconnecting converges.
    await pageB.uncheck("#online");
    await pageB.waitForFunction(
      () => document.querySelector("#transport-status").textContent === "transport offline"
    );
    await pageA.click("#add");
    await waitCards(pageA, 3);
    await pageB.click("#add");
    await waitCards(pageB, 3);
    assert.deepStrictEqual(
      cardIds(await view(pageB)).sort(),
      ["relay-a@1", "relay-b@2", "relay-b@3"],
      "B must not see A's offline-period card"
    );
    await pageB.check("#online");
    await joined(pageB);
    await waitCards(pageA, 4);
    await waitCards(pageB, 4);
    assert.strictEqual(await view(pageA), await view(pageB));

    // Relay SIGKILL + restart: both pages observe the drop, reconnect with
    // backoff, and converge again after the rejoin broadcast.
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
    startRelay();
    await waitFor(() => portOpen(RELAY_PORT), 60000, "relay restarted");
    await joined(pageA);
    await joined(pageB);
    await pageA.click("#add");
    await waitCards(pageB, 5);
    await waitCards(pageA, 5);
    assert.strictEqual(await view(pageA), await view(pageB));

    const expected = [
      { column: "todo", id: "relay-a@1", title: "Card 1" },
      { column: "todo", id: "relay-a@3", title: "Card 3" },
      { column: "todo", id: "relay-a@4", title: "Card 5" },
      { column: "todo", id: "relay-b@2", title: "Card 2" },
      { column: "todo", id: "relay-b@3", title: "Card 3" },
    ];
    assert.deepStrictEqual(cardRows(await view(pageA)), expected);
    assert.deepStrictEqual(cardRows(await view(pageB)), expected);

    // Passive reader: a fresh replica that only joins must converge without
    // any local edit — its join broadcast is answered, and each answer may
    // carry one targeted pull, so both directions settle by themselves.
    const ctxC = await browser.newContext();
    const pageC = await ctxC.newPage();
    watch(pageC);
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

    // A writer named `__proto__` (G04-B): the host used to keep what a
    // requester has applied in a plain object, so that one key was dropped
    // and the edit of a writer with that name was never pulled.  Two fresh
    // replicas in the same room, one of them called `__proto__`: both first
    // receive the room's five cards, then each edit of theirs must reach the
    // other — including the one by the writer called `__proto__`, which only
    // a targeted pull delivers.
    const ctxD = await browser.newContext();
    const pageP = await ctxD.newPage();
    const pageQ = await ctxD.newPage();
    watch(pageP);
    watch(pageQ);
    await pageP.goto(`${base}/?writer=${encodeURIComponent("__proto__")}${relayParams}`, { waitUntil: "load" });
    await pageQ.goto(`${base}/?writer=relay-plain${relayParams}`, { waitUntil: "load" });
    await pageP.waitForFunction(() => document.querySelector("#writer").textContent === "__proto__");
    await pageQ.waitForFunction(() => document.querySelector("#writer").textContent === "relay-plain");
    await joined(pageP);
    await joined(pageQ);
    await waitCards(pageP, 5);
    await waitCards(pageQ, 5);
    await pageP.click("#add");
    await waitCards(pageP, 6);
    await waitCards(pageQ, 6);
    await pageQ.click("#add");
    await waitCards(pageP, 7);
    await waitCards(pageQ, 7);
    assert.strictEqual(await view(pageP), await view(pageQ));
    const idsD = cardIds(await view(pageP));
    assert.strictEqual(idsD.filter((id) => id.startsWith("__proto__@")).length, 1, `the card of the writer called __proto__: ${idsD}`);
    assert.strictEqual(idsD.filter((id) => id.startsWith("relay-plain@")).length, 1, `the other fresh replica's card: ${idsD}`);
    await ctxD.close();

    assert.deepStrictEqual(errors, [], `page errors: ${errors.join(" | ")}`);
    console.log("[ok] relay smoke: two writers converged through the relay");
    console.log("[ok] relay smoke: offline edit invisible, reconnect converged");
    console.log("[ok] relay smoke: SIGKILL restart, backoff reconnect, converged again");
    console.log("[ok] relay smoke: passive reader converged, exchange settled");
    console.log("[ok] relay smoke: a writer called __proto__ converges in both directions");
    console.log("     ids: " + JSON.stringify(cardIds(await view(pageA))));
  } finally {
    await browser.close();
    stopRelay();
  }
})().catch((error) => {
  console.error(error);
  stopRelay();
  console.error(
    "repro: bash tools/build_web.sh && (python3 -m http.server 8765 --directory web &) && " +
      "NODE_PATH=<node_modules> node tools/web_relay_smoke.cjs http://localhost:8765 <chrome>"
  );
  process.exit(1);
});
