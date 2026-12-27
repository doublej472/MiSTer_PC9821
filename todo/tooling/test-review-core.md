# Gaps in what the core's benches and tiers prove.

- Status: **WORK**
- Theme: tooling

Highest rank first:

1. **A DMA burst swept across the CPU's bus phases** at several throttle speeds (needs
   `todo/tooling/system-tier-snapshots.md`).
2. **A PIT boundary-count table:** each mode at the boundary counts of its range, and `tb_pc9821_pit_ref`'s
   claim corrected to what NP2kai's `io/pit.c` does. The counts NP2kai and MAME disagree on (a count
   of 1 in modes 2 and 3) follow the Xe10 (`docs/probes/KIT14-XE10-PITY.TXT`, `tb_pc9821_pit`).
3. **The integrated tiers at the shipped configuration with latency jitter** in
   `tests/pc9821/sdram_backend_model.sv`.
4. **`tools/bench.py --changed` naming the integrated tiers** a changed source belongs to, not only the
   benches.
5. **An interrupt request withdrawn between the two INTA cycles** under the throttle, in
   `tests/pc9821/run_throttle.sh`.
6. **A device interrupt through `pc9821_system`.** With the IDE, calendar, floppy or sound request cut off from the
   PIC, all 14 benches that build it pass, and the boot tier passes without the IDE request; only the text check
   `tools/check/check_wiring.py` holds those lines. Raise each request through the device's registers and check the
   IRR bit and the vector.
7. **The top level.** No bench builds `z486_mister.sv`, so its joins (CD audio, the audio mix, mount and reset glue,
   the SDRAM backend) are checked as text only.

**Done when:** each point has its bench or tier run in the gates, with expected values from the references,
and each new check is proved able to fail (`tools/testing/mutate_bench.py`).
