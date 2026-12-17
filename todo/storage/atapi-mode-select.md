# ATAPI MODE SELECT with no data-out phase.

- Status: **CAPTURE-PENDING**
- Theme: storage

**CAPTURE-PENDING** (the Xe10's CD drive has
never been sent MODE SELECT; `docs/probes/XE10T-XE10-CD.TXT` holds only A1/00/03/28/43/47/4E
packets; its TURs end GOOD (a medium reported) and its READ(10)/READ TOC/PLAY rows time out). Now:
`src/pc9821/storage/pc9821_atapi.sv` takes
`8'h55: begin   // MODE SELECT: accepted without its parameter list (NP2kai workaround)` (line
995): CDB byte 1 bit 0 (SP) set answers ILLEGAL REQUEST / INVALID FIELD, otherwise `t_cmddone`
at once - no DRQ, no data-out phase, the list length (CDB bytes 7-8) is not read. MODE SELECT(6)
(0x15) is not decoded and falls to `default: t_sendabort;` (line 1042). The `S_DATA` state only
serves data-in (`data_in = (st == S_DATA) && status[3]`, line 637; the only write path into the
data port is the 12-byte CDB, `pkt_w4`, line 690), and the MODE SENSE pages are ROM constants
(`rom[]`, line 262; page 0x0E at `ms_pidx`, line 556), so a page 0x0E written by a host is
neither stored nor read back. Reference: NP2kai is the same: `cbus/atapicmd.c:345-348`
dispatches 0x55 only, `atapi_cmd_mode_select` (1021-1041) reads `leng` for a trace, answers
ILLEGAL REQUEST / INVALID_FIELD_IN_CDB for SP, else `cmddone(drv); /* workaround */` (the
`sendabort` branch is `#else`); 0x15 reaches `default: ... sendabort(drv)` (395-398). MODE SENSE
page 0x0E returns the constant `defval_pagecode_0e`/`chgval_pagecode_0e` (970, 987, 1156-1160);
the only use of a volume byte is commented out (`//np2cfg.davolume = drv->buf[11];`, 1169), so
NP2kai never applies page 0x0E either. MAME (`src/devices/machine/t10mmc.cpp`) enters
SCSI_PHASE_DATAOUT with the list length for MODE SELECT(6) (155-160, length = CDB byte 4) and
(10) (499-504, length = CDB bytes 7-8), and consumes the list at 1620-1655 (`t10mmc::WriteData`; block descriptor,
then pages; page 0x0E sets only the SOTC bit, and routing/volume are only logged). So both
references agree the audio page has no effect on playback; they differ on whether the command
waits for a list. Unknown: whether the Xe10's drive (the capture's model string is a Sony
CDU76E-NE; the CD-ROM firmware is the drive's, not NEC's) raises DRQ with CoD=0/IO=0 for a
non-zero list, what it answers for MODE SELECT(6) (ATAPI drives are not required to implement
it) and for PF=0 or SP=1, and whether a MODE SENSE(10) of page 0x0E reads the stored values
back. Software that depends on it: none known; NECCDD.SYS (NEC CD-ROM commands, page 0x0F via
MODE SENSE) and PATACD.SYS are not shown to send MODE SELECT, which the CD-session capture in
"Done when" settles. **Xe10 test** (extend `tools/hwprobe/xe10t/sec_storage.inc` `/CD`, whose
`atapi_cmd` (line 1478) handles data-in only: add a data-out leg; no disc needed, so it also
runs on an empty drive; run the same XE10T.COM on the core first, `tools/hwprobe/README.md`).
Per case: select bank 1 (0x432) and the device found by the section's scan, features 0,
byte-count limit 0x0018, PACKET 0xA0, wait DRQ, write the CDB as 6 words to 0x640, then record
0x644 (interrupt reason), 0x646/0x64E status, 0x648/0x64A byte count, ERROR, the ARTIC ticks to
DRQ and to completion (as the existing rows). Cases: (a) MODE SELECT(10)
`55 10 00 00 00 00 00 00 00 00` (PF=1, length 0): expect GOOD with no DRQ (the core's present
answer); (b) MODE SENSE(10) `5A 00 0E 00 00 00 00 00 18 00` to read the 24 bytes of page 0x0E as
found; (c) MODE SELECT(10) `55 10 00 00 00 00 00 00 18 00`: after the CDB, record whether DRQ
rises with 0x644 = 0x00 (data-out), the byte count, and, if it does, write 12 words (8-byte
header of zeros, then page 0x0E bytes 0E 0E 04 00 00 00 00 4B 01 FF 02 FF 00 00 00 00 with the
volume bytes changed to 80) and record the status, interrupt reason and error after the last
word; (d) MODE SENSE(10) page 0x0E again, current and changeable (CDB byte 2 = 0x0E, 0x4E): does
it read back the written volumes; (e) MODE SELECT(6) `15 10 00 00 14 00` with a 20-byte list,
same record; (f) case (c) with SP=1 (`55 11`), and PF=0 (`55 00`). Put the capture in
`docs/probes/`. Outcomes: DRQ with CoD=0/IO=0 for a non-zero list means the real drive waits for
the list, so a DATA-OUT phase (consume the words, store page 0x0E, serve it from MODE SENSE) is
the faithful answer, and (c)-(d) say whether the stored values read back; an immediate GOOD (no
DRQ) in (c) means NP2kai's completion matches the machine and this item closes with a
known-issue note; an ILLEGAL REQUEST / INVALID FIELD in (c), (e) or (f) fixes the core's answer
for that CDB, whatever the list does; an ILLEGAL REQUEST for (e) makes the core's 0x15 abort in
NP2kai's `default` arm wrong too (the real answer is a sense error, not an abort). **Done
when:** the capture above is in `docs/probes/`, and the core answers each case as the Xe10 does,
with a fail-first `tb_pc9821_atapi` case per CDB whose DRQ/IO/CoD, byte count, status and ERROR
values come from the capture rows (not from the RTL, and not NP2kai where they differ); if a
data-out phase is needed it consumes the list words written to 0x640 and, if (d) reads them
back, page 0x0E is served from the stored bytes; if the capture shows an immediate GOOD, the
limitation is recorded in `docs/user/troubleshooting.md` Known issues and this item closes.
