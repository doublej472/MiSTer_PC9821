# FDC: an empty powered drive's status bytes.

- Status: **WORK**
- Theme: storage

Xe10, `XE10T /FDC2` UNIT rows (`docs/probes/XE10T-XE10-FDC2A.TXT`, `docs/probes/XE10T-XE10-FDC2B.TXT`,
`docs/probes/XE10T-XE10-FDC2C.TXT`, lines 31-32):

| unit | ST3, empty | ST3, with a disk | RECALIBRATE ST0, empty | with a disk |
|---|---|---|---|---|
| 0 | 18 | 38 | 68 | 20 |
| 1 | 59 | 39 | 69 | 21 |

The other drive's state makes no difference.

- **(a) ST3.** The core follows the table (`tb_pc9821_fdc_conform`).
- **(b) RECALIBRATE on an empty drive** ends 28|u on the core, as NP2kai (`io/fdc.c:613-621`), and 68|u on the
  machine. That is trade T25: the POST's presence test (BANK7@0x770E-0x7728) may then slow the boot.
- **(c) The BIOS table at 0x0564 + 8 x unit** holds `C8 E9 CA CB` after a cold boot with both drives empty
  (`docs/probes/KIT2-XE10-FD0.TXT:2`). What leaves SE on unit 1 only is unknown. The core's run (E0, E9, F2,
  F3; `docs/probes/core/KIT2-CORE-KIT-FD0.TXT:2`) is older than its not-ready answers. Software: none known.

**Xe10 test for (c):** kit 2's `OPTFD` (a floppy kit 1 wrote in drive 1, reset, boot the CF, type `OPTFD`;
`tools/hwprobe/xe10kit2/mkkit2.py`), which writes `FD1.TXT`. A changed byte shows which unit's status the POST
leaves; none changed means the bytes come from the empty-drive path. Run the core's FD0 kit again first.

**Done when:** (c) the OPTFD table and a current core run are committed and compared. (b) lands with T25.
