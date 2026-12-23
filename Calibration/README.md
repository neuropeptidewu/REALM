# Calibration

This folder implements the calibration of the defense strength parameters described in the paper. The calibrated parameters are in `params/` (`params_d30.json` for the synthetic networks, `params_caltech.json` and `params_ft.json` for the real networks) and are read by `pipeline/submit_experiment.sh`, so reproducing the results does not require rerunning the calibration.

To calibrate, run one of the following on a Slurm login node inside tmux.
```bash
bash Calibration/calibrate_sim.sh --lambda 30        # synthetic networks, average degree 30
bash Calibration/calibrate_real.sh --data caltech    # real networks: caltech or ft
```
