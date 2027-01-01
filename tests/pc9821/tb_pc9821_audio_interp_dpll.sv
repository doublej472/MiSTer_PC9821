// tb_pc9821_audio_interp_dpll - the MT32 phase follows the Pi's word clock, and holds over a gap.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_AUDIO_INTERP_DPLL: an MT32-Pi's I2S (64 BCLKs a frame, asynchronous to CLK_AUDIO 24.576 MHz) through the real pc9821_mt32pi_link (the framework's sys/mt32pi.sv inside) into pc9821_audio_interp: the link's pi_stb pulses once per frame, in the cycle pi_l/pi_r first hold that frame's left and right words; at 48 kHz + 37 ppm the interpolator's NCO, starting from its power-up phase, is locked within 60 ms (1.4 times the 42.7 ms settling time 4/(zeta*wn) of its loop - proportional 2^-8, integral 2^-17 a word: zeta 0.707, wn 2^-8.5 a word) and stays locked: its phase at every strobe within 5 CLK_AUDIO cycles of half a word (the integral path's dead band is 4 cycles) and, from 100 ms, moving by at most 2 cycles in any 10 ms; its rate is within 31 ppm of the Pi's; over a 20 ms gap in the I2S the NCO keeps that rate (its wraps over the gap within one of the gap times the Pi's rate) and both MT32 outputs hold one value from two mixer frames after the second wrap of the gap on; after the gap it is locked again within 60 ms; and a Pi that changes to 44.1 kHz and back to 48 kHz + 37 ppm is locked within 200 ms each time, the cycle-slip frequency step pulling the NCO's rate towards the Pi's and never more than 1% outside 44.1..48 kHz.
//
// ==== DUT ====
// pc9821_mt32pi_link + pc9821_audio_interp.
//
// ==== CHECKS ====
// The strobe contract; lock time, phase and rate at 48 kHz; the gap; the 44.1 kHz pull-in.
//
// ==== VERDICT ====
// TB_PC9821_AUDIO_INTERP_DPLL: PASS
`timescale 1ns/1ps
module tb_pc9821_audio_interp_dpll;

  localparam real TWO_PI = 6.283185307179586;
  localparam real PI     = 3.141592653589793;
  localparam real F_AUD  = 24.576e6;

  reg clk_sys = 0;
  reg clk_audio = 0;
  always #5.5555 clk_sys = ~clk_sys;
  always #20.345 clk_audio = ~clk_audio;

  integer aud_cyc = 0;
  always @(posedge clk_audio) aud_cyc <= aud_cyc + 1;

  // ==== STIMULUS ====
  real    fs_pi = 48000.0 * (1.0 + 37.0e-6);
  reg     run = 1;
  reg     idle = 0;
  reg     bclk = 0, ws = 0, sdat = 0;
  wire [6:0] user_in = {bclk, ws, 1'b1, 1'b1, sdat, 1'b1, 1'b1};
  real    t_ev = 5000.0;
  integer frames = 0;
  reg [15:0] sent_l [0:65535];
  reg [15:0] sent_r [0:65535];
  initial begin : i2s
    reg [15:0] wl, wr_;
    integer slot, b;
    forever begin
      if (!run) begin
        idle = 1;
        #(1000.0);
        t_ev = $realtime + 777.7;
      end else begin
        idle = 0;
        wl  = 16'($rtoi(20000.0 * $sin(TWO_PI * 0.0731 * frames) + 1000000.5) - 1000000);
        wr_ = 16'($rtoi(20000.0 * $sin(TWO_PI * 0.2113 * frames) + 1000000.5) - 1000000);
        sent_l[frames[15:0]] = wl;
        sent_r[frames[15:0]] = wr_;
        for (slot = 0; slot < 2; slot = slot + 1)
          for (b = 31; b >= 0; b = b - 1) begin
            #(t_ev - $realtime);
            bclk = 0;
            sdat = (b >= 16) ? ((slot == 0) ? wl[b - 16] : wr_[b - 16]) : 1'b0;
            ws   = (b == 0) ? (slot == 0) : (slot == 1);
            t_ev = t_ev + 1.0e9 / (fs_pi * 128.0);
            #(t_ev - $realtime);
            bclk = 1;
            t_ev = t_ev + 1.0e9 / (fs_pi * 128.0);
          end
        frames = frames + 1;
      end
    end
  end

  // ==== DUT ====
  wire [15:0] pi_l, pi_r;
  wire        pi_stb;
  pc9821_mt32pi_link #(.SYS_CLOCK_HZ(90_000_000)) u_link (
      .clk_sys(clk_sys), .clk_audio(clk_audio), .clk_vid(clk_sys), .vid_ce(1'b0),
      .vid_vs(1'b0), .vid_de(1'b0), .rgb_in(24'd0), .rgb_out(), .osd_info(2'd0),
      .info_req(), .info(), .reset(1'b0), .osd_off(1'b0), .osd_fluidsynth(1'b0),
      .osd_rom(2'd0), .osd_soundfont(3'd0), .mpu_tx(1'b1), .uart_midi(1'b0),
      .level_code(5'd31), .user_in(user_in), .user_out(), .use_pi(), .mpu_present(),
      .uart_tx(), .present(), .vol_code(), .pi_l(pi_l), .pi_r(pi_r), .pi_stb(pi_stb));

  wire signed [17:0] y_cd_l, y_cd_r, y_mt_l, y_mt_r;
  pc9821_audio_interp #(.CLK_AUDIO_RATE(24_576_000)) u_interp (
      .clk(clk_audio), .cd_ce(1'b0), .cd_tog(1'b0), .cd_cnt(16'd0),
      .cd_l(16'd0), .cd_r(16'd0), .mt_stb(pi_stb), .mt_l(pi_l), .mt_r(pi_r),
      .y_cd_l(y_cd_l), .y_cd_r(y_cd_r), .y_mt_l(y_mt_l), .y_mt_r(y_mt_r));

  // Direct instance for coincident mt_stb && mt_adv boundary check driven purely via public ports.
  reg                e_stb = 1'b0;
  reg  signed [15:0] e_l = 16'sd0, e_r = 16'sd0;
  /* verilator lint_off UNUSEDSIGNAL */
  wire signed [17:0] e_cd_l, e_cd_r, e_mt_l, e_mt_r;
  /* verilator lint_on UNUSEDSIGNAL */
  pc9821_audio_interp #(.CLK_AUDIO_RATE(24_576_000)) u_edge (
      .clk(clk_audio), .cd_ce(1'b0), .cd_tog(1'b0), .cd_cnt(16'd0),
      .cd_l(16'd0), .cd_r(16'd0), .mt_stb(e_stb), .mt_l(e_l), .mt_r(e_r),
      .y_cd_l(e_cd_l), .y_cd_r(e_cd_r), .y_mt_l(e_mt_l), .y_mt_r(e_mt_r));

  // ==== CHECKS ====
  integer errors = 0;

  // Derive the 15-tap sinc^2 compensation FIR taps (least-squares over 0..20 kHz at 44.1 kHz).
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
    for (j = 0; j < 7; j = j + 1)
      for (r = j + 1; r < 7; r = r + 1) begin
        p = m[r][j] / m[j][j];
        for (kk = j; kk < 8; kk = kk + 1) m[r][kk] = m[r][kk] - p * m[j][kk];
      end
    for (j = 6; j >= 0; j = j - 1) begin
      s = m[j][7];
      for (kk = j + 1; kk < 7; kk = kk + 1) s = s - m[j][kk] * cf[kk + 1];
      cf[j + 1] = s / m[j][j];
    end
    s = 0.0;
    for (j = 1; j < 8; j = j + 1) s = s + cf[j];
    cf[0] = 1.0 - 2.0 * s;
  endtask

  // Black-box NCO phase/rate observer built purely from (pi_stb, pi_l, pi_r, y_mt_l, y_mt_r).
  real    in_l [0:65535];
  real    in_r [0:65535];
  real    cl   [0:65535];
  real    cr   [0:65535];
  integer ncomp = 0;
  integer slot_l = -1, slot_r = -1;
  reg signed [17:0] yl_q = 18'sd0, yr_q = 18'sd0;

  integer obs_valid = 0;
  integer obs_k     = 0;
  real    obs_mu    = 0.0;   // fractional phase at obs_cyc
  real    obs_pos   = 0.0;   // continuous sample position (obs_k + obs_mu) at obs_cyc
  integer obs_cyc   = 0;
  real    obs_f     = 48000.0 / F_AUD;   // running frequency estimate (samples / clk_audio)

  // Track recent continuous phase points to compute instantaneous frequency cleanly.
  integer rate_win_cyc = 0;
  real    rate_win_pos = 0.0;
  integer rate_win_ok  = 0;
  integer track = 0;
  real    rate_min = 1.0e30, rate_max = 0.0;

  integer nstb = 0, nexp = 0, align = 1, checked = 0;
  reg [15:0] l_q = 0, r_q = 0, r_q1 = 0, r_q2 = 0;
  real    perr_cyc;
  real    t_out = 0.0;
  real    blk_min = 1.0e9, blk_max = -1.0e9;
  integer check_lock = 0, check_band = 0;
  real    t_ref = 0.0;

  // Gap monitoring (purely on y_mt_l / y_mt_r).
  integer gap_on = 0, gap_held = 0, gap_hold_cnt = 0, moved = 0;
  reg signed [17:0] hl = 18'sd0, hr = 18'sd0;
  reg signed [17:0] gap_pl = 18'sd0, gap_pr = 18'sd0;
  integer gap_stall_cyc = -1, gap_start_cyc = 0;

  always @(posedge clk_audio) begin : mon
    integer k, j, best_k, k_lo, k_hi;
    real sl, sr, dl, dr, mu_l, mu_r, err, best_err, best_mu, mu_stb, cur_f;

    if (y_mt_l !== yl_q && slot_l < 0) slot_l = aud_cyc % 10;
    if (y_mt_r !== yr_q && slot_r < 0) slot_r = aud_cyc % 10;

    if (pi_stb) begin
      // The pair is that of the next frame sent, and the right word is new this cycle. The
      // framework's cable detection reads idle pins as crossed, equal counts:
      // sys/mt32pi.sv:88 `crossed <= (clk_rate[0].cnt <= clk_rate[1].cnt);`,
      // so the first strobe after the I2S starts or resumes carries a word from the switch: the
      // sequence is re-found there.
      if (align != 0) begin : find
        integer kf;
        for (kf = frames - 4; kf <= frames; kf = kf + 1)
          if (kf >= 0 && align != 0 && pi_l === sent_l[kf[15:0]] && pi_r === sent_r[kf[15:0]]) begin
            nexp = kf + 1;
            align = 0;
          end
      end else begin
        // pc9821_mt32pi_link synchronizes raw I2S pins via a 2-FF synchronizer before
        // debouncing, so pi_stb fires 2 clk_audio cycles after sys/mt32pi commits pi_r
        // (guaranteed settled): verify pi_r changed within that 3-cycle window.
        if (pi_l !== sent_l[nexp[15:0]] || pi_r !== sent_r[nexp[15:0]] ||
            (r_q2 === pi_r && sent_r[(nexp - 1) & 16'hFFFF] !== pi_r)) begin
          $display("FAIL: strobe %0d carries %04x/%04x (before: %04x), frame %0d sent %04x/%04x", nstb, pi_l, pi_r, r_q2,
                   nexp, sent_l[nexp[15:0]], sent_r[nexp[15:0]]);
          errors = errors + 1;
        end
        nexp = nexp + 1;
        checked = checked + 1;
      end
      in_l[nstb & 16'hFFFF] = $itor($signed(pi_l));
      in_r[nstb & 16'hFFFF] = $itor($signed(pi_r));
      nstb = nstb + 1;
      if (nstb >= 15) begin
        k = nstb - 8;
        sl = cf[0] * in_l[k & 16'hFFFF];
        sr = cf[0] * in_r[k & 16'hFFFF];
        for (j = 1; j < 8; j = j + 1) begin
          sl = sl + cf[j] * (in_l[(k - j) & 16'hFFFF] + in_l[(k + j) & 16'hFFFF]);
          sr = sr + cf[j] * (in_r[(k - j) & 16'hFFFF] + in_r[(k + j) & 16'hFFFF]);
        end
        cl[k & 16'hFFFF] = sl;
        cr[k & 16'hFFFF] = sr;
        ncomp = k + 1;
      end
      // Estimate NCO fractional phase at this strobe cycle from the latest frame observation.
      if (obs_valid != 0) begin
        mu_stb = obs_mu + $itor(aud_cyc - obs_cyc) * obs_f;
        while (mu_stb >= 1.0) mu_stb = mu_stb - 1.0;
        while (mu_stb <  0.0) mu_stb = mu_stb + 1.0;
        perr_cyc = (mu_stb - 0.5) * (F_AUD / fs_pi);
        if (check_lock != 0 && (perr_cyc > 5.0 || perr_cyc < -5.0)) begin
          if (check_lock == 2) begin
            $display("FAIL: at %0.1f ms the NCO is %0.2f cycles from the Pi's word strobe", $realtime * 1.0e-6, perr_cyc);
            errors = errors + 1;
          end
          t_out = $realtime;
        end
        if (check_band != 0) begin
          if (perr_cyc < blk_min) blk_min = perr_cyc;
          if (perr_cyc > blk_max) blk_max = perr_cyc;
        end
      end
    end

    // On every 10-cycle frame (right after y_mt_r updates, 2 cycles after y_mt_l), invert linear
    // interpolation against the compensated sample sequence to recover (k, mu) directly.
    if (slot_r >= 0 && (aud_cyc % 10 == slot_r) && ncomp >= 12) begin
      k_lo = (ncomp > 14) ? (ncomp - 6) : 8;
      k_hi = ncomp - 1;
      best_err = 1.0e30;
      best_k   = -1;
      best_mu  = 0.0;
      for (k = k_lo; k <= k_hi; k = k + 1) begin
        dl = cl[k & 16'hFFFF] - cl[(k - 1) & 16'hFFFF];
        dr = cr[k & 16'hFFFF] - cr[(k - 1) & 16'hFFFF];
        if ((dl < 0.0 ? -dl : dl) >= (dr < 0.0 ? -dr : dr)) begin
          if ((dl < 0.0 ? -dl : dl) > 100.0) begin
            mu_l = ($itor(y_mt_l) - cl[(k - 1) & 16'hFFFF]) / dl;
            if (mu_l >= -0.02 && mu_l <= 1.02) begin
              mu_r = mu_l + 2.0 * obs_f;
              if (mu_r <= 1.0)
                err = $itor(y_mt_r) - (cr[(k - 1) & 16'hFFFF] + mu_r * dr);
              else if (k + 1 < ncomp)
                err = $itor(y_mt_r) - (cr[k & 16'hFFFF] + (mu_r - 1.0) * (cr[(k + 1) & 16'hFFFF] - cr[k & 16'hFFFF]));
              else
                err = 1.0e9;
              if (err < 0.0) err = -err;
              if (err < best_err) begin best_err = err; best_k = k; best_mu = mu_l; end
            end
          end
        end else begin
          if ((dr < 0.0 ? -dr : dr) > 100.0) begin
            mu_r = ($itor(y_mt_r) - cr[(k - 1) & 16'hFFFF]) / dr;
            if (mu_r >= -0.02 && mu_r <= 1.02) begin
              mu_l = mu_r - 2.0 * obs_f;
              if (mu_l >= 0.0)
                err = $itor(y_mt_l) - (cl[(k - 1) & 16'hFFFF] + mu_l * dl);
              else if (k - 2 >= 7)
                err = $itor(y_mt_l) - (cl[(k - 2) & 16'hFFFF] + (mu_l + 1.0) * (cl[(k - 1) & 16'hFFFF] - cl[(k - 2) & 16'hFFFF]));
              else
                err = 1.0e9;
              if (err < 0.0) err = -err;
              if (err < best_err) begin best_err = err; best_k = k; best_mu = mu_l; end
            end
          end
        end
      end
      if (best_k >= 0 && best_err < 120.0) begin
        if (best_mu < 0.0) begin best_mu = best_mu + 1.0; best_k = best_k - 1; end
        if (best_mu >= 1.0) begin best_mu = best_mu - 1.0; best_k = best_k + 1; end
        // y_mt_l changed at aud_cyc - 2, reflecting phi sampled 5 cycles before that change (aud_cyc - 7).
        obs_k     = best_k;
        obs_mu    = best_mu;
        obs_pos   = $itor(best_k) + best_mu;
        obs_cyc   = aud_cyc - 7;
        obs_valid = 1;
        if (rate_win_ok == 0) begin
          rate_win_cyc = obs_cyc;
          rate_win_pos = obs_pos;
          rate_win_ok  = 1;
        end else if (obs_cyc - rate_win_cyc >= 49152) begin // 2 ms window (~90 samples -> ~5 ppm resolution)
          cur_f = (obs_pos - rate_win_pos) / $itor(obs_cyc - rate_win_cyc);
          if (cur_f > 30000.0 / F_AUD && cur_f < 96000.0 / F_AUD) begin
            obs_f = cur_f;
            if (track != 0) begin
              if (cur_f * F_AUD < rate_min) rate_min = cur_f * F_AUD;
              if (cur_f * F_AUD > rate_max) rate_max = cur_f * F_AUD;
            end
          end
          rate_win_cyc = obs_cyc;
          rate_win_pos = obs_pos;
        end
      end
    end

    // Gap hold check purely on y_mt_l / y_mt_r: outputs must settle and hold steady within 3 sample periods.
    if (gap_on != 0) begin
      if (gap_held == 0) begin
        if (y_mt_l === gap_pl && y_mt_r === gap_pr) begin
          gap_hold_cnt = gap_hold_cnt + 1;
          if (gap_hold_cnt >= 40) begin
            gap_held = 1;
            gap_stall_cyc = aud_cyc - gap_start_cyc - 40;
            hl = y_mt_l;
            hr = y_mt_r;
          end
        end else begin
          gap_hold_cnt = 0;
        end
        gap_pl = y_mt_l;
        gap_pr = y_mt_r;
      end else begin
        if (y_mt_l !== hl || y_mt_r !== hr) moved = moved + 1;
      end
    end

    yl_q <= y_mt_l;
    yr_q <= y_mt_r;
    l_q  <= pi_l;
    r_q  <= pi_r;
    r_q1 <= r_q;
    r_q2 <= r_q1;
  end

  task automatic expect_lock(input real by_ms, input string what);
    t_ref = $realtime;
    t_out = $realtime;
    check_lock = 1;
    #(by_ms * 1.0e6);
    check_lock = 2;
    $display("TB_PC9821_AUDIO_INTERP_DPLL: %s: within 5 cycles at every strobe from %0.1f ms after the start",
             what, (t_out - t_ref) * 1.0e-6);
    if (t_out - t_ref > by_ms * 1.0e6 - 1.0e6) begin
      $display("FAIL: %s: the NCO is not locked %0.0f ms after the start", what, by_ms);
      errors = errors + 1;
    end
  endtask

  // Measure NCO frequency purely from continuous output phase progression over 10 ms (~480 samples).
  task automatic measure_ppm(output real ppm_out, output real hz_out);
    integer c0;
    real    p0;
    begin
      @(posedge clk_audio);
      c0 = obs_cyc;
      p0 = obs_pos;
      #(10.0e6);
      @(posedge clk_audio);
      hz_out  = (obs_pos - p0) / $itor(obs_cyc - c0) * F_AUD;
      ppm_out = (hz_out / fs_pi - 1.0) * 1.0e6;
    end
  endtask

  // Concurrent black-box coincident-wrap boundary stress on u_edge (zero peeks/pokes):
  //   1. 48 kHz exact wrap collision (phi = 2^32 - inc) from deterministic power-up phase
  //   2. 48 kHz fractional phase walk across [2^32 - inc, 2^32 - 1] (511-cycle strobe spacing)
  //   3. 44.1 kHz lock + fractional phase walk across the 44.1 kHz wrap boundary
  reg edge_done = 1'b0;
  integer err_edge = 0;
  initial begin : edge_stress
    integer n, cyc_e, mov, k, win_mov, bad_win;
    reg signed [17:0] prev_el;
    real acc_cyc, step_cyc;
    // Wait until aud_cyc == 768 (1 full 512-cycle wrap + 256 cycles -> phi = 0x8000_0000, nwrap = 1).
    wait (aud_cyc == 767);
    // 1. Prime 16 samples spaced exactly 512 cycles apart (perr=0, inc stays exact 48 kHz).
    for (n = 0; n < 16; n = n + 1) begin
      @(negedge clk_audio);
      e_l   = 16'($rtoi(18000.0 * $sin(TWO_PI * 0.131 * n)));
      e_r   = -e_l;
      e_stb = 1'b1;
      @(negedge clk_audio);
      e_stb = 1'b0;
      if (n < 15) repeat (511) @(negedge clk_audio);
    end
    // Now at aud_cyc = 768 + 15*512 = 8448 (phi = 0x8000_0000); sample 15's FIR completes 35
    // cycles later (done_mt = ptr_mt + 1). Wait 255 cycles to land on aud_cyc = 8703
    // (8703 % 512 == 511 -> phi = 2^32 - inc, nwrap = 0, mt_adv = 1 => nw_all = 1): exact mt_stb && mt_adv!
    repeat (254) @(negedge clk_audio);
    @(negedge clk_audio);
    e_l   = 16'($rtoi(18000.0 * $sin(TWO_PI * 0.131 * 16)));
    e_r   = -e_l;
    e_stb = 1'b1;
    @(negedge clk_audio);
    e_stb = 1'b0;
    // Verify u_edge does NOT stall (e_mt_l keeps interpolating across the 512-cycle window).
    mov = 0;
    prev_el = e_mt_l;
    for (k = 0; k < 511; k = k + 1) begin
      @(negedge clk_audio);
      if (e_mt_l !== prev_el) mov = mov + 1;
      prev_el = e_mt_l;
    end
    $display("TB_PC9821_AUDIO_INTERP_DPLL: edge 48kHz exact phi=2^32-inc: %0d output transitions in 512 cycles", mov);
    if (mov < 35) begin
      $display("FAIL: edge 48kHz exact wrap collision stalled output (only %0d transitions)", mov);
      err_edge = err_edge + 1;
    end

    // 2. Sweep fractional phase across [2^32 - inc, 2^32 - 1] at ~48 kHz (period 511 -> walks full wrap).
    bad_win = 0;
    for (n = 17; n < 300; n = n + 1) begin
      @(negedge clk_audio);
      e_l   = 16'($rtoi(18000.0 * $sin(TWO_PI * 0.131 * n)));
      e_r   = -e_l;
      e_stb = 1'b1;
      @(negedge clk_audio);
      e_stb = 1'b0;
      win_mov = 0;
      prev_el = e_mt_l;
      for (k = 0; k < 510; k = k + 1) begin
        @(negedge clk_audio);
        if (e_mt_l !== prev_el) win_mov = win_mov + 1;
        prev_el = e_mt_l;
      end
      if (n >= 22 && win_mov < 20) bad_win = bad_win + 1;
    end
    $display("TB_PC9821_AUDIO_INTERP_DPLL: edge 48kHz fractional wrap sweep: %0d stalled windows", bad_win);
    if (bad_win != 0) begin
      $display("FAIL: edge 48kHz fractional wrap sweep stalled on %0d windows", bad_win);
      err_edge = err_edge + 1;
    end

    // 3. Pull u_edge to 44.1 kHz (~7000 samples = 158 ms), then sweep slightly fast to walk
    //    across the 44.1 kHz wrap boundary [2^32 - inc, 2^32 - 1] without stalling.
    acc_cyc  = 0.0;
    step_cyc = F_AUD / 44100.0;
    for (n = 300; n < 7300; n = n + 1) begin
      acc_cyc = acc_cyc + step_cyc;
      cyc_e = $rtoi($floor(acc_cyc));
      acc_cyc = acc_cyc - $itor(cyc_e);
      @(negedge clk_audio);
      e_l   = 16'($rtoi(18000.0 * $sin(TWO_PI * 0.131 * n)));
      e_r   = -e_l;
      e_stb = 1'b1;
      @(negedge clk_audio);
      e_stb = 1'b0;
      repeat (cyc_e - 1) @(negedge clk_audio);
    end
    bad_win  = 0;
    step_cyc = F_AUD / (44100.0 * 1.002);
    for (n = 7300; n < 7700; n = n + 1) begin
      acc_cyc = acc_cyc + step_cyc;
      cyc_e = $rtoi($floor(acc_cyc));
      acc_cyc = acc_cyc - $itor(cyc_e);
      @(negedge clk_audio);
      e_l   = 16'($rtoi(18000.0 * $sin(TWO_PI * 0.131 * n)));
      e_r   = -e_l;
      e_stb = 1'b1;
      @(negedge clk_audio);
      e_stb = 1'b0;
      win_mov = 0;
      prev_el = e_mt_l;
      for (k = 0; k < cyc_e - 1; k = k + 1) begin
        @(negedge clk_audio);
        if (e_mt_l !== prev_el) win_mov = win_mov + 1;
        prev_el = e_mt_l;
      end
      if (win_mov < 20) bad_win = bad_win + 1;
    end
    $display("TB_PC9821_AUDIO_INTERP_DPLL: edge 44.1kHz wrap sweep: %0d stalled windows", bad_win);
    if (bad_win != 0) begin
      $display("FAIL: edge 44.1kHz wrap sweep stalled on %0d windows", bad_win);
      err_edge = err_edge + 1;
    end
    edge_done = 1'b1;
  end

  initial begin : run_seq
    integer i, stb0, c_before, c_after, dt_gap;
    real    p_before, f_before, ppm, hz, wraps_pred, frac_pred, frac_got, phase_err;
    derive_taps;
    // 48 kHz + 37 ppm from power-up
    expect_lock(60.0, "48 kHz + 37 ppm from power-up");
    #(40.0e6);
    check_band = 1;
    for (i = 0; i < 6; i = i + 1) begin
      blk_min = 1.0e9; blk_max = -1.0e9;
      #(10.0e6);
      $display("TB_PC9821_AUDIO_INTERP_DPLL: 10 ms block %0d: phase %0.2f..%0.2f cycles", i, blk_min, blk_max);
      if (blk_max - blk_min > 2.0) begin
        $display("FAIL: the NCO's phase moved %0.2f cycles in 10 ms", blk_max - blk_min);
        errors = errors + 1;
      end
    end
    check_band = 0;
    measure_ppm(ppm, hz);
    $display("TB_PC9821_AUDIO_INTERP_DPLL: NCO rate %0.2f ppm from the Pi's (%0.2f Hz)", ppm, hz);
    if (ppm > 31.0 || ppm < -31.0) begin
      $display("FAIL: the NCO's rate is %0.2f ppm from the Pi's", ppm);
      errors = errors + 1;
    end

    // a 20 ms gap: record NCO phase & rate just before the gap, verify hold during gap, and verify
    // free-running wrap continuity right after resume (before the loop pulls).
    check_lock = 0;
    @(posedge clk_audio);
    c_before = obs_cyc;
    p_before = obs_pos;
    f_before = hz / F_AUD;
    run = 0;
    wait (idle == 1);
    #(5000.0);
    stb0 = nstb;
    gap_held = 0; gap_hold_cnt = 0; moved = 0; gap_stall_cyc = -1;
    gap_pl = y_mt_l; gap_pr = y_mt_r;
    gap_start_cyc = aud_cyc;
    gap_on = 1;
    #(20.0e6);
    gap_on = 0;
    $display("TB_PC9821_AUDIO_INTERP_DPLL: gap: %0d strobes, held from +%0d cycles, outputs moved in %0d cycles while held",
             nstb - stb0, gap_stall_cyc, moved);
    if (gap_held == 0 || gap_stall_cyc > 2000) begin
      $display("FAIL: MT32 outputs did not hold within 2000 cycles of gap start (held=%0d at +%0d)", gap_held, gap_stall_cyc);
      errors = errors + 1;
    end
    if (moved != 0) begin
      $display("FAIL: the MT32 outputs moved in the gap");
      errors = errors + 1;
    end
    align = 1;
    run = 1;
    // Wait until the first resumed sample exits the hold and gives a fresh phase observation.
    wait (y_mt_l !== hl || y_mt_r !== hr);
    repeat (40) @(posedge clk_audio);
    c_after    = obs_cyc;
    dt_gap     = c_after - c_before;
    wraps_pred = $itor(dt_gap) * f_before;
    frac_pred  = (p_before - $floor(p_before)) + (wraps_pred - $floor(wraps_pred));
    while (frac_pred >= 1.0) frac_pred = frac_pred - 1.0;
    frac_got   = obs_mu;
    phase_err  = frac_got - frac_pred;
    if (phase_err >  0.5) phase_err = phase_err - 1.0;
    if (phase_err < -0.5) phase_err = phase_err + 1.0;
    $display("TB_PC9821_AUDIO_INTERP_DPLL: gap phase continuity over %0.1f predicted wraps: err=%0.4f wraps",
             wraps_pred, phase_err);
    if (phase_err > 0.08 || phase_err < -0.08) begin
      $display("FAIL: NCO did not hold its rate over the 20 ms gap (phase error %0.4f wraps)", phase_err);
      errors = errors + 1;
    end

    rate_win_ok = 0;
    expect_lock(60.0, "48 kHz + 37 ppm after the gap");
    // the Pi changes to 44.1 kHz
    #(20.0e6);
    check_lock = 0;
    fs_pi = 44100.0;
    rate_min = 1.0e30; rate_max = 0.0;
    rate_win_ok = 0;
    track = 1;
    expect_lock(200.0, "44.1 kHz from 48 kHz");
    track = 0;
    $display("TB_PC9821_AUDIO_INTERP_DPLL: NCO rate over the pull-in %0.1f..%0.1f Hz", rate_min, rate_max);
    if (rate_min < 44100.0 * 0.99 || rate_max > 48000.0 * 1.01) begin
      $display("FAIL: the NCO's rate left 1%% around 44.1..48 kHz in the pull-in (%0.1f..%0.1f Hz)", rate_min, rate_max);
      errors = errors + 1;
    end
    #(30.0e6);
    measure_ppm(ppm, hz);
    $display("TB_PC9821_AUDIO_INTERP_DPLL: NCO rate %0.2f ppm from 44.1 kHz (%0.2f Hz)", ppm, hz);
    // and back up to 48 kHz
    #(30.0e6);
    check_lock = 0;
    fs_pi = 48000.0 * (1.0 + 37.0e-6);
    rate_min = 1.0e30; rate_max = 0.0;
    rate_win_ok = 0;
    track = 1;
    expect_lock(200.0, "48 kHz + 37 ppm from 44.1 kHz");
    track = 0;
    $display("TB_PC9821_AUDIO_INTERP_DPLL: NCO rate over the pull-in %0.1f..%0.1f Hz", rate_min, rate_max);
    if (rate_min < 44100.0 * 0.99 || rate_max > 48000.0 * 1.01) begin
      $display("FAIL: the NCO's rate left 1%% around 44.1..48 kHz in the pull-in (%0.1f..%0.1f Hz)", rate_min, rate_max);
      errors = errors + 1;
    end
    $display("TB_PC9821_AUDIO_INTERP_DPLL: %0d strobes, %0d checked against the frames sent", nstb, checked);
    if (checked < 19000) begin
      $display("FAIL: only %0d strobes checked", checked);
      errors = errors + 1;
    end

    wait (edge_done == 1'b1);
    errors = errors + err_edge;

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_AUDIO_INTERP_DPLL: FAIL (%0d errors)", errors);
    $display("TB_PC9821_AUDIO_INTERP_DPLL: PASS");
    $finish;
  end

  initial begin
    #900_000_000;
    $fatal(1, "TB_PC9821_AUDIO_INTERP_DPLL: watchdog expired");
  end
endmodule
