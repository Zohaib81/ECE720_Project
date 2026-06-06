<!--
File: docs/interfaces.md
Owner: zsaghir
Purpose: valid/ready signal contract for every module boundary
Depends on: -
Integration: -
Tested by: -
Tools: -
-->

# Module Interface Contract

All module boundaries use a `valid`/`ready` handshake (see `rtl/common/handshake_if.sv`).

TODO(zsaghir): for each boundary below, list the port bundle (data width, valid, ready, addr, last).

Boundaries: MRU->MIB, MIB->MMU, MMU->MMEM, MMEM->LSU, LSU->MIB, LSU->NMEM, NMEM->MWU,
ICU->{MMU, MPC, MRU, MWU}.
