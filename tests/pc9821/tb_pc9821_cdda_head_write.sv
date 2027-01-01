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
  /* verilator lint_off UNUSEDSIGNAL */
  wire        req, req4, played, ce, div_tog;
  wire [15:0] l, r, div_cnt;
  /* verilator lint_on UNUSEDSIGNAL */

  cdda #(.CLK_AUDIO_RATE(352800)) dut (
      .CLK(CLK), .CDDA_REQ(req), .CDDA_REQ4(req4), .CDDA_PLAYED(played), .CDDA_FLUSH(flush),
      .CDDA_WR(wr), .CDDA_DATA(data),
      .VOLUME_L(4'hF), .VOLUME_R(4'hF), .CLK_AUDIO(CLK_AUDIO), .AUDIO_CE(ce), .AUDIO_L(l), .AUDIO_R(r),
      .DIV_TOG(div_tog), .DIV_CNT(div_cnt));

  // Track DIV_TOG falling edges sampled in the CLK domain to confirm the coincident write/tick phase.
  reg div_tog_q = 1'b0;
  reg div_tog_fell_on_wr = 1'b0;
  always @(posedge CLK) begin
    div_tog_q <= div_tog;
    if (wr && div_tog_q && !div_tog) div_tog_fell_on_wr <= 1'b1;
  end

  // ==== CHECKS ====
  integer errors = 0, coincident = 0;

  // ==== STIMULUS ====
  initial begin : run
    integer p, ce_seen, guard;
    reg [31:0] s;
    reg [31:0] got;
    reg        found;
    repeat (50) @(negedge CLK);
    for (p = 0; p < 64; p = p + 1) begin
      // Flush and wait for AUDIO_L/R to clear to zero on AUDIO_CE so no residual sample carries over.
      @(negedge CLK); flush = 1;
      guard = 0;
      while (guard < 4) begin
        @(negedge CLK_AUDIO);
        if (ce && l == 16'd0 && r == 16'd0) guard = 4;
        else if (ce) guard = guard + 1;
      end
      @(negedge CLK); flush = 0;
      repeat (p) @(negedge CLK);
      div_tog_fell_on_wr = 1'b0;
      s = {16'hA000 | 16'(p), 16'h5000 | 16'(p)};
      data = s; wr = 1;
      @(negedge CLK); wr = 0;
      if (div_tog_fell_on_wr) coincident = coincident + 1;
      // Wait up to 4 AUDIO_CE ticks for the single written sample to emerge on AUDIO_L/R.
      found = 1'b0;
      got = 32'd0;
      ce_seen = 0;
      while (!found && ce_seen < 4) begin
        @(negedge CLK_AUDIO);
        if (ce) begin
          ce_seen = ce_seen + 1;
          if ({r, l} !== 32'd0) begin
            got = {r, l};
            found = 1'b1;
          end
        end
      end
      if (!found) begin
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
