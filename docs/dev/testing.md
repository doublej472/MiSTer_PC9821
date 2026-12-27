# Testing: what the tests prove

The commands to run are in [`gates.md`](gates.md). This page says how to write a trustworthy bench, what each
check and proof covers, and how to use the simulation instruments. Testing on hardware is in
[`mister-testing.md`](mister-testing.md).

## Mutation testing and ledgers

**A bench must be able to fail.** When you write or strengthen one, plant a defect in the code its claim covers:

```sh
python3 tools/testing/mutate_bench.py BENCH --file SRC --from OLD --to NEW
python3 tools/testing/mutate_bench.py --plan .build/<plan>.json      # a list of mutations
```

The tool edits a copy of the source. It requires the unmutated bench to pass and the mutated one to fail, judged as
the gate judges. Do not commit the mutants: a record that quotes source lines goes stale. Name the defects the bench
was shown to catch in the commit message. A passing bench also prints no line that opens with `FAIL` or
`MISMATCH`.

`check_tool_citations.py` and `check_doc_citations.py` carry ledgers of tolerated entries. An entry that stops being
true fails the check, so a ledger only shrinks. `tools/testing/check_tests.py` tolerates nothing: every bench meets
every rule.

## Bench rules that keep a result independent of the simulator

Breaking one of these gives a result that depends on the Verilator version. It is a bench error, not a simulator
bug.

- **A bench process clocked on the DUT's edge drives every signal the DUT reads with `<=`.** A blocking write, or a
  task's output argument, races the DUT's read on the same edge (IEEE 1800-2017 4.7).
- **`force` the register that drives a net, not a net that crosses an output port.** Verilator joins the two sides of
  a port only when it inlines the module. Force `dut.memory.loader.cpu_run`, not `dut.cpu_run`.
- **Preload a register by forcing the register, never the net it drives.** A forced variable keeps its value after the
  release until its next procedural assignment; a net returns to its driver (IEEE 10.6.2, 23.3.3.2). z486's `ESP` is a
  wire from `gpr[4]`, so force `dut.gpr[4]`, not `dut.ESP`.

## The static contract checks

