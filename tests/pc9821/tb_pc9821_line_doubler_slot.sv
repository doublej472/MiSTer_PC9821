`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The analog line doubler (pc9821_line_doubler, 1024-sample slots) doubles every line that fits its slot, up to and including a line of exactly 1024 samples, and passes a longer one through native: driven with the input enable on every other clock and the doubled enable on every clock, lines of 600, 1023, 1024 and 848 samples, each followed by a line at least as long, are each replayed as their own samples 0 .. N-1 twice in order (then only the last sample held) while the doubling flag is up, and a line of 1025 samples is never replayed (the flag is down for the line after it). FAIL-FIRST: with the slot counted full one sample early, the 1024-sample line passes through undoubled.

module tb_pc9821_line_doubler_slot;
  reg clk = 0;
  always #5 clk = ~clk;

  reg        ce = 0;
  reg  [7:0] r = 0, g = 0, b = 0;
  reg        hs = 1, vs = 1, de = 0;
  bit        done = 0;

  // ==== DUT ====
  wire [7:0] dr, dg, db;
  wire       dhs, dvs, dde, dce, doubling;
  pc9821_line_doubler dut (
    .clk(clk), .rst(1'b0), .en(1'b1), .ce(ce), .ce2(1'b1),
    .r_in(r), .g_in(g), .b_in(b), .hs_in(hs), .vs_in(vs), .de_in(de),
    .r_out(dr), .g_out(dg), .b_out(db), .hs_out(dhs), .vs_out(dvs), .de_out(dde),
    .ce_out(dce), .doubling(doubling));

  // ==== STIMULUS ====
  localparam integer NL = 22;
  int len [0:NL-1] = '{600, 600, 600, 1023, 1023, 1023, 1024, 1024, 1024, 1025, 1025, 1025,
                       1024, 1024, 1024, 848, 848, 848, 1024, 1024, 1024, 600};
  // Each line: sample k carries {line, k}; HSYNC low for its first 32 samples.
  initial begin : drive
    for (int l = 0; l < NL; l++) begin
      for (int k = 0; k < len[l]; k++) begin
        @(posedge clk);
        ce <= 1'b1;
        hs <= (k >= 32);
        de <= (k >= 64);
        r  <= 8'(k);
        g  <= {5'd0, 3'(k >> 8)};
        b  <= 8'(l);
        @(posedge clk);
        ce <= 1'b0;
      end
    end
    done = 1'b1;
  end

  // ==== CHECKS ====
  int got [0:NL-1];
  int bad [0:NL-1];
  always @(posedge clk) begin
    if (dce && doubling) begin : take
      int l, k, n;
      l = db; k = {dg[2:0], dr}; n = got[l];
      if (l < NL) begin
        if (n < 2 * len[l] ? (k != n % len[l]) : (k != len[l] - 1)) bad[l]++;
        got[l] = n + 1;
      end
    end
  end

  // ==== VERDICT ====
  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_LINE_DOUBLER_SLOT: FAIL (timeout)");
  end
  initial begin
    int fails = 0;
    for (int l = 0; l < NL; l++) begin got[l] = 0; bad[l] = 0; end
    wait (done);
    // Line 0 follows no line; a line followed by a shorter one has its second copy cut.
    for (int l = 1; l < NL - 1; l++) begin
      if (len[l + 1] < len[l]) continue;
      if (len[l] <= 1024) begin
        if (got[l] < 2 * len[l] || bad[l] != 0) begin
          fails++;
          $display("line %0d (%0d samples): %0d doubled samples, %0d out of order (expected two copies of 0..%0d)",
                   l, len[l], got[l], bad[l], len[l] - 1);
        end else
          $display("line %0d (%0d samples): doubled, %0d samples", l, len[l], got[l]);
      end else if (got[l] != 0) begin
        fails++;
        $display("line %0d (%0d samples): %0d doubled samples (expected none: it does not fit the slot)", l, len[l], got[l]);
      end else
        $display("line %0d (%0d samples): passed through", l, len[l]);
    end
    if (fails == 0) begin
      $display("TB_PC9821_LINE_DOUBLER_SLOT: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_LINE_DOUBLER_SLOT: FAIL (%0d lines)", fails);
  end
endmodule
