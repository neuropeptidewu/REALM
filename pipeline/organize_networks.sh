#!/bin/bash
# ============================================================
# organize_networks.sh — reshape flat per-task outputs into the
# nested datasets layout
#
# Usage:
#   bash organize_networks.sh <networks_dir> <datasets_dir> <n_reps>
#
# Input:  <networks_dir>/crawled_<task_id>.txt (+ anonymized/pair)
# Output: <datasets_dir>/<method>/<rep_id>/{crawled,anonymized,pair_a_c}.txt
#
# task_id -> (method_idx, rep_id) encoding matches run_one_sim.R:
#   method_idx = task_id / N_REPS         (0..6)
#   rep_id     = task_id % N_REPS + 1     (1..N_REPS)
# METHODS order (NOT alphabetical, matches run_one_sim.R):
#   none, realm, recon, addDel, rw, kanon, spectral_add
# ============================================================

set -u

NET_DIR=${1:-}
OUT_DIR=${2:-}
N_REPS=${3:-}

if [ -z "$NET_DIR" ] || [ -z "$OUT_DIR" ] || [ -z "$N_REPS" ]; then
  echo "Usage: bash organize_networks.sh <networks_dir> <datasets_dir> <n_reps>"
  exit 1
fi

if [ ! -d "$NET_DIR" ]; then
  echo "Error: input dir '$NET_DIR' not found"
  exit 1
fi

METHODS=("none" "realm" "recon" "addDel" "rw" "kanon" "spectral_add")
N_METHODS=${#METHODS[@]}
TOTAL=$((N_METHODS * N_REPS))

echo "=== Organize $TOTAL tasks: $NET_DIR -> $OUT_DIR ==="

ok=0
missing=0
missing_list=()

for (( task_id=0; task_id<TOTAL; task_id++ )); do
  method_idx=$((task_id / N_REPS))
  rep_id=$((task_id % N_REPS + 1))
  method=${METHODS[$method_idx]}

  src_crawled="${NET_DIR}/crawled_${task_id}.txt"
  src_anon="${NET_DIR}/anonymized_${task_id}.txt"
  src_pair="${NET_DIR}/pair_${task_id}.txt"

  # Skip and record if any file is missing (occasional failed tasks
  # are tolerated)
  if [[ ! -f "$src_crawled" || ! -f "$src_anon" || ! -f "$src_pair" ]]; then
    missing=$((missing + 1))
    missing_list+=("task_id=${task_id} (${method}/rep=${rep_id})")
    continue
  fi

  dest="${OUT_DIR}/${method}/${rep_id}"
  mkdir -p "$dest"
  cp "$src_crawled" "$dest/crawled.txt"
  cp "$src_anon"    "$dest/anonymized.txt"
  cp "$src_pair"    "$dest/pair_a_c.txt"
  ok=$((ok + 1))
done

echo ""
echo "=== Summary ==="
echo "  Organized: ${ok} / ${TOTAL}"
echo "  Missing:   ${missing}"
if [ "$missing" -gt 0 ]; then
  echo "  Missing tasks:"
  for m in "${missing_list[@]}"; do
    echo "    - $m"
  done
fi
