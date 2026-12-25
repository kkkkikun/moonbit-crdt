// Browser smoke test for the SDK examples (S4-1 minimal, G04 compaction).
//
// Requires `playwright-core` and a locally installed Chrome/Edge.  Run it
// against a served `sdk/` directory (CI does the same with headless Chrome):
//
//   bash tools/build_sdk.sh
//   python3 -m http.server 8766 --directory sdk &
//   NODE_PATH=/path/to/node_modules node tools/sdk_smoke.cjs http://localhost:8766 "/path/to/chrome"
//
// Assertions:
//   * the module loads in a browser and the minimal example converges two
//     replicas with the expected concrete card data;
//   * no page errors (the bundle must be strict-mode clean);
//   * the raw functional API is present and works in the page too — including
//     `delete` under its documented name (the 0.2.0 bundle registered it as
//     `deleteCard` only, so `Session.deleteCard` threw) and the G04 names;
//   * the G04 compaction example page runs its whole flow in the browser:
//     refusal without a confirmation, reclamation with one, and an old
//     backup that recovers without resurrecting the deleted card; the same
//     call refuses when a device joined since a certification was shown
//     (G04-A: `certifyAndCompact`, a preview is never applied as shown);
//   * the same page runs G04-B's flow: writer names a plain object cannot
//     hold (`__proto__`, `constructor`, …) keep their key, and a sequence
//     number beyond `Number.MAX_SAFE_INTEGER` throws instead of rounding;
//   * the same page runs G04-C's flow: a writer at the largest Int64 clock
//     reads and exports but every write throws "clock exhausted" with the
//     stored state untouched, and a saved clock outside Int64 makes every
//     write throw "undecodable record".

const { chromium } = require("playwright-core");
const assert = require("assert");

const base = process.argv[2] || "http://localhost:8766";
const executablePath =
  process.argv[3] || "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe";

