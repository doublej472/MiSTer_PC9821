`timescale 1ps/1ps

// tb_pc9821_vsync_cut - the doubled VSYNC is 3 doubled lines in every frame, the transient ones too.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_VSYNC_CUT: through the real pc9821_video_out with the line doubler on (clk_sys 100 MHz, a dot enable every 4th clock, clk_vid at 2 x the dot rate), a CRTC-like raster whose VSYNC changes on the HSYNC leading edge (pc9821_crtc.sv) comes out with every doubled VSYNC starting on a doubled HSYNC leading edge and ending on the third one after it, so it lasts exactly 3 doubled lines (docs/dev/video-clock.md "Doubled VSYNC length": the doubled VSYNC "lasts 3 doubled lines"), or the whole replayed pulse when that is shorter (a 1-line GDC VSYNC gives 2 doubled lines): at line lengths of 848, 700 and 1000 dots with 1, 2, 8 and 16-line GDC VSYNCs, and in the frames where the guest rewrites the line length (848 -> 700 -> 848 -> 1000 -> 848) on the line before VSYNC or on any of the first two VSYNC lines, where the doubled lines inside the pulse change length; and through pc9821_video_cleaner as z486_mister.sv wires it (VSYNC re-timed to the HSYNC leading edge), the VSYNC the monitor gets spans exactly 3 HSYNC leading edges (2 for a 1-line GDC VSYNC) in all those frames and also for a raster whose VSYNC changes at the start of the line (tb_pc9821_hdmi_ce's), so the doubled VSYNC falls mid-line: 1, 2, 8 and 16-line VSYNCs at 848, 700 and 1000 dots and line-length rewrites on the first VSYNC line; FAIL-FIRST, the cut that re-measured the line period (dv_lc/dv_lp/dv_vc) missed its equality when a line inside the pulse shortened, carrying the whole replayed 16-line VSYNC in that frame, and ended the pulse off a doubled HSYNC edge when one lengthened, and the cut that ended on the third doubled HSYNC fall after a mid-line VSYNC fall gave the cleaner 2-line VSYNCs where 3 were due.
//
// ==== DUT ====
// ==== STIMULUS ====
// ==== CHECKS ====
// ==== VERDICT ====

module tb_pc9821_vsync_cut;
  reg clk_sys = 1'b0;
  always #5_000 clk_sys = ~clk_sys;
  reg clk_vid = 1'b0;
  initial begin #3_000; forever #10_000 clk_vid = ~clk_vid; end

  reg [1:0] cediv = '0;
  always @(posedge clk_sys) cediv <= cediv + 2'd1;
  wire ce = (cediv == 2'd3);

  // ==== STIMULUS ====
  // VSYNC changes on the HSYNC leading edge: pc9821_crtc.sv `wire [9:0] vline_hs = (hdot < HS_ON) ? vline : ...`.
  integer HT = 848, HA = 640, HS_ON = 720, HS_OFF = 784;
  integer VS_ON = 87, VS_OFF = 95;
  localparam integer VT = 120, VA = 80;
  integer hx = 0, vy = 0, vline_hs;
  reg     s_hs = 1'b1, s_vs = 1'b1, s_de = 1'b0;
  // vs_mid: VSYNC changes at the start of the line instead (tb_pc9821_hdmi_ce's raster), mid doubled line.
  reg     vs_mid = 1'b0;
  integer frames_in = 0;
  always @(posedge clk_sys) if (ce) begin
    vline_hs = (hx < HS_ON) ? vy : ((vy == VT - 1) ? 0 : vy + 1);
    s_hs <= ~((hx >= HS_ON) && (hx < HS_OFF));
    s_vs <= vs_mid ? ~((vy >= VS_ON) && (vy < VS_OFF)) : ~((vline_hs >= VS_ON) && (vline_hs < VS_OFF));
    s_de <= (hx < HA) && (vy < VA);
    if (hx >= HT - 1) begin
      hx = 0;
      if (vy == VT - 1) begin vy = 0; frames_in = frames_in + 1; end else vy = vy + 1;
    end else hx = hx + 1;
  end

  reg vid_rst = 1'b1;
  initial begin repeat (20) @(posedge clk_vid); vid_rst = 1'b0; end

  wire       clk_video, ce_out, hs_out, vs_out, de_out, dbl_active, fifo_ev;
  wire [7:0] r_out, g_out, b_out;
  // ==== DUT ====
  pc9821_video_out #(.DBL_EN(1'b1), .TV_EN(1'b0)) dut (
    .clk_sys(clk_sys), .ce(ce),
    .r_in(8'd0), .g_in(8'd0), .b_in(8'd0), .hs_in(s_hs), .vs_in(s_vs), .de_in(s_de),
    .dbl_on(1'b1),
    .clk_vid(clk_vid), .vclk_31(1'b0), .vclk_15(1'b0), .vid_rst(vid_rst),
    .clk_video(clk_video), .ce_out(ce_out),
    .r_out(r_out), .g_out(g_out), .b_out(b_out), .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out),
    .dbl_active(dbl_active), .il_active(), .scaler_f1(), .il_field(), .vmode_31(), .fifo_ev(fifo_ev)
  );
  // z486_mister.sv's cleaner: VSYNC re-timed to the HSYNC leading edge, the stream the monitor gets.
  wire       c_hs, c_vs, c_de;
  wire [7:0] c_r, c_g, c_b;
  pc9821_video_cleaner cleaner (
    .clk_vid(clk_video), .ce_pix(ce_out), .R(r_out), .G(g_out), .B(b_out), .HSync(hs_out), .VSync(vs_out),
    .DE_in(de_out), .interlace(1'b0), .f1(1'b0),
    .VGA_R(c_r), .VGA_G(c_g), .VGA_B(c_b), .VGA_VS(c_vs), .VGA_HS(c_hs), .DE_out(c_de)
  );

  // ==== CHECKS ====
  integer errors = 0, n_pulses = 0, n_trans = 0, want_lines = 3;
  integer hs_in_vs = 0, vs_clocks = 0, n_fifo_ev = 0;
  always @(posedge clk_vid) if (checking && fifo_ev) n_fifo_ev = n_fifo_ev + 1;
  reg     hq = 1'b1, vq = 1'b1, checking = 1'b0, trans = 1'b0;
  always @(posedge clk_video) begin
    hq <= hs_out;
    vq <= vs_out;
    if (checking && dbl_active && !vs_mid) begin
      if (vq && !vs_out) begin
        if (!(hq && !hs_out)) begin
          errors = errors + 1;
          $display("FAIL CHK-1 a doubled VSYNC fall off a doubled HSYNC leading edge");
        end
        hs_in_vs = 0;
        vs_clocks = 1;
      end else if (!vq && !vs_out) begin
        vs_clocks = vs_clocks + 1;
        if (hq && !hs_out) hs_in_vs = hs_in_vs + 1;
      end else if (!vq && vs_out) begin
        if (hq && !hs_out) hs_in_vs = hs_in_vs + 1;
        n_pulses = n_pulses + 1;
        if (trans) n_trans = n_trans + 1;
        if (!(hq && !hs_out) || hs_in_vs != want_lines) begin
          errors = errors + 1;
          $display("FAIL CHK-2 HT %0d, GDC VSYNC %0d lines%s: the doubled VSYNC lasted %0d clocks over %0d doubled HSYNC leading edges, ending %s one (want it to end on the %0d-th)",
                   HT, VS_OFF - VS_ON, trans ? " (line length rewritten in this pulse)" : "", vs_clocks,
                   hs_in_vs, (hq && !hs_out) ? "on" : "off", want_lines);
        end
      end
    end
  end

  // The cleaner's VSYNC (active high) spans want_lines of its HSYNC leading edges, in both rasters.
  integer c_lines = 0, c_pulses = 0, c_mid = 0;
  reg     chq = 1'b0, cvq = 1'b0, c_seen = 1'b0;
  always @(posedge clk_video) begin
    chq <= c_hs;
    cvq <= c_vs;
    if (!checking || !dbl_active) c_seen <= 1'b0;
    else begin
      if (!chq && c_hs && c_vs) c_lines = c_lines + 1;
      if (!cvq && c_vs) begin
        c_seen <= 1'b1;
        c_lines = (!chq && c_hs) ? 1 : 0;
      end
      if (cvq && !c_vs && c_seen) begin
        c_pulses = c_pulses + 1;
        if (vs_mid) c_mid = c_mid + 1;
        if (c_lines != want_lines) begin
          errors = errors + 1;
          $display("FAIL CHK-4 HT %0d, GDC VSYNC %0d lines, VSYNC %0s%0s: the cleaner's VSYNC spans %0d HSYNC leading edges (want %0d)",
                   HT, VS_OFF - VS_ON, vs_mid ? "at the line start" : "on the HSYNC leading edge",
                   trans ? " (line length rewritten in this pulse)" : ",", c_lines, want_lines);
        end
      end
    end
  end

  task automatic frames(input integer n);
    integer f0;
    begin
      f0 = frames_in;
      wait (frames_in == f0 + n);
    end
  endtask

  task automatic set_line(input integer ht);
    begin
      HT = ht; HA = ht * 640 / 848; HS_ON = ht * 720 / 848; HS_OFF = HS_ON + 64;
    end
  endtask

  // Rewrite the line length on GDC line VS_ON + dl, at dot hx0; the pulse it lands in is a transient.
  task automatic rewrite_at(input integer dl, input integer h0, input integer ht);
    begin
      wait (vy == VS_ON + dl && hx == h0);
      @(negedge clk_sys);
      set_line(ht);
      trans = 1'b1;
      frames(1);
      trans = 1'b0;
      frames(1);
    end
  endtask

  integer dl;
  initial begin
    frames(3);
    checking = 1'b1;
    frames(3);
    VS_OFF = VS_ON + 16; frames(3);
    VS_OFF = VS_ON + 2;  frames(3);
    want_lines = 2; VS_OFF = VS_ON + 1; frames(3);
    want_lines = 3; VS_OFF = VS_ON + 8;
    set_line(700);  frames(3);
    set_line(1000); frames(3);
    set_line(848);  frames(3);
    VS_OFF = VS_ON + 16;
    for (dl = -1; dl <= 1; dl = dl + 1) begin
      rewrite_at(dl, 10, 700);
      rewrite_at(dl, 10, 848);
      rewrite_at(dl, 10, 1000);
      rewrite_at(dl, 10, 848);
    end

    // VSYNC at the line start: the doubled VSYNC falls mid-line and the cleaner takes it at the next HSYNC.
    wait (vy == 2);
    vs_mid = 1'b1;
    frames(3);
    VS_OFF = VS_ON + 8;  frames(3);
    VS_OFF = VS_ON + 2;  frames(3);
    want_lines = 2; VS_OFF = VS_ON + 1; frames(3);
    want_lines = 3; VS_OFF = VS_ON + 16;
    set_line(700);  frames(3);
    set_line(1000); frames(3);
    set_line(848);  frames(3);
    rewrite_at(0, 10, 700);
    rewrite_at(0, 10, 848);

    // ==== VERDICT ====
    $display("TB_PC9821_VSYNC_CUT: %0d doubled VSYNC pulses checked, %0d in transient frames, %0d FIFO events; %0d cleaner VSYNC pulses, %0d with VSYNC at the line start",
             n_pulses, n_trans, n_fifo_ev, c_pulses, c_mid);
    if (n_pulses < 30 || n_trans < 12 || c_pulses < 50 || c_mid < 15) begin
      errors = errors + 1;
      $display("FAIL CHK-3 the run was vacuous");
    end
    if (errors != 0) $fatal(1, "TB_PC9821_VSYNC_CUT: FAIL (%0d errors)", errors);
    $display("TB_PC9821_VSYNC_CUT: PASS");
    $finish;
  end

  initial begin
    #2s;
    $fatal(1, "TB_PC9821_VSYNC_CUT: watchdog expired");
  end
endmodule
