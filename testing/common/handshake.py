
# =====================================================================
# File:        testing/common/handshake.py
# Owner:       guneet.matharu
# Purpose:     reusable cocotb drivers for the NPE valid/ready handshake
#              (rtl/common/handshake_if.sv) used on every module boundary
# Depends on:  cocotb
# Integration: imported by integration/e2e tests driving flat handshake ports
# Tools:       cocotb
# =====================================================================
from cocotb.triggers import RisingEdge, Timer


## width helper
def _mask(handle):
    return (1 << len(handle)) -1

## push data in
class HandshakeSource:
    def __init__(self, clk, data, valid, ready):
        self.clk, self.data, self.valid, self.ready = clk, data, valid, ready
        self.valid.value = 0
    async def send(self, value):
        self.data.value = int(value) & _mask(self.data)
        self.valid.value = 1
        await RisingEdge(self.clk)
        while int(self.ready.value) != 1:
            await RisingEdge(self.clk)
        self.valid.value = 0

## pull data out
class HandshakeSink:
    def __init__(self, clk, data, valid, ready, always_ready=True):
        self.clk, self.data, self.valid, self.ready = clk, data, valid, ready
        self.ready.value =1 if always_ready else 0
    async def recv(self):
        self.ready.value = 1
        await RisingEdge(self.clk)
        while int(self.valid.value) != 1:
            await RisingEdge(self.clk)
        await Timer(1, units="ns")
        return self.data.value.signed_integer
