// JS wrapper over the MoonBit SDK bundle (sdk/dist/sdk.js).
//
// Loading this module executes the bundle, which registers the pure SDK
// functions on `globalThis.moonbitCrdtSDK`.  The wrapper adds a small
// stateful `Session` on top: it owns the three strings the SDK is built on
// (the local record, the per-writer progress block and the retained change
// log) so callers never have to thread them by hand.  `raw` exposes the
// underlying functional API for callers who already store the triple.
//
// Persistence is the caller's job: `toJSON`/`fromJSON` round-trip the triple
// so an application can save and restore it anywhere (IndexedDB, a file,
// a database).
//
// G04 adds certified compaction on top of the same triple (see
// `certifyAndCompact`, `certifyCompaction`, `compact`, `trimHistory`,
// `importSnapshot`, `answerSync(request, peerCapability)` and
// `applySyncReport`).  The 0.2.0 names, their envelopes and `toJSON()` keep
// exactly their old shape; the engine reclaims a tombstone only under a
// barrier the caller certifies with an explicit roster of device reports —
// never from who is online.
//
// `certifyAndCompact(members)` is the default: it certifies the roster and
// applies the barrier in one operation, on the state as it is at that call.
// `certifyCompaction` only previews a barrier, and `compact` is the trusted
// primitive that applies one without asking where it came from — a barrier
// previewed a moment ago may be stale (a device was added, progress was
// lost), so a host that shows a preview applies it by certifying again.
//
// A writer may be called anything the engine accepts, including
// `__proto__` or `constructor`: every writer-keyed value this wrapper
// returns has no prototype, so such a name is an ordinary key.  To pass such
// a name *in* as an object, build it with `Object.fromEntries` or read it
// from JSON — an object literal cannot hold a `__proto__` key.
//
// Sequence numbers and clocks are Int64 in the engine.  This wrapper hands
// them out as JS Numbers only while they are safe integers (up to
// `Number.MAX_SAFE_INTEGER`, 2^53 - 1); beyond that it throws a `RangeError`
// rather than rounding, and the raw text API keeps every digit.
//
// A write needs a number this writer has not used yet (G04-C).  When there is
// none — the logical clock, or for a tag this writer's tag counter, is at the
// largest Int64 — the write throws (`… operation failed: error clock
// exhausted: …`) and the session keeps its record, progress and history, so
// saving `toJSON()` after the throw stores exactly what was there.  Nothing
// is reset, renamed or dropped to make room: the operator decides.  A record
// that does not decode — a clock that is negative or beyond Int64, a
// truncated file — answers every write with `error undecodable record` the
// same way; `Session.fromJSON` takes the triple as it is, so the first write
// is where that surfaces.

import "./dist/sdk.js";

const sdk = globalThis.moonbitCrdtSDK;
if (!sdk) {
  throw new Error("moonbit-crdt SDK bundle did not register (is sdk/dist/sdk.js up to date?)");
}

/** Adapter capabilities a device report may name (`AdapterCapability`). */
export const CAPABILITIES = Object.freeze(["v2", "v1", "unknown"]);

/**
 * A sequence number, clock or count the engine printed, as an exact JS
 * Number.  An Int64 above `Number.MAX_SAFE_INTEGER` (2^53 - 1) has no exact
 * JS Number, so the wrapper throws instead of rounding it to a neighbour:
 * such a value is read from the raw text API (`raw.diagnostics`,
 * `raw.compactionCandidate`, `raw.certify`) and goes back in as a `bigint`
 * or a digit string.  Safe integers are Numbers, as they always were.
 */
function numberFromText(text, what) {
  const digits = String(text);
  if (!/^\d{1,19}$/.test(digits)) {
    throw new TypeError(`moonbit-crdt SDK: ${what} is not a decimal integer: ${JSON.stringify(digits)}`);
  }
  const value = Number(digits);
  if (!Number.isSafeInteger(value)) {
    throw new RangeError(
      `moonbit-crdt SDK: ${what} ${digits} is beyond Number.MAX_SAFE_INTEGER ` +
        `(${Number.MAX_SAFE_INTEGER}) and has no exact JS Number; the raw text API keeps ` +
        "every digit, and a bigint or a digit string carries such a value back in",
    );
  }
  return value;
}

