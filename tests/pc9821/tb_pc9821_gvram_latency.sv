`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GVRAM_LATENCY: the GVRAM's per-OPERATION cost is BOUNDED BY the real Xe10's, as a TIME floor, at MORE THAN ONE clk_sys. The real pc9821_gvram is instantiated TWICE in one simulation - 50 MHz and 100 MHz - and each of the machine's own benchmark shapes (docs/probes/GFX2.TXT gfxbenc2 and docs/probes/GFXB.TXT gfxbench, decoded by tools/hwprobe/gfxbenc2/gfxbenc2_decode.py) is driven as the capture drove it: the next CPU access presented the cycle the previous one's ready is seen, z486's own shape, so what is measured is the device's per-operation cost in NANOSECONDS, and the contract is a FLOOR: no operation may be SLOWER than the capture by more than the allowance, while being FASTER is legal, so the two clocks need NOT read the same and a divergence is REPORTED rather than failed. The expectations are the captures': the plain plane-window word write 0.1420 us (GFXB GVRAM0 WRITE=13753 KB/s, the plain GRCG-off fill), the plain word read 0.4784 us, a floor DERIVED from two programs, not a measured read (GFX2's NET OF CONTROL: PW4RW's 300.0 ns/access and PLANE_COPY's 320.4 are two measurements of one plane word's read PLUS write, mean 310.2, minus GFXB's 142 rep-stosw store rate, whose visible share inside those loops is unmeasured; the measured net plain one-word read is 572.2-697.0 ns, docs/probes/XE10X-XE10-RDLAT1.TXT:130, :230, :332, :432), PW4RW 300.0 ns/access, PLANE_COPY 320.4 per access and 640.9 per word, the GRCG's own read-merge-write store 103.9 ns (it is FAST - a CPU-driven four-plane RMW is eight plane accesses, and the two shapes are never given one cost), and the busy-scene sprite at 3743 clk_sys (the decoder's GRCG_RMW 230.7 + PW4RW 2732.5 + EGC3100SP 780.3, the three rows net of the 0xA6 page switch, which is an I/O cost this seam does not own and which the bench REPORTS as the decoder's 5118 figure instead of asserting). Every access COUNT is a floor guard asserted exactly at both clocks - the one-visit walk's array accesses may not move; the bench does NOT read stored data back (the walk benches own data integrity). FAIL-FIRST: with the three periods in pc9821_gvram_arb's GVRAM_PERIODS set to zero (bit-identical to the pre-change tree, where a GVRAM access was priced as its walk plus nothing) the bench fails through the 50 MHz busy-scene lower bound (80 % of the NET-OF-CONTROL reconstruction); the per-operation ns checks are floors only, so the faster pre-fix values pass them and are PRINTED, and the 100 MHz scene is printed, not asserted, while every access count stays exactly what it is here.
//
// Expected values are the Xe10's own runs, rows and derivations: docs/dev/gvram-timing.md (docs/probes/GFX2.TXT, GFXB.TXT; decoder tools/hwprobe/gfxbenc2/gfxbenc2_decode.py).

`default_nettype none