These hold two files, or the tree and a claim, together: a class of defect no bench sees.
[`gates.md`](gates.md#static-checks) lists how to run them. Each takes seconds, apart from some proofs.

Run a SAT proof under a memory cap: `systemd-run --user --scope -p MemoryMax=8G -p MemorySwapMax=0 ...`. A proof
that maps a large RAM into the SAT model can otherwise take tens of GB.

A `--selftest` plants defects that the check must catch. Exit 2 is a SKIP: something the check needs is absent.

### Build, wiring and contracts

| check | holds |
|---|---|
| `build_profile.py --check` | the top level, the qsf record, the generated PLL and the SDC agree |
| `build_profile.py --selftest` | that check can fail; `sdram.v`'s timing table is legal at every MHz of the clock range and equals the tool's model (needs Verilator) |
| `check_wiring` | bench manifest, sources and ports; the reset and speaker paths |
| `check_tests` | every bench's structure and verdict |
| `gen_bench_sources --selftest` | every `tb_pc9821_*.sv` is in the table or an integrated tier |
| `check_port_lists` | every instantiation against its module's ports and shared parameters |
| `check_osd_contract` | CONF_STR against the OSD and system RTL, the root menu's layout, each Mount entry's formats, the defaults |
| `check_mister_layout` | setname, config path and pack name agree; the MGL slot table in `docs/user/images.md` |
| `check_dbglog_contract`, `check_telemetry_contract` | debug-UART records against their decoders |
| `check_route_pairs` | every memory-route pair is named in the checks |
| `check_shared_strobes` | every use of a shared strobe is qualified by its select |
| `check_cpu_domain` | every pulse into the gated CPU is held, every hold back-pressured |
| `check_static_stage` | a free-running stage in the storage blocks is a `pc9821_static_stage`, or listed with why not; sim-only code is fenced one way |
| `check_powerup_init` | no initializer or `initial` block on an output port; `--map-rpt` checks a fit |
| `check_dead_files` | every `src/` file is in a build list |
| `check_xe10_table`, `gen_xe10_table --check` | the Xe10 timing table against its captures and its generator |

### Citations, vendored code and text

| check | holds |
|---|---|
| `check_tool_citations` | every cited `tools/` path exists |
| `check_line_citations` | every in-repo `file:LINE` resolves, and its quote is there |
| `check_doc_citations` | every cited `*.md` is tracked; no retired report label |
| `check_todo_split` | the `todo/` files, index, `numbers.md` and citations |
| `check_z486_patch_diff` | `src/z486` against the vendored fork commit (needs `--upstream` or `$Z486_UPSTREAM`) |
| `check_opna_vendor_diff` | `src/opna` against its pinned upstream (needs `--upstream` or `$OPNA_UPSTREAM`) |
| `check_ref_copies` | each frozen `*_ref.sv` is its revision's code (needs the full git history) |
| `check_release_hygiene` | no machine name or home path in a tracked file (needs `.build/hygiene-names.txt`) |
| `check_game_sample` | the [sample](game-sample.md)'s titles and categories |

### Fits

| check | holds |
|---|---|
| `check_sdc_exceptions` | every timing exception has one row in `tools/timing/sdc_exceptions.tsv`; `--fit` checks each fit's counts and that its clk_sys <-> video crossing audit ran |
| `check_cdc_fit --fit` | a fit's clock pairs, synchronisers and handshake delays against `tools/timing/cdc_baseline.json`; `--write` re-baselines from one fit |
| `check_ram_modes` | after a compile, each listed memory inferred with its declared type, port mode and count |

### Proofs of one fact each

Each is an induction from reset over the real module text, with every input free. Most finish in seconds under 1.1 GB;
`check_micro_equiv` takes about 95 s. Their selftests take up to about 5 min and 3.5 GB.

| proof | shows |
|---|---|
| `check_egc_snapshot` | the EGC's narrowed accept image equals the full-width one |
| `check_iobus_hit_equiv` | the I/O bus's predecoded `hit[]` lines equal the full port compares |
| `check_win0_moved_inv` | `win0_sel_moved == (win0_sel != 8'h08)` every cycle |
| `check_iobus_lane_inv` | in S_DEVWAIT the lane is the one S_BYTE presented |
| `check_arb_resp_inv` | the GVRAM arbiter's response routing and GRCG capture state |
| `check_gdc_egc_gate_inv` | the registered EGC memory gate equals `mode2_egc && GRCG mode[7]` |
| `check_storebuf_head_inv` | the PEGC store buffer's registered head facts equal the window compares |
| `check_cpu_run_inv` | the loader's registered `cpu_run` equals `rom_ready && !load_error` |
| `check_spb_ram_inv` | a Speak Board RAM fill's entry names its word until the response; an owed write byte never meets the glue's quiet time |
| `check_micro_equiv` | each `tools/equiv/*.sv` rewrite equals its earlier form |
| `check_fir_acc_bound` | each audio producer stays inside its consumer's range; every word and sum fits its width |
| `check_cd_phase_range` | the CD-DA divider keeps the interpolator's `cd_cnt` range |
| `check_sdram_contracts` | the SDRAM requesters: the bus bridge's FIFO count, the phase stepper's counters, the backend's burst clamp, every address inside the capacity at each `sdram_size` |
| `check_gfx_contracts` | the EGC shifter's stack and remaining length, and the GDC's command FIFO, SCROLL and parameter pointers and WRITE count, stay in their declared ranges; the EGC's `remain != 0` and the GDC figure's zoom counters are held by simulation assertions only |
| `check_counters_contracts` | the PIT, DMAC, FDC and floppy-media counters and indexes stay in the ranges the RTL declares, on both sides of each port |
| `check_video_contracts` | the CRTC geometry and raster counters, the CG bank ordinals, the PEGC and GVRAM scan fetches, the aspect counts and the raster reseed stay inside the ranges and tables they address |
| `check_iobus_contracts` | the memory map's declared input ranges (`top_bank`, `ems_state`, the shadow and hidden-RAM bases, the guest RAM size) hold at their producers, and the I/O bus's declared `SYS_CLOCK_HZ` range keeps its hold arithmetic in width |
| `check_mpu_contracts` | the MPU's response and transmit queues, framer positions and internal clock stay in range; its port decode and strobes hold at the producers; the MT32-Pi link's info code and LCD hold stay in range |
| `check_cdpath_contracts` | the CD and disk path: the CD-DA ring's counts and fetch budget, the ATAPI sector and block arithmetic, the block and HDI image widths, the ATA CHS and LBA28 sums, the HPS slot demux |

### `check_event_inv`: no event is lost

Proves single-cycle event conservation ([R3-R7](single-cycle-event-discipline.md)) in the FDC, PIT, keyboard and MPU,
with every input free, so any two events may coincide. It also shows that the coincidences are reachable from reset.
The exact properties are in the tool's header; `--proof NAME` runs one. A full run takes about 15 min, its selftest about
30 min, the peak is about 4.6 GB.

What the proofs assume:

- `pit`: the witnesses and plants run at a 5 MHz clock, the densest legal tick.
- `kbd`: the translation ROM and `key_state` are free reads.
- `mpu`: the tempo clock ticks at most once in 16 cycles, and the bus is `pc9821_iobus`'s, with one port's strobes at
  least five cycles apart. With a fully free bus, two 0xA5 commands on adjacent cycles lose the first one's data byte;
  the iobus cannot produce that.

`mpu_req` and `mpu_fc` are expected to fail (`todo/audio/mpu-response-merge.md`). They print `FAILED as expected`; an
`XPASS` fails the run, so drop the mark once the RTL is fixed. Their counterexamples are legal bus cycles, but have not
been reached from reset:

- **`mpu_req`**: a conductor command 0xA7 is taken from a held data byte, which sets `rqd_pend`. In the next cycle the
  host writes request command 0xA3. `rqd_byte` is overwritten, and the conductor's request byte is lost.
- **`mpu_fc`**: a track's data end sets `fc_pend`. The next cycle a host 0xA5's ACK takes the queue, and the cycle after
  that its request byte does. In that same cycle a held data byte executes conductor command 0xFC while `fc_pend` is
  still set, so one 0xFC is queued for two events.

NP2kai queues one byte per event (`setrecvdata`).

### `check_memmap_decode` and `check_iobus_decode`: one responder per address

Both decodes are combinational, so these cover every input and register value, not an induction.

- **`check_memmap_decode`** (about 1 s; selftest 10 s): every CPU or DMA memory address has exactly one responder, the one
  the PC-98/Xe10 map gives. An address the CPU caches is plain RAM, and no write reaches the pack. No reference fixes
  window-0 pages above 0x0A, so for those it proves only that there is one responder.
- **`check_iobus_decode`** (about 35 s, 1.4 GB; selftest 2.5 min): every I/O port has at most one responder, in every build
  and with both sound boards. Every port the Xe10 sweep (`docs/probes/PORTS.TXT`) read as 0xFF reads 0xFF, bar the
  software-DIP byte 0x8A1E. Every port it read as another byte has a responder, and absent ports read 0xFF. It also
  proves the register facts the memory proof assumes.

## Proofs run by hand

| run | when | proves |
|---|---|---|
| `python3 tools/testing/check_4state_xlock.py` | a reset or power-up change | no X-lock, in 4-state iverilog (Verilator is 2-state and cannot show one) |
| `python3 tools/formal/check_pal256_altsyncram.py` | any change to `pc9821_gfx_palette` | its Quartus and Verilator branches give the same outputs under any collision (needs iverilog or `--sim-image`) |
| `python3 tools/formal/check_sdram_cmd_legal.py` | an SDRAM controller change | [below](#the-sdram-command-bus) |
| `python3 tools/formal/check_seq_equiv.py --old REV FILE` | a zero-cycle rewrite | a module is cycle-identical to an earlier revision |

What Quartus builds can still differ from what Verilator simulates. The hardware regression is what catches that.

`check_seq_equiv.py` also re-proves recorded cuts (`--proof all`; `--pair` for the GRCG and arbiter pair), as do the
`--history` options of `check_cpu_run_inv`, `check_storebuf_head_inv` and `check_gdc_egc_gate_inv`. They need the full git
history, and hold only until the module next changes. Two no longer prove: `check_cpu_run_inv --history`, and the CRTC and
GRCG records of `check_gdc_egc_gate_inv --history`.

### The SDRAM command bus

`check_sdram_cmd_legal.py` proves by induction that every command `sdram.v` puts on the pins is legal for the supported
modules, with every request input and both resets free: the power-up order per chip select, tRCD, tRP, tRAS, tRC, tRRD, tWR, tRFC and tMRD,
idle banks for AUTO REFRESH and MRS, and every CAS to the bank and row the controller latched. The cycle counts come from
`build_profile.SDRAM_NS_7`, not from `sdram.v`.

It takes about 3 min and 6.2 GB at `base`, and its selftest about 4 min. `--profile mediumoc` also proves. At `heavyoc` the
induction does not close. Not proven: the refresh interval (measured by `tb_pc9821_sdram_strict`), that the latched address
is the requester's, `ADQM = 0`, and the DDIO output cells.

### The video buffers

| tool | proves | time |
|---|---|---|
| `check_video_fifo_inv.py [--k K]` | in the 15 kHz setting, 32 reads per 75 `clk_vid` edges, and the dot FIFO never underflows or overwrites | 33 s |
| `check_line_doubler_inv.py` | a line of up to 1024 samples replays exactly twice; a longer one is never doubled | 6 s |
| `check_interlacer_ring.py` | on the BIOS 24 kHz raster, the interlacer never reads a missing or overwritten pixel, field parity alternates, and a change between 480i and 240p moves no line | 4 min |

- The line-doubler proof covers the build without `POOL`. `tb_pc9821_video_pool` holds the `POOL` build equal to it.
- The interlacer takes `--raster nominal|retimed|legal`, `--ht LO,HI` and `--vt LO,HI`. `--raster retimed --ht 840,848 --vt
  405,465` also proves. Wider rasters do not: they give a wrong picture, as [`video-clock.md`](video-clock.md) says. For
  example, at HT 728, VT 546 lines are overwritten before they are read, and at HT 888, VT 560 the field parity is wrong.

### Clock-domain crossing proofs

`tools/formal/check_cdc_*.py` prove the core's own crossings in [`clock-domains.md`](clock-domains.md) over the real module
text. Every clock is a free input, so every edge order and ratio is covered. Metastability is modelled at each
synchroniser's first stage: a bit that changed near the edge resolves to the old or the new value. A property with a recorded
counterexample is expected to fail. If it proves, update the tool with the RTL.

| tool | crossing | shows |
|---|---|---|
| `check_cdc_video_fifo.py` (35 s) | V1, V2: the dot FIFO | no word lost, repeated or stale, with at most one write between two `clk_vid` edges; the Gray pointer is safe at any write rate (`--any-rate`) |
| `check_cdc_sample.py` (2 s) | A1: the 86-board's sample pair | the output is always a whole captured word, and every captured word arrives before the next is taken |
| `check_cdc_handshake.py` (2 s) | A3/A7, A5, A9, A14: the held handshake | the output is always a whole captured word, and every captured word arrives |
| `check_cdc_vpll_req.py` (2 s) | P1: the video PLL's mode request | the 15 kHz request never glitches and names a real mode |
| `check_cdc_mt32pi_link.py` (14 s) | A8/A13, A14: the MT32-Pi link | every display and mode toggle arrives exactly once, and every machine reset reaches the Pi |

Limits, each with a recorded counterexample or an open range:

- **P1**: when `core_31k` and the OSD field change on the same `clk_sys` edge, the request can name a wrong mode for one
  CLK_50M clock. The controller programs it only if the double change lands on the last clock of its stability window.
- **MT32-Pi toggles** must be at least 20 `clk_audio` edges apart. Two toggles 10 apart can merge, 18 proves, and 11 to 17 are
  not settled (`--gap N`).
- **MT32-Pi reset** must last at least three `clk_sys` clocks, as the core's does (`--reset-min N`). A one-clock reset can be
  missed.

## The userdisk instrument

`tests/pc9821/run_userdisk.sh` runs the real pack and a real disk image through the whole core in simulation. Use it for a
guest that hangs on a real disk:

```sh
PC98_PACK=<pack.bin> USERDISK_IMG_FILE=1 TB_ARGS="+IMG_RW +PAST_IPL ..." CYCLES=<n> \
    bash tests/pc9821/run_userdisk.sh <image>
```

`make pack` writes the `.mem` it needs beside the pack. It runs about 210 k cycles/s, so edit the image's CONFIG.SYS to reach
the case directly instead of simulating a menu timeout. Trust its PC trail and RAM dump over the trap registers, which can lag
by a few cycles.

| argument | does |
|---|---|
| `+IMG_RW` | makes the image writable through an overlay in memory |
| `+IMG_OVL_OUT=<file>` | dumps the overlay at the end; `tools/hwprobe/integ/ovl_extract.py` copies out the files the guest wrote |
| `+PAST_IPL` | keeps running after the boot sector |
| `+KEYSEQ`, `+KEYSEQ_N`, `+KEYSEQ_AT` | type scancodes |
| `+TEXT_LINES_20`, `+MSW_KEEP`, `+GDC_CLOCK_5MHZ` | set those OSD items |
| `+FDD_MODE=<n>`, `+FLOPPY_MODE=<n>` | the Boot order and Floppy mode positions |
| `+TRAP_CSEIP=<cs:eip>`, `+TRAP_LIN=<linear>` | stop at an address |
| `+TRAP_AFTER=<cycle>`, `+TRAP_HITS=<n>`, `+TRAP_WIDE`, `+TRAP_RAMFILE=<path>`, `+PC_SEQ_N=<n>` | refine the trap and its dump |
| `+RESET_EVERY=<n>`, `+RESETS=<k>` (3), `+RESET_HOLD=<c>` | reset the machine every n cycles, as the OSD does |
| `+KBD_MON` | log every keyboard-controller access |
| `+VIDLOG` | log display-port writes and every change in the framework's measured resolution |
| `+SYSDIP_LOG` | log software-DIP and port 0x0031 accesses with their CS:EIP |

## The CPU Speed tiers

Every other gate runs the CPU at Full, where its clock is `clk_sys`. These three run the whole system with the OSD CPU Speed
throttle on:

```
bash tests/pc9821/run_throttle.sh            # TB_PC9821_THROTTLE: PASS (about 2 min)
bash tests/pc9821/run_dma_snoop_throttle.sh  # TB_PC9821_DMA_SNOOP_THROTTLE: PASS (about 20 s)
bash tests/pc9821/run_vram_code.sh           # TB_PC9821_VRAM_CODE: PASS (about 40 s)
```

- **`run_throttle.sh`** runs one guest at Full and nine speeds from 33 to 0.5 MHz. It checks the speed ratio, the rate the OSD
  names, one checksum at every setting, and a CPU reset, a cache flush, an interrupt acknowledge and a fetch from the absent ROM
  area across the gated clock.
- **`run_dma_snoop_throttle.sh`** proves at 1 MHz that DMA writes accepted between two CPU edges still invalidate the cached
  lines they hit. At 8 MHz it fails if an FDC burst stalls the CPU for longer than one 2HD byte time (16 us). `+sel3=N` on the
  simulator picks another speed and prints the burst's length (trade T111).
- **`run_vram_code.sh`** calls code in the graphics windows at Full, 33, 25 and 16 MHz under both CPU IO port timings. After an
  access-page write, a GDC draw, a GRCG fan-out store or a PEGC bank change, the next call must run the new bytes. A routine
  at 0xF00000 called in protected mode must run what was last stored through A800, also after 0xE0102 bit 0 is cleared and
  set again. Data reads across the same changes must match NP2kai. K7 and K7L run from A800:0000 must take no longer than on
  the Xe10 (`docs/probes/XAUTO2-XE10-IOK.TXT`), and so must 512 word loads at 0xF00100 and at A800:0100, at Full and 33 MHz.

All three are [heavy gates](gates.md#heavy-gates): run them alone, under the memory cap. The unit-level half is the fork's
`test-fill-response` (`src/z486/tests/tb_fill_response.sv`).

Defects each tier is known to catch, for re-checking a change to it in a scratch copy:

| defect | tier | failure |
|---|---|---|
| `src/z486/bus_unit.sv`: the response window without the accept cycle | both | `the guest did not finish` at 8 MHz; `timeout CS:EIP=f000:0000fff0` |
| `pc9821_cpu_throttle.sv`: 1 MHz runs at 1250 kHz | throttle | `is not the requested rate` |
| `pc9821_cpu_bus_bridge.sv`: the snoop hold ends without waiting for `cpu_ce` | snoop | `the CPU read the STALE cached dword` |
| `pc9821_cpu_bus_bridge.sv`: `p_snoop_busy` tied low | snoop | `the 0x2020 line was STALE` |
| `pc9821_cpu_bus_bridge.sv`: `p_snoop_busy` without `snoop_rest` | snoop | `the CPU stalled 11510 clk_sys` at 8 MHz |

## Snapshots of a system tier

A Verilator model built `--savable` can be saved and restored, so a short run or a sweep over a knob starts after
the boot prefix (the pack load and the frame-end wait) instead of at reset. `--savable` excludes `--timing`, so the
snapshot tier is a timing-free top, `tests/pc9821/tb_pc9821_boot_snap.sv` (the boot tier's sequence as clocked
processes), and `tests/pc9821/snap_main.cpp` owns the clock (its header lists the plusargs):

```
bash tests/pc9821/run_boot_snap.sh                     # BOOT_SNAP: PASS
bash tests/pc9821/run_boot_snap.sh --run +SAVE=<f>.zst [+SAVE_AT=<posedge>] [+SAVE_EXIT]
bash tests/pc9821/run_boot_snap.sh --run +RESTORE=<f>.zst [+SPEED=<sel>] [+SWEEP=<a,b,..> +SWEEP_JOBS=<n>]
```

The default run is the round-trip proof: runs restored from a snapshot taken when CPU_RUN is released and from one
in the middle of POST end with the uninterrupted run's CYCLES line and the same FNV-1a hash over the whole
serialized model; 33 MHz selected at the restore ends in the state of a run that selects it from the first cycle.
This top reads the cycle counter after the edge's increment, so it reports the boot golden plus one. `+SWEEP`
restores once and `fork()`s one child per value.

- **The key.** The runner hashes the Verilator and compiler versions, the flags, the generated model, the driver
  and every `$readmem` image loaded before the save; the driver refuses a snapshot with another key (exit 3).
- **Restore does not re-run** initial blocks, plusargs they read, `$fopen` handles or C++ and DPI state. A knob is
  a top-level port the driver sets, and a verdict reads saved state, never a log line from the prefix.
- **A knob applied at the snapshot point** is compared once against the run that selects it from the first cycle.
- **From reset stays from reset:** `run_boot.sh`, `run_boot_real.sh` and the throttle tiers.
- **Snapshots are build output** under `tests/pc9821/build/`, never committed: they hold the loaded pack.

## Real-controller measurements

The boot golden and the CPU's Dhrystone use a fixed-latency memory model, so an SDRAM controller change cannot move them. These
two run the same programs on the real controller and a chip model with protocol and timing checks:

```
bash tests/pc9821/run_boot_real.sh           # the boot tier (50 MHz clk_sys): CYCLES used=1722180
python3 tools/testing/dhrystone_real.py              # Dhrystone at 90 MHz: 235346 cycles
```

Both are pinned: any other count fails. A controller change that moves one reports the new value with its attribution and updates
the pin (`BOOT_CYCLES_REAL_SDRAM` in `tests/pc9821/tb_pc9821_boot.sv`, `PINNED` in `tools/testing/dhrystone_real.py`).

`run_boot_real.sh` has its own object directory but is still a heavy job: do not overlap it with the other boot tiers.
