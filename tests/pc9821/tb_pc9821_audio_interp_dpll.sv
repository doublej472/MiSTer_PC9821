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
  localparam real T_AUD  = 40.69;

  reg clk_sys = 0;
  reg clk_audio = 0;
  always #5.5555 clk_sys = ~clk_sys;
  always #20.345 clk_audio = ~clk_audio;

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
  pc9821_audio_interp u_interp (
      .clk(clk_audio), .cd_ce(1'b0), .cd_tog(1'b0), .cd_cnt(16'd0),
      .cd_l(16'd0), .cd_r(16'd0), .mt_stb(pi_stb), .mt_l(pi_l), .mt_r(pi_r),
      .y_cd_l(y_cd_l), .y_cd_r(y_cd_r), .y_mt_l(y_mt_l), .y_mt_r(y_mt_r));

  // ==== CHECKS ====
  integer errors = 0;
  integer nstb = 0, nexp = 0, align = 1, checked = 0;
  reg [15:0] l_q = 0, r_q = 0;
  // The phase at each strobe, in CLK_AUDIO cycles from half a word.
  real    perr_cyc;
  real    t_out = 0.0;
  real    blk_min = 1.0e9, blk_max = -1.0e9;
  integer check_lock = 0, check_band = 0;
  real    t_ref = 0.0;
  always @(posedge clk_audio) begin
    if (pi_stb) begin
      // The pair is that of the next frame sent, and the right word is new this cycle. The
      // framework's cable detection reads idle pins as crossed, equal counts:
      // sys/mt32pi.sv:88 `crossed <= (clk_rate[0].cnt <= clk_rate[1].cnt);`,
      // so the first strobe after the I2S starts or resumes carries a word from the switch: the
      // sequence is re-found there.
      if (align != 0) begin : find
        integer k;
        for (k = frames - 4; k <= frames; k = k + 1)
          if (k >= 0 && align != 0 && pi_l === sent_l[k[15:0]] && pi_r === sent_r[k[15:0]]) begin
            nexp = k + 1;
            align = 0;
          end
      end else begin
        if (pi_l !== sent_l[nexp[15:0]] || pi_r !== sent_r[nexp[15:0]] ||
            (r_q === pi_r && sent_r[(nexp - 1) & 16'hFFFF] !== pi_r)) begin
          $display("FAIL: strobe %0d carries %04x/%04x (before: %04x), frame %0d sent %04x/%04x", nstb, pi_l, pi_r, r_q,
                   nexp, sent_l[nexp[15:0]], sent_r[nexp[15:0]]);
          errors = errors + 1;
        end
        nexp = nexp + 1;
        checked = checked + 1;
      end
      nstb = nstb + 1;
      perr_cyc = $itor($signed(u_interp.perr)) / 4294967296.0 * (24.576e6 / fs_pi);
      // check_lock 1: acquiring (the last strobe outside 5 cycles is recorded); 2: locked (none may be)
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
    l_q <= pi_l;
    r_q <= pi_r;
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

  function automatic real nco_ppm;
    nco_ppm = ($itor(u_interp.inc) * 24.576e6 / 4294967296.0 / fs_pi - 1.0) * 1.0e6;
  endfunction

  // The NCO's rate over the 44.1 kHz pull-in: it must move from 48 kHz towards 44.1 kHz only.
  integer track = 0;
  real    inc_min = 1.0e30, inc_max = 0.0;
  always @(posedge clk_audio)
    if (track != 0) begin
      if ($itor(u_interp.inc) < inc_min) inc_min = $itor(u_interp.inc);
      if ($itor(u_interp.inc) > inc_max) inc_max = $itor(u_interp.inc);
    end

  integer wraps = 0, gap_on = 0;
  reg signed [17:0] hl, hr;
  integer held_from = -1, moved = 0;
  always @(posedge clk_audio) begin
    if (gap_on != 0 && u_interp.mt_adv) begin
      wraps = wraps + 1;
      if (wraps == 2) held_from = 0;
    end
    if (held_from >= 0 && held_from < 20) begin
      held_from = held_from + 1;
      if (held_from == 20) begin hl = y_mt_l; hr = y_mt_r; end
    end
    if (gap_on != 0 && held_from == 20 && (y_mt_l !== hl || y_mt_r !== hr)) moved = moved + 1;
  end

  initial begin : run_seq
    integer i, stb0, w_exp;
    real inc_before, ppm;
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
    ppm = nco_ppm();
    $display("TB_PC9821_AUDIO_INTERP_DPLL: NCO rate %0.2f ppm from the Pi's", ppm);
    if (ppm > 31.0 || ppm < -31.0) begin
      $display("FAIL: the NCO's rate is %0.2f ppm from the Pi's", ppm);
      errors = errors + 1;
    end
    // a 20 ms gap
    check_lock = 0;
    inc_before = $itor(u_interp.inc);
    @(posedge clk_audio);
    run = 0;
    wait (idle == 1);
    #(5000.0);
    stb0 = nstb;
    gap_on = 1;
    #(20.0e6);
    gap_on = 0;
    w_exp = $rtoi(20.0e-3 * fs_pi + 0.5);
    $display("TB_PC9821_AUDIO_INTERP_DPLL: gap: %0d strobes, %0d NCO wraps in 20 ms (the Pi's rate gives %0d), outputs moved in %0d cycles from two frames after the second wrap",
             nstb - stb0, wraps, w_exp, moved);
    if (wraps > w_exp + 1 || wraps < w_exp - 1) begin
      $display("FAIL: %0d NCO wraps over the gap, not %0d +- 1", wraps, w_exp);
      errors = errors + 1;
    end
    if ($itor(u_interp.inc) != inc_before) begin
      $display("FAIL: the NCO's rate changed over the gap");
      errors = errors + 1;
    end
    if (moved != 0) begin
      $display("FAIL: the MT32 outputs moved in the gap");
      errors = errors + 1;
    end
    align = 1;
    run = 1;
    expect_lock(60.0, "48 kHz + 37 ppm after the gap");
    // the Pi changes to 44.1 kHz
    #(20.0e6);
    check_lock = 0;
    fs_pi = 44100.0;
    track = 1;
    expect_lock(200.0, "44.1 kHz from 48 kHz");
    track = 0;
    inc_min = inc_min * 24.576e6 / 4294967296.0;
    inc_max = inc_max * 24.576e6 / 4294967296.0;
    $display("TB_PC9821_AUDIO_INTERP_DPLL: NCO rate over the pull-in %0.1f..%0.1f Hz", inc_min, inc_max);
    if (inc_min < 44100.0 * 0.99 || inc_max > 48000.0 * 1.01) begin
      $display("FAIL: the NCO's rate left 1%% around 44.1..48 kHz in the pull-in (%0.1f..%0.1f Hz)", inc_min, inc_max);
      errors = errors + 1;
    end
    #(30.0e6);
    ppm = nco_ppm();
    $display("TB_PC9821_AUDIO_INTERP_DPLL: NCO rate %0.2f ppm from 44.1 kHz", ppm);
    // and back up to 48 kHz
    #(30.0e6);
    check_lock = 0;
    fs_pi = 48000.0 * (1.0 + 37.0e-6);
    inc_min = 1.0e30; inc_max = 0.0;
    track = 1;
    expect_lock(200.0, "48 kHz + 37 ppm from 44.1 kHz");
    track = 0;
    inc_min = inc_min * 24.576e6 / 4294967296.0;
    inc_max = inc_max * 24.576e6 / 4294967296.0;
    $display("TB_PC9821_AUDIO_INTERP_DPLL: NCO rate over the pull-in %0.1f..%0.1f Hz", inc_min, inc_max);
    if (inc_min < 44100.0 * 0.99 || inc_max > 48000.0 * 1.01) begin
      $display("FAIL: the NCO's rate left 1%% around 44.1..48 kHz in the pull-in (%0.1f..%0.1f Hz)", inc_min, inc_max);
      errors = errors + 1;
    end
    $display("TB_PC9821_AUDIO_INTERP_DPLL: %0d strobes, %0d checked against the frames sent", nstb, checked);
    if (checked < 19000) begin
      $display("FAIL: only %0d strobes checked", checked);
      errors = errors + 1;
    end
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
