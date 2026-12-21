// Browser smoke test for the B01/B02 offline host.
//
// Requires `playwright-core` and a locally installed Chrome/Edge.  CI runs
// this step on ubuntu-latest with headless Chrome; locally run it against a
// served `web/` directory:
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
//     keeping the saved cards and the writer identity;
//   * the incremental sync path (S1-4): a reply carries one changed card and no
//     full snapshot, a re-delivered reply and an out-of-order reply change
//     nothing, a restarted replica gets one full snapshot and the next change
//     is incremental again.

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
  // The repository may be opened through the \\wsl.localhost\<distro>\... UNC
  // path; inside the distro the same file is at /...
  const unc = /^\\\\wsl\.localhost\\[^\\]+\\(.*)$/.exec(file);
  if (unc) {
    return "/" + unc[1].replace(/\\/g, "/");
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

  const script = path.join(__dirname, 'b04_browser_check.sh');
  const windows = process.platform === 'win32';
  const check = spawnSync(
    windows ? 'wsl.exe' : 'bash',
    windows
      ? ['-d', 'Ubuntu-22.04', '--', 'bash', toWslPath(script), toWslPath(downloaded)]
      : [script, downloaded],
    { encoding: 'utf8', timeout: 120000 }
  );
  if (check.error) throw check.error;
  assert.strictEqual(check.status, 0, check.stderr || check.stdout);
  assert.strictEqual(check.stdout.trim(), preview,
    "browser preview, CLI replay and Python reference must agree");
  await download.delete();

  // F02: the recovery trace is exported with its own checkpoints and the
  // preview records the barrier, fallback reason, dropped count and field.
  const [recoveryDownload] = await Promise.all([
    ta.waitForEvent("download"),
    ta.click("#download-recovery"),
  ]);
  const recoveryPath = await recoveryDownload.path();
  const recoveryPreview = (await ta.textContent("#recovery-preview")).trim();
  const recoveryText = fs.readFileSync(recoveryPath, "utf8");
  const recoverySamplePath = path.join(__dirname, "..", "samples", "trace_recovery_v2.txt");
  assert.strictEqual(recoveryText.trimEnd(),
    fs.readFileSync(recoverySamplePath, "utf8").trimEnd(),
    "downloaded recovery trace must equal the fixed sample");
  assert.ok(
    recoveryPreview.includes("sync\tR\tA\tfallback=1\treason=regression\tdropped=1"),
    "browser recovery preview records the regression and dropped count"
  );
  assert.ok(
    recoveryPreview.includes("done\tB@2\tY2\t"),
    "browser recovery preview shows the final field"
  );
  await recoveryDownload.delete();

  // S1-4: the incremental path itself.  Every posted BroadcastChannel message
  // is recorded before the page scripts run, so the assertions look at the
  // wire text, not only at the rendered board.
  const ctxI = await browser.newContext();
  const incA = await ctxI.newPage();
  const incB = await ctxI.newPage();
  watch(incA);
  watch(incB);
  const recordMessages = () => {
    window.__syncLog = [];
    const Original = window.BroadcastChannel;
    window.BroadcastChannel = class extends Original {
      postMessage(data) {
        window.__syncLog.push(JSON.parse(JSON.stringify(data)));
        return super.postMessage(data);
      }
    };
  };
  await incA.addInitScript(recordMessages);
  await incB.addInitScript(recordMessages);
  await incA.goto(`${base}/?writer=inc-a&sync=1`, { waitUntil: "load" });
  await incB.goto(`${base}/?writer=inc-b&sync=1`, { waitUntil: "load" });
  await incA.waitForFunction(() => document.querySelector("#writer").textContent === "inc-a");
  await incB.waitForFunction(() => document.querySelector("#writer").textContent === "inc-b");

  const logOf = (page) => page.evaluate(() => window.__syncLog.slice());
  const clearLog = (page) => page.evaluate(() => { window.__syncLog.length = 0; });
  const repliesTo = (log, to) =>
    log.filter((message) => message.kind === "sync-reply" && message.to === to);
  const repost = (page, message) =>
    page.evaluate((payload) => {
      new BroadcastChannel("moonbit-crdt-transport-v1").postMessage(payload);
    }, message);
  const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

  // Both sides write once, so each keeps retained history and progress.
  await incA.click("#add");
  await waitForCards(incB, 1);
  await incB.click("#add");
  await waitForCards(incA, 2);
  await waitForCards(incB, 2);
  await clearLog(incA);
  await clearLog(incB);

  // Incremental: B writes again and A must receive a per-card change only.
  await incB.click("#add");
  await waitForCards(incA, 3);
  const firstReplies = repliesTo(await logOf(incB), "inc-a");
  assert.ok(firstReplies.length > 0, "B must answer A's request");
  const incremental = firstReplies[firstReplies.length - 1];
  assert.ok(incremental.reply.includes("fallback 0"), "expected an incremental reply");
  assert.ok(!incremental.reply.includes("snapshot "), "an incremental reply carries no full snapshot");
  const changeLines = incremental.reply
    .split("\n")
    .filter((line) => line.startsWith("change "));
  assert.strictEqual(changeLines.length, 1, "one changed card travels");
  const boardIds = cardIds(await incB.textContent("#view"));
  const carried = boardIds.filter((id) => changeLines[0].includes(id));
  assert.strictEqual(carried.length, 1, "only the changed card travels");
  assert.ok(carried[0].startsWith("inc-b@"), "the unchanged card stays local");
  assert.strictEqual(await incA.textContent("#view"), await incB.textContent("#view"));

  // Duplicate delivery: replaying the same reply changes nothing.
  const viewBeforeDuplicate = await incA.textContent("#view");
  const snapshotBeforeDuplicate = await snapshotOf(incA);
  await repost(incA, incremental);
  await pause(400);
  assert.strictEqual(await incA.textContent("#view"), viewBeforeDuplicate);
  assert.strictEqual(await snapshotOf(incA), snapshotBeforeDuplicate);

  // Out-of-order delivery: a newer reply followed by an older one.
  await clearLog(incB);
  await incB.click("#add");
  await waitForCards(incA, 4);
  const secondReplies = repliesTo(await logOf(incB), "inc-a");
  const newest = secondReplies[secondReplies.length - 1];
  assert.ok(newest.reply.includes("fallback 0"), "the second change is incremental too");
  const secondChanges = newest.reply
    .split("\n")
    .filter((line) => line.startsWith("change "));
  assert.strictEqual(secondChanges.length, 1, "still one changed card per reply");
  const secondCarried = cardIds(await incB.textContent("#view")).filter((id) =>
    secondChanges[0].includes(id)
  );
  assert.strictEqual(secondCarried.length, 1, "only the newest card travels");
  assert.notStrictEqual(secondCarried[0], carried[0], "a new card, not the old one");
  const viewBeforeReorder = await incA.textContent("#view");
  await repost(incA, newest);
  await repost(incA, incremental);
  await pause(400);
  assert.strictEqual(await incA.textContent("#view"), viewBeforeReorder);
  assert.strictEqual(await incA.textContent("#view"), await incB.textContent("#view"));

  // History gap: a replica whose retained change log is gone (storage
  // cleared, or a future compaction) is answered with one full snapshot.
  // The fix for S1-4 persists the log, so the loss is simulated here by
  // deleting the stored history block before the reload.
  await incA.evaluate(() =>
    new Promise((resolve, reject) => {
      const writer = document.querySelector("#writer").textContent;
      const request = indexedDB.open("moonbit-crdt-web-" + writer);
      request.onerror = () => reject(request.error);
      request.onsuccess = () => {
        const tx = request.result.transaction("state", "readwrite");
        tx.objectStore("state").delete("history");
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
      };
    })
  );
  await incA.reload({ waitUntil: "load" });
  await incA.waitForFunction(() => document.querySelector("#writer").textContent === "inc-a");
  await incA.waitForFunction(() =>
    window.__syncLog.some(
      (message) => message.kind === "sync-reply" && message.reply.includes("fallback 1")
    )
  );
  const gapReply = repliesTo(await logOf(incA), "inc-b").pop();
  assert.ok(gapReply.reply.includes("snapshot "), "the gap fallback carries a full snapshot");
  await waitForCards(incB, 4);
  assert.strictEqual(await incA.textContent("#view"), await incB.textContent("#view"));

  // After the fallback the next change is contiguous again and travels
  // incrementally.
  await clearLog(incA);
  await incA.click("#add");
  await waitForCards(incB, 5);
  const resumed = repliesTo(await logOf(incA), "inc-b").pop();
  assert.ok(resumed.reply.includes("fallback 0"), "the change after a fallback is incremental");
  assert.ok(!resumed.reply.includes("snapshot "), "no second full snapshot");
  const resumedChanges = resumed.reply
    .split("\n")
    .filter((line) => line.startsWith("change "));
  assert.strictEqual(resumedChanges.length, 1, "one changed card travels after the fallback");
  assert.ok(resumedChanges[0].includes("inc-a@"), "the resumed change is the restarted card");
  assert.strictEqual(await incA.textContent("#view"), await incB.textContent("#view"));

  assert.deepStrictEqual(errors, [], `page errors: ${errors.join(" | ")}`);
  console.log("[ok] web smoke: isolated writers; atomic two-tab times; failed tx rolled back; offline add");
  console.log(
    "[ok] transport smoke: disconnect / restart / reconnect / duplicate sync / stale re-delivery converged"
  );
  console.log("[ok] trace smoke: browser download, CLI and Python reference agree");
  console.log("[ok] recovery smoke: browser download equals the fixed sample; preview records reason, dropped count and fields");
  console.log(
    "[ok] incremental smoke: incremental reply / duplicate / out-of-order / history-gap fallback / incremental again"
  );
  console.log(`     ids online : ${JSON.stringify(ids)}`);
  console.log(`     ids offline: ${JSON.stringify(offlineIds)}`);
  await browser.close();
})().catch((error) => {
  console.error(error);
  console.error(
    "repro: bash tools/build_web.sh && (python3 -m http.server 8765 --directory web &) && " +
      "NODE_PATH=<node_modules> node tools/web_smoke.cjs http://localhost:8765 <chrome>"
  );
  process.exit(1);
});
