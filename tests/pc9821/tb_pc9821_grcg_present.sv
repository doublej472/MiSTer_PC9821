`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GRCG_PRESENT: the GRCG presentation register (trade T28) is compiled in at a clk_sys of 80 MHz or more and out below it, and with it in every GRCG store shape and the EGC fill still run at or faster than the real Xe10's captured time. The real GVRAM group (pc9821_gvram_share, pc9821_gvram_arb, pc9821_grcg, pc9821_egc, the array) runs at 50, 80, 90 and 100 MHz in one simulation. PRESENCE: an isolated GRCG RMW store into an idle GVRAM reaches the array one clk_sys after the GRCG captures it at 80, 90 and 100 MHz, and in the capture's own clk_sys at 50 MHz. RATE, in Fast timing, each stream driven as z486 drives it (the next store presented the cycle after the previous one's ready; the cost per store is the 64-store stream less the 32-store stream, over 32): the 16-bit GRCG RMW store at or under 103.9 ns, the Fast floor (docs/probes/GFX2.TXT GRCG_RMW - CTRLGC, (4614 - 2952) / 16 stores at 50 MHz, a net-of-control figure) and so under the machine's measured period 255.6 ns (docs/probes/XE10T-XE10.TXT:123 RMW16 nop=0, 5146 PIT counts at 2.4576 MHz / 8192 stores, gross); the two differ because GFX2 subtracts its loop's control row and XE10T times the back-to-back store itself; the 32-bit RMW store at or under 201.9 ns (the Fast floor scaled by the machine's dword/word ratio, XE10T-XE10.TXT:135 RMW32 496.2 ns over :141 RMWSTOSW 255.3 ns); the 16-bit TDW store at or under 166.9 ns (docs/probes/XE10X-XE10-RDLAT1.TXT:462, the fastest captured TDW word row); the 32-bit TDW pair burst at or under 182.8 ns (docs/probes/XE10Y-XE10-CELLS.TXT:361, the fastest captured TDW dword row); the EGC 0x1400 fill unit at or under 167.5 ns at 80-100 MHz (XE10T-XE10.TXT:175 EGCWP1 nop=0, 3372 PIT counts / 8192 stores; at 50 MHz it is printed: the EGC path has no presentation register). In Xe10 timing (24 kHz, outside the raster) the 16-bit RMW store keeps its class row, 255.3 ns (XE10T-XE10.TXT:141), within the half clk_sys the table's ns-to-clk_sys rounding allows. Both 16-bit RMW streams are also no faster than their capture by more than that half clk_sys, so the pacing that absorbs the extra clk_sys is itself pinned. FAIL-FIRST: on the tree without the register the 80/90/100 MHz stores reach the array in their capture clk_sys and the presence checks fail.

`default_nettype none

module tb_pc9821_grcg_present;

  reg clk50 = 1'b0, clk80 = 1'b0, clk90 = 1'b0, clk100 = 1'b0;
  always #10.0   clk50  = ~clk50;
  always #6.25   clk80  = ~clk80;
  always #5.5555 clk90  = ~clk90;
  always #5.0    clk100 = ~clk100;

  reg reset = 1'b1;
  wire d50, d80, d90, d100;
  wire [31:0] e50, e80, e90, e100;

  // ==== DUT ====
  grcg_present_probe #(.HZ(50_000_000))  p50  (.clk(clk50),  .reset(reset), .done(d50),  .errs(e50));
  grcg_present_probe #(.HZ(80_000_000))  p80  (.clk(clk80),  .reset(reset), .done(d80),  .errs(e80));
  grcg_present_probe #(.HZ(90_000_000))  p90  (.clk(clk90),  .reset(reset), .done(d90),  .errs(e90));
  grcg_present_probe #(.HZ(100_000_000)) p100 (.clk(clk100), .reset(reset), .done(d100), .errs(e100));

  initial begin
    repeat (20) @(posedge clk50);
    reset = 1'b0;
    wait (d50 && d80 && d90 && d100);
    repeat (4) @(posedge clk50);
    // ==== CHECKS ==== each probe's presence check and bound(), counted in errs
    // ==== VERDICT ====
    if ((e50 + e80 + e90 + e100) != 0) begin
      $display("TB_PC9821_GRCG_PRESENT: FAIL (%0d checks)", e50 + e80 + e90 + e100);
      $fatal(1, "TB_PC9821_GRCG_PRESENT: FAIL");
    end
    $display("TB_PC9821_GRCG_PRESENT: PASS");
    $finish;
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_GRCG_PRESENT: did not finish in 20 ms of simulated time");
  end

