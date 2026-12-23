#!/bin/bash
# Calibration of the defense strength parameters on the real networks
# (Caltech and Foursquare-Twitter), under the utility-controlled setting.
#
# Usage: bash Calibration/calibrate_real.sh --data caltech
#   --data D      caltech | ft (required)
#   --reps N      replications per candidate setting (default 50)
#   --name NAME   experiment dir name (default calib_<data>)
#   --scratch DIR experiment root (default /scratch.global/$USER/realm-eval)

set -uo pipefail   # no -e: sbatch --wait returns non-zero if any task fails

REPO=$(cd "$(dirname "$0")/.." && pwd)

DATA=""
REPS=50
NAME=""
SCRATCH_ROOT="/scratch.global/$USER/realm-eval"
MAX_ROUNDS=30

while [[ $# -gt 0 ]]; do
  case $1 in
    --data)    DATA=$2;         shift 2 ;;
    --reps)    REPS=$2;         shift 2 ;;
    --name)    NAME=$2;         shift 2 ;;
    --scratch) SCRATCH_ROOT=$2; shift 2 ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

case $DATA in
  caltech) DATA_FILE="$REPO/data/Caltech36.mtx" ;;
  ft)      DATA_FILE="$REPO/data/foursquare-twitter.mat" ;;
  *)
    grep '^#' "$0" | head -9
    exit 1
    ;;
esac
[ -z "$NAME" ] && NAME="calib_${DATA}"
EXP_DIR="$SCRATCH_ROOT/$NAME"
CONTAINER=${CONTAINER:-$HOME/containers/realm.sif}

if [ ! -f "$CONTAINER" ]; then
  echo "Error: container not found: $CONTAINER"
  echo "Build it first: sbatch setup/build_container.sh"
  exit 1
fi
if [ ! -f "$DATA_FILE" ]; then
  echo "Error: real-data input not found: $DATA_FILE (git pull the repo?)"
  exit 1
fi

mkdir -p "$EXP_DIR"/{evals,logs,work,manifests,out}

echo "=== Calibration: $NAME ==="
echo "  data=$DATA reps=$REPS"
echo "  dir: $EXP_DIR"

prev_sum=""
for round in $(seq 1 $MAX_ROUNDS); do
  MF="$EXP_DIR/manifests/round_${round}.txt"
  echo ""
  echo "--- round $round: replaying search over cached evaluations ---"
  python3 "$REPO/Calibration/calib_logic_real.py" \
    --exp-dir "$EXP_DIR" --data "$DATA" --reps "$REPS" \
    --manifest-out "$MF" || exit 1

  N=$(wc -l < "$MF")
  if [ "$N" -eq 0 ]; then
    echo ""
    echo "=== Calibration complete after $((round - 1)) evaluation rounds ==="
    echo "  params: $EXP_DIR/out/params_${DATA}.json"
    echo "  report: $EXP_DIR/out/calib_report_${DATA}.md"
    # Install the converged params into the repo: production submits
    # read them from there, and the result survives the 30-day scratch
    # purge. Left uncommitted on purpose — review and commit it.
    REPO_PARAMS="$REPO/Calibration/params/params_${DATA}.json"
    mkdir -p "$(dirname "$REPO_PARAMS")"
    if [ -f "$REPO_PARAMS" ] && cmp -s "$EXP_DIR/out/params_${DATA}.json" "$REPO_PARAMS"; then
      echo "  repo copy already up to date: $REPO_PARAMS"
    else
      cp "$EXP_DIR/out/params_${DATA}.json" "$REPO_PARAMS"
      echo "  installed -> $REPO_PARAMS"
      echo "  (git add/commit it so the $DATA parameters stay reproducible)"
    fi
    exit 0
  fi

  sum=$(sort "$MF" | md5sum | cut -d' ' -f1)
  if [ "$sum" == "$prev_sum" ]; then
    echo "Error: round $round requests the same evaluations as the previous"
    echo "round — tasks are failing persistently. Check $EXP_DIR/logs/ and"
    echo "re-run this command to resume."
    exit 1
  fi
  prev_sum=$sum

  # Submit in chunks of <=1000 tasks (Slurm MaxArraySize), wait for all.
  rm -f "$MF".chunk_*
  split -l 1000 -d "$MF" "$MF.chunk_"
  pids=()
  for chunk in "$MF".chunk_*; do
    CN=$(wc -l < "$chunk")
    echo "--- round $round: running $CN evaluations ($(basename "$chunk")) ---"
    sbatch --wait --parsable \
      --array=0-$((CN - 1)) \
      --output="$EXP_DIR/logs/calib_r${round}_%A_%a.out" \
      --error="$EXP_DIR/logs/calib_r${round}_%A_%a.err" \
      "$REPO/Calibration/calib_task_real.sbatch" \
      "$REPO" "$EXP_DIR" "$chunk" &
    pids+=($!)
  done
  wait "${pids[@]}" || true
done

echo "Error: not converged within $MAX_ROUNDS rounds — check the status"
echo "output above and $EXP_DIR/logs/. Re-run this command to resume."
exit 1
