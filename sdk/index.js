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

import "./dist/sdk.js";

const sdk = globalThis.moonbitCrdtSDK;
if (!sdk) {
  throw new Error("moonbit-crdt SDK bundle did not register (is sdk/dist/sdk.js up to date?)");
}

function parseOk(text) {
  const lines = String(text).split("\n");
  if (lines[0] !== "ok") {
    throw new Error(`moonbit-crdt SDK operation failed: ${lines[0] || "(empty reply)"}`);
  }
  const progress = [];
  let history = "";
  let card = "";
  let i = 1;
  for (; i < lines.length && lines[i] !== "record"; i += 1) {
    const line = lines[i];
    if (line.startsWith("progress ")) {
      progress.push(line);
    } else if (line.startsWith("history ")) {
      history = line.slice("history ".length);
    } else if (line.startsWith("card ")) {
      card = line.slice("card ".length);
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
  };
}

export class Session {
  constructor(doc, writer) {
    this.record = sdk.newSession(doc, writer);
    this.progress = "";
    this.history = "";
  }

  _mutate(envelope) {
    const parsed = parseOk(envelope);
    this.record = parsed.record;
    this.progress = parsed.progress;
    this.history = parsed.history;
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

  answerSync(request) {
    return sdk.syncAnswer(this.record, this.progress, this.history, request);
  }

  applySync(reply) {
    const parsed = parseOk(sdk.syncApply(this.record, this.progress, reply));
    this.record = parsed.record;
    this.progress = parsed.progress;
  }

  toJSON() {
    return { record: this.record, progress: this.progress, history: this.history };
  }

  static fromJSON(stored) {
    const session = Object.create(Session.prototype);
    session.record = stored.record;
    session.progress = stored.progress || "";
    session.history = stored.history || "";
    return session;
  }
}

export const raw = sdk;
