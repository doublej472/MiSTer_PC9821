`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The SSG's DAC law is the real Xe10's, at fixed volume and along the envelope (the die indexes one table for both: YM2608-LLE fmopna_impl.c:2422 `vol_a = ... ? envlevel : (((chip->ssg_level_a & 15) << 1) | 1)`). FIXED VOLUME: SNDTEST SEG 07, 08, 09 and 0A (one 439.437 Hz tone on channel A at volume 15, 12, 8 and 4) replayed write for write, each measured as the steady RMS at the board output, step by 15->12 -8.31 dB, 12->8 -11.35 dB and 8->4 -11.64 dB on the real machine (docs/probes/SNDTEST-balance-2026-09-25.txt, the SSG volume sweep, xe10 and xe10-pmd sessions agreeing to 0.01 dB), and every step and every level relative to volume 15 (-8.31/-19.66/-31.29 dB) must land within 0.35 dB of the capture. ENVELOPE: XE10A /ENVS segment E9S (TP 125, 998.4 Hz on channel A, EP 0800, shape 9, tools/hwprobe/xe10t/sec_audk.inc ev_ssgbase/SSGSEG) replayed, each of the 32 envelope steps measured as the peak-to-peak at the board output (the mean of |x[n] - x[n - half period]|) over the step's middle half, and every level L2..L30 relative to L31 must land within 0.5 dB (L5..L30) or 1.0 dB (L2..L4) of the Xe10's (docs/probes/XAUTO2-XE10-AUDENV-ssgsteps.txt E9S: L30 -1.19, L20 -15.54, L9 -31.22, L4 -39.93, L2 -46.96 dB), and L1 and L0 must be silent (the capture's floor, below -70 dB). The YM2608-LLE die table (fmopna_impl.c:2430-2435 `volume_lut[32]`) gives -8.07/-11.45/-11.66 and every envelope level within 0.37 dB of E9S above L5 (0.74 at L2) and passes; the YM2149 law at about 1.5 dB per envelope step (jt49_exp.v comp 0, NP2kai psggenc.c:42-45 `pom /= 1.41492` per volume step) gives -9.05/-12.07/-12.24 and is up to 2.2 dB off along the envelope, and ymfm's table (ymfm_ssg.cpp:177-183) is -8.71/-11.43/-11.17 and 1.43 dB off at L3; both fail. Every ratio is within one recording and one channel, so the recorder's gain and the board's SSG:FM trim cancel.

// ==== DUT ====
// pc9821_opna at its own host port (the board output snd_l, AC-coupled SSG join).
//
// ==== STIMULUS ====
// SNDTEST SEG 07..0A's register programs from docs/probes/SNDTEST-xe10.TXT, verbatim,
// each closed by the probe's own ssg_off writes (07 BF, 28 00, 07 BF, 08 00) as the
// transcript logs them; then XE10A's E9S program (sec_audk.inc ev_ssgbase, SSGSEG e9s).
//
// ==== CHECKS ====
// CHK-1 silence with nothing programmed; CHK-2 each step within 0.35 dB of the capture;
// CHK-3 each level relative to volume 15 within 0.35 dB of the capture; CHK-4 each
// envelope level L2..L30 relative to L31 within 0.5 dB (1.0 dB at L2..L4) of E9S, L1 and
// L0 silent.
//
// ==== VERDICT ====
// PASS iff CHK-1..CHK-4 all hold.

module tb_pc9821_opna_ssg_law;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, irq, cen_out;
  wire signed [19:0] snd_l, snd_r;
  reg  [5:0] joystick = 6'b111111;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .extend(1'b0),
    .joystick(joystick),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .cen_out(cen_out),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  integer errors = 0;

  task automatic fail(input [8*200-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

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
    integer n;
    begin
      n = 0;
      while (n < ncens) begin
        @(posedge clk);
        if (cen_out) n = n + 1;
      end
    end
  endtask

  real    sumsq;
  reg signed [63:0] sq;
  integer cnt, vabsmax;
  task automatic measure_rms(input integer ncens, output real rms);
    begin
      sumsq = 0.0; cnt = 0;
      while (cnt < ncens) begin
        @(posedge clk);
        if (cen_out) begin
          cnt   = cnt + 1;
          sq    = snd_l * snd_l;
          sumsq = sumsq + sq;
        end
      end
      rms = $sqrt(sumsq / cnt);
    end
  endtask

  task automatic measure_peak(input integer ncens);
    begin
      cnt = 0; vabsmax = 0;
      while (cnt < ncens) begin
        @(posedge clk);
        if (cen_out) begin
          cnt = cnt + 1;
          if (snd_l > vabsmax) vabsmax = snd_l;
          if (-snd_l > vabsmax) vabsmax = -snd_l;
        end
      end
    end
  endtask

  localparam integer MEASURE_CEN    = 798_720;
  localparam integer SSG_TAU_CEN    = 262_144;
  localparam integer SSG_SETTLE_CEN = 5 * SSG_TAU_CEN;
  localparam real    TOL_DB         = 0.35;

  // SNDTEST SEG 07..0A, verbatim: only register 08 (channel A's level) differs.
  task automatic ssg_segment(input [7:0] level, output real rms);
    begin
      sound_o(8'h07, 8'hBF);
      sound_o(8'h00, 8'h1C);
      sound_o(8'h01, 8'h01);
      sound_o(8'h02, 8'h00);
      sound_o(8'h03, 8'h00);
      sound_o(8'h04, 8'h00);
      sound_o(8'h05, 8'h00);
      sound_o(8'h06, 8'h1F);
      sound_o(8'h08, level);
      sound_o(8'h09, 8'h00);
      sound_o(8'h0A, 8'h00);
      sound_o(8'h07, 8'hBE);
      run_cen(SSG_SETTLE_CEN);
      measure_rms(MEASURE_CEN, rms);
      sound_o(8'h07, 8'hBF);
      sound_o(8'h28, 8'h00);
      sound_o(8'h07, 8'hBF);
      sound_o(8'h08, 8'h00);
    end
  endtask

  function automatic real db(input real a, input real b);
    db = 20.0 * $ln(a / b) / $ln(10.0);
  endfunction

  task automatic check_db(input [8*40-1:0] what, input real got, input real want);
    begin
      $display("  %0s: %0.2f dB (Xe10 %0.2f dB, band +/-%0.2f)", what, got, want, TOL_DB);
      if (got < want - TOL_DB || got > want + TOL_DB)
        fail({what, " is outside the Xe10 capture's band"});
    end
  endtask


  // XAUTO2-XE10-AUDENV-ssgsteps.txt, the E9S row, dB re L31.
  real env_db [0:31];
  initial begin
    env_db[0] = -71.18;
    env_db[1] = -73.12;
    env_db[2] = -46.96;
    env_db[3] = -42.73;
    env_db[4] = -39.93;
    env_db[5] = -37.78;
    env_db[6] = -36.06;
    env_db[7] = -34.48;
    env_db[8] = -32.99;
    env_db[9] = -31.22;
    env_db[10] = -29.79;
    env_db[11] = -28.57;
    env_db[12] = -26.86;
    env_db[13] = -25.24;
    env_db[14] = -23.91;
    env_db[15] = -22.77;
    env_db[16] = -21.28;
    env_db[17] = -19.67;
    env_db[18] = -18.29;
    env_db[19] = -17.11;
    env_db[20] = -15.54;
    env_db[21] = -13.93;
    env_db[22] = -12.50;
    env_db[23] = -11.38;
    env_db[24] = -9.99;
    env_db[25] = -8.26;
    env_db[26] = -6.90;
    env_db[27] = -5.72;
    env_db[28] = -4.17;
    env_db[29] = -2.53;
    env_db[30] = -1.19;
    env_db[31] = 0.00;
  end

  localparam integer ENV_STEP_CEN = 65_536;   // EP 0800: 8.205 ms per step (the ssgsteps header)
  localparam integer HALF_PERIOD_CEN = 4_000; // TP 125: 7987200 / (64 * 125) = 998.4 Hz
  real    env_sum [0:31];
  integer env_seen [0:31];
  integer dly [0:HALF_PERIOD_CEN-1];
  integer k, in_step, cur, dptr, dif, adif, drop_run, l31_wait;
  real    env_got, l31_ref;

  // One shape-9 decay (31 -> 0, then 0 held), bucketed by step from the public audio output:
  // after priming the half-period delay line at L31, detect the L31->L30 drop (-1.19 dB) to
  // align the step clock, then step every ENV_STEP_CEN (65536 cen) through L30..L0, sampling
  // each step's middle half (the capture's own window). The amplitude is the mean of
  // |x[n] - x[n - half period]|, the square's peak-to-peak whatever the coupling's drift.
  task automatic envelope_segment;
    begin
      for (k = 0; k < 32; k = k + 1) begin
        env_sum[k] = 0.0; env_seen[k] = 0;
      end
      for (k = 0; k < HALF_PERIOD_CEN; k = k + 1) dly[k] = 0;
      dptr = 0;
      sound_o(8'h00, 8'h7D);
      sound_o(8'h01, 8'h00);
      sound_o(8'h07, 8'h3E);
      sound_o(8'h08, 8'h10);
      sound_o(8'h0B, 8'h00);
      sound_o(8'h0C, 8'h08);
      sound_o(8'h0D, 8'h09);
      // Prime the half-period delay line at L31.
      in_step = 0;
      while (in_step < HALF_PERIOD_CEN) begin
        @(posedge clk);
        if (cen_out) begin
          dly[dptr] = snd_l;
          dptr = (dptr == HALF_PERIOD_CEN - 1) ? 0 : dptr + 1;
          in_step = in_step + 1;
        end
      end
      // Sample L31 reference over 1024 cen and keep accumulating L31 until the L31->L30 drop.
      l31_ref = 0.0;
      in_step = 0;
      while (in_step < 1024) begin
        @(posedge clk);
        if (cen_out) begin
          dif = snd_l - dly[dptr];
          dly[dptr] = snd_l;
          dptr = (dptr == HALF_PERIOD_CEN - 1) ? 0 : dptr + 1;
          adif = (dif < 0) ? -dif : dif;
          l31_ref = l31_ref + adif;
          env_seen[31] = env_seen[31] + 1;
          env_sum[31]  = env_sum[31] + adif;
          in_step = in_step + 1;
        end
      end
      l31_ref = l31_ref / 1024.0;
      drop_run = 0;
      l31_wait = 0;
      while (drop_run < 64 && l31_wait < 2 * ENV_STEP_CEN) begin
        @(posedge clk);
        if (cen_out) begin
          dif = snd_l - dly[dptr];
          dly[dptr] = snd_l;
          dptr = (dptr == HALF_PERIOD_CEN - 1) ? 0 : dptr + 1;
          adif = (dif < 0) ? -dif : dif;
          l31_wait = l31_wait + 1;
          if (adif * 100.0 < l31_ref * 93.0) begin
            drop_run = drop_run + 1;
          end else begin
            drop_run = 0;
            env_seen[31] = env_seen[31] + 1;
            env_sum[31]  = env_sum[31] + adif;
          end
        end
      end
      // Step through L30..L0 at the exact EP=0x0800 cadence (65536 cen per step).
      for (cur = 30; cur >= 0; cur = cur - 1) begin
        in_step = (cur == 30) ? drop_run : 0;
        while (in_step < ENV_STEP_CEN) begin
          @(posedge clk);
          if (cen_out) begin
            dif = snd_l - dly[dptr];
            dly[dptr] = snd_l;
            dptr = (dptr == HALF_PERIOD_CEN - 1) ? 0 : dptr + 1;
            adif = (dif < 0) ? -dif : dif;
            if (in_step >= ENV_STEP_CEN / 4 && in_step < 3 * ENV_STEP_CEN / 4) begin
              env_seen[cur] = env_seen[cur] + 1;
              env_sum[cur]  = env_sum[cur] + adif;
            end
            in_step = in_step + 1;
          end
        end
      end
      sound_o(8'h08, 8'h00);
    end
  endtask

  real rms15, rms12, rms08, rms04;

  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);

    // ---- CHK-1 ----
    measure_peak(50_000);
    if (vabsmax !== 0)
      fail("CHK-1 the board output is not 0 with nothing programmed");

    ssg_segment(8'h0F, rms15);
    ssg_segment(8'h0C, rms12);
    ssg_segment(8'h08, rms08);
    ssg_segment(8'h04, rms04);
    $display("  rms vol15=%0.2f vol12=%0.2f vol08=%0.2f vol04=%0.2f", rms15, rms12, rms08, rms04);
    if (rms04 < 1.0)
      fail("the volume-4 segment is silent: the steps would not be measured");

    // ---- CHK-2: the steps (SNDTEST-balance-2026-09-25.txt, xe10/sndtest.wav) ----
    if (rms04 >= 1.0) begin
      check_db("CHK-2 step 15->12", db(rms12, rms15),  -8.31);
      check_db("CHK-2 step 12->8",  db(rms08, rms12), -11.35);
      check_db("CHK-2 step 8->4",   db(rms04, rms08), -11.64);
      // ---- CHK-3: relative to volume 15 (-30.01 dBFS on the same recording) ----
      check_db("CHK-3 vol12 vs vol15", db(rms12, rms15),  -8.31);
      check_db("CHK-3 vol8 vs vol15",  db(rms08, rms15), -19.66);
      check_db("CHK-3 vol4 vs vol15",  db(rms04, rms15), -31.29);
    end

    // ---- CHK-4: the envelope staircase (XAUTO2-XE10-AUDENV-ssgsteps.txt E9S) ----
    envelope_segment();
    for (k = 0; k < 32; k = k + 1)
      if (env_seen[k] < ENV_STEP_CEN / 4)
        fail("CHK-4 an envelope step was not observed for its middle half");
    if (env_sum[31] / env_seen[31] < 100.0)
      fail("CHK-4 the envelope's L31 step is silent: no reference");
    else begin
      for (k = 30; k >= 2; k = k - 1) begin
        env_got = db(env_sum[k] / env_seen[k], env_sum[31] / env_seen[31]);
        $display("  CHK-4 L%0d: %0.2f dB (Xe10 %0.2f dB, band +/-%0.1f)", k, env_got, env_db[k],
                 (k <= 4) ? 1.0 : 0.5);
        if (env_got < env_db[k] - ((k <= 4) ? 1.0 : 0.5) || env_got > env_db[k] + ((k <= 4) ? 1.0 : 0.5))
          fail("CHK-4 an envelope level is outside the Xe10 capture's band");
      end
      for (k = 0; k < 2; k = k + 1) begin
        $display("  CHK-4 L%0d: peak-to-peak %0.2f (L31 %0.2f)", k, env_sum[k] / env_seen[k], env_sum[31] / env_seen[31]);
        if (env_sum[k] / env_seen[k] * 3162.0 > env_sum[31] / env_seen[31])
          fail("CHK-4 envelope level 0 or 1 is not below -70 dB re L31");
      end
    end

    if (errors == 0) begin
      $display("TB_PC9821_OPNA_SSG_LAW: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_SSG_LAW: FAIL (%0d errors)", errors);
  end

  initial begin
    #4_000_000_000;
    $fatal(1, "TB_PC9821_OPNA_SSG_LAW: TIMEOUT");
  end

endmodule
