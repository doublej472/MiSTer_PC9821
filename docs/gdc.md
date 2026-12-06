# The two uPD7220 GDCs: references and Xe10 captures

The evidence behind `src/pc9821/video/pc9821_crtc.sv` (the master GDC's SYNC block, raster and
status port) and `src/pc9821/video/pc9821_gdc2.sv` (the graphics GDC's drawing). Captures are in
`docs/probes/`.

## SYNC block field map and raster evidence

**Field map.** `para[]` is the eight SYNC parameter bytes in arrival order (NP2kai
`io/gdc_cmd.tbl:24-25`):

| field | from | dots / lines |
|---|---|---|
| cr | para[1] + 2 | HACTIVE = 8 x cr |
| hs | word(para[2..3]) & 0x1f | HSYNC_W = 8 x (hs + 1) (MAME m_hs) |
| vs | (word(para[2..3]) >> 5) & 0x1f | VSYNC_W |
| hfp2 | word(para[2..3]) >> 10 | HFP = 8 x (hfp2 + 1) (MAME m_hfp) |
| h back porch | para[4] & 0x3f | HBP = 8 x (that + 1) (MAME m_hbp) |
| v front porch | para[5] & 0x3f | lines |
| lf | ((word(para[6..7]) - 1) & 0x3ff) + 1 | VACTIVE |
| vbp | word(para[6..7]) >> 10 | lines |

Totals per `gdc_updateclock` (`io/gdc.c:370-444`): x = cr + hs + hfp2 + (para[4] & 0x3f) + 3
(HTOTAL = 8 x x), y = lf + vs + (para[5] & 0x3f) + vbp (1 line when all four blanking fields are
zero). x and y are clamped to `gdcclk[1]` (`io/gdc.c:34`: 21052600/8, minx 100, maxx 112, miny
400, maxy 575); NP2kai also rescales cr/lf by the clamp ratio (`:419-430`), which the core does
not model. qemu-pc98 latches the same bytes (`gdc_cmd_sync`) and syncs on a fixed 18 ms period
(`hw/display/pc98-vga.c:291-298`, `:748-756`). The porch order is MAME's (`upd7220.cpp:347-358`,
`:428-429`).

