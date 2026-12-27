# Gaps in the z486 fork's benches.

- Status: **WORK**
- Theme: cpu

From a review of what the gates prove. All are made in the fork first:

- simulation-only asserts in `z486.sv` and `l1_cache.sv` on the order of memory requests and responses;
- `tb_fill_response` and the coherency benches on the VIPT path without the slack they now allow;
- external snoops driven during generated instruction pairs;
- single-step, NMI and INTR arriving at each point of a REP string instruction, checked against the
  reference's resume point and flags;
- a Dhrystone gate that compares the cycle count with the recorded value, as the core's does
  (`docs/dev/dhrystone-numbers.md`);
- `tb_test386` and `tb_x87_testfloat`, which `test-release` skips because their inputs (the test386 build,
  Berkeley TestFloat's `testfloat_gen`) are outside the tree (`src/z486/tests/check_gate_benches.py`).

**Done when:** each is in the fork's `test-release` or its release procedure and passes, and the core vendors
that commit.
