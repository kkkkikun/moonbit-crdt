// IndexedDB + full-snapshot transport orchestration for the browser host.
//
// B02: the whole read-modify-write is one transaction on the "state" store:
//
//   read the local record  ->  MoonBit mutate(record, writer, op)
//   ->  write the new record  ->  commit
//
// IndexedDB serialises readwrite transactions for the same store across tabs,
// so two tabs of the same configuration cannot read the same clock twice.  The
// UI shows "saved" only after the transaction's `oncomplete` fires; an abort
// leaves the stored record untouched and shows "not saved".
//
// B03: with `?sync=1` the page joins a BroadcastChannel and exchanges the
// *exchangeable document snapshot* only (never the local identity record).
// `moonMerge` reuses the core board merge.  The "transport online" switch
// drops messages; reconnecting broadcasts the current full state.  Merging a
// state that does not change the local record does not rebroadcast, so two
// peers converge without a message loop.

(function () {
  const DB_PREFIX = "moonbit-crdt-web-";
  const STORE = "state";
  const KEY = "record";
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

  async function readRecord() {
    const database = await db();
    const tx = database.transaction(STORE, "readonly");
    return (await requestValue(tx.objectStore(STORE).get(KEY))) || "";
  }

  async function updateRecord(transform) {
    const database = await db();
    const tx = database.transaction(STORE, "readwrite");
    const store = tx.objectStore(STORE);
    const previous = (await requestValue(store.get(KEY))) || "";
    let next;
    try {
      next = transform(previous);
    } catch (error) {
      tx.abort();
      throw error;
    }
    store.put(next, KEY);
    if (simulateFailure) {
      tx.abort();
      await transactionDone(tx);
      throw new Error("simulated transaction failure");
    }
    await transactionDone(tx);
    return { previous, next };
  }

  async function broadcast() {
    if (!online || !channel) return;
    try {
      const record = await readRecord();
      channel.postMessage({
        writer: myWriter,
        snapshot: globalThis.moonSnapshot(record, fallback),
      });
    } catch (error) {
      status("transport error: " + error);
    }
  }

  async function mergeRemote(snapshot) {
    try {
      const result = await updateRecord(function (record) {
        return globalThis.moonMerge(record, fallback, snapshot);
      });
      globalThis.moonRender(result.next, fallback, true);
      if (result.next !== result.previous) {
        await broadcast();
      }
    } catch (error) {
      status("merge failed: " + error);
    }
  }

  async function boot() {
    fallback = fallbackWriter();
    let record = "";
    try {
      record = await readRecord();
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
          if (online) broadcast();
        });
      }
      const sync = document.getElementById("sync");
      if (sync) sync.addEventListener("click", function () { broadcast(); });
      transportStatus();
      try {
        channel = new BroadcastChannel(CHANNEL);
        channel.onmessage = function (event) {
          const message = event.data;
          if (!online || !message || message.writer === myWriter) return;
          mergeRemote(message.snapshot);
        };
        if (online) broadcast();
      } catch (error) {
        status("transport unavailable: " + error);
      }
    }
  }

  async function mutate(op) {
    status("saving…");
    try {
      const result = await updateRecord(function (record) {
        return globalThis.moonMutate(record, fallback, op);
      });
      globalThis.moonRender(result.next, fallback, true);
      await broadcast();
    } catch (error) {
      const record = await readRecord().catch(function () { return ""; });
      globalThis.moonRender(record, fallback, false);
      status("not saved: " + error);
    }
  }

  window.addEventListener("DOMContentLoaded", boot);
})();
