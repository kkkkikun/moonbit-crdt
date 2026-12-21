#!/usr/bin/env bash
# growth_bench.sh — F04 history-growth / long-term retention experiment.
#
# Fixed workload: the `cmd/growth` harness creates 2,000 cards, then runs a
# deterministic LCG workload (6 renames, 2 moves, 2 delete-and-recreate per
# 10 steps) and syncs a pair of writers every 50 steps.  Three retention
# policies:
#
#   none     keep every retained change and every tombstone
#   trim     drop, every 500 steps, the own change log prefix the peer has
#            confirmed
#   reclaim  compact every 500 steps with the barrier the peer certifies
#            (tombstone reclamation)
#
# and, by default, three horizons (1k / 10k / 100k steps; override the list
# with GROWTH_STEPS for a smoke run).  For each cell it records wall time and
# peak RSS (`/usr/bin/time`) plus the harness metrics.  It then emits a
# 1,000-step trace and checks the final A view against the independent Python
# replay (`tools/reference_board.py`).
#
# The result is a dated measurement, not gate-checked evidence: every code
# change would otherwise force a full rerun.  The header of summary.txt names
# the code fingerprint and the toolchain the numbers belong to; rerun the
# script to refresh them.
#
# Usage:  bash tools/growth_bench.sh [output-dir]     (default evidence/growth)
#         GROWTH_STEPS=1000 bash tools/growth_bench.sh <dir>
#
# Requirements: MoonBit toolchain on PATH, python3.  /usr/bin/time is needed
# for wall time and peak memory; without it those two columns read `n/a`.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/evidence/growth}"
STEPS_LIST="${GROWTH_STEPS:-1000 10000 100000}"
EXCHANGE="${GROWTH_EXCHANGE:-v1}"
export PATH="$HOME/.moon/bin:$PATH"

cd "$ROOT"
mkdir -p "$OUT"
rm -f "$OUT"/growth_*.log "$OUT"/growth_*.time

FP="$(python3 tools/provenance.py --quiet)"
TOOLCHAIN="$(moon version --all 2>/dev/null | head -1)"
TIME_BIN=/usr/bin/time
if [ ! -x "$TIME_BIN" ]; then
  TIME_BIN=""
  echo "note: /usr/bin/time not found; wall time and peak memory will read n/a" >&2
fi

SUMMARY="$OUT/summary.txt"
{
  echo "# F04 growth bench"
  echo "# date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "# code fingerprint: $FP"
  echo "# toolchain: $TOOLCHAIN"
  echo "# build: debug (moon run default); wall times are specific to this machine"
  echo "# workload: 2000 cards, seed 20261213, pairwise sync every 50 steps, policy every 500 steps"
  echo "# pairwise exchange: $EXCHANGE (v1 = answer_sync baseline, v2 = answer_sync_v2 with delete metadata)"
  echo "# recovery: median decode+start of the v2 snapshot over 7 runs"
  echo -e "steps\tpolicy\texchange\twall_s\tmax_rss_kb\talive\ttombstones_a\ttombstones_b\ttombstones_after_policy_a\ttombstones_after_policy_b\treclaimed_a\treclaimed_b\tlog_a\tlog_b\tsnapshot_v1_bytes\tsnapshot_v2_bytes\tcatchup_bytes\tcatchup_fallback\tpair_replies\tpair_fallbacks\trecovery_median_ms"
} > "$SUMMARY"