/**
 * A sequence number the caller supplies, as the decimal text the engine
 * reads.  A Number must be a non-negative safe integer — 2^53 and above are
 * refused, never rounded; a `bigint` or a digit string carries any Int64.
 */
function numberToText(value, what) {
  if (typeof value === "bigint") {
    if (value < 0n) {
      throw new RangeError(`moonbit-crdt SDK: ${what} must not be negative: ${value}`);
    }
    return value.toString();
  }
  if (typeof value === "number") {
    if (!Number.isInteger(value)) {
      throw new TypeError(`moonbit-crdt SDK: ${what} must be an integer, got ${value}`);
    }
    if (value < 0) {
      throw new RangeError(`moonbit-crdt SDK: ${what} must not be negative: ${value}`);
    }
    if (!Number.isSafeInteger(value)) {
      throw new RangeError(
        `moonbit-crdt SDK: ${what} ${value} is beyond Number.MAX_SAFE_INTEGER ` +
          `(${Number.MAX_SAFE_INTEGER}) and a JS Number cannot carry it exactly; ` +
          "pass a bigint or a digit string",
      );
    }
    return String(value);
  }
  if (typeof value === "string") {
    if (!/^\d{1,19}$/.test(value)) {
      throw new TypeError(`moonbit-crdt SDK: ${what} must be a decimal integer, got ${JSON.stringify(value)}`);
    }
    return value;
  }
  throw new TypeError(
    `moonbit-crdt SDK: ${what} must be a non-negative integer, a bigint or a digit string, got ${typeof value}`,
  );
}

/**
 * A value keyed by writer.  It has no prototype, so `__proto__`,
 * `constructor`, `toString` and `hasOwnProperty` are ordinary keys and a
 * writer that is absent reads as `undefined` — never as an inherited
 * function.  Read it with `Object.keys`, `Object.entries` or `Object.hasOwn`;
 * `value.hasOwnProperty(...)` does not exist on it.
 */
function writerMap() {
  return Object.create(null);
}

/** A writer name a barrier or progress object may carry. */
function writerName(writer) {
  if (typeof writer !== "string" || writer === "" || /\s/.test(writer)) {
    throw new TypeError(
      `moonbit-crdt SDK: a writer must be a non-empty string without whitespace, got ${JSON.stringify(writer)}`,
    );
  }
  return writer;
}

/** Own `[writer, seq]` entries of a writer-keyed value, sorted by writer. */
function writerEntries(value, what) {
  if (!value || typeof value !== "object") {
    throw new TypeError(`moonbit-crdt SDK: ${what} must be an object keyed by writer`);
  }
  return Object.keys(value)
    .sort()
    .map((writer) => [writerName(writer), value[writer]]);
}

function parseOk(text) {
  const lines = String(text).split("\n");
  if (lines[0] !== "ok") {
    throw new Error(`moonbit-crdt SDK operation failed: ${lines[0] || "(empty reply)"}`);
  }
  const progress = [];
  let history = "";
  let card = "";
  let tombstones = null;
  let logEntries = null;
  let dropped = 0;
  let fallback = 0;
  let regressed = 0;
  const barrierLines = [];
  let i = 1;
  for (; i < lines.length && lines[i] !== "record"; i += 1) {
    const line = lines[i];
    if (line.startsWith("progress ")) {
      progress.push(line);
    } else if (line.startsWith("barrier ")) {
      // The barrier a `certifyAndCompact` ran under (G04-A), one line per
      // writer.
      barrierLines.push(line);
    } else if (line.startsWith("history ")) {
      history = line.slice("history ".length);
    } else if (line.startsWith("card ")) {
      card = line.slice("card ".length);
    } else if (line.startsWith("report ")) {
      // `report tombstones <n> log_entries <m>` (G04 compaction / trim).
      const fields = line.split(" ");
      tombstones = numberFromText(fields[2], "the compaction's tombstone count");
      logEntries = numberFromText(fields[4], "the compaction's log entry count");
    } else if (line.startsWith("dropped ")) {
      dropped = numberFromText(line.slice("dropped ".length), "the dropped edit count");
    } else if (line.startsWith("fallback ")) {
      fallback = numberFromText(line.slice("fallback ".length), "the fallback flag");
    } else if (line.startsWith("regressed ")) {
      regressed = numberFromText(line.slice("regressed ".length), "the regressed flag");
    }
  }
  if (i >= lines.length) {
    throw new Error("moonbit-crdt SDK operation failed: malformed envelope");
  }
  return {
    record: lines.slice(i + 1).join("\n"),
    progress: progress.length > 0 ? `${progress.join("\n")}\n` : "",
    history,
    card,
    tombstones,
    logEntries,
    dropped,
    fallback,
    regressed,
    barrier: parseBarrier(barrierLines.join("\n")),
  };
}

