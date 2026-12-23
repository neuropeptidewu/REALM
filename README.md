# REALM
This repository contains the code for the paper

Structure-Preserving Network Anonymization Against Re-Identification Attacks, by Chenfeng Wu, Xuan Bi and Tianxi Li (https://arxiv.org/abs/2612.31766).

Abstract: Protecting released relational data, such as social networks, against re-identification attacks is an important challenge in data security research. Existing methods predominantly modify the observed network structure directly before release. These methods often defend against specific classes of re-identification attacks, but the protection either fails to extend to other attacks or over-perturbs the network and destroys the useful topological structure. In this paper, we introduce REALM, Re-identification-resistant Entire-network Anonymization via the Latent-space Model, a new method that randomly perturbs a network in its latent space instead of editing the observed edges. REALM fits a latent space model to the observed network and splits the nodes into two groups. For each group, it uses the other group as a reference to randomize the estimated latent positions on the probability scale. It then regenerates the released network from the perturbed positions. The released network thus behaves like a fresh draw from the fitted model: global network structure is largely preserved, while the node-specific information that re-identification attacks exploit is randomized. We show that under a correctly specified model, the released network is guaranteed to have similar properties such as motif counts as the original one with high probability. We also develop an evaluation protocol that enables a fair comparison of different defense methods. Through extensive simulations and experiments on real networks, we compare REALM with several other defense methods under different re-identification attacks. We show that REALM reduces the accuracy of all the attacks we consider to nearly the chance level while largely preserving the network structure.


We ask you to kindly include the reference to the above paper if you use any part of the code for publications.

The experiments were run on a Slurm cluster. The results used in the paper are included, so the figures can be reproduced without rerunning the experiments. The code is organized as follows:

1) src
   - realm/realm.R: REALM (`defense.realm`, Algorithm 2), the reconstruction-only benchmark Recon (`defense.recon`) and the generator of the latent space model (`LSM.Gen`).
   - realm/Core-DP-Subfunctions.R: Code of Bi and Shen [2023], used for the probability-scale cross-randomization (Algorithm 1).
   - defenses: The four comparison defenses Add/Del (`addDel.py`), RW (`rw.py`), k-Deg (`kAnon.py`) and Spectral (`spectral_add.py`), and their R wrappers (`defenses.R`).
   - attacks: The six re-identification attacks. OmniMatch-LSM, the distance-vector attack and the N&S attack are in `attacks.R` (with `distance_vec.py` and `deanon2.py`); GOAT, RoleSim++ and SeedGNN are in `goat/`, `rolesim/` and `seedgnn/`.
   - networkgeneration/networkgeneration.R: The independent and correlated network pairs of the simulations.
   - plotting/plot_utils.py: Shared functions of the figure scripts.

2) Simulation
   - run_one_sim.R: One defense and one replication of a simulation experiment (Section 6): generates the network pair, applies the defense, and computes the Wasserstein distances of the five statistics and the accuracies of OmniMatch-LSM, the distance-vector attack and the N&S attack.
   - results: Results of the four simulation experiments at average degree 30 (`indep_utility_d30_raw.csv`, `corr_utility_d30_raw.csv`, `indep_acc_d30_raw.csv`, `corr_acc_d30_raw.csv`), summarized in Tables 1 and 2.
   - plot_fig1.py and plot_fig2.py: Code for generating Figures 1 and 2 from the results.

3) RealData
   - run_one_caltech.R and run_one_ft.R: The same as run_one_sim.R for the Caltech network and the Foursquare-Twitter networks (Section 7).
   - results: Results with two numbers of seeds for each dataset (`caltech_s250_raw.csv`, `caltech_s650_raw.csv`, `ft_s450_raw.csv`, `ft_s1200_raw.csv`), summarized in Table 3.
   - plot_fig3.py: Code for generating Figure 3 from the results.

4) Calibration
   - Calibration of the defense strength parameters. The calibrated parameters are in `params/`; see `Calibration/README.md`.

5) pipeline
   - submit_experiment.sh: Submits one experiment; the other files are its Slurm job scripts (`slurm/`) and steps.

