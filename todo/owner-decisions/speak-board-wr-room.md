# Speak Board RAM: wr_room's `!wt_v` term.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

**DECISION (OWNER)** (remove the guard, or keep it
as defence in depth; the work for each is below). `src/pc9821/audio/pc9821_adpcmb_ram.sv`
keeps `!wt_v` in `assign wr_room = !miss && !wt_v && (!cw_last || held[1]);`. `wr_room` has one
consumer: the glue's `wire ramw_ok = !spb || (mem_quiet && ram_wr_room);`
(`src/opna/pc9821_opna.sv`, via `spb_ram_wr_room` in `pc9821_system.sv`). A chip write's byte is
owed (`wt_v <= w_set || (wt_v && f_resp)`) only within two clk of its strobe, and the glue's
`mem_hold` (`mem_hold <= 2'd2` on every memory strobe or fire,
`mem_quiet = (mem_hold == 0) && !op_adpcm_roe && !op_adpcm_wr`) is never quiet in those two clk,
so the term cannot change `ramw_ok`: `tools/formal/check_spb_ram_inv.py` proves `!(mem_quiet && wt_v)`
by induction, and its `--selftest` plant `mem_hold <= 2'd1` (quiet time one enable short) makes
it reachable. The contract is already stated on the RAM side twice: the simulation-only R8 check
`if (wr_rise && wt_v) $fatal(1, "... a write strobe with the previous byte still owed")`
(`pc9821_adpcmb_ram.sv`, in the `synthesis translate_off` block, not under
`SPB_RAM_ALLOW_MISS`), and `tb_pc9821_spb_ram_stress`
(`if (ram_wr && !wr_q && !ram_wr_room) fail("a memory write with no room")`), which fires chip
writes through the real glue and reads `wr_room` as the room term, so that bench keeps `!miss`
and `!cw_last` meaningful. No title or driver depends on the term; it is a hardware-unobservable
guard (no Xe10 capture applies: the term is a core-internal ordering between the glue and the
RAM). Proposal: the owner of the contract is the RAM (its R8 `$fatal`, and the proof beside it),
and the term is removed, giving `assign wr_room = !miss && (!cw_last || held[1]);`, one flop
input fewer on the AND beside `held[1]`. **Done when:** (1) after the edit,
`python3 tools/formal/check_spb_ram_inv.py` still reports PROVEN (its `!(mem_quiet && wt_v)` assertion
is what shows the removal is value-identical against today's glue) and `--selftest` still fails
every plant; (2) a comment next to `wr_room` states the dependence on the glue's quiet time (two
enables after a strobe) in one line, citing `mem_hold`; (3) the R8 `$fatal` is the fail-first
check for a future glue change: prove it by hand once by planting `mem_hold <= 2'd1` in the glue
and running `python3 tools/bench.py tb_pc9821_spb_ram_stress` and `tb_pc9821_spb_adpcmb_ram`,
which must abort with the "previous byte still owed" message (the unmutated tree passes;
expected values come from the proof's reachability, not from the RTL's own outputs); (4) the
Quartus compile has zero `^Error` lines and the gates that touch the Speak Board RAM (the
stress, ram, wait and play benches, `run_integrated_build.sh`) pass. If the owner wants the
guard kept as defence in depth for the glue, close the item instead by writing that choice into
the comment at `wr_room` and keeping the proof as the check; `todo/tooling/bench-reference-copies.md`'s cleanup lane then
decides whether `check_spb_ram_inv.py` stays.