**x floor 90.** The Xe10 runs AW 64 (C/R 0x3E, x = 90) as a 720-dot line, 29.24 kHz / 66.46 Hz on
the OSSC (`docs/probes/KIT2-XE10-TXTMODE.TXT:36` `FRAME 16 VSYNC ticks=000120F1 lines=01B8`
against the default's `:9` `ticks=0001544F`: 848 x 0x120F1 / 0x1544F = 720.0 dots); NP2kai's minx
100 would hold it at 800. A block below x 90 is not measured (item 85). The GDC clock select
(0x6A nums 0x41/0x42) never moves the raster. With 0x09A8 bit 0 set (crt31k) the dot clock is the
31 kHz oscillator (`docs/probes/CRT31K.TXT`) and the range is `gdcclk[2]` (`io/gdc.c:36` `{25260000
/ 8, 100 - 8, 100 + 8, 400, 575}`, selected at `:402-404`); only its range is taken. The capture's
800x449 block and the BIOS 640x480 block (`bios18.c` `gdcmastersync[3..5]`: x 100, y 525) sit
inside both ranges.

**Default block.** NP2kai `defsyncm24` (`io/gdc.c:42`; `gdc_biosreset` copies it, `:1080-1086`)
`{10 4e 07 25 07 07 90 65}` -> cr 80, hs 7, vs 8, hfp 9+7, vfp 7, lf 400, vbp 25; x = 106 (848
dots), y = 440; 24.83 kHz / 56.42 Hz at 21.0526 MHz; porches 80/64/64 and 7/8/25. VSYNC rises on
vline 407 = VACTIVE + VFP (`docs/probes/FLIP.TXT`).

**VSYNC width = vs.** The 2M-sample 0x60 histogram (`docs/probes/GDC.TXT`) counts bit 5 high in
36385 of 2097152 samples = 1.735 %, 8 of 440 lines after dividing out the loop's x1.048 duty bias
(bit 6 shows 23.4 % measured against 208/848 = 24.53 % modelled); MAME m_vs (`upd7220.cpp:1236`)
and NP2kai agree. Dividing the same count by 1310720 instead of 2097152 (bit 2's 0x200000 samples)
would give a 12-line pulse: a mis-derivation.

**Horizontal porch split.** MAME `upd7220.cpp:1243-1246`: `m_hs = (m_pr[3]&0x1f)+1`, `m_hfp =
(m_pr[4]>>2)+1`, `m_hbp = (m_pr[5]&0x3f)+1`, with m_pr[n] = para[n-1]; NP2kai only sums them (+3)
and never places a porch. Taking para[4] as the front porch would give HFP 128 / HS 56 / HBP 24
dots instead of 80/64/64, hsync 40 dots late.

**VSYNC pin.** MAME `update_hsync_timer` (`next_x = state ? m_hs * horiz_mult : 0`) and
`update_vsync_timer` (`screen().time_until_pos(next_y, 0)`) change VSYNC together with an HSYNC
leading edge, so the pin takes the line count as of the last HSYNC leading edge.

## GDC status port 0x60 bit duties and bit 6 phase

**Duties** measured on the Xe10 by a 2M-sample histogram of port 0060 (`docs/probes/GDC.TXT`,
0x200000 samples): bit 2 always set, bit 5 ~1.7 % (VSYNC, `bit05 count=00008E21`), bit 6 ~23.4 %
(horizontal blank, 208/848, `bit06 count=00077C8D`; `docs/probes/TIME.TXT` "high 1.7% of the time
and bit6 23.4%"), bit 0 ~50 %. NP2kai `gdc_i60` raises bit 6 once per line for cr/x of it
(`gdc.hsyncclock = (gdc.rasterclock * cr) / x`, ~75 %), which the 23.4 % refutes.

**Bit 6 phase.** On the Xe10 it rises at the VSYNC fall (the first poll with bit 5 clear has bit 6
set) and stays high ~0.24 line, on both GDCs. XE10Y /K3M polls the status 2048 times from the
VSYNC rise and prints (bit 6, bit 5) runs (3 = both, 1 = VSYNC only, 2 = blank only):
`docs/probes/XE10Y-XE10-K3M.TXT:38` `319,157,317,157,218,056` (0x60), `:39` `313,138,212,037`
(0xA0); `K3M2.TXT` / `RUN3-KATA.TXT` rows 38-39 agree. A blank placed after the active 640 dots
puts the rise 0.76 line after the VSYNC fall:
`docs/probes/core/XE10Y-CORE-xt-3409ab24-s3-XE10-K3M.TXT:38` `318,054,217`.

**Bit 0** toggles once per CPU read of 0x60 and on nothing else: XE10L /RAST2 `DRS` reads 4096
statuses with 0-16 NOPs, an OUT 0x5F, an IN 0xA0 or an IN 0x02 between and sees 4095 transitions
every time, and a constant with a second IN 0x60 between (`docs/probes/XAUTO2-XE10-RAST2.TXT`
`DRS cfg=N00 ... tr=4095`, `cfg=D00 ... tr=0`); CSRR's status/data pairs alternate with an IN 0x62
between (`CSRR_RAW st=04 05 04 05`), and a command burst's IN-OUT-IN status trace is constant
(`docs/probes/XAUTO2-XE10-GDCM.TXT` `X GDCM TRACE SYNC or=04 st=05 05`), so 0x62 reads and GDC
writes do not toggle it. It is not tied to the parameter queue as NP2kai's `gdc_i60` makes it
(`if (gdc.m.snd) ret |= 0x01`): it toggles with five CSRR bytes queued. The core toggles
`stat_dr` on the iobus's one-clk_sys read strobe for 0x60 (`tb_pc9821_gdc_port_reads`). A poll that
waits for bit 0 to change sees it within two reads; a loop that reads 0x60 an even number of times
per pass sees a constant, on the machine as on the core. The slave's 0xA0 bit 0 reads 0 in the
DRS rows.

## Graphics GDC: draw PITCH, display stride and the im bit

**Draw step.** At 2.5 MHz the drawing path (WRITE and figures) steps y by the guest's PITCH byte,
in words: Xe10 GDCADDR `ADDR_PITCH_CARRY` rows
(`docs/probes/gdc-conformance/xe10-2.5MHz/GDCADDR.CSV`, `VP_039_D0 ... pitch=39 dir=0 dc=1
start=03FF0,2/E:3FF0:0000>FFFF|B:0017:0000>FFFF,3E-40-F0-FF-FF/0403E`: 03FF0 + 39 = 04017, ending
2 x 39 past the start; pitch 1, 41, 80 and 255 and dir 4 the same); MAME `upd7220.cpp`
`next_pixel` `m_ead += get_pitch();`. At 5 MHz the drawing step stays 40 words (the PITCH reset
value, NP2kai `io/gdc.c:1107` `gdc.s.para[GDC_PITCH] = 40;`): the 5 MHz display reads PITCH as
bytes and no 5 MHz drawing capture says what a draw steps. DGD (FIGS P3 bit 6) halves the step
with the odd bit dropped: GDPIT `P063_D1_VLINE` steps 0x1F (`R:0800|R:081F|R:083E|R:085D`),
`P128_D1_WD0` 0x40, `P040_D1_WD1` 0x14, where the DGD 0 twins step 63, 128 and 40; MAME
`get_pitch` `return m_pitch >> m_figs.m_gd;` (mixed mode only in MAME; the Xe10 applies it for
WRITE and figures alike).

**Display walks read the guest's PITCH too.** The firmware's 5 MHz tables send PITCH 80 with the
clock at 5 MHz (`BANK3@0x1E40` `a1 47 50`, its row opening `68 21 01 83 85` at 0x1E25); NP2kai's
BIOS 5 MHz mode set does the same and sets the SCROLL im bit (`bios/bios18.c:483-487`
`gdc.s.para[GDC_PITCH] = 80;` .. `gdc.s.para[GDC_SCROLL+3] = 0x40;`); the Win95 PC-9821
256-colour driver sends PITCH 0x80 (`PEGCV8.DRV` seg 2 @0x0B2D `out 0xa2,0x47` / `out
0xa0,0x80`, the byte at seg 2 @0x0B37 `mov al,0x80`; its 640x480 mode row `31 00 01 00 04 01 80 00`
at seg 2 @0x0BCC carries a 0x0400-byte pitch).

**Planar stride.** The step per display line is PITCH selected by the SCROLL length word's im bit
(bit 14), per partition: im clear doubles the pitch, im set uses it as programmed, masked to an
even byte (NP2kai `vram/makegrph.c:147-151` `pitch = gdc.s.para[GDC_PITCH]; if (!(remain & (1 <<
14))) pitch <<= 1; pitch &= 0xfe;`; MAME `upd7220.cpp:611/624` `*im = BIT(m_ra[index * 4 + 3], 6)`
and `pc9821.cpp:103-106` `pitch << (im ^ 1)`: the references agree on bit and effect). The guest
builds im from BIOS work area 0000:054D bit 2 (clear 2.5 MHz, set 5 MHz;
`rec98/th01/hardware/scrollup.cpp:22-27`, `libs/master.lib/graph_400line.asm`). Default state: im
0, PITCH 40, step 2 x 40 = 80 bytes; the 5 MHz state (PITCH 80, im 1) is the same 80 bytes.

**Packed walk** (NP2kai `vram/makegrex.c:286-291` `mg.pitch = gdc.s.para[GDC_PITCH]; if
(!(gdc.clock & 0x80)) mg.pitch <<= 1; mg.pitch &= 0xfe;`): PITCH at 5 MHz, 2 x PITCH at 2.5 MHz,
masked to an even byte (a 2.5 MHz PITCH of 0x80 is a stride of 0); the im bit is not read. The
defaults (PITCH 40, 2.5 MHz) give 640 bytes, the firmware's 640x480 table (PITCH 80 at 5 MHz) the
same, the Win95 driver's PITCH 0x80 at 5 MHz 1024 bytes (its frame stride). MAME's `pitch << (im
^ 1)` is outranked here.

## Graphics GDC: cursor advance, carries and the arc

**WRITE cursor advance.** The machine's WRITE walks one dot along the VECTW direction per unit:
the dot (the mask) steps one dot per x component and the word address steps +/-PITCH per y
component, which refutes NP2kai `gdcsub_write`'s linear `adrs + 2`. WDAT_STEP rows (GDCWDAT.CSV):
`STEP_DC00_D0` paints word 0x0800 and leaves the cursor at 0x0828 (dir 0 = {0,+1}, one row = 40
words down); `STEP_DC00_D2` leaves the word and advances the dot M0080 -> M0100 (dir 2 = {+1,0});
`STEP_DC01_D1` paints (0x0800, D7) and (0x0828, D8), ends at D9 (dir 1 = {+1,+1}); `STEP_DC01_D3`
paints (0x0800, D7) and (0x07D8, D8) (dir 3 = {+1,-1}). NP2kai's vectdir table (`io/gdc_sub.c`)
is {0,1},{1,1},{1,0},{1,-1},{0,-1},{-1,-1},{-1,0},{-1,1}. These rows are the suite's INFO class
(it claims no model) but are the machine's observed pixels. The x step rotates the 16-bit mask
and steps the word when the bit rotated out was set: MAME `next_pixel` `if (m_mask & 0x8000) {
m_ead += 1; } m_mask = rotate_left(m_mask);` (+x) and `if (m_mask & 0x1) { m_ead -= 1; } m_mask =
rotate_right(m_mask);` (-x). The Xe10 shows it for a one-hot mask (GDCWDAT.CSV `STEP_DC15_D2`
paints R:0800 FF01 and R:0801 00FE and reads back M0080) and for a full mask (GDCADDR.CSV
`BND_04000_D2 ... dir=2 dc=1 ... mask=FFFF,2/B:0000:0000>FFFF|B:0001:0000>FFFF,02-40-F0-FF-FF`:
FFFF stays FFFF, the EAD steps a word per unit); for any other mask the rotate is MAME's, no
capture holds one.

**Carries and borrows into plane bits 15:14**, WRITE and figure alike. WRITE: GDCADDR
`ADDR_BOUNDARY` rows (`BND_03FFF_D2 ... dir=2 dc=1 ... mask=FFFF,2/E:3FFF:0000>FFFF|B:0000:0000>FFFF,01-40-F0-FF-FF/04001`:
E:3FFF then B:0000; `BND_04000_D6` B:0000 then E:3FFF; the 07FFF/0BFFF/0FFFF rows the same) and
`ADDR_PITCH_CARRY` rows (`VP_039_D0` E:3FF0 then B:0017). Figure: the Xe10's runaway rectangles
(GDCDRAW `RECT_1x1_D*`, D = 0, 16384-dot sides) change exactly the R-plane word counts (2944,
12324, ...) a 16-bit {plane, word} walk predicts; a plane-local wrap does not. The carry goes on
past bit 15 into CSRR byte 2's low three bits: `BND_0FFFF_D2` reads `01-00-F1`, `BND_1FFFF_D2`
`01-00-F2`, `BND_3FFFF_D2` `01-00-F4` (0x3FFFF + 2 = 0x40001: a bit 18 the suite's 18-bit decode
drops); borrows `BND_10000_D6` `FE-FF-F0`, `BND_3FFFF_D6` `FD-FF-F3`. Bits 18:16 do not address
GVRAM. A carry out of bit 18 is not captured.

**Arc.** FIGS DC = r sin(phi), D = r - 1, D2 = 2(r - 1), D1 = -1, DM = r sin(theta) (uPD7220
datasheet; MAME `draw_arc` `d = m_figs.m_d + 1`). Run as the midpoint circle with D1 and D2
starting at those values (axial while D > 0 with D += D1 - 2, else diagonal with D += D2 + D1 - 2
and D2 -= 2; D1 -= 2 every step), it plots round(r - sqrt(r^2 - i^2)) at every step i: the circle
NP2kai `gdcsub_vectc` tabulates (`gdc_rt[]`, `1 - sqrt(1 - x^2)`), where NP2kai's 4096-entry table
misrounds a dot on most radii and takes r = D (one less; its own BIOS sends D = r - 1, `bios18.c`
`GBCIR) - 1`). The Xe10 agrees dot for dot: GDCFIG circles (r = 15, 40, 70, 95), DM partial arcs
(r = 55) and the dashed circle (r = 30) match the core's picture on every arc
(`docs/probes/KIT1-XE10-GDCFIG.BIN` against `docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-GDCFIG.BIN`,
`gvdump_decode.py --compare`). LINE: the octant's axial step when D < 0 then D += D1, else the
diagonal step and D += D2 (MAME `draw_line`; the capture's 300 line rows).
