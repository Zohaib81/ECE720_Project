# `results/` — measurements and paper-comparison tables

| file | what | produced by |
|---|---|---|
| `collect_results.py` | generates every table below | run it: `python results/collect_results.py` |
| `paper_reproduction.md` | report/poster-ready tables: Fig 5/6 reproductions, Table 7 anchors, measured-vs-model | generated |
| `fig6_inference_ms.csv` | inference time (ms @200 MHz) per seq x NVU width | generated |
| `fig5_overhead_pct.csv` | nonlinear overhead vs NVU-2048 (%) | generated |
| `cycles_seq.csv` | measured RTL cycles per sequence length — **append a row after each e2e run** | e2e runs (sean.hua) |
| `measured_vs_model.csv` | measured vs `perf_model.predict_rtl_cycles` | generated (appears once measurements exist) |

Workflow: run the e2e (`make -C testing/e2e SEQ=16`), append `16,<cycles>` to
`cycles_seq.csv`, re-run `python results/collect_results.py`, commit the refreshed
outputs. Synthesis logs land under `results/synth/` (Week 8/9, RTL owners).
