// tb_pc9821_opna_ssg_powon - the SSG register file's POWER-ON mixer state.
//
// ==== WHAT THIS PROVES ====
// The jt49 SSG powers up with register 7 at 00, every tone and noise source routed, as the Xe10 sounds: from reset, with only channel A's tone period (284) and register 8 = 0F written and no register-7 write, channel A carries tone AND noise (the XE10B /FRESH R7 row, docs/probes/XAUD-XE10-decode.txt `FRESH R7 ... class=tone+noise` on a cold boot and after a reboot, the same level and noise band as register 7 <- 36): the chip's register 7 reads 00 before any write, the chip's output (channels B and C at volume 0) is sample-for-sample that of a twin chip programmed with register 7 = 36 (S7N, tone and noise A), it changes level (not silent), it is 0 through each low half of the TP 284 tone (20..23 such gaps of 2000+ clocks in 100000, the tone in it), and it differs from a twin programmed 3E (S7T, tone A alone), so the noise is in it.
//
// ---- where the expectation comes from ----
// [source 1: the Xe10, docs/probes/XAUD-XE10-FRESH1.TXT / -FRESH2.TXT, decoded]
//   docs/probes/XAUD-XE10-decode.txt:8
//     `FRESH R7 fund=-5.96 band=51.14 (re S7T) S7N_fund=-5.96 S7N_band=51.01 class=tone+noise`
//   docs/probes/XAUD-XE10-decode.txt:14
//     `FRESH R7 fund=-6.22 band=51.30 (re S7T) S7N_fund=-6.03 S7N_band=51.24 class=tone+noise`
// The R7 row (tools/hwprobe/xe10t/sec_audl.inc, FRESH) writes registers 0, 1 and
// 8 <- 0F only, no register 7 or 6 write; its tone fundamental and noise band
// equal the S7N row's (register 7 <- 36), on the cold boot and after RBOOT.
// [source 2: the die and ymfm] YM2608-LLE resets the SSG registers from an
// internal bus that is 0 (fmopna_impl.c:2114-2130); ymfm's ssg_engine::reset
// clears them (ymfm_ssg.cpp:86-93).
//
// The twins are reset together and written on the same cycles, so their tone
// dividers and noise LFSRs (noise period 0, as the R7 row finds it) run in
// lockstep. The combined output is compared: channels B and C sit at volume
// 0, which the die's DAC table maps to 0 (jt49_exp.v table 5) whatever their
// mixer bits say.

