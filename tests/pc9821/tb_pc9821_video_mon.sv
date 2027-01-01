`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_VIDEO_MON: The VIDEO_MON_EN monitor (pc9821_video_mon) prints, for a raster of 100-clock lines with a 10-clock hsync, 50-line frames and a 3-line vsync, the line length, hsync width, lines per frame and vsync width the raster has (L0064-0064 H00A-00A F032-032 V03-03), and the vsync leading edge's offset from the last hsync leading edge as clocks since that edge: O000-000 when vsync falls on an hsync leading edge (the core's sync generators move VSYNC on the HSYNC leading edge) and O007-007 when it falls seven clocks after one; the line is decoded off the UART pin.

`default_nettype none

module tb_pc9821_video_mon;
  localparam integer LINE = 100, HSW = 10, LINES = 50, VSL = 3;
  localparam integer WIN = 30_000;
  localparam integer SYS_HZ = 921_600;

  reg clk_vid = 1'b0, clk_sys = 1'b0;
  always #5 clk_vid = ~clk_vid;
  always #3.5 clk_sys = ~clk_sys;

  integer pos = 0;
  wire [15:0] col = 16'(pos % LINE);
  wire [15:0] lin = 16'(pos / LINE);
  wire hs   = !(col < HSW);
  wire vs_a = !(lin < VSL);
  wire vs_b = !((pos >= 7) && (pos < 7 + VSL * LINE));
  always @(posedge clk_vid) pos <= (pos == LINE * LINES - 1) ? 0 : pos + 1;
  wire tx_a, tx_b, tx_c;

  // ==== DUT ====
  pc9821_video_mon #(.VCLK_HZ(WIN), .SYS_CLOCK_HZ(SYS_HZ)) /* time-scaled instance */ mon_a (
    .clk_vid(clk_vid), .ce(1'b1), .hs(hs), .vs(vs_a), .de(1'b0), .fifo_ev(1'b0),
    .clk_sys(clk_sys), .tx(tx_a));
  pc9821_video_mon #(.VCLK_HZ(WIN), .SYS_CLOCK_HZ(SYS_HZ)) /* time-scaled instance */ mon_b (
    .clk_vid(clk_vid), .ce(1'b1), .hs(hs), .vs(vs_b), .de(1'b0), .fifo_ev(1'b0),
    .clk_sys(clk_sys), .tx(tx_b));
  // Short-window instance where `go` arrives mid-transmission of the 65-byte UART report:
  // must defer `go` until idle (R7) rather than truncating/restarting the in-flight frame.
  pc9821_video_mon #(.VCLK_HZ(2000), .SYS_CLOCK_HZ(SYS_HZ)) /* time-scaled instance */ mon_c (
    .clk_vid(clk_vid), .ce(1'b1), .hs(hs), .vs(vs_a), .de(1'b0), .fifo_ev(1'b0),
    .clk_sys(clk_sys), .tx(tx_c));

  // ==== STIMULUS ====
  localparam integer BIT = SYS_HZ / 115200;
  reg [8*80-1:0] line_a [0:3];
  reg [8*80-1:0] line_b [0:3];
  reg [8*80-1:0] line_c [0:3];
  integer len_c [0:3];
  integer nl_a = 0, nl_b = 0, nl_c = 0;
  task automatic rx(input integer which);
    reg [7:0] c;
    reg [8*80-1:0] cur;
    integer k, nch;
    begin
      cur = '0;
      nch = 0;
      forever begin
        if (which == 0) @(negedge tx_a);
        else if (which == 1) @(negedge tx_b);
        else @(negedge tx_c);
        repeat (BIT + BIT / 2) @(posedge clk_sys);
        for (k = 0; k < 8; k = k + 1) begin
          c[k] = (which == 0) ? tx_a : (which == 1) ? tx_b : tx_c;
          repeat (BIT) @(posedge clk_sys);
        end
        if (c == 8'h0A) begin
          if (which == 0) begin if (nl_a < 4) line_a[nl_a] = cur; nl_a = nl_a + 1; end
          else if (which == 1) begin if (nl_b < 4) line_b[nl_b] = cur; nl_b = nl_b + 1; end
          else begin if (nl_c < 4) begin line_c[nl_c] = cur; len_c[nl_c] = nch; end nl_c = nl_c + 1; end
          cur = '0;
          nch = 0;
        end else if (c != 8'h0D) begin
          cur = {cur[8*79-1:0], c};
          nch = nch + 1;
        end
      end
    end
  endtask
  initial rx(0);
  initial rx(1);
  initial rx(2);

  // ==== CHECKS ====
  integer errors = 0;
  function automatic [8*80-1:0] str80(input string s);
    integer i;
    begin
      str80 = '0;
      for (i = 0; i < s.len(); i = i + 1) str80 = {str80[8*79-1:0], s[i]};
    end
  endfunction
  task automatic expect_line(input string name, input [8*80-1:0] got, input string want);
    begin
      if (got !== str80(want)) begin
        errors = errors + 1;
        $display("FAIL: %0s printed \"%0s\", expected \"%0s\"", name, got, want);
      end
    end
  endtask

  integer ci;
  initial begin
    wait (nl_a >= 3 && nl_b >= 3 && nl_c >= 4);
    expect_line("raster A (vsync on an hsync edge)", line_a[2],
                "VM L0064-0064 H00A-00A F032-032 V03-03 O000-000 N06 E0000 D0000");
    expect_line("raster B (vsync 7 clocks after an hsync edge)", line_b[2],
                "VM L0064-0064 H00A-00A F032-032 V03-03 O007-007 N06 E0000 D0000");
    for (ci = 0; ci < 4; ci = ci + 1) begin
      if (len_c[ci] != 63) begin
        errors = errors + 1;
        $display("FAIL: short-window line %0d length %0d (expected 63, mid-frame go truncated/restarted report): \"%0s\"",
                 ci, len_c[ci], line_c[ci]);
      end else if (line_c[ci][8*63-1 -: 24] !== "VM ") begin
        errors = errors + 1;
        $display("FAIL: short-window line %0d did not start with \"VM \": \"%0s\"", ci, line_c[ci]);
      end
    end

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_VIDEO_MON: FAIL (%0d errors)", errors);
    $display("TB_PC9821_VIDEO_MON: PASS");
    $finish;
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_VIDEO_MON: timeout, %0d / %0d / %0d lines received", nl_a, nl_b, nl_c);
  end
endmodule

`default_nettype wire
