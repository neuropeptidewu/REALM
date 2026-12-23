import numpy as np
import networkx as nx
import pygmtools as pygm

# N&S attack (Narayanan and Shmatikov, "De-anonymizing social networks",
# IEEE S&P 2009), following the pseudo-code of the paper.

def invert(mapping):
    """given a hashmap reverse the key-value pairs"""
    return {v: k for k, v in mapping.items()}


def eccentricity(scores):
    """(top score - second score) / standard deviation of the scores; 0 if undefined."""
    if len(scores) < 2:
        return 0.0
    std = np.std(scores)
    if std == 0:
        return 0.0
    sorted_scores = np.partition(scores, -2)  # faster than full sort
    frst = sorted_scores[-1]
    snd = sorted_scores[-2]
    return (frst - snd) / std


def MatchScore(G1, G2, mapping, node, mapped_values_set, node_to_idx2, idx_to_node2):
    """Scores of the unmapped nodes of G2 as the match of `node` in G1."""
    n2 = len(idx_to_node2)
    scores = np.zeros(n2)

    # paper: for (lnbr, lnode) in lgraph.edges
    for lnbr in G1.predecessors(node):
        if lnbr not in mapping:
            continue
        rnbr = mapping[lnbr]
        for rnode in G2.successors(rnbr):
            if rnode in mapped_values_set:
                continue
            idx = node_to_idx2[rnode]
            in_deg = G2.in_degree(rnode)
            if in_deg > 0:
                scores[idx] += 1.0 / (in_deg ** 0.5)

    # paper: for (lnode, lnbr) in lgraph.edges
    for lnbr in G1.successors(node):
        if lnbr not in mapping:
            continue
        rnbr = mapping[lnbr]
        for rnode in G2.predecessors(rnbr):
            if rnode in mapped_values_set:
                continue
            idx = node_to_idx2[rnode]
            out_deg = G2.out_degree(rnode)
            if out_deg > 0:
                scores[idx] += 1.0 / (out_deg ** 0.5)

    return scores


def propagationStep(G1, G2, mapping, mapped_values_set,
                    node_to_idx1, idx_to_node1,
                    node_to_idx2, idx_to_node2,
                    theta=0.15):
    """One propagation pass over the unmapped nodes of G1."""
    change = False
    inv_mapping = invert(mapping)
    # Pre-compute mapped keys set for G2->G1 reverse lookups
    mapped_keys_set = set(mapping.keys())

    for node1 in G1.nodes():
        if node1 in mapping:
            continue

        # Forward match: node1 in G1 -> ? in G2
        scores = MatchScore(G1, G2, mapping, node1,
                            mapped_values_set, node_to_idx2, idx_to_node2)

        # Skip if all scores are zero (no mapped neighbors)
        if np.max(scores) == 0:
            continue

        # Eccentricity check: is the best match sufficiently "outstanding"?
        if eccentricity(scores) < theta:
            continue

        best_idx = np.argmax(scores)
        rnode = idx_to_node2[best_idx]

        # Reverse match: rnode in G2 -> ? in G1
        rev_scores = MatchScore(G2, G1, inv_mapping, rnode,
                                mapped_keys_set, node_to_idx1, idx_to_node1)

        if np.max(rev_scores) == 0:
            continue

        rev_best_idx = np.argmax(rev_scores)
        reverse_match = idx_to_node1[rev_best_idx]

        # Only accept if bidirectional match is consistent
        if reverse_match == node1:
            mapping[node1] = rnode
            mapped_values_set.add(rnode)
            mapped_keys_set.add(node1)
            # Update inverse mapping incrementally
            inv_mapping[rnode] = node1
            change = True

    return mapping, change


def _build_node_index(G):
    """Build bidirectional mapping between node labels and contiguous indices."""
    nodes = list(G.nodes())
    node_to_idx = {n: i for i, n in enumerate(nodes)}
    idx_to_node = {i: n for i, n in enumerate(nodes)}
    return node_to_idx, idx_to_node


def deAnon(G1, G2, mapping, theta=0.15, k_iters=2000, verbose=False):
    """N&S propagation.
    Input: G1 (auxiliary network), G2 (released network), seed mapping
    {G1 node: G2 node}, eccentricity threshold theta, maximum number of
    propagation rounds k_iters.
    Output: the extended mapping {G1 node: G2 node}.
    """
    # undirected networks as directed (each edge in both directions)
    if not G1.is_directed():
        G1 = G1.to_directed()
    if not G2.is_directed():
        G2 = G2.to_directed()

    # Ensure mapping keys match graph node types (reticulate may pass string keys)
    if mapping:
        sample_graph_node = next(iter(G1.nodes()))
        sample_map_key = next(iter(mapping))
        if type(sample_graph_node) != type(sample_map_key):
            mapping = {type(sample_graph_node)(k): v for k, v in mapping.items()}

    node_to_idx1, idx_to_node1 = _build_node_index(G1)
    node_to_idx2, idx_to_node2 = _build_node_index(G2)

    # Maintain a set of already-mapped G2 nodes for O(1) lookup
    mapped_values_set = set(mapping.values())

    if verbose:
        print(f"Starting de-anonymization: G1={len(G1)} nodes, G2={len(G2)} nodes, "
              f"seeds={len(mapping)}, theta={theta}")

    for k in range(k_iters):
        prev_size = len(mapping)
        mapping, change = propagationStep(
            G1, G2, mapping, mapped_values_set,
            node_to_idx1, idx_to_node1,
            node_to_idx2, idx_to_node2,
            theta=theta
        )
        if verbose:
            print(f"  Iteration {k+1}: mappings {prev_size} -> {len(mapping)}"
                  f" (+{len(mapping) - prev_size})")
        if not change:
            if verbose:
                print(f"  Converged after {k+1} iterations.")
            break

    return mapping


