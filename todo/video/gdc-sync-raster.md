# GDC SYNC raster residuals.

- Status: **UNVERIFIED (INFERRED)**
- Theme: video

`pc9821_crtc.sv` derives the raster
from the master GDC's SYNC bytes with NP2kai's `gdc_updateclock()` arithmetic
(`io/gdc.c:370-444`) and its clamp ("NP2kai also rescales cr/lf at the clamp ... not modelled";
`CLK_MINX = 10'd90, CLK_MAXX = 10'd112`, `CLK_MINY/MAXY` 400/575, 31 kHz `CLK31_MINX/MAXX`
92/108; `tb_pc9821_gdc_sync_raster`). The x floor is the machine's measured 90, not NP2kai's
100: the real Xe10 runs an AW 64 block (C/R 0x3E, raw x = 62+2+7+9+7+3 = 90) as a 720-dot line,
29.24 kHz (`docs/probes/KIT2-XE10-TXTMODE.TXT:36` `FRAME 16 VSYNC ticks=000120F1 lines=01B8`,
against `:9` default `ticks=0001544F`). The same file measures x = 104 (C/R 0x4C,
`:27` `ticks=00014DE4`) and x = 106 (default), so raw x 90..106 is unclamped; nothing below 90
or above 106 has been measured. The geometry code is `crtc_x`/`crtc_y`/`crtc_hact` in
`pc9821_crtc.sv` (HACTIVE = (C/R + 2) x 8, capped at x x 8 - 8). Open: (a) the clamp does not
rescale the active counts as NP2kai does (`io/gdc.c:419-430`: `cr = clk->maxx * cr / x`, `lf`
likewise); in NP2kai `cr` only feeds `hsyncclock`, and the core's active width is capped at x x
8 - 8 instead; identical for every in-range block; (b) the slave GDC's SYNC block sets the
graphics window's vertical placement from its AL and VBP bytes, as NP2kai's
`vram/dispsync.c:99-147` does (`text_vbp = master para[7] >> 2`,
`grph_vbp = slave para[7] >> 2`, the smaller subtracted from the larger, `grphymax` from the
slave's AL; core: `pc9821_gdc2.sv` `gdc2_sal`/`gdc2_svbp`, `n_gvbp`, `v_gymax`, `gfx_win_off`),
with no Xe10 capture, and the slave's other six bytes have no consumer; the horizontal fields of
the slave block never move the raster in either model; (c) the limits themselves are not
measured: a block below x = 90 is held at 90, above x = 112 at 112, and the 31 kHz range
(92..108) is NP2kai's; the y range 400..575 is NP2kai's too (its BIOS 15 kHz table,
`bios/bios18.c:51`, programs lf = 200, which the core would hold at 400); (d) a line wider than
80 cells keeps the text fetch's fixed column-79 wrap (`crtc_lc80`; no capture of AW above 80;
the kanji row cache holds 80 cells). The wrap is not clean: column 80 renders the prefetched
cell, kanji past column 79 read the next cache bank, and the graphics fetch stops at 80 words
(`pc9821_gvram_scan.sv:26` `localparam [6:0] LINE_COLS = 7'd80;`, used at
`pc9821_gvram_scan.sv:94` `if (fetch_col == LINE_COLS - 7'd1) fetch_active <= 1'b0;`), so a
wider line shows stale cells on both planes rather than the machine's (unknown) answer. Affected software: none known. The BIOS tables NP2kai ships
(`bios/bios18.c:50-67`) and the Xe10 BIOS's (BANK3@0x1F8E / 0x1E2D, 640x480 master 475 / slave
480) lie inside the range; a title that programs its own SYNC block is the only exposure.
**Survey (no new RTL):** run the game list on the core built with
`--dbg-gdc` (`docs/dev/debug-instruments.md:19` `the display programming log`; `pc9821_gdc_log.sv`
logs commands 0x0E/0x0F and their eight parameters for both GDCs) and collect every distinct
SYNC block. **Xe10 test (for (c), (d)):** extend `tools/hwprobe/txtmode/txtmode_d.inc` (the `/D`
run; steps P1-P7 already hold the SYNC-then-START pattern, `d_sync` with `sync3e` as the
template at `:836-838` `SYNC blocks with C/R 0x4C (AW 78) and 0x3E (AW`) with two steps, each
`0x0F` + the eight bytes + START 0x0D and no PITCH, logged like P4 (`OUT`, `CRTC`, `BDA`,
`STAT`, `FRAME 16 VSYNC ticks= lines=`), decoded by `txtmode_decode.py`: P8 C/R 0x36, rest as
defsyncm24 (`10 36 07 25 07 07 90 65`; raw x 82, AW 56) and P9 C/R 0x56 with the same bytes
(`10 56 07 25 07 07 90 65`; AW 88, raw x 114, AW above 80). A third step for the y limit is
optional: lf 0x0190 -> byte6/7 `90 65` with VFP/VBP/VS zeroed (bytes 3,5 and byte 7 high bits
cleared) gives raw y below 400. Each held >= 10 s, filmed on the scaler's mode overlay.
Predictions from the core now: P8 ticks = 0x1544F x 720/848 = 73969 (x = 90, 720 dots, same as
P4, if the floor is 90) and P9 x = 112 (896 dots, ticks 0x1544F x 896/848 = 92050). Meaning: P8
ticks equal to P4's -> the floor is 90 as shipped; P8 scaled to x = 82 (656 dots, ticks 0x1544F
x 656/848 = 67394) -> the floor is at or below 82, lower `CLK_MINX` and re-measure below; P8 at
800 dots would reopen the NP2kai 100 floor (contradicted by P4). P9 at x = 114 -> the ceiling is
above 112; at 112 -> as shipped; at 106 or 848 -> the ceiling is lower. For (d), P9's TRAM CRC
and the picture decide whether columns 80..87 exist (the Xe10 text fetch reads 88 cells or wraps
at 79, as `docs/probes/KIT2-XE10-TXTMODE.TXT` "wraps the fetch at its own last cell" already
holds for AW 64); a film of P9 against the core's screenshot. A frame that stops (no VSYNC) at
either step is itself the answer: record it, restore with the probe's SYNC + START epilogue.
**Done when:** the `--dbg-gdc` survey lists the SYNC blocks the game list programs and each
out-of-range or slave-only case is either matched or shown not to occur; the P8/P9 capture is
committed under `docs/probes/` and `crtc_x`'s limits and the 80-cell wrap follow it, with
`tb_pc9821_gdc_sync_raster` gaining rows for the measured x = 82 and x = 114 lines (fail first:
the bench's expected HTOTAL/line period comes from the capture's ticks, 848 dots = `0x1544F`
ticks), and for (b) a bench row whose expected window comes from `dispsync.c:99-147` (or the
capture, if the slave programming is filmed).

