"""Fig. 1: re-identification accuracy of the six attacks under the
same-utility design (simulated networks, lambda = 30; single column).

One row per attack and one column per regime; each small panel holds one bar
per release strategy, with whiskers at +/-1 SD and a dotted line at the chance
level. Panels keep their own vertical scale, because the same attack can sit
near chance in one column and at 1 in the other. Panels whose top exceeds three times the knee use the piecewise-linear
axis of ``plot_utils.knee_axis`` (linear up to about ten times the chance
level, compressed above), so near-chance bars stay visible.

usage:
    python Simulation/plot_fig1.py [--results DIR] [--out DIR]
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

WIDTH = 3.5
STEM = "fig1"
# (unit, column title, knee): knee at about ten times the chance level.
COLUMNS = [
    ("indep_utility_d30", "(a) Independent", 0.1),
    ("corr_utility_d30", r"(b) Correlated ($\rho=0.7$)", 0.1),
]
ROW_NAME = {
    "Acc_OmnimatchLSM": "OmniMatch-\nLSM",
    "Acc_DistVec": "Distance\nVector",
    "Acc_DeAnon": "N&S\nattack",
    "Acc_RoleSim": "RoleSim++",
    "Acc_GOAT": "GOAT",
    "Acc_SeedGNN_permonly": "SeedGNN",
}


def build(columns: list[tuple[str, str, float]]):
    pu.apply_style(matplotlib)
    n_rows = len(pu.PAPER_ATTACKS)
    fig, axes = plt.subplots(n_rows, len(columns), figsize=(WIDTH, 6.2))
    summaries = {u: pu.summarise(u, pu.PAPER_ATTACKS) for u, _, _ in columns}
    rows = []
    for r, attack in enumerate(pu.PAPER_ATTACKS):
        for c, (unit, title, knee) in enumerate(columns):
            ax = axes[r][c]
            summary = summaries[unit]
            chance = pu.chance_level(unit)
            pu.grouped_bars(ax, [attack], pu.METHOD_ORDER, summary, [""],
                            elinewidth=0.4, capsize=0.6)
            ax.set_xticks([])
            pu.chance_line(ax, chance, label=False)
            peak = max(summary[m][attack]["mean"] + summary[m][attack]["sd"]
                       for m in pu.METHOD_ORDER)
            if peak > 3 * knee:
                pu.knee_axis(ax, min(peak * 1.03, 1.02), [0.5, 1.0], knee=knee)
            else:
                # Floor the top at half the knee (five times chance) so a panel
                # where every method sits near chance also looks near chance.
                ax.set_ylim(0, max(peak * 1.05, knee / 2))
                ax.yaxis.set_major_locator(MaxNLocator(nbins=3))
            ax.tick_params(axis="y", labelsize=6.5)
            if r == 0:
                ax.set_title(title, loc="left", pad=3, fontsize=8)
            if c == 0:
                ax.set_ylabel(ROW_NAME[attack], fontsize=7.5)
            for m in pu.METHOD_ORDER:
                s = summary[m][attack]
                rows.append({"unit": unit, "attack": pu.ATTACK_LABEL[attack],
                             "method": pu.METHOD_LABEL[m],
                             "mean": round(s["mean"], 6),
                             "sd": round(s["sd"], 6), "n": s["n"],
                             "chance": round(chance, 6)})
    fig.legend(handles=pu.row_major(pu.method_patches(pu.METHOD_ORDER), 4),
               loc="upper center", ncol=4, bbox_to_anchor=(0.53, 1.045),
               fontsize=7, columnspacing=1.0, handlelength=0.9,
               handletextpad=0.35, labelspacing=0.3)
    fig.supylabel("Re-identification accuracy", fontsize=7.5, x=0.02)
    fig.tight_layout(h_pad=0.5, w_pad=0.8)
    fig.align_ylabels(axes[:, 0])
    return fig, rows


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--results", default=str(HERE / "results"),
                    help="folder with the same-utility <unit>_raw.csv files (default: %(default)s)")
    ap.add_argument("--out", default=str(HERE / "figures"),
                    help="output folder (default: %(default)s)")
    args = ap.parse_args()
    pu.configure(args.results, args.out)
    print(f"building {STEM} ...")
    fig, rows = build(COLUMNS)
    for path in pu.save(fig, STEM):
        print(f"  wrote {path}")
    print(f"  wrote {pu.dump_table(rows, STEM)}")
    plt.close(fig)


if __name__ == "__main__":
    main()
