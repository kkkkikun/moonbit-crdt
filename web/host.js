// IndexedDB + incremental-sync transport orchestration for the browser host.
//
// B02: the whole read-modify-write is one transaction on the "state" store:
//
//   read record + progress  ->  MoonBit transform  ->  write both  ->  commit
//
// IndexedDB serialises readwrite transactions for the same store across tabs,
// so two tabs of the same configuration cannot read the same clock twice.  The
// UI shows "saved" only after the transaction's `oncomplete` fires; an abort
// leaves the stored state untouched and shows "not saved".
//
// S1-2: the per-writer sync progress is stored next to the record in the same
// transaction, so a restarted tab keeps its watermarks and does not fall back
// to a full snapshot.  The retained change log is stored the same way, so a
// rebuilt session can answer incrementally instead of always falling back.
//
// S1-3: with `?sync=1` the page joins a BroadcastChannel and exchanges
// incremental sync messages instead of full snapshots:
//
//   A: { kind: "sync-request", from, request }
//   B: { kind: "sync-reply",   from, to, reply, request }   (reply + own pull)
//   A: { kind: "sync-reply",   from, to, reply }            (no further pull)
//
// The third message closes the pair without looping.  Replies are addressed to
// the requester, because a reply is computed against that requester's progress.
// Unknown message kinds are ignored, so a late message from an older transport
// cannot remove cards.

