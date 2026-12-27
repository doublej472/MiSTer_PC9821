# The two uPD7220 GDCs: references and Xe10 captures

How the PC-98's two display controllers behave and which capture or reference shows it. The master
GDC (SYNC, raster, status) is `src/pc9821/video/pc9821_crtc.sv`. The graphics GDC (drawing) is
`src/pc9821/video/pc9821_gdc2.sv`. Capture names are files in `docs/probes/`; the `GDC*.CSV` and
`GDPIT*.CSV` files are in `docs/probes/gdc-conformance/xe10-2.5MHz/`.

## SYNC block field map and raster evidence

**Field map.** `para[]` is the eight SYNC parameter bytes in arrival order (NP2kai `io/gdc_cmd.tbl`).
word(a..b) is little-endian.

| field | from | meaning |
|---|---|---|
| cr | para[1] + 2 | active width = 8 x cr dots |
| hs | word(para[2..3]) & 0x1f | HSYNC = 8 x (hs + 1) dots |
| vs | (word(para[2..3]) >> 5) & 0x1f | VSYNC lines |
| hfp2 | word(para[2..3]) >> 10 | front porch = 8 x (hfp2 + 1) dots |
| hbp | para[4] & 0x3f | back porch = 8 x (hbp + 1) dots |
| vfp | para[5] & 0x3f | front porch lines |
| lf | ((word(para[6..7]) - 1) & 0x3ff) + 1 | active lines |
| vbp | word(para[6..7]) >> 10 | back porch lines |

**Totals.** x = cr + hs + hfp2 + hbp + 3, in characters of 8 dots. y = lf + vs + vfp + vbp; the four
blanking fields count as 1 line when all are zero. The arithmetic is NP2kai's `gdc_updateclock`
(`io/gdc.c`).

**Clamps.**

| raster | x | y | source |
|---|---|---|---|
| 24 kHz | 90..112 | 400..575 | NP2kai `gdcclk[1]`, with the capture's x floor |
| 31 kHz (0x09A8 bit 0 set) | 92..108 | 400..575 | NP2kai `gdcclk[2]`, range only |

- The x floor is 90, not NP2kai's 100. The Xe10 runs an x = 90 block as a 720-dot line:
  `docs/probes/KIT2-XE10-TXTMODE.TXT:36` `FRAME 16 VSYNC ticks=000120F1 lines=01B8` against the
  default's `:9` `ticks=0001544F`. Below 90 is not measured (`todo/video/gdc-sync-raster.md`).
- NP2kai also rescales cr and lf at the clamp. The core does not.
- The GDC clock select (port 0x6A, 0x41/0x42) never moves the raster.

**Default block.** `10 4e 07 25 07 07 90 65` (NP2kai `defsyncm24`): 848 x 440 total, 640 x 400
active, 24.83 kHz / 56.42 Hz. Front porch, HSYNC and back porch are 80/64/64 dots; front porch,
VSYNC and back porch are 7/8/25 lines.

**VSYNC.**

- It rises on line 407, active lines plus front porch (`FLIP.TXT`).
- Its width is vs: 8 lines in the default block. `GDC.TXT` counts port 0x60 bit 5 high in 36385 of
  2097152 samples. MAME and NP2kai agree.
- The pin changes together with an HSYNC leading edge (MAME `update_hsync_timer`,
  `update_vsync_timer`).

**Porch order** is MAME's (`upd7220.cpp`, `m_hfp` and `m_hbp`). NP2kai only sums the porches. Reading
para[4] as the front porch puts HSYNC 40 dots late.

## GDC status port 0x60 bit duties and bit 6 phase

| bit | behaviour | evidence |
|---|---|---|
| 0 | toggles once per CPU read of 0x60, and on nothing else | `XAUTO2-XE10-RAST2.TXT` `DRS` rows |
| 2 | always set | `GDC.TXT` |
| 5 | VSYNC, high about 1.7 % of the time | `GDC.TXT` `bit05 count=00008E21` |
| 6 | horizontal blank, high about 23.4 % | `GDC.TXT` `bit06 count=00077C8D`, `TIME.TXT` |

