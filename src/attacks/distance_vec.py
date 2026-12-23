# Distance-vector attack (Srivatsa and Hicks, "Deanonymizing mobility traces:
# using social network as a side-channel", ACM CCS 2012): seedless matching by
# the shortest-path distances to landmark nodes.

import pygmtools as pygm
import numpy as np 
import networkx as nx 
import itertools

# pygmtools solves the matching (Hungarian algorithm) with the numpy backend.
pygm.set_backend('numpy')
np.random.seed(0)


def to_matrix(D, ln):
    """Helper function to convert NDArray to a numpy matrix"""
    results = np.zeros((ln,ln))
    for i in D: 
        for j in i[1]:
            results[int(i[0]),int(j)] = i[1][j]
    return results 


def topk_from_dict(scores_dict,k ):
    """Helper function that finds the top k scores from a dictionary"""
    score_tuples = sorted([ (i, scores_dict[i]) for i in scores_dict], key= lambda x : x[1], reverse=True)
    top_k = [i[0] for i in score_tuples[:k]]
    return top_k


def find_landmarks(G,k):

    centrals = nx.betweenness_centrality(G)
    return topk_from_dict(centrals, k)

def generate_scores(G_anon, G_pub, lands_anon, lands_pub):
    """This computes the scores between pairs of nodes"""
    n1 = len(G_anon)
    n2 = len(G_pub)
    D_anon = nx.all_pairs_shortest_path_length(G_anon)
    D_pub = nx.all_pairs_shortest_path_length(G_pub)
    D_anon = to_matrix(D_anon, n1)
    D_pub = to_matrix(D_pub, n2)
    weights = np.zeros((n1, n2))
    for i in range(n1):
        if(i in lands_anon): # i runs over the nodes of G_anon
            continue
        for j in range(n2):
            if(j in lands_pub): # j runs over the nodes of G_pub
                continue
            score = 0
            for k in range(len(lands_anon)):
                d1 = D_anon[i][int(lands_anon[k])]
                d2 = D_pub[j][int(lands_pub[k])]
                score += (d1 - d2)**2
            weights[i,j] = -np.sqrt(score) # similarity of node i of G_anon and node j of G_pub
    for i in range(len(lands_anon)):
        weights[lands_anon[i], :] = -99999
        weights[:, lands_pub[i]] = -99999
        weights[lands_anon[i], lands_pub[i]] = 100 
    return weights

def find_matching(weights, lands_anon, lands_pub):
    """Given a matrix of weights, and the set of landmark nodes(not currently used) find the best matchcing"""
    matching = pygm.hungarian(weights)
    score = 0 
    for edge in matching:
        a = int(edge[0])
        b = int(edge[1])
        score += weights[a,b]
    return matching, score 



def distance_vector_method(G_anon, G_pub,k=40, k_iters=1):
    """Takes two networkx objects and attempts to find a 
       good matching between the nodes of each graph 
    """

    k = k ## number of landmarks
    k_iters = k_iters ## number of landmark pairings (permutations) to try


    best_score = np.inf 
    best_matching = None 
    best_perm = None 
    lands_anon = find_landmarks(G_anon,k)
    lands_pub = find_landmarks(G_pub,k)
    c = 0
    for perm in itertools.permutations([i for i in range(k)]):
        c += 1
        mapping_anon = [i for i in lands_anon] ## this is always unshuffled 
        mapping_pub = [lands_pub[i] for i in perm]
        W  = generate_scores(G_anon, G_pub, mapping_anon, mapping_pub)
        match, score = find_matching(W, mapping_anon, mapping_pub)
        if(score < best_score):
            best_score = score 
            best_matching = match
            best_perm = perm 
        if(c >= k_iters): break 
    matching = [(i, np.argmax(best_matching[i,:])) for i in range(len(best_matching))] # (i, j): node i of G_anon matched to node j of G_pub (0-based)
    return matching

# Set the backend and the numpy random seed again, as at the top of the file
pygm.set_backend('numpy')
np.random.seed(0)


