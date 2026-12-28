#!/usr/bin/env bash
# regenerate_g05_evidence.sh — rebuild evidence/g05/ from the current tree (G05).
#
# Everything in evidence/g05/ that a machine writes comes from this script.  The
# three notes written by hand while the work was going on are kept as they are:
# generator_stall.txt, generator_memory_before_after.txt,
# long_first_run_aborted.txt.
#
#   bash tools/regenerate_g05_evidence.sh               # every stage, about two hours
#   bash tools/regenerate_g05_evidence.sh fixed collect # the named stages, in order
#   G05_WORK=/else/where G05_OUT=/else/out bash tools/regenerate_g05_evidence.sh
#
# Stages:
#   build    moon build --release --target native cmd/stress
#   fixed    the fixed samples, the engine suite, and the tombstones a fleet
#            carries right after a campaign (tools/joint_progress.py)
#   ci       the fast layer            tools/joint_diff.py --layer ci
#   medium   the medium layer          --layer medium
#   long     the long layer            the three trajectories of --layer long,
#                                     one process each, side by side
#   sweep    the model-only sweep      tools/joint_sweep.py (58 trajectories)
#   hash     one trace per seed in any process (three inputs under five hash
#            seeds, and the known regression caught)  tools/joint_hash_order.py
#   fault    the four fault injections (joint, v2, sync, compaction)
#   growth   what the tombstones cost  tools/joint_growth.sh (12 trajectories).
#            Run alone: its engine times are compared with each other.
#   deep     every medium and long trajectory generated again under two other
#            hash seeds; the digests must agree with each other and with the
#            trace_sha256 recorded in the JSON   tools/joint_hash_order.py --layers
#   collect  copy into the output directory, write summary.md, long_time.txt,
#            run.log, PROVENANCE.txt and SHA256SUMS, and refill the seven
#            result tables of docs/G05_JOINT_RELIABILITY.md
#
# With no stage name everything runs: build, then fixed/ci/medium/long/sweep/
# hash/fault side by side, then growth and deep on the otherwise idle machine,
# then collect.
#
# A stage writes the code fingerprint of the tree into $G05_WORK/done/<stage>
# when it finishes.  collect copies a stage's files only when that fingerprint
# is the current one, so the output never mixes runs of different trees; a
# stage that is missing or stale is named and collect exits 1.  Any change to
# the engine, the library or tools/ therefore means the full run.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${G05_OUT:-$ROOT/evidence/g05}"
WORK="${G05_WORK:-${TMPDIR:-/tmp}/moonbit-g05-evidence}"
export PATH="$HOME/.moon/bin:$PATH"
export LANG=C.UTF-8
cd "$ROOT" || exit 2
mkdir -p "$WORK/done"

STAGES=()
PARALLEL=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,/^set -uo/p' "$0" | sed 's/^# \{0,1\}//' | sed '$d'; exit 0 ;;
    -*) echo "unknown option $1 (environment: G05_WORK, G05_OUT)" >&2; exit 2 ;;
    *) STAGES+=("$1"); shift ;;
  esac
