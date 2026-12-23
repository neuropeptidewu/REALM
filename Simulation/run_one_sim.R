#!/usr/bin/env Rscript
# ============================================================
# run_one_sim.R <task_id> <mode> <lambda> <params_json>
#
# One core, one method, one repetition. Cluster-level parallelism
# is handled by the Slurm job array.
#   * lambda (target average degree) is a CLI argument
#   * the defense parameters are read from a calibration params file
#     (params_d<lambda>.json, the Calibration/calibrate_sim.sh output
#     format; the checked-in sets are in Calibration/params/)
#   * N_REPS is read from an environment variable, default 100
#
# mode options:
#   indep_utility — independent networks, same_utility defense params
#   corr_utility  — correlated networks (rho=0.7), same_utility params
#   indep_acc     — independent networks, same_acc defense params
#   corr_acc      — correlated networks (rho=0.7), same_acc params
#
# The params file must come from a calibration at the SAME lambda as
# the run — its "lambda" field is checked against the CLI argument.
#
# Task encoding (identical for all modes):
#   method_idx = task_id / N_REPS       (0..6)
#   rep_id     = task_id % N_REPS + 1   (1..N_REPS)
#
# Output (written to the current working directory; moved to the
# experiment directory by the sbatch wrapper):
#   result_{task_id}.csv          (1 row)
#   crawled_{task_id}.txt         (A1 edge list)
#   anonymized_{task_id}.txt      (A2_anon edge list)
#   pair_{task_id}.txt            (identity node pairs)
# ============================================================

# ==================== LOAD CODE ====================
# All code is sourced before argument parsing. realm.R also loads the
# R packages of REALM and sources Core-DP-Subfunctions.R.
library(igraph)
library(transport)
library(Matrix)
library(clue)
library(reticulate)
library(truncnorm)

source("realm.R")
source("networkgeneration.R")
source("attacks.R")
source("defenses.R")

source_python("rw.py")
source_python("addDel.py")
source_python("kAnon.py")
source_python("spectral_add.py")
source_python("distance_vec.py")
source_python("deanon2.py")

# Functions in networkgeneration.R and defenses.R use np$/nx$; source_python()
# does not export module handles, create them explicitly.
np <- import("numpy")
nx <- import("networkx")

cat("  All code loaded\n")

# ==================== PARSE ARGS ====================
args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 4) stop("Usage: Rscript run_one_sim.R <task_id> <mode> <lambda> <params_json>")
task_id     <- as.integer(args[1])
mode        <- args[2]
lambda      <- as.numeric(args[3])
params_json <- args[4]

N_REPS <- as.integer(Sys.getenv("N_REPS", "100"))
METHODS <- c("none", "realm", "recon", "addDel", "rw", "kanon", "spectral_add")

# Task encoding is identical for all modes:
#   method_idx = task_id / N_REPS   (0..6)
#   rep_id     = task_id % N_REPS + 1
method_idx <- task_id %/% N_REPS
rep_id     <- task_id %%  N_REPS + 1L

# Parse mode into base_mode (indep/corr) and param_set (utility/acc)
if (mode == "indep_utility") {
  base_mode <- "indep"; param_set <- "utility"; rho <- NA
} else if (mode == "corr_utility") {
  base_mode <- "corr";  param_set <- "utility"; rho <- 0.70
} else if (mode == "indep_acc") {
  base_mode <- "indep"; param_set <- "acc"; rho <- NA
} else if (mode == "corr_acc") {
  base_mode <- "corr";  param_set <- "acc"; rho <- 0.70
} else {
  stop(sprintf("Unknown mode: %s (expected: indep_utility | corr_utility | indep_acc | corr_acc)", mode))
}

method_name <- METHODS[method_idx + 1]

cat(sprintf("=== task=%d | mode=%s | base=%s | params=%s | method=%s | rep=%d | rho=%s | lambda=%g | N_REPS=%d ===\n",
            task_id, mode, base_mode, param_set, method_name, rep_id,
            ifelse(is.na(rho), "NA", sprintf("%.2f", rho)), lambda, N_REPS))

# ==================== PARAMETERS ====================
n       <- 750L
k       <- 2L
K_gen   <- 1L
d       <- 2L
n_seed  <- 650L
dv_k    <- 400L
dv_k_iters     <- 3L
deanon_k_iters <- 200L

