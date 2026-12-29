// Type definitions for the moonbit-crdt JS/TS SDK (S4-1, G04).
//
// The SDK is a thin wrapper over the MoonBit core library: the same merge
// and sync semantics as the CLI and the browser host, driven by three
// persisted strings (record, progress, history) the caller owns.
//
// G04 adds certified compaction.  The 0.2.0 surface is unchanged: the new
// members are additive, and `toJSON()` keeps its three keys.  The default is
// `Session.certifyAndCompact`: certify and compact in one operation.

export interface StoredSession {
  /** The local recovery record (writer identity, clock, board state). */
  record: string;
  /** The per-writer sync progress block. */
  progress: string;
  /** The retained change log, stored as one escaped line. */
  history: string;
}

/**
 * A sequence number going into the SDK: an exact non-negative integer.  A
 * `number` must be a safe integer — `Number.MAX_SAFE_INTEGER` (2^53 - 1) or
 * less; 2^53 and above throw a `RangeError` instead of being rounded to a
 * neighbour.  A `bigint` or a decimal digit string carries any Int64.
 */
export type SeqInput = number | bigint | string;

/**
 * How far one replica has applied each writer's operations, as
 * `progress <writer> <seq>` lines (the `progress` string of a stored
 * session).
 */
export type ProgressText = string;

/**
 * `writer` -> highest applied sequence number.  Every writer-keyed value the
 * SDK returns has **no prototype**: a writer may be called `__proto__`,
 * `constructor`, `toString` or `hasOwnProperty`, such a name is an ordinary
 * key, and a writer that is absent reads as `undefined`.  Read these with
 * `Object.keys`, `Object.entries` or `Object.hasOwn` — `value.hasOwnProperty`
 * does not exist on them.  A sequence number beyond
 * `Number.MAX_SAFE_INTEGER` throws a `RangeError` instead of being rounded;
 * `raw.diagnostics`, `raw.compactionCandidate`, `raw.certify` and
 * `raw.certifyAndCompact` return the exact text.
 */
export type Progress = Record<string, number>;

/** A progress block handed to the SDK, keyed by writer. */
export type ProgressInput = Record<string, SeqInput>;

/** The adapter capability the caller verified for one device. */
export type AdapterCapability = "v2" | "v1" | "unknown";

/**
 * One device's confirmation for a certification (RFC §4.2).  `progress` is
 * what that device reported — its own `progress` block or the same data as
 * an object.  The operator supplies one report per device; nothing in the
 * SDK infers a roster from who is online.  An object literal cannot hold a
 * `__proto__` key: name such a writer through `Object.fromEntries` or
 * `JSON.parse`.
 */
export interface DeviceReport {
  writer: string;
  /** Verified adapter capability of the device; defaults to `"unknown"`. */
  capability?: AdapterCapability;
  progress: ProgressText | ProgressInput;
}

/**
 * `writer` -> certified sequence number.  Keyed by writer without a
 * prototype, like `Progress`.
 */
export type Barrier = Record<string, number>;

/** A barrier handed to the SDK: the object or the barrier text. */
export type BarrierInput = Record<string, SeqInput>;

export interface CompactionReport {
  /** Tombstones the certified barrier covered and the compaction removed. */
  tombstones: number;
  /** Own change-log entries removed up to the barrier or floor. */
  logEntries: number;
}

export interface Certification {
  /** True only when every known writer confirmed through a verified v2 adapter. */
  authorized: boolean;
  /** Empty when authorized; otherwise the reason reclamation must wait. */
  reason: string;
  /** The certified barrier; empty when refused. */
  barrier: Barrier;
  /** The barrier as `barrier <writer> <seq>` lines; empty when refused. */
  barrierText: string;
}

/** What one `certifyAndCompact` call did. */
export interface CertifiedCompaction extends CompactionReport {
  /** True when the certification succeeded and the compaction ran. */
  compacted: boolean;
  /** Empty when compacted; otherwise the certification's reason. */
  reason: string;
  /** The barrier that was certified and applied; empty when nothing ran. */
  barrier: Barrier;
  /** The same barrier as `barrier <writer> <seq>` lines; empty when nothing ran. */
  barrierText: string;
}

/** What applying a reply did to this replica. */
export interface ApplyReport {
  /** The reply was one full snapshot rather than per-card changes. */
  fallback: boolean;
  /** This replica was below the reply's barrier and was reset (RFC §5.1). */
  regressed: boolean;
  /** Own post-barrier edits on deleted cards the reset discarded (RFC §5.3). */
  droppedEdits: number;
}

