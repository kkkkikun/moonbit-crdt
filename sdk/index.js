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
// `certifyCompaction`, `compact`, `trimHistory`, `importSnapshot`,
// `answerSync(request, peerCapability)` and `applySyncReport`).  The 0.2.0
// names, their envelopes and `toJSON()` keep exactly their old shape; the
// engine reclaims a tombstone only under a barrier the caller certifies with
// an explicit roster of device reports — never from who is online.

import "./dist/sdk.js";

const sdk = globalThis.moonbitCrdtSDK;
if (!sdk) {
  throw new Error("moonbit-crdt SDK bundle did not register (is sdk/dist/sdk.js up to date?)");
}

/** Adapter capabilities a device report may name (`AdapterCapability`). */
export const CAPABILITIES = Object.freeze(["v2", "v1", "unknown"]);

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
  let i = 1;
  for (; i < lines.length && lines[i] !== "record"; i += 1) {
    const line = lines[i];
    if (line.startsWith("progress ")) {
      progress.push(line);
    } else if (line.startsWith("history ")) {
      history = line.slice("history ".length);
    } else if (line.startsWith("card ")) {
      card = line.slice("card ".length);
    } else if (line.startsWith("report ")) {
      // `report tombstones <n> log_entries <m>` (G04 compaction / trim).
      const fields = line.split(" ");
      tombstones = Number(fields[2]);
      logEntries = Number(fields[4]);
    } else if (line.startsWith("dropped ")) {
      dropped = Number(line.slice("dropped ".length));
    } else if (line.startsWith("fallback ")) {
      fallback = Number(line.slice("fallback ".length));
    } else if (line.startsWith("regressed ")) {
      regressed = Number(line.slice("regressed ".length));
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
  };
}

/** `barrier <writer> <seq>` lines -> `{ writer: seq }`. */
function parseBarrier(text) {
  const barrier = {};
  for (const line of String(text).split("\n")) {
    if (line === "") continue;
    const match = /^barrier (\S+) (\d+)$/.exec(line);
    if (!match) {
      throw new Error(`moonbit-crdt SDK: invalid barrier line: ${line}`);
    }
    barrier[match[1]] = Number(match[2]);
  }
  return barrier;
}

/** `{ writer: seq }` -> `barrier <writer> <seq>` lines in lexical order. */
function barrierLines(barrier) {
  return Object.keys(barrier)
    .sort()
    .map((writer) => `barrier ${writer} ${barrier[writer]}`);
}

/** Accepts a barrier object or the barrier text `certifyCompaction` returns. */
function barrierText(barrier) {
  if (typeof barrier === "string") return barrier;
  if (!barrier || typeof barrier !== "object") {
    throw new TypeError("barrier must be an object or a barrier text");
  }
  const text = barrierLines(barrier).join("\n");
  parseBarrier(text);
  return text;
}

/** `progress <writer> <seq>` lines -> `{ writer: seq }`. */
function progressObject(text) {
  const out = {};
  for (const line of String(text || "").split("\n")) {
    const match = /^progress (\S+) (\d+)$/.exec(line);
    if (match) out[match[1]] = Number(match[2]);
  }
  return out;
}

/** `{ writer: seq }` -> the `progress <writer> <seq>` block a device reports. */
function progressText(progress) {
  const lines = Object.keys(progress || {})
    .sort()
    .map((writer) => `progress ${writer} ${progress[writer]}`);
  return lines.length > 0 ? `${lines.join("\n")}\n` : "";
}

/** One line of `diagnostics`: `writer`, `clock`, `tombstones` or `history`. */
function scalarOf(lines, key) {
  for (const line of lines) {
    if (line.startsWith(`${key} `)) return line.slice(key.length + 1);
  }
  return null;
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

  createCard(title, column = "todo") {
    return this._mutate(sdk.create(this.record, this.progress, this.history, title, column));
  }

  renameCard(id, title) {
    this._mutate(sdk.rename(this.record, this.progress, this.history, id, title));
  }

  deleteCard(id) {
    this._mutate(sdk.delete(this.record, this.progress, this.history, id));
  }

  moveCard(id, column) {
    this._mutate(sdk.moveCard(this.record, this.progress, this.history, id, column));
  }

  addTag(id, tag) {
    this._mutate(sdk.addTag(this.record, this.progress, this.history, id, tag));
  }

  removeTag(id, tag) {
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
    return sdk.syncRequest(this.record, this.progress);
  }

  /**
   * Answers another replica's request.  `peerCapability` is the capability
   * the caller verified for that requester's adapter (G04): `"v2"` gets the
   * v2 reply (the 0.2.0 behaviour and the default), `"v1"` or `"unknown"`
   * gets the v1 reply a legacy adapter can apply.  Omit it only when every
   * peer is known to run 0.2.0 or later.
   */
  answerSync(request, peerCapability = "v2") {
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
    this.record = parsed.record;
    this.progress = parsed.progress;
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
   */
  diagnostics() {
    const text = sdk.diagnostics(this.record, this.progress, this.history);
    if (text.startsWith("error")) {
      throw new Error(`moonbit-crdt SDK operation failed: ${text.trim()}`);
    }
    const lines = text.split("\n");
    return {
      writer: scalarOf(lines, "writer"),
      clock: Number(scalarOf(lines, "clock")),
      tombstones: Number(scalarOf(lines, "tombstones")),
      history: Number(scalarOf(lines, "history")),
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
   * The barrier this replica may already assume (RFC §4.3) as
   * `{ writer: seq }`.  A candidate only: certify it first.
   */
  compactionCandidate() {
    return parseBarrier(sdk.compactionCandidate(this.record, this.progress));
  }

  /**
   * Turns device reports into a barrier, or refuses (RFC §4.2).  Every writer
   * this replica knows about must have a report, every report must name a
   * verified v2 adapter, and the barrier is the minimum progress any report
   * shows.  Never returns `authorized` on a doubt; the state is not changed.
   *
   * @returns {{ authorized: boolean, reason: string, barrier: object, barrierText: string }}
   */
  certifyCompaction(members) {
    const reply = sdk.certify(this.record, this.progress, rosterText(members));
    if (reply.startsWith("refused ")) {
      return { authorized: false, reason: reply.slice("refused ".length).trimEnd(), barrier: {}, barrierText: "" };
    }
    if (!reply.startsWith("authorized\n")) {
      throw new Error(`moonbit-crdt SDK operation failed: ${reply.trim() || "(empty reply)"}`);
    }
    const text = reply.slice("authorized\n".length);
    return { authorized: true, reason: "", barrier: parseBarrier(text), barrierText: text };
  }

  /**
   * Compacts under a certified barrier: reclaims the tombstones it covers
   * and trims the own change log to it.  Takes the `barrier` object or the
   * `barrierText` of an authorized `certifyCompaction`.  Throws on a refusal
   * (a barrier this replica has not reached) and leaves the state untouched.
   *
   * @returns {{ tombstones: number, logEntries: number }}
   */
  compact(barrier) {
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
    const parsed = parseOk(
      sdk.trimHistory(this.record, this.progress, this.history, String(floor)),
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

  /** Restores a session from a previously stored triple. */
  static fromJSON(stored) {
    const session = Object.create(Session.prototype);
    session.record = stored.record;
    session.progress = stored.progress || "";
    session.history = stored.history || "";
    // The dropped-edit counter is per session lifetime and is not persisted.
    session.droppedEdits = 0;
    session.lastApply = null;
    return session;
  }
}

export const raw = sdk;
