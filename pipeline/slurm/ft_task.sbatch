#!/bin/bash
#SBATCH --job-name=realm_ft
#SBATCH --partition=agsmall
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=8G
#SBATCH --time=12:00:00

# ============================================================
# ft_task.sbatch — one (method, rep) task on Foursquare-Twitter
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
#                  environment variable read by run_one_ft.R
#
# Same isolated-work-dir mechanism as sim_task.sbatch; additionally
# links the raw foursquare-twitter.mat from the repo's data/ folder.
# Time limit is higher than sim/caltech: n=1415 makes the dense-matrix
# defenses and the DeAnon propagation noticeably slower.
# ============================================================

set -euo pipefail

REPO=$1
EXP_DIR=$2
export N_REPS=$3
PARAMS=$4
N_SEED=${5:?N_SEED (5th argument) is required: submit via submit_experiment.sh --n-seed}

CONTAINER=${CONTAINER:-$HOME/containers/realm.sif}
TID=$SLURM_ARRAY_TASK_ID

echo "=== ft_task | host=$(hostname) | task=$TID | n_reps=$N_REPS | n_seed=$N_SEED ==="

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
ln -sf "$REPO"/RealData/run_one_ft.R .
ln -sf "$REPO"/data/foursquare-twitter.mat .

apptainer exec --cleanenv \
  --env N_REPS="$N_REPS" \
  --env N_SEED="$N_SEED" \
  -B /scratch.global -B /users \
  "$CONTAINER" \
  Rscript run_one_ft.R "$TID" "$PARAMS"

# Collect outputs
mv "result_${TID}.csv"     "$EXP_DIR/results/"
mv "crawled_${TID}.txt"    "$EXP_DIR/networks/"
mv "anonymized_${TID}.txt" "$EXP_DIR/networks/"
mv "pair_${TID}.txt"       "$EXP_DIR/networks/"

cd "$EXP_DIR"
rm -rf "$WORK"
echo "=== ft_task done: task=$TID ==="
