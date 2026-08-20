# =====================================================================
# File:        results/make_report_figures.py
# Owner:       akhatgar
# Purpose:     generate the final-report comparison figures and LaTeX
#              tables: our results vs the reference paper (Khan et al.,
#              FPGA '21, doi 10.1145/3431920.3439477).
# Inputs:      results/fig6_inference_ms.csv      (from collect_results.py)
#              results/measured_vs_model.csv      (from collect_results.py)
#              sw/sim/perf_model.py               (imported; Table-7 anchors
#                                                  are recomputed live)
# Outputs:     results/report_figs/{fig6_reproduction, table7_throughput,
#              measured_vs_model}.{pdf,png} + tab_*.tex snippets
# Repro:       cd sw && python ../results/make_report_figures.py
#              (regenerate the CSVs first with results/collect_results.py;
#               measured rows come from testing/e2e runs -> cycles_seq.csv)
# Note:        every "paper" value below is transcribed from the reference
#              paper's published figures/tables and is marked as such.
# =====================================================================
import csv, os, sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.environ.get("NPE_REPO", os.path.dirname(HERE))
RESULTS = os.path.join(REPO, "results")
OUT = os.path.join(RESULTS, "report_figs")
sys.path.insert(0, os.path.join(REPO, "sw", "sim"))
import perf_model  # noqa: E402

# --- paper-side reference values (transcribed from Khan et al.) -------------
PAPER_TABLE7 = {"16-bit": 73.69, "8-bit": 135.14}   # inf/s, NVU-1024, seq 64
# Fig. 5 (nonlinear overhead vs NVU-2048, %), transcribed per (NVU, seq):
PAPER_FIG5 = {
    256:  {64: 27.74, 128: 29.50, 256: 53.18, 512: 96.98},
    512:  {64: 8.73,  128: 8.61,  256: 11.24, 512: 34.64},
    1024: {64: 0.85,  128: 0.84,  256: 0.82,  512: 8.70},
}

# IEEE single-column sizing
plt.rcParams.update({
    "font.size": 8, "axes.titlesize": 8.5, "axes.labelsize": 8,
    "xtick.labelsize": 7.5, "ytick.labelsize": 7.5, "legend.fontsize": 7.5,
    "axes.spines.top": False, "axes.spines.right": False,
    "axes.grid": True, "grid.color": "#d9d9d9", "grid.linewidth": 0.4,
    "figure.dpi": 200,
})
C = {"256": "#2563EB", "512": "#D97706", "1024": "#059669", "2048": "#7C3AED",
     "paper": "#9AA0A8", "ours": "#2563EB"}
MARK = {"256": "o", "512": "s", "1024": "^", "2048": "D"}


def _save(fig, name):
    os.makedirs(OUT, exist_ok=True)
    for ext in ("pdf", "png"):
        fig.savefig(os.path.join(OUT, f"{name}.{ext}"), bbox_inches="tight")
    plt.close(fig)
    print(f"wrote {OUT}/{name}.pdf/.png")


def fig6_reproduction():
    """Our model's Fig.-6 curves + the paper's Table-7-derived anchor."""
    rows = list(csv.DictReader(open(os.path.join(RESULTS, "fig6_inference_ms.csv"))))
    seqs = [int(r["seq"]) for r in rows]
    fig, ax = plt.subplots(figsize=(3.5, 2.5))
    dy = {"256": 0, "512": 0, "1024": 5, "2048": -5}   # de-collide end labels
    for w in ("256", "512", "1024", "2048"):
        ys = [float(r[f"NVU-{w}"]) for r in rows]
        ax.plot(seqs, ys, marker=MARK[w], ms=3.5, lw=1.2, color=C[w])
        ax.annotate(f"NVU-{w}", (seqs[-1], ys[-1]), xytext=(4, dy[w]),
                    textcoords="offset points", fontsize=7, color="#333",
                    va="center")
    # paper anchor: Table 7 gives 73.69 inf/s at seq 64, 16-bit, NVU-1024
    ax.plot([64], [1000.0 / PAPER_TABLE7["16-bit"]], marker="*", ms=9,
            color="black", ls="none", zorder=5)
    ax.annotate("paper anchor\n(Table 7, NVU-1024)", (64, 1000/73.69),
                xytext=(10, 10), textcoords="offset points", fontsize=6.5,
                arrowprops=dict(arrowstyle="-", lw=0.5, color="#666"))
    ax.set_xscale("log", base=2); ax.set_yscale("log")
    ax.set_xticks(seqs); ax.set_xticklabels(seqs)
    ax.set_yticks([15, 30, 60, 120, 240]); ax.set_yticklabels([15, 30, 60, 120, 240])
    ax.set_xlabel("sequence length"); ax.set_ylabel("inference time (ms @ 200 MHz)")
    ax.set_title("Reproduction of the paper's Fig. 6 (16-bit MMU) — our model")
    ax.set_xlim(seqs[0] * 0.9, seqs[-1] * 1.9)
    _save(fig, "fig6_reproduction")


