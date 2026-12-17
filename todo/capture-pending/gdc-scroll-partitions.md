# GDC SCROLL partition walk past partition 2.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

No Xe10 capture shows a
graphics SCROLL block with partitions 3 and 4 or a block whose lines sum to less than the
screen. The core walks partitions 1 -> 2 -> 3 -> 4 -> 1 until the raster is full
(`src/pc9821/video/pc9821_gdc2.sv`, the `w_nstart`/`w_nlines` muxes
`(w_part == 2'd2) ? v_gstart4 : v_gstart1` and `w_part <= w_pk2 ? 2'd0 : w_part + 2'd1`; the
four fields are `g_start_w`/`g_lines_w`/`g_im_w` from the 16 PRAM bytes), as NP2kai does
(`vram/makegrph.c:368-385`, `while(1)` over `grphput_indirty0(&mg, 0/4/8/12)`, returning only
when `mg.liney >= dsync.grphymax`, line 169; with NP2kai's `uPD72020` option set,
`if (np2cfg.uPD72020) { continue; }` at :375 restarts after partition 2, so NP2kai itself
models a GDC that never draws partitions 3 and 4). MAME differs twice
(`src/devices/video/upd7220.cpp:1876-1883`): `update_graphics` stops at area index 3
(`if (area >= 3 && !force_bitmap) break;`, "according to documentation only areas 0-1-2 can be
drawn in bitmap mode", while "pc98:steamhea wants area 3"), and it does not repeat from area 0
("documentation suggests that it should repeat from area 0, needs real HW verification (no known
SW do it)"). So the wrap and partition 4 are NP2kai-only; the core follows the higher-ranked
reference in the evidence order only by default of any capture. Software affected: none known
(MAME's comment says no known title relies on the wrap; a title with partition 4 is steamhea in
MAME's own list). The bench pinning the core's walk is `tests/pc9821/tb_pc9821_gdc2_scroll.sv`
section 10b (four 50/100-line partitions, partition 1 again from raster 300; expected values
from the NP2kai model, not hardware). **Test (Xe10):** no existing probe sends SCROLL to the
graphics GDC (`txtmode` does four partitions on the master/text GDC only; `gdcfig`/`gvdump` draw
and dump but never scroll). Write `tools/hwprobe/gscroll` (same skeleton as `gdcfig.s`: INT 18h
AH=42h CH=C0h, AH=40h, GRCG off `out 0x7C`, `out 0xA6` 0, fill plane B `0xA8000` so line L holds
the byte `L mod 7 + 1` across its 80 bytes and plane R a bar whose x position is L mod 64, so
every GDC line is identifiable in a photo), then through `0xA2`/`0xA0` (wait status bit 1 FIFO
FULL clear before each byte): CSRFORM `0x4B`,`0x00` (lr = 1); SCROLL `0x70` with 16 bytes, start
words 0, 4000, 8000, 12000 decimal (line*40: lines 0, 100, 200, 300), each length word = (50 <<
4) | (im << 14) with im = bit 2 of 0000:054D as the BIOS builds it (clear on the 2.5 MHz strap,
so PITCH stays 40); START `0x0D`. Hold each state until a key. Run sequence: S1 as above (four
partitions summing to 200 lines); S2 the same with lengths 100 each (partitions 1-4 fill the
screen exactly, shows whether partitions 3 and 4 are drawn at all); S3 partitions 1 and 2 only
with lengths 50 and 50 (the rest of the screen). Record by photograph or capture-card frame,
rows 0-199 and 200-399 per state; the bench's `check_at_line` rows map directly. Run it on the
core first, then the SAME binary on the Xe10, as `tools/hwprobe/README.md` requires, and commit
the photos and a row table under `docs/probes/`. **Results:** S2 shows bands P3/P4 and S1 rows
200-399 repeat P1..P4 = the core is right, add the capture to bench 10b as its expected value;
S2 shows P3/P4 black or P2's data = partition 4 (or 3) is not drawn in graphics, remove it from
the planar walk (MAME's `break` case; NP2kai's uPD72020 walk) and flip 10b first; S1 rows 200-399 black, held on the
last partition or repeating partition 4 = the wrap is wrong, change `w_nstart`/`w_nlines` for
`w_part == 2'd3` to the observed behaviour and add a fail-first row per observed band. **Done
when:** the capture is committed and section 10b's expected values come from it (the bench fails
on the core before any change the capture requires and passes after).

A SCROLL length of 0: MAME treats it as 0x400 lines (`upd7220.cpp` `len = 0x400`, "proven via real HW verification"). The core counts 1024 lines for it too: the walk loads 0 into `w_remain`, decrements through 1023, and moves on only at 1 (`pc9821_gdc2.sv:875` `wire        w_s_next = (w_remain == 10'd1);`). No Xe10 row sends a zero length. The row is not in the unified Xe10 session (XUNI): the GDC reads back no partition and no line count, so the result shows only on the screen, and it needs this item's photographed program with an all-zero LEN row added.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- emulator/driver source, https://raw.githubusercontent.com/mamedev/mame/master/src/devices/video/upd7220.cpp: Two facts. (1) The uPD7220 design manual lists 'Two independently scrollable areas' for Graphics mode and 'Four independently scrollable areas' for Character mode (features list), consistent with MAME's 'documentation says only areas 0-1-2 can be drawn in bitmap mode'.
