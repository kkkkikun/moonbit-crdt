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
//     is incremental again;
//   * certified compaction (G04, `?compact=1`): a roster without one device or
//     with an unknown / v1 adapter is refused and changes nothing, a stale
//     report keeps the tombstone, a complete one reclaims it, a requester
//     that announced v2 gets v2 replies while an unknown one gets v1, and an
//     old backup restored on a new device resets through one full snapshot —
//     the edit on the deleted card is dropped and counted, edits on live
//     cards survive, and the next exchange is incremental again;
//   * G04-A: Certify is a preview.  A device that joins the room after the
//     preview, or a report removed from the roster since, makes Compact and
//     Trim refuse on the state and roster as they are at the click — the
//     barrier shown is never applied as shown, and a refusal leaves every
//     stored byte untouched;
//   * G04-C: a stored record whose clock is the largest Int64 still reads
//     after a restart and refuses every write by name ("not saved: error
//     clock exhausted: …"), and a stored record whose clock is beyond Int64
//     does not decode: the page says so, and a click on Add leaves the
//     record byte for byte as it was — it is never replaced by a fresh board.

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

  // G04: certified compaction in the browser host (the panel is opt-in with
  // `?compact=1`).  Devices A and B share a board; A deletes a card; the
  // operator certifies with pasted device reports and reclaims the tombstone
  // only when every device confirmed through a verified v2 adapter.  Device
  // D restores the old snapshot, edits the deleted card offline and
  // reconnects: one full snapshot, the edit on the deleted card is dropped
  // and counted, the edits on live cards survive, and the next exchange is
  // incremental again.  Posted messages are recorded, so the reply versions a
  // v2 peer and an unknown ("legacy") requester get are checked on the wire.
  const ctxK = await browser.newContext();
  const kA = await ctxK.newPage();
  const kB = await ctxK.newPage();
  const kD = await ctxK.newPage();
  watch(kA);
  watch(kB);
  watch(kD);
  for (const page of [kA, kB, kD]) await page.addInitScript(recordMessages);
  await kA.goto(`${base}/?writer=k-a&sync=1&compact=1`, { waitUntil: "load" });
  await kB.goto(`${base}/?writer=k-b&sync=1&compact=1`, { waitUntil: "load" });
  await kA.waitForFunction(() => document.querySelector("#writer").textContent === "k-a");
  await kB.waitForFunction(() => document.querySelector("#writer").textContent === "k-b");
  await kA.waitForFunction(() => !document.getElementById("compact-panel").hidden);
  // Without the switch the page is exactly the 0.2.0 one.
  const plain = await ctxK.newPage();
  watch(plain);
  await plain.goto(`${base}/?writer=k-plain`, { waitUntil: "load" });
  await plain.waitForFunction(() => document.querySelector("#writer").textContent === "k-plain");
  assert.strictEqual(
    await plain.evaluate(() => document.getElementById("compact-panel").hidden),
    true,
    "without ?compact=1 the panel stays hidden"
  );
  await plain.close();

  const textOf = (page, selector) => page.textContent(selector);
  const waitText = (page, selector, needle) =>
    page.waitForFunction(
      ([s, n]) => (document.querySelector(s) || { textContent: "" }).textContent.includes(n),
      [selector, needle]
    );
  const waitSaved = (page) =>
    page.waitForFunction(() =>
      document.querySelector("#status").textContent.startsWith("saved locally")
    );
  const clearText = (page, selector) =>
    page.evaluate((s) => { document.querySelector(s).textContent = ""; }, selector);
  const snapshotV2Of = (page) =>
    page.evaluate(() => {
      const writer = document.querySelector("#writer").textContent;
      return new Promise((resolve, reject) => {
        const request = indexedDB.open("moonbit-crdt-web-" + writer);
        request.onerror = () => reject(request.error);
        request.onsuccess = () => {
          const db = request.result;
          const get = db.transaction("state", "readonly").objectStore("state").get("record");
          get.onerror = () => reject(get.error);
          get.onsuccess = () =>
            resolve(globalThis.moonSnapshotV2(get.result || "", writer));
        };
      });
    });
  // A device report as the operator copies it: every line ends with "\n".
  const reportOf = async (page) => {
    await clearText(page, "#device-report-out");
    await page.click("#device-report");
    await waitText(page, "#device-report-out", "member ");
    return (await textOf(page, "#device-report-out")).trimEnd() + "\n";
  };
  const certifyWith = async (page, roster) => {
    await page.fill("#roster", roster);
    await clearText(page, "#certify-result");
    await page.click("#certify");
    await waitText(page, "#certify-result", "e");
    return (await textOf(page, "#certify-result")).trim();
  };
  const diagOf = (page) => textOf(page, "#diagnostics");

  // A shared board with one card; its snapshot is the old backup; A deletes.
  await kA.click("#add"); // k-a@1
  await waitSaved(kA);
  await waitForCards(kA, 1);
  await waitForCards(kB, 1);
  const backup = await snapshotV2Of(kA);
  assert.ok(backup.includes("card k-a@1"), "the backup still shows the card");
  await clearText(kA, "#diagnostics");
  await kA.click("#delete-first"); // k-a@2, a tombstone
  await waitSaved(kA);
  await waitText(kA, "#diagnostics", "tombstones 1");
  assert.strictEqual(await textOf(kA, "#view"), "", "the deleted card is hidden on A");
  const reportB0 = await reportOf(kB);
  assert.ok(reportB0.includes("progress k-a 2"), `B must have applied the delete: ${reportB0}`);
  assert.strictEqual(await textOf(kB, "#view"), "", "the deleted card is hidden on B");
  const reportA0 = await reportOf(kA);
  assert.ok(reportA0.startsWith("member k-a v2\n"), `A's report names its writer: ${reportA0}`);
  const beforeCertify = await snapshotV2Of(kA);
  assert.ok(beforeCertify.includes("del k-a@1 k-a 2"), "the tombstone names its writer");

  // 2. A missing confirmation is refused and nothing changes.
  const missing = await certifyWith(kA, reportA0);
  assert.strictEqual(
    missing,
    "refused no confirmation from writer k-b: the confirmed writer set is not closed",
    "a roster without B is refused and names B"
  );
  assert.ok(await kA.isDisabled("#compact"), "compact stays disabled after a refusal");

  // 3. An unknown or v1 adapter is refused — for that exact reason.
  const unknown = await certifyWith(
    kA, reportA0 + reportB0.replace("member k-b v2", "member k-b unknown")
  );
  assert.strictEqual(unknown, "refused adapter capability unknown for member k-b");
  const legacy = await certifyWith(
    kA, reportA0 + reportB0.replace("member k-b v2", "member k-b v1")
  );
  assert.strictEqual(
    legacy,
    "refused member k-b runs a v1 adapter that cannot apply compaction barriers"
  );
  // A label that is not one of the three is never read as "capable".
  const typo = await certifyWith(kA, reportA0 + reportB0.replace("member k-b v2", "member k-b maybe"));
  assert.ok(
    typo.startsWith("refused invalid roster:"),
    `a typo is an invalid roster, not a confirmation: ${typo}`
  );
  assert.ok(await kA.isDisabled("#compact"), "compact stays disabled after a typo");
  // Pasting reports without the newline between them still reads correctly.
  const glued = await certifyWith(kA, (reportA0 + reportB0).replace("\nmember k-b", "member k-b"));
  assert.ok(
    glued.startsWith("authorized") && glued.includes("barrier k-a 2"),
    `reports glued together are still two reports: ${glued}`
  );
  await clearText(kA, "#certify-result");
  await kA.fill("#roster", "");
  await kA.click("#certify");
  await waitText(kA, "#certify-result", "refused");
  assert.ok(await kA.isDisabled("#compact"), "an empty roster is refused");
  assert.strictEqual(await snapshotV2Of(kA), beforeCertify, "refusals keep every byte");
  assert.ok((await diagOf(kA)).includes("tombstones 1"), "the tombstone stays");

  // A stale report authorizes a lower barrier; the delete is outside it.
  const stale = await certifyWith(
    kA, reportA0 + reportB0.replace("progress k-a 2", "progress k-a 1")
  );
  assert.ok(
    stale.startsWith("authorized") && stale.includes("barrier k-a 1"),
    `a stale report lowers the barrier: ${stale}`
  );
  await clearText(kA, "#compact-report");
  await kA.click("#compact");
  await waitText(kA, "#compact-report", "compact:");
  assert.ok(
    (await textOf(kA, "#compact-report")).includes("tombstones=0"),
    "a delete outside the barrier is not reclaimed"
  );
  await waitText(kA, "#diagnostics", "barrier k-a 1");
  assert.ok((await diagOf(kA)).includes("tombstones 1"), "the tombstone is still there");
  assert.ok(await kA.isDisabled("#compact"), "a used certification cannot be reused");

  // G04-A: the barrier Compact applies is certified at the click, never the
  // one Certify showed.  The operator previews a complete certification;
  // before Compact is clicked a third device joins the board, writes a card
  // of its own and deletes it, and A has learned its writer.  The previewed
  // barrier covers the delete and knows nothing about k-e: applied as shown
  // it would reclaim the tombstone while k-e confirmed nothing.  Compact
  // certifies again on the stored state as it is and refuses; every stored
  // byte stays as it was.
  const shownComplete = await certifyWith(
    kA, (await reportOf(kA)) + (await reportOf(kB))
  );
  assert.ok(
    shownComplete.startsWith("authorized") && shownComplete.includes("barrier k-a 2"),
    `the roster as it was previews the delete: ${shownComplete}`
  );
  assert.ok(shownComplete.includes("preview only"), "the panel says the barrier is a preview");
  assert.ok(!(await kA.isDisabled("#compact")), "compact is enabled after an authorized preview");
  // `progress <writer> <n>` as the device reports it, or null.
  const progressOf = (text, writer) => {
    const match = new RegExp(`^progress ${writer} (\\d+)$`, "m").exec(text);
    return match ? Number(match[1]) : null;
  };
  const kE = await ctxK.newPage();
  watch(kE);
  await kE.addInitScript(recordMessages);
  await kE.goto(`${base}/?writer=k-e&sync=1&compact=1`, { waitUntil: "load" });
  await kE.waitForFunction(() => document.querySelector("#writer").textContent === "k-e");
  await waitForCards(kE, 0);
  // E's first sync is done before it writes, so every id below is fixed:
  // E's clock is 2 (A's), its card is k-e@3 and its delete k-e@4.
  await waitText(kE, "#diagnostics", "progress k-a ");
  await kE.click("#add"); // k-e@3, kE's own card
  await waitSaved(kE);
  await waitForCards(kA, 1);
  await kE.click("#delete-first"); // k-e@4: a tombstone of its own
  await waitSaved(kE);
  await waitForCards(kA, 0);
  await waitForCards(kB, 0);
  // A learned kE as a writer; B confirms kE's writer once it pulled from kE.
  await waitText(kA, "#diagnostics", "progress k-e ");
  await kB.click("#sync");
  await waitText(kB, "#diagnostics", "progress k-e ");
  const eSeen = progressOf(await diagOf(kA), "k-e");
  const reportE = await reportOf(kE);
  const reportB = await reportOf(kB);
  assert.ok(eSeen >= 1, `A learned k-e as a writer: ${await diagOf(kA)}`);
  assert.ok(reportE.startsWith("member k-e v2\n"), `E's report names its writer: ${reportE}`);
  assert.strictEqual(progressOf(reportB, "k-e"), eSeen, "B's report confirms E's writer as far as A saw it");
  await kE.close();
  await waitText(kA, "#diagnostics", "tombstones 2");
  const beforeStaleClick = await snapshotV2Of(kA);
  await clearText(kA, "#compact-report");
  await kA.click("#compact");
  await waitText(kA, "#compact-report", "compact refused:");
  assert.strictEqual(
    (await textOf(kA, "#compact-report")).trim(),
    "compact refused: no confirmation from writer k-e: the confirmed writer set is not closed" +
      " (stored state unchanged)",
    "the roster as shown is certified again on the state as it is"
  );
  assert.strictEqual(await snapshotV2Of(kA), beforeStaleClick, "a refused compaction keeps every stored byte");
  assert.ok((await diagOf(kA)).includes("tombstones 2"), "both tombstones stay");
  assert.ok(await kA.isDisabled("#compact"), "a refused preview is spent");

  // The roster is read again at the click as well: preview the complete
  // three-device roster, then drop E's report from the textarea.  Compact
  // and Trim both refuse on the roster as it reads then.
  const rosterThree = (await reportOf(kA)) + reportB + reportE;
  const shownThree = await certifyWith(kA, rosterThree);
  assert.ok(
    shownThree.startsWith("authorized") && shownThree.includes("barrier k-a 2") &&
      shownThree.includes(`barrier k-e ${eSeen}`),
    `every device's report covers both deletes: ${shownThree}`
  );
  await kA.fill("#roster", rosterThree.replace(reportE, ""));
  await clearText(kA, "#compact-report");
  await kA.click("#compact");
  await waitText(kA, "#compact-report", "compact refused:");
  assert.ok(
    (await textOf(kA, "#compact-report")).includes("no confirmation from writer k-e"),
    `a report removed since the preview is refused: ${await textOf(kA, "#compact-report")}`
  );
  await kA.fill("#roster", rosterThree.replace(reportE, ""));
  await clearText(kA, "#compact-report");
  await kA.click("#trim");
  await waitText(kA, "#compact-report", "trim refused:");
  assert.ok(
    (await textOf(kA, "#compact-report")).includes("no confirmation from writer k-e"),
    `trim certifies again too: ${await textOf(kA, "#compact-report")}`
  );
  assert.strictEqual(await snapshotV2Of(kA), beforeStaleClick, "the refusals changed no stored byte");
  assert.ok((await diagOf(kA)).includes("tombstones 2"), "both tombstones still stay");

  // 1. Every device confirmed through a verified v2 adapter: reclaimed —
  // under the barrier certified at the click, which now names k-e too.
  const complete = await certifyWith(kA, rosterThree);
  assert.ok(
    complete.startsWith("authorized") && complete.includes("barrier k-a 2"),
    `the complete roster covers the delete: ${complete}`
  );
  const barrierShown = complete
    .split("\n")
    .filter((line) => line.startsWith("barrier "))
    .map((line) => line.slice("barrier ".length))
    .join(", ");
  assert.ok(barrierShown.includes(`k-e ${eSeen}`), `the certified barrier names the device that joined: ${barrierShown}`);
  await clearText(kA, "#compact-report");
  await kA.click("#compact");
  await waitText(kA, "#compact-report", "compact:");
  const compactLine = (await textOf(kA, "#compact-report")).trim();
  assert.ok(
    compactLine.startsWith("compact: tombstones=2 log_entries=") && compactLine.endsWith(`(barrier ${barrierShown})`),
    `both tombstones go, under the barrier certified at the click: ${compactLine}`
  );
  await waitText(kA, "#diagnostics", "tombstones 0");
  const afterCompact = await snapshotV2Of(kA);
  assert.ok(
    !afterCompact.includes("del k-a@1") && afterCompact.includes("compact k-a 2"),
    "the stored snapshot carries the barrier, not the tombstone"
  );
  assert.ok(
    !afterCompact.includes("del k-e@") && afterCompact.includes(`compact k-e ${eSeen}`),
    "the joined device's tombstone is gone under its own barrier entry"
  );
  // Trim now certifies the complete roster and finds nothing left to drop:
  // the compaction already trimmed the log to the same floor.
  await clearText(kA, "#compact-report");
  await kA.click("#trim");
  await waitText(kA, "#compact-report", "trim to ");
  assert.ok(
    (await textOf(kA, "#compact-report")).includes("trim to k-a@2: log_entries=0 tombstones=0"),
    `trim uses the floor certified at its own click: ${await textOf(kA, "#compact-report")}`
  );

  // On the wire: a v2 peer gets v2 replies, a requester that never announced
  // its capability gets the v1 reply.  The announcement is sent once per
  // connection, before the first request — never per request (the relay
  // limits a connection to 20 frames per second).
  const kBBootLog = await logOf(kB);
  assert.ok(
    kBBootLog.length >= 2 &&
      kBBootLog[0].kind === "hello" && kBBootLog[0].proto === 2 && kBBootLog[0].from === "k-b" &&
      kBBootLog[1].kind === "sync-request",
    `B announces its capability once, before its first request: ${JSON.stringify(kBBootLog.slice(0, 3).map((m) => m.kind))}`
  );
  assert.strictEqual(
    kBBootLog.filter((message) => message.kind === "hello").length,
    1,
    "the announcement is not repeated with later requests"
  );
  await clearLog(kA);
  await clearLog(kB);
  await kB.click("#sync");
  await pause(600);
  const kALog = await logOf(kA);
  assert.ok(
    !kALog.some((message) => message.kind === "hello") &&
      !(await logOf(kB)).some((message) => message.kind === "hello"),
    "a plain sync sends no announcement"
  );
  const toB = kALog.filter((message) => message.kind === "sync-reply" && message.to === "k-b");
  assert.ok(toB.length > 0, "A answers B");
  assert.ok(
    toB[toB.length - 1].reply.startsWith("moonboard-sync-reply-v2\n"),
    "a peer that announced v2 gets the v2 reply"
  );
  await clearLog(kA);
  await kB.evaluate(() => {
    new BroadcastChannel("moonbit-crdt-transport-v1").postMessage({
      kind: "sync-request",
      from: "legacy-x",
      request: "moonboard-sync-request-v1\ndoc web-board\nhave k-a 2\nend\n",
    });
  });
  await pause(600);
  const toLegacy = (await logOf(kA)).filter(
    (message) => message.kind === "sync-reply" && message.to === "legacy-x"
  );
  assert.ok(toLegacy.length > 0, "A answers the legacy requester");
  for (const message of toLegacy) {
    assert.ok(
      message.reply.startsWith("moonboard-sync-reply-v1\n") && !message.reply.includes("compact "),
      `an unknown requester gets the v1 reply: ${message.reply.split("\n")[0]}`
    );
  }

  // A keeps working on a live card while the backup device is away.  A has
  // seen k-e@4, so its next operations are k-a@5 and k-a@6.
  await kA.click("#add"); // k-a@5
  await waitSaved(kA);
  await kA.click("#move"); // k-a@6, to doing
  await waitSaved(kA);
  await waitText(kB, "#view", "doing\tk-a@5\tCard 1\t");
  assert.strictEqual(
    await textOf(kA, "#view"),
    "doing\tk-a@5\tCard 1\t",
    "A shows the live card in its new column"
  );

  // 6/7/9. The old backup on a new device (no transport yet), edited offline.
  await kD.goto(`${base}/?writer=k-d&compact=1`, { waitUntil: "load" });
  await kD.waitForFunction(() => document.querySelector("#writer").textContent === "k-d");
  await kD.fill("#backup-text", backup);
  await kD.click("#import-backup");
  await waitText(kD, "#compact-report", "import: merged");
  await waitForCards(kD, 1);
  assert.strictEqual(await textOf(kD, "#view"), "todo\tk-a@1\tCard 1\t", "the backup shows the deleted card");
  assert.notStrictEqual(await textOf(kD, "#writer"), await textOf(kA, "#writer"));
  await kD.click("#rename"); // k-d@2: an edit on the deleted card
  await waitSaved(kD);
  await kD.click("#add"); // k-d@3
  await waitSaved(kD);
  await waitForCards(kD, 2);
  assert.ok((await textOf(kD, "#view")).includes("Renamed"), "D edited the deleted card offline");
  assert.ok((await textOf(kD, "#view")).includes("Card 2"), "D added a live card offline");

  // 4/5/8. D reconnects: one full snapshot, a reset, a counted dropped edit.
  await kB.close();
  await clearLog(kA);
  await kD.goto(`${base}/?writer=k-d&sync=1&compact=1`, { waitUntil: "load" });
  await waitText(kD, "#sync-report", "fallback=1 regressed=1 dropped=1");
  assert.strictEqual(await textOf(kD, "#writer"), "k-d", "the restarted device keeps its identity");
  const recoveredView = "doing\tk-a@5\tCard 1\t\ntodo\tk-d@3\tCard 2\t";
  await kD.waitForFunction(
    (expected) => document.querySelector("#view").textContent === expected,
    recoveredView
  );
  await kA.waitForFunction(
    (expected) => document.querySelector("#view").textContent === expected,
    recoveredView
  );
  assert.ok(!(await textOf(kD, "#view")).includes("k-a@1"), "the deleted card did not come back on D");
  assert.ok(!(await textOf(kD, "#view")).includes("Renamed"), "the edit on the deleted card is gone");
  assert.ok((await textOf(kD, "#sync-report")).includes("dropped=1 total=1"), "the diagnostic is readable");

  // Back to incremental: D writes and A receives one per-card change.
  await clearLog(kA);
  await kD.click("#add"); // k-d@7: D's clock is A's, 6, after the reset
  await waitSaved(kD);
  await waitForCards(kA, 3);
  await waitForCards(kD, 3);
  const afterRecovery = repliesTo(await logOf(kD), "k-a");
  const incrementalK = afterRecovery[afterRecovery.length - 1];
  assert.ok(
    incrementalK.reply.includes("fallback 0") && !incrementalK.reply.includes("snapshot "),
    "the exchange after the reset is incremental"
  );
  assert.strictEqual(
    (incrementalK.reply.match(/^change /gm) || []).length,
    1,
    "one changed card travels after the reset"
  );
  assert.ok(incrementalK.reply.includes("k-d@7"), "the new device writes under its own identity");
  const finalK = "doing\tk-a@5\tCard 1\t\ntodo\tk-d@3\tCard 2\t\ntodo\tk-d@7\tCard 3\t";
  assert.strictEqual(await textOf(kA, "#view"), finalK, "A's board after recovery");
  assert.strictEqual(await textOf(kD, "#view"), finalK, "D's board after recovery");
  assert.deepStrictEqual(
    cardIds(finalK).map((id) => id.split("@")[0]),
    ["k-a", "k-d", "k-d"],
    "each card carries its writer's identity"
  );

  // G04-C: a stored record the engine cannot read is never written over, and
  // a writer that has run out of numbers says so.  Both records are seeded
  // straight into IndexedDB for a dedicated device — where a damaged file or
  // an edited backup would sit — by replacing the clock line of a record the
  // host itself wrote.
  const ctxG = await browser.newContext();
  const recordOf = (page) =>
    page.evaluate(
      () =>
        new Promise((resolve, reject) => {
          const writer = document.querySelector("#writer").textContent;
          const request = indexedDB.open("moonbit-crdt-web-" + writer);
          request.onerror = () => reject(request.error);
          request.onsuccess = () => {
            const get = request.result
              .transaction("state", "readonly")
              .objectStore("state")
              .get("record");
            get.onerror = () => reject(get.error);
            get.onsuccess = () => resolve(get.result || "");
          };
        })
    );
  const storeRecord = (page, record) =>
    page.evaluate(
      (text) =>
        new Promise((resolve, reject) => {
          const writer = document.querySelector("#writer").textContent;
          const request = indexedDB.open("moonbit-crdt-web-" + writer);
          request.onerror = () => reject(request.error);
          request.onsuccess = () => {
            const tx = request.result.transaction("state", "readwrite");
            tx.objectStore("state").put(text, "record");
            tx.oncomplete = () => resolve();
            tx.onerror = () => reject(tx.error);
          };
        }),
      record
    );
  const atClock = (record, clock) => record.replace(/^clock \d+$/m, "clock " + clock);
  const exhausted =
    "not saved: error clock exhausted: the logical clock is at the largest Int64 and this writer has no later time";
  const spentView = "todo\tg04c-spent@1\tCard 1\t";

  // A writer at the largest Int64 clock: the board still reads, and every
  // own write is refused by name with the stored record untouched.
  const spent = await ctxG.newPage();
  watch(spent);
  await spent.goto(`${base}/?writer=g04c-spent`, { waitUntil: "load" });
  await spent.waitForFunction(() => document.querySelector("#writer").textContent === "g04c-spent");
  await spent.click("#add");
  await waitSaved(spent);
  const written = await recordOf(spent);
  const spentRecord = atClock(written, "9223372036854775807");
  assert.notStrictEqual(spentRecord, written, "the clock line was found and replaced");
  await storeRecord(spent, spentRecord);
  await spent.reload({ waitUntil: "load" });
  await waitSaved(spent);
  assert.strictEqual(
    await textOf(spent, "#status"),
    "saved locally (writer g04c-spent, clock 9223372036854775807)",
    "the largest clock is a legal state: the board reads after a restart"
  );
  assert.strictEqual(await textOf(spent, "#view"), spentView, "the saved card is still there");
  for (const selector of ["#add", "#rename", "#move"]) {
    await clearText(spent, "#status");
    await spent.click(selector);
    await spent.waitForFunction(() => document.querySelector("#status").textContent.startsWith("not saved: "));
    assert.strictEqual(await textOf(spent, "#status"), exhausted, `${selector} must be refused by name`);
    assert.strictEqual(await recordOf(spent), spentRecord, `${selector} refused leaves the stored record as it was`);
    assert.strictEqual(await textOf(spent, "#view"), spentView, `${selector} refused changes nothing on the board`);
    assert.strictEqual(await textOf(spent, "#writer"), "g04c-spent", `${selector} refused does not change the identity`);
  }
  await spent.reload({ waitUntil: "load" });
  await waitSaved(spent);
  assert.strictEqual(await textOf(spent, "#view"), spentView, "after another restart the board is the same");

  // A stored record whose clock is beyond Int64 — which the old parser read
  // with wrap-around — does not decode.  The page says so instead of showing
  // an empty board as saved, and Add is refused with every byte kept.
  const broken = await ctxG.newPage();
  watch(broken);
  await broken.goto(`${base}/?writer=g04c-broken`, { waitUntil: "load" });
  await broken.waitForFunction(() => document.querySelector("#writer").textContent === "g04c-broken");
  await broken.click("#add");
  await waitSaved(broken);
  const brokenRecord = atClock(await recordOf(broken), "9223372036854775808");
  await storeRecord(broken, brokenRecord);
  await broken.reload({ waitUntil: "load" });
  await broken.waitForFunction(() =>
    document.querySelector("#status").textContent.includes("the stored record cannot be read")
  );
  const unreadable = await textOf(broken, "#status");
  assert.ok(unreadable.includes("undecodable record"), `the page says what is wrong: ${unreadable}`);
  assert.ok(!unreadable.includes("saved locally"), `an unreadable record is not shown as saved: ${unreadable}`);
  assert.strictEqual(await textOf(broken, "#view"), "", "no card is shown for an unreadable record");
  assert.strictEqual(await textOf(broken, "#writer"), "g04c-broken", "the device keeps its identity");
  await clearText(broken, "#status");
  await broken.click("#add");
  await broken.waitForFunction(() => document.querySelector("#status").textContent.startsWith("not saved: "));
  const refused = await textOf(broken, "#status");
  assert.ok(
    refused.startsWith("not saved: error undecodable record ("),
    `Add must be refused by name: ${refused}`
  );
  assert.strictEqual(await recordOf(broken), brokenRecord, "the unreadable record was not written over");
  assert.strictEqual(await textOf(broken, "#view"), "", "no card was added over it");
  await broken.reload({ waitUntil: "load" });
  await broken.waitForFunction(() =>
    document.querySelector("#status").textContent.includes("the stored record cannot be read")
  );
  assert.strictEqual(await recordOf(broken), brokenRecord, "after a restart the record is still as it was");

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
  console.log(
    "[ok] certify smoke: refusal without a confirmation / v1 reply for unknown requesters / stale vs complete certification / a device that joined since the preview makes Compact and Trim refuse without changing a stored byte / old backup resets once without resurrecting the deleted card / incremental again"
  );
  console.log(
    "[ok] integer smoke: the largest clock reads after a restart and refuses Add, Rename and Move by name; a stored clock beyond Int64 is reported and never written over"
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
