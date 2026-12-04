// IndexedDB orchestration for the browser host (B02).
//
// The whole read-modify-write is one transaction on the "state" store:
//
//   read the local record  ->  MoonBit mutate(record, writer, op)
//   ->  write the new record  ->  commit
//
// IndexedDB serialises readwrite transactions for the same store across tabs,
// so two tabs of the same configuration cannot read the same clock twice.  The
// UI shows "saved" only after the transaction's `oncomplete` fires; an abort
// leaves the stored record untouched and shows "not saved".

(function () {
  const DB_NAME = "moonbit-crdt-web";
  const STORE = "state";
  const KEY = "record";
  const params = new URLSearchParams(location.search);
  const injected = params.get("writer") || "";
  const simulateFailure = params.get("failtx") === "1";

  function fallbackWriter() {
    if (injected) {
      try { localStorage.setItem("moonbit-crdt.web.writer", injected); } catch (e) {}
      return injected;
    }
    try { return localStorage.getItem("moonbit-crdt.web.writer") || ""; }
    catch (e) { return ""; }
  }

  function openDb() {
    return new Promise(function (resolve, reject) {
      const request = indexedDB.open(DB_NAME, 1);
      request.onupgradeneeded = function () {
        if (!request.result.objectStoreNames.contains(STORE)) {
          request.result.createObjectStore(STORE);
        }
      };
      request.onsuccess = function () { resolve(request.result); };
      request.onerror = function () { reject(request.error); };
    });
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

  let dbPromise = null;
  function db() {
    if (!dbPromise) dbPromise = openDb();
    return dbPromise;
  }

  async function boot() {
    const writer = fallbackWriter();
    try {
      const database = await db();
      const tx = database.transaction(STORE, "readonly");
      const record = (await requestValue(tx.objectStore(STORE).get(KEY))) || "";
      globalThis.moonRender(record, writer, record !== "");
    } catch (error) {
      status("storage unavailable: " + error);
      globalThis.moonRender("", writer, false);
    }
    document.getElementById("add").addEventListener("click", function () { mutate(0); });
    document.getElementById("rename").addEventListener("click", function () { mutate(1); });
    document.getElementById("move").addEventListener("click", function () { mutate(2); });
  }

  async function mutate(op) {
    status("saving…");
    let previous = "";
    try {
      const database = await db();
      const tx = database.transaction(STORE, "readwrite");
      const store = tx.objectStore(STORE);
      previous = (await requestValue(store.get(KEY))) || "";
      const next = globalThis.moonMutate(previous, fallbackWriter(), op);
      store.put(next, KEY);
      if (simulateFailure) {
        tx.abort();
        await transactionDone(tx);
        throw new Error("simulated transaction failure");
      }
      await transactionDone(tx);
      globalThis.moonRender(next, fallbackWriter(), true);
    } catch (error) {
      globalThis.moonRender(previous, fallbackWriter(), false);
      status("not saved: " + error);
    }
  }

  window.addEventListener("DOMContentLoaded", boot);
})();
