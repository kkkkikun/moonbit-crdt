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
//
// G04: certified compaction and capability-aware answers.
//
//   { kind: "hello", from, proto: 2 }     (sent before every request / pull)
//
// A peer is v2-capable once it announced `hello` with proto 2 or answered
// with a v2 reply; such a requester gets the v2 reply (barrier lines, v2
// payloads), any other requester gets the v1 reply a legacy adapter can
// apply.  Old hosts ignore the unknown `hello` kind and the unknown relay
// body, so they keep working unchanged.  The compaction panel (`?compact=1`)
// never derives a roster from who is online: the operator pastes one device
// report per device and the engine refuses when one is missing.  Certify
// only previews a barrier; Compact and Trim certify again inside the
// transaction that writes — on the stored state and the roster as they are
// at the click (G04-A) — so a barrier shown a moment ago is never applied as
// it was shown.
//
// G04-C: a stored record that does not decode is never written over.  The
// engine answers every operation that stores with `error <reason>` for it
// and says so on the status line where the saved state would be; such a
// device sends no sync request and answers no peer, so an empty board never
// poses as its state.  A writer that has run out of numbers gets an explicit
// `not saved: error clock exhausted: …` instead of an edit that silently
// never happened.  Nothing here resets a clock, picks a new identity or
// drops old data to keep a device writing.

