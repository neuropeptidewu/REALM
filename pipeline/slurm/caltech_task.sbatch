#!/bin/bash
#SBATCH --job-name=realm_caltech
#SBATCH --partition=agsmall
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=8G
#SBATCH --time=8:00:00

# ============================================================
# caltech_task.sbatch — one (method, rep) task on Caltech36
# (parallelized by job array)
#
# Submitted by submit_experiment.sh with positional args:
#   $1 = REPO      repo root (~/REALM)
#   $2 = EXP_DIR   experiment dir (/scratch.global/$USER/realm-eval/<exp_name>)
#   $3 = N_REPS    repetitions per method
#   $4 = PARAMS    defense params file (the experiment's params.json
#                  snapshot)
#   $5 = N_SEED    attack anchor count (submit_experiment.sh --n-seed);
#                  required, passed into the container as the N_SEED
#                  environment variable read by run_one_caltech.R
#
# Same isolated-work-dir mechanism as sim_task.sbatch; additionally
# links the raw Caltech36.mtx from the repo's data/ folder.
# ============================================================

set -euo pipefail

REPO=$1
EXP_DIR=$2
export N_REPS=$3
PARAMS=$4
N_SEED=${5:?N_SEED (5th argument) is required: submit via submit_experiment.sh --n-seed}

CONTAINER=${CONTAINER:-$HOME/containers/realm.sif}
TID=$SLURM_ARRAY_TASK_ID

echo "=== caltech_task | host=$(hostname) | task=$TID | n_reps=$N_REPS | n_seed=$N_SEED ==="

# Skip if already done (idempotent on array resubmission)
if [ -f "$EXP_DIR/results/result_${TID}.csv" ]; then
  echo "[Skip] result_${TID}.csv exists"
  exit 0
fi

WORK=$EXP_DIR/work/task_$TID
mkdir -p "$WORK" "$EXP_DIR/results" "$EXP_DIR/networks"
cd "$WORK"

# Flat layout: symlink all code + data into the work dir
ln -sf "$REPO"/src/realm/* .
ln -sf "$REPO"/src/networkgeneration/* .
ln -sf "$REPO"/src/defenses/* .
ln -sf "$REPO"/src/attacks/*.R "$REPO"/src/attacks/*.py .
ln -sf "$REPO"/RealData/run_one_caltech.R .
ln -sf "$REPO"/data/Caltech36.mtx .

apptainer exec --cleanenv \
  --env N_REPS="$N_REPS" \
  --env N_SEED="$N_SEED" \
  -B /scratch.global -B /users \
  "$CONTAINER" \
  Rscript run_one_caltech.R "$TID" "$PARAMS"

# Collect outputs
mv "result_${TID}.csv"     "$EXP_DIR/results/"
mv "crawled_${TID}.txt"    "$EXP_DIR/networks/"
mv "anonymized_${TID}.txt" "$EXP_DIR/networks/"
mv "pair_${TID}.txt"       "$EXP_DIR/networks/"

cd "$EXP_DIR"
rm -rf "$WORK"
echo "=== caltech_task done: task=$TID ==="
