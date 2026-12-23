#!/usr/bin/env Rscript
# ============================================================
# run_one_ft.R <task_id> <params_json>
#   environment: N_REPS (default 100), N_SEED (required, no default)
#
# One core, one method, one repetition on the Foursquare-Twitter
# dataset (real cross-network de-anonymization). Cluster-level
# parallelism is handled by the Slurm job array.
#
# Stage-1 sibling of run_one_sim.R (deliberately a separate file, not
# a parametrization — the differences live in the data layer; the
# attack/metric layer follows run_one_sim.R verbatim so the downstream
# pipeline stages apply unchanged).
#
# Attack direction:
#   - A1 (Foursquare) is DEFENDED -> A1_anon (published)
#   - A2 (Twitter)    is the adversary's auxiliary network
#   - Attack args: A1 = A2_tw (Twitter), A2 = A1_anon (published)
#   - WS: A1_fs vs A1_anon (original vs its release; Twitter not used)
#   - Saved txts: crawled = A2_tw, anonymized = A1_anon, pair = identity
#
# Data: foursquare-twitter.mat (symlinked into the work dir by
# ft_task.sbatch from <repo>/data/). Iterative joint LCC on the gnd
# overlap gives n=1415 nodes.
#
# Defense parameters: read from a calibration params file (the
# params.json snapshot submit_experiment.sh copies into the experiment
# dir; source of truth Calibration/params/params_ft.json, the output
# of Calibration/calibrate_real.sh).
# Real data has no acc set.
#
# Attack parameters: d=12 (latent dim = K). n_seed, the anchor count of
# the three R attacks (Omnimatch-LSM, DistVec, DeAnon), comes from the
# N_SEED environment variable, which ft_task.sbatch sets from
# submit_experiment.sh --n-seed. There is no default: the script stops
# if N_SEED is unset, not a positive integer, or not below n.
#
# Task encoding (identical to run_one_sim.R):
#   method_idx = task_id / N_REPS       (0..6)
#   rep_id     = task_id % N_REPS + 1   (1..N_REPS)
#
# Output (written to the current working directory; moved to the
# experiment directory by the sbatch wrapper):
#   result_{task_id}.csv          (1 row)
#   crawled_{task_id}.txt         (Twitter aux edge list)
#   anonymized_{task_id}.txt      (released Foursquare edge list)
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
library(R.matlab)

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
if (length(args) < 2) stop("Usage: N_SEED=<n_seed> Rscript run_one_ft.R <task_id> <params_json>")
task_id     <- as.integer(args[1])
params_json <- args[2]

N_REPS <- as.integer(Sys.getenv("N_REPS", "100"))
METHODS <- c("none", "realm", "recon", "addDel", "rw", "kanon", "spectral_add")

method_idx <- task_id %/% N_REPS
rep_id     <- task_id %%  N_REPS + 1L

mode      <- "ft_full"
base_mode <- "ft"
param_set <- "utility"
rho       <- NA

method_name <- METHODS[method_idx + 1]

cat(sprintf("=== task=%d | mode=%s | method=%s | rep=%d | N_REPS=%d ===\n",
            task_id, mode, method_name, rep_id, N_REPS))

# ==================== PARAMETERS ====================
d       <- 12L
# Anchor count: required, no fallback (see the header).
n_seed_env <- Sys.getenv("N_SEED", "")
if (!grepl("^[1-9][0-9]*$", n_seed_env)) {
  stop(sprintf("N_SEED must be a positive integer, got '%s' (submit via submit_experiment.sh --n-seed)",
               n_seed_env))
}
n_seed  <- as.integer(n_seed_env)
dv_k    <- 400L
dv_k_iters     <- 3L
deanon_k_iters <- 200L

# Utility-calibrated defense parameters, read from the params file.
# realm n1="half" resolves to floor(n/2) once the LCC size is known.
if (!file.exists(params_json)) {
  stop(sprintf("Params file not found: %s", params_json))
}
params_all <- jsonlite::fromJSON(params_json)
if (!is.null(params_all$dataset) && params_all$dataset != "ft") {
  stop(sprintf("Params file %s is for dataset '%s', not ft",
               params_json, params_all$dataset))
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
  n_a <- nrow(A)
  if (method == "none")         return(A)
  if (method == "rw")           return(apply_rw(A, t = params$t, k_iters = params$k_iters, seed = seed)$A_anonymized)
  if (method == "spectral_add") return(apply_spectral_add(A, k_iters = params$k_iters, seed = seed)$A_anonymized)
  if (method == "kanon")        return(apply_kAnon(A, k = params$k, seed = seed)$A_anonymized)
  if (method == "addDel")       return(apply_addDel(A, k = params$k, seed = seed)$A_modified)
  if (method == "recon")        return(Matrix(defense.recon(A = as.matrix(A), d = params$d)$A.tilde, sparse = TRUE))
  if (method == "realm") {
    n1_val <- if (identical(params$n1, "half")) floor(n_a / 2) else params$n1
    return(Matrix(defense.realm(A = as.matrix(A), d = params$d, n1 = n1_val, tau = params$tau)$A.tilde, sparse = TRUE))
  }
  stop(sprintf("Unknown method: %s", method))
}

