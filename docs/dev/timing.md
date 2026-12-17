# Timing: where the critical paths are

This page is for anyone who changes timing-critical RTL. It says where the slow clk_sys paths are at the
shipping 90 MHz, which tools find them, and which cuts the design already takes. Code comments cite the
cuts by the names used here.

Every preset runs past timing closure ([`fitting.md`](fitting.md), "Timing and area facts"). The
platform, the SDRAM controller and, through a clock gate, the CPU all run on clk_sys.

## Current numbers (`base`, 90 MHz)

Six seeds of the current CPU (census sweep `z6dsp-6f450ba1c-20261212-122517`):

| | |
|---|---|
| clk_sys setup slack (slow 100 C model) | -5.13 to -5.63 ns |
| framework `pll_hdmi` setup slack | -0.36 to +0.18 ns; 5 of 6 seeds clear the -0.35 ns deploy floor |
| LABs | 4,189 to 4,191 of 4,191 |
| ALMs needed | 41,369 to 41,456 |

The slowest paths need 16.2-16.7 ns, or about 60-62 MHz. clk_sys hold and the SDRAM pins are positive at
every corner. Seeds of unchanged source differ by about 1 ns of worst slack (WNS) and 30-50 LABs, so
compare builds with a seed sweep per side ([`fitting.md`](fitting.md), "Seed sweeps").

## Always load the SDC before a timing query

Run `create_timing_netlist; read_sdc; update_timing_netlist` in every `quartus_sta` session before any
report. Without it, STA invents clocks and reports false cross-domain "worst paths".
`z486_mister.clk_sys_top_setup.tcl` is the minimal correct session; it lists the 80 worst clk_sys paths.

- `general[0]` is clk_sys: the platform, the SDRAM controller and the gated CPU.
- `general[1]` is the SDRAM pin clock, the source of `PC9821_SDRAM_CLK`. It clocks no registers.
- The fit summary shows the slow 100 C corner. The slow -40 C corner can be about 0.3 ns worse. Judge by
  the worst corner.

## The tools

The Tcl scripts run after a fit. Pass the absolute path as `QUARTUS_POST_STA_TCL` to `tools/build.py` or
`tools/fit/seed_sweep.py`. For a remote fit, copy the script to the fit host and use
`--remote-env QUARTUS_POST_STA_TCL=...`. Output lands in each seed's `output_files/`.

| Tool | Use |
|---|---|
| `tools/timing/census.tcl` | writes the path census, `output_files/census/` |
| `tools/timing/census.py` | sorts the census into the cones below |
| `tools/timing/cen_census.py` | finds failing paths whose two ends share a clock enable |
| `tools/timing/p0.py` | measures the memory-map decode (P0) |
| `tools/timing/pathchain.py` | parses a `report_timing` file into node chains |
| `tools/timing/hdmi_place.tcl`, `hdmi_place.py` | show where the HDMI and video logic was placed |
| `tools/fit/fit_metrics.py` | the `metrics.json` numbers a sweep ranks by |
| `tools/fit/fit_area.py compare` | compares area per entity |

What `census.tcl` writes:

- `ends_sys.rpt`: the worst setup path of each of the 4,000 worst clk_sys endpoints.
- `ends_sys_hold.rpt`: the same for hold. `ends_all_setup.rpt`: every endpoint under 0.5 ns, any clocks.
- `corners.txt`: a summary per corner, and every SDRAM I/O path at all four corners.
- `cones.txt`: the reset tree's fan-out and the `hps_io` configuration writes.
- `exceptions.txt`: each SDC exception's object count and the paths it hides.
- `ena_paths.tsv`: the clock enables at both ends of every failing path, for `cen_census.py`.
- `keepdb.tar`: the fitted database, so later queries need no new fit.

`census.py` subcommands: `table` gives each cone's worst slack, `ladder` the worst slack as cones are
removed, `skew` the clock skew by domain, and `show ENDS_RPT CONE K` the K worst paths of a cone.

A group that `cen_census.py` reports is only a candidate for a multicycle exception. Read its RTL before
proposing one.

`check_cdc_fit.py --fit` and `check_sdc_exceptions.py --fit` judge a release candidate's sweep only
(AGENTS.md, Releases).

## The cones

`census.py` groups endpoints by where their worst path runs:

