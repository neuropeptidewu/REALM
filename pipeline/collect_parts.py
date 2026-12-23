#!/usr/bin/env python3
"""Assemble the per-task part CSVs written by the Slurm-array attack stages
into the raw/table CSVs the merge stage expects.

Reads (under <results>/parts/):
  rolesim_<tid>.csv   method,rep_id,n_test,acc
  goat_<tid>.csv      method,rep_id,n_test,acc
  seedgnn_<tid>.csv   method,rep_id,n_test,acc_permonly,acc_permnorm

Writes (under <results>/):
  rolesim_raw.csv           goat_raw.csv
  seedgnn_permonly_raw.csv  seedgnn_permnorm_raw.csv
      columns: method,rep_id,n_test,acc  (what merge_results.R reads)
  *_table.csv               per-method mean/sd (informational)

Missing parts are reported but tolerated (mirrors the merge stage's
tolerance for occasional failed tasks). Attacks with zero parts are
skipped entirely — merge_results.R then fills their column with NA.
Pure stdlib, runs on the compute-node system python (>=3.6).
"""

import argparse
import csv
import glob
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from task_encoding import METHODS  # noqa: E402


def method_rank(name):
    return METHODS.index(name) if name in METHODS else len(METHODS)


def mean_sd(values):
    vals = [v for v in values if v == v]        # drop NaN
    if not vals:
        return float("nan"), float("nan"), 0
    n = len(vals)
    mu = sum(vals) / n
    if n == 1:
        return mu, float("nan"), 1
    var = sum((v - mu) ** 2 for v in vals) / (n - 1)
    return mu, var ** 0.5, n


def read_parts(parts_dir, prefix):
    """Read every <prefix>_<tid>.csv; return list of row dicts."""
    rows = []
    for path in glob.glob(os.path.join(parts_dir, "%s_*.csv" % prefix)):
        with open(path, newline="") as f:
            for rec in csv.DictReader(f):
                rec["rep_id"] = int(rec["rep_id"])
                rows.append(rec)
    rows.sort(key=lambda r: (method_rank(r["method"]), r["method"], r["rep_id"]))
    return rows


def write_raw(path, rows, acc_field):
    with open(path, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["method", "rep_id", "n_test", "acc"])
        for r in rows:
            w.writerow([r["method"], r["rep_id"], r["n_test"], r[acc_field]])


def write_table(path, rows, acc_field):
    with open(path, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["method", "n", "mean", "sd"])
        for m in METHODS:
            accs = [float(r[acc_field]) for r in rows if r["method"] == m]
            mu, sd, n = mean_sd(accs)
            w.writerow([m, n, "%.6f" % mu, "%.6f" % sd])


def collect(results_dir, prefix, outputs, expected):
    """outputs: list of (raw_name, table_name, acc_field)."""
    parts_dir = os.path.join(results_dir, "parts")
    rows = read_parts(parts_dir, prefix)
    if not rows:
        print("[WARN] %-8s no parts found, skipping (merge will show NA)" % prefix)
        return
    missing = expected - len(rows)
    status = "OK" if missing == 0 else "%d missing" % missing
    print("%-8s %d/%d parts (%s)" % (prefix, len(rows), expected, status))
    for raw_name, table_name, acc_field in outputs:
        write_raw(os.path.join(results_dir, raw_name), rows, acc_field)
        write_table(os.path.join(results_dir, table_name), rows, acc_field)
        print("  wrote %s + %s" % (raw_name, table_name))


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--results-dir", required=True,
                    help="experiment results dir (contains parts/)")
    ap.add_argument("--n-reps", type=int, required=True)
    args = ap.parse_args()

    expected = len(METHODS) * args.n_reps
    collect(args.results_dir, "rolesim",
            [("rolesim_raw.csv", "rolesim_table.csv", "acc")], expected)
    collect(args.results_dir, "goat",
            [("goat_raw.csv", "goat_table.csv", "acc")], expected)
    collect(args.results_dir, "seedgnn",
            [("seedgnn_permonly_raw.csv", "seedgnn_permonly_table.csv", "acc_permonly"),
             ("seedgnn_permnorm_raw.csv", "seedgnn_permnorm_table.csv", "acc_permnorm")],
            expected)


if __name__ == "__main__":
    main()
