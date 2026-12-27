# Video clock: the dot clocks, the video PLL settings and the 0x09A8 switch

How the core makes the PC-98's two dot clocks and the 15 kHz output, and which limits a change must
keep. The RTL is in `src/pc9821/video/`: `pc9821_vclk_pkg.sv`, `pc9821_vpll_ctl.sv`,
`pc9821_video_out.sv` and `pc9821_interlacer.sv`. See also the
[pixel clock overview](pc9821-port-status.md#pixel-clock) and the
[clock-domain crossings](clock-domains.md).

## Dot clocks and the video PLL settings

Port 0x09A8 bit 0 selects the raster: clear is 24 kHz, set is 31 kHz. One fractional-N PLL makes
every setting from the 50 MHz reference, with N bypassed and C0 = 24:

    CLK_VIDEO = 50 MHz x (M + K/2^32) / 24

The dot clock is CLK_VIDEO / 2, except in the 15 kHz output.

| setting | target | M, K | result |
|---|---|---|---|
| 24 kHz | dot clock 400/19 MHz = 21.052 632 MHz | 20, 0x35E5_0000 | 21 052 630.74 Hz, -0.040 ppm |
| 31 kHz | dot clock 25 168 031 Hz, measured | 24, 0x294C_0000 | 25 168 037.41 Hz, +0.255 ppm |
| 15 kHz output | CLK_VIDEO = 75/32 x the 24 kHz dot clock | 23, 0xAF28_5C00 | CLK_VIDEO 49 342 103.30 Hz |

Rules for a new setting:

- **K/2^32 stays inside 0.05..0.95.** Quartus 17.0's PLL generator rejects anything else. An
  integer M on the fractional loop gave no picture on about 3 % of core loads.
- **A switch rewrites only M and K.** The framework's reconfiguration core writes physical counter 5
  whatever C counter is selected (`sys/pll_cfg/pll_cfg_hdmi.v`).
- **K of the two dot clocks is a multiple of 2^16.** The dot enable `pc9821_dot_ce` then carries the
  same rate exactly, so the crossing FIFO's fill does not drift. At 90 MHz the rates are
  6622585/28311552 (24 kHz) and 7917180/28311552 (31 kHz).
- The PLL is generated at the 24 kHz setting (`VPLL_GEN_31 0`). The SDC times the video domain at
  the 31 kHz period (`tools/profile/z486_mister.sdc.in`).

No legal setting makes 800/19 MHz exactly. No integer M/N/C comes within 54 ppm of 25.168 MHz with
the PFD in range, hence the fractional PLL.

**Where the rates come from.**

- 24 kHz: 400/19 MHz is an assumption. The raster supports it: the probed horizontal blank is
  208/848 of a line ([`gdc.md`](gdc.md#gdc-status-port-0x60-bit-duties-and-bit-6-phase)).
- 31 kHz: `docs/probes/CRT31K.TXT`, calibrated by its own 24 kHz rows
  (`tools/hwprobe/crt31k/crt31k_decode.py`). The frame is 70.0616 Hz at 800 x 449. The capture
  resolves about 3 ppm. It outranks NP2kai's 25.26 MHz, which NP2kai marks as unknown.

## The 15 kHz output

`pc9821_interlacer` turns the 24 kHz raster into 480i or 240p for a 15 kHz set. The input is 848 x 440 dots,
640 x 400 active, 56.42 Hz. One output field lasts one PC-98 frame, so guest timing is untouched and
no frame is dropped or repeated.

**Limits.**

- Only the 848 x 440 raster converts correctly. Any other 24 kHz raster gives a wrong picture.
- The 31 kHz raster leaves at 31 kHz.
- In 480i the 200-line modes draw on even lines only, so their graphics appear in field 1 alone and flicker
  at 28 Hz. `15kHz` sends 240p for them.
- The two fields come from consecutive frames, so motion combs.

**The clock.** An interlaced frame is 557 lines, which gives 15.714 kHz. 557 is prime, so no
power-of-two fraction of the 24 kHz setting divides the frame evenly. CLK_VIDEO therefore runs at
75/32 of the dot clock. `build_profile.py --check` holds that ratio exact.

- The crossing FIFO is read on 32 of every 75 video clocks (`vce` in `pc9821_video_out`), which is
  the dot rate exactly.
- A pixel is 4 video clocks. A line is 785 pixels, 3140 clocks.
- A field is 874 500 clocks, or 278.5 lines + 10 clocks. Two lines a frame are longer, 3148 and 3152
  clocks, both in the front porch. Every line is then a whole number of pixels and CE_PIXEL has one
  constant period.
- The second field's VSYNC starts 1572 clocks after an HSYNC leading edge. Half a line is 1570.

**The raster.** Lines count from the field's VSYNC. Field 1 is the one whose VSYNC starts mid-line.

| part | size | source |
|---|---|---|
| HSYNC | 58 px, 4.70 us | SMPTE 170M |
| back porch, active, front porch | 60, 640, 27 px | centred on SMPTE 170M's active line |
| VSYNC | 3 lines | CEA-861 720x480i |
| vertical back porch | 15 lines, 14.5 in field 1 | CEA-861 720x480i |
| DE | 240 lines | CEA-861 720x480i |
| picture | 200 lines, after 20 black DE lines | 400 lines centred in 480 |
| vertical front porch | 20.5 lines, 21 in field 1 | the rest |

Field 1 sits half a line above field 0 and carries source lines 0, 2, .., 398. Field 0 carries
1, 3, .., 399. `sys/video_cleaner.sv` and `pc9821_video_cleaner` leave field 1's VSYNC mid-line, which keeps
the half-line offset.

`VGA_F1` (`scaler_f1`) is for the HDMI scaler only, and is the inverse of the field number. `sys/ascal.vhd` places a
field on its first DE line by the flag of the field before it, so the flag must be high in the field of the odd lines.

**The progressive frames (240p).** In a progressive frame every field is a whole-line frame of source lines 0, 2,
.., 398, the only lines the 200-line modes draw. `15kHz (240p)` sends only these. `15kHz` sends them while
`pc9821_system`'s `video_200` is high: MODE FF1 bit 4 set (OUT 68h,09h, the odd rasters black: undoc98
`io_disp.txt` 0068h) with the graphics GDC started and the 256-colour mode off. Text is drawn on 400 lines, so
240p drops the odd lines of any text over 200-line graphics; 480i would make those graphics flicker.

- A frame is the same 874 500 clocks: 279 lines, 15.742 kHz mean. All 240 DE lines are 784 pixels
  (15 734.09 Hz, 227.503 NTSC subcarrier cycles per line — half-cycle phase inversion per line for
  clean S-Video / composite chroma), and the 39 vertical-blank lines are 33 of 781 and 6 of 782
  (lines 273..278).
- VSYNC starts on an HSYNC edge and `VGA_F1` stays low. DE and the picture keep field 0's line numbers.
- The first DE of a source frame sets line 262, pixel 769, as in field 0. The last picture line is read
  about 2515 clocks after its write, and its ring slot is rewritten about 387 clocks after that read
  (480i keeps at least 383 clocks of margin in both fields).
- The interlacer takes a new setting only at a source frame's first DE: progressive to interlaced at any,
  interlaced to progressive at field 0's. The output is already at line 262, pixel 769 there in both, so
  nothing moves. Only the current line changes length, by 4 pixels, and the frame by 328 pixels.
  `tb_pc9821_tv15k_video` and the `switching` run of `check_interlacer_ring.py` check this.
- The scaler gets 200 lines a frame. `vs_frame` still rises every second VSYNC, so the aspect ratio and the
  integer scales count 400.

**HDMI.** `pc9821_hdmi_ce` adapts the same stream for the scaler, which takes only the pixels
CE_PIXEL marks. The analog picture does not depend on CE_PIXEL.

- It drops the 20 black DE lines above and below the picture, so the scaler weaves two 200-line
  fields into 640x400.
- It gives `video_freak` a VSYNC that rises once every two fields, so integer scaling counts 400 lines.
- In the doubled setting it drops the line copy that `sys/scanlines.v` darkens, so the scaler gets
  640x400 progressive without scanlines.

**The buffer.** The interlacer keeps the current parity's lines in a ring of 43 lines of 640 pixels, plus
two 640 x 12-bit source line buffers for the opt-in 480i vertical deflicker (`Low` causal `[1, 1]/2`,
`High` causal `[1, 2, 1]/4`, auto-bypassed in 240p and latched per frame at `ev`, adding zero ring latency).
Picture centring (`h_off` in `-12..+16` px step 2 on `ACT_PX0`, `v_off` in `-8..+7` field lines shifting
`o_vs`/`o_f` modulo field length while keeping internal `vs_now` and `raddr` unshifted) latches at `ev`.

- The first DE of each source frame places the output timing. The ring holds at least 319 clocks of
  read-after-write and overwrite margin across both 480i fields, 240p, and every H/V offset (383 clocks at
  `h_off = 0`). 42 lines would leave no margin.
- On the 848 x 440 raster the re-placing moves nothing.

**Colour depth.** The ring holds 12 bits a pixel in 35 M10K. The 8- and 16-colour palettes are 4 bits
a colour and pass unchanged. The 256-colour palette loses the low 4 bits of each colour. 18 bits
would need 54 M10K, more than the fit has free.

**The line doubler shares the ring** (`POOL_EN` in `pc9821_video_out`). The two settings never run
together, so the doubler's two 1024-sample slots live in ring banks 0..5.

- The banks change hands only at the crossing's VSYNC leading edge.
- Neither unit ever shows a word the other wrote. The doubler replays only lines written while it
  held the banks. The 15 kHz picture stays black until a whole source frame has been written.
- After a switch the user sees up to one frame (17.7 ms) of native 24 kHz lines, or up to about
  22.5 ms of black 15 kHz picture.
- `tb_pc9821_video_pool` checks this, and that the steady output equals a design with separate RAMs.

## The 0x09A8 stability window (STABLE)

The PLL must not follow 0x09A8 until bit 0 has held still for STABLE clocks. At every POST the ITF
(the firmware's self-test stage) clocks a serial transfer out through bits 1:0 of the port, so bit 0
toggles 256 times and ends where it began. The code is in the Xe10's BANK4 at F800:52C0..5326, and
F800:5395 then writes the final bit.

| constant | value | reason |
|---|---|---|
| `STABLE` | 75 000 clocks of 50 MHz, 1.5 ms | the longest run below plus 20.8 % |
| `TIMEOUT` | 250 000 clocks, 5 ms | five times the Cyclone V PLL's 1 ms maximum lock time |

The longest time bit 0 stays at the other value inside the burst, measured on the core:

| CPU Speed / CPU IO port timing | longest run |
|---|---|
| Full / Fast | 31.5 us |
| Full / Xe10 | 35.7 us |
| 16 MHz / Xe10 | 48.3 us |
| 0.5 MHz / Xe10 | 1242.0 us |

The reconfiguration core cannot be written while the PLL is unlocked, so a timeout resets the PLL
and the core.

## Doubled VSYNC length

The doubled VSYNC lasts 3 doubled lines. The GDC's 8-line pulse would become 16, and a tested
multisync CRT loses sync on that with `composite_sync=1`.

- It starts where the GDC's does, on an HSYNC leading edge. The active area and refresh do not change.
- The cut counts doubled HSYNC leading edges, not clocks, so a line length rewritten inside the pulse
  does not stretch it.
- A VSYNC that falls mid-line is cut on the fourth edge after its fall. The video cleaner re-times
  VSYNC to the HSYNC edge, so the monitor still gets 3 lines.

`tb_pc9821_vsync_cut` and `tb_pc9821_hdmi_ce` hold this. Native 24 kHz carries the GDC's own pulse,
and the 31 kHz raster is always native.
