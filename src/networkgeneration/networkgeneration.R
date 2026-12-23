# Network pairs for the synthetic experiments, and R <-> NetworkX conversion
# for the Python defenses and attacks. LSM.Gen() is in src/realm/realm.R.
#
#   generate_dual_networks_independent()  independent pair (rho = 0)
#   generate_dual_networks_correlated()   correlated pair (edge correlation rho)
#   adj_to_networkx(), networkx_to_adj()  R <-> NetworkX conversion

# Independent pair: A1 and A2 are drawn independently from the same
# edge probabilities P of one latent space model.
generate_dual_networks_independent <- function(n, k, K, lambda, seed = NULL) {

  if (!is.null(seed)) set.seed(seed)

  # shared model: edge probabilities P
  model <- LSM.Gen(n = n, k = k, K = K, avg.d = lambda)
  P <- model$P

  if (!is.null(seed)) set.seed(seed + 1)
  A1 <- gen.A.from.P(P)

  if (!is.null(seed)) set.seed(seed + 2)
  A2 <- gen.A.from.P(P)

  # node correspondence (identity)
  pair_A1_A2 <- data.frame(
    node = 1:n,
    index_in_A1 = 1:n,
    index_in_A2 = 1:n
  )

  A1 = Matrix(A1, sparse = TRUE)
  A2 = Matrix(A2, sparse = TRUE)

  return(list(
    A1 = A1,
    A2 = A2,
    pair_A1_A2 = pair_A1_A2
  ))
}

# Correlated pair: A1 is drawn from P, then A2 given A1 from
# P(A2_ij = 1 | A1_ij) = (1 - rho) * P_ij + rho * A1_ij.
generate_dual_networks_correlated <- function(n, k, K, lambda, rho, seed = NULL) {

  if (!is.null(seed)) set.seed(seed)

  # shared model: edge probabilities P
  model <- LSM.Gen(n = n, k = k, K = K, avg.d = lambda)
  P <- model$P

  # step 1: draw A1 from P
  if (!is.null(seed)) set.seed(seed + 1)
  A1 <- gen.A.from.P(P)

  # step 2: draw A2 conditionally on A1
  # P(A2_ij = 1 | A1_ij) = (1 - rho) * P_ij + rho * A1_ij
  if (!is.null(seed)) set.seed(seed + 2)
  P_cond <- (1 - rho) * P + rho * A1
  A2 <- gen.A.from.P(P_cond)

  # node correspondence (identity)
  pair_A1_A2 <- data.frame(
    node = 1:n,
    index_in_A1 = 1:n,
    index_in_A2 = 1:n
  )

  A1 <- Matrix(A1, sparse = TRUE)
  A2 <- Matrix(A2, sparse = TRUE)

  return(list(
    A1 = A1,
    A2 = A2,
    pair_A1_A2 = pair_A1_A2
  ))
}

# Conversion between R adjacency matrices and NetworkX graphs, used by
# the Python defenses and attacks. NetworkX node labels are 0-based.
adj_to_networkx <- function(A) {
  # Convert sparse matrix to regular matrix if needed
  if (inherits(A, "Matrix")) {
    A <- as.matrix(A)
  }

  # Get edges from adjacency matrix (any positive entry is an edge)
  edges_idx <- which(A > 0, arr.ind = TRUE)

  # Filter to upper triangle only (undirected graph)
  edges_idx <- edges_idx[edges_idx[,1] < edges_idx[,2], , drop = FALSE]

  # Convert to 0-based indexing for Python
  edges_list <- lapply(seq_len(nrow(edges_idx)), function(i) {
    c(edges_idx[i, 1] - 1L, edges_idx[i, 2] - 1L)
  })

  # Create NetworkX graph
  G <- nx$Graph()
  n_nodes <- nrow(A)
  G$add_nodes_from(0:(n_nodes - 1))

  # Add edges
  if (length(edges_list) > 0) {
    G$add_edges_from(edges_list)
  }

  return(G)
}

networkx_to_adj <- function(G, n = NULL) {
  # Get number of nodes
  if (is.null(n)) {
    n <- as.integer(G$number_of_nodes())
  }

  # Initialize adjacency matrix
  A <- matrix(0, nrow = n, ncol = n)

  # Get edges from NetworkX graph
  edges <- G$edges()
  edges_list <- reticulate::iterate(edges)

  # Fill adjacency matrix
  for (edge in edges_list) {
    i <- as.integer(edge[[1]]) + 1  # Convert to 1-based indexing
    j <- as.integer(edge[[2]]) + 1
    A[i, j] <- 1
    A[j, i] <- 1  # Undirected graph
  }

  # Convert to sparse matrix
  A <- Matrix(A, sparse = TRUE)

  return(A)
}
