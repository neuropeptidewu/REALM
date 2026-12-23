#!/bin/bash
#SBATCH --job-name=realm_rolesim
#SBATCH --partition=agsmall
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=4G
#SBATCH --time=1:00:00

# ============================================================
# rolesim.sbatch — ONE array task of the RoleSim++ attack stage:
# evaluates a single (method, rep) pair on a single core.
#
# Submitted as an array (0..7*reps-1) after organize and rolesim_build;
# parallelism is entirely scheduler-level, one task per core, as in
# the R stage. Each task writes one part CSV;
# collect_parts.py (merge stage) assembles them.
#
# Protocol: B1 seed removal + per-rep permutation
# (truth = pi), scored on the NeighborMatch full matching, n_seed = 650.
#
# Positional args:
#   $1 = REPO      repo root
#   $2 = EXP_DIR   experiment dir
#   $3 = N_SEED    number of removed seed pairs (sim: 650)
#   $4 = N_REPS    repetitions per method
#
# Only needs python3 + numpy (the MSI compute-node system python has it);
# falls back to the pipeline python env if not.
# ============================================================

set -euo pipefail

REPO=$1
EXP_DIR=$2
N_SEED=$3
N_REPS=$4
TASK_ID=${SLURM_ARRAY_TASK_ID:?must run as an array job}

VENV=${VENV:-$HOME/venvs/seedgnn}
PYENV_RC=${PYENV_RC:-$HOME/.realm-eval-python.rc}

if ! python3 -c "import numpy" 2>/dev/null; then
  if [ -f "$PYENV_RC" ]; then
    # shellcheck disable=SC1090
    source "$PYENV_RC"
  elif [ -f "$VENV/bin/activate" ]; then
    # shellcheck disable=SC1090
    source "$VENV/bin/activate"
  fi
fi
if ! python3 -c "import numpy" 2>/dev/null; then
  echo "Error: no python3 with numpy found."
  echo "Run: bash setup/setup_python_env.sh (it checks MSI-provided modules first)"
  exit 1
fi

python3 "$REPO/src/attacks/rolesim/run_rolesim_task.py" \
  --datasets  "$EXP_DIR/datasets" \
  --parts-dir "$EXP_DIR/results/parts" \
  --bin       "$EXP_DIR/work/rolesim_src/main" \
  --n-seed    "$N_SEED" \
  --n-reps    "$N_REPS" \
  --task-id   "$TASK_ID" \
  --work      "$EXP_DIR/work/rolesim/$TASK_ID"
