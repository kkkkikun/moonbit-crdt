// Type definitions for the moonbit-crdt JS/TS SDK (S4-1).
//
// The SDK is a thin wrapper over the MoonBit core library: the same merge
// and sync semantics as the CLI and the browser host, driven by three
// persisted strings (record, progress, history) the caller owns.

export interface StoredSession {
  /** The local recovery record (writer identity, clock, board state). */
  record: string;
  /** The per-writer sync progress block. */
  progress: string;
  /** The retained change log, stored as one escaped line. */
  history: string;
}

/**
 * A stateful handle on one board document.  Every mutation and sync call
 * updates the stored triple in place; persist it with `toJSON` whenever
 * you need to survive a restart.
 */
export declare class Session {
  constructor(doc: string, writer: string);

  /** Creates a card and returns its stable id (`writer@time`). */
  createCard(title: string, column?: string): string;
  renameCard(id: string, title: string): void;
  deleteCard(id: string): void;
  moveCard(id: string, column: string): void;
  addTag(id: string, tag: string): void;
  removeTag(id: string, tag: string): void;

  /** One `column\tid\ttitle\ttags` line per visible card. */
  render(): string;
  cardCount(): number;
  /** The exchangeable snapshot (v1) another replica can merge. */
  snapshot(): string;

  /** The incremental sync request carrying this session's watermarks. */
  syncRequest(): string;
  /** Answers another replica's request (v2 protocol). */
  answerSync(request: string): string;
  /** Applies a reply; throws on a rejected reply, leaving state untouched. */
  applySync(reply: string): void;

  /** The stored triple, for persistence across restarts. */
  toJSON(): StoredSession;
  /** Restores a session from a previously stored triple. */
  static fromJSON(stored: StoredSession): Session;
}

/**
 * The raw functional API registered by the MoonBit bundle.  Every function
 * is pure over the record/progress/history triple and returns an envelope:
 * mutations return `ok\n[card <id>\n]<progress>history <payload>\nrecord\n<record>`,
 * `syncApply` returns `ok\n<progress>record\n<record>` or `error <reason>\n`.
 * Prefer the `Session` class unless you store the triple yourself.
 */
export declare const raw: {
  newSession(doc: string, writer: string): string;
  create(
    record: string,
    progress: string,
    history: string,
    title: string,
    column: string,
  ): string;
  rename(
    record: string,
    progress: string,
    history: string,
    id: string,
    title: string,
  ): string;
  delete(record: string, progress: string, history: string, id: string): string;
  moveCard(
    record: string,
    progress: string,
    history: string,
    id: string,
    column: string,
  ): string;
  addTag(
    record: string,
    progress: string,
    history: string,
    id: string,
    tag: string,
  ): string;
  removeTag(
    record: string,
    progress: string,
    history: string,
    id: string,
    tag: string,
  ): string;
  render(record: string): string;
  cardCount(record: string): number;
  snapshot(record: string): string;
  syncRequest(record: string, progress: string): string;
  syncAnswer(record: string, progress: string, history: string, request: string): string;
  syncApply(record: string, progress: string, reply: string): string;
};
