#!/bin/bash
# ============================================================
# submit_experiment.sh — submit a whole experiment with one command
# (compute -> organize -> seedgnn/goat/rolesim -> merge)
#
# Usage:
#   bash submit_experiment.sh --mode <mode> [--lambda <avg.d>] [--n-seed <N>] [options]
#
# Required:
#   --mode    sim:       indep_utility | corr_utility | indep_acc | corr_acc
#             real data: caltech_full | ft_full
#   --lambda  target average degree — sim modes only (original sim = 100;
#             use smaller values for sparse-network experiments, e.g.
#             20/50/75). Real-data modes have a fixed degree; omit it.
#   --n-seed  attack anchor count — real-data modes only; no default, the
#             submission stops without it. It reaches every attack: the
#             three R attacks of stage 1 (via the N_SEED environment
#             variable) and the seedgnn/goat/rolesim stages. Must be
#             below the network size (caltech_full n=762, ft_full n=1415).
#
# Optional:
#   --reps N      repetitions per method (default 100)
#   --n-seed N    sim modes: must be 650 (the default). Stage 1 of the sim
#                 modes (run_one_sim.R) fixes its R attacks at 650, so any
#                 other value is refused instead of splitting the attacks
#                 across two seed counts.
#   --name NAME   experiment name (default: sim <mode>_d<lambda>, real-data
#                 <dataset>_s<n_seed>, e.g. caltech_s250; used as directory
#                 name and output file prefix)
#   --scratch DIR experiment root (default /scratch.global/$USER/realm-eval)
#   --params F    calibrated defense params file.
#                 Default lookup order (sim modes; real-data modes use
#                 params_caltech.json / params_ft.json and the
#                 calib_caltech / calib_ft outputs the same way):
#                   1. $REPO/Calibration/params/params_d<lambda>.json
#                      (checked-in sets, e.g. params_d30.json)
#                   2. <scratch>/calib_d<lambda>/out/params_d<lambda>.json
#                      (Calibration/calibrate_sim.sh output); when this
#                      fallback is used, the file is also copied to 1.
#                      so the lambda stays reproducible from the repo —
#                      commit that copy (scratch is purged after 30 days)
#                 The file is snapshotted into <exp_dir>/params.json, which
#                 is what the tasks read and the archive stage uses for the
#                 method(param) folder names.
#
# Examples:
#   bash submit_experiment.sh --mode corr_utility --lambda 30    # 700 tasks -> corr_utility_d30
#   bash submit_experiment.sh --mode caltech_full --n-seed 250   # 700 tasks -> caltech_s250
#
# Pipeline (chained via Slurm job dependencies; safe to log out after
# submitting). ALL parallelism is scheduler-level — every array task is
# one (method, rep) unit on one core, no in-code parallelism (required
# for the heavy real-data experiments):
#   [single] rolesim_build.sbatch          compile alpha-RoleSim++ (no deps,
#          |                               runs alongside the sim array)
#   [array 0-(7*reps-1)] sim_task.sbatch   per task: generate+defend+5WS+3 attacks
#          |  afterany (single failed tasks don't block; merge tolerates gaps)
#   [single]             organize.sbatch   flat outputs -> datasets layout
#          |  afterany
#   [array] seedgnn.sbatch + [array] goat.sbatch + [array] rolesim.sbatch
#          |  afterany (all three arrays; rolesim also waits on the build)
#   [single]             merge.sbatch      collect parts -> raw CSVs, then
#                                          merge -> <name>_raw.csv + <name>_table.csv
# ============================================================

set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)

MODE=""
LAMBDA=""
REPS=100
N_SEED=""
NAME=""
SCRATCH_ROOT="/scratch.global/$USER/realm-eval"
PARAMS=""
REPO_PARAMS=""
PARAMS_FROM_CALIB=0

