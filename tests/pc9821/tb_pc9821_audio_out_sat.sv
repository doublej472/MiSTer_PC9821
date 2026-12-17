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

  wire               b_done = dut.u_fir_b.done;
  wire signed [37:0] b_acc_l = dut.u_fir_b.acc_l, b_acc_r = dut.u_fir_b.acc_r;
  wire signed [19:0] b_l = dut.u_fir_b.out_l, b_r = dut.u_fir_b.out_r;
  wire               c_done = dut.u_fir_c.done;
  wire signed [37:0] c_acc_l = dut.u_fir_c.acc_l, c_acc_r = dut.u_fir_c.acc_r;
  wire signed [15:0] c_l = dut.u_fir_c.out_l, c_r = dut.u_fir_c.out_r;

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

  integer errors = 0, phase = 0, e1 = 0, e2 = 0;
  integer b_pos = 0, b_neg = 0, c_pos = 0, c_neg = 0, disc_b = 0, disc_c = 0;
  integer inband = 0, b_wide = 0;
  integer seen [-32769:-32767];
  integer seen_hi [32766:32768];
  reg     sign_on = 0;

  function automatic signed [15:0] sat16(input signed [37:0] a);
    reg signed [37:0] q;
    begin
      q = a >>> 17;
      if (q > 38'sd32767)       sat16 = 16'sh7FFF;
      else if (q < -38'sd32768) sat16 = 16'sh8000;
      else                      sat16 = q[15:0];
    end
  endfunction

  task automatic chk1c(input integer ch, input signed [37:0] a, input signed [15:0] y);
    reg signed [37:0] q;
    begin
      q = a >>> 17;
      if (q >= -38'sd32769 && q <= -38'sd32767) seen[q] = seen[q] + 1;
      if (q >=  38'sd32766 && q <=  38'sd32768) seen_hi[q] = seen_hi[q] + 1;
      if (y !== sat16(a)) begin
        errors = errors + 1;
        e1 = e1 + 1;
        if (errors <= 10)
          $display("FAIL CHK-1 phase %0d stage C ch %0d: acc %0d -> out %0d, saturation of the sum is %0d",
                   phase, ch, a, y, sat16(a));
      end
    end
  endtask

  task automatic chk1b(input integer ch, input signed [37:0] a, input signed [19:0] y);
    reg signed [37:0] q;
    begin
      q = a >>> 17;
      if (q > 38'sd524287 || q < -38'sd524288 || 38'(y) !== q) begin
        errors = errors + 1;
        e1 = e1 + 1;
        if (errors <= 10)
          $display("FAIL CHK-1 phase %0d stage B ch %0d: acc %0d -> word %0d, the sum is %0d",
                   phase, ch, a, y, q);
      end
      if (q > 38'sd65535 || q < -38'sd65536) b_wide = b_wide + 1;
    end
  endtask

  task automatic chk2(input [8*8-1:0] st, input signed [19:0] yl, input signed [19:0] yr);
    begin
      if (sign_on && inband >= SETTLE && (yl < 0 || yr > 0)) begin
        errors = errors + 1;
        e2 = e2 + 1;
        if (errors <= 10)
          $display("FAIL CHK-2 phase %0d %0s: input inside the band of one sign gave out %0d/%0d",
                   phase, st, yl, yr);
      end
    end
  endtask

  localparam signed [37:0] POSLIM = (38'sd32768 << 17) - 1;
  localparam signed [37:0] NEGLIM = -(38'sd32768 << 17);
  localparam signed [37:0] BLIM   = (38'sd65536 << 17) - 1;

  always @(posedge clk) begin
    if (b_done) begin
      chk1b(0, b_acc_l, b_l);
      chk1b(1, b_acc_r, b_r);
      chk2("B", b_l, b_r);
      if (b_acc_l > BLIM || b_acc_r > BLIM) begin b_pos = b_pos + 1; if (phase == 2) disc_b = disc_b + 1; end
      if (b_acc_l < -BLIM || b_acc_r < -BLIM) b_neg = b_neg + 1;
    end
    if (c_done) begin
      chk1c(0, c_acc_l, c_l);
      chk1c(1, c_acc_r, c_r);
      chk2("C", 20'(c_l), 20'(c_r));
      if (c_acc_l > POSLIM || c_acc_r > POSLIM) begin c_pos = c_pos + 1; if (phase == 2) disc_c = disc_c + 1; end
      if (c_acc_l < NEGLIM || c_acc_r < NEGLIM) c_neg = c_neg + 1;
    end
    chk2("AUDIO", 20'(out_l), 20'(out_r));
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

  integer x, sgn;
  initial begin
    for (x = -32769; x <= -32767; x = x + 1) seen[x] = 0;
    for (x = 32766; x <= 32768; x = x + 1) seen_hi[x] = 0;
    phase = 1;
    for (rep = 0; rep < 16; rep = rep + 1)
      for (k = 0; k < 1229; k = k + 1) strobe(rep[0] ? -20'sd98302 : 20'sd98302);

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

    phase = 3;
    for (rep = 0; rep < 16; rep = rep + 1)
      for (k = 0; k < 1229; k = k + 1) strobe(rep[0] ? 20'(FLOOR) : 20'(2*FS));
    for (k = 0; k < 2000; k = k + 1) strobe(20'(FLOOR));

    phase = 4;
    sign_on = 0;
    for (sgn = 0; sgn < 2; sgn = sgn + 1)
      for (x = 32758; x <= 32774; x = x + 1)
        for (k = 0; k < 800; k = k + 1) strobe(sgn ? 20'(-x) : 20'(x));
    for (x = -32769; x <= -32767; x = x + 1)
      if (seen[x] == 0) begin
        errors = errors + 1;
        $display("FAIL CHK-4 the DC sweep never put stage C's pre-clamp value on %0d", x);
      end
    for (x = 32766; x <= 32768; x = x + 1)
      if (seen_hi[x] == 0) begin
        errors = errors + 1;
        $display("FAIL CHK-4 the DC sweep never put stage C's pre-clamp value on %0d", x);
      end

    $display("beyond +-65535 at B: +%0d -%0d; C overflows +%0d -%0d; disc plateau B +%0d C +%0d; CHK-1 offences %0d, CHK-2 offences %0d",
             b_pos, b_neg, c_pos, c_neg, disc_b, disc_c, e1, e2);
    if (b_pos == 0 || b_neg == 0 || c_pos == 0 || c_neg == 0 || b_wide == 0) begin
      errors = errors + 1;
      $display("FAIL CHK-3 a direction was never reached: B past +-65535 or C past a rail");
    end
    if (disc_b == 0 || disc_c == 0) begin
      errors = errors + 1;
      $display("FAIL CHK-3 the disc plateau did not carry stage B past +65535 and overflow stage C");
    end
    if (errors == 0) begin
      $display("TB_PC9821_AUDIO_OUT_SAT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_AUDIO_OUT_SAT: FAIL (%0d errors)", errors);
  end

  initial begin
    #(10 * 10 * 400000);
    $fatal(1, "TB_PC9821_AUDIO_OUT_SAT: TIMEOUT");
  end
endmodule