`timescale 1ns / 1ps

module tb_pc9821_opna_ssg_powon;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  reg  [3:0] addr = 4'd0;
  reg        cs_p = 1'b1, cs_n = 1'b1, cs_t = 1'b1, wr_n = 1'b1;
  reg  [7:0] din = 8'd0;
  wire [7:0] dout_p, dout_n, dout_t;
  wire [11:0] a_p, a_n, a_t;

  // ==== DUT ====
  // p: the never-written power-on chip; n: twin programmed 36 (S7N); t: twin programmed 3E (S7T).
  // COMP and CLKDIV as jt08.v instantiates the SSG (`.JT49_COMP(3'd5)`, `.JT49_DIV(3)`).
  jt49 #(.COMP(3'd5), .CLKDIV(3)) dut_p (
      .rst_n(rst_n), .clk(clk), .clk_en(1'b1), .addr(addr),
      .cs_n(cs_p), .wr_n(wr_n), .din(din), .sel(1'b1),
      .dout(dout_p), .sound(a_p), .A(), .B(), .C(), .sample(),
      .IOA_in(8'hFF), .IOA_out(), .IOA_oe(),
      .IOB_in(8'hFF), .IOB_out(), .IOB_oe()
  );
  jt49 #(.COMP(3'd5), .CLKDIV(3)) dut_n (
      .rst_n(rst_n), .clk(clk), .clk_en(1'b1), .addr(addr),
      .cs_n(cs_n), .wr_n(wr_n), .din(din), .sel(1'b1),
      .dout(dout_n), .sound(a_n), .A(), .B(), .C(), .sample(),
      .IOA_in(8'hFF), .IOA_out(), .IOA_oe(),
      .IOB_in(8'hFF), .IOB_out(), .IOB_oe()
  );
  jt49 #(.COMP(3'd5), .CLKDIV(3)) dut_t (
      .rst_n(rst_n), .clk(clk), .clk_en(1'b1), .addr(addr),
      .cs_n(cs_t), .wr_n(wr_n), .din(din), .sel(1'b1),
      .dout(dout_t), .sound(a_t), .A(), .B(), .C(), .sample(),
      .IOA_in(8'hFF), .IOA_out(), .IOA_oe(),
      .IOB_in(8'hFF), .IOB_out(), .IOB_oe()
  );

  integer errors = 0;

  // ==== CHECKS ====
  task fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // Write register a <- d on the chips whose bit is set in who = {p, n, t}.
  task wr(input [3:0] a, input [7:0] d, input [2:0] who);
    begin
      @(negedge clk);
      addr = a; din = d; wr_n = 1'b0;
      cs_p = ~who[2]; cs_n = ~who[1]; cs_t = ~who[0];
      @(negedge clk);
      cs_p = 1'b1; cs_n = 1'b1; cs_t = 1'b1; wr_n = 1'b1;
    end
  endtask

  integer i;
  integer diff_n, diff_t, edges_p, zrun, tone_gaps;
  reg [11:0] a_prev;

  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    repeat (4) @(negedge clk);

    // (1) The chip's register 7 before any write: 00.
    addr = 4'h7;
    @(posedge clk);
    @(negedge clk);
    if (dout_p !== 8'h00) begin
      $display("FAIL: chip SSG reg 7 reads %02x before any write, want 00", dout_p);
      errors = errors + 1;
    end

    // The R7 row on every chip (TP 284 = 0x11C, register 8 <- 0F); register 7
    // only on the twins, on the same cycle for both.
    wr(4'h0, 8'h1C, 3'b111);
    wr(4'h1, 8'h01, 3'b111);
    wr(4'h8, 8'h0F, 3'b111);
    @(negedge clk);
    addr = 4'h7; din = 8'h36; wr_n = 1'b0; cs_n = 1'b0;
    @(negedge clk);
    cs_n = 1'b1; wr_n = 1'b1;
    @(negedge clk);
    addr = 4'h7; din = 8'h3E; wr_n = 1'b0; cs_t = 1'b0;
    @(negedge clk);
    cs_t = 1'b1; wr_n = 1'b1;

    repeat (200) @(negedge clk);
    diff_n = 0; diff_t = 0; edges_p = 0; zrun = 0; tone_gaps = 0; a_prev = a_p;
    // The tone half period is 284 ticks of the SSG's clock enable, one per
    // 8 clocks here: 2272 clocks low, 2272 high, so 100000 clocks hold 22 tone
    // periods. Tone AND noise is 0 through every low half of the tone (the
    // -6 dB fundamental of the R7 row against S7T is that gating), so the tone
    // is counted as the zero runs of at least 2000 clocks; a noise-only
    // output has no such runs.
    for (i = 0; i < 100000; i = i + 1) begin
      @(negedge clk);
      if (a_p !== a_n) diff_n = diff_n + 1;
      if (a_p !== a_t) diff_t = diff_t + 1;
      if (a_p !== a_prev) edges_p = edges_p + 1;
      if (a_p == 12'd0) zrun = zrun + 1;
      else begin
        if (zrun >= 2000) tone_gaps = tone_gaps + 1;
        zrun = 0;
      end
      a_prev = a_p;
    end
    $display("  power-on vs 36: %0d/100000 samples differ; vs 3E: %0d; output level changes: %0d; tone-low gaps: %0d",
             diff_n, diff_t, edges_p, tone_gaps);

    if (diff_n != 0)
      fail("the never-written chip is not the tone+noise (reg 7 = 36) twin's");
    if (edges_p < 22)
      fail("the never-written chip is silent, the Xe10 sounds");
    if (tone_gaps < 20 || tone_gaps > 23)
      fail("the never-written chip carries no TP 284 tone (want 20..23 tone-low gaps in 100000 clocks)");
    if (diff_t == 0)
      fail("the never-written chip has no noise in it (identical to the tone-only 3E twin)");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_SSG_POWON: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_OPNA_SSG_POWON: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_OPNA_SSG_POWON: TIMEOUT");
  end

endmodule
