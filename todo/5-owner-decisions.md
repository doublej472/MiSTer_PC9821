# 5. Owner decisions

Blocked on a maintainer decision, not on work. Latency trades live in
`docs/trade-candidates.md`, not here.

53. **z486 reset-state divergences.** **DECISION (OWNER).** Two open divergences; the IDTR/GDTR and
    cache halves are answered. **Now (core):** `CR0` resets to
    `0x00000010` (`src/z486/z486.sv:3830` `CR0 <= RESET_CACHE_DISABLED ? 32'h6000_0010 :`,
    `CR0 <= RESET_CACHE_DISABLED ? 32'h6000_0010 : 32'h0000_0010;`, parameter default 0; the
    datasheet value is `0x60000010`). EDX at reset is
    `0x00000420` (`src/z486/data_unit.sv:1442` `edx <= 32'h0000_0420;`, `edx     <= 32'h0000_0420;`,
    "486SX-class signature"). No FPU:
    `localparam ENABLE_X87 = 1'b0;` (`z486_mister.sv:165` `localparam ENABLE_X87 = 1'b0;`).
    **Machine (Xe10, i486DX2, no CPUID):** at the DOS prompt `CR0 = 0x00000032` and
    `fpu_sw=0000 fpu_cw=037F`, i.e. FNINIT answers (`docs/probes/KIT1-XE10-CFG0.TXT:78`); the core
    prints `CR0 = 0x00000030`,
    `fpu_sw=5A5A fpu_cw=5A5A` (`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-CFG0.TXT:78`), so MP (bit
    1) differs only because the BIOS sets it when it finds an FPU. Straight after a CPU-only reset
    (out 0xF0, SHUT0 clear, return through 0000:0404, no POST): `cr0=00000030` (CD and NW clear: the
    ITF clears them whatever the reset value, so `RESET_CACHE_DISABLED` stays 0) and `edx=00000432`
    (family 4, model 3, stepping 2) (`docs/probes/KIT2-XE10-RSTDTR.TXT:2`). IDTR/GDTR are
    `FFFF:00000000` on the machine and in NP2kai (`i386c/ia32/interface.c`, limits reset to 0xffff);
    the fork resets both to `FFFF` (z486 `d5cf5bd`, vendored, `src/z486/tests/tb_reset_dtr.sv`). The
    core's only RSTDTR capture (`docs/probes/core/KIT2-CORE-KIT-RSTDTR.TXT`:
    `idt=03FF ... cr0=00000030 edx=00000420`) predates the fix. **Software affected:** none known.
    Only code that reads DX after a reset (CPU detection through the reset signature) or tests
    FNINIT/CR0.MP sees these; the BIOS and the booted DOS programs run without them, and FPU-using
    software currently takes the no-FPU path. **Decision, two parts, with costs:** (a) FPU
    (`ENABLE_X87` 0 -> 1): the machine has one, so FPU-detecting software takes its FPU path and MP
    matches; cost is area/timing on the DE10-Nano (not measured in this tree: a fit with
    `--ENABLE_X87` and the `pll_hdmi` floor would be needed, per `docs/fitting.md`), and it is an
    area trade the maintainer decides; keep 0 and the FPU is absent. (b) Reset EDX `0x420` ->
    `0x432`: fork-first change in `data_unit.sv` plus a fork bench; the fork's own tests may rely on
    `0x420` (grep `src/z486/tests` before changing), and the fork's release gate
    (`make -C tests test-release JOBS=4`) must pass before re-vendoring. Keep `0x420` and DX after a
    reset differs from the machine by the model/stepping nibbles. **Done when:** (a) and (b) are
    decided on this data; if (b) is taken, a fork bench resets the CPU and expects
    `EDX == 32'h0000_0432` (value from `KIT2-XE10-RSTDTR.TXT:2`; fails on `0x420`), then the fork's
    commit is re-vendored; and a core RSTDTR capture (`tools/hwprobe/rstdtr`, run in the kit-2
    image) on the current build reads
    `reset idt=FFFF:00000000 gdt=FFFF:00000000 cr0=00000030 edx=<decided value>` and is committed
    under `docs/probes/core/` replacing the stale one.

