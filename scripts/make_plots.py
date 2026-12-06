#!/usr/bin/env python3
"""
make_plots.py - render figures from results/results.json into docs/images/.

  ipc_comparison.png   IPC per benchmark, out-of-order vs in-order issue
  speedup.png          OoO speedup over in-order issue per benchmark
  cache_sweep.png      D-cache hit rate vs number of sets (2-way, 16 B lines)
"""
import json
import os

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IMG = os.path.join(ROOT, "docs", "images")

# Categorical palette (fixed order, validated for colour-vision deficiency)
C = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac"]
TEXT, TEXT2, GRID = "#191919", "#666666", "#e6e6e6"

plt.rcParams.update({
    "font.size": 10, "axes.edgecolor": GRID, "axes.labelcolor": TEXT2,
    "xtick.color": TEXT2, "ytick.color": TEXT2, "axes.titlecolor": TEXT,
    "axes.titlesize": 12, "axes.titleweight": "bold", "axes.titlelocation": "left",
    "axes.spines.top": False, "axes.spines.right": False, "axes.grid": True,
    "axes.axisbelow": True, "grid.color": GRID, "grid.linewidth": 0.8,
    "legend.frameon": False, "savefig.dpi": 160, "savefig.bbox": "tight",
})


def bars(ax, xs, vals, width, offset, color, label):
    b = ax.bar([x + offset for x in xs], vals, width, color=color, label=label,
               edgecolor="white", linewidth=1.5)
    return b


def main():
    with open(os.path.join(ROOT, "results", "results.json")) as f:
        res = json.load(f)
    os.makedirs(IMG, exist_ok=True)

    names = sorted(res["benchmarks"])
    ooo = [res["benchmarks"][n]["ooo"]["ipc"] for n in names]
    ino = [res["benchmarks"][n]["inorder"]["ipc"] for n in names]
    xs = list(range(len(names)))

    # ---- IPC comparison
    fig, ax = plt.subplots(figsize=(9, 3.8))
    bars(ax, xs, ooo, 0.38, -0.2, C[0], "Out-of-order issue")
    bars(ax, xs, ino, 0.38, 0.2, C[1], "In-order issue (baseline)")
    ax.set_xticks(xs, names, rotation=25, ha="right")
    ax.set_ylabel("IPC (instructions / cycle)")
    ax.set_ylim(0, max(1.0, max(ooo + ino) * 1.15))
    ax.grid(axis="x", visible=False)
    ax.set_title("Instructions per cycle by benchmark")
    ax.legend(loc="upper right", ncols=2)
    fig.savefig(os.path.join(IMG, "ipc_comparison.png"))
    plt.close(fig)

    # ---- Speedup
    sp = [o / i if i else 0 for o, i in zip(ooo, ino)]
    fig, ax = plt.subplots(figsize=(9, 3.4))
    ax.bar(xs, sp, 0.55, color=C[0], edgecolor="white", linewidth=1.5)
    ax.axhline(1.0, color=TEXT2, linewidth=1, linestyle="--")
    for x, v in zip(xs, sp):
        ax.text(x, v + 0.02, f"{v:.2f}x", ha="center", va="bottom", color=TEXT, fontsize=9)
    ax.set_xticks(xs, names, rotation=25, ha="right")
    ax.set_ylabel("Speedup (in-order cycles / OoO cycles)")
    ax.set_ylim(0, max(sp) * 1.18)
    ax.grid(axis="x", visible=False)
    ax.set_title("Out-of-order speedup over in-order issue")
    fig.savefig(os.path.join(IMG, "speedup.png"))
    plt.close(fig)

    # ---- Cache sweep
    if res.get("sweep"):
        fig, ax = plt.subplots(figsize=(7.5, 3.8))
        for k, (b, cfgs) in enumerate(sorted(res["sweep"].items())):
            pts = []
            for cfg, r in cfgs.items():
                sets = int(cfg.replace("sets", ""))
                tot = r["dc_hits"] + r["dc_misses"]
                pts.append((sets * 2 * 16, 100.0 * r["dc_hits"] / tot if tot else 0))
            pts.sort()
            ax.plot([p[0] for p in pts], [p[1] for p in pts], color=C[k % len(C)],
                    linewidth=2, marker="o", markersize=6, label=b,
                    markeredgecolor="white", markeredgewidth=1.5)
        ax.set_xscale("log", base=2)
        sizes = sorted({p for cfgs in res["sweep"].values() for p in
                        (int(c.replace("sets", "")) * 32 for c in cfgs)})
        ax.set_xticks(sizes, [f"{s} B" if s < 1024 else f"{s // 1024} KiB" for s in sizes])
        ax.set_xlabel("D-cache capacity (2-way, 16 B lines)")
        ax.set_ylabel("Hit rate (%)")
        ax.set_ylim(0, 100)
        ax.set_title("D-cache hit rate vs capacity")
        ax.legend(loc="upper left", bbox_to_anchor=(1.01, 1.0))
        fig.savefig(os.path.join(IMG, "cache_sweep.png"))
        plt.close(fig)

    print("plots written to docs/images/")


if __name__ == "__main__":
    main()
