#!/bin/bash
#SBATCH --job-name=realm_calib
#SBATCH --partition=agsmall
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=8G
#SBATCH --time=2:00:00

# One calibration evaluation on the synthetic networks (one job-array task).
# Submitted by calibrate_sim.sh with arguments REPO EXP_DIR MANIFEST LAMBDA.

set -euo pipefail

REPO=$1
EXP_DIR=$2
MANIFEST=$3
LAMBDA=$4

CONTAINER=${CONTAINER:-$HOME/containers/realm.sif}
TID=$SLURM_ARRAY_TASK_ID

LINE=$(sed -n "$((TID + 1))p" "$MANIFEST")
if [ -z "$LINE" ]; then
  echo "[Error] no manifest line for task $TID in $MANIFEST"
  exit 1
fi
IFS='|' read -r MODE METHOD REP PARAMS OUT <<< "$LINE"

echo "=== calib_task_sim | host=$(hostname) | task=$TID | $MODE $METHOD rep=$REP params=$PARAMS ==="

if [ -f "$EXP_DIR/evals/$OUT" ]; then
  echo "[Skip] $OUT exists"
  exit 0
fi

WORK=$EXP_DIR/work/${SLURM_ARRAY_JOB_ID}_${TID}
mkdir -p "$WORK" "$EXP_DIR/evals"
cd "$WORK"

ln -sf "$REPO"/src/realm/* .
ln -sf "$REPO"/src/networkgeneration/* .
ln -sf "$REPO"/src/defenses/* .
ln -sf "$REPO"/src/attacks/*.R "$REPO"/src/attacks/*.py .
ln -sf "$REPO"/Calibration/run_one_calib_sim.R .

apptainer exec --cleanenv \
  -B /scratch.global -B /users \
  "$CONTAINER" \
  Rscript run_one_calib_sim.R "$MODE" "$METHOD" "$REP" "$LAMBDA" "$PARAMS" result.csv

mv result.csv "$EXP_DIR/evals/$OUT"

cd "$EXP_DIR"
rm -rf "$WORK"
echo "=== calib_task_sim done: $OUT ==="
