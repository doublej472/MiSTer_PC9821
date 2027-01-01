`timescale 1ps/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_HDMI_CE: the framework's HDMI scaler sees the 640 x 400 picture once, in order, in both converted analog modes, while the analog port's stream is untouched: with clk_sys at 80 MHz, the core's dot enable (pc9821_dot_ce) driving the BIOS 24 kHz raster (848 x 440, 640 x 400 active: NP2kai bios/bios18.c gdcmastersync[1]) into pc9821_video_out, pc9821_video_cleaner and pc9821_hdmi_ce as z486_mister.sv wires them, with the real pc9821_vpll_ctl and a PLL model, and the scaler's view taken as sys/ascal.vhd takes it (R/G/B/HS/VS/DE/F1 sampled only on CE_PIXEL), in "Doubled 49kHz" the analog stream keeps 800 DE lines a frame while the scaler sees 400 lines of 640 pixels, source lines 0..399 in order, every pixel the source's own from one source frame, each on a line sys/scanlines.v leaves undarkened (its counter cleared at the falling VSYNC edge and toggled at each falling HSYNC edge); in "Interlaced 15kHz" the analog stream keeps 240 DE lines a field while the scaler sees 200 lines of 640 pixels a field, and ascal, which places a field by the flag of the one before it, weaves them into source lines 0..399 in order, and every DE pixel it does not see is black; pc9821_aspect fed the scaler's enable and pc9821_hdmi_ce's vs_frame gives Original 640:400 in both modes; and in "Native 24kHz" the enable is the analog one unchanged; the framework's own video_freak (sys/video_freak.sv), fed that enable and pc9821_hdmi_ce's vs_frame as z486_mister.sv wires it, counts the 400 lines ascal shows in every mode: vs_frame is the analog VSYNC in Native and Doubled, and in Interlaced rises on every second VSYNC rise and never rises or falls apart from VSYNC, so Original with V-Integer, Narrower and Wider HV-Integer gives 1280x800 at 1920x1080 and 640x400 at 1280x720 in all three modes (ascal weaves two 200-line fields into 400 lines, sys/ascal.vhd:1328 `i_vsize<=2*i_vmaxmin;`, so the factor is floor(H/400) of 640x400 square dots); the doubler switched on and off at source line 200, and the guest's switch to 31 kHz 640 x 480 (800 x 525) and back at source line 200 while Doubled, give the scaler no pixel on a line sys/scanlines.v darkens, the switch frames included (its counter XORs VGA_SL at each falling HSYNC edge, sys/scanlines.v:27 `else scanline <= scanline ^ scanlines;`, and z486_mister.sv holds VGA_SL at 0 unless dbl_active), and then 400 lines a frame, or at 31 kHz 480 lines with CE_PIXEL the analog enable; and in Interlaced, 1300 DE lines with no falling VSYNC (more than the line counter holds) keep every line past the picture masked, and the next field is masked as usual. FAIL-FIRST: with CE_PIXEL the analog enable (the top level before pc9821_hdmi_ce), the scaler sees 800 lines a frame in Doubled and 240 a field in Interlaced, and Original is 640:800 / 640:480; with video_freak given the analog VSYNC (the top level before vs_frame), Interlaced V-Integer is 1600x1000 at 1920x1080 and 960x600 at 1280x720; with the copy parity toggled at every falling HSYNC edge (before it followed VGA_SL), the scaler takes 199 darkened lines in the frame where doubling is switched on and 197 in the frame back from 31 kHz; with VGA_F1 high in the field of the even lines, every pair of scaler lines is swapped. In "Progressive 15kHz" the scaler sees 200 lines of 640 pixels a frame, source lines 0, 2, .., 398, with no field flag, and the Original shape and the integer sizes are those of the other modes.
//
// THE EXPECTED VALUES: the picture is the source raster the bench generates (640 x 400, NP2kai's
// defsyncm24); a field's lines land where sys/ascal.vhd writes
// them, and each must be the source line of that number, the line ascal keeps is the one its CE says exists (sys/ascal.vhd
// `IF i_pce='1' THEN`), the darkened line is sys/scanlines.v's rule. The integer sizes are
// video_freak's arithmetic worked by hand: V-Integer's height is floor(H/N) * N for the N lines ascal
// scales, N = 400 in every mode because ascal weaves the Interlaced fields when the output holds two
// of them (sys/ascal.vhd:1326-1328 `i_vsize<=2*i_vmaxmin;`), and the width is that height times 640/400, which is the same
// whole multiple of the 640-pixel line, so both HV-Integer settings land on it. Nothing is read out
// of the DUT.
//
// WHAT IT IS BLIND TO: gamma_fast between the cleaner and the mask (a per-pixel table that delays all
// signals alike), ascal itself, and the HPS's reading of the measured stream.

module tb_pc9821_hdmi_ce;
  localparam integer SYS_HZ = 80_000_000;

  reg clk_sys = 1'b0;
  always #6250 clk_sys = ~clk_sys;
  reg clk50 = 1'b0;
  always #10000 clk50 = ~clk50;

  reg reset = 1'b1;
  initial begin repeat (8) @(posedge clk_sys); reset = 1'b0; end

  wire ce;
  reg c31 = 1'b0;
  pc9821_dot_ce #(.SYS_CLOCK_HZ(SYS_HZ)) dot_ce (.clk(clk_sys), .reset(reset), .c31(c31), .ce(ce));

  reg [9:0] HT = 10'd848, HA = 10'd640, HFP = 10'd80, HSW = 10'd64;
  reg [9:0] VT = 10'd440, VA = 10'd400, VFP = 10'd7, VSW = 10'd8;
  function automatic [11:0] colour(input [9:0] x, input [9:0] y, input [3:0] fr);
    colour = {x[3:0] ^ y[7:4], y[3:0] ^ x[7:4], fr ^ {x[9:8], y[9:8]}};
  endfunction
  reg [9:0] hx = '0, vy = '0;
  reg [3:0] fr = '0;
  reg       r_hs = 1'b1, r_vs = 1'b1, r_de = 1'b0;
  reg [7:0] r_r = '0, r_g = '0, r_b = '0;
  reg [11:0] c;
  always @(posedge clk_sys) if (ce) begin
    hx   <= (hx == HT - 1) ? 10'd0 : hx + 10'd1;
    if (hx == HT - 1) begin
      vy <= (vy == VT - 1) ? 10'd0 : vy + 10'd1;
      if (vy == VT - 1) fr <= fr + 1'd1;
    end
    c     = colour(hx, vy, fr);
    r_hs <= ~((hx >= HA + HFP) && (hx < HA + HFP + HSW));
    r_vs <= ~((vy >= VA + VFP) && (vy < VA + VFP + VSW));
    r_de <= (hx < HA) && (vy < VA);
    r_r  <= {c[11:8], c[11:8]};
    r_g  <= {c[7:4], c[7:4]};
    r_b  <= {c[3:0], c[3:0]};
  end

  // PLL model: the frequency the N/M/K/C0 words decode to (as tb_pc9821_tv15k_video).
  localparam real LOCK_NS = 30_000.0;
  reg  [31:0] r_n = 32'h0001_0000, r_m = 32'h0000_0A0A, r_k = 32'h35E5_0000, r_c = 32'h0000_0C0C;
  wire        mgmt_write;
  wire [5:0]  mgmt_address;
  wire [31:0] mgmt_writedata;
  integer     wcnt = 0;
  wire        waitreq = mgmt_write && (wcnt < 2);
  reg         pll_locked = 1'b0;
  reg         start_ev = 1'b0;
  always @(posedge clk50) begin
    start_ev <= 1'b0;
    if (mgmt_write) begin
      if (wcnt < 2) wcnt <= wcnt + 1;
      else begin
        wcnt <= 0;
        case (mgmt_address)
          6'd3: r_n <= mgmt_writedata;
          6'd4: r_m <= mgmt_writedata;
          6'd5: r_c <= mgmt_writedata;
          6'd7: r_k <= mgmt_writedata;
          6'd2: start_ev <= 1'b1;
          default: ;
        endcase
      end
    end
  end
  function automatic integer cdiv(input [31:0] w);
    cdiv = w[16] ? 1 : (w[15:8] + w[7:0]);
  endfunction
  function automatic real fout();
    fout = 50.0e6 * (real'(cdiv(r_m)) + real'(r_k) / 4294967296.0) / (real'(cdiv(r_n)) * real'(cdiv(r_c)));
  endfunction

  reg  clk_vid = 1'b0;
  real vhalf_ps = 1.0e12 / (2.0 * (50.0e6 * (20.0 + 904200192.0 / 4294967296.0) / 24.0));
  real v_t0 = 0.0;
  longint v_n = 0;
  initial begin
    forever begin
      real next;
      next = v_t0 + real'(v_n + 1) * vhalf_ps;
      #(next - $realtime);
      v_n = v_n + 1;
      clk_vid = ~clk_vid;
    end
  end
  initial begin
    #(LOCK_NS * 1000.0) pll_locked = 1'b1;
    forever begin
      @(posedge start_ev);
      pll_locked = 1'b0;
      #(LOCK_NS * 1000.0);
      v_t0 = $realtime;
      v_n = 0;
      vhalf_ps = 1.0e12 / (2.0 * fout());
      pll_locked = 1'b1;
    end
  end

  reg  want15 = 1'b0, want31 = 1'b0;
  reg prog = 1'b0;
  reg  dbl_on = 1'b0;
  wire vclk_31, vclk_15, busy;
  pc9821_vpll_ctl #(.SETTLE(256), .STABLE(0)) vpll_ctl (
    .clk(clk50), .want_31k(want31), .want_15k(want15), .pll_locked(pll_locked),
    .mgmt_waitrequest(waitreq), .mgmt_write(mgmt_write), .mgmt_address(mgmt_address),
    .mgmt_writedata(mgmt_writedata), .pll_rst(), .vclk_31(vclk_31), .vclk_15(vclk_15), .busy(busy)
  );

  // ==== DUT ====
  // z486_mister.sv's chain, gamma_fast left out.
  wire       clk_video, ce_v, hs_v, vs_v, de_v, dbl_active, il_active, il_field, scaler_f1, fifo_ev;
  wire [7:0] r_v, g_v, b_v;
  pc9821_video_out #(.DBL_EN(1'b1), .TV_EN(1'b1)) video_out (
    .clk_sys(clk_sys), .ce(ce),
    .r_in(r_r), .g_in(r_g), .b_in(r_b), .hs_in(r_hs), .vs_in(r_vs), .de_in(r_de),
    .dbl_on(dbl_on), .prog_on(prog),
    .clk_vid(clk_vid), .vclk_31(vclk_31), .vclk_15(vclk_15), .vid_rst(busy),
    .clk_video(clk_video), .ce_out(ce_v),
    .r_out(r_v), .g_out(g_v), .b_out(b_v), .hs_out(hs_v), .vs_out(vs_v), .de_out(de_v),
    .dbl_active(dbl_active), .il_active(il_active), .scaler_f1(scaler_f1), .il_field(il_field), .vmode_31(), .fifo_ev(fifo_ev)
  );
  wire [7:0] r_o, g_o, b_o;
  wire       hs_o, vs_o, de_o;
  pc9821_video_cleaner cleaner (
    .clk_vid(clk_video), .ce_pix(ce_v), .R(r_v), .G(g_v), .B(b_v), .HSync(hs_v), .VSync(vs_v),
    .DE_in(de_v), .interlace(il_active), .f1(il_field),
    .VGA_R(r_o), .VGA_G(g_o), .VGA_B(b_o), .VGA_VS(vs_o), .VGA_HS(hs_o), .DE_out(de_o)
  );
  wire hdmi_ce, vs_frame;
  pc9821_hdmi_ce dut (
    .clk(clk_video), .ce(ce_v), .hs(hs_o), .vs(vs_o), .de(de_o),
    .dbl(dbl_active), .il(il_active), .ce_out(hdmi_ce), .vs_frame(vs_frame)
  );
  wire [11:0] arx, ary;
  pc9821_aspect aspect (
    .clk(clk_video), .ce(hdmi_ce), .vs(vs_frame), .de(de_o),
    .ar(3'd0), .arx(arx), .ary(ary)
  );
  // video_freak at 1920x1080 (0..2) and 1280x720 (3..5), Scale 1..3 (V-Integer, Narrower, Wider HV-Integer)
  wire [12:0] fx [0:5];
  wire [12:0] fy [0:5];
  for (genvar gi = 0; gi < 6; gi++) begin : g_freak
    /* verilator lint_off PINCONNECTEMPTY */
    video_freak vf (
      .CLK_VIDEO(clk_video), .CE_PIXEL(hdmi_ce), .VGA_VS(vs_frame),
      .HDMI_WIDTH((gi < 3) ? 12'd1920 : 12'd1280), .HDMI_HEIGHT((gi < 3) ? 12'd1080 : 12'd720),
      .VGA_DE(), .VIDEO_ARX(fx[gi]), .VIDEO_ARY(fy[gi]), .VGA_DE_IN(de_o), .ARX(arx), .ARY(ary),
      .CROP_SIZE(12'd0), .CROP_OFF(5'd0), .SCALE(3'(gi % 3 + 1))
    );
    /* verilator lint_on PINCONNECTEMPTY */
  end

  // ==== THE FRAMEWORK'S VIEW ====
  reg      measure = 1'b0;
  reg      sl_odd = 1'b0, a_hs = 1'b0, a_vs = 1'b0;          // sys/scanlines.v's line counter
  integer  dim_seen = 0;                                     // scaler pixels on a darkened line, any time
  integer  dbl_il_overlap = 0;                               // V-RTL-20: dbl_active && il_active overlap cycles
  reg      s_vs = 1'b0, s_de = 1'b0;                         // ascal's samples (on CE only)
  reg      sc_de = 1'b0;                                     // the analog stream's DE, every pixel
  integer  n_frames, a_lines, a_px, a_lines_lo, a_lines_hi, px_bad, px_ok, dark_bad, hid_bad, frm_bad;
  integer  an_lines, an_lo, an_hi, ce_native_bad, cur_fr, f1_n, f0_n;
  integer  vf_glitch, vf_rises, vs_rises, vf_differ;
  reg      vf_q = 1'b0, vo_q = 1'b0;
  reg [3:0] fr_line;
  reg       m_flm = 1'b0, m_sof = 1'b0, m_lower = 1'b0;      // sys/ascal.vhd i_flm, i_sof, i_line

  task automatic clear;
    begin
      n_frames = 0; a_lines = 0; a_px = 0; a_lines_lo = 1 << 30; a_lines_hi = -1; px_bad = 0; px_ok = 0;
      dark_bad = 0; hid_bad = 0; frm_bad = 0; an_lines = 0; an_lo = 1 << 30; an_hi = -1;
      ce_native_bad = 0; cur_fr = -1; f1_n = 0; f0_n = 0;
      vf_glitch = 0; vf_rises = 0; vs_rises = 0; vf_differ = 0;
    end
  endtask
  initial clear();

  always @(posedge clk_video) begin
    // sys/scanlines.v: clear at the falling VSYNC edge, at each falling HSYNC edge XOR with VGA_SL,
    // which z486_mister.sv gates with dbl_active (`VGA_SL = (VIDEO_DBL_EN && dbl_active) ? ...`)
    a_hs <= hs_o;
    a_vs <= vs_o;
    if (a_hs && !hs_o && dbl_active) sl_odd <= ~sl_odd;
    if (a_vs && !vs_o) sl_odd <= 1'b0;
    if (hdmi_ce && de_o && sl_odd) dim_seen++;
    if (dbl_active && il_active) dbl_il_overlap++;
    vf_q <= vs_frame;
    vo_q <= vs_o;
    if (measure) begin
      if (!dbl_active && !il_active && hdmi_ce != ce_v) ce_native_bad++;
      // video_freak's VSYNC: an edge only on an analog VSYNC edge, the analog VSYNC outside Interlaced
      if (vs_frame && !vf_q && !(vs_o && !vo_q)) vf_glitch++;
      if (!vs_frame && vf_q && !(!vs_o && vo_q)) vf_glitch++;
      if (vs_o && !vo_q) vs_rises++;
      if (vs_frame && !vf_q) vf_rises++;
      if (!il_active && vs_frame != vs_o) vf_differ++;
      // the analog stream (every enable): DE lines per frame/field
      if (ce_v) begin
        if (sc_de && !de_o) an_lines++;
        sc_de <= de_o;
        if (de_o && !hdmi_ce && (r_o | g_o | b_o) != 8'd0 && il_active) hid_bad++;
      end
      // ascal: only what CE_PIXEL marks exists
      if (hdmi_ce) begin
        if (vs_o && !s_vs) begin
          if (n_frames > 0) begin
            if (a_lines < a_lines_lo) a_lines_lo = a_lines;
            if (a_lines > a_lines_hi) a_lines_hi = a_lines;
            if (an_lines < an_lo) an_lo = an_lines;
            if (an_lines > an_hi) an_hi = an_lines;
          end
          n_frames++;
          a_lines = 0;
          an_lines = 0;
          cur_fr = -1;
          if (scaler_f1) f1_n++; else f0_n++;
          m_sof = 1'b1;
        end
        // sys/ascal.vhd:1232 `IF i_pde='1' AND i_de_pre='0' THEN` loads i_flm on the clock that places the field
        // by the old one, sys/ascal.vhd:1239 `IF i_inter='1' AND i_flm='0' AND i_half='0' AND INTER THEN`
        if (de_o && m_sof) begin
          m_lower = !m_flm;
          m_sof = 1'b0;
        end
        if (de_o) begin
          integer y;
          reg [11:0] w;
          reg [3:0]  f;
          y = il_active ? (2 * a_lines + ((m_lower && !prog) ? 1 : 0)) : a_lines;
          // the source frame from the first pixel (x = 0): fr ^ {00, y[9:8]}
          if (a_px == 0) begin
            f = b_o[3:0] ^ {2'b00, 2'(y >> 8)};
            fr_line = f;
            if (a_lines == 0) cur_fr = f;
            else if (cur_fr != f) frm_bad++;
          end
          w = colour(10'(a_px), 10'(y), fr_line);
          if (y < 400 && r_o == {w[11:8], w[11:8]} && g_o == {w[7:4], w[7:4]} && b_o == {w[3:0], w[3:0]}) px_ok++;
          else begin
            if (px_bad < 8) $display("  px mismatch: scaler line %0d x %0d (source line %0d): got %02x%02x%02x", a_lines, a_px, y, r_o, g_o, b_o);
            px_bad++;
          end
          if (sl_odd) dark_bad++;
          a_px++;
        end
        if (!de_o && s_de) begin
          if (a_px != 640) px_bad++;
          a_lines++;
          a_px = 0;
        end
      end
    end
    // Track ascal's persistent previous-field i_flm and sync/DE state continuously (even between measure windows).
    if (hdmi_ce) begin
      if (de_o && !s_de) m_flm = scaler_f1;
      s_vs <= vs_o;
      s_de <= de_o;
    end
  end


  // ==== COUNTER SATURATION ====
  // A second pc9821_hdmi_ce in Interlaced on a synthetic stream: 1300 DE lines with no falling VSYNC
  // (more than its line counter holds), then a falling VSYNC and one 240-line field.
  reg  sclk = 1'b0;
  always #5000 sclk = ~sclk;
  reg  s_ce = 1'b0, s_hs = 1'b0, s_vsy = 1'b0, s_dey = 1'b0;
  wire s_out;
  pc9821_hdmi_ce dut_sat (
    .clk(sclk), .ce(s_ce), .hs(s_hs), .vs(s_vsy), .de(s_dey), .dbl(1'b0), .il(1'b1), .ce_out(s_out), .vs_frame()
  );
  integer sat_shown_bad = 0, sat_masked_bad = 0, sat_k, sat_l;
  reg     sat_done = 1'b0;
  task automatic sat_line(input bit shown);
    for (sat_k = 0; sat_k < 40; sat_k++) begin
      @(negedge sclk);
      s_ce = (sat_k % 2 == 0);
      s_dey = (sat_k >= 4 && sat_k < 30);
      s_hs = (sat_k >= 32 && sat_k < 36);
      #1;
      if (s_dey && s_ce) begin
        if (shown && !s_out) sat_shown_bad++;
        if (!shown && s_out) sat_masked_bad++;
      end
    end
  endtask
  task automatic sat_vsync;
    begin
      @(negedge sclk); s_vsy = 1'b1;
      repeat (4) @(negedge sclk);
      s_vsy = 1'b0;
    end
  endtask
  initial begin
    sat_vsync();
    for (sat_l = 0; sat_l < 1300; sat_l++) sat_line(sat_l >= 20 && sat_l < 220);
    sat_vsync();
    for (sat_l = 0; sat_l < 240; sat_l++) sat_line(sat_l >= 20 && sat_l < 220);
    sat_done = 1'b1;
  end

  // ==== IL-TOGGLE WHILE VS=1 GLITCH CHECK ====
  // Toggling il while vs=1 and fr=1 must not create a vs_frame edge without a vs edge.
  reg  g_vs = 1'b0, g_il = 1'b0;
  wire g_vs_frame;
  pc9821_hdmi_ce dut_il_glitch (
    .clk(sclk), .ce(1'b1), .hs(1'b0), .vs(g_vs), .de(1'b0), .dbl(1'b0), .il(g_il),
    .ce_out(), .vs_frame(g_vs_frame)
  );
  integer il_glitch_bad = 0;
  reg     il_glitch_done = 1'b0;
  initial begin : il_glitch_proc
    reg prev_vf;
    // Pulse 1 (il=0): vs_fall flips fr 0 -> 1, latches il_frame=0.
    @(negedge sclk); g_il = 1'b0; g_vs = 1'b1;
    repeat (2) @(negedge sclk);
    g_vs = 1'b0;
    repeat (2) @(negedge sclk);
    // Pulse 2 (fr=1, il_frame=0): vs_frame is 1; toggle il 0 -> 1 while vs=1.
    g_vs = 1'b1;
    @(negedge sclk); #1; prev_vf = g_vs_frame;
    if (prev_vf !== 1'b1) il_glitch_bad++;
    g_il = 1'b1;
    repeat (2) begin
      @(negedge sclk); #1;
      if (g_vs_frame !== prev_vf) il_glitch_bad++;
    end
    // vs_fall flips fr 1 -> 0, latches il_frame=1.
    g_vs = 1'b0;
    repeat (2) @(negedge sclk);
    // Pulse 3 (fr=0, il_frame=1): vs_frame passes; vs_fall flips fr 0 -> 1, keeps il_frame=1.
    g_vs = 1'b1;
    repeat (2) @(negedge sclk);
    g_vs = 1'b0;
    repeat (2) @(negedge sclk);
    // Pulse 4 (fr=1, il_frame=1): vs_frame is suppressed (0); toggle il 1 -> 0 while vs=1.
    g_vs = 1'b1;
    @(negedge sclk); #1; prev_vf = g_vs_frame;
    if (prev_vf !== 1'b0) il_glitch_bad++;
    g_il = 1'b0;
    repeat (2) begin
      @(negedge sclk); #1;
      if (g_vs_frame !== prev_vf) il_glitch_bad++;
    end
    g_vs = 1'b0;
    repeat (2) @(negedge sclk);
    il_glitch_done = 1'b1;
  end

  initial begin
    #(10.0e12);
    $fatal(1, "TB_PC9821_HDMI_CE: watchdog (10 s simulated)");
  end

  // ==== CHECKS ====
  integer errors = 0;
  task automatic check(input bit ok, input string what);
    if (!ok) begin $display("FAIL: %0s", what); errors++; end
    else $display("  ok   %0s", what);
  endtask
  task automatic wait_frames(input integer n);
    integer i;
    for (i = 0; i < n; i++) @(negedge r_vs);
  endtask
  task automatic wait_settled;
    begin
      @(posedge clk_sys);
      while (busy || vclk_15 != want15 || vclk_31 != want31) @(posedge clk50);
      wait_frames(3);
    end
  endtask
  task automatic run(input integer n);
    begin
      @(posedge vs_o);
      @(posedge clk_video);
      clear();
      measure = 1'b1;
      wait_frames(n);
      @(posedge vs_o);
      repeat (4) @(posedge clk_video);
      measure = 1'b0;
    end
  endtask

  task automatic at_line(input [9:0] y);
    begin
      @(posedge clk_sys);
      while (!(vy == y && hx == 10'd700)) @(posedge clk_sys);
    end
  endtask
  // the guest's 31 kHz 640x480 raster (800 x 525) or the 24 kHz one, and the matching PLL request
  task automatic raster(input bit k31);
    begin
      c31 = k31;
      if (k31) begin HT = 10'd800; HFP = 10'd16; HSW = 10'd96; VT = 10'd525; VA = 10'd480; VFP = 10'd10; VSW = 10'd2; end
      else     begin HT = 10'd848; HFP = 10'd80; HSW = 10'd64; VT = 10'd440; VA = 10'd400; VFP = 10'd7;  VSW = 10'd8; end
      want31 = k31;
    end
  endtask
  task automatic integer_sizes(input string m);
    integer i, w, h;
    reg ok;
    string got;
    ok = 1'b1;
    got = "";
    for (i = 0; i < 6; i++) begin
      w = (i < 3) ? 1280 : 640;
      h = (i < 3) ? 800 : 400;
      if (fx[i] != {1'b1, 12'(w)} || fy[i] != {1'b1, 12'(h)}) ok = 1'b0;
      got = {got, $sformatf(" %0dx%0d%0s", fx[i][11:0], fy[i][11:0], (fx[i][12] && fy[i][12]) ? "" : "(not integer)")};
    end
    check(ok, $sformatf("%0s: Original V/Narrower/Wider HV-Integer give 1280x800 x3 at 1080p and 640x400 x3 at 720p (got%0s)", m, got));
  endtask

  initial begin
    wait_settled();
    run(3);
    check(ce_native_bad == 0 && px_bad == 0 && a_lines_lo == 400 && a_lines_hi == 400,
          $sformatf("Native: CE_PIXEL is the analog enable (%0d differ) and the scaler sees 400 source lines (%0d..%0d, %0d bad px)", ce_native_bad, a_lines_lo, a_lines_hi, px_bad));
    check(vf_differ == 0, $sformatf("Native: video_freak's VSYNC is the analog VSYNC (%0d clocks differ)", vf_differ));
    integer_sizes("Native");

    dbl_on = 1'b1;
    wait_frames(3);
    run(4);
    check(dbl_active, "Doubled: the line doubler drives the port");
    check(an_lo == 800 && an_hi == 800, $sformatf("Doubled: the analog stream keeps 800 DE lines a frame (%0d..%0d)", an_lo, an_hi));
    check(n_frames >= 4 && a_lines_lo == 400 && a_lines_hi == 400,
          $sformatf("Doubled: the scaler sees 400 lines a frame (%0d..%0d over %0d frames)", a_lines_lo, a_lines_hi, n_frames));
    check(px_bad == 0 && px_ok >= 3 * 400 * 640 && frm_bad == 0,
          $sformatf("Doubled: those lines are source lines 0..399 in order, 640 source pixels each, one source frame a frame (%0d ok, %0d bad, %0d frame mixes)", px_ok, px_bad, frm_bad));
    check(dark_bad == 0, $sformatf("Doubled: no line the scaler sees is one sys/scanlines.v darkens (%0d pixels)", dark_bad));
    check(arx == 12'd640 && ary == 12'd400, $sformatf("Doubled: Original is 640:400 (%0d:%0d)", arx, ary));
    check(vf_differ == 0, $sformatf("Doubled: video_freak's VSYNC is the analog VSYNC (%0d clocks differ)", vf_differ));
    integer_sizes("Doubled");

    dbl_on = 1'b0;
    want15 = 1'b1;
    wait_settled();
    run(7);
    check(il_active, "Interlaced: the interlacer drives the port");
    check(an_lo == 240 && an_hi == 240, $sformatf("Interlaced: the analog stream keeps 240 DE lines a field (%0d..%0d)", an_lo, an_hi));
    check(n_frames >= 6 && f1_n >= 3 && f0_n >= 3 && a_lines_lo == 200 && a_lines_hi == 200,
          $sformatf("Interlaced: the scaler sees 200 lines a field (%0d..%0d over %0d fields, %0d flagged)", a_lines_lo, a_lines_hi, n_frames, f1_n));
    check(px_bad == 0 && px_ok >= 5 * 200 * 640 && frm_bad == 0,
          $sformatf("Interlaced: every source line on the scaler's line of the same number, 640 source pixels each (%0d ok, %0d bad, %0d frame mixes)", px_ok, px_bad, frm_bad));
    check(hid_bad == 0, $sformatf("Interlaced: every DE pixel the scaler does not see is black (%0d not)", hid_bad));
    check(arx == 12'd640 && ary == 12'd400, $sformatf("Interlaced: Original is 640:400 (%0d:%0d)", arx, ary));
    check(vf_glitch == 0 && vs_rises >= 6 && (2 * vf_rises == vs_rises || 2 * vf_rises == vs_rises + 1 || 2 * vf_rises == vs_rises - 1),
          $sformatf("Interlaced: video_freak's VSYNC rises on every second VSYNC rise (%0d of %0d) with no edge of its own (%0d)", vf_rises, vs_rises, vf_glitch));
    integer_sizes("Interlaced");

    prog = 1'b1;
    wait_frames(3);
    run(7);
    check(an_lo == 240 && an_hi == 240 && n_frames >= 6 && f1_n == 0 && a_lines_lo == 200 && a_lines_hi == 200,
          $sformatf("Progressive: 240 analog DE lines a frame (%0d..%0d), 200 of them for the scaler (%0d..%0d), none flagged (%0d)", an_lo, an_hi, a_lines_lo, a_lines_hi, f1_n));
    check(px_bad == 0 && px_ok >= 5 * 200 * 640 && frm_bad == 0 && hid_bad == 0,
          $sformatf("Progressive: source lines 2k in every frame, 640 source pixels each, the hidden lines black (%0d ok, %0d bad, %0d frame mixes, %0d not black)", px_ok, px_bad, frm_bad, hid_bad));
    check(arx == 12'd640 && ary == 12'd400, $sformatf("Progressive: Original is 640:400 (%0d:%0d)", arx, ary));
    integer_sizes("Progressive");
    prog = 1'b0;

    // ==== MODE SWITCHES ====
    want15 = 1'b0;
    wait_settled();
    dim_seen = 0;
    at_line(200);
    dbl_on = 1'b1;
    wait_frames(4);
    run(3);
    check(dim_seen == 0, $sformatf("Doubled switched on at source line 200: no pixel the scaler takes is on a darkened line, the switch frame included (%0d)", dim_seen));
    check(dbl_active && a_lines_lo == 400 && a_lines_hi == 400 && px_bad == 0 && dark_bad == 0,
          $sformatf("Doubled switched on mid-frame: then 400 lines a frame (%0d..%0d, %0d bad px)", a_lines_lo, a_lines_hi, px_bad));
    dim_seen = 0;
    at_line(200);
    dbl_on = 1'b0;
    wait_frames(4);
    run(3);
    check(dim_seen == 0, $sformatf("Doubled switched off at source line 200: no pixel the scaler takes is on a darkened line, the switch frame included (%0d)", dim_seen));
    check(!dbl_active && ce_native_bad == 0 && a_lines_lo == 400 && a_lines_hi == 400 && px_bad == 0,
          $sformatf("Doubled switched off mid-frame: then the analog enable (%0d differ), 400 lines (%0d..%0d, %0d bad px)", ce_native_bad, a_lines_lo, a_lines_hi, px_bad));

    dbl_on = 1'b1;
    wait_frames(4);
    dim_seen = 0;
    at_line(200);
    raster(1'b1);
    wait_frames(3);
    wait_settled();
    run(3);
    check(!dbl_active && ce_native_bad == 0 && a_lines_lo == 480 && a_lines_hi == 480 && dim_seen == 0,
          $sformatf("Doubled, guest to 31 kHz 640x480 mid-frame: not doubled, CE_PIXEL the analog enable (%0d differ), 480 lines (%0d..%0d), %0d darkened pixels taken", ce_native_bad, a_lines_lo, a_lines_hi, dim_seen));
    dim_seen = 0;
    at_line(200);
    raster(1'b0);
    wait_frames(3);
    wait_settled();
    run(3);
    check(dbl_active && a_lines_lo == 400 && a_lines_hi == 400 && px_bad == 0 && dim_seen == 0,
          $sformatf("Doubled, guest back to 24 kHz mid-frame: doubled again, 400 lines (%0d..%0d, %0d bad px), %0d darkened pixels taken", a_lines_lo, a_lines_hi, px_bad, dim_seen));

    // ---- V-RTL-20: Doubled -> 15 kHz mid-frame without wait_settled() ----
    // Trigger on an odd doubled line (sl_odd == 1) so any stranded scanlines.v counter darkens 15 kHz.
    dim_seen = 0;
    at_line(200);
    while (!sl_odd) @(posedge clk_video);
    dbl_on = 1'b0;
    want15 = 1'b1;
    wait_frames(5);
    run(4);
    check(dbl_il_overlap == 0, $sformatf("V-RTL-20: dbl_active && il_active never overlapped (%0d cycles)", dbl_il_overlap));
    check(dim_seen == 0, $sformatf("V-RTL-20: Doubled -> 15 kHz (from sl_odd=1) never stranded scanlines.v darkened (%0d darkened pixels)", dim_seen));
    check(il_active && !dbl_active && a_lines_lo == 200 && a_lines_hi == 200 && px_bad == 0,
          $sformatf("V-RTL-20: Doubled -> 15 kHz settled cleanly (%0d..%0d lines, %0d bad px)", a_lines_lo, a_lines_hi, px_bad));

    wait (sat_done);
    check(sat_shown_bad == 0 && sat_masked_bad == 0,
          $sformatf("Interlaced, 1300 DE lines without a falling VSYNC: every line past the picture stays masked, and the next field is masked as usual (%0d shown wrongly masked, %0d masked wrongly shown)", sat_shown_bad, sat_masked_bad));

    wait (il_glitch_done);
    check(il_glitch_bad == 0,
          $sformatf("il transitions while vs=1, fr=1 produced %0d glitch/unexpected vs_frame state(s)", il_glitch_bad));

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_HDMI_CE: %0d check(s) failed", errors);
    $display("TB_PC9821_HDMI_CE: PASS");
    $finish;
  end
endmodule
