# Re-identification attacks run inside the stage-1 runners, on the auxiliary
# network A1 and the released network A2:
#   attack_baseline_split()         OmniMatch-LSM (adapted from Qi et al., arXiv:2506.02825, 2025)
#   apply_distance_vector_method()  distance-vector attack (Srivatsa and Hicks, ACM CCS 2012)
#   apply_deAnon_method()           N&S attack (Narayanan and Shmatikov, IEEE S&P 2009)
# GOAT, RoleSim++ and SeedGNN are in goat/, rolesim/ and seedgnn/.

# Input: auxiliary network A1, released network A2, overlap pairs pair_A1_A2
#   (columns node, index_in_A1, index_in_A2), number of seeds n_seed, latent
#   dimension d, optional seed rows seed_idx (random if NULL)
# Output: accuracy over the non-seed overlap nodes, and the matching
attack_baseline_split <- function(A1, A2, pair_A1_A2, n_seed, d, niter = 1000,
                                  seed_idx = NULL) {

  N <- nrow(A1)  # Subnetwork size
  n_overlap <- nrow(pair_A1_A2)

  # Validate n_seed
  if (n_seed >= n_overlap) {
    stop(sprintf("n_seed (%d) must be less than n_overlap (%d)", n_seed, n_overlap))
  }
  if (n_seed < 1) {
    stop("n_seed must be at least 1")
  }

  # seeds
  if (is.null(seed_idx)) {
    seed_idx <- sample(1:n_overlap, n_seed, replace = FALSE)
  }
  seed_pairs <- pair_A1_A2[seed_idx, , drop = FALSE]
  test_pairs <- pair_A1_A2[-seed_idx, , drop = FALSE]
  n_test <- nrow(test_pairs)

  # latent space model fit to both networks: randnet::LSM.PGD, refitted
  # from a rescaled initialization when its fit is not finite
  fit_lsm_hardened <- function(A_in, k, niter, step.size = 0.3) {
    fit <- LSM.PGD(A = A_in, k = k, niter = niter)
    if (all(is.finite(fit$Z)) && all(is.finite(fit$alpha))) return(fit)

    rn <- environment(randnet::LSM.PGD)
    USVT_ <- get("USVT", envir = rn)
    logit_ <- get("logit", envir = rn)
    eigs_sym_ <- get("eigs_sym", envir = rn)
    LSM_PGD_Cpp_ <- get("LSM_PGD_Cpp", envir = rn)

    N <- nrow(A_in)
    M <- matrix(1, N, N)
    Jmat <- diag(rep(1, N)) - M/N
    P.tilde <- USVT_(A_in)
    P.tilde[P.tilde > (1 - 1e-05)] <- (1 - 1e-05)
    P.tilde[P.tilde < 1e-05] <- 1e-05
    Theta.tilde <- logit_(P.tilde)
    alpha_0 <- solve(N * diag(rep(1, N)) + M, rowSums(Theta.tilde))
    G <- Jmat %*% (Theta.tilde - outer(alpha_0, alpha_0, "+")) %*% Jmat
    eig <- eigs_sym_(A = G, k = k)
    Z_0 <- t(t(eig$vectors[, 1:k, drop = FALSE]) * sqrt(abs(eig$values[1:k])))
    step.size.z <- step.size/max(norm(Z_0, "2")^2, 1e-8)
    step.size.alpha <- step.size/(2 * N)
    fit <- LSM_PGD_Cpp_(A_in, Z_0, alpha_0, step.size.z, step.size.alpha,
                        niter, trace = FALSE)
    tries <- 0
    while ((!all(is.finite(fit$Z)) || !all(is.finite(fit$alpha))) && tries < 3) {
      tries <- tries + 1
      step.size.z <- step.size.z/10
      fit <- LSM_PGD_Cpp_(A_in, Z_0, alpha_0, step.size.z, step.size.alpha,
                          niter, trace = FALSE)
    }
    if (!all(is.finite(fit$Z)) || !all(is.finite(fit$alpha))) {
      stop("fit_lsm_hardened: non-finite LSM fit after step-size backoff")
    }
    fit
  }

  est_A <- fit_lsm_hardened(as.matrix(A1), d, niter)
  est_B <- fit_lsm_hardened(as.matrix(A2), d, niter)

  Z_A <- est_A$Z          # N x d
  Z_B <- est_B$Z          # N x d
  alpha_A <- as.numeric(est_A$alpha)  # N x 1
  alpha_B <- as.numeric(est_B$alpha)  # N x 1

  # Procrustes alignment of Z on the seeds
  Z_A.seed <- Z_A[seed_pairs$index_in_A1, , drop = FALSE]
  Z_B.seed <- Z_B[seed_pairs$index_in_A2, , drop = FALSE]

  M <- t(Z_A.seed) %*% Z_B.seed
  svd_res <- svd(M)
  O_hat <- svd_res$u %*% t(svd_res$v)

  # rotated latent records (Z, alpha)
  Z_A.hat <- Z_A %*% O_hat

  X_A.hat <- cbind(Z_A.hat, alpha_A)  # N x (d+1)
  X_B <- cbind(Z_B, alpha_B)          # N x (d+1)

  # match the non-seed nodes by linear assignment on their distances
  seed_idx_A1 <- seed_pairs$index_in_A1
  seed_idx_A2 <- seed_pairs$index_in_A2

  nonseed_idx_A1 <- setdiff(1:N, seed_idx_A1)
  nonseed_idx_A2 <- setdiff(1:N, seed_idx_A2)

  n_nonseed <- length(nonseed_idx_A1)  # = N - n_seed

  X_A.nonseed <- X_A.hat[nonseed_idx_A1, , drop = FALSE]
  X_B.nonseed <- X_B[nonseed_idx_A2, , drop = FALSE]

  combined_data <- rbind(X_A.nonseed, X_B.nonseed)
  full_dist_matrix <- as.matrix(dist(combined_data))
  cost_matrix <- full_dist_matrix[1:n_nonseed, (n_nonseed + 1):(2 * n_nonseed)]

  rownames(cost_matrix) <- nonseed_idx_A1
  colnames(cost_matrix) <- nonseed_idx_A2

  assignment <- solve_LSAP(cost_matrix)

  # assignment_map[i] = j: node i of A1 is matched to node j of A2
  assignment_map <- rep(NA, N)
  for (i in 1:n_nonseed) {
    a1_node <- nonseed_idx_A1[i]
    a2_node <- nonseed_idx_A2[as.integer(assignment[i])]
    assignment_map[a1_node] <- a2_node
  }

  # accuracy over the non-seed overlap nodes
  n_correct <- 0
  match_details <- data.frame(
    idx_A1 = test_pairs$index_in_A1,
    idx_A2_true = test_pairs$index_in_A2,
    idx_A2_pred = NA,
    correct = NA
  )

  for (i in 1:n_test) {
    idx_A1 <- test_pairs$index_in_A1[i]
    idx_A2_true <- test_pairs$index_in_A2[i]
    idx_A2_pred <- assignment_map[idx_A1]

    match_details$idx_A2_pred[i] <- idx_A2_pred
    match_details$correct[i] <- (!is.na(idx_A2_pred) && idx_A2_pred == idx_A2_true)

    if (!is.na(idx_A2_pred) && idx_A2_pred == idx_A2_true) {
      n_correct <- n_correct + 1
    }
  }

  accuracy <- n_correct / n_test

  return(list(
    accuracy = accuracy,
    n_test = n_test,
    n_correct = n_correct,
    n_nonseed = n_nonseed,
    assignment_map = assignment_map,
    seed_pairs = seed_pairs,
    test_pairs = test_pairs,
    match_details = match_details,
    X_A.hat = X_A.hat,
    X_B = X_B,
    O_hat = O_hat
  ))
}

