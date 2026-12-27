# A two-instruction loop runs at 2 or 4 CPU clocks an iteration, set by how it is entered.

- Status: **WORK**
- Theme: cpu

**Settled by the Xe10-matching policy (ce67148b3): one state, made the rule in the fork.** The Xe10 has one
rate: 65535 DEC/JNZ iterations take 0326-0327 ARTIC ticks (40.0 ns an iteration) in every row of
`docs/probes/KIT2-XE10-RISKY-989.TXT:14` `0327 0326 0326`, so two states are not Xe10 behaviour. A delay loop
calibrated in one state and run in the other breaks. The loop's rate is CPU timing, outside the CPU IO port timing
option, so by the Xe10-timing rule (c5138c16f) the rule is the state nearest the Xe10's 40.0 ns at the Xe10's
CPU clock, erring faster: the 4-clock state (the i486's) unless it is slower than that, and otherwise the 2-clock
state, reached from a refetched entry when the fork can, with no Dhrystone loss.

A cached DEC/JNZ loop has two steady states in z486. Redirecting inside the prefetch queue (`d1_back_hit` in
`src/z486/z486_btb_pf.sv`) takes 2 clocks. A loop entered on a refetch (a cold I-cache line or a mispredicted
entry) refetches every time and takes 4. Measured by `tests/pc9821/run_throttle.sh` over 4096 iterations:
16456 CPU clocks at Full, 16403-16407 at 33, 25 and 16 MHz, 8206-8207 at 12 MHz and below. With a third
instruction there is one state of 3 clocks.

The i486 takes 4 (Intel486 PRM: DEC reg 1, Jcc taken 3), so the slow state is the documented one. A delay loop
calibrated in one state and run in the other is off by a factor of two.

Which state a run lands in depends on what ran before it. When each run starts from a state saved after the
pack load, the loop of `tests/pc9821/throttle_guest.s` takes 16426-16451 CPU edges at speeds 1-13; in the
sequential gate (`tests/pc9821/run_throttle.sh`) it takes 8206 from speed 4 on. What carries across the reset
between runs (the branch predictor is the suspect) is not identified.

**Options:** keep both states and document them, or make one state the rule in the fork.

**Done when:** the fork carries the one-state change with a bench and its Dhrystone effect; and the throttle gate either measures a machine
just after reset at every speed or states that it measures a warmed one, with its expected values to match.
