# Add/Del: random edge addition and deletion (Ying and Wu, "Randomizing
# social networks: a spectrum preserving approach", SDM 2008). In each of
# k rounds, one existing edge is deleted and one non-edge is added, both
# chosen uniformly at random.

import networkx as nx
import numpy as np


def _first_missing_edge(nodes, edge_set):
    """Find one non-edge using node index order (used as dense-graph fallback)."""
    n = len(nodes)
    for i in range(n):
        u = nodes[i]
        for j in range(i + 1, n):
            v = nodes[j]
            if (u, v) not in edge_set:
                return (u, v)
    return None


def _add_del_core(G, k=1000, max_trials=2000):
    """
    Perform add/delete edge rewiring k times on an undirected simple graph.
    Uses O(1) expected updates per iteration by maintaining edge list + set.
    """
    if k is None:
        k = 1000
    k = int(k)
    if k < 0:
        raise ValueError("k must be >= 0")

    nodes = list(G.nodes())
    n = len(nodes)
    if n < 2 or k == 0:
        return G.copy()

    node_pos = {node: idx for idx, node in enumerate(nodes)}

    # Canonical edge direction by node index in `nodes`.
    edge_list = []
    for u, v in G.edges():
        if u == v:
            continue
        if node_pos[u] < node_pos[v]:
            edge_list.append((u, v))
        else:
            edge_list.append((v, u))

    edge_set = set(edge_list)
    edge_index = {e: i for i, e in enumerate(edge_list)}

    for _ in range(k):
        removed_edge = None

        # Remove one existing edge (if any) in O(1).
        if edge_list:
            rm_idx = int(np.random.randint(0, len(edge_list)))
            removed_edge = edge_list[rm_idx]
            last_edge = edge_list[-1]
            edge_list[rm_idx] = last_edge
            edge_index[last_edge] = rm_idx
            edge_list.pop()
            edge_set.remove(removed_edge)
            del edge_index[removed_edge]

        # Add one currently non-existing edge.
        new_edge = None
        for _trial in range(max_trials):
            u_idx = int(np.random.randint(0, n))
            v_idx = int(np.random.randint(0, n - 1))
            if v_idx >= u_idx:
                v_idx += 1
            if u_idx < v_idx:
                cand = (nodes[u_idx], nodes[v_idx])
            else:
                cand = (nodes[v_idx], nodes[u_idx])
            if cand not in edge_set:
                new_edge = cand
                break

        if new_edge is None:
            # Dense-graph fallback to avoid potential long random retries.
            if removed_edge is not None and removed_edge not in edge_set:
                new_edge = removed_edge
            else:
                new_edge = _first_missing_edge(nodes, edge_set)

        if new_edge is None:
            # No non-edge available (should only happen for n < 2).
            continue

        edge_set.add(new_edge)
        edge_index[new_edge] = len(edge_list)
        edge_list.append(new_edge)

    G_new = nx.Graph()
    G_new.add_nodes_from(nodes)
    G_new.add_edges_from(edge_list)
    return G_new


def addDel_fixed(G, k=1000):
    """Add/Del with k rounds; returns a new graph."""
    return _add_del_core(G, k=k)
