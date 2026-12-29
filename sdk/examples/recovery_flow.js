// Shared G07 recovery-safety & backup-quarantine flow (Node and browser).
//
// Walks every G07 rule through the public JS SDK API:
//   1. G07-1 / G07-2 / G07-3: restore old backup under fresh writer -> writes
//      and sync serving blocked -> pull-only empty-progress full merge ->
//      finishRecovery -> new write gets fresh id without sequence reuse;
//   2. G07-5 (D6): post-rollback backup is retained in quarantine, never
//      auto-synced or deleted, and merged only on explicit operator request;
//   3. G07-4 (D5): certification refuses when a writer provably present in
//      the board is omitted from the roster;
//   4. G07-6: saturated-clock session recovers writability via fresh writer.

function assert(cond, msg) {
  if (!cond) throw new Error(`assertion failed: ${msg}`);
}

function assertThrows(fn, substr, msg) {
  let threw = false;
  try {
    fn();
  } catch (err) {
    threw = true;
    const text = err && err.message ? err.message : String(err);
    assert(text.includes(substr), `${msg}: expected "${substr}" in "${text}"`);
  }
  assert(threw, `${msg}: expected throw`);
}

export function runRecoveryFlow(Session) {
  const lines = [];

  // --- 1. G07-1/2/3: backup recovery under fresh writer --------------------
  const a = new Session("g07-demo", "A");
  const b = new Session("g07-demo", "B");
  const x = a.createCard("X", "todo");
  assert(x === "A@1", "expected A@1");
  const s1 = a.toJSON();
  const y = a.createCard("Y", "todo");
  assert(y === "A@2", "expected A@2");
  b.applySync(a.answerSync(b.syncRequest()));
  assert(b.render().includes("A@2\tY"), "B received A@2");

  // Restore s1 under fresh writer A2 (same writer or empty refused).
  assertThrows(() => Session.restoreFromBackup(s1, "A"), "distinct", "same writer refused");
  const a2 = Session.restoreFromBackup(s1, "A2");
  assert(a2.recovering === true, "A2 enters recovering mode");
  assert(a2.writer === "A2", "A2 writer is A2");

  // Writes and serving are blocked while recovering.
  const snapBefore = a2.snapshotV2();
  assertThrows(() => a2.createCard("Z", "todo"), "recovering", "write blocked while recovering");
  assert(a2.snapshotV2() === snapBefore, "refused write left state untouched");
  const refusedReply = a2.answerSync(b.syncRequest());
  assert(refusedReply.includes("error recovering"), "recovering session refuses sync serving");
  const bSnapBefore = b.snapshotV2();
  assertThrows(() => b.applySync(refusedReply), "recovering", "peer rejects recovering reply");
  assert(b.snapshotV2() === bSnapBefore, "peer state unchanged on recovering refusal");

  // Pull-only full merge: request has no `have` lines -> fallback 1.
  const req = a2.syncRequest();
  assert(!req.includes("have "), "recovering syncRequest omits have lines");
  const pullReport = a2.applySyncReport(b.answerSync(req));
  assert(pullReport.fallback === true, "full snapshot fallback during recovery");
  assert(a2.render().includes("A@2\tY"), "A2 recovered A@2 before writing");

  // Exit recovery and write Z -> gets fresh id A2@3 (no sequence reuse).
  a2.finishRecovery();
  assert(a2.recovering === false, "A2 exited recovery");
  const z = a2.createCard("Z", "todo");
  assert(z === "A2@3", `expected A2@3, got ${z}`);
  b.applySync(a2.answerSync(b.syncRequest()));
  a2.applySync(b.answerSync(a2.syncRequest()));
  assert(a2.render() === b.render(), "A2 and B converged");
  assert(a2.render().includes("A@2\tY") && a2.render().includes("A2@3\tZ"), "both Y and Z preserved");
  lines.push("[ok] G07-1/2/3: backup recovery under fresh writer A2 prevented sequence reuse");

  // --- 2. G07-5 (D6): retain, isolate, and explicitly merge post-rollback backup ---
  const gA = new Session("g07-ghost", "A");
  const gB = new Session("g07-ghost", "B");
  const cardX = gA.createCard("X", "todo");
  gB.applySync(gA.answerSync(gB.syncRequest()));
  const saveS1 = gA.toJSON();
  gA.deleteCard(cardX);
  const saveS2 = gA.toJSON(); // post-rollback save carrying delete of X

  // Roll back to s1 under A2, quarantining s2 instead of deleting it.
  const recA = Session.restoreFromBackup(saveS1, "A2", {
    quarantine: [{ label: "post-rollback-s2", record: saveS2.record }],
  });
  recA.applySync(gB.answerSync(recA.syncRequest()));
  recA.finishRecovery();
  // Before explicit merge, s2 is isolated: X is still visible on both A2 and B.
  assert(recA.render().includes(cardX), "quarantined s2 is not auto-applied");
  assert(recA.listQuarantinedBackups().length === 1, "s2 preserved in quarantine");
  assert(recA.listQuarantinedBackups()[0].mergedCount === 0, "s2 not yet merged");

  // Explicit operator merge of quarantined s2: delete wins, and s2 is still retained!
  const mergeReport = recA.mergeQuarantinedBackup("post-rollback-s2");
  assert(mergeReport.cardsBefore === 1 && mergeReport.cardsAfter === 0, "explicit merge applied delete");
  assert(mergeReport.tombstonesAfter === 1, "delete tombstone recorded");
  assert(recA.listQuarantinedBackups().length === 1, "quarantined backup never deleted");
  assert(recA.listQuarantinedBackups()[0].mergedCount === 1, "merge count tracked");
  // Propagate explicit merge result to B: both converge with X deleted.
  gB.applySync(recA.answerSync(gB.syncRequest()));
  assert(recA.render() === "" && gB.render() === "", "both converge after explicit backup merge");
  lines.push("[ok] G07-5: post-rollback backup retained in quarantine and merged only explicitly");

  // --- 3. G07-4 (D5): tightened known writers via SDK ----------------------
  const dA = new Session("g07-d5", "A");
  const dB = new Session("g07-d5", "B");
  dB.createCard("FromB", "todo");
  dA.importSnapshot(dB.snapshotV2());
  const d5Refused = dA.certifyAndCompact([
    { writer: "A", capability: "v2", progress: dA.diagnostics().progress },
  ]);
  assert(d5Refused.compacted === false, "certify without board writer B refused");
  assert(d5Refused.reason.includes("writer B"), "refusal names writer B");
  lines.push("[ok] G07-4: certification refuses when board writer B is omitted from roster");

  // --- 4. G07-6: saturated-clock recovery via SDK --------------------------
  const satA = new Session("g07-sat", "A");
  const satX = satA.createCard("X", "todo");
  satA.applySync(
    "moonboard-sync-reply-v2\ndoc g07-sat\nwriter P\nclock 9223372036854775807\nfallback 0\nend\n",
  );
  assertThrows(() => satA.createCard("Blocked", "todo"), "clock exhausted", "saturated write throws");
  const recovered = Session.restoreFromBackup(satA.toJSON(), "A2");
  recovered.finishRecovery();
  const satY = recovered.createCard("Y", "doing");
  assert(satY === "A2@2", `expected A2@2 after saturated recovery, got ${satY}`);
  recovered.renameCard(satX, "X-recovered");
  assert(recovered.render().includes("X-recovered"), "rename wins LWW after recovery");
  lines.push("[ok] G07-6: saturated-clock session recovered under fresh writer A2");

  return lines;
}
