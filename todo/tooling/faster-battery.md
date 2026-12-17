# The Verilator battery's run time sits in a few slow benches.

- Status: **WORK**
- Theme: tooling

About 40 benches take 98% of the battery's run time, and the nine slowest more than half of it
(`video_clk`, `atapi`, `video_reprogram`, `artic_frame`, `hdmi_ce`, `gdc2_scroll`, `snd86_lineout`,
`vmode_notify`, `spb_ram_stress`); a run records its own times in
`tests/pc9821/build/bench-times.json`. **Plan:** trim each slow bench's simulated time (fewer frames, shorter
settle windows, a smaller mode set where one mode proves the same edge) or split it into
benches that run in parallel, keeping every check it makes; then raise `BENCH_JOBS` (and
`VERILATOR_JOBS`) where the memory bound allows. **Done when:** each trimmed or split bench still
fails on the mutants that failed it before (`tools/testing/mutate_bench.py`), its manifest claims are
unchanged or split verbatim, and the battery's wall time is measured lower at the documented job
counts.
