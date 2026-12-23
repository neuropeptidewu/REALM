#!/usr/bin/env python3
"""Calibration of the defense strength parameters on the synthetic
networks, under the settings indep_utility, corr_utility, indep_acc and
corr_acc at a given average degree. Called by calibrate_sim.sh.
"""

import argparse
import csv
import json
import math
import os
from collections import OrderedDict

ACC_TARGET = 0.025
ACC_TOL = 0.005
UTIL_TOL_FRAC = 0.10     # utility band = 10% of the anchor WS_Degree
UTIL_TOL_ROUND = 0.005   # residuals are judged at whole-percent precision
                         # (rounded to the nearest 1%), so the acceptance
                         # edge sits at UTIL_TOL_FRAC + 0.5% of the anchor
UTIL_TOL_MIN = 0.002
FLOOR_EPS = 0.01         # acc spread over recent points regarded as "flat"
FLOOR_POINTS = 3
MAX_EXPANSIONS = 8
MAX_POINTS = 14          # total evaluated points per (mode, method)
COMPLETE_FRAC = 0.9      # a point is usable once >=90% of reps returned
RW_T_GRID = (1, 2, 3)
RW_K_ITERS = 10
N_NODES = 750

CALIB_MODES = ("indep_utility", "corr_utility", "indep_acc", "corr_acc")
TUNE_UTILITY = ("addDel", "kanon", "spectral_add")   # + rw (enumerated)
TUNE_ACC = ("realm", "addDel", "kanon", "spectral_add")  # + rw

# d100-calibrated production values, used as search starting points when
# no deployed parameter set exists for the lambda (see x0_for).
# addDel/spectral_add parameters count edge operations, so they are
# scaled by lambda/100 (edge count is proportional to lambda).
X0_UTILITY = {"addDel": 2000.0, "kanon": 7.0, "spectral_add": 1000.0}
X0_ACC = {"addDel": 52500.0, "spectral_add": 37500.0}
X0_SCALED = ("addDel", "spectral_add")


class Spec(object):
    def __init__(self, key, integer, lo, hi, inverse=False):
        self.key = key          # kv key name
        self.integer = integer
        self.lo = lo
        self.hi = hi
        self.inverse = inverse  # strength = 1/param (realm: smaller k = stronger)


SPECS = {
    "addDel": Spec("k", True, 1, 10 ** 7),
    "spectral_add": Spec("k_iters", True, 1, 10 ** 7),
    "kanon": Spec("k", True, 2, N_NODES),
    # realm searches the integer k with tau = p / k (p = d + 1, k = 1 gives
    # the default tau = p); its params carry tau.
    "realm": Spec("tau", True, 1, 64, inverse=True),
}


def fmt_num(v):
    return "%.4g" % v


def fmt_exact(v):
    # shortest repr that reads back to the same double (3, 0.5, 0.42857142857142855)
    r = repr(float(v))
    return r[:-2] if r.endswith(".0") else r


def load_cache(evals_dir):
    cache = {}
    if not os.path.isdir(evals_dir):
        return cache
    for fn in sorted(os.listdir(evals_dir)):
        if not fn.endswith(".csv"):
            continue
        try:
            with open(os.path.join(evals_dir, fn)) as f:
                rows = list(csv.DictReader(f))
        except Exception:
            continue
        for row in rows:
            try:
                key = (row["mode"], row["method"], row["params"])
                rep = int(row["rep_id"])
            except (KeyError, ValueError):
                continue

            def num(x):
                if x is None or x in ("NA", "", "NaN", "nan"):
                    return None
                try:
                    return float(x)
                except ValueError:
                    return None

            cache.setdefault(key, {})[rep] = {
                "acc": num(row.get("Acc_OmnimatchLSM")),
                "ws": num(row.get("WS_Degree")),
            }
    return cache


def stat_of(entry, metric):
    vals = [v[metric] for v in entry.values() if v[metric] is not None]
    n_na = len(entry) - len(vals)
    if not vals or len(vals) < 0.5 * len(entry):
        return {"mean": None, "sd": None, "n": len(vals), "n_na": n_na}
    mean = sum(vals) / len(vals)
    if len(vals) > 1:
        sd = math.sqrt(sum((v - mean) ** 2 for v in vals) / (len(vals) - 1))
    else:
        sd = 0.0
    return {"mean": mean, "sd": sd, "n": len(vals), "n_na": n_na}


def stat_pair(entry):
    return {"ws": stat_of(entry, "ws"), "acc": stat_of(entry, "acc")}


