# Port 0x063F: bit 3 changes between two back-to-back reads.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

XE10CFG's
port dump reads every port twice, and in 6 of the 13 Xe10 CFG captures 0x063F reads 6C then
64 (`docs/probes/XE10CFG-XE10-CFG0.TXT:19` `PORT 063F=6C 64`; the rest read `6C 6C`), so bit 3 is
live or sensitive to two reads with no recovery, not a latch. The core holds a guest-writable
latch that powers up at 6C (`pc9821_iobus.sv` `config_63f <= 8'h6C;`), its one run of the same
binary read `063F=20 20` (`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-CFG0.TXT:19`), and
`tb_pc9821_system_integration` expects 6C citing R10.TXT, which has no 0x063F row. Affected:
software reading 0x063F; none known. **Xe10 test:** the current XE10CFG, on the core and the Xe10: its dump reads 0x063F eight times back to back and eight times with `io_delay` between, `/WR` writes it as found XOR FF and restores it, and `xe10cfg_decode.py` flags every port whose two reads differ.
**Done when:** the row is committed and 0x063F (bit 3 and the latch) follows it, with the
bench citing the capture.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/io_mem.txt: io_mem.txt 'I/O 063Fh' (target list includes PC-9821Xe10) = 'cache related', R/W: bit7 CPU internal cache WriteBack(1)/WriteThrough(0) (only on Pentium, WB-Enhanced DX2, Pentium OverDrive);
