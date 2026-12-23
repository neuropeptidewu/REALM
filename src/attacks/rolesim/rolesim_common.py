"""RoleSim++ attack (Shao et al., "Fast de-anonymization of social networks
with structural information", Data Science and Engineering, 2019). The attack
is the C++ code of https://github.com/shuyang790/deanonymization, copied
unmodified into alpha/; this module writes its input files and scores its
matching.
"""

import os
import subprocess

import numpy as np


def load_pairs(path):
    """pair_a_c.txt -> list of (anonymized node, crawled node)."""
    pairs = []
    with open(path) as f:
        for line in f:
            p = line.split()
            if len(p) >= 2:
                pairs.append((int(p[0]), int(p[1])))
    return pairs


def load_undirected_edges(path):
    """Edge list file -> (n, set of edges in both directions), without self-loops."""
    with open(path) as f:
        n = int(f.readline().split()[0])
        edges = set()
        for line in f:
            p = line.split()
            if len(p) < 2:
                continue
            a, b = int(p[0]), int(p[1])
            if a != b:
                edges.add((a, b))
                edges.add((b, a))
    return n, edges


def _write_graph(path, n_nodes, edges):
    """Write "n_nodes n_edges" then one "u v" per (directed) edge."""
    edges = list(edges)
    with open(path, "w") as f:
        f.write("%d %d\n" % (n_nodes, len(edges)))
        for u, v in edges:
            f.write("%d %d\n" % (u, v))


def make_rep_rng(rep_id):
    """Per-rep generator, seeded 1000 + rep_id*100."""
    return np.random.default_rng(1000 + rep_id * 100)


def build_b1_perm_subgraph(anon_path, crawled_path, pair_path,
                           n_seed, rep_id, work_dir):
    """Remove n_seed random seed pairs from both networks, relabel the remaining
    anonymized nodes by a random permutation, and write
    data/{anonymized,crawled}.txt into work_dir.
    Returns (n_sub, truth), truth[anonymized label] = crawled label."""
    pairs = load_pairs(pair_path)
    n_total = len(pairs)
    if n_seed >= n_total:
        raise ValueError("n_seed (%d) >= n_pairs (%d)" % (n_seed, n_total))

    rng = make_rep_rng(rep_id)

    # 1. draw the seed pairs (removed), keep the rest as test pairs
    seed_idx = set(rng.choice(n_total, size=n_seed, replace=False).tolist())
    seed_anon = {pairs[i][0] for i in seed_idx}
    seed_crawled = {pairs[i][1] for i in seed_idx}
    test_pairs = [pairs[i] for i in range(n_total) if i not in seed_idx]

    # 2. read both graphs
    n_a, anon_edges = load_undirected_edges(anon_path)
    n_c, crawled_edges = load_undirected_edges(crawled_path)

    # 3. remap remaining nodes -> 1..n_sub (sorted) on each side independently
    def remap_for(n_nodes, seed_nodes):
        remain = sorted(x for x in range(1, n_nodes + 1) if x not in seed_nodes)
        return {old: i + 1 for i, old in enumerate(remain)}, len(remain)

    anon_remap, n_sub_a = remap_for(n_a, seed_anon)
    crawled_remap, n_sub_c = remap_for(n_c, seed_crawled)

    # 4. random permutation pi on the anonymized subgraph labels (1..n_sub_a)
    perm = rng.permutation(n_sub_a) + 1        # perm[p-1] = new label for label p

    def pi(x):
        return int(perm[x - 1])

    # 5. write the two subgraphs (both edge directions materialized)
    data_dir = os.path.join(work_dir, "data")
    os.makedirs(data_dir, exist_ok=True)

    _write_graph(
        os.path.join(data_dir, "crawled.txt"), n_sub_c,
        [(crawled_remap[a], crawled_remap[b]) for (a, b) in crawled_edges
         if a not in seed_crawled and b not in seed_crawled],
    )
    _write_graph(
        os.path.join(data_dir, "anonymized.txt"), n_sub_a,
        [(pi(anon_remap[a]), pi(anon_remap[b])) for (a, b) in anon_edges
         if a not in seed_anon and b not in seed_anon],
    )

    # 6. ground truth over the test nodes: anon label -> crawled label
    truth = {}
    for (a, c) in test_pairs:
        truth[pi(anon_remap[a])] = crawled_remap[c]

    n_sub = len(test_pairs)                     # = n_total - n_seed
    return n_sub, truth


def run_and_score(bin_path, work_dir, n_sub, truth):
    """Run the RoleSim++ binary in work_dir and score its matching (STDOUT).
    Returns (acc, correct, stderr)."""
    proc = subprocess.run(
        [os.path.abspath(bin_path)],
        cwd=work_dir,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        universal_newlines=True,   # text=True equivalent that works on Python 3.6
    )
    correct = 0
    for line in proc.stdout.splitlines():
        p = line.split()
        if len(p) < 2:
            continue
        u, v = int(p[0]), int(p[1])             # u = anon, v = predicted crawled
        if truth.get(u) == v:
            correct += 1
    acc = correct / n_sub if n_sub > 0 else float("nan")
    return acc, correct, proc.stderr


def eval_one(bin_path, data_dir, n_seed, rep_id, work_dir):
    """RoleSim++ on one dataset directory. Returns (acc, n_sub, correct, stderr)."""
    n_sub, truth = build_b1_perm_subgraph(
        os.path.join(data_dir, "anonymized.txt"),
        os.path.join(data_dir, "crawled.txt"),
        os.path.join(data_dir, "pair_a_c.txt"),
        n_seed, rep_id, work_dir,
    )
    acc, correct, err = run_and_score(bin_path, work_dir, n_sub, truth)
    return acc, n_sub, correct, err
