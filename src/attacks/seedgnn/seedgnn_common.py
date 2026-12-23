"""SeedGNN attack (Yu, Xu and Lin, "SeedGNN: graph neural network for
supervised seeded graph matching", ICML 2023). SeedGNN.py and the pretrained
weights model/SeedGNN-model.pth are copied unmodified from
https://github.com/Leron33/SeedGNN. Two variants: permonly (0/1 adjacency
input, reported in the paper) and permnorm (adjacency divided by its average
degree).
"""

import os
import sys
import types

import torch
from scipy.optimize import linear_sum_assignment

_HERE      = os.path.dirname(os.path.abspath(__file__))
MODEL_PATH = os.path.join(_HERE, "model", "SeedGNN-model.pth")

NUM_LAYERS = 6
HID        = 4


# SeedGNN.py imports reset() from torch_geometric; a stub replaces the package
def _stub_torch_geometric():
    if "torch_geometric" in sys.modules:
        return
    _tg = types.ModuleType("torch_geometric")
    _tg_nn = types.ModuleType("torch_geometric.nn")
    _tg_inits = types.ModuleType("torch_geometric.nn.inits")
    _tg_inits.reset = lambda *a, **k: None
    sys.modules["torch_geometric"] = _tg
    sys.modules["torch_geometric.nn"] = _tg_nn
    sys.modules["torch_geometric.nn.inits"] = _tg_inits


def load_model():
    """Load the pretrained SeedGNN once, frozen, on CPU."""
    _stub_torch_geometric()
    if _HERE not in sys.path:
        sys.path.insert(0, _HERE)
    from SeedGNN import SeedGNN  # noqa: E402

    model = SeedGNN(num_layers=NUM_LAYERS, hid=HID)
    model.load_state_dict(torch.load(MODEL_PATH, map_location="cpu"))
    model.eval()
    for p in model.parameters():
        p.requires_grad = False
    return model


def load_edge_list(path):
    """Return (n, dense float32 symmetric adjacency)."""
    with open(path) as f:
        first = f.readline().split()
        n = int(first[0])
        A = torch.zeros((n, n), dtype=torch.float32)
        for line in f:
            parts = line.split()
            if len(parts) < 2:
                continue
            i = int(parts[0]) - 1
            j = int(parts[1]) - 1
            A[i, j] = 1.0
            A[j, i] = 1.0
    return n, A


def load_base(path, n):
    """pair_a_c.txt -> base[a] = c (crawled node a -> anonymized node c)."""
    base = torch.arange(n, dtype=torch.long)
    with open(path) as f:
        for line in f:
            parts = line.split()
            if len(parts) < 2:
                continue
            a = int(parts[0]) - 1
            c = int(parts[1]) - 1
            base[a] = c
    return base


def rep_dir(datasets_dir, method, rep_id):
    return os.path.join(datasets_dir, method, str(rep_id))


def permute_graph(G2, old2new):
    """Relabel anonymized graph: G2p[old2new[u], old2new[v]] = G2[u, v]."""
    G2p = torch.zeros_like(G2)
    idx = old2new
    G2p[idx.unsqueeze(1), idx.unsqueeze(0)] = G2
    return G2p


def normalize_graph(G):
    """Adjacency divided by its average degree (the permnorm variant)."""
    deg_mean = G.sum(dim=1).mean()
    if deg_mean <= 0:
        return G
    return G / deg_mean


def make_rep_rng(rep_id):
    """Per-rep generator, seeded 1000 + rep_id*100."""
    g = torch.Generator()
    g.manual_seed(1000 + rep_id * 100)
    return g


def eval_one(model, G1, G2, base, rep_id, n_seed, normalize=False):
    """SeedGNN on the crawled network G1 and the randomly relabeled anonymized
    network G2. Returns (accuracy over the non-seed nodes, n_test);
    normalize=True gives the permnorm variant."""
    n = G1.shape[0]
    gen = make_rep_rng(rep_id)

    perm_all = torch.randperm(n, generator=gen)
    anchors = perm_all[:n_seed]                  # crawled-side seed nodes
    old2new = torch.randperm(n, generator=gen)   # relabel anonymized nodes
    truth = old2new[base]                        # crawled a -> new anon label

    G2p = permute_graph(G2, old2new)

    G1_in, G2_in = G1, G2p
    if normalize:
        G1_in = normalize_graph(G1)
        G2_in = normalize_graph(G2p)

    seeds = [anchors, truth[anchors]]
    is_seed = torch.zeros(n, dtype=torch.bool)
    is_seed[anchors] = True
    test_mask = ~is_seed
    n_test = int(test_mask.sum().item())

    with torch.no_grad():
        Y_L, _ = model(G1_in, G2_in, seeds)
    S = Y_L.detach().numpy()
    _, col = linear_sum_assignment(-S)
    pred = torch.tensor(col)

    correct = int((pred[test_mask] == truth[test_mask]).sum().item())
    acc = correct / n_test if n_test > 0 else float("nan")
    return acc, n_test