# Distance-vector attack (distance_vec.py), seedless
# Input: A1, A2, pair_A1_A2, number of landmarks k, number of landmark
#   pairings tried k_iters
# Output: accuracy over the overlap nodes, and the matching
apply_distance_vector_method <- function(A1, A2, pair_A1_A2, k = 40L, k_iters = 1L) {

  N <- nrow(A1)
  n_overlap <- nrow(pair_A1_A2)

  # networkx graphs
  G_pub <- adj_to_networkx(A1)
  G_anon <- adj_to_networkx(A2)

  cat(sprintf("G_pub: %d nodes, %d edges\n",
              as.integer(G_pub$number_of_nodes()),
              as.integer(G_pub$number_of_edges())))
  cat(sprintf("G_anon: %d nodes, %d edges\n",
              as.integer(G_anon$number_of_nodes()),
              as.integer(G_anon$number_of_edges())))

  matching <- distance_vector_method(G_anon, G_pub, k = as.integer(k), k_iters = as.integer(k_iters))

  # assignment_map[j] = i: node j of A2 is matched to node i of A1
  assignment_map <- rep(NA_integer_, N)

  for (pair in matching) {
    anon_idx <- as.integer(pair[[1]]) + 1L
    pub_idx <- as.integer(pair[[2]]) + 1L
    assignment_map[anon_idx] <- pub_idx
  }

  # accuracy over the overlap nodes
  n_test <- n_overlap
  n_correct <- 0

  match_details <- data.frame(
    node = pair_A1_A2$node,
    idx_A1_true = pair_A1_A2$index_in_A1,
    idx_A2 = pair_A1_A2$index_in_A2,
    idx_A1_pred = NA_integer_,
    correct = NA
  )

  for (i in 1:n_test) {
    idx_A2 <- pair_A1_A2$index_in_A2[i]
    idx_A1_true <- pair_A1_A2$index_in_A1[i]
    idx_A1_pred <- assignment_map[idx_A2]

    match_details$idx_A1_pred[i] <- idx_A1_pred
    is_correct <- (!is.na(idx_A1_pred) && idx_A1_pred == idx_A1_true)
    match_details$correct[i] <- is_correct

    if (is_correct) {
      n_correct <- n_correct + 1
    }
  }

  accuracy <- n_correct / n_test

  return(list(
    accuracy = accuracy,
    n_test = n_test,
    n_correct = n_correct,
    assignment_map = assignment_map,
    match_details = match_details
  ))
}