export interface Diagnostics {
  writer: string;
  /** The clock as an exact Number; throws a `RangeError` beyond `Number.MAX_SAFE_INTEGER`. */
  clock: number;
  /** Tombstones the board currently carries. */
  tombstones: number;
  /** Entries in the retained change log. */
  history: number;
  /** Own watermarks; the writers that must confirm a compaction. */
  progress: Progress;
  /** The barrier this replica already compacted under. */
  barrier: Barrier;
}

/** One backup retained in isolation (G07-5 / RFC §9 D6). */
export interface QuarantinedBackup {
  label: string;
  kind: "record" | "snapshot";
  backup: string;
  mergedCount: number;
}

/** Input entry passed to `Session.restoreFromBackup(..., { quarantine })`. */
export type QuarantineInput =
  | { label: string; snapshot: string }
  | { label: string; record: string };

/** Options for `Session.restoreFromBackup`. */
export interface RestoreBackupOptions {
  quarantine?: QuarantineInput[];
}

/** Result of explicitly merging one quarantined backup (G07-5). */
export interface QuarantineMergeReport {
  label: string;
  droppedEdits: number;
  cardsBefore: number;
  cardsAfter: number;
  tombstonesBefore: number;
  tombstonesAfter: number;
}

/**
 * A stateful handle on one board document.  Every mutation and sync call
 * updates the stored triple in place; persist it with `toJSON` whenever
 * you need to survive a restart.
 *
 * Every write (`createCard` … `removeTag`) throws when the engine refuses it
 * for a reason this writer cannot fix by retrying (G04-C): this writer has no
 * number left (`error clock exhausted: …`, `error tag counter exhausted: …`)
 * or the stored record does not decode (`error undecodable record`).  The
 * throw comes before anything is taken over, so `toJSON()` still returns
 * what the session had.
 */
export declare class Session {
  constructor(doc: string, writer: string);

  /** This device's writer id. */
  get writer(): string;
  /**
   * Own edits on deleted cards that regression resets discarded, added up
   * over this session's lifetime (not persisted by `toJSON`).
   */
  droppedEdits: number;
  /** The report of the last `applySync`/`applySyncReport`, or null. */
  lastApply: ApplyReport | null;
  /** True while recovering under a new writer identity (G07). */
  recovering: boolean;

  /** Creates a card and returns its stable id (`writer@time`). */
  createCard(title: string, column?: string): string;
  /** Throws like `createCard` when this writer has no number left. */
  renameCard(id: string, title: string): void;
  /** Throws like `createCard` when this writer has no number left. */
  deleteCard(id: string): void;
  /** Throws like `createCard` when this writer has no number left. */
  moveCard(id: string, column: string): void;
  /** Throws like `createCard` when the clock or this writer's tag counter is at the largest Int64. */
  addTag(id: string, tag: string): void;
  /** Throws like `createCard` when this writer has no number left. */
  removeTag(id: string, tag: string): void;

  /** One `column\tid\ttitle\ttags` line per visible card; "" for an undecodable record. */
  render(): string;
  /** Visible cards; 0 for an undecodable record. */
  cardCount(): number;
  /** The exchangeable snapshot (v1) another replica can merge; "" for an undecodable record. */
  snapshot(): string;
  /** The v2 exchangeable snapshot: carries the barrier and tombstone writers. */
  snapshotV2(): string;

  /** The incremental sync request carrying this session's watermarks. */
  syncRequest(): string;
  /**
   * Answers another replica's request.  `peerCapability` is the capability
   * the caller verified for that requester's adapter: `"v2"` (the 0.2.0
   * behaviour and the default) gets the v2 reply, `"v1"` or `"unknown"` gets
   * the v1 reply a legacy adapter can apply.  Omit it only when every peer
   * is known to run 0.2.0 or later.
   */
  answerSync(request: string, peerCapability?: AdapterCapability): string;
  /** Applies a reply; throws on a rejected reply, leaving state untouched. */
  applySync(reply: string): void;
  /**
   * Applies a reply and reports what it did.  Throws on a rejected reply,
   * leaving state untouched.
   */
  applySyncReport(reply: string): ApplyReport;

