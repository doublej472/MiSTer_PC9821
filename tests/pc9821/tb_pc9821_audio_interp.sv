// tb_pc9821_audio_interp - CD-DA and MT32-Pi reach the mix as a flat DAC reconstructs them.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_AUDIO_INTERP: CD-DA through the real cdda (fed on clk_sys 90 MHz, its 147/81920 divider on CLK_AUDIO 24.576 MHz) and an MT32-Pi's I2S at 48 kHz + 37 ppm (64 BCLKs a frame, asynchronous to CLK_AUDIO) through the real pc9821_mt32pi_link (the framework's sys/mt32pi.sv inside), both through pc9821_audio_interp, pc9821_audio_mix at 0 dB (Output level -6 dB, so the two sources' sum stays below the output word's rails) and pc9821_audio_out, wired as z486_mister.sv wires them, are reconstructed as a flat DAC would: the gain of each of the four interpolator outputs at 997, 4999, 9973, 14999, 15013, 19001 and 19997 Hz (a least-squares fit of the tone and its first images over 65536 frames) is within 0.01 dB of the design's ideal response C(f) * sinc^2(f/fs) - C the 15-tap symmetric least-squares inverse of sinc^2(f/44.1 kHz) over 0..20 kHz with unity DC gain, derived here from that definition - and within -0.10..+0.05 dB of flat; and at the 48 kHz output a 9973 Hz tone at 29000 peak reads at least 80 dB SNR (the residual of a sine fit over 4096 samples against the tone) on both sources, and for a 19997 Hz tone no image or alias of the source rate (k*fs +- f folded through the 2.4576 MHz frame and the 48 kHz output into 20 Hz..20 kHz) is above -80 dBc. FAIL-FIRST: the zero-order hold (each source's word held until its next one) read -3.17 dB at 19997 Hz on CD, 62 dB SNR at 10 kHz and images at -68 dBc (CD) and -76 dBc (MT32).
//
// ==== DUT ====
// cdda + pc9821_mt32pi_link + pc9821_audio_interp + pc9821_audio_mix + pc9821_audio_out.
//
// ==== CHECKS ====
// Phase 1: the interpolator outputs' gains against the ideal response and against flat.
// Phase 2: the 48 kHz output's SNR at 10 kHz and worst image for a 20 kHz tone, CD then MT32.
//
// ==== VERDICT ====
// TB_PC9821_AUDIO_INTERP: PASS
`timescale 1ns/1ps
module tb_pc9821_audio_interp;

  localparam real    TWO_PI  = 6.283185307179586;
  localparam real    PI      = 3.141592653589793;
  localparam real    T_AUD   = 40.69;
  localparam real    FS_CD   = 147.0 / 81920.0 / (T_AUD * 1.0e-9);
  localparam real    FS_MT   = 48000.0 * (1.0 + 37.0e-6);
  localparam real    AMP     = 29000.0;
  localparam integer N1      = 65536;
  localparam integer N2      = 4096;

  reg clk_sys = 0;
  reg clk_audio = 0;
  always #5.5555 clk_sys = ~clk_sys;
  always #20.345 clk_audio = ~clk_audio;

  // ==== STIMULUS ====
  // Tone of each channel in cycles per source sample; 0 = silence.
  real r_cdl = 0.0, r_cdr = 0.0, r_mtl = 0.0, r_mtr = 0.0;
  function automatic [15:0] tone(input real r, input integer n);
    tone = (r == 0.0) ? 16'd0 : 16'($rtoi(AMP * $sin(TWO_PI * r * n) + 1000000.5) - 1000000);
  endfunction

  // CD: one ring word {R, L} whenever cdda asks for a sector's room, one write every 8 clk_sys.
  wire        cd_req, cd_req4, cd_played;
  reg         cd_wr = 0;
  reg         cd_flush = 0;
  reg  [31:0] cd_data = 0;
  integer     cd_n = 0, cd_ph = 0;
  always @(posedge clk_sys) begin
    cd_ph <= (cd_ph == 7) ? 0 : cd_ph + 1;
    if (cd_ph == 0 && cd_req) begin
      cd_data <= {tone(r_cdr, cd_n), tone(r_cdl, cd_n)};
      cd_n    <= cd_n + 1;
      cd_wr   <= 1'b1;
    end else if (cd_ph == 4) cd_wr <= 1'b0;
  end

  // MT32-Pi I2S on the straight cable (WS pin 5, data pin 2, BCLK pin 6): 32-bit slots, the
  // sample in the top 16 bits MSB first, WS changing with the slot's last bit, WS low = left.
  reg  bclk = 0, ws = 0, sdat = 0;
  reg  mt_run = 1;
  wire [6:0] user_in = {bclk, ws, 1'b1, 1'b1, sdat, 1'b1, 1'b1};
  real    t_half;
  real    t_ev = 1000.0;
  integer mt_m = 0;
  initial begin : i2s
    reg [15:0] wl, wr_;
    integer slot, b;
    t_half = 1.0e9 / (FS_MT * 128.0);
    forever begin
      wl = mt_run ? tone(r_mtl, mt_m) : 16'd0;
      wr_ = mt_run ? tone(r_mtr, mt_m) : 16'd0;
      for (slot = 0; slot < 2; slot = slot + 1)
        for (b = 31; b >= 0; b = b - 1) begin
          #(t_ev - $realtime);
          bclk = 0;
          sdat = (b >= 16) ? ((slot == 0) ? wl[b - 16] : wr_[b - 16]) : 1'b0;
          ws   = (b == 0) ? (slot == 0) : (slot == 1);
          t_ev = t_ev + t_half;
          #(t_ev - $realtime);
          bclk = 1;
          t_ev = t_ev + t_half;
        end
      mt_m = mt_m + 1;
    end
  end

  // ==== DUT ====
  wire [15:0] cdda_l, cdda_r, div_cnt;
  wire        cdda_ce, div_tog;
  cdda #(24576000) u_cdda (
      .CLK(clk_sys), .CDDA_REQ(cd_req), .CDDA_REQ4(cd_req4), .CDDA_PLAYED(cd_played),
      .CDDA_FLUSH(cd_flush), .CDDA_WR(cd_wr), .CDDA_DATA(cd_data),
      .VOLUME_L(4'b1111), .VOLUME_R(4'b1111),
      .CLK_AUDIO(clk_audio), .AUDIO_CE(cdda_ce), .AUDIO_L(cdda_l), .AUDIO_R(cdda_r),
      .DIV_TOG(div_tog), .DIV_CNT(div_cnt));

  wire [15:0] mt32_l, mt32_r;
  wire        mt32_stb;
  wire  [4:0] mt32_vol;
  pc9821_mt32pi_link #(.SYS_CLOCK_HZ(90_000_000)) u_link (
      .clk_sys(clk_sys), .clk_audio(clk_audio), .clk_vid(clk_sys), .vid_ce(1'b0),
      .vid_vs(1'b0), .vid_de(1'b0), .rgb_in(24'd0), .rgb_out(), .osd_info(2'd0),
      .info_req(), .info(), .reset(1'b0), .osd_off(1'b0), .osd_fluidsynth(1'b0),
      .osd_rom(2'd0), .osd_soundfont(3'd0), .mpu_tx(1'b1), .uart_midi(1'b0),
      .level_code(5'd31), .user_in(user_in), .user_out(), .use_pi(), .mpu_present(),
      .uart_tx(), .present(), .vol_code(mt32_vol), .pi_l(mt32_l), .pi_r(mt32_r),
      .pi_stb(mt32_stb));

  wire signed [17:0] cd_y_l, cd_y_r, mt32_y_l, mt32_y_r;
  pc9821_audio_interp #(.CLK_AUDIO_RATE(24_576_000)) u_interp (
      .clk(clk_audio), .cd_ce(cdda_ce), .cd_tog(div_tog), .cd_cnt(div_cnt),
      .cd_l(cdda_l), .cd_r(cdda_r), .mt_stb(mt32_stb), .mt_l(mt32_l), .mt_r(mt32_r),
      .y_cd_l(cd_y_l), .y_cd_r(cd_y_r), .y_mt_l(mt32_y_l), .y_mt_r(mt32_y_r));

  wire [19:0] mix_l, mix_r;
  wire        mix_valid;
  pc9821_audio_mix u_audio_mix (
      .clk_sys(clk_sys), .clk_audio(clk_audio),
      .out_level(2'd1),
      .snd86_level(5'd31), .beep_level(5'd31),
      .vol_cd_l(5'd31), .vol_cd_r(5'd31), .vol_mt32(5'd31),
      .vol_voice_l(5'd31), .vol_voice_r(5'd31), .vol_spk(2'd3), .vol_en_cd(2'b11),
      .sample_86_l(20'd0), .sample_86_r(20'd0),
      .cdda_l({{2{cd_y_l[17]}}, cd_y_l}), .cdda_r({{2{cd_y_r[17]}}, cd_y_r}),
      .mt32_in_l({{2{mt32_y_l[17]}}, mt32_y_l}), .mt32_in_r({{2{mt32_y_r[17]}}, mt32_y_r}),
      .beep_on(1'b0), .speaker(1'b0), .beep_vol(2'd2),
      .mix_dry_l(mix_l), .mix_dry_r(mix_r), .valid(mix_valid));

  wire signed [15:0] out_l, out_r;
  pc9821_audio_out u_audio_out (
      .clk(clk_audio), .valid(mix_valid), .in_l(mix_l), .in_r(mix_r), .out_l(out_l), .out_r(out_r));

  // ==== CHECKS ====
  integer errors = 0;

  // The design: c[1..7] minimise sum_i (C(f_i) sinc^2(f_i/fs) - 1)^2 over f_i = 20000 i/799,
  // i = 0..799, at fs = 44100 with c[0] = 1 - 2 sum c[k] (the normal equations, solved here).
  real cf [0:7];
  function automatic real sinc(input real x);
    sinc = (x == 0.0) ? 1.0 : $sin(PI * x) / (PI * x);
  endfunction
  task automatic derive_taps;
    real m [0:6][0:7];
    real a [0:6];
    real f, t, p, s;
    integer i, j, kk, r;
    for (j = 0; j < 7; j = j + 1) for (kk = 0; kk < 8; kk = kk + 1) m[j][kk] = 0.0;
    for (i = 0; i < 800; i = i + 1) begin
      f = 20000.0 * i / 799.0;
      t = 1.0 / (sinc(f / 44100.0) * sinc(f / 44100.0)) - 1.0;
      for (j = 0; j < 7; j = j + 1) a[j] = 2.0 * $cos(TWO_PI * f * (j + 1) / 44100.0) - 2.0;
      for (j = 0; j < 7; j = j + 1) begin
        for (kk = 0; kk < 7; kk = kk + 1) m[j][kk] = m[j][kk] + a[j] * a[kk];
        m[j][7] = m[j][7] + a[j] * t;
      end
    end
    for (j = 0; j < 7; j = j + 1) begin
      for (r = j + 1; r < 7; r = r + 1) begin
        p = m[r][j] / m[j][j];
        for (kk = j; kk < 8; kk = kk + 1) m[r][kk] = m[r][kk] - p * m[j][kk];
      end
    end
    for (j = 6; j >= 0; j = j - 1) begin
      s = m[j][7];
      for (kk = j + 1; kk < 7; kk = kk + 1) s = s - m[j][kk] * cf[kk + 1];
      cf[j + 1] = s / m[j][j];
    end
    s = 0.0;
    for (j = 1; j < 8; j = j + 1) s = s + cf[j];
    cf[0] = 1.0 - 2.0 * s;
    $display("TB_PC9821_AUDIO_INTERP: design taps (x65536) %0.1f %0.1f %0.1f %0.1f %0.1f %0.1f %0.1f %0.1f",
             cf[0] * 65536.0, cf[1] * 65536.0, cf[2] * 65536.0, cf[3] * 65536.0,
             cf[4] * 65536.0, cf[5] * 65536.0, cf[6] * 65536.0, cf[7] * 65536.0);
  endtask

  function automatic real ideal_db(input real f, input real fs);
    real c;
    integer kk;
    begin
      c = cf[0];
      for (kk = 1; kk < 8; kk = kk + 1) c = c + 2.0 * cf[kk] * $cos(TWO_PI * f * kk / fs);
      ideal_db = 20.0 * $log10(c * sinc(f / fs) * sinc(f / fs));
    end
  endfunction

  // Least squares on [1, cos/sin(w_j t)] for up to three frequencies, from accumulated sums.
  localparam integer NP = 7;
  real ata [0:3][0:NP-1][0:NP-1];
  real aty [0:3][0:NP-1];
  real fw  [0:3][0:2];
  task automatic ls_clear(input integer ch);
    integer j, kk;
    for (j = 0; j < NP; j = j + 1) begin
      aty[ch][j] = 0.0;
      for (kk = 0; kk < NP; kk = kk + 1) ata[ch][j][kk] = 0.0;
    end
  endtask
  task automatic ls_add(input integer ch, input real t, input real y);
    real b [0:NP-1];
    integer j, kk;
    b[0] = 1.0;
    for (j = 0; j < 3; j = j + 1) begin
      b[1 + 2 * j] = $cos(TWO_PI * fw[ch][j] * t);
      b[2 + 2 * j] = $sin(TWO_PI * fw[ch][j] * t);
    end
    for (j = 0; j < NP; j = j + 1) begin
      aty[ch][j] = aty[ch][j] + b[j] * y;
      for (kk = j; kk < NP; kk = kk + 1) ata[ch][j][kk] = ata[ch][j][kk] + b[j] * b[kk];
    end
  endtask
  function automatic real ls_amp(input integer ch);
    real m [0:NP-1][0:NP];
    real x [0:NP-1];
    real p, s;
    integer j, kk, r;
    begin
      for (j = 0; j < NP; j = j + 1) begin
        for (kk = 0; kk < NP; kk = kk + 1) m[j][kk] = (kk >= j) ? ata[ch][j][kk] : ata[ch][kk][j];
        m[j][NP] = aty[ch][j];
      end
      for (j = 0; j < NP; j = j + 1)
        for (r = j + 1; r < NP; r = r + 1) begin
          p = m[r][j] / m[j][j];
          for (kk = j; kk <= NP; kk = kk + 1) m[r][kk] = m[r][kk] - p * m[j][kk];
        end
      for (j = NP - 1; j >= 0; j = j - 1) begin
        s = m[j][NP];
        for (kk = j + 1; kk < NP; kk = kk + 1) s = s - m[j][kk] * x[kk];
        x[j] = s / m[j][j];
      end
      ls_amp = $sqrt(x[1] * x[1] + x[2] * x[2]);
    end
  endfunction

  // Phase 1: four interpolator outputs, one sample per mixer frame.
  integer fr = 0;
  integer p1_on = 0, p1_n = 0;
  always @(posedge clk_audio) begin
    fr <= (fr == 9) ? 0 : fr + 1;
    if (p1_on != 0 && fr == 0) begin
      ls_add(0, $realtime * 1.0e-9, $itor(cd_y_l));
      ls_add(1, $realtime * 1.0e-9, $itor(cd_y_r));
      ls_add(2, $realtime * 1.0e-9, $itor(mt32_y_l));
      ls_add(3, $realtime * 1.0e-9, $itor(mt32_y_r));
      p1_n = p1_n + 1;
    end
  end

  // A new tone: the ring's 139 ms of the old one is flushed, so the drive's next words are the new tone.
  task automatic retone(input real a, input real b, input real c, input real d);
    @(posedge clk_sys);
    cd_flush <= 1'b1;
    r_cdl = a; r_cdr = b; r_mtl = c; r_mtr = d;
    @(posedge clk_sys);
    cd_flush <= 1'b0;
  endtask

  task automatic p1_round(input real f0, input real f1, input real f2, input real f3);
    real fq [0:3];
    real fs, g, id;
    integer ch;
    fq[0] = f0; fq[1] = f1; fq[2] = f2; fq[3] = f3;
    retone(f0 / FS_CD, f1 / FS_CD, f2 / FS_MT, f3 / FS_MT);
    for (ch = 0; ch < 4; ch = ch + 1) begin
      fs = (ch < 2) ? FS_CD : FS_MT;
      fw[ch][0] = fq[ch]; fw[ch][1] = fs - fq[ch]; fw[ch][2] = fs + fq[ch];
      ls_clear(ch);
    end
    #5_000_000;                        // the ring refills, the FIR history fills
    p1_n = 0; p1_on = 1;
    wait (p1_n == N1);
    p1_on = 0;
    for (ch = 0; ch < 4; ch = ch + 1) begin
      fs = (ch < 2) ? FS_CD : FS_MT;
      g  = 20.0 * $log10(ls_amp(ch) / AMP);
      id = ideal_db(fq[ch], fs);
      $display("TB_PC9821_AUDIO_INTERP: %s %7.1f Hz: gain %0.4f dB, ideal %0.4f dB",
               (ch == 0) ? "CD L" : (ch == 1) ? "CD R" : (ch == 2) ? "MT L" : "MT R", fq[ch], g, id);
      if (g - id > 0.01 || id - g > 0.01) begin
        $display("FAIL: %0.1f Hz on channel %0d reads %0.4f dB, the design's response is %0.4f dB", fq[ch], ch, g, id);
        errors = errors + 1;
      end
      if (g > 0.05 || g < -0.10) begin
        $display("FAIL: %0.1f Hz on channel %0d reads %0.4f dB, outside -0.10..+0.05 dB of flat", fq[ch], ch, g);
        errors = errors + 1;
      end
    end
  endtask

  // Phase 2: the 48 kHz output.
  real yl [0:N2-1];
  real yr [0:N2-1];
  real tt [0:N2-1];
  integer pr = 0, got = 0, p2_on = 0;
  always @(posedge clk_audio) begin
    pr <= (pr == 511) ? 0 : pr + 1;
    if (pr == 256 && p2_on != 0) begin
      if (got < N2) begin
        yl[got] = $itor(out_l);
        yr[got] = $itor(out_r);
        tt[got] = $realtime * 1.0e-9;
      end
      got = got + 1;
    end
  end

  real res [0:N2-1];
  // Sine fit at f (cos, sin, DC); leaves the residual in res[]; returns the tone's amplitude.
  function automatic real fit(input integer ch, input real f, output real snr);
    real s11, s12, s13, s22, s23, s33, b1, b2, b3, c, s, y, det, a, b, d, e, rs;
    integer n;
    begin
      s11 = 0; s12 = 0; s13 = 0; s22 = 0; s23 = 0; s33 = 0; b1 = 0; b2 = 0; b3 = 0;
      for (n = 0; n < N2; n = n + 1) begin
        c = $cos(TWO_PI * f * tt[n]); s = $sin(TWO_PI * f * tt[n]);
        y = (ch == 0) ? yl[n] : yr[n];
        s11 = s11 + c*c; s12 = s12 + c*s; s13 = s13 + c;
        s22 = s22 + s*s; s23 = s23 + s;   s33 = s33 + 1.0;
        b1 = b1 + c*y;   b2 = b2 + s*y;   b3 = b3 + y;
      end
      det = s11*(s22*s33 - s23*s23) - s12*(s12*s33 - s23*s13) + s13*(s12*s23 - s22*s13);
      a = (b1*(s22*s33 - s23*s23) - s12*(b2*s33 - s23*b3) + s13*(b2*s23 - s22*b3)) / det;
      b = (s11*(b2*s33 - s23*b3) - b1*(s12*s33 - s23*s13) + s13*(s12*b3 - b2*s13)) / det;
      d = (s11*(s22*b3 - b2*s23) - s12*(s12*b3 - b2*s13) + b1*(s12*s23 - s22*s13)) / det;
      rs = 0;
      for (n = 0; n < N2; n = n + 1) begin
        y = (ch == 0) ? yl[n] : yr[n];
        e = y - a * $cos(TWO_PI * f * tt[n]) - b * $sin(TWO_PI * f * tt[n]) - d;
        res[n] = e;
        rs = rs + e*e;
      end
      snr = 10.0 * $log10(((a*a + b*b) / 2.0) / (rs / N2));
      fit = $sqrt(a*a + b*b);
    end
  endfunction

  function automatic real fold(input real f, input real fs);
    real r;
    begin
      r = f - fs * $floor(f / fs + 0.5);
      fold = (r < 0.0) ? -r : r;
    end
  endfunction

  // The worst of the source rate's images in 20 Hz..20 kHz: k*fs +- f (k != 0) folded through the
  // 2.4576 MHz frame and the 48 kHz output, each read off the residual through a Hann window.
  function automatic real worst_image(input real f, input real fs, input real amp, output real at);
    real wst, fk, f3, cr, ci, w, sw, lv;
    integer k, n;
    begin
      wst = -300.0; at = 0.0;
      sw = 0.0;
      for (n = 0; n < N2; n = n + 1) sw = sw + 0.5 - 0.5 * $cos(TWO_PI * n / N2);
      for (k = -1700; k <= 1700; k = k + 1) begin
        fk = k * fs + f;
        if (fk < 0.0) fk = -fk;
        f3 = fold(fold(fk, 2457600.0), 48000.0);
        if (k != 0 && f3 >= 20.0 && f3 <= 20000.0 && (f3 - f > 40.0 || f - f3 > 40.0)) begin
          cr = 0.0; ci = 0.0;
          for (n = 0; n < N2; n = n + 1) begin
            w  = 0.5 - 0.5 * $cos(TWO_PI * n / N2);
            cr = cr + w * res[n] * $cos(TWO_PI * f3 * tt[n]);
            ci = ci + w * res[n] * $sin(TWO_PI * f3 * tt[n]);
          end
          lv = 20.0 * $log10(2.0 * $sqrt(cr * cr + ci * ci) / sw / amp + 1.0e-30);
          if (lv > wst) begin wst = lv; at = f3; end
        end
      end
      worst_image = wst;
    end
  endfunction

  task automatic p2_run(input integer is_cd);
    real fs, amp_l, amp_r, snr_l, snr_r, img, at, dummy;
    fs = is_cd ? FS_CD : FS_MT;
    retone(is_cd ? 9973.0 / FS_CD : 0.0, is_cd ? 19997.0 / FS_CD : 0.0,
           is_cd ? 0.0 : 9973.0 / FS_MT, is_cd ? 0.0 : 19997.0 / FS_MT);
    #8_000_000;
    got = 0; p2_on = 1;
    wait (got == N2);
    p2_on = 0;
    amp_l = fit(0, 9973.0, snr_l);
    amp_r = fit(1, 19997.0, snr_r);
    img   = worst_image(19997.0, fs, amp_r, at);
    dummy = amp_l;
    $display("TB_PC9821_AUDIO_INTERP: %s 48 kHz out: 9973 Hz %0.1f peak, SNR %0.2f dB; 19997 Hz %0.1f peak, SNR %0.2f dB, worst image %0.2f dBc at %0.1f Hz",
             is_cd ? "CD  " : "MT32", amp_l, snr_l, amp_r, snr_r, img, at);
    if (snr_l < 80.0) begin
      $display("FAIL: %s 9973 Hz reads %0.2f dB SNR at the 48 kHz output, below 80 dB", is_cd ? "CD" : "MT32", snr_l);
      errors = errors + 1;
    end
    if (img > -80.0) begin
      $display("FAIL: %s 19997 Hz has an image at %0.1f Hz of %0.2f dBc, above -80 dBc", is_cd ? "CD" : "MT32", at, img);
      errors = errors + 1;
    end
  endtask

  initial begin
    derive_taps;
    #100_000_000;                      // the NCO locks to the Pi's word clock
    p1_round(997.0, 9973.0, 4999.0, 14999.0);
    p1_round(15013.0, 19997.0, 9973.0, 19001.0);
    p2_run(1);
    p2_run(0);
    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_AUDIO_INTERP: FAIL (%0d errors)", errors);
    $display("TB_PC9821_AUDIO_INTERP: PASS");
    $finish;
  end

  initial begin
    #900_000_000;
    $fatal(1, "TB_PC9821_AUDIO_INTERP: watchdog expired");
  end
endmodule
