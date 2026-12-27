// tb_pc9821_audio_snr - a 10 kHz tone keeps its source's timing through the mix.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_AUDIO_SNR: a 9973 Hz sine at 29000 peak, sampled at the YM3016's 55 466.7 Hz (7.9872 MHz/144, each new value on the next clk_sys edge at 90 MHz) and held between samples as the DAC holds it on the -86 bus, comes out of z486_mister.sv's audio wiring (sample_86_cdc, pc9821_audio_mix at 0 dB, pc9821_audio_out) at 48 kHz with an SNR of at least 58 dB: the residual of a least-squares fit of a sine at the tone's frequency over 4096 output samples, against the tone's power. A source whose held steps are moved to the CLK_AUDIO grid (40.69 ns, a uniform timing error of 11.7 ns RMS) is bounded at 20*log10(1/(2*pi*f*11.7 ns)) = 62.6 dB at this frequency; a mixer that reads the held source once per ten CLK_AUDIO cycles (the 2.4576 MHz slot, 117 ns RMS) is bounded at 42.6 dB, and the crossing that re-samples the -86 bus at its own handshake loop adds its loop phase to that. CD-DA and the MT32-Pi reach the mix through pc9821_audio_interp, one word per frame at its slot's phase; their SNR at this tone is tb_pc9821_audio_interp's. FAIL-FIRST: the mixer that took each source on its 2.4576 MHz slot read 44 dB.
//
// ==== DUT ====
// sample_86_cdc + pc9821_audio_mix + pc9821_audio_out, wired as z486_mister.sv wires them.
//
// ==== CHECKS ====
// The fitted SNR of the -86 channel against 58 dB.
//
// ==== VERDICT ====
// TB_PC9821_AUDIO_SNR: PASS
`timescale 1ns/1ps
module tb_pc9821_audio_snr;

  localparam real    F_TONE   = 9973.0;
  localparam real    AMP      = 29000.0;
  localparam real    F_OPNA   = 7987200.0 / 144.0;
  localparam real    TWO_PI   = 6.283185307179586;
  localparam integer SETTLE   = 1024;
  localparam integer NFIT     = 4096;
  localparam real    SNR_MIN  = 58.0;

  reg clk_sys = 0;
  reg clk_audio = 0;
  always #5.5555 clk_sys = ~clk_sys;
  always #20.345 clk_audio = ~clk_audio;

  // ==== STIMULUS ====
  reg  [19:0] s86_l = 0;
  real        t_next86 = 0.0;
  integer     k86 = 0;

  always @(posedge clk_sys) begin
    if ($realtime >= t_next86) begin
      s86_l    <= 20'($rtoi(AMP * $sin(TWO_PI * F_TONE * t_next86 * 1.0e-9) + 1000000.5) - 1000000);
      k86       = k86 + 1;
      t_next86  = k86 * 1.0e9 / F_OPNA;
    end
  end

  // ==== DUT ====
  wire [19:0] h86_l, h86_r;
  pc9821_sample_cdc #(.DATA_WIDTH(40)) sample_86_cdc (
      .clk_in(clk_sys), .clk_out(clk_audio), .data_in({s86_l, 20'd0}), .data_out({h86_l, h86_r}));

  wire [19:0] mix_l, mix_r;
  wire        mix_valid;
  pc9821_audio_mix u_audio_mix (
      .clk_sys(clk_sys), .clk_audio(clk_audio),
      .out_level(2'd0),
      .snd86_level(5'd31), .beep_level(5'd31),
      .vol_cd_l(5'd31), .vol_cd_r(5'd31), .vol_mt32(5'd0),
      .vol_voice_l(5'd31), .vol_voice_r(5'd31), .vol_spk(2'd3), .vol_en_cd(2'b11),
      .sample_86_l(h86_l), .sample_86_r(h86_r),
      .cdda_l(20'd0), .cdda_r(20'd0),
      .mt32_in_l(20'd0), .mt32_in_r(20'd0),
      .beep_on(1'b0), .speaker(1'b0), .beep_vol(2'd2),
      .mix_dry_l(mix_l), .mix_dry_r(mix_r), .valid(mix_valid));

  wire signed [15:0] out_l, out_r;
  pc9821_audio_out u_audio_out (
      .clk(clk_audio), .valid(mix_valid), .in_l(mix_l), .in_r(mix_r), .out_l(out_l), .out_r(out_r));

  // ==== CHECKS ====
  real yl [0:NFIT-1];
  real tt [0:NFIT-1];

  function automatic real snr_db(input integer ch);
    real s11, s12, s13, s22, s23, s33, b1, b2, b3, c, s, y, det, a, b, d, e, res, pw;
    integer n;
    begin
      s11 = 0; s12 = 0; s13 = 0; s22 = 0; s23 = 0; s33 = 0; b1 = 0; b2 = 0; b3 = 0;
      for (n = 0; n < NFIT; n = n + 1) begin
        c = $cos(TWO_PI * F_TONE * tt[n] * 1.0e-9);
        s = $sin(TWO_PI * F_TONE * tt[n] * 1.0e-9);
        y = yl[n];
        s11 = s11 + c*c; s12 = s12 + c*s; s13 = s13 + c;
        s22 = s22 + s*s; s23 = s23 + s;   s33 = s33 + 1.0;
        b1 = b1 + c*y;   b2 = b2 + s*y;   b3 = b3 + y;
      end
      det = s11*(s22*s33 - s23*s23) - s12*(s12*s33 - s23*s13) + s13*(s12*s23 - s22*s13);
      a = (b1*(s22*s33 - s23*s23) - s12*(b2*s33 - s23*b3) + s13*(b2*s23 - s22*b3)) / det;
      b = (s11*(b2*s33 - s23*b3) - b1*(s12*s33 - s23*s13) + s13*(s12*b3 - b2*s13)) / det;
      d = (s11*(s22*b3 - b2*s23) - s12*(s12*b3 - b2*s13) + b1*(s12*s23 - s22*s13)) / det;
      res = 0;
      for (n = 0; n < NFIT; n = n + 1) begin
        y = yl[n];
        e = y - a * $cos(TWO_PI * F_TONE * tt[n] * 1.0e-9) - b * $sin(TWO_PI * F_TONE * tt[n] * 1.0e-9) - d;
        res = res + e*e;
      end
      pw = (a*a + b*b) / 2.0;
      $display("TB_PC9821_AUDIO_SNR: %s tone %0.1f peak, residual %0.3f RMS, SNR %0.2f dB",
               "L (-86 bus)", $sqrt(a*a + b*b), $sqrt(res / NFIT),
               10.0 * $log10(pw / (res / NFIT)));
      snr_db = 10.0 * $log10(pw / (res / NFIT));
    end
  endfunction

  integer errors = 0;
  integer pr = 0, got = 0;
  real    snr_l;
  always @(posedge clk_audio) begin
    pr <= (pr == 511) ? 0 : pr + 1;
    if (pr == 256) begin
      if (got >= SETTLE && got < SETTLE + NFIT) begin
        yl[got - SETTLE] = $itor(out_l);
        tt[got - SETTLE] = $realtime;
      end
      got = got + 1;
      if (got == SETTLE + NFIT) begin
        snr_l = snr_db(0);
        // negated, so that a silent channel's NaN fails
        if (!(snr_l >= SNR_MIN)) begin
          $display("FAIL: the -86 bus's 9973 Hz tone reads %0.2f dB SNR, below %0.1f dB", snr_l, SNR_MIN);
          errors = errors + 1;
        end
        // ==== VERDICT ====
        if (errors != 0) $fatal(1, "TB_PC9821_AUDIO_SNR: FAIL (%0d errors)", errors);
        $display("TB_PC9821_AUDIO_SNR: PASS");
        $finish;
      end
    end
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_AUDIO_SNR: watchdog expired");
  end
endmodule
