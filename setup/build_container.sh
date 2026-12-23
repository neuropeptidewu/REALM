#!/bin/bash
#SBATCH --job-name=build_realm_sif
#SBATCH --partition=agsmall
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=4
#SBATCH --mem=16G
#SBATCH --time=4:00:00
#SBATCH --output=build_realm_sif_%j.out
#SBATCH --error=build_realm_sif_%j.err

# ============================================================
# build_container.sh — build the realm.sif apptainer image on MSI from
# setup/realm.def (rocker/r-ver:4.4 + libgsl-dev + gsl 2.1-8 from
# archive + diffpriv + 18 R pkgs + 5 py pkgs).
# The def file verifies the R packages in %post and aborts the build if
# any is missing; a final check below re-verifies from the finished image.
#
# Usage (either works; sbatch recommended, R compilation takes a while):
#   sbatch setup/build_container.sh [output.sif]
#   bash   setup/build_container.sh [output.sif]
#
# Default output: ~/containers/realm.sif (where submit_experiment.sh
# expects it; override there with CONTAINER=...).
#
# Build scratch/cache go to /scratch.global/$USER to protect the home
# quota. If the unprivileged build fails, we retry with --fakeroot; if
# that also fails, ask MSI support (help@msi.umn.edu) to enable fakeroot
# for your account.
# ============================================================

set -euo pipefail

# Resolve the repo root both under sbatch (SLURM_SUBMIT_DIR) and bash.
if [ -n "${SLURM_SUBMIT_DIR:-}" ] && [ -f "$SLURM_SUBMIT_DIR/setup/realm.def" ]; then
  REPO=$SLURM_SUBMIT_DIR
else
  REPO=$(cd "$(dirname "$0")/.." && pwd)
fi
DEF="$REPO/setup/realm.def"
OUT=${1:-$HOME/containers/realm.sif}

[ -f "$DEF" ] || { echo "Error: def file not found: $DEF"; exit 1; }

if ! command -v apptainer >/dev/null 2>&1; then
  echo "Error: apptainer not on PATH."
  echo "Try 'module load apptainer' in your shell, then resubmit."
  exit 1
fi

export APPTAINER_TMPDIR=${APPTAINER_TMPDIR:-/scratch.global/$USER/apptainer_tmp}
export APPTAINER_CACHEDIR=${APPTAINER_CACHEDIR:-/scratch.global/$USER/apptainer_cache}
mkdir -p "$APPTAINER_TMPDIR" "$APPTAINER_CACHEDIR" "$(dirname "$OUT")"

echo "=== building $OUT from $DEF (host: $(hostname)) ==="
echo "    tmp:   $APPTAINER_TMPDIR"
echo "    cache: $APPTAINER_CACHEDIR"

if ! apptainer build "$OUT" "$DEF"; then
  echo "--- unprivileged build failed, retrying with --fakeroot ---"
  if ! apptainer build --fakeroot "$OUT" "$DEF"; then
    echo "Error: build failed with and without --fakeroot."
    echo "Ask MSI support (help@msi.umn.edu) to enable fakeroot for your account."
    exit 1
  fi
fi

# ---- Verify from the finished image (same list the def validates) ----
echo "=== verifying image ==="
apptainer exec "$OUT" R --vanilla -q -e "
required <- c('igraph','transport','Matrix','clue','reticulate',
              'doParallel','foreach','rmutil','truncnorm',
              'randnet','RSpectra','irlba','R.matlab',
              'diffpriv','EnvStats','prodlim','xtable','HCD')
missing <- required[!sapply(required, requireNamespace, quietly=TRUE)]
if (length(missing) > 0) stop('MISSING R PACKAGES: ', paste(missing, collapse=', '))
cat('R packages OK:', length(required), 'checked\n')"
apptainer exec "$OUT" python3 -c "import numpy, networkx, pygmtools, scipy, pandas; print('Python packages OK: 5 checked')"

echo "=== done: $OUT ==="
