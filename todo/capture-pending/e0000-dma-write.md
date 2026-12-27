# A DMA write to `0xE0000` in the digital (8-colour) mode.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

In the digital mode 0xE0000 reads FF and a CPU store does not read back (`docs/probes/DMAROUTE-XE10.TXT` P4,
V1; `docs/probes/VRAM2.TXT`); in the 16-colour mode it is a plane (`docs/probes/XE10Y-XE10-K3M.TXT:27`). The
core, like NP2kai (`i386c/cpumem.c:344-380`, `:585-591`, `mem/dmax86.c:32`), drops the store for both the CPU
and the DMA, and leaves the plane unchanged.

Two parts are unmeasured: that the byte does not reach the plane underneath, and that a DMA write behaves like
a CPU store. The existing DMA row (`X DMAK E0004`, `docs/probes/XAUTO2-XE10-DMAK.TXT:48`) was read back only
in the digital mode, where FF says nothing. Affected software: none known.

**Xe10 test** (`tools/hwprobe/dmaroute/dmaroute.s`, core first): a state `ST_C16` (`out 0x6A,01`, restored
with 00) and a case `D4`: `CASE nm_d4, ST_NORMAL, 0xFF, 0xFF, 4, 3, 0xE000, 0x0004`.

1. In the 16-colour mode, write known bytes P to E000:0004.
2. In the digital mode, transfer the sector's first 4 bytes there, once by `rep movsb` and once by channel-2
   READ DATA.
3. Read E000:0004 in the 16-colour mode (V0) and in the digital mode (V1).

V1 = FF and V0 = P: the core is right. V0 = the sector's bytes: the store reaches the plane. V0 different for
CPU and DMA: only the DMA path differs. V1 not FF: the state was not digital.

**Done when:** the D4 rows are committed and a `tb_pc9821_dma_route` step asserts V0 and V1, failing first on
any change they demand.
