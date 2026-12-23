"""Fig. 3: re-identification accuracy of the six attacks on the real datasets,
with two seed budgets per dataset (single column).

Same row layout as ``Simulation/plot_fig1.py`` (one row per attack, one
column per dataset), but every release strategy gets a pair of bars: the left
bar (tinted, hatched) is the smaller seed budget and the right bar (solid) the
larger one. Whiskers are +/-1 SD across the 100 replications. Each panel has
two chance lines, dotted for the smaller budget and dashed for the larger one,
since the number of evaluation nodes differs between the budgets.

Columns: Caltech (250 | 650 seeds), Foursquare-Twitter (450 | 1,200 seeds).

usage:
    python RealData/plot_fig3.py [--results DIR] [--out DIR]
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.lines import Line2D
from matplotlib.patches import Patch
from matplotlib.ticker import MaxNLocator

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "src" / "plotting"))
import plot_utils as pu  # noqa: E402

STEM = "fig3"
WIDTH = 3.5
HEIGHT = 6.6
# (low-seed unit, high-seed unit, column title, knee)
COLUMNS = [
    ("caltech_s250", "caltech_s650", "(a) Caltech", 0.02),
    ("ft_s450", "ft_s1200", "(b) Foursquare–Twitter", 0.05),
]
SEED_LEGEND = ("Fewer seeds (250 / 450)", "More seeds (650 / 1,200)")
ROW_NAME = {
    "Acc_OmnimatchLSM": "OmniMatch-\nLSM",
    "Acc_DistVec": "Distance\nVector",
    "Acc_DeAnon": "N&S\nattack",
    "Acc_RoleSim": "RoleSim++",
    "Acc_GOAT": "GOAT",
    "Acc_SeedGNN_permonly": "SeedGNN",
}
TINT = 0.55          # share of white mixed into the fewer-seed bar
LOW_HATCH = "//////"
LOW_CHANCE_LS = (0, (1, 1.5))   # dotted
HIGH_CHANCE_LS = (0, (3, 1.5))  # dashed


def tint(hex_color: str, share: float) -> str:
    rgb = [int(hex_color[i:i + 2], 16) for i in (1, 3, 5)]
    mixed = [round(c + (255 - c) * share) for c in rgb]
    return "#" + "".join(f"{c:02x}" for c in mixed)


def paired_bars(ax, attack: str, low: dict, high: dict) -> None:
    """Two bars per method: fewer seeds (left, tinted + hatched), more (right)."""
    width = 0.36
    for i, method in enumerate(pu.METHOD_ORDER):
        color = pu.METHOD_COLOR[method]
        for summary, dx, face, edge, hatch in (
                (low, -width / 2, tint(color, TINT), color, LOW_HATCH),
                (high, width / 2, color, "white", None)):
            s = summary[method][attack]
            ax.bar(i + dx, s["mean"], width=width, color=face, edgecolor=edge,
                   linewidth=0.3, hatch=hatch, zorder=3)
            ax.errorbar(i + dx, s["mean"], yerr=s["sd"], fmt="none",
                        ecolor=pu.INK_SECONDARY, elinewidth=0.4, capsize=0.6,
                        capthick=0.4, zorder=4)
    ax.set_xticks([])
    ax.set_xlim(-0.6, len(pu.METHOD_ORDER) - 0.4)
    ax.grid(True, which="major", axis="y", zorder=0)
    ax.set_axisbelow(True)
    for side in ("top", "right"):
        ax.spines[side].set_visible(False)


def build():
    pu.apply_style(matplotlib)
    matplotlib.rcParams["hatch.linewidth"] = 0.35
    n_rows = len(pu.PAPER_ATTACKS)
    fig, axes = plt.subplots(n_rows, len(COLUMNS), figsize=(WIDTH, HEIGHT))
    units = [u for lo, hi, _, _ in COLUMNS for u in (lo, hi)]
    summaries = {u: pu.summarise(u, pu.PAPER_ATTACKS) for u in units}
    chances = {u: pu.chance_level(u) for u in units}
    rows = []
    for r, attack in enumerate(pu.PAPER_ATTACKS):
        for c, (lo, hi, title, knee) in enumerate(COLUMNS):
            ax = axes[r][c]
            paired_bars(ax, attack, summaries[lo], summaries[hi])
            for unit, ls in ((lo, LOW_CHANCE_LS), (hi, HIGH_CHANCE_LS)):
                ax.axhline(chances[unit], color=pu.CHANCE_COLOR, lw=1.0,
                           ls=ls, zorder=5)
            peak = max(summaries[u][m][attack]["mean"]
                       + summaries[u][m][attack]["sd"]
                       for u in (lo, hi) for m in pu.METHOD_ORDER)
            if peak > 3 * knee:
                pu.knee_axis(ax, min(peak * 1.03, 1.02), [0.5, 1.0], knee=knee)
            else:
                ax.set_ylim(0, max(peak * 1.05, knee / 2))
                ax.yaxis.set_major_locator(MaxNLocator(nbins=3))
            ax.tick_params(axis="y", labelsize=6.5)
            if r == 0:
                ax.set_title(title, loc="left", pad=3, fontsize=8)
            if c == 0:
                ax.set_ylabel(ROW_NAME[attack], fontsize=7.5)
            for unit in (lo, hi):
                for m in pu.METHOD_ORDER:
                    s = summaries[unit][m][attack]
                    rows.append({"unit": unit,
                                 "attack": pu.ATTACK_LABEL[attack],
                                 "method": pu.METHOD_LABEL[m],
                                 "mean": round(s["mean"], 6),
                                 "sd": round(s["sd"], 6),
                                 "se": round(s["se"], 6), "n": s["n"],
                                 "chance": round(chances[unit], 6)})
    method_handles = pu.row_major(pu.method_patches(pu.METHOD_ORDER), 4)
    seed_handles = [
        Patch(facecolor=tint(pu.INK_MUTED, TINT), edgecolor=pu.INK_MUTED,
              linewidth=0.3, hatch=LOW_HATCH, label=SEED_LEGEND[0]),
        Patch(facecolor=pu.INK_MUTED, edgecolor="none", label=SEED_LEGEND[1]),
        Line2D([], [], color=pu.CHANCE_COLOR, lw=1.0, ls=LOW_CHANCE_LS,
               label="Chance, fewer seeds"),
        Line2D([], [], color=pu.CHANCE_COLOR, lw=1.0, ls=HIGH_CHANCE_LS,
               label="Chance, more seeds"),
    ]
    common = dict(loc="upper center", fontsize=7, columnspacing=1.0,
                  handlelength=1.4, handletextpad=0.35, labelspacing=0.3)
    leg = fig.legend(handles=method_handles, ncol=4,
                     bbox_to_anchor=(0.53, 1.0), **common)
    fig.add_artist(leg)
    fig.legend(handles=pu.row_major(seed_handles, 2), ncol=2,
               bbox_to_anchor=(0.53, 0.952), **common)
    fig.supylabel("Re-identification accuracy", fontsize=7.5, x=0.02)
    # Keep the top band free for the two legend blocks.
    fig.tight_layout(h_pad=0.5, w_pad=0.8, rect=(0, 0, 1, 0.905))
    fig.align_ylabels(axes[:, 0])
    return fig, rows


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--results", default=str(HERE / "results"),
                    help="folder with the real-data <unit>_raw.csv files (default: %(default)s)")
    ap.add_argument("--out", default=str(HERE / "figures"),
                    help="output folder (default: %(default)s)")
    args = ap.parse_args()
    pu.configure(args.results, args.out)
    print(f"building {STEM} ...")
    fig, rows = build()
    for path in pu.save(fig, STEM):
        print(f"  wrote {path}")
    print(f"  wrote {pu.dump_table(rows, STEM)}")
    plt.close(fig)


if __name__ == "__main__":
    main()
