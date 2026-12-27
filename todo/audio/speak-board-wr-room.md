# Speak Board RAM: wr_room's `!wt_v` term.

- Status: **WORK**
- Theme: audio

**Settled by the port-range rule (`docs/dev/policies.md`): option (A).** A module may declare a narrower range
if an assertion and a producer-side proof hold it. The `$fatal` is the assertion and
`tools/formal/check_spb_ram_inv.py` is the proof. The policy does not apply, since nothing here is
guest-visible.

`pc9821_adpcmb_ram.sv` has `wr_room = !miss && !wt_v && (!cw_last || held[1])`. The `!wt_v` term can never
matter: the only consumer (`ramw_ok` in `src/opna/pc9821_opna.sv`) also waits for `mem_quiet`, which is never
true in the two clocks `wt_v` is set. `tools/formal/check_spb_ram_inv.py` proves it, and a simulation-only
`$fatal` in the RAM ("previous byte still owed") guards the contract.

**Options:** (A) remove the term, one input fewer beside `held[1]`; **proposed**. (B) Keep it as a guard, and
say so in the comment.

**Done when:** (A) the proof still passes and its planted faults still fail; a one-line comment at `wr_room`
names the dependence on `mem_hold`; `mem_hold <= 2'd1` planted in the glue makes `tb_pc9821_spb_ram_stress`
and `tb_pc9821_spb_adpcmb_ram` abort; and the compile and `run_integrated_build.sh` pass; or (B) the comment
states the choice.