140. **Licence of the original MiSTer port's surviving code.** **DECISION (OWNER).** The release
    ships with `NOTICE` listing these files' licence as to be confirmed by their author, whom the
    maintainer asks in parallel; not a release blocker, open until the author answers. These files
    still carry code from nand2mario's z486_MiSTer port, which states no licence (the repository's
    top-level listing at https://github.com/nand2mario/z486_MiSTer holds no LICENSE file and its
    README has no licence text; nand2mario's z486 CPU repository is Apache-2.0); `NOTICE` (part 5)
    lists them as "licence to be confirmed". Without a licence the default is all rights reserved,
    so the project cannot relicense those lines. The project's own code is licensed under Apache-2.0
    (root `LICENSE`); in these files that grant covers only the project's own contributions, not the
    port's surviving lines, which this item still has to settle. Surviving share (lines by
    `git blame -w -M -C`): `z486_mister.sv` 615/1582 (39 %; also ao486.sv/Template.sv ancestry,
    GPL-2-or-later), `src/memory/sdram.v` 345/2315 (15 %), `src/memory/split_sdram_backend.sv`
    72/169 (43 %), `src/memory/sdram_sync_bridge.sv` 30/163 (18 %), `src/common/uart_tx_V2.v`
    83/100, `src/pc9821/interrupts/pc9821_inta_bridge.sv` 0 lines by blame but 35 % of its 8-token
    shingles (renamed from `pic_inta_bridge.sv`, header text kept), `z486_mister.qsf` 302/365,
    `z486_mister.qpf` 2/2, `z486_mister.clk_sys_top_setup.tcl` 7/7, `backend.qip` 11/128,
    `rtl/pll/pll_0002.qip` 4/4, `Makefile` 7/45, `.gitignore` 26/102, `build_profile.py` 91/2617 (3
    %), `tools/profile/z486_mister.sdc.in` (renamed from the port's `z386_mister.sdc`, since
    templated and largely rewritten; share not measured), `tools/fit_metrics.py` 5/303,
    `tools/check_sdram_pins.py` 3/166. None of the five RTL files except `z486_mister.sv` carries a
    copyright or licence header of its own. **Options** (any combination, per file): (a) Ask
    nand2mario to add a licence to z486_MiSTer (e.g. a GitHub issue or direct request). Cost: none
    in code, but the answer is out of our hands. A permissive licence (Apache-2.0, MIT, BSD) lets
    `NOTICE` part 5 record it or fold the lines into the project's grant; GPL-2-or-later is also
    compatible with the GPL parts the bitstream carries (sys/, jt12) and is recordable the same way.
    A written grant for these files specifically (issue comment, commit, email kept by the
    maintainer) is enough without a repository-wide change. (b) Rewrite the surviving lines. Cost by
    file: the small ones (`.qpf`, `.tcl`, `rtl/pll`, `.gitignore`, `Makefile`, `fit_metrics.py`,
    `check_sdram_pins.py`, `build_profile.py`, the `.sdc.in`) are a few lines of generated or
    boilerplate content each and can be re-derived from Quartus defaults/our generator;
    `uart_tx_V2.v`, `sdram_sync_bridge.sv`, `split_sdram_backend.sv` and `pc9821_inta_bridge.sv` are
    small modules that can be rewritten clean-room from their interface and the datasheet/spec;
    `sdram.v` (345 lines survive) is the SDRAM controller, any rewrite touches the SDRAM timing
    gates (real-controller boot golden, Dhrystone-real, `--min-sdram-io`, a fit sweep and the load
    screen) and falls under the performance/latency policy; `z486_mister.sv` (615 lines, the top
    level) is the largest and its ao486/Template ancestry stays GPL-2-or-later regardless. Rewrites
    need a fresh Quartus compile, the gates in AGENTS.md and a card run. (c) Ship as now: `NOTICE`
    part 5 states "licence to be confirmed". Cost: the grant is partial and the legal status of the
    surviving lines stays unsettled. Still to do either way: trace the projects those files were
    themselves copied from (many may predate the port; for example the SDRAM controller and
    `z486_mister.sv` follow MiSTer-devel code) and confirm theirs; and the gameport/MIDI wiring
    odiaboeeu contributed to the port (`NOTICE` part 5; 11 lines of `z486_mister.sv` by blame) needs
    that contributor's licence statement in `NOTICE`, or the lines rewritten. **Done when:** every
    listed file has a confirmed licence recorded in a `NOTICE` part-5 entry (with the source of the
    confirmation) or no longer contains the port's code (re-measured with `git blame -w -M -C` and
    the shingle check, 0 surviving lines, and removed from the part-5 list),
    `docs/pc9821-port-status.md`'s "Licensing" paragraph no longer cites this item, and
    `python3 tools/check_release_hygiene.py` and `check_todo_split.py` pass. Until then a release
    ships with these files listed in `NOTICE` as "licence to be confirmed".

230. **Keyboard receive FIFO overrun: which byte is lost.** **DECISION (OWNER).** Now:
    `pc9821_kbd.sv` holds 16 bytes (`reg [7:0] fifo[0:15]`,
    `fifo_can_enqueue = (fifo_cnt < 5'd16) || deliver_key`) and on overrun drops the NEW byte and
    raises OE (`st_overrun = ... event_valid && !enqueue_key`). A key release is never the byte
    lost: `brk_owed` counts the keys held down and each owes its break a slot, so a make is queued
    only while it and its break fit (`room_2`: `fifo_owed < 9'd15`), a lock press or typematic byte
    only beside every owed break, and `tb_pc9821_kbd_overrun_break` pins that (a stuck key cannot
    result). Facts: NP2kai `io/serial.c:137-150` `keyboard_send` drops the new byte and sets status
    0x10 only when `keybrd.buffers` reaches `KB_BUF` (`io/serial.h:8`, 1 << 7 = 128 bytes, so
    NP2kai's queue is eight times ours); undoc98vol2 `io_kb.txt` (port 0043h bit 4) says OE does not
    occur while the keyboard handshake is kept (the comment at
    `pc9821_kbd.sv:335` `OE does not occur while the keyboard handshake`); the uPD8251A has a
    one-byte receive register and overwrites the OLD character (datasheet; not re-fetched here).
    QEMU's `hw/input/pc98-kbd.c` drop-newest claim was not re-verified. Divergences left waived in
    the same 8251 table: no receiver gating by RxEN/RTS, every 0x43 write after an internal reset
    taken as a command, 0x99 answering FA FB where NP2kai answers FC, and the residual IRQ re-poke
    window. Software affected: none known (a guest must leave 16 bytes unread while the user types
    or holds many keys; a game stalled in a long load is the only way). No Xe10 capture of the
    overrun exists; the real keyboard handshake may make it unreachable (see source above).
    **Options.** (a) Keep drop-newest with the break reservation: matches NP2kai and QEMU; cost:
    with many keys held OE rises while slots remain (`room_2`, rests on no reference) and the depth
    is 16, not 128. (b) Drop the oldest and set OE (the die): loses a byte the guest was about to
    read, which can be a make whose break survives, so the guest sees a release without a press
    (harmless) or the reverse for a lost break (stuck key); needs the reservation reworked. (c)
    Deepen to NP2kai's 128 (cost: 112 more bytes of FIFO, a guest-visible change to when OE appears;
    a latency/area trade, so owner-decided). **Done when:** the choice is recorded and either (a)
    the reference behaviour, the 16-vs-128 depth and the waived rows are written into
    `docs/pc9821-port-status.md` (the keyboard paragraph) as deliberate divergences, with OE on a
    refused make either kept (recorded the same way) or raised only when the queue is full and
    `tb_pc9821_kbd_overrun_break` asserting that; or (b)/(c) a fail-first bench with expected values
    from the datasheet (b) or `serial.h` (c) kills a mutant restoring drop-newest or depth 16.

    **Keyboard 0x9D: the NUM lamp bit.** **DECISION (OWNER).** `pc9821_kbd.sv` keeps bit 0 (NUM) of
    the 0x9D lamp command (`lock_flags <= din[3:0] & (LOCK_NUM | LOCK_CAPS | LOCK_KANA)`), drives
    the NUM lamp from it and echoes it in the 0x9D+0x60 query, and `tb_pc9821_kbd_led` expects it
    "as NP2kai does". NP2kai's `keystat.c` stores only CAPS and KANA and its `getledstat()` never
    reports NUM. No capture covers the NUM bit. **Decision:** follow NP2kai (drop NUM from the set
    and the query) or keep it as a deliberate divergence with a real-keyboard source. **Done when:**
    the RTL and `tb_pc9821_kbd_led` follow the choice, the bench asserts the query after a NUM set,
    and a kept divergence is cited in the keyboard paragraph of `docs/pc9821-port-status.md`.

