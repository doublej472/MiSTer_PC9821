# Open findings of the release candidate's test review: the z486 fork's benches.

- Status: **WORK**
- Theme: cpu

A test review ranked the gaps in what the gates prove. The CPU-side
items not yet done, all made in the fork first (`AGENTS.md`, "The CPU: fork first"):

- **Simulation-only ordering asserts** in `z486.sv` and `l1_cache.sv`: assertions, compiled out
  of synthesis, that hold the order of requests and responses the pipeline and the cache rely on.
- **`tb_fill_response` and the coherency benches on the VIPT path**, run without the slack they
  now allow, so a fill or snoop ordering fault on the virtually indexed path fails them.
- **A snoop port and generated instruction-pair programs** in the fork's benches: external snoops
  driven during generated pairs of instructions.
- **A TF/NMI/INTR matrix over REP strings**: single-step, NMI and INTR arriving at each point of
  a REP string instruction, against the reference's resume point and flags.
- **The fork's Dhrystone gate compares cycles**: its release gate checks the cycle count against
  the recorded value, as the core's gate does (`docs/dev/dhrystone-numbers.md`).
- **`tb_test386` and `tb_x87_testfloat`**: `src/z486/tests/check_gate_benches.py` lists them as
  needing files from outside the tree (test386's build output, Berkeley TestFloat's
  `testfloat_gen`), so `test-release` runs neither; provide those inputs to the gate or run the
  two at release.

**Done when:** each point is in the fork's `test-release` (or its release procedure), passes
there, and the core re-vendors the commit that carries it.