**Bit 6** rises at the VSYNC fall and stays high for about 0.24 line, on both GDCs. The first poll
with bit 5 clear has bit 6 set. The blank must therefore lead the active dots: placed after them, it
rises 0.76 line late. Evidence: `docs/probes/XE10Y-XE10-K3M.TXT:38` `319,157,317,157,218,056` (0x60)
and `:39` `313,138,212,037` (0xA0). The capture outranks NP2kai's 75 % duty.

**Bit 0** does not follow the parameter queue, as NP2kai has it. Reads of 0x62 and GDC writes do not
toggle it (`XAUTO2-XE10-GDCM.TXT`). A loop that reads 0x60 an even number of times per pass sees a
constant, on the machine as on the core. The slave's 0xA0 bit 0 reads 0. The core toggles `stat_dr`
on the one-cycle read strobe (`tb_pc9821_gdc_port_reads`).

## RESET (00, 01, 09)

Both GDCs run it as it arrives at the command port, ahead of the graphics GDC's FIFO.

| effect | evidence |
|---|---|
| a draw ends and DRAWING clears | `GDCRESET.CSV` `RESET_DURING_DRAW` |
| EAD and MASK are kept; a draw it ends leaves them one dot past the last dot drawn | `KIT14-XE10-GRST.TXT` `R00_FIGD`, `R01_FIGD`, `R09_IDLE` (graphics GDC; the text GDC is the same part and is not captured) |
| a CSRW, MASK, FIGS and WDAT sent after a RESET that cut a FIGS short draw as sent | `KIT14-XE10-GRST.TXT` `R00_FIGSQ`, `R00_NOMASK` |
| the FIFO empties; 00 and 01 blank the display, 09 does not; up to eight SYNC bytes may follow | MAME `upd7220.cpp:1214-1262`; not captured |

NP2kai ignores the command; MAME also clears EAD and MASK. A GVRAM access already requested completes before the next draw starts.

## Graphics GDC: draw PITCH, display stride and the im bit

