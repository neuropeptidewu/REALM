#!/usr/bin/env Rscript
# One calibration evaluation on a real network (caltech_full or ft_full):
# apply one defense with the given parameters and compute the five
# Wasserstein distances and the OmniMatch-LSM accuracy. Called by
# calib_task_real.sbatch.
#
# Usage: Rscript run_one_calib_real.R <mode> <method> <rep_id> <params_kv> <out_csv>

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
if (length(args) < 5) {
  stop("Usage: Rscript run_one_calib_real.R <mode> <method> <rep_id> <params_kv> <out_csv>")
}
mode        <- args[1]
method_name <- args[2]
rep_id      <- as.integer(args[3])
params_kv   <- args[4]
out_csv     <- args[5]

if (mode == "caltech_full") {
  d <- 20L; n_seed <- 250L;  realm_d <- 20
} else if (mode == "ft_full") {
  d <- 12L; n_seed <- 1300L; realm_d <- 12
} else {
  stop(sprintf("Unknown mode: %s", mode))
}

cat(sprintf("=== calib_real | mode=%s | method=%s | rep=%d | params=%s ===\n",
            mode, method_name, rep_id, params_kv))

# ==================== PARAMETERS ====================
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
  params$d  <- realm_d
  params$n1 <- "half"
} else if (method_name == "recon") {
  params <- list(d = realm_d)
} else if (method_name == "rw") {
  if (is.null(params$t)) stop("rw needs t=<value>")
  if (is.null(params$k_iters)) params$k_iters <- 10
}

# ==================== HELPERS (same as run_one_caltech.R) ====================
get.v <- function(g) choose(degree(g), 2)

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
# A_protect: the network the defense is applied to.
# A_known:   the adversary's reference (attack A1; not used by the WS
#            metrics, which compare A_protect with its release).
# caltech: single-graph self-matching (both are the Caltech36 LCC);
# ft: A_protect = Foursquare, A_known = Twitter (joint LCC), exactly as
# in the production scripts.
if (mode == "caltech_full") {
  cat("  Reading Caltech36.mtx...\n")
  mtx_path <- "Caltech36.mtx"
  lines_raw <- readLines(mtx_path)
  data_lines <- lines_raw[!grepl("^%", lines_raw)]
  data_lines <- data_lines[nzchar(trimws(data_lines))]
  header <- as.integer(strsplit(trimws(data_lines[1]), "\\s+")[[1]])
  n_nodes_raw <- header[1]

  edge_lines <- data_lines[-1]
  edges <- do.call(rbind, lapply(edge_lines, function(l) {
    as.integer(strsplit(trimws(l), "\\s+")[[1]])
  }))

  A1 <- sparseMatrix(
    i = c(edges[, 1], edges[, 2]),
    j = c(edges[, 2], edges[, 1]),
    x = 1,
    dims = c(n_nodes_raw, n_nodes_raw)
  )
  A1@x[] <- 1
  diag(A1) <- 0

  g_full   <- graph_from_adjacency_matrix(A1, mode = "undirected", diag = FALSE)
  comp     <- components(g_full, mode = "weak")
  lcc_id   <- which.max(comp$csize)
  lcc_vids <- which(comp$membership == lcc_id)
  A1 <- A1[lcc_vids, lcc_vids]

  A_protect <- A1
  A_known   <- A1
} else {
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
  A_protect <- A1_sub[final_idx, final_idx]   # Foursquare (to be defended)
  A_known   <- A2_sub[final_idx, final_idx]   # Twitter    (adversary's aux)
}
n <- nrow(A_protect)
cat(sprintf("  Loaded: %d nodes\n", n))

pair_A1_A2 <- data.frame(node = 1:n, index_in_A1 = 1:n, index_in_A2 = 1:n)

# ==================== DEFENSE ====================
# The seed depends only on rep_id; the input graph is fixed, so all
# per-rep randomness comes from the defense (rw MUST receive the
# explicit seed — its Python side uses the numpy global RNG otherwise
# and every rep would be identical).
cat(sprintf("  Defense [%s]...\n", method_name))
seed <- 1000L + rep_id * 100L
set.seed(seed)
A_anon <- apply_encryption_with_retry(A_protect, method_name, params,
                                      base_seed = seed + 50L,
                                      max_retries = 10)
if (!inherits(A_anon, "sparseMatrix")) A_anon <- Matrix(A_anon, sparse = TRUE)

# ==================== WS METRICS (A_protect vs A_anon) ====================
# Original vs release, exactly as the production scripts. For caltech
# A_known == A_protect; for ft the Twitter network does not enter the
# metrics.
cat("  WS metrics...\n")
g_orig <- graph_from_adjacency_matrix(A_protect, mode = "undirected", diag = FALSE)
g_rel  <- graph_from_adjacency_matrix(A_anon,    mode = "undirected", diag = FALSE)

ws_deg <- wasserstein1d(log(1 + degree(g_orig)),          log(1 + degree(g_rel)))
ws_v   <- wasserstein1d(log(1 + get.v(g_orig)),           log(1 + get.v(g_rel)))
ws_tri <- wasserstein1d(log(1 + count_triangles(g_orig)), log(1 + count_triangles(g_rel)))
ws_eig <- suppressWarnings(
  wasserstein1d(eigen_centrality(g_orig)$vector, eigen_centrality(g_rel)$vector))
ws_har <- wasserstein1d(harmonic_centrality(g_orig), harmonic_centrality(g_rel))

# ==================== PERMUTATION CORRECTION ====================
# Same convention as the production scripts: score the attack against
# a per-rep random relabelling of the released network.
set.seed(seed + 777L)
perm <- sample.int(n)
inv_perm <- integer(n)
inv_perm[perm] <- seq_len(n)
A_att <- A_anon[inv_perm, inv_perm]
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
    A1 = A_known, A2 = A_att, pair_A1_A2 = pair_att,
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