/** `barrier <writer> <seq>` lines -> a writer-keyed value `{ writer: seq }`. */
function parseBarrier(text) {
  const barrier = writerMap();
  for (const line of String(text).split("\n")) {
    if (line === "") continue;
    const match = /^barrier (\S+) (\d+)$/.exec(line);
    if (!match) {
      throw new Error(`moonbit-crdt SDK: invalid barrier line: ${line}`);
    }
    barrier[match[1]] = numberFromText(match[2], `the barrier entry for ${match[1]}`);
  }
  return barrier;
}

/** `{ writer: seq }` -> `barrier <writer> <seq>` lines in lexical order. */
function barrierLines(barrier) {
  return writerEntries(barrier, "a barrier").map(
    ([writer, seq]) => `barrier ${writer} ${numberToText(seq, `the barrier entry for ${writer}`)}`,
  );
}

/** Accepts a barrier object or the barrier text `certifyCompaction` returns. */
function barrierText(barrier) {
  if (typeof barrier === "string") return barrier;
  // `barrierLines` has already refused an invalid writer and a value that is
  // not an exact non-negative integer; the engine judges the barrier itself.
  return barrierLines(barrier).join("\n");
}

/** `progress <writer> <seq>` lines -> a writer-keyed value `{ writer: seq }`. */
function progressObject(text) {
  const out = writerMap();
  for (const line of String(text || "").split("\n")) {
    const match = /^progress (\S+) (\d+)$/.exec(line);
    if (match) {
      out[match[1]] = numberFromText(match[2], `the progress of ${match[1]}`);
    }
  }
  return out;
}

/** `{ writer: seq }` -> the `progress <writer> <seq>` block a device reports. */
function progressText(progress) {
  const lines = writerEntries(progress || {}, "a progress object").map(
    ([writer, seq]) => `progress ${writer} ${numberToText(seq, `the progress of ${writer}`)}`,
  );
  return lines.length > 0 ? `${lines.join("\n")}\n` : "";
}

/** One line of `diagnostics`: `writer`, `clock`, `tombstones` or `history`. */
function scalarOf(lines, key) {
  for (const line of lines) {
    if (line.startsWith(`${key} `)) return line.slice(key.length + 1);
  }
  return null;
}

/** One count of `diagnostics` (`clock`, `tombstones`, `history`) as a Number. */
function countOf(lines, key) {
  const scalar = scalarOf(lines, key);
  if (scalar === null) {
    throw new Error(`moonbit-crdt SDK operation failed: diagnostics without a ${key} line`);
  }
  return numberFromText(scalar, `the ${key} of the diagnostics`);
}

/**
 * Turns device reports into the roster text the engine reads.  A report is
 * `{ writer, capability, progress }` where `progress` is either the device's
 * progress block (the `progress` string of its `toJSON()`) or an object
 * `{ writer: seq }`.
 */
function rosterText(members) {
  if (!Array.isArray(members) || members.length === 0) {
    throw new TypeError("members must be a non-empty array of device reports");
  }
  return members
    .map((member) => {
      if (!member || typeof member.writer !== "string" || member.writer === "") {
        throw new TypeError("each device report needs a non-empty writer");
      }
      if (/[\s]/.test(member.writer)) {
        throw new TypeError(`device report writer must not contain whitespace: ${member.writer}`);
      }
      const capability = member.capability ?? "unknown";
      if (!CAPABILITIES.includes(capability)) {
        throw new RangeError(
          `device report capability must be one of ${CAPABILITIES.join(", ")}: ${capability}`,
        );
      }
      const progress =
        typeof member.progress === "string"
          ? member.progress
          : progressText(member.progress);
      return `member ${member.writer} ${capability}\n${progress}`;
    })
    .join("");
}