**Draw step.** WRITE and figures step one row by the same amount, the draw pitch, which PITCH and the C/R byte of
RESET's or SYNC's parameters load ([Pitch](#graphics-gdc-cursor-advance-carries-and-the-arc)):

| GDC clock | row step | evidence |
|---|---|---|
| 2.5 MHz | the draw pitch, in words | `GDCADDR.CSV` `ADDR_PITCH_CARRY` rows; MAME `next_pixel` |
| 2.5 MHz, DGD set (FIGS P3 bit 6) | the draw pitch / 2, odd bit dropped | `GDPIT0.CSV`-`GDPIT3.CSV`, e.g. `P063_D1_VLINE` steps 0x1F |
| 5 MHz, DGD clear or set | the same as at 2.5 MHz | `docs/probes/LNX-XE10-GDCPITCH.TXT` C5_D0, C5_D1; every `LNX-XE10-CONF5_GDCADDR.TXT` and `LNX-XE10-CONF5_GDPIT.TXT` case equals the 2.5 MHz capture |

NP2kai draws with a fixed 40-word row at either clock (`io/gdc_pset.c:146` `pset->y = (UINT16)((csrw & 0x3fff) / 40);`).

MAME applies DGD only in mixed mode. The Xe10 applies it to WRITE and figures alike.

**Display walks read the guest's PITCH at both clocks.**

| display | bytes per line | reference |
|---|---|---|
| planar, im clear | (2 x PITCH) & 0xFE | NP2kai `vram/makegrph.c` |
| planar, im set | PITCH & 0xFE | the same; MAME agrees |
| packed, 2.5 MHz | 8 x ((2 x PITCH) & 0xFE) | NP2kai `vram/makegrex.c` |
| packed, 5 MHz | 8 x (PITCH & 0xFE) | the same |

- The im bit is bit 14 of the SCROLL length word, per partition. Guests build it from 0000:054D
  bit 2: clear at 2.5 MHz, set at 5 MHz.
- The packed walk ignores im. MAME's `pitch << (im ^ 1)` is outranked there.
- Planar mode walks partitions 1, 2, 3 and 4 in turn until the screen is full (NP2kai's default uPD7220 walk);
  PEGC 256-colour packed mode walks partitions 1 and 2 only. The Xe10's uPD72020 walks only partitions 1 and 2 in
  planar mode (`KIT15-XE10-PHOTOS.TXT`, GSCR S1-S3; kept unmodelled for compatibility with three-partition games
  such as Quarth, [`known-differences.md`](known-differences.md)).
- The arithmetic is 8 bits wide: a packed 2.5 MHz PITCH of 0x80 gives a stride of 0.

| guest state | PITCH | stride |
|---|---|---|
| default, 2.5 MHz, im 0 | 40 | 80 bytes planar, 640 packed |
| firmware and NP2kai BIOS 5 MHz mode set, im 1 | 80 (`BANK3@0x1E40`) | 80 bytes planar, 640 packed |
| Windows 95 256-colour driver `PEGCV8.DRV`, 5 MHz | 0x80 | 1024 bytes packed |

## Graphics GDC: cursor advance, carries and the arc

**WRITE cursor advance.** Each unit moves one dot along the VECTW direction, for WRITE as for
figures. This is not NP2kai's linear `adrs + 2`.

- Directions 0..7 are {x,y} = {0,1}, {1,1}, {1,0}, {1,-1}, {0,-1}, {-1,-1}, {-1,0}, {-1,1}.
- The y component steps the word address by +/- the draw pitch.
- The x component rotates the 16-bit mask. The word address steps when the bit rotated out was set
  (MAME `next_pixel`).
- Evidence: `GDCWDAT.CSV` `STEP_DC00_D0`, `STEP_DC00_D2`, `STEP_DC01_D1`, `STEP_DC01_D3` and
  `STEP_DC15_D2`; `GDCADDR.CSV` `BND_04000_D2` for a full mask. For masks that are neither one-hot
  nor full, the rotate is MAME's and no capture holds one.

**Carries and borrows.** The drawing address is a 20-bit walk, for WRITE and figures alike.

- A carry goes from the word address into the plane bits 15:14, and on into CSRR byte 2. Evidence:
  `GDCADDR.CSV` `BND_*` and `VP_039_D0` rows, and the `GDCDRAW.CSV` `RECT_1x1_D*` runaway rectangles.
- A carry out of bit 18 lands in byte 2 bit 3, the bit a CSRW sets as WG. A borrow below 0 sets all
  four low bits. A CSRW's byte 2 bit 2 loads bit 18 (`XAUTO2-XE10-GDCRUN.TXT` `EAD7FFFE_D2`,
  `EAD00001_D6`, `EAD7FFFE_D6`).
- Bits 19:16 do not address GVRAM.
- WG is a register of its own: a walk through bit 19 changes CSRR's bit but not WG, which only CSRW
  sets (`KIT14-XE10-CSRWG.TXT` `W1_00_D6_W`, `W0_7FFFF_D2_W`).
- A CSRW with WG set loads mask 0001 whatever its dAD. A figure started with WG set steps whole words in x
  and keeps the mask, so each dot writes the mask's bits (`KIT15-XE10-CSRWG2.TXT` `G1_8_D2`, `L1_4_D6`,
  `ML1_D2`).
- A CLEAR figure or WDAT through the GRCG writes no bit (`KIT14-XE10-GGRCG.TXT` `L_C0_CLR`,
  `KIT15-XE10-GGRCG2.TXT` `W_C0_CLR`).

**Arc.** The guest sends DC = r sin(phi), D = r - 1, D2 = 2(r - 1), D1 = -1, DM = r sin(theta)
(uPD7220 datasheet). The core runs the midpoint circle from the D and D1 it is sent, as the Xe10 does
(`docs/probes/LNX-XE10-GDCRAW.TXT` `RAW_ARC_02`, `RAW_ARC_03`), with D2 = 2D. Those rows decide alike with the
D2 sent and with 2D, and NP2kai's INT 18h sends D2 = D >> 1 for a circle (`bios/bios18.c` `data >>= 1;`), so
the core keeps 2D until a capture of the firmware's arc parameters
([`gdc-figd-gc-endless`](../../todo/video/gdc-figd-gc-endless.md)) or a row with D2 other than 2D decides it:

- when D + D1 >= 0, step along the axis and add D1 to D;
- otherwise step diagonally, add D1 + D2 to D and subtract 2 from D2;
- subtract 2 from D1 on every step.

It plots round(r - sqrt(r^2 - i^2)) at every step i, with r = D + 1. NP2kai misrounds a dot on most
radii and takes r = D. The Xe10 agrees with the core dot for dot on full, partial and dashed circles:
`docs/probes/KIT1-XE10-GDCFIG.BIN` against
`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-GDCFIG.BIN` (`gvdump_decode.py --compare`).

**Line.** When D < 0, take the octant's axial step and add D1 to D. Otherwise take the diagonal step
and add D2 (MAME `draw_line`; the capture's 300 line rows).

**Rectangle and GC area.** A rectangle side and a GC line write a dot, step, and add D1 to a count that ends the
side or line at 0; a count that never reaches 0 draws until a RESET. A rectangle has DC + 1 sides: the first
counts from D, each later one from DM when an odd number of sides is left after it, else from D2. Every captured
rectangle has DM = D, so DM against D is not settled; MAME and NP2kai take D
([`gdc-figd-gc-endless`](../../todo/video/gdc-figd-gc-endless.md)). A GC area's
first line counts from D and the others from D2; after each line the area moves one dot to the +x side of DIR 0
when DM is negative, else to the -x side. FIGD with GC alone draws one GC line with the FIGD pattern. Evidence:
`docs/probes/LNX-XE10-GDCRAW.TXT` `RAW_RECT_*`, `docs/probes/LNX-XE10-GDCGC.TXT`.

**Pitch.** PITCH sets the draw pitch and the display's stride. The C/R byte (AW - 2) of RESET's parameters sets the
draw pitch as sent (`docs/probes/LNX-XE10-GDCGC.TXT` P_38, RESET 00 and eight parameters); the core does the same
for SYNC 0E/0F's parameters, which no capture sends. The effect on the display is not measured, and the core leaves
the stride.

## Graphics GDC: byte WDAT and RDAT

Evidence: the conformance suites run from Linux, `docs/probes/LNX-XE10-CONF_GDCWDAT.TXT`, `LNX-XE10-CONF_GDCWG.TXT`,
`LNX-XE10-CONF_GDCRDAT.TXT` and `LNX-XE10-CONF_GDCRDX.TXT`, and kit 14's `KIT14-XE10-RDAT.TXT`.

**Byte WDAT (30, 38).**

- The byte goes in the named half of a 16-bit data word: the low half for 30, the high half for 38.
- The write is under the whole MASK, and MASK keeps its value: CSRR returns it unchanged.
- Without WG, the data word's bit 0 paints every masked bit. A high-byte WDAT therefore always paints 0.
- With WG, the data word itself is written.

| case | Xe10 word | rule |
|---|---|---|
| `B2_R0_O0000_S01_MA55A` | A55A; CSRR MASK `5a a5` | low byte 01: bit 0 set, all of MASK painted |
| `B3_R0_O0000_S01_MFFFF` | 0000 | high byte 01: data word 0100, bit 0 clear |
| `WGB_W1_X3_S96` | 9600 in GDC order | WG: the data word 9600 |

MAME (`upd7220.cpp` `wdat`, `write_vram`) narrows the mask to the byte, which the capture refutes.

**RDAT (A0, B0, B8).**

- RDAT reads DC words, not DC + 1. With DC 0 it reads nothing and leaves CSRR as it was.
- Each word is one unit of the WRITE walk.
- A word's bytes are in the GDC's bit order. A0 gives the low byte, then the high byte. B0 gives the low byte only,
  B8 the high byte only.
- RDAT sets the drawing mode the next figure uses. Every captured RDAT with data ran under MASK FFFF, so whether
  MASK changes the data is not measured.
- A command sent before the data is read drops the unread bytes. The cursor stays past the last word fetched
  (`gdc-conformance/xe10-2.5MHz/GDCRDAT.CSV` `RDAT_ABORT`).
- The Xe10 fetches ahead into its 16-byte FIFO (`KIT14-XE10-RDAT.TXT` `TAIL_P0`). The core queues four bytes and fetches the next word while the queue
  has room for it. DRAWING is clear while the core waits for the CPU.
