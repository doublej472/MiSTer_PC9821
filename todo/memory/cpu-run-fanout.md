# `cpu_run` fans out raw into the CPU request gating.

- Status: **WORK**
- Theme: memory

In a fit census taken before the six-stage CPU, `cpu_run` was the largest single-register cone on `clk_sys`
after the reset tree: about 17,200 endpoints, 7,200 of them into the GVRAM RAM. A later six-seed census, also
before that CPU, showed the loader's `cpu_run` as the worst source of no endpoint, and `run_r` for 13-152
endpoints (worst -1.05 to -1.64 ns), almost all in `pc9821_fdd_media`. It keeps one path per endpoint, so a
second-worst path is hidden.

Two registers are involved:

- the loader's `cpu_run` (`pc9821_rom_loader`) gates requests in `pc9821_memory_subsystem`;
- `run_r` (`pc9821_raster_reseed`) holds the CPU and device resets and re-seeds the raster (T93). A registered
  copy must move the re-seed with it.

The loader's copy is the cheaper cut. The CPU stays in reset at least 15 clocks after `run_r`, so a rise one
clock late is invisible. A late fall could let a request through while `loader_owns`.

**Next:** on a current fit, `report_timing -setup -from` each register (or a `cone_cpu_run` group in
`tools/timing/census.tcl`). Close the item if neither has failing paths; narrow it if only the
`pc9821_fdd_media` set remains.

**Done when:** the cone is gone, or it reaches its consumers through registered copies and: the first CPU
fetch after a load is on the same clk_sys as before (`tb_pc9821_boot0_load`, `tb_pc9821_cpu_reset_gate`,
`tb_pc9821_raster_hold`); no `cpu_valid` reaches the map while `loader_owns`; a planted copy that moves the
re-seed without `run_r` fails; a seed sweep shows no `pll_hdmi` or SDRAM I/O loss; and `docs/dev/timing.md`,
`docs/dev/testing.md` and `check_cpu_run_inv.py` follow.
