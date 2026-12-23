#!/bin/bash
#SBATCH --job-name=realm_sim
#SBATCH --partition=agsmall
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=8G
#SBATCH --time=8:00:00

# ============================================================
# sim_task.sbatch — one (method, rep) task (parallelized by job array)
#
# Submitted by submit_experiment.sh with positional args:
#   $1 = REPO      repo root (~/REALM)
#   $2 = EXP_DIR   experiment dir (/scratch.global/$USER/realm-eval/<exp_name>)
#   $3 = MODE      indep_utility | corr_utility | indep_acc | corr_acc
#   $4 = LAMBDA    target average degree
#   $5 = N_REPS    repetitions per method
#   $6 = PARAMS    calibrated params file (the params.json snapshot
#                  submit_experiment.sh copies into the experiment dir)
#
# Mechanism: each task runs in its own work dir with all code files
# symlinked in flat (the R runners source their files from the current
# directory); the outputs are then moved to the experiment dir.
# ============================================================

set -euo pipefail

REPO=$1
EXP_DIR=$2
MODE=$3
LAMBDA=$4
export N_REPS=$5
PARAMS=$6

CONTAINER=${CONTAINER:-$HOME/containers/realm.sif}
TID=$SLURM_ARRAY_TASK_ID

echo "=== sim_task | host=$(hostname) | task=$TID | mode=$MODE | lambda=$LAMBDA | n_reps=$N_REPS | params=$PARAMS ==="

# Skip if already done (idempotent on array resubmission)
if [ -f "$EXP_DIR/results/result_${TID}.csv" ]; then
  echo "[Skip] result_${TID}.csv exists"
  exit 0
fi

WORK=$EXP_DIR/work/task_$TID
mkdir -p "$WORK" "$EXP_DIR/results" "$EXP_DIR/networks"
cd "$WORK"

# Flat layout: symlink all code into the work dir
ln -sf "$REPO"/src/realm/* .
ln -sf "$REPO"/src/networkgeneration/* .
ln -sf "$REPO"/src/defenses/* .
ln -sf "$REPO"/src/attacks/*.R "$REPO"/src/attacks/*.py .
ln -sf "$REPO"/Simulation/run_one_sim.R .

apptainer exec --cleanenv \
  --env N_REPS="$N_REPS" \
  -B /scratch.global -B /users \
  "$CONTAINER" \
  Rscript run_one_sim.R "$TID" "$MODE" "$LAMBDA" "$PARAMS"

# Collect outputs
mv "result_${TID}.csv"     "$EXP_DIR/results/"
mv "crawled_${TID}.txt"    "$EXP_DIR/networks/"
mv "anonymized_${TID}.txt" "$EXP_DIR/networks/"
mv "pair_${TID}.txt"       "$EXP_DIR/networks/"

cd "$EXP_DIR"
rm -rf "$WORK"
echo "=== sim_task done: task=$TID ==="