export class Session {
  constructor(doc, writer) {
    this.record = sdk.newSession(doc, writer);
    this.progress = "";
    this.history = "";
    /** Own edits on deleted cards that regression resets dropped (G04). */
    this.droppedEdits = 0;
    /** The report of the last `applySync`/`applySyncReport` (G04). */
    this.lastApply = null;
    /** True while recovering from an old backup or saturated clock (G07). */
    this.recovering = false;
    /** Retained backups kept in isolation, never auto-synced or deleted (G07-5). */
    this.quarantinedBackups = [];
  }

  _assertNotRecovering() {
    if (this.recovering) {
      throw new Error(
        "moonbit-crdt SDK operation failed: error session is recovering: complete full merges and call finishRecovery before writing or serving state",
      );
    }
  }

  _take(parsed) {
    this.record = parsed.record;
    this.progress = parsed.progress;
    this.history = parsed.history;
  }

  _mutate(envelope) {
    const parsed = parseOk(envelope);
    this._take(parsed);
    return parsed.card;
  }

  // Every write below throws when the engine refuses it for a reason this
  // writer cannot fix by retrying (G04-C): no number is left (`error clock
  // exhausted: …`, `error tag counter exhausted: …`) or the stored record
  // does not decode (`error undecodable record`).  The throw comes before
  // anything is taken over, so `toJSON()` still returns what the session had.

  createCard(title, column = "todo") {
    this._assertNotRecovering();
    return this._mutate(sdk.create(this.record, this.progress, this.history, title, column));
  }

  renameCard(id, title) {
    this._assertNotRecovering();
    this._mutate(sdk.rename(this.record, this.progress, this.history, id, title));
  }

  deleteCard(id) {
    this._assertNotRecovering();
    this._mutate(sdk.delete(this.record, this.progress, this.history, id));
  }

  moveCard(id, column) {
    this._assertNotRecovering();
    this._mutate(sdk.moveCard(this.record, this.progress, this.history, id, column));
  }

  addTag(id, tag) {
    this._assertNotRecovering();
    this._mutate(sdk.addTag(this.record, this.progress, this.history, id, tag));
  }

  removeTag(id, tag) {
    this._assertNotRecovering();
    this._mutate(sdk.removeTag(this.record, this.progress, this.history, id, tag));
  }

  render() {
    return sdk.render(this.record);
  }

  cardCount() {
    return sdk.cardCount(this.record);
  }

  snapshot() {
    return sdk.snapshot(this.record);
  }

  syncRequest() {
    // G07-2 (D4): while recovering, omit all `have` watermarks so every peer
    // responds with a `no-progress` full snapshot, matching Session::sync_request.
    const req = sdk.syncRequest(this.record, this.recovering ? "" : this.progress);
    if (!this.recovering || !req) return req;
    return req
      .split("\n")
      .filter((line) => !line.startsWith("have "))
      .join("\n");
  }

  /**
   * Answers another replica's request.  `peerCapability` is the capability
   * the caller verified for that requester's adapter (G04): `"v2"` gets the
   * v2 reply (the 0.2.0 behaviour and the default), `"v1"` or `"unknown"`
   * gets the v1 reply a legacy adapter can apply.  Omit it only when every
   * peer is known to run 0.2.0 or later.
   *
   * While recovering (G07-3 / D8), refuses to serve state (`error recovering`).
   */
  answerSync(request, peerCapability = "v2") {
    if (this.recovering) {
      return "moonboard-sync-reply-v1\nerror recovering\nend\n";
    }
    if (peerCapability === "v2") {
      return sdk.syncAnswer(this.record, this.progress, this.history, request);
    }
    return sdk.syncAnswerFor(
      this.record, this.progress, this.history, request, String(peerCapability),
    );
  }

