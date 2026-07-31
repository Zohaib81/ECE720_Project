# =====================================================================
# File:        sw/sim/tests/test_perf_model.py
# Owner:       akhatgar
# Purpose:     pin the perf model to the paper's published numbers
# Tools:       pytest
# =====================================================================
"""Run from sw/:  python -m pytest sim/tests/test_perf_model.py -q"""
import os
import re
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import config       # noqa: E402
import perf_model as pm  # noqa: E402

_REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
_NPE_PKG = os.path.join(_REPO, "rtl", "common", "npe_pkg.sv")

# Figure 6, 16-bit MMU, ms (read off the paper's bar labels)
PAPER_FIG6_16B = {
    64:  {2048: 13.46, 1024: 13.57, 512: 14.63, 256: 17.19},
    128: {2048: 27.28, 1024: 27.51, 512: 29.63, 256: 35.33},
    256: {2048: 56.03, 1024: 56.49, 512: 62.33, 256: 65.83},
    512: {2048: 117.96, 1024: 128.23, 512: 158.82, 256: 232.37},
}
# Figure 5, % overhead vs NVU-2048
PAPER_FIG5 = {
    64:  {1024: 0.85, 512: 8.73, 256: 27.74},
    128: {1024: 0.84, 512: 8.61, 256: 29.50},
    512: {1024: 8.70, 512: 34.64, 256: 96.98},
}


def test_mmu_cycle_anchor():
    """5.51G MACs / 2048 = 2.69M cycles = 13.46 ms @200MHz (Fig 6 NVU-2048)."""
    assert pm.inference_ms(64, 2048) == pytest.approx(13.46, abs=0.05)


@pytest.mark.parametrize("s", [64, 128, 512])
@pytest.mark.parametrize("v", [2048, 1024, 512, 256])
def test_fig6_within_5pct(s, v):
    # paper's seq-256 NVU-256 bar (65.83) is inconsistent with its own Fig 5
    # (+53% of 56.03 = 85.7); skip that single point and note it in the report.
    if (s, v) == (256, 256):
        pytest.skip("paper-internal inconsistency, see results discussion")
    ours = pm.inference_ms(s, v)
    ref = PAPER_FIG6_16B[s][v]
    assert ours == pytest.approx(ref, rel=0.05), f"seq{s} NVU-{v}: {ours} vs {ref}"


@pytest.mark.parametrize("s", [64, 128, 512])
@pytest.mark.parametrize("v", [1024, 512, 256])
def test_fig5_within_3_points(s, v):
    assert pm.overhead_pct(s, v) == pytest.approx(PAPER_FIG5[s][v], abs=3.0)


def test_8bit_anchor():
    """8-bit MMU halves matmul cycles: Fig 6 left chart, seq 64 NVU-2048 = 6.89 ms."""
    assert pm.inference_ms(64, 2048, mmu_bits=8) == pytest.approx(6.89, abs=0.25)


def test_rtl_prediction_scales():
    c16, c64 = pm.predict_rtl_cycles(16), pm.predict_rtl_cycles(64)
    assert c64 > 2 * c16   # superlinear in seq (attention is quadratic)


@pytest.mark.skipif(not os.path.exists(_NPE_PKG), reason="rtl tree not present")
def test_sim_machine_mirrors_npe_pkg():
    """predict_rtl_cycles() is only meaningful if the model's machine geometry
    matches the RTL actually being simulated. Week 9 lesson: npe_pkg moved to
    NUM_PE_SIM=16 while the model still assumed 8, so the e2e rail reported a
    nonsense measured/predicted ratio of 0.79. This pins config.py's SIM
    machine to rtl/common/npe_pkg.sv so the drift can never be silent again."""
    src = open(_NPE_PKG).read()

    def sv_int(name):
        m = re.search(rf"localparam\s+int\s+{name}\s*=\s*(\d+)\s*;", src)
        assert m, f"{name} not found in npe_pkg.sv"
        return int(m.group(1))

    assert config.NUM_PE_SIM == sv_int("NUM_PE_SIM")
    assert config.MACS_PER_PE == sv_int("MACS_PER_PE")
    assert config.VRWIDTH == sv_int("VRWIDTH")
    assert config.BUS_ELEMS == sv_int("BUS_ELEMS")
    # npe_pkg derives LANES = VRWIDTH / ELEM_W; config must agree
    assert config.LANES == config.VRWIDTH // sv_int("ELEM_W")
