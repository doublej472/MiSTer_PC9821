# Gates

Every check a change must pass, and how to run them safely. What each one proves is in
[`testing.md`](testing.md).

## Heavy gates

```
python3 tools/bench.py --all                 # the Verilator battery
python3 tools/check/check_lint.py
python3 tools/gen/gen_bench_sources.py --check
bash tests/pc9821/run_z486_suite.sh          # 375/375, then again at the core's data-cache size
                                             # and the PC-98-map programs at it (Z486_SUITE_PROD=0 skips)
timeout 2400 bash tests/pc9821/run_boot.sh   # boot golden: CYCLES used=1722164
bash tests/pc9821/run_integrated_build.sh    # compile-only: the boot, portharness, userdisk,
                                             # throttle, dma_snoop_throttle, vram_code and boot_snap
                                             # tops the battery cannot build
make -C src/z486/tests dhrystone JOBS=4      # 201346 cy / 121837 instr / CPI 1.653, exact
bash tests/pc9821/run_throttle.sh            # CPU Speed at Full and 33 to 0.5 MHz: TB_PC9821_THROTTLE: PASS
bash tests/pc9821/run_dma_snoop_throttle.sh  # DMA at 1 and 8 MHz: TB_PC9821_DMA_SNOOP_THROTTLE: PASS
bash tests/pc9821/run_vram_code.sh           # code from VRAM, 4 speeds x 2 CPU IO port timings: TB_PC9821_VRAM_CODE: PASS
bash tests/pc9821/run_boot_real.sh           # boot on the real SDRAM controller: CYCLES used=1722180
python3 tools/testing/dhrystone_real.py              # Dhrystone on the real SDRAM controller: 235346, exact
```

Run them one at a time with bounded memory:

- `VERILATOR_JOBS=2 BENCH_JOBS=5` for the battery (about 20 min, 3.6 GB peak) and `JOBS=4` for the z486 Makefile,
  never a bare `-j`.
- Never overlap `run_boot.sh` and `run_integrated_build.sh`: they share an object directory. Never overlap
  `run_boot_real.sh` with either, the two throttle tiers or `run_vram_code.sh` with any of those, or any of them with a Quartus fit.
