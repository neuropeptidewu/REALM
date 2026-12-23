"""Shared plotting toolkit for the figures of the paper (Figs. 1-3).

Loads the per-replicate result CSVs ``<unit>_raw.csv`` (by default the ones in
``Simulation/results/`` and ``RealData/results/``) and provides the palette,
matplotlib style and method/attack registries used by the figure scripts
``Simulation/plot_fig1.py``, ``Simulation/plot_fig2.py`` and
``RealData/plot_fig3.py``.
"""
from __future__ import annotations

import csv
import re
import statistics
from pathlib import Path

# --------------------------------------------------------------------------
# Paths
# --------------------------------------------------------------------------
# Set by configure() from the --results / --out arguments of the figure
# scripts: the folder holding the <unit>_raw.csv files, and the folder the
# figures are written to.
RESULTS_DIR: Path | None = None
OUT_DIR: Path | None = None

# Real-data units are named <dataset>_s<n_seed> (caltech_s250, caltech_s650,
# ft_s450, ft_s1200); simulated units <mode>_d<lambda> (e.g. indep_utility_d30).
REAL_SEED_UNIT = re.compile(r"^(caltech|ft)_s(\d+)$")
# Network sizes used for the chance level (see chance_level()).
N_NODES = {"caltech": 762, "ft": 1415, "sim": 750}
SIM_N_SEED = 650


def configure(results_dir, out_dir) -> None:
    """Set the input folder of the raw CSVs and the output folder."""
    global RESULTS_DIR, OUT_DIR
    RESULTS_DIR = Path(results_dir)
    OUT_DIR = Path(out_dir)

# --------------------------------------------------------------------------
# Registries
# --------------------------------------------------------------------------
# Canonical method order, used for every legend, axis and table in the paper.
METHOD_ORDER = ["none", "recon", "addDel", "rw", "kanon", "spectral_add", "realm"]

# The names used in the paper.
METHOD_LABEL = {
    "none": "Raw",
    "recon": "Recon.",
    "realm": "REALM",
    "addDel": "Add/Del",
    "rw": "RW",
    "kanon": "$k$-Deg",
    "spectral_add": "Spectral",
}

# Categorical slots. Validated on white for the grouped bars, where bars
# sit in METHOD_ORDER and the position in the group repeats the identity:
# adjacent pairs clear normal-vision OKLab dE 16.1 and protan/deutan dE 12.3.
# Not every non-adjacent pair clears the CVD gate, so scatter figures must keep
# the direct labels and marker shapes. Order is fixed and never cycled;
# ``none``/``recon`` are references and wear light neutral greys.
METHOD_COLOR = {
    "realm": "#4972be",         # blue
    "addDel": "#6dd1d0",        # teal
    "rw": "#cc7769",            # coral
    "kanon": "#cab770",         # olive gold
    "spectral_add": "#367e6c",  # deep green
    "none": "#d2d1cd",          # light grey
    "recon": "#a09e9a",         # mid grey
}

ATTACK_LABEL = {
    "Acc_OmnimatchLSM": "OmniMatch-LSM",
    "Acc_DistVec": "Distance Vector",
    "Acc_DeAnon": "N&S attack",
    "Acc_RoleSim": "RoleSim++",
    "Acc_GOAT": "GOAT",
    "Acc_SeedGNN_permonly": "SeedGNN",
    "Acc_SeedGNN_permnorm": "SeedGNN (perm+norm)",
}
ALL_ATTACKS = list(ATTACK_LABEL)
# The six attacks reported in the paper, in the order of the result tables
# (the SeedGNN normalisation variant is not reported).
PAPER_ATTACKS = ["Acc_OmnimatchLSM", "Acc_DistVec", "Acc_DeAnon",
                 "Acc_RoleSim", "Acc_GOAT", "Acc_SeedGNN_permonly"]

WS_LABEL = {
    "WS_Degree": "Degree",
    "WS_Vshape": "V-shape",
    "WS_Triangle": "Triangle",
    "WS_Eigen": "Eigenvector centrality",
    "WS_Harmonic": "Harmonic centrality",
}
ALL_WS = list(WS_LABEL)

# Chart chrome, from the reference palette.
INK = "#0b0b0b"
INK_SECONDARY = "#52514e"
INK_MUTED = "#898781"
GRIDLINE = "#e1e0d9"
AXIS = "#c3c2b7"


# --------------------------------------------------------------------------
# Data access
# --------------------------------------------------------------------------
def unit_path(unit: str) -> Path:
    """Raw CSV of one unit: ``<results>/<unit>_raw.csv``."""
    return RESULTS_DIR / f"{unit}_raw.csv"


