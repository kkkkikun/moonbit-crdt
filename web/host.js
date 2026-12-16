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
//
// S2-3: with `?relay=ws://host:port/ws` the same two message kinds travel as
// relay frames instead (docs/RELAY_RFC.md §6): a sync-request is a broadcast
// `send`, a sync-reply is a targeted `send <to>`; the payload is the same
// single-line escaped text.  The BroadcastChannel third message (the
// piggybacked request) becomes a targeted frame whose body starts with
// `moonboard-pull-v1`; a pull is answered with one plain reply and nothing
// else, so the exchange terminates instead of ping-ponging.  A broadcast
// request is answered with a reply plus, when the requester has seen changes
// of some writer we have not, one targeted pull.  Reconnect follows RFC §5
// (backoff + jitter, 1 s start, 30 s cap; `error replaced` stops the client).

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
  // S2-3: `?relay=ws://host:port/ws` routes the same sync messages through a
  // relay frame transport instead of a BroadcastChannel; `?relaytoken=` is the
  // deployment token (empty = local development).  The room is the board's
  // document id in cmd/web/main.mbt (RELAY_RFC §2: room = doc id).
  const relayUrl = params.get("relay") || "";
  const relayToken = params.get("relaytoken") || "";
  const RELAY_ROOM = "web-board";
  // A targeted frame whose body starts with this carries a piggybacked sync
  // request (the BroadcastChannel third message, RELAY_RFC §6): the receiver
  // answers with a plain reply and nothing else, which terminates the pair.
  const PULL_HEADER = "moonboard-pull-v1\n";
  let online = (syncEnabled || relayUrl !== "") && params.get("offline") !== "1";
  let fallback = "";
  let myWriter = "";
  let dbPromise = null;
  let channel = null;
  let relay = null;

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
    if (!el) return;
    if (!online) {
      el.textContent = "transport offline";
      return;
    }
    if (relay) {
      el.textContent = relay.joined() ? "relay joined" : "relay connecting";
    } else {
      el.textContent = "transport online";
    }
  }

  // --- relay frame transport (S2-3) ---
  // The relay envelope is `moonbit-crdt-relay-v1` (docs/RELAY_RFC.md): a
  // sync-request is broadcast, a sync-reply is a targeted `send`, and the
  // payload is the same single-line escaped text the core's escape_field
  // produces.  Reconnect: exponential backoff + jitter, 1 s start, x2, 30 s
  // cap; `error replaced` stops this client for good (another live
  // connection owns this (room, peer)).
  const RELAY_ESCAPE = new Map([
    ["%", "%25"], [" ", "%20"], ["\t", "%09"], ["\n", "%0A"],
    ["\r", "%0D"], [";", "%3B"], ["=", "%3D"], ["|", "%7C"], [",", "%2C"],
  ]);
  const RELAY_UNESCAPE = new Map([...RELAY_ESCAPE].map(([c, e]) => [e, c]));

  function relayEscape(text) {
    let out = "";
    for (const ch of text) out += RELAY_ESCAPE.get(ch) || ch;
    return out;
  }

  function relayUnescape(text) {
    let out = "";
    let i = 0;
    while (i < text.length) {
      if (text[i] === "%") {
        const ch = RELAY_UNESCAPE.get(text.slice(i, i + 3));
        if (ch === undefined) return null;
        out += ch;
        i += 3;
      } else {
        out += text[i];
        i += 1;
      }
    }
    return out;
  }

  function relayFrame(lines) {
    return "moonbit-crdt-relay-v1\n" + lines.join("\n") + "\nend\n";
  }

  function relaySend(to, body) {
    const head = to ? ["send " + to, "body " + relayEscape(body)]
                    : ["send", "body " + relayEscape(body)];
    return relayFrame(head);
  }

  function parseRelayFrame(text) {
    const lines = text.split("\n");
    if (lines[0] !== "moonbit-crdt-relay-v1") return null;
    if (lines[1] === "ok") return { kind: "ok" };
    if (lines[1].startsWith("error ")) return { kind: "error", reason: lines[1].slice(6) };
    if (lines[1].startsWith("from ")) {
      const body = lines[2] && lines[2].startsWith("body ")
        ? relayUnescape(lines[2].slice(5)) : null;
      if (body === null) return null;
      return { kind: "from", from: lines[1].slice(5), body: body };
    }
    return null;
  }

  function startRelay(onMessage) {
    let ws = null;
    let joined = false;
    let stopped = true;
    let replaced = false;
    let delay = 1000;
    let timer = null;

    function closeWs() {
      if (ws) {
        try {
          if (joined && ws.readyState === 1) ws.send(relayFrame(["bye"]));
        } catch (e) {}
        try { ws.close(); } catch (e) {}
        ws = null;
      }
      joined = false;
      transportStatus();
    }

    function schedule() {
      if (stopped || replaced || timer) return;
      const wait = delay * (0.5 + Math.random());
      status("relay: reconnecting in " + (wait / 1000).toFixed(1) + "s");
      timer = setTimeout(function () {
        timer = null;
        delay = Math.min(delay * 2, 30000);
        connect();
      }, wait);
    }

    function connect() {
      if (stopped || replaced || ws) return;
      let socket;
      try { socket = new WebSocket(relayUrl); } catch (e) { schedule(); return; }
      ws = socket;
      socket.onopen = function () {
        if (socket !== ws) return;
        try {
          socket.send(relayFrame(["join " + RELAY_ROOM + " " + myWriter + " " + relayToken]));
        } catch (e) { closeWs(); schedule(); }
      };
      socket.onmessage = function (event) {
        if (socket !== ws) return;
        const frame = parseRelayFrame(String(event.data));
        if (!frame) return;
        if (frame.kind === "ok") {
          delay = 1000;
          joined = true;
          transportStatus();
          status("relay joined " + relayUrl);
          // RFC §5: a (re)join broadcasts the own request, so the room's
          // members answer and any missed changes arrive incrementally.
          sendRequest();
        } else if (frame.kind === "error") {
          console.log("[relay] error " + frame.reason);
          if (frame.reason === "replaced") {
            replaced = true;
            status("relay: replaced by a newer connection, transport stopped");
            closeWs();
          } else {
            closeWs();
            schedule();
          }
        } else if (frame.kind === "from") {
          onMessage(frame.from, frame.body);
        }
      };
      socket.onclose = function () {
        if (socket !== ws) return;
        ws = null;
        joined = false;
        transportStatus();
        schedule();
      };
      socket.onerror = function () { /* onclose follows */ };
    }

    return {
      joined: function () { return joined; },
      setOnline: function (on) {
        stopped = !on;
        if (on) { connect(); } else { closeWs(); }
      },
      send: function (frame) {
        if (ws && joined && ws.readyState === 1) {
          try { ws.send(frame); } catch (e) { closeWs(); schedule(); }
        }
      },
      close: function () {
        replaced = true;
        if (timer) { clearTimeout(timer); timer = null; }
        closeWs();
      },
    };
  }

  function transportSend(message) {
    if (relay) {
      if (message.kind === "sync-request") {
        relay.send(relaySend(null, message.request));
      } else if (message.kind === "sync-reply") {
        relay.send(relaySend(message.to, message.reply));
      } else if (message.kind === "pull") {
        relay.send(relaySend(message.to, PULL_HEADER + message.request));
      }
      return;
    }
    if (channel) channel.postMessage(message);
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
    if (!online) return;
    try {
      const state = await readState();
      transportSend({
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
    transportSend(payload);
  }

  // Parses the `have <writer> <seq>` lines of a sync request.
  function requestHaves(request) {
    const haves = {};
    for (const line of request.split("\n")) {
      const match = /^have (\S+) (\d+)$/.exec(line);
      if (match) {
        const writer = relayUnescape(match[1]);
        if (writer !== null) haves[writer] = Number(match[2]);
      }
    }
    return haves;
  }

  function syncedThrough(state, writer) {
    try {
      return Number(globalThis.moonSyncSeen(state.record, fallback, writer, state.progress));
    } catch (e) {
      return 0;
    }
  }

  // The requester has applied changes of some other writer we have not: a
  // targeted pull would bring them over.
  function needsPull(request, state, selfWriter) {
    const haves = requestHaves(request);
    for (const writer in haves) {
      if (writer === selfWriter) continue;
      if (haves[writer] > syncedThrough(state, writer)) return true;
    }
    return false;
  }

  // A broadcast request over the relay: reply targeted at the requester, and
  // when the requester knows changes we lack, one targeted pull.  Pulls are
  // answered with a plain reply, closing the pair (see the header comment).
  async function answerRelayRequest(from, request) {
    const state = await readState();
    const reply = globalThis.moonSyncAnswer(
      state.record, fallback, request, state.progress, state.history
    );
    transportSend({ kind: "sync-reply", from: myWriter, to: from, reply: reply });
    if (needsPull(request, state, myWriter)) {
      const pull = globalThis.moonSyncRequest(state.record, fallback, state.progress);
      transportSend({ kind: "pull", from: myWriter, to: from, request: pull });
    }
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

    const recovery = document.getElementById("download-recovery");
    if (recovery) {
      recovery.addEventListener("click", function () {
        // F02: the recovery trace carries its own checkpoints; the preview is
        // the replay with the certified barrier, fallback reason, dropped
        // count and final fields, so a third party can compare them with the
        // CLI on the downloaded file.
        const trace = globalThis.moonRecoveryTrace();
        const preview = document.getElementById("recovery-preview");
        if (preview) preview.textContent = globalThis.moonRecoveryReplay();
        const blob = new Blob([trace], { type: "text/plain;charset=utf-8" });
        const url = URL.createObjectURL(blob);
        const link = document.createElement("a");
        link.href = url;
        link.download = "moonboard-recovery-trace.txt";
        link.click();
        setTimeout(function () { URL.revokeObjectURL(url); }, 1000);
        status("recovery trace downloaded (" + blob.size + " bytes)");
      });
    }

    if (syncEnabled || relayUrl !== "") {
      const transportLine = document.getElementById("transport-line");
      if (transportLine) transportLine.hidden = false;
      const toggle = document.getElementById("online");
      if (toggle) {
        toggle.checked = online;
        toggle.addEventListener("change", function () {
          online = toggle.checked;
          transportStatus();
          if (relay) {
            relay.setOnline(online);
          } else if (online) {
            sendRequest();
          }
        });
      }
      const sync = document.getElementById("sync");
      if (sync) sync.addEventListener("click", function () { sendRequest(); });
      transportStatus();
      if (relayUrl !== "") {
        relay = startRelay(function (from, payload) {
          if (!online) return;
          if (payload.startsWith("moonboard-sync-request-v1")) {
            answerRelayRequest(from, payload).catch(function (error) {
              status("sync error: " + error);
            });
          } else if (payload.startsWith(PULL_HEADER)) {
            answerRequest({ from: from, request: payload.slice(PULL_HEADER.length) }, false)
              .catch(function (error) { status("sync error: " + error); });
          } else if (payload.startsWith("moonboard-sync-reply-v1")) {
            applyReply(payload).catch(function (error) { status("sync error: " + error); });
          }
        });
        if (online) relay.setOnline(true);
      } else {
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
