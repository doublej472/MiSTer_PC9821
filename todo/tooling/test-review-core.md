# Open findings of the release candidate's test review: the core's benches and tiers.

- Status: **WORK**
- Theme: tooling

A test review ranked the gaps in what the gates prove. The core-side
items not yet done, highest rank first:

- **The phase-swept DMA burst** at several CPU speeds: a DMA burst swept across the CPU's bus
  phases, run at more than one throttle speed (the first user of
  `todo/tooling/system-tier-snapshots.md`).
- **A PIT boundary-count table**: a bench over each mode at the boundary counts of its range, and a correction of `tests/pc9821/tb_pc9821_pit_ref.sv`'s claim of what NP2kai
  does, to what NP2kai's `io/pit.c` actually does.
- **Product-config tier runs with latency jitter**: the integrated tiers at the core's shipped
  configuration, with `tests/pc9821/sdram_backend_model.sv` varying its latency.
- **`tools/bench.py --changed` selecting the tiers**: a change to a source an integrated tier
  builds names that tier, not only the battery's benches.
- **The INTA withdrawal leg of `tests/pc9821/run_throttle.sh`**: an interrupt request withdrawn
  between the two INTA cycles, under the throttle.

**Done when:** each point has its bench or tier run in the gates, each new check proved able to
fail with `tools/testing/mutate_bench.py`, with expected values from the references.
