# The PEGC scan's request cone, which no fit has judged.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

The
packed scan in `pc9821_pegc_scan.sv` computes, combinationally from `line_base_q` and `fetch_w`,
a 17-bit add (`wire [16:0] off_dw = line_base_q[18:2] + {8'd0, fetch_w};`), a 14-input AND of
its top bits (`wrap_cut = &off_dw[16:3]`), `to_end = 4'd0 - off_dw[3:0]` and a 4-bit select
(`burst_len = (split_rest != 4'd0) ? split_rest : wrap_cut ? to_end : BURST_LEN`). Three things
hang on that result in the same cycle: the port-3 SDRAM request
(`mem_addr = peg_base + {13'd0, off_dw, 2'b00}`, a second add, and
`mem_burstcount = {4'd0, burst_len}`; `u_pegc_scan` in `pc9821_memory_subsystem.sv` ->
`ext_mem3_*` -> `sd3_*` in `pc9821_system.sv`), and the `mem_valid && mem_ready` update of
`fetch_w <= fetch_w + burst_len`, `beats_left <= burst_len` and
`split_rest <= wrap_cut ? (BURST_LEN - to_end) : 4'd0`. `mem_ready` comes from the SDRAM
controller on the same clk_sys. Every build runs past timing closure (`docs/dev/fitting.md`), so
positive slack is not the bar; the bar is that this cone is not among the clk_sys critical paths
(the CPU datapath's, `docs/dev/timing.md`). The census does not look at it:
`tools/timing/census.tcl` writes `ends_sys.rpt` (the worst 4000 clk_sys endpoints) and
`ends_all_setup.rpt` (slack < 0.5 ns), and `tools/timing/census.py` has a cone name for the
store buffer (`u_storebuf`, C5) but none for `u_pegc_scan`, so a scan endpoint is classed
"other" or absent. The comparable judged cone is the iobus one (`iocone_*.rpt`, from
`census.tcl`'s `report_timing -from` over `iobus` registers): on one release
seed (clk_sys -5.514 ns), its worst path through `device_wr_wait` is -0.355 ns
(`iocone_selq.rpt`) and -1.424 ns (`iocone_base.rpt`). Affected: the 256-colour packed display
only (`pegc_256`; the scan is held in reset otherwise); a miss would be a clk_sys path longer
than the CPU's, lowering the whole core's closure. **Done when:** (1) `census.tcl` gains a block
like the `iocone_*` one for the scan, `report_timing -setup -to` the registers
`*pc9821_pegc_scan:u_pegc_scan|{fetch_w,beats_left,split_rest, req_inflight,line_base_q,restart_pend}*`
(and `-from line_base_q*`/`fetch_w*` into the port-3 request registers in the SDRAM controller),
written as `pscan_*.rpt`, and `census.py` names the cone; the release seed sweep
(`docs/dev/fitting.md`) then shows its worst slack against the clk_sys WNS of each seed; (2) if its
worst path is within 1 ns of the seed's clk_sys WNS or on the `ends_sys.rpt` list, `wrap_cut`,
`to_end` and `burst_len` are registered at the line restart and after each accepted burst (the
10-beat response, `BURST_LEN` clk_sys cycles at least, hides the recompute), with no added
guest-visible latency: the first request of a line issues the same cycle as now. Gates for (2):
`tb_pc9821_pegc_scan_wrap` (line starts 32, 8, 16, 400, 328 and 624 bytes before the end,
expected values from NP2kai `vram/makegrex.c` `grphput_all` and MAME
`pc9821.cpp:104-113`), `tb_pc9821_pegc_scan_dot` and `tb_pc9821_pegc_scanout` pass unchanged,
the boot golden is unchanged (`CYCLES used=1706047`), and a 6-seed sweep shows the cone off the
critical list. There is no behavioural change, so no fail-first bench applies; the proof is the
unchanged benches plus the census. If (1) shows the cone clear of the critical paths, close the
item.