# Calibrated defense parameters, read from the params file (each
# mode carries its own independently calibrated method -> params map).
if (!file.exists(params_json)) {
  stop(sprintf("Params file not found: %s", params_json))
}
params_all <- jsonlite::fromJSON(params_json)
if (!is.null(params_all$lambda) && abs(params_all$lambda - lambda) > 1e-9) {
  stop(sprintf("Params file %s is calibrated for lambda=%g, but this run uses lambda=%g",
               params_json, params_all$lambda, lambda))
}
encryption_params <- params_all[[mode]]
if (is.null(encryption_params)) {
  stop(sprintf("Params file %s has no parameter set for mode '%s'", params_json, mode))
}
missing_methods <- setdiff(METHODS, names(encryption_params))
if (length(missing_methods) > 0) {
  stop(sprintf("Params file %s, mode '%s' is missing methods: %s",
               params_json, mode, paste(missing_methods, collapse = ", ")))
}
cat(sprintf("  Defense parameters: %s [%s]\n", params_json, mode))

# ==================== HELPERS ====================
get.v <- function(g) choose(degree(g), 2)

# Save a network as an edge list: header "n_nodes n_edges", then one
# "i j" line per edge (upper triangle, each edge once)
write_graph_file <- function(A, filename) {
  if (!inherits(A, "sparseMatrix")) A <- Matrix(A, sparse = TRUE)
  n_nodes <- nrow(A)
  edges <- summary(A)
  edges <- edges[edges$i < edges$j, ]   # upper triangle, each undirected edge written once
  n_edges <- nrow(edges)
  cat(n_nodes, n_edges, "\n", file = filename, sep = " ")
  write.table(edges[, c("i", "j")], file = filename, append = TRUE,
              row.names = FALSE, col.names = FALSE, sep = " ")
  cat(sprintf("  Written: %s (%d nodes, %d edges)\n", filename, n_nodes, n_edges))
}

write_pair_file <- function(n, filename) {
  pairs <- cbind(1:n, 1:n)
  write.table(pairs, file = filename, row.names = FALSE, col.names = FALSE, sep = " ")
  cat(sprintf("  Written: %s (%d pairs)\n", filename, n))
}

apply_encryption <- function(A, method, params, seed) {
  if (method == "none")         return(A)
  if (method == "rw")           return(apply_rw(A, t = params$t, k_iters = params$k_iters, seed = seed)$A_anonymized)
  if (method == "spectral_add") return(apply_spectral_add(A, k_iters = params$k_iters, seed = seed)$A_anonymized)
  if (method == "kanon")        return(apply_kAnon(A, k = params$k, seed = seed)$A_anonymized)
  if (method == "addDel")       return(apply_addDel(A, k = params$k, seed = seed)$A_modified)
  if (method == "recon")        return(Matrix(defense.recon(A = as.matrix(A), d = params$d)$A.tilde, sparse = TRUE))
  if (method == "realm")        return(Matrix(defense.realm(A = as.matrix(A), d = params$d, n1 = params$n1, tau = params$tau)$A.tilde, sparse = TRUE))
  stop(sprintf("Unknown method: %s", method))
}

# Retry wrapper: the kAnon Python routine returns None / throws on some
# seeds (e.g. "Error in G$edges() : attempt to apply non-function").
# On failure bump the defense seed (+1, +2, ...) up to max_retries.
# The network seed is unchanged, so the 7 methods of a rep still share
# the same network.
apply_encryption_with_retry <- function(A, method, params, base_seed, max_retries = 10) {
  last_err <- NULL
  for (offset in 0:max_retries) {
    s <- base_seed + offset
    result <- tryCatch(
      apply_encryption(A, method, params, s),
      error = function(e) {
        last_err <<- conditionMessage(e)
        NULL
      })
    # Validate: non-NULL with a proper dim (the Python side sometimes
    # returns None / NA)
    valid <- !is.null(result) && !is.null(dim(result)) && all(dim(result) > 0)
    if (valid) {
      if (offset > 0) {
        cat(sprintf("  [retry] Defense [%s] succeeded at seed=%d (offset=%d)\n",
                    method, s, offset))
      }
      return(result)
    }
    cat(sprintf("  [retry] Defense [%s] failed at seed=%d (offset=%d): %s\n",
                method, s, offset,
                if (!is.null(last_err)) last_err else "returned NULL/invalid"))
  }
  stop(sprintf("Defense [%s] failed after %d attempts (last err: %s)",
               method, max_retries + 1, last_err))
}

