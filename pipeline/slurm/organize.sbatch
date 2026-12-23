#!/bin/bash
#SBATCH --job-name=realm_organize
#SBATCH --partition=agsmall
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=4G
#SBATCH --time=1:00:00

# ============================================================
# organize.sbatch — runs after the sim array: reshape flat per-task
# outputs into the nested datasets layout consumed by the Python
# attack stages (SeedGNN, GOAT, RoleSim++).
#
# Positional args:
#   $1 = REPO      repo root
#   $2 = EXP_DIR   experiment dir
#   $3 = N_REPS    repetitions per method
# ============================================================

set -euo pipefail

REPO=$1
EXP_DIR=$2
N_REPS=$3

echo "=== organize | exp=$EXP_DIR | n_reps=$N_REPS ==="

bash "$REPO/pipeline/organize_networks.sh" \
  "$EXP_DIR/networks" "$EXP_DIR/datasets" "$N_REPS"

echo "=== organize done ==="
