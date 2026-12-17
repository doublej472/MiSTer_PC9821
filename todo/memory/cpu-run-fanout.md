# `cpu_run` fans out raw into the CPU request gating.

- Status: **WORK**
- Theme: memory

In a full-fit census taken before the six-stage CPU, `cpu_run` was the largest single-register cone on
`clk_sys` after the registered reset tree: about 17,200 endpoints, most of it the
`cpu_valid && cpu_run` request gating (about 7,200 endpoints into the GVRAM RAM), not resets. Two
registers carry it, both raw: the loader's
`cpu_run` (`pc9821_rom_loader`: `cpu_run    <= rom_ready_nx && !load_error_nx;`; exported as
`cpu_run_ld`) and the system's `cpu_run`, which is `run_r` in `pc9821_raster_reseed`
(`run_r <= cpu_run_ld && (run_r || fe_first);`, `assign cpu_run = run_r;`; it rises at the first
frame end after `cpu_run_ld`, `docs/dev/trade-candidates.md` T93, and the same edge re-seeds the
raster counter: `reseed_cnt` includes `run_r && !run_d`). Who reads which:
`pc9821_memory_subsystem` gates with the loader's register (its `cpu_run` output is the
loader's, `.cpu_run(cpu_run)` at the loader instance; `cpu_valid && cpu_run && ...` at
`gvram_select`, `open_select`, `peg_reg_select`, the map request, and `!cpu_run` in its resets);
`pc9821_system` uses `run_r` for the CPU reset gate (`pc9821_cpu_reset_gate`: `hold` reloads to
`HOLD_CYCLES` = 15 while `!cpu_run`, release needs `hold == 0`), the iobus and device resets and
`wdg`. Registering moves the release edge by one clock, and a registered copy of `run_r` must
move the raster re-seed with it or the guest's first raster clocks change. The memory-side copy
is the cheaper cut: the CPU is still held in reset for at least 15 clk after `run_r` (which is
at or after `cpu_run_ld`'s rise), so a one-clock-late rise of a gating copy of `cpu_run_ld` sees
no CPU request; only its fall (a download or `load_error` stopping the machine, already one clk
after `ioctl_download`, `docs/dev/timing.md` "The download gate") needs care, because a late fall
lets a request through while `loader_owns`. This is a guest-invisible timing improvement, so it
needs no owner decision
(`docs/dev/policies.md`).

A later 6-seed census of the `base` build, also before the six-stage CPU, has the loader's `cpu_run`
as the worst source of no endpoint on any seed, and `run_r` of 13-152 endpoints (worst -1.05 to
-1.64 ns), almost all in `pc9821_fdd_media`. That report keeps one path per endpoint, so a `cpu_run`
path that is second-worst at a GVRAM endpoint does not show. Next: a `report_timing -setup -from`
each of the two registers (or a `cone_cpu_run` group in `tools/timing/census.tcl`,
`docs/dev/fitting.md`) on a current fit; if neither has failing paths beyond the `run_r` ->
`pc9821_fdd_media` set, the item narrows to that set or closes. **Done when:** a `-from cpu_run` /
`-from run_r` report on a current fit still shows
the cone; `cpu_run` reaches its consumers through
registered copies (as the reset tree does for reset), with the re-seed moved together if `run_r`
itself is registered; a bench shows the release edge is guest-invisible: the first CPU fetch
after a core load is on the same clk_sys as before (`tb_pc9821_boot0_load`,
`tb_pc9821_cpu_reset_gate` and `tb_pc9821_raster_hold` hold the load, the gate and the raster;
add the first-fetch clock and the fall case: no `cpu_valid` reaches the map while
`loader_owns`), fail-first by a planted copy that moves the re-seed without `run_r`, with the
expected clocks taken from the pre-change run, not from the new RTL; the boot goldens are
unchanged or move by the documented clock and are attributed; a seed sweep shows the cone
cleared without a `pll_hdmi` or SDRAM I/O loss; and the `cpu_run` sentences in `docs/dev/timing.md`
(the download gate paragraph: "`cpu_run` is a register of `pc9821_rom_loader`"),
`docs/dev/testing.md` (the `check_cpu_run_inv` line) and `pc9821_memory_subsystem.sv` are updated,
with `tools/formal/check_cpu_run_inv.py` kept true.
