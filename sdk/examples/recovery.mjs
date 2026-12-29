// Node example for G07 recovery safety & backup quarantine.
// Run after `bash tools/build_sdk.sh`:
//   node sdk/examples/recovery.mjs

import { Session } from "../index.js";
import { runRecoveryFlow } from "./recovery_flow.js";

for (const line of runRecoveryFlow(Session)) {
  console.log(line);
}
console.log("[ok] G07 recovery Node example finished");
