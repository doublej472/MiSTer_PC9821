# Bench policy: implementation-detail benches, a latency ceiling and exact-latency pins.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

**Sorted under the Xe10-matching policy (ce67148b3). Only (c) is the owner's.**

- (d): option (1). The walk witnesses are only printed, so they assert nothing. The data checks stay.
- 2: re-sorted by the Xe10-timing rule (c5138c16f): (B) under CPU IO port timing `Xe10`, where the capture is the
  target, a floor within the 8 % tolerance and a ceiling; (A), a ceiling only, under `Fast`.
- 3: no bench pins an exact latency. The four with captures become (ii), a ceiling at the captured value, and
  under `Xe10` timing also a floor within the tolerance. The five without become (i), labelled project gates.

**Owner question:** for the nine diagnostic-record benches (c), choose between (1) keeping all nine, labelled
"diagnostic contract, not hardware"; (2) retiring the format-only checks, which `check_dbglog_contract.py` and
`check_telemetry_contract.py` already hold without simulation, and keeping those that assert a value from a
port or output; and (3) retiring all nine. **Recommended:** (2). This is a rule for the test suite, which the
policy does not cover.

Three separate decisions. The letters (c) and (d) are kept from an earlier list.

**1. Benches of implementation detail.**

- **(c) The diagnostic-record benches:** `tb_pc9821_dbg_system`, `tb_pc9821_dbg_record`, `tb_pc9821_dbg_cpu`,
  `tb_pc9821_ata_dbg`, `tb_pc9821_fdc_log`, `tb_pc9821_gdc_log`, `tb_pc9821_gfx_msg`, `tb_pc9821_perf_msg`,
  `tb_pc9821_watchdog`. They check a debug-record format, not a hardware fact, and `check_dbglog_contract.py`
  and `check_telemetry_contract.py` already hold the field layouts without simulation. Options: (1) keep them,
  labelled "diagnostic contract, not hardware"; (2) retire the checks of format only and keep those that
  assert a value from a port or output; (3) retire all nine. Benches that read a module's internals through
  `dut.` need a separate survey first.
- **(d) `tb_pc9821_egc_post_walk`:** written for a per-word EGC walk the arbiter no longer makes. Its data
  checks are valid; its walk witnesses are only printed. Options: (1) delete the witnesses and relabel it a
  posted-EGC-write data check; (2) retire it, after adding its one uncovered case, a 0x3100 put after a
  partial store to the same word, to `tb_pc9821_egc_conformance`.

**2. `tb_pc9821_gvram_latency`: a ceiling or the machine's pace.** Its per-operation checks are upper bounds,
so a tree with every `GVRAM_PERIODS` constant at zero passes them. Captured: write 142 ns
(`docs/probes/GFXB.TXT`), read 478, PW4RW 300.0, plane copy 320.4/640.9, GRCG RMW 103.9
(`docs/probes/GFX2.TXT`). Before the model the core gave 80, 180, 130, 130/260 and 100.

- (A) Faster than the machine stays legal, as the rules of `docs/dev/trade-candidates.md` and T28 have it.
  Then the busy-scene lower bound (80 % of 2516 clk_sys, asserted at 50 MHz only) is also asserted at 100 MHz,
  and the 2516 gets its derivation.
- (B) The capture is also a floor, at both clocks, with the 8 % tolerance. A shortened period then fails, but
  a faster GVRAM redesign needs a trade row.

**3. Benches that pin an exact internal latency**, so that a correct and faster redesign fails them:
`tb_pc9821_gfx_engine_hold`, `tb_pc9821_gfx_walk_hold`, `tb_pc9821_gvram_decouple`,
`tb_pc9821_pegc_store_rate` (the full-buffer leg), `tb_pc9821_kbd_pipeline`, `tb_pc9821_dma_snoop_throttle`,
`tb_pc9821_block_hostcost`, `tb_pc9821_rt_queue`, `tb_pc9821_subsystem_stalls`. Per bench: (i) a project gate,
labelled "PROJECT GATE, not a hardware fact", edited by the change that moves it; or (ii) a bound, from a
capture or from the protocol's safety property. The first four shapes have captures in `docs/probes/`; the
last five have none and are the natural project gates.

**Done when:** the choices for (c) and (d) are in `docs/dev/testing.md` and carried out;
`tb_pc9821_gvram_latency`'s claim states its rule and a zeroed period kills it if B is chosen; and each bench
of part 3 says which kind it is, with the gates that stay listed in `docs/dev/trade-candidates.md`.