  /** Writer, clock, tombstone and history counts, own progress and barrier. */
  diagnostics(): Diagnostics;
  /** This device's report for the operator (`capability` defaults to `"v2"`). */
  deviceReport(capability?: AdapterCapability): string;
  /** The barrier this replica may already assume (RFC §4.3); certify it first. */
  compactionCandidate(): Barrier;
  /**
   * Previews a certification: turns device reports into the barrier they
   * would authorize, or refuses with the reason.  Never authorizes on a doubt
   * and never changes the state.  `barrier` and `barrierText` say the same
   * thing.  The barrier is good for the state at this call only: apply it
   * with `certifyAndCompact`, which certifies again on the state as it is
   * then.  Throws a `RangeError` when a certified sequence number is beyond
   * `Number.MAX_SAFE_INTEGER` (`raw.certify` returns the exact text).
   */
  certifyCompaction(members: DeviceReport[]): Certification;
  /**
   * The default (G04-A): certify the device reports and, when every member
   * confirmed, reclaim the tombstones the certified barrier covers and trim
   * the own change log to it — in the same operation, on the state as it is
   * at this call.  The barrier is computed here, never taken from an earlier
   * `certifyCompaction`, so a device added or progress lost since a preview
   * is refused instead of compacted past.  A refusal is returned, not
   * thrown, and leaves the session exactly as it was.
   */
  certifyAndCompact(members: DeviceReport[]): CertifiedCompaction;
  /**
   * The trusted primitive: compacts under a barrier the caller certified
   * elsewhere, as the `barrier` object or the `barrierText` of an authorized
   * `certifyCompaction`.  It does not certify — a barrier previewed a moment
   * ago may be stale for the state as it is now — so prefer
   * `certifyAndCompact`.  Throws on a refusal and leaves the state untouched.
   */
  compact(barrier: BarrierInput | string): CompactionReport;
  /**
   * Drops retained change-log entries up to `floor`.  No barrier is needed;
   * pass only what the peers confirmed.  A `number` beyond
   * `Number.MAX_SAFE_INTEGER` throws a `RangeError`; pass a `bigint` or a
   * digit string for such a floor.
   */
  trimHistory(floor: SeqInput): CompactionReport;
  /**
   * Merges an exchangeable snapshot (v1 or v2) — the way a new device starts
   * from a backup; it keeps its own writer identity.  Throws when the
   * snapshot is rejected and leaves the state untouched.
   */
  importSnapshot(snapshot: string): { droppedEdits: number };

  /** The stored triple, for persistence across restarts. */
  toJSON(): StoredSession;
  /**
   * Restores a session from a previously stored triple.  The triple is taken
   * as it is and checked when it is used: `diagnostics()` and every write
   * throw for a record that does not decode (G04-C — a clock that is
   * negative or beyond Int64, a truncated file), and nothing overwrites it.
   * `render()`, `cardCount()` and `snapshot()` answer for an empty board in
   * that case, as in 0.2.0: they are no proof that the record was read.  A
   * record at the largest clock decodes and exports; its writes throw.
   */
  static fromJSON(stored: StoredSession): Session;
  /**
   * Restores an old backup or saturated-clock record under a fresh writer
   * identity in recovery mode (G07-1/2/3/6).  Writes, compaction and outgoing
   * sync replies are blocked until `finishRecovery()`.
   */
  static restoreFromBackup(
    storedOrRecord: StoredSession | string,
    newWriter: string,
    options?: RestoreBackupOptions,
  ): Session;
  /** Exits recovery mode after full merges with peers have completed. */
  finishRecovery(): void;
  /** Stores a backup in isolation without applying or syncing it (G07-5). */
  quarantineBackup(label: string, backupText: string): void;
  /** Lists all retained quarantined backups (never auto-deleted). */
  listQuarantinedBackups(): QuarantinedBackup[];
  /** Explicitly merges one named quarantined backup, keeping the original intact. */
  mergeQuarantinedBackup(label: string): QuarantineMergeReport;
}

/** Adapter capability labels a device report may name. */
export declare const CAPABILITIES: readonly AdapterCapability[];

/**
 * The raw functional API registered by the MoonBit bundle.  Every function
 * is pure over the record/progress/history triple and returns an envelope:
 * mutations return `ok\n[card <id>\n]<progress>history <payload>\nrecord\n<record>`,
 * `syncApply` returns `ok\n<progress>record\n<record>` or `error <reason>\n`.
 * A write this writer has no number left for (G04-C), or any write on a
 * record that does not decode, returns `error <reason>\n` alone: keep the
 * triple as it is.  Prefer the `Session` class unless you store the triple
 * yourself.
 */
