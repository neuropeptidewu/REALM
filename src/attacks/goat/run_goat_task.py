#!/usr/bin/env python3
"""GOAT attack (Saad-Eldin et al., "Graph matching via optimal transport",
arXiv:2111.05366, 2021) on one (method, rep) pair of an experiment: one task
of the GOAT Slurm array, writing one part CSV. gmp/ is copied unmodified from
https://github.com/neurodata/goat (MIT License, see gmp/LICENSE).

Usage:
  python3 run_goat_task.py --datasets <root> --parts-dir <dir> \
      --n-seed 650 --n-reps 100 --task-id $SLURM_ARRAY_TASK_ID
"""

import argparse
import csv
import os
import sys

import numpy as np
import torch

_HERE = os.path.dirname(os.path.abspath(__file__))
_REPO = os.path.dirname(os.path.dirname(os.path.dirname(_HERE)))
sys.path.insert(0, os.path.join(_REPO, "pipeline"))         # task_encoding
sys.path.insert(0, os.path.join(os.path.dirname(_HERE), "seedgnn"))
sys.path.insert(0, _HERE)

import task_encoding                          # noqa: E402
import seedgnn_common as C                    # noqa: E402
from gmp import quadratic_assignment_ot       # noqa: E402


def eval_one_goat(G1, G2, base, rep_id, n_seed):
    """GOAT on the crawled network and the randomly relabeled anonymized network.
    Returns (accuracy over the non-seed nodes, n_test)."""
    n = G1.shape[0]
    gen = C.make_rep_rng(rep_id)

    # Same draws, in the same order, as seedgnn_common.eval_one
    perm_all = torch.randperm(n, generator=gen)
    anchors = perm_all[:n_seed]                  # crawled-side seed nodes
    old2new = torch.randperm(n, generator=gen)   # relabel anonymized nodes
    truth = old2new[base]                        # crawled a -> new anon label

    G2p = C.permute_graph(G2, old2new)

    # Inverse map: new anon label c -> crawled node
    anon2crawled = torch.empty(n, dtype=torch.long)
    anon2crawled[truth] = torch.arange(n)

    A = G2p.numpy().astype(float)                # anonymized, permuted
    B = G1.numpy().astype(float)                 # crawled
    seeds = np.stack(
        [truth[anchors].numpy(), anchors.numpy()], axis=1
    )                                            # rows: (anon_idx, crawled_idx)

    res = quadratic_assignment_ot(
        A, B, options=dict(maximize=True, partial_match=seeds)
    )
    pred = np.asarray(res["col_ind"])            # anon idx -> crawled idx

    is_seed_anon = np.zeros(n, dtype=bool)
    is_seed_anon[truth[anchors].numpy()] = True
    test_mask = ~is_seed_anon
    n_test = int(test_mask.sum())

    correct = int((pred[test_mask] == anon2crawled.numpy()[test_mask]).sum())
    acc = correct / n_test if n_test > 0 else float("nan")
    return acc, n_test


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
    part_path = os.path.join(args.parts_dir, "goat_%d.csv" % args.task_id)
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

    acc, n_test = eval_one_goat(G1, G2, base, rep_id, n_seed=args.n_seed)
    print("%s rep %d  acc=%.4f  (n_test=%d)" % (method, rep_id, acc, n_test))

    with open(part_path, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["method", "rep_id", "n_test", "acc"])
        w.writerow([method, rep_id, n_test, "%.6f" % acc])
    print("wrote %s" % part_path)


if __name__ == "__main__":
    main()