endmodule

module grcg_present_probe #(
    parameter integer HZ = 50_000_000
) (
    input  wire        clk,
    input  wire        reset,
    output reg         done,
    output reg  [31:0] errs
);

  localparam integer CAP_RMW16_PS = 103_900;   // GFX2.TXT GRCG_RMW - CTRLGC: the Fast floor
  localparam integer CAP_RMW16_X_PS = 255_600; // XE10T-XE10.TXT:123 RMW16 nop=0, 5146 PIT / 8192 stores
  localparam integer CAP_RMW32_PS = 201_900;   // 103.9 x 496.2 / 255.3 (XE10T-XE10.TXT:135, :141)
  localparam integer CAP_TDW16_PS = 166_900;   // XE10X-XE10-RDLAT1.TXT:462
  localparam integer CAP_TDW32_PS = 182_800;   // XE10Y-XE10-CELLS.TXT:361
  localparam integer CAP_EGC_PS   = 167_500;   // XE10T-XE10.TXT:175 EGCWP1, 3372 PIT / 8192 stores
  localparam integer CAP_X_RMW_PS = 255_300;   // XE10T-XE10.TXT:141, GV_WR_RMW_1W_24V
  localparam integer PS_PER_CLK = 1_000_000_000 / (HZ / 1000);
  localparam integer REG_IN = (HZ >= 80_000_000) ? 1 : 0;

  reg        access_page = 1'b0;
  reg        timing_xe10 = 1'b0;
  reg  [1:0] win_plane = 2'd0;
  reg [14:0] win_offset = 15'd0;
  reg [31:0] cpu_din = 32'd0;
  reg  [3:0] cpu_be = 4'hF;
  reg        cpu_valid = 1'b0, cpu_write = 1'b0;
  wire [31:0] cpu_dout, cpu_line_word;
  wire        cpu_ready, cpu_resp_valid, cpu_line_word_valid;
  reg        grcg_we = 1'b0;
  reg  [7:0] grcg_addr = 8'd0, grcg_din = 8'd0;
  wire       grcg_expand;
  reg        egc_gate = 1'b0;
  reg [15:0] egc_access = 16'hFFF0, egc_fgbg = 16'h40FF, egc_ope = 16'h1400,
             egc_fg = 16'h0009, egc_mask = 16'hFFFF, egc_bg = 16'd0,
             egc_sft = 16'd0, egc_leng = 16'h000F;
  reg        egc_shift_we = 1'b0;
  wire [31:0] line_data;
  wire        line_sel, line_ready;
  wire        dbg_walk_start, dbg_walk_cycle, dbg_grcg_store, dbg_gr_owned, dbg_eg_owned;

  pc9821_gvram_dut #(.SYS_CLOCK_HZ(HZ)) dut (
      .clk(clk), .reset(reset),
      .access_page(access_page),
      .timing_xe10(timing_xe10), .gfx_scan_on(1'b0), .xe10_mode(2'd0),
      .win_plane(win_plane), .win_offset(win_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be), .cpu_line_read(1'b0),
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
      .gdc_mem_valid(1'b0), .gdc_mem_ready(), .gdc_mem_write(1'b0),
      .gdc_mem_route_egc(1'b0), .gdc_mem_route_grcg(1'b0), .gdc_mem_page(1'b0),
      .gdc_mem_plane(2'd0), .gdc_mem_offset(15'd0), .gdc_mem_din(32'd0), .gdc_mem_be(4'd0),
      .gdc_mem_resp(), .gdc_mem_rdata(),
      .scan_enable(1'b0), .scan_line_tick(1'b0), .scan_page(1'b0),
      .scan_line_base(15'd0), .gfx_odd_line(1'b0),
      .line_rd_addr(7'd0), .line_rd_sel(1'b0),
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready),
      .dbg_gfx_stats(), .dbg_walk_start(dbg_walk_start), .dbg_walk_cycle(dbg_walk_cycle),
      .dbg_egc_txn(), .dbg_egc_unit(), .dbg_grcg_store(dbg_grcg_store),
      .dbg_gr_owned(dbg_gr_owned), .dbg_eg_owned(dbg_eg_owned), .dbg_access_page(), .dbg_scan_page_q());

  integer cyc = 0;
  always @(posedge clk) cyc <= cyc + 1;

  // The capture-to-walk distance of the latest GRCG store: the clk_sys of dbg_grcg_store and
  // of the first walk start (dbg_walk_start) after it.
  integer cap_cyc = -1, first_acc = -1;
  reg     armed = 1'b0;
  always @(posedge clk) begin
    if (dbg_grcg_store) begin
      cap_cyc <= cyc;
      armed   <= 1'b1;
      if (dbg_walk_start) begin first_acc <= cyc; armed <= 1'b0; end
      else first_acc <= -1;
    end else if (armed && dbg_walk_start) begin
      first_acc <= cyc;
      armed     <= 1'b0;
    end
  end

  task automatic fail(input string message);
    begin
      $display("FAIL grcg_present %0d MHz: %0s", HZ / 1_000_000, message);
      errs = errs + 1;
    end
  endtask

  task automatic drop_req;
    begin
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'hF;
    end
  endtask

  // One CPU store, z486's shape: presented, held to its ready, released, and the next one
  // presented one clk_sys later.
  task automatic store(input [14:0] off, input [31:0] din, input [3:0] be);
    integer g;
    begin
      win_plane = 2'd0; win_offset = off; cpu_din = din; cpu_be = be;
      cpu_write = 1'b1; cpu_valid = 1'b1;
      g = 0;
      while (!cpu_ready && g < 4000) begin @(negedge clk); g = g + 1; end
      if (!cpu_ready) $fatal(1, "TB_PC9821_GRCG_PRESENT: no store accept at %0d MHz", HZ / 1_000_000);
      @(negedge clk);
      drop_req;
      @(negedge clk);
    end
  endtask

  task automatic drain;
    begin
      drop_req;
      while (dbg_eg_owned || dbg_gr_owned || dbg_walk_cycle)
        @(posedge clk);
      repeat (32) @(posedge clk);
    end
  endtask

  task automatic grcg_w(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk); grcg_we = 1'b1; grcg_addr = a; grcg_din = d;
      @(negedge clk); grcg_we = 1'b0;
    end
  endtask

  task automatic tiles(input [7:0] b, input [7:0] r, input [7:0] g, input [7:0] e);
    begin
      grcg_w(8'h7E, b); grcg_w(8'h7E, r); grcg_w(8'h7E, g); grcg_w(8'h7E, e);
    end
  endtask

  localparam [14:0] BASE = 15'h0800;
  function automatic [14:0] row_off(input integer k);
    begin
      row_off = 15'(BASE + k * 15'd80);
    end
  endfunction

  task automatic run(input integer n, input [31:0] din, input [3:0] be, output integer cycles);
    integer k, c0;
    begin
      drain;
      @(negedge clk);
      c0 = cyc;
      for (k = 0; k < n; k = k + 1) store(row_off(k), din, be);
      drain;
      cycles = cyc - c0;
    end
  endtask

  // Per-store time in ps: the stream over 2N stores less the stream over N, so the ramp and the
  // drain cancel.
  task automatic rate(input [31:0] din, input [3:0] be, output integer ps);
    integer a, b;
    begin
      run(32, din, be, a);
      run(64, din, be, b);
      ps = ((b - a) * PS_PER_CLK) / 32;
    end
  endtask

  task automatic bound(input string what, input integer got_ps, input integer cap_ps,
                       input integer slack_ps);
    begin
      $display("NOTE grcg_present %0d MHz: %0s: %0d ps (%0d clk_sys) vs the machine's %0d ps%s",
               HZ / 1_000_000, what, got_ps, (got_ps + PS_PER_CLK / 2) / PS_PER_CLK, cap_ps,
               (got_ps > cap_ps + slack_ps) ? "  <-- SLOWER THAN THE MACHINE" : "");
      if (got_ps > cap_ps + slack_ps) fail({what, " is slower than the machine"});
    end
  endtask

  // The period the arbiter paces a GRCG store to is the capture's time rounded to clk_sys: a
  // stream faster than that by more than the rounding has lost its pacing.
  task automatic paced(input string what, input integer got_ps, input integer cap_ps);
    begin
      if (got_ps < cap_ps - PS_PER_CLK / 2) fail({what, " runs faster than the capture it is paced to"});
    end
  endtask

  integer ps, lat;

  initial begin
    done = 1'b0;
    errs = 0;
    wait (!reset);
    repeat (10) @(posedge clk);

    // ---- presence: an isolated RMW store into an idle GVRAM ----
    tiles(8'h11, 8'h22, 8'h44, 8'h88);
    grcg_w(8'h7C, 8'hC0);
    drain;
    @(negedge clk);
    store(BASE, 32'h0000_F0F0, 4'b0011);
    drain;
    lat = (first_acc < 0) ? -1 : first_acc - cap_cyc;
    $display("NOTE grcg_present %0d MHz: GRCG capture to its first array access: %0d clk_sys (register %0s)",
             HZ / 1_000_000, lat, REG_IN ? "in" : "out");
    if (lat != REG_IN) fail("the store's capture-to-array distance is not the presentation register's");

    // ---- Fast timing ----
    rate(32'h0000_F0F0, 4'b0011, ps);
    bound("GRCG RMW 16-bit store (GFX2 GRCG_RMW - CTRLGC)", ps, CAP_RMW16_PS, 0);
    bound("GRCG RMW 16-bit store (XE10T:123 RMW16)", ps, CAP_RMW16_X_PS, 0);
    paced("GRCG RMW 16-bit store (GFX2 GRCG_RMW - CTRLGC)", ps, CAP_RMW16_PS);
    rate(32'hF0F0_F0F0, 4'b1111, ps);
    bound("GRCG RMW 32-bit store (GFX2 x XE10T dword/word)", ps, CAP_RMW32_PS, 0);
    grcg_w(8'h7C, 8'h80);
    rate(32'hFFFF_FFFF, 4'b0011, ps);
    bound("GRCG TDW 16-bit store (XE10X RDLAT1:462)", ps, CAP_TDW16_PS, 0);
    rate(32'hFFFF_FFFF, 4'b1111, ps);
    bound("GRCG TDW 32-bit pair burst (XE10Y CELLS:361)", ps, CAP_TDW32_PS, 0);

    grcg_w(8'h7C, 8'h00);
    drain;
    @(negedge clk);
    egc_access = 16'hFFF0; egc_fgbg = 16'h40FF; egc_ope = 16'h1400; egc_fg = 16'h0009;
    egc_mask = 16'hFFFF; egc_bg = 16'd0; egc_sft = 16'd0; egc_leng = 16'h000F;
    egc_shift_we = 1'b1;
    @(negedge clk);
    egc_shift_we = 1'b0;
    egc_gate = 1'b1;
    rate(32'hFFFF_FFFF, 4'b0011, ps);
    if (REG_IN) bound("EGC 0x1400 fill unit (XE10T:175 EGCWP1)", ps, CAP_EGC_PS, 0);
    else $display("NOTE grcg_present %0d MHz: EGC 0x1400 fill unit: %0d ps vs XE10T:175 EGCWP1 %0d ps (reported: no register below 80 MHz)",
                  HZ / 1_000_000, ps, CAP_EGC_PS);
    egc_gate = 1'b0;

    // ---- Xe10 timing, 24 kHz, outside the raster ----
    timing_xe10 = 1'b1;
    repeat (4) @(negedge clk);
    grcg_w(8'h7C, 8'hC0);
    rate(32'h0000_F0F0, 4'b0011, ps);
    bound("Xe10 timing: GRCG RMW 16-bit store (XE10T:141)", ps, CAP_X_RMW_PS, PS_PER_CLK / 2);
    paced("Xe10 timing: GRCG RMW 16-bit store (XE10T:141)", ps, CAP_X_RMW_PS);
    grcg_w(8'h7C, 8'h00);
    timing_xe10 = 1'b0;
    drain;

    done = 1'b1;
  end

endmodule

`default_nettype wire
