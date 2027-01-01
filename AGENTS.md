# AGENTS.md - working in this repository

A PC-9821 (NEC Xe10) core for MiSTer. This page is the self-contained guide to the rules, architecture
contracts, build commands, and verification gates. User guides live in [`docs/user/`](docs/README.md).

## Repository layout

- `z486_mister.sv` is the top level.
- `src/memory/` holds the SDRAM controller (`sdram.v`), `sdram_pkg.sv`, `sdram_backend.sv`, and `mem_byte_port.sv`.
- `src/pc9821/` holds the PC-98 core, `src/pcm86/` the PC-9801-86 PCM unit, `src/opna/` the vendored YM2608B,
  `src/z486/` the vendored CPU, and `sys/` the frozen MiSTer framework.
- `tests/pc9821/` holds the Verilator benches; `tools/` holds build, bench, image, MiSTer, generator, and
  static-check scripts.
- Build output goes under `.build/` or `tests/pc9821/build/`. Temporary files go in `.build/<task>/`.

## Evidence: where expected values come from

Strongest first: real-hardware Xe10 captures, observations of the real machine, die-level chip models
(YM2608-LLE up to the chip pins), NP2kai, qemu-pc98, MAME / ymfm, ReC98. Our own RTL and benches are never
evidence.

- When references disagree, follow the higher-ranked source and note the divergence in a comment.
- Cite references by project and file (`NP2kai io/gdc.c`, `MAME src/mame/nec/pc9801.cpp`).
- For the CPU, where Intel manuals are silent or disagree with the Xe10, real Xe10 probe measurements win.
  Undefined CPU results are matched only when software depends on them or the match costs no logic or latency.

## The rules that bind every change

- **Match the Xe10** unless the behaviour is a quirk that breaks games (e.g., stale prefetch on self-modifying
  code). Timing may be faster only under CPU IO port timing `Fast`; `Xe10` matches measured Xe10 costs as
  closely as possible, erring faster rather than slower. Device timing has no separate mode yet and stays
  identical in both modes.
- **Fail-first benches.** Every behavioural fix ships with a bench that fails before the fix and passes after,
  with expected values from external evidence, never from our own RTL. All benches operate strictly on public
  contract boundaries with zero hierarchical peeks or pokes into RTL internals
  (`tools/check/check_bench_boundaries.py --check-empty`).
- **Check read-back paths**, not only writes, whenever touching device registers.
- **Device rates come from real frequencies and `SYS_CLOCK_HZ`**, never hardcoded `clk_sys` cycle counts.
  `clk_sys` is configurable at build time, so changing it must not change guest-visible rates
  (`tb_pc9821_sysclk_invariance` checks two clocks; `tools/check/check_clock_param.py` checks every instance
  passes `SYS_CLOCK_HZ`, default `0`).
- **Keep internal audio wide and unclamped until the end.** Avoid intermediate clamping or distortion so audio
  quality stays high internally: sum wide and saturate once at the 16-bit output (`pc9821_audio_out`), with
  the only internal clamp at the YM2608 die's authentic FM+ADPCM junction (`jt08_acc`).
- **Strong, self-contained module contracts.** Every module must be understandable on its own from its file
  and port contract alone, without implicit assumptions about whatever is plugged into it (see
  *Module Contract Standard* below). Handle every contract-valid input over the full port range, or declare
  any narrower precondition explicitly on the interface and enforce it at elaboration or in simulation. Keep
  bus-specific details and address relocation out of leaf modules.
- **Reset coverage.** Every state-holding register has a reset or an initial value
  (`tools/check/check_reset_coverage.py`).
- **Power-up values live on internal registers, never output-port initializers.** Quartus 17.0 Lite silently
  ignores `output reg p = 1'b1` (powering up `0`) while Verilator honours it, hiding bugs from simulation;
  declare an internal `reg` and drive the output from it (`tools/check/check_powerup_init.py`).
- **Comments** carry cited external facts or explain non-obvious derived constants and magic values (formulas,
  hardware limits, register encodings), kept short. Do not narrate obvious RTL or change history.
- **Never reduce performance or add guest-visible latency** to meet timing. Timing cuts must be
  cycle-identical; raise any cycle/area trade with the maintainer first.
- **The boot golden is a canary** (`CYCLES used=1722164`; real-SDRAM boot `1722180`; Dhrystone `201346`,
  real-SDRAM `235346`): never re-pin silently; attribute and explain any change.
- **Generated files:** fix the generator, then regenerate (`tools/gen/gen_bench_sources.py`,
  `build_profile.py`, `tools/gen/gen_*`).
- **OSD defaults favour running the most software** (e.g., GDC Clock 2.5 MHz, Floppy mode `Auto (1M)`, IDE
  bank 0 master = HDD, IDE bank 1 master = CD-ROM or HDD2). Keep fixed defaults and OSD mount slots stable so
  existing MGLs keep working (`tools/check/check_osd_contract.py`).
