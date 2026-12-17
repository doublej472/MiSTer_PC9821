# TXTMODE residuals: CSRR's last two bytes, BDA 0x0716, a CRTC write mid-picture.

- Status: **CAPTURE-PENDING**
- Theme: video

The text pitch, the geometry states and the SUR/SDR scroll match the
machine (`docs/probes/KIT2-XE10-TXTMODE.TXT`, `tb_pc9821_text_modes` P1-P6). Three residuals.
(a) CSRR (0xE0) on the text GDC. Machine: `CSRR 00 00 00 FF FF` at every step
(`KIT2-XE10-TXTMODE.TXT:8`), `d=75 03 00 FF FF` with eight status/data pairs
(`XAUTO2-XE10-RAST2.TXT` `CSRR_RAW`), `d=74 03 00 FF FF` (`XAUTO2-XE10-GDCM.TXT:58`). The core answers
the same: `gdc_snd_head` in `pc9821_crtc.sv` returns a constant `8'hFF` for queue positions 3 and 4
(`tb_pc9821_readback_gdc` `csrr_byte3_ff`/`csrr_byte4_ff`; NP2kai answers 0 there,
`io/gdc.c:327-337`; the committed core captures, which read 00, are of builds before that). Open:
whether those bytes are a register a guest can write. The uPD7220's CURD answer is {EAD[7:0], EAD[15:8],
EAD[17:16], MASK[7:0], MASK[15:8]}: MAME `COMMAND_CURD` queues `m_mask & 0xff` and `m_mask >> 8`
as bytes 4 and 5 (`upd7220.cpp` `case COMMAND_CURD`, about line 1548-1556), CURS with a 4th
parameter sets `m_mask = 1 << (m_pr[3] >> 4)` (about 1378) and MASK loads it (about 1455); MAME
resets it to 0 and its comment says "should be 0xffff". The graphics GDC already follows this
(`pc9821_gdc2.sv` `gdc2_snd[3]/[4] <= gdc2_mask`; machine `GDCCURS.CSV` raw_curd
`00-00-F0-01-00`, `docs/probes/RDBACK.TXT:172` `28 40 F8 01 00`). So FF FF is most likely the
text GDC's MASK register as the BIOS (or reset) left it. Unknown: whether it is the reset value
or a BIOS MASK write, and whether CURS dAD and MASK act on the text GDC as on the graphics one.
Affects software that reads the text GDC cursor back with CSRR and tests bytes 4-5: none known.
The queue's length (five bytes, or three and then the empty FIFO's FF) reads the same either way
while the bytes are FF, and the machine's 0x60 bit 0 toggles on every read (`XAUTO2-XE10-RAST2.TXT`'s
DRS rows), so DATA READY cannot tell them apart; only the MASK rows below can.
(b) BIOS work byte 0x0716: the dump `0000:0710-071F` (`BDA` line, `KIT2-XE10-TXTMODE.TXT:6`)
reads `00 01 17 01 E1 00 82 ...` on the machine, 00 at 0x0716 on the core
(`core/KIT2-CORE-TXTMODE.TXT:6`). A scan of the Xe10 BIOS image (pack bytes 0-0x17FFF,
E8000-FFFFF) finds no store with the absolute operand 0x0716 (only `push ss; pop es` bytes and
loads), so the byte is written by an indexed or block store, by DOS, or by a driver the
machine's disk loads and the core's did not: not established. Unknown which; the unknown is
whether the two runs booted the same disk. (c) A CRTC 0x70-0x7A write landing mid-picture: the
core reads the registers live (`pc9821_crtc.sv`, comment "NP2kai samples the registers once per
frame, this reads them live"), NP2kai `maketext()` once per frame. No capture exists of the
machine's behaviour; no software known to write them mid-frame. **Xe10 test.** Add a `MASK`
section to `tools/hwprobe/xe10t/sec_gdcm.inc` (K37 already does CSRR then CSRW as found,
`gm_csrr`), same binary on core then machine, restoring the text GDC at the end: (1) CSRR as
found; (2) `4A 00 00` (MASK), CSRR; (3) `4A 55 AA`, CSRR; (4) `49 00 00 50` (CSRW with dAD 5),
CSRR; (5) `49 00 00` (no 4th byte), CSRR; (6) after the GDC RESET path the kit already has
(SYNC) CSRR again; (7) restore `4A FF FF` and the as-found CSRW. Record the five bytes each.
Meaning: (2)/(3) track the written value and (4) reads `20 00` => the text GDC has the 7220 MASK
register as the graphics GDC models it; add `mask` to `pc9821_crtc.sv`, reset value FFFF if (6)
returns FF FF, and queue it in `gdc_snd_head`. Bytes 4-5 stay FF FF whatever is written => a
constant (open-bus or unimplemented in the text GDC): the core's constant is final. For 0x0716 also
dump `0000:0700-07FF` at three points: straight after the BIOS
reaches its boot menu/DOS prompt, after TXTMODE's first step, and at exit, on both sides with
the same disk; the first byte that differs and the step it appears at say whether the BIOS (a
hardware read it stores) or DOS writes it. Then the BIOS path is found by disassembling the ROM
around the hardware read. **Done when:** (a) the
MASK rows above are in `docs/probes/` and, if they track the written value, `pc9821_crtc.sv` has the
register with a fail-first row in `tb_pc9821_readback_gdc` taken from the capture; (b) the
writer of 0x0716 is identified and the core's byte matches the machine's (or the difference is
shown to be the disk); (c) either closed as not needed or captured. A core run
also records the picture of the SSL 0-12 steps (`core/KIT2-CORE-TXTMODE.TXT` is the log).