  /**
   * Applies a reply produced by `answerSync`; throws on a rejected reply and
   * leaves the state untouched.  Returns what the reply did (G04):
   * `{ fallback, regressed, droppedEdits }`.
   */
  applySyncReport(reply) {
    const parsed = parseOk(
      sdk.syncApplyReport(this.record, this.progress, this.history, reply),
    );
    this._take(parsed);
    const report = {
      fallback: parsed.fallback === 1,
      regressed: parsed.regressed === 1,
      droppedEdits: parsed.dropped,
    };
    this.droppedEdits += report.droppedEdits;
    this.lastApply = report;
    return report;
  }

  /** Applies a reply; throws on a rejected reply, leaving state untouched. */
  applySync(reply) {
    this.applySyncReport(reply);
  }

  // --- G04: certified compaction -------------------------------------------

  /** This device's writer id. */
  get writer() {
    return this.diagnostics().writer;
  }

  /** The v2 exchange snapshot: carries the barrier and tombstone writers. */
  snapshotV2() {
    return sdk.snapshotV2(this.record);
  }

  /**
   * What the operator needs to judge a compaction: `writer`, `clock`,
   * `tombstones`, `history` (retained log entries), `progress` (own
   * watermarks) and `barrier` (what this replica already compacted under).
   * The writers in `progress` and `barrier` are the ones that must confirm.
   * Both are keyed by writer without a prototype, so a writer may be called
   * `__proto__`; a sequence number beyond `Number.MAX_SAFE_INTEGER` throws a
   * `RangeError` instead of being rounded — read it from `raw.diagnostics`.
   */
  diagnostics() {
    const text = sdk.diagnostics(this.record, this.progress, this.history);
    if (text.startsWith("error")) {
      throw new Error(`moonbit-crdt SDK operation failed: ${text.trim()}`);
    }
    const lines = text.split("\n");
    return {
      writer: scalarOf(lines, "writer"),
      clock: countOf(lines, "clock"),
      tombstones: countOf(lines, "tombstones"),
      history: countOf(lines, "history"),
      progress: progressObject(text),
      barrier: parseBarrier(
        lines.filter((line) => line.startsWith("barrier ")).join("\n"),
      ),
    };
  }

  /** This device's report for the operator (`capability` defaults to v2). */
  deviceReport(capability = "v2") {
    return sdk.deviceReport(this.record, this.progress, capability);
  }

  /**
   * The barrier this replica may already assume (RFC §4.3) as a writer-keyed
   * value `{ writer: seq }` without a prototype.  A candidate only: certify
   * it first.
   */
  compactionCandidate() {
    return parseBarrier(sdk.compactionCandidate(this.record, this.progress));
  }

  /**
   * Previews a certification: turns device reports into the barrier they
   * would authorize, or refuses with the reason (RFC §4.2).  Every writer
   * this replica knows about must have a report, every report must name a
   * verified v2 adapter, and the barrier is the minimum progress any report
   * shows.  Never returns `authorized` on a doubt; the state is not changed.
   * `barrier` is keyed by writer without a prototype (see `diagnostics`); the
   * `barrierText` says the same thing as text.
   *
   * The barrier is good for the state at this call only.  To apply it, call
   * `certifyAndCompact` with the same reports — it certifies again on the
   * state as it is then, so a device added or progress lost since the preview
   * is refused instead of compacted past.  `compact` applies a barrier as it
   * is and cannot tell.
   *
   * @returns {{ authorized: boolean, reason: string, barrier: object, barrierText: string }}
   */
  certifyCompaction(members) {
    this._assertNotRecovering();
    const reply = sdk.certify(this.record, this.progress, rosterText(members));
    if (reply.startsWith("refused ")) {
      return { authorized: false, reason: reply.slice("refused ".length).trimEnd(), barrier: writerMap(), barrierText: "" };
    }
    if (!reply.startsWith("authorized\n")) {
      throw new Error(`moonbit-crdt SDK operation failed: ${reply.trim() || "(empty reply)"}`);
    }
    const text = reply.slice("authorized\n".length);
    const barrier = parseBarrier(text);
    return { authorized: true, reason: "", barrier, barrierText: barrierLines(barrier).join("\n") };
  }

