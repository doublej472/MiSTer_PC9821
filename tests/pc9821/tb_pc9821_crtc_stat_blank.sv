// ==== WHAT THIS PROVES ====
// GDC status bit 6 (port 0x60, mirrored by the graphics GDC's 0xA0) follows the HORIZONTAL blank of every line, vertical-blank lines included: over two whole default frames it is high for 208 of every 848 dots (24.5 %, the machine's capture reads 23.4 % against the 208/848 horizontal blank and not the ~31 % a frame-blank signal gives) and it rises once per line, 440 times a frame, where the previous model held it high for the whole 40-line vertical blank and low across every active line's active dots only.
// Expected values: docs/probes/TIME.TXT:183 "high 1.7% of the time and bit6 23.4%", the horizontal blank's 208/848.

`timescale 1ns / 1ps

module tb_pc9821_crtc_stat_blank;

  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg rst_n_sys = 0;

  reg        io_wr = 0;
  reg  [7:0] io_addr = 8'h60;
  reg  [7:0] io_din = 0;
  wire [7:0] io_dout;

  // ==== DUT ====
  pc9821_crtc dut (
      .crt31k(1'b0),
      .gfx_win_on(1'b0),
      .clk_sys(clk_sys),
      .rst_n_sys(rst_n_sys),
      .rst_n_vid(rst_n_sys),
      .pixel_ce(1'b1),
      .io_wr(io_wr),
      .io_addr(io_addr),
      .io_din(io_din),
      .io_dout(io_dout)
  );

  integer errors = 0;
  integer total, high, rises, i, vblank_rises, vblank_high, vblank_total;
  reg prev;
  wire [9:0] vline = dut.o_vline;

  // ==== CHECKS ====
  initial begin
    repeat (4) @(negedge clk_sys);
    rst_n_sys = 1;
    repeat (848 * 440 + 100) @(negedge clk_sys);
    total = 0; high = 0; rises = 0; prev = io_dout[6];
    vblank_rises = 0; vblank_high = 0; vblank_total = 0;
    for (i = 0; i < 2 * 848 * 440; i = i + 1) begin
      @(negedge clk_sys);
      total = total + 1;
      if (io_dout[6]) high = high + 1;
      if (io_dout[6] && !prev) rises = rises + 1;
      if (vline >= 10'd410 && vline < 10'd430) begin
        vblank_total = vblank_total + 1;
        if (io_dout[6]) vblank_high = vblank_high + 1;
        if (io_dout[6] && !prev) vblank_rises = vblank_rises + 1;
      end
      prev = io_dout[6];
    end
    $display("bit6 high %0d of %0d (%0f %%), %0d rises; inside the vertical blank %0d of %0d high, %0d rises",
             high, total, (high * 100.0) / total, rises,
             vblank_high, vblank_total, vblank_rises);
    if (high * 100 < total * 23 || high * 100 > total * 26) begin
      $display("FAIL: bit 6 duty %0d of %0d outside 23..26 %% (the horizontal blank, 208/848)", high, total);
      errors = errors + 1;
    end
    if (rises < 878 || rises > 882) begin
      $display("FAIL: %0d bit-6 rises over two frames, want 880 (one per line)", rises);
      errors = errors + 1;
    end
    if (vblank_rises < 2 * 20 - 2) begin
      $display("FAIL: only %0d bit-6 rises inside the vertical blank, want ~40 (one per line)", vblank_rises);
      errors = errors + 1;
    end
    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CRTC_STAT_BLANK: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_CRTC_STAT_BLANK: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_CRTC_STAT_BLANK: TIMEOUT");
  end
endmodule