export declare const raw: {
  newSession(doc: string, writer: string): string;
  /** `error undecodable record` or `error clock exhausted: …` alone when the write is refused (G04-C). */
  create(
    record: string,
    progress: string,
    history: string,
    title: string,
    column: string,
  ): string;
  /** Refusals as for `create`. */
  rename(
    record: string,
    progress: string,
    history: string,
    id: string,
    title: string,
  ): string;
  /** Refusals as for `create`. */
  delete(record: string, progress: string, history: string, id: string): string;
  /** Refusals as for `create`. */
  moveCard(
    record: string,
    progress: string,
    history: string,
    id: string,
    column: string,
  ): string;
  /** Refusals as for `create`, plus `error tag counter exhausted: …`. */
  addTag(
    record: string,
    progress: string,
    history: string,
    id: string,
    tag: string,
  ): string;
  /** Refusals as for `create`. */
  removeTag(
    record: string,
    progress: string,
    history: string,
    id: string,
    tag: string,
  ): string;
  /** Visible cards, or "" for an undecodable record. */
  render(record: string): string;
  /** Visible cards, or 0 for an undecodable record. */
  cardCount(record: string): number;
  /** v1 exchange snapshot, or "" for an undecodable record. */
  snapshot(record: string): string;
  /** Sync request, or "" for an undecodable record. */
  syncRequest(record: string, progress: string): string;
  /** Sync reply, or "" for an undecodable record. */
  syncAnswer(record: string, progress: string, history: string, request: string): string;
  syncApply(record: string, progress: string, reply: string): string;

  // --- G04: certified compaction -------------------------------------------
  /** v2 exchange snapshot, or "" for an undecodable record. */
  snapshotV2(record: string): string;
  /**
   * `writer`, `clock`, `tombstones`, `history` lines, then the progress
   * block and `barrier <writer> <seq>` lines; `error undecodable record`.
   */
  diagnostics(record: string, progress: string, history: string): string;
  /** `barrier <writer> <seq>` lines of the candidate barrier, or "". */
  compactionCandidate(record: string, progress: string): string;
  /** `member <writer> <capability>` plus the own progress block, or "". */
  deviceReport(record: string, progress: string, capability: string): string;
  /**
   * `authorized\nbarrier <writer> <seq>…` or one `refused <reason>` line.
   * The record is not modified.
   */
  certify(record: string, progress: string, roster: string): string;
  /**
   * Certifies the roster and compacts in the same operation (G04-A), on the
   * triple as it is given.  The mutation envelope with
   * `report tombstones <n> log_entries <m>` and the
   * `barrier <writer> <seq>` lines it ran under after `ok`, or one
   * `refused <reason>` line with the triple untouched.
   */
  certifyAndCompact(
    record: string,
    progress: string,
    history: string,
    roster: string,
  ): string;
  /**
   * Mutation envelope with `report tombstones <n> log_entries <m>` after
   * `ok`, or `error <reason>` with the triple untouched.  The trusted
   * primitive — it does not certify; prefer `certifyAndCompact`.
   */
  compact(
    record: string,
    progress: string,
    history: string,
    barrierText: string,
  ): string;
  /** Same envelope as `compact` for a change-log trim to `floorText`. */
  trimHistory(
    record: string,
    progress: string,
    history: string,
    floorText: string,
  ): string;
  /**
   * Mutation envelope with `dropped <n>` after `ok`, or `error <reason>`
   * with the triple untouched.
   */
  importSnapshot(
    record: string,
    progress: string,
    history: string,
    snapshot: string,
  ): string;
  /**
   * v2 reply for a verified `"v2"` peer; v1 reply for `"v1"`, `"unknown"`
   * or any other label.
   */
  syncAnswerFor(
    record: string,
    progress: string,
    history: string,
    request: string,
    peer: string,
  ): string;
  /**
   * `ok\nfallback <0|1>\nregressed <0|1>\ndropped <n>\n<progress>record\n<record>`
   * or `error <reason>`.
   */
  syncApplyReport(
    record: string,
    progress: string,
    history: string,
    reply: string,
  ): string;
  /**
   * Restores an old local recovery record under a fresh writer identity
   * (G07-1/6).  Returns the mutation envelope or `error <reason>`.
   */
  restoreAsRecovery(record: string, newWriter: string): string;
};
