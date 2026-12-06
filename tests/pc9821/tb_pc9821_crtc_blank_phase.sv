
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CRTC_BLANK_PHASE: GDC status bit 6 (the per-line blank) sits where the Xe10 puts it against bit 5 (VSYNC): polled the way XE10Y /K3M polls port 0x60 (2048 reads from the VSYNC rise, decoded into runs of the two bits as xe10t_decode.py's hbl_decode does), the first poll with bit 5 clear after the VSYNC pulse already reads bit 6 set (the blank rises 0.000 of a line after the VSYNC fall), bit 6 is high 0.21-0.27 of a line, and it rises once per line, never 0.76 of a line after the fall as the blank over the dots after the active window did.

//   Expected: docs/probes/XE10Y-XE10-K3M.TXT:38-39 (also XE10Y-XE10-K3M2.TXT:38-39, XE10Y-XE10-RUN3-KATA.TXT:38-39): bit 6 rises in the poll bit 5 falls in,
//   a blank run is 0.23-0.26 of a line.

`default_nettype none

module tb_pc9821_crtc_blank_phase;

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

  localparam integer POLL = 11;
  localparam integer NPOLL = 2048;

  integer errors = 0, checks = 0;
  reg [1:0] smp [0:NPOLL-1];
  integer i, j, guard;
  integer vfall, nrises, first_rise, after_fall, last_rise, sum_per, nper;
  integer hrun, sum_hrun, nhrun;
  real period, high_frac;

  task expect_range(input [8*48-1:0] name, input integer got, input integer lo,
                    input integer hi);
    begin
      checks = checks + 1;
      if (got < lo || got > hi) begin
        $display("MISMATCH %0s: got %0d, want %0d..%0d", name, got, lo, hi);
        errors = errors + 1;
      end else $display("ok       %0s = %0d", name, got);
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (4) @(negedge clk_sys);
    rst_n_sys = 1;
    repeat (848 * 440 + 100) @(negedge clk_sys);
    guard = 0;
    while (io_dout[5] && guard < 848 * 440) begin @(negedge clk_sys); guard = guard + 1; end
    while (!io_dout[5] && guard < 2 * 848 * 440) begin @(negedge clk_sys); guard = guard + 1; end
    for (i = 0; i < NPOLL; i = i + 1) begin
      smp[i] = {io_dout[6], io_dout[5]};
      repeat (POLL) @(negedge clk_sys);
    end

    // ==== CHECKS ==== (hbl_decode: rises of bit 6, the first bit-5 fall, the full blank runs)
    vfall = -1; nrises = 0; first_rise = -1; after_fall = -1; last_rise = -1;
    sum_per = 0; nper = 0; hrun = 0; sum_hrun = 0; nhrun = 0;
    for (i = 1; i < NPOLL; i = i + 1) begin
      if (smp[i - 1][0] && !smp[i][0] && vfall < 0) vfall = i;
      if (smp[i][1] && !smp[i - 1][1]) begin
        nrises = nrises + 1;
        if (last_rise >= 0) begin sum_per = sum_per + (i - last_rise); nper = nper + 1; end
        last_rise = i;
        if (vfall >= 0 && after_fall < 0) after_fall = i;
        hrun = 1;
      end else if (smp[i][1] && hrun > 0) hrun = hrun + 1;
      if (!smp[i][1] && smp[i - 1][1] && hrun > 0) begin
        sum_hrun = sum_hrun + hrun; nhrun = nhrun + 1; hrun = 0;
      end
    end
    period = (nper > 0) ? (sum_per * 1.0) / nper : 0.0;
    high_frac = (nhrun > 0 && period > 0.0) ? ((sum_hrun * 1.0) / nhrun) / period : 0.0;
    $display("polls %0d: VSYNC fall at poll %0d, first blank rise after it %0d, %0d rises, line %0f polls, blank high %0f of a line",
             NPOLL, vfall, after_fall, nrises, period, high_frac);
    expect_range("a VSYNC fall inside the polls", (vfall > 0) ? 1 : 0, 1, 1);
    expect_range("blank rise - VSYNC fall (polls)", after_fall - vfall, 0, 0);
    expect_range("bit-6 rises", nrises, 25, 27);
    expect_range("blank high x1000 of a line", $rtoi(high_frac * 1000.0), 210, 270);

    $display("  %0d checks", checks);
    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CRTC_BLANK_PHASE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_CRTC_BLANK_PHASE: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_CRTC_BLANK_PHASE: TIMEOUT");
  end

endmodule

`default_nettype wire
