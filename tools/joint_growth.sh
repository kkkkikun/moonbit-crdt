#!/usr/bin/env bash
# What the tombstones a fleet carries cost: the independent compaction
# schedule against the campaign schedule (joint_diff.py, module docstring),
# same seed and length, for three fleet sizes and two lengths.  Twelve runs
# in parallel; prints one Markdown table and keeps every JSON under $1.
#
#   bash tools/joint_growth.sh /tmp/g05_growth
set -u
export LANG=C.UTF-8
export PATH="$HOME/.moon/bin:$PATH"
cd "$(dirname "$0")/.."
out=${1:-/tmp/g05_growth}
mkdir -p "$out"
pids=()
for nodes in 3 5 10; do
  for steps in 8000 16000; do
    for campaigns in 0 1; do
      seed=$((20261221 + nodes * 1000))
      name="$out/n${nodes}_s${steps}_c${campaigns}"
      python3 tools/joint_diff.py --no-build --nodes "$nodes" --steps "$steps" \
        --cases 1 --seed "$seed" --campaigns "$campaigns" --json "$name.json" \
        > "$name.log" 2>&1 < /dev/null &
      pids+=($!)
    done
  done
done
for pid in "${pids[@]}"; do wait "$pid"; done
python3 - "$out" <<'PY'
import json
import sys
from pathlib import Path

out = Path(sys.argv[1])
print("| replicas | steps | schedule | trace lines | engine s | engine ms/line "
      "| model s | peak tombstones (any replica) | tombstones reclaimed "
      "| engine / model agree |")
print("|---|---|---|---|---|---|---|---|---|---|")
for nodes in (3, 5, 10):
    for steps in (8000, 16000):
        for campaigns in (0, 1):
            path = out / f"n{nodes}_s{steps}_c{campaigns}.json"
            if not path.exists():
                continue
            case = json.loads(path.read_text(encoding="utf-8"))[0]
            schedule = "campaign" if campaigns else "independent"
            lines = case.get("steps", 0)
            engine = case.get("engine_wall_measured", 0)
            print(f"| {nodes} | {steps:,} | {schedule} | {lines:,} | {engine:,.1f} "
                  f"| {engine * 1000 / lines:.2f} | {case.get('model_wall', 0):,.1f} "
                  f"| {case.get('max_tombstones_any', 0):,} "
                  f"| {case.get('tombstones_reclaimed', 0):,} "
                  f"| {'yes' if case.get('ok') else 'NO'} |")
PY
