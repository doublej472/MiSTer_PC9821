# CRTC state when cpu_run falls and rises within one frame.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

Now:
`src/pc9821/core/pc9821_raster_reseed.sv` holds the CRTC with
`assign cpu_run_crtc = run_r || crtc_hold;` (line 40) and
`rst_n_sys_crtc = !(rst_q[R_CRTC] || !cpu_run_crtc)` (`pc9821_system.sv:1319` `wire rst_n_sys_crtc = !(rst_q[R_CRTC] ||`),
so the CRTC's configuration is cleared only when `cpu_run_crtc` is low.
`run_r <= cpu_run_ld && (run_r || fe_first)` (line 33) rises only on a frame end;
`crtc_hold <= run_r || (crtc_hold && !fe_first)` (line 36) falls on that same frame end. If
cpu_run_ld falls and rises again before the frame in progress ends, then at that frame end
`run_r` becomes 1 on the edge where `crtc_hold` becomes 0: `cpu_run_crtc` stays high,
`crtc_fall` never fires, no CRTC clear and no `reseed_dot` happen, and the previous guest's sync
block, mode and pitch registers carry into the new run (while every other block, reset by
`!cpu_run`, restarts). `tb_pc9821_raster_run_fall` only raises cpu_run_ld again a third of a
frame after the second frame end, so it never covers this. Reachability: a pack download through
the reset path cannot hit it. Main_MiSTer sets status[0] across the boot0.rom transfer
(`z486_mister.sv:254` `wire reset_req = buttons[1] | status[0] |`,
`tb_pc9821_boot0_load.sv:2` `TB_PC9821_BOOT0_LOAD: the firmware pack sent as`, release 20261010
user_io.cpp:1613/1684/1774), and the held reset clears the CRTC through `rst_q[R_CRTC]`
independently of cpu_run_crtc. The open path is the OSD load of a second pack with status[0] low
(menu.cpp:2752, exercised by `tb_pc9821_boot0_load`): cpu_run falls at the download's start
(`pc9821_rom_loader.sv:106` `cpu_run <= rom_ready_nx`; `:83` `rom_ready_nx  = sel_edge ? 1'b0`
clears it) and rises two cycles after its end. The rise lands inside the frame cpu_run fell in
only if the 1 MiB download (524288 words, each a loader write handshake) finishes in under one
frame (1.53-1.60 M clk_sys, 17.7 ms at the power-on raster). The download rate on a card is not
measured here, so reachability is open (see below). No title is known to be affected: a guest
restarted by a second OSD load re-programs the CRTC itself. Correct behaviour: a restarted guest
sees the same CRTC state the fall-then-wait case gives it, the power-on geometry (the frame
after the fall ends on 439/847, 1 595 088 clk; asserted by `tb_pc9821_raster_run_fall`), the
same state a machine reset gives (NP2kai pccore_reset restarts the frame events,
nevent_allreset, as the module header cites). No hardware capture bears on this; the reference
is that every other block restarts on cpu_run's fall. **Done when:** `tb_pc9821_raster_run_fall`
gains a case in which a guest raster (the 550-line block {10 4e 47 25 07 14 e0 a1}) is running,
cpu_run_ld pulses low for about 10 clk at line 100 and rises again before that frame ends, and
the checks are: the frame cpu_run fell in completes on the guest's 549/847, and the frame after
the rise ends on the power-on 439/847, 1 595 088 clk +-10, with the counter never leaving 848 x
440 after it (expected values are the existing case's, not RTL output). The case FAILS on
today's RTL (the guest's 550-line geometry carries on) and passes after a dedicated clear:
`cpu_run_crtc` must drop for one clock at the frame end where hold ends while a new run starts
(for example a registered fall flag), without delaying the rise by a frame (a latency trade the
maintainer decides). Mutation-check the case with `tools/testing/mutate_bench.py`. If the owner prefers,
the item closes instead once a card measurement shows the download cannot finish inside one
frame; then record the measured time in `docs/dev/timing.md` and delete the item.