while [[ $# -gt 0 ]]; do
  case $1 in
    --mode)    MODE=$2;         shift 2 ;;
    --lambda)  LAMBDA=$2;       shift 2 ;;
    --reps)    REPS=$2;         shift 2 ;;
    --n-seed)  N_SEED=$2;       shift 2 ;;
    --name)    NAME=$2;         shift 2 ;;
    --scratch) SCRATCH_ROOT=$2; shift 2 ;;
    --params)  PARAMS=$2;       shift 2 ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

if [ -n "$N_SEED" ] && ! [[ $N_SEED =~ ^[1-9][0-9]*$ ]]; then
  echo "Error: --n-seed takes a positive integer, got '$N_SEED'"
  exit 1
fi

# Sim modes generate networks at --lambda; real-data modes have a fixed
# graph and take the anchor count from --n-seed (no default: the seed
# count is an experimental factor on real data, so a forgotten flag must
# not silently fall back to an earlier value).
case $MODE in
  indep_utility|corr_utility|indep_acc|corr_acc)
    if [ -z "$LAMBDA" ]; then
      grep '^#' "$0" | head -49
      exit 1
    fi
    if [ -n "$N_SEED" ] && [ "$N_SEED" != "650" ]; then
      echo "Error: sim modes run their R attacks at n_seed=650 (fixed in"
      echo "Simulation/run_one_sim.R); --n-seed $N_SEED would reach only the"
      echo "seedgnn/goat/rolesim stages. Omit --n-seed for sim modes."
      exit 1
    fi
    N_SEED=650
    [ -z "$NAME" ]   && NAME="${MODE}_d${LAMBDA}"
    REPO_PARAMS="$REPO/Calibration/params/params_d${LAMBDA}.json"
    if [ -z "$PARAMS" ]; then
      if [ -f "$REPO_PARAMS" ]; then
        PARAMS=$REPO_PARAMS
      else
        PARAMS="$SCRATCH_ROOT/calib_d${LAMBDA}/out/params_d${LAMBDA}.json"
        PARAMS_FROM_CALIB=1
      fi
    fi
    ;;
  caltech_full)
    if [ -z "$N_SEED" ]; then
      echo "Error: --n-seed is required for $MODE (no default)"
      exit 1
    fi
    N_NODES=762
    [ -z "$NAME" ]   && NAME="caltech_s${N_SEED}"
    REPO_PARAMS="$REPO/Calibration/params/params_caltech.json"
    if [ -z "$PARAMS" ]; then
      if [ -f "$REPO_PARAMS" ]; then
        PARAMS=$REPO_PARAMS
      else
        PARAMS="$SCRATCH_ROOT/calib_caltech/out/params_caltech.json"
        PARAMS_FROM_CALIB=1
      fi
    fi
    ;;
  ft_full)
    if [ -z "$N_SEED" ]; then
      echo "Error: --n-seed is required for $MODE (no default)"
      exit 1
    fi
    N_NODES=1415
    [ -z "$NAME" ]   && NAME="ft_s${N_SEED}"
    REPO_PARAMS="$REPO/Calibration/params/params_ft.json"
    if [ -z "$PARAMS" ]; then
      if [ -f "$REPO_PARAMS" ]; then
        PARAMS=$REPO_PARAMS
      else
        PARAMS="$SCRATCH_ROOT/calib_ft/out/params_ft.json"
        PARAMS_FROM_CALIB=1
      fi
    fi
    ;;
  "")
    grep '^#' "$0" | head -49
    exit 1
    ;;
  *) echo "Error: bad --mode '$MODE' (indep_utility|corr_utility|indep_acc|corr_acc|caltech_full|ft_full)"; exit 1 ;;
esac
if [ -n "${N_NODES:-}" ] && [ "$N_SEED" -ge "$N_NODES" ]; then
  echo "Error: --n-seed $N_SEED must be below the $MODE network size ($N_NODES)"
  exit 1
