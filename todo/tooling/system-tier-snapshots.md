# Snapshots for the system tiers, built out from the boot snapshot tier.

- Status: **WORK**
- Theme: tooling

`tests/pc9821/run_boot_snap.sh` saves and restores the boot tier and proves the round trip (`docs/dev/testing.md`,
"Snapshots of a system tier"): restored runs end in the uninterrupted run's state, hashed over the whole model.

**Left:**

- a shared harness that saves and restores the other system tops, and injects a program after POST;
- latency jitter in `tests/pc9821/sdram_backend_model.sv`, so restored runs do not all replay one memory
  timing;
- a runner with a snapshot cache keyed on the sources that built it (`run_boot_snap.sh` keys a snapshot but
  rebuilds it on every run).

The first user is the phase-swept DMA burst of `todo/tooling/test-review-core.md`. These stay runs from reset:
`run_boot.sh`, `run_boot_real.sh`, the per-speed runs of `run_throttle.sh`, `run_dma_snoop_throttle.sh`, the
battery and the fork's suite.

**Done when:** the three are in the tree and the DMA burst runs from a snapshot whose restored run is shown equal
to a run from reset.