module tb_pc9821_gvram_latency;

  localparam integer HZ50  = 50_000_000;
  localparam integer HZ100 = 100_000_000;
  localparam integer NS50  = 20;
  localparam integer NS100 = 10;

  reg clk50  = 1'b0;
  reg clk100 = 1'b0;
  always #(NS50/2)  clk50  = ~clk50;
  always #(NS100/2) clk100 = ~clk100;

  reg reset = 1'b1;

  localparam integer CAP_WR_PS  = 142_000;   // 0.1420 us/word   (GFXB GVRAM0 WRITE)
  localparam integer CAP_RD_PS  = 478_400;   // 0.4784 us/word   (derived: 2 x GFX2 310.2 - GFXB 142)
  localparam integer CAP_RMW_A  = 300_000;   // 300.0 ns/access  (GFX2 PW4RW)
  localparam integer CAP_CPY_A  = 320_400;   // 320.4 ns/access  (GFX2 PLANE_COPY)
  localparam integer CAP_CPY_W  = 640_900;   // 640.9 ns/word    (GFX2 PLANE_COPY)
  localparam integer CAP_GRCGP  = 103_900;   // 103.9 ns/store   (GFX2 GRCG_RMW)
  localparam integer CAP_SCENE  = 3743;
  // GFX2 net of control at 50 MHz: 16 GRCG stores x 103.9 ns + 128 PW4RW x 300.0 ns + 32 EGC accesses at
  // PLANE_COPY's 320.4 ns (the EGC rows have no matched control): 83.1 + 1920 + 512.6 clk_sys.
  localparam integer CAP_SCENE_NET = 2516;
  localparam integer CAP_SCENE_FULL = 5118;

  localparam integer CORE_PS = 22_000;
  localparam integer TOL_PCT = 8;

  integer errors = 0;

  task automatic fail(input string message);
    begin
      $display("FAIL: %0s", message);
      errors = errors + 1;
    end
  endtask

  // ==== DUT ====
  integer done50 = 0, done100 = 0;
  integer ns_wr_50, ns_rd_50, ns_rmw_50, ns_cpy_50, ns_cpyw_50, ns_gr_50, ns_scene_50;
  integer ns_wr_100, ns_rd_100, ns_rmw_100, ns_cpy_100, ns_cpyw_100, ns_gr_100, ns_scene_100;
  integer acc_pd_50, acc_rd_50, acc_gr_50, acc_row_50, acc_cpy_50;
  integer acc_pd_100, acc_rd_100, acc_gr_100, acc_row_100, acc_cpy_100;
  integer clk_scene_50, clk_scene_100;

  gvram_latency_probe #(.HZ(HZ50), .NS_PER_CYCLE(NS50)) p50 (
      .clk(clk50), .reset(reset), .done(done50),
      .ns_wr_word(ns_wr_50), .ns_rd_word(ns_rd_50), .ns_rmw_acc(ns_rmw_50),
      .ns_copy_acc(ns_cpy_50), .ns_copy_word(ns_cpyw_50), .ns_grcg(ns_gr_50),
      .ns_scene_sprite(ns_scene_50), .clk_scene_sprite(clk_scene_50),
      .acc_plain_dword(acc_pd_50), .acc_rmw_dword(acc_rd_50), .acc_grcg16(acc_gr_50),
      .acc_rmw_row(acc_row_50), .acc_copy_row(acc_cpy_50));

  gvram_latency_probe #(.HZ(HZ100), .NS_PER_CYCLE(NS100)) p100 (
      .clk(clk100), .reset(reset), .done(done100),
      .ns_wr_word(ns_wr_100), .ns_rd_word(ns_rd_100), .ns_rmw_acc(ns_rmw_100),
      .ns_copy_acc(ns_cpy_100), .ns_copy_word(ns_cpyw_100), .ns_grcg(ns_gr_100),
      .ns_scene_sprite(ns_scene_100), .clk_scene_sprite(clk_scene_100),
      .acc_plain_dword(acc_pd_100), .acc_rmw_dword(acc_rd_100), .acc_grcg16(acc_gr_100),
      .acc_rmw_row(acc_row_100), .acc_copy_row(acc_cpy_100));

  task automatic floor(input string what, input integer got_ps, input integer cap_ps,
                       input integer tol_pct);
    integer hi;
    begin
      hi = cap_ps + (cap_ps * tol_pct) / 100 + CORE_PS;
      $display("NOTE gvram_latency: %0s: %0d ps (%.1f ns), floor %0d ps%s",
               what, got_ps, got_ps / 1000.0, hi,
               (got_ps > hi) ? "  <-- SLOWER THAN THE MACHINE" : "");
      if (got_ps > hi) fail({what, " is slower than the machine's per-operation cost"});
    end
  endtask

  // ==== CHECKS ====
  task automatic exact(input string what, input integer got, input integer want);
    begin
      $display("NOTE gvram_latency: %0s: %0d", what, got);
      if (got != want) fail({what, " moved"});
    end
  endtask

  integer d;
  task automatic invariant(input string what, input integer ns_a, input integer ns_b);
    begin
      d = (ns_a > ns_b) ? ns_a - ns_b : ns_b - ns_a;
      $display("NOTE gvram_latency: invariance %0s: %0d ps at 50 MHz, %0d ps at 100 MHz (%0d ps apart)",
               what, ns_a, ns_b, d);
      if (d > 25_000)
        $display("NOTE gvram_latency: %0s is NOT clk_sys-invariant (%0d ps apart) - allowed by the floor contract, see docs/dev/trade-candidates.md T28",
                 what, d);
    end
  endtask

  initial begin
    reset = 1'b1;
    repeat (20) @(posedge clk50);
    reset = 1'b0;
    wait (done50 && done100);
    repeat (4) @(posedge clk50);

    $display("NOTE gvram_latency: ==== the machine's per-operation costs, at two clk_sys ====");

    // ---- 1. the plain plane-window word write: the GFXB plain fill ----
    floor("plain word WRITE       (GFXB 0.1420 us/word)", ns_wr_50 * 1000,   CAP_WR_PS, TOL_PCT);
    floor("plain word WRITE  @100M(GFXB 0.1420 us/word)", ns_wr_100 * 1000,  CAP_WR_PS, TOL_PCT);

    floor("plain word READ        (derived 0.4784 us)",  ns_rd_50 * 1000,   CAP_RD_PS, TOL_PCT);
    floor("plain word READ   @100M(derived 0.4784 us)",  ns_rd_100 * 1000,  CAP_RD_PS, TOL_PCT);

    floor("PW4RW per plane access (GFX2 300.0 ns)",       ns_rmw_50 * 1000,  CAP_RMW_A, TOL_PCT);
    floor("PW4RW per plane access @100M (300.0 ns)",      ns_rmw_100 * 1000, CAP_RMW_A, TOL_PCT);

    floor("PLANE_COPY per access (GFX2 320.4 ns)",        ns_cpy_50 * 1000,   CAP_CPY_A, TOL_PCT);
    floor("PLANE_COPY per word   (GFX2 640.9 ns)",        ns_cpyw_50 * 1000,  CAP_CPY_W, TOL_PCT);
    floor("PLANE_COPY per access @100M (320.4 ns)",       ns_cpy_100 * 1000,  CAP_CPY_A, TOL_PCT);
    floor("PLANE_COPY per word   @100M (640.9 ns)",       ns_cpyw_100 * 1000, CAP_CPY_W, TOL_PCT);

    floor("GRCG RMW store        (GFX2 103.9 ns)",        ns_gr_50 * 1000,   CAP_GRCGP, TOL_PCT);
    floor("GRCG RMW store   @100M(GFX2 103.9 ns)",        ns_gr_100 * 1000,  CAP_GRCGP, TOL_PCT);

    exact("plain dword store : array accesses",            acc_pd_50, 4);
    exact("plain dword store @100M: array accesses",       acc_pd_100, 4);
    exact("GRCG RMW dword, mixed datum : array accesses",  acc_rd_50, 8);
    exact("GRCG RMW dword @100M: array accesses",          acc_rd_100, 8);
    exact("GRCG RMW 16-bit store : array accesses",        acc_gr_50, 4);
    exact("GRCG RMW 16-bit store @100M: array accesses",   acc_gr_100, 4);
    exact("PW4RW row (4 planes x read+write) : array accesses", acc_row_50, 16);
    exact("PW4RW row @100M : array accesses",              acc_row_100, 16);
    exact("PLANE_COPY row (read + write) : array accesses", acc_cpy_50, 4);
    exact("PLANE_COPY row @100M : array accesses",         acc_cpy_100, 4);

    invariant("plain word WRITE", ns_wr_50 * 1000,   ns_wr_100 * 1000);
    invariant("plain word READ",  ns_rd_50 * 1000,   ns_rd_100 * 1000);
    invariant("PW4RW access",     ns_rmw_50 * 1000,  ns_rmw_100 * 1000);
    invariant("PLANE_COPY access", ns_cpy_50 * 1000, ns_cpy_100 * 1000);
    invariant("PLANE_COPY word",  ns_cpyw_50 * 1000, ns_cpyw_100 * 1000);
    invariant("GRCG store",       ns_gr_50 * 1000,   ns_gr_100 * 1000);

    $display("NOTE gvram_latency: scene per sprite @50 MHz: %0d clk_sys (machine NET-OF-CONTROL reconstruction %0d, ratio %0d%%) (gross rows %0d, %0d%%) (full, incl the +1374 0xA6 term, %0d, %0d%%)",
             clk_scene_50, CAP_SCENE_NET, (clk_scene_50 * 100) / CAP_SCENE_NET,
             CAP_SCENE, (clk_scene_50 * 100) / CAP_SCENE,
             CAP_SCENE_FULL, (clk_scene_50 * 100) / CAP_SCENE_FULL);
    $display("NOTE gvram_latency: scene per sprite @100 MHz: %0d clk_sys", clk_scene_100);
    if (clk_scene_50 < (CAP_SCENE_NET * 80) / 100)
      fail("the busy scene is more than 20% faster than the machine's GVRAM reconstruction of it");
    if (clk_scene_50 > (CAP_SCENE_NET * 125) / 100)
      fail("the busy scene is more than 25% slower than the machine's GVRAM reconstruction of it");
    if (clk_scene_50 > (CAP_SCENE_FULL * 105) / 100)
      fail("the busy scene is slower than the machine's FULL reconstruction (which additionally carries the machine's CPU-loop cells)");

    // ==== VERDICT ====
    if (errors != 0) begin
      $display("TB_PC9821_GVRAM_LATENCY: FAIL (%0d checks)", errors);
      $fatal(1);
    end
    $display("TB_PC9821_GVRAM_LATENCY: PASS");
    $finish;
  end

  initial begin
    #20_000_000;
    $fatal(1, "the gvram latency bench did not finish in 20 ms of simulated time");
  end