**Raster placement on the analog output: the porch split and the blank window.**
**CAPTURE-PENDING** (one scope session on the RGB output, optional). (i) The power-on raster
uses the uPD7220 field map (MAME `upd7220.cpp:1243-1246`; `pc9821_crtc.sv` `crtc_d`,
`tb_pc9821_gdc_sync_raster`): active 640, front porch 80, sync 64, back porch 64 dots. NP2kai
places no porches (it only sums the fields into the line). Only the 848-dot total is measured
(`docs/probes/KIT2-XE10-TXTMODE.TXT`). (ii) Both GDCs (`0xA0` and `0x60`) read status bit 6
high 0.24 of a line on the machine, rising at the VSYNC fall (`docs/probes/XE10Y-XE10-K3M.TXT`,
kit 3's HBL polls,
`tools/hwprobe/xe10t/sec_kit3.inc:92` `HBL (`, the master GDC's status (0x60));
`pc9821_crtc.sv` drives it over the line's first HTOTAL - HACTIVE dots so it rises in the poll
VSYNC falls in (`tb_pc9821_crtc_blank_phase`). With the picture starting at dot 0 of the line,
the core's bit 6 is high over dots 0..207 of the active picture, where a 7220's blank covers the
porches and sync; a guest that times a palette or scroll change to the blank would tear in the
visible picture on the core. Unmeasured: where HSYNC, the VSYNC edges and the bit-6 window sit
against the picture's own active dots. **Test:** scope HSYNC, VSYNC and one colour line on the
Xe10's analog output with a program that polls bit 6 and writes a palette entry at its rise and
its fall (the edge then shows in the picture), or photograph the monitor's picture position
against the core's. **Done when:** the capture places the porches and the bit-6 window and
`pc9821_crtc.sv` follows it, with `tb_pc9821_gdc_sync_raster` and `tb_pc9821_crtc_blank_phase`
changed first to the measured dots.