| Cone | What |
|---|---|
| other CPU | `z486.sv`'s own datapath, mostly address formation from AG to M |
| F | fetch and branch prediction (`prefetch_inst`) |
| D1 | decode and the microcode ROMs (`decoder_inst`, `roms_inst`) |
| VT | the TLB copy read beside the L1 caches (`paging_tlb` `vipt_tlb_w*`) |
| MMU, L1 | memory arbiter, TLB and walker (`mmu_inst`); L1 caches (`dcache_inst`, `icache_inst`) |
| EU2, EU3, PM | multiply/divide, x87, protected-mode unit |
| TB | the CPU throttle bridge, the clock gate and the GVRAM response into `z_din` |
| P0 | a label, not a cone: the path starts at `ext_addr_r` and crosses the memory map |
| R1 | `ext_addr_r` -> memory map -> `z_ready` -> the CPU |
| C5 | the PEGC store buffer (`u_storebuf`) |
| C7, C7b | the GVRAM M10K write port; the GVRAM arbiter and GRCG registers |
| C6, V1, FD | the GDC line base; the CRTC raster; the floppy seek offset |
| SB | the ADPCM-B RAM engine (`spb_ram`) |
| S2 | the SDRAM controller |
| CD | the ATAPI drive |

## Where the paths are

**The CPU limits the clock, and many CPU paths are nearly equal.** In the census above, fetch (F) set the
worst slack in 3 of 6 seeds, and VT, SB and other CPU in one each. Mean distance behind the worst path:

| F | other CPU | SB | D1 | MMU | VT | C7 | L1 | all others |
|---|---|---|---|---|---|---|---|---|
| 0.15 ns | 0.27 | 0.34 | 0.59 | 0.65 | 0.68 | 0.74 | 0.91 | 1.0 or more |

Removing SB, then VT, then F gains 0.03, 0.06 and 0.27 ns. The worst path is then in other CPU, and
removing a further CPU cone gains nothing. **Only a set of cuts could move the worst slack**, and all but
SB are CPU cuts. The memory-map decode (P0) has no endpoint within 0.3 ns of the worst path.

## The zero-cycle verdict

**No further zero-cycle cut is worth taking on present evidence.** On the previous CPU, three cuts of its
critical paths, with 12 seeds per side, moved the mean by -0.10, -0.07 and +0.18 ns. Seeds alone spread
by 0.3-0.4 ns, and all three failed the `pll_hdmi` comparison. The six-stage CPU has no such measurement
yet, so price a CPU cut anew against the cones above.

Area does not buy slack either. Turning physical synthesis off frees about 1,490 ALMs and loses 0.5 ns.
Quartus 17.0.2 Lite ignores `OPTIMIZATION_TECHNIQUE SPEED` as an instance assignment on the CPU; the
global setting is trade T40 in [`trade-candidates.md`](trade-candidates.md). Cuts that cost cycles are
listed there too.

## Zero-cycle cuts taken

Do not undo these. Each is cycle-identical unless stated otherwise, and names its proof.

### Memory map and I/O bus

- **P0, R1.** The memory map decodes every window flag for both candidate addresses, and `win0_moved`
  picks the finished flag. Window bases are spliced, not added. The RAM bound compares bits `[31:20]`
  only, because every guest RAM size is a whole MiB. `pc9821_memory_map` exports `d_addr` and
  `win0_moved`, so the window-0 logic exists once. R1 is the same decode seen from the response side.
- **C7-head.** `pc9821_iobus` registers `win0_sel != 8'h08` as `win0_sel_moved`
  (`tools/formal/check_win0_moved_inv.py`).
- **The I/O FSM lane select.** The device-bus lane is `first_lane(pending_be)` in every state
  (`tools/formal/check_iobus_lane_inv.py`).
- **The download gate.** `cpu_run` is a register of `pc9821_rom_loader`, and `loader_owns` is
  `load_valid || !rom_ready`. Neither reads the live `ioctl_download`. One cycle differs: a reload
  during a running guest stops the machine one clk_sys after `ioctl_download` rises. The HPS starts
  downloads asynchronously, so the guest cannot tell (`tools/formal/check_cpu_run_inv.py`,
  `tb_pc9821_memory_subsystem`, `tb_pc9821_rom_loader`).

