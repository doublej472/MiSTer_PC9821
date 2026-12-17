# FDC: N = 0 ignores DTL.

- Status: **UNVERIFIED (INFERRED)**
- Theme: storage

A READ or WRITE DATA with N = 0 moves
128 bytes per sector whatever DTL (the command's last byte) says
(`pc9821_fdc.sv:388` `wire [15:0] x_secbytes = (x_n[7:3] != 5'd0) ? 16'd32768 : (16'd128 << x_n[2:0]);`),
where the uPD765A datasheet has DTL set the transfer length when N = 0 (the rest of the 128-byte
sector is read for the CRC but not transferred; not re-fetched here). NP2kai's D88 path does
the same as the core. Affected: a copy-protection check that reads a short field with N = 0;
none known. **Xe10 test:** an `/FDC2` row (a formatted scratch disk): READ DATA with
N = 0 and DTL = 0x20, 0x40, 0x80 and 0xFF on an N = 0 sector track, recording the DMA count
left and the result bytes. **Done when:** the row is committed and the transfer length follows
it, with a fail-first `tb_pc9821_fdc_read` case (expected DMA count from the row).
