#!/usr/bin/env python3
"""RoleSim++ attack (Shao et al., Data Science and Engineering, 2019) on one
(method, rep) pair of an experiment: one task of the RoleSim++ Slurm array,
writing one part CSV.

Usage:
  python3 run_rolesim_task.py --datasets <root> --parts-dir <dir> \
      --bin <path/to/main> --n-seed 650 --n-reps 100 \
      --task-id $SLURM_ARRAY_TASK_ID --work <scratch>
"""

import argparse
import csv
import os
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
_REPO = os.path.dirname(os.path.dirname(os.path.dirname(_HERE)))
sys.path.insert(0, os.path.join(_REPO, "pipeline"))  # for task_encoding
sys.path.insert(0, _HERE)                    # for rolesim_common

import task_encoding                          # noqa: E402
from rolesim_common import eval_one           # noqa: E402


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--datasets", required=True, help="datasets root")
    ap.add_argument("--parts-dir", required=True, help="per-task output CSVs")
    ap.add_argument("--bin", required=True, help="compiled alpha-RoleSim++ binary")
    ap.add_argument("--n-seed", type=int, default=650)
    ap.add_argument("--n-reps", type=int, default=100)
    ap.add_argument("--task-id", type=int, required=True)
    ap.add_argument("--work", required=True, help="scratch working dir root")
    args = ap.parse_args()

    method, rep_id = task_encoding.decode(args.task_id, args.n_reps)
    print("task %d -> method=%s rep=%d | n_seed=%d"
          % (args.task_id, method, rep_id, args.n_seed))

    os.makedirs(args.parts_dir, exist_ok=True)
    part_path = os.path.join(args.parts_dir, "rolesim_%d.csv" % args.task_id)
    if os.path.isfile(part_path) and os.path.getsize(part_path) > 0:
        print("part exists, skipping: %s" % part_path)
        return

    if not os.path.isfile(args.bin):
        sys.exit("[ERROR] binary not found: %s (build stage missing?)" % args.bin)

    data_dir = os.path.join(args.datasets, method, str(rep_id))
    needed = [os.path.join(data_dir, f)
              for f in ("crawled.txt", "anonymized.txt", "pair_a_c.txt")]
    if not all(os.path.isfile(f) for f in needed):
        print("[WARN] input data missing under %s, nothing to do" % data_dir)
        return

    work = os.path.join(args.work, method, str(rep_id))
    acc, n_sub, correct, _err = eval_one(
        args.bin, data_dir, args.n_seed, rep_id, work)
    print("%s rep %d  acc=%.4f  (%d/%d)" % (method, rep_id, acc, correct, n_sub))

    with open(part_path, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["method", "rep_id", "n_test", "acc"])
        w.writerow([method, rep_id, n_sub, "%.6f" % acc])
    print("wrote %s" % part_path)


if __name__ == "__main__":
    main()
