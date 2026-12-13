// Browser smoke test for the S4-1 SDK minimal example.
//
// Requires `playwright-core` and a locally installed Chrome/Edge.  It is not
// part of CI (CI has no browser); run it against a served `sdk/` directory:
//
//   bash tools/build_sdk.sh
//   python3 -m http.server 8766 --directory sdk &
//   NODE_PATH=/path/to/node_modules node tools/sdk_smoke.cjs http://localhost:8766 "/path/to/chrome"
//
// Assertions:
//   * the module loads in a browser and the example page converges two
//     replicas with the expected concrete card data;
//   * no page errors (the bundle must be strict-mode clean);
//   * the raw functional API is present and works in the page too.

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
    return { line, view };
  });
  assert.strictEqual(rawOk.line, "card smoke-writer@1", `raw create: ${rawOk.line}`);
  assert.strictEqual(rawOk.view, "", "newSession record must render empty");

  await browser.close();
  console.log("[ok] sdk browser smoke: example page converges, no page errors, raw API works");
  console.log(`     board: ${lines[2]}`);
})().catch((error) => {
  console.error(error);
  console.error(
    "repro: bash tools/build_sdk.sh && (python3 -m http.server 8766 --directory sdk &) && " +
      "NODE_PATH=<node_modules> node tools/sdk_smoke.cjs http://localhost:8766 <chrome>"
  );
  process.exit(1);
});
