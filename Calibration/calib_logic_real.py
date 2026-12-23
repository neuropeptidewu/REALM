#!/usr/bin/env python3
"""Calibration of the defense strength parameters on the real networks
(Caltech and Foursquare-Twitter), under the utility-controlled setting.
Called by calibrate_real.sh.
"""

import argparse
import os
from collections import OrderedDict

import calib_logic_sim as sim

DATASETS = OrderedDict([
    ("caltech", {
        "mode": "caltech_full",
        "n_nodes": 762,            # Caltech36 LCC
        "realm_d": 20,
        "x0": {"addDel": 800.0, "kanon": 15.0, "spectral_add": 4000.0},
    }),
    ("ft", {
        "mode": "ft_full",
        "n_nodes": 1415,           # Foursquare-Twitter joint LCC
        "realm_d": 12,
        "x0": {"addDel": 9250.0, "kanon": 400.0, "spectral_add": 2200.0},
    }),
])


class RealPlanner(sim.Planner):
    def __init__(self, exp_dir, dataset, reps):
        self.dataset = dataset
        self.cfg = DATASETS[dataset]
        self.SPECS = dict(sim.Planner.SPECS)
        self.SPECS["kanon"] = sim.Spec("k", True, 2, self.cfg["n_nodes"])
        self.REALM_D = self.cfg["realm_d"]
        sim.Planner.__init__(self, exp_dir, None, reps, [self.cfg["mode"]])

    def is_utility_mode(self, mode):
        return True    # real data has no acc parameter set

    def x0_for(self, mode, method):
        return self.canon(method, self.cfg["x0"][method])

    def kv_to_params(self, method, kv):
        if kv == "-":
            return (OrderedDict([("d", self.REALM_D)])
                    if method == "recon" else OrderedDict())
        out = OrderedDict()
        if method == "realm":
            out["d"] = self.REALM_D
            out["n1"] = "half"     # resolved to floor(n/2) by the R side
        for part in kv.split(","):
            key, val = part.split("=")
            num = float(val)
            if num == int(num):
                num = int(num)
            out[key] = num
        return out

    def out_tag(self):
        return self.dataset

    def params_header(self):
        return OrderedDict([("dataset", self.dataset), ("reps", self.reps),
                            ("generated_by", "Calibration/calib_logic_real.py")])


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--exp-dir", required=True)
    ap.add_argument("--data", required=True, choices=list(DATASETS))
    ap.add_argument("--reps", type=int, default=50)
    ap.add_argument("--manifest-out", required=True)
    args = ap.parse_args()

    planner = RealPlanner(args.exp_dir, args.data, args.reps)
    plan = planner.plan()
    n = planner.write_manifest(args.manifest_out)
    planner.print_status(plan)

    if n == 0:
        out_dir = os.path.join(args.exp_dir, "out")
        params_path, report_path = planner.write_outputs(plan, out_dir)
        print("CALIBRATION COMPLETE")
        print("params: %s" % params_path)
        print("report: %s" % report_path)


if __name__ == "__main__":
    main()
