#!/bin/bash
# ============================================================
# archive_results.sh — runs ON MSI: archive completed realm-eval experiments
# from /scratch.global (purged after 30 days) into permanent home storage,
# reorganized into the project archive layout:
#
#   <archive>/d<lambda>/<mode>/          (sim experiments)
#   <archive>/real/<exp>/                (real-data experiments:
#                                         caltech_s<n_seed> / ft_s<n_seed>,
#                                         legacy caltech_full / ft_full)
#       <exp>_table.csv, <exp>_raw.csv, <attack>_raw/table.csv
#       <method(params)>/<rep>/{crawled,anonymized,pair_a_c}.txt
#
# Method folder names carry the strength parameters, matching the
# established local dataset convention.
# Experiments (sim and real-data alike) derive them from the
# params.json snapshot that submit_experiment.sh writes into the
# experiment dir (via method_dirname.py), so recalibrated parameter
# sets need no edits here.
#
# Incremental and idempotent (rsync): re-running only copies what is new.
# Never deletes anything from the archive.
#
# Usage:
#   bash tools/archive_results.sh                      # all completed experiments
#   bash tools/archive_results.sh corr_utility_d30     # only the named ones
#   FORCE=1 bash tools/archive_results.sh <name>       # archive even if unfinished
#
# Automate (daily 03:00) via Slurm scrontab:  scrontab -e  and add:
#   #SCRON --partition=agsmall --time=0:30:00 --mem=2G
#   0 3 * * * bash /path/to/REALM/tools/archive_results.sh >> $HOME/realm-eval-archive/archive.log 2>&1
#
# Excluded as redundant: work/ (temp), networks/ (flat duplicate of
# datasets/), results/parts/ and per-task result_*.csv (already merged
# into the raw CSVs).
# ============================================================

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SCRATCH_ROOT=${SCRATCH_ROOT:-/scratch.global/$USER/realm-eval}
ARCHIVE=${ARCHIVE:-$HOME/realm-eval-archive}
FORCE=${FORCE:-0}

archive_one() {
  local exp=$1
  local src="$SCRATCH_ROOT/$exp"

  if [ ! -d "$src" ]; then
    echo "[skip] $exp: not found under $SCRATCH_ROOT"
    return
  fi

  # Parse the experiment name: sim = <mode>_d<lambda>, real data =
  # <dataset>_s<n_seed> (caltech_s250, ft_s1200, ...; mode
  # caltech_full/ft_full) or the legacy caltech_full/ft_full. Anything
  # else is skipped.
  local mode lambda dest_sub
  if [[ $exp =~ ^(indep_utility|corr_utility|indep_acc|corr_acc)_d([0-9]+(\.[0-9]+)?)$ ]]; then
    mode=${BASH_REMATCH[1]}
    lambda=${BASH_REMATCH[2]}
    dest_sub="d$lambda/$mode"
  elif [[ $exp =~ ^(caltech|ft)_s[0-9]+$ ]]; then
    mode="${BASH_REMATCH[1]}_full"
    dest_sub="real/$exp"
  elif [[ $exp =~ ^(caltech_full|ft_full)$ ]]; then
    mode=$exp
    dest_sub="real/$exp"
  else
    echo "[skip] $exp: name matches none of <mode>_d<lambda>, <caltech|ft>_s<n_seed>, caltech_full/ft_full (not archived)"
    return
  fi

  # Only archive finished experiments (merge produced the final table),
  # unless FORCE=1 (then partial data is archived; harmless, a later run
  # completes it incrementally).
  if [ ! -f "$src/results/${exp}_table.csv" ] && [ "$FORCE" != "1" ]; then
    echo "[skip] $exp: no ${exp}_table.csv yet (still running? use FORCE=1 to archive partial)"
    return
  fi

  local dest="$ARCHIVE/$dest_sub"
  mkdir -p "$dest"
  local n_new=0

  # 1. CSVs (final tables + merged raw + attack raw/table)
  if [ -d "$src/results" ]; then
    local n
    n=$(rsync -rt -i --exclude='parts/' --exclude='result_*.csv' \
          --include='*.csv' --exclude='*' \
          "$src/results/" "$dest/" | grep -c '^>f') || true
    n_new=$((n_new + n))
  fi

  # 2. Network data: datasets/<plain>/<rep>/ -> <dest>/<method(params)>/<rep>/
  # Names come from the experiment's params.json snapshot.
  local plain pname
  for plain in none realm recon addDel rw kanon spectral_add; do
    [ -d "$src/datasets/$plain" ] || continue
    pname=""
    if [ -f "$src/params.json" ]; then
      pname=$(python3 "$SCRIPT_DIR/method_dirname.py" "$src/params.json" "$mode" "$plain" 2>/dev/null) || pname=""
    fi
    if [ -z "$pname" ]; then
      echo "  [warn] $exp: no archive name for method '$plain' in mode '$mode', skipped"
      continue
    fi
    local n
    n=$(rsync -rt -i "$src/datasets/$plain/" "$dest/$pname/" | grep -c '^>f') || true
    n_new=$((n_new + n))
  done

  echo "[done] $exp -> $dest (${n_new} new/updated files)"
}

mkdir -p "$ARCHIVE"

if [ $# -gt 0 ]; then
  experiments=("$@")
else
  mapfile -t experiments < <(ls -1 "$SCRATCH_ROOT" 2>/dev/null)
  if [ ${#experiments[@]} -eq 0 ]; then
    echo "Nothing under $SCRATCH_ROOT"
    exit 0
  fi
fi

echo "=== archive: $SCRATCH_ROOT -> $ARCHIVE ($(date)) ==="
for exp in "${experiments[@]}"; do
  archive_one "$exp"
done
echo "=== archive done ==="
