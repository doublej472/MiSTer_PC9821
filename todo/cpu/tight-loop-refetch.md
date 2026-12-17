# A two-instruction loop runs at 2 or 4 CPU clocks an iteration, set by how it is entered.

- Status: **DECISION (OWNER)**
- Theme: cpu

z486's prefetch queue has two steady states for a cached DEC/JNZ. Redirecting inside the queue
(`src/z486/z486_btb_pf.sv` `d1_back_hit`) takes 2 clocks an iteration. It needs no instruction
fetch in flight, and a refetch always starts one for the next line, which is still in flight one
clock later when the JNZ redirects: so a loop entered on a refetch refetches on every iteration
and takes 4. A cold I-cache line or a branch mispredicted at the loop's entry puts it there, at
any CPU Speed. The throttle tier measures it (`tests/pc9821/run_throttle.sh`, 4096 iterations, 50
MHz clk_sys): 16456 CPU clocks at Full, 16403 to 16407 at 33, 25 and 16 MHz, 8206 or 8207 from 12
MHz down. A third instruction in the body leaves one state (3 clocks an iteration). The i486 takes
4 (Intel486 PRM, instruction timing: DEC reg 1, Jcc taken 3), so the slower state is the
documented one and the faster one is up to twice as fast: a delay loop calibrated in one state and
run in the other is off by two. **Done when:** the owner keeps it (a line in
`docs/dev/z486-local-patch.md`, "Differences from the i486 the fork keeps") or chooses one state, and
the fork carries it with a bench and its Dhrystone attribution.
