// Writer names that collide with `Object.prototype`, and sequence numbers at
// the edge of what a JS Number carries exactly (G04-B).
//
// Shared by the Node example (`compact.mjs`) and the browser example
// (`compact.html`), like `compact_flow.js`.  Two rules of the SDK are pinned
// down here with concrete values:
//
// * every writer-keyed value the SDK returns (`progress`, `barrier`) is an
//   object **without a prototype**, so `__proto__`, `constructor`,
//   `toString` and `hasOwnProperty` are ordinary keys and a missing writer
//   reads as `undefined`, never as an inherited function;
// * a sequence number the engine printed becomes a JS Number only while it is
//   a safe integer.  Beyond `Number.MAX_SAFE_INTEGER` the wrapper throws
//   instead of rounding; the raw text API keeps every digit, and a value that
//   large goes in as a `bigint` or a digit string.

/** Names a plain object cannot carry as keys without losing or shadowing them. */
export const SPECIAL_WRITERS = [
  "__proto__",
  "constructor",
  "toString",
  "hasOwnProperty",
  "小林-①",
  "Ünïcödé-.writer",
];

/** The properties every plain object inherits. */
const INHERITED = [
  "__proto__",
  "constructor",
  "toString",
  "toLocaleString",
  "valueOf",
  "hasOwnProperty",
  "isPrototypeOf",
  "propertyIsEnumerable",
  "__defineGetter__",
];

/** Own entries of a writer-keyed value, sorted, as `[writer, seq]` pairs. */
function entries(value) {
  return Object.keys(value).sort().map((writer) => [writer, value[writer]]);
}

/** Runs `action`, which must throw; returns the error. */
function throws(action, what) {
  try {
    action();
  } catch (error) {
    return error;
  }
  throw new Error(`expected ${what} to throw`);
}

/** Both sides pull once. */
function pair(a, b) {
  a.applySync(b.answerSync(a.syncRequest()));
  b.applySync(a.answerSync(b.syncRequest()));
}

/** Device reports as the roster text the raw `certify` reads. */
function rosterText(members) {
  return members
    .map((member) => `member ${member.writer} ${member.capability}\n${member.progress}`)
    .join("");
}

/**
 * Runs the flow.  `raw` is the SDK's text API (`index.js` exports it as
 * `raw`).  Returns the lines to print.
 */
