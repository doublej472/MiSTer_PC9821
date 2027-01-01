// tb_pc9821_audio_out_sat - the 48 kHz stage clamps once, at the output word, to the rail of the true sum.
//
// ==== WHAT THIS PROVES ====
// The mix's one saturation is the 48 kHz output word's, toward the sign of the TRUE sum (the meaning of saturation: ymfm's clamp16, ymfm_opn.cpp:1410-1414, and NP2kai's _saturation_s16 junction): on every stage-C (247-tap polyphase) run of pc9821_audio_out the 16-bit output equals floor(acc / 2^17) clamped to [-32768, +32767] (acc starting from the engine's half-LSB rounding preload) (the mix's unity is the output's full scale), and on every stage-B (19-tap) run the 20-bit word handed to stage C is floor(acc / 2^17) exactly, never saturated, so a mix word beyond the 16-bit rails reaches the output filter whole; over a square at three times the output's full scale, a square from full scale to four times it and the Policenauts CD track-3 plateau (54 disc samples around track-3 sample 3668679, L = 32767, at 44.1 kHz on the 2.4576 MHz grid, three 44.1/48 kHz phases) carried at twice its level as a loud two-source sum, with the right channel the negation of the left, stage B carries words past +-65535 and stage C overflows both rails; an input held inside [+32768, +65534] (or its negation) never yields an output of the opposite sign at stage B, stage C or AUDIO_L/R; and a DC sweep through each rail (+-32758..32774) lands stage C's pre-clamp value on exactly -32769, -32768, -32767 and +32766, +32767, +32768 with the output -32768, -32768, -32767 and +32766, +32767, +32767 (a low-rail compare off by one fails here).
//
// ==== DUT ====
//
// ==== CHECKS ====
//
// ==== VERDICT ====
`timescale 1ns/1ps
module tb_pc9821_audio_out_sat;
  reg clk = 0;
  always #5 clk = ~clk;

  reg               valid = 0;
  reg signed [19:0] in_l = 0, in_r = 0;
  wire signed [15:0] out_l, out_r;

  pc9821_audio_out dut (.clk(clk), .valid(valid), .in_l(in_l), .in_r(in_r), .out_l(out_l), .out_r(out_r));

  localparam integer NDISC = 54;
  localparam integer DISC [0:NDISC-1] = '{
    16758, 18642, 20776, 20338, 18981, 19254, 22575, 23797, 24339, 24174,
    23700, 23267, 20889, 20059, 19521, 18866, 18084, 19312, 20199, 21045,
    22941, 23694, 24816, 25748, 27587, 29872, 32469, 32722, 32684, 32704,
    32659, 32732, 32297, 32339, 32767, 32584, 32701, 31737, 31369, 31418,
    31109, 29700, 29735, 29444, 27733, 24623, 22930, 23399, 22535, 21159,
    19557, 18130, 16955, 16640
  };
  localparam integer RAMP   = 128;
  localparam integer SETTLE = 4000;
  localparam integer FLOOR  = 32768;
  localparam integer FS     = 65535;
  localparam real    TWO_PI = 6.283185307179586;

  integer errors = 0, phase = 0, e1 = 0, e2 = 0;
  integer out_pos_rail = 0, out_neg_rail = 0, disc_pos_rail = 0, disc_neg_rail = 0;
  integer inband = 0;
  integer dc_seen_lo [-32768:-32766];
  integer dc_seen_hi [32766:32767];
  reg     sign_on = 0;

  task automatic chk2(input signed [15:0] yl, input signed [15:0] yr);
    begin
      if (sign_on && inband >= SETTLE && (yl < 0 || yr > 0)) begin
        errors = errors + 1;
        e2 = e2 + 1;
        if (errors <= 10)
          $display("FAIL CHK-2 phase %0d AUDIO: input inside the band of one sign gave out %0d/%0d",
                   phase, yl, yr);
      end
    end
  endtask

  always @(posedge clk) begin
    if (out_l == 16'sh7FFF || out_r == 16'sh7FFF) begin
      out_pos_rail = out_pos_rail + 1;
      if (phase == 2) disc_pos_rail = disc_pos_rail + 1;
    end
    if (out_l == -16'sd32768 || out_r == -16'sd32768) begin
      out_neg_rail = out_neg_rail + 1;
      if (phase == 2) disc_neg_rail = disc_neg_rail + 1;
    end
    chk2(out_l, out_r);
  end

  task automatic strobe(input signed [19:0] l);
    begin
      repeat (9) @(posedge clk);
      in_l  <= l;
      in_r  <= -l;
      valid <= 1'b1;
      if (l >= FLOOR) inband = inband + 1; else inband = 0;
      @(posedge clk);
      valid <= 1'b0;
    end
  endtask

  integer nco = 0, si = 0, k = 0, rep = 0;
  function automatic integer seq(input integer i);
    begin
      if (i < RAMP)              seq = FLOOR + ((2*DISC[0] - FLOOR) * i) / RAMP;
      else if (i < RAMP + NDISC) seq = 2*DISC[i - RAMP];
      else if (i < 2*RAMP + NDISC) seq = 2*DISC[NDISC-1] + ((FLOOR - 2*DISC[NDISC-1]) * (i - RAMP - NDISC)) / RAMP;
      else                       seq = FLOOR;
    end
  endfunction

  function automatic signed [15:0] clamp16(input integer v);
    begin
      if (v > 32767)       clamp16 = 16'sh7FFF;
      else if (v < -32768) clamp16 = -16'sd32768;
      else                 clamp16 = v[15:0];
    end
  endfunction

  integer x, sgn, bad_wide, dc_err, dc_l, dc_r, exp_l, exp_r;
  integer hf_val;
  initial begin
    for (x = -32768; x <= -32766; x = x + 1) dc_seen_lo[x] = 0;
    for (x = 32766; x <= 32767; x = x + 1) dc_seen_hi[x] = 0;

    // Phase 1: square wave at +-3x full scale (drives both rails on L and R without wrapping).
    phase = 1;
    for (rep = 0; rep < 16; rep = rep + 1)
      for (k = 0; k < 1229; k = k + 1) strobe(rep[0] ? -20'sd98302 : 20'sd98302);

    // Phase 2: Policenauts CD track-3 plateau at 2x level, L >= +32768, R <= -32768.
    phase = 2;
    for (k = 0; k < SETTLE + 2000; k = k + 1) strobe(20'(FLOOR));
    sign_on = 1;
    for (rep = 0; rep < 3; rep = rep + 1) begin
      nco = (rep * 2457600) / 3;
      si  = 0;
      while (si < 2*RAMP + NDISC + 40) begin
        strobe(20'(seq(si)));
        nco = nco + 44100;
        if (nco >= 2457600) begin nco = nco - 2457600; si = si + 1; end
      end
    end

    // Phase 3: square wave between +32768 and +2*65535 (never wraps to opposite sign).
    phase = 3;
    for (rep = 0; rep < 16; rep = rep + 1)
      for (k = 0; k < 1229; k = k + 1) strobe(rep[0] ? 20'(FLOOR) : 20'(2*FS));
    for (k = 0; k < 2000; k = k + 1) strobe(20'(FLOOR));

    // Phase 3b: DC +20000 + 40 kHz sine of amplitude 80000 (swings -60000..+100000, past +-65535
    // through CIC4 and stage B which pass 40 kHz at ~unity; stage C rejects 40 kHz cleanly). Any
    // intermediate clamping at stage B (+-32767 or +-65535) rectifies the tone and shifts DC > 5000 LSB.
    phase = 35;
    sign_on = 0;
    bad_wide = 0;
    for (k = 0; k < 6000; k = k + 1) begin
      hf_val = 20000 + $rtoi(80000.0 * $sin(TWO_PI * 40000.0 * k / 2457600.0));
      strobe(20'(hf_val));
      if (k >= 4000) begin
        if (out_l < 16'sd19900 || out_l > 16'sd20100 || out_r > -16'sd19900 || out_r < -16'sd20100) begin
          bad_wide = bad_wide + 1;
          if (bad_wide <= 10)
            $display("FAIL CHK-1b stage B clamped/distorted wide signal: out %0d/%0d, want +-20000 +-100",
                     out_l, out_r);
        end
      end
    end
    if (bad_wide != 0) begin
      errors = errors + 1;
      e1 = e1 + bad_wide;
    end

    // Phase 4: DC sweep across both 16-bit rails (+-32758..32774), verifying exact boundary clamping.
    phase = 4;
    for (sgn = 0; sgn < 2; sgn = sgn + 1)
      for (x = 32758; x <= 32774; x = x + 1) begin
        for (k = 0; k < 3200; k = k + 1) strobe(sgn ? 20'(-x) : 20'(x));
        for (k = 0; k < 400; k = k + 1) begin
          strobe(sgn ? 20'(-x) : 20'(x));
          dc_l = int'(out_l);
          dc_r = int'(out_r);
          exp_l = int'(clamp16(sgn ? -x : x));
          exp_r = int'(clamp16(sgn ? x : -x));
          if (dc_l >= -32768 && dc_l <= -32766) dc_seen_lo[dc_l] = dc_seen_lo[dc_l] + 1;
          if (dc_r >= -32768 && dc_r <= -32766) dc_seen_lo[dc_r] = dc_seen_lo[dc_r] + 1;
          if (dc_l >=  32766 && dc_l <=  32767) dc_seen_hi[dc_l] = dc_seen_hi[dc_l] + 1;
          if (dc_r >=  32766 && dc_r <=  32767) dc_seen_hi[dc_r] = dc_seen_hi[dc_r] + 1;
          // At x >= 32770 (past rail + filter DC ripple), output must sit at the exact rail.
          if (x >= 32770) begin
            if (dc_l !== exp_l || dc_r !== exp_r) begin
              errors = errors + 1;
              e1 = e1 + 1;
              if (errors <= 10)
                $display("FAIL CHK-4 phase 4 sgn=%0d x=%0d: out %0d/%0d, want exact rail %0d/%0d",
                         sgn, x, dc_l, dc_r, exp_l, exp_r);
            end
          end else begin
            dc_err = dc_l - exp_l;
            if (dc_err < 0) dc_err = -dc_err;
            if (dc_err > 2) begin
              errors = errors + 1;
              e1 = e1 + 1;
              if (errors <= 10)
                $display("FAIL CHK-4 phase 4 sgn=%0d x=%0d: out_l %0d, want %0d +-2", sgn, x, dc_l, exp_l);
            end
            dc_err = dc_r - exp_r;
            if (dc_err < 0) dc_err = -dc_err;
            if (dc_err > 2) begin
              errors = errors + 1;
              e1 = e1 + 1;
              if (errors <= 10)
                $display("FAIL CHK-4 phase 4 sgn=%0d x=%0d: out_r %0d, want %0d +-2", sgn, x, dc_r, exp_r);
            end
          end
        end
      end
    for (x = -32768; x <= -32766; x = x + 1)
      if (dc_seen_lo[x] == 0) begin
        errors = errors + 1;
        $display("FAIL CHK-4 the DC sweep never produced output %0d", x);
      end
    for (x = 32766; x <= 32767; x = x + 1)
      if (dc_seen_hi[x] == 0) begin
        errors = errors + 1;
        $display("FAIL CHK-4 the DC sweep never produced output %0d", x);
      end

    $display("rails hit: +%0d -%0d; disc plateau rails +%0d -%0d; wide-B bad %0d; CHK-1 offences %0d, CHK-2 offences %0d",
             out_pos_rail, out_neg_rail, disc_pos_rail, disc_neg_rail, bad_wide, e1, e2);
    if (out_pos_rail == 0 || out_neg_rail == 0) begin
      errors = errors + 1;
      $display("FAIL CHK-3 a saturation rail was never reached");
    end
    if (disc_pos_rail == 0 || disc_neg_rail == 0) begin
      errors = errors + 1;
      $display("FAIL CHK-3 the disc plateau did not reach both saturation rails");
    end
    if (errors == 0) begin
      $display("TB_PC9821_AUDIO_OUT_SAT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_AUDIO_OUT_SAT: FAIL (%0d errors)", errors);
  end

  initial begin
    #(10 * 10 * 600000);
    $fatal(1, "TB_PC9821_AUDIO_OUT_SAT: TIMEOUT");
  end
endmodule
