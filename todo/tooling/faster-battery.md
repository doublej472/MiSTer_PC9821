# The Verilator battery's run time sits in a few slow benches.

- Status: **WORK**
- Theme: tooling

The whole battery takes about 20 min at the job counts in [`gates.md`](../../docs/dev/gates.md). A few benches hold
about a third of its simulation time: `atapi`, `artic_frame`, `gdc2_scroll`, `hdmi_ce`, `fdc_mf`, `video_reprogram`, and `tv15k_video` (199 s alone,
696 s under a full `--changed` run, past the 600 s `BENCH_TIMEOUT_INT` default). A run
records its own times in `tests/pc9821/build/bench-times.json`, and `LONG_RUN` in `tools/bench.py` lists the benches
built with an optimised model. **Plan:** trim the simulated time of each (fewer frames, shorter settle windows, a
smaller mode set where one mode proves the same edge) or split it, keeping every check. **Done when:** each trimmed or
split bench still fails on the mutants that failed it before (`tools/testing/mutate_bench.py`), its manifest claims are
unchanged or split verbatim, and the battery's wall time is measured lower at the documented job counts.
