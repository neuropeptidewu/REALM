# R wrappers of the four comparison defenses. The implementations are the
# Python files in this folder, loaded by the runners with source_python().
#
#   apply_addDel()        Add/Del   (addDel.py)
#   apply_kAnon()         k-Deg     (kAnon.py)
#   apply_rw()            RW        (rw.py)
#   apply_spectral_add()  Spectral  (spectral_add.py)
#
# Each wrapper seeds the Python random number generators from `seed`.

# Function to apply addDel to an adjacency matrix
apply_addDel <- function(A, k = 1000, seed = NULL) {
  # Set seed for reproducibility
  if (!is.null(seed)) {
    np$random$seed(as.integer(seed))
  }

  # Convert to NetworkX graph
  G <- adj_to_networkx(A)

  # Apply addDel function
  G_modified <- addDel_fixed(G, k = as.integer(k))

  # Convert back to adjacency matrix
  A_modified <- networkx_to_adj(G_modified, n = nrow(A))

  return(
    list(
      A = A,         # Original adjacency matrix
      A_modified = A_modified   # Released adjacency matrix
    ))
}

# Function to apply kAnon to an adjacency matrix
# k: target k-degree anonymity; every degree value must occur at least k times
apply_kAnon <- function(A, k = 2, seed = NULL) {
  # Set seed for reproducibility
  if (!is.null(seed)) {
    rn_mod <- import("random", convert = FALSE)
    rn_mod$seed(as.integer(seed))
    np$random$seed(as.integer(seed))
  }

  # Convert adjacency matrix to NetworkX graph
  G_original <- adj_to_networkx(A)

  # Apply k-anonymization function
  # Note: Ensure the Python script is loaded/sourced before calling this
  G_anonymized <- graph_anonymization(G_original, k_degree = as.integer(k))

  # Convert back to adjacency matrix
  A_anonymized <- networkx_to_adj(G_anonymized, n = nrow(A))

  return(list(
    A = A,                    # Original adjacency matrix
    A_anonymized = A_anonymized  # Released adjacency matrix
  ))
}

# Function to apply Random Walk based anonymization to an adjacency matrix
# t: number of random-walk hops, used to build the t-hop matrix
# k_iters: maximum number of tries for each random walk
apply_rw <- function(A, t = 2, k_iters = 10, seed = NULL) {
  # Set seed for reproducibility
  if (!is.null(seed)) {
    np$random$seed(as.integer(seed))
  }

  # Convert adjacency matrix to NetworkX graph
  G_original <- adj_to_networkx(A)

  # Apply Random Walk anonymization function
  # Note: Ensure the Python script is loaded/sourced before calling this
  args <- c(as.integer(t), as.integer(k_iters))
  result <- py$Anon_rw(G_original, args)
  G_anonymized <- result[[1]]

  # Convert back to adjacency matrix
  A_anonymized <- networkx_to_adj(G_anonymized, n = nrow(A))

  return(list(
    A = A,                    # Original adjacency matrix
    A_anonymized = A_anonymized  # Released adjacency matrix
  ))
}

# Function to apply Spectral Preserving based anonymization to an adjacency matrix
# k_iters: number of iterations
# seed: random seed for reproducibility
apply_spectral_add <- function(A, k_iters = 1000, seed = NULL) {
  # Set seed for reproducibility (both numpy and Python random)
  if (!is.null(seed)) {
    np$random$seed(as.integer(seed))
    rn <- import("random", convert = FALSE)
    rn$seed(as.integer(seed))
  }

  # Convert adjacency matrix to NetworkX graph
  G_original <- adj_to_networkx(A)

  # Apply Spectral Preserving anonymization function
  # Force args to be a list to avoid scalar conversion issues
  args <- list(as.integer(k_iters))
  result <- py$Anon_sadd(G_original, args)
  G_anonymized <- result[[1]]
  node_mapping <- result[[2]]  # Node mapping dictionary

  # Convert back to adjacency matrix
  A_anonymized <- networkx_to_adj(G_anonymized, n = nrow(A))

  return(list(
    A = A,                      # Original adjacency matrix
    A_anonymized = A_anonymized,  # Released adjacency matrix
    node_mapping = node_mapping   # Node mapping
  ))
}
