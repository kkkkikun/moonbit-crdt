// Certified compaction through the public SDK (G04).
//
// This flow is shared by the Node example (`compact.mjs`) and the browser
// example (`compact.html`).  Every step goes through the `Session` class and
// asserts concrete values — titles, columns, presence, barrier numbers,
// report counts — so a wrong merge result cannot pass as "converged".
//
// The story: three devices share a board; one deletes a card; the operator
// collects a confirmation from every device and certifies a barrier; the
// tombstone is reclaimed only when every confirmation is present and every
// adapter is verified v2.  An old backup restored on a new device edits the
// deleted card offline: when it reconnects it gets one full snapshot, the
// edit on the deleted card is dropped and counted, the edits on live cards
// survive, and the next exchange is incremental again.
//
// Three barriers are kept apart (G04-A):
//   * `compactionCandidate()` — what this device alone may assume.  Nobody
//     else confirmed anything; it is never applied in a room of several
//     devices.
//   * `certifyCompaction(reports)` — a preview of the barrier the reports
//     authorize, good for the state at that call only.
//   * `certifyAndCompact(reports)` — the default: certify and compact in the
//     same operation, so nothing can change in between and a refusal changes
//     nothing.
// `compact(barrier)` stays as the trusted primitive that applies a barrier
// without asking where it came from.

/** Both sides pull once; `answerSync` without a capability answers v2. */
function pair(a, b) {
  a.applySync(b.answerSync(a.syncRequest()));
  b.applySync(a.answerSync(b.syncRequest()));
}

/** `{ writer: seq }` entries sorted by writer, as `writer=seq; …` text. */
function show(barrier) {
  return Object.keys(barrier)
    .sort()
    .map((writer) => `${writer}=${barrier[writer]}`)
    .join("; ");
}

/**
 * Runs the example.  `check(condition, message)` throws on a false
 * condition; `equal(actual, expected, message)` compares values.  Returns
 * the lines to print.
 */
