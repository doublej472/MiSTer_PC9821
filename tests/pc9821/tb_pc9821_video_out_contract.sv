`timescale 1ps/1ps

// ==== WHAT THIS PROVES ====
// Pure black-box contract bench for pc9821_line_doubler, pc9821_interlacer, and pc9821_video_out: an hs_in fall on the first ce after reset never enables empty-line doubling with rlen == 0 while the first measured non-empty line doubles cleanly; with POOL=1, dropping pool_own mid-line immediately clears doubling and pool_we without leaking interlacer-owned pool_q data and requires a full clean line after pool_own returns; ce without ce2 while held in rst does not false-trigger the simulation assertion; asserting vid_rst mid-VSYNC while the 3-line cutter is active resets dv_hq/dv_vq/dv_hn/dv_cut so the post-reset doubled VSYNC is not truncated by stale dv_cut and de_out stays 0 until VSYNC completes; asynchronously toggling {v_off, h_off, deflicker, prog_on, dbl_on} across clk_sys -> clk_vid produces only coherent output tuples; and POOL=1 transitions across 24 kHz -> 15 kHz (480i & 240p) -> 31 kHz -> 24 kHz toggle vmode_31 once per settled PLL mode change with zero pool write collisions, clean 480i field alternation, and exact 240p lock. FAIL-FIRST: fails on pre-fix RTL for the line_doubler empty-line glitch, mid-line pool_own drop / pool_we leakage, reset-time ce-without-ce2 assertion, and video_out stale dv_cut across vid_rst.

`default_nettype none

