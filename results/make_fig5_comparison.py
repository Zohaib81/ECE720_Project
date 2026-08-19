#!/usr/bin/env python3
# =====================================================================
# File:        results/make_fig5_comparison.py
# Owner:       guneet.matharu
# Purpose:     poster figure — our analytical model's nonlinear-overhead
#              reproduction plotted against the paper's Figure 5 bar values
# Depends on:  sw/sim/perf_model.py, matplotlib
# Integration: python3 results/make_fig5_comparison.py  -> fig5_comparison.svg
# Tools:       python3 + matplotlib (no simulator)
# =====================================================================
"""
Our values are pulled from perf_model at run time, never hardcoded, so the
figure regenerates correctly if the model changes. Paper values are read off
the Figure 5 bar labels in Khan et al., FPGA '21 (arXiv:2104.06535) and are
the only hardcoded numbers here.

Output is SVG with editable text (fonttype 'none'), so whoever assembles the
poster can restyle fonts and colours in Illustrator/Inkscape without
regenerating.
"""
import os
import sys

import matplotlib
matplotlib.use("Agg")
matplotlib.rcParams["svg.fonttype"] = "none"      # keep text as text
import matplotlib.pyplot as plt                    # noqa: E402
import numpy as np                                 # noqa: E402

_HERE = os.path.dirname(os.path.abspath(__file__))
_REPO = os.path.abspath(os.path.join(_HERE, ".."))
sys.path.insert(0, os.path.join(_REPO, "sw", "sim"))
import perf_model as pm                            # noqa: E402

OUT = os.path.join(_HERE, "fig5_comparison.svg")

SEQS = (64, 128, 256, 512)
WIDTHS = (1024, 512, 256)

# Khan et al., FPGA '21, Figure 5 bar labels. The only hardcoded values here.
PAPER = {
    1024: {64: 0.85, 128: 0.84, 256: 0.82, 512: 8.70},
    512:  {64: 8.73, 128: 8.61, 256: 11.24, 512: 34.64},
    256:  {64: 27.74, 128: 29.50, 256: 53.18, 512: 96.98},
}

C_PAPER, C_OURS = "#9db4c8", "#1f4e79"


def main():
    ours = pm.reproduce_fig5()

    labels, p_vals, o_vals = [], [], []
    for w in WIDTHS:
        for s in SEQS:
            labels.append(f"{s}")
            p_vals.append(PAPER[w][s])
            o_vals.append(ours[s][w])

    x = np.arange(len(labels))
    bw = 0.38

    fig, ax = plt.subplots(figsize=(11.5, 5.2))
    ax.bar(x - bw/2, p_vals, bw, label="Paper (Fig. 5)", color=C_PAPER,
           edgecolor="#5b7c99", linewidth=0.6)
    ax.bar(x + bw/2, o_vals, bw, label="Our model", color=C_OURS)

    # Two decimals, matching the paper's own bar labels. Do not round to 1dp:
    # at NVU-1024 the pair is 0.85 vs 0.63, which reads as rounding noise at
    # one decimal and hides a 26% relative difference.
    for xi, (p, o) in enumerate(zip(p_vals, o_vals)):
        ax.text(xi - bw/2, p + 1.5, f"{p:.2f}", ha="center", va="bottom",
                fontsize=8, color="#3d4d5c", rotation=90)
        ax.text(xi + bw/2, o + 1.5, f"{o:.2f}", ha="center", va="bottom",
                fontsize=8, color="#14293f", rotation=90, fontweight="bold")

    ax.set_xticks(x)
    ax.set_xticklabels(labels, fontsize=11)
    ax.set_xlabel("Sequence length, grouped by NVU width", fontsize=12,
                  labelpad=26)
    ax.set_ylabel("Nonlinear overhead vs NVU-2048 (%)", fontsize=12)
    ax.set_ylim(0, 118)

    # group dividers and labels beneath the axis
    for i, w in enumerate(WIDTHS):
        centre = i * len(SEQS) + (len(SEQS) - 1) / 2
        ax.text(centre, -13, f"NVU-{w}", ha="center", va="top", fontsize=12,
                fontweight="bold", color="#14293f")
        if i:
            ax.axvline(i * len(SEQS) - 0.5, color="#d4dce4", linewidth=1)

    ax.legend(frameon=False, fontsize=11, loc="upper left")
    ax.spines[["top", "right"]].set_visible(False)
    ax.grid(axis="y", color="#e8edf2", linewidth=0.8)
    ax.set_axisbelow(True)

    # Caption is set on TWO lines. A single line of this length runs past the
    # figure width and is clipped when placed on the poster; matplotlib does
    # not wrap fig.text, it just draws off the canvas.
    deltas = [o - p for o, p in zip(o_vals, p_vals)]
    fig.text(0.012, 0.052,
             f"Our analytical model vs the paper's reported overhead. "
             f"Mean deviation {np.mean(deltas):+.2f} pp, "
             f"worst {max(deltas, key=abs):+.2f} pp.",
             fontsize=9.5, color="#3d4d5c")
    fig.text(0.012, 0.012,
             "A systematic low bias, not scatter. The model reproduces the "
             "paper's mechanism. Model output, not RTL measurement.",
             fontsize=9.5, color="#3d4d5c")

    fig.tight_layout(rect=[0, 0.095, 1, 1])
    fig.savefig(OUT, format="svg", bbox_inches="tight")
    print(f"[written] {os.path.relpath(OUT, _REPO)}")
    print(f"mean delta {np.mean(deltas):+.2f} pp, "
          f"worst {max(deltas, key=abs):+.2f} pp")
    for w in WIDTHS:
        d = [ours[s][w] - PAPER[w][s] for s in SEQS]
        print(f"  NVU-{w:<5} deltas: " + "  ".join(f"{v:+.2f}" for v in d))


if __name__ == "__main__":
    main()