# ==================== GENERATE NETWORK ====================
# The seed depends only on rep_id, so the 7 methods of the same rep use
# exactly the same network.
seed <- 1000L + rep_id * 100L
set.seed(seed)

cat("  Generating network...\n")
if (base_mode == "indep") {
  network <- generate_dual_networks_independent(n = n, k = k, K = K_gen, lambda = lambda)
} else {
  network <- generate_dual_networks_correlated(n = n, k = k, K = K_gen, lambda = lambda, rho = rho)
}
A1         <- network$A1
A2         <- network$A2
pair_A1_A2 <- network$pair_A1_A2

# ==================== DEFENSE ====================
cat(sprintf("  Defense [%s]...\n", method_name))
A2_anon <- apply_encryption_with_retry(A2, method_name,
                                       encryption_params[[method_name]],
                                       base_seed = seed + 50L,
                                       max_retries = 10)
if (!inherits(A2_anon, "sparseMatrix")) A2_anon <- Matrix(A2_anon, sparse = TRUE)

# ==================== SAVE NETWORK TXT ====================
# Each task saves 3 files: crawled (A1), anonymized (A2_anon), pair
cat("  Saving network txt files...\n")
write_graph_file(A1,      sprintf("crawled_%d.txt", task_id))
write_graph_file(A2_anon, sprintf("anonymized_%d.txt", task_id))
write_pair_file(n,        sprintf("pair_%d.txt", task_id))

# ==================== WS METRICS (A2 vs A2_anon) ====================
# Utility is measured between the ORIGINAL network and its release.
# A1 (the adversary's auxiliary network) never enters the utility
# metrics, so the none row is exactly zero.
cat("  WS metrics...\n")
g_orig <- graph_from_adjacency_matrix(A2,      mode = "undirected", diag = FALSE)
g_rel  <- graph_from_adjacency_matrix(A2_anon, mode = "undirected", diag = FALSE)

ws_deg <- wasserstein1d(log(1 + degree(g_orig)),          log(1 + degree(g_rel)))
ws_v   <- wasserstein1d(log(1 + get.v(g_orig)),           log(1 + get.v(g_rel)))
ws_tri <- wasserstein1d(log(1 + count_triangles(g_orig)), log(1 + count_triangles(g_rel)))
ws_eig <- suppressWarnings(
  wasserstein1d(eigen_centrality(g_orig)$vector, eigen_centrality(g_rel)$vector))
ws_har <- wasserstein1d(harmonic_centrality(g_orig), harmonic_centrality(g_rel))

# ==================== PERMUTATION CORRECTION ====================
# Every attack is scored against a per-rep random
# relabelling of the anonymized graph (truth = pi). Hungarian-type
# matching breaks ties toward low indices, so identity truth inflates
# accuracy on near-constant similarity matrices. Applied here at the
# wrapper level; the attack code in src/attacks/ is untouched. The txt files saved above stay UNPERMUTED — the
# downstream python stages (SeedGNN/GOAT/RoleSim++) draw their own
# per-rep permutation.
set.seed(seed + 777L)
perm <- sample.int(n)                    # A2 node i gets new label perm[i]
inv_perm <- integer(n)
inv_perm[perm] <- seq_len(n)
A2_att <- A2_anon[inv_perm, inv_perm]    # A2_att[perm[i], perm[j]] = A2_anon[i, j]
pair_att <- data.frame(
  node        = pair_A1_A2$node,
  index_in_A1 = pair_A1_A2$index_in_A1,
  index_in_A2 = perm[pair_A1_A2$index_in_A2]
)

# ==================== ATTACKS ====================
# Wrap every attack in tryCatch: the aggressive same_acc defenses
# (addDel k=52500, rw t=2, ...) can make the LSM attack's svd produce
# NaN/Inf. Record NA instead of crashing the whole task.
safe_attack <- function(label, expr) {
  cat(sprintf("  Attack: %s...\n", label))
  tryCatch(expr, error = function(e) {
    cat(sprintf("  [WARN] %s failed: %s -> NA\n", label, conditionMessage(e)))
    NA_real_
  })
}

