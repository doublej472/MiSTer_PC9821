# FDC READ ID with no ID field: the answer's timing.

- Status: **CAPTURE-PENDING**
- Theme: storage

A READ ID on a
track with no address marks answers ST1 = 01 (MA) on the Xe10: `/FDW` SETTLE seeks to the
unformatted cylinder 10 (`todo/capture-pending/fdc-write-format.md`) and every READ ID there reads
`docs/probes/XAUTO2-XE10-FDW.TXT:58` `X FDW SETTLE i=0 seek_art=12789 rid_art=- st0=40 st1=01`
(the uPD765A's missing-address-mark code, as MAME's ID search sets it). The core answers MA
(`pc9821_fdc.sv` "READ ID answers ST1 MA") and `tb_pc9821_fdc_nd_search` asserts it
(`expect8(g_rs[1], 8'h01, {what, ": ST1 = MA"});`); READ DATA of an absent sector on a
formatted track keeps ND (`XR_R9 st1=04`). The answer's timing (two index pulses in the core)
is not captured: the SETTLE row logs `rid_art=-`. **Done when:** the fixed `/FDW` SETTLE row
(same binary on a current core first, where it should read st1=01) gives the READ ID answer's
time on the Xe10, and `tb_pc9821_fdc_nd_search` holds the core to it.