# Retry wrapper: the kAnon Python routine returns None / throws on some
# seeds (e.g. "Error in G$edges() : attempt to apply non-function").
# On failure bump the defense seed (+1, +2, ...) up to max_retries.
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

# ==================== READ DATA ====================
cat("  Reading foursquare-twitter.mat...\n")
mat_data <- readMat("foursquare-twitter.mat")
A1_full <- mat_data$foursquare
A2_full <- mat_data$twitter
gnd     <- mat_data$gnd

if (!inherits(A1_full, "sparseMatrix")) A1_full <- Matrix(A1_full, sparse = TRUE)
if (!inherits(A2_full, "sparseMatrix")) A2_full <- Matrix(A2_full, sparse = TRUE)
A1_full@x[] <- 1; diag(A1_full) <- 0
A2_full@x[] <- 1; diag(A2_full) <- 0

overlap_fs_ids <- gnd[, 1]
overlap_tw_ids <- gnd[, 2]
A1_sub <- A1_full[overlap_fs_ids, overlap_fs_ids]
A2_sub <- A2_full[overlap_tw_ids, overlap_tw_ids]
n_overlap <- nrow(gnd)

# Iterative joint LCC: keep nodes that stay in the LCC of BOTH graphs
active <- rep(TRUE, n_overlap)
repeat {
  idx <- which(active)
  g1_iter <- graph_from_adjacency_matrix(A1_sub[idx, idx], mode = "undirected", diag = FALSE)
  g2_iter <- graph_from_adjacency_matrix(A2_sub[idx, idx], mode = "undirected", diag = FALSE)
  c1 <- components(g1_iter); c2 <- components(g2_iter)
  keep <- (c1$membership == which.max(c1$csize)) & (c2$membership == which.max(c2$csize))
  new_active <- rep(FALSE, n_overlap); new_active[idx[keep]] <- TRUE
  if (sum(new_active) == sum(active) || sum(new_active) == 0) break
  active <- new_active
}
final_idx <- which(active)
A1_fs <- A1_sub[final_idx, final_idx]   # Foursquare (to be defended)
A2_tw <- A2_sub[final_idx, final_idx]   # Twitter    (adversary's aux)
n     <- nrow(A1_fs)
cat(sprintf("  Iterative LCC: %d nodes\n", n))
if (n_seed >= n) {
  stop(sprintf("N_SEED=%d must be below the network size n=%d", n_seed, n))
}
cat(sprintf("  Attack parameters: d=%d, n_seed=%d -> %d evaluation nodes\n",
            d, n_seed, n - n_seed))

pair_A1_A2 <- data.frame(node = 1:n, index_in_A1 = 1:n, index_in_A2 = 1:n)

# ==================== DEFENSE ON A1 (Foursquare) ====================
# The seed depends only on rep_id; the input graphs are fixed, so all
# per-rep randomness comes from the defense (rw MUST receive the
# explicit seed — its Python side uses the numpy global RNG otherwise
# and every rep would be identical).
cat(sprintf("  Defense [%s]...\n", method_name))
seed <- 1000L + rep_id * 100L
set.seed(seed)
A1_anon <- apply_encryption_with_retry(A1_fs, method_name,
                                       encryption_params[[method_name]],
                                       base_seed = seed + 50L,
                                       max_retries = 10)
if (!inherits(A1_anon, "sparseMatrix")) A1_anon <- Matrix(A1_anon, sparse = TRUE)

# ==================== SAVE NETWORK TXT ====================
# crawled = A2_tw (adversary's known Twitter network),
# anonymized = A1_anon (published Foursquare release),
# pair = identity (both graphs share the node ordering after the LCC).
cat("  Saving network txt files...\n")
write_graph_file(A2_tw,   sprintf("crawled_%d.txt", task_id))
write_graph_file(A1_anon, sprintf("anonymized_%d.txt", task_id))
write_pair_file(n,        sprintf("pair_%d.txt", task_id))