fi
EXP_DIR="$SCRATCH_ROOT/$NAME"
CONTAINER=${CONTAINER:-$HOME/containers/realm.sif}
VENV=${VENV:-$HOME/venvs/seedgnn}
PYENV_RC=${PYENV_RC:-$HOME/.realm-eval-python.rc}
N_TASKS=$((7 * REPS))
ARRAY_MAX=$((N_TASKS - 1))

# ---- Stage-1 dispatch: which sbatch generates the (method, rep) data ----
case $MODE in
  caltech_full)
    TASK_SBATCH="$REPO/pipeline/slurm/caltech_task.sbatch"
    TASK_ARGS=("$REPO" "$EXP_DIR" "$REPS" "$EXP_DIR/params.json" "$N_SEED")
    DATA_FILE="$REPO/data/Caltech36.mtx"
    ;;
  ft_full)
    TASK_SBATCH="$REPO/pipeline/slurm/ft_task.sbatch"
    TASK_ARGS=("$REPO" "$EXP_DIR" "$REPS" "$EXP_DIR/params.json" "$N_SEED")
    DATA_FILE="$REPO/data/foursquare-twitter.mat"
    ;;
  *)
    TASK_SBATCH="$REPO/pipeline/slurm/sim_task.sbatch"
    TASK_ARGS=("$REPO" "$EXP_DIR" "$MODE" "$LAMBDA" "$REPS" "$EXP_DIR/params.json")
    DATA_FILE=""
    ;;
esac

# ---- Preflight checks: fail here, not after hours in the queue ----
if [ ! -f "$CONTAINER" ]; then
  echo "Error: container not found: $CONTAINER"
  echo "Build it first:"
  echo "  sbatch setup/build_container.sh        # or: bash setup/build_container.sh"
  exit 1
fi
if [ -n "$DATA_FILE" ] && [ ! -f "$DATA_FILE" ]; then
  echo "Error: real-data input not found: $DATA_FILE (git pull the repo?)"
  exit 1
fi
if [ -n "$PARAMS" ] && [ ! -f "$PARAMS" ]; then
  echo "Error: defense params file not found: $PARAMS"
  echo "Neither a checked-in Calibration/params/ set nor a calibration"
  echo "output exists for this mode. Calibrate first (inside tmux):"
  if [[ $MODE == caltech_full || $MODE == ft_full ]]; then
    echo "  bash Calibration/calibrate_real.sh --data ${MODE%_full}"
  else
    echo "  bash Calibration/calibrate_sim.sh --lambda $LAMBDA"
  fi
  exit 1
fi
if [ ! -f "$PYENV_RC" ] && [ ! -f "$VENV/bin/activate" ] \
   && ! python3 -c "import torch, scipy, numpy, ot, numba" 2>/dev/null; then
  echo "Error: no python with torch+scipy+numpy+ot+numba available."
  echo "Run: bash setup/setup_python_env.sh (it checks MSI-provided modules before installing)"
  exit 1
fi

mkdir -p "$EXP_DIR"/{results,results/parts,networks,logs,work}

# Snapshot the params file into the experiment dir: tasks read the
# snapshot (not the source), so the experiment stays self-describing
# even if the source file is later recalibrated.
if [ -n "$PARAMS" ]; then
  cp "$PARAMS" "$EXP_DIR/params.json"
fi

# Calibration-output fallback: also keep a repo copy next to the
# checked-in sets, so this lambda stays reproducible after scratch is
# purged (30 days). Left uncommitted on purpose — review and commit it.
if [ "$PARAMS_FROM_CALIB" = "1" ] && [ ! -f "$REPO_PARAMS" ]; then
  mkdir -p "$(dirname "$REPO_PARAMS")"
  cp "$PARAMS" "$REPO_PARAMS"
  echo "  saved calibration params -> $REPO_PARAMS"
  echo "  (new untracked file: git add/commit it to keep lambda=$LAMBDA reproducible)"
fi

