// Node example: certified compaction through the moonbit-crdt SDK (G04).
//
// Run from the repository root:
//   bash tools/build_sdk.sh
//   node sdk/examples/compact.mjs
//
// The flows and their assertions live next to this file — compact_flow.js
// for the certification story, special_names_flow.js for writer names a
// plain object cannot hold and for sequence numbers at the edge of a JS
// Number, and clock_flow.js for a writer that has run out of numbers and a
// saved clock outside Int64 — which the browser example (compact.html) runs
// unchanged.

import assert from "node:assert/strict";
import { Session, raw } from "../index.js";
import { runCompactionExample } from "./compact_flow.js";
import { runSpecialNamesExample } from "./special_names_flow.js";
import { runClockBoundariesExample } from "./clock_flow.js";

const check = (condition, message) => assert.ok(condition, message);
const equal = (actual, expected, message) => assert.deepStrictEqual(actual, expected, message);
const lines = [
  ...runCompactionExample(Session, check, equal),
  "",
  ...runSpecialNamesExample(Session, raw, check, equal),
  "",
  ...runClockBoundariesExample(Session, raw, check, equal),
];
for (const line of lines) console.log(line);