(function () {
  const DB_PREFIX = "moonbit-crdt-web-";
  const STORE = "state";
  const KEY = "record";
  const PROGRESS_KEY = "progress";
  const HISTORY_KEY = "history";
  const WRITER_KEY = "moonbit-crdt.web.writer";
  const CHANNEL = "moonbit-crdt-transport-v1";

  const params = new URLSearchParams(location.search);
  const injected = params.get("writer") || "";
  const simulateFailure = params.get("failtx") === "1";
  const syncEnabled = params.get("sync") === "1";
  let online = syncEnabled && params.get("offline") !== "1";
  let fallback = "";
  let myWriter = "";
  let dbPromise = null;
  let channel = null;

  function storeWriter(id) {
    try { localStorage.setItem(WRITER_KEY, id); } catch (e) {}
  }

  function fallbackWriter() {
    if (injected) {
      storeWriter(injected);
      return injected;
    }
    let stored = "";
    try { stored = localStorage.getItem(WRITER_KEY) || ""; } catch (e) {}
    if (!stored) {
      stored = "web-" + Math.random().toString(36).slice(2, 10);
      storeWriter(stored);
    }
    return stored;
  }

  function openDb(writer) {
    return new Promise(function (resolve, reject) {
      const request = indexedDB.open(DB_PREFIX + writer, 1);
      request.onupgradeneeded = function () {
        if (!request.result.objectStoreNames.contains(STORE)) {
          request.result.createObjectStore(STORE);
        }
      };
      request.onsuccess = function () { resolve(request.result); };
      request.onerror = function () { reject(request.error); };
    });
  }

  function db() {
    if (!dbPromise) dbPromise = openDb(fallback);
    return dbPromise;
  }

  function requestValue(request) {
    return new Promise(function (resolve, reject) {
      request.onsuccess = function () { resolve(request.result); };
      request.onerror = function () { reject(request.error); };
    });
  }

  function transactionDone(tx) {
    return new Promise(function (resolve, reject) {
      tx.oncomplete = function () { resolve(); };
      tx.onerror = function () { reject(tx.error); };
      tx.onabort = function () { reject(tx.error || new Error("transaction aborted")); };
    });
  }

  function status(text) {
    const el = document.getElementById("status");
    if (el) el.textContent = text;
  }

  function transportStatus() {
    const el = document.getElementById("transport-status");
    if (el) el.textContent = online ? "transport online" : "transport offline";
  }

  async function readState() {
    const database = await db();
    const tx = database.transaction(STORE, "readonly");
    const store = tx.objectStore(STORE);
    const record = (await requestValue(store.get(KEY))) || "";
    const progress = (await requestValue(store.get(PROGRESS_KEY))) || "";
    const history = (await requestValue(store.get(HISTORY_KEY))) || "";
    return { record: record, progress: progress, history: history };
  }

  // `transform(previous)` returns `{ record, progress, history }` to store, or
  // `null` to leave the stored state untouched.
  async function updateState(transform) {
    const database = await db();
    const tx = database.transaction(STORE, "readwrite");
    const store = tx.objectStore(STORE);
    const previous = {
      record: (await requestValue(store.get(KEY))) || "",
      progress: (await requestValue(store.get(PROGRESS_KEY))) || "",
      history: (await requestValue(store.get(HISTORY_KEY))) || "",
    };
    let next;
    try {
      next = transform(previous);
    } catch (error) {
      tx.abort();
      throw error;
    }
    if (next) {
      store.put(next.record, KEY);
      store.put(next.progress, PROGRESS_KEY);
      store.put(next.history, HISTORY_KEY);
    }
    if (simulateFailure) {
      tx.abort();
      await transactionDone(tx);
      throw new Error("simulated transaction failure");
    }
    await transactionDone(tx);
    return { previous: previous, next: next };
  }

  function parseApplyEnvelope(envelope) {
    const lines = envelope.split("\n");
    if (lines[0] !== "ok") {
      return { ok: false, error: envelope.trim() };
    }
    const progressLines = [];
    let i = 1;
    while (i < lines.length && lines[i].startsWith("progress ")) {
      progressLines.push(lines[i]);
      i = i + 1;
    }
    let history = "";
    if (i < lines.length && lines[i].startsWith("history ")) {
      history = lines[i].slice("history ".length);
      i = i + 1;
    }
    if (lines[i] !== "record") {
      return { ok: false, error: "malformed apply envelope" };
    }
    return {
      ok: true,
      record: lines.slice(i + 1).join("\n"),
      progress: progressLines.length ? progressLines.join("\n") + "\n" : "",
      history: history,
    };
  }

  async function sendRequest() {
    if (!online || !channel) return;
    try {
      const state = await readState();
      channel.postMessage({
        kind: "sync-request",
        from: myWriter,
        request: globalThis.moonSyncRequest(state.record, fallback, state.progress),
      });
    } catch (error) {
      status("transport error: " + error);
    }
  }

  async function answerRequest(message, withOwnRequest) {
    const state = await readState();
    const reply = globalThis.moonSyncAnswer(
      state.record, fallback, message.request, state.progress, state.history
    );
    const payload = { kind: "sync-reply", from: myWriter, to: message.from, reply: reply };
    if (withOwnRequest) {
      payload.request = globalThis.moonSyncRequest(state.record, fallback, state.progress);
    }
    channel.postMessage(payload);
  }

  async function applyReply(reply) {
    let outcome = null;
    const result = await updateState(function (previous) {
      const envelope = globalThis.moonSyncApply(previous.record, fallback, reply, previous.progress);
      outcome = parseApplyEnvelope(envelope);
      if (!outcome.ok) return null;
      return { record: outcome.record, progress: outcome.progress, history: previous.history };
    });
    if (!outcome || !outcome.ok) {
      status("sync rejected: " + (outcome ? outcome.error : "unknown"));
      return;
    }
    if (result.next) {
      globalThis.moonRender(result.next.record, fallback, true);
    }
  }

  async function boot() {
    fallback = fallbackWriter();
    let record = "";
    try {
      const state = await readState();
      record = state.record;
      myWriter = record ? globalThis.moonWriter(record, fallback) : fallback;
      globalThis.moonRender(record, fallback, record !== "");
    } catch (error) {
      myWriter = fallback;
      status("storage unavailable: " + error);
      globalThis.moonRender("", fallback, false);
    }

    document.getElementById("add").addEventListener("click", function () { mutate(0); });
    document.getElementById("rename").addEventListener("click", function () { mutate(1); });
    document.getElementById("move").addEventListener("click", function () { mutate(2); });

    const download = document.getElementById("download-trace");
    if (download) {
      download.addEventListener("click", function () {
        // The downloaded text is the application trace; the preview is the
        // same trace replayed by the MoonBit engine, so the browser shows the
        // expected fields the CLI and reference model must reproduce.
        const trace = globalThis.moonTrace();
        const preview = document.getElementById("trace-preview");
        if (preview) preview.textContent = globalThis.moonTraceReplay();
        const blob = new Blob([trace], { type: "text/plain;charset=utf-8" });
        const url = URL.createObjectURL(blob);
        const link = document.createElement("a");
        link.href = url;
        link.download = "moonboard-trace.txt";
        link.click();
        setTimeout(function () { URL.revokeObjectURL(url); }, 1000);
        status("trace downloaded (" + blob.size + " bytes)");
      });
    }

    if (syncEnabled) {
      const transportLine = document.getElementById("transport-line");
      if (transportLine) transportLine.hidden = false;
      const toggle = document.getElementById("online");
      if (toggle) {
        toggle.checked = online;
        toggle.addEventListener("change", function () {
          online = toggle.checked;
          transportStatus();
          if (online) sendRequest();
        });
      }
      const sync = document.getElementById("sync");
      if (sync) sync.addEventListener("click", function () { sendRequest(); });
      transportStatus();
      try {
        channel = new BroadcastChannel(CHANNEL);
        channel.onmessage = function (event) {
          const message = event.data;
          if (!online || !message || message.from === myWriter) return;
          if (message.kind === "sync-request") {
            answerRequest(message, true).catch(function (error) {
              status("sync error: " + error);
            });
          } else if (message.kind === "sync-reply" && message.to === myWriter) {
            applyReply(message.reply)
              .then(function () {
                if (message.request) return answerRequest(message, false);
                return null;
              })
              .catch(function (error) { status("sync error: " + error); });
          }
        };
        if (online) sendRequest();
      } catch (error) {
        status("transport unavailable: " + error);
      }
    }
  }

  async function mutate(op) {
    status("saving…");
    try {
      const result = await updateState(function (previous) {
        const envelope = globalThis.moonMutateState(
          previous.record, fallback, previous.progress, previous.history, op
        );
        const outcome = parseApplyEnvelope(envelope);
        if (!outcome.ok) return null;
        return { record: outcome.record, progress: outcome.progress, history: outcome.history };
      });
      globalThis.moonRender(result.next.record, fallback, true);
      await sendRequest();
    } catch (error) {
      const state = await readState().catch(function () { return { record: "" }; });
      globalThis.moonRender(state.record, fallback, false);
      status("not saved: " + error);
    }
  }

  window.addEventListener("DOMContentLoaded", boot);
})();
