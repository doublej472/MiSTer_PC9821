# GDC light-pen (LPEN) read-back: master answers FF FF FF, slave's third byte is F0.

- Status: **VERIFIED (HW)**
- Theme: probe-corrections

Machine: `docs/probes/RDBACK.TXT:171-173` (master `C0` pops `FF FF FF`, slave
`C0` pops `00 00 F0`, slave status 04 -> 01 once armed) and
`docs/probes/XAUTO2-XE10-GDCM.TXT:26-38` (`XE10L /GDCM`, `sec_gdcm.inc` `gm_lpen1`: LPEN at
ARTIC phases 0, 0x133, 0x600, 0xC00, 0x1200 ticks after the VSYNC fall and after a CSRR drained
the FIFO): slave `d=00 00 F0 FF` and master `d=FF FF FF FF` at every one of the six positions,
so the answers are constants, not beam state or a stale latch (no pen is fitted, so the LAD
value is 0). The slave's 0xF0 high nibble is the same shape as its CSRR high byte
`F0|EAD[17:16]` (`GDCCURS.CSV` raw_curd `00-00-F0-..`; RDBACK.TXT:172 `28 40 F8 01 00`); MAME's
`COMMAND_LPRD` queues `m_lad` low, mid, `m_lad >> 16` without the F0
(`src/devices/video/upd7220.cpp:1561-1568`), NP2kai answers the never-written `para[29..31]` =
00 00 00 (`io/gdc_cmd.tbl:214`, `io/gdc.c:327-337`, `gdc_reset` :1160), so neither reference
matches the machine. Core now: `pc9821_gdc2.sv:449-454` `8'hC0: begin` loads
`gdc2_snd[0..2] <= 8'h00` (third byte should be `{4'hF, 2'b00, LAD[17:16]}`, LAD = 0), and
`pc9821_crtc.sv:551-553` `8'hC0: begin` arms `gdc_snd_cnt <= 3'd3` with `gdc_snd_head` returning
8'h00 for `cur_k != 3'd4` (:352 `assign gdc_snd_head = (cur_k != 3'd4) ? 8'h00 :`), so the
master pops `00 00 00`;
`tb_pc9821_readback_gdc.sv:196-201` `LPEN 0xC0 queues para[29..31], 00 00 00 since` and
:228-238 `The slave's LPEN answers its OWN para[29..31] -` assert exactly those zeros, i.e. they
encode NP2kai, not the machine. Affected software: none known (no PC-98 title needing a light pen is
known; the BIOS does not issue
0xC0).

**The master half.** The drained rows are committed (`docs/probes/XUNI-XE10-GDCM.TXT:26-40`, the FIFO
read out before each command): the slave pops `00 00 F0 FF` with DATA READY falling after three
bytes, and the master `FF FF FF FF`, the same as its `IDLE M` row with no command at all. The
master's status bit 0 toggles on every read (`docs/probes/XAUTO2-XE10-RAST2.TXT` DRS rows), so
whether it queues three FF bytes or answers nothing cannot be told, and a guest reads FF either
way. The core's run of the same binary reads `00 00 00 FF` on both
(`docs/probes/core/XUNI-CORE-6fe99a325s10-GDCM.TXT:26-38`).
**Done when:** `pc9821_crtc.sv` master 0xC0 pops FF FF FF, then FF, and
`pc9821_gdc2.sv` slave 0xC0 pops 00 00 F0 (then FF); `tb_pc9821_readback_gdc` `lpen_byte0..2`
(master) are changed to expect 16'h00FF and `slave_lpen_byte2_slot31` to expect 16'h00F0, citing
`XUNI-XE10-GDCM.TXT:27-28` (the old tree FAILS them: it reads 00 and 00); the status
check (slave 0xA0 bit 0 set after C0, RDBACK.TXT:173) stays. A core run of `XE10L /GDCM` with
the same binary should then reproduce the six LPEN rows byte for byte. No light pen can be tested,
so LAD[17:16] stays 0.
