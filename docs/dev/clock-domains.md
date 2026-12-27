# Clock domains and the crossings between them

This is the map of every clock domain, every signal that crosses between two, and the constraint that
guards it. Read it before adding a crossing. The IDs (V1, A7, P1, ...) are stable: proofs, constraints
and benches cite them.

**Adding or changing a crossing:**

1. Use a mechanism from [the list below](#how-a-crossing-is-made-safe).
2. Add a row here. Update `tools/timing/cdc_baseline.json` from a fit with
   `tools/fit/check_cdc_fit.py --fit PATH --write`, and commit it with the change.
3. Register any SDC exception in `tools/timing/sdc_exceptions.tsv`. A new `clk_sys` <-> `clk_vid`
   endpoint also needs an entry in `XEND_WHITELIST` of `tools/fit/check_sdc_exceptions.py`.

The constraints are in `sys/sys_top.sdc` (framework, frozen) and `z486_mister.sdc`. The second is
generated from `tools/profile/z486_mister.sdc.in`, called "the template" here.

## The domains

| Clock | Source | Rate | What runs on it |
|---|---|---|---|
| `clk_sys` | main PLL output 0 | 90 MHz (`base`) | the platform, the SDRAM controller, `hps_io`, the debug UART |
| `cpu_clk` | `clk_sys` through the gate in `pc9821_cpu_clk` | clk_sys, enabled by `cpu_ce` | z486 only |
| `CLK_50M` (`FPGA_CLK2_50`) | 50 MHz pin | 50 MHz | PLL references, `pc9821_vpll_ctl`, `pll_cfg_hdmi` |
| `CLK_VIDEO` (`clk_vid`) | video PLL output 0 | see below | `pc9821_video_out`'s read side, the video converters, the framework's video input |
| `CLK_AUDIO` (`clk_audio`) | framework `pll_audio` | 24.576 MHz | CD audio output side, the mixer, filters and volume, the framework's `audio_out` |
| `PC9821_SDRAM_CLK` | generated clock on the `SDRAM_CLK` pin | clk_sys, shifted or inverted | the SDRAM chip only |
| `pll_hdmi` | framework HDMI PLL | 148.54 MHz | the scaler, HDMI OSD, shadow mask (frozen) |
| `spi_sck`, `hdmi_sck`, `h2f_user0_clk`, `FPGA_CLK1/3_50` | framework and HPS | 100, 10, 100, 50 MHz | the HPS SPI side, HDMI I2C, the HPS bridge (frozen) |

`CLK_VIDEO` runs at 42.105261 MHz for 24 kHz pictures, 50.336075 MHz for 31 kHz and 49.342103 MHz for the
15 kHz output. It is twice the dot clock, or 75/32 of the 24 kHz dot clock in the 15 kHz setting.
`pc9821_cpu_bus_bridge` runs on `clk_sys`, so it catches pulses in the cycles where the CPU's clock is
off.

## How a crossing is made safe

| Term | Meaning |
|---|---|
| 2FF | a two-flop synchroniser: `src/common/synchronizer.sv`, or a pair marked `SYNCHRONIZER_IDENTIFICATION` |
| held vector | the source holds a whole word until the destination has taken it: `cdc_vector_handshake_continuous` |
| Gray pointer | a counter that changes one bit per step, through 2FF |
| quasi-static | a setting that changes only when the user or the HPS edits it, read raw |

Never read a multi-bit word raw unless every mix of its old and new bits is harmless. Neighbouring codes
can differ in several bits.

Every core crossing is sound by its mechanism. V7, V8 and A15 are raw crossings into frozen framework
logic; their worst case is stated. Proofs named below are in `tools/formal/` and explained in
[`testing.md`](testing.md#clock-domain-crossing-proofs).

## Video (`clk_sys` <-> `clk_vid`)

Both clocks come from the 50 MHz reference, so TimeQuest relates them by their edges. They are not in an
asynchronous group. The template bounds every path and drops the hold checks:

```
set_max_delay -from $pc9821_clk_sys -to $pc9821_clk_vid 19.866   # one 31 kHz video period
set_max_delay -from $pc9821_clk_vid -to $pc9821_clk_sys 11.111   # one 90 MHz clk_sys period
set_false_path -hold -from $pc9821_clk_sys -to $pc9821_clk_vid
set_false_path -hold -from $pc9821_clk_vid -to $pc9821_clk_sys
```

"Max-delay" in the table means these four lines. 19.866 ns is the fastest video clock. The PLL is
generated at the slower 24 kHz rate, so the template declares its output clock again at the 31 kHz ratio.
`render_sdc` in `tools/fit/profile_gen.py` computes the values.

| ID | From -> to | Signals | Mechanism | Constraint |
|---|---|---|---|---|
| V1 | `clk_sys` -> `clk_vid` | the 27-bit dot word | 16-entry dual-clock FIFO in M10K | none through the RAM; its ports are timed separately |
| V2 | `clk_sys` -> `clk_vid` | FIFO write pointer `wgray` | Gray pointer through `wg_s1`, `wg_s2` | max-delay |
| V3 | `CLK_50M`, `clk_sys` -> `clk_vid` | `vclk_15`, `vclk_31`, `vid_rst`; `dbl_on`, `prog_on`, `deflicker[1:0]`, `h_off[3:0]`, `v_off[3:0]` | 15-bit 2FF (`lv_s1`, `lv_s2`) | asynchronous group for the first three; max-delay for the `clk_sys` signals |
| V4 | `clk_sys` -> `clk_vid` | OSD `ar`, `scale`, `VGA_SL` | quasi-static; `ar` and `scale` take one register | max-delay |
| V5 | `clk_vid` or `pll_hdmi` -> `clk_sys` | `HDMI_TX_VS` | `vs_d0` to `vs_d2` with a stability filter, and `vsd`, `vsd2` | max-delay; named false path for the `pll_hdmi` leg |
| V6 | `clk_sys` <-> `clk_vid` | the FIFO's fill level | both sides run at the same rational dot rate | bench `tb_pc9821_video_clk` |
| V7 | `clk_sys` -> `clk_vid`, framework | framework settings | none: raw, HPS-paced | max-delay, `sys_top.sdc`'s cuts and `XEND_WHITELIST` |
| V8 | `clk_vid` -> `clk_sys`, framework | `video_calc` counters, aspect words, `sl_r`, `sync_fix` polarity | none: raw, HPS-paced | max-delay and `XEND_WHITELIST` |
| V9 | `clk_sys` -> `clk_vid` | MT32-Pi display on/off, `lcd_on` | 2FF (`lcd_on_sync`) | max-delay and `XEND_WHITELIST`; `tb_pc9821_mt32pi_lcd` |

- **V1, V2.** The reader takes an entry only after the write pointer covering it has crossed. The FIFO
  re-centres 8 entries behind the writer (`PRIME`). `check_cdc_video_fifo.py` proves that every word taken
  is the next one written, with at most one write per `clk_vid` period.
- **V3.** `vclk_15` and `vclk_31` change only while `vid_rst` is high, so the FIFO is flushed whenever the
  read pattern changes between every other clock and 32 of 75. `deflicker`, `h_off`, and `v_off` are
  software-paced OSD fields sampled once per frame at `ev`; every encoding is valid, so an edge-aligned
  skew lasts at most one frame (17.7 ms).
- **V4.** Every code of both fields is a valid setting. The worst case is one frame with a wrong aspect,
  scale or scanline setting while the user edits the OSD.
- **V6.** The fill wobbles around `PRIME` but never drifts. A PLL switch flushes and refills.
- **V7.** The words are `gamma_en`, the OSD configuration, the frame-buffer and scaler settings
  (`LFB_EN`, `HDMI_PR`, `FREESCALE`, `lowlat`, `videow`, `state`, `ascal|i_mode`), `cfg_done`, and the YC
  encoder's settings. The worst case is one frame of mixed settings.
- **V8.** The HPS re-polls, so a torn read is one wrong sample.

## Audio (`clk_sys` <-> `CLK_AUDIO`)

`sys_top.sdc` puts `pll_audio` in its own exclusive group, so these paths are not timed. "Group" in the
table means that. The mechanism alone makes each crossing safe.

| ID | From -> to | Signals | Mechanism | Guarded by |
|---|---|---|---|---|
| A1 | `clk_sys` -> `CLK_AUDIO` | PC-9801-86 samples, 40 bits | held word with toggle and acknowledge (`pc9821_sample_cdc`) | group; `tb_pc9821_pcm86_cdc`; `check_cdc_sample.py` |
| A2 | `clk_sys` -> `CLK_AUDIO` | `speaker_out` | 2FF | group |
| A2b | `clk_sys` -> `CLK_AUDIO` | `beep_on`, the beeper's gate | 2FF | group; `tb_pc9821_beeper` |
| A3 | `clk_sys` -> `CLK_AUDIO` | `beep_vol[1:0]`, port 0x871E bits 3:2 | part of A7's word | group; `tb_pc9821_audio_level_cdc` |
| A4 | `CLK_AUDIO` -> `clk_sys` | the 44.1 kHz toggle `clk_44100` | `clk_d1`, `clk_d2`; accepted when both agree | named false path to `clk_d1`; group |
| A5 | `clk_sys` -> `CLK_AUDIO` | CD audio samples | held vector (`audio_cdc`) | group |
| A6 | `CLK_AUDIO` -> framework | `core_audio_l/r` | not a crossing: the same clock | none needed |
| A7 | `clk_sys` -> `CLK_AUDIO` | all volume levels, one 29-bit word | held vector (`level_cdc` in `pc9821_audio_mix`) | group; `tb_pc9821_audio_level_cdc` |
| A8 | `clk_sys` -> `CLK_AUDIO` | machine reset to the MT32-Pi link, `reset_hold` | a level held until A13 returns it, 2FF | group; `tb_pc9821_mt32pi_link` |
| A9 | `clk_sys` -> `CLK_AUDIO` | MT32-Pi synth, ROM and SoundFont requests | held vector (`req_cdc`) | group; `tb_pc9821_mt32pi_link` |
| A10 | `CLK_AUDIO` -> `clk_sys` | `mt32_available` | 2FF (`avail_sync`) | group; `tb_pc9821_mt32pi_link` |
| A11 | user port -> `CLK_AUDIO` | the Pi's I2C and I2S pins | sampled; accepted when two samples agree | asynchronous inputs |
| A12 | `clk_sys` -> user port | MIDI output on `USER_OUT[1]` | an output pin, 31250 baud | output pin |
| A13 | `CLK_AUDIO` -> `clk_sys` | the acknowledge that clears `reset_hold` | 2FF (`reset_ack_sync`) | group; `tb_pc9821_mt32pi_link` |
| A14 | `CLK_AUDIO` -> `clk_sys` | the Pi's display and mode toggles with a 4-bit code | held vector (`ev_cdc`) | group; `tb_pc9821_mt32pi_lcd` |
| A15 | `CLK_AUDIO` -> `clk_vid`, framework | the Pi's display RAM, `lcd_sz`, `mt32_available` | dual-clock M10K; the two bits are raw | the template's asynchronous group |

- **A1.** Each value arrives two to three `CLK_AUDIO` edges after its `clk_sys` edge. A value that changes
  during the round trip waits for the acknowledge.
- **A2b.** Skew against `speaker_out` can give the tone's first or last `CLK_AUDIO` cycle the wrong level,
  for 40 ns.
- **A4.** This pair has no synchroniser attribute, and its first stage also feeds the agree compare. It is
  a filtered chain, not a plain 2FF. The rest of the CD audio ring stays on `clk_sys`.
- **A3, A7.** The levels are codes whose neighbours differ in several bits, so a raw read could pick a
  level nobody selected. The word is `{out_level, vol_mt32, beep_vol, ~snd86_level, vol_cd_l, vol_cd_r,
  ~beep_level}`. The inverted fields make the all-zero power-up word read 0 dB for the PC-9801-86 and the
  beeper level, and Off for the CD. It reads mute for `beep_vol` until the first crossing, under 1 us.
- **A8, A13.** A reset of three `clk_sys` clocks or more always reaches the Pi
  (`check_cdc_mt32pi_link.py`). The core's machine reset is at least that long. A one-clock reset can be
  lost if the previous acknowledge is still high.
- **A14.** Each toggle arrives exactly once if two toggles of one bit are at least 20 `CLK_AUDIO` edges
  apart (same proof). The Pi's are milliseconds apart.
- **A15.** The worst case is one wrong overlay pixel for one frame, or the overlay's edge one pixel off
  when a bit changes.

## PLL configuration and the relock path

| ID | From -> to | Signals | Mechanism | Guarded by |
|---|---|---|---|---|
| P1 | `clk_sys` -> `CLK_50M` | `core_31k` (0x09A8 bit 0), `video_tv_on` (OSD 15 kHz) | two independent 2FF pairs, `c31_s` and `c15_s` | `sys_top.sdc`'s exclusive group; `check_cdc_vpll_req.py` |
| P2 | `vpll` -> `CLK_50M` | `vpll_locked` | 2FF (`lock_s`) | the same group |
| P3 | `CLK_50M` -> `vpll` | `reconfig_to_pll`, `reconfig_from_pll` | the vendor's reconfiguration interface | `tb_pc9821_pll_cfg_lockstep` |
| P4 | PLL relock -> `clk_vid` | `vid_rst`, from `busy` | P1, P2 and V3 | `tb_pc9821_vpll_ctl`, `tb_pc9821_crt31k_video`, `tb_pc9821_video_reprogram` |

**P1's limit.** The 15 kHz request is a `clk_sys` register, so its decode cannot glitch. But if
both requests change on the same `clk_sys` edge, they can resolve apart for one `CLK_50M` clock and name a
third mode. The `STABLE` filter stops that from being programmed, unless the double change lands on the
filter's last clock. `check_cdc_vpll_req.py` proves the single-change case and records this
counterexample.

**Why a relock cannot corrupt the picture.**

1. `pc9821_vpll_ctl` raises `busy` and changes `vclk_31` or `vclk_15` on the same edge.
2. `busy` reaches the video side in at most two old `clk_vid` clocks and flushes the FIFO. The PLL is
   reprogrammed only after several more 20 ns clocks.
3. While flushed, the read pointer follows the write pointer, so the FIFO cannot overrun.
4. `busy` falls after 4096 `CLK_50M` clocks (81.9 us) of continuous lock. The reader then waits for eight
   fresh dots.
5. If a write or the lock takes longer than `TIMEOUT` (5 ms), the controller resets the PLL and programs
   it again, with `busy` still high.

A request that arrives during the sequence waits in `c31_s` or `c15_s`. `busy` stays high across the
second sequence.

## SDRAM (`clk_sys` -> `PC9821_SDRAM_CLK`)

The controller runs on `clk_sys`, so there is no crossing inside the chip. The SDRAM chip gets a forwarded
clock.

| ID | From -> to | Signals | Mechanism | Constraint |
|---|---|---|---|---|
| S1 | `clk_sys` -> the SDRAM chip | address, command, mask and write data | output DDIO cells against the shifted or inverted `SDRAM_CLK` | `create_generated_clock PC9821_SDRAM_CLK`, `set_output_delay` |
| S2 | the SDRAM chip -> `clk_sys` | `SDRAM_DQ` into `dq_r` | the rising half of an input DDIO cell | `set_input_delay` and a setup-2 multicycle |

Keep S2's `set_multicycle_path -setup 2`. The controller consumes the first edge at or after the data, and
the clock paths to the pin and to `dq_r` differ by 5.293 ns. A single-cycle check pairs the wrong edge and
reports a false -8.0 ns. The hold check stays at its default on purpose; the template explains why.

## The gated CPU clock (`clk_sys` -> `cpu_clk`)

`cpu_clk` has the same edges as `clk_sys`, only fewer. Timing analysis carries `clk_sys` through the gate,
so metastability is not a concern. Lost pulses are. `pc9821_cpu_bus_bridge` therefore holds every
one-cycle pulse into z486 until the CPU's next enabled edge, and the DMA snoop has back-pressure.

A new module on `cpu_clk`, or one that uses `cpu_ce`, must go through the bridge.
`tools/check/check_cpu_domain.py` fails otherwise.

**The enable into the clock-control block.** The block registers its enable on the falling edge of
`clk_sys`. Quartus 17.0 times that path as a rising-edge capture, so it allows a full 11.111 ns where the
silicon has half. An enable driven straight from a rising-edge register can be routed too slowly and still
pass timing. Such a build boots at CPU Speed Full and hangs at every lower speed.

`pc9821_cpu_clk` therefore registers the enable on a falling edge first (`ce_fall`), one cycle ahead. The
real path is then a full period, and the timed one is half a period. Keep this structure: rule 4 of
`check_cpu_domain.py` checks it, and `tb_pc9821_cpu_clk` shows it works for routes up to 10.5 ns. Without
it, 6 ns fails.

## The framework and the HPS side (frozen)

`hps_io` has its own input synchronisers, and the core uses only its `clk_sys` outputs. `sys_top.sdc` puts
`spi_sck`, `hdmi_sck`, `h2f_user0_clk` and `FPGA_CLK1/2/3_50` in exclusive groups, which cuts every path from
them. The template puts `pll_hdmi`, `pll_audio` and all of those clocks in an asynchronous group against
the video clock.

The template also cuts paths from the `hps_io|status` and `sdram_sz` registers, because they change only
at the HPS's pace. Paths into those registers stay timed: the strobe that loads them also advances the
byte counter. `img_size` stays timed as well.

## Quasi-static levels

These cross raw, by MiSTer convention, and none needs a synchroniser:

- **OSD video fields:** `status[23:22]` (aspect), `status[46:45]` (scale) and `status[83:82]` (scanlines).
  See V4.
- **The framework's gamma table** (`gamma_fast`). `hps_io` writes it on `clk_sys`, one byte at a time, and
  the video side reads it on `clk_vid`. Every entry is a valid value, so the worst case is one pixel on the
  old curve. The write port uses the same `clk_sys`, carried on the framework's `gamma_bus`.

These do **not** cross raw, because a mixed value would matter:

- **The analog video field,** `status[81:80]`: synchronised as `dbl_on` and `prog_on` (V3) and as the 15 kHz request (P1).
  `prog_on` also follows the guest's `video_200` (`z486_mister.sv`); the interlacer takes a change only at a source
  frame's first DE ([`video-clock.md`](video-clock.md#the-15-khz-output)).
- **The Audio page:** `status[75:73]` (PC-9801-86), `status[78:76]` (Beeper) and `status[66:64]` (CD audio)
  travel in A7's word, with at most 0.31 us of latency.
- **`beep_vol`:** guest software can change it at any time, and codes 1 and 2 differ in both bits. See A3.

## What checks this map

| Check | What it holds |
|---|---|
| `python3 build_profile.py --check` | the generated SDC matches the template |
| `tools/fit/check_sdc_exceptions.py` | every exception is registered; `--fit` judges a fit's counts and endpoints |
| `tools/fit/check_cdc_fit.py --fit` | a fit's crossings match `tools/timing/cdc_baseline.json` |
| `tools/check/check_cpu_domain.py` | the gated CPU clock rules |
| `tools/formal/check_cdc_*.py` | V1, V2, A3, A5, A7, A8, A9, A13, A14 and P1 |
| `tools/testing/check_4state_xlock.py` (needs iverilog) | nothing locks up on unknown power-up values |

A fit's TimeQuest report should also show `Unconstrained Clocks 0`.

**Not covered:** the real PLL's lock time and output while it relocks, the framework's internal crossings,
and where a seed places the synchroniser flops.