  /**
   * The default (G04-A): certify `members` and, when every member confirmed,
   * reclaim the tombstones the certified barrier covers and trim the own
   * change log to it — in the same operation, on the state as it is at this
   * call.  The barrier is computed here, never taken from an earlier
   * `certifyCompaction`, so a writer learned since, progress lost since or an
   * edited roster is judged as things are now.
   *
   * A refusal — a missing member, an unknown or v1 adapter, a stale report —
   * is returned, not thrown, and leaves the session exactly as it was.
   * `barrier` and `barrierText` say the same thing; both are empty when
   * nothing ran.
   *
   * @param {DeviceReport[]} members every device's report
   * @returns {{ compacted: boolean, reason: string, barrier: object, barrierText: string, tombstones: number, logEntries: number }}
   */
  certifyAndCompact(members) {
    this._assertNotRecovering();
    const reply = sdk.certifyAndCompact(
      this.record, this.progress, this.history, rosterText(members),
    );
    if (reply.startsWith("refused ")) {
      return {
        compacted: false,
        reason: reply.slice("refused ".length).trimEnd(),
        barrier: writerMap(),
        barrierText: "",
        tombstones: 0,
        logEntries: 0,
      };
    }
    const parsed = parseOk(reply);
    this._take(parsed);
    return {
      compacted: true,
      reason: "",
      barrier: parsed.barrier,
      barrierText: barrierLines(parsed.barrier).join("\n"),
      tombstones: parsed.tombstones,
      logEntries: parsed.logEntries,
    };
  }

  /**
   * The trusted primitive: compacts under a barrier the caller certified
   * elsewhere.  Takes the `barrier` object or the `barrierText` of an
   * authorized `certifyCompaction`.  It does not certify — a barrier
   * previewed a moment ago may be stale for the state as it is now — so
   * prefer `certifyAndCompact`; keep this for a host that certifies
   * elsewhere and knows the state has not moved since.  Throws on a refusal
   * (a barrier this replica has not reached) and leaves the state untouched.
   *
   * @returns {{ tombstones: number, logEntries: number }}
   */
  compact(barrier) {
    this._assertNotRecovering();
    const parsed = parseOk(
      sdk.compact(this.record, this.progress, this.history, barrierText(barrier)),
    );
    this._take(parsed);
    return { tombstones: parsed.tombstones, logEntries: parsed.logEntries };
  }

  /**
   * Drops retained change-log entries up to `floor` (RFC §4.1).  No barrier
   * is needed: a peer below the floor gets one full snapshot.  Pass only
   * what the peers confirmed.  Tombstones and progress are untouched.
   *
   * @returns {{ tombstones: number, logEntries: number }}
   */
  trimHistory(floor) {
    this._assertNotRecovering();
    const parsed = parseOk(
      sdk.trimHistory(this.record, this.progress, this.history, numberToText(floor, "the history floor")),
    );
    this._take(parsed);
    return { tombstones: parsed.tombstones, logEntries: parsed.logEntries };
  }

  /**
   * Merges an exchangeable snapshot (v1 or v2) — the way a new device starts
   * from a backup.  It keeps its own writer identity.  Throws when the
   * snapshot is rejected and leaves the state untouched.
   *
   * @returns {{ droppedEdits: number }} own edits a regression reset discarded.
   */
  importSnapshot(snapshot) {
    const parsed = parseOk(
      sdk.importSnapshot(this.record, this.progress, this.history, snapshot),
    );
    this._take(parsed);
    this.droppedEdits += parsed.dropped;
    return { droppedEdits: parsed.dropped };
  }

  /** The stored triple, for persistence across restarts. */
  toJSON() {
    return { record: this.record, progress: this.progress, history: this.history };
  }

  /**
   * Restores a session from a previously stored triple.  The triple is taken
   * as it is and checked when it is used: `diagnostics()` and every write
   * throw `… operation failed: error undecodable record` for a record that
   * does not decode (G04-C — a clock that is negative or beyond Int64, a
   * truncated file), and nothing overwrites it.  `render()`, `cardCount()`
   * and `snapshot()` answer for an empty board in that case, as in 0.2.0:
   * they are no proof that the record was read.  A record at the largest
   * clock decodes and exports; its writes throw `error clock exhausted`.
   */
  static fromJSON(stored) {
    const session = Object.create(Session.prototype);
    session.record = stored.record;
    session.progress = stored.progress || "";
    session.history = stored.history || "";
    // The dropped-edit counter is per session lifetime and is not persisted.
    session.droppedEdits = 0;
    session.lastApply = null;
    session.recovering = false;
    session.quarantinedBackups = [];
    return session;
  }