# ==================== WS METRICS (A1_fs vs A1_anon) ====================
# Utility is measured between the ORIGINAL Foursquare network and its
# release. The Twitter auxiliary network never enters the utility
# metrics, so the none row is exactly zero.
cat("  WS metrics...\n")
g_orig <- graph_from_adjacency_matrix(A1_fs,   mode = "undirected", diag = FALSE)
g_rel  <- graph_from_adjacency_matrix(A1_anon, mode = "undirected", diag = FALSE)
g_tw   <- graph_from_adjacency_matrix(A2_tw,   mode = "undirected", diag = FALSE)

ws_deg <- wasserstein1d(log(1 + degree(g_orig)),          log(1 + degree(g_rel)))
ws_v   <- wasserstein1d(log(1 + get.v(g_orig)),           log(1 + get.v(g_rel)))
ws_tri <- wasserstein1d(log(1 + count_triangles(g_orig)), log(1 + count_triangles(g_rel)))
ws_eig <- suppressWarnings(
  wasserstein1d(eigen_centrality(g_orig)$vector, eigen_centrality(g_rel)$vector))
ws_har <- wasserstein1d(harmonic_centrality(g_orig), harmonic_centrality(g_rel))

avg_degree <- mean(degree(g_tw))   # empirical avg degree of the crawled (aux) graph

# ==================== PERMUTATION CORRECTION ====================
# Every attack is scored against a per-rep random
# relabelling of the PUBLISHED graph (truth = pi). Hungarian-type
# matching breaks ties toward low indices, so identity truth inflates
# accuracy on near-constant similarity matrices. Applied here at the
# wrapper level; the attack code in src/attacks/ is untouched. The txt files saved
# above stay UNPERMUTED — the downstream python stages draw their own
# per-rep permutation.
set.seed(seed + 777L)
perm <- sample.int(n)                    # published node i gets new label perm[i]
inv_perm <- integer(n)
inv_perm[perm] <- seq_len(n)
A_att <- A1_anon[inv_perm, inv_perm]     # A_att[perm[i], perm[j]] = A1_anon[i, j]
pair_att <- data.frame(
  node        = pair_A1_A2$node,
  index_in_A1 = pair_A1_A2$index_in_A1,
  index_in_A2 = perm[pair_A1_A2$index_in_A2]
)

# ==================== ATTACKS ====================
# Attack args: A1 = A2_tw (Twitter/known), A2 = A_att (published, permuted)
safe_attack <- function(label, expr) {
  cat(sprintf("  Attack: %s...\n", label))
  tryCatch(expr, error = function(e) {
    cat(sprintf("  [WARN] %s failed: %s -> NA\n", label, conditionMessage(e)))
    NA_real_
  })
}

# Omnimatch-LSM: our extension of the Omnimatch seeded-graph-matching
# attack to the latent space model (shared attack_baseline_split()).
acc_omnimatch <- safe_attack("Omnimatch-LSM", {
  attack_baseline_split(
    A1 = A2_tw, A2 = A_att, pair_A1_A2 = pair_att,
    n_seed = n_seed, d = d
  )$accuracy
})

acc_dv <- safe_attack("DistVec", {
  set.seed(seed)
  seed_idx   <- sample(1:n, n_seed, replace = FALSE)
  seed_pairs <- pair_att[seed_idx, , drop = FALSE]
  test_pairs <- pair_att[-seed_idx, , drop = FALSE]
  keep_A1 <- setdiff(1:n, seed_pairs$index_in_A1)
  keep_A2 <- setdiff(1:n, seed_pairs$index_in_A2)
  A1_sub_atk <- A2_tw[keep_A1, keep_A1]
  A2_sub_atk <- A_att[keep_A2, keep_A2]
  remap_A1 <- integer(n); remap_A1[keep_A1] <- seq_along(keep_A1)
  remap_A2 <- integer(n); remap_A2[keep_A2] <- seq_along(keep_A2)
  pair_sub <- data.frame(
    node        = test_pairs$node,
    index_in_A1 = remap_A1[test_pairs$index_in_A1],
    index_in_A2 = remap_A2[test_pairs$index_in_A2]
  )
  dv_k_sub <- min(dv_k, as.integer(nrow(A1_sub_atk) / 2))
  # seed_idx must be visible outside this block; DeAnon reuses it
  assign("seed_idx", seed_idx, envir = .GlobalEnv)
  apply_distance_vector_method(
    A1 = A1_sub_atk, A2 = A2_sub_atk, pair_A1_A2 = pair_sub,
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
    A1 = A2_tw, A2 = A_att, pair_A1_A2 = pair_att,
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
  avg_degree   = avg_degree,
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
