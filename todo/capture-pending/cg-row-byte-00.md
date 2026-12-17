# CG read with row byte 0x00.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

A two-byte CG code whose row byte (0xA3)
is 0x00 reads FONT.ROM bytes from the address the JIS formula wraps to
(`src/pc9821/video/pc9821_cg.sv:92` `ku_i  = {1'b0, lo7} - 8'h01;`, row 0 giving ku 0xFF).
NP2kai zeroes those cells of its font image (`font/font.c:145-151`) and reads them through
`io/cgrom.c:209-217`, so it returns 0x00. `docs/dev/cg.md` records kit walks of other rows (0x01,
0x09-0x10, 0x22, 0x58-0x5F), not row 0x00. Affected software: none known (a program that reads
an invalid JIS row back through 0xA9). **Xe10 test:** XE10CFG `/CG`: 0xA1 = 0x21, 0xA3 = 0x00,
read 0xA9 for lines 0-15, left and right halves; core first, then the Xe10. **Done when:** the
rows are committed, recorded in `docs/dev/cg.md`, and `pc9821_cg.sv` follows them with a fail-first
row in `tests/pc9821/tb_pc9821_cg_read_path.sv` whose expected bytes are the capture's.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- emulator/driver source, https://raw.githubusercontent.com/joncampbell123/dosbox-x/master/src/hardware/vga_pc98_cg.cpp: DOSBox-X's CG code states: 'On a PC-9821 Lt2 laptop, the character ROM doesn't seem to latch valid data beyond 0xxx5D.
