import numpy as np
import networkx as nx
import random

# Spectral: spectrum-preserving edge switching (Ying and Wu, "Randomizing
# social networks: a spectrum preserving approach", SDM 2008,
# https://doi.org/10.1137/1.9781611972788.67). In each of k_iters rounds a
# random edge is removed and, if one is found, an edge chosen by
# find_increaser() or find_decreaser() is added; these limit the change in
# the largest adjacency eigenvalue and the second-smallest Laplacian
# eigenvalue. Otherwise the removed edge is put back.


def _first_valid_pair(mask):
    """Return first True (row-major) position from a boolean matrix."""
    idx = np.flatnonzero(mask)
    if idx.size == 0:
        return (None, None)
    n_cols = mask.shape[1]
    flat = int(idx[0])
    return (flat // n_cols, flat % n_cols)


def find_increaser(edge_mask, edge, v1_outer, u2_outer, mus_gap, u2_sq, u2_pair_sq_sum):
    """
    Takes network edge mask
    edge candidate to drop 
    precomputed outer products / squared terms
    ++++++++++++++++++++++
    Return: an edge that if it is add and 'edge' would increase the largest eigenvalue
    """
    (i, j) = edge
    base_v = v1_outer[i, j]
    base_u = u2_outer[i, j]

    t1 = (base_v - v1_outer) > 0
    t2 = (base_u - u2_outer) < 0

    b = 2.0 * (u2_outer - base_u)
    nonzero_b = b != 0

    a = (u2_sq[i] + u2_sq[j]) + u2_pair_sq_sum
    t3 = np.zeros_like(edge_mask, dtype=bool)
    t3[nonzero_b] = mus_gap > (a[nonzero_b] / b[nonzero_b])

    valid = (~edge_mask) & t1 & t2 & nonzero_b & t3
    return _first_valid_pair(valid)



def find_decreaser(edge_mask, edge, v1_outer, u2_outer, lambda_gap, v1_sq, v1_pair_sq_sum):
    """
    Takes network edge mask
    edge candidate to drop 
    precomputed outer products / squared terms
    ++++++++++++++++++++++
    Return: an edge that if it is add and 'edge' would decrease the largest eigenvalue
    """
    (i, j) = edge
    base_v = v1_outer[i, j]
    base_u = u2_outer[i, j]

    t1 = (base_v - v1_outer) < 0
    t2 = (base_u - u2_outer) > 0

    b = 2.0 * (v1_outer - base_v)
    nonzero_b = b != 0

    a = (v1_sq[i] + v1_sq[j]) + v1_pair_sq_sum
    t3 = np.zeros_like(edge_mask, dtype=bool)
    t3[nonzero_b] = lambda_gap > (a[nonzero_b] / b[nonzero_b])

    valid = (~edge_mask) & t1 & t2 & nonzero_b & t3
    return _first_valid_pair(valid)

def find_eigs(A):
    """Given adj. matrix find the eigenvalue/vectors. This can be speed up as we don't need all of them just the 2 largest"""
    values, vectors = np.linalg.eig(A)
    return values, vectors[:, :2]

def Anon_sadd(G,args):
    """ Given a networkx Graph G and [number of iterations] perform the spectral preserving add/del method 
    """
    k_iters = int(args[0])
    L = nx.laplacian_matrix(G).toarray()
    A = nx.adjacency_matrix(G).toarray()
    lambdas, v1 = find_eigs(A) #dont need all of them
    v1 = np.real(v1[:, 0])
    mus, u2 = find_eigs(L)
    u2 = np.real(u2[:,1])
    print(len(G))
    k = 0 
    edges = {(int(u), int(v)) for (u, v) in G.edges()}
    n = len(G)
    edge_mask = np.zeros((n, n), dtype=bool)
    for (u, v) in edges:
        edge_mask[u, v] = True
        edge_mask[v, u] = True

    v1_outer = np.outer(v1, v1)
    u2_outer = np.outer(u2, u2)
    v1_sq = np.square(v1)
    u2_sq = np.square(u2)
    v1_pair_sq_sum = v1_sq[:, None] + v1_sq[None, :]
    u2_pair_sq_sum = u2_sq[:, None] + u2_sq[None, :]
    lambda_gap = np.real(lambdas[0] - lambdas[1])
    mus_gap = np.real(mus[2] - mus[1])

    while(k <k_iters):
        if not edges:
            break
        (t,w) = random.choice(list(edges))
        edges.discard((t,w))
        t = int(t)
        w = int(w)
        edge_mask[t, w] = False
        edge_mask[w, t] = False

        if(k // 2 == 0 ):
            (u,v) = find_increaser(edge_mask, (t, w), v1_outer, u2_outer, mus_gap, u2_sq, u2_pair_sq_sum)
            if(u == None): 
                edges.add((t,w))
                edge_mask[t, w] = True
                edge_mask[w, t] = True
                k += 1
                continue
            else:
                edges.add((u,v))
                edge_mask[u, v] = True
                edge_mask[v, u] = True
        else: 
            (u,v) = find_decreaser(edge_mask, (t, w), v1_outer, u2_outer, lambda_gap, v1_sq, v1_pair_sq_sum)
            if(u == None): 
                edges.add((t,w))
                edge_mask[t, w] = True
                edge_mask[w, t] = True
                k += 1
                continue
            else:
                edges.add((u,v))
                edge_mask[u, v] = True
                edge_mask[v, u] = True
        k += 1


    H = nx.empty_graph(len(G))
    print(len(H))
    for edge in edges:
        H.add_edge(edge[0], edge[1])
    return H, {i : i for i in H.nodes}
    
