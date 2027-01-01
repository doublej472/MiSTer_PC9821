`timescale 1ps/1ps

// ==== WHAT THIS PROVES ====
// The OSD's "Interlaced 15kHz" setting sends the 24 kHz 640 x 400 picture to the analog port as 480i at the standard's line rate with every edge on a fixed video clock and the guest's raster untouched: with clk_sys at 80 MHz, the core's dot enable (pc9821_dot_ce) driving the BIOS 24 kHz raster (848 x 440, 640 x 400 active: NP2kai bios/bios18.c gdcmastersync[1]) into pc9821_video_out and on through pc9821_video_cleaner as z486_mister.sv wires them, and the real pc9821_vpll_ctl reprogramming a PLL model whose output is the frequency its N/M/K/C0 words decode to (Altera's Cyclone V reconfiguration map), after the relock the PLL is at 75/32 x 400/19 MHz within 0.05 ppm (so the FIFO, read on 32 of 75 clocks, is read at the dot rate and cannot drift), and over 24 output fields: every field lasts exactly one source frame (440 x 848 dots of 400/19 MHz = 17.724 ms, within one video clock) so the field rate is the guest's 56.42 Hz, two fields hold an odd number of lines (557: interlace), the line rate is within 0.2 % of SMPTE 170M's 4.5 MHz / 286 = 15 734.27 Hz and every line within 0.5 % of the mean, HSYNC is 4.7 us +- 0.1 us (SMPTE 170M), VSYNC is 3 lines (CEA-861 720x480i) and starts on an HSYNC leading edge in one field and half a line (+- one pixel) after one in the next, alternately, the field whose VSYNC starts mid-line is the one marked by the field flag (the framework's VGA_F1, which sys/ascal.vhd puts on the upper line of each pair and sys/video_cleaner.sv exempts from VSYNC re-alignment), CE_PIXEL is one constant period and each DE line is 640 pixels, centred on SMPTE 170M's active line (9.2 us after the sync leading edge, 52.66 us long) within one pixel and inside it; each field has 240 DE lines starting 15 lines after the end of VSYNC (CEA-861), half a line earlier in the flagged field, of which the first 20 and the last 20 are black and the middle 200 carry the picture (the 400 lines centred in the 480-line raster: (480 - 400) / 2 = 40 frame lines); the flagged field's picture lines are source lines 0, 2, .., 398 and the other field's 1, 3, .., 399, every pixel the source's own in order, from the source frame whose active area began last before the field, consecutive fields taking consecutive source frames; there is no FIFO re-centre or underflow; and the Native setting afterwards relocks the PLL to 2 x 400/19 MHz with the native picture back (2 clocks a pixel, 1696 a line, 440 lines a frame) and no field flag. FAIL-FIRST: before the 15 kHz output pc9821_video_out has no 15 kHz input and pc9821_vpll_ctl no 15 kHz request, so the bench cannot build; and with the cleaner re-aligning every VSYNC to HSYNC (its form before the interlace input), no VSYNC starts mid-line. In "Progressive 15kHz", switched on and off in mid-frame, every frame lasts one source frame and holds 279 whole lines (each within 0.5 % of the mean, the rate within 0.5 % of SMPTE 170M's, and every active DE line 784 pixels = 227.50 NTSC subcarrier cycles for half-cycle chroma phase inversion), every VSYNC starts on an HSYNC edge, the field flag stays low, and every frame's 200 picture lines are source lines 0, 2, .., 398 of the last source frame. Switched between the two forty times at random source lines, as `15kHz` does when a program changes MODE FF1 bit 4, and measured throughout: every line is 781 to 788 pixels, as in one setting or the other (no runt or long line); HSYNC is 4.7 us and VSYNC 3 lines, on an HSYNC edge or half a line after one; every field is within one line of the source frame; each setting is in use by the third VSYNC after the request; every picture line is the right source line of the last source frame; the scaler's field flag is low in every progressive frame. FAIL-FIRST: with the interlacer following the request at once and the progressive frame placed at line 263, pixel 0 (its form before `15kHz`), lines of other lengths appear at the switches.
//
// THE EXPECTED VALUES: the line rate, HSYNC width and active-line placement are SMPTE 170M's; the
// 3-line VSYNC and the 15-line back porch are CEA-861's 720(1440)x480i (V front 4, sync 3, back
// 15, 240 active); the field period is the source raster's frame (NP2kai's defsyncm24 at 400/19
// MHz); the vertical centring is the owner's: the 400-line picture centred in the 480-line
// raster. Nothing is read out of the DUT: the bench measures the output in picoseconds and video
// clocks and compares the source pixels it generated.

module tb_pc9821_tv15k_video;
  localparam integer SYS_HZ = 80_000_000;
  localparam real    DOT24  = 400.0e6 / 19.0;
  localparam real    FRAME_PS = 440.0 * 848.0 * 1.0e12 / DOT24;
  localparam real    FH_STD   = 4.5e6 / 286.0;
  localparam real    FSC_NTSC = 315.0e6 / 88.0;
  localparam real    HS_STD_PS = 4.7e6;
  localparam real    ACT_STD_START_PS = 9.2e6;
  localparam real    ACT_STD_LEN_PS   = 52.66e6;

  reg clk_sys = 1'b0;
  always #6250 clk_sys = ~clk_sys;
  reg clk50 = 1'b0;
  always #10000 clk50 = ~clk50;

  reg reset = 1'b1;
  initial begin repeat (8) @(posedge clk_sys); reset = 1'b0; end

  wire ce;
  pc9821_dot_ce #(.SYS_CLOCK_HZ(SYS_HZ)) dot_ce (.clk(clk_sys), .reset(reset), .c31(1'b0), .ce(ce));

  // gdcmastersync[1] 10 4E 07 25 07 07 90 65: 848 x 440, HFP 80 / HS 64, VFP 7 / VS 8 (programmable for non-standard raster checks).
  reg [9:0] HT = 10'd848, HA = 10'd640, HFP = 10'd80, HSW = 10'd64;
  reg [9:0] VT = 10'd440, VA = 10'd400, VFP = 10'd7, VSW = 10'd8;
  function automatic [11:0] colour(input [9:0] x, input [9:0] y, input [3:0] fr);
    colour = {x[3:0] ^ y[7:4], y[3:0] ^ x[7:4], fr ^ {x[9:8], y[9:8]}};
  endfunction
  reg [9:0] hx = '0, vy = '0;
  reg [3:0] fr = '0;
  reg       r_hs = 1'b1, r_vs = 1'b1, r_de = 1'b0;
  reg [7:0] r_r = '0, r_g = '0, r_b = '0;
  real      line0_ps [0:15];
  reg [11:0] c;
  always @(posedge clk_sys) if (ce) begin
    hx   <= (hx == HT - 1) ? 10'd0 : hx + 10'd1;
    if (hx == HT - 1) begin
      vy <= (vy == VT - 1) ? 10'd0 : vy + 10'd1;
      if (vy == VT - 1) fr <= fr + 1'd1;
    end
    if (hx == 0 && vy == 0) line0_ps[fr] = $realtime;
    c     = colour(hx, vy, fr);
    r_hs <= ~((hx >= HA + HFP) && (hx < HA + HFP + HSW));
    r_vs <= ~((vy >= VA + VFP) && (vy < VA + VFP + VSW));
    r_de <= (hx < HA) && (vy < VA);
    r_r  <= {c[11:8], c[11:8]};
    r_g  <= {c[7:4], c[7:4]};
    r_b  <= {c[3:0], c[3:0]};
  end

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

  reg  want15 = 1'b0;
  reg  prog = 1'b0;
  wire vclk_31, vclk_15, busy;
  pc9821_vpll_ctl #(.SETTLE(256), .STABLE(0)) vpll_ctl (
    .clk(clk50), .want_31k(1'b0), .want_15k(want15), .pll_locked(pll_locked),
    .mgmt_waitrequest(waitreq), .mgmt_write(mgmt_write), .mgmt_address(mgmt_address),
    .mgmt_writedata(mgmt_writedata), .pll_rst(), .vclk_31(vclk_31), .vclk_15(vclk_15), .busy(busy)
  );

  // ==== DUT ====
  wire       clk_video, ce_out, hs_v, vs_v, de_v, dbl_active, il_active, il_field, scaler_f1, fifo_ev;
  wire [7:0] r_v, g_v, b_v;
  pc9821_video_out #(.DBL_EN(1'b1), .TV_EN(1'b1)) dut (
    .clk_sys(clk_sys), .ce(ce),
    .r_in(r_r), .g_in(r_g), .b_in(r_b), .hs_in(r_hs), .vs_in(r_vs), .de_in(r_de),
    .dbl_on(1'b0), .prog_on(prog),
    .clk_vid(clk_vid), .vclk_31(vclk_31), .vclk_15(vclk_15), .vid_rst(busy),
    .clk_video(clk_video), .ce_out(ce_out),
    .r_out(r_v), .g_out(g_v), .b_out(b_v), .hs_out(hs_v), .vs_out(vs_v), .de_out(de_v),
    .dbl_active(dbl_active), .il_active(il_active), .scaler_f1(scaler_f1), .il_field(il_field), .vmode_31(), .fifo_ev(fifo_ev)
  );
  wire [7:0] r_out, g_out, b_out;
  wire       hs_out, vs_out, de_out;
  pc9821_video_cleaner cleaner (
    .clk_vid(clk_video), .ce_pix(ce_out), .R(r_v), .G(g_v), .B(b_v), .HSync(hs_v), .VSync(vs_v),
    .DE_in(de_v), .interlace(il_active), .f1(il_field),
    .VGA_R(r_out), .VGA_G(g_out), .VGA_B(b_out), .VGA_VS(vs_out), .VGA_HS(hs_out), .DE_out(de_out)
  );

  // ==== MEASUREMENT (on the cleaner's active-high outputs) ====
  reg      measure = 1'b0;
  reg      il_meas = 1'b0;
  longint  last_hs_clk = -1, hs_clk_lo, hs_clk_hi;
  longint  clk_n = 0, last_ce = -1, last_hs = -1, last_vs = -1, hs_rise = -1;
  real     clk_ps = 0.0, hs_rise_ps = 0.0, last_hs_ps = -1.0, last_vs_ps = -1.0, vs_rise_ps = 0.0;
  integer  ce_lo, ce_hi, n_ev, n_fields, n_lines2, pair_lo, pair_hi, field_bad, hsw_bad, vsw_bad;
  integer  vs_on_hs, vs_mid, vs_other, alt_bad, flag_bad, de_bad, centre_bad, px_bad, px_ok, black_bad, src_bad;
  integer  de_lines, de_line_px, de_px, de0_bad, prev_kind, act_nsc_bad;
  real     hs_period_ps [0:4095];
  integer  n_hs_per;
  real     de_first_ps, line_sum_ps;
  integer  prev_src, cur_src, cur_flag, cur_prog, last_per, n_prog, n_il, late, f1_bad, fr_far, req_age;
  longint  fr_lo, fr_hi, last_vs_clk = -1;
  reg      req_q = 1'b0, sw_meas = 1'b0;
  reg      hs_q = 1'b0, vs_q = 1'b0, de_q = 1'b0;
  real     vclk_ps = 0.0;

  task automatic clear;
    begin
      last_ce = -1; last_hs = -1; last_vs = -1; last_hs_ps = -1.0; last_vs_ps = -1.0;
      ce_lo = 1 << 30; ce_hi = 0; n_ev = 0; n_fields = 0; n_lines2 = 0; pair_lo = 1 << 30; pair_hi = -1;
      field_bad = 0; hsw_bad = 0; vsw_bad = 0; vs_on_hs = 0; vs_mid = 0; vs_other = 0; alt_bad = 0;
      flag_bad = 0; de_bad = 0; centre_bad = 0; px_bad = 0; px_ok = 0; black_bad = 0; src_bad = 0;
      de_lines = 0; de_line_px = 0; de_px = 0; de0_bad = 0; prev_kind = -1; n_hs_per = 0; line_sum_ps = 0.0; act_nsc_bad = 0;
      prev_src = -1; cur_src = -1; cur_flag = 0; hs_clk_lo = 1 << 30; hs_clk_hi = 0;
      cur_prog = prog; n_prog = 0; n_il = 0; late = 0; f1_bad = 0; fr_far = 0; fr_lo = 1 << 30; fr_hi = 0; last_vs_clk = -1;
    end
  endtask

  function automatic integer src_frame(input real t);
    integer i, best;
    real bt;
    best = -1; bt = -1.0;
    for (i = 0; i < 16; i++)
      if (line0_ps[i] < t && line0_ps[i] > bt) begin bt = line0_ps[i]; best = i; end
    return best;
  endfunction

  always @(posedge clk_video) begin
    clk_n = clk_n + 1;
    vclk_ps = $realtime - clk_ps;
    clk_ps = $realtime;
    if (measure && fifo_ev) n_ev = n_ev + 1;
    if (ce_out) begin
      if (measure) begin
        if (last_ce >= 0) begin
          if (integer'(clk_n - last_ce) < ce_lo) ce_lo = integer'(clk_n - last_ce);
          if (integer'(clk_n - last_ce) > ce_hi) ce_hi = integer'(clk_n - last_ce);
        end
        // HSYNC leading edge
        if (!hs_q && hs_out) begin
          if (last_hs_ps >= 0.0) begin
            hs_period_ps[n_hs_per % 4096] = $realtime - last_hs_ps;
            n_hs_per++;
            last_per = integer'(clk_n - last_hs_clk);
            if (clk_n - last_hs_clk < hs_clk_lo) hs_clk_lo = clk_n - last_hs_clk;
            if (clk_n - last_hs_clk > hs_clk_hi) hs_clk_hi = clk_n - last_hs_clk;
          end
          last_hs_clk = clk_n;
          last_hs_ps = $realtime;
          n_lines2++;
        end
        if (hs_q && !hs_out && last_hs_ps >= 0.0) begin
          if (($realtime - last_hs_ps) - HS_STD_PS > 0.1e6 || ($realtime - last_hs_ps) - HS_STD_PS < -0.1e6) hsw_bad++;
        end
        // VSYNC leading edge: a field starts
        if (!vs_q && vs_out) begin
          real off, hp;
          hp = (n_hs_per > 0) ? hs_period_ps[(n_hs_per - 1) % 4096] : 0.0;
          off = (!hs_q && hs_out) ? 0.0 : $realtime - last_hs_ps;
          if (last_vs_ps >= 0.0) begin
            if (($realtime - last_vs_ps) - FRAME_PS > vclk_ps || ($realtime - last_vs_ps) - FRAME_PS < -vclk_ps) field_bad++;
            if (de_lines != 240) de_bad++;
            n_fields++;
            if (n_fields % 2 == 0) begin
              if (n_lines2 < pair_lo) pair_lo = n_lines2;
              if (n_lines2 > pair_hi) pair_hi = n_lines2;
              n_lines2 = 0;
            end
          end else n_lines2 = 0;
          // kind 0: on an HSYNC leading edge; kind 1: half a line (+- one pixel) after one
          if (off < 0.5 * vclk_ps) begin
            vs_on_hs++;
            if (prev_kind == 0) alt_bad++;
            prev_kind = 0;
            if (il_field) flag_bad++;
          end else if (off - hp / 2.0 <= 4.0 * vclk_ps && off - hp / 2.0 >= -4.0 * vclk_ps) begin
            vs_mid++;
            if (prev_kind == 1) alt_bad++;
            prev_kind = 1;
            if (!il_field) flag_bad++;
          end else vs_other++;
          // A field's length in whole video clocks.
          if (last_vs_clk >= 0) begin
            if (clk_n - last_vs_clk < fr_lo) fr_lo = clk_n - last_vs_clk;
            if (clk_n - last_vs_clk > fr_hi) fr_hi = clk_n - last_vs_clk;
          end
          last_vs_clk = clk_n;
          req_age = (prog != req_q) ? 0 : req_age + 1;
          req_q = prog;
          last_vs_ps = $realtime;
          vs_rise_ps = $realtime;
          de_lines = 0;
          cur_flag = il_field;
          cur_src = src_frame($realtime);
          if (prev_src >= 0 && cur_src != ((prev_src + 1) % 16)) src_bad++;
          prev_src = cur_src;
        end
        if (vs_q && !vs_out && last_vs_ps >= 0.0) begin
          real w, hp;
          hp = hs_period_ps[(n_hs_per - 1) % 4096];
          w = $realtime - vs_rise_ps;
          // Progressive: lines differ by a pixel, three of them by up to two
          if (w - 3.0 * hp > ((prog || sw_meas) ? 8.5 : 4.0) * vclk_ps || w - 3.0 * hp < -((prog || sw_meas) ? 8.5 : 4.0) * vclk_ps) vsw_bad++;
        end
        // DE
        if (last_vs_ps >= 0.0 && il_meas) begin
          if (de_out && !de_q) begin
            real want, a0, centre, hp;
            hp = hs_period_ps[(n_hs_per - 1) % 4096];
            if (de_lines == 0) begin
              // A progressive frame's lines above DE are 781 pixels, an interlaced field's 785.
              cur_prog = last_per < 4 * 785;
              if (cur_prog) n_prog++; else n_il++;
              if (req_age >= 3 && cur_prog != prog) late++;
              if (scaler_f1 != (!cur_prog && !cur_flag)) f1_bad++;
              // 3 lines of VSYNC + 15 of back porch to the first DE line's HSYNC, half a line less in the flagged field
              want = (cur_flag ? 17.5 : 18.0) * hp;
              if ((last_hs_ps - vs_rise_ps) - want > (cur_prog ? 40.0 : 4.0) * vclk_ps ||
                  (last_hs_ps - vs_rise_ps) - want < -(cur_prog ? 40.0 : 4.0) * vclk_ps) de0_bad++;
            end else if (cur_prog) begin
              // Active DE lines in 240p: SMPTE 170M 227.5 NTSC subcarrier cycles/line (half-cycle phase inversion).
              real nsc;
              nsc = FSC_NTSC * hp / 1.0e12;
              if (nsc < 227.45 || nsc > 227.55) act_nsc_bad++;
            end
            // active centred on the standard's active line within one pixel, and inside it
            a0 = $realtime - last_hs_ps;
            centre = a0 + 320.0 * real'(ce_hi) * vclk_ps;
            if (centre - (ACT_STD_START_PS + ACT_STD_LEN_PS / 2.0) > 4.0 * vclk_ps ||
                centre - (ACT_STD_START_PS + ACT_STD_LEN_PS / 2.0) < -4.0 * vclk_ps) centre_bad++;
            if (a0 < ACT_STD_START_PS || a0 + 640.0 * real'(ce_hi) * vclk_ps > ACT_STD_START_PS + ACT_STD_LEN_PS) centre_bad++;
            de_line_px = 0;
          end
          if (de_out) begin
            integer pl, k, y;
            reg [11:0] w;
            pl = de_lines;
            if (pl >= 20 && pl < 220 && cur_src >= 0) begin
              k = pl - 20;
              y = 2 * k + ((cur_flag != 0 || cur_prog != 0) ? 0 : 1);
              w = colour(10'(de_line_px), 10'(y), 4'(cur_src));
              if (r_out == {w[11:8], w[11:8]} && g_out == {w[7:4], w[7:4]} && b_out == {w[3:0], w[3:0]}) px_ok++;
              else begin
                if (px_bad < 8) $display("  px mismatch field flag %0d line %0d x %0d: got %02x%02x%02x want src frame %0d line %0d", cur_flag, pl, de_line_px, r_out, g_out, b_out, cur_src, y);
                px_bad++;
              end
            end else if (r_out != 0 || g_out != 0 || b_out != 0) black_bad++;
            de_line_px++;
          end
          if (!de_out && de_q) begin
            if (de_line_px != 640) de_bad++;
            de_lines++;
          end
        end
        if (de_out && (hs_out || vs_out)) de_bad++;
      end
      hs_q <= hs_out;
      vs_q <= vs_out;
      de_q <= de_out;
      last_ce = clk_n;
    end
  end

  initial begin
    #(4.0e12);
    $fatal(1, "TB_PC9821_TV15K_VIDEO: watchdog (4 s simulated)");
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
      while (busy || vclk_15 != want15) @(posedge clk50);
      wait_frames(3);
    end
  endtask

  real mean_line, fh, lo_l, hi_l;
  integer i;
  reg [31:0] seed;
  initial begin
    for (i = 0; i < 16; i++) line0_ps[i] = -1.0;
    wait_settled();
    want15 = 1'b1;
    wait_settled();
    measure = 1'b1; il_meas = 1'b1; clear();
    wait_frames(25);
    @(posedge vs_out);
    @(posedge clk_video);
    measure = 1'b0; il_meas = 1'b0;
    line_sum_ps = 0.0; lo_l = 1.0e30; hi_l = 0.0;
    for (i = 0; i < n_hs_per && i < 4096; i++) begin
      line_sum_ps += hs_period_ps[i];
      if (hs_period_ps[i] < lo_l) lo_l = hs_period_ps[i];
      if (hs_period_ps[i] > hi_l) hi_l = hs_period_ps[i];
    end
    mean_line = FRAME_PS * 2.0 / real'(pair_hi);
    fh = 1.0e12 / mean_line;
    check(il_active && vclk_15, "15 kHz: the PLL is in its 15 kHz setting and the interlacer drives the port");
    check((fout() - 75.0 / 32.0 * DOT24) / (75.0 / 32.0 * DOT24) * 1.0e6 < 0.05 &&
          (fout() - 75.0 / 32.0 * DOT24) / (75.0 / 32.0 * DOT24) * 1.0e6 > -0.05,
          $sformatf("15 kHz: the PLL is at 75/32 x 400/19 MHz within 0.05 ppm, so 32 reads in 75 clocks are the dot rate (%.6f Hz)", fout()));
    check(n_fields >= 24 && field_bad == 0,
          $sformatf("15 kHz: every one of %0d fields lasts one source frame (%.3f us) within one video clock (%0d off)", n_fields, FRAME_PS / 1.0e6, field_bad));
    check(pair_lo == 557 && pair_hi == 557, $sformatf("15 kHz: every two fields hold 557 lines, an odd count (%0d..%0d)", pair_lo, pair_hi));
    check((fh - FH_STD) / FH_STD < 0.002 && (fh - FH_STD) / FH_STD > -0.002,
          $sformatf("15 kHz: line rate %.2f Hz within 0.2 %% of SMPTE 170M's %.2f Hz", fh, FH_STD));
    check(lo_l > mean_line * 0.995 && hi_l < mean_line * 1.005,
          $sformatf("15 kHz: every line %.3f..%.3f us, within 0.5 %% of the mean %.3f us", lo_l / 1.0e6, hi_l / 1.0e6, mean_line / 1.0e6));
    check(hsw_bad == 0 && n_hs_per > 1000, $sformatf("15 kHz: every HSYNC 4.7 us +- 0.1 us (%0d off of %0d)", hsw_bad, n_hs_per));
    check(vsw_bad == 0, $sformatf("15 kHz: every VSYNC 3 lines within one pixel (%0d off)", vsw_bad));
    check(vs_on_hs >= 12 && vs_mid >= 12 && alt_bad == 0 && vs_other == 0,
          $sformatf("15 kHz: VSYNC alternately on an HSYNC edge (%0d) and half a line after one (%0d), never twice the same (%0d)", vs_on_hs, vs_mid, alt_bad));
    check(flag_bad == 0, $sformatf("15 kHz: the field flag is set exactly in the fields whose VSYNC starts mid-line (%0d wrong)", flag_bad));
    check(ce_lo == ce_hi && ce_lo > 0, $sformatf("15 kHz: CE_PIXEL one constant period (%0d..%0d clocks)", ce_lo, ce_hi));
    check(de_bad == 0, $sformatf("15 kHz: 240 DE lines a field of 640 pixels each, none inside a sync (%0d off)", de_bad));
    check(centre_bad == 0, $sformatf("15 kHz: the active line centred on SMPTE 170M's within one pixel (%0d off)", centre_bad));
    check(de0_bad == 0, $sformatf("15 kHz: the first DE line 18 lines after the VSYNC edge, 17.5 in the flagged field (%0d off)", de0_bad));
    check(black_bad == 0, $sformatf("15 kHz: the 20 DE lines above and below the picture are black (%0d pixels not)", black_bad));
    check(px_bad == 0 && px_ok >= 24 * 200 * 640,
          $sformatf("15 kHz: every picture pixel is source line 2k (flagged field) or 2k+1 of the last source frame (%0d ok, %0d bad)", px_ok, px_bad));
    check(src_bad == 0, $sformatf("15 kHz: consecutive fields take consecutive source frames (%0d skips)", src_bad));
    check(n_ev == 0, $sformatf("15 kHz: no FIFO re-centre or underflow (%0d)", n_ev));

    // Progressive, switched on in mid-frame: 200-line software draws lines 2k, and every frame shows just those.
    @(posedge clk_sys);
    while (vy != 10'd123) @(posedge clk_sys);
    prog = 1'b1;
    wait_frames(3);
    measure = 1'b1; il_meas = 1'b1; clear();
    wait_frames(25);
    @(posedge vs_out);
    @(posedge clk_video);
    measure = 1'b0; il_meas = 1'b0;
    lo_l = 1.0e30; hi_l = 0.0;
    for (i = 0; i < n_hs_per && i < 4096; i++) begin
      if (hs_period_ps[i] < lo_l) lo_l = hs_period_ps[i];
      if (hs_period_ps[i] > hi_l) hi_l = hs_period_ps[i];
    end
    mean_line = FRAME_PS * 2.0 / real'(pair_hi);
    fh = 1.0e12 / mean_line;
    check(n_fields >= 24 && field_bad == 0,
          $sformatf("Progressive: every one of %0d frames lasts one source frame within one video clock (%0d off)", n_fields, field_bad));
    check(pair_lo == 558 && pair_hi == 558, $sformatf("Progressive: every frame holds 279 whole lines (%0d..%0d in two)", pair_lo, pair_hi));
    check(act_nsc_bad == 0, $sformatf("Progressive: every active DE line holds 227.5 +- 0.05 NTSC subcarrier cycles (%0d off)", act_nsc_bad));
    check((fh - FH_STD) / FH_STD < 0.005 && (fh - FH_STD) / FH_STD > -0.005,
          $sformatf("Progressive: line rate %.2f Hz within 0.5 %% of SMPTE 170M's %.2f Hz", fh, FH_STD));
    check(lo_l > mean_line * 0.995 && hi_l < mean_line * 1.005,
          $sformatf("Progressive: every line %.3f..%.3f us, within 0.5 %% of the mean %.3f us", lo_l / 1.0e6, hi_l / 1.0e6, mean_line / 1.0e6));
    check(hsw_bad == 0 && vsw_bad == 0, $sformatf("Progressive: HSYNC 4.7 us +- 0.1 us, VSYNC 3 lines (%0d, %0d off)", hsw_bad, vsw_bad));
    check(vs_on_hs >= 24 && vs_mid == 0 && vs_other == 0 && !il_field,
          $sformatf("Progressive: every VSYNC on an HSYNC edge (%0d, %0d, %0d), no field flag", vs_on_hs, vs_mid, vs_other));
    check(ce_lo == ce_hi && de_bad == 0 && centre_bad == 0 && de0_bad == 0 && black_bad == 0,
          $sformatf("Progressive: one pixel period, 240 centred DE lines of 640 pixels, black outside the picture (%0d, %0d, %0d, %0d off)", de_bad, centre_bad, de0_bad, black_bad));
    check(px_bad == 0 && px_ok >= 24 * 200 * 640 && src_bad == 0,
          $sformatf("Progressive: every frame is source lines 0, 2, .., 398 of the last source frame (%0d ok, %0d bad, %0d skips)", px_ok, px_bad, src_bad));
    check(n_ev == 0, $sformatf("Progressive: no FIFO re-centre or underflow (%0d)", n_ev));

    // Back to interlaced in mid-frame.
    while (vy != 10'd321) @(posedge clk_sys);
    prog = 1'b0;
    wait_frames(3);
    measure = 1'b1; il_meas = 1'b1; clear();
    wait_frames(5);
    @(posedge vs_out);
    @(posedge clk_video);
    measure = 1'b0; il_meas = 1'b0;
    check(pair_lo == 557 && pair_hi == 557 && alt_bad == 0 && flag_bad == 0 && px_bad == 0 && px_ok >= 4 * 200 * 640,
          $sformatf("Interlaced again: 557 lines in two fields, alternating, every pixel right (%0d..%0d, %0d, %0d, %0d bad)", pair_lo, pair_hi, alt_bad, flag_bad, px_bad));

    // Switched back and forth at random source lines, as the 15kHz setting does when a program changes MODE FF1 bit 4,
    // and measured throughout: the output stays one valid 15 kHz signal.
    measure = 1'b1; il_meas = 1'b1; sw_meas = 1'b1; clear();
    seed = 32'h1234_5678;
    for (i = 0; i < 40; i++) begin
      seed = seed * 32'd1664525 + 32'd1013904223;
      wait_frames(1 + integer'(seed[31:30]));
      while (vy != 10'(seed[17:8] % 10'd440)) @(posedge clk_sys);
      prog = ~prog;
    end
    wait_frames(4);
    @(posedge vs_out);
    @(posedge clk_video);
    measure = 1'b0; il_meas = 1'b0; sw_meas = 1'b0;
    check(hs_clk_lo >= 4 * 781 && hs_clk_hi <= 4 * 788 && n_hs_per > 20000,
          $sformatf("Switching: every line 781 to 788 pixels, as in either setting: no runt or long line (%0d..%0d clocks)", hs_clk_lo, hs_clk_hi));
    check(hsw_bad == 0 && vsw_bad == 0 && vs_other == 0,
          $sformatf("Switching: HSYNC 4.7 us, VSYNC 3 lines and on an HSYNC edge or half a line after one (%0d, %0d, %0d off)", hsw_bad, vsw_bad, vs_other));
    check(fr_lo >= 874500 - 3152 && fr_hi <= 874500 + 3152,
          $sformatf("Switching: every field within one line of the source frame (%0d..%0d clocks)", fr_lo, fr_hi));
    check(n_prog >= 30 && n_il >= 30 && late == 0,
          $sformatf("Switching: %0d progressive frames and %0d fields, each setting in use by the third VSYNC after the request (%0d late)", n_prog, n_il, late));
    check(ce_lo == ce_hi && de_bad == 0 && centre_bad == 0 && de0_bad == 0 && black_bad == 0,
          $sformatf("Switching: one pixel period, 240 centred DE lines of 640 pixels, black outside the picture (%0d, %0d, %0d, %0d off)", de_bad, centre_bad, de0_bad, black_bad));
    check(px_bad == 0 && px_ok >= 60 * 200 * 640 && src_bad == 0,
          $sformatf("Switching: every picture line the right source line of the last source frame (%0d ok, %0d bad, %0d skips)", px_ok, px_bad, src_bad));
    check(f1_bad == 0, $sformatf("Switching: the scaler's field flag low in every progressive frame and in field 0 (%0d wrong)", f1_bad));
    check(n_ev == 0, $sformatf("Switching: no FIFO re-centre or underflow (%0d)", n_ev));
    prog = 1'b0;
    wait_frames(3);

    // ---- V-RTL-21: non-standard 24 kHz rasters (640x448 / 488-line and 420-line) in 15 kHz mode ----
    // Must keep clean 15 kHz VSYNC spacing (no double VSYNCs / runt fields), intact 240x640 DE lines,
    // and valid HSYNC line lengths (781..788 px), without corrupting output framing.
    VT = 10'd488; VA = 10'd448; VFP = 10'd8; VSW = 10'd8;
    wait_frames(2);
    measure = 1'b1; il_meas = 1'b1; clear();
    wait_frames(8);
    @(posedge vs_out);
    @(posedge clk_video);
    measure = 1'b0; il_meas = 1'b0;
    check(n_fields >= 6 && fr_lo >= 4 * 270 * 781 && fr_hi <= 4 * 290 * 788,
          $sformatf("V-RTL-21 640x448 (488-line): clean VSYNC spacing, no double VSYNC or runt field (%0d fields, %0d..%0d clks)", n_fields, fr_lo, fr_hi));
    check(hs_clk_lo >= 4 * 781 && hs_clk_hi <= 4 * 788 && hsw_bad == 0 && vsw_bad == 0 && vs_other == 0 && alt_bad == 0,
          $sformatf("V-RTL-21 640x448 (488-line): clean HSYNC/VSYNC timing (line %0d..%0d clks, hsw=%0d, vsw=%0d, other=%0d, alt=%0d)", hs_clk_lo, hs_clk_hi, hsw_bad, vsw_bad, vs_other, alt_bad));
    check(de_bad == 0 && de0_bad == 0,
          $sformatf("V-RTL-21 640x448 (488-line): intact 240 DE lines x 640 px per field (de_bad=%0d, de0_bad=%0d)", de_bad, de0_bad));

    VT = 10'd420; VA = 10'd400; VFP = 10'd5; VSW = 10'd8;
    wait_frames(2);
    measure = 1'b1; il_meas = 1'b1; clear();
    wait_frames(8);
    @(posedge vs_out);
    @(posedge clk_video);
    measure = 1'b0; il_meas = 1'b0;
    check(n_fields >= 6 && fr_lo >= 4 * 270 * 781 && fr_hi <= 4 * 290 * 788,
          $sformatf("V-RTL-21 420-line: clean VSYNC spacing, no runt field (%0d fields, %0d..%0d clks)", n_fields, fr_lo, fr_hi));
    check(hs_clk_lo >= 4 * 781 && hs_clk_hi <= 4 * 788 && hsw_bad == 0 && vsw_bad == 0 && vs_other == 0 && alt_bad == 0,
          $sformatf("V-RTL-21 420-line: clean HSYNC/VSYNC timing (line %0d..%0d clks, hsw=%0d, vsw=%0d, other=%0d, alt=%0d)", hs_clk_lo, hs_clk_hi, hsw_bad, vsw_bad, vs_other, alt_bad));
    check(de_bad == 0 && de0_bad == 0,
          $sformatf("V-RTL-21 420-line: intact 240 DE lines x 640 px per field (de_bad=%0d, de0_bad=%0d)", de_bad, de0_bad));

    // Restore standard 640x400 / 848x440 before Native return check.
    VT = 10'd440; VA = 10'd400; VFP = 10'd7; VSW = 10'd8;
    wait_frames(2);

    want15 = 1'b0;
    wait_settled();
    check(!vclk_15 && (fout() - 2.0 * DOT24) / (2.0 * DOT24) * 1.0e6 < 0.05 &&
          (fout() - 2.0 * DOT24) / (2.0 * DOT24) * 1.0e6 > -0.05,
          $sformatf("Native again: the PLL is at 2 x 400/19 MHz within 0.05 ppm (%.6f Hz)", fout()));
    measure = 1'b1; clear();
    wait_frames(4);
    @(posedge vs_out);
    measure = 1'b0;
    check(!il_active && !il_field && ce_lo == 2 && ce_hi == 2 && n_fields >= 3 && field_bad == 0 && vs_mid == 0 && vs_other == 0,
          $sformatf("Native again: 2 clocks a pixel (%0d..%0d), one frame per source frame, every VSYNC on an HSYNC edge, no field flag", ce_lo, ce_hi));
    check(pair_lo == 880 && pair_hi == 880, $sformatf("Native again: 440 lines a frame (%0d..%0d in two)", pair_lo, pair_hi));
    check(hs_clk_lo == 1696 && hs_clk_hi == 1696, $sformatf("Native again: 1696 clocks a line (%0d..%0d)", hs_clk_lo, hs_clk_hi));

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_TV15K_VIDEO: %0d check(s) failed", errors);
    $display("TB_PC9821_TV15K_VIDEO: PASS");
    $finish;
  end
endmodule
