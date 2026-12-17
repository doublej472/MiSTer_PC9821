# FDC: READ DATA's C after RECALIBRATE.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

`pc9821_fdc.sv` keeps a track
register `treg[u]` and `lasttreg[u]` (NP2kai `fdc_lasttreg`, io/fdc.c:21): SEEK sets both to the
new cylinder (`treg[cur_u] <= cur_p1; lasttreg[cur_u] <= cur_p1`), RECALIBRATE sets only
`treg <= 0`; a READ/WRITE DATA does `if (lasttreg != treg) treg <= cmds[1]` (the command's C),
then reads on track `(treg << 1) + hd`. This is NP2kai's rule (io/fdc.c:549-550 FDC_ReadData,
:435-436 FDC_WriteData; fdd_d88.c:390 `trkseek((treg << 1) + hd)`), a Windows 9x workaround
(comment "170101 ST modified to work on Windows 9x/2000"). A uPD765A has no implied seek on READ
DATA: the head stays where SEEK/RECALIBRATE left it and the sector header is matched against the
command's C, so C != the head's cylinder ends in ND (ST0 = 0x40|hd<<2|us, ST1 = 0x04), or reads
the head's own track if the IDs there are equal to C. MAME's upd765 has the implied seek only
for enhanced controllers
(`fi.pcn == command[2] || !(fifocfg & FIF_EIS)`, upd765.cpp:1995). `tb_pc9821_fdc_seek_track` S4
(`recalibrate(0)`, `read_one(C=3)`, expects cylinder 3's data, track 6) follows NP2kai; it
passes only because S3's SEEK left `lasttreg` = 2: after a RECALIBRATE with no earlier SEEK both
are 0 and C is NOT adopted, so the rule is history-dependent. No capture covers a READ DATA
whose C differs from the head's cylinder, and `docs/probes/XE10T-XE10-FDC2*.TXT` rows only read
C0 H0. Affected software: none known (a Windows 9x floppy driver is the reason NP2kai has the
rule; a BIOS READ after RECALIBRATE passes the cylinder it just recalibrated to). **Xe10 test:**
a new `/FDC2` row `RCCSEL` (`tools/hwprobe/xe10t/sec_fdc2.inc`, next to `TC_R3`, which already
issues READ DATA by DMA channel 2 on the disk drive and decodes C/H/R; decoder `xe10t_decode.py`
FDC2 tags, README table; disk: any normal PC-98 2HD diskette, C = cylinder IDs, N = 3, 8
sectors). Sequence per trial, unit u, H0, R1, EOT 1: (a) SEEK 3, RECALIBRATE, READ DATA C=3; (b)
RECALIBRATE alone (after a reset or a SEEK 0), READ DATA C=3; (c) control: SEEK 3, READ DATA
C=3; (d) control: RECALIBRATE, READ DATA C=0. Record per trial ST0/ST1/ST2, result C H R N, the
first 16 bytes and a CRC of the DMA buffer, then a READ ID (its C = the head's cylinder).
Reading: (a) ND/0x40 with READ ID C=0 = a plain uPD765A, the core's rule is NP2kai's choice
(label S4 and the RTL comment as a compatibility choice, then decide whether a Xe10-faithful
default wins, `todo/owner-decisions/trade-rows-raised.md`-style owner call as it changes what Windows 9x sees); (a) reading
cylinder 3's data with READ ID C=3 = the Xe10 adopts C and the core is right, S4 cites the row;
(b) shows whether the machine's rule depends on history like NP2kai's. Core run of the same
binary goes in `docs/probes/core/`. **Done when:** the row's machine capture is in
`docs/probes/`, the core's run of the same binary matches it, and S4 (plus a no-prior-SEEK case)
is changed to the captured answer by a fail-first bench or its comment cites the row as the
reason NP2kai's rule is kept.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- datasheet, https://ia601607.us.archive.org/14/items/bitsavers_necdatashe79_1461697/uPD765_App_Note_Mar79.pdf: The uPD765 application note's READ DATA command format has no cylinder-move parameter;