done
if [ ${#STAGES[@]} -eq 0 ]; then
  STAGES=(build fixed ci medium long sweep hash fault growth deep collect)
  PARALLEL=1
  : > "$WORK/stages.log"
fi

# Every file collect may write, with the stage that produces it.
MANAGED="fixed_samples.log:fixed stress_suite.log:fixed campaign_tombstones.txt:fixed
  ci.log:ci ci.json:ci medium.log:medium medium.json:medium
  long_n3.log:long long_n3.json:long long_n5.log:long long_n5.json:long
  long_n10.log:long long_n10.json:long run.log:long
  generator_sweep.log:sweep joint_hash_order.log:hash
  joint_fault_injection.log:fault v2_fault_injection.log:fault
  sync_fault_injection.log:fault compaction_fault_injection.log:fault
  tombstone_growth.txt:growth joint_hash_order_layers.log:deep
  long_time.txt:collect summary.md:collect PROVENANCE.txt:collect SHA256SUMS:collect"
STAGE_ORDER="build fixed ci medium long sweep hash fault growth deep"

fingerprint() { python3 tools/provenance.py --quiet; }

note() { printf '%s %s rc=%s\n' "$(date '+%F %T')" "$1" "$2" >> "$WORK/stages.log"; }

stage_build() {
  moon build --release --target native cmd/stress > "$WORK/build.log" 2>&1
}

stage_fixed() {
  local args=() sample rc=0
  for sample in samples/joint_v3_*.txt; do args+=(--trace "$sample"); done
  python3 tools/joint_diff.py --no-build "${args[@]}" > "$WORK/fixed_samples.log" 2>&1 \
    < /dev/null || rc=1
  moon test --target native cmd/stress/core > "$WORK/stress_suite_full.log" 2>&1 || rc=1
  {
    tail -n 1 "$WORK/stress_suite_full.log"
    python3 tools/check_relay_tests.py --suite stress || rc=1
  } > "$WORK/stress_suite.log" 2>&1
  {
    echo "# Tombstones each replica carries right after a fleet-wide compaction, and"
    echo "# how fast they come back (G05 document, section 9).  \"tombstones=\" gives the"
    echo "# smallest and the largest count any replica carries at that step."
    echo
    echo "# python3 tools/joint_progress.py 5 6000 20261221 1 5"
    python3 tools/joint_progress.py 5 6000 20261221 1 5 || rc=1
    echo
    echo "# python3 tools/joint_progress.py 5 12000 20261221 1 50"
    python3 tools/joint_progress.py 5 12000 20261221 1 50 || rc=1
  } > "$WORK/campaign_tombstones.txt" 2>&1 < /dev/null
  return $rc
}

layer() {  # layer <file name> <layer>
  mkdir -p "$WORK/$1"
  python3 -u tools/joint_diff.py --no-build --layer "$2" --keep-going \
    --json "$WORK/$1/$1.json" > "$WORK/$1/$1.log" 2>&1 < /dev/null
}

stage_ci() { layer ci ci; }
stage_medium() { layer medium medium; }

stage_long() {
  # What `--layer long` generates (its seeds and its campaign schedule), one
  # process per trajectory so that the three run side by side.
  local cell nodes steps rc=0
  mkdir -p "$WORK/long"
  date '+start %F %T' > "$WORK/long/run.log"
  for cell in 3:120000 5:48000 10:24000; do
    nodes=${cell%%:*}; steps=${cell##*:}
    (
      /usr/bin/time -f "long n$nodes wall %e s, maxrss %M KB" \
        -o "$WORK/long/long_n$nodes.time" \
        python3 -u tools/joint_diff.py --no-build --nodes "$nodes" --steps "$steps" \
        --cases 1 --campaigns 1 --keep-going --json "$WORK/long/long_n$nodes.json" \
        > "$WORK/long/long_n$nodes.log" 2>&1 < /dev/null
      echo "long n$nodes rc=$?" >> "$WORK/long/run.log"
    ) &
  done
  wait
  date '+end %F %T' >> "$WORK/long/run.log"
  for nodes in 3 5 10; do
    grep -q "long n$nodes rc=0" "$WORK/long/run.log" || rc=1
  done
  return $rc
}

stage_sweep() {
  python3 tools/joint_sweep.py > "$WORK/generator_sweep.log" 2>&1 < /dev/null
}

stage_hash() {
  python3 tools/joint_hash_order.py > "$WORK/joint_hash_order.log" 2>&1 < /dev/null
}

stage_fault() {
  # `name` must be local: bash scopes variables dynamically, and run_stage
  # (the caller) keeps the stage's name in a variable of that name.
  local pids=() pid name rc=0
  for name in joint v2 sync compaction; do
    python3 "tools/${name}_fault_injection.py" \
      > "$WORK/${name}_fault_injection.log" 2>&1 < /dev/null &
    pids+=($!)
  done
  for pid in "${pids[@]}"; do wait "$pid" || rc=1; done
  return $rc
}

stage_growth() {
  bash tools/joint_growth.sh "$WORK/growth" > "$WORK/tombstone_growth.txt" 2>&1 < /dev/null
}

stage_deep() {
  local rc=0
  mkdir -p "$WORK/recorded"
  cp "$WORK/medium/medium.json" "$WORK/long/long_n3.json" "$WORK/long/long_n5.json" \
     "$WORK/long/long_n10.json" "$WORK/recorded/" || return 1
  python3 tools/joint_hash_order.py --layers medium long --recorded "$WORK/recorded" \
    > "$WORK/joint_hash_order_layers.log" 2>&1 < /dev/null || rc=1
  return $rc
}

stage_collect() {
  local current entry file stage
  local -a stale=()
  current="$(fingerprint)" || return 1
  # Every file must come from a stage that ran on this tree.
  for stage in $STAGE_ORDER; do
    [ "$stage" = build ] && continue
    [ "$(cat "$WORK/done/$stage" 2>/dev/null)" = "$current" ] || stale+=("$stage")
  done
  if [ ${#stale[@]} -gt 0 ]; then
    echo "these stages have not run on the current tree: ${stale[*]}" >&2
    echo "run: bash tools/regenerate_g05_evidence.sh ${stale[*]} collect" >&2
    return 1
  fi
  mkdir -p "$OUT"
  for entry in $MANAGED; do
    file=${entry%%:*}; stage=${entry##*:}
    [ "$stage" = collect ] && continue
    case "$file" in
      ci.*|medium.*|long_n*|run.log) cp "$WORK/$stage/$file" "$OUT/" || return 1 ;;
      *) cp "$WORK/$file" "$OUT/" || return 1 ;;
    esac
  done
  # Summaries the reliability document quotes, generated from the JSON above.
  {
    echo "# python3 tools/joint_summary.py evidence/g05/ci.json evidence/g05/medium.json --by-nodes"
    python3 tools/joint_summary.py "$OUT/ci.json" "$OUT/medium.json" --by-nodes
    echo
    echo "# python3 tools/joint_summary.py evidence/g05/long_n3.json evidence/g05/long_n5.json evidence/g05/long_n10.json"
    python3 tools/joint_summary.py "$OUT"/long_n3.json "$OUT"/long_n5.json "$OUT"/long_n10.json
  } > "$OUT/summary.md" || return 1
  {
    echo "# /usr/bin/time -f \"long n<N> wall %e s, maxrss %M KB\" of the three long-layer generator"
    echo "# processes (python3 tools/joint_diff.py --no-build --nodes N --steps S --cases 1 --campaigns 1"
    echo "# --keep-going): generation, the engine child and the model replay.  The three ran in"
    echo "# parallel on one $(nproc)-core machine, together with the model sweep, the medium layer,"
    echo "# the hash-seed check and the four fault injections."
    cat "$WORK/long/long_n3.time" "$WORK/long/long_n5.time" "$WORK/long/long_n10.time"
  } > "$OUT/long_time.txt" || return 1
  # The identity of the tree and of the engine every number above was taken on.
  local top real commit state name
  top="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  real="$(cd "$ROOT" && pwd -P)"
  if [ -n "$top" ] && [ "$(cd "$top" && pwd -P)" = "$real" ]; then
    commit="$(git rev-parse HEAD 2>/dev/null || echo '(unknown)')"
    state="base commit of the checkout this tree was copied from; the working tree may carry uncommitted changes — the code fingerprint below is the authoritative identity of the tree"
  else
    commit="(not a git checkout)"
    state="this tree is a copy, not a checkout — the code fingerprint below is the authoritative identity of the tree"
  fi
  {
    echo "# moonbit-crdt — provenance of the G05 evidence"
    echo
    echo "date(UTC)   : $(date -u '+%Y-%m-%d %H:%M:%S')"
    echo "moon        : $(moon version --all | head -1)"
    echo "python      : $(python3 --version 2>&1)"
    echo "uname       : $(uname -srm)"
    echo "cpu         : $(nproc) cores"
    echo "commit      : $commit"
    echo "commit-state: $state"
    echo "code-fp     : $current"
    echo "written-by  : bash tools/regenerate_g05_evidence.sh"
    echo
    echo "# sha256 of the engine binary and of the files that decide every number here"
    ( cd "$ROOT" && sha256sum _build/native/release/build/cmd/stress/stress.exe \
        tools/regenerate_g05_evidence.sh \
        tools/joint_diff.py tools/reference_v2.py tools/joint_hash_order.py \
        tools/joint_sweep.py tools/joint_progress.py tools/joint_growth.sh \
        tools/joint_summary.py tools/joint_fault_injection.py tools/v2_fault_injection.py \
        tools/sync_fault_injection.py tools/compaction_fault_injection.py \
        cmd/stress/moon.pkg cmd/stress/*.mbt cmd/stress/core/moon.pkg cmd/stress/core/*.mbt )
    echo
    echo "# when each stage last finished on this tree (local time) and its exit code"
    for name in $STAGE_ORDER; do
      printf '%-8s %s  %s\n' "$name" \
        "$(date -r "$WORK/done/$name" '+%F %T' 2>/dev/null || echo '(not run)')" \
        "$(grep " $name " "$WORK/stages.log" 2>/dev/null | tail -n 1 | sed 's/.*rc=/rc=/')"
    done
  } > "$OUT/PROVENANCE.txt" || return 1
  ( cd "$OUT" && : > SHA256SUMS && sha256sum *.log *.json *.txt *.md > SHA256SUMS ) || return 1
  # The document's tables are filled from the repository's evidence directory.
  if [ "$(cd "$OUT" && pwd -P)" = "$(cd "$ROOT/evidence/g05" && pwd -P)" ]; then
    python3 tools/joint_fill_doc.py || return 1
  else
    echo "the output is not evidence/g05 of this tree: the document's tables are left alone"
  fi
  echo "evidence written to $OUT"
  ( cd "$OUT" && ls -la --time-style=+%H:%M | cut -c30-120 )
}

# --- the run ---------------------------------------------------------------
failed=0
run_stage() {
  local name="$1" rc=0 started
  if ! declare -F "stage_$name" > /dev/null; then
    echo "unknown stage: $name" >&2
    failed=1
    return 1
  fi
  started=$SECONDS
  "stage_$name"; rc=$?
  note "$name" "$rc"
  echo "[$name] rc=$rc, $((SECONDS - started)) s"
  if [ $rc -ne 0 ]; then failed=1; return 1; fi
  fingerprint > "$WORK/done/$name"
}

if [ "$PARALLEL" = 1 ]; then
  run_stage build || exit 1
  for name in fixed ci medium long sweep hash fault; do run_stage "$name" & done
  wait
  run_stage growth
  run_stage deep
  run_stage collect
else
  for name in "${STAGES[@]}"; do run_stage "$name" || true; done
fi
[ $failed -eq 0 ] || { echo "a stage failed; see $WORK" >&2; exit 1; }
exit 0
