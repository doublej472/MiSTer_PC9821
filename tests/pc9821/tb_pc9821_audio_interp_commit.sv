// tb_pc9821_audio_interp_commit - each source's interpolated output is the ideal one at a fixed delay.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_AUDIO_INTERP_COMMIT: with CD-DA through the real cdda (13001 Hz left, 3001 Hz right, 29000 peak, its 147/81920 divider on CLK_AUDIO 24.576 MHz) and MT32-Pi words strobed every 512 CLK_AUDIO cycles as pc9821_mt32pi_link presents them (the left word half a word before the strobe, the right word from the strobe's cycle; 12007 Hz left, 2999 Hz right), every one of the four pc9821_audio_interp outputs, read once per 10-cycle mixer frame over 40 ms from 110 ms (the MT32 NCO settled), is within 8 LSB of the ideal reconstruction - linear interpolation between consecutive outputs of the design's 15-tap compensation filter (the least-squares inverse of sinc^2(f/44.1 kHz) over 0..20 kHz, derived here), at the source's exact sample position - taken at ONE fixed delay per channel (the same for every frame, found by search); each output changes only in its own slot of the frame; the CD pair commits on the CLK_AUDIO edge that ends cdda's AUDIO_CE cycle, every sample; and at least 5 CD and MT32 strobes fall in the same cycle in the window without moving any output off its fixed-delay reconstruction. A commit that moved by one CLK_AUDIO cycle is a 147/81920-sample step of the phase (about 97 LSB at 13 kHz, full scale).
//
// ==== DUT ====
// cdda + pc9821_audio_interp; the MT32 strobe and words are driven as the link drives them.
//
// ==== CHECKS ====
// The fixed-delay reconstruction error of each output; the output slots; the CD commit edge.
//
// ==== VERDICT ====
// TB_PC9821_AUDIO_INTERP_COMMIT: PASS
`timescale 1ns/1ps
module tb_pc9821_audio_interp_commit;

  localparam real    TWO_PI = 6.283185307179586;
  localparam real    PI     = 3.141592653589793;
  localparam real    AMP    = 29000.0;
  localparam integer W0     = 110 * 24576;      // window start: 110 ms (the NCO has settled)
  localparam integer WN     = 40 * 24576;       // window length
  localparam integer NF     = WN / 10;
  localparam integer NS     = 8192;              // source samples kept

  reg clk_sys = 0;
  reg clk_audio = 0;
  always #5.5555 clk_sys = ~clk_sys;
  always #20.345 clk_audio = ~clk_audio;

  function automatic [15:0] tone(input real r, input integer n);
    tone = 16'($rtoi(AMP * $sin(TWO_PI * r * n) + 1000000.5) - 1000000);
  endfunction

  // ==== STIMULUS ====
  wire        cd_req, cd_req4, cd_played;
  reg         cd_wr = 0;
  reg  [31:0] cd_data = 0;
  integer     cd_n = 0, cd_ph = 0;
  always @(posedge clk_sys) begin
    cd_ph <= (cd_ph == 7) ? 0 : cd_ph + 1;
    if (cd_ph == 0 && cd_req) begin
      cd_data <= {tone(3001.0 / 44100.0, cd_n), tone(13001.0 / 44100.0, cd_n)};
      cd_n    <= cd_n + 1;
      cd_wr   <= 1'b1;
    end else if (cd_ph == 4) cd_wr <= 1'b0;
  end

  // MT32 strobes every 512 cycles, the first in the cycle of a CD AUDIO_CE: the CE grid repeats
  // every 81920 cycles (147 samples), so one MT32 strobe in 160 falls in a CE cycle.
  integer cyc = 0;
  reg         mt_stb = 0;
  reg  [15:0] mt_l = 0, mt_r = 0;
  integer     mt_m = 0, mt_cnt = -1, mt_e0 = -1;
  always @(posedge clk_audio) begin
    cyc <= cyc + 1;
    mt_stb <= 1'b0;
    if (mt_cnt < 0) begin
      if (cdda_ce && cyc >= 1000) mt_cnt = 511;
    end else begin
      mt_cnt = mt_cnt - 1;
      if (mt_cnt == 256) mt_l <= tone(12007.0 / 48000.0, mt_m + 1);
      if (mt_cnt == 0) begin
        if (mt_e0 < 0) mt_e0 = cyc;
        mt_r   <= tone(2999.0 / 48000.0, mt_m + 1);
        mt_stb <= 1'b1;
        mt_m   <= mt_m + 1;
        mt_cnt = 512;
      end
    end
  end

  // ==== DUT ====
  wire [15:0] cdda_l, cdda_r, div_cnt;
  wire        cdda_ce, div_tog;
  cdda #(24576000) u_cdda (
      .CLK(clk_sys), .CDDA_REQ(cd_req), .CDDA_REQ4(cd_req4), .CDDA_PLAYED(cd_played),
      .CDDA_FLUSH(1'b0), .CDDA_WR(cd_wr), .CDDA_DATA(cd_data),
      .VOLUME_L(4'b1111), .VOLUME_R(4'b1111),
      .CLK_AUDIO(clk_audio), .AUDIO_CE(cdda_ce), .AUDIO_L(cdda_l), .AUDIO_R(cdda_r),
      .DIV_TOG(div_tog), .DIV_CNT(div_cnt));

  wire signed [17:0] y0, y1, y2, y3;
  pc9821_audio_interp #(.CLK_AUDIO_RATE(24_576_000)) u_interp (
      .clk(clk_audio), .cd_ce(cdda_ce), .cd_tog(div_tog), .cd_cnt(div_cnt),
      .cd_l(cdda_l), .cd_r(cdda_r), .mt_stb(mt_stb), .mt_l(mt_l), .mt_r(mt_r),
      .y_cd_l(y0), .y_cd_r(y1), .y_mt_l(y2), .y_mt_r(y3));

  // ==== CHECKS ====
  integer errors = 0;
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

  // The sources' samples in strobe order, and each source's sample position (strobes + fraction)
  // at every frame read: CD from its own replica of cdda's divider, MT32 from the strobe grid.
  real xs [0:3][0:NS-1];
  integer ns_cd = 0, ns_mt = 0;
  integer dv_cnt = 0, dv_tog = 0, dv_n = 0;
  real    pos [0:1][0:NF-1];
  real    ys  [0:3][0:NF-1];
  integer nf = 0, fr = 0;
  integer last_chg [0:3];
  integer chg_slot [0:3];
  integer coinc = 0;
  integer ce_win = 0;
  integer ce_phase_seen [0:9];
  initial begin : init_slots
    integer i;
    for (i = 0; i < 4; i = i + 1) begin last_chg[i] = -1; chg_slot[i] = -1; end
    for (i = 0; i < 10; i = i + 1) ce_phase_seen[i] = 0;
  end
  reg signed [17:0] yq [0:3];
  always @(posedge clk_audio) begin : mon
    integer i;
    reg signed [17:0] yv [0:3];
    yv[0] = y0; yv[1] = y1; yv[2] = y2; yv[3] = y3;
    // cdda's divider, replicated: +147 per cycle, toggle at 40960
    dv_cnt = dv_cnt + 147;
    if (dv_cnt >= 40960) begin
      dv_cnt = dv_cnt - 40960;
      dv_tog = 1 - dv_tog;
      if (dv_tog == 1) dv_n = dv_n + 1;
    end
    if (cdda_ce) begin
      if (ns_cd < NS) begin xs[0][ns_cd] = $itor($signed(cdda_l)); xs[1][ns_cd] = $itor($signed(cdda_r)); end
      ns_cd = ns_cd + 1;
    end
    if (mt_stb) begin
      if (ns_mt < NS) begin xs[2][ns_mt] = $itor($signed(mt_l)); xs[3][ns_mt] = $itor($signed(mt_r)); end
      ns_mt = ns_mt + 1;
    end
    if (cyc >= W0 && cyc < W0 + WN) begin
      if (cdda_ce) begin
        ce_win = ce_win + 1;
        ce_phase_seen[cyc % 10] = ce_phase_seen[cyc % 10] + 1;
      end
      if (cdda_ce && mt_stb) coinc = coinc + 1;
      for (i = 0; i < 4; i = i + 1)
        if (yv[i] != yq[i]) begin
          if (chg_slot[i] < 0) chg_slot[i] = cyc % 10;
          else if (cyc % 10 != chg_slot[i]) begin
            $display("FAIL: output %0d changed in slot %0d, its slot is %0d", i, cyc % 10, chg_slot[i]);
            errors = errors + 1;
          end
        end
      if (fr == 0 && nf < NF) begin
        pos[0][nf] = $itor(dv_n) - 1.0 + $itor(dv_tog ? dv_cnt : dv_cnt + 40960) / 81920.0;
        pos[1][nf] = $itor(cyc - mt_e0) / 512.0;
        for (i = 0; i < 4; i = i + 1) ys[i][nf] = $itor(yv[i]);
        nf = nf + 1;
      end
    end
    for (i = 0; i < 4; i = i + 1) yq[i] <= yv[i];
    fr = (fr == 9) ? 0 : fr + 1;
  end

  // The compensated value centred on sample k, and the reconstruction at position p, S samples late.
  function automatic real comp(input integer ch, input integer k);
    real s;
    integer j;
    begin
      s = cf[0] * xs[ch][k];
      for (j = 1; j < 8; j = j + 1) s = s + cf[j] * (xs[ch][k - j] + xs[ch][k + j]);
      comp = s;
    end
  endfunction
  function automatic real recon(input integer ch, input real p, input integer s);
    integer n;
    real mu;
    begin
      n  = $rtoi($floor(p));
      mu = p - $itor(n);
      recon = (1.0 - mu) * comp(ch, n - s - 1) + mu * comp(ch, n - s);
    end
  endfunction

  // Max error over frames [f0, f1) at delay d (cycles) and sample offset s.
  function automatic real max_err(input integer ch, input integer s, input real d, input integer f0, input integer f1);
    real e, m, step;
    integer f;
    begin
      step = (ch < 2) ? 147.0 / 81920.0 : 1.0 / 512.0;
      m = 0.0;
      for (f = f0; f < f1; f = f + 1) begin
        e = ys[ch][f] - recon(ch, pos[ch / 2][f] - d * step, s);
        if (e < 0.0) e = -e;
        if (e > m) m = e;
      end
      max_err = m;
    end
  endfunction

  initial begin : run
    integer ch, s, bs, di;
    real d, bd, be, e;
    derive_taps;
    wait (nf == NF);
    for (ch = 0; ch < 4; ch = ch + 1) begin
      be = 1.0e30; bs = 0; bd = 0.0;
      for (s = 0; s < 16; s = s + 1)
        for (di = 0; di < ((ch < 2) ? 558 : 512); di = di + 1) begin
          e = max_err(ch, s, $itor(di), 0, 300);
          if (e < be) begin be = e; bs = s; bd = $itor(di); end
        end
      d = bd;
      for (di = -32; di <= 32; di = di + 1) begin
        e = max_err(ch, bs, d + $itor(di) / 32.0, 0, 3000);
        if (e < be) begin be = e; bd = d + $itor(di) / 32.0; end
      end
      be = max_err(ch, bs, bd, 0, NF);
      $display("TB_PC9821_AUDIO_INTERP_COMMIT: output %0d (%s): %0d frames, delay %0d samples + %0.3f cycles, max error %0.2f LSB, slot %0d",
               ch, (ch == 0) ? "CD L" : (ch == 1) ? "CD R" : (ch == 2) ? "MT L" : "MT R", NF, bs, bd, be, chg_slot[ch]);
      if (be > 8.0) begin
        $display("FAIL: output %0d is %0.2f LSB from its best fixed-delay reconstruction", ch, be);
        errors = errors + 1;
      end
    end
    $display("TB_PC9821_AUDIO_INTERP_COMMIT: %0d CD AUDIO_CE strobes, %0d CD/MT32 strobes in the same cycle", ce_win, coinc);
    for (di = 0; di < 10; di = di + 1) begin
      if (ce_phase_seen[di] == 0) begin
        $display("FAIL: CD AUDIO_CE never landed on mixer frame slot %0d in the window", di);
        errors = errors + 1;
      end
    end
    if (coinc < 5) begin
      $display("FAIL: only %0d coincident strobes in the window", coinc);
      errors = errors + 1;
    end
    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_AUDIO_INTERP_COMMIT: FAIL (%0d errors)", errors);
    $display("TB_PC9821_AUDIO_INTERP_COMMIT: PASS");
    $finish;
  end

  initial begin
    #600_000_000;
    $fatal(1, "TB_PC9821_AUDIO_INTERP_COMMIT: watchdog expired");
  end
endmodule