export function runCompactionExample(Session, check, equal) {
  const out = [];
  const log = (line) => out.push(line);
  const doc = "sdk-compaction";

  // --- a board three devices share ------------------------------------------
  const alice = new Session(doc, "alice");
  const bob = new Session(doc, "bob");
  const carol = new Session(doc, "carol");
  const x = alice.createCard("X", "todo");
  pair(alice, bob);
  pair(alice, carol);
  const y = bob.createCard("Y", "todo");
  pair(alice, bob);
  pair(bob, carol);
  const w = carol.createCard("W", "todo");
  pair(alice, carol);
  pair(bob, carol);
  const backup = carol.snapshotV2();
  const staleBob = { writer: "bob", capability: "v2", progress: bob.toJSON().progress };
  alice.deleteCard(x);
  pair(alice, bob);
  pair(alice, carol);
  check(!bob.render().includes(x) && !carol.render().includes(x), "the delete must reach bob and carol");
  check(alice.diagnostics().tombstones === 1, "one tombstone before compaction");
  log(`before: tombstones=${alice.diagnostics().tombstones} history=${alice.diagnostics().history}`);

  const devices = [alice, bob, carol];
  const reports = (capabilityFor) =>
    devices.map((device) => ({
      writer: device.writer,
      capability: capabilityFor(device),
      progress: device.toJSON().progress,
    }));

  // --- 2. a missing confirmation is refused, nothing changes -----------------
  const before = alice.snapshotV2();
  const beforeStored = JSON.stringify(alice.toJSON());
  const missing = alice.certifyAndCompact([reports(() => "v2")[0], reports(() => "v2")[2]]);
  check(!missing.compacted && /bob/.test(missing.reason), `a roster without bob must be refused: ${missing.reason}`);
  check(
    alice.snapshotV2() === before && JSON.stringify(alice.toJSON()) === beforeStored,
    "a refusal must not change the state",
  );
  log(`missing confirmation: refused (${missing.reason})`);

  // --- 3. an unknown or v1 adapter is refused and gets the v1 reply ----------
  const unknown = alice.certifyAndCompact(reports((d) => (d === bob ? "unknown" : "v2")));
  check(!unknown.compacted && /unknown/.test(unknown.reason), `unknown capability must be refused: ${unknown.reason}`);
  const legacy = alice.certifyAndCompact(reports((d) => (d === bob ? "v1" : "v2")));
  check(!legacy.compacted && /v1/.test(legacy.reason), `a v1 adapter must be refused: ${legacy.reason}`);
  check(alice.snapshotV2() === before && alice.diagnostics().tombstones === 1, "refusals keep the tombstone");
  const request = bob.syncRequest();
  const v1 = alice.answerSync(request, "v1");
  check(v1.startsWith("moonboard-sync-reply-v1\n") && !v1.includes("compact "), "a v1 peer gets a v1 reply");
  check(alice.answerSync(request, "unknown").startsWith("moonboard-sync-reply-v1\n"), "an unknown peer gets a v1 reply");
  check(alice.answerSync(request).startsWith("moonboard-sync-reply-v2\n"), "the default answer is still v2");
  pair(alice, bob);
  check(alice.render() === bob.render(), "the degraded path still converges");
  log(`unknown capability: refused (${unknown.reason})`);
  log(`v1 adapter: refused (${legacy.reason}); v1 reply header=${v1.split("\n")[0]}`);

  // --- a stale confirmation keeps the tombstone -----------------------------
  const stale = alice.certifyAndCompact([reports(() => "v2")[0], staleBob, reports(() => "v2")[2]]);
  check(stale.compacted && stale.barrier.alice === 1, `a stale report lowers the barrier: ${stale.barrierText}`);
  equal(stale.tombstones, 0, "a delete outside the barrier is not reclaimed");
  check(alice.diagnostics().tombstones === 1 && !alice.render().includes(x), "the tombstone stays and X stays hidden");
  log(`stale confirmation: barrier ${show(stale.barrier)} -> tombstones=${stale.tombstones}`);

  // --- 1. every device confirmed through a verified v2 adapter ---------------
  pair(alice, bob);
  const candidate = alice.compactionCandidate();
  equal(show(candidate), "alice=4; bob=2; carol=3", "what this device alone may assume happens to equal the barrier here");
  const certified = alice.certifyCompaction(reports(() => "v2"));
  check(certified.authorized, `complete confirmation must authorize: ${certified.reason}`);
  equal(certified.barrier.alice, 4, "barrier covers the delete alice@4");
  equal(certified.barrier.bob, 2, "barrier covers bob@2");
  equal(certified.barrier.carol, 3, "barrier covers carol@3");
  equal(certified.barrierText, "barrier alice 4\nbarrier bob 2\nbarrier carol 3", "the preview's object and text agree");
  const compacted = alice.certifyAndCompact(reports(() => "v2"));
  check(compacted.compacted, `the same reports certify again when nothing moved: ${compacted.reason}`);
  equal(compacted.tombstones, 1, "the covered tombstone is reclaimed");
  equal(compacted.barrierText, certified.barrierText, "the barrier applied is the one just certified, as text");
  equal(show(compacted.barrier), "alice=4; bob=2; carol=3", "…and as an object");
  equal(alice.diagnostics().tombstones, 0, "no tombstone is left");
  check(!alice.snapshotV2().includes("del ") && alice.snapshotV2().includes("compact alice 4"), "the v2 snapshot carries the barrier, not the tombstone");
  equal(alice.render(), `todo\t${y}\tY\t\ntodo\t${w}\tW\t`, "the live cards and fields are intact");
  log(`complete confirmation: barrier ${show(certified.barrier)}`);
  log(`compact: tombstones=${compacted.tombstones} logEntries=${compacted.logEntries}`);

  // --- G04-A: a barrier shown a moment ago is never applied as shown ---------
  // Its own board, so the story above keeps its numbers.  The operator
  // previews a certification; before Compact is clicked a third device joins
  // the room and writes.  The previewed barrier knows nothing about that
  // writer: applying it as shown would reclaim the tombstone while a device
  // that confirmed nothing still holds the card.
  const pia = new Session("sdk-stale-preview", "pia");
  const roy = new Session("sdk-stale-preview", "roy");
  const q = pia.createCard("Q", "todo");
  pair(pia, roy);
  pia.deleteCard(q);
  pair(pia, roy);
  const room = [pia, roy];
  const roomReports = () =>
    room.map((device) => ({ writer: device.writer, capability: "v2", progress: device.toJSON().progress }));
  const shown = pia.certifyCompaction(roomReports());
  check(shown.authorized && show(shown.barrier) === "pia=2; roy=1", `the preview covers the delete: ${shown.barrierText}`);
  const sam = new Session("sdk-stale-preview", "sam");
  const s = sam.createCard("S", "todo");
  pair(pia, sam);
  check(pia.render().includes(s), "pia learned sam's card — and sam's writer");
  const afterJoin = JSON.stringify(pia.toJSON());
  const staleShown = pia.certifyAndCompact(roomReports());
  check(
    !staleShown.compacted && /sam/.test(staleShown.reason),
    `a writer learned since the preview must be refused: ${staleShown.reason}`,
  );
  equal(staleShown.tombstones, 0, "a refusal reclaims nothing");
  check(JSON.stringify(pia.toJSON()) === afterJoin && pia.diagnostics().tombstones === 1, "the refusal changes no stored byte");
  // The trusted primitive, on a throwaway copy, for contrast only: it
  // applies a barrier as it is given.  This is exactly why a host compacts
  // through `certifyAndCompact` and keeps `compact` for a barrier it
  // certified elsewhere on state it knows has not moved.
  const copy = Session.fromJSON(JSON.parse(afterJoin));
  equal(copy.compact(shown.barrier).tombstones, 1, "compact() does not ask — it reclaims under the stale barrier");
  const other = Session.fromJSON(JSON.parse(afterJoin));
  equal(other.compact(pia.compactionCandidate()).tombstones, 1, "…nor about a candidate barrier");
  // The same call with the new device's report certifies and reclaims.
  const fresh = pia.certifyCompaction([
    ...roomReports(),
    { writer: sam.writer, capability: "v2", progress: sam.toJSON().progress },
  ]);
  room.push(sam);
  const done = pia.certifyAndCompact(roomReports());
  check(done.compacted, `with every device's report the same call compacts: ${done.reason}`);
  equal(done.tombstones, 1, "the tombstone is reclaimed once every device confirmed");
  equal(done.barrierText, fresh.barrierText, "object and text agree with a preview taken right before");
  // roy has not seen sam and sam has not seen roy, so neither confirms the
  // other's writer: the barrier holds the one entry every report agrees on.
  equal(done.barrierText, "barrier pia 2", "the barrier holds exactly what every report confirms");
  equal(pia.diagnostics().tombstones, 0, "no tombstone is left");
  log(`stale preview: refused (${staleShown.reason})`);
  log(`with the new device's report: barrier ${show(done.barrier)} -> tombstones=${done.tombstones}`);

  // --- 6/7. the old backup restored on a new device --------------------------
  alice.moveCard(y, "done");
  const dana = new Session(doc, "dana");
  const imported = dana.importSnapshot(backup);
  equal(imported.droppedEdits, 0, "a plain import drops nothing");
  equal(dana.writer, "dana", "the new device keeps its own identity");
  check(dana.render().includes(`todo\t${x}\tX\t`), "the backup still shows the deleted card");
  dana.renameCard(x, "X2");
  dana.renameCard(y, "Y2");

  // --- 9. restart from storage keeps the identity ----------------------------
  const stored = JSON.parse(JSON.stringify(dana.toJSON()));
  const dana2 = Session.fromJSON(stored);
  equal(dana2.writer, "dana", "the restarted device keeps its writer");
  equal(dana2.render(), dana.render(), "the restarted device shows the same board");

  // --- 4. one full snapshot, a reset, and the diagnostic count ---------------
  const first = alice.answerSync(dana2.syncRequest());
  check(first.includes("fallback 1") && first.includes("snapshot "), "the first reply is one full snapshot");
  const firstReport = dana2.applySyncReport(first);
  equal(firstReport.fallback, true, "fallback reported");
  equal(firstReport.regressed, true, "regression reported");
  equal(firstReport.droppedEdits, 1, "the edit on the deleted card is counted");
  equal(dana2.droppedEdits, 1, "the session total is one dropped edit");
  check(!dana2.render().includes(x), "the deleted card does not come back");
  dana2.renameCard(x, "still gone");
  check(!dana2.render().includes("still gone"), "the deleted card cannot be edited");
  equal(dana2.render(), `done\t${y}\tY2\t\ntodo\t${w}\tW\t`, "the live card keeps its offline title and alice's column");
  log(`old backup on a new device: fallback=${firstReport.fallback} regressed=${firstReport.regressed} dropped=${firstReport.droppedEdits}`);
  log(`view after reconnect: ${dana2.render().trimEnd().replace(/\n/g, " | ")}`);

  // --- 5. the next exchange is incremental again -----------------------------
  const second = alice.answerSync(dana2.syncRequest());
  check(second.includes("fallback 0") && !second.includes("snapshot "), "the second reply is incremental");
  const secondReport = dana2.applySyncReport(second);
  equal(secondReport.regressed, false, "no second reset");
  equal(secondReport.droppedEdits, 0, "nothing else is dropped");
  const fromDana = dana2.createCard("From Dana", "todo");
  equal(fromDana, "dana@6", "the new device writes under its own identity, strictly later");
  pair(alice, dana2);
  check(alice.render().includes("From Dana"), "the new device's edit reaches alice");
  equal(alice.render(), dana2.render(), "both devices render the same board");
  equal(alice.snapshotV2(), dana2.snapshotV2(), "both devices share one v2 snapshot");
  log(`after recovery: second reply incremental, ${fromDana} reaches both devices, views equal`);

  // --- history trimming needs no barrier -------------------------------------
  const trimA = new Session("sdk-trim", "t-a");
  const trimB = new Session("sdk-trim", "t-b");
  trimA.createCard("First", "todo");
  trimA.createCard("Second", "todo");
  pair(trimA, trimB);
  const trimmed = trimA.trimHistory(1);
  equal(trimmed.logEntries, 1, "one confirmed log entry is dropped");
  equal(trimA.diagnostics().tombstones, 0, "trimming never touches tombstones");
  trimA.createCard("Third", "todo");
  pair(trimA, trimB);
  equal(trimB.render(), trimA.render(), "a peer behind the floor recovers through a full snapshot");

  // --- 0.2.0 compatibility ---------------------------------------------------
  equal(Object.keys(alice.toJSON()).join(","), "record,progress,history", "toJSON keeps its three keys");
  const reply = trimA.answerSync(trimB.syncRequest());
  const viaOld = Session.fromJSON(trimB.toJSON());
  viaOld.applySync(reply);
  check(viaOld.render() === trimB.render(), "applySync behaves as in 0.2.0");

  log("[ok] certified compaction: refused when unconfirmed, reclaimed when complete, old backup recovers without resurrecting the deleted card");
  log("[ok] certify and compact in one call: a preview is never applied as shown — a device that joined since makes the same call refuse and change nothing");
  return out;
}
