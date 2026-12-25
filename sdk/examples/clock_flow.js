// A writer that has run out of numbers, and a saved record whose clock is
// not a number the engine can hold (G04-C).
//
// Shared by the Node example (`compact.mjs`) and the browser example
// (`compact.html`), like `compact_flow.js` and `special_names_flow.js`.
// Everything here goes through the public `Session` class and the record
// text exactly as an application stores it.  Three rules are pinned down:
//
// * the largest Int64 clock is a legal state: it reads, renders, exports and
//   still receives — and every write of its own throws, naming the reason,
//   without touching the stored state;
// * a clock outside Int64 is not a clock: the record does not decode, every
//   write throws, and the stored record stays as it was for the operator;
// * inside Int64 nothing changes: a legal clock carries on where it was.
//
// Before G04-C the engine read such a clock with wrap-around.  With this
// flow's seed record the public path answered:
//
//   clock 9223372036854775807   -> createCard("test") returned
//                                  "alice@-9223372036854775808" and saved
//                                  `clock -9223372036854775808`
//   clock 9223372036854775808   -> "alice@2"
//   clock 18446744073709551617  -> "alice@2"
//
// — ids that collide with ones issued long before.

/** The largest Int64, as the digit string a record carries it. */
const INT64_MAX = "9223372036854775807";