endmodule

// =====================================================================================
// =====================================================================================
module gvram_latency_probe #(
    parameter integer HZ = 50_000_000,
    parameter integer NS_PER_CYCLE = 20
) (
    input  wire clk,
    input  wire reset,
    output reg  done,
    output integer ns_wr_word, ns_rd_word, ns_rmw_acc, ns_copy_acc, ns_copy_word, ns_grcg,
    output integer ns_scene_sprite, clk_scene_sprite,
    output integer acc_plain_dword, acc_rmw_dword, acc_grcg16, acc_rmw_row, acc_copy_row
);

  reg        access_page = 1'b0;
  reg  [1:0] win_plane = 2'd0;
  reg [14:0] win_offset = 15'd0;
  reg [31:0] cpu_din = 32'd0;
  reg  [3:0] cpu_be = 4'hF;
  reg        cpu_line_read = 1'b0;
  reg        cpu_valid = 1'b0, cpu_write = 1'b0;
  wire [31:0]  cpu_dout;
  wire [31:0] cpu_line_word;
  wire         cpu_ready, cpu_resp_valid, cpu_line_word_valid;
  reg        grcg_we = 1'b0;
  reg  [7:0] grcg_addr = 8'd0, grcg_din = 8'd0;
  wire       grcg_expand;
  reg        egc_gate = 1'b0;
  reg [15:0] egc_access = 16'hFFF0, egc_fgbg = 16'h00FF, egc_ope = 16'h3100,
             egc_fg = 16'd0, egc_mask = 16'hFFFF, egc_bg = 16'd0,
             egc_sft = 16'd0, egc_leng = 16'h000F;
  reg        egc_shift_we = 1'b0;
  wire [31:0] line_data;
  wire        line_sel, line_ready;
  wire        dbg_grcg_store;

  pc9821_gvram_dut #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset(reset),
      .access_page(access_page),
      .win_plane(win_plane), .win_offset(win_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be), .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid), .cpu_write(cpu_write),
      .cpu_dout(cpu_dout), .cpu_line_word(cpu_line_word),
      .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid),
      .cpu_line_word_valid(cpu_line_word_valid),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .grcg_expand(grcg_expand),
      .egc_gate(egc_gate), .egc_access(egc_access), .egc_fgbg(egc_fgbg),
      .egc_ope(egc_ope), .egc_fg(egc_fg), .egc_mask(egc_mask),
      .egc_bg(egc_bg), .egc_sft(egc_sft), .egc_leng(egc_leng),
      .egc_shift_we(egc_shift_we),
      .scan_enable(1'b0), .scan_line_tick(1'b0), .scan_page(1'b0),
      .scan_line_base(15'd0), .gfx_odd_line(1'b0),
      .line_rd_addr(7'd0), .line_rd_sel(1'b0),
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready),
      .dbg_gfx_stats(), .dbg_walk_start(), .dbg_walk_cycle(),
      .dbg_egc_txn(), .dbg_egc_unit(), .dbg_grcg_store(dbg_grcg_store),
      .dbg_gr_owned(), .dbg_eg_owned(), .dbg_access_page(), .dbg_scan_page_q());

  integer cyc = 0, acc_cnt = 0;
  always @(posedge clk) begin
    cyc <= cyc + 1;
    if (dut.gma_en) acc_cnt <= acc_cnt + 1;
  end

  task automatic present(input [1:0] plane, input [14:0] off, input [31:0] din, input [3:0] be,
                         input wr, input egc);
    begin
      win_plane = plane; win_offset = off;
      cpu_din = din; cpu_be = be; cpu_write = wr; cpu_valid = 1'b1; egc_gate = egc;
    end
  endtask

  task automatic drop_req;
    begin
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'hF; egc_gate = 1'b0;
    end
  endtask

  task automatic access1(input [1:0] plane, input [14:0] off, input [31:0] din, input [3:0] be,
                         input wr, input egc, output [31:0] dout);
    begin
      present(plane, off, din, be, wr, egc);
      while (!cpu_ready) @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'hF;
      dout = 32'd0;
      if (!wr) begin
        while (!cpu_resp_valid) @(negedge clk);
        #1; dout = cpu_dout;
      end
      @(negedge clk);
      drop_req;
      @(negedge clk);
    end
  endtask

  task automatic drain;
    begin
      drop_req;
      while ((dut.u_arb.gstate != 3'd0) || dut.u_arb.m_mode || (dut.u_arb.cs != 4'd0) ||
             (dut.u_grcg.gstate != 4'd0) || (dut.u_egc.state != 4'd0) ||
             (dut.u_arb.hold_left != 16'd0)) @(posedge clk);
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic shape(input integer n, input integer kind, output integer cycles,
                       output integer accs);
    integer k, c0, a0;
    reg [31:0] d;
    begin
      drain;
      @(negedge clk);
      c0 = cyc; a0 = acc_cnt;
      for (k = 0; k < n; k = k + 1) begin
        case (kind)
          0: access1(2'd0, row_off(k), 32'd0, 4'b0011, 1'b0, 1'b0, d);
          1: access1(2'd0, row_off(k), {16'd0, 16'h1234}, 4'b0011, 1'b1, 1'b0, d);
          2: access1(2'd0, row_off(k), {16'd0, 16'hF0F0}, 4'b0011, 1'b1, 1'b0, d);
          3: begin
               access1(2'd0, row_off(k), 32'd0, 4'b0011, 1'b0, 1'b0, d);
               access1(2'd0, row_off(k), (d & 32'h0000_FFFF) | 32'h0000_F0F0, 4'b0011, 1'b1, 1'b0, d);
               access1(2'd1, row_off(k), 32'd0, 4'b0011, 1'b0, 1'b0, d);
               access1(2'd1, row_off(k), (d & 32'h0000_FFFF) | 32'h0000_F0F0, 4'b0011, 1'b1, 1'b0, d);
               access1(2'd2, row_off(k), 32'd0, 4'b0011, 1'b0, 1'b0, d);
               access1(2'd2, row_off(k), (d & 32'h0000_FFFF) | 32'h0000_F0F0, 4'b0011, 1'b1, 1'b0, d);
               access1(2'd3, row_off(k), 32'd0, 4'b0011, 1'b0, 1'b0, d);
               access1(2'd3, row_off(k), (d & 32'h0000_FFFF) | 32'h0000_F0F0, 4'b0011, 1'b1, 1'b0, d);
             end
          4: begin
               access1(2'd0, row_off(k), 32'd0, 4'b0011, 1'b0, 1'b0, d);
               access1(2'd1, row_off(k), (d & 32'h0000_FFFF), 4'b0011, 1'b1, 1'b0, d);
             end
          5: access1(2'd0, row_off(k), 32'd0, 4'b0011, 1'b0, 1'b1, d);
          6: access1(2'd0, row_off(k), {16'd0, 16'hA5A5}, 4'b0011, 1'b1, 1'b1, d);
          default: ;
        endcase
      end
      cycles = cyc - c0; accs = acc_cnt - a0;
      drain;
    end
  endtask

  task automatic grcg_w(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk); grcg_we = 1; grcg_addr = a; grcg_din = d;
      @(negedge clk); grcg_we = 0;
    end
  endtask

  task automatic tiles(input [7:0] b, input [7:0] r, input [7:0] g, input [7:0] e);
    begin
      grcg_w(8'h7E, b); grcg_w(8'h7E, r); grcg_w(8'h7E, g); grcg_w(8'h7E, e);
    end
  endtask

  localparam [14:0] BASE = 15'h0800;
  localparam integer N = 64;

  function automatic [14:0] row_off(input integer row);
    begin
      row_off = 15'(BASE + row * 15'd80);
    end
  endfunction

  integer cycles_a, cycles_b, accs_a, accs_b, accs, c0;
  integer scene_a, scene_b, scene_acc_a, scene_acc_b;
  integer k, cycle_acc;
  reg [31:0] rd;
  reg [15:0] w;

  initial begin
    done = 0;
    ns_wr_word = 0; ns_rd_word = 0; ns_rmw_acc = 0; ns_copy_acc = 0; ns_copy_word = 0;
    ns_grcg = 0; ns_scene_sprite = 0; clk_scene_sprite = 0;
    acc_plain_dword = 0; acc_rmw_dword = 0; acc_grcg16 = 0; acc_rmw_row = 0; acc_copy_row = 0;
    repeat (20) @(posedge clk);
    wait (!reset);
    repeat (10) @(posedge clk);
    // ---- 1. the plain word WRITE stream (the GFXB plain-fill shape) ----
    grcg_w(8'h7C, 8'h00);
    shape(N,   1, cycles_a, accs_a);
    shape(2*N, 1, cycles_b, accs_b);
    ns_wr_word = ((cycles_b - cycles_a) * NS_PER_CYCLE) / N;

    shape(N,   0, cycles_a, accs_a);
    shape(2*N, 0, cycles_b, accs_b);
    ns_rd_word = ((cycles_b - cycles_a) * NS_PER_CYCLE) / N;

    shape(N,   3, cycles_a, accs_a);
    shape(2*N, 3, cycles_b, accs_b);
    ns_rmw_acc = ((cycles_b - cycles_a) * NS_PER_CYCLE) / (N * 8);
    acc_rmw_row = (accs_b - accs_a) / N;

    shape(N,   4, cycles_a, accs_a);
    shape(2*N, 4, cycles_b, accs_b);
    ns_copy_acc = ((cycles_b - cycles_a) * NS_PER_CYCLE) / (N * 2);
    ns_copy_word = ((cycles_b - cycles_a) * NS_PER_CYCLE) / N;
    acc_copy_row = (accs_b - accs_a) / N;

    grcg_w(8'h7C, 8'hC0);
    tiles(8'h11, 8'h22, 8'h44, 8'h88);
    shape(N,   2, cycles_a, accs_a);
    shape(2*N, 2, cycles_b, accs_b);
    ns_grcg = ((cycles_b - cycles_a) * NS_PER_CYCLE) / N;
    acc_grcg16 = (accs_b - accs_a) / N;

    grcg_w(8'h7C, 8'h00);
    drain;
    @(negedge clk);
    accs_a = acc_cnt;
    present(2'd0, BASE, 32'h1122_3344, 4'hF, 1'b1, 1'b0);
    while (!cpu_ready) @(negedge clk);
    @(negedge clk);
    drop_req;
    drain;
    acc_plain_dword = acc_cnt - accs_a;
    grcg_w(8'h7C, 8'hC0);
    tiles(8'h11, 8'h22, 8'h44, 8'h88);
    drain;
    @(negedge clk);
    accs_a = acc_cnt;
    present(2'd0, BASE, 32'h5A5A_5A5A, 4'hF, 1'b1, 1'b0);
    while (!cpu_ready) @(negedge clk);
    @(negedge clk);
    drop_req;
    drain;
    acc_rmw_dword = acc_cnt - accs_a;
    grcg_w(8'h7C, 8'h00);

    drain;
    c0 = cyc; shape_scene(4, scene_acc_a);
    scene_a = cyc - c0;
    c0 = cyc; shape_scene(8, scene_acc_b);
    scene_b = cyc - c0;
    clk_scene_sprite = (scene_b - scene_a) / 4;
    ns_scene_sprite = clk_scene_sprite * NS_PER_CYCLE;

    done = 1;
    $display("NOTE gvram_latency_probe: %0d MHz probe done", HZ / 1_000_000);
  end

  task automatic shape_scene(input integer sprites, output integer accs);
    integer sp, r, k, c0;
    begin
      for (sp = 0; sp < sprites; sp = sp + 1) begin
        grcg_w(8'h7C, 8'hC0);
        tiles(8'h00, 8'h00, 8'h00, 8'h00);
        for (r = 0; r < 16; r = r + 1) begin
          present(2'd0, row_off(r), {16'd0, 16'hF0F0}, 4'b0011, 1'b1, 1'b0);
          while (!cpu_ready) @(negedge clk);
          @(negedge clk); drop_req; @(negedge clk);
        end
        grcg_w(8'h7C, 8'h00);
        for (r = 0; r < 16; r = r + 1)
          for (k = 0; k < 4; k = k + 1) begin
            present(k[1:0], row_off(r), 32'd0, 4'b0011, 1'b0, 1'b0);
            while (!cpu_ready) @(negedge clk);
            cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'hF;
            while (!cpu_resp_valid) @(negedge clk);
            #1; w = cpu_dout[15:0];
            @(negedge clk); drop_req;
            present(k[1:0], row_off(r), {16'd0, w | 16'hF0F0}, 4'b0011, 1'b1, 1'b0);
            while (!cpu_ready) @(negedge clk);
            @(negedge clk); drop_req;
          end
        egc_gate = 1'b1;
        egc_access = 16'hFFF0; egc_fgbg = 16'h00FF; egc_ope = 16'h3100; egc_mask = 16'hFFFF;
        @(negedge clk); egc_sft = 16'd0; egc_leng = 16'h000F; egc_shift_we = 1'b1;
        @(negedge clk); egc_shift_we = 1'b0;
        for (r = 0; r < 16; r = r + 1) begin
          present(2'd0, row_off(r), 32'd0, 4'b0011, 1'b0, 1'b1);
          while (!cpu_ready) @(negedge clk);
          cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'hF;
          while (!cpu_resp_valid) @(negedge clk);
          #1; w = cpu_dout[15:0];
          @(negedge clk); drop_req; @(negedge clk);
          present(2'd0, row_off(r), {16'd0, w}, 4'b0011, 1'b1, 1'b1);
          while (!cpu_ready) @(negedge clk);
          @(negedge clk); drop_req; @(negedge clk);
        end
        egc_gate = 1'b0;
      end
      drain;
    end
  endtask

endmodule

`default_nettype wire
