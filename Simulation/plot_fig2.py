"""Fig. 2: Wasserstein distances of the five network statistics under the
same-accuracy design (simulated networks, lambda = 30; single column).

One row per statistic, the independent regime on the left and the correlated regime
on the right. The two panels of a row share their vertical axis, so the
regimes compare directly; each statistic keeps its own scale because the five
distances differ by three orders of magnitude.

usage:
    python Simulation/plot_fig2.py [--results DIR] [--out DIR]
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.ticker import MaxNLocator

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "src" / "plotting"))
import plot_utils as pu  # noqa: E402

STEM = "fig2"
WIDTH = 3.5
COLS = [("indep_acc_d30", "(a) Independent"),
        ("corr_acc_d30", r"(b) Correlated ($\rho=0.7$)")]
METHODS = [m for m in pu.METHOD_ORDER if m != "none"]
AT_FLOOR = {"kanon"}
STAT_NAME = {
    "WS_Degree": "Degree",
    "WS_Vshape": "V-shape",
    "WS_Triangle": "Triangle",
    "WS_Eigen": "Eigenvector",
    "WS_Harmonic": "Harmonic",
}


def build():
    pu.apply_style(matplotlib)
    fig, axes = plt.subplots(len(pu.ALL_WS), len(COLS), figsize=(WIDTH, 5.4),
                             sharey="row")
    summaries = {unit: pu.summarise(unit, pu.ALL_WS) for unit, _ in COLS}
    rows = []
    for r, ws in enumerate(pu.ALL_WS):
        for c, (unit, title) in enumerate(COLS):
            ax = axes[r][c]
            pu.grouped_bars(ax, [ws], METHODS, summaries[unit], [""],
                            elinewidth=0.4, capsize=0.6)
            ax.set_xticks([])
            ax.yaxis.set_major_locator(MaxNLocator(nbins=3))
            ax.tick_params(axis="y", labelsize=6.5)
            if r == 0:
                ax.set_title(title, loc="left", pad=3, fontsize=8)
            if c == 0:
                ax.set_ylabel(STAT_NAME[ws], fontsize=7.5)
            for m in METHODS:
                s = summaries[unit][m][ws]
                rows.append({"unit": unit, "statistic": STAT_NAME[ws],
                             "method": pu.METHOD_LABEL[m],
                             "mean": round(s["mean"], 6),
                             "sd": round(s["sd"], 6), "n": s["n"]})
        # Both regimes share the row's axis: top = tallest whisker in the row.
        top = max(summaries[u][m][ws]["mean"] + summaries[u][m][ws]["sd"]
                  for u, _ in COLS for m in METHODS)
        axes[r][0].set_ylim(0, top * 1.05)
    labels = {m: pu.METHOD_LABEL[m] + r"$^{\dagger}$" for m in AT_FLOOR}
    fig.legend(handles=pu.row_major(pu.method_patches(METHODS, labels), 3),
               loc="upper center", ncol=3, bbox_to_anchor=(0.53, 1.055),
               fontsize=7, columnspacing=1.2, handlelength=0.9,
               handletextpad=0.35, labelspacing=0.3)
    fig.supylabel("Wasserstein distance", fontsize=7.5, x=0.02)
    fig.tight_layout(h_pad=0.5, w_pad=0.6)
    fig.align_ylabels(axes[:, 0])
    return fig, rows


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--results", default=str(HERE / "results"),
                    help="folder with the same-accuracy <unit>_raw.csv files (default: %(default)s)")
    ap.add_argument("--out", default=str(HERE / "figures"),
                    help="output folder (default: %(default)s)")
    args = ap.parse_args()
    pu.configure(args.results, args.out)
    print(f"building {STEM} ...")
    fig, rows = build()
    for path in pu.save(fig, STEM):
        print(f"  wrote {path}")
    print(f"  wrote {pu.dump_table(rows, STEM)}")


if __name__ == "__main__":
    main()