class Planner(object):
    """Sim-network planner. Everything dataset-specific sits in the
    class attributes and the hook methods below so that the real-data
    planner (calib_logic_real.py) can subclass instead of forking the
    search machinery."""

    SPECS = SPECS
    TUNE_UTILITY = TUNE_UTILITY
    TUNE_ACC = TUNE_ACC
    REALM_D = 2    # latent dimension of REALM and Recon

    def __init__(self, exp_dir, lam, reps, modes):
        self.exp_dir = exp_dir
        self.lam = lam
        self.reps = reps
        self.modes = modes
        self.cache = load_cache(os.path.join(exp_dir, "evals"))
        self.needed = OrderedDict()   # (mode, method, kv) -> missing rep list

    # -------- dataset-specific hooks --------
    def is_utility_mode(self, mode):
        return mode.endswith("utility")

    def realm_p(self):
        return self.REALM_D + 1

    def kv_of(self, method, param):
        spec = self.SPECS[method]
        if method == "realm":
            return "tau=%s" % fmt_exact(self.realm_p() / float(int(round(param))))
        if spec.integer:
            return "%s=%d" % (spec.key, int(round(param)))
        return "%s=%s" % (spec.key, fmt_num(param))

    def kv_rw(self, t):
        return "t=%d,k_iters=%d" % (t, RW_K_ITERS)

    def s_of(self, method, param):
        return 1.0 / float(param) if self.SPECS[method].inverse else float(param)

    def param_of_s(self, method, s):
        spec = self.SPECS[method]
        p = 1.0 / s if spec.inverse else s
        p = min(max(p, spec.lo), spec.hi)
        if spec.integer:
            return int(round(p))
        return float(fmt_num(p))    # canonical rounding so midpoints dedupe

    def canon(self, method, raw):
        return self.param_of_s(method, self.s_of(method, raw))

    def baseline_param(self, mode, method):
        """Deployed parameter from the checked-in params file, or None.
        Seeding the search with it keeps any deployed value that still
        satisfies the band, instead of re-deriving a different in-band
        point along the heuristic search path."""
        if not hasattr(self, "_baseline"):
            path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                "params", "params_%s.json" % self.out_tag())
            try:
                with open(path) as f:
                    self._baseline = json.load(f)
            except (IOError, OSError, ValueError):
                self._baseline = {}
        try:
            v = float(self._baseline[mode][method][self.SPECS[method].key])
        except (KeyError, TypeError, ValueError):
            return None
        return self.realm_p() / v if method == "realm" else v

    def x0_for(self, mode, method):
        deployed = self.baseline_param(mode, method)
        if deployed is not None:
            return self.canon(method, deployed)
        if self.is_utility_mode(mode):
            base = X0_UTILITY[method]
        elif method == "realm":
            base = 5.0 if mode.startswith("indep") else 6.0
        elif method == "kanon":
            base = 50.0 if mode.startswith("indep") else 100.0
        else:
            base = X0_ACC[method]
        if method in X0_SCALED:
            base = base * self.lam / 100.0
        return self.canon(method, base)

    def kv_to_params(self, method, kv):
        """Parse a canonical kv string back into a parameter dict."""
        if kv == "-":
            return OrderedDict([("d", self.REALM_D)]) if method == "recon" else OrderedDict()
        out = OrderedDict()
        if method == "realm":
            out["d"] = self.REALM_D
            out["n1"] = N_NODES // 2
        for part in kv.split(","):
            key, val = part.split("=")
            num = float(val)
            if num == int(num):
                num = int(num)
            out[key] = num
        return out

    def out_tag(self):
        return "d%g" % self.lam

    def params_header(self):
        return OrderedDict([("lambda", self.lam), ("reps", self.reps),
                            ("generated_by", "Calibration/calib_logic_sim.py")])

    # -------- evaluation-point access --------
    def point(self, mode, method, kv):
        """Return the rep dict if the point is usable, else register the
        missing reps and return None. Points that already reached the
        completeness threshold never re-request stragglers."""
        entry = self.cache.get((mode, method, kv), {})
        want = list(range(1, self.reps + 1))
        n_have = sum(1 for r in want if r in entry)
        if n_have >= int(math.ceil(COMPLETE_FRAC * self.reps)):
            return entry
        missing = [r for r in want if r not in entry]
        self.needed[(mode, method, kv)] = missing
        return None

    # -------- one-method search replay --------
    def replay_bisect(self, mode, method, target, tol, metric):
        evaluated = OrderedDict()   # kv -> record

        def ev(param):
            kv = self.kv_of(method, param)
            if kv in evaluated:
                return "dup", evaluated[kv]
            entry = self.point(mode, method, kv)
            if entry is None:
                return "wait", None
            rec = {"kv": kv, "param": param, "s": self.s_of(method, param),
                   "stat": stat_pair(entry)}
            evaluated[kv] = rec
            if rec["stat"][metric]["mean"] is None:
                return "dead", rec
            return "ok", rec

        def hval(rec):
            m = rec["stat"][metric]["mean"]
            # h increases with strength for both metrics; h<0 = too weak
            return (m - target) if metric == "ws" else (target - m)

        def outcome(status, rec, note=""):
            return {"status": status,
                    "kv": rec["kv"] if rec else None,
                    "stat": rec["stat"] if rec else None,
                    "note": note,
                    "traj": [(r["kv"], r["stat"][metric]["mean"], r["stat"][metric]["sd"])
                             for r in evaluated.values()]}

        def cons_rec(cands=None):
            """One-sided terminal pick (selection rule 2): closest to the
            target among the points on the conservative side (metric mean
            >= target). Falls back to the nearest point overall — with a
            warning suffix for the report — when no evaluated point
            reached that side."""
            pool = [r for r in (cands or evaluated.values())
                    if r["stat"][metric]["mean"] is not None]
            if not pool:
                return None, ""
            side = [r for r in pool if r["stat"][metric]["mean"] >= target]
            if side:
                return min(side, key=lambda r: r["stat"][metric]["mean"]), ""
            return (min(pool, key=lambda r: abs(hval(r))),
                    "; WARNING: no point on the conservative side"
                    " (%s >= target)" % metric)

        status, rec = ev(self.canon(method, self.x0_for(mode, method)))
        if status == "wait":
            return None
        if status == "dead":
            return outcome("DEAD", rec, "metric undefined (all NA) at start point")
        if abs(hval(rec)) <= tol:
            return outcome("CONVERGED", rec)

        # ---- expansion: double/halve strength until the target is bracketed
        prev = rec
        stronger = hval(rec) < 0
        history = [rec]
        bracket = None
        for _ in range(MAX_EXPANSIONS):
            p_next = self.param_of_s(method, prev["s"] * (2.0 if stronger else 0.5))
            status, rec = ev(p_next)
            if status == "wait":
                return None
            if status == "dup":
                pick, warn = cons_rec()
                return outcome("AT_BOUND", pick,
                               "parameter bound reached before target" + warn)
            if status == "dead":
                return outcome("DEAD", rec, "metric undefined (all NA)")
            if abs(hval(rec)) <= tol:
                return outcome("CONVERGED", rec)
            if (hval(rec) < 0) != (hval(prev) < 0):
                lo, hi = (prev, rec) if hval(prev) < 0 else (rec, prev)
                bracket = (lo, hi)
                break
            history.append(rec)
            # floor detection: still above the acc target but no longer moving
            if metric == "acc" and stronger and len(history) >= FLOOR_POINTS:
                last = history[-FLOOR_POINTS:]
                accs = [r["stat"]["acc"]["mean"] for r in last]
                if all(hval(r) < -tol for r in last) and max(accs) - min(accs) < FLOOR_EPS:
                    level = min(accs)
                    plateau = [r for r in evaluated.values()
                               if r["stat"]["acc"]["mean"] is not None
                               and r["stat"]["acc"]["mean"] <= level + FLOOR_EPS]
                    knee = min(plateau, key=lambda r: r["s"])
                    return outcome("FLOOR", knee,
                                   "accuracy plateaus at ~%.3f; target %.3f unreachable"
                                   % (level, target))
            prev = rec
        if bracket is None:
            pick, warn = cons_rec()
            return outcome("EXHAUSTED", pick,
                           "no bracket within %d expansions" % MAX_EXPANSIONS + warn)

        # ---- bisection on the log-strength axis
        lo, hi = bracket
        while len(evaluated) < MAX_POINTS:
            p_mid = self.param_of_s(method, math.sqrt(lo["s"] * hi["s"]))
            status, rec = ev(p_mid)
            if status == "wait":
                return None
            if status == "dup":
                pick, warn = cons_rec([lo, hi])
                return outcome("CONVERGED_RES", pick,
                               "parameter resolution exhausted" + warn)
            if status == "dead":
                return outcome("DEAD", rec, "metric undefined (all NA)")
            if abs(hval(rec)) <= tol:
                return outcome("CONVERGED", rec)
            if hval(rec) < 0:
                lo = rec
            else:
                hi = rec
        pick, warn = cons_rec()
        return outcome("MAX_POINTS", pick,
                       "stopped after %d evaluated points" % MAX_POINTS + warn)

    def replay_rw(self, mode, target, tol, metric):
        recs = []
        waiting = False
        for t in RW_T_GRID:
            kv = self.kv_rw(t)
            entry = self.point(mode, "rw", kv)
            if entry is None:
                waiting = True
                continue
            recs.append({"kv": kv, "stat": stat_pair(entry)})
        if waiting:
            return None
        pool = [r for r in recs if r["stat"][metric]["mean"] is not None]
        if not pool:
            return {"status": "DEAD", "kv": None, "stat": None,
                    "note": "metric undefined for all t", "traj": []}
        within = [r for r in pool
                  if abs(r["stat"][metric]["mean"] - target) <= tol]
        if within:
            best = min(within, key=lambda r: abs(r["stat"][metric]["mean"] - target))
            status, suffix = "CONVERGED", ""
        else:
            side = [r for r in pool if r["stat"][metric]["mean"] >= target]
            if side:
                best = min(side, key=lambda r: r["stat"][metric]["mean"])
                status, suffix = "ENUM", "; conservative side (%s >= target)" % metric
            else:
                best = min(pool, key=lambda r: abs(r["stat"][metric]["mean"] - target))
                status = "ENUM"
                suffix = ("; WARNING: no t on the conservative side"
                          " (%s >= target)" % metric)
        resid = best["stat"][metric]["mean"] - target
        note = "enumerated t in %s; residual %+.4f%s" % (list(RW_T_GRID), resid, suffix)
        return {"status": status, "kv": best["kv"], "stat": best["stat"],
                "note": note,
                "traj": [(r["kv"], r["stat"][metric]["mean"], r["stat"][metric]["sd"])
                         for r in recs]}

    # -------- whole-plan replay --------
    def plan(self):
        out = OrderedDict()
        for mode in self.modes:
            res = {"refs": OrderedDict(), "methods": OrderedDict(),
                   "target": None, "tol": None, "metric": None}
            out[mode] = res
            for ref in ("none", "recon"):
                entry = self.point(mode, ref, "-")
                res["refs"][ref] = stat_pair(entry) if entry is not None else None
            if self.is_utility_mode(mode):
                anchor_kv = self.kv_of("realm", 1.0)
                anchor = self.point(mode, "realm", anchor_kv)
                if anchor is None:
                    continue    # cannot even set the target yet
                res["refs"]["realm (anchor, %s)" % anchor_kv] = stat_pair(anchor)
                target = stat_of(anchor, "ws")["mean"]
                if target is None:
                    res["metric"] = "ws"
                    res["methods"]["_anchor"] = {"status": "DEAD", "kv": anchor_kv,
                                                 "stat": None, "traj": [],
                                                 "note": "anchor WS undefined"}
                    continue
                tol = max((UTIL_TOL_FRAC + UTIL_TOL_ROUND) * target, UTIL_TOL_MIN)
                metric = "ws"
                tune = self.TUNE_UTILITY
            else:
                target, tol, metric = ACC_TARGET, ACC_TOL, "acc"
                tune = self.TUNE_ACC
            res["target"], res["tol"], res["metric"] = target, tol, metric
            for m in tune:
                res["methods"][m] = self.replay_bisect(mode, m, target, tol, metric)
            res["methods"]["rw"] = self.replay_rw(mode, target, tol, metric)
        return out

    def final_kvs(self, res):
        kvs = OrderedDict()
        kvs["none"] = "-"
        kvs["realm"] = self.kv_of("realm", 1.0)
        kvs["recon"] = "-"
        for m, o in res["methods"].items():
            if m != "_anchor" and o and o.get("kv"):
                kvs[m] = o["kv"]
        return kvs

    # -------- outputs --------
    def write_manifest(self, path):
        lines = []
        for (mode, method, kv), missing in self.needed.items():
            kvsafe = "fixed" if kv == "-" else kv.replace(",", "+")
            for rep in missing:
                out_name = "%s__%s__%s__r%d.csv" % (mode, method, kvsafe, rep)
                lines.append("%s|%s|%d|%s|%s" % (mode, method, rep, kv, out_name))
        with open(path, "w") as f:
            for line in lines:
                f.write(line + "\n")
        return len(lines)

    def write_outputs(self, plan, out_dir):
        os.makedirs(out_dir, exist_ok=True)
        tag = self.out_tag()

        params = self.params_header()
        notes = OrderedDict()
        for mode, res in plan.items():
            if res["target"] is None:
                continue
            block = OrderedDict()
            for method, kv in self.final_kvs(res).items():
                block[method] = self.kv_to_params(method, kv)
            params[mode] = block
            for method, o in res["methods"].items():
                if o and o["status"] not in ("CONVERGED", "CONVERGED_RES"):
                    notes["%s.%s" % (mode, method)] = "%s: %s" % (o["status"], o["note"])
        params["notes"] = notes

        params_path = os.path.join(out_dir, "params_%s.json" % tag)
        with open(params_path, "w") as f:
            json.dump(params, f, indent=2)

        report_path = os.path.join(out_dir, "calib_report_%s.md" % tag)
        with open(report_path, "w") as f:
            f.write(self.render_report(plan, tag))
        return params_path, report_path

    def render_report(self, plan, tag):
        def fs(st):
            if st is None or st["mean"] is None:
                return "NA"
            extra = " [%d NA]" % st["n_na"] if st["n_na"] else ""
            return "%.4f (%.4f, n=%d)%s" % (st["mean"], st["sd"], st["n"], extra)

        lines = ["# Calibration report %s" % tag, "",
                 "reps=%d per evaluated point; seeds follow the production "
                 "convention (1000 + rep*100)." % self.reps, ""]
        for mode, res in plan.items():
            metric = res["metric"] or "?"
            lines.append("## %s" % mode)
            if res["target"] is not None:
                tol_src = (", = max(%g%% of target at whole-percent precision, %g)"
                           % (100 * UTIL_TOL_FRAC, UTIL_TOL_MIN)
                           if metric == "ws" else "")
                lines.append("target %s = %.4f (tol %.4f%s)"
                             % ("WS_Degree" if metric == "ws" else "Omnimatch acc",
                                res["target"], res["tol"], tol_src))
            lines += ["", "| method | params | status | WS_Degree | Omnimatch acc | note |",
                      "|---|---|---|---|---|---|"]
            for ref, st in res["refs"].items():
                lines.append("| %s | (reference) | - | %s | %s | |"
                             % (ref, fs(st["ws"]) if st else "pending",
                                fs(st["acc"]) if st else "pending"))
            for method, o in res["methods"].items():
                if o is None:
                    lines.append("| %s | - | PENDING | | | |" % method)
                    continue
                st = o["stat"]
                lines.append("| %s | %s | %s | %s | %s | %s |" % (
                    method, o["kv"], o["status"],
                    fs(st["ws"]) if st else "NA",
                    fs(st["acc"]) if st else "NA",
                    o["note"]))
            lines.append("")
            lines.append("Evaluated points (%s mean (sd)):" % metric)
            for method, o in res["methods"].items():
                if o and o["traj"]:
                    steps = ", ".join("%s -> %s" % (kv, "NA" if m is None else "%.4f" % m)
                                      for kv, m, _sd in o["traj"])
                    lines.append("- %s: %s" % (method, steps))
            lines.append("")
        return "\n".join(lines) + "\n"

    def print_status(self, plan):
        for mode, res in plan.items():
            if res["target"] is None:
                print("[%s] waiting for anchor/reference evaluations" % mode)
                continue
            for method, o in res["methods"].items():
                if o is None:
                    print("[%s] %-13s searching..." % (mode, method))
                else:
                    m = o["stat"][res["metric"]]["mean"] if o["stat"] else None
                    print("[%s] %-13s %-13s %s (%s=%s)"
                          % (mode, method, o["status"], o["kv"], res["metric"],
                             "NA" if m is None else "%.4f" % m))
        total = sum(len(v) for v in self.needed.values())
        for (mode, method, kv), missing in self.needed.items():
            print("[need] %s %s %s: %d reps" % (mode, method, kv, len(missing)))
        print("TOTAL NEEDED: %d evaluations" % total)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--exp-dir", required=True)
    ap.add_argument("--lambda", dest="lam", type=float, required=True)
    ap.add_argument("--reps", type=int, default=50)
    ap.add_argument("--modes", default=",".join(CALIB_MODES))
    ap.add_argument("--manifest-out", required=True)
    args = ap.parse_args()

    modes = [m for m in args.modes.split(",") if m]
    for m in modes:
        if m not in ("indep_utility", "corr_utility", "indep_acc", "corr_acc"):
            raise SystemExit("Unknown mode: %s" % m)

    planner = Planner(args.exp_dir, args.lam, args.reps, modes)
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
