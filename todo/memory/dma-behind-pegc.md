# A DMA byte behind a posted PEGC store.

- Status: **WORK**
- Theme: memory

**Settled by the Xe10-matching policy (ce67148b3): option 2.** The reordering comes from the core's own 1 us
hold: no capture shows the Xe10 doing it, and NP2kai keeps issue order. Option 1 would
make every DMA byte behind a pending store up to 1 us slower than the Xe10. Option 2 waits only when the byte's
dword has a pending store, which is the case that would otherwise be wrong. Its area is not priced: if it costs
more than a few tens of ALMs, it goes back to the owner as an area trade.

A CPU store to the PEGC packed bank or aperture is held up to 1 us for combining (`HOLD_CYCLES`,
`pc9821_pegc_storebuf.sv`). A DMA byte to the same dword does not consult that buffer. So a DMA write lands
first and the older CPU store then overwrites it, and a DMA read returns the value from before the CPU's
store.

NP2kai has no posting: the last writer in issue order wins (`mem/dmax86.c:32`, `:36`). What the Xe10 does
within 1 us is not measured; in `docs/probes/DMAROUTE-XE10.TXT` the first DMA byte comes milliseconds later.
Affected: none known. The FDC byte period is about 16 us, so only the first byte of a transfer could meet it.
Low priority.

**Options**, both a latency trade for the maintainer (`docs/dev/trade-candidates.md`):

1. Hold a DMA byte routed to PEGC packed memory until the buffer is empty. A flag and a gate, at most 1 us,
   only behind a pending store. The flag must be a registered `dma_cls` bit (T89).
2. Hold only on a dword match with the entries. No delay for other bytes, more logic.

**Done when:** the trade is decided, and a bench in 256-colour packed mode stores AABBCCDD at 0xA8000, writes
a DMA byte 11 to byte 1 inside the hold, and reads AABB11DD; a DMA read in the window returns the CPU's byte;
both fail on the present core; and `tb_pc9821_dma_route` and the goldens are unchanged.
