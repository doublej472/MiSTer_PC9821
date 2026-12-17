# FDC SCAN EQUAL, SCAN LOW OR EQUAL, SCAN HIGH OR EQUAL (0x11, 0x19, 0x1D).

- Status: **WORK**
- Theme: storage

`src/pc9821/storage/pc9821_fdc.sv`'s
`cmd_params` (:210-225 `function automatic [3:0] cmd_params(input [4:0]`) lists 0x02, 0x03,
0x04, 0x05, 0x06, 0x07, 0x09, 0x0A, 0x0C, 0x0D, 0x0F and ends `default: cmd_params = 4'd0;`, so
the three opcodes are answered at once as invalid (0x80) and the eight parameter bytes a program
sends next are decoded as commands: the controller desyncs. NP2kai's
`FDCCMD_TABLE` (`io/fdc.c:30-32`, entries 0x11, 0x19, 0x1D = 8) takes the eight bytes, so its
protocol stays in step; its shipped build (no `SUPPORT_KAI_IMAGES`) then dispatches
`FDC_Invalid` (`io/fdc.c:886-908`, "// FDC_ScanEqual") and answers invalid after the parameters;
the `SUPPORT_KAI_IMAGES` build latches CHRN/EOT/GPL/STP in `FDC_ScanEqual` (`io/fdc.c:864-876`)
and never completes. MAME takes nine command bytes (`upd765.cpp:1506-1512`, `command_pos == 9`),
calls `scan_start` (:1938, defined at :1581), reads the sector, and per byte
(`SCAN_SECTOR_DATA_BYTE`, :1191-1217) compares the host byte with the disk byte: ST2 SH (0x08)
when all equal, SN (0x04) when not; low (0x19) clears SN when host < disk, high (0x1D) when host
> disk; STP is not honoured (TODO in the source). The command is not a data transfer to the
host: the host supplies the bytes by DMA. `tb_pc9821_fdc_conform` prints the three as WAIVED
(`ref_unimplemented`, :144-152; `waive_dispatch`); no Known issue lists them. The same
decode answers every other unknown opcode with 0x80 at once; NP2kai and MAME's PC-98 model
agree on that, but which FDC class the Xe10 carries (a uPD765A, or a 72065-class part with
more valid opcodes) is not captured: an opcode map row (`OPMAP`: each undefined opcode
sent with a SENSE INTERRUPT STATUS after it, the result bytes recorded) settles both the SCAN
parameters and the invalid set. Software: none
known (disk utilities and copy-protection checks are the likely users). Unknown: the real Xe10's
answer (no probe measures SCAN; the datasheet text was not consulted). **Done when:** (1)
`cmd_params` returns 8 for 0x11/0x19/0x1D, and `tb_pc9821_fdc_conform`'s WAIVED dispatch rows
for the three become `check_dispatch` asserts (expected 8 parameters from
`FDCCMD_TABLE`, `io/fdc.c:30-32`), fail-first on the current `default` arm; the result after the
eight bytes follows NP2kai's shipped build (invalid, 0x80) for an empty drive, with a following
command (e.g. SENSE INTERRUPT STATUS) decoding in step, asserted in the same bench. (2) The
compare and result phase on a mounted medium either follow MAME (`upd765.cpp:1191-1217` for
SH/SN in ST2, with a bench whose disk bytes and host bytes give the three expected ST2 values:
equal SH, unequal SN, and the low/high sense) or are listed under Known issues in
`docs/user/troubleshooting.md` beside the other floppy limits; with no known software, the Known
issue is the cheaper close and the owner picks.