- **SDRAM timing and reset contract.** `src/memory/sdram.v` targets x16 parts (32/64 MB single-chip, 128 MB
  dual-chip) using CL2 below 100 MHz and CL3 at 100 MHz and above, meeting the slowest supported limits
  (`tRCD/tRP <= 21 ns`, `tRC <= 68 ns`, `tWR <= 15 ns`, `tRAS = 42 ns`) via `ceil(t / tCK)`. Only `pll_locked`
  loss runs the 200 us power-up sequence; warm reset drains in-flight accesses and preserves memory contents.
  Scanout arbitration keeps its bounded 3-grant deadline (`SB_WAIT_MAX = 3`).
- **Never quote a single fit.** Judge timing and area across multi-seed sweeps. A deployable bitstream clears:
  `pll_hdmi` setup slack >= `-0.35 ns` (aim >= `0`, slow 100 C), SDRAM I/O slack >= `0 ns` at every corner,
  and a hardware load screen with no HDMI scaler wedge.
- **Docs and wording.** Short, neutral, present-tense current design with no history, personal paths, or host
  names. `README.md` is for users only and names no game titles.
- **Licence:** original code and docs are Apache-2.0 (`LICENSE`). Anything copied or derived keeps its licence
  and is listed in `NOTICE`.
- **Git:** name the paths you commit, never `git add -A`. Never commit packs, disk images, or guest binaries.
  No AI co-author or attribution lines.
- **Never search the whole filesystem** or a home directory. Search the repo, worktrees, or named data
  directories, and report a missing file instead.

## Single-Cycle Event Discipline

Mandatory for every pulse, strobe, and one-shot event: **an event is data**, with one sequential owner of its
consumption and one next-state update per register per cycle.

- **R1 — One event, one consumer:** many places may observe a pulse for telemetry, at most one sequential
  handler consumes/clears/acknowledges it. No multiple `if` arms consuming the same pulse in one `always` block.
- **R2 — No source-order semantics:** never rely on assignment order in an `always` block to arbitrate two
  writers; fold all writers into one next-state expression (`next = f(old, eventA, eventB)`).
- **R3 — Named, asserted set-vs-clear rule:** for unrecoverable events (IRQs, completions), set wins:
  `latch <= (latch & ~clear) | set`. Any clear-wins exception must be re-requestable and explicitly asserted.
- **R4 — Merge coincident dual events explicitly:** handle accept+completion, tick+reload, and enqueue+dequeue
  explicitly (`case ({eventA, eventB})` with `2'b11`, or `count - dec + inc`), and test both firing together.
- **R5 — Account for completions, never suppress them:** track ownership (taken/owner flag or queue) rather
  than masking `done && !accept`.
- **R6 — No level-bubble edge detection:** never leave a wait state on `!valid` (back-to-back requests never
  drop it); use an explicit bubble state or transaction tag/grant.
- **R7 — Defer when busy, never drop:** latch into a pending flag cleared only by the consumer, never by a
  timer wrap.
- **R8 — Assertions are the contract:** pin boundary invariants with `$fatal`/`$error` and a colliding-event
  bench. Across clock domains, use a FIFO, toggle, or held handshake
  (`src/common/cdc_vector_handshake_continuous.sv`), never a bare pulse.

## Module Contract Standard

Every non-vendored RTL file (`z486_mister.sv` and `src/**`, excluding vendored `src/z486/` and upstream
`src/opna/jt*`) must be self-contained up to its port boundary:

- **4-part header contract:** document above `module`: (1) clock domain(s), reset polarity/scope (including any
  state that persists across reset), and parameter preconditions; (2) port-group handshake semantics (1-cycle
  pulse, held level, toggle, or valid/ready); (3) exact response/read latency and mode asymmetry; and (4) bit
  and byte packing, valid ranges, and alignment rules.
- **Quartus-17 elaboration guards:** reject every invalid parameter combination (including `SYS_CLOCK_HZ=0` and
  out-of-range widths/depths) with an undefined-module instantiation inside `generate if (...)`, never with
  `initial $error` (which Quartus 17 ignores).
- **Sim-only runtime assertions:** enforce every narrowed runtime precondition with `$fatal(1, ...)` fenced by
  exact `// synthesis translate_off` .. `// synthesis translate_on` (never write bare `translate_off` or
  `translate_on` in prose comments).
- **Single responsibility & narrow leaf ports:** decode bus addresses in `pc9821_device_select` and OSD
  `status[]` bits in `pc9821_osd`; pass narrow `reg_sel` offsets and typed controls into leaf modules; keep top
  and hub modules as thin structural wiring rather than bundling unrelated FSMs.
