# A DMA byte behind a posted PEGC store.

- Status: **WORK**
- Theme: memory

A uPD71071 byte takes the CPU's route for
its address (`tb_pc9821_dma_route`; the machine agrees in every measured window,
`docs/probes/DMAROUTE-XE10.TXT`), but the two are not ordered against a CPU packed/aperture
store still held in `pc9821_pegc_storebuf`. *Now:* a CPU PEGC store
(`map_peg_route = peg_window || map_pegc_packed`, a write of burst count 0 or 1) is posted and
held up to `HOLD_CYCLES = SYS_CLOCK_HZ / 1_000_000` clk_sys (1 us) for combining; only a CPU
non-postable PEGC access waits for it
(`peg_stall = in_peg_route && !postable && (count != 4'd0)`, `pc9821_pegc_storebuf.sv`). A DMA
byte never consults the buffer. In `pc9821_memory_subsystem.sv` a DMA byte in a PEGC packed bank
or aperture is class "backend" (`dma_valid_be`, the `dma_map` instance's `.pegc_packed()` output
is left open), so it owns the backend at once
(`owner_fresh = ... dma_valid_be ? OWN_DMA : OWN_MAP`) and goes to SDRAM at `dma_be_addr` with
`mem_valid = dma_valid_be && (dma_write || !rt_full)`, while the buffer's entries drain only
when the map owns the backend, and its `.busy()` is unconnected. Two orderings follow: (a) a DMA
write to a dword with a buffered CPU store lands first and the older CPU store then drains over
it (lost DMA byte, or the CPU's bytes win); (b) a DMA read of that dword returns the SDRAM value
from before the CPU's store. *Correct:* program order, a DMA byte after a CPU store sees it and
overwrites it. NP2kai has no posting: `mem/dmax86.c:32` (`MEMP_WRITE8(ch->adrs.d, ...)`) and
`:36` (`MEMP_READ8`) go synchronously through the CPU's handler table, so the last writer in
issue order wins. What the Xe10 does for a DMA byte arriving within about 1 us of a CPU store to
the same PEGC dword is NOT measured: `docs/probes/DMAROUTE-XE10.TXT` programs the DMAC and the
FDC command, whose first byte comes ms later, so it never tests the window.
The PEGC store times alone are captured (`docs/probes/XE10W-XE10-MIS2RUN1.TXT`, PKW rows). The core's rule
is the program-order one. *Affected:* none known (no guest DMAs into a PEGC window; the FDC byte
period is about 16 us, far beyond the 1 us hold, so a transfer into packed VRAM would meet this
only on its first byte after a CPU store to the same dword). Low priority; taken up when a title
is found, or as bench-only hardening. *Fix options:* (1) hold a DMA byte whose route is PEGC
packed (add the `dma_map` `.pegc_packed` and `dma_peg_window && pegc_vram_en` to `dma_cls`, as
`dma_cls_live` does for the other classes) until the buffer's `busy` is low: simple, area is a
flag and a gate, costs the DMA byte at most the 1 us hold, and only when a store is pending. (2)
Stall only on a dword match against the entries (`ent_addr` compare as `match_hit` does for the
CPU's combine): no delay for unrelated bytes, more logic. Both add DMA-byte latency in a window
that exists only behind a posted store, so per `docs/dev/policies.md` the choice is the
maintainer's: raise it as a `docs/dev/trade-candidates.md` row (T21's neighbour) before
implementing; the DMA byte path already runs inside T89's multi-cycle `dma_cls` load, so the
flag must be a registered `dma_cls` bit. **Done when:** a new battery bench (or a
`tb_pc9821_dma_route` case) drives, in 256-colour packed mode, a CPU dword store of AABBCCDD to
a packed-bank dword at 0xA8000, then within the hold window (before `HOLD_CYCLES`) a DMA byte
write of 0x11 to byte 1 of the same dword, waits for the buffer to drain, and reads the dword
back: expected AABB11DD (DMA after CPU, NP2kai `mem/dmax86.c:32` issue order), not AABBCCDD; and
a DMA byte read of the same dword issued in the window returns the CPU's byte (CC), not the
earlier SDRAM value. It FAILS on the current RTL (the DMA byte is overwritten by the drain; the
read is stale) and PASSES with the fix; a buffer-empty control (DMA after the hold) is
unchanged; `tb_pc9821_pegc_storebuf_equiv` stays identical (the buffer module is untouched in
option 1); `tb_pc9821_dma_route`'s all-window results and the boot and real-controller goldens
are unchanged.