export function runSpecialNamesExample(Session, raw, check, equal) {
  const out = [];
  const log = (line) => out.push(line);

  // --- a writer may be called anything a plain object cannot hold ------------
  for (const writer of SPECIAL_WRITERS) {
    const device = new Session("sdk-names", writer);
    const peer = new Session("sdk-names", "peer");
    const card = device.createCard("card", "todo");
    equal(card, `${writer}@1`, "the card id carries the writer's own name");
    pair(device, peer);
    device.deleteCard(card);
    pair(device, peer);
    const stored = JSON.parse(JSON.stringify(device.toJSON()));
    equal(device.diagnostics().tombstones, 1, "one tombstone before the certification");

    const certified = device.certifyCompaction([
      { writer: "peer", capability: "v2", progress: peer.toJSON().progress },
    ]);
    check(certified.authorized, `a complete roster authorizes ${writer}: ${certified.reason}`);
    // The barrier covers the writer's delete (2) and as much of the peer as
    // this device has applied (1).
    const expected = [[writer, 2], ["peer", 1]].sort(([a], [b]) => (a < b ? -1 : 1));
    const expectedText = expected.map(([name, seq]) => `barrier ${name} ${seq}`).join("\n");
    equal(certified.barrierText, expectedText, "the barrier text names the writer");
    equal(entries(certified.barrier), expected, "the barrier object carries the writer under its own name");
    check(
      Object.getPrototypeOf(certified.barrier) === null,
      "a writer-keyed value has no prototype: an inherited property can never pose as a writer",
    );
    for (const name of INHERITED) {
      if (name !== writer) {
        check(certified.barrier[name] === undefined, `${name} is not a writer here, so it must read as undefined`);
      }
    }

    // The object and the text are strictly equivalent: either one compacts
    // the same stored state to the same result.
    const viaObject = Session.fromJSON(stored).compact(certified.barrier);
    const viaText = Session.fromJSON(stored).compact(certified.barrierText);
    equal(viaObject, { tombstones: 1, logEntries: 2 }, "the barrier object reclaims the tombstone");
    equal(viaText, viaObject, "the barrier text reclaims exactly as much as the object");

    // Serialized and read back, the name is still there and still works.
    const reloaded = JSON.parse(JSON.stringify({ barrier: certified.barrier, stored }));
    equal(entries(reloaded.barrier), expected, "JSON keeps the writer as a key");
    equal(Session.fromJSON(reloaded.stored).compact(reloaded.barrier), viaText, "the reloaded barrier compacts alike");

    // Progress blocks and candidates carry the name with the exact number.
    const deviceProgress = entries(device.compactionCandidate()).filter(([name]) => name === writer);
    equal(deviceProgress, [[writer, 2]], "the candidate names the writer");
    equal(
      entries(peer.diagnostics().progress).filter(([name]) => name === writer),
      [[writer, 2]],
      "the peer's progress names the writer",
    );
    check(
      peer.diagnostics().progress.constructor === undefined || writer === "constructor",
      "a writer the peer never heard of reads as undefined",
    );
    const report = device.deviceReport().split("\n");
    equal(report[0], `member ${writer} v2`, "the device report names the writer");
    check(report.includes(`progress ${writer} 2`), `the device report carries the writer's progress: ${report.join(" | ")}`);

    // A report whose progress is an object (not the text block) carries the
    // name too — built with `Object.fromEntries` or read back from JSON,
    // the two ways a plain object gets an own `__proto__` key.
    const asObject = peer.certifyCompaction([
      { writer, capability: "v2", progress: Object.fromEntries([[writer, 2]]) },
    ]);
    check(asObject.authorized && asObject.barrierText === `barrier ${writer} 2`, `an object report names ${writer}: ${asObject.barrierText}`);
    const asJson = peer.certifyCompaction([
      { writer, capability: "v2", progress: JSON.parse(`{"${writer}": 2}`) },
    ]);
    check(asJson.authorized && asJson.barrierText === `barrier ${writer} 2`, `a JSON report names ${writer}: ${asJson.barrierText}`);

    // A missing confirmation is refused by the writer's own name.
    const missing = peer.certifyCompaction([{ writer: "someone-else", capability: "v2", progress: {} }]);
    check(!missing.authorized && missing.reason.includes(writer), `the refusal names the writer that is missing: ${missing.reason}`);
    equal(entries(missing.barrier), [], "a refusal carries no barrier");
  }
  log(`names: ${SPECIAL_WRITERS.join(", ")} — each keeps its key; the barrier object and text compact alike`);

  // --- a sequence number is exact, or the wrapper refuses it -----------------
  const MAX = Number.MAX_SAFE_INTEGER; // 2^53 - 1 = 9007199254740991
  const edge = new Session("sdk-numbers", "edge");
  const mate = new Session("sdk-numbers", "mate");
  edge.createCard("first", "todo");
  edge.createCard("second", "todo");
  pair(edge, mate);
  const fresh = () => Session.fromJSON(JSON.parse(JSON.stringify(edge.toJSON())));

  // Safe integers in: the engine receives every digit (its refusal quotes
  // the barrier back), and a floor at the boundary trims exactly.
  const reached = throws(() => fresh().compact({ edge: MAX }), "a barrier this replica has not reached");
  check(
    reached instanceof Error && reached.message.includes(`edge: ${MAX} > local progress 2`),
    `the engine receives the barrier unchanged: ${reached.message}`,
  );
  equal(fresh().trimHistory(MAX).logEntries, 2, "a floor at the boundary is a valid number");
  equal(fresh().trimHistory(MAX - 1).logEntries, 2, "the neighbour below the boundary is valid too");

  // Beyond the boundary a JS Number cannot carry a sequence number exactly:
  // the wrapper throws instead of passing on a rounded value.
  for (const [label, value] of [
    ["2^53", 2 ** 53],
    ["9007199254740993", 9007199254740993],
    ["Number.MAX_VALUE", Number.MAX_VALUE],
  ]) {
    const rounded = throws(() => fresh().trimHistory(value), `trimHistory(${label})`);
    check(
      rounded instanceof RangeError && /\b9007199254740991\b|MAX_SAFE_INTEGER/.test(rounded.message),
      `${label} must be refused, not rounded: ${rounded.message}`,
    );
    throws(() => fresh().compact({ edge: value }), `compact({ edge: ${label} })`);
  }
  // Anything that is not a non-negative integer is a type error.
  for (const value of [1.5, -1, NaN, Infinity, "1e3", "12a", "", " 1", true, null, {}, undefined]) {
    const rejected = throws(() => fresh().trimHistory(value), `trimHistory(${String(value)})`);
    check(
      rejected instanceof TypeError || rejected instanceof RangeError,
      `trimHistory(${String(value)}) must throw: ${rejected.message}`,
    );
    throws(() => fresh().compact({ edge: value }), `compact({ edge: ${String(value)} })`);
  }

  // A value beyond the boundary goes in as a bigint or a digit string, and
  // the engine receives every digit of it.
  for (const value of [9007199254740993n, "9007199254740993"]) {
    const exact = throws(() => fresh().compact({ edge: value }), `compact({ edge: ${String(value)} })`);
    check(
      exact instanceof Error && exact.message.includes("edge: 9007199254740993 > local progress 2"),
      `a bigint or digit string reaches the engine exactly: ${exact.message}`,
    );
    equal(fresh().trimHistory(value).logEntries, 2, `trimHistory(${String(value)}) trims with the exact floor`);
  }

  // Coming back, a safe integer is a Number as before; one digit more and
  // the wrapper says so instead of rounding it to 9007199254740992.
  const seed = new Session("sdk-numbers", "seed").toJSON();
  const withProgress = (progress) =>
    Session.fromJSON({ record: seed.record, progress, history: "" });
  const safe = withProgress(`progress edge ${MAX}\nprogress low ${MAX - 1}\n`);
  equal(
    entries(safe.diagnostics().progress).filter(([name]) => name !== "seed"),
    [["edge", MAX], ["low", MAX - 1]],
    "a safe integer is read back as the exact Number",
  );
  equal(entries(safe.compactionCandidate()), [["edge", MAX], ["low", MAX - 1]], "the candidate keeps both exact");
  const tooBig = withProgress(`progress edge ${MAX}\nprogress big 9007199254740993\n`);
  const rounded = throws(() => tooBig.diagnostics(), "diagnostics() with a watermark beyond the boundary");
  check(
    rounded instanceof RangeError && rounded.message.includes("9007199254740993"),
    `a watermark beyond the boundary throws: ${rounded.message}`,
  );
  throws(() => tooBig.compactionCandidate(), "compactionCandidate() with a watermark beyond the boundary");
  // The raw text keeps every digit.
  check(
    raw.diagnostics(tooBig.toJSON().record, tooBig.toJSON().progress, "").includes("progress big 9007199254740993"),
    "the raw text carries the number unchanged",
  );

  // The same rule for a barrier the engine certifies and for the clock.
  // Every member reports what it applied of all three writers, as a device
  // report does.
  const certified = withProgress(
    `progress edge ${MAX}\nprogress big 9007199254740993\nprogress low ${MAX - 1}\n`,
  );
  const everyone = `progress big 9007199254740993\nprogress edge ${MAX}\nprogress low ${MAX - 1}\n`;
  const members = ["big", "edge", "low"].map((writer) => ({ writer, capability: "v2", progress: everyone }));
  const barrier = raw.certify(certified.toJSON().record, certified.toJSON().progress, rosterText(members));
  check(
    barrier === `authorized\nbarrier big 9007199254740993\nbarrier edge ${MAX}\nbarrier low ${MAX - 1}`,
    `the engine certifies the exact barrier: ${JSON.stringify(barrier)}`,
  );
  const unreadable = throws(
    () => certified.certifyCompaction(members),
    "certifyCompaction() with a barrier beyond the boundary",
  );
  check(unreadable instanceof RangeError, `a barrier beyond the boundary throws: ${unreadable.message}`);

  const withClock = (clock) =>
    Session.fromJSON({ record: seed.record.replace(/^clock \d+$/gm, `clock ${clock}`), progress: "", history: "" });
  equal(withClock(MAX).diagnostics().clock, MAX, "a safe clock is read back as the exact Number");
  const clockTooBig = throws(() => withClock("9007199254740993").diagnostics(), "diagnostics() with a clock beyond the boundary");
  check(
    clockTooBig instanceof RangeError && clockTooBig.message.includes("9007199254740993"),
    `a clock beyond the boundary throws: ${clockTooBig.message}`,
  );
  check(
    raw.diagnostics(withClock("9007199254740993").toJSON().record, "", "").startsWith("writer seed\nclock 9007199254740993\n"),
    "the raw text carries the clock unchanged",
  );
  log(`numbers: safe integers stay Numbers (up to ${MAX}); 9007199254740992 and above throw instead of rounding`);
  log("        a bigint or a digit string goes in exactly; the raw text API reads every digit back");

  log("[ok] special names and number boundaries: every writer keeps its key, object and text agree, nothing is rounded silently");
  return out;
}
