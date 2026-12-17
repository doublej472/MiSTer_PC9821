# FDC: an empty powered drive's status bytes.

- Status: **WORK**
- Theme: storage

**WORK** (ST3, (a)) / **CAPTURE-PENDING** (the
BIOS table, (c)); the RECALIBRATE answer is trade T25. With both drives powered
(`docs/probes/XE10T-XE10-FDC2A.TXT`, `-FDC2B.TXT`, `-FDC2C.TXT`, `KIT1-XE10-FDMODE.TXT`,
`-FDMODE1.TXT`) the core matches `[0x55C] = 03`, 0x94 = 44 and 0xC8/0xCC = FF. The empty drive
differs, and the core keeps the difference on purpose (`pc9821_fdc.sv` `rec_st0`, the comments
that cite this item, until the POST's own RECALIBRATE answer is known). **Machine (`XE10T /FDC2`
UNIT rows, `st3` = SENSE DRIVE STATUS after the motor on and 500 ms, `recal_st0` = RECALIBRATE's
ST0):** both empty (`FDC2B.TXT:31-32`): unit 0 `st3=18 recal_st0=68`, unit 1
`st3=59 recal_st0=69`; disk in unit 0 (`FDC2A.TXT:31-32`): unit 0 `38`/`20`, empty unit 1
`59`/`69`; disk in unit 1 (`FDC2C.TXT:31-32`): empty unit 0 `18`/`68`, unit 1 `39`/`21`. So an
empty unit answers the same with or without a disk in the other: ST3 = T0|TS|US (|WP on unit 1
only: `59` = 40|18|01, where the core gives `19`, `tb_pc9821_fdc_conform` st3_drive1), and
RECALIBRATE ends IC=01|SE|NR (`68|u`). ST3 bit meanings: NP2kai `io/fdc.c:354-384` (RDY :367, WP
:370-372); a unit with a disk and unprotected reads `38`/`39`, RDY set, WP clear. **Core now:**
`pc9821_fdc.sv` ST3
(`res0 <= drive_equipped(din[1:0]) ? (8'h08 | ... | (writeprotect[din[1:0]] ? 8'h40 ...`) takes
WP only from the mount's `writeprotect`, so an empty unit 1 reads `19`; `rec_st0` ends an
equipped empty drive `8'h28 | cur_u` (NP2kai `FDC_Recalibrate` `io/fdc.c:613-621`: SE|NR... no
IC), where the machine gives `68|u`. The 0x28-vs-0x68 choice is trade T25 (the POST's presence
test, BANK7@0x770E-0x7728, and the `DISK_EQUIP` bit it sets; the boot-model cost of 0x68), not a
contributor's call. **BIOS per-unit table:** 0x0564 + 8 x unit holds, after a cold boot with
both drives empty, `C8 E9 CA CB` as first bytes (`docs/probes/KIT2-XE10-FD0.TXT:2`): the last IC
= 1x status per unit from the IRQ11 handler (BANK7@0x7B10-0x7B58), which the POST's presence
test has already read and then clears with 0x94 <- 18 (BANK7@0x772A). Which later event leaves
SE on unit 1 only is not known. The core's run of the same kit
(`docs/probes/core/KIT2-CORE-KIT-FD0.TXT:2`: E0, E9, F2, F3) was taken on a build without the
current not-ready answers. Software that reads these bytes: none known (the POST and the BIOS's
INT 1Bh status paths only). **Capture to take (Xe10, the one open fact):** kit 2's optional
`OPTFD` step (floppy kit 1 wrote in drive 1, reset, boot the CF, type `OPTFD`;
`tools/hwprobe/xe10kit2/mkkit2.py` writes `FD1.TXT` from `XE10CFG /FD`:
`FDBDA 055C=.. 0564..0583=..`). Compare its 0x0564 table with `KIT2-XE10-FD0.TXT:2`: a changed
unit-0 or unit-1 byte says which unit's IC=1x status the POST leaves for a present disk; an
unchanged table says the bytes come from the empty-drive path only and RECALIBRATE is not the
later SE source. Also record the slave IRR and 0x55E at the earliest point software gets (the
`STATE FDC2` row already reads `irr_s=10 bda055E=00` at DOS, `FDC2B.TXT:25`; a boot-sector probe
would be the only earlier reading, not built). Then re-run the core's FD0 kit on the current
tree (`core/KIT2-CORE-KIT-FD0.TXT`) and diff against the machine's. **Done when:** (a) ST3 on an
equipped unit with no media reads the captured bytes: unit 0 `18`, unit 1 `59` (WP set for the
empty unit 1 only; with media, `38`/`39` unprotected), expected values from `FDC2B.TXT:31-32`
and `FDC2C.TXT:32`, a `tb_pc9821_fdc_conform` check that FAILS on the current `19`; (c) the
OPTFD table is committed beside `KIT2-XE10-FD0.TXT` and the core's re-run FD0 kit compared, the
differences listed here or closed. The RECALIBRATE end status (`68|u` on the machine,
`FDC2B.TXT:31-32`, against today's `28|u`) lands with the owner's T25 decision, not here.