def load_raw(unit: str) -> list[dict]:
    """Per-replicate rows of one experiment unit (7 methods x 100 reps)."""
    path = unit_path(unit)
    if not path.exists():
        raise FileNotFoundError(f"missing raw CSV for unit {unit!r}: {path}")
    with open(path, newline="", encoding="utf-8") as fh:
        return list(csv.DictReader(fh))


def _values(rows: list[dict], method: str, column: str) -> list[float]:
    out = []
    for r in rows:
        if r["method"] != method:
            continue
        raw = (r.get(column) or "").strip()
        if raw in ("", "NA", "NaN"):
            continue
        out.append(float(raw))
    return out


def summarise(unit: str, columns: list[str] | None = None) -> dict:
    """``{method: {column: {"mean","sd","se","n"}}}`` for one unit."""
    rows = load_raw(unit)
    columns = columns or (ALL_WS + ALL_ATTACKS)
    table = {}
    for method in METHOD_ORDER:
        entry = {}
        for col in columns:
            vals = _values(rows, method, col)
            if not vals:
                entry[col] = {"mean": float("nan"), "sd": float("nan"),
                              "se": float("nan"), "n": 0}
                continue
            mean = statistics.fmean(vals)
            sd = statistics.stdev(vals) if len(vals) > 1 else 0.0
            entry[col] = {"mean": mean, "sd": sd,
                          "se": sd / len(vals) ** 0.5, "n": len(vals)}
        table[method] = entry
    return table


def chance_level(unit: str) -> float:
    """1 / n_test, the accuracy of a uniformly random matching.

    Every attack is scored on the non-seed nodes only, so n_test = n - n_seed
    and follows the seed count of the run (simulated networks 750 - 650 = 100;
    Caltech 512 / 112 at 250 / 650 seeds; FT 965 / 215 at 450 / 1200).
    """
    m = REAL_SEED_UNIT.match(unit)
    if m:
        n_test = N_NODES[m.group(1)] - int(m.group(2))
    else:
        n_test = N_NODES["sim"] - SIM_N_SEED
    return 1.0 / n_test


# --------------------------------------------------------------------------
# Style
# --------------------------------------------------------------------------
WINDOWS_FONTS = Path("/mnt/c/Windows/Fonts")


def _register_times(matplotlib_module) -> None:
    """Make Times New Roman available when running under WSL."""
    from matplotlib import font_manager
    for name in ("times.ttf", "timesbd.ttf", "timesi.ttf", "timesbi.ttf"):
        path = WINDOWS_FONTS / name
        if path.exists():
            font_manager.fontManager.addfont(str(path))


def apply_style(matplotlib_module) -> None:
    """Paper-ready rcParams: serif text, embedded TrueType, recessive chrome."""
    _register_times(matplotlib_module)
    matplotlib_module.rcParams.update({
        "figure.facecolor": "white",
        "axes.facecolor": "white",
        "savefig.facecolor": "white",
        # IEEE submissions reject Type 3 fonts; 42 embeds TrueType.
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
        "font.family": "serif",
        "font.serif": ["Times New Roman", "Nimbus Roman", "DejaVu Serif"],
        # Math in a Times-compatible face, so $\rho$ and $k$ match the text.
        "mathtext.fontset": "stix",
        "font.size": 8,
        "axes.labelsize": 8,
        "axes.titlesize": 8.5,
        "legend.fontsize": 7.5,
        "xtick.labelsize": 7.5,
        "ytick.labelsize": 7.5,
        "axes.edgecolor": AXIS,
        "axes.linewidth": 0.6,
        "axes.labelcolor": INK,
        "text.color": INK,
        "xtick.color": INK_MUTED,
        "ytick.color": INK_MUTED,
        "xtick.labelcolor": INK_SECONDARY,
        "ytick.labelcolor": INK_SECONDARY,
        "xtick.major.width": 0.6,
        "ytick.major.width": 0.6,
        "xtick.major.size": 2.5,
        "ytick.major.size": 2.5,
        "grid.color": GRIDLINE,
        "grid.linewidth": 0.5,
        "legend.frameon": False,
        "lines.linewidth": 1.4,
    })


