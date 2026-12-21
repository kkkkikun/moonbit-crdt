// Node example: certified compaction through the moonbit-crdt SDK (G04).
//
// Run from the repository root:
//   bash tools/build_sdk.sh
//   node sdk/examples/compact.mjs
//
// The flow and its assertions live in compact_flow.js, which the browser
// example (compact.html) runs unchanged.

import assert from "node:assert/strict";
import { Session } from "../index.js";
import { runCompactionExample } from "./compact_flow.js";

const check = (condition, message) => assert.ok(condition, message);
const equal = (actual, expected, message) => assert.deepStrictEqual(actual, expected, message);
const lines = runCompactionExample(Session, check, equal);
for (const line of lines) console.log(line);
