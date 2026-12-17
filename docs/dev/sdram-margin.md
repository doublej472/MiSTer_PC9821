# SDRAM margin: the corner gate, the phase instrument and the shmoo

How the SDRAM interface's timing margin is checked, for the modules in [`sdram.md`](sdram.md). There are three tools:

- a slack record and deploy gate on every fit (section 1);
- a test-only bitstream whose SDRAM_CLK phase the guest can shift at run time (section 2);
- a DOS program that sweeps that phase under a RAM stress test (section 4). The sweep is called a shmoo.

Most changes need only section 1. Sections 2 to 6 are for re-measuring the hardware window.

## 1. The SDRAM I/O corner gate (every fit)

After every successful fit, `tools/build.py` writes `output_files/sdram_io.txt`: the worst setup and hold slack at every timing
corner, for the outputs (command, address, BA, DQM, write data) and for the DQ read capture. Look here, not only in the flow's own
timing summary, which covers the slow 100C corner and the output paths only.

`metrics.json` and each seed's `summary.txt` hold the worst of each group (`sdram_out_setup`, `sdram_out_hold`, `sdram_in_setup`,
`sdram_in_hold`), and `sdram_io_min` with `sdram_io_worst`, its group and corner. `seed_sweep.py --report` shows them as
`outS outH inS inH sdIO`. `artifact-timing.json` carries the last two.

**The gate: `--min-sdram-io NS`, default 0 ns** (`none` disables it), on `seed_sweep.py` and `remote_fit.py run`. A seed is deployable
only when `sdram_io_min >= NS`. A seed with no record is not deployable while the gate is on.

**Why 0.** The SDC's constraints are already the slowest supported part's datasheet limits (AS4C32M16SB-7: tAC 6.0 ns at CL2, tOH 2.5,
tIS 1.5, tIH 0.8), at every FPGA corner. Slack at or above 0 therefore meets every supported part's datasheet. The model leaves out board
flight time and dual-chip loading; the hardware window below measures those. Raise the floor only from shmoo data.

**What to expect.** At 90 MHz the read capture binds, never the outputs, with 0.17 to 0.37 ns to spare over four release-sweep seeds:

| DQ input delay chains | binds in | corner | `sdram_io_min` |
|---|---|---|---|
| empty | setup | slow 100C | +0.171, +0.177 ns |
| used by the fitter | hold | fast -40C | +0.372, +0.373 ns |

## 2. The run-time phase instrument (test builds only)

`python3 build_profile.py base --dbg-sdram-phase` builds the main PLL with dynamic phase shift, and a stepper the guest controls. It is off in
every preset, and refused at 100 MHz and above, where SDRAM_CLK has no phase of its own (except with `--dbg-sdram-cl2`, section 3). It is
never shipped.

One step is 1/8 of the PLL's VCO period: **154.3 ps at the 90 MHz build**. The SDC stays at the nominal phase, so every step of a sweep is
the same placement.

| port | write | read |
|---|---|---|
| 0x5FF2 | the wanted offset in signed steps, walked one at a time | the applied offset |
| 0x5FF0 | 00 keepalive, 01 +1, 02 -1, 03 nominal, 04 clear `reverted` | `0xA` in bits 7:4, then fault, reverted, busy, armed in bits 3 to 0 |

- **Auto-revert**: while armed, 100 ms without a write to either port returns the phase to nominal and sets `reverted`. A core reset also
  returns it to nominal.
- **Fault**: a step the PLL did not finish in time sets the flag and stops stepping until a core reset. The applied offset may then be off by
  one.