### GVRAM and the PEGC store buffer

- **C7-tail.** `pc9821_gvram_arb` forms its port-A write on each arm of the GRCG's presentation mux, and
  the capture select `cl_cap` comes last. `pc9821_gvram_share` forms the per-byte 0x00/0xFF flags before
  its owner select (`tools/formal/check_seq_equiv.py --pair`, `tools/formal/check_arb_resp_inv.py`). At 80 MHz
  and up `cl_cap` is constant 0; that is trade T28 and costs a cycle.
- **TB.** The response strobes themselves route the GVRAM response, not the live owner mux. So every term
  into `z_din` is a register. The one differing state, an EGC strobe after the owner has left the EGC,
  cannot occur under the bus handshake (`tools/formal/check_arb_resp_inv.py`,
  `tools/equiv/arb_resp_route.sv`, `tb_pc9821_egc_resp_owner`).
- **VID-1, the EGC memory gate.** `mode2_egc && grcg mode[7]` is a register, `pc9821_egc_mem_gate`, loaded
  from both sources' next state (`tools/formal/check_gdc_egc_gate_inv.py`).
- **C5-head, C5-free, C5-A.** The store buffer registers the facts about each held pair. It writes the
  allocation slot on every post, since nothing reads a free slot. The combine decision selects the next
  `count` and `wp` last (`tools/formal/check_storebuf_head_inv.py`, `tools/formal/check_seq_equiv.py`).
- **C5-pair.** The pair facts (`nx_adj`, `nx_row_lg`, `nx_row_sm`) are compared in the cycle after the
  allocation, from registers instead of the live `in_addr`. Readers see the same values in the same
  cycle (same two proofs).

### Video and floppy

- **V1.** The CRTC registers its SYNC-block values on the frame boundary, and the operands derived from
  them one clk_sys later (`tools/equiv/crtc_geom_lag.sv`).
- **FD.** The floppy medium latches `raw_off` when it accepts a request (`tools/equiv/fdd_raw_off.sv`).

### SDRAM controller

- **S2-a, S2-b.** The next-row field (a) and the gather session's slot maps (b) are formed one cycle after
  the accept, from its latches. Nothing reads them in that cycle. The RTL asserts this in simulation.
- **S1-b, the SDRAM pin look-ahead.** Each pin's condition and address field is a flop, loaded one cycle
  ahead from the registers' next values. The output cells then start from flops instead of six LUT levels
  before a 5.6 ns hop to the die edge. The simulation check `la_contract` compares each flop with its live
  form.

### Not quite zero-cycle

- **The DMA channel address.** `pc9821_dmac` reads `cur_addr_q`, a register always equal to
  `ch_addr[cur]` (`check_seq_equiv --proof dmac_cur_addr`). That part is cycle-identical. The memory map
  behind it still needs 13-15 ns. Trade T89 closes it with a state, an address snapshot and the
  `pc9821_mc_dmaaddr` multicycle.
- **The HPS word stream.** `pc9821_atapi` and `pc9821_block_io` take the HPS read stream through one
  register stage, so the host handshake moves by one clk_sys. Nothing the guest reads moves. The
  write-direction read port of `pc9821_block_io` stays on the live address
  (`check_seq_equiv --proof atapi_hps_stage`, `--proof block_io_hps_stage`).

## The `pll_hdmi` margin

The framework's HDMI scaler and OSD are frozen logic in one corner of the device. The core's placement
pressure shows up in their slack. A bad placement can hang the scaler when the core loads, and the card
then takes no screenshot of any core until it reboots.

- **Deploy floor:** `other_setup >= -0.35 ns`. This is the worst framework clock in `metrics.json`,
  `pll_hdmi` in every fit of this tree. The target is 0 or better with no negative slack at all.
- **The floor does not catch every hang.** Seeds at +0.178 and -0.199 ns have hung. A deployed RBF must
  therefore also pass the load screen: `tools/mister/mister_load_loop.py`, 10 loads per card on two
  cards.
- `pll_hdmi` total negative slack below -5 ns is a caution, not a proven cause.
- **Judging a change:** six seeds per side. Mean and worst `other_setup` stay within 0.2 ns of the
  baseline, and no fewer seeds clear the floor.

The tools that enforce this are in [`fitting.md`](fitting.md), "Timing and area facts".