6) setup
   - realm.def and build_container.sh: The Apptainer container in which the R code runs.
   - setup_python_env.sh: The Python environment of the GOAT and SeedGNN attacks.

7) data
   - Caltech36.mtx: The Caltech Facebook network collected by Traud et al. [2012], the copy included in the GRAND code [Liu et al., 2025].
   - foursquare-twitter.mat: The Foursquare and Twitter networks collected by Zhang and Yu [2015].

## Running the code

On a Slurm cluster, build the container and the Python environment once, then submit each experiment with its setting (`--mode`):

```bash
sbatch setup/build_container.sh
bash setup/setup_python_env.sh
bash pipeline/submit_experiment.sh --mode indep_utility --lambda 30   # indep_utility, corr_utility, indep_acc, corr_acc
bash pipeline/submit_experiment.sh --mode caltech_full --n-seed 250   # caltech_full (250 or 650), ft_full (450 or 1200)
```

The Slurm partition in the job scripts is the one of the cluster we used (Minnesota Supercomputing Institute) and may need to be changed. The figures only need Python with `matplotlib` (version 3.9.2 was used), for example `python Simulation/plot_fig1.py`.

The results use the following names for the methods in the paper:

| Paper | Code | Paper | Code |
|---|---|---|---|
| Raw | `none` | OmniMatch-LSM | `Acc_OmnimatchLSM` |
| Recon | `recon` | Distance-vector attack | `Acc_DistVec` |
| REALM | `realm` | N&S attack | `Acc_DeAnon` |
| Add/Del | `addDel` | GOAT | `Acc_GOAT` |
| RW | `rw` | RoleSim++ | `Acc_RoleSim` |
| k-Deg | `kanon` | SeedGNN | `Acc_SeedGNN_permonly` |
| Spectral | `spectral_add` | | |

## Third-party code

- `LSM.Gen` in `src/realm/realm.R`: taken from the GRAND code [Liu et al., 2025].
- `src/realm/Core-DP-Subfunctions.R`: code of Xuan Bi and Xiaotong Shen [Bi and Shen, 2023], which provides components of REALM.
- `src/attacks/goat/gmp/`: https://github.com/neurodata/goat (MIT License) [Saad-Eldin et al., 2021].
- `src/attacks/rolesim/alpha/`: https://github.com/shuyang790/deanonymization [Shao et al., 2019].
- `src/attacks/seedgnn/SeedGNN.py` and the pretrained weights `src/attacks/seedgnn/model/SeedGNN-model.pth`: https://github.com/Leron33/SeedGNN [Yu et al., 2023].
- `src/defenses/kAnon.py`: adapted from https://github.com/ksinghs/Identity-anonymization-on-graphs.


## References

X. Bi and X. Shen. Distribution-invariant differential privacy. *Journal of Econometrics*, 235(2):444–453, 2023.

S. Liu, X. Bi, and T. Li. GRAND: Graph release with assured node differential privacy. *arXiv preprint arXiv:2507.00402*, 2025.

A. Saad-Eldin, B. D. Pedigo, C. E. Priebe, and J. T. Vogelstein. Graph matching via optimal transport. *arXiv preprint arXiv:2111.05366*, 2021.

Y. Shao, J. Liu, S. Shi, Y. Zhang, and B. Cui. Fast de-anonymization of social networks with structural information. *Data Science and Engineering*, 4(1):76–92, 2019.

A. L. Traud, P. J. Mucha, and M. A. Porter. Social structure of Facebook networks. *Physica A: Statistical Mechanics and its Applications*, 391(16):4165–4180, 2012.

L. Yu, J. Xu, and X. Lin. SeedGNN: Graph neural network for supervised seeded graph matching. In *Proceedings of the 40th International Conference on Machine Learning*, pages 40390–40411, 2023.

J. Zhang and P. S. Yu. Integrated anchor and social link predictions across social networks. In *Proceedings of the 24th International Joint Conference on Artificial Intelligence*, pages 2125–2131, 2015.
