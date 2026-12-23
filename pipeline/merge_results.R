#!/usr/bin/env Rscript
# ============================================================
# merge_results.R — merge all results of one experiment into a raw
# long table and a mean (SE) wide table
#
# Usage:
#   Rscript merge_results.R <exp_dir> <exp_name> <n_reps> [n_seed]
#
# Inputs (under <exp_dir>/results/):
#   result_<task_id>.csv            — R side: 5 WS + 3 attack acc (1 row per task)
#   seedgnn_permonly_raw.csv        — SeedGNN permutation-only   (optional; NA if absent)
#   seedgnn_permnorm_raw.csv        — SeedGNN perm+normalization (optional; NA if absent)
#   goat_raw.csv                    — OT/GOAT                    (optional; NA if absent)
#   rolesim_raw.csv                 — alpha-RoleSim++ (B1)       (optional; NA if absent)
#
# Outputs (written to <exp_dir>/results/):
#   <exp_name>_raw.csv    — long table (R results + python attack acc columns,
#                           merged by method+rep_id)
#   <exp_name>_table.csv  — mean (SE) wide table: rows = metrics/attacks,
#                           cols = 7 methods. SE = sd / sqrt(n), where n
#                           is the number of non-missing reps of the cell.
#
# The entries of Tables I-III in the paper are these cells, rounded.
# ============================================================

args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 3) stop("Usage: Rscript merge_results.R <exp_dir> <exp_name> <n_reps> [n_seed]")
exp_dir  <- args[1]
exp_name <- args[2]
n_reps   <- as.integer(args[3])
n_seed   <- if (length(args) >= 4) as.integer(args[4]) else 650L

results_dir <- file.path(exp_dir, "results")

# ---- 1. Read all per-task R results ----
n_methods <- 7L
n_tasks   <- n_methods * n_reps

all_results <- list()
missing <- integer(0)
for (tid in 0:(n_tasks - 1)) {
  f <- file.path(results_dir, sprintf("result_%d.csv", tid))
  if (file.exists(f)) {
    all_results[[length(all_results) + 1]] <- read.csv(f)
  } else {
    missing <- c(missing, tid)
  }
}
if (length(missing) > 0) {
  cat(sprintf("[WARNING] %d missing result files: %s\n",
              length(missing),
              if (length(missing) <= 20) paste(missing, collapse = ", ")
              else paste(c(head(missing, 10), "..."), collapse = ", ")))
}
if (length(all_results) == 0) stop("No result_*.csv found in ", results_dir)
merged <- do.call(rbind, all_results)
cat(sprintf("Loaded %d per-task R rows\n", nrow(merged)))

# ---- 2. Read python-attack raw CSVs (SeedGNN x2, GOAT), merge by method+rep_id ----
read_attack_csv <- function(filename, col_name) {
  f <- file.path(results_dir, filename)
  if (!file.exists(f)) {
    cat(sprintf("[WARNING] %s not found; %s will be NA\n", f, col_name))
    return(NULL)
  }
  x <- read.csv(f)
  names(x)[names(x) == "acc"] <- col_name
  x[, c("method", "rep_id", col_name)]
}

attack_files <- c(
  Acc_SeedGNN_permonly = "seedgnn_permonly_raw.csv",
  Acc_SeedGNN_permnorm = "seedgnn_permnorm_raw.csv",
  Acc_GOAT             = "goat_raw.csv",
  Acc_RoleSim          = "rolesim_raw.csv"
)
for (col in names(attack_files)) {
  x <- read_attack_csv(attack_files[[col]], col)
  if (is.null(x)) {
    merged[[col]] <- NA_real_
  } else {
    merged <- merge(merged, x, by = c("method", "rep_id"), all.x = TRUE)
  }
}

# ---- 3. Save raw long table ----
merged <- merged[order(merged$task_id), ]
out_raw <- file.path(results_dir, sprintf("%s_raw.csv", exp_name))
write.csv(merged, out_raw, row.names = FALSE)
cat(sprintf("  Raw: %s (%d rows)\n", out_raw, nrow(merged)))

# ---- 4. mean (SE) wide table ----
method_order <- c("none", "recon", "realm", "addDel", "kanon", "spectral_add", "rw")

# Omnimatch-LSM: our extension of the Omnimatch seeded-graph-matching
# attack ("Asymptotically perfect seeded graph matching without edge
# correlation, and applications to inference") to the latent space model.
metric_map <- c(
  "WS_Degree"            = "Degree",
  "WS_Vshape"            = "V-shape",
  "WS_Triangle"          = "Triangle",
  "WS_Eigen"             = "Eigenvector Centrality",
  "WS_Harmonic"          = "Harmonic Centrality",
  "Acc_OmnimatchLSM"     = sprintf("attack0: Omnimatch-LSM(seed=%d)", n_seed),
  "Acc_DistVec"          = "attack1: distance_vec",
  "Acc_DeAnon"           = sprintf("attack2: DeAnon(seed=%d)", n_seed),
  "Acc_RoleSim"          = sprintf("attack3: rolesim++(seed=%d, B1 subgraph)", n_seed),
  "Acc_GOAT"             = sprintf("attack4: OT/GOAT(seed=%d)", n_seed),
  "Acc_SeedGNN_permonly" = sprintf("attack5: SeedGNN_permutated(seed=%d)", n_seed),
  "Acc_SeedGNN_permnorm" = sprintf("attack5b: SeedGNN_perm_norm(seed=%d)", n_seed)
)
metric_order <- names(metric_map)

fmt_mean_se <- function(x) {
  x <- x[!is.na(x)]
  if (length(x) == 0) return("")
  sprintf("%.4f (%.4f)", mean(x), sd(x) / sqrt(length(x)))
}

summary_df <- data.frame(metric = unname(metric_map[metric_order]),
                         stringsAsFactors = FALSE)
for (m in method_order) {
  sub <- merged[merged$method == m, ]
  col_vals <- character(length(metric_order))
  for (i in seq_along(metric_order)) {
    key <- metric_order[i]
    if (nrow(sub) == 0 || !key %in% names(sub)) {
      col_vals[i] <- "NA"
    } else {
      col_vals[i] <- fmt_mean_se(sub[[key]])
    }
  }
  summary_df[[m]] <- col_vals
}

out_table <- file.path(results_dir, sprintf("%s_table.csv", exp_name))
write.csv(summary_df, out_table, row.names = FALSE)
cat(sprintf("  Table: %s\n", out_table))

cat("\n=== Summary ===\n")
print(summary_df)
