# FDC: N = 0 ignores DTL.

- Status: **UNVERIFIED (INFERRED)**
- Theme: storage

With N = 0 the core and NP2kai's D88 path move 128 bytes a sector whatever DTL says. The uPD765A data sheet
has DTL set the transfer length (from memory, not checked against the text); the rest of the sector is read
for the CRC only. Affected: a copy protection that reads a short field; none known.

**Xe10 test:** an `/FDC2` row, core first, on a scratch disk with an N = 0 track: READ DATA with DTL = 20, 40,
80 and FF, logging the DMA count left and the result bytes.

**Done when:** the row is committed and followed, with a fail-first `tb_pc9821_fdc_read` case.
