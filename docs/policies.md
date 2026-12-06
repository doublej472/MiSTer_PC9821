# Project policies

The rules that bind every change, in full. [`AGENTS.md`](../AGENTS.md#the-rules-that-bind-every-change)
lists each one in a line and links here; a rule stated here is as binding as one stated there. The
rules that fit in one line (fail-first benches, the Single-Cycle Event Discipline, the read-back
side, never `git add -A`) are stated only there.

## Evidence: where expected values come from

The source order itself is in [`AGENTS.md`](../AGENTS.md#evidence-where-expected-values-come-from).

For a chip's internals a die-level model outranks the behavioural ones: for the YM2608B,
nukeykt's YM2608-LLE (decoded from decapped silicon) is the primary chip-internal reference,
below real captures; it stops at the chip's pins, so the board's analog stage is
capture-only. **Our own RTL and benches are never evidence of what the hardware does** -
deriving an expected value from our RTL is circular. When references disagree, follow the
higher-ranked one and record the divergence in a comment. Cite references by project and file
(`NP2kai io/gdc.c`, `MAME src/mame/nec/pc9801.cpp`); third-party source is not vendored here.

**The CPU replicates the real physical CPU.** Where Intel's
manuals are silent, contradict themselves, or disagree with the Xe10's own CPU, the expected value
comes from a probe run on the Xe10 (`tools/hwprobe/`), not from a reference emulator or a reading
of the manual; until the capture exists the behaviour stays as it is and the question is an open
`todo/` item. Undefined results the manuals leave open (undefined flags, the upper halves of
partial writes) are matched only when known software depends on them or the match costs no logic
or latency; otherwise the measured value is documented and the item stays open. That
used-or-free rule covers undefined CPU results only: every other device's measured behaviour is
replicated.

A response measured on two machines is only comparable when the capture chains are equivalent
(an analog interface and an HDMI capture are not). What survives a chain mismatch is a
within-recording ratio. Validate the analysis (windows, alignment) before blaming the chain.

A difference between the left and right channels of one board's recording is analog component
tolerance: the core models both channels identically, at the two channels' mean, and a bench's
band around a measured level is at least half the measured L/R difference.
A difference between two units of the same board, measured with the same probe on the same
machine, is component tolerance too: the core models the mean of the measured units (each unit at
its own L/R mean first), and a bench's band covers at least half the unit-to-unit difference.

## The rules that bind every change

- **Rates come from the device, not from `clk_sys` counts.** Any guest-visible time derives from
  a real frequency (the device's own clock or a guest-programmed register), so changing `clk_sys`
  cannot change it. `tb_pc9821_sysclk_invariance` checks this at two clocks. The raster comes
  from the GDC's own SYNC parameters, not constants.
- **One clamp at the authentic junction.** The FM+ADPCM sum clamps once where the die does
  (`jt08_acc`, the YM2608B output shifter rails at +-32768); the six-drum bus is the die's 16-bit
  wrap, not a wide sum or a saturation. The SSG leaves the chip on a separate analog pin and joins
  zero-mean through the board's coupling cap, so it is not clamped with FM+ADPCM; its level is a
  capture-derived board factor (`docs/probes/SNDTEST-balance-2026-09-25.txt`) pinned by a bench.
- **A knob that changes constants is a compile-time parameter, not a runtime mux.** One place
  decides it (`build_profile.py` writes the value into `z486_mister.sv`), it travels down as a
  `parameter`, and the unselected branch const-folds away, so having the option costs nothing in a
  build that does not use it. A bench asserts the non-default value so a dropped connection cannot
  silently fall back to the default. **Exception:** the I/O timing choice (item 82) is an OSD
  option, a runtime choice between "Fast" (as fast as timing allows, no defined cost table) and
  the measured Xe10 costs. The same exception covers the field's GVRAM, text RAM and PEGC half: in
  Xe10 every CPU access to the GVRAM (GRCG read-modify-write and TDW, plain stores, plain and GRCG
  TCR reads), the text RAM and the PEGC packed bank is priced from ONE generated class table
  (`tools/xe10_classes.csv` -> `pc9821_xe10_timing_pkg.sv`, every row cited to its capture and
  re-derived by `tools/check_xe10_table.py`) by mode, width (one 16-bit word or two), raster state
  and display mode (24 kHz, 31 kHz, 31 kHz with the 256-colour display on): a store at the
  machine's sustained period, a read held to the machine's latency (the CPU's work after it adds,
  as on the machine); `tb_pc9821_xe10_latency`, `tb_pc9821_gvram_xe10_store`,
  `tb_pc9821_tram_xe10_pace`. In Fast no GVRAM, text RAM or PEGC access is priced from the table.
  **The sound board is an OSD choice too** (todo item 243): PC-9801-86 or Speak Board, one at a
  time and taken at reset; every difference between the two is a behaviour mux, and every
  guest-visible constant (ports 0x188-0x18E, INT5, the 0xCC000 ROM window, the SDRAM region) is
  shared. The board choice also picks which pack image backs the 0xCC000 window (the -86's
  SOUND.ROM at pack 0xC6800 or the Speak Board's ROM at pack 0xCC000).
- **Comments only carry what the code cannot say: facts from outside this repository** (a hardware
  capture, a reference emulator, a datasheet or spec), each with its citation next to the claim,
  in as few lines as the fact needs. Everything else is said by the code itself (names, structure,
  assertions): no narration of the next line, no rationale or history of how the code got here, no
  review findings or restated design notes. Evidence too long for a short comment (per-line probe
  tables, why an alternative was rejected) goes in the subsystem's section under `docs/`, linked
  by one line. A `file:NNN` citation should quote a short fragment of the target line (`` `...`
  ``, `"..."` or `(...)`, at most 80 characters) so it can be checked by eye.
  `tools/check_line_citations.py` gates every citation of a file in this repository, including a
  bare `:N` that continues one: the line must exist, a quoted code fragment (right after the
  citation, or the backticked one right before it) must be on the cited line, and a quoted prose
  fragment within 3 lines of it, so re-point citations when you move their target (`--unquoted`
  lists the ones with no fragment to check by eye, `sys/` targets included; their count may not
  grow past the checker's UNQUOTED_CEILING, so a new citation quotes its line). A citation must
  name something the tree tracks: `tools/check_doc_citations.py` fails a cited `*.md` that no
  tracked file matches and any label of the retired report set (`<name>-REPORT`, `rNN/NNN`,
  `<name>-audit X1`, `TODO NN`; its list is RETIRED_LABELS); cite the capture, the reference
  `file:line` or the doc section that holds the fact, or state it inline.
- **Latency and performance trades are raised, not decided by a contributor.** A change that saves
  area but costs cycles on a guest-visible path goes into
  [`docs/trade-candidates.md`](trade-candidates.md) with both sides priced. A value read
  differently, a feature removed, or a capture-pinned timing exceeded is not a trade.
- **The boot golden is a canary, not a constant.** `CYCLES used=1706091` moves only with a
  reported, attributed reason and the maintainer's approval; it is never re-pinned silently. It
  includes the wait for the power-on raster's first frame end before the CPU starts (775563
  clk_sys, trade-candidates T93). Its blind spots: it is VSYNC-locked at its endpoint (so it
  cannot see I/O exposure), runs with paging off, and uses a fixed-latency SDRAM model rather than
  `sdram.v` (a controller change cannot move it).
- **Generated files: fix the generator, then regenerate.** `tests/pc9821/bench_sources.sh`
  (`tools/gen_bench_sources.py`), the generated PLL/SDC (`build_profile.py`), the EGC/GDC
  compare vectors (`tools/gen_*_compare_vectors.py`) and the keyboard table in
  `docs/user/input.md` (`tools/gen_keymap_table.py`, from `pc9821_kbd.sv`'s `translate()`) are
  outputs. Resolve a merge conflict in the
  generator (take the union) and re-run it.
- **A power-up value lives on an internal register, never on an output port.** Quartus 17.0
  ignores an initializer in an ANSI output-port declaration (`output reg p = 1'b1` powers up 0),
  and under the qsf's `ALLOW_POWER_UP_DONT_CARE` a register with no kept power-up level whose data
  input is a constant (a set-only or clear-only flag) is replaced by that constant; Verilator keeps
  every initializer, so no bench sees it. An `initial` block that assigns an output-port register
  is the same request and is not measured either way, so it is held to the same rule. An internal
  `reg r = v;` keeps `v` (measured,
  [`sdram-margin.md`](sdram-margin.md#2-the-run-time-phase-instrument-test-builds-only)).
  `tools/check_powerup_init.py` holds the source to this, and with `--map-rpt` checks a fit's
  data_in ties against the initializers.

## Performance, latency and area policy

- **Never reduce performance to meet timing.** A timing cut must be cycle-identical; a cut that
  costs cycles is a trade (`docs/trade-candidates.md`), decided by the maintainer.
- **No guest-visible latency regression against the real Xe10.** An area or timing change that
  touches a peripheral needs a before/after cycle count on its guest-visible path, compared with
  the captures in `docs/probes/` (the boot golden alone is blind to I/O latency). Exception: the
  storage paths (IDE, CD-ROM, FDD) are variable and slow on the real machine, so they may take a
  small measured, reported increase without a trade.
- **I/O timing `Fast` may be lengthened to help routing.** A guest I/O access in `Fast` may take
  extra `clk_sys` cycles (a registered read mux, a registered decode or chip select, a staged
  write strobe) when that frees the fitter for genuinely latency-critical paths, as long as no
  access becomes slower than the same access in `Xe10` (the measured machine, `pc9821_iobus`'s
  Xe10 table). Each such change needs a seed sweep before and after that shows it helps, and the
  I/O timing benches updated with the new `Fast` cost.
- **Main RAM only needs the ballpark of a 486/33 with 60 ns FPM DRAM** (about 150-180 ns for a
  single miss, 270-330 ns for a 16-byte line fill); faster is fine, and no main-RAM capture is
  needed. Device timings pinned by captures are not covered by this.
- **Video scanout always has priority over the CPU at the SDRAM arbiter.** A late scanout burst
  can break the composited image outright, while a slower CPU access only costs throughput, so no
  arbitration change may delay or stretch a scanout request to speed the CPU up.
- **Keep zero-cycle ALM cuts even when the LAB count stays flat** (fewer ALMs leave the fitter
  routing room), and keep cycle-identical timing cuts that cost a little area. Judge an area series
  cut by cut (each cut's own entity price plus its effect on clk_sys and `pll_hdmi`), never as one
  bundle; drop only the cuts that cost timing.
- **Take every timing improvement that leaves guest-visible performance unchanged**: an RTL cut, a
  fitter setting or a constraint change whose seed sweep shows a clk_sys or `pll_hdmi` gain is
  taken without a trade decision, as long as no guest-visible cycle count moves and the device has
  the area for it. Slack gained anywhere leaves the fitter more room for the paths that still
  fail.
- **CL3 is accepted on the >= 100 MHz overclock presets** (the SDRAM's CL2 rating ends there);
  the shipping clock stays at CL2.
- **Clock target: as high as runs stable, and keep improving timing.** 90 MHz is the shipping
  clock because every hardware test passes there, although STA does not close it. Timing work
  continues regardless, so the core runs on more MiSTer boards than the ones that tolerate today's
  negative slack.
- **A small cycle-count change may be accepted, after careful consideration.** It is still a trade
  in `docs/trade-candidates.md`, decided by the maintainer: it states the change per guest-visible
  path (Dhrystone, the boot golden, the affected device paths against `docs/probes/`), and it is
  taken only when the guest-visible performance change is minimal. The boot golden may shift
  slightly on the same terms, with every cause attributed.
- **The CPU's per-instruction timing replicates the real CPU.** The goal is the Xe10's own CPU
  clock for clock. The priority is speeding up instructions that run slower than the real part;
  one that runs faster is slowed only when the slower form also gains clk_sys timing or saves
  ALMs. The reference is the Xe10's measured clocks (the XE10T `/CPU` captures in `docs/probes/`,
  item 160) where they exist, then the Intel486 clock-count table (the fork's
  `tests/reference/instruction_timing_table.txt`). The direction is fixed; each change still
  reports its attributed effect on Dhrystone, the boot golden and the measured Xe10 rows.
- **No separate CPU clock domain.** If the CPU needs its own rate, a simple integer divider or
  multiplier of `clk_sys` is the acceptable compromise, not an asynchronous crossing.
- **M10K is for fast, large memories**: the device is near its M10K limit, so a block goes where a
  memory needs that speed and size, and each new allocation is weighed against the other users.

## Documentation and wording

- `README.md` is for users only and stays short: what the core is, its hardware features (one
  line each, linked), what it needs, install and first start, short recipes, and links to the
  user guides in `docs/user/` and a pointer to `AGENTS.md`. The detail lives in those guides
  (setup, options, images, input, DOS and Windows 95, hardware, troubleshooting); the known issues
  are the "Known issues" section of [`docs/user/troubleshooting.md`](user/troubleshooting.md).
  README names no game or program titles: per-title results and the drivers or patches each needs
  live in [`docs/user/compatibility.md`](user/compatibility.md), which covers every title the tests
  run. Known issues are described generically, and behaviour the real machine shares (a driver
  refusing reads during CD-DA) is not a core issue.
- `docs/` keeps user guides under `docs/user/` and contributor and reference documents at the top
  level; [`docs/README.md`](README.md) indexes both, and `AGENTS.md`'s docs table lists the
  contributor set. A moved document has every reference in the tree re-pointed in the same change.
- The tree is published as-is, so comments, docs and messages use neutral wording: state the fact
  and the reason, with no attributions ("decided on <date>"), no internal work-branch, agent or
  review labels, no host or machine names, no personal paths and no private repository names.
- **Documentation states the current design, facts and open work; it does not narrate
  history.** No dated decisions, no "was X, now Y", no "landed, then superseded", no record of who
  decided what when: git history holds that. A decision is written as the rule or design it set,
  in the present tense, with the reason a reader needs to act on it. A date stays only where it is
  part of the fact itself (a capture's date under `docs/probes/`, a pinned upstream commit, a
  deadline still ahead) or an open item needs it; measurements stay when a current decision or an
  open item rests on them.
- Durable knowledge belongs in this repository (`AGENTS.md`, `docs/`, `todo/`), not in an agent's
  private notes: only facts about one developer's environment (hosts, cards, local paths) live
  outside it.

## Fixed design decisions

- **Licence.** The code and documentation written for this project
  are licensed under the Apache License 2.0 (root `LICENSE`); `NOTICE` states what that grant
  covers. Code or data copied or derived from another project keeps its own licence: it is listed
  in `NOTICE` (its part, the files, the licence text a permissive licence requires) in the same
  change that brings it in, and a change to a vendored or GPL-derived file is made under that
  file's licence. `src/z486/` (the fork's own terms), `sys/` and the vendored files of
  `src/opna/` are not relicensed.
- **GPL test harnesses are allowed.** Test-only code under the GPL
  (the CPU lockstep harness against Tetrium's `libx86ref` reference model, GPL-3) may be
  committed, in its own directory with its own licence file and a `NOTICE` entry, as long as
  nothing in it is part of the synthesized core: no RTL, ROM image or generated file that goes
  into the bitstream may come from it. Large GPL upstreams are fetched at a pinned commit by the
  build script, not vendored.
- **The BIOS pack link.** README's "What you need" keeps its link to
  an external archive of the Xe10 BIOS pack as a reference; building the pack from one's own
  dumps stays the documented route. The tree itself still holds no NEC or Yamaha firmware.
- **Defaults favour running software.** An OSD field's default
  (its position 0) is the value that lets the most programs and games start without the user
  touching a setting. Matching one measured machine's factory setting is not, by itself, a
  reason for a default. GDC Clock defaults to 2.5 MHz for this reason. Floppy mode defaults to
  `Auto (1M)`, not the Xe10's factory `1M`, because some 2DD boot disks use the 640 KB
  interface and stay black at `1M`. Each field's default and its reason are registered in
  `tools/check_osd_contract.py` (`FIELD_DEFAULT`).
- The hard disk (hps_io slot 0) is always IDE bank 0's master. Bank 1's master is chosen in the
  OSD ("IDE bank 1"): the CD-ROM (the default, the stock CD-equipped Xe10's layout) or a second
  hard disk (hps_io slot 3, "Mount HDD2"); a build without the CD has only the second disk to put
  there. Nothing else about the layout is configurable: no slaves, no CD on bank 0. The two Mount
  entries stay on the OSD's main page whatever the field says, so every MGL keeps working.
- No in-core CUE parser: BIN/CUE support waits for Main_MiSTer to handle this core's CD images;
  `tools/cue2pcd.py` converts in the meantime.
- The `--hdmi-rclk` / `--hdmi-rclk-q2` options stay as off-by-default rescue tools for a seed
  whose `pll_hdmi` tail is a global-clock exile; Quartus Lite drops LogicLock regions, so
  clock-network assignments are the only floorplan tool.
- The keyboard translation follows only the key codes of the latest Main_MiSTer release; codes an
  older Main_MiSTer sent are not accepted as aliases. The JIS `ろ` key is set-2 0x51
  (Main_MiSTer 3967553, "map KEY_RO to PS/2 set 2 code 51h"), not 0x13.
- The -86 board's OPNA (item 155): the YM2608's ~25 us BUSY after a
  data write (the Xe10 shows it on about a quarter of data writes, XE10T `/OPNA2`) is not
  modelled - BUSY rises only when the board glue's write queue is half full, so the core is
  faster, never slower; and the timer registers (0x24-0x26, 0x27 bits 3-0) and flag resets act
  at the guest's write rather than behind that queue, while 0x27's CH3-mode bits stay ordered
  with the queued FM writes (`src/opna/pc9821_opna.sv` `host_tmr`, `host_clr_tmr`).