cells=0
for steps in $STEPS_LIST; do
  for policy in none trim reclaim; do
    name="growth_${steps}_${policy}_${EXCHANGE}"
    log="$OUT/$name.log"
    timing="$OUT/$name.time"
    echo "running steps=$steps policy=$policy"
    if [ -n "$TIME_BIN" ]; then
      # Two lines on purpose: one value per line keeps the parsing honest.
      "$TIME_BIN" -f 'wall_s=%e\nmax_rss_kb=%M' -o "$timing" \
        timeout --signal=KILL 3600 moon run cmd/growth -- \
          --steps "$steps" --policy "$policy" --exchange "$EXCHANGE" > "$log" 2>&1 || {
        echo "FAILED: steps=$steps policy=$policy (log kept at $log)" >&2
        tail -5 "$log" >&2
        exit 1
      }
      wall="$(sed -n 's/^wall_s=//p' "$timing" | tail -1)"
      rss="$(sed -n 's/^max_rss_kb=//p' "$timing" | tail -1)"
      if [ -z "$wall" ] || [ -z "$rss" ]; then
        echo "FAILED: timing not recorded for $name" >&2
        cat "$timing" >&2
        exit 1
      fi
      printf 'wall_s=%s\nmax_rss_kb=%s\n' "$wall" "$rss" > "$timing"
    else
      timeout --signal=KILL 3600 moon run cmd/growth -- \
        --steps "$steps" --policy "$policy" --exchange "$EXCHANGE" > "$log" 2>&1 || {
        echo "FAILED: steps=$steps policy=$policy (log kept at $log)" >&2
        tail -5 "$log" >&2
        exit 1
      }
      wall="n/a"
      rss="n/a"
    fi
    grep -q '^growth .*converged=true' "$log" || {
      echo "FAILED: no converged growth line in $log" >&2
      cat "$log" >&2
      exit 1
    }
    awk -v wall="$wall" -v rss="$rss" '
      /^growth / {
        for (i = 2; i <= NF; i++) { split($i, kv, "="); v[kv[1]] = kv[2] }
        printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n",
          v["steps"], v["policy"], v["exchange"], wall, rss, v["alive"],
          v["tombstones_a"], v["tombstones_b"],
          v["tombstones_after_policy_a"], v["tombstones_after_policy_b"],
          v["reclaimed_a"], v["reclaimed_b"], v["log_a"], v["log_b"],
          v["snapshot_v1_bytes"], v["snapshot_v2_bytes"], v["catchup_bytes"],
          v["catchup_fallback"], v["pair_replies"], v["pair_fallbacks"],
          v["recovery_median_ms"]
      }' "$log" >> "$SUMMARY"
    cells=$((cells + 1))
  done
done

# Independent-model check: the same 1,000-step operations and deliveries must
# give the same final A view in the MoonBit harness and in the Python board.
CHECK="$OUT/check_1000"
rm -rf "$CHECK"
mkdir -p "$CHECK"
moon run cmd/growth -- --steps 1000 --policy none --emit-trace > "$CHECK/trace.txt"
moon run cmd/growth -- --steps 1000 --policy none --print-view-a > "$CHECK/view_a.txt"
python3 tools/reference_board.py --trace "$CHECK/trace.txt" > "$CHECK/reference.txt"
awk -F'\t' '$1 == "view" && $2 == "A" { f = 1; next }
            $1 == "node" { f = 0 }
            f' "$CHECK/reference.txt" > "$CHECK/reference_view_a.txt"
if ! diff -u "$CHECK/view_a.txt" "$CHECK/reference_view_a.txt"; then
  echo "FAILED: MoonBit view and Python reference disagree (files kept in $CHECK)" >&2
  exit 1
fi
rows="$(wc -l < "$CHECK/view_a.txt")"
{
  echo "# F04 independent-model check at 1000 steps"
  echo "# code fingerprint: $FP"
  echo "# moon run cmd/growth -- --steps 1000 --policy none --emit-trace | python3 tools/reference_board.py"
  echo "cards_in_view_a: $rows"
  echo "trace_lines: $(wc -l < "$CHECK/trace.txt")"
  echo "view_a_sha256: $(sha256sum "$CHECK/view_a.txt" | cut -d' ' -f1)"
  echo "reference_view_a_sha256: $(sha256sum "$CHECK/reference_view_a.txt" | cut -d' ' -f1)"
  echo "result: identical"
} > "$OUT/check_1000.txt"
rm -rf "$CHECK"

echo "[ok] growth bench: $cells runs recorded in $SUMMARY"
echo "[ok] independent check: $rows-card A view matches Python reference at 1000 steps"