(function () {
  const DB_PREFIX = "moonbit-crdt-web-";
  const STORE = "state";
  const KEY = "record";
  const PROGRESS_KEY = "progress";
  const HISTORY_KEY = "history";
  const WRITER_KEY = "moonbit-crdt.web.writer";
  const DROPPED_KEY = "moonbit-crdt.web.dropped.";
  const QUARANTINE_KEY = "moonbit-crdt.web.quarantine.";
  const CHANNEL = "moonbit-crdt-transport-v1";
  // G04: the relay body of a capability announcement.  0.2.0 relay clients
  // match request / pull / reply prefixes only, so they drop it silently.
  const HELLO_BODY = "moonboard-hello-v2";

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
  // G04: `?compact=1` shows the certified-compaction panel.
  const compactEnabled = params.get("compact") === "1";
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
  // G04: writers this host verified as v2-capable, the barrier the operator
  // last previewed on this device (shown, and what enables Compact — never
  // what Compact applies), and edits on deleted cards dropped by regression
  // resets (kept across reloads; diagnostics only).
  const peerV2 = new Set();
  let previewedBarrier = "";
  let droppedTotal = 0;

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
      // H12: the transport line says "relay connecting" from the moment the
      // socket is opened, not only after its first close — a handshake that
      // never completes raises no event at all.
      transportStatus();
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
          // members answer and any missed changes arrive incrementally.  A
          // new connection may reach peers that never saw our announcement.
          announceAndRequest();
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
      } else if (message.kind === "hello") {
        relay.send(relaySend(null, HELLO_BODY + " " + message.proto));
      }
      return;
    }
    if (channel) channel.postMessage(message);
  }

  // G04: tell the room which reply versions this adapter can apply.  Sent
  // once per connection — on boot, on a relay (re)join and when the user
  // switches the transport back on — not with every request: the relay
  // allows 20 frames per second per connection, and a burst of extra frames
  // would trip its rate limit and force a reconnect.  A peer that missed the
  // announcement learns the capability from the v2 header of any reply, and
  // a peer that joined later announces itself.
  function announce() {
    if (!online) return;
    transportSend({ kind: "hello", from: myWriter, proto: 2 });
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
    const barrierLines = [];
    // G04: the report lines `moonSyncApplyReport`, `moonCompact`,
    // `moonTrimHistory` and `moonImportSnapshot` add after `ok`.  A 0.2.0
    // envelope has none of them and reports zeros.  `moonCertifyAndCompact`
    // (G04-A) also names the barrier it ran under, one `barrier` line per
    // writer.
    const report = { fallback: 0, regressed: 0, dropped: 0, tombstones: 0, logEntries: 0 };
    let history = "";
    let card = "";
    let i = 1;
    for (; i < lines.length && lines[i] !== "record"; i = i + 1) {
      const line = lines[i];
      if (line.startsWith("progress ")) {
        progressLines.push(line);
      } else if (line.startsWith("barrier ")) {
        barrierLines.push(line.slice("barrier ".length));
      } else if (line.startsWith("history ")) {
        history = line.slice("history ".length);
      } else if (line.startsWith("card ")) {
        card = line.slice("card ".length);
      } else if (
        line.startsWith("fallback ") ||
        line.startsWith("regressed ") ||
        line.startsWith("dropped ")
      ) {
        const parts = line.split(" ");
        report[parts[0]] = Number(parts[1]);
      } else if (line.startsWith("report ")) {
        const parts = line.split(" ");
        report.tombstones = Number(parts[2]);
        report.logEntries = Number(parts[4]);
      } else {
        return { ok: false, error: "malformed apply envelope: " + line };
      }
    }
    if (lines[i] !== "record") {
      return { ok: false, error: "malformed apply envelope" };
    }
    report.barrier = barrierLines;
    return {
      ok: true,
      record: lines.slice(i + 1).join("\n"),
      progress: progressLines.length ? progressLines.join("\n") + "\n" : "",
      history: history,
      card: card,
      report: report,
    };
  }

  async function sendRequest() {
    if (!online) return;
    try {
      const state = await readState();
      const request = globalThis.moonSyncRequest(state.record, fallback, state.progress);
      // G04-C: no request from a stored record that does not decode — there
      // is nothing to ask with.
      if (request === "") {
        status("not synced: the stored record cannot be read");
        return;
      }
      transportSend({ kind: "sync-request", from: myWriter, request: request });
    } catch (error) {
      status("transport error: " + error);
    }
  }

  // G04: announce, then ask — the order matters, so the room knows our
  // capability before it has to answer us.
  function announceAndRequest() {
    announce();
    sendRequest();
  }

  // G04: a verified v2 requester gets the v2 reply; anyone else the v1 reply.
  async function answerRequest(message, withOwnRequest) {
    const state = await readState();
    const reply = globalThis.moonSyncAnswerFor(
      state.record, fallback, message.request, state.progress, state.history,
      peerV2.has(message.from)
    );
    // G04-C: a stored record that does not decode answers nothing — never
    // the empty board a fresh session would hold.
    if (reply === "") {
      status("not answered: the stored record cannot be read");
      return;
    }
    const payload = { kind: "sync-reply", from: myWriter, to: message.from, reply: reply };
    if (withOwnRequest) {
      payload.request = globalThis.moonSyncRequest(state.record, fallback, state.progress);
    }
    transportSend(payload);
  }

  // G04: what the last applied reply did, for the diagnostics line.
  function noteApply(report) {
    if (report.dropped > 0) {
      droppedTotal += report.dropped;
      try { localStorage.setItem(DROPPED_KEY + myWriter, String(droppedTotal)); } catch (e) {}
      status(
        "sync: " + report.dropped + " edit(s) on deleted cards were dropped" +
        " (total " + droppedTotal + ")"
      );
    }
    const el = document.getElementById("sync-report");
    if (el) {
      el.textContent =
        "last sync: fallback=" + report.fallback + " regressed=" + report.regressed +
        " dropped=" + report.dropped + " total=" + droppedTotal;
    }
  }

  // Parses the `have <writer> <seq>` lines of a sync request into a value
  // keyed by writer with no prototype: a writer may be called `__proto__`,
  // and a plain object would lose that key.  Each sequence number stays the
  // digits the requester sent.
  function requestHaves(request) {
    const haves = Object.create(null);
    for (const line of request.split("\n")) {
      const match = /^have (\S+) (\d+)$/.exec(line);
      if (match) {
        const writer = relayUnescape(match[1]);
        if (writer !== null) haves[writer] = match[2];
      }
    }
    return haves;
  }

  // How far this device has applied `writer`, as the digits the engine
  // prints.
  function syncedThrough(state, writer) {
    try {
      return String(globalThis.moonSyncSeen(state.record, fallback, writer, state.progress));
    } catch (e) {
      return "0";
    }
  }

  // `a > b` for two non-negative decimal integers given as text, compared
  // digit by digit: turning them into a Number would round anything beyond
  // 2^53.
  function seqGreater(a, b) {
    const x = String(a).replace(/^0+(?=\d)/, "");
    const y = String(b).replace(/^0+(?=\d)/, "");
    return x.length !== y.length ? x.length > y.length : x > y;
  }

  // The requester has applied changes of some other writer we have not: a
  // targeted pull would bring them over.
  function needsPull(request, state, selfWriter) {
    const haves = requestHaves(request);
    for (const writer of Object.keys(haves)) {
      if (writer === selfWriter) continue;
      if (seqGreater(haves[writer], syncedThrough(state, writer))) return true;
    }
    return false;
  }

  // A broadcast request over the relay: reply targeted at the requester, and
  // when the requester knows changes we lack, one targeted pull.  Pulls are
  // answered with a plain reply, closing the pair (see the header comment).
  async function answerRelayRequest(from, request) {
    const state = await readState();
    const reply = globalThis.moonSyncAnswerFor(
      state.record, fallback, request, state.progress, state.history, peerV2.has(from)
    );
    // G04-C: as in `answerRequest` — nothing is answered from a record that
    // does not decode.
    if (reply === "") {
      status("not answered: the stored record cannot be read");
      return;
    }
    transportSend({ kind: "sync-reply", from: myWriter, to: from, reply: reply });
    if (needsPull(request, state, myWriter)) {
      const pull = globalThis.moonSyncRequest(state.record, fallback, state.progress);
      transportSend({ kind: "pull", from: myWriter, to: from, request: pull });
    }
  }

  // G04: applies a reply, learns the responder's capability from a v2 header
  // and records what the reply did.  The retained change log is updated from
  // the envelope so a regression reset or re-acquired own operation persists
  // its trimmed log and floor.
  async function applyReply(from, reply) {
    if (reply.startsWith("moonboard-sync-reply-v2")) peerV2.add(from);
    let outcome = null;
    const result = await updateState(function (previous) {
      const envelope = globalThis.moonSyncApplyReport(
        previous.record, fallback, reply, previous.progress, previous.history
      );
      outcome = parseApplyEnvelope(envelope);
      if (!outcome.ok) return null;
      return { record: outcome.record, progress: outcome.progress, history: outcome.history };
    });
    if (!outcome || !outcome.ok) {
      status("sync rejected: " + (outcome ? outcome.error : "unknown"));
      return;
    }
    noteApply(outcome.report);
    if (result.next) {
      globalThis.moonRender(result.next.record, fallback, true);
    }
    refreshDiagnosticsIfEnabled();
  }

  // --- G04: the certified-compaction panel (`?compact=1`) -------------------
  // The operator drives every step: show this device's report, collect one
  // report per device, certify, compact.  Nothing here looks at `peerV2` or
  // at who is connected to build the roster.
  //
  // G04-A: Certify is a preview.  A barrier is good only for the state it
  // was computed on, and the operator may click Compact a minute later —
  // after a device joined the room, a sync moved the progress, or the roster
  // textarea was edited.  So Compact and Trim never apply what Certify
  // showed: inside the transaction that writes, they read the roster as it
  // is and certify it on the stored state as it is, and a refusal leaves
  // every stored byte untouched.

  function compactElement(id) {
    return document.getElementById(id);
  }

  async function refreshDiagnostics() {
    const state = await readState();
    const text = globalThis.moonDiagnostics(
      state.record, fallback, state.progress, state.history
    );
    const el = compactElement("diagnostics");
    if (el) el.textContent = text;
    return text;
  }

  // Keeps the panel's numbers honest after every stored change.
  function refreshDiagnosticsIfEnabled() {
    if (compactEnabled) refreshDiagnostics().catch(function () {});
  }

  async function showDeviceReport() {
    const state = await readState();
    // "v2": this adapter answers and applies v2 replies (verified by its
    // own registration); the operator still decides whom to trust it for.
    const report = globalThis.moonDeviceReport(state.record, fallback, state.progress, "v2");
    const el = compactElement("device-report-out");
    if (el) el.textContent = report;
    try { await navigator.clipboard.writeText(report); } catch (e) {}
  }

  // The roster as the textarea reads it right now.  Pasting one report after
  // another can lose the newline between them.  Writer ids contain no
  // spaces, so a `member` that does not start its line can only be that: put
  // the newline back.  Labels and numbers are never touched, and the engine
  // parser stays strict.
  function rosterText() {
    return compactElement("roster").value.replace(/([^\n])(member )/g, "$1\n$2");
  }

  async function certify() {
    const state = await readState();
    const reply = globalThis.moonCertify(state.record, fallback, state.progress, rosterText());
    const result = compactElement("certify-result");
    const compactButton = compactElement("compact");
    if (reply.startsWith("authorized\n")) {
      previewedBarrier = reply.slice("authorized\n".length);
      result.textContent =
        "authorized — barrier:\n" + (previewedBarrier || "(empty: nothing is covered yet)") +
        "\n(preview only: Compact certifies again on the state and reports as they are then)";
      compactButton.disabled = previewedBarrier === "";
    } else {
      previewedBarrier = "";
      result.textContent = reply.trim();
      compactButton.disabled = true;
    }
  }

  async function runReportOperation(label, transform) {
    let outcome = null;
    const result = await updateState(function (previous) {
      const envelope = transform(previous);
      outcome = parseApplyEnvelope(envelope);
      if (!outcome.ok) return null;
      return { record: outcome.record, progress: outcome.progress, history: outcome.history };
    });
    const target = compactElement("compact-report");
    if (!outcome || !outcome.ok) {
      // The engine's `refused <reason>` / `error <reason>` prefix says what
      // the label already says.
      const reason = outcome ? String(outcome.error).replace(/^(refused|error) /, "") : "unknown";
      target.textContent = label + " refused: " + reason + " (stored state unchanged)";
      return null;
    }
    globalThis.moonRender(result.next.record, fallback, true);
    return outcome.report;
  }

  async function compact() {
    if (!previewedBarrier) return;
    // The preview enables the click and nothing more: the barrier that is
    // applied is certified here, on the stored state as the transaction
    // reads it and on the roster as the textarea holds it.
    const report = await runReportOperation("compact", function (previous) {
      return globalThis.moonCertifyAndCompact(
        previous.record, fallback, previous.progress, previous.history, rosterText()
      );
    });
    // A preview is spent either way: after a refusal the operator must look
    // at the roster again, and after a compaction there is nothing left to
    // apply.
    previewedBarrier = "";
    compactElement("compact").disabled = true;
    if (!report) return;
    compactElement("compact-report").textContent =
      "compact: tombstones=" + report.tombstones + " log_entries=" + report.logEntries +
      " (barrier " + (report.barrier.length > 0 ? report.barrier.join(", ") : "empty") + ")";
    await refreshDiagnostics();
  }

  // The entry a barrier text carries for one writer, as digit text.
  function floorOf(writer, barrierText) {
    const own = new RegExp("^barrier " + writer.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") +
      " (\\d+)$", "m").exec(barrierText);
    return own ? own[1] : "";
  }

  async function trimLog() {
    // Trim only to what a certification covers for this own writer — as of
    // now.  The roster is certified inside the transaction, on the stored
    // state as it is; a preview shown earlier is not consulted.
    let outcome = null;
    const result = await updateState(function (previous) {
      const reply = globalThis.moonCertify(
        previous.record, fallback, previous.progress, rosterText()
      );
      if (!reply.startsWith("authorized\n")) {
        outcome = { error: reply.trim() };
        return null;
      }
      const floor = floorOf(myWriter, reply.slice("authorized\n".length));
      if (floor === "") {
        outcome = { error: "the certified barrier has no entry for " + myWriter +
          " (nothing of this writer's log is covered)" };
        return null;
      }
      const parsed = parseApplyEnvelope(globalThis.moonTrimHistory(
        previous.record, fallback, previous.progress, previous.history, floor
      ));
      outcome = parsed.ok ? { report: parsed.report, floor: floor } : { error: parsed.error };
      if (!parsed.ok) return null;
      return { record: parsed.record, progress: parsed.progress, history: parsed.history };
    });
    const target = compactElement("compact-report");
    if (!outcome.report) {
      target.textContent = "trim refused: " +
        String(outcome.error).replace(/^(refused|error) /, "") + " (stored state unchanged)";
      return;
    }
    const report = outcome.report;
    globalThis.moonRender(result.next.record, fallback, true);
    target.textContent =
      "trim to " + myWriter + "@" + outcome.floor + ": log_entries=" + report.logEntries +
      " tombstones=" + report.tombstones;
    await refreshDiagnostics();
  }

  async function importBackup() {
    const snapshot = compactElement("backup-text").value;
    const report = await runReportOperation("import", function (previous) {
      return globalThis.moonImportSnapshot(
        previous.record, fallback, previous.progress, previous.history, snapshot
      );
    });
    if (!report) return;
    compactElement("compact-report").textContent =
      "import: merged (dropped edits on deleted cards: " + report.dropped + ")";
    if (report.dropped > 0) {
      droppedTotal += report.dropped;
      try { localStorage.setItem(DROPPED_KEY + myWriter, String(droppedTotal)); } catch (e) {}
    }
    await refreshDiagnostics();
  }

  // G07-5 (D6): retain, isolate and explicitly merge backups without ever
  // deleting user backup files or auto-syncing them.
  function readQuarantine() {
    try {
      const raw = localStorage.getItem(QUARANTINE_KEY + myWriter);
      const parsed = raw ? JSON.parse(raw) : [];
      return Array.isArray(parsed) ? parsed : [];
    } catch (e) {
      return [];
    }
  }

  function writeQuarantine(items) {
    try {
      localStorage.setItem(QUARANTINE_KEY + myWriter, JSON.stringify(items));
    } catch (e) {}
  }

  function renderQuarantine(note) {
    const select = compactElement("quarantine-list");
    const mergeBtn = compactElement("quarantine-merge");
    const statusEl = compactElement("quarantine-status");
    if (!select || !mergeBtn || !statusEl) return;
    const items = readQuarantine();
    select.innerHTML = "";
    for (const item of items) {
      const opt = document.createElement("option");
      opt.value = item.label;
      opt.textContent = item.label + " (merged " + (item.mergedCount || 0) + "x)";
      select.appendChild(opt);
    }
    mergeBtn.disabled = items.length === 0;
    if (note) {
      statusEl.textContent = note;
    } else {
      statusEl.textContent =
        items.length === 0
          ? "quarantine: empty (no backups retained yet)"
          : "quarantine: " + items.length + " backup(s) retained in isolation";
    }
  }

  async function quarantineCurrentSnapshot() {
    const state = await readState();
    const snap = globalThis.moonSnapshotV2
      ? globalThis.moonSnapshotV2(state.record, fallback)
      : globalThis.moonSnapshot(state.record, fallback);
    if (!snap) {
      renderQuarantine("quarantine refused: stored record cannot be read");
      return;
    }
    const items = readQuarantine();
    const label = myWriter + "-backup-" + (items.length + 1);
    items.push({ label: label, snapshot: snap, mergedCount: 0 });
    writeQuarantine(items);
    renderQuarantine(
      "quarantined " + label + " (" + snap.length + " bytes); isolated, never auto-synced"
    );
  }

  async function mergeQuarantinedSelected() {
    const select = compactElement("quarantine-list");
    if (!select || !select.value) return;
    const label = select.value;
    const items = readQuarantine();
    const entry = items.find(function (item) { return item.label === label; });
    if (!entry) return;
    const report = await runReportOperation("quarantine-merge", function (previous) {
      return globalThis.moonImportSnapshot(
        previous.record, fallback, previous.progress, previous.history, entry.snapshot
      );
    });
    if (!report) return;
    entry.mergedCount = (entry.mergedCount || 0) + 1;
    writeQuarantine(items);
    if (report.dropped > 0) {
      droppedTotal += report.dropped;
      try { localStorage.setItem(DROPPED_KEY + myWriter, String(droppedTotal)); } catch (e) {}
    }
    renderQuarantine(
      "explicitly merged " + label + " (dropped edits: " + report.dropped +
      "; original backup kept in quarantine)"
    );
    await refreshDiagnostics();
  }

  function setupCompaction() {
    const panel = compactElement("compact-panel");
    if (!panel) return;
    panel.hidden = false;
    compactElement("delete-first").addEventListener("click", function () { mutate(3); });
    compactElement("device-report").addEventListener("click", function () {
      showDeviceReport().catch(function (error) { status("report error: " + error); });
    });
    compactElement("refresh-diag").addEventListener("click", function () {
      refreshDiagnostics().catch(function (error) { status("diagnostics error: " + error); });
    });
    compactElement("certify").addEventListener("click", function () {
      certify().catch(function (error) { status("certify error: " + error); });
    });
    compactElement("compact").addEventListener("click", function () {
      compact().catch(function (error) { status("compact error: " + error); });
    });
    compactElement("trim").addEventListener("click", function () {
      trimLog().catch(function (error) { status("trim error: " + error); });
    });
    compactElement("import-backup").addEventListener("click", function () {
      importBackup().catch(function (error) { status("import error: " + error); });
    });
    const qSave = compactElement("quarantine-save");
    if (qSave) {
      qSave.addEventListener("click", function () {
        quarantineCurrentSnapshot().catch(function (error) { status("quarantine error: " + error); });
      });
    }
    const qMerge = compactElement("quarantine-merge");
    if (qMerge) {
      qMerge.addEventListener("click", function () {
        mergeQuarantinedSelected().catch(function (error) { status("quarantine merge error: " + error); });
      });
    }
    renderQuarantine();
    refreshDiagnostics().catch(function () {});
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

    // G04: the dropped-edit diagnostic survives reloads; the panel is opt-in.
    try {
      droppedTotal = Number(localStorage.getItem(DROPPED_KEY + myWriter) || "0") || 0;
    } catch (e) {
      droppedTotal = 0;
    }
    if (compactEnabled) setupCompaction();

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
            // Back after a pause: peers that reloaded meanwhile do not know
            // this adapter yet.
            announceAndRequest();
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
          } else if (payload.startsWith(HELLO_BODY)) {
            // G04: the peer announced it applies v2 replies.
            peerV2.add(from);
          } else if (
            payload.startsWith("moonboard-sync-reply-v1") ||
            payload.startsWith("moonboard-sync-reply-v2")
          ) {
            applyReply(from, payload).catch(function (error) { status("sync error: " + error); });
          }
        });
        if (online) relay.setOnline(true);
      } else {
        try {
          channel = new BroadcastChannel(CHANNEL);
          channel.onmessage = function (event) {
            const message = event.data;
            if (!online || !message || message.from === myWriter) return;
            if (message.kind === "hello") {
              // G04: capability announcement; older kinds are unaffected.
              if (message.proto >= 2) peerV2.add(message.from);
            } else if (message.kind === "sync-request") {
              answerRequest(message, true).catch(function (error) {
                status("sync error: " + error);
              });
            } else if (message.kind === "sync-reply" && message.to === myWriter) {
              applyReply(message.from, message.reply)
                .then(function () {
                  if (message.request) return answerRequest(message, false);
                  return null;
                })
                .catch(function (error) { status("sync error: " + error); });
            }
          };
          if (online) announceAndRequest();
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
        if (!outcome.ok) {
          // G04-C: the engine's reason — this writer has no number left, or
          // the stored record does not decode — is what the user has to see.
          // Throwing abandons the transaction before anything was put.
          throw new Error(String(outcome.error));
        }
        return { record: outcome.record, progress: outcome.progress, history: outcome.history };
      });
      globalThis.moonRender(result.next.record, fallback, true);
      await sendRequest();
      refreshDiagnosticsIfEnabled();
    } catch (error) {
      const state = await readState().catch(function () { return { record: "" }; });
      globalThis.moonRender(state.record, fallback, false);
      // The engine's reason itself — "not saved: error clock exhausted: …" —
      // rather than the Error object's "Error: " in front of it.
      status("not saved: " + (error && error.message ? error.message : error));
    }
  }

  window.addEventListener("DOMContentLoaded", boot);
})();
