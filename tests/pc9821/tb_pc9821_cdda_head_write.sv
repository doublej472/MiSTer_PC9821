`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CDDA_HEAD_WRITE: the first sample written into the empty CD-DA ring is the first sample played, whatever the phase of the 44.1 kHz tick: after a flush, one sample is written at each of 64 successive clock offsets, so the tick lands on every cycle around the write - the one where the ring has just become non-empty and the RAM's read port still holds the slot's old word included - and the next played sample (audio_l/audio_r, the value the CLK_AUDIO side then sends) is always that write's own word, never the slot's previous contents - FAIL-FIRST, a tick in the cycle after the write played the slot's stale word (zero here) and skipped the written one.

module tb_pc9821_cdda_head_write;

  // ==== DUT ====
  reg CLK = 0, CLK_AUDIO = 0;
  always #3000 CLK = ~CLK;
  always #7000 CLK_AUDIO = ~CLK_AUDIO;

  reg         wr = 0, flush = 0;
  reg  [31:0] data = 0;
  /* verilator lint_off UNUSEDSIGNAL */   // the request, played and CLK_AUDIO outputs are not what this bench measures
  wire        req, req4, played, ce;
  wire [15:0] l, r;
  /* verilator lint_on UNUSEDSIGNAL */

  cdda #(.CLK_AUDIO_RATE(352800)) dut (
      .CLK(CLK), .CDDA_REQ(req), .CDDA_REQ4(req4), .CDDA_PLAYED(played), .CDDA_FLUSH(flush),
      .CDDA_WR(wr), .CDDA_DATA(data),
      .VOLUME_L(4'hF), .VOLUME_R(4'hF), .CLK_AUDIO(CLK_AUDIO), .AUDIO_CE(ce), .AUDIO_L(l), .AUDIO_R(r));

  // ==== CHECKS ====
  integer errors = 0, coincident = 0;

  // ==== STIMULUS ====
  initial begin : run
    integer p, n, wcyc, guard;
    reg [31:0] s;
    reg [31:0] got;
    repeat (50) @(negedge CLK);
    for (p = 0; p < 64; p = p + 1) begin
      @(negedge CLK); flush = 1;
      @(negedge CLK); flush = 0;
      repeat (p) @(negedge CLK);
      s = {16'hA000 | 16'(p), 16'h5000 | 16'(p)};
      data = s; wr = 1;
      @(negedge CLK); wr = 0;
      // the first tick that takes a sample advances read_addr; audio_l/r then hold that sample
      wcyc = 0; guard = 0;
      while (dut.filled_cnt == 0 && guard < 10) begin @(negedge CLK); guard = guard + 1; end
      n = 0;
      while (dut.filled_cnt != 0 && n < 400) begin @(negedge CLK); n = n + 1; end
      if (n == 2) coincident = coincident + 1;
      got = {dut.audio_r, dut.audio_l};
      if (dut.filled_cnt != 0) begin
        $display("FAIL phase %0d: the written sample was never played", p);
        errors = errors + 1;
      end
      else if (got !== s) begin
        $display("FAIL phase %0d: played %08x, wrote %08x", p, got, s);
        errors = errors + 1;
      end
    end
    $display("64 phases, %0d with the tick in the first cycle the sample was readable", coincident);
    if (coincident == 0) begin
      $display("FAIL: no phase put the tick on the first readable cycle");
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CDDA_HEAD_WRITE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_CDDA_HEAD_WRITE: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_CDDA_HEAD_WRITE: timeout");
  end

endmodule