def table7_throughput():
    """Throughput anchors: our model (recomputed live) vs the paper."""
    ours = {"16-bit": 1000.0 / perf_model.inference_ms(64, 1024, mmu_bits=16),
            "8-bit":  1000.0 / perf_model.inference_ms(64, 1024, mmu_bits=8)}
    labels = ["16-bit", "8-bit"]
    x = range(len(labels)); wds = 0.34
    fig, ax = plt.subplots(figsize=(3.0, 2.3))
    bp = ax.bar([i - wds/2 for i in x], [PAPER_TABLE7[l] for l in labels],
                wds, color=C["paper"], label="paper (Table 7)")
    bo = ax.bar([i + wds/2 for i in x], [ours[l] for l in labels],
                wds, color=C["ours"], label="our model")
    for bars in (bp, bo):
        for b in bars:
            ax.annotate(f"{b.get_height():.1f}", (b.get_x() + b.get_width()/2,
                        b.get_height()), xytext=(0, 2), ha="center",
                        textcoords="offset points", fontsize=7)
    ax.set_xticks(list(x)); ax.set_xticklabels(labels)
    ax.set_ylabel("throughput (inferences/s)")
    ax.set_title("BERT-Base, seq 64, NVU-1024")
    ax.legend(frameon=False); ax.set_ylim(0, 160)
    _save(fig, "table7_throughput")
    return ours


def measured_vs_model():
    """Measured RTL cycles vs analytical prediction (16 PEs, 32 lanes)."""
    rows = list(csv.DictReader(open(os.path.join(RESULTS, "measured_vs_model.csv"))))
    labels = [f"seq {r['seq']}" for r in rows]
    meas = [int(r["measured_cycles"]) / 1e6 for r in rows]
    pred = [int(r["predicted_cycles"]) / 1e6 for r in rows]
    x = range(len(rows)); wds = 0.34
    fig, ax = plt.subplots(figsize=(3.0, 2.3))
    ax.bar([i - wds/2 for i in x], pred, wds, color=C["paper"], label="model (predicted)")
    ax.bar([i + wds/2 for i in x], meas, wds, color=C["ours"], label="RTL (measured)")
    for i, r in enumerate(rows):
        ax.annotate(f"ratio {float(r['ratio']):.2f}",
                    (i, max(meas[i], pred[i])), xytext=(0, 4), ha="center",
                    textcoords="offset points", fontsize=7, fontweight="bold")
    ax.set_xticks(list(x)); ax.set_xticklabels(labels)
    ax.set_ylabel("cycles (millions)")
    ax.set_title("Measured vs predicted encoder cycles")
    ax.legend(frameon=False, loc="upper left")
    ax.set_ylim(0, max(meas) * 1.25)
    _save(fig, "measured_vs_model")


def latex_tables(ours_t7):
    """Paste-ready LaTeX for the report."""
    os.makedirs(OUT, exist_ok=True)
    def w(name, s):
        open(os.path.join(OUT, name), "w").write(s)
        print(f"wrote {OUT}/{name}")
    rows = list(csv.DictReader(open(os.path.join(RESULTS, "measured_vs_model.csv"))))
    body = "\n".join(f"{r['seq']} & {int(r['measured_cycles']):,} & "
                     f"{int(r['predicted_cycles']):,} & {float(r['ratio']):.2f} \\\\"
                     for r in rows).replace(",", "{,}")
    w("tab_measured_vs_model.tex",
      "\\begin{tabular}{@{}rrrr@{}}\\toprule\n"
      "seq & measured & predicted & ratio \\\\\\midrule\n" + body +
      "\n\\bottomrule\\end{tabular}\n")
    w("tab_table7.tex",
      "\\begin{tabular}{@{}lrr@{}}\\toprule\n"
      "config (NVU-1024, seq 64) & our model & paper \\\\\\midrule\n"
      f"16-bit MMU (inf/s) & {ours_t7['16-bit']:.2f} & {PAPER_TABLE7['16-bit']:.2f} \\\\\n"
      f"8-bit MMU (inf/s) & {ours_t7['8-bit']:.2f} & {PAPER_TABLE7['8-bit']:.2f} \\\\\n"
      "\\bottomrule\\end{tabular}\n")
    fig5 = list(csv.DictReader(open(os.path.join(RESULTS, "fig5_overhead_pct.csv"))))
    lines = []
    for r in fig5:
        s = int(r["seq"])
        cells = " & ".join(f"{PAPER_FIG5[w][s]:.2f} / {float(r[f'NVU-{w}']):.2f}"
                           for w in (256, 512, 1024))
        lines.append(f"{s} & {cells} \\\\")
    w("tab_fig5.tex",
      "% paper / our model, nonlinear overhead vs NVU-2048 (%)\n"
      "\\begin{tabular}{@{}rlll@{}}\\toprule\n"
      "seq & NVU-256 & NVU-512 & NVU-1024 \\\\\\midrule\n" +
      "\n".join(lines) + "\n\\bottomrule\\end{tabular}\n")


if __name__ == "__main__":
    fig6_reproduction()
    ours = table7_throughput()
    measured_vs_model()
    latex_tables(ours)