/** `clock + n` without a JS Number, for the ids a legal clock issues. */
function plus(clock, n) {
  return (BigInt(clock) + BigInt(n)).toString();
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

/**
 * Runs the flow.  `raw` is the SDK's text API (`index.js` exports it as
 * `raw`).  Returns the lines to print.
 */
export function runClockBoundariesExample(Session, raw, check, equal) {
  const out = [];
  const log = (line) => out.push(line);

  const UNDECODABLE = "moonbit-crdt SDK operation failed: error undecodable record";
  const EXHAUSTED =
    "moonbit-crdt SDK operation failed: error clock exhausted: the logical clock is at " +
    "the largest Int64 and this writer has no later time";

  // A saved record as the engine wrote it, with the clock line replaced.
  const seed = new Session("sdk-clock", "alice");
  const card = seed.createCard("Card", "todo");
  seed.addTag(card, "t");
  const savedAt = (clock) => {
    const stored = JSON.parse(JSON.stringify(seed.toJSON()));
    return { ...stored, record: stored.record.replace(/^clock \d+$/m, `clock ${clock}`) };
  };
  /** The session's triple, serialized the way an application saves it. */
  const persisted = (session) => JSON.stringify(session.toJSON());
  /** Every write of the SDK, as `[name, action]`. */
  const writes = (session) => [
    ["createCard", () => session.createCard("test")],
    ["renameCard", () => session.renameCard(card, "Renamed")],
    ["moveCard", () => session.moveCard(card, "doing")],
    ["addTag", () => session.addTag(card, "n")],
    ["removeTag", () => session.removeTag(card, "t")],
    ["deleteCard", () => session.deleteCard(card)],
  ];
  const isRefused = (error, message, what) =>
    check(
      error instanceof Error && error.message === message,
      `${what}: ${error && error.message ? error.message : error}`,
    );

  // --- inside Int64, a legal clock carries on where it was -----------------
  // The next time is one past the larger of the saved clock and what the
  // board already holds (this seed: 2).
  const nextId = (clock) => `alice@${plus(BigInt(clock) < 2n ? "2" : clock, 1)}`;
  for (const clock of ["0", "1", "2", "9007199254740991", "9007199254740992"]) {
    const id = Session.fromJSON(savedAt(clock)).createCard("Next");
    equal(id, nextId(clock), `a saved clock of ${clock} carries on as before`);
  }

  // --- the largest Int64 clock: read, export, receive — and refuse writes --
  const atMax = savedAt(INT64_MAX);
  const spent = Session.fromJSON(atMax);
  equal(spent.render(), `todo\t${card}\tCard\tt`, "the board still renders at the largest clock");
  equal(spent.cardCount(), 1, "the board is still counted");
  check(spent.snapshot().includes(`card ${card}\n`), "the board still exports as a snapshot");
  check(
    raw.diagnostics(spent.toJSON().record, "", "").startsWith(`writer alice\nclock ${INT64_MAX}\n`),
    "the raw text reads the clock with every digit",
  );
  const noExactNumber = throws(() => spent.diagnostics(), "diagnostics() at the largest clock");
  check(
    noExactNumber instanceof RangeError && noExactNumber.message.includes(INT64_MAX),
    `the clock has no exact JS Number, so diagnostics() says so rather than rounding: ${noExactNumber.message}`,
  );
  equal(persisted(spent), JSON.stringify(atMax), "the stored state exports exactly as it was saved");
  for (const [name, write] of writes(spent)) {
    const refused = throws(write, `${name} at the largest clock`);
    isRefused(refused, EXHAUSTED, `${name} at the largest clock must be refused by name`);
    equal(persisted(spent), JSON.stringify(atMax), `${name} refused leaves the stored state as it was`);
  }

  // Receiving needs no number of its own: a peer's card still arrives, and
  // the own writes are refused the same way afterwards.
  const mate = new Session("sdk-clock", "mate");
  mate.createCard("From mate", "todo");
  spent.applySync(mate.answerSync(spent.syncRequest()));
  check(
    spent.render().includes("mate@1\tFrom mate\t"),
    `a peer's card still arrives at the largest clock: ${JSON.stringify(spent.render())}`,
  );
  isRefused(
    throws(() => spent.createCard("Once more"), "createCard after receiving"),
    EXHAUSTED,
    "createCard after receiving is refused by name",
  );

  // --- one below the largest: exactly one more number, then the same ------
  const last = Session.fromJSON(savedAt(plus(INT64_MAX, -1)));
  equal(last.createCard("Last", "todo"), `alice@${INT64_MAX}`, "the largest time itself is issued once");
  const restarted = Session.fromJSON(JSON.parse(JSON.stringify(last.toJSON())));
  equal(
    restarted.render(),
    `todo\t${card}\tCard\tt\ntodo\talice@${INT64_MAX}\tLast\t`,
    "saved and restarted, the last card is there",
  );
  isRefused(
    throws(() => restarted.renameCard(card, "Renamed"), "renameCard after the last number was used"),
    EXHAUSTED,
    "after a restart the refusal is the same",
  );

  // --- outside Int64 there is no clock --------------------------------------
  for (const [clock, before] of [
    [plus(INT64_MAX, 1), "alice@2"], // 2^63
    ["18446744073709551617", "alice@2"], // 2^64 + 1
    ["-1", "alice@2"],
    ["1234567890123456789012345678901234567890", "alice@2"],
  ]) {
    const stored = savedAt(clock);
    const session = Session.fromJSON(stored);
    for (const [name, write] of writes(session)) {
      const refused = throws(write, `${name} on a record with clock ${clock}`);
      isRefused(refused, UNDECODABLE, `clock ${clock}: ${name} must say the record does not decode`);
      equal(persisted(session), JSON.stringify(stored), `clock ${clock}: ${name} leaves the stored record as it was`);
    }
    check(
      raw.diagnostics(session.toJSON().record, "", "").startsWith("error undecodable record"),
      `clock ${clock}: the raw text refuses to read it`,
    );
    // As in 0.2.0 these answer for an empty board; they are no proof that
    // the record was read.  (Before G04-C `createCard` here answered
    // `${before}` and saved the wrapped clock.)
    equal(session.render(), "", `clock ${clock}: render() answers for an empty board`);
    equal(session.cardCount(), 0, `clock ${clock}: cardCount() answers for an empty board`);
  }

  log(`largest clock ${INT64_MAX}: reads, renders, exports and receives; every own write throws "clock exhausted"`);
  log("        and the stored state stays exactly as it was saved; one below issues the largest time once, then the same");
  log('clock outside Int64 (9223372036854775808, 18446744073709551617, -1, a 40-digit number): the record does not decode,');
  log('        every write throws "undecodable record"; before G04-C the same path answered "alice@-9223372036854775808" and "alice@2"');
  log("[ok] clock boundaries: a writer out of numbers refuses by name and keeps its state; a clock outside Int64 is not a clock");
  return out;
}
