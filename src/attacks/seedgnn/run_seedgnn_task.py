#!/usr/bin/env python3
"""SeedGNN attack (Yu, Xu and Lin, ICML 2023), both variants, on one
(method, rep) pair of an experiment: one task of the SeedGNN Slurm array,
writing one part CSV.

Usage:
  python3 run_seedgnn_task.py --datasets <root> --parts-dir <dir> \
      --n-seed 650 --n-reps 100 --task-id $SLURM_ARRAY_TASK_ID
"""

import argparse
import csv
import os
import sys

import torch

_HERE = os.path.dirname(os.path.abspath(__file__))
_REPO = os.path.dirname(os.path.dirname(os.path.dirname(_HERE)))
sys.path.insert(0, os.path.join(_REPO, "pipeline"))  # for task_encoding
sys.path.insert(0, _HERE)                    # for seedgnn_common

import task_encoding                          # noqa: E402
import seedgnn_common as C                    # noqa: E402


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--datasets", required=True, help="datasets root")
    ap.add_argument("--parts-dir", required=True, help="per-task output CSVs")
    ap.add_argument("--n-seed", type=int, required=True)
    ap.add_argument("--n-reps", type=int, default=100)
    ap.add_argument("--task-id", type=int, required=True)
    args = ap.parse_args()

    torch.set_num_threads(int(os.environ.get("SLURM_CPUS_PER_TASK", "1")))

    method, rep_id = task_encoding.decode(args.task_id, args.n_reps)
    print("task %d -> method=%s rep=%d | n_seed=%d"
          % (args.task_id, method, rep_id, args.n_seed))

    os.makedirs(args.parts_dir, exist_ok=True)
    part_path = os.path.join(args.parts_dir, "seedgnn_%d.csv" % args.task_id)
    if os.path.isfile(part_path) and os.path.getsize(part_path) > 0:
        print("part exists, skipping: %s" % part_path)
        return

    d = C.rep_dir(args.datasets, method, rep_id)
    f_crawled = os.path.join(d, "crawled.txt")
    f_anon = os.path.join(d, "anonymized.txt")
    f_pair = os.path.join(d, "pair_a_c.txt")
    if not (os.path.isfile(f_crawled) and os.path.isfile(f_anon)
            and os.path.isfile(f_pair)):
        print("[WARN] input data missing under %s, nothing to do" % d)
        return

    n1, G1 = C.load_edge_list(f_crawled)
    n2, G2 = C.load_edge_list(f_anon)
    if n1 != n2:
        print("[WARN] node count mismatch %s/%d: %d vs %d, nothing to do"
              % (method, rep_id, n1, n2))
        return
    base = C.load_base(f_pair, n1)

    model = C.load_model()
    # eval_one draws from a fresh per-rep RNG each call, so the two variants
    # see identical anchors and permutation.
    acc_only, n_test = C.eval_one(model, G1, G2, base, rep_id,
                                  n_seed=args.n_seed, normalize=False)
    acc_norm, _ = C.eval_one(model, G1, G2, base, rep_id,
                             n_seed=args.n_seed, normalize=True)
    print("%s rep %d  permonly=%.4f  permnorm=%.4f  (n_test=%d)"
          % (method, rep_id, acc_only, acc_norm, n_test))

    with open(part_path, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["method", "rep_id", "n_test", "acc_permonly", "acc_permnorm"])
        w.writerow([method, rep_id, n_test,
                    "%.6f" % acc_only, "%.6f" % acc_norm])
    print("wrote %s" % part_path)


if __name__ == "__main__":
    main()
