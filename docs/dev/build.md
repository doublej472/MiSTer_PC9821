# Building the core

How to run the Quartus build, choose a build profile, and what the build does with the SDRAM pins, the
analog video and the CD-ROM. Seed sweeps and the timing and area rules are in
[`fitting.md`](fitting.md).

## Make shortcuts

```sh
make base     # apply the default 90 MHz build profile
make build    # fit the core -> output_files/z486_mister.rbf
make bench    # run the Verilator benches (BENCH=<name> runs one)
make pack PC98_DUMPS=<dir>   # build/pc98pack.bin from your own Xe10 dumps,
                             # and build/pc98pack.mem for the simulation benches
```

## The Quartus build (podman or docker)

Quartus runs in a container. `CONTAINER_RUNTIME` selects `podman` (the default) or `docker`.

**Quick check.** Any RTL change needs a Quartus compile: Verilator accepts code that Quartus rejects (for
example, non-ASCII in a comment). Use the command in [`AGENTS.md`](../../AGENTS.md#building). Its 300 s
limit stops before the fitter, so zero `^Error` lines means analysis, synthesis and map passed. **It does
not mean the design fits.**

**Full fit.**

```sh
python3 tools/build.py --detach --log <log>
python3 tools/fit/wait_build.py               # waits; exit 0 = passed, 1 = failed
```

A detached build survives a killed launcher, and `.build/quartus.status.json` holds its `state` and
`exit`. Then read `output_files/z486_mister.fit.summary`: `Total LABs` and `Logic utilization (in ALMs)`.
LABs are the binding resource, 4,191 on the device. A design that does not fit says so:

```
Error (170012): Fitter requires 4408 LABs to implement the design, but the device contains only 4191 LABs
```

**Good practice.**

- Never poll a job with `pgrep -f <its command>`: the pattern matches the polling shell itself.
- Never send build output to `/dev/null`: the verdict and the explaining error are in it.
- After an interrupted build, remove leftover containers (`podman rm -f ...`) and `.build/quartus`. Stale
  scratch masks errors.
- Each fit writes `output_files/fit-source.sha256`. Two fits whose files differ only in what you changed
  are a one-variable A/B.
- **Timing queries must load the SDC**: `create_timing_netlist; read_sdc; update_timing_netlist`, as in
  `z486_mister.clk_sys_top_setup.tcl`. Without it, `quartus_sta` invents clocks and reports phantom paths.
  STA calls the PLL outputs `general[0]` (clk_sys) and `general[1]` (the SDRAM pin clock, which has no
  register endpoints).
- `tools/fit/quartus_gui.sh` opens the GUI in the same container.

## Build profiles

`python3 build_profile.py <profile>` applies a configuration; `tools/build.py` and
`tools/fit/seed_sweep.py` take the same with `--profile <profile>`.

| profile | clk_sys = SDRAM | note |
|---|---|---|
| `base` | 90 MHz | the default and shipping build; has the MPU-PC98II MIDI card and the framework's HPS audio (ALSA) |
| `trace` | 90 MHz | the debug build: base plus the instruction trace and perf telemetry, without the MIDI card and ALSA |
| `mediumoc` | 100 MHz | overclock, SDRAM at CL3 |
| `heavyoc` | 120 MHz | overclock at the SDRAM's limit of about 120 MHz, CL3 |

`mediumoc` runs on hardware, but its seeds differ: use a sweep's best seed and hardware-test it. A 110 MHz
build has failed the hardware regression.

Override any field, or define your own configuration:

```sh
python3 build_profile.py base --no-cdrom
python3 build_profile.py --custom --clk-sys-mhz 75
python3 build_profile.py --profile-file F      # JSON or TOML
```

| option | does |
|---|---|
| `--list` | lists the presets |
| `--print-config` | prints the resolved configuration without applying it |
| `--check` | verifies that the top level, the qsf record, and the generated PLL and SDC agree |
| `--selftest` | plants disagreements; each must be caught |
| `--fit-technique SPEED` | for an A/B; every preset uses `AREA`, which frees LABs (trade T40) |
| `--gdc-write-pace N`, `--gdc-fig-pace N` | pace the graphics GDC to N ns per WRITE unit or figure dot |

GDC pacing is 0 (unpaced) in every preset. The Xe10 takes about 1401 ns for both; whether to pace is trade
T98. The `--dbg-*` options are in [`debug-instruments.md`](debug-instruments.md).

### The SDRAM clock follows from clk_sys

The SDRAM controller runs on clk_sys in every build, so there is no SDRAM clock-domain crossing. How
SDRAM_CLK leaves the chip is derived, not chosen (`profile_gen.sdram_clk_ddio`), and written into both
`z486_mister.sv` and the SDC:

| clk_sys | SDRAM_CLK | CAS latency | SDC tAC |
|---|---|---|---|
| below 100 MHz | PLL output 1, phase-shifted (`derive_sdram_phase`) | CL2 | 6.0 ns |
| 100 MHz and up | an output DDIO cell clocked by clk_sys, inverted (T/2) | CL3 | 5.4 ns |

The DDIO form cannot meet hold below about 100 MHz.

## SDRAM I/O registers

**Every SDRAM data, command and address register is an explicit I/O cell, not a fabric register that the
fitter packs into a pin.** Both packed forms crash Quartus 17.0.2's physical synthesis on some netlists
(`Internal Error: Sub-system: DTM ... dtm_node.cpp, Line: 772`), and which seeds crash moves with unrelated
changes. The cells have the same timing as packed registers.

- **Read capture** (`sdram_dq_ddio`): `dq_r` in `sdram.v` is the rising-edge half of `altddio_in`.
- **Outputs** (`sdram_out_ddio`): command, address, BA, DQM and write data leave from `altddio_out` cells with
  both halves equal. Each is loaded with the FSM's next value (`*_n` in `sdram.v`).
- **DQ output enable**: one `dont_merge` fabric register per pin, kept out of the I/O cell. Do not change
  this. An enable from a `cyclonev_ddio_oe` atom simulated and timed clean but gave a black screen on
  hardware, and enables packed into the cells still hit the crash. `build_profile.py` writes
  `FAST_OUTPUT_ENABLE_REGISTER OFF` for `SDRAM_DQ[*]` as the qsf's last such line.

Both options are on in every preset. `--no-sdram-dq-ddio` and `--no-sdram-out-ddio` build the packed forms
for an A/B.

Two checks hold this. `build_profile.py --check` forbids the atom, holds the qsf line, and checks the SDC
text rendered from the same fields (`profile_gen.DQ_CAPTURE_REGS`, `profile_gen.render_out_cut`).
`tools/check/check_sdram_pins.py`, run by every `tools/build.py` fit, fails a fit whose SDRAM pins are not
driven by the intended registers. The framework's HDMI output registers stay packed, because `sys/` is
frozen.

## Analog video

The OSD's `Analog video` field selects between converters that are compiled in. All are on in every
preset.

| field (opt-out) | builds | output |
|---|---|---|
| `vga_dbl_en` (`--no-vga-dbl`) | `pc9821_line_doubler` | each 24 kHz line twice, 49.7 kHz, for VGA monitors |
| `vga_tv_en` (`--no-vga-tv`) | `pc9821_interlacer` | the 24 kHz 640x400 picture as 480i at 15.71 kHz, or its even lines as 240p, for 15 kHz monitors and TVs |
| `yc_en` (`--no-yc`) | the framework's `sys/yc_out.sv` | S-Video or composite through the MiSTer YC board |

`forced_scandoubler=1` turns the doubler on from Native. A 31 kHz raster always leaves at 31 kHz, neither
doubled nor interlaced.

**What the analog output must keep.** The active resolution (640x400) and the refresh rate (56.42 Hz,
frame-locked; on the 15 kHz output, the field rate) are exactly the GDC raster's. Porches, sync widths,
line total, line rate, doubling and interlacing may change for monitor compatibility, with the most
compatible choice as the default. Doubled output uses a 3-line vertical sync, which some CRTs need to keep
lock. Check an analog change by eye on a real monitor: an HDMI capture cannot show analog jitter.

### The video PLL

The converters run on the video PLL's clock (`CLK_VIDEO`, `rtl/vpll`), an exact multiple of the dot rate, so
every analog pixel and sync period is a constant number of clocks. `pc9821_vpll_ctl` reprograms it at run
time, and retries when a write or a relock has not completed in 5 ms:

| setting | used when | rate |
|---|---|---|
| 24 kHz | the power-up setting | 2 x the 24 kHz dot clock |
| 31 kHz | the guest sets port `0x09A8` bit 0 | 2 x the 31 kHz dot clock |
| 15 kHz | the OSD selects the 15 kHz output on a 24 kHz raster | 75/32 x the 24 kHz dot clock (49.342 MHz) |

The settings live in `src/pc9821/video/pc9821_vclk_pkg.sv` and must agree with `VCLK_SETTINGS` in
`tools/fit/profile_gen.py` (`build_profile.py --check`). The SDC times the video domain at the fastest, 31 kHz.
Benches: `tb_pc9821_video_clk`, `tb_pc9821_crt31k_video`, `tb_pc9821_tv15k_video`, `tb_pc9821_vpll_ctl`. The
interlacer's timing is in [`video-clock.md`](video-clock.md#the-15-khz-output).

### S-Video and composite

The encoder needs `vga_tv_en`, because a TV takes only the 15 kHz output. It runs when `MiSTer.ini` sets
`vga_mode=svideo` or `cvbs`.

The core supplies no encoder settings. Main_MiSTer writes the mode, subcarrier phase increment and burst
window (`UIO_SET_YC_PAR`, sys/sys_top.v:517 `if(cmd == 'h41) begin`). It derives the increment from the
framework's own measurement of the output frame (`sys/hps_io.sv` `vid_fclks`), so the subcarrier follows the
video PLL in every setting. Main_MiSTer takes a field rate under 55 Hz as PAL; the core's 56.42 Hz fields
get NTSC, or the PAL-60 or PAL-M that `ntsc_mode` selects. The line rate, 15.714 kHz, is 0.13% under SMPTE
170M's 15 734.27 Hz.

## CD-ROM

Every preset builds the ATAPI CD-ROM drive with CD-DA; `--no-cdrom` and `--no-cdrom-audio` opt out. Turning
the CD off is a deliberate decision, never a fallback for a design that stops fitting.

`pc9821_system`'s `CDROM_EN` parameter defaults to 0 for the unit benches; the boot golden instantiates the CD
build. The drive itself is described in [`pc9821-port-status.md`](pc9821-port-status.md).

## The generated PLL and SDC

`build_profile.py` generates the PLLs and the SDC for each configuration from `tools/profile/`. The PLLs are
built by `qmegawiz` inside the Quartus container and cached under `.build/pll-cache/`. The SDRAM pin-clock
phase is derived by `tools/fit/profile_gen.py` from the SDC's own I/O model.

Never edit `rtl/pll*`, `z486_mister.sdc` or the qsf's managed block by hand. Change a template or a field, and
re-fit.
