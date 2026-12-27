# GDC SYNC raster residuals.

- Status: **UNVERIFIED (INFERRED)**
- Theme: video

`pc9821_crtc.sv` makes the raster from the master GDC's SYNC bytes with NP2kai's arithmetic
(`io/gdc.c:370-444`) and limits. A line is x cells of 8 dots. The machine runs x = 90 as 720 dots
(`docs/probes/KIT2-XE10-TXTMODE.TXT:36`, `ticks=000120F1`), 104 (`:27`, `00014DE4`) and 106
(`:9`, `0001544F`), so 90-106 is not clamped; NP2kai's floor of 100 is wrong. Nothing outside that is
measured.

- (a) At the clamp NP2kai also rescales the active counts (`:419-430`); the core caps the active width.
  Identical for every block in range.
- (b) The slave GDC's AL and VBP place the graphics window vertically, after NP2kai
  (`vram/dispsync.c:99-147`); no capture.
- (c) The limits: x 90-112 at 24 kHz, 92-108 at 31 kHz, y 400-575. NP2kai's 15 kHz table has 200 lines, which
  the core holds at 400.
- (d) A line wider than 80 cells: the text fetch wraps at column 79, kanji read the next cache bank and the
  graphics fetch stops at 80 words, so stale cells show.
- (e) Placement on the analog output: porches of 80, 64 and 64 dots from the uPD7220 field map (MAME
  `upd7220.cpp:1243-1246`); only the 848-dot total is measured. Status bit 6 is high for 0.24 of a line on the
  machine, from the VSYNC fall (`docs/probes/XE10Y-XE10-K3M.TXT`, HBL). The core has it over dots 0-207 of the
  active picture, where a 7220's blank covers the porches and sync, so a guest that changes a palette in the
  blank would tear on the core.

Affected: a title with its own SYNC block; none known. The BIOS tables lie inside the limits.

**Survey, no Xe10:** run the game list on a `--dbg-gdc` build and collect every distinct SYNC block.

**Xe10 test for (c) and (d):** two steps in `tools/hwprobe/txtmode/txtmode_d.inc` (as P1-P7, SYNC then START,
10 s each, filmed), core first:

| step | SYNC bytes | raw x | ticks if as the core | otherwise |
|---|---|---|---|---|
| P8 | `10 36 07 25 07 07 90 65` | 82 | 73969 (x = 90) | 67394: the floor is 82 or lower |
| P9 | `10 56 07 25 07 07 90 65` | 114, 88 cells | 92050 (x = 112) | longer: a higher limit |

P9's picture and TRAM CRC show whether columns 80-87 exist. No VSYNC is an answer too; restore with the
probe's epilogue.

**Optional, for (e):** scope HSYNC, VSYNC and one colour line while a program writes a palette entry at bit
6's rise and fall.

**Done when:** the survey is recorded and each block outside the limits is matched or shown not to occur; P8
and P9 are committed and the limits and the wrap follow them, with fail-first `tb_pc9821_gdc_sync_raster`
rows; (b) has a bench row from `dispsync.c`; and (e) is captured and followed (with
`tb_pc9821_crtc_blank_phase`) or recorded as not measured.
