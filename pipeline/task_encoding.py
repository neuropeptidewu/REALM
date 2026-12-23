"""Shared task-id encoding for the Slurm-array attack stages.

Parallelism in this pipeline lives at the SCHEDULER level (one Slurm array
task = one (method, rep) evaluation on one core), never inside the code;
this is required for the real-data experiments, where a single evaluation
is heavy.

The encoding must match the R runners (run_one_*.R) and
organize_networks.sh exactly:
  METHODS order is NOT alphabetical
  method_idx = task_id // n_reps   (0..6)
  rep_id     = task_id %  n_reps + 1   (1..n_reps)
"""

METHODS = ["none", "realm", "recon", "addDel", "rw", "kanon", "spectral_add"]


def decode(task_id, n_reps):
    """task_id -> (method_name, rep_id). Raises on out-of-range ids."""
    task_id = int(task_id)
    n_reps = int(n_reps)
    method_idx = task_id // n_reps
    rep_id = task_id % n_reps + 1
    if task_id < 0 or method_idx >= len(METHODS):
        raise ValueError("task_id %d out of range for n_reps=%d (max %d)"
                         % (task_id, n_reps, len(METHODS) * n_reps - 1))
    return METHODS[method_idx], rep_id
