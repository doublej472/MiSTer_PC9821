# The PEGC scan's request cone, which no fit has judged.

- Status: **WORK**
- Theme: reverification

`pc9821_pegc_scan.sv` computes in one cycle, from `line_base_q` and `fetch_w`, a 17-bit add (`off_dw`), a
14-input AND (`wrap_cut`) and a 4-bit select (`burst_len`). The result drives the port-3 SDRAM request (with a
second add for `mem_addr`) and the update of `fetch_w`, `beats_left` and `split_rest` under `mem_ready`. A
slow path here would limit the whole core's clock. `tools/timing/census.tcl` and `census.py` have no cone for
it; its endpoints are counted as "other" or not at all. For scale, the judged iobus cone's worst paths were
-0.355 ns (`iocone_selq.rpt`) and -1.424 ns (`iocone_base.rpt`) on a seed with clk_sys at -5.514 ns.

**Steps:**

1. Add a block like `iocone_*` to `census.tcl`: `report_timing -setup` to the `u_pegc_scan` registers
   (`fetch_w`, `beats_left`, `split_rest`, `req_inflight`, `line_base_q`, `restart_pend`) and from
   `line_base_q` and `fetch_w` into the SDRAM controller's port-3 registers, as `pscan_*.rpt`. Name the cone
   in `census.py`.
2. Read it in the next release sweep. If its worst path is within 1 ns of the seed's clk_sys WNS, or on the
   `ends_sys.rpt` list, register `wrap_cut`, `to_end` and `burst_len` at the line restart and after each
   accepted burst; the 10-beat response hides the step. The first request of a line must issue in the same
   cycle as now.

**Done when:** the sweep shows the cone clear of the critical paths, or step 2 is in with
`tb_pc9821_pegc_scan_wrap`, `tb_pc9821_pegc_scan_dot`, `tb_pc9821_pegc_scanout` and the boot golden unchanged.
