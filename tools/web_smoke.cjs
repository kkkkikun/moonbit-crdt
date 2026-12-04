// Browser smoke test for the B01/B02 offline host.
//
// Requires `playwright-core` and a locally installed Chrome/Edge.  It is not
// part of CI (CI has no browser); run it against a served `web/` directory:
//
//   bash tools/build_web.sh
//   python3 -m http.server 8765 --directory web &
//   NODE_PATH=/path/to/node_modules node tools/web_smoke.cjs http://localhost:8765 "/path/to/chrome"
//
// Assertions:
//   * two isolated configurations get different writer identities;
//   * two tabs of one configuration cannot reuse an operation time (atomic
//     IndexedDB read-modify-write);
//   * a simulated transaction abort is shown as "not saved" and is rolled back;
//   * the page loads offline (service worker cache) and still creates a card,
//     keeping the saved cards and the writer identity.

const { chromium } = require("playwright-core");
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");

function toWslPath(file) {
  const match = /^([A-Za-z]):[\\/](.*)$/.exec(file);
  if (match) {
    return "/mnt/" + match[1].toLowerCase() + "/" + match[2].replace(/\\/g, "/");
  }
  return file.replace(/\\/g, "/");
}

const base = process.argv[2] || "http://localhost:8765";
const executablePath =
  process.argv[3] || "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe";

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

// Reads the persisted local record and returns the exchangeable snapshot for
// the page's current writer.  Used to capture a stale state on purpose.
function snapshotOf(page) {
  return page.evaluate(() => {
    const writer = document.querySelector("#writer").textContent;
    return new Promise((resolve, reject) => {
      const request = indexedDB.open("moonbit-crdt-web-" + writer);
      request.onerror = () => reject(request.error);
      request.onsuccess = () => {
        const db = request.result;
        const tx = db.transaction("state", "readonly");
        const get = tx.objectStore("state").get("record");
        get.onerror = () => reject(get.error);
        get.onsuccess = () => {
          resolve(globalThis.moonSnapshot(get.result || "", writer));
        };
      };
    });
  });
}

function waitForCards(page, count) {
  return page.waitForFunction((n) => {
    const text = document.querySelector("#view").textContent;
    return text.split("\n").filter((line) => line.trim() !== "").length === n;
  }, count);
}