(async () => {
  const browser = await chromium.launch({ executablePath, headless: true });
  const page = await browser.newPage();
  const errors = [];
  page.on("pageerror", (error) => errors.push(String(error)));

  await page.goto(`${base}/examples/minimal.html`, { waitUntil: "load" });
  await page.waitForFunction(() =>
    document.querySelector("#out").textContent.startsWith("converged=")
  );
  const out = await page.textContent("#out");
  const lines = out.split("\n");
  assert.strictEqual(lines[0], "converged=true", `browser example must converge: ${out}`);
  assert.strictEqual(lines[1], "cards=1");
  assert.strictEqual(
    lines[2],
    "todo\talice@1\tSeen in the browser\t",
    `unexpected board: ${lines[2]}`
  );
  assert.deepStrictEqual(errors, [], `page errors: ${errors.join(" | ")}`);

  // The raw functional API is exposed on globalThis too.
  const rawOk = await page.evaluate(() => {
    const sdk = globalThis.moonbitCrdtSDK;
    const record = sdk.newSession("sdk-smoke", "smoke-writer");
    const envelope = sdk.create(record, "", "", "Raw API card", "todo");
    const line = envelope.split("\n")[1];
    const view = sdk.render(record);
    // Split the mutation envelope the way the wrapper does.
    const lines = envelope.split("\n");
    const at = lines.indexOf("record");
    const progress = lines.filter((l) => l.startsWith("progress ")).join("\n");
    const history = (lines.find((l) => l.startsWith("history ")) || "").slice("history ".length);
    const next = lines.slice(at + 1).join("\n");
    const deleted = sdk.delete(next, progress + "\n", history, "smoke-writer@1");
    const dLines = deleted.split("\n");
    const dAt = dLines.indexOf("record");
    return {
      line,
      view,
      deleteType: typeof sdk.delete,
      deleteFirst: dLines[0],
      afterDelete: sdk.render(dLines.slice(dAt + 1).join("\n")),
      names: [
        "snapshotV2", "diagnostics", "compactionCandidate", "deviceReport",
        "certify", "certifyAndCompact", "compact", "trimHistory", "importSnapshot",
        "syncAnswerFor", "syncApplyReport",
      ].map((name) => `${name}:${typeof sdk[name]}`),
    };
  });
  assert.strictEqual(rawOk.line, "card smoke-writer@1", `raw create: ${rawOk.line}`);
  assert.strictEqual(rawOk.view, "", "newSession record must render empty");
  assert.strictEqual(rawOk.deleteType, "function", "raw.delete must exist under its documented name");
  assert.strictEqual(rawOk.deleteFirst, "ok", `raw delete: ${rawOk.deleteFirst}`);
  assert.strictEqual(rawOk.afterDelete, "", "the card must be gone after raw delete");
  assert.deepStrictEqual(
    rawOk.names.filter((entry) => !entry.endsWith(":function")),
    [],
    `G04 raw functions missing: ${rawOk.names.join(" ")}`,
  );
  assert.deepStrictEqual(errors, [], `page errors: ${errors.join(" | ")}`);

  // G04: the certified-compaction flow, unchanged, inside a browser page —
  // followed on the same page by G04-B's flow (see below).
  const compact = await browser.newPage();
  const compactErrors = [];
  compact.on("pageerror", (error) => compactErrors.push(String(error)));
  await compact.goto(`${base}/examples/compact.html`, { waitUntil: "load" });
  await compact.waitForFunction(() =>
    !document.querySelector("#out").textContent.startsWith("running")
  );
  const compactOut = await compact.textContent("#out");
  assert.deepStrictEqual(compactErrors, [], `page errors: ${compactErrors.join(" | ")}`);
  assert.ok(
    compactOut.includes(
      "old backup recovers without resurrecting the deleted card",
    ),
    `compaction example must finish: ${compactOut}`,
  );
  assert.ok(compactOut.includes("tombstones=0"), `stale confirmation keeps the tombstone: ${compactOut}`);
  assert.ok(compactOut.includes("tombstones=1"), `complete confirmation reclaims: ${compactOut}`);
  assert.ok(compactOut.includes("regressed=true dropped=1"), `dropped-edit diagnostic: ${compactOut}`);

  // G04-A: certify and compact in one call.  A preview is never applied as
  // shown — a device that joined since makes the same call refuse.
  assert.ok(
    compactOut.includes(
      "stale preview: refused (no confirmation from writer sam: the confirmed writer set is not closed)",
    ),
    `a device that joined since the preview must be refused: ${compactOut}`,
  );
  assert.ok(
    compactOut.includes(
      "certify and compact in one call: a preview is never applied as shown — a device that joined since makes the same call refuse and change nothing",
    ),
    `certify-and-compact flow must finish: ${compactOut}`,
  );

  // G04-B: the same page runs the writer names a plain object cannot hold
  // and the sequence numbers at the edge of a JS Number.
  assert.ok(
    compactOut.includes(
      "special names and number boundaries: every writer keeps its key, object and text agree, nothing is rounded silently",
    ),
    `special-names flow must finish: ${compactOut}`,
  );
  assert.ok(compactOut.includes("__proto__, constructor, toString, hasOwnProperty"), `writer names: ${compactOut}`);
  assert.ok(compactOut.includes("9007199254740992 and above throw instead of rounding"), `number boundary: ${compactOut}`);

  // G04-C: the same page runs the clock boundaries — the page ends with
  // that flow's line, so a failure anywhere before it cannot pass.
  assert.ok(
    compactOut.trimEnd().endsWith(
      "clock boundaries: a writer out of numbers refuses by name and keeps its state; a clock outside Int64 is not a clock",
    ),
    `clock-boundary flow must finish: ${compactOut}`,
  );
  assert.ok(
    compactOut.includes('every own write throws "clock exhausted"'),
    `the largest clock must refuse writes by name: ${compactOut}`,
  );
  assert.ok(
    compactOut.includes('every write throws "undecodable record"'),
    `a clock outside Int64 must be refused: ${compactOut}`,
  );

  await browser.close();
  console.log("[ok] sdk browser smoke: example page converges, no page errors, raw API works");
  console.log(`     board: ${lines[2]}`);
  console.log("[ok] sdk compaction smoke: browser example refuses, reclaims and recovers the old backup");
  for (const line of compactOut.trimEnd().split("\n")) console.log(`     ${line}`);
})().catch((error) => {
  console.error(error);
  console.error(
    "repro: bash tools/build_sdk.sh && (python3 -m http.server 8766 --directory sdk &) && " +
      "NODE_PATH=<node_modules> node tools/sdk_smoke.cjs http://localhost:8766 <chrome>"
  );
  process.exit(1);
});
