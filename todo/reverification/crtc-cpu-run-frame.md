# CRTC state when cpu_run falls and rises within one frame.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

In `pc9821_raster_reseed.sv`, `run_r` rises and `crtc_hold` falls on the same frame end. If `cpu_run_ld` drops
and returns before the frame in progress ends, `cpu_run_crtc` stays high: the CRTC is not cleared and the
previous guest's sync block, mode and pitch carry into the new run, while every other block restarts. NP2kai's
`pccore_reset` restarts the frame events. `tb_pc9821_raster_run_fall` raises `cpu_run_ld` again only after the
second frame end, so it misses this.

**Reachability is open.** A pack sent under reset cannot hit it, since `rst_q[R_CRTC]` clears the CRTC. The
path is the OSD load of a second pack with `status[0]` low. It needs the whole 1 MiB (524288 words) to load
inside one frame (1.53-1.60 M clk_sys, 17.7 ms), which is 3 clk_sys a word. The rate on a card is not
measured. Affected software: none known; a restarted guest programs the CRTC itself.

It closes in one of two ways:

- a card measurement shows that the load takes longer than a frame, and `docs/dev/timing.md` records it; or
- `tb_pc9821_raster_run_fall` has a case that fails today: the 550-line block {10 4e 47 25 07 14 e0 a1} is
  running, `cpu_run_ld` drops for about 10 clk at line 100; the frame in progress ends on 549/847 and the next
  one on 439/847 after 1 595 088 clk +-10. The fix drops `cpu_run_crtc` for one clock at that frame end,
  without delaying the rise by a frame.

**Done when:** one of the two is in the tree.