- A change to the CPU's bus or caches, the throttle, the bus bridge, the DMAC or the I/O bus needs both
  throttle tiers. Only they run the CPU on its gated clock ([CPU speed tiers](testing.md#the-cpu-speed-tiers)).
- An SDRAM controller change shows up as a cycle count only in the two real-controller lines, `run_boot_real.sh`
  and `dhrystone_real.py` ([measurements](testing.md#real-controller-measurements)).

## Reading a result

- A pass is the strict `TB_<NAME>: PASS` line as judged by `tools/bench.py`, never your reading of the output.
- The battery does not include the integrated tiers. After renaming or re-parenting a module, run
  `run_integrated_build.sh`.
- `SKIP` (exit 2) means nothing was checked. It is not a pass.

## While working

- `python3 tools/bench.py <name>` runs one bench.
- `python3 tools/bench.py --changed pc9821` runs the benches whose sources differ from `pc9821`, or all of them
  when a changed file is in no bench's list. It does not replace the battery before a merge.
- Builds use ccache when it is installed (`BENCH_CCACHE=0` turns it off).

## Writing a bench

- It calls `$fatal(1, ...)` on failure: a `$finish` after a FAIL message exits zero.
- It carries its manifest claim verbatim on one line. `tools/testing/check_tests.py` enforces both.
- It must be able to fail: prove it with `tools/testing/mutate_bench.py`. The mutants are not committed
  ([mutation testing](testing.md#mutation-testing-and-ledgers)).

## Static checks

Run each with `python3` from the repository root. Memory caps for the proofs are in
[`testing.md`](testing.md#the-static-contract-checks).

### Contracts, citations and hygiene

```
tools/check/check_wiring.py
tools/check/check_clock_param.py
tools/check/check_reset_coverage.py
tools/check/check_egc_snapshot.py
tools/testing/check_tests.py
tools/check/check_dbglog_contract.py
tools/check/check_telemetry_contract.py
tools/check/check_osd_contract.py
tools/check/check_port_lists.py
tools/check/check_route_pairs.py
tools/check/check_shared_strobes.py
tools/check/check_cpu_domain.py
tools/check/check_mister_layout.py
tools/mister/check_game_sample.py
tools/check/check_dead_files.py
tools/check/check_tool_citations.py
tools/check/check_line_citations.py
tools/check/check_doc_citations.py
tools/check/check_z486_patch_diff.py
tools/check/check_opna_vendor_diff.py
tools/check/check_ref_copies.py
tools/check/check_todo_split.py
tools/check/check_release_hygiene.py
tools/check/check_xe10_table.py
tools/check/check_powerup_init.py
tools/check/check_static_stage.py
tools/fit/check_sdc_exceptions.py
src/z486/tests/check_gate_benches.py
tests/pc9821/test_firmware_tools.py
tests/pc9821/test_mister_card_tools.py
```

### Generated files

```
build_profile.py --check
tools/gen/gen_bench_sources.py --selftest
tools/gen/gen_egc_compare_vectors.py --check
tools/gen/gen_gdc_compare_vectors.py --check
tools/gen/gen_gdc_draw_vectors.py --check
tools/gen/gen_gdc_raw_vectors.py --check
tools/gen/gen_keymap_table.py --check
tools/gen/gen_todo_index.py --check
tools/unwedge/build_unwedge.py --check
tools/gen/gen_xe10_table.py --check
tools/gen/gen_snd86_filter.py --check
tools/gen/gen_xe10_lnx_vectors.py --check
tools/xe10/xe10core.py --selftest --check
```

### Tool selftests

```
build_profile.py --selftest
tools/bench.py --selftest
tools/testing/mutate_bench.py --selftest
tools/check/check_route_pairs.py --selftest
tools/mister/check_game_sample.py --selftest
tools/mister/gallery_diff.py --selftest
tools/check/check_doc_citations.py --selftest
tools/check/check_ref_copies.py --selftest
tools/check/check_todo_split.py --selftest
tools/check/check_release_hygiene.py --selftest
tools/images/pc98_hdd_convert.py --selftest
tools/images/cue2pcd.py --selftest
tools/images/fdconv.py --selftest
tools/images/mkkeymap.py --selftest
tools/mister/zclick.py --selftest
tools/mister/ztype.py --selftest
tools/debug/decode_cdlog.py --selftest
tools/mister/mister_load_loop.py --selftest
tools/mister/mister_unwedge.py --selftest
tools/debug/decode_trace.py --selftest
tools/hwprobe/integ/fatimg.py --selftest
tools/hwprobe/integ/integ_manifest.py --selftest
tools/hwprobe/integ/ovl_extract.py --selftest
tools/hwprobe/xe10t/xe10t_decode.py --selftest
tools/hwprobe/xe10t/xuni_audio.py --selftest
tools/hwprobe/xe10z/xe10z_decode.py --selftest
tools/hwprobe/mputest/mputest_decode.py --selftest
tools/hwprobe/probe2/wipe_decode.py --selftest
tools/hwprobe/cpuedge/cpuedge_decode.py --selftest
tools/debug/sndtest_check.py --selftest
tools/debug/sndtest_balance.py --selftest
tools/hwprobe/pcmvol/pcmvol_decode.py --selftest
tools/hwprobe/pcmvol/pcmvol2_decode.py --selftest
tools/hwprobe/rhyen/rhyen_decode.py --selftest
tools/hwprobe/adpcmb/adpcmb_decode.py --selftest
tools/hwprobe/adpcmb2/adpcmb2_decode.py --selftest
tools/check/check_static_stage.py --selftest
tools/check/check_rtl_tokens.py --selftest
tools/check/check_clock_param.py --selftest
tools/check/check_reset_coverage.py --selftest
tools/hwprobe/idelat/idelat_decode.py --selftest
tools/fit/check_ram_modes.py --selftest
tools/fit/check_sdc_exceptions.py --selftest
tools/fit/check_cdc_fit.py --selftest
tools/xe10/xe10run.py --selftest
tools/xe10/snd86/snd86run.py --selftest
```

### Proofs

```
tools/formal/check_iobus_hit_equiv.py
tools/formal/check_memmap_decode.py
tools/formal/check_iobus_decode.py
tools/formal/check_win0_moved_inv.py
tools/formal/check_iobus_lane_inv.py
tools/formal/check_arb_resp_inv.py
tools/formal/check_gdc_egc_gate_inv.py
tools/formal/check_storebuf_head_inv.py
tools/formal/check_cpu_run_inv.py
tools/formal/check_spb_ram_inv.py
tools/formal/check_event_inv.py
tools/formal/check_micro_equiv.py
tools/formal/check_fir_acc_bound.py
tools/formal/check_cd_phase_range.py
tools/formal/check_sdram_contracts.py
tools/formal/check_sdram_contracts.py --selftest
tools/formal/check_gfx_contracts.py
tools/formal/check_gfx_contracts.py --selftest
tools/formal/check_counters_contracts.py
tools/formal/check_counters_contracts.py --selftest
tools/formal/check_video_contracts.py
tools/formal/check_video_contracts.py --selftest
tools/formal/check_iobus_contracts.py
tools/formal/check_iobus_contracts.py --selftest
tools/formal/check_mpu_contracts.py
tools/formal/check_mpu_contracts.py --selftest
tools/formal/check_cdpath_contracts.py
tools/formal/check_cdpath_contracts.py --selftest
tools/formal/check_sdram_cmd_legal.py
tools/formal/check_sdram_cmd_legal.py --selftest
tools/formal/check_video_fifo_inv.py
tools/formal/check_video_fifo_inv.py --selftest
tools/formal/check_line_doubler_inv.py
tools/formal/check_line_doubler_inv.py --selftest
tools/formal/check_interlacer_ring.py
tools/formal/check_interlacer_ring.py --selftest
tools/formal/check_cdc_video_fifo.py
tools/formal/check_cdc_video_fifo.py --selftest
tools/formal/check_cdc_sample.py
tools/formal/check_cdc_sample.py --selftest
tools/formal/check_cdc_handshake.py
tools/formal/check_cdc_handshake.py --selftest
tools/formal/check_cdc_vpll_req.py
tools/formal/check_cdc_vpll_req.py --selftest
tools/formal/check_cdc_mt32pi_link.py
tools/formal/check_cdc_mt32pi_link.py --selftest
tools/formal/check_pal256_altsyncram.py
```

Notes:

- The proofs take from seconds to about 15 minutes each; `check_event_inv.py` is the longest.
- `check_pal256_altsyncram.py` needs iverilog, and SKIPs without it.
- `check_z486_patch_diff.py` and `check_opna_vendor_diff.py` need an upstream checkout (`--upstream`).
  `check_z486_patch_diff.py` takes a z486 fork clone and compares at the vendored commit that
  [`z486-local-patch.md`](z486-local-patch.md) names, not at the clone's HEAD.
- After an edit that only changes RTL comments or layout, `tools/check/check_rtl_tokens.py REV` proves that no token
  differs from REV.
- `check_release_hygiene.py` needs the untracked `.build/hygiene-names.txt`.

After a compile, also run `tools/fit/check_ram_modes.py` without options: it reads the map report's RAM modes
and counts. To judge a fit, run `tools/fit/check_sdc_exceptions.py --fit <sweep>` and
`tools/fit/check_cdc_fit.py --fit <sweep>`.
