#!/bin/bash
#SBATCH --job-name=realm_rolesim_build
#SBATCH --partition=agsmall
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=4
#SBATCH --mem=4G
#SBATCH --time=0:15:00

# ============================================================
# rolesim_build.sbatch — compile the alpha-RoleSim++ binary once per
# experiment, BEFORE the rolesim array starts (700 array tasks racing
# to compile the same binary would clobber each other).
#
# Builds from a per-experiment copy of the vendored source
# (src/attacks/rolesim/alpha): the upstream CMakeLists pins the binary output to
# the SOURCE directory, so building inside the repo clone would pollute
# it and concurrent experiments would collide.
#
# Depends only on the repo, not on the sim results, so it is submitted
# without dependencies and runs in parallel with the sim array.
#
# Positional args:
#   $1 = REPO      repo root
#   $2 = EXP_DIR   experiment dir
# ============================================================

set -euo pipefail

REPO=$1
EXP_DIR=$2

SRC_DIR="$EXP_DIR/work/rolesim_src"
BIN="$SRC_DIR/main"

echo "=== rolesim_build | host=$(hostname) | exp=$EXP_DIR ==="

if [ -x "$BIN" ]; then
  echo "binary already built: $BIN"
  exit 0
fi

rm -rf "$SRC_DIR"
mkdir -p "$SRC_DIR"
cp -r "$REPO/src/attacks/rolesim/alpha/." "$SRC_DIR/"
( cd "$SRC_DIR" \
  && cmake -DALPHA_R=ON -DBASELINE=OFF . \
  && make -j "${SLURM_CPUS_PER_TASK:-4}" )
[ -x "$BIN" ] || { echo "Error: build produced no binary at $BIN"; exit 1; }

echo "=== rolesim_build done: $BIN ==="