**Check the map report before using a build**: `z486_mister.map.rpt` must have no `Stuck at` line for a `sdph_dps` or `u_sdph` register.
Quartus ignores an initializer on an output port, so a status flag written that way becomes a constant and the instrument never steps. Every
instrument register is therefore an internal one driving its port ([the rule](policies.md#the-rules-that-bind-every-change)).

The parts are `pc9821_sdram_dps` (on the PLL's scan clock) and `pc9821_sdram_phase_ctl` (on clk_sys). `tb_pc9821_sdram_phase` tests both
against a PLL model. With the option off nothing is built.

## 3. The 100 MHz CL2 test point (tRCD/tRP versus the I/O window)

CL2 at 100 MHz failed on hardware. Two more test options build a pair of bitstreams that tell why: `--dbg-sdram-cl2` keeps CL2 and the
phase-shifted clock at any frequency, and `--dbg-sdram-trcd-cycles N` forces tRCD and tRP to N cycles.

| build | profile arguments | tRCD/tRP at 100 MHz |
|---|---|---|
| `cl2-100-trcd2` | `--custom --clk-sys-mhz 100 --dbg-sdram-cl2 --dbg-sdram-trcd-cycles 2 --dbg-sdram-phase` | 20 ns, below the -7 part's 21 ns |
| `cl2-100-trcd3` | `--custom --clk-sys-mhz 100 --dbg-sdram-cl2 --dbg-sdram-trcd-cycles 3 --dbg-sdram-phase` | 30 ns, legal |

A timing-table fault fails at every phase. An I/O fault fails only outside the window. So:

| result | cause |
|---|---|
| `trcd3` has a usable window, `trcd2` has none | tRCD/tRP |
| both have the same narrow or empty window | the I/O window |
| both are wide | neither; look at the placement |

One trap: single-dword reads do not test the 20 ns. In `trcd2` their first READ is delayed one clock for tRAS, so it comes 30 ns after the
ACT, as in `trcd3`. Line fills and writes do run at 20 ns. A difference that only single-dword reads show is not a tRCD result.

`build_profile.py` refuses an N that `sdram.v` cannot run. At 100 MHz CL2 that is 1, and 5 or more.

## 4. The DOS program: `tools/hwprobe/sdshmoo`

```
make -C tools/hwprobe sdshmoo/sdshmoo.com
SDSHMOO [lo [hi [passes [maxMB [stop]]]]]        (in DOS; defaults -36 36 1 0 4)
```

Run it from freshly booted plain DOS, with no HIMEM or EMM386: it uses all extended memory directly, and overwrites it. Reboot afterwards.

It starts at step 0 and walks outward: +1, -1, +2, -2 and so on. Each direction stops after `stop` consecutive failing steps, or at `lo` or
`hi`. Step 0 is repeated at the end (FINAL). Each step runs nine patterns over every byte of extended memory, and counts errors per chip, DQ
bit and pattern.

- **`lo` and `hi` bound the walk; they do not select steps.** `SDSHMOO e e 3` runs every step from 0 to e.
- **A run is `passes` x (steps + 1) pattern sets.** One 96 MB pass takes about 4 min at 90 MHz, so `SDSHMOO 0 0 20` is 40 passes, about 2 h
  40 min.
- **Results go to `SDSHMOO.TXT`**, closed after every step. A `BEGIN` with no `STEP` is a hang.
- The program's own code and counters run from GVRAM, so at a bad phase only the test touches the SDRAM. A 64 KiB canary catches stray
  writes.
- On a build without the instrument it runs the patterns at nominal only, as a plain RAM test.

Decode with:

```
python3 tools/hwprobe/sdshmoo/sdshmoo_decode.py SDSHMOO.TXT --step-ps 154.32 [--need-ns 1.0]
```

It prints every step, the passing window for the module and for each chip, and a verdict: PASS exits 0, FAIL 1, INCONCLUSIVE 3. A step counts
only when the phase read back (`rb`) equals the requested step. A `fault`, a step not applied, or a window too narrow whose edge was never
reached makes the run INCONCLUSIVE, as does a nominal-only run.

`USERDISK_SDPH=1` runs the control path in the [userdisk simulation](testing.md#the-userdisk-instrument). No phase moves there; the model
only counts steps.

## 5. Run procedure (needs card time on both test cards)

Follow the [hardware-test rules](mister-testing.md#rules-for-testing-on-a-mister).

1. **Builds**, with `remote_fit.py` and `--seeds 2-4` each: `base --dbg-sdram-phase`, and the two builds of section 3. Optional: 95 MHz
   (`--custom --clk-sys-mhz 95 --dbg-sdram-phase`).
   - Take the seed with the best `pll_hdmi`. Its floor applies; the SDRAM I/O floor does not apply to an off-nominal test build.
   - At 90 MHz prefer a seed whose read capture binds as the shipped seed's does. At 100 MHz use the same seed number for both builds, so
     that only tRCD/tRP differs.
   - Keep each `sdram_io.txt` beside the results, and do the map report check of section 2.
2. **Disk**: a copy of a plain-DOS image with no memory manager, ending at the prompt, with `SDSHMOO.COM` in its root. Set the OSD RAM size to
   the largest the module allows: 96 MB on a 128 MB module, so both chips are tested.
3. **Baseline**: load the 90 MHz build under a zreg name ([how](mister-testing.md#deploying-and-loading-a-core)). The program's header must show
   `st=A0`; `A8` is a `fault`, and the build cannot step. Run `SDSHMOO 0 0 10`, 20 nominal passes. It must report zero errors. Reboot.
4. **The 90 MHz sweep**: `SDSHMOO -36 36 1 0 4`. Reboot, fetch `SDSHMOO.TXT` and decode it. Then confirm both edges with 3 passes:
   `SDSHMOO Ldn-1 Lup+1 3 0 1`, where Ldn and Lup are the last passing steps below and above 0.
5. **The 100 MHz test point**: the same sweep on both section 3 builds, the DE10-Nano card first. The step size depends on the clock (the
   fit report's `PLL VCO Frequency`):

   | clk_sys | `--step-ps` | sweep |
   |---|---|---|
   | 90 MHz | 154.32 | -36..36 |
   | 95 MHz | 131.58 | -42..42 |
   | 100 MHz | 312.5 | -16..16 |

6. **Both cards**: steps 3 to 5 on the MiSTer Pi card (its bundled 128 MB board) and on the DE10-Nano card (a 128 MB XS-DS v3.0 module, 2 x
   Etron EM63B165TS-6SG).
7. **Warm soak** (optional): cover the card for 30 minutes of `SDSHMOO 0 0 200`, then repeat the two edge steps. The shift of each edge is the
   temperature coefficient.

## 6. Criteria, for the supported set

The set is the one in [`sdram.md`](sdram.md), plus the MiSTer Pi's bundled board. The slowest part's figures are already in the SDC, so the
criteria reserve no margin for parts outside it. Those include low-power parts (even the AS4C32M16SC, which is rated at 133 MHz), remarked or counterfeit parts, and boards that load the bus
more than a dual-chip 128 MB board.

- **Ship at 90 MHz**: on both cards, at least **1.0 ns of passing window on each side** of the shipped phase (7 steps), zero errors at nominal
  over 20 passes, and FINAL clean. The 1.0 ns covers a hot module and supply (about 0.85 ns) plus PLL quantisation and jitter (0.15 ns). If the
  two cards' edges differ, the window they share must still give 1.0 ns.
- **Re-centre** when both cards have at least 2.5 ns in total but one side is under 1.0 ns: move `--sdram-phase-ps` to the centre of the shared
  window. That is a new placement, so rerun the regression and the load screen.
- **Frequency margin**: 95 MHz must pass the nominal step on both cards.
- **A failure confined to one DQ bit** is a board fault to document, not a core change.

## 7. Results

**PASS at 90 MHz on both cards**, with at least 2.78 ns of passing window on each side of the shipped phase. No re-centre is needed.

The build was `base --dbg-sdram-phase`, seed 3: nominal phase 7263 ps, `sdram_io_min` +0.372 ns, binding in hold at the fast -40C corner. RAM size
was 96 MB, so both chips were tested.

| run | the DE10-Nano card | the MiSTer Pi card |
|---|---|---|
| nominal, 20 passes | zero errors | not run |
| sweep, 1 pass per step | -19..+26 (-2.932 / +4.012 ns) | -23..+24 (-3.549 / +3.704 ns) |
| edges, 3 passes per step | -18..+20 (**-2.778 / +3.086 ns**) | -23..+23 (**-3.549 / +3.549 ns**) |
| FINAL | pass | pass |

- The 3-pass figures count: the edges are statistical, and a single pass reads wider.
- Beyond each edge, several bits or whole byte lanes fail, so neither card has a one-bit board fault.
- The 1-pass sweeps hung two or three steps past the window. Expect this that far out.
- A window belongs to one bitstream ([`sdram.md`](sdram.md#timing-rules)).

**PASS at 95 MHz nominal on both cards** (`SDSHMOO 0 0 6`, 96 MB, zero errors). The decoder prints INCONCLUSIVE for a nominal-only run; the
frequency criterion is the nominal step alone. The build was seed 3, `sdram_io_min` +0.250 ns.

### Still open

`todo/memory/sdram-margin-cl2.md` tracks both.

- **The 100 MHz test point** (section 3): the first `cl2-100-trcd2` and `cl2-100-trcd3` builds had a stuck `fault` flag and never reached SDSHMOO
  on the DE10-Nano card. The rebuilt pair has not been run.
- The warm soak (section 5, step 7) was not run.
