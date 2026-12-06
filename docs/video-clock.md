# Video clock: the dot clocks, the video PLL settings and the 0x09A8 switch

The evidence and derivations behind `src/pc9821/video/pc9821_vclk_pkg.sv`,
`pc9821_vpll_ctl.sv` and `pc9821_video_out.sv`. The overview is in
[`pc9821-port-status.md`](pc9821-port-status.md#pixel-clock); the crossings in
[`clock-domains.md`](clock-domains.md).

## Dot clocks and the video PLL settings

The video PLL is a fractional-N PLL on the 50 MHz reference with N bypassed and C0 = 24:
CLK_VIDEO = 50 MHz x (M + K/2^32) / 24, and every dot clock is CLK_VIDEO / 2. A switch rewrites
only M and K: the framework's reconfiguration core cannot be trusted with a C counter
(`sys/pll_cfg/pll_cfg_hdmi.v` writes physical counter 5 whatever counter the write selects).

**Legal range.** K/2^32 must stay inside 0.05..0.95: Quartus 17.0's PLL generator rejects a
setting outside it ("The specified configuration creates a fractional multiplication factor
outside of the legal range (0.05 to 0.95)", and for K = 0 "gui_frac_multiply_factor 0 is out of
range: 1-4294967295"). An integer M on the fractional loop (M 16, K 0, C0 19, exactly 800/19 MHz)
shows no picture on about 3 % of core loads (5 of 171). No legal setting
makes 800/19 MHz exactly (M + K/2^32 = 16 x C0 / 19 is an integer when 19 divides C0, otherwise a
repeating binary fraction); C0 24 puts both settings' fractions in range with the 24 kHz clock
closest to 800/19 MHz at 16 fraction bits.

| raster | nominal | M, K | result |
|---|---|---|---|
| 24 kHz (0x09A8 bit 0 clear) | 400/19 MHz = 21.052 632 MHz | 20, 0x35E5_0000 | 50 MHz x (20 + 13797/65536) / 48 = 21 052 630.74 Hz, -0.040 ppm (VCO 1010.53 MHz, fraction 0.2105) |
| 31 kHz (0x09A8 bit 0 set) | 25 168 031 Hz, measured | 24, 0x294C_0000 | 50 MHz x 1583436/65536 / 48 = 25 168 037.41 Hz, +0.255 ppm (VCO 1208.07 MHz, fraction 0.1613) |

**24 kHz.** 400/19 MHz is the modelling assumption; the in-tree corroboration is the raster (the
probed horizontal blank 208/848 = 24.53 % of a line, [`gdc.md`](gdc.md#gdc-status-port-0x60-bit-duties-and-bit-6-phase)).
`docs/probes/CRT31K.TXT`'s 24 kHz rows read 21 051 001 Hz against the ARTIC's nominal 307 200 Hz;
the decoder takes 21 052 600 Hz as the ARTIC calibration, so those rows check the method, not this
rate.

**31 kHz** is the Xe10's separate oscillator: `docs/probes/CRT31K.TXT` `RUN frames=70
ticks=306930` with the BIOS 31 kHz master SYNC (800 x 449) is a 70.0616 Hz frame, 25 168 031 Hz
once the ARTIC is calibrated by the same run's 24 kHz rows (`tools/hwprobe/crt31k/crt31k_decode.py`).
A VGA-class 25.175 MHz part (-276 ppm), not NP2kai's `{25260000 / 8, ...}` (`io/gdc.c:36`, whose
comment says the 31 kHz clock is unknown): the capture outranks NP2kai. The +0.255 ppm is below the
capture's ~3 ppm ARTIC resolution.

**Fraction bits.** Every K is a multiple of 2^16, which the dot enable (`pc9821_dot_ce`, NUM/DEN)
carries exactly: at 90 MHz the 24 kHz rate is 6622585/28311552 and the 31 kHz rate
7917180/28311552 (a 26-bit accumulator). The video clock and clk_sys come from the same 50 MHz
reference, so equal rationals keep the crossing FIFO's fill from drifting. No integer M/N/C comes
within 54 ppm of 25.168 MHz with the PFD in range (M 151 / N 10 / C 30 is closest, at the 5 MHz PFD
floor), hence fractional-N. The PLL is generated at the 24 kHz setting (`VPLL_GEN_31 0`) and the
SDC times the video domain at the 31 kHz period (`tools/profile/z486_mister.sdc.in`).

## The 0x09A8 stability window (STABLE)

At every POST the ITF clocks a 3-byte serial transfer out through bits 1:0 of 0x09A8, four times
(Xe10 BANK4 code at F800:52C0..5326, Xe at F800:553E..55A4; the Xe10 retries while bit 7 reads 1),
then writes the bit from the memory switch (F800:5395 / 55EF): 256 edges of bit 0 that end where
they began on a 24 kHz machine. The machine switches between two oscillators there with nothing to
relock. The longest time bit 0 stays at the other value inside the burst, measured on the card
with the reset-sync monitor (the Xe10's last run, through 16 `out 0x5F` before the final write, is
the longest):

| machine | setting | longest run |
|---|---|---|
| Xe10 | Full / Fast | 31.5 us |
| Xe10 | Full / Xe10 timing | 35.7 us |
| Xe10 | 16 MHz / Xe10 timing | 48.3 us |
| Xe10 | 0.5 MHz / Xe10 timing | 1242.0 us |
| Xe | Full / Fast | 2.9 us |
| Xe | 0.5 MHz / Xe10 timing | 244.0 us |

STABLE = 75 000 clocks of the 50 MHz reference = 1.5 ms, the worst run plus 20.8 %. TIMEOUT =
250 000 clocks (5 ms) is five times the Cyclone V PLL's 1 ms maximum lock time (tLOCK, device
datasheet); the reconfiguration core cannot be written while the PLL is unlocked (`pll_cfg_hdmi`
holds waitrequest high), so a PLL and core reset is the way back.

## Doubled VSYNC length

Replayed through the line doubler, the GDC's 8-line VSYNC pulse becomes 16 doubled lines (322 us)
of serrated composite sync, on which a Samsung SyncMaster 795DF (31-165 kHz) loses sync with
MiSTer.ini `composite_sync=1`, where a 3-line pulse holds (tested on that monitor). So the doubled
VSYNC starts where the GDC's does (on an HSYNC leading edge) and lasts 3 doubled lines; the active
area and the refresh stay exact. Native 24 kHz carries the GDC's own pulse; the 31 kHz raster
(31.46 kHz lines) is always native.
