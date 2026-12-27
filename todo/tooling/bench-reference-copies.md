# Bench policy: retire the reference copies and the internal pins.

- Status: **WORK**
- Theme: tooling

Part (a) is one cleanup lane, after the current release. Until the lane runs, each
copy keeps the `SPDX-License-Identifier` and copyright lines of its source (`NOTICE` lists
`cdda_ref.v` as a BSD-2 copy). (a) What compares against a
copy of our own earlier RTL, or proves a rewrite value-identical to one, is retired: the frozen
and lockstep copies in `tests/pc9821/` (the `*_ref.sv` files `tools/check/check_ref_copies.py` lists
as FROZEN or LOCKSTEP, `pc9821_egc_par.sv` and `cdda_ref.v`; the independent models
`pc9821_egc_ref.sv` and `pc9821_grcg_ref.sv` are not copies and stay),
`tools/check/check_ref_copies.py`, every `*_equiv` bench without an external reference (those that
compare against the copies, the characterization pins `tram_addr_equiv` and `gvram_porta_equiv`,
and the z486 `*_equiv` benches), and the yosys value-identity harnesses (`tools/equiv/`,
`tools/formal/check_micro_equiv.py` and the other `tools/formal/check_*_equiv.py` scripts). Each `tools/formal/check_*_inv.py` proof gets a keep-or-drop
review in the same lane. **Done when:** the cleanup lane has removed what (a) retires, with `tools/testing/check_tests.py`, the manifest
(`tools/gen/gen_bench_sources.py`), AGENTS.md's gate list and `docs/dev/testing.md` following, and each
`check_*_inv.py` proof has a recorded keep or drop. `check_cpu_run_inv.py --history` no longer
proves (the loader's `load_error` gained `short_end` after the recorded base) and
`check_gdc_egc_gate_inv.py --history`'s crtc/grcg records no longer match; both selftests skip
the equivalence plants until a clean equivalence holds, so for those two only the keep-or-drop
decision remains.

*The inventory (a) retires* (each bench's manifest entry in `tools/gen/gen_bench_sources.py`
states its copy; `tools/check/check_ref_copies.py` `FROZEN`/`LOCKSTEP` list the copies):
- copy-comparing benches, each with its copy: `pic_equiv` (`pc9821_pic_ref.sv`),
  `gvram_arb_equiv` (`pc9821_gvram_arb_ref.sv`), `pegc_storebuf_equiv`,
  `pal256_equiv` (`pc9821_gfx_palette_ref.sv`), `egc_serial_equiv` (`pc9821_egc_par.sv`),
  `crtc_geom_equiv`, `gdc2_equiv`, `fdd_media_equiv`, `atapi_equiv`, `pcm86_equiv`,
  `pegc_equiv` (the `*_ref.sv` of the same name), and
  `cdda_equiv` (`cdda_ref.v`, the only copy file outside `check_ref_copies.py`);
- benches the first inventory missed: `block_cap_equiv` (`pc9821_block_share_ref.sv`), and three
  whose copy is inside the bench, where `check_ref_copies.py` does not see it: `snd86_join`
  (`tbref_snd86_analog`, `tbref_snd86_join`), `crtc_pal_equiv` (the read-back lanes as of 1358ac579)
  and `wrq` (`wrq_ref`; its 128-write payload and flag-clear checks stay);
- the pins `tram_addr_equiv` and `gvram_porta_equiv` (their claims say "characterization, not a
  hardware claim"). The vendored CPU carries no equivalence benches of its own;
- the scripts: `check_ref_copies.py`, `check_micro_equiv.py` with `tools/equiv/*.sv` (and
  `tools/equiv/seq/`), `check_iobus_hit_equiv.py` (a gate-list line in AGENTS.md),
  and `check_seq_equiv.py`;
- these stay, not copies of our RTL: `pc9821_egc_ref.sv` (NP2kai `mem/memegc.c`/`io/egc.c` transcription,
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
  retired names: `NOTICE` (it lists `cdda_ref.v` as a simulation-only copy), comments in `src/memory/sdram.v`,
  `src/pc9821/video/pc9821_video_cleaner.sv` and `src/pc9821/storage/pc9821_block_share.sv`,
  `docs/dev/timing.md` (18 lines; `grep -nE '_equiv|_ref\.sv|check_.*_inv|check_ref_copies|tools/equiv' docs/dev/timing.md`), `docs/dev/testing.md`, `docs/dev/fitting.md`,
  `docs/dev/pc9821-port-status.md`, `docs/dev/trade-candidates.md` (T57 names four lockstep benches as
  its "no guest-visible cost" proof, and `check_seq_equiv` appears in other rows: restate the
  proof as the surviving benches), the cites in `tb_pc9821_audio_clip`, `_gdc2_pace`,
  `_grcg_ops`, `_egc_conformance`, `tests/pc9821/bench_sources.sh` (generated: run
  `gen_bench_sources.py`), and `tools/testing/check_tests.py`. `check_dead_files.py`,
  `check_tool_citations.py` and `check_doc_citations.py` find the stragglers. *The
  `check_*_inv.py` review* (criterion: keep a proof that states a safety property a bench cannot
  reach, drop one that restates that a registered fact equals the combinational term it
  replaced; the proposal for the lane's recorded answer): drop `check_win0_moved_inv`
  (`win0_sel_moved == (win0_sel != 8'h08)`), `check_iobus_lane_inv` (lane equals the dropped
  `dev_lane` shadow), `check_gdc_egc_gate_inv` (gate register == `mode2_egc && mode[7]`; its
  `--history` part is already stale per `docs/dev/testing.md`), `check_storebuf_head_inv`
  (registered head facts == the window compares), `check_cpu_run_inv`
  (its `--history` is stale like `check_gdc_egc_gate_inv`'s, though `docs/dev/testing.md` names
  only the latter; `cpu_run == rom_ready && !load_error`; first confirm a bench holds the CPU in reset through a
  download, `tb_pc9821_cpu_reset_gate` is the candidate, for its second assertion `download_d`
  implies `!rom_ready`); keep `check_arb_resp_inv` (the arbiter's I0-I4/C1-C3/K1 state
  invariants and D1/D2 data-routing lemmas, a response routed to the wrong owner corrupts data)
  minus its equivalence of `tools/equiv/arb_resp_route.sv`, and `check_spb_ram_inv` part 1 (a
  fill's entry names the word it reads); part 2 (`wr_room`'s `!wt_v` term) follows `todo/audio/speak-board-wr-room.md`'s
  outcome, and `iobus_formal.py` goes if only dropped proofs use it (`check_arb_resp_inv` does
  not). **Done when** also: each retired bench's by-value legs listed above live in a surviving
  bench, and the citation checks in the gate list pass.