# --------------------------------------------------------------------------
# Grouped vertical bars (Figs. 1 and 2)
# --------------------------------------------------------------------------
def grouped_bars(ax, groups: list[str], methods: list[str], stats: dict,
                 group_labels: list[str] | None = None,
                 elinewidth: float = 0.5, capsize: float = 0.8) -> None:
    """One cluster per group, one bar per method, growing from zero.

    ``stats[method][group]`` holds ``{"mean", "sd"}``. Whiskers show +/-1 SD
    across replications; the part below zero is clipped by the axis.
    """
    n = len(methods)
    slot = 0.86 / n
    width = slot * 0.88
    for j, method in enumerate(methods):
        xs = [i + (j - (n - 1) / 2) * slot for i in range(len(groups))]
        means = [stats[method][g]["mean"] for g in groups]
        sds = [stats[method][g]["sd"] for g in groups]
        ax.bar(xs, means, width=width, color=METHOD_COLOR[method],
               edgecolor="white", linewidth=0.3, zorder=3)
        ax.errorbar(xs, means, yerr=sds, fmt="none", ecolor=INK_SECONDARY,
                    elinewidth=elinewidth, capsize=capsize,
                    capthick=elinewidth, zorder=4)
    ax.set_xticks(range(len(groups)))
    ax.set_xticklabels(group_labels or groups)
    ax.set_xlim(-0.5, len(groups) - 0.5)
    ax.tick_params(axis="x", length=0)
    ax.grid(True, which="major", axis="y", zorder=0)
    ax.set_axisbelow(True)
    for side in ("top", "right"):
        ax.spines[side].set_visible(False)


# Chance-level line in the attack-accuracy bar figures (Figs. 1 and 3): bold
# and pure red, darker than the RW coral so the line does not read as an RW
# bar.
CHANCE_COLOR = "#C00000"
CHANCE_LW = 1.5


def chance_line(ax, chance: float, label: bool = True) -> None:
    """Dotted reference at the chance-level accuracy, labelled at the right."""
    ax.axhline(chance, color=CHANCE_COLOR, lw=CHANCE_LW, ls=(0, (1, 1.5)),
               zorder=5)
    if not label:
        return
    ax.annotate("chance", xy=(1.0, chance), xycoords=("axes fraction", "data"),
                textcoords="offset points", xytext=(2, 0), ha="left",
                va="center", fontsize=6.5, color=CHANCE_COLOR,
                annotation_clip=False)


def knee_axis(ax, top: float, upper_ticks: list[float], knee: float = 0.1,
              share: float = 0.5) -> None:
    """Piecewise-linear accuracy axis: [0, knee] fills the lower ``share``.

    Both segments are linear, so bar lengths stay proportional within each;
    the change of slope at ``knee`` is marked by a break symbol on the axis
    and must be stated in the caption.
    """
    import numpy as np

    def forward(y):
        y = np.asarray(y, dtype=float)
        return np.where(y <= knee, y / knee * share,
                        share + (y - knee) / (1 - knee) * (1 - share))

    def inverse(v):
        v = np.asarray(v, dtype=float)
        return np.where(v <= share, v / share * knee,
                        knee + (v - share) / (1 - share) * (1 - knee))

    ax.set_yscale("function", functions=(forward, inverse))
    ax.set_ylim(0, top)
    # Upper ticks too close to the knee would print on top of its label.
    ticks = [0, knee / 2, knee] + [t for t in upper_ticks if t <= top and
                                   forward(t) - forward(knee) >= 0.08]
    ax.set_yticks(ticks)
    ax.set_yticklabels([f"{t:g}" for t in ticks])
    ax.minorticks_off()
    # Break symbol: two short parallel strokes across the y axis at the knee.
    y_frac = float(forward(knee) / forward(top))
    for off in (-0.012, 0.012):
        ax.plot([-0.018, 0.018], [y_frac + off - 0.01, y_frac + off + 0.01],
                transform=ax.transAxes, color=INK_SECONDARY, lw=0.6,
                clip_on=False, zorder=7)


def method_patches(methods: list[str], labels: dict | None = None) -> list:
    """Legend handles: one filled square per method, in the given order."""
    from matplotlib.patches import Patch
    labels = labels or {}
    return [Patch(facecolor=METHOD_COLOR[m], edgecolor="none",
                  label=labels.get(m, METHOD_LABEL[m])) for m in methods]


def row_major(handles: list, ncol: int) -> list:
    """Reorder legend handles so a multi-row legend reads left to right.

    Matplotlib fills legend columns top to bottom; this permutation makes the
    first row hold items 1..ncol, the second row the next ncol, and so on.
    """
    nrow = -(-len(handles) // ncol)
    order = []
    for c in range(ncol):
        for r in range(nrow):
            i = r * ncol + c
            if i < len(handles):
                order.append(handles[i])
    return order


def save(fig, stem: str) -> list[Path]:
    """Write ``<out>/<stem>.pdf`` (for LaTeX) and ``<out>/<stem>.png`` (for review)."""
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    written = []
    for ext, kwargs in (("pdf", {}), ("png", {"dpi": 300})):
        path = OUT_DIR / f"{stem}.{ext}"
        fig.savefig(path, bbox_inches="tight", pad_inches=0.02, **kwargs)
        written.append(path)
    return written


def dump_table(rows: list[dict], stem: str) -> Path:
    """Write the plotted numbers next to the figure, as the table view."""
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    path = OUT_DIR / f"{stem}.csv"
    with open(path, "w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)
    return path
