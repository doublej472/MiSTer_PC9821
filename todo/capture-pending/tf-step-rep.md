# TF single-step across a REP string instruction.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

With TF = 1 the core
traps after each iteration of a REP string instruction: the REP continuation test leaves the
loop when a single-step trap is armed
(`src/z486/z486.sv:3959` `(trap_armed && !inhibit_tf))) || dbg_data_trap_hit);`), so the #DB
is taken with EIP at the REP while the count is non-zero (fork test `rep_tf_step`).
MAME traps after each iteration
(`i386ops.hxx` `i386_repeat`, EIP put back to the REP while the count is non-zero); NP2kai runs
the whole REP in one loop (`ia32/cpu.c`), an emulator shortcut; the Intel486 PRM describes the
trap after each iteration. The references disagree, so the Xe10 decides. Affected software:
debuggers and anti-debug code that single-step a REP; none known. **Xe10 test** (CPUEDGE, core
first): TF = 1, `REP MOVSB` with CX = 3; count the #DB entries and record CX and EIP at each.
**Done when:** the capture is committed and z486 matches it (fork first, a fork test with the
capture's counts) or the difference is recorded in `docs/dev/z486-local-patch.md`.
