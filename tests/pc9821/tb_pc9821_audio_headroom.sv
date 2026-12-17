// tb_pc9821_audio_headroom - two loud sources sum without clipping.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_AUDIO_HEADROOM: the -86 bus playing a 997 Hz sine at -3 dBFS (23197 peak, at the YM3016's 55 466.7 Hz on clk_sys 90 MHz) together with CD-DA playing a 1499 Hz sine at -3 dBFS (at 44 100 Hz from cdda's divider on CLK_AUDIO 24.576 MHz), both at 0 dB on both channels, with the Output level at -6 dB, come out of z486_mister.sv's audio wiring (sample_86_cdc, pc9821_audio_mix, pc9821_audio_out) unclipped: over 4096 output samples at 48 kHz no sample sits on either 16-bit rail, each tone comes out at half its drive (the step's 6 dB of headroom, -6.02 dB within 0.1 dB), and the residual of a least-squares fit of the two tones is at least 60 dB below the tones' combined power. The board sums the -86's DAC outputs and the CD line in analog, so the only saturation is the output word's; at Output level 0 dB the same pair reaches it. FAIL-FIRST: the mix that saturated the sum to 16 bits before the output filters (mix_dry) clipped this pair.
//
// ==== DUT ====
// sample_86_cdc + pc9821_audio_mix + pc9821_audio_out, wired as z486_mister.sv wires them.
//
// ==== CHECKS ====
// Rail hits, the two fitted tone levels against drive/2, and the fit residual.
//
// ==== VERDICT ====
// TB_PC9821_AUDIO_HEADROOM: PASS
`timescale 1ns/1ps
module tb_pc9821_audio_headroom;

  localparam real    F86      = 997.0;
  localparam real    FCD      = 1499.0;
  localparam real    AMP      = 23197.0;
  localparam real    F_OPNA   = 7987200.0 / 144.0;
  localparam real    TWO_PI   = 6.283185307179586;
  localparam integer SETTLE   = 512;
  localparam integer NFIT     = 4096;
  localparam real    T_CD     = 40.69 * 81920.0 / 147.0;

  reg clk_sys = 0;
  reg clk_audio = 0;
  always #5.5555 clk_sys = ~clk_sys;
  always #20.345 clk_audio = ~clk_audio;

  // ==== STIMULUS ====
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
      .out_level(2'd1),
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
  integer rails = 0;
  real    coef [0:4];

  task automatic fit_and_check;
    integer n, i, j, k;
    real f, e, res, p86, pcd, l86, lcd;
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
      res = 0.0;
      for (n = 0; n < NFIT; n = n + 1) begin
        e = y[n];
        for (j = 0; j < 5; j = j + 1) e = e - coef[j] * basis(j, tt[n]);
        res = res + e * e;
      end
      res = res / NFIT;
      p86 = (coef[0]*coef[0] + coef[1]*coef[1]) / 2.0;
      pcd = (coef[2]*coef[2] + coef[3]*coef[3]) / 2.0;
      l86 = 20.0 * $log10($sqrt(2.0 * p86) / AMP);
      lcd = 20.0 * $log10($sqrt(2.0 * pcd) / AMP);
      $display("TB_PC9821_AUDIO_HEADROOM: rail samples %0d, -86 tone %0.3f dB, CD tone %0.3f dB re drive, residual %0.2f dB below the tones",
               rails, l86, lcd, 10.0 * $log10((p86 + pcd) / res));
      if (rails != 0) begin
        $display("FAIL: %0d of %0d output samples sit on a 16-bit rail", rails, 2 * NFIT);
        errors = errors + 1;
      end
      if (l86 < -6.12 || l86 > -5.92) begin
        $display("FAIL: the -86 tone comes out at %0.3f dB, not -6.02 +-0.1 dB", l86);
        errors = errors + 1;
      end
      if (lcd < -6.12 || lcd > -5.92) begin
        $display("FAIL: the CD tone comes out at %0.3f dB, not -6.02 +-0.1 dB", lcd);
        errors = errors + 1;
      end
      if (10.0 * $log10((p86 + pcd) / res) < 60.0) begin
        $display("FAIL: the two-tone fit leaves a residual only %0.2f dB down", 10.0 * $log10((p86 + pcd) / res));
        errors = errors + 1;
      end
    end
  endtask

  integer pr = 0, got = 0;
  always @(posedge clk_audio) begin
    pr <= (pr == 511) ? 0 : pr + 1;
    if (pr == 256) begin
      if (got >= SETTLE && got < SETTLE + NFIT) begin
        y[got - SETTLE]  = $itor(out_l);
        tt[got - SETTLE] = $realtime;
        if (out_l == 16'sh7FFF || out_l == -16'sh8000) rails = rails + 1;
        if (out_r == 16'sh7FFF || out_r == -16'sh8000) rails = rails + 1;
      end
      got = got + 1;
      if (got == SETTLE + NFIT) begin
        fit_and_check;
        // ==== VERDICT ====
        if (errors != 0) $fatal(1, "TB_PC9821_AUDIO_HEADROOM: FAIL (%0d errors)", errors);
        $display("TB_PC9821_AUDIO_HEADROOM: PASS");
        $finish;
      end
    end
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_AUDIO_HEADROOM: watchdog expired");
  end
endmodule
