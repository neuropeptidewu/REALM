#!/bin/bash
#SBATCH --job-name=realm_goat
#SBATCH --partition=agsmall
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=8G
#SBATCH --time=8:00:00
# (time sized for the largest input: FT n=1415; sim n=750 finishes far sooner)

# ============================================================
# goat.sbatch — ONE array task of the GOAT attack stage:
# evaluates a single (method, rep) pair on a single core.
#
# Submitted as an array (0..7*reps-1) after organize; parallelism is
# entirely scheduler-level, one task per core, as in the R stage.
# Each task writes one part CSV;
# collect_parts.py (merge stage) assembles them.
#
# Positional args:
#   $1 = REPO      repo root
#   $2 = EXP_DIR   experiment dir
#   $3 = N_SEED    number of anchors (sim: 650)
#   $4 = N_REPS    repetitions per method
#
# Extra python deps vs the SeedGNN stage: ot (POT), numba.
# setup/setup_python_env.sh checks/installs them the same layered way.
# ============================================================

set -euo pipefail

REPO=$1
EXP_DIR=$2
N_SEED=$3
N_REPS=$4
TASK_ID=${SLURM_ARRAY_TASK_ID:?must run as an array job}

VENV=${VENV:-$HOME/venvs/seedgnn}
PYENV_RC=${PYENV_RC:-$HOME/.realm-eval-python.rc}

have_deps() { python3 -c "import torch, scipy, numpy, ot, numba" 2>/dev/null; }

if [ -f "$PYENV_RC" ]; then
  # shellcheck disable=SC1090
  source "$PYENV_RC"
elif [ -f "$VENV/bin/activate" ]; then
  # shellcheck disable=SC1090
  source "$VENV/bin/activate"
fi
if ! have_deps; then
  echo "Error: no python with torch+scipy+numpy+ot+numba found."
  echo "Run: bash setup/setup_python_env.sh (it checks MSI-provided modules first)"
  exit 1
fi

python3 "$REPO/src/attacks/goat/run_goat_task.py" \
  --datasets  "$EXP_DIR/datasets" \
  --parts-dir "$EXP_DIR/results/parts" \
  --n-seed    "$N_SEED" \
  --n-reps    "$N_REPS" \
  --task-id   "$TASK_ID"