  // --- G07: recovery safety & backup quarantine ----------------------------

  /**
   * Restores an old backup or saturated-clock record under a fresh writer
   * identity in recovery mode (G07-1/2/3/6, RFC §9 D1/D4/D8).  Local writes,
   * compaction and outgoing sync replies are blocked until `finishRecovery()`
   * is called after full merges complete.  Optional `options.quarantine`
   * retains post-rollback backups in isolation without deleting or applying
   * them automatically (G07-5 / D6).
   */
  static restoreFromBackup(storedOrRecord, newWriter, options = {}) {
    const oldRecord =
      typeof storedOrRecord === "string"
        ? storedOrRecord
        : storedOrRecord && typeof storedOrRecord.record === "string"
          ? storedOrRecord.record
          : "";
    const parsed = parseOk(sdk.restoreAsRecovery(oldRecord, writerName(newWriter)));
    const session = Object.create(Session.prototype);
    session.record = parsed.record;
    session.progress = parsed.progress;
    session.history = parsed.history;
    session.droppedEdits = 0;
    session.lastApply = null;
    session.recovering = true;
    session.quarantinedBackups = [];
    if (options && Array.isArray(options.quarantine)) {
      for (const item of options.quarantine) {
        if (!item || typeof item.label !== "string" || item.label === "") {
          throw new TypeError("each quarantined backup needs a non-empty label");
        }
        const payload = typeof item.snapshot === "string" ? item.snapshot : item.record;
        session.quarantineBackup(item.label, payload);
      }
    }
    return session;
  }

  /** Exits recovery mode once full merges with peers have completed (G07-2). */
  finishRecovery() {
    this.recovering = false;
  }

  /**
   * Stores a backup (exchangeable snapshot or local recovery record) in an
   * isolated quarantine list (G07-5 / D6).  Quarantined backups are never
   * auto-synced, never auto-imported and never deleted on rollback.
   */
  quarantineBackup(label, backupText) {
    if (typeof label !== "string" || label === "") {
      throw new TypeError("quarantined backup label must be a non-empty string");
    }
    if (typeof backupText !== "string" || backupText === "") {
      throw new TypeError("quarantined backup payload must be a non-empty string");
    }
    const kind = backupText.startsWith("moonbit-crdt-board-local") ? "record" : "snapshot";
    const existing = this.quarantinedBackups.find((entry) => entry.label === label);
    if (existing) {
      throw new Error(`quarantined backup label already exists: ${label}`);
    }
    this.quarantinedBackups.push({ label, kind, backup: backupText, mergedCount: 0 });
  }

  /** Lists all retained quarantined backups without modifying them (G07-5). */
  listQuarantinedBackups() {
    return this.quarantinedBackups.map((entry) => ({
      label: entry.label,
      kind: entry.kind,
      backup: entry.backup,
      mergedCount: entry.mergedCount,
    }));
  }

  /**
   * Explicitly merges one named quarantined backup into the current session
   * under the engine's CRDT delete-wins rules (G07-5 / D6).  The original
   * quarantined backup entry stays intact and is never deleted.
   */
  mergeQuarantinedBackup(label) {
    const entry = this.quarantinedBackups.find((item) => item.label === label);
    if (!entry) {
      throw new Error(`no quarantined backup named ${JSON.stringify(label)}`);
    }
    const snap =
      entry.kind === "record" ? sdk.snapshotV2(entry.backup) : entry.backup;
    if (!snap) {
      throw new Error(
        `moonbit-crdt SDK operation failed: quarantined backup ${JSON.stringify(label)} could not be decoded`,
      );
    }
    const before = this.diagnostics();
    const cardsBefore = this.cardCount();
    const { droppedEdits } = this.importSnapshot(snap);
    const after = this.diagnostics();
    const cardsAfter = this.cardCount();
    entry.mergedCount += 1;
    return {
      label: entry.label,
      droppedEdits,
      cardsBefore,
      cardsAfter,
      tombstonesBefore: before.tombstones,
      tombstonesAfter: after.tombstones,
    };
  }
}

export const raw = sdk;
