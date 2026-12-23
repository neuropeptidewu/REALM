import networkx as nx
import numpy as np

# RW: random-walk rewiring (Mittal, Papamanthou and Song, "Preserving link
# privacy in social network based systems", NDSS 2013).
#
# Each edge (u, v) is rewired to (u, z), where z is drawn by randomWalk()
# among the nodes reachable from v by a walk of exactly t steps (the nonzero
# entries of row v of A^t, computed by tHopMatrix()).

def tHopMatrix(G,t):
    "Return A^t for the 0/1 adjacency matrix A of G (entry (i, j) counts the walks of length t)"
    A = nx.adjacency_matrix(G).todense()
    n = len(G)
    for i in range(n):
        for j in range(n): #unweight graph if weighted
            if(A[i,j] > 0): A[i,j] = 1
    At = np.linalg.matrix_power(A, t)
    return At  

def randomWalk(A, v):
    """Return a node drawn uniformly among the nonzero entries of row v of A"""
    valids = [i for i in range(len(A[v,:])) if A[v,i]>0 ]
    return np.random.choice(valids)



def Anon_rw(G, args):
    """Return the rewired network of G and the identity node mapping.
        args = [t, k_iters]: walk length, and number of tries for each edge
    """
    t = int(args[0])
    k_iters = int(args[1])
    n = len(G)
    G_new = np.zeros((n,n))
    walk_mat = tHopMatrix(G, t)
    for u in G.nodes:
        count = 1 
        for v in G.neighbors(u):
            loop = 1
            z = u
            while(loop < k_iters and (u == z or G_new[int(u),int(z)] )):
                z = randomWalk(walk_mat, v)
                loop += 1
            if(loop < k_iters):

                if(count == 1):
                    G_new[int(u),int(z)] = 1
                    count += 1
                else:
                    deg = G.degree(u)
                    term = (0.5*deg - 1) / (deg -1)
                    coin = np.random.random()
                    if(coin < term): 
                        G_new[int(u),int(z)] = 1
                    count += 1


    return nx.Graph(G_new), {i:i for i in range(n)}


