# `0xE0000` answering nothing: a DMA write in the digital mode.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The CPU
reads are measured and modelled: in the digital (8-colour) mode `0xE0004` reads `FF` and a store
there does not read back (`docs/probes/DMAROUTE-XE10.TXT` P4, V1: `ORIG=PRE=POST=FFFFFFFF` in
the as-found mode), `0xE0000` reads `FF FF FF FF` (`docs/probes/VRAM2.TXT`), and in the
16-colour mode it is a plane
(`docs/probes/XE10Y-XE10-K3M.TXT:27`, `m16_wr=AA55FF00 m16_rb=AA55FF00`); NP2kai agrees
(`i386c/cpumem.c:585-591`, `memnc_*` installed at `0xE0000` when `VOPBIT_ANALOG` is clear;
`memnc_rd8` returns `0xff`, `memnc_wr8` does nothing, `cpumem.c:344-380`). NP2kai's DMA writes
through the same handler table (`mem/dmax86.c:32` `MEMP_WRITE8`), so a digital-mode DMA byte is
dropped there. The core does the same:
`pc9821_memory_map.sv:181` `e_plane_nc = dv[3] && dv[16] && !pegc_256 && !mode2_16color`,
instantiated for the CPU and for the DMA
(`pc9821_memory_subsystem.sv:399` `.e_plane_nc(dma_map_e_nc)` and
`:550` `.e_plane_nc(map_e_plane_nc)`); `tb_pc9821_e_plane_mode` and `tb_pc9821_dma_route` (lines
569-589) assert the drop and the `FF` read. Open: (a) no capture separates a DMA write to
`0xE0004` in the digital mode (P4's DMA run is made in the 256-colour state, where `0xE0004` is
the PEGC bank register; K3M does no DMA; `docs/probes/XAUTO2-XE10-DMAK.TXT:48` `X DMAK E0004`
is such a write, but both its views are digital-mode CPU reads, FF whatever the plane holds,
so it cannot tell a dropped write from one that reached the plane); (b) the claim that a digital-mode store, CPU or DMA,
leaves the plane RAM underneath untouched is itself unmeasured: P4's V1 can only show that the
read answers `FF`, not whether the byte went into the plane. Affected software: none known (a
program DMAing into `0xE0000` with the 8-colour mode on). **Test (Xe10):** extend
`tools/hwprobe/dmaroute/dmaroute.s` with a state `ST_C16` (`out 0x6A,0x01`, FF2 num 0, the
16-colour select; restore with `out 0x6A,0x00`, set/restore in `set_state`/`to_normal`) and a
case `D4`: `CASE nm_d4, ST_NORMAL, 0xFF, 0xFF, 4, 3, 0xE000, 0x0004` with views `ST_C16` at
`E000:0004` (V0, reads the plane), `ST_NORMAL` at `E000:0004` (V1, the digital window), then
`ST_C16` again. The per-run prefill must be written in the 16-colour state first (so the plane
holds known bytes `P`), then the state is set to normal (digital) and the transfer runs:
XFER=CPU (`rep movsb` of the sector's first 4 bytes) and XFER=DMA (the existing channel-2 FDC
READ DATA run, count 3, DA from `USING DA=`), then POST reads V0 in the 16-colour state and V1
in the digital state. Run it on the machine and on the core (same `.com`), disk in drive 0 or 1
(`RUNDMA.BAT`), `dmaroute_decode.py` extended with the D4 rows . Record per XFER: V0 POST (plane)
and V1 POST (digital read). Results: V1 `FFFFFFFF` and V0 POST == `P` for both XFER = the core's
model (store dropped, plane untouched), nothing to change; V1 `FFFFFFFF` and V0 POST == the
sector bytes for CPU and DMA = the digital store reaches the plane (item (b) is wrong for both
masters; change `e_plane_nc` to a write-through with a read of `FF`, in the CPU's and the DMA's
instance); V0 POST differs between CPU and DMA = the DMA path alone diverges (route the DMA
instance differently). V1 other than `FF` would contradict P4 and means the state was not
digital (check the `0x9A0_04/07/08/0A` FOUND line). **Done when:** the D4 section of the Xe10
capture is committed under `docs/probes/` and a `tb_pc9821_dma_route` step asserts the measured
V0/V1 for the DMA write, failing before any change the capture demands (expected bytes from the
capture, not from the RTL); if the capture equals the current model, the step still pins the
plane-untouched read-back.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- hobbyist page or inference, https://darudarudan.github.io/pc9821/pc9821.html: Found nothing on DMA writes to E0000 in the digital mode. The only related fact is in io_mem.txt 043F/1MB-system-space text: none.