(async () => {
  const browser = await chromium.launch({ executablePath, headless: true });
  const errors = [];
  const watch = (page) => page.on("pageerror", (error) => errors.push(String(error)));

  const ctxA = await browser.newContext();
  const pageA = await ctxA.newPage();
  watch(pageA);

  await pageA.goto(`${base}/?writer=web-a`, { waitUntil: "load" });
  await pageA.waitForFunction(
    () => document.querySelector("#writer").textContent === "web-a"
  );
  await pageA.evaluate(async () => {
    await navigator.serviceWorker.ready;
  });
  await pageA.reload({ waitUntil: "load" });
  await pageA.waitForFunction(() => !!navigator.serviceWorker.controller);

  await pageA.click("#add");
  await waitForCards(pageA, 1);
  await pageA.waitForFunction(() =>
    document.querySelector("#status").textContent.startsWith("saved locally")
  );

  // B02: a second tab of the same configuration sees the saved record and
  // the two tabs' transactions are serialised (distinct operation times).
  const pageB = await ctxA.newPage();
  watch(pageB);
  await pageB.goto(`${base}/?writer=web-a`, { waitUntil: "load" });
  await waitForCards(pageB, 1);
  await Promise.all([pageA.click("#add"), pageB.click("#add")]);
  await pageA.waitForFunction(() =>
    document.querySelector("#status").textContent.startsWith("saved locally")
  );
  await pageB.waitForFunction(() =>
    document.querySelector("#status").textContent.startsWith("saved locally")
  );
  await pageA.reload({ waitUntil: "load" });
  await waitForCards(pageA, 3);
  const ids = cardIds(await pageA.textContent("#view"));
  assert.strictEqual(new Set(ids).size, 3, `duplicate operation time: ${ids}`);

  // B02: an aborted transaction is rolled back and is not shown as saved.
  // A fresh context has no stored record, so the injected writer is usable.
  const ctxFail = await browser.newContext();
  const pageFail = await ctxFail.newPage();
  watch(pageFail);
  await pageFail.goto(`${base}/?writer=web-f&failtx=1`, { waitUntil: "load" });
  await pageFail.waitForFunction(
    () => document.querySelector("#writer").textContent === "web-f"
  );
  await pageFail.click("#add");
  await pageFail.waitForFunction(() =>
    document.querySelector("#status").textContent.startsWith("not saved")
  );
  await pageFail.reload({ waitUntil: "load" });
  await pageFail.waitForFunction(() =>
    document.querySelector("#writer").textContent === "web-f"
  );
  assert.strictEqual(await pageFail.textContent("#view"), "");

  // Offline reload: service worker + IndexedDB, then create one more card.
  await ctxA.setOffline(true);
  await pageA.reload({ waitUntil: "load" });
  await waitForCards(pageA, 3);
  assert.strictEqual(await pageA.textContent("#writer"), "web-a");
  await pageA.click("#add");
  await waitForCards(pageA, 4);
  await pageA.waitForFunction(() =>
    document.querySelector("#status").textContent.startsWith("saved locally")
  );
  const offlineView = await pageA.textContent("#view");
  const offlineIds = cardIds(offlineView);
  assert.strictEqual(new Set(offlineIds).size, 4, `duplicate offline time: ${offlineIds}`);

  // Force-close the tab while still offline and reopen it in the same profile.
  await pageA.close();
  const pageReopen = await ctxA.newPage();
  watch(pageReopen);
  await pageReopen.goto(`${base}/?writer=web-a`, { waitUntil: "load" });
  await waitForCards(pageReopen, 4);
  assert.strictEqual(await pageReopen.textContent("#writer"), "web-a");
  const reopenedIds = cardIds(await pageReopen.textContent("#view"));
  assert.deepStrictEqual(reopenedIds, offlineIds, "cards changed after force-close");

  // A separate configuration has its own writer and storage.
  const ctxC = await browser.newContext();
  const pageC = await ctxC.newPage();
  watch(pageC);
  await pageC.goto(`${base}/?writer=web-b`, { waitUntil: "load" });
  await pageC.waitForFunction(
    () => document.querySelector("#writer").textContent === "web-b"
  );
  assert.strictEqual(await pageC.textContent("#view"), "");
  assert.notStrictEqual(
    await pageReopen.textContent("#writer"),
    await pageC.textContent("#writer")
  );

  // B03: two replicas (separate writer databases) exchange full snapshots over
  // a BroadcastChannel; the switch drops messages and reconnecting resends
  // the full state.  Duplicate sync messages must be idempotent.
  const ctxT = await browser.newContext({ acceptDownloads: true });
  const ta = await ctxT.newPage();
  const tb = await ctxT.newPage();
  watch(ta);
  watch(tb);
  await ta.goto(`${base}/?writer=node-a&sync=1`, { waitUntil: "load" });
  await tb.goto(`${base}/?writer=node-b&sync=1`, { waitUntil: "load" });
  await ta.waitForFunction(() => document.querySelector("#writer").textContent === "node-a");
  await tb.waitForFunction(() => document.querySelector("#writer").textContent === "node-b");

  await ta.click("#add");
  await waitForCards(tb, 1);
  await tb.click("#add");
  await waitForCards(ta, 2);
  await waitForCards(tb, 2);
  // Keep an early 2-card snapshot to deliver again after convergence.
  const staleSnapshot = await snapshotOf(ta);

  await tb.uncheck("#online");
  await tb.waitForFunction(() =>
    document.querySelector("#transport-status").textContent === "transport offline"
  );
  await ta.click("#add"); // node-a@3, not delivered
  await waitForCards(ta, 3);
  await tb.click("#add"); // node-b@3, not delivered
  await waitForCards(tb, 3);
  const idsA2 = cardIds(await ta.textContent("#view"));
  const idsB2 = cardIds(await tb.textContent("#view"));
  assert.deepStrictEqual(idsA2.sort(), ["node-a@1", "node-a@3", "node-b@2"]);
  assert.deepStrictEqual(idsB2.sort(), ["node-a@1", "node-b@2", "node-b@3"]);

  // Restart B: the persisted state is resent on boot and both sides converge.
  await tb.reload({ waitUntil: "load" });
  await tb.waitForFunction(() => document.querySelector("#writer").textContent === "node-b");
  // B broadcasts its persisted state on boot, A merges and rebroadcasts, so B
  // may jump straight to the converged 4-card view; do not expect an
  // intermediate 3-card state.
  await waitForCards(ta, 4);
  await waitForCards(tb, 4);

  // Disconnect once more, edit both sides, then reconnect.
  await ta.uncheck("#online");
  await ta.click("#add");
  await waitForCards(ta, 5);
  await tb.click("#add");
  await waitForCards(tb, 5);
  await ta.check("#online");
  await waitForCards(ta, 6);
  await waitForCards(tb, 6);

  await ta.click("#sync");
  await tb.click("#sync");
  await ta.click("#sync");
  await new Promise((resolve) => setTimeout(resolve, 500));

  // Out-of-order delivery: re-post the early 2-card snapshot as a third
  // writer after both sides converged.  A late stale full state must not
  // remove cards or lose fields.
  await ta.evaluate((snapshot) => {
    const channel = new BroadcastChannel("moonbit-crdt-transport-v1");
    channel.postMessage({ writer: "stale-copy", snapshot });
  }, staleSnapshot);
  await new Promise((resolve) => setTimeout(resolve, 500));

  const viewA = await ta.textContent("#view");
  const viewB = await tb.textContent("#view");
  const finalA = cardIds(viewA).sort();
  const finalB = cardIds(viewB).sort();
  const expected = [
    "node-a@1",
    "node-a@3",
    "node-a@4",
    "node-b@2",
    "node-b@3",
    "node-b@4",
  ];
  assert.deepStrictEqual(finalA, expected);
  assert.deepStrictEqual(finalB, expected);
  const expectedRows = [
    { column: "todo", id: "node-a@1", title: "Card 1" },
    { column: "todo", id: "node-a@3", title: "Card 3" },
    { column: "todo", id: "node-a@4", title: "Card 5" },
    { column: "todo", id: "node-b@2", title: "Card 2" },
    { column: "todo", id: "node-b@3", title: "Card 3" },
    { column: "todo", id: "node-b@4", title: "Card 5" },
  ];
  assert.deepStrictEqual(cardRows(viewA), expectedRows);
  assert.deepStrictEqual(cardRows(viewB), expectedRows);
  assert.strictEqual(viewA, viewB, "replicas render the same board");

  // B04: download the application trace from the demo and replay the same
  // artefact through the MoonBit CLI and the independent Python model.
  const [download] = await Promise.all([
    ta.waitForEvent("download"),
    ta.click("#download-trace"),
  ]);
  const downloaded = await download.path();
  const preview = (await ta.textContent("#trace-preview")).trim();
  const traceText = fs.readFileSync(downloaded, "utf8");
  const samplePath = path.join(__dirname, "..", "samples", "trace_v1.txt");
  assert.strictEqual(traceText.trimEnd(),
    fs.readFileSync(samplePath, "utf8").trimEnd(),
    "downloaded trace must equal the fixed sample");
  assert.ok(
    preview.includes("doing\tnode-a@1\tCard 1 from-b\turgent"),
    "browser preview must show the expected concrete field"
  );

  const check = spawnSync(
    "wsl.exe",
    ["-d", "Ubuntu-22.04", "--", "bash", "/tmp/b04_browser_check.sh",
      toWslPath(downloaded)],
    { encoding: "utf8", timeout: 120000 }
  );
  assert.strictEqual(check.status, 0, check.stderr || check.stdout);
  assert.strictEqual(check.stdout.trim(), preview,
    "browser preview, CLI replay and Python reference must agree");
  await download.delete();

  assert.deepStrictEqual(errors, [], `page errors: ${errors.join(" | ")}`);
  console.log("[ok] web smoke: isolated writers; atomic two-tab times; failed tx rolled back; offline add");
  console.log(
    "[ok] transport smoke: disconnect / restart / reconnect / duplicate sync / stale re-delivery converged"
  );
  console.log("[ok] trace smoke: browser download, CLI and Python reference agree");
  console.log(`     ids online : ${JSON.stringify(ids)}`);
  console.log(`     ids offline: ${JSON.stringify(offlineIds)}`);
  await browser.close();
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
