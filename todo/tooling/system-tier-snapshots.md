# Snapshots for the system tiers, built out from the save/restore proof.

- Status: **WORK**
- Theme: tooling

Verilator's save/restore is bit-identical on a timing-free boot top (branch `lane/sim-snapshot`):
a run restored from a snapshot reaches the same state as the run that never stopped. **Plan** a shared harness that saves and restores the system tops; program injection
after POST, so a test starts from a booted machine; latency jitter in
`tests/pc9821/sdram_backend_model.sv`, so a restored run does not replay one fixed memory timing;
a runner with a snapshot cache keyed on the sources that built it; and an anchor run that proves
a restored run matches a run from reset. The first user is the phase-swept DMA burst
(`todo/tooling/test-review-core.md`). These stay runs from reset: `run_boot.sh`,
`run_boot_real.sh`, the per-speed runs of `run_throttle.sh`, `run_dma_snoop_throttle.sh`, the
battery and the fork's suite. **Done when:** the harness, injection, jitter, runner and cache are
in the tree, the anchor run passes, and the phase-swept DMA burst runs from a snapshot.
