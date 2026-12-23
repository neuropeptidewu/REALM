# The latent space model, REALM and the reconstruction-only benchmark (Recon).
#
#   LSM.Gen()         latent space model
#   defense.realm()   REALM
#   defense.recon()   Recon


library(rmutil)
library(EnvStats)
library(prodlim)
library(xtable)
library(diffpriv)
library(randnet)
library(RSpectra)
library(irlba)
library(HCD)
library(igraph)
library(truncnorm)

source("Core-DP-Subfunctions.R")

LSM.Gen <- function(n, k, K, avg.d = NULL) {
  # degree heterogeneity: alpha_i = -U_i / 2, U_i ~ Uniform(1, 3)
  alpha <- runif(n, 1, 3)
  alpha <- -alpha / 2

  # K cluster centers in R^k
  mu <- matrix(runif(K * k, -1, 1), K, k)
  # assign each node to a center
  idx <- sample(1:K, n, replace = TRUE)
  mu <- mu[idx, ]
  # add truncated normal noise
  Z <- mu + matrix(rtruncnorm(n * k, -2, 2), n, k)

  # center the latent positions
  J <- diag(n) - rep(1, n)%*%t(rep(1, n))/ n
  Z <- J%*%Z
  # rescale Z so that the Frobenius norm of ZZ' equals n
  G <- Z%*%t(Z)
  Z <- Z / sqrt(sqrt(sum(G ^ 2)) / n)

  theta <- alpha%*%t(rep(1, n)) + rep(1, n)%*%t(alpha) + Z%*%t(Z)
  P <- 1 / (1 + exp(-theta))

  if(!is.null(avg.d)){
    # shift alpha so that the expected average degree is avg.d
    for (i in 1:10) {
      ratio <- mean(rowSums(P))/ avg.d
      beta <- -log(ratio)
      alpha <- alpha + beta / 2
      theta <- alpha%*%t(rep(1, n)) + rep(1, n)%*%t(alpha) + Z%*%t(Z)
      P <- 1 / (1 + exp(-theta))
    }
  }

  upper.index <- which(upper.tri(P))
  upper.p <- P[upper.index]
  upper.u <- runif(length(upper.p))
  upper.A <- rep(0, length(upper.p))
  upper.A[upper.u < upper.p] <- 1
  A <- matrix(0, n, n)
  A[upper.index] <- upper.A
  A <- A + t(A)
  diag(A) <- 0
  return(list(A = A, g = idx, P = P, alpha = alpha, Z = Z))
}

defense.realm <- function(A, d, n1 = floor(nrow(A) / 2), tau = d + 1, tol = 0.01){
  # A:   adjacency matrix of the original network
  # d:   latent dimension of the fitted model
  # n1:  nodes 1..n1 form part 1, the remaining nodes part 2
  # tau: strength parameter, the scale of the Laplace noise added to each
  #      coordinate of a latent record (larger tau, stronger randomization)
  # tol: tolerance of the density correction

  n <- nrow(A)
  # average degree of the original network (target of the density correction)
  avg.d_original <- mean(rowSums(A))
  # fit the latent space model: logit P_ij = alpha_i + alpha_j + Z_i'Z_j
  full.estimate <- LSM.PGD(A, d, niter = 800)
  # latent records X = (alpha, Z), one row per node
  X.hat <- cbind(full.estimate$alpha, full.estimate$Z)
  # split the nodes into two parts
  X1.hat <- X.hat[1:n1,]
  X2.hat <- X.hat[(n1+1):n,]

  # latent space cross-randomization: each part is randomized against
  # the empirical distribution of the other part. dip_mv_new() adds
  # Laplace noise of scale p / ep to each of the p = d + 1 coordinates,
  # so ep = p / tau.
  ep <- (d + 1) / tau
  X1.tilde <- dip_mv_new(X1.hat, ep, X2.hat)
  X2.tilde <- dip_mv_new(X2.hat, ep, X1.hat)
  X.tilde <- rbind(X1.tilde, X2.tilde)

  # edge probabilities from the randomized latent positions
  # theta matrix: theta_ij= Z_i^T *Z_j + alpha_i + alpha_j
  alpha.tilde <- X.tilde[, 1]
  Z.tilde <- X.tilde[, -1]
  theta.tilde <- alpha.tilde %*% t(rep(1, n)) + rep(1, n) %*% t(alpha.tilde) + Z.tilde %*% t(Z.tilde)

  P.tilde <- 1 / (1 + exp(-theta.tilde))

  # density correction: shift alpha until the expected average degree
  # matches the original one (tolerance tol, at most 50 steps)
  if(abs(mean(rowSums(P.tilde)) - avg.d_original) > tol){
    max_iter <- 50
    for (i in 1:max_iter) {
      ratio <- mean(rowSums(P.tilde))/ avg.d_original
      beta <- -log(ratio)
      alpha.tilde <- alpha.tilde + beta / 2
      theta <- alpha.tilde%*%t(rep(1, n)) + rep(1, n)%*%t(alpha.tilde) + Z.tilde%*%t(Z.tilde)
      P <- 1 / (1 + exp(-theta))
      P.tilde <- P

      # Check convergence
      if(abs(mean(rowSums(P.tilde)) - avg.d_original) < tol){
        cat(paste("Convergence achieved at iteration:", i, "\n"))
        break
      }

      # If max iteration reached
      if(i == max_iter){
        remaining_diff <- abs(mean(rowSums(P.tilde)) - avg.d_original)
        cat(paste("Maximum iterations (", max_iter, ") reached. Remaining difference:",
                  round(remaining_diff, 4), "\n"))
      }
    }
  }
  # sample the released network
  A.tilde <- gen.A.from.P(P.tilde)

  results_list <- list()
  results_list <- list(
    X.tilde = X.tilde, P.tilde = P.tilde, A.tilde = A.tilde
  )

  return(results_list)
}

