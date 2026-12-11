// Minimal Node example for the moonbit-crdt SDK.
//
// Run from the repository root:
//   bash tools/build_sdk.sh
//   node sdk/examples/minimal.mjs

import assert from "node:assert/strict";
import { Session } from "../index.js";

const doc = "sdk-example";

// Alice works offline: two edits nobody has seen yet.
const alice = new Session(doc, "alice");
const id = alice.createCard("Write the SDK example", "todo");
assert.strictEqual(id, "alice@1");
alice.addTag(id, "doc");

// Bob starts empty, syncs with Alice, works, and syncs back.
const bob = new Session(doc, "bob");
bob.applySync(alice.answerSync(bob.syncRequest()));
console.log("bob after bootstrap:");
console.log(bob.render());

bob.renameCard(id, "SDK example done");
bob.createCard("Review by Carol", "doing");

alice.applySync(bob.answerSync(alice.syncRequest()));
bob.applySync(alice.answerSync(bob.syncRequest()));

assert.strictEqual(alice.render(), bob.render(), "replicas must render the same board");
assert.strictEqual(alice.snapshot(), bob.snapshot(), "replicas must share one snapshot");
assert.strictEqual(alice.cardCount(), 2);
console.log("[ok] converged after bidirectional sync");
console.log(alice.render());

// Restart from storage: the triple survives, so the writer identity and the
// retained change log come back too.
const stored = alice.toJSON();
const alice2 = Session.fromJSON(stored);
assert.strictEqual(alice2.render(), alice.render(), "restored board must be identical");
assert.strictEqual(alice2.cardCount(), 2);

// After the restart the next sync is still incremental: one changed card,
// no full snapshot.
alice2.renameCard(id, "SDK example merged");
const reply = alice2.answerSync(bob.syncRequest());
assert.ok(reply.includes("fallback 0"), `expected an incremental reply, got:\n${reply}`);
assert.ok(reply.includes("change "), "expected the changed card in the reply");
assert.ok(!reply.includes("snapshot "), "an incremental reply carries no full snapshot");
bob.applySync(reply);
assert.strictEqual(alice2.render(), bob.render(), "replicas converge again after restart");

console.log("[ok] restart keeps identity + history; the next sync is incremental");
console.log(alice2.render());
console.log("[ok] minimal Node example finished");