module tb_pc9821_video_out_contract;
  import pc9821_vclk_pkg::*;

  integer errors = 0;

  task automatic check(input bit ok, input string what);
    if (!ok) begin
      $display("FAIL: %0s", what);
      errors = errors + 1;
    end else begin
      $display("  ok   %0s", what);
    end
  endtask

  // ==== DUT ====
  // =========================================================================
  // PART 1: pc9821_line_doubler standalone contracts (POOL=0 & POOL=1)
  // =========================================================================
  reg ld_run = 1'b1;
  reg ld_clk = 1'b0;
  always begin
    wait (ld_run);
    #5000 ld_clk = ~ld_clk;  // 100 MHz
  end

  // --- 1A: POOL=0 empty-line glitch & rst assertion gate ---
  reg        ld0_rst = 1'b1, ld0_en = 1'b0, ld0_ce = 1'b0, ld0_ce2 = 1'b1;
  reg  [7:0] ld0_r = 8'd0, ld0_g = 8'd0, ld0_b = 8'd0;
  reg        ld0_hs = 1'b1, ld0_vs = 1'b1, ld0_de = 1'b0;
  wire [7:0] ld0_ro, ld0_go, ld0_bo;
  wire       ld0_hso, ld0_vso, ld0_deo, ld0_ceo, ld0_dbl;
  wire       ld0_pwe;
  wire [10:0] ld0_pwa, ld0_pra;
  wire [26:0] ld0_pwd;

  pc9821_line_doubler #(.SLOT_AW(10), .POOL(1'b0)) u_ld_empty (
      .clk(ld_clk), .rst(ld0_rst), .en(ld0_en), .ce(ld0_ce), .ce2(ld0_ce2),
      .r_in(ld0_r), .g_in(ld0_g), .b_in(ld0_b),
      .hs_in(ld0_hs), .vs_in(ld0_vs), .de_in(ld0_de),
      .r_out(ld0_ro), .g_out(ld0_go), .b_out(ld0_bo),
      .hs_out(ld0_hso), .vs_out(ld0_vso), .de_out(ld0_deo),
      .ce_out(ld0_ceo), .doubling(ld0_dbl),
      .pool_own(1'b0), .pool_q(27'd0),
      .pool_we(ld0_pwe), .pool_waddr(ld0_pwa), .pool_wdata(ld0_pwd), .pool_raddr(ld0_pra)
  );

  // --- 1B: POOL=1 mid-line pool_own drop & pool_we gating ---
  reg        ldp_rst = 1'b1, ldp_en = 1'b0, ldp_ce = 1'b0, ldp_own = 1'b1;
  reg  [7:0] ldp_r = 8'd0, ldp_g = 8'd0, ldp_b = 8'd0;
  reg        ldp_hs = 1'b1, ldp_vs = 1'b1, ldp_de = 1'b0;
  wire [7:0] ldp_ro, ldp_go, ldp_bo;
  wire       ldp_hso, ldp_vso, ldp_deo, ldp_ceo, ldp_dbl;
  wire       ldp_pwe;
  wire [10:0] ldp_pwa, ldp_pra;
  wire [26:0] ldp_pwd;
  reg  [26:0] ldp_mem [0:2047];
  reg  [26:0] ldp_mq = 27'd0;
  always @(posedge ld_clk) begin
    if (ldp_own && ldp_pwe) ldp_mem[ldp_pwa] <= ldp_pwd;
    ldp_mq <= ldp_mem[ldp_pra];
  end
  // Poison pool_q with interlacer-owned sentinel whenever !ldp_own.
  wire [26:0] ldp_pq = ldp_own ? ldp_mq : 27'h7FF_FFFF;

  pc9821_line_doubler #(.SLOT_AW(10), .POOL(1'b1)) u_ld_pool (
      .clk(ld_clk), .rst(ldp_rst), .en(ldp_en), .ce(ldp_ce), .ce2(1'b1),
      .r_in(ldp_r), .g_in(ldp_g), .b_in(ldp_b),
      .hs_in(ldp_hs), .vs_in(ldp_vs), .de_in(ldp_de),
      .r_out(ldp_ro), .g_out(ldp_go), .b_out(ldp_bo),
      .hs_out(ldp_hso), .vs_out(ldp_vso), .de_out(ldp_deo),
      .ce_out(ldp_ceo), .doubling(ldp_dbl),
      .pool_own(ldp_own), .pool_q(ldp_pq),
      .pool_we(ldp_pwe), .pool_waddr(ldp_pwa), .pool_wdata(ldp_pwd), .pool_raddr(ldp_pra)
  );

  // =========================================================================
  // PART 2: pc9821_video_out stale dv_cut across vid_rst (FAIL-FIRST)
  // =========================================================================
  reg cut_run = 1'b0;
  reg cut_clk_sys = 1'b0;
  always begin
    wait (cut_run);
    #6250 cut_clk_sys = ~cut_clk_sys;  // 80 MHz (12.5 ns)
  end

  reg cut_vid_slow = 1'b0;
  reg cut_clk_vid  = 1'b0;
  initial begin
    wait (cut_run);
    while (cut_run) begin
      if (cut_vid_slow) #250_000;  // 2.0 MHz during brief PLL-unlock slowdown (10 ce / clk_vid)
      else              #12_500;   // 40 MHz nominal (2x dot rate)
      cut_clk_vid = ~cut_clk_vid;
    end
  end

  localparam integer C_HT = 128, C_HA = 80, C_HFP = 16, C_HSW = 16;
  localparam integer C_VT = 40,  C_VA = 16, C_VFP = 2,  C_VSW = 12;
  localparam integer C_HS0 = C_HA + C_HFP;
  localparam integer C_VS0 = C_VA + C_VFP;
  localparam integer C_VS1 = C_VA + C_VFP + C_VSW;  // 30 (< C_VT = 40)

  reg [1:0]  cut_div = 2'd0;
  wire       cut_ce  = (cut_div == 2'd0);
  integer    cut_hx = 0, cut_vy = 0, cut_fr = 0;
  reg        cut_hs = 1'b1, cut_vs = 1'b1, cut_de = 1'b0;
  reg [7:0]  cut_r = 8'd0, cut_g = 8'd0, cut_b = 8'd0;
  always @(posedge cut_clk_sys) if (cut_run) begin : cut_src
    integer nx, ny, nf;
    cut_div <= cut_div + 2'd1;
    if (cut_ce) begin
      nx = (cut_hx == C_HT - 1) ? 0 : cut_hx + 1;
      ny = (nx == 0) ? ((cut_vy == C_VT - 1) ? 0 : cut_vy + 1) : cut_vy;
      nf = (nx == 0 && ny == 0) ? (cut_fr + 1) : cut_fr;
      cut_hx <= nx;
      cut_vy <= ny;
      cut_fr <= nf;
      cut_hs <= ~((nx >= C_HS0) && (nx < C_HS0 + C_HSW));
      cut_vs <= ~(((ny > C_VS0) || (ny == C_VS0 && nx >= C_HS0)) &&
                  ((ny < C_VS1) || (ny == C_VS1 && nx < C_HS0)));
      cut_de <= (nx < C_HA) && (ny < C_VA);
      cut_r  <= (nx < C_HA && ny < C_VA) ? 8'(nx) : 8'd0;
      cut_g  <= (nx < C_HA && ny < C_VA) ? 8'(ny) : 8'd0;
      cut_b  <= (nx < C_HA && ny < C_VA) ? 8'hA5  : 8'd0;
    end
  end

  reg        cut_vid_rst = 1'b0;
  wire       cut_clk_vo, cut_ce_o, cut_hs_o, cut_vs_o, cut_de_o;
  wire       cut_dbl_o, cut_il_o, cut_f_o, cut_sf1_o, cut_vm_o, cut_fev_o;
  wire [7:0] cut_ro, cut_go, cut_bo;

  pc9821_video_out #(.DBL_EN(1'b1), .TV_EN(1'b1), .POOL_EN(1'b1)) u_vo_cut (
      .clk_sys(cut_clk_sys), .ce(cut_run & cut_ce),
      .r_in(cut_r), .g_in(cut_g), .b_in(cut_b),
      .hs_in(cut_hs), .vs_in(cut_vs), .de_in(cut_de),
      .dbl_on(1'b1), .prog_on(1'b0), .deflicker(2'd0), .h_off(4'd0), .v_off(4'd0),
      .clk_vid(cut_clk_vid), .vclk_31(1'b0), .vclk_15(1'b0), .vid_rst(cut_vid_rst),
      .clk_video(cut_clk_vo), .ce_out(cut_ce_o),
      .r_out(cut_ro), .g_out(cut_go), .b_out(cut_bo),
      .hs_out(cut_hs_o), .vs_out(cut_vs_o), .de_out(cut_de_o),
      .dbl_active(cut_dbl_o), .il_active(cut_il_o), .il_field(cut_f_o),
      .scaler_f1(cut_sf1_o), .vmode_31(cut_vm_o), .fifo_ev(cut_fev_o)
  );

  // =========================================================================
  // PART 3 & 4: Full dual-clock POOL=1 pc9821_video_out contract rig
  // =========================================================================
  localparam integer SYS_HZ = 80_000_000;

  reg m_run = 1'b0;
  reg m_clk_sys = 1'b0;
  always begin
    wait (m_run);
    #6250 m_clk_sys = ~m_clk_sys;  // exact 80.000 MHz (12.500 ns)
  end

  reg [1:0] m_clk_mode = 2'd0;  // 0=24kHz (42.105MHz), 1=15kHz (49.342MHz), 2=31kHz (50.336MHz)
  reg       m_clk_vid  = 1'b0;
  integer   m_clk_ph   = 0;
  initial begin
    wait (m_run);
    while (m_run) begin
      case (m_clk_mode)
        2'd0:    #11875;  // 42.105263 MHz (0.04 ppm)
        2'd1:    if ((m_clk_ph % 3) == 2) #10134; else #10133;  // 49.342105 MHz (0 ppm)
        default: if ((m_clk_ph % 4) == 3) #9934;  else #9933;   // 50.336001 MHz (1.5 ppm)
      endcase
      m_clk_ph = m_clk_ph + 1;
      m_clk_vid = ~m_clk_vid;
    end
  end

  reg  m_dot_rst = 1'b1;
  reg  m_c31     = 1'b0;
  wire m_ce;
  pc9821_dot_ce #(.SYS_CLOCK_HZ(SYS_HZ)) u_dot_ce (
      .clk(m_clk_sys), .reset(m_dot_rst), .c31(m_c31), .ce(m_ce)
  );

  // Source raster: 24 kHz = 848x440 (VSW=8), 31 kHz = 800x449 (VSW=2).
  integer   m_hx = 0, m_vy = 0, m_fr = 0;
  reg       m_hs = 1'b1, m_vs = 1'b1, m_de = 1'b0;
  reg [7:0] m_r = 8'd0, m_g = 8'd0, m_b = 8'd0;
  always @(posedge m_clk_sys) if (m_run && m_ce) begin : src_gen
    integer ht, ha, hs0, hsw, vt, va, vs0, vs1, nx, ny, nf;
    ht  = m_c31 ? 800 : 848;
    ha  = 640;
    hs0 = m_c31 ? 656 : 720;
    hsw = m_c31 ? 96  : 64;
    vt  = m_c31 ? 449 : 440;
    va  = 400;
    vs0 = m_c31 ? 412 : 407;
    vs1 = m_c31 ? 414 : 415;
    nx = (m_hx >= ht - 1) ? 0 : m_hx + 1;
    ny = (nx == 0) ? ((m_vy >= vt - 1) ? 0 : m_vy + 1) : m_vy;
    nf = (nx == 0 && ny == 0) ? (m_fr + 1) : m_fr;
    m_hx <= nx;
    m_vy <= ny;
    m_fr <= nf;
    m_hs <= ~((nx >= hs0) && (nx < hs0 + hsw));
    m_vs <= ~(((ny > vs0) || (ny == vs0 && nx >= hs0)) &&
              ((ny < vs1) || (ny == vs1 && nx < hs0)));
    m_de <= (nx < ha) && (ny < va);
    m_r  <= (nx < ha && ny < va) ? 8'(nx[7:0]) : 8'd0;
    m_g  <= (nx < ha && ny < va) ? 8'(ny[7:0]) : 8'd0;
    m_b  <= (nx < ha && ny < va) ? 8'hCC       : 8'd0;
  end

  // Static config from main_seq + async CDC stress generator muxed cleanly in clk_sys.
  reg        m_cfg_dbl_on = 1'b1, m_cfg_prog_on = 1'b0;
  reg  [1:0] m_cfg_deflicker = 2'd0;
  reg  [3:0] m_cfg_hoff = 4'd0, m_cfg_voff = 4'd0;
  reg        m_cdc_toggle = 1'b0;
  integer    m_cdc_div = 0;
  reg        m_cdc_sel = 1'b0;
  always @(posedge m_clk_sys) begin
    if (!m_cdc_toggle) begin
      m_cdc_div <= 0;
      m_cdc_sel <= 1'b0;
    end else if (m_cdc_div >= 113) begin
      m_cdc_div <= 0;
      m_cdc_sel <= ~m_cdc_sel;
    end else begin
      m_cdc_div <= m_cdc_div + 1;
    end
  end

  wire       m_dbl_on    = m_cdc_toggle ? m_cdc_sel            : m_cfg_dbl_on;
  wire       m_prog_on   = m_cdc_toggle ? m_cdc_sel            : m_cfg_prog_on;
  wire [1:0] m_deflicker = m_cdc_toggle ? (m_cdc_sel ? 2'd2 : 2'd0) : m_cfg_deflicker;
  wire [3:0] m_hoff      = m_cdc_toggle ? (m_cdc_sel ? 4'd7 : 4'd0) : m_cfg_hoff;
  wire [3:0] m_voff      = m_cdc_toggle ? (m_cdc_sel ? 4'd7 : 4'd0) : m_cfg_voff;

  reg        m_vclk_31 = 1'b0, m_vclk_15 = 1'b0, m_vid_rst = 1'b0;
  wire       m_clk_vo, m_ce_o, m_hs_o, m_vs_o, m_de_o;
  wire [7:0] m_ro, m_go, m_bo;
  wire       m_dbl_act, m_il_act, m_il_f, m_sf1, m_vmode, m_fev;

  pc9821_video_out #(.DBL_EN(1'b1), .TV_EN(1'b1), .POOL_EN(1'b1)) u_vo_main (
      .clk_sys(m_clk_sys), .ce(m_run & m_ce),
      .r_in(m_r), .g_in(m_g), .b_in(m_b),
      .hs_in(m_hs), .vs_in(m_vs), .de_in(m_de),
      .dbl_on(m_dbl_on), .prog_on(m_prog_on), .deflicker(m_deflicker),
      .h_off(m_hoff), .v_off(m_voff),
      .clk_vid(m_clk_vid), .vclk_31(m_vclk_31), .vclk_15(m_vclk_15), .vid_rst(m_vid_rst),
      .clk_video(m_clk_vo), .ce_out(m_ce_o),
      .r_out(m_ro), .g_out(m_go), .b_out(m_bo),
      .hs_out(m_hs_o), .vs_out(m_vs_o), .de_out(m_de_o),
      .dbl_active(m_dbl_act), .il_active(m_il_act), .il_field(m_il_f),
      .scaler_f1(m_sf1), .vmode_31(m_vmode), .fifo_ev(m_fev)
  );

  // Continuous monitors on u_vo_main (pure public ports).
  integer m_overlap = 0;
  integer m_vmode_togs = 0;
  reg     m_vmode_q = 1'b0;
  always @(posedge m_clk_vid) if (m_run) begin
    if (m_dbl_act && m_il_act) m_overlap <= m_overlap + 1;
    if (m_vmode !== m_vmode_q) m_vmode_togs <= m_vmode_togs + 1;
    m_vmode_q <= m_vmode;
  end

  // Monitor rst_blank contract: after vid_rst deasserts, de_out must stay 0 until a full
  // VSYNC (seen low then high on cleaner_vs_en edges) finishes.
  reg     m_chk_rst_blank = 1'b0;
  reg     m_rb_vs_low = 1'b0, m_rb_vs_done = 1'b0;
  reg     m_rb_hs_q = 1'b1;
  integer m_rb_de_early = 0;
  always @(posedge m_clk_vid) begin
    if (!m_run || !m_chk_rst_blank) begin
      m_rb_vs_low   <= 1'b0;
      m_rb_vs_done  <= 1'b0;
      m_rb_hs_q     <= 1'b1;
      m_rb_de_early <= 0;
    end else if (m_ce_o) begin
      if (m_de_o && !m_rb_vs_done) m_rb_de_early <= m_rb_de_early + 1;
      if ((m_il_act && m_il_f) || (m_rb_hs_q && !m_hs_o)) begin
        if (!m_vs_o) m_rb_vs_low <= 1'b1;
        else if (m_rb_vs_low && m_vs_o) m_rb_vs_done <= 1'b1;
      end
      m_rb_hs_q <= m_hs_o;
    end
  end

  // 15 kHz field / CDC coherence monitor (public ports only).
  reg     m_cdc_mon = 1'b0;
  reg     m_cdc_hs_q = 1'b1, m_cdc_vs_q = 1'b1, m_cdc_de_q = 1'b0;
  integer m_px_from_hs = 0;
  integer m_ln_from_vs = 0;
  reg     m_got_de_in_fld = 1'b0;
  integer m_cdc_torn_hbp = 0;
  integer m_cdc_torn_pair = 0;
  integer m_cdc_fields_ok = 0;
  integer m_cdc_seen_t0 = 0, m_cdc_seen_t1 = 0;

  always @(posedge m_clk_vid) begin
    if (!m_run || !m_cdc_mon) begin
      m_cdc_hs_q      <= 1'b1;
      m_cdc_vs_q      <= 1'b1;
      m_cdc_de_q      <= 1'b0;
      m_px_from_hs    <= 0;
      m_ln_from_vs    <= 0;
      m_got_de_in_fld <= 1'b0;
      m_cdc_torn_hbp  <= 0;
      m_cdc_torn_pair <= 0;
      m_cdc_fields_ok <= 0;
      m_cdc_seen_t0   <= 0;
      m_cdc_seen_t1   <= 0;
    end else if (m_ce_o) begin
      if (m_cdc_vs_q && !m_vs_o) begin
        m_ln_from_vs    <= 0;
        m_got_de_in_fld <= 1'b0;
      end
      if (m_cdc_hs_q && !m_hs_o) begin
        m_px_from_hs <= 1;
        if (!(m_cdc_vs_q && !m_vs_o)) m_ln_from_vs <= m_ln_from_vs + 1;
      end else begin
        m_px_from_hs <= m_px_from_hs + 1;
      end
      if (!m_cdc_de_q && m_de_o) begin
        if (m_px_from_hs != 118 && m_px_from_hs != 132) begin
          if (m_cdc_torn_hbp < 8)
            $display("  TORN HBP: got %0d px (allowed 118 or 132)", m_px_from_hs);
          m_cdc_torn_hbp <= m_cdc_torn_hbp + 1;
        end
        if (!m_got_de_in_fld) begin
          m_got_de_in_fld <= 1'b1;
          // Tuple 0: (h_off=0 -> HBP=118, v_off=0 -> VS-to-DE=18 lines).
          // Tuple 1: (h_off=7 -> HBP=132, v_off=7 -> VS-to-DE=25 lines).
          if (m_px_from_hs == 118) begin
            if (m_ln_from_vs >= 17 && m_ln_from_vs <= 19) begin
              m_cdc_fields_ok <= m_cdc_fields_ok + 1;
              m_cdc_seen_t0   <= m_cdc_seen_t0 + 1;
            end else begin
              if (m_cdc_torn_pair < 8)
                $display("  TORN PAIR: HBP=118 with VS-to-DE=%0d (expected ~18)", m_ln_from_vs);
              m_cdc_torn_pair <= m_cdc_torn_pair + 1;
            end
          end else if (m_px_from_hs == 132) begin
            if (m_ln_from_vs >= 24 && m_ln_from_vs <= 26) begin
              m_cdc_fields_ok <= m_cdc_fields_ok + 1;
              m_cdc_seen_t1   <= m_cdc_seen_t1 + 1;
            end else begin
              if (m_cdc_torn_pair < 8)
                $display("  TORN PAIR: HBP=132 with VS-to-DE=%0d (expected ~25)", m_ln_from_vs);
              m_cdc_torn_pair <= m_cdc_torn_pair + 1;
            end
          end
        end
      end
      m_cdc_hs_q <= m_hs_o;
      m_cdc_vs_q <= m_vs_o;
      m_cdc_de_q <= m_de_o;
    end
  end

  // Helper: wait for u_vo_main source frame count.
  task automatic wait_m_fr(input integer target_fr);
    while (m_fr < target_fr) @(posedge m_clk_sys);
  endtask

  // Helper: measure VSYNC width (hs_out falling edges while vs_out == 0) and active DE
  // lines/dots for one full frame on u_vo_main.
  task automatic measure_vo_frame(
      output integer vs_lines,
      output integer de_lines,
      output integer de_dots_total,
      output integer tot_lines,
      output integer seen_f0,
      output integer seen_f1
  );
    reg hs_q, vs_q;
    reg line_had_de;
    integer h_cnt, v_cnt, d_lines, d_dots, f0, f1;
    begin
      vs_q = 1'b1;
      forever begin
        @(posedge m_clk_vid);
        if (m_ce_o) begin
          if (vs_q && !m_vs_o) break;
          vs_q = m_vs_o;
        end
      end
      h_cnt = 0; v_cnt = 0; d_lines = 0; d_dots = 0; f0 = 0; f1 = 0;
      line_had_de = 1'b0;
      vs_q = m_vs_o;
      hs_q = m_hs_o;
      if (!m_hs_o) begin
        h_cnt = 1;
        v_cnt = 1;
      end
      if (m_il_f) f1 = f1 + 1; else f0 = f0 + 1;

      forever begin
        @(posedge m_clk_vid);
        if (m_ce_o) begin
          if (vs_q && !m_vs_o) break;
          if (hs_q && !m_hs_o) begin
            h_cnt = h_cnt + 1;
            if (!m_vs_o) v_cnt = v_cnt + 1;
            if (line_had_de) d_lines = d_lines + 1;
            line_had_de = 1'b0;
          end
          if (m_de_o) begin
            d_dots = d_dots + 1;
            line_had_de = 1'b1;
          end
          if (m_il_f) f1 = f1 + 1; else f0 = f0 + 1;
          hs_q = m_hs_o;
          vs_q = m_vs_o;
        end
      end
      vs_lines      = v_cnt;
      de_lines      = d_lines;
      de_dots_total = d_dots;
      tot_lines     = h_cnt;
      seen_f0       = f0;
      seen_f1       = f1;
    end
  endtask

  // =========================================================================
  // MAIN TEST SEQUENCE
  // =========================================================================
  // ==== CHECKS ====
  initial begin : main_seq
    integer k, l, empty_dbl_bad, l1_cnt, l1_bad;
    integer pool_drop_dbl_bad, pool_drop_we_bad, pool_drop_poison_bad, pool_reacq_early_bad, pool_reacq_ok;
    integer trial, cut_vs_tot, cut_vs_dbl, cut_de_early;
    integer vs_l, de_l, de_d, tot_l, f0, f1;
    integer vm_before, f_idx, sf1_mismatch;
    integer rb_early_snap, cdc_ok_snap, cdc_t0_snap, cdc_t1_snap, cdc_th_snap, cdc_tp_snap;
    reg [3:0] field_hist;

    $display("=== PART 1A: pc9821_line_doubler empty-line glitch guard (POOL=0) ===");
    ld0_rst = 1'b1; ld0_en = 1'b1; ld0_ce = 1'b0; ld0_ce2 = 1'b1;
    ld0_hs = 1'b1; ld0_vs = 1'b1; ld0_de = 1'b0;
    repeat (4) @(negedge ld_clk);
    ld0_rst = 1'b0;

    // Line 0: hs_in falls on the VERY FIRST ce after rst (wptr == 0).
    empty_dbl_bad = 0;
    for (k = 0; k < 64; k = k + 1) begin
      @(negedge ld_clk);
      ld0_ce = 1'b1;
      ld0_hs = (k >= 8);
      ld0_de = (k >= 16 && k < 56);
      ld0_r  = 8'(k);
      ld0_g  = 8'hA0;
      ld0_b  = 8'h01;
      @(posedge ld_clk); #1;
      if (ld0_dbl) empty_dbl_bad = empty_dbl_bad + 1;
      @(negedge ld_clk);
      ld0_ce = 1'b0;
      @(posedge ld_clk); #1;
      if (ld0_dbl) empty_dbl_bad = empty_dbl_bad + 1;
    end
    check(empty_dbl_bad == 0,
          $sformatf("1A: doubling stays 0 on empty first line after rst (%0d bad clocks)", empty_dbl_bad));

    // Line 1: first measured non-empty line (line 0, 64 samples) must replay cleanly twice.
    l1_cnt = 0; l1_bad = 0;
    for (k = 0; k < 64; k = k + 1) begin
      @(negedge ld_clk);
      ld0_ce = 1'b1;
      ld0_hs = (k >= 8);
      ld0_de = (k >= 16 && k < 56);
      ld0_r  = 8'(k);
      ld0_g  = 8'hB0;
      ld0_b  = 8'h02;
      @(posedge ld_clk); #1;
      if (ld0_ceo && ld0_dbl && ld0_bo == 8'h01) begin
        if (l1_cnt < 128 && (ld0_ro !== 8'(l1_cnt % 64) || ld0_go !== 8'hA0)) l1_bad = l1_bad + 1;
        l1_cnt = l1_cnt + 1;
      end
      @(negedge ld_clk);
      ld0_ce = 1'b0;
      @(posedge ld_clk); #1;
      if (ld0_ceo && ld0_dbl && ld0_bo == 8'h01) begin
        if (l1_cnt < 128 && (ld0_ro !== 8'(l1_cnt % 64) || ld0_go !== 8'hA0)) l1_bad = l1_bad + 1;
        l1_cnt = l1_cnt + 1;
      end
    end
    // One extra cycle to flush the last registered sample of copy 1.
    @(negedge ld_clk); ld0_ce = 1'b1; ld0_hs = 1'b0;
    @(posedge ld_clk); #1;
    if (ld0_ceo && ld0_dbl && ld0_bo == 8'h01) begin
      if (l1_cnt < 128 && (ld0_ro !== 8'(l1_cnt % 64) || ld0_go !== 8'hA0)) l1_bad = l1_bad + 1;
      l1_cnt = l1_cnt + 1;
    end
    @(negedge ld_clk); ld0_ce = 1'b0;
    check(l1_cnt == 128 && l1_bad == 0,
          $sformatf("1A: first measured non-empty line doubles cleanly (%0d/128 samples, %0d bad)", l1_cnt, l1_bad));

    $display("=== PART 1B: pc9821_line_doubler POOL=1 mid-line pool_own drop & pool_we gating ===");
    ldp_rst = 1'b1; ldp_en = 1'b1; ldp_ce = 1'b0; ldp_own = 1'b1;
    ldp_hs = 1'b1; ldp_vs = 1'b1; ldp_de = 1'b0;
    repeat (4) @(negedge ld_clk);
    ldp_rst = 1'b0;

    // Run 2 lines with pool_own=1 so line 2 starts doubling (line 0 sets clean=1, line 1 sets active=1).
    for (l = 0; l < 2; l = l + 1) begin
      for (k = 0; k < 64; k = k + 1) begin
        @(negedge ld_clk);
        ldp_ce = 1'b1; ldp_hs = (k >= 8); ldp_de = (k >= 16);
        ldp_r = 8'(k); ldp_g = 8'(l + 1); ldp_b = 8'h33;
        @(negedge ld_clk);
        ldp_ce = 1'b0;
      end
    end
    // Line 2: drop pool_own at k=20..39, then raise at k=40..63.
    pool_drop_dbl_bad = 0; pool_drop_we_bad = 0; pool_drop_poison_bad = 0; pool_reacq_early_bad = 0;
    for (k = 0; k < 64; k = k + 1) begin
      @(negedge ld_clk);
      if (k == 20) ldp_own = 1'b0;
      if (k == 40) ldp_own = 1'b1;
      ldp_ce = 1'b1; ldp_hs = (k >= 8); ldp_de = (k >= 16);
      ldp_r = 8'h55; ldp_g = 8'h66; ldp_b = 8'h77;
      #1;
      if (k >= 20 && k < 40) begin
        if (ldp_dbl !== 1'b0) pool_drop_dbl_bad = pool_drop_dbl_bad + 1;
        if (ldp_pwe !== 1'b0) pool_drop_we_bad  = pool_drop_we_bad + 1;
        if ({ldp_ro, ldp_go, ldp_bo} !== 24'h556677) pool_drop_poison_bad = pool_drop_poison_bad + 1;
      end
      if (k >= 40 && ldp_dbl !== 1'b0) pool_reacq_early_bad = pool_reacq_early_bad + 1;
      @(posedge ld_clk); #1;
      if (k >= 20 && k < 40) begin
        if (ldp_dbl !== 1'b0) pool_drop_dbl_bad = pool_drop_dbl_bad + 1;
        if (ldp_pwe !== 1'b0) pool_drop_we_bad  = pool_drop_we_bad + 1;
        if ({ldp_ro, ldp_go, ldp_bo} !== 24'h556677) pool_drop_poison_bad = pool_drop_poison_bad + 1;
      end
      if (k >= 40 && ldp_dbl !== 1'b0) pool_reacq_early_bad = pool_reacq_early_bad + 1;
      @(negedge ld_clk);
      ldp_ce = 1'b0;
      @(posedge ld_clk); #1;
      if (k >= 20 && k < 40) begin
        if (ldp_dbl !== 1'b0) pool_drop_dbl_bad = pool_drop_dbl_bad + 1;
        if (ldp_pwe !== 1'b0) pool_drop_we_bad  = pool_drop_we_bad + 1;
        if ({ldp_ro, ldp_go, ldp_bo} !== 24'h556677) pool_drop_poison_bad = pool_drop_poison_bad + 1;
      end
      if (k >= 40 && ldp_dbl !== 1'b0) pool_reacq_early_bad = pool_reacq_early_bad + 1;
    end
    // Line 3 records a fresh clean line; Line 4 must resume doubling cleanly.
    pool_reacq_ok = 0;
    for (l = 3; l <= 4; l = l + 1) begin
      for (k = 0; k < 64; k = k + 1) begin
        @(negedge ld_clk);
        ldp_ce = 1'b1; ldp_hs = (k >= 8); ldp_de = (k >= 16);
        ldp_r = 8'(k); ldp_g = 8'h88; ldp_b = 8'h99;
        @(posedge ld_clk); #1;
        if (l == 4 && k > 4 && ldp_dbl) pool_reacq_ok = pool_reacq_ok + 1;
        @(negedge ld_clk);
        ldp_ce = 1'b0;
      end
    end
    check(pool_drop_dbl_bad == 0,
          $sformatf("1B: POOL=1 mid-line pool_own drop immediately clears doubling (%0d bad)", pool_drop_dbl_bad));
    check(pool_drop_we_bad == 0,
          $sformatf("1B: POOL=1 pool_we gated low while !pool_own (%0d bad)", pool_drop_we_bad));
    check(pool_drop_poison_bad == 0,
          $sformatf("1B: POOL=1 no poisoned pool_q leaked on mid-line drop (%0d bad)", pool_drop_poison_bad));
    check(pool_reacq_early_bad == 0 && pool_reacq_ok > 50,
          $sformatf("1B: POOL=1 stays off until fresh clean line after re-acquire (%0d early, %0d resumed)",
                    pool_reacq_early_bad, pool_reacq_ok));
    ld_run = 1'b0;

    $display("=== PART 2: pc9821_video_out stale dv_cut across vid_rst (FAIL-FIRST) ===");
    cut_run = 1'b1;
    while (cut_fr < 2) @(posedge cut_clk_sys);

    // Run two trials separated by 1 cut_clk_vid cycle so both vph phases are tested black-box
    // without peeking at vph. On the vce==1 trial, brief PLL-unlock slowdown spans the 2-FF
    // vid_rst & wgray synchronizers so 8 ce pulses re-prime the FIFO across the 1-cycle v_rst
    // while f_vs==0 and dv_cut==1: without if (v_rst) reset on dv_*, stale dv_cut clips the
    // post-reset doubled VSYNC to 0 lines!
    for (trial = 0; trial < 3; trial = trial + 1) begin : dv_cut_trial
      reg hs_q, vs_seen_lo, vs_done_hi;
      while (!(cut_fr == (2 + trial) && cut_vy == (C_VS0 + 4) && cut_hx == 20)) @(posedge cut_clk_sys);
      @(posedge cut_clk_vid);
      if (trial == 2) @(posedge cut_clk_vid);  // sweep both vph phases regardless of slow-cycle parity

      // Brief PLL-unlock slowdown spanning the 2-FF synchronizer + 1-cycle vid_rst pulse mid-VSYNC.
      cut_vid_slow = 1'b1;
      @(negedge cut_clk_vid);
      cut_vid_rst = 1'b1;
      @(negedge cut_clk_vid);
      cut_vid_rst = 1'b0;
      repeat (2) @(negedge cut_clk_vid);
      cut_vid_slow = 1'b0;

      // Count post-reset VSYNC lines (total and doubled) during the remainder of this VSYNC
      // (8 source lines left), and verify de_out stays 0 until VSYNC completes.
      // With POOL=1, 2 native lines elapse while line_doubler re-acquires clean+active, then
      // the 3rd line is doubled -> exact 3 total VSYNC lines (1 doubled). Without the v_rst
      // reset on dv_*, stale dv_cut clips the 3rd line (giving 2 total / 0 doubled)!
      cut_vs_tot   = 0;
      cut_vs_dbl   = 0;
      cut_de_early = 0;
      hs_q = cut_hs_o;
      vs_seen_lo = 1'b0;
      vs_done_hi = 1'b0;
      while (cut_vy < C_VS1 + 2) begin
        @(posedge cut_clk_vid);
        if (cut_ce_o) begin
          if (cut_de_o && !vs_done_hi) cut_de_early = cut_de_early + 1;
          if (hs_q && !cut_hs_o) begin
            if (!cut_vs_o) begin
              vs_seen_lo = 1'b1;
              cut_vs_tot = cut_vs_tot + 1;
              if (cut_dbl_o) cut_vs_dbl = cut_vs_dbl + 1;
            end else if (vs_seen_lo && cut_vs_o) begin
              vs_done_hi = 1'b1;
            end
          end
          hs_q = cut_hs_o;
        end
      end
      check(cut_vs_tot == 3 && cut_vs_dbl == 1,
            $sformatf("2A trial %0d: post-vid_rst VSYNC is full 3 lines (got tot=%0d dbl=%0d; stale dv_cut gives tot=2 dbl=0)",
                      trial, cut_vs_tot, cut_vs_dbl));
      check(cut_de_early == 0,
            $sformatf("2A trial %0d: de_out stays 0 until post-vid_rst VSYNC completes (%0d early)",
                      trial, cut_de_early));
    end
    cut_run = 1'b0;

    $display("=== PART 3A: POOL=1 video_out 24 kHz doubled + mid-VSYNC vid_rst + rst_blank ===");
    m_clk_mode = 2'd0;
    m_c31 = 1'b0; m_vclk_31 = 1'b0; m_vclk_15 = 1'b0;
    m_cfg_dbl_on = 1'b1; m_cfg_prog_on = 1'b0; m_cfg_deflicker = 2'd0; m_cfg_hoff = 4'd0; m_cfg_voff = 4'd0;
    m_vid_rst = 1'b0;
    m_run = 1'b1;
    repeat (8) @(posedge m_clk_sys);
    m_dot_rst = 1'b0;

    wait_m_fr(2);
    vm_before = m_vmode_togs;
    measure_vo_frame(vs_l, de_l, de_d, tot_l, f0, f1);
    check(vs_l == 3, $sformatf("3A: 24 kHz doubled VSYNC is 3 lines (got %0d)", vs_l));
    check(de_l == 800 && de_d == 800 * 640,
          $sformatf("3A: 24 kHz doubled active frame 800x640 (got %0d lines, %0d dots)", de_l, de_d));
    check(m_dbl_act && !m_il_act, "3A: dbl_active=1, il_active=0 in 24 kHz doubled");
    check(m_vmode_togs == vm_before,
          $sformatf("3A: vmode_31 steady in 24 kHz (%0d spurious toggles)", m_vmode_togs - vm_before));

    // Assert vid_rst mid-VSYNC (line 412 of 407..415, after 3-line cutter active) for 32 clk_vid cycles.
    while (!(m_vy == 412 && m_hx == 100)) @(posedge m_clk_sys);
    @(negedge m_clk_vid);
    m_vid_rst = 1'b1;
    repeat (32) @(negedge m_clk_vid);
    m_chk_rst_blank = 1'b1;
    m_vid_rst = 1'b0;
    measure_vo_frame(vs_l, de_l, de_d, tot_l, f0, f1);
    rb_early_snap = m_rb_de_early;
    m_chk_rst_blank = 1'b0;
    check(rb_early_snap == 0,
          $sformatf("3A: rst_blank holds de_out=0 until post-vid_rst VSYNC finishes (%0d early)", rb_early_snap));
    check(vs_l == 3, $sformatf("3A: post-vid_rst 24 kHz doubled VSYNC is full 3 lines (got %0d)", vs_l));
    check(de_l == 800 && de_d == 800 * 640,
          $sformatf("3A: post-vid_rst 24 kHz doubled active frame 800x640 (got %0d lines, %0d dots)", de_l, de_d));

    $display("=== PART 3B: POOL=1 switch 24 kHz -> 15 kHz 480i ===");
    vm_before = m_vmode_togs;
    @(negedge m_clk_vid);
    m_vid_rst = 1'b1;
    m_clk_mode = 2'd1;
    m_vclk_15 = 1'b1; m_vclk_31 = 1'b0; m_cfg_dbl_on = 1'b0; m_cfg_prog_on = 1'b0;
    repeat (32) @(negedge m_clk_vid);
    m_chk_rst_blank = 1'b1;
    m_vid_rst = 1'b0;

    // Settle 2 fields (interlacer locks ev_cyc on frame 2), then check 4 consecutive 480i fields.
    measure_vo_frame(vs_l, de_l, de_d, tot_l, f0, f1);
    measure_vo_frame(vs_l, de_l, de_d, tot_l, f0, f1);
    rb_early_snap = m_rb_de_early;
    m_chk_rst_blank = 1'b0;
    check(rb_early_snap == 0,
          $sformatf("3B: rst_blank holds de_out=0 across 24->15 kHz switch (%0d early)", rb_early_snap));
    check(m_vmode_togs == vm_before + 1,
          $sformatf("3B: vmode_31 toggled exactly once on 24->15 kHz (%0d toggles)", m_vmode_togs - vm_before));

    field_hist = 4'd0;
    sf1_mismatch = 0;
    for (f_idx = 0; f_idx < 4; f_idx = f_idx + 1) begin
      measure_vo_frame(vs_l, de_l, de_d, tot_l, f0, f1);
      field_hist[f_idx] = (f1 > f0);
      if (m_sf1 !== (m_il_act && !m_il_f)) sf1_mismatch = sf1_mismatch + 1;
      check(de_l == 240 && de_d == 240 * 640,
            $sformatf("3B field %0d: 480i 240x640 DE (got %0d lines, %0d dots, tot=%0d, f1=%0b)",
                      f_idx, de_l, de_d, tot_l, field_hist[f_idx]));
    end
    check((field_hist == 4'b0101) || (field_hist == 4'b1010),
          $sformatf("3B: 480i field alternates cleanly (hist=%04b)", field_hist));
    check(sf1_mismatch == 0, $sformatf("3B: scaler_f1 matches 480i polarity (%0d mismatches)", sf1_mismatch));

    $display("=== PART 3C: Async CDC coherence (clk_sys -> clk_vid) + 240p lock ===");
    vm_before = m_vmode_togs;
    m_cdc_mon = 1'b1;
    m_cdc_toggle = 1'b1;
    wait_m_fr(m_fr + 6);
    cdc_ok_snap = m_cdc_fields_ok;
    cdc_t0_snap = m_cdc_seen_t0;
    cdc_t1_snap = m_cdc_seen_t1;
    cdc_th_snap = m_cdc_torn_hbp;
    cdc_tp_snap = m_cdc_torn_pair;
    m_cdc_toggle = 1'b0;
    m_cdc_mon = 1'b0;
    check(cdc_th_snap == 0 && cdc_tp_snap == 0 && cdc_ok_snap >= 4,
          $sformatf("3C: async CDC vector coherent (%0d ok fields, t0=%0d, t1=%0d, torn_hbp=%0d, torn_pair=%0d)",
                    cdc_ok_snap, cdc_t0_snap, cdc_t1_snap, cdc_th_snap, cdc_tp_snap));

    // Settle on Tuple 1 (240p progressive, h_off=7, v_off=7, deflicker=2) and verify exact 240p lock.
    @(posedge m_clk_sys);
    m_cfg_prog_on = 1'b1; m_cfg_hoff = 4'd7; m_cfg_voff = 4'd7; m_cfg_deflicker = 2'd2; m_cfg_dbl_on = 1'b0;
    wait_m_fr(m_fr + 3);
    measure_vo_frame(vs_l, de_l, de_d, tot_l, f0, f1);
    check(f1 == 0 && !m_sf1 && tot_l == 279 && de_l == 240 && de_d == 240 * 640,
          $sformatf("3C: 240p locked cleanly (tot=%0d, de=%0dx%0d, f1_cnt=%0d, sf1=%0b)",
                    tot_l, de_l, (de_l > 0) ? de_d / de_l : 0, f1, m_sf1));
    check(m_vmode_togs == vm_before,
          $sformatf("3C: vmode_31 did not toggle on CDC/240p changes (%0d toggles)", m_vmode_togs - vm_before));

    $display("=== PART 3D: POOL=1 switch 15 kHz -> 31 kHz -> 24 kHz doubled ===");
    // 15 kHz -> 31 kHz
    vm_before = m_vmode_togs;
    @(negedge m_clk_vid);
    m_vid_rst = 1'b1;
    m_clk_mode = 2'd2;
    m_c31 = 1'b1; m_vclk_15 = 1'b0; m_vclk_31 = 1'b1;
    m_cfg_dbl_on = 1'b1; m_cfg_prog_on = 1'b0; m_cfg_hoff = 4'd0; m_cfg_voff = 4'd0; m_cfg_deflicker = 2'd0;
    repeat (32) @(negedge m_clk_vid);
    m_chk_rst_blank = 1'b1;
    m_vid_rst = 1'b0;

    measure_vo_frame(vs_l, de_l, de_d, tot_l, f0, f1);
    measure_vo_frame(vs_l, de_l, de_d, tot_l, f0, f1);
    rb_early_snap = m_rb_de_early;
    m_chk_rst_blank = 1'b0;
    check(rb_early_snap == 0,
          $sformatf("3D: rst_blank holds de_out=0 across 15->31 kHz switch (%0d early)", rb_early_snap));
    check(m_vmode_togs == vm_before + 1,
          $sformatf("3D: vmode_31 toggled exactly once on 15->31 kHz (%0d toggles)", m_vmode_togs - vm_before));
    check(!m_dbl_act && !m_il_act && de_l == 400 && de_d == 400 * 640,
          $sformatf("3D: 31 kHz passes through undoubled 400x640 (dbl=%0b il=%0b de=%0d dots=%0d)",
                    m_dbl_act, m_il_act, de_l, de_d));

    // 31 kHz -> 24 kHz doubled
    vm_before = m_vmode_togs;
    @(negedge m_clk_vid);
    m_vid_rst = 1'b1;
    m_clk_mode = 2'd0;
    m_c31 = 1'b0; m_vclk_15 = 1'b0; m_vclk_31 = 1'b0; m_cfg_dbl_on = 1'b1;
    repeat (32) @(negedge m_clk_vid);
    m_chk_rst_blank = 1'b1;
    m_vid_rst = 1'b0;

    measure_vo_frame(vs_l, de_l, de_d, tot_l, f0, f1);
    measure_vo_frame(vs_l, de_l, de_d, tot_l, f0, f1);
    rb_early_snap = m_rb_de_early;
    m_chk_rst_blank = 1'b0;
    check(rb_early_snap == 0,
          $sformatf("3D: rst_blank holds de_out=0 across 31->24 kHz switch (%0d early)", rb_early_snap));
    check(m_vmode_togs == vm_before + 1,
          $sformatf("3D: vmode_31 toggled exactly once on 31->24 kHz (%0d toggles)", m_vmode_togs - vm_before));
    check(m_dbl_act && !m_il_act && vs_l == 3 && de_l == 800 && de_d == 800 * 640,
          $sformatf("3D: 24 kHz doubled recovered cleanly (dbl=%0b vs=%0d de=%0d dots=%0d)",
                    m_dbl_act, vs_l, de_l, de_d));
    check(m_overlap == 0, $sformatf("3D: dbl_active && il_active never overlapped (%0d cycles)", m_overlap));
    m_run = 1'b0;

    $display("=== PART 1C: pc9821_line_doubler rst && ce && !ce2 guard ===");
    ld_run = 1'b1;
    @(negedge ld_clk);
    ld0_rst = 1'b1; ld0_ce = 1'b1; ld0_ce2 = 1'b0;
    repeat (2) @(negedge ld_clk);
    ld0_ce = 1'b0; ld0_ce2 = 1'b1; ld0_rst = 1'b0;
    check(1'b1, "1C: ce && !ce2 while held in rst did not trigger $fatal");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_VIDEO_OUT_CONTRACT: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_VIDEO_OUT_CONTRACT: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #2_000_000_000_000;  // 2 s simulated watchdog
    $fatal(1, "TB_PC9821_VIDEO_OUT_CONTRACT: TIMEOUT");
  end
endmodule

`default_nettype wire