echo "=== Experiment: $NAME ==="
echo "  mode=$MODE lambda=${LAMBDA:-fixed-by-data} reps=$REPS n_seed=$N_SEED"
if [ -n "$PARAMS" ]; then
  echo "  params: $PARAMS -> $EXP_DIR/params.json"
fi
echo "  tasks: $N_TASKS (array 0-$ARRAY_MAX)"
echo "  dir:   $EXP_DIR"

# ---- Submit the chain (all attack stages are arrays: 1 task = 1 core) ----
jid0=$(sbatch --parsable \
  --output="$EXP_DIR/logs/rolesim_build_%j.out" \
  --error="$EXP_DIR/logs/rolesim_build_%j.err" \
  "$REPO/pipeline/slurm/rolesim_build.sbatch" "$REPO" "$EXP_DIR")
echo "  [0] rolesim build: job $jid0 (no deps, compiles alongside sim)"

jid1=$(sbatch --parsable \
  --array=0-$ARRAY_MAX \
  --output="$EXP_DIR/logs/sim_%A_%a.out" \
  --error="$EXP_DIR/logs/sim_%A_%a.err" \
  "$TASK_SBATCH" "${TASK_ARGS[@]}")
echo "  [1] compute array: job $jid1 ($N_TASKS tasks, $(basename "$TASK_SBATCH"))"

jid2=$(sbatch --parsable \
  --dependency=afterany:$jid1 \
  --output="$EXP_DIR/logs/organize_%j.out" \
  --error="$EXP_DIR/logs/organize_%j.err" \
  "$REPO/pipeline/slurm/organize.sbatch" "$REPO" "$EXP_DIR" "$REPS")
echo "  [2] organize     : job $jid2 (after $jid1)"

jid3=$(sbatch --parsable \
  --array=0-$ARRAY_MAX \
  --dependency=afterany:$jid2 \
  --output="$EXP_DIR/logs/seedgnn_%A_%a.out" \
  --error="$EXP_DIR/logs/seedgnn_%A_%a.err" \
  "$REPO/pipeline/slurm/seedgnn.sbatch" "$REPO" "$EXP_DIR" "$N_SEED" "$REPS")
echo "  [3] seedgnn array: job $jid3 ($N_TASKS tasks, after $jid2)"

jid4=$(sbatch --parsable \
  --array=0-$ARRAY_MAX \
  --dependency=afterany:$jid2 \
  --output="$EXP_DIR/logs/goat_%A_%a.out" \
  --error="$EXP_DIR/logs/goat_%A_%a.err" \
  "$REPO/pipeline/slurm/goat.sbatch" "$REPO" "$EXP_DIR" "$N_SEED" "$REPS")
echo "  [4] goat array   : job $jid4 ($N_TASKS tasks, after $jid2)"

jid5=$(sbatch --parsable \
  --array=0-$ARRAY_MAX \
  --dependency=afterany:$jid2:$jid0 \
  --output="$EXP_DIR/logs/rolesim_%A_%a.out" \
  --error="$EXP_DIR/logs/rolesim_%A_%a.err" \
  "$REPO/pipeline/slurm/rolesim.sbatch" "$REPO" "$EXP_DIR" "$N_SEED" "$REPS")
echo "  [5] rolesim array: job $jid5 ($N_TASKS tasks, after $jid2 and $jid0)"

jid6=$(sbatch --parsable \
  --dependency=afterany:$jid3:$jid4:$jid5 \
  --output="$EXP_DIR/logs/merge_%j.out" \
  --error="$EXP_DIR/logs/merge_%j.err" \
  "$REPO/pipeline/slurm/merge.sbatch" "$REPO" "$EXP_DIR" "$NAME" "$REPS" "$N_SEED")
echo "  [6] merge        : job $jid6 (after $jid3, $jid4, $jid5)"

echo ""
echo "Monitor:  squeue -u \$USER"
echo "Result:   $EXP_DIR/results/${NAME}_table.csv"
