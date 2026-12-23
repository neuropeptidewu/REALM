#!/usr/bin/env Rscript
# One calibration evaluation on the synthetic networks: under one setting
# (indep_utility, corr_utility, indep_acc or corr_acc), apply one defense
# with the given parameters and compute the five Wasserstein distances and
# the OmniMatch-LSM accuracy. Called by calib_task_sim.sbatch.
#
# Usage: Rscript run_one_calib_sim.R <mode> <method> <rep_id> <lambda> <params_kv> <out_csv>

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
if (length(args) < 6) {
  stop("Usage: Rscript run_one_calib_sim.R <mode> <method> <rep_id> <lambda> <params_kv> <out_csv>")
}
mode        <- args[1]
method_name <- args[2]
rep_id      <- as.integer(args[3])
lambda      <- as.numeric(args[4])
params_kv   <- args[5]
out_csv     <- args[6]

if (mode == "indep_utility" || mode == "indep_acc") {
  base_mode <- "indep"; rho <- NA
} else if (mode == "corr_utility" || mode == "corr_acc") {
  base_mode <- "corr"; rho <- 0.70
} else {
  stop(sprintf("Unknown mode: %s", mode))
}

cat(sprintf("=== calib | mode=%s | method=%s | rep=%d | lambda=%g | params=%s ===\n",
            mode, method_name, rep_id, lambda, params_kv))

# ==================== PARAMETERS ====================
n      <- 750L
k      <- 2L
K_gen  <- 1L
d      <- 2L
n_seed <- 650L

parse_kv <- function(s) {
  out <- list()
  if (s == "-" || s == "") return(out)
  for (part in strsplit(s, ",", fixed = TRUE)[[1]]) {
    kv <- strsplit(part, "=", fixed = TRUE)[[1]]
    if (length(kv) != 2) stop(sprintf("Bad params_kv fragment: %s", part))
    out[[kv[1]]] <- as.numeric(kv[2])
  }
  out
}

params <- parse_kv(params_kv)
if (method_name == "realm") {
  if (is.null(params$tau)) stop("realm needs tau=<value>")
  params$d  <- 2
  params$n1 <- n / 2
} else if (method_name == "recon") {
  params <- list(d = 2)
} else if (method_name == "rw") {
  if (is.null(params$t)) stop("rw needs t=<value>")
  if (is.null(params$k_iters)) params$k_iters <- 10
}

# ==================== HELPERS (same as run_one_sim.R) ====================
get.v <- function(g) choose(degree(g), 2)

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

# ==================== GENERATE NETWORK ====================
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
A2_anon <- apply_encryption_with_retry(A2, method_name, params,
                                       base_seed = seed + 50L,
                                       max_retries = 10)
if (!inherits(A2_anon, "sparseMatrix")) A2_anon <- Matrix(A2_anon, sparse = TRUE)

# ==================== WS METRICS (A2 vs A2_anon) ====================
# Original vs release, exactly as run_one_sim.R.
# A1 never enters the utility metrics.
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
# Same convention as run_one_sim.R: score the attack against a
# per-rep random relabelling of the anonymized graph (truth = pi).
set.seed(seed + 777L)
perm <- sample.int(n)
inv_perm <- integer(n)
inv_perm[perm] <- seq_len(n)
A2_att <- A2_anon[inv_perm, inv_perm]
pair_att <- data.frame(
  node        = pair_A1_A2$node,
  index_in_A1 = pair_A1_A2$index_in_A1,
  index_in_A2 = perm[pair_A1_A2$index_in_A2]
)

# ==================== ATTACK: Omnimatch-LSM only ====================
safe_attack <- function(label, expr) {
  cat(sprintf("  Attack: %s...\n", label))
  tryCatch(expr, error = function(e) {
    cat(sprintf("  [WARN] %s failed: %s -> NA\n", label, conditionMessage(e)))
    NA_real_
  })
}

acc_omnimatch <- safe_attack("Omnimatch-LSM", {
  attack_baseline_split(
    A1 = A1, A2 = A2_att, pair_A1_A2 = pair_att,
    n_seed = n_seed, d = d
  )$accuracy
})

cat(sprintf("  Results: Omnimatch-LSM=%s WS_Degree=%.4f\n",
            ifelse(is.na(acc_omnimatch), "NA", sprintf("%.4f", acc_omnimatch)),
            ws_deg))

# ==================== SAVE ====================
results <- data.frame(
  mode         = mode,
  method       = method_name,
  params       = params_kv,
  rep_id       = rep_id,
  lambda       = lambda,
  seed         = seed,
  Acc_OmnimatchLSM = acc_omnimatch,
  WS_Degree    = ws_deg,
  WS_Vshape    = ws_v,
  WS_Triangle  = ws_tri,
  WS_Eigen     = ws_eig,
  WS_Harmonic  = ws_har,
  stringsAsFactors = FALSE
)

write.csv(results, out_csv, row.names = FALSE)
cat(sprintf("=== Done: %s | %s ===\n", out_csv, format(Sys.time())))
