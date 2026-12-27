# Xe10 I/O timing: a word that crosses a dword.

- Status: **VERIFIED (HW)**
- Theme: cpu

A word access at port 4n+3 reaches the I/O bus as two requests, each priced alone, and nothing marks the
second one (`src/z486/z486_mmu_arb.sv`, `MS_IO_REQ`). The Xe10's `out dx,ax` at 0xA3 takes 499.1 ns, the
core's about 588 (`IOOW_3`, `docs/probes/XE10W-XE10-MIS2RUN1.TXT:142` and
`docs/probes/core/XE10W-CORE-8b39fce8e-s1-MISAL2.TXT:142`). The read is close: 1519.5 against about 1543
(`IOIW_3`, `:138`). Words inside a dword are priced from the capture.

**Done when:** the z486 fork tags the second request of a split access, the I/O bus prices the pair as the
machine does, and `tb_pc9821_io_class` holds the `IOOW_3` and `IOIW_3` rows.
