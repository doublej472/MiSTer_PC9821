// tb_pc9821_audio_out_level - the Audio page's Output level scales the whole output by its step.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_AUDIO_OUT_LEVEL: the -86 bus playing a 997 Hz sine and CD-DA playing a 1499 Hz sine, each at -9 dBFS (11585 peak) and at 0 dB on both channels, come out of z486_mister.sv's audio wiring (sample_86_cdc, pc9821_audio_mix with its out_level port on status[98:97], pc9821_audio_out) at the Output level's step: with status[98:97] at 0 (the value a card with no saved config passes) both tones come out at 0 dB re their drive, at 1 at -6.02 dB and at 2 and 3 at -12.04 dB (20*log10(2^-k), each within 0.1 dB, by a least-squares fit over 2048 output samples at 48 kHz once 512 samples have passed since the step changed), with a fitted DC within 0.25 LSB at each step (a step that keeps step 0's rounding preload leaves -0.5 LSB at -6 dB); no output sample in the whole run, the changes included, exceeds the 0 dB sum's peak (23170) by more than 8 LSB, so a step change adds no transient. FAIL-FIRST: the output stage at 2^-18 read both tones at -6.02 dB with status[98:97] at 0.
//
// ==== DUT ====
// sample_86_cdc + pc9821_audio_mix + pc9821_audio_out, wired as z486_mister.sv wires them.
//
// ==== CHECKS ====
// Each step's two fitted tone levels against 20*log10(2^-k) dB and its fitted DC, and every output sample against the 0 dB peak.
//
// ==== VERDICT ====
// TB_PC9821_AUDIO_OUT_LEVEL: PASS
`timescale 1ns/1ps
module tb_pc9821_audio_out_level;

  localparam real    F86      = 997.0;
  localparam real    FCD      = 1499.0;
  localparam real    AMP      = 11585.0;
  localparam real    F_OPNA   = 7987200.0 / 144.0;
  localparam real    TWO_PI   = 6.283185307179586;
  localparam integer SETTLE   = 512;
  localparam integer NFIT     = 2048;
  localparam real    T_CD     = 40.69 * 81920.0 / 147.0;

  reg clk_sys = 0;
  reg clk_audio = 0;
  always #5.5555 clk_sys = ~clk_sys;
  always #20.345 clk_audio = ~clk_audio;

  // ==== STIMULUS ====
  reg  [127:0] status = 128'd0;
  reg  [19:0] s86 = 0;
  reg  [15:0] cd = 0;
  real        t_next86 = 0.0;
  integer     k86 = 0;

  always @(posedge clk_sys) begin
    if ($realtime >= t_next86) begin
      s86      <= 20'($rtoi(AMP * $sin(TWO_PI * F86 * t_next86 * 1.0e-9) + 1000000.5) - 1000000);
      k86       = k86 + 1;
      t_next86  = k86 * 1.0e9 / F_OPNA;
    end
  end

  integer cd_cnt = 0, kcd = 0;
  always @(posedge clk_audio) begin
    cd_cnt = cd_cnt + 147;
    if (cd_cnt >= 81920) begin
      cd_cnt = cd_cnt - 81920;
      cd    <= 16'($rtoi(AMP * $sin(TWO_PI * FCD * kcd * T_CD * 1.0e-9) + 1000000.5) - 1000000);
      kcd    = kcd + 1;
    end
  end

  // ==== DUT ====
  wire [19:0] h86_l, h86_r;
  pc9821_sample_cdc #(.DATA_WIDTH(40)) sample_86_cdc (
      .clk_in(clk_sys), .clk_out(clk_audio), .data_in({s86, s86}), .data_out({h86_l, h86_r}));

  wire [19:0] mix_l, mix_r;
  wire        mix_valid;
  pc9821_audio_mix u_audio_mix (
      .clk_sys(clk_sys), .clk_audio(clk_audio),
      .out_level(status[98:97]),
      .snd86_level(5'd31), .beep_level(5'd31),
      .vol_cd_l(5'd31), .vol_cd_r(5'd31), .vol_mt32(5'd0),
      .vol_voice_l(5'd31), .vol_voice_r(5'd31), .vol_spk(2'd3), .vol_en_cd(2'b11),
      .sample_86_l(h86_l), .sample_86_r(h86_r),
      .cdda_l({{4{cd[15]}}, cd}), .cdda_r({{4{cd[15]}}, cd}),
      .mt32_in_l(20'd0), .mt32_in_r(20'd0),
      .beep_on(1'b0), .speaker(1'b0), .beep_vol(2'd2),
      .mix_dry_l(mix_l), .mix_dry_r(mix_r), .valid(mix_valid));

  wire signed [15:0] out_l, out_r;
  pc9821_audio_out u_audio_out (
      .clk(clk_audio), .valid(mix_valid), .in_l(mix_l), .in_r(mix_r), .out_l(out_l), .out_r(out_r));

  // ==== CHECKS ====
  real y  [0:NFIT-1];
  real tt [0:NFIT-1];
  real m  [0:4][0:5];
  real coef [0:4];

  function automatic real basis(input integer j, input real t);
    case (j)
      0: basis = $cos(TWO_PI * F86 * t * 1.0e-9);
      1: basis = $sin(TWO_PI * F86 * t * 1.0e-9);
      2: basis = $cos(TWO_PI * FCD * t * 1.0e-9);
      3: basis = $sin(TWO_PI * FCD * t * 1.0e-9);
      default: basis = 1.0;
    endcase
  endfunction

  integer errors = 0;
  integer peak = 0;
  integer step = 0;

  task automatic fit_and_check(input integer pos);
    integer n, i, j, k;
    real f, want, l86, lcd;
    begin
      for (i = 0; i < 5; i = i + 1) for (j = 0; j < 6; j = j + 1) m[i][j] = 0.0;
      for (n = 0; n < NFIT; n = n + 1)
        for (i = 0; i < 5; i = i + 1) begin
          for (j = 0; j < 5; j = j + 1) m[i][j] = m[i][j] + basis(i, tt[n]) * basis(j, tt[n]);
          m[i][5] = m[i][5] + basis(i, tt[n]) * y[n];
        end
      for (i = 0; i < 5; i = i + 1)
        for (k = i + 1; k < 5; k = k + 1) begin
          f = m[k][i] / m[i][i];
          for (j = i; j < 6; j = j + 1) m[k][j] = m[k][j] - f * m[i][j];
        end
      for (i = 4; i >= 0; i = i - 1) begin
        coef[i] = m[i][5];
        for (j = i + 1; j < 5; j = j + 1) coef[i] = coef[i] - m[i][j] * coef[j];
        coef[i] = coef[i] / m[i][i];
      end
      want = 20.0 * $log10(1.0 / (1 << ((pos > 2) ? 2 : pos)));
      l86 = 20.0 * $log10($sqrt(coef[0]*coef[0] + coef[1]*coef[1]) / AMP);
      lcd = 20.0 * $log10($sqrt(coef[2]*coef[2] + coef[3]*coef[3]) / AMP);
      $display("TB_PC9821_AUDIO_OUT_LEVEL: status[98:97] = %0d: -86 tone %0.3f dB, CD tone %0.3f dB re drive (want %0.3f), DC %0.3f LSB",
               pos, l86, lcd, want, coef[4]);
      if (coef[4] < -0.25 || coef[4] > 0.25) begin
        $display("FAIL: status[98:97] = %0d leaves a DC of %0.3f LSB, past 0.25", pos, coef[4]);
        errors = errors + 1;
      end
      if (l86 < want - 0.1 || l86 > want + 0.1 || lcd < want - 0.1 || lcd > want + 0.1) begin
        $display("FAIL: status[98:97] = %0d puts the tones at %0.3f / %0.3f dB, not %0.3f +-0.1 dB", pos, l86, lcd, want);
        errors = errors + 1;
      end
    end
  endtask

  integer pr = 0, got = 0;
  always @(posedge clk_audio) begin
    pr <= (pr == 511) ? 0 : pr + 1;
    if (pr == 256) begin
      if ((out_l < 0 ? -out_l : out_l) > peak) peak = out_l < 0 ? -out_l : out_l;
      if ((out_r < 0 ? -out_r : out_r) > peak) peak = out_r < 0 ? -out_r : out_r;
      if (got >= SETTLE && got < SETTLE + NFIT) begin
        y[got - SETTLE]  = $itor(out_l);
        tt[got - SETTLE] = $realtime;
      end
      got = got + 1;
      if (got == SETTLE + NFIT) begin
        fit_and_check(step);
        got = 0;
        step = step + 1;
        if (step == 4) begin
          $display("TB_PC9821_AUDIO_OUT_LEVEL: largest output sample %0d", peak);
          if (peak > 23170 + 8) begin
            $display("FAIL: an output sample reached %0d, past the 0 dB peak 23170 + 8", peak);
            errors = errors + 1;
          end
          // ==== VERDICT ====
          if (errors != 0) $fatal(1, "TB_PC9821_AUDIO_OUT_LEVEL: FAIL (%0d errors)", errors);
          $display("TB_PC9821_AUDIO_OUT_LEVEL: PASS");
          $finish;
        end
        status[98:97] <= 2'(step);
      end
    end
  end

  initial begin
    #800_000_000;
    $fatal(1, "TB_PC9821_AUDIO_OUT_LEVEL: watchdog expired");
  end
endmodule