# Omnimatch-LSM: our extension of the Omnimatch seeded-graph-matching
# attack ("Asymptotically perfect seeded graph matching without edge
# correlation, and applications to inference") to the latent space model.
# The implementation is attack_baseline_split() in attacks.R.
acc_omnimatch <- safe_attack("Omnimatch-LSM", {
  attack_baseline_split(
    A1 = A1, A2 = A2_att, pair_A1_A2 = pair_att,
    n_seed = n_seed, d = d
  )$accuracy
})

# The DistVec preparation (subgraphs, seed_idx) can also fail on
# degenerate networks, so the whole block is wrapped.
acc_dv <- safe_attack("DistVec", {
  set.seed(seed)
  seed_idx   <- sample(1:n, n_seed, replace = FALSE)
  seed_pairs <- pair_att[seed_idx, , drop = FALSE]
  test_pairs <- pair_att[-seed_idx, , drop = FALSE]
  keep_A1 <- setdiff(1:n, seed_pairs$index_in_A1)
  keep_A2 <- setdiff(1:n, seed_pairs$index_in_A2)
  A1_sub <- A1[keep_A1, keep_A1]
  A2_sub <- A2_att[keep_A2, keep_A2]
  remap_A1 <- integer(n); remap_A1[keep_A1] <- seq_along(keep_A1)
  remap_A2 <- integer(n); remap_A2[keep_A2] <- seq_along(keep_A2)
  pair_sub <- data.frame(
    node        = test_pairs$node,
    index_in_A1 = remap_A1[test_pairs$index_in_A1],
    index_in_A2 = remap_A2[test_pairs$index_in_A2]
  )
  dv_k_sub <- min(dv_k, as.integer(nrow(A1_sub) / 2))
  # seed_idx must be visible outside this block; DeAnon reuses it
  assign("seed_idx", seed_idx, envir = .GlobalEnv)
  apply_distance_vector_method(
    A1 = A1_sub, A2 = A2_sub, pair_A1_A2 = pair_sub,
    k = dv_k_sub, k_iters = dv_k_iters
  )$accuracy
})

# If the whole DistVec block failed, seed_idx may be unset — fall back
# for DeAnon.
if (!exists("seed_idx")) {
  set.seed(seed)
  seed_idx <- sample(1:n, n_seed, replace = FALSE)
}

acc_deanon <- safe_attack("DeAnon", {
  apply_deAnon_method(
    A1 = A1, A2 = A2_att, pair_A1_A2 = pair_att,
    n_seed = n_seed, k_iters = deanon_k_iters,
    seed_idx = seed_idx
  )$accuracy
})

cat(sprintf("  Results: Omnimatch-LSM=%s DistVec=%s DeAnon=%s\n",
            ifelse(is.na(acc_omnimatch), "NA", sprintf("%.4f", acc_omnimatch)),
            ifelse(is.na(acc_dv),        "NA", sprintf("%.4f", acc_dv)),
            ifelse(is.na(acc_deanon),    "NA", sprintf("%.4f", acc_deanon))))

# ==================== SAVE ====================
results <- data.frame(
  task_id      = task_id,
  mode         = mode,
  base_mode    = base_mode,
  param_set    = param_set,
  method       = method_name,
  rep_id       = rep_id,
  rho          = ifelse(is.na(rho), NA, rho),
  avg_degree   = lambda,
  seed         = seed,
  Acc_OmnimatchLSM = acc_omnimatch,
  Acc_DistVec      = acc_dv,
  Acc_DeAnon       = acc_deanon,
  WS_Degree    = ws_deg,
  WS_Vshape    = ws_v,
  WS_Triangle  = ws_tri,
  WS_Eigen     = ws_eig,
  WS_Harmonic  = ws_har,
  stringsAsFactors = FALSE
)

result_file <- sprintf("result_%d.csv", task_id)
write.csv(results, result_file, row.names = FALSE)
cat(sprintf("=== Done: %s | %s ===\n", result_file, format(Sys.time())))
