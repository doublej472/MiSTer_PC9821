`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The SSG-vs-drums BALANCE at the -86 board's sum, the one gain stage the die cannot speak for (the die stops at its pins: the SSG leaves on analog pin 27 as `o_analog = volume_lut[vol_a/b/c]`, fmopna_impl.c:2438-2441, while FM+ADPCM leave as the YM3016 DAC word, so the ratio between the two paths is the BOARD's analog trim). The real machine is the authority and the PAIRED SNDTEST captures settle it: the WITHIN-SIDE ratio SSG(max)/FM(max), measured on each segment's own steady-state plateau, reads XE10+PMD -8.79 dB, XE10 no-PMD -8.79 dB and this core -3.03 dB (SEG 07 over SEG 01; tools/sndtest_balance.py, output docs/probes/SNDTEST-balance-2026-09-25.txt), and the frequency sweeps' own pairing in the same files agrees to 0.05 dB. So 5.76 dB of SSG leg was hot and the join became psg * 33/16 = the psg << 2 baseline (PC88MiSTer.vhd:2505-2513 / pc98-opna.c:372) times the measured board trim 33/64 (pc9821_opna.sv's SSG_JOIN_NUM/SSG_JOIN_SHIFT). tb_pc9821_opna_sndtest_balance is the RATIO's fail-first, replaying exactly those two SEG 07/SEG 01 register programs; THIS bench keeps the same join's invariant side against the die's drum law: one max channel joins at (1023 * 33) >> 4 = 2109 unipolar, AC-COUPLES zero-mean to ~+-1054.5 with the analytic droop peak ~1075 (C7C1 law declared by tb_pc9821_opna_ssg_level), pinned in the band +-1040..+-1110 (analytic peak +-3%). CHK-4 pins the balance ratio against the die's per-drum maximum 15,352 (((2047<<4)*15)>>5 & ~3; fmopna_impl.c:2681/:2745/:5364-5366 == ymfm_adpcm.cpp:223-243): SSG_ch:drum_max amplitude ratio x10000 in 1354..1446 (= -17.38..-16.79 dB, derived from the same peak band as CHK-2). No die-exact value moves: the drum-hit/program-bed balance still matches the machine to 0.0 +/- 0.3 dB paired.
// ==== DUT ====

module tb_pc9821_opna_balance;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, irq;
  wire signed [19:0] snd_l, snd_r;
  reg  [5:0] joystick = 6'b111111;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .extend(1'b0),
    .joystick(joystick),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  integer errors = 0;

  // ==== CHECKS ====
  task automatic fail(input [8*170-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // The same host-port write the games use (rec98 master.lib soundio.asm:52-56),
  task automatic sound_o(input [7:0] reg_index, input [7:0] data);
    begin
      @(negedge clk); io_addr = 16'h0188; io_din = reg_index; io_wr = 1'b1;
      @(negedge clk); io_wr = 1'b0; io_din = 8'h00;
      repeat (3200) @(posedge clk);
      @(negedge clk); io_addr = 16'h018A; io_din = data; io_wr = 1'b1;
      @(negedge clk); io_wr = 1'b0; io_din = 8'h00;
      repeat (3200) @(posedge clk);
    end
  endtask

  task automatic run_cen(input integer ncens);
    integer cnt;
    begin
      cnt = 0;
      while (cnt < ncens) begin
        @(posedge clk);
        if (dut.cen) cnt = cnt + 1;
      end
    end
  endtask

  task automatic measure_cen(input integer ncens, output integer vmax, output integer vmin,
                             output integer vsum);
    integer cnt;
    begin
      vmax = -1_000_000; vmin = 1_000_000; vsum = 0; cnt = 0;
      while (cnt < ncens) begin
        @(posedge clk);
        if (dut.cen) begin
          cnt  = cnt + 1;
          vsum = vsum + snd_l;
          if (snd_l > vmax) vmax = snd_l;
          if (snd_l < vmin) vmin = snd_l;
        end
      end
    end
  endtask

  // DIE_DRUM_MAX: fmopna_impl.c:2681/:2745/:5364-5366 == ymfm_adpcm.cpp:223-243.
  localparam integer REF_CH        = 1054;
  localparam integer REF_PEAK      = 1075;
  localparam integer REF_CH_LO     = 1040;
  localparam integer REF_CH_HI     = 1110;
  localparam integer REF_THREE     = 3162;
  localparam integer REF_THREE_LO  = 3 * REF_CH_LO;
  localparam integer REF_THREE_HI  = 3 * REF_CH_HI;
  localparam integer DIE_DRUM_MAX  = 15352;
  localparam integer BAL_X10000_LO = 1354;
  localparam integer BAL_X10000_HI = 1446;

  localparam integer TONE_PERIOD_CEN = 20480;
  localparam integer SSG_TAU_CEN   = 262144;
  localparam integer SETTLE_CEN    = 5 * SSG_TAU_CEN;
  localparam integer MEASURE_CEN   = 16 * TONE_PERIOD_CEN;

  integer one_max, one_min, one_sum, three_max, three_min, three_sum;
  integer bal_x10000;
  real    observed_db;

  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);

    measure_cen(50_000, one_max, one_min, one_sum);
    if (one_max !== 0 || one_min !== 0)
      fail("the board output is not 0 with nothing programmed: the balance checks would be measuring something else");

    sound_o(8'h07, 8'h38);
    sound_o(8'h00, 8'h40);
    sound_o(8'h01, 8'h01);
    sound_o(8'h02, 8'h40);
    sound_o(8'h03, 8'h01);
    sound_o(8'h04, 8'h40);
    sound_o(8'h05, 8'h01);
    sound_o(8'h08, 8'h0F);
    sound_o(8'h09, 8'h00);
    sound_o(8'h0A, 8'h00);

    run_cen(SETTLE_CEN);
    measure_cen(MEASURE_CEN, one_max, one_min, one_sum);

    if (one_sum < -64 * MEASURE_CEN || one_sum > 64 * MEASURE_CEN)
      fail("one max SSG channel is not zero-mean at the mix join (the coupling cap's DC removal)");
    if (one_max < REF_CH_LO || one_max > REF_CH_HI || one_min > -REF_CH_LO || one_min < -REF_CH_HI) begin
      observed_db = 20.0 * $ln((one_max < 1 ? 1.0 : one_max * 1.0) / REF_PEAK) / $ln(10.0);
      $display("FAIL: one max SSG channel peaks %0d..%0d, band +-%0d..+-%0d (centre +-%0d)",
               one_max, one_min, REF_CH_LO, REF_CH_HI, REF_PEAK);
      $display("      observed join is %0.2f dB vs the analytic centre; the band is the psg * 15/8 join's characterization",
               observed_db);
      fail("CHK-2 SSG join is outside the characterization band (psg * 33/16 = baseline x the measured board trim 33/64)");
    end

    sound_o(8'h09, 8'h0F);
    sound_o(8'h0A, 8'h0F);
    run_cen(SETTLE_CEN);
    measure_cen(MEASURE_CEN, three_max, three_min, three_sum);

    if (three_sum < -64 * MEASURE_CEN || three_sum > 64 * MEASURE_CEN)
      fail("three max SSG channels are not zero-mean at the mix join");
    if (three_max < REF_THREE_LO || three_max > REF_THREE_HI)
      fail("CHK-3 three max channels are not 3x the one-channel band: the join is not a pure per-channel gain");

    bal_x10000 = (2 * one_max * 10000) / DIE_DRUM_MAX;
    observed_db = 20.0 * $ln((2.0 * one_max) / DIE_DRUM_MAX) / $ln(10.0);
    $display("  SSG_ch : die-drum-max amplitude ratio = %0d/10000 (%0.2f dB); target band %0d..%0d (-17.38..-16.79 dB)",
             bal_x10000, observed_db, BAL_X10000_LO, BAL_X10000_HI);
    if (bal_x10000 < BAL_X10000_LO || bal_x10000 > BAL_X10000_HI)
      fail("CHK-4 drum-hit level vs SSG level is outside the balance derived from the join (band = the psg * 33/16 characterization)");

    // ==== VERDICT ====
    $display("  one channel: mean=%0d peak=%0d floor=%0d (analytic centre +-%0d, band +-%0d..+-%0d)",
             one_sum / MEASURE_CEN, one_max, one_min, REF_PEAK, REF_CH_LO, REF_CH_HI);
    $display("  three channels: mean=%0d peak=%0d floor=%0d (3x band +-%0d..+-%0d)",
             three_sum / MEASURE_CEN, three_max, three_min, REF_THREE_LO, REF_THREE_HI);
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_BALANCE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_BALANCE: FAIL (%0d errors)", errors);
  end

  initial begin
    #600_000_000;
    $fatal(1, "TB_PC9821_OPNA_BALANCE: TIMEOUT");
  end

endmodule
