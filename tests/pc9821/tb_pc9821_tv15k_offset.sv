`timescale 1ps/1ps

// ==== WHAT THIS PROVES ====
// The 15 kHz interlacer's horizontal and vertical picture offsets (pc9821_interlacer h_off/v_off, through pc9821_video_cleaner and pc9821_hdmi_ce) centre the picture on 15 kHz CRTs without disturbing sync, NTSC line length, interlace parity, ring safety or HDMI framing: H-offset shifts ACT_PX0 by -12..+16 px in 2-px steps (480i and 240p, keeping 640-px DE, 784-px 240p DE lines and HBP >= 48 px); V-offset shifts VSYNC by -8..+7 field lines including frame-boundary wrap (+2) while keeping 3-line VSYNC, Field 1 mid-line VGA_VS at pixel 393, alternating field parity, 200x640 HDMI pixels per field, and bit-exact pixels; mid-frame changes latch cleanly at the next frame start.

module tb_pc9821_tv15k_offset;
  initial begin
    #5_000_000_000_000;
    $fatal(1, "TB_PC9821_TV15K_OFFSET: watchdog timeout");
  end
  reg clk = 1'b0;
  always #10133 clk = ~clk; // ~49.342 MHz

  // 32-of-75 source dot enable (matches pc9821_video_out 15 kHz)
  reg  [6:0] vacc = 7'd0;
  wire [7:0] vsum = {1'b0, vacc} + 8'd32;
  wire ce = (vsum >= 8'd75);
  always @(posedge clk) vacc <= ce ? 7'(vsum - 8'd75) : vsum[6:0];

  // BIOS 24 kHz 848x440 (640x400 active)
  localparam [9:0] HT = 10'd848, HA = 10'd640, VT = 10'd440, VA = 10'd400;
  localparam [9:0] VFP = 10'd7, VSW = 10'd8;
  reg [9:0] hx = 10'd0, vy = 10'd0;
  reg       r_vs = 1'b1, r_de = 1'b0;
  reg [3:0] r_r = 4'd0, r_g = 4'd0, r_b = 4'd0;

  function automatic [11:0] pix_at(input [9:0] x, input [9:0] y);
    pix_at = {x[3:0] ^ y[7:4], y[3:0], x[7:4] ^ y[3:0]};
  endfunction

  reg [11:0] c_now;
  always @(posedge clk) if (ce) begin
    hx <= (hx == HT - 10'd1) ? 10'd0 : hx + 10'd1;
    if (hx == HT - 10'd1) vy <= (vy == VT - 10'd1) ? 10'd0 : vy + 10'd1;
    c_now = pix_at(hx, vy);
    r_vs <= ~((vy >= VA + VFP) && (vy < VA + VFP + VSW));
    r_de <= (hx < HA) && (vy < VA);
    r_r  <= c_now[11:8];
    r_g  <= c_now[7:4];
    r_b  <= c_now[3:0];
  end

  // ==== DUT ====
  reg       prog = 1'b0;
  reg [3:0] h_off = 4'd0;
  reg [3:0] v_off = 4'd0;
  wire      ce_out, hs_out, vs_out, de_out, field, prog_out;
  wire [7:0] r_out, g_out, b_out;

  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_interlacer #(.POOL(1'b0)) dut (
    .clk(clk), .ce(ce), .r_in(r_r), .g_in(r_g), .b_in(r_b),
    .vs_in(r_vs), .de_in(r_de), .prog(prog), .deflicker(2'd0),
    .h_off(h_off), .v_off(v_off),
    .prog_out(prog_out), .ce_out(ce_out),
    .r_out(r_out), .g_out(g_out), .b_out(b_out),
    .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out), .field(field),
    .pool_own(1'b0), .pool_we(1'b0), .pool_waddr(11'd0), .pool_wdata(27'd0),
    .pool_raddr(11'd0), .pool_q()
  );
  /* verilator lint_on PINCONNECTEMPTY */

  wire [7:0] clean_r, clean_g, clean_b;
  wire       clean_hs, clean_vs, clean_de;
  pc9821_video_cleaner cleaner (
    .clk_vid(clk), .ce_pix(ce_out),
    .R(r_out), .G(g_out), .B(b_out),
    .HSync(hs_out), .VSync(vs_out), .DE_in(de_out),
    .interlace(1'b1), .f1(field),
    .VGA_R(clean_r), .VGA_G(clean_g), .VGA_B(clean_b),
    .VGA_VS(clean_vs), .VGA_HS(clean_hs), .DE_out(clean_de)
  );

  wire hdmi_ce, hdmi_vs;
  pc9821_hdmi_ce hdmi_mask (
    .clk(clk), .ce(ce_out), .hs(clean_hs), .vs(clean_vs), .de(clean_de),
    .dbl(1'b0), .il(1'b1), .ce_out(hdmi_ce), .vs_frame(hdmi_vs)
  );

  // Per-field telemetry sampled on clean_* (active-high HS/VS after video_cleaner)
  reg        chs_q = 1'b0, cvs_q = 1'b0, cde_q = 1'b0;
  integer    px_in_line = 0;
  integer    lines_since_vs = 0;
  integer    vs_start_px = 0, vs_end_px = 0, vs_lines = 0;
  integer    first_de_line = -1;
  integer    de_start_min = 9999, de_start_max = -1;
  integer    de_width_min = 9999, de_width_max = -1;
  integer    de_linelen_min = 9999, de_linelen_max = -1;
  integer    de_x = 0, de_ln = 0;
  integer    pix_bad = 0;
  integer    cap_field = 0;
  reg        line_had_de = 1'b0;
  reg        vs_seen_in_field = 1'b0;

  // Latched summary of last completed field (at clean_vs rising edge)
  integer    m_field, m_vs_start_px, m_vs_end_px, m_vs_lines, m_first_de_line;
  integer    m_de_start_min, m_de_start_max, m_de_width_min, m_de_width_max;
  integer    m_de_linelen_min, m_de_linelen_max, m_de_lines, m_hdmi_pix, m_pix_bad;
  integer    field_seq = 0;

  // Note: clean_* lags interlacer by 1 ce_out; track interlacer's field delayed by 1 ce_out too
  reg        f_d1 = 1'b0;
  integer    h_cnt_cur = 0;

  always @(posedge clk) begin
    if (hdmi_ce && clean_de) h_cnt_cur <= h_cnt_cur + 1;
    if (ce_out) begin
      // Measure line length on HSYNC rise (px_in_line is 0-indexed, so total pixels = px_in_line + 1)
      if (clean_hs && !chs_q) begin
        if (line_had_de) begin
          if (px_in_line + 1 < de_linelen_min) de_linelen_min = px_in_line + 1;
          if (px_in_line + 1 > de_linelen_max) de_linelen_max = px_in_line + 1;
        end
        px_in_line = 0;
        line_had_de = 1'b0;
        if (vs_seen_in_field) lines_since_vs = lines_since_vs + 1;
      end else begin
        px_in_line = px_in_line + 1;
      end

      // VSYNC rise = start of new field (publish previous field metrics!)
      if (clean_vs && !cvs_q) begin
        m_field          = cap_field;
        m_vs_start_px    = vs_start_px;
        m_vs_end_px      = vs_end_px;
        m_vs_lines       = vs_lines;
        m_first_de_line  = first_de_line;
        m_de_start_min   = de_start_min;
        m_de_start_max   = de_start_max;
        m_de_width_min   = de_width_min;
        m_de_width_max   = de_width_max;
        m_de_linelen_min = de_linelen_min;
        m_de_linelen_max = de_linelen_max;
        m_de_lines       = de_ln;
        m_hdmi_pix       = h_cnt_cur;
        m_pix_bad        = pix_bad;
        field_seq        = field_seq + 1;

        cap_field         = f_d1 ? 1 : 0;
        vs_start_px       = px_in_line;
        vs_end_px         = -1;
        vs_lines          = 0;
        lines_since_vs    = 0;
        first_de_line     = -1;
        de_start_min      = 9999; de_start_max = -1;
        de_width_min      = 9999; de_width_max = -1;
        de_linelen_min    = 9999; de_linelen_max = -1;
        de_ln             = 0;
        de_x              = 0;
        h_cnt_cur         <= 0;
        pix_bad           = 0;
        vs_seen_in_field  = 1'b1;
      end

      // VSYNC fall = end of VSYNC pulse
      if (!clean_vs && cvs_q) begin
        vs_end_px = px_in_line;
        vs_lines  = lines_since_vs;
      end

      // DE tracking & pixel check
      if (clean_de && !cde_q) begin
        if (first_de_line < 0) first_de_line = lines_since_vs;
        if (px_in_line < de_start_min) de_start_min = px_in_line;
        if (px_in_line > de_start_max) de_start_max = px_in_line;
        de_x = 0;
        line_had_de = 1'b1;
      end
      if (clean_de) begin
        if (de_ln >= 20 && de_ln < 220 && de_x < 640) begin
          // 240p carries even lines (2*k); 480i field=1 carries even (2*k), field=0 carries odd (2*k+1)
          integer src_y;
          reg [11:0] want_c;
          src_y  = 2 * (de_ln - 20) + ((prog_out || cap_field == 1) ? 0 : 1);
          want_c = pix_at(10'(de_x), 10'(src_y));
          if ({clean_r[7:4], clean_g[7:4], clean_b[7:4]} !== want_c) pix_bad = pix_bad + 1;
        end
        de_x = de_x + 1;
      end
      if (!clean_de && cde_q) begin
        if (de_x < de_width_min) de_width_min = de_x;
        if (de_x > de_width_max) de_width_max = de_x;
        de_ln = de_ln + 1;
      end

      chs_q <= clean_hs;
      cvs_q <= clean_vs;
      cde_q <= clean_de;
      f_d1  <= field;
    end
  end

  // ==== CHECKS ====
  integer errors = 0;
  task automatic check(input bit ok, input string what);
    if (!ok) begin $display("FAIL: %0s", what); errors++; end
    else $display("  ok   %0s", what);
  endtask

  task automatic wait_fields(input integer n);
    integer target;
    begin
      target = field_seq + n;
      while (field_seq < target) @(posedge clk);
    end
  endtask

  task automatic check_case(
    input string tag,
    input bit    is_prog,
    input [3:0]  ho,
    input [3:0]  vo,
    input integer exp_act0,
    input integer exp_vs_to_de,
    input integer exp_de_linelen
  );
    integer prev_f, i, want_vs_px;
    begin
      prog  = is_prog;
      h_off = ho;
      v_off = vo;
      wait_fields(4); // settle across 2+ full frames
      prev_f = -1;
      for (i = 0; i < 2; i++) begin
        wait_fields(1);
        want_vs_px = (!is_prog && m_field == 1) ? 393 : 0;
        check(m_de_start_min == exp_act0 && m_de_start_max == exp_act0,
              $sformatf("%0s f=%0d: DE start = %0d (got %0d..%0d)", tag, m_field, exp_act0, m_de_start_min, m_de_start_max));
        check(m_de_width_min == 640 && m_de_width_max == 640 && m_de_lines == 240,
              $sformatf("%0s f=%0d: DE 640x240 (got %0d..%0d x %0d)", tag, m_field, m_de_width_min, m_de_width_max, m_de_lines));
        check(m_de_linelen_min == exp_de_linelen && m_de_linelen_max == exp_de_linelen,
              $sformatf("%0s f=%0d: DE line len = %0d (got %0d..%0d)", tag, m_field, exp_de_linelen, m_de_linelen_min, m_de_linelen_max));
        check(m_vs_lines == 3,
              $sformatf("%0s f=%0d: VSYNC duration = 3 lines (got %0d)", tag, m_field, m_vs_lines));
        check(m_vs_start_px == want_vs_px && m_vs_end_px == want_vs_px,
              $sformatf("%0s f=%0d: VSYNC pixel phase = %0d (got start=%0d end=%0d)", tag, m_field, want_vs_px, m_vs_start_px, m_vs_end_px));
        check(m_first_de_line == exp_vs_to_de,
              $sformatf("%0s f=%0d: VSYNC-to-DE = %0d lines (got %0d)", tag, m_field, exp_vs_to_de, m_first_de_line));
        check(m_hdmi_pix == 200 * 640,
              $sformatf("%0s f=%0d: HDMI active pixels = 128000 (got %0d)", tag, m_field, m_hdmi_pix));
        check(m_pix_bad == 0,
              $sformatf("%0s f=%0d: all 128000 pixels bit-exact (%0d bad)", tag, m_field, m_pix_bad));
        if (!is_prog && prev_f >= 0)
          check(m_field != prev_f, $sformatf("%0s: field alternates (%0d -> %0d)", tag, prev_f, m_field));
        if (is_prog)
          check(m_field == 0, $sformatf("%0s: 240p field stays 0 (got %0d)", tag, m_field));
        prev_f = m_field;
      end
    end
  endtask

  initial begin
    // 1) Nominal 480i and 240p
    check_case("480i nom",    1'b0, 4'd0, 4'd0, 118, 18, 785);
    check_case("240p nom",    1'b1, 4'd0, 4'd0, 118, 18, 784);

    // 2) H-offset extremes (+16 = 4'd8, -12 = 4'd9, unused 4'd15 -> 0) in 480i & 240p
    check_case("480i H+16",   1'b0, 4'd8,  4'd0, 134, 18, 785);
    check_case("480i H-12",   1'b0, 4'd9,  4'd0, 106, 18, 785);
    check_case("480i H15=0",  1'b0, 4'd15, 4'd0, 118, 18, 785);
    check_case("240p H+16",   1'b1, 4'd8,  4'd0, 134, 18, 784);
    check_case("240p H-12",   1'b1, 4'd9,  4'd0, 106, 18, 784);

    // 3) V-offset (+7 DOWN = 4'd7, +3 boundary = 4'd3, +2 wrap = 4'd2, -1 = 4'd15, -7 = 4'd9, -8 UP = 4'd8) in 480i & 240p
    check_case("480i V+7",    1'b0, 4'd0, 4'd7,  118, 25, 785);
    check_case("480i V+3",    1'b0, 4'd0, 4'd3,  118, 21, 785);
    check_case("480i V+2",    1'b0, 4'd0, 4'd2,  118, 20, 785);
    check_case("480i V-1",    1'b0, 4'd0, 4'd15, 118, 17, 785);
    check_case("480i V-7",    1'b0, 4'd0, 4'd9,  118, 11, 785);
    check_case("480i V-8",    1'b0, 4'd0, 4'd8,  118, 10, 785);
    check_case("240p V+7",    1'b1, 4'd0, 4'd7,  118, 25, 784);
    check_case("240p V+2",    1'b1, 4'd0, 4'd2,  118, 20, 784);
    check_case("240p V-8",    1'b1, 4'd0, 4'd8,  118, 10, 784);

    // 4) Combined corners (H+16/V+7 and H-12/V-8)
    check_case("480i H+16V+7", 1'b0, 4'd8, 4'd7, 134, 25, 785);
    check_case("480i H-12V-8", 1'b0, 4'd9, 4'd8, 106, 10, 785);

    // 5) Mid-frame dynamic change (0/0 -> +16/+7 at vy=200): in-progress field finishes 0/0 cleanly, next field takes +16/+7
    prog = 1'b0; h_off = 4'd0; v_off = 4'd0;
    wait_fields(4);
    while (vy != 10'd200) @(posedge clk);
    h_off = 4'd8;
    v_off = 4'd7;
    wait_fields(1); // the field that was in progress when vy hit 200
    check(m_de_start_min == 118 && m_de_start_max == 118 && m_first_de_line == 18 && m_hdmi_pix == 200 * 640 && m_vs_lines == 3 && m_pix_bad == 0,
          $sformatf("mid-frame 0->+16/+7: in-progress field stays 118, v2de=18, 128000 px, 3-line VS, 0 bad (got %0d..%0d v2de=%0d hdmi=%0d vs=%0d bad=%0d)",
                    m_de_start_min, m_de_start_max, m_first_de_line, m_hdmi_pix, m_vs_lines, m_pix_bad));
    wait_fields(1); // the next field after ev
    check(m_de_start_min == 134 && m_de_start_max == 134 && m_first_de_line == 25 && m_hdmi_pix == 200 * 640 && m_vs_lines == 3 && m_pix_bad == 0,
          $sformatf("mid-frame 0->+16/+7: next field cleanly applies 134 / V+7 (got %0d..%0d v2de=%0d hdmi=%0d vs=%0d bad=%0d)",
                    m_de_start_min, m_de_start_max, m_first_de_line, m_hdmi_pix, m_vs_lines, m_pix_bad));

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_TV15K_OFFSET: %0d check(s) failed", errors);
    $display("TB_PC9821_TV15K_OFFSET: PASS");
    $finish;
  end
endmodule
