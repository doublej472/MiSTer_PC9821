# Bench policy: implementation-detail benches, a latency ceiling and exact-latency pins.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

Three decisions that follow `todo/tooling/bench-reference-copies.md`'s cleanup.

**Implementation-detail benches and the EGC post walk.** **DECISION (OWNER).** (c) The rewrite
plan for the benches judged implementation-detail (debug-UART contracts kept only under
`check_telemetry_contract.py`, internal taps replaced by port or output checks); (d)
`tb_pc9821_egc_post_walk`, written for an EGC per-word walk the arbiter no longer makes (the
walk serves the plain and GRCG paths only, `pc9821_gvram_arb.sv` `cc_lane_many`), kept as a data
check on posted EGC writes that only prints its walk witnesses: retire it or rewrite it. **Done
when:** (c) and (d) each have a recorded rule in `docs/dev/testing.md`, with the benches they retire
or relabel changed. *(c), what is on the table.* No list of the judged benches exists in the
tree; the debug-UART record benches are the candidates (each says it checks a diagnostic record
format the `tools/debug/decode_*` scripts read, not a hardware fact): `tb_pc9821_dbg_system`,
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
103.9 (`docs/probes/GFX2.TXT`; `docs/dev/gvram-timing.md` table); the periods are
`GVRAM_WR_HOLD`/`GVRAM_RD_HOLD` and the others in `pc9821_gvram_arb.sv`
(`localparam ... GVRAM_RD_HOLD = ... 64'd478`). Option A (faster legal): matches
`docs/dev/trade-candidates.md`'s rule that a cost under the machine's number is fidelity-neutral and
T28's condition (the option is compiled in only where every shape stays under its capture); a pre-model tree still
passes the per-operation checks, so the lower bound that kills a zeroed period is only the
busy-scene one (80 % of `CAP_SCENE_NET` = 2516 clk_sys at 50 MHz,
`tb_pc9821_gvram_latency.sv:154` `if (clk_scene_50 < (CAP_SCENE_NET * 80) / 100)`, with a
125 % ceiling on the next check; 3743 (`CAP_SCENE`) is the gross figure, printed only; the
2516 net value carries no citation of its derivation from GFX2.TXT and gets one in the same
change; add the same bound at 100 MHz,
which needs the reconstruction in ns, since the scene is clk_sys-denominated). Option B (capture
as a floor, both clocks, with the existing 8 % tolerance): a zeroed or shortened period fails
per operation, and the core can never run these GVRAM shapes faster than the Xe10 at any profile
clock; cost: it forbids a faster GVRAM redesign without a trade row (policies "no guest-visible
latency regression" covers slower, not faster), and its tolerance has to be chosen (the
capture's own noise: GFX2 rows agree to 15 % net of their control row, `docs/dev/gvram-timing.md`).

**Benches that pin exact latency and handshake laws.** **DECISION (OWNER).** Several benches
hold an exact internal timing that no capture prices, so a correct and faster redesign fails
them: the GRCG/EGC store hold bounds and array-access counts (`tb_pc9821_gfx_engine_hold`,
`tb_pc9821_gfx_walk_hold`), the one-clk_sys store hold (`tb_pc9821_gvram_decouple`), the store
buffer's `in_ready` on a full buffer (`tb_pc9821_pegc_store_rate`'s full-buffer-combine leg),
the 3-clk enqueue / 4-clk deliver depth (`tb_pc9821_kbd_pipeline`), the throttled bridge's snoop
hold and exact snoop count (`tb_pc9821_dma_snoop_throttle`), and the exact host-cost and stall
laws (`tb_pc9821_block_hostcost`, `tb_pc9821_rt_queue`, `tb_pc9821_subsystem_stalls`). Each is a
latency/area trade (`docs/dev/trade-candidates.md`), not a hardware fact. **Decision:** which stay
as project gates (labelled as such in their claims) and which become bounds or guest-visible
period checks against the captures. **Done when:** each named bench's claim says which it is,
the converted ones assert bounds or captured periods, and `docs/dev/trade-candidates.md` records the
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