- **Uniform RTL boilerplate:** open every file with `` `timescale 1ns / 1ps `` and `` `default_nettype none ``
  before the first `module`/`package`, and close with `` `default_nettype wire `` after the last
  `endmodule`/`endpackage` (`tools/check/check_rtl_boilerplate.py`).

### Frozen and vendored trees

- `sys/` is byte-identical to Template_MiSTer (`NOTICE` part 2). Never edit it.
- `src/opna/` is vendored (`PC88_MiSTer`). Never refactor; any change needs a reference, a marked
  `LOCAL CHANGE`, `LOCAL FIX`, or `LOCAL PATCH` block, and an updated `LOCAL_FILES` entry in
  `tools/check/check_opna_vendor_diff.py`.
- `src/z486/` is a plain copy of the z486 fork: never edit it here. Change the fork, pass its
  `make -C tests test-release JOBS=4`, re-vendor cleanly via:
  ```
  git rm -r -q src/z486 && rm -rf src/z486 && mkdir -p src/z486
  git -C <fork> archive <sha> | tar -x -C src/z486 && git add -f src/z486
  ```
  Verify with `python3 tools/check/check_z486_patch_diff.py --upstream <fork>`. Push the fork only after a
  hardware run of a core that vendors the commit.

## Companion docs repository (`PC9821_DOCS`)

Developer docs and host probe tools live in the companion `PC9821_docs` repository, resolved via
`$PC9821_DOCS` (default `../PC9821_docs`). Gates that read it (`tools/mister/check_game_sample.py`,
`tools/mister/mister_regress.py`, `tools/check/check_xe10_table.py`, `tools/check/check_xe10_vectors.py`,
`tools/check/check_z486_patch_diff.py`, `tests/pc9821/run_dbglog_e2e.sh`)
exit `2` (`SKIP`) when it is absent; `tools/check/check_opna_vendor_diff.py` uses its embedded manifest
standalone and cross-checks `docs/dev/opna-vendoring.md` when present.

## Firmware pack (runtime inputs)

`make pack PC98_DUMPS=<dir>` builds the 1 MiB pack from the user's own dumps. Never commit a pack, a disk image
or a guest binary. The pack must hold the YM2608 rhythm ROM (`OPNA_ADPCM.ROM`): a zero-filled region is not
silence, it turns every drum into a loud sawtooth.

## Building

Verilator-clean is not Quartus-clean, so any RTL change needs a compile. Quartus runs in a container:

```
rm -rf .build/quartus && python3 build_profile.py base && \
  timeout 300 python3 tools/build.py --log .build/compile.log; grep -cE "^Error" .build/compile.log
```

Zero errors means Analysis & Synthesis succeeded, not that the design fits or closes timing.

## Gates (run before declaring a change done)

- **While working:** `python3 tools/bench.py <name>`, or `python3 tools/bench.py --changed pc9821`.
- **Before a small merge:** touched benches plus `tools/check/check_lint.py`, `check_dead_files.py`,
  `check_port_lists.py`, `check_wiring.py`, `check_clock_param.py`, `check_reset_coverage.py`,
  `check_powerup_init.py`, `check_reset_tree.py`, `check_rtl_boilerplate.py`,
  `check_bench_boundaries.py --check-empty`, `tools/gen/gen_bench_sources.py --check`, and
  `build_profile.py --check`.
- **Before a release or after a large batch of merges:** run heavy gates one at a time inside
  `systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0` (never overlap integrated tiers or Quartus):
  - `VERILATOR_JOBS=2 BENCH_JOBS=5 python3 tools/bench.py --all`
  - `bash tests/pc9821/run_z486_suite.sh` (375/375)
  - `bash tests/pc9821/run_boot.sh` (`CYCLES used=1722164`) and `bash tests/pc9821/run_boot_real.sh` (`1722180`)
  - `bash tests/pc9821/run_integrated_build.sh`
  - `make -C src/z486/tests dhrystone JOBS=4` (`201346`) and `python3 tools/testing/dhrystone_real.py` (`235346`)
  - `bash tests/pc9821/run_throttle.sh`, `run_dma_snoop_throttle.sh`, `run_vram_code.sh`
  - All checks in `tools/check/` and generator `--check` runs in `tools/gen/`.
- A run that needs a booted machine can start from `tests/pc9821/run_boot_snap.sh`.
- **Hardware:** guest-visible changes pass `tools/mister/mister_regress.py --go` on a real MiSTer (on copies of
  disk images, screenshots checked by eye). Release candidates also run `tools/mister/gallery_diff.py`.

## Working with several agents (worktrees)

One writer per worktree, made with `tools/worktree.py new <name>`. Commit often, merge one lane at a time, and
never merge into a tree while a gate runs on it.

## Releases

Public `main` holds one squashed commit per release; nothing is pushed without the maintainer's approval. A
release candidate passes the full gates, a 6-seed sweep clearing the `pll_hdmi` (`>= -0.35 ns`) and SDRAM I/O
(`>= 0 ns`) gates, hardware load screen + `mister_regress.py --go` (including `boot-loop` and `speeds`), game
sample verification + `gallery_diff.py`, and `tools/check/check_release_hygiene.py`. After publishing the
GitHub release, update `PC9821_DB_MiSTer/external_files.csv`.