# N&S attack (deanon2.py)
# Input: A1, A2, pair_A1_A2, n_seed, maximum number of propagation rounds
#   k_iters, optional seed rows seed_idx (random if NULL)
# Output: accuracy over the non-seed overlap nodes, and the matching
apply_deAnon_method <- function(A1, A2, pair_A1_A2, n_seed, k_iters = 2000L,
                                seed_idx = NULL) {

  N <- nrow(A1)
  n_overlap <- nrow(pair_A1_A2)

  # Validate n_seed
  if (n_seed >= n_overlap) {
    stop(sprintf("n_seed (%d) must be less than n_overlap (%d)", n_seed, n_overlap))
  }
  if (n_seed < 1) {
    stop("n_seed must be at least 1")
  }

  # networkx graphs
  G_pub <- adj_to_networkx(A1)
  G_anon <- adj_to_networkx(A2)

  cat(sprintf("G_pub: %d nodes, %d edges\n",
              as.integer(G_pub$number_of_nodes()),
              as.integer(G_pub$number_of_edges())))
  cat(sprintf("G_anon: %d nodes, %d edges\n",
              as.integer(G_anon$number_of_nodes()),
              as.integer(G_anon$number_of_edges())))

  # seeds
  if (is.null(seed_idx)) {
    seed_idx <- sample(1:n_overlap, n_seed, replace = FALSE)
  }
  seed_pairs <- pair_A1_A2[seed_idx, , drop = FALSE]
  test_pairs <- pair_A1_A2[-seed_idx, , drop = FALSE]
  n_test <- nrow(test_pairs)

  cat(sprintf("Seeds: %d, Test pairs: %d\n", n_seed, n_test))

  # seed mapping: A1 node -> A2 node, 0-indexed
  initial_mapping <- reticulate::dict()
  for (i in 1:n_seed) {
    pub_idx <- as.integer(seed_pairs$index_in_A1[i] - 1L)   # to 0-indexed
    anon_idx <- as.integer(seed_pairs$index_in_A2[i] - 1L)
    initial_mapping[[as.character(pub_idx)]] <- anon_idx
  }

  # propagation
  final_mapping <- deAnon(G_pub, G_anon, initial_mapping, k_iters = as.integer(k_iters))

  # assignment_map[i] = j: node i of A1 is matched to node j of A2 (1-indexed)
  assignment_map <- rep(NA_integer_, N)

  # Python dict -> R list; keys via names()
  final_mapping_r <- reticulate::py_to_r(final_mapping)
  mapping_keys <- names(final_mapping_r)

  for (key in mapping_keys) {
    pub_idx <- as.integer(key) + 1L
    anon_idx <- as.integer(final_mapping_r[[key]]) + 1L
    assignment_map[pub_idx] <- anon_idx
  }

  n_matched_total <- sum(!is.na(assignment_map))
  cat(sprintf("Total matched: %d (including %d seeds)\n", n_matched_total, n_seed))

  # accuracy over the non-seed overlap nodes
  n_correct <- 0
  n_matched_test <- 0

  match_details <- data.frame(
    node = test_pairs$node,
    idx_A1 = test_pairs$index_in_A1,
    idx_A2_true = test_pairs$index_in_A2,
    idx_A2_pred = NA_integer_,
    matched = FALSE,
    correct = NA
  )

  for (i in 1:n_test) {
    idx_A1 <- test_pairs$index_in_A1[i]
    idx_A2_true <- test_pairs$index_in_A2[i]
    idx_A2_pred <- assignment_map[idx_A1]

    match_details$idx_A2_pred[i] <- idx_A2_pred

    if (!is.na(idx_A2_pred)) {
      match_details$matched[i] <- TRUE
      n_matched_test <- n_matched_test + 1
      is_correct <- (idx_A2_pred == idx_A2_true)
      match_details$correct[i] <- is_correct
      if (is_correct) {
        n_correct <- n_correct + 1
      }
    }
  }

  accuracy <- n_correct / n_test

  cat(sprintf("Test nodes matched: %d/%d, Correct: %d, Accuracy: %.4f\n",
              n_matched_test, n_test, n_correct, accuracy))

  return(list(
    accuracy = accuracy,
    n_test = n_test,
    n_correct = n_correct,
    n_matched_test = n_matched_test,
    n_matched_total = n_matched_total,
    assignment_map = assignment_map,
    seed_pairs = seed_pairs,
    test_pairs = test_pairs,
    match_details = match_details
  ))
}
