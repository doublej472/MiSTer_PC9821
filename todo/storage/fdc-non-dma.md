# FDC non-DMA mode: no per-byte interrupt and no overrun.

- Status: **UNVERIFIED (INFERRED)**
- Theme: storage

With
SPECIFY's ND bit set the core moves data through the data port with RQM, but raises no
interrupt per byte and never ends a transfer with an overrun when the host is late; the
uPD765A in non-DMA mode interrupts for every byte and sets OR (ST1 bit 4) when a byte is not
taken in time (datasheet, not re-fetched here); NP2kai polls without either. Affected: a
program that reads the floppy by PIO under interrupts (some copy-protection loaders); none
known. **Xe10 test:** an `/FDC2` `PIO` row: SPECIFY with ND set, a one-sector READ DATA
taken (1) by polling RQM fast, (2) by IRQ11 with a counting handler, (3) with a deliberate 100 us
stall per byte, recording the interrupt count, ST0/ST1 and the bytes. **Done when:** the row is
committed and the PIO path follows it, with a fail-first `tb_pc9821_fdc_handoff` case (expected
interrupt count and the overrun result from the row).
