# FDC non-DMA mode: no per-byte interrupt and no overrun.

- Status: **UNVERIFIED (INFERRED)**
- Theme: storage

With SPECIFY's ND bit set the core moves data through the data port under RQM, with no interrupt per byte and
no overrun when the host is late; NP2kai is the same. The uPD765A data sheet has an interrupt for every byte
and OR (ST1 bit 4) when a byte is not taken in time (from memory, not checked against the text). Affected:
loaders that read the floppy by PIO under interrupts; none known.

**Xe10 test:** an `/FDC2` row `PIO`, core first: ND set, a one-sector READ DATA taken by (1) fast polling, (2)
IRQ11 with a counting handler, (3) a 100 us stall per byte. Log the interrupt count, ST0, ST1 and the bytes.

**Done when:** the row is committed and followed, with a fail-first `tb_pc9821_fdc_handoff` case.
