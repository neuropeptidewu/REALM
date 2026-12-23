#!/bin/bash
#SBATCH --job-name=realm_merge
#SBATCH --partition=agsmall
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=8G
#SBATCH --time=0:30:00

# ============================================================
# merge.sbatch — final stage:
#   1. collect_parts.py: assemble the per-task part CSVs written by the
#      attack arrays (rolesim/goat/seedgnn) into *_raw.csv files
#   2. merge_results.R: merge R results + attack raw CSVs into the raw
#      long table and the mean (SE) wide table
#
# Positional args:
#   $1 = REPO      repo root
#   $2 = EXP_DIR   experiment dir
#   $3 = EXP_NAME  experiment name (output file prefix)
#   $4 = N_REPS    repetitions per method
#   $5 = N_SEED    seed count annotated in the attack row headers
# ============================================================

set -euo pipefail

REPO=$1
EXP_DIR=$2
EXP_NAME=$3
N_REPS=$4
N_SEED=$5

CONTAINER=${CONTAINER:-$HOME/containers/realm.sif}

echo "=== merge | exp=$EXP_NAME ==="

# collect_parts.py is pure stdlib, the system python3 is enough
python3 "$REPO/pipeline/collect_parts.py" \
  --results-dir "$EXP_DIR/results" \
  --n-reps      "$N_REPS"

apptainer exec --cleanenv -B /scratch.global -B /users "$CONTAINER" \
  Rscript "$REPO/pipeline/merge_results.R" "$EXP_DIR" "$EXP_NAME" "$N_REPS" "$N_SEED"

echo ""
echo "=== Final outputs ==="
ls -la "$EXP_DIR/results/${EXP_NAME}"_*.csv
echo "=== merge done ==="
