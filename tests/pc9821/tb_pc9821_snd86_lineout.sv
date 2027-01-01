// tb_pc9821_snd86_lineout - the PC-9801-86 line out's frequency response and the PCM's images.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_SND86_LINEOUT: the PC-9801-86 path as pc9821_system and z486_mister.sv wire it (pc9821_pcm86_dac, pc9821_snd86_analog with its join at 0 dB, sample_86_cdc, pc9821_audio_mix at Output level -6 dB, pc9821_audio_out) reproduces the Xe10's line out at the core's 48 kHz word: each tone's level, by a least-squares fit over 4096 output samples, against its reference row lands within 0.5 dB of the Xe10's XE10B /HF row (docs/probes/XAUD-XE10-decode.txt): the YM2608 FM output (a sine held at 7.9872 MHz / 144) at 5, 8, 10, 12, 14, 16, 18 and 20 kHz re 1 kHz -0.123, -0.387, -0.690, -1.139, -1.769, -2.610, -3.671, -4.957 dB; the SSG output (a sine held at 7.9872 MHz / 16) at 439.4 Hz to 20.8 kHz re 998.4 Hz -0.015, +0.010, -0.205, -0.466, -0.727, -1.169, -1.937, -3.292 dB; the 86-PCM at 44.1 kHz (pc9821_pcm86's sample clock, its phase handed to the DAC) at 2756, 11025, 13781, 16538, 17916 and 19294 Hz re 689 Hz -0.071, -1.338, -2.308, -3.772, -4.742, -5.895 dB; at 33.075 kHz (rate index 1) at 2067, 8268, 10335, 12402, 13436 and 14469 Hz re 517 Hz -0.04, -0.71, -1.16, -1.78, -2.18, -2.64 dB (docs/probes/XUNI-XE10-decode.txt HF1 P1); and at the rate indexes 4-7 (11025, 8268.75, 5512.5, 4134.375 Hz) a tone at fs/16 re the 44.1 kHz 689 Hz row within 0.5 dB of 0.000, -0.001, -0.007, -0.018 dB with every image k fs +- f0 below 20 kHz at least 80 dB below the tone (the Xe10's sit 88 to 118 dB below); and what the fit leaves over the 0-24 kHz band (images, aliases, noise) is at least 80 dB below a tone under 5 kHz and 60 dB below a higher one (the -86 bus's crossing to CLK_AUDIO samples it with a jitter that leaves about -68 dB at 20 kHz); the right channel, fed the negated signal throughout, reads the negated left within 48 LSB at every sample, so the two words cross to CLK_AUDIO together (words changed five clk_sys cycles apart leave up to 146). FAIL-FIRST: the PCM's hold at its sample rate and no output filter read FM 20 kHz -2.01 dB, SSG 20.8 kHz -0.12 dB, PCM 19.3 kHz -3.0 dB and the images 24 to 40 dB below the tone.
//
// ==== DUT ====
// pc9821_pcm86_dac + pc9821_snd86_analog (with its join) + sample_86_cdc + pc9821_audio_mix +
// pc9821_audio_out. The YM2608 side is a held sine on the join's YM2608 input, on pc9821_opna's
// clock enable (the FM word every 144 enables, the SSG's every 16); the PCM side is
// pc9821_pcm86's sample clock (its STEP constants on clk_sys 90 MHz) and DAC word, the word changing
// a few clocks after each sample tick as the block's drain does.
//
// ==== CHECKS ====
// Each row's fitted tone level against its reference row, and the low-rate rows' image levels.
//
// ==== VERDICT ====
// TB_PC9821_SND86_LINEOUT: PASS
`timescale 1ns/1ps
module tb_pc9821_snd86_lineout;

  localparam real    HALF_SYS = 5.556;
  localparam real    T_SYS    = 2.0 * HALF_SYS;
  localparam real    TWO_PI   = 6.283185307179586;
  localparam integer SETTLE   = 512;
  localparam integer NFIT     = 4096;
  localparam integer NROW     = 36;
  localparam integer MAXB     = 19;

  reg clk_sys = 0;
  reg clk_audio = 0;
  always #(HALF_SYS) clk_sys = ~clk_sys;
  always #20.345 clk_audio = ~clk_audio;

  // ==== ROWS ====
  // kind 0 FM, 1 SSG, 2 PCM; ref: the row index this row is read against; f: Hz (FM/SSG) or the
  // PCM's period divider (fs / f); idx: the PCM rate index; xe: the Xe10's dB.
  integer kind [0:NROW-1];
  integer refr [0:NROW-1];
  integer idx  [0:NROW-1];
  real    fr   [0:NROW-1];
  real    xe   [0:NROW-1];
  real    lev  [0:NROW-1];
  task automatic row(input integer i, input integer k, input integer r, input integer ix, input real f, input real x);
    begin kind[i] = k; refr[i] = r; idx[i] = ix; fr[i] = f; xe[i] = x; end
  endtask
  initial begin
    row(0, 0, 0, 0, 1000.4, 0.0);     row(1, 0, 0, 0, 5000.3, -0.123);  row(2, 0, 0, 0, 8003.1, -0.387);
    row(3, 0, 0, 0, 10000.5, -0.690); row(4, 0, 0, 0, 12004.7, -1.139); row(5, 0, 0, 0, 14005.5, -1.769);
    row(6, 0, 0, 0, 16006.2, -2.610); row(7, 0, 0, 0, 17996.9, -3.671); row(8, 0, 0, 0, 20001.0, -4.957);
    row(9, 1, 9, 0, 998.4, 0.0);      row(10, 1, 9, 0, 439.4, -0.015);  row(11, 1, 9, 0, 4992.0, 0.010);
    row(12, 1, 9, 0, 10400.0, -0.205); row(13, 1, 9, 0, 12480.0, -0.466); row(14, 1, 9, 0, 13866.7, -0.727);
    row(15, 1, 9, 0, 15600.0, -1.169); row(16, 1, 9, 0, 17828.6, -1.937); row(17, 1, 9, 0, 20800.0, -3.292);
    row(18, 2, 18, 0, 64.0, 0.0);     row(19, 2, 18, 0, 16.0, -0.071);  row(20, 2, 18, 0, 4.0, -1.338);
    row(21, 2, 18, 0, 3.2, -2.308);   row(22, 2, 18, 0, 256.0/96.0, -3.772); row(23, 2, 18, 0, 256.0/104.0, -4.742);
    row(24, 2, 18, 0, 256.0/112.0, -5.895);
    row(25, 2, 18, 4, 16.0, 0.000);   row(26, 2, 18, 5, 16.0, -0.001); row(27, 2, 18, 6, 16.0, -0.007);
    row(28, 2, 18, 7, 16.0, -0.018);
    row(29, 2, 29, 1, 64.0, 0.0);     row(30, 2, 29, 1, 16.0, -0.04);  row(31, 2, 29, 1, 4.0, -0.71);
    row(32, 2, 29, 1, 3.2, -1.16);    row(33, 2, 29, 1, 256.0/96.0, -1.78); row(34, 2, 29, 1, 256.0/104.0, -2.18);
    row(35, 2, 29, 1, 256.0/112.0, -2.64);
  end

  // ==== STIMULUS ====
  integer cur = 0;
  real    t0 = 0.0;
  reg signed [19:0] opna = 0;
  reg signed [15:0] pcm = 0;
  integer kk = 0;
  // pc9821_opna's clock enable: CEN_STEP = 2^32 * 7.9872 MHz / SYS_CLOCK_HZ; the FM holds each word
  // for 144 enables, the SSG for 16.
  localparam [63:0] CEN_STEP = (64'd4294967296 * 64'd7987200) / 64'd90000000;
  integer    cen_n = 0;

  // pc9821_pcm86: STEPk = 2^29 * 8 fs / SYS_CLOCK_HZ.
  function automatic [31:0] step_of(input integer ix);
    real fs8;
    begin
      case (ix)
        0: fs8 = 352800.0; 1: fs8 = 264600.0; 2: fs8 = 176400.0; 3: fs8 = 132300.0;
        4: fs8 = 88200.0;  5: fs8 = 66150.0;  6: fs8 = 44100.0;  default: fs8 = 33075.0;
      endcase
      step_of = 32'((64'd536_870_912 * 64'($rtoi(fs8))) / 64'd90_000_000);
    end
  endfunction
  reg  [31:0] phase = 0;
  reg  [31:0] step = 0;
  wire [32:0] phase_sum = {1'b0, phase} + {1'b0, step};
  integer     drain = -1;
  integer     n_pcm = 0;

  // pc9821_opna's clock enable (its CEN_STEP DDS on clk_sys).
  reg  [31:0] acen = 32'd0;
  wire [32:0] acen_sum = {1'b0, acen} + {1'b0, CEN_STEP[31:0]};
  always @(posedge clk_sys) acen <= acen_sum[31:0];
  // The YM2608 output moves on the edge after its clock enable, as pc9821_opna's does.
  always @(posedge clk_sys) begin
    step  <= step_of(idx[cur]);
    phase <= phase_sum[31:0];
    if (kind[cur] == 2) begin
      if (phase_sum[32]) drain = 4;
      if (drain == 0) begin
        pcm   <= 16'($rtoi(32767.0 * $sin(TWO_PI * n_pcm / fr[cur]) + 1000000.5) - 1000000);
        n_pcm = n_pcm + 1;
      end
      if (drain >= 0) drain = drain - 1;
      opna <= 0;
    end else begin
      pcm <= 0;
      if (acen_sum[32]) begin
        cen_n   = cen_n + 1;
        if (cen_n == ((kind[cur] == 0) ? 144 : 16)) begin
          cen_n = 0;
          opna <= 20'($rtoi(20000.0 * $sin(TWO_PI * fr[cur] * kk / ((kind[cur] == 0) ? 7987200.0 / 144.0 : 7987200.0 / 16.0)) + 1000000.5) - 1000000);
          kk    = kk + 1;
        end
      end
    end
  end

  // ==== DUT ====
  wire signed [17:0] prev_l, prev_r, curr_l, curr_r;
  pc9821_pcm86_dac u_dac (
      .clk(clk_sys), .pcm_in_l(pcm), .pcm_in_r(-pcm), .sub_phase(phase[31:29]),
      .prev_l(prev_l), .prev_r(prev_r), .curr_l(curr_l), .curr_r(curr_r));
  wire signed [19:0] s86_l, s86_r;
  wire signed [19:0] opna_n = -opna;
  pc9821_snd86_analog u_analog (
      .clk(clk_sys), .cen(acen_sum[32]), .pcm_a_l(prev_l), .pcm_a_r(prev_r), .pcm_b_l(curr_l), .pcm_b_r(curr_r), .pcm_phase(phase[28:17]),
      .opna_l(opna), .opna_r(opna_n), .opna_att(4'd0), .pcm_att(4'd0), .out_l(s86_l), .out_r(s86_r));

  wire [19:0] h86_l, h86_r;
  pc9821_sample_cdc #(.DATA_WIDTH(40)) sample_86_cdc (
      .clk_in(clk_sys), .clk_out(clk_audio), .data_in({s86_l, s86_r}), .data_out({h86_l, h86_r}));
  wire [19:0] mix_l, mix_r;
  wire        mix_valid;
  pc9821_audio_mix u_audio_mix (
      .clk_sys(clk_sys), .clk_audio(clk_audio),
      .out_level(2'd1),
      .snd86_level(5'd31), .beep_level(5'd31),
      .vol_cd_l(5'd0), .vol_cd_r(5'd0), .vol_mt32(5'd0),
      .vol_voice_l(5'd31), .vol_voice_r(5'd31), .vol_spk(2'd3), .vol_en_cd(2'b00),
      .sample_86_l(h86_l), .sample_86_r(h86_r),
      .cdda_l(20'd0), .cdda_r(20'd0), .mt32_in_l(20'd0), .mt32_in_r(20'd0),
      .beep_on(1'b0), .speaker(1'b0), .beep_vol(2'd2),
      .mix_dry_l(mix_l), .mix_dry_r(mix_r), .valid(mix_valid));
  wire signed [15:0] out_l, out_r;
  pc9821_audio_out u_audio_out (
      .clk(clk_audio), .valid(mix_valid), .in_l(mix_l), .in_r(mix_r), .out_l(out_l), .out_r(out_r));

  // ==== CHECKS ====
  real y  [0:NFIT-1];
  real tt [0:NFIT-1];
  real bf [0:MAXB-1];
  real m  [0:MAXB-1][0:MAXB];
  real cf [0:MAXB-1];
  integer nb;
  real f0_hz, fs_hz;
  integer errors = 0;

  real fq [0:MAXB-1];
  integer nf;
  task automatic freqs;
    integer k;
    begin
      fq[0] = f0_hz;
      nf = 1;
      if (kind[cur] == 2 && idx[cur] != 0)
        for (k = 1; k * fs_hz - f0_hz < 20000.0; k = k + 1) begin
          fq[nf] = k * fs_hz - f0_hz;
          nf = nf + 1;
          if (k * fs_hz + f0_hz < 20000.0) begin
            fq[nf] = k * fs_hz + f0_hz;
            nf = nf + 1;
          end
        end
    end
  endtask

  // Least squares over the tone, its images below 20 kHz and DC; returns each sinusoid's amplitude.
  real amp [0:MAXB-1];
  real resid;
  integer nimg;
  task automatic fit;
    integer n, i, j, k;
    real f;
    begin
      freqs;
      nimg = nf - 1;
      nb = 2 * nf + 1;
      for (i = 0; i < nb; i = i + 1) for (j = 0; j <= nb; j = j + 1) m[i][j] = 0.0;
      for (n = 0; n < NFIT; n = n + 1) begin
        for (i = 0; i < nb - 1; i = i + 1)
          bf[i] = (i % 2 != 0) ? $sin(TWO_PI * fq[i / 2] * tt[n] * 1.0e-9) : $cos(TWO_PI * fq[i / 2] * tt[n] * 1.0e-9);
        bf[nb - 1] = 1.0;
        for (i = 0; i < nb; i = i + 1) begin
          for (j = 0; j < nb; j = j + 1) m[i][j] = m[i][j] + bf[i] * bf[j];
          m[i][nb] = m[i][nb] + bf[i] * y[n];
        end
      end
      for (i = 0; i < nb; i = i + 1)
        for (k = i + 1; k < nb; k = k + 1) begin
          f = m[k][i] / m[i][i];
          for (j = i; j <= nb; j = j + 1) m[k][j] = m[k][j] - f * m[i][j];
        end
      for (i = nb - 1; i >= 0; i = i - 1) begin
        cf[i] = m[i][nb];
        for (j = i + 1; j < nb; j = j + 1) cf[i] = cf[i] - m[i][j] * cf[j];
        cf[i] = cf[i] / m[i][i];
      end
      for (i = 0; i < 1 + nimg; i = i + 1) amp[i] = $sqrt(cf[2*i] * cf[2*i] + cf[2*i+1] * cf[2*i+1]);
      resid = 0.0;
      for (n = 0; n < NFIT; n = n + 1) begin
        f = y[n] - cf[nb - 1];
        for (i = 0; i < nb - 1; i = i + 1)
          f = f - cf[i] * ((i % 2 != 0) ? $sin(TWO_PI * fq[i / 2] * tt[n] * 1.0e-9) : $cos(TWO_PI * fq[i / 2] * tt[n] * 1.0e-9));
        resid = resid + f * f;
      end
      resid = $sqrt(2.0 * resid / NFIT);
    end
  endtask

  task automatic judge;
    integer i;
    real d, im;
    begin
      lev[cur] = 20.0 * $log10(amp[0]);
      d = lev[cur] - lev[refr[cur]];
      $display("TB_PC9821_SND86_LINEOUT: row %0d kind %0d idx %0d f0 %0.1f Hz: %0.3f dB re row %0d, Xe10 %0.3f",
               cur, kind[cur], idx[cur], f0_hz, d, refr[cur], xe[cur]);
      if (d < xe[cur] - 0.5 || d > xe[cur] + 0.5) begin
        $display("FAIL: row %0d reads %0.3f dB, the Xe10 %0.3f +- 0.5", cur, d, xe[cur]);
        errors = errors + 1;
      end
      im = 20.0 * $log10(resid / amp[0]);
      $display("TB_PC9821_SND86_LINEOUT:   the rest of the band %0.1f dB re the tone", im);
      if (im > ((f0_hz < 5000.0) ? -80.0 : -60.0)) begin
        $display("FAIL: row %0d leaves the rest of the band only %0.1f dB below the tone", cur, -im);
        errors = errors + 1;
      end
      for (i = 1; i <= nimg; i = i + 1) begin
        im = 20.0 * $log10(amp[i] / amp[0] + 1.0e-12);
        $display("TB_PC9821_SND86_LINEOUT:   image %0.1f Hz %0.1f dB re the tone", fq[i], im);
        if (im > -80.0) begin
          $display("FAIL: row %0d's image at %0.1f Hz is only %0.1f dB below the tone", cur, fq[i], -im);
          errors = errors + 1;
        end
      end
    end
  endtask

  integer pr = 0, got = 0, smin = 0, smax = 0;
  always @(posedge clk_audio) begin
    pr <= (pr == 511) ? 0 : pr + 1;
    if (pr == 256) begin
      if (got >= SETTLE) begin
        y[got - SETTLE]  = $itor(out_l);
        if (got == SETTLE) begin smin = 99999; smax = -99999; end
        if (32'(out_l) + 32'(out_r) < smin) smin = 32'(out_l) + 32'(out_r);
        if (32'(out_l) + 32'(out_r) > smax) smax = 32'(out_l) + 32'(out_r);
        tt[got - SETTLE] = $realtime - t0;
      end
      got = got + 1;
      if (got == SETTLE + NFIT) begin
        if (kind[cur] == 2) begin
          fs_hz = step_of(idx[cur]) / 4294967296.0 / (T_SYS * 1.0e-9);
          f0_hz = fs_hz / fr[cur];
        end else begin
          fs_hz = 1.0;
          f0_hz = fr[cur] * (CEN_STEP / 4294967296.0 / (T_SYS * 1.0e-9)) / 7987200.0;
        end
        fit;
        judge;
        $display("TB_PC9821_SND86_LINEOUT:   left + right %0d..%0d", smin, smax);
        if (smin < -48 || smax > 48) begin
          $display("FAIL: row %0d: the right channel, fed the negated signal, departs from the negated left by up to %0d LSB", cur, (smax > -smin) ? smax : -smin);
          errors = errors + 1;
        end
        cur = cur + 1;
        got = 0;
        if (cur == NROW) begin
          // ==== VERDICT ====
          if (errors != 0) $fatal(1, "TB_PC9821_SND86_LINEOUT: FAIL (%0d errors)", errors);
          $display("TB_PC9821_SND86_LINEOUT: PASS");
          $finish;
        end
        t0 = $realtime; kk = 0; cen_n = 0; n_pcm = 0;
      end
    end
  end

  initial begin
    #4_000_000_000;
    $fatal(1, "TB_PC9821_SND86_LINEOUT: watchdog expired");
  end
endmodule
