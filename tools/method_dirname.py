#!/usr/bin/env python3
"""Print the archive folder name of one defense, with its parameters from
the params.json snapshot of the experiment. Called by archive_results.sh.

Usage: method_dirname.py <params_json> <mode> <method>
"""
import json
import sys

REAL_MODES = ("caltech_full", "ft_full")


def fmt(v):
    # JSON may carry integer-valued params as floats; folder names use
    # the plain integer form (realm(tau=3), not realm(tau=3.0)).
    if isinstance(v, float) and v.is_integer():
        return str(int(v))
    return str(v)


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__.strip())
    path, mode, method = sys.argv[1], sys.argv[2], sys.argv[3]
    with open(path) as f:
        mode_params = json.load(f)[mode]
    params = mode_params[method]
    real = mode in REAL_MODES
    if method == "none":
        print("none")
    elif method == "recon":
        if real:
            print("recon(d=%s)" % fmt(params["d"]))
        else:
            print("recon")
    elif method == "realm":
        if real:
            print("realm(d=%s,n1=%s,tau=%s)" % (fmt(params["d"]), fmt(params["n1"]),
                                               fmt(params["tau"])))
        else:
            print("realm(tau=%s)" % fmt(params["tau"]))
    elif method in ("addDel", "kanon"):
        print("%s(k=%s)" % (method, fmt(params["k"])))
    elif method == "spectral_add":
        print("spectral_add(k_iters=%s)" % fmt(params["k_iters"]))
    elif method == "rw":
        print("rw(t=%s,k_iters=%s)" % (fmt(params["t"]), fmt(params["k_iters"])))
    else:
        sys.exit("Unknown method: %s" % method)


if __name__ == "__main__":
    main()
