// tb_pc9821_audio_cic4_pair - the CIC stage keeps the stereo pair of each input sample together.
//
// ==== WHAT THIS PROVES ====
// The 48 kHz output stage's four-to-one CIC stage keeps each input sample's left and right halves together: driven the way pc9821_audio_mix drives it (mix_dry_l/r registered on the same valid edge the stage samples, so the input changes on the edge after each strobe), an impulse placed on both channels of one input sample - at each of the four decimation phases - comes out of out_l and out_r in the SAME output samples with the SAME values, and an impulse on the left alone and one on the right alone, in twin stages driven identically, give identical impulse responses on their own channel; the response is non-vacuous (at least two non-zero output samples per phase). FAIL-FIRST: the stage that registered the left input but wrote the right one live into its FIR RAM paired each left sample with the following right one, so the right channel's response led the left's by one input sample.
//
// ==== DUT ====
// Three pc9821_audio_cic4 instances on one valid cadence (one strobe per 10 clocks): `both` gets
// the impulse on L and R at once, `lonl` on L only, `lonr` on R only.
//
// ==== CHECKS ====
// CHK-1 both: out_l == out_r on every out_valid.
// CHK-2 lonl.out_l == lonr.out_r on every out_valid (and the other channel stays zero).
// CHK-3 non-vacuous: each phase's impulse produced at least two non-zero outputs.
//
// ==== VERDICT ====
`timescale 1ns/1ps
`default_nettype none
module tb_pc9821_audio_cic4_pair;

  reg clk = 0;
  always #5 clk = ~clk;

  localparam signed [15:0] AMP = 16'sd16384;

  reg  valid = 0;
  reg  signed [19:0] b_l = 0, b_r = 0, l_l = 0, r_r = 0;
  wire bv, lv, rv;
  wire signed [19:0] bo_l, bo_r, lo_l, lo_r, ro_l, ro_r;

  pc9821_audio_cic4 both (.clk(clk), .valid(valid), .in_l(b_l), .in_r(b_r),
                          .out_valid(bv), .out_l(bo_l), .out_r(bo_r));
  pc9821_audio_cic4 lonl (.clk(clk), .valid(valid), .in_l(l_l), .in_r(20'sd0),
                          .out_valid(lv), .out_l(lo_l), .out_r(lo_r));
  pc9821_audio_cic4 lonr (.clk(clk), .valid(valid), .in_l(20'sd0), .in_r(r_r),
                          .out_valid(rv), .out_l(ro_l), .out_r(ro_r));

  integer errors = 0;
  integer seq = 0;
  integer vcnt = 0;
  integer imp_at = -1;
  integer nonzero = 0;

  // The mixer's register: the sample presented at strobe n is loaded on strobe n's own edge.
  always @(posedge clk) begin
    vcnt  <= (vcnt == 9) ? 0 : vcnt + 1;
    valid <= (vcnt == 9);
    if (valid) begin
      seq <= seq + 1;
      b_l <= (seq == imp_at) ? 20'(AMP) : 20'sd0;
      b_r <= (seq == imp_at) ? 20'(AMP) : 20'sd0;
      l_l <= (seq == imp_at) ? 20'(AMP) : 20'sd0;
      r_r <= (seq == imp_at) ? 20'(AMP) : 20'sd0;
    end
  end

  always @(posedge clk) begin
    if (bv !== lv || bv !== rv) begin
      $display("FAIL the three stages' out_valid disagree @ %0t", $time);
      errors = errors + 1;
    end
    if (bv) begin
      if (bo_l !== bo_r) begin
        $display("FAIL CHK-1 impulse on both channels: out_l %0d, out_r %0d @ %0t", bo_l, bo_r, $time);
        errors = errors + 1;
      end
      if (lo_l !== ro_r || lo_r !== 16'sd0 || ro_l !== 20'sd0) begin
        $display("FAIL CHK-2 left-only out_l %0d, right-only out_r %0d (others %0d/%0d) @ %0t",
                 lo_l, ro_r, lo_r, ro_l, $time);
        errors = errors + 1;
      end
      if (bo_l != 0) nonzero = nonzero + 1;
    end
  end

  integer ph;
  initial begin
    for (ph = 0; ph < 4; ph = ph + 1) begin
      wait (seq == 40 + 64 * ph);
      @(negedge clk);
      nonzero = 0;
      imp_at  = 48 + 64 * ph + ph;
      wait (seq == 100 + 64 * ph);
      @(negedge clk);
      $display("phase %0d: impulse at input sample %0d, %0d non-zero outputs", ph, imp_at, nonzero);
      if (nonzero < 2) begin
        $display("FAIL CHK-3 phase %0d: the impulse produced %0d non-zero outputs", ph, nonzero);
        errors = errors + 1;
      end
    end
    if (errors == 0) begin
      $display("TB_PC9821_AUDIO_CIC4_PAIR: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_AUDIO_CIC4_PAIR: FAIL (%0d errors)", errors);
  end

  initial begin
    #(5 * 2 * 10 * 400);
    $fatal(1, "TB_PC9821_AUDIO_CIC4_PAIR: TIMEOUT");
  end

endmodule
`default_nettype wire
