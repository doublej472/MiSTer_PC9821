# Project policies

The rules that bind every change, in full. [`AGENTS.md`](../../AGENTS.md#the-rules-that-bind-every-change)
lists each one in a line; both texts are equally binding.

## Evidence: where expected values come from

The order of sources is in [`AGENTS.md`](../../AGENTS.md#evidence-where-expected-values-come-from).

- **Our own RTL and benches are never evidence of what the hardware does.** An expected value derived
  from our RTL is circular.
- **When references disagree**, follow the higher-ranked one and record the divergence in a comment.
- **Cite references by project and file** (`NP2kai io/gdc.c`, `MAME src/mame/nec/pc9801.cpp`).
  Third-party source is not vendored as a reference.
- **For a chip's internals, a die-level model outranks behavioural ones**, below real captures. For
  the YM2608B that is nukeykt's YM2608-LLE. It stops at the chip's pins: the board's analog stage
  comes from captures only.

**The CPU replicates the real physical CPU.** Where Intel's manuals are silent, contradict themselves
or disagree with the Xe10's own CPU, the expected value comes from a probe run on the Xe10
(`tools/hwprobe/`), not from an emulator or a reading of the manual. Until that capture exists, the
behaviour stays as it is and the question is an open `todo/` item.

Undefined CPU results (undefined flags, the upper halves of partial writes) are matched only when
known software depends on them or the match costs no logic or latency. Otherwise the measured value
is documented and the item stays open. This exception covers undefined CPU results only: every other
device's measured behaviour is replicated.

**Comparing captures.** Two machines' responses compare only when the capture chains are equivalent;
an analog interface and an HDMI capture are not. A ratio within one recording survives a chain
mismatch. Check the analysis (windows, alignment) before blaming the chain.

**Component tolerance.** A difference between the left and right channels of one board, or between two
units of one board measured with the same probe on the same machine, is analog component tolerance:

- the core models both channels identically, at the mean of the measured units, each unit at its own
  L/R mean first;
- a bench's band around a measured level is at least half the measured difference, L/R or
  unit-to-unit.

## The rules that bind every change

### Behaviour

- **Match the Xe10.** Where a capture shows what the Xe10 does, the core does the same, unless the
  behaviour is a quirk that would break games: for example a stale prefetch that self-modifying code would
  run. Such a quirk, and any unpredictable behaviour no capture can reduce to a rule, stays unmodelled and
  is listed in [`known-differences.md`](known-differences.md). Timing may be faster than the Xe10 only
  under CPU IO port timing `Fast`; `Xe10` matches the Xe10's measured timing as closely as it can and,
  where it cannot be exact, errs faster, never slower. The option sets only the cost of a CPU access. Device
  timing (a device's own rate: GDC drawing, floppy seek, disk mechanics, the keyboard's answer pace) has no
  mode yet: a device-timing option is planned after this release, and until then each device keeps its
  current timing in both modes. A pacing feature that costs real area is still a trade, built for `Xe10` by
  default.
- **Fail-first benches.** Every behavioural fix ships with a bench that fails before the fix and passes
  after, with expected values from the reference, never from our RTL.
- **The Single-Cycle Event Discipline is mandatory** for every pulse, strobe and one-shot event. Read
  [it](single-cycle-event-discipline.md) before adding one.
- **The read-back side is the weak spot.** When touching a device register, verify what its read ports
  return, not only what writes do.
- **Rates come from the device, not from `clk_sys` counts.** Any guest-visible time derives from a real
  frequency: the device's own clock or a guest-programmed register. Changing `clk_sys` must not change
  it (`tb_pc9821_sysclk_invariance` checks this at two clocks). The raster comes from the GDC's own
  SYNC parameters, not from constants.
- **The `clk_sys` rate is the parameter `SYS_CLOCK_HZ`, with default 0.** Every instance sets it;
  `tools/check/check_clock_param.py` fails one that does not.
- **A register that holds state has a reset or an initial value.** `tools/check/check_reset_coverage.py` fails
  one that has neither, unless it lists the reason.
- **One clamp at the authentic junction.** Audio saturates only where the hardware does:
  - The FM+ADPCM sum clamps once, at +-32768, where the die does (`jt08_acc`). The six-drum bus is
    the die's 16-bit wrap, not a wide sum or a saturation.
  - The SSG leaves the chip on its own pin and joins zero-mean, so it is not clamped with FM+ADPCM. Its
    level is a board factor from `docs/probes/SNDTEST-balance-2026-09-25.txt`, pinned by a bench.
  - Past the board, every source is summed wide and saturates once, at the 16-bit output word
    (`pc9821_audio_out`; NP2kai's single `_saturation_s16`). No stage before it saturates
    (`tools/formal/check_fir_acc_bound.py`).
  - The OSD's Output level (0, -6 or -12 dB) is an exact shift of the volume stage's product, so that
    clamp stays the only one.
- **Latency and performance trades are raised, not decided by a contributor.** A change that saves area
  but costs cycles on a guest-visible path goes into [`trade-candidates.md`](trade-candidates.md) with
  both sides priced. A value read differently, a feature removed or a capture-pinned timing exceeded is
  not a trade.

### Interfaces and parameters

- **Interfaces state what they accept.** Every module is either correct over the full range its input
  ports can carry, or declares a narrower range at the interface: a parameter or localparam (`PEAK`,
  `IN_PEAK`, `CD_WRAP`) beside the port, with a comment naming where the range comes from. Where it is
  cheap, make the module correct over the whole range instead. A declared range is held by both:
  1. a simulation assertion (`// synthesis translate_off` ... `$fatal`) that fires in every bench when
     an input leaves the range;
  2. a static or formal proof, reading both ranges from the RTL, that each producer stays inside it and
     that the module's words, products, sums and accumulators fit their widths for every input inside it
     (`tools/formal/check_fir_acc_bound.py`, `tools/formal/check_cd_phase_range.py`, `tools/equiv/`).

  A bench drives a module inside its declared range. A bench that needs a wider one changes the
  declaration and its proof, never the assertion. The audio chain
  [meets this](pc9821-port-status.md#audio-interface-ranges), and the other families have their
  `check_*_contracts.py` proofs ([testing](testing.md#proofs-of-one-fact-each)).
- **A knob that changes constants is a compile-time parameter, not a runtime mux.** `build_profile.py`
  writes the value into `z486_mister.sv`, it travels down as a `parameter`, and the unselected branch
  folds away at no cost. A bench asserts the non-default value, so a dropped connection cannot silently
  fall back to the default. Two OSD options are exceptions:
  - **CPU IO port timing** chooses `Fast` (as fast as timing allows, no cost table; the only setting that may be
    faster than the Xe10) or `Xe10`, which recreates the measured costs as closely as it can, erring faster.
    It sets only the cost of a CPU access, never a device's own rate.
    In `Xe10`, every CPU access to the GVRAM, the text RAM and the PEGC packed bank is priced from one
    generated table (`tools/gen/xe10_classes.csv` -> `pc9821_xe10_timing_pkg.sv`) by mode, width, raster
    state and display mode. A store takes the machine's sustained period; a read is held to the
    machine's latency. Each row cites its capture and `tools/check/check_xe10_table.py` re-derives it. In
    `Fast`, none of these accesses is priced from the table. Open work:
    `todo/capture-pending/xe10-io-timing-egc.md`.
  - **The sound board** is a PC-9801-86 or a Speak Board, one at a time, taken at reset. Every difference
    between them is a behaviour mux. Every guest-visible constant (ports 0x188-0x18E, INT5, the 0xCC000
    ROM window, the SDRAM region) is shared. The choice also selects the pack image behind that window:
    SOUND.ROM at pack 0xC6800, or the Speak Board's ROM at pack 0xCC000. See
    `todo/audio/speak-board.md`.
- **A power-up value lives on an internal register, never on an output port.** Quartus 17.0 ignores an
  initializer in an output-port declaration: `output reg p = 1'b1` powers up 0. Verilator honours it, so
  no bench sees the difference. Declare an internal `reg r = v;`, which keeps its value, and drive the
  port from it.
  - An `initial` block that assigns an output-port register is held to the same rule.
  - Under the qsf's `ALLOW_POWER_UP_DONT_CARE`, a set-only or clear-only flag with no kept power-up level
    is replaced by a constant.
  - `tools/check/check_powerup_init.py` enforces this in the source; `--map-rpt` checks a fit.

### Comments and citations

- **RTL indents with spaces, two per nesting level** (module bodies too) **and four inside a parenthesised list**; aligned
  continuations keep their alignment, and compiler directives stay at column 0.
- **Comments only carry what the code cannot say: facts from outside this repository** (a capture, a
  reference emulator, a datasheet), each cited next to the claim, in as few lines as it needs. Names,
  structure and assertions say the rest. No narration of the next line, no rationale or history, no
  review findings, no restated design notes. Evidence too long for a short comment goes in the
  subsystem's document under `docs/`, linked by one line.
- **A `file:NNN` citation quotes a short fragment of its target** (`` `...` ``, `"..."` or `(...)`, at
  most 80 characters). `tools/check/check_line_citations.py` checks every citation of a file in this
  repository, including a bare `:N` that continues one:
  - the line must exist;
  - a quoted code fragment must be on the cited line, a quoted prose fragment within 3 lines of it;
  - the number of citations without a quote may not grow (`--unquoted` lists them).

  Re-point citations when you move their target.
- **A citation names something the tree tracks.** Cite the capture, the reference `file:line` or the
  document section, or state the fact inline. `tools/check/check_doc_citations.py` fails a cited `*.md`
  that no tracked file matches, and the labels of retired reports (its `RETIRED_LABELS`).

### Gates and generated files

- **The boot golden is a canary, not a constant.** `CYCLES used=1722164` moves only with a reported,
  attributed reason, and is never re-pinned silently. A move of a few cycles needs no more than that; a
  larger one, or a slower boot, needs the maintainer's approval. It includes the wait
  for the power-on raster's first frame end before the CPU starts (775563 clk_sys, trade T93). It ends on a
  VSYNC interrupt, which rises at the end of the sync pulse (`docs/probes/KIT14-XE10-VSYNC3.TXT`). It cannot
  see:
  - I/O exposure, because its endpoint is locked to VSYNC;
  - anything that needs paging, which is off;
  - an SDRAM controller change, because it uses a fixed-latency memory model.
- **Generated files: fix the generator, then regenerate.** Resolve a merge conflict in the generator
  (take the union) and re-run it.

  | output | generator |
  |---|---|
  | `tests/pc9821/bench_sources.sh` | `tools/gen/gen_bench_sources.py` |
  | the PLL and the SDC | `build_profile.py` |
  | the EGC and GDC compare vectors | `tools/gen/gen_*_compare_vectors.py` |
  | the key table in `docs/user/input.md` | `tools/gen/gen_keymap_table.py`, from `translate()` in `pc9821_kbd.sv` |

### Git and searching

- **Never `git add -A`.** Name the paths you mean; build trees have slipped into the index.
- **No AI co-author attribution.** Commits carry no `Co-Authored-By:` trailer, or any other attribution, naming
  an AI model or agent. The human who commits is the author.
- **Never commit** the BIOS pack, disk images or guest binaries.
- **Never search the whole filesystem.** No `find /`, `bfs /`, `locate` or other recursive walk from `/` or a
  home directory. Search the repository, its worktrees and the data directories a task names. Report a missing
  file instead of hunting for it.

### Frozen and vendored trees

- **`sys/`** is byte-identical to Template_MiSTer at the commit `NOTICE` part 2 records. Never edit it; report
  bugs upstream. A sync is a verbatim `cp -r` of upstream's `sys/`, and updates that record.
- **`src/opna/`** is not refactored. Each change is a marked, reference-backed `LOCAL CHANGE`, `LOCAL FIX` or
  `LOCAL PATCH` block, added to that file's list of local changes ([`opna-vendoring.md`](opna-vendoring.md)).
- **`src/z486/`** is a plain copy of its fork, not edited here, not even comments
  ([how to re-vendor](z486-local-patch.md)). An emergency fix that must land here first is a marked
  `LOCAL PATCH (PC-9821 core)` block plus a numbered entry in that map, and is owed to the fork.

## Performance, latency and area policy

### What may not get slower

- **Never reduce performance to meet timing.** A timing cut must be cycle-identical. A cut that costs
  cycles is a trade (`docs/dev/trade-candidates.md`), decided by the maintainer.
- **No guest-visible latency regression against the real Xe10.** An area or timing change that touches a
  peripheral needs a cycle count before and after on its guest-visible path, compared with the captures
  in `docs/probes/`. The boot golden alone is blind to I/O latency. Exception: the storage paths (IDE,
  CD-ROM, FDD) are variable and slow on the real machine, so they may take a small measured, reported
  increase without a trade.
- **CPU IO port timing `Fast` may be lengthened to help routing.** A guest I/O access may take extra `clk_sys`
  cycles there when that frees the fitter for latency-critical paths, as long as no access becomes
  slower than the same access in `Xe10`. Each such change needs a seed sweep before and after that shows
  it helps, and the CPU IO port timing benches updated with the new cost.
- **Main RAM only needs the ballpark of a 486/33 with 60 ns FPM DRAM**: about 150-180 ns for a single
  miss, 270-330 ns for a 16-byte line fill. Faster is fine, and no main-RAM capture is needed. Device
  timings pinned by captures are not covered by this.
- **Video scanout always has priority over the CPU at the SDRAM arbiter.** A late scanout burst breaks
  the picture; a slower CPU access only costs throughput. No arbitration change may delay or stretch a
  scanout request to speed the CPU up.
- **A small cycle-count change may be accepted, after careful consideration.** It is still a trade for
  the maintainer. It states the change per guest-visible path (Dhrystone, the boot golden, the affected
  devices against `docs/probes/`), and is taken only when the guest-visible change is minimal. The boot
  golden may shift slightly on the same terms, with every cause attributed.
- **The CPU's per-instruction timing replicates the real CPU**, clock for clock. Speed up instructions
  that run slower than the real part first. Slow a faster one only when the slower form also gains
  clk_sys timing or saves ALMs. The reference is the Xe10's measured clocks (the XE10T `/CPU` captures in
  `docs/probes/`, `todo/cpu/cpu-outliers.md`), then the Intel486 clock-count table (the fork's
  `tests/reference/instruction_timing_table.txt`). Each change reports its attributed effect on
  Dhrystone, the boot golden and the measured Xe10 rows.

### Timing and area

- **Take every timing improvement that leaves guest-visible performance unchanged.** An RTL cut, a fitter
  setting or a constraint change whose seed sweep shows a clk_sys or `pll_hdmi` gain needs no trade
  decision, as long as no guest-visible cycle count moves and the device has the area.
- **Keep zero-cycle ALM cuts even when the LAB count stays flat**, and keep cycle-identical timing cuts
  that cost a little area. Judge a series cut by cut: each cut's own entity price, plus its effect on
  clk_sys and `pll_hdmi`, never one bundle. Drop only the cuts that cost timing.
- **Clock target: as high as runs stable, and keep improving timing.** 90 MHz ships because every
  hardware test passes there, although static timing analysis (STA) does not close. Timing work continues
  so the core runs on more boards than those that tolerate today's negative slack.
- **CL3 is accepted on the >= 100 MHz overclock presets.** The shipping clock stays at CL2.
- **No separate CPU clock domain.** If the CPU needs its own rate, use a simple integer divider or
  multiplier of `clk_sys`, not an asynchronous crossing.
- **M10K is for fast, large memories.** The device is near its M10K limit, so weigh each new block
  against the other users.

## Documentation and wording

- **`README.md` is for users only and stays short**: what the core is, how to install and start it (with
  the update database), the BIOS pack's ROM files and addresses, the image formats, the fixes for the most
  common problems, links to the user guides and, without detail, to the developer documentation. It names
  no game or program titles.
- **User detail lives in `docs/user/`.** Per-title results and the drivers or patches each needs are in
  [`compatibility.md`](../user/compatibility.md), which covers every title the tests run. Known issues are
  the "Known issues" section of [`troubleshooting.md`](../user/troubleshooting.md), described generically.
  Behaviour the real machine shares (a driver refusing reads during CD-DA) is not a core issue.
- **`docs/user/` holds the user guides and `docs/dev/` the developer documents.**
  [`docs/README.md`](../README.md) indexes both. A moved document has every reference in the tree
  re-pointed in the same change.
- **Documents are short.** Open with what the page is for, then what the reader does or needs first. Use
  plain words and one idea per sentence. A table cell holds a few words or one short sentence; anything longer
  gets its own paragraph. State a fact in one document and link to it from the others. User guides carry no
  RTL, captures, reference emulators or test history. `AGENTS.md` stays at about 100 lines.
- **Wording is neutral, because the tree is published as it is.** Comments, documents and messages state
  the fact and the reason. No attributions ("decided on <date>"), no work-branch, agent or review labels,
  no host or machine names, no personal paths, no private repository names.
- **Documentation states the current design, facts and open work; it does not narrate history.** No dated
  decisions, no "was X, now Y", no "landed, then superseded", no record of who decided what when: git
  holds that. Write a decision as the rule or design it set, in the present tense, with the reason a
  reader needs. A date stays only when it is part of the fact (a capture, a pinned upstream commit, a
  deadline ahead) or an open item needs it. A measurement stays when a current decision or an open item
  rests on it.
- **Durable knowledge belongs in this repository** (`AGENTS.md`, `docs/`, `todo/`), not in an agent's
  private notes. Only facts about one developer's environment (hosts, cards, local paths) live outside.

## Fixed design decisions

A change does not reopen these.

### Licence and firmware

- **Licence.** Code and documentation written for this project are under the Apache License 2.0
  (`LICENSE`); `NOTICE` states what that covers. Code or data copied or derived from another project keeps
  its own licence. It is listed in `NOTICE` (its part, the files, any licence text required) in the same
  change that brings it in. A change to a vendored or GPL-derived file is made under that file's licence.
  `src/z486/` (the fork's own terms), `sys/` and the vendored files of `src/opna/` are not relicensed.
- **GPL test harnesses are allowed**, such as the CPU lockstep harness against Tetrium's `libx86ref`
  (GPL-3). Each sits in its own directory with its own licence file and a `NOTICE` entry. Nothing in it may
  reach the synthesized core: no RTL, ROM image or generated file in the bitstream. Large GPL upstreams are
  fetched at a pinned commit by the build script, not vendored.
- **The BIOS pack.** README and the setup guide document one route, building the pack from one's own dumps,
  and give no download link. The tree holds no NEC or Yamaha firmware.

### OSD and storage

- **Defaults favour running software.** An OSD field's default (its position 0) is the value that lets the
  most programs and games start without touching a setting. Matching one machine's factory setting is not
  by itself a reason. GDC Clock therefore defaults to 2.5 MHz. Floppy mode defaults to `Auto (1M)`, not the
  Xe10's factory `1M`, because some 2DD boot disks use the 640 KB interface and stay black at `1M`. Each
  default and its reason is registered in `tools/check/check_osd_contract.py` (`FIELD_DEFAULT`).
- **The drive layout.** The hard disk (hps_io slot 0) is always IDE bank 0's master. The OSD's "IDE bank 1"
  chooses bank 1's master: the CD-ROM (the default, as in the CD-equipped Xe10) or a second hard disk
  (slot 3, "Mount HDD2"). A build without the CD has only the second disk there. Nothing else is
  configurable: no slaves, no CD on bank 0. Both Mount entries always stay on the OSD's main page, so every
  MGL keeps working.
- **No in-core CUE parser.** BIN/CUE support waits for Main_MiSTer to handle this core's CD images;
  `tools/images/cue2pcd.py` converts in the meantime.
- **`--hdmi-rclk` and `--hdmi-rclk-q2` stay as off-by-default rescue tools** for a seed whose `pll_hdmi`
  tail comes from a badly placed global clock. Quartus Lite drops LogicLock regions, so clock-network
  assignments are the only floorplan tool.

### Keyboard, CPU and sound

- **The keyboard translation follows only the latest Main_MiSTer release's key codes.** Codes an older
  Main_MiSTer sent are not accepted as aliases. The JIS `ろ` key is set-2 0x51 (Main_MiSTer 3967553, "map
  KEY_RO to PS/2 set 2 code 51h"), not 0x13.
- **The keyboard identifies as a PC-9801-119.** 0x96 answers FA A0 83; 0x95 answers FA, then FA at its
  parameter (NP2kai built with `SUPPORT_PC9801_119`, `keystat.c:220-225`). This makes the Windows keys a
  guest turns on with 0x95 03 work (`tb_pc9821_kbd_winkeys`). The Xe10's own keyboard answers each with one
  FC (`docs/probes/XAUTO2-XE10-KBDK.TXT:28`, `:52`); `tb_pc9821_8251` prints both as a WAIVED line.
- **The CPU keeps three differences from the i486**: a 32-set x 2-way TLB with one LRU bit per set (the
  i486: 8 x 4, pseudo-LRU), a store-forwarded load that allocates no L1D line, and the real-mode far
  CALL/RETF pair at 45 clocks (trade T110). They are exceptions to the per-instruction timing rule above,
  not open outliers ([`z486-local-patch.md`](z486-local-patch.md), "Differences from the i486 the fork
  keeps").
- **The OPNA is faster than the chip, never slower.** The YM2608's ~25 us BUSY after a data write, which
  a poll right after the write sees about a quarter of the time on the Xe10, is not modelled: BUSY rises only when the write queue is half
  full. The timer registers (0x24-0x26, 0x27 bits 3-0) and flag resets act at the guest's write; 0x27's
  CH3-mode bits stay ordered with the queued FM writes (`src/opna/pc9821_opna.sv`). See
  `todo/audio/opna-busy-write-loss.md`.
- **The sound output is the board's clean signal path.** The core reproduces what the -86 board and the Xe10
  do to the signal on purpose: levels, attenuation laws and their easing, the DAC's and line-out stage's
  filtering, and timing. Analog impairments that only degrade the signal are not modelled: the PCM's second
  harmonic (-43 dBc), and the coupling roll-off below about 30 Hz with its DC decay
  (`docs/probes/XUNI-XE10-decode.txt` "Line out" HF1 and LF). A MiSTer audio filter after the core can add
  that character.