defense.recon <- function(A, d, tol = 0.01){
  # Recon: defense.realm() without the randomization. The released network
  # is sampled from the fitted model after the same density correction.

  n <- nrow(A)
  # average degree of the original network (target of the density correction)
  avg.d_original <- mean(rowSums(A))
  # fit the latent space model: logit P_ij = alpha_i + alpha_j + Z_i'Z_j
  full.estimate <- LSM.PGD(A, d, niter = 800)
  # latent records X = (alpha, Z), one row per node
  X.hat <- cbind(full.estimate$alpha, full.estimate$Z)

  # no randomization
  X.tilde <- X.hat
  # edge probabilities from the fitted latent positions
  # theta matrix: theta_ij= Z_i^T *Z_j + alpha_i + alpha_j
  alpha.tilde <- X.tilde[, 1]
  Z.tilde <- X.tilde[, -1]
  theta.tilde <- alpha.tilde %*% t(rep(1, n)) + rep(1, n) %*% t(alpha.tilde) + Z.tilde %*% t(Z.tilde)
  P.tilde <- 1 / (1 + exp(-theta.tilde))

  # density correction: shift alpha until the expected average degree
  # matches the original one (tolerance tol, at most 50 steps)
  if(abs(mean(rowSums(P.tilde)) - avg.d_original) > tol){
    max_iter <- 50
    for (i in 1:max_iter) {
      ratio <- mean(rowSums(P.tilde))/ avg.d_original
      beta <- -log(ratio)
      alpha.tilde <- alpha.tilde + beta / 2
      theta <- alpha.tilde%*%t(rep(1, n)) + rep(1, n)%*%t(alpha.tilde) + Z.tilde%*%t(Z.tilde)
      P <- 1 / (1 + exp(-theta))
      P.tilde <- P

      # Check convergence
      if(abs(mean(rowSums(P.tilde)) - avg.d_original) < tol){
        cat(paste("Convergence achieved at iteration:", i, "\n"))
        break
      }

      # If max iteration reached
      if(i == max_iter){
        remaining_diff <- abs(mean(rowSums(P.tilde)) - avg.d_original)
        cat(paste("Maximum iterations (", max_iter, ") reached. Remaining difference:",
                  round(remaining_diff, 4), "\n"))
      }
    }
  }

  # sample the released network
  A.tilde <- gen.A.from.P(P.tilde)

  results_list <- list()
  results_list <- list(
    X.tilde = X.tilde, P.tilde = P.tilde, A.tilde = A.tilde
  )

  return(results_list)
}