231. **Published-tree hygiene: attributions, internal labels and a check.** **WORK.**
    `docs/policies.md` ("Documentation and wording") bans attributions ("decided on <date>"), dated
    decisions, history narration and internal labels in the published tree.
    `tools/check_release_hygiene.py` checks only machine names (an untracked list) and home paths
    (`HOME_RE`); nothing checks the rest. Residue, from `git grep` over the tracked tree at this
    commit (the dates inside `docs/probes/` captures and their file names, a pinned upstream commit
    and a deadline still ahead are facts and stay):
    - RTL: `src/memory/sdram.v:343` `MUST POWER UP IN NOP (2026-10-05)` and `:2150` `(2026-10-22,`;
      `src/opna/pc9821_opna.sv:456` `(owner, 2026-11-01, item 155 b)`,
      `:1224` `MEASURED from the owner's`, `:1243` `The owner ran SNDTEST`,
      `:1275` `the owner's re-ranking`. `src/opna/` is vendored: each is a line inside an existing
      marked LOCAL block, reworded in place and
      `tools/check_opna_vendor_diff.py --upstream <checkout>` re-run.
    - SDC template `tools/profile/z486_mister.sdc.in`: lines 11, 152, 251 ("the owner accepted it on
      that basis (2026-11-12)"), 270-271 (the `dmaaddr` exception: "owner decision 2026-11-13,
      \"yes, go with option 1\"; docs/trade-candidates.md T89"), 335, 377. Regenerated SDCs follow
      (`build_profile.py` is the generator, never hand-edit the output).
    - `build_profile.py` lines 19, 44, 402-403, 416 ("the owner's order of 2026-11-01"), 1120, 1516;
      `tools/check_osd_contract.py` lines 81-82, 133, 149, 185, 789, 1411 (row messages and a test
      string "not the owner's 0 dB").
    - Benches, claim line, header and `tools/gen_bench_sources.py` manifest entry (regenerated into
      `tests/pc9821/bench_sources.sh`) kept identical on ONE line: `tb_pc9821_osd_cd_volume` ("the
      owner's choice", "(2026-10-31)", lines 7-12), `tb_pc9821_pal256_equiv` ("the owner's decision,
      the pre-change behaviour"), `tb_pc9821_atapi_xe10_tur` ("the owner reports ... faulty
      (2026-11-12)"), `tb_pc9821_setup_osd`, `tb_pc9821_setup_record`, `tb_pc9821_cg_read_path:256`
      and `tb_pc9821_cg_window:205` ("the owner's Xe10 as found").
    - Vendored `src/z486/docs/` dated review files (`cpu-fixes-review-2026-10-10.md`,
      `cpu-review2-...`, `cpu-review3/4-...`, `throttle*.md`, `hazard-survey.md`,
      `z486-hazard-audit.md`, `fork-rebase-policy.md`, `coherency-audit.md`) and
      `src/z486/tests/programs/*.asm`, `tb_paging_tlb_lru.sv`, `cpu_throttle.sv`, `ucode_rom.sv`:
      NOT editable here (AGENTS.md "The CPU: fork first"); the cleanup is a fork commit, re-vendored
      as a plain copy, or an explicit decision that fork docs are out of the check.
    - Also dated or owner-worded lines in `tools/hwprobe/*` generators/READMEs, `tools/fit_*.py`,
      `tools/check_powerup_init.py`, `tools/check_sdram_pins.py`, `tools/decode_telemetry.py` and
      several benches (`git grep -nE '20[0-9]{2}-[0-9]{2}-[0-9]{2}'` over `src tests tools`, 100+
      lines): each is classified, not bulk-edited. False positives that must pass: the hardware
      sense of "owner" (`check_cpu_domain.py:268` `the owner lock releases`, `pc9821_gvram_arb`
      "in-flight owner", the EGC/GRCG owner mux, `OWNER` bench names), `todo/` and
      `AGENTS.md`/`TODO.md` ("an open owner decision" is the status-tag vocabulary), `docs/probes/`
      capture dates, `docs/mister-testing.md:42` `shared card holds the owner's main core, its`
      (rule for a shared card). **Rewrite rule:** state the fact and its source or cite the rule
      that carries it (a trade row `docs/trade-candidates.md Tnn`, an `item NN`, `docs/policies.md`
      "Defaults favour running software", the capture file). Examples: the `dmaaddr` exception cites
      T89 and states "ld_addr is a data snapshot, not a clock enable" with no approval quote; "the
      owner's choice, 0 dB default" becomes "the 0 dB default is the unity level the CD-DA channel
      shipped at (docs/policies.md)"; "the owner's Xe10 as found" becomes "the captured Xe10"; "the
      owner reports the drive is faulty (2026-11-12)" becomes the fact the capture supports (the
      drive's CHECK answers are not a trusted reference until a known-good drive is captured) with
      no person or date. A comment that is only history is deleted. Wording is neutral; no behaviour
      changes, so no RTL change except comment lines (a Quartus compile is still run for `src/`
      edits per AGENTS.md). **The check:** extend `tools/check_release_hygiene.py` (own `--selftest`
      cases, run unconditionally, not only when the names file exists) with (a) a dated attribution
      rule: an ISO date `20YY-MM-DD` on a line in a comment/claim/message context within the same
      line as `owner`, `maintainer`, `approved`, `accepted`, `decided`, `chose` or a quoted approval
      ("yes, go with"), and (b) an `owner'?s? (decision|choice|order|approval|report|ruling)` /
      `the owner (ran|reports|accepted|attached)` phrase rule, over every tracked text file, with an
      allowlist file `tools/hygiene_allow.txt` (path glob plus the exact allowed phrase, each entry
      with a one-line reason) for the false positives above and for `docs/probes/`, `todo/`,
      `AGENTS.md`, `TODO.md`, `docs/policies.md` (the rule's own text). Whether `src/z486/` is
      scanned or allowlisted wholesale is the maintainer's call (open question below). **Done
      when:** the inventory above is clean (or its remainder is allowlisted with reasons);
      `python3 tools/check_release_hygiene.py --selftest` has a case that FAILS on the pre-fix text
      (e.g. the quoted `dmaaddr` approval line and `// the owner's choice (2026-10-31)`) and passes
      on the reworded one, and a mutation that removes a rule makes `--selftest` fail; the run on
      the tree passes (exit 0 with the names file, 2 SKIP without, never a false pass);
      `python3 tools/gen_bench_sources.py --check`, `tools/check_tests.py` (claim on one line),
      `tools/check_osd_contract.py`, `build_profile.py --check` and `--selftest`, the benches whose
      claims moved (`python3 tools/bench.py <name>`, one per call), and a Quartus map for the `src/`
      comment edits all pass; the boot golden is unchanged (comments only). Expected values need no
      hardware source: this item changes wording, not behaviour.

232. **Trade rows still Raised: a disposition for each.** **DECISION (OWNER).** 34 rows of
    `docs/trade-candidates.md` sit at Raised (open) with no recorded disposition: T10, T16, T19, T20,
    T25-T27, T30, T33, T34, T38, T39, T42, T50, T55, T56, T59, T61, T63-T66, T68-T70, T73, T75, T76,
    T80, T83, T90, T96, T98 and T101. They are revisited after the current release. Three carry a
    measured case the disposition settles. T83 holds the z486 next-line prefetch behind a store with
    both a displacement and an immediate: on the Xe10 self-modifying code up to 32 bytes past such a
    store runs the old bytes (`docs/probes/KIT1-XE10-SM.TXT`, `KIT2-XE10-SM2.TXT`; Intel486 PRM
    timing footnote 22), with unexplained exceptions where a 16-bit field straddles a line boundary,
    while the core is stale only through the store's own line in every form
    (`docs/probes/core/KIT2-CORE-KIT-SM2.TXT`, `KIT2-CORE-SM2-CPU33.TXT`); it is a fork change first.
    T90 is the SDRAM same-row write follow-on (tag `archive/sd-impl`): its route is the
    `CHAIN_KEY_REG=1` variant after a 6-seed per-side sweep, and either variant moves the
    real-controller pins (boot 1706106, Dhrystone 271807). T101 paces the EGC read at the Xe10's
    677 ns (`docs/probes/EGCP.TXT`); its core side is item 154's `/EGC` run. **Done when:** each
    Raised row has a one-line disposition (Taken, Refused, or Raised with the condition that reopens
    it). A taken T83 is in the fork and reproduces the SELFMOD tables (the disp+imm clock at least),
    or the owner accepts the difference. A taken T90 costs no clk_sys margin on a 6-seed sweep per
    side and no `pll_hdmi` loss, keeps the SDRAM benches and `tb_pc9821_sdram_chain` green, and moves
    the real-controller pins (`docs/dhrystone-numbers.md`, `docs/testing.md`) with the change's
    attribution. A taken T101 is a class-table row from `EGCP.TXT`'s 677 ns with a fail-first bench.
    T33/T34 (which wait on a PEGC store-rate capture) get a capture item or are marked not planned.

233. **z486 microcode and table data files: their licence.** **DECISION (OWNER).** The release ships
    with `NOTICE` (part 1) listing these files' licence as to be confirmed by their authors, whom
    the maintainer asks in parallel; not a release blocker, open until they answer. **Now:**
    `src/z486/LICENSE-SCOPE.md` limits the Apache grant to `*.sv`, `*.svh`, `*.py`, `*.md` and says
    "`ucode.hex` is excluded"; the fork's `README.md` ("License") adds "The recovered microcode
    image is not covered by this license". `NOTICE` part 1 says the other `*.hex` and the `*.mif`
    files "fall outside the grant as well" and carry no licence statement. `src/z486/LICENSE` is the
    plain Apache text. The same wording is in the fork's `main` and in the predecessor z386's
    `LICENSE-SCOPE.md`; neither states terms for any data file. **What the bitstream embeds**
    (loaded by `$readmemh`/`init_file`, so each is in every `.rbf`):
    - `src/z486/ucode.mif` (`z486_mister.qsf` `MISC_FILE`; `ucode_rom.sv` `.init_file("ucode.mif")`)
      and `ucode.hex` (`INIT_HEX`, the simulation image): the 80386 microcode ("Original 80386
      microcode with per-word predecode", `ucode_rom.sv` line 3). `ucode.hex` is `ucode_base.hex`
      ("the original 37-bit extracted microcode", `scripts/ucode_optimize.py` header) plus the
      fork's added bits and rewrites; `scripts/gen_ucode_mif.py` writes the `.mif` from the `.hex`.
      Provenance is Intel silicon extraction/disassembly (the fork's `README.md` Credits name
      reenigne, gloriouscow, smartest blob and Ken Shirriff); the words are Intel's microcode, not
      nand2mario's work.
    - `pla_entry_rom.hex` and `pla_group_entry.hex` (`decoder.sv` `$readmemh`): generated by
      `scripts/gen_pla_entry_rom.sv` and `scripts/gen_pla_group.py` from `pla_entry.svh`, whose
      header reads "Generated opcode-to-microcode-entry PLA from the 80386 decoder ROM dump". Same
      Intel-derived class.
    - `x87/x87_ucode.mif`, `x87_ucode.mem`, `x87_command_decode.mif`, `x87_cordic_atan.mif`,
      `x87_logexp_tables.mif`: generated by `x87/build_x87_microcode.py`,
      `build_x87_command_decode.py`, `build_x87_cordic_table.py`, `build_x87_logexp_tables.py`
      (`x87/README.md`: the control-store source of truth; the generated files are not hand-edited).
      The x87 microcode is the fork author's own design, not an Intel extraction; the generators are
      Apache-covered `*.py`, the outputs are outside the grant only because of their extension.
    - Not embedded: `ucode_base.hex`. Test-only data under `src/z486/tests/` is not in the
      bitstream. **Options for the owner:**
    1. Wait for the author (current plan): ask nand2mario for (a) an Apache-2.0 statement for the
       x87 and PLA-generated files and the `.mif` files derived from the author's own tools, and (b)
       a statement on the Intel-derived microcode image. Cost: none; the answer for (b) may only be
       "no licence can be granted", since Intel's rights are not the author's to give.
    2. Ask only for the x87 files and the generated PLA/ucode `.mif` forms to be brought under the
       fork's grant (a one-line `LICENSE-SCOPE.md` change in the fork, then a re-vendor); keep the
       Intel-derived words documented as "recovered microcode, no licence stated". Cost: a fork
       commit and re-vendor; leaves the 386 microcode question open permanently.
    3. Keep the shipped text (licence to be confirmed). Cost: none; the repository stays correct as
       a statement of fact, and the bitstream's data files remain without stated terms. No option
       can be settled from this repository: no fetched source states terms for these files, and the
       status of the Intel microcode is a legal question for the maintainer. **Affects:** no guest
       software; release paperwork only. **Done when:** for each data file listed above, `NOTICE`
       part 1 and `src/z486/LICENSE-SCOPE.md` (in the fork first, then re-vendored per AGENTS.md
       "The CPU: fork first") state either a confirmed licence from the author or an explicit "no
       licence stated, recovered third-party data", and `python3 tools/check_release_hygiene.py` and
       `tools/check_z486_patch_diff.py` still pass. This is a documentation change; no bench applies
       (the fail-first rule covers behaviour fixes).

235. **Build identification in the OSD.** **DECISION (OWNER).** Now: CONF_STR ends with a bare
    `"V,v"` (`z486_mister.sv:239` `"V,v"`, after `"J,Button 1,Button 2;",`), so the OSD shows no
    version and the shipped RBF is undated. The framework already generates the date: the Quartus
    pre-flow script `sys/build_id.tcl` (wired by
    `PRE_FLOW_SCRIPT_FILE "quartus_sh:sys/build_id.tcl"`, `z486_mister.qsf:248` `set_global_assignment -name PRE_FLOW_SCRIPT_FILE`)
    writes `build_id.v` containing ``
    `define BUILD_DATE "YYMMDD" `` (today `"260927"`, git-ignored, `.gitignore:48`), but nothing in the tree includes it, so the macro is unused. A user or a report therefore cannot tell which release is running. **Options.** (a) Date: add `` `include
    "build_id.v" `` to `z486_mister.sv` and make the last entry `"V,v",`BUILD_DATE`` (the
    Template_MiSTer convention; `sys/` stays untouched). Cost: the CONF_STR constant changes with
    every day a fit is started, so the same source gives a different netlist and a different
    placement per day; `tools/check_fit.py:49` `EXCLUDE_NAMES = (` already excludes `build_id.v`
    from its attribution hash (`EXCLUDE_NAMES`), so the source hash stays stable, but a fit can no
    longer be reproduced from the source alone and the seed-sweep numbers (`docs/fitting.md`: ALM
    and timing vary per source variant) are quoted for a build that cannot be rebuilt bit-identical.
    (b) Release tag: a fixed string in the CONF_STR (`"V,v1.0"`), edited per release:
    fit-deterministic, but a manual step in the release procedure and a lane or dev build shows the
    last tag. (c) Unversioned: change nothing; `docs/policies.md` records that the core is
    unversioned and that a report names the release it runs (the GitHub release's name). Cost: no
    on-screen identification. Not established here: whether the date field of the OSD version
    string has any length limit beyond hps_io's `STRLEN` (it is the CONF_STR size).
    **Decision:** (a), (b) or (c). **Done when:** (a)/(b): the OSD shows the chosen string on a card
    (screenshot in the regression), `tools/check_osd_contract.py` and `check_wiring.py` pass, and
    `docs/fitting.md` states that the source hash excludes `build_id.v` and that fits of one source
    differ by day (a seed sweep is quoted with its build date) or (b) that the tag is part of the
    release procedure; (c): `docs/policies.md` records the core as unversioned and names the
    release's name as what a report quotes. No bench applies: the OSD string has no RTL
    behaviour, so the check is the on-card screenshot and the contract scripts.

236. **`mister_load.sh` and an RBF with no timing record.** **DECISION (OWNER).** `hdmi_gate` in
    `tools/mister_load.sh` (called as `hdmi_gate output_files/artifact-timing.json "$RBF" || exit 1`
    just before the RBF is copied) refuses a below-floor margin, an unparsable record and a record
    whose `rbf_sha256` is another RBF's, but returns 0 (deploys) in two cases: the file is absent
    (`echo "  no $timing: this RBF's pll_hdmi margin is NOT recorded"` ... `return 0`) and the
    record has no setup value (`records no pll_hdmi margin: cannot check it` ... `return 0`). The
    `--selftest` pins both as passing (`"no margin must warn, not refuse"`,
    `"absent file must warn"`, `"no setup value must warn, not refuse"`). `docs/fitting.md` ("The
    framework `pll_hdmi` margin is a deploy gate") states the same: such an RBF is "unrecorded, not
    verified". So an RBF copied without its record, or a pre-guard build, bypasses the gate
    AGENTS.md describes ("the `pll_hdmi` floor and load screen gate a deploy"), although a
    below-floor placement can wedge the HDMI scaler on load (`docs/fitting.md`: the one
    hardware-confirmed wedge, TNS -23.1). `tools/build.py` writes the record through
    `tools/fit_metrics.py --write-artifact` on every build, so a locally built RBF always has one;
    only a hand-copied or old RBF lacks it. The `--no-copy` and `--packs-only` paths do not reach
    the gate (no RBF is deployed). Affected software: none; this is deploy tooling. **Options.** (A)
    Refuse: both lenient branches print the error and `return 1` unless `--allow-marginal-hdmi` (the
    existing escape, message "deploying it unchecked"). Cost: a deliberate deploy of an old or
    foreign RBF needs the flag, and a fit-host RBF fetched without `artifact-timing.json` must be
    fetched with it (`cp <sweep>/seedNNN/output_files/artifact-timing.json output_files/`, or
    `fit_metrics.py --write-artifact` where the sweep metrics exist). Gain: the gate has no silent
    bypass. (B) Warn (today): no workflow cost, but the gate is advisory for any unrecorded RBF, so
    `docs/fitting.md` must say the gate covers recorded RBFs only and the release-candidate
    procedure must require the deploy log to show a `pll_hdmi margin ... ns` line (the release
    already needs the 10-load screen, which would catch a wedge, but only after the deploy).
    Recommendation: A for the absent-file case; the no-margin-field case is the same class and
    should refuse too. **Done when:** (A) both branches refuse without `--allow-marginal-hdmi` and
    deploy with it, the three selftest cases above flip to "must be refused" with an added "the
    escape must override" case for the absent file and the no-margin record,
    `bash tools/mister_load.sh --selftest` prints PASS (it fails before the change because the old
    cases expect a pass), and the `docs/fitting.md` sentence ("unrecorded, not verified") is
    replaced by the refusal rule; or (B) `docs/fitting.md` records warn as the rule and AGENTS.md's
    Releases paragraph / the release-candidate procedure requires the deploy log to show the margin
    line.

270. **Bench policy: reference copies, implementation-detail benches and internal pins.** **WORK**
    (parts (a) and (b), in a cleanup lane after the current release). (a) What compares against a
    copy of our own earlier RTL, or proves a rewrite value-identical to one, is retired: the frozen
    and lockstep copies in `tests/pc9821/` (the `*_ref.sv` files `tools/check_ref_copies.py` lists
    as FROZEN or LOCKSTEP, `pc9821_egc_par.sv` and `cdda_ref.v`; the independent models
    `pc9821_egc_ref.sv` and `pc9821_grcg_ref.sv` are not copies and stay),
    `tools/check_ref_copies.py`, every `*_equiv` bench without an external reference (those that
    compare against the copies, the characterization pins `tram_addr_equiv` and `gvram_porta_equiv`,
    and the z486 `*_equiv` benches), and the yosys value-identity harnesses (`tools/equiv/`,
    `tools/check_micro_equiv.py` and the other `tools/check_*_equiv.py` scripts); and
    `tools/check_cls_netlist.py` is deleted. Each `tools/check_*_inv.py` proof gets a keep-or-drop
    review in the same lane. (b) `tb_pc9821_gamma` and `tb_pc9821_shadowmask`, which compare the
    frozen `sys/` modules with copies of themselves, are retired in the same lane. **Done when:**
    the cleanup lane has removed what (a) and (b) retire, with `tools/check_tests.py`, the manifest
    (`tools/gen_bench_sources.py`), AGENTS.md's gate list and `docs/testing.md` following, and each
    `check_*_inv.py` proof has a recorded keep or drop.

    *The inventory (a)/(b) retire* (each bench's manifest entry in `tools/gen_bench_sources.py`
    states its copy; `tools/check_ref_copies.py` `FROZEN`/`LOCKSTEP` list the copies):
    - copy-comparing benches, each with its copy: `pic_equiv` (`pc9821_pic_ref.sv`),
      `gvram_arb_equiv` (`pc9821_gvram_arb_ref.sv`), `audio_volume_equiv`, `pegc_storebuf_equiv`,
      `pal256_equiv` (`pc9821_gfx_palette_ref.sv`), `egc_serial_equiv` (`pc9821_egc_par.sv`),
      `crtc_geom_equiv`, `gdc2_equiv`, `fdd_media_equiv`, `atapi_equiv`, `pcm86_equiv`,
      `pegc_equiv`, `audio_out_equiv`, `audio_mix_equiv` (the `*_ref.sv` of the same name), and
      `cdda_equiv` (`cdda_ref.v`, the only copy outside `check_ref_copies.py`);
    - the pins `tram_addr_equiv` and `gvram_porta_equiv` (their claims say "characterization, not a
      hardware claim"); the bench-only z486 pins `z486_reloc_equiv`, `z486_reqaddr_equiv` and
      `z486_sigma_equiv` in `tests/pc9821/` (same wording). The fork's own
      `src/z486/tests/tb_addr_unit_reloc_equiv.sv`, `tests/equiv/` and their `Makefile` rules are
      vendored: removing them is a fork change first, then a re-vendor (AGENTS.md "The CPU: fork
      first"), not an edit here;
    - the scripts: `check_ref_copies.py`, `check_micro_equiv.py` with `tools/equiv/*.sv` (and
      `tools/equiv/seq/`), `check_iobus_hit_equiv.py` (a gate-list line in AGENTS.md),
      `check_decode_equiv.py`, `check_cpu_addr_front_equiv.py`, `check_memmap_addr_equiv.py`,
      `check_sdram_pin_equiv.py`, `check_seq_equiv.py`, and `check_cls_netlist.py`. Retiring
      `check_cls_netlist.py` leaves `tools/vqm_equiv.py` (named in `docs/testing.md` for any rewrite
      claimed value-identical) with no caller but that paragraph: delete it too or keep it stated as
      a by-hand tool. `check_cls_netlist.py` exists because Quartus 17.0 once built a
      value-identical split wrong (black screen on hardware, every sim green; its docstring); the
      deletion gives that class of defect up to the hardware regression;
    - (b): `gamma` (oracle: the pre-M10K register-array `gamma_fast`, DUT `sys/gamma_corr.sv`) and
      `shadowmask` (oracle `shadowmask_ref` inside the bench, DUT `sys/shadowmask.sv`). Stays, not a
      copy of our RTL: `pc9821_egc_ref.sv` (NP2kai `mem/memegc.c`/`io/egc.c` transcription,
      `tb_pc9821_egc_conformance`, also used by `pegc_equiv` and `atapi_equiv`, so retiring those
      two leaves its other user), `pc9821_grcg_ref.sv`, `tb_pc9821_pic_ref` / `_pit_ref` /
      `_memmap_ref` (NP2kai-checked, not copies), and `tb_pc9821_video_cleaner_equiv` (the oracle is
      the framework's `sys/video_cleaner.sv`, an external frozen reference). *Before each
      retirement*, move what the bench asserts that is NOT a comparison with the copy:
      `egc_serial_equiv`'s by-value leg (a CPU read the cycle after a posted WS_CPU write returns
      the written word on the four planes and in the compare mask, expected values from independent
      arithmetic) and its whole-word scanout-sample check, to `tb_pc9821_egc_conformance` or
      `egc_post_walk`; `pal256_equiv`'s pinned read-during-write behaviour (a dot read of the entry
      the CPU writes in the same clk_sys gets the pre-write byte; the claim calls it the owner's
      decision) to a stand-alone check or an explicit drop; `atapi_equiv`'s packet-command stream
      answers (INQUIRY, MODE SENSE, READ TOC, READ SUB-CHANNEL...) to `tb_pc9821_atapi` if that
      bench does not already hold the values from NP2kai. Then update everything that cites the
      retired names: `NOTICE` lines 99-101 (it lists `cdda_ref.v`, `pc9821_audio_volume_ref.sv`,
      `pc9821_audio_mix_ref.sv` as simulation-only copies), comments in `src/memory/sdram.v`,
      `src/pc9821/video/pc9821_video_cleaner.sv` and `src/pc9821/storage/pc9821_block_share.sv`,
      `docs/timing.md` (17 references), `docs/testing.md`, `docs/fitting.md`,
      `docs/pc9821-port-status.md`, `docs/trade-candidates.md` (T57 names four lockstep benches as
      its "no guest-visible cost" proof, and `check_seq_equiv` appears in other rows: restate the
      proof as the surviving benches), the cites in `tb_pc9821_audio_clip`, `_gdc2_pace`,
      `_grcg_ops`, `_egc_conformance`, `tests/pc9821/bench_sources.sh` (generated: run
      `gen_bench_sources.py`), and `tools/check_tests.py`. `check_dead_files.py`,
      `check_tool_citations.py` and `check_doc_citations.py` find the stragglers. *The
      `check_*_inv.py` review* (criterion: keep a proof that states a safety property a bench cannot
      reach, drop one that restates that a registered fact equals the combinational term it
      replaced; the proposal for the lane's recorded answer): drop `check_win0_moved_inv`
      (`win0_sel_moved == (win0_sel != 8'h08)`), `check_iobus_lane_inv` (lane equals the dropped
      `dev_lane` shadow), `check_gdc_egc_gate_inv` (gate register == `mode2_egc && mode[7]`; its
      `--history` part is already stale per `docs/testing.md`), `check_storebuf_head_inv`
      (registered head facts == the window compares), `check_cpu_run_inv`
      (`cpu_run == rom_ready && !load_error`; first confirm a bench holds the CPU in reset through a
      download, `tb_pc9821_cpu_reset_gate` is the candidate, for its second assertion `download_d`
      implies `!rom_ready`); keep `check_arb_resp_inv` (the arbiter's I0-I4/C1-C3/K1 state
      invariants and D1/D2 data-routing lemmas, a response routed to the wrong owner corrupts data)
      minus its equivalence of `tools/equiv/arb_resp_route.sv`, and `check_spb_ram_inv` part 1 (a
      fill's entry names the word it reads); part 2 (`wr_room`'s `!wt_v` term) follows item 299's
      outcome, and `iobus_formal.py` goes if only dropped proofs use it (`check_arb_resp_inv` does
      not). **Done when** also: each retired bench's by-value legs listed above live in a surviving
      bench, and the citation checks in the gate list pass.

    **Implementation-detail benches and the EGC post walk.** **DECISION (OWNER).** (c) The rewrite
    plan for the benches judged implementation-detail (debug-UART contracts kept only under
    `check_telemetry_contract.py`, internal taps replaced by port or output checks); (d)
    `tb_pc9821_egc_post_walk`, written for an EGC per-word walk the arbiter no longer makes (the
    walk serves the plain and GRCG paths only, `pc9821_gvram_arb.sv` `cc_lane_many`), kept as a data
    check on posted EGC writes that only prints its walk witnesses: retire it or rewrite it. **Done
    when:** (c) and (d) each have a recorded rule in `docs/testing.md`, with the benches they retire
    or relabel changed. *(c), what is on the table.* No list of the judged benches exists in the
    tree; the debug-UART record benches are the candidates (each says it checks a diagnostic record
    format the `tools/decode_*` scripts read, not a hardware fact): `tb_pc9821_dbg_system`,
    `_dbg_record`, `_dbg_cpu`, `_ata_dbg`, `_fdc_log`, `_gdc_log`, `_gfx_msg`, `_perf_msg`,
    `_watchdog`. The contract checks `check_dbglog_contract.py` and `check_telemetry_contract.py`
    already hold the record table and the WDG/PRF/GFX fields against their decoder with no
    simulation. Options: (1) keep the benches, relabel each claim "diagnostic contract, not
    hardware" (cost: none; they still break on a harmless record change); (2) retire the format-only
    checks the two contract scripts already hold, keep the ones that assert a record's value from a
    port or output (e.g. `ata_dbg`'s state byte `0xC0` for a mounted image, `watchdog`'s one-LF
    line); (3) retire all nine. The "internal taps" half is a separate survey: grep the benches for
    hierarchical `dut.` references into a module's internals and list them in the lane before
    choosing a replacement by port or output. *(d), what is on the table.* The bench's two scenarios
    (32-bit EGC 0x3100 put after a partial store lands all four words; a 16-bit EGC write followed
    by an EGC read lands both bytes; the claim says it once failed) assert by value through
    `pc9821_gvram_dut.sv`; its walk witnesses read `dut.u_arb.m_mode`/`m_write` and are only
    printed. Option 1, rewrite: delete the `m_mode` taps and the `walk_cycles` printing and relabel
    it a posted-EGC-write data check. Option 2, retire: `tb_pc9821_egc_conformance`
    (NP2kai-transcribed model, byte-for-byte GVRAM and read data, a 0x3100 copy section and a
    "posted write followed by a same-word read" shape) covers the 0x3100 copy and the read behind a
    posted write, but not obviously the 0x3100 put after a PARTIAL store to the destination word:
    add that case to it first. Either leaves the by-value expectations (independent arithmetic over
    chosen words) intact.

    **`tb_pc9821_gvram_latency`: a ceiling or the machine's pace.** **DECISION (OWNER).** The
    bench's per-operation ns checks are upper bounds only (`floor()` fails only above the capture
    plus its tolerance), so a tree with every `GVRAM_PERIODS` constant zeroed passes all of them:
    every pre-model value the bench lists (write 80 ns, read 180, PW4RW 130, copy 130/260, GRCG 100)
    is faster than its capture. Its claim says so: being faster is legal, the only fail-first check
    is the 50 MHz busy-scene lower bound, and the 100 MHz scene is printed, not asserted.
    **Decision:** keep faster-than-the-machine legal (then assert the 100 MHz scene lower bound
    too), or treat the capture as a floor (a lower bound of the capture minus its tolerance at both
    clocks). **Done when:** the claim states the chosen rule, the bench asserts it, and a mutant
    that zeroes one period is killed when the bench is changed. *The evidence.* The captures: write
    142 ns (`docs/probes/GFXB.TXT`), read 478 ns, PW4RW 300.0, PLANE_COPY 320.4/640.9, GRCG RMW
    103.9 (`docs/probes/GFX2.TXT`; `docs/gvram-timing.md` table); the periods are
    `GVRAM_WR_HOLD`/`GVRAM_RD_HOLD` and the others in `pc9821_gvram_arb.sv`
    (`localparam ... GVRAM_RD_HOLD = ... 64'd478`). Option A (faster legal): matches
    `docs/trade-candidates.md`'s rule that a cost under the machine's number is fidelity-neutral and
    T28's refusal wording (a build slower than the machine is the failure); a pre-model tree still
    passes the per-operation checks, so the lower bound that kills a zeroed period is only the
    busy-scene one (80 % of the 3743 clk_sys reconstruction at 50 MHz; add the same at 100 MHz,
    which needs the reconstruction in ns, since the scene is clk_sys-denominated). Option B (capture
    as a floor, both clocks, with the existing 8 % tolerance): a zeroed or shortened period fails
    per operation, and the core can never run these GVRAM shapes faster than the Xe10 at any profile
    clock; cost: it forbids a faster GVRAM redesign without a trade row (policies "no guest-visible
    latency regression" covers slower, not faster), and its tolerance has to be chosen (the
    capture's own noise: GFX2 rows agree to 15 % net of their control row, `docs/gvram-timing.md`).

    **Benches that pin exact latency and handshake laws.** **DECISION (OWNER).** Several benches
    hold an exact internal timing that no capture prices, so a correct and faster redesign fails
    them: the GRCG/EGC store hold bounds and array-access counts (`tb_pc9821_gfx_engine_hold`,
    `tb_pc9821_gfx_walk_hold`), the one-clk_sys store hold (`tb_pc9821_gvram_decouple`), the store
    buffer's `in_ready` on a full buffer (`tb_pc9821_pegc_store_rate`'s full-buffer-combine leg),
    the 3-clk enqueue / 4-clk deliver depth (`tb_pc9821_kbd_pipeline`), the throttled bridge's snoop
    hold and exact snoop count (`tb_pc9821_dma_snoop_throttle`), and the exact host-cost and stall
    laws (`tb_pc9821_block_hostcost`, `tb_pc9821_rt_queue`, `tb_pc9821_subsystem_stalls`). Each is a
    latency/area trade (`docs/trade-candidates.md`), not a hardware fact. **Decision:** which stay
    as project gates (labelled as such in their claims) and which become bounds or guest-visible
    period checks against the captures. **Done when:** each named bench's claim says which it is,
    the converted ones assert bounds or captured periods, and `docs/trade-candidates.md` records the
    gates that stay. *The options per bench.* (i) Project gate: the claim opens "PROJECT GATE, not a
    hardware fact" and the exact value stays; the redesign that changes it edits the bench in the
    same change and cites the trade row (cost: a faster correct design fails until edited; benefit:
    a silent latency drift is caught). (ii) Bound: assert only the capture-derived ceiling (the
    machine's time for that shape, as `gvram_latency` does) or, for a protocol law (a full buffer
    must back-pressure, a snoop must not be lost), the safety property instead of the count.
    Evidence to attach per bench in the lane: whether a capture prices it (`gfx_*_hold`,
    `gvram_decouple` and `pegc_store_rate` sit under GFX2/GFXB/EGCP rows in `docs/probes/`;
    `kbd_pipeline`, `dma_snoop_throttle`, `block_hostcost`, `rt_queue` and `subsystem_stalls` price
    internal queue depth or host-side cost with no capture, which are the natural (i) set), and the
    T-row the exact value belongs to. Not decided here; the lane records the choice per bench.
