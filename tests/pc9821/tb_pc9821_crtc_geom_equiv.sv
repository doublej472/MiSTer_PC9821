`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The CRTC's registered raster geometry (V1-a: the clamped totals registered from the SYNC block as it arrives on the frame-boundary edge the copy of the block uses, and every derived compare operand - HACTIVE, the HSYNC/VSYNC bounds, the frame-end/walk-slot bounds - registered every clk_sys from them, one clk_sys behind, so every raster compare reads a register) is cycle-for-cycle identical to the pre-change module (pc9821_crtc_ref.sv, the module as of ad9ed84c): over tens of frames of random, default-perturbed and clamp-extreme SYNC blocks (every field at zero and at its maximum, cr past the line, lf of 0/1/1024, an all-zero blanking), with the block's last byte landing one cycle before, ON and one cycle after the frame-boundary edge, random command/MODE/CRTC/palette/text-RAM traffic, irregular pixel_ce, and machine resets mid-frame, right after a SYNC write and on the frame-boundary edge, every one of the module's 57 outputs but the two sync pins (de, o_htotal/o_vtotal/o_vbp, the frame and snapshot strobes, the vsync IRQ and status bits, the text fetch and render ports, the palette ports, io_dout) matches on every clk_sys cycle - with the text-modes lane's three stated exceptions: the stimulus keeps the CRTC render registers, CSRFORM's LR and the PRAM partition lengths at their power-on values (the domain where the text line sequencer IS the old 16-line grid; beyond it tb_pc9821_text_modes holds NP2kai's maketext), the kanji row cache's bank NAME (jc_rd_bank) is not compared, and the text fetch/render ports are compared on active lines below 511 (a taller frame now fetches rows 32-35 instead of truncating them); and gfx_dig is compared against the reference's live digital palette registers rather than its frame-boundary copy (the digital palette now reaches the screen at once, as on the real Xe10); and the Xe10 kit-2 exceptions (the TXTMODE /D captures): a block whose raw x is below 100 has its C/R byte raised to x = 100 (the shipped module's 24 kHz x floor is the machine's 90, docs/probes/KIT2-XE10-TXTMODE.TXT:36, where the reference clamps at 100), every block is followed by PITCH = its own C/R byte (a SYNC block's C/R byte now loads the pitch) and the pitch family (o_v_pitch, dbg_pitch, o_v_row0_stale, the text fetch/render ports) is compared only from two lines after the two modules' pitch registers and copies agree again, and the text fetch/render ports only while the shipped module's last cell is the reference's fixed 79/39 (a block at least 80 cells wide) and from two lines after. GDC status bit 6 (o_stat_blank and bit 6 of a 0x60 status read) is not compared: the shipped module raises it over the line's first HTOTAL - HACTIVE dots, at the VSYNC fall as the Xe10 does (XE10Y /K3M), which tb_pc9821_crtc_blank_phase holds. The hs_out/vs_out pins are not compared either (both sides tied to 0 in the compare vectors); tb_pc9821_gdc_sync_raster pins them.


// ==== DUT ====
// pc9821_crtc vs pc9821_crtc_ref, every input shared.
module tb_pc9821_crtc_geom_equiv;
  reg clk_sys = 0;
  always #5 clk_sys = ~clk_sys;
  reg        rst_n_sys = 0, pixel_ce = 1;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_addr = 8'h60, io_din = 8'h00;
  reg [13:0] tram_cpu_addr = 0;
  reg  [7:0] tram_cpu_din = 0;
  reg        tram_cpu_we = 0;
  reg  [2:0] boot_order_sel = 0;
  reg        wk_tr_read = 0;
  reg [13:0] wk_tr_addr = 0;
  reg [15:0] ank_word = 0;
  reg [31:0] jc_rd_q = 0;
  reg  [7:0] cg_ram_vid_q = 0;
  reg        vsync_irq_arm = 0;

  wire [7:0] d_io_dout, r_io_dout;
  wire [10:0] d_gdc_ff2_state, r_gdc_ff2_state;
  wire [7:0] d_tram_cpu_dout, r_tram_cpu_dout;
  wire [7:0] d_o_tram_vid_q, r_o_tram_vid_q;
  wire [10:0] d_ank_rd_addr, r_ank_rd_addr;
  wire [1:0] d_jc_rd_bank, r_jc_rd_bank;
  wire [6:0] d_jc_rd_cell, r_jc_rd_cell;
  wire [1:0] d_jc_rd_word, r_jc_rd_word;
  wire [12:0] d_cg_ram_vid_addr, r_cg_ram_vid_addr;
  wire [7:0] d_o_v_pitch, r_o_v_pitch;
  wire d_o_v_col40, r_o_v_col40;
  wire [15:0] d_o_v_sad, r_o_v_sad;
  wire d_o_v_row0_stale, r_o_v_row0_stale;
  wire [9:0] d_o_vline, r_o_vline;
  wire [9:0] d_o_hdot, r_o_hdot;
  wire [9:0] d_o_htotal, r_o_htotal;
  wire [9:0] d_o_vtotal, r_o_vtotal;
  wire [5:0] d_o_vbp, r_o_vbp;
  wire d_o_frame_end, r_o_frame_end;
  wire d_o_cfg_snap, r_o_cfg_snap;
  wire d_o_cfg_pending, r_o_cfg_pending;
  wire d_o_display_page, r_o_display_page;
  wire d_o_stat_blank, r_o_stat_blank;
  wire d_o_stat_vsync, r_o_stat_vsync;
  wire d_vsync_active, r_vsync_active;
  wire d_vsync_edge, r_vsync_edge;
  wire d_vsync_irq, r_vsync_irq;
  wire d_disp_on, r_disp_on;
  wire d_gfx_access_page, r_gfx_access_page;
  wire d_gfx_egc_gate, r_gfx_egc_gate;
  wire [15:0] d_dbg_sad, r_dbg_sad;
  wire [7:0] d_dbg_pitch, r_dbg_pitch;
  wire d_dbg_col40, r_dbg_col40;
  wire d_dbg_disp, r_dbg_disp;
  wire d_text_opaque, r_text_opaque;
  wire d_text_cell, r_text_cell;
  wire [11:0] d_text_colour, r_text_colour;
  wire [9:0] d_pix_dot, r_pix_dot;
  wire d_pix_h_active, r_pix_h_active;
  wire d_pix_v_active, r_pix_v_active;
  wire d_gfx_odd_line, r_gfx_odd_line;
  wire d_gfx_mode16, r_gfx_mode16;
  wire [31:0] d_gfx_dig, r_gfx_dig;
  wire d_pal_wr_en, r_pal_wr_en;
  wire [3:0] d_pal_wr_idx, r_pal_wr_idx;
  wire [1:0] d_pal_wr_chan, r_pal_wr_chan;
  wire [3:0] d_pal_wr_data, r_pal_wr_data;
  wire d_pal256_wr_en, r_pal256_wr_en;
  wire [7:0] d_pal256_wr_idx, r_pal256_wr_idx;
  wire [1:0] d_pal256_wr_chan, r_pal256_wr_chan;
  wire [7:0] d_pal256_wr_data, r_pal256_wr_data;
  wire d_gfx_pegc_256, r_gfx_pegc_256;
  wire d_gfx_pegc_256e, r_gfx_pegc_256e;
  wire d_hs_out, r_hs_out;
  wire d_vs_out, r_vs_out;
  wire d_de_out, r_de_out;

  pc9821_crtc dut (
      .crt31k(1'b0),
      .gfx_win_on(1'b0),
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .rst_n_vid(rst_n_sys), .pixel_ce(pixel_ce), .io_wr(io_wr),
      .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din),
      .tram_cpu_addr(tram_cpu_addr), .tram_cpu_din(tram_cpu_din), .tram_cpu_we(tram_cpu_we),
      .boot_order_sel(boot_order_sel), .wk_tr_read(wk_tr_read), .wk_tr_addr(wk_tr_addr),
      .ank_word(ank_word), .jc_rd_q(jc_rd_q), .cg_ram_vid_q(cg_ram_vid_q),
      .vsync_irq_arm(vsync_irq_arm), .io_dout(d_io_dout), .gdc_ff2_state(d_gdc_ff2_state),
      .tram_cpu_dout(d_tram_cpu_dout), .o_tram_vid_q(d_o_tram_vid_q),
      .ank_rd_addr(d_ank_rd_addr), .jc_rd_bank(d_jc_rd_bank), .jc_rd_cell(d_jc_rd_cell),
      .jc_rd_word(d_jc_rd_word), .cg_ram_vid_addr(d_cg_ram_vid_addr), .o_v_pitch(d_o_v_pitch),
      .o_v_col40(d_o_v_col40), .o_v_sad(d_o_v_sad), .o_v_row0_stale(d_o_v_row0_stale),
      .o_vline(d_o_vline), .o_hdot(d_o_hdot), .o_htotal(d_o_htotal), .o_vtotal(d_o_vtotal),
      .o_vbp(d_o_vbp), .o_frame_end(d_o_frame_end), .o_cfg_snap(d_o_cfg_snap),
      .o_cfg_pending(d_o_cfg_pending), .o_display_page(d_o_display_page),
      .o_stat_blank(d_o_stat_blank), .o_stat_vsync(d_o_stat_vsync),
      .vsync_active(d_vsync_active), .vsync_edge(d_vsync_edge), .vsync_irq(d_vsync_irq),
      .disp_on(d_disp_on), .gfx_access_page(d_gfx_access_page), .gfx_egc_gate(d_gfx_egc_gate),
      .dbg_sad(d_dbg_sad), .dbg_pitch(d_dbg_pitch), .dbg_col40(d_dbg_col40),
      .dbg_disp(d_dbg_disp), .text_opaque(d_text_opaque), .text_cell(d_text_cell),
      .text_colour(d_text_colour), .pix_dot(d_pix_dot), .pix_h_active(d_pix_h_active),
      .pix_v_active(d_pix_v_active), .gfx_odd_line(d_gfx_odd_line), .gfx_mode16(d_gfx_mode16),
      .gfx_dig(d_gfx_dig), .pal_wr_en(d_pal_wr_en), .pal_wr_idx(d_pal_wr_idx),
      .pal_wr_chan(d_pal_wr_chan), .pal_wr_data(d_pal_wr_data),
      .pal256_wr_en(d_pal256_wr_en), .pal256_wr_idx(d_pal256_wr_idx),
      .pal256_wr_chan(d_pal256_wr_chan), .pal256_wr_data(d_pal256_wr_data),
      .pal256_rd_q(d_pal256_rd_q),
      .gfx_pegc_256(d_gfx_pegc_256), .gfx_pegc_256e(d_gfx_pegc_256e), .hs_out(d_hs_out),
      .vs_out(d_vs_out), .de_out(d_de_out));
  wire [23:0] d_pal256_rd_q;
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_gfx_palette dut_pal (
      .clk(clk_sys), .idx(8'd0), .mode16(1'b0), .dig(32'd0),
      .we(1'b0), .widx(4'd0), .wchan(2'd0), .wdata(4'd0), .colour(),
      .p256_we(d_pal256_wr_en), .p256_widx(d_pal256_wr_idx),
      .p256_wchan(d_pal256_wr_chan), .p256_wdata(d_pal256_wr_data),
      .idx256(8'd0), .colour256(), .p256_rdata(d_pal256_rd_q));
  /* verilator lint_on PINCONNECTEMPTY */
  pc9821_crtc_ref ref0 (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(pixel_ce), .io_wr(io_wr),
      .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din),
      .tram_cpu_addr(tram_cpu_addr), .tram_cpu_din(tram_cpu_din), .tram_cpu_we(tram_cpu_we),
      .boot_order_sel(boot_order_sel), .wk_tr_read(wk_tr_read), .wk_tr_addr(wk_tr_addr),
      .ank_word(ank_word), .jc_rd_q(jc_rd_q), .cg_ram_vid_q(cg_ram_vid_q),
      .vsync_irq_arm(vsync_irq_arm), .io_dout(r_io_dout), .gdc_ff2_state(r_gdc_ff2_state),
      .tram_cpu_dout(r_tram_cpu_dout), .o_tram_vid_q(r_o_tram_vid_q),
      .ank_rd_addr(r_ank_rd_addr), .jc_rd_bank(r_jc_rd_bank), .jc_rd_cell(r_jc_rd_cell),
      .jc_rd_word(r_jc_rd_word), .cg_ram_vid_addr(r_cg_ram_vid_addr), .o_v_pitch(r_o_v_pitch),
      .o_v_col40(r_o_v_col40), .o_v_sad(r_o_v_sad), .o_v_row0_stale(r_o_v_row0_stale),
      .o_vline(r_o_vline), .o_hdot(r_o_hdot), .o_htotal(r_o_htotal), .o_vtotal(r_o_vtotal),
      .o_vbp(r_o_vbp), .o_frame_end(r_o_frame_end), .o_cfg_snap(r_o_cfg_snap),
      .o_cfg_pending(r_o_cfg_pending), .o_display_page(r_o_display_page),
      .o_stat_blank(r_o_stat_blank), .o_stat_vsync(r_o_stat_vsync),
      .vsync_active(r_vsync_active), .vsync_edge(r_vsync_edge), .vsync_irq(r_vsync_irq),
      .disp_on(r_disp_on), .gfx_access_page(r_gfx_access_page), .gfx_egc_gate(r_gfx_egc_gate),
      .dbg_sad(r_dbg_sad), .dbg_pitch(r_dbg_pitch), .dbg_col40(r_dbg_col40),
      .dbg_disp(r_dbg_disp), .text_opaque(r_text_opaque), .text_cell(r_text_cell),
      .text_colour(r_text_colour), .pix_dot(r_pix_dot), .pix_h_active(r_pix_h_active),
      .pix_v_active(r_pix_v_active), .gfx_odd_line(r_gfx_odd_line), .gfx_mode16(r_gfx_mode16),
      .gfx_dig(r_gfx_dig), .pal_wr_en(r_pal_wr_en), .pal_wr_idx(r_pal_wr_idx),
      .pal_wr_chan(r_pal_wr_chan), .pal_wr_data(r_pal_wr_data),
      .pal256_wr_en(r_pal256_wr_en), .pal256_wr_idx(r_pal256_wr_idx),
      .pal256_wr_chan(r_pal256_wr_chan), .pal256_wr_data(r_pal256_wr_data),
      .gfx_pegc_256(r_gfx_pegc_256), .gfx_pegc_256e(r_gfx_pegc_256e), .hs_out(r_hs_out),
      .vs_out(r_vs_out), .de_out(r_de_out));

  reg tall_prev = 1'b0;
  always @(posedge clk_sys)
    if (r_pix_v_active && r_o_vline >= 10'd511) tall_prev <= 1'b1;
    else if (r_o_vline == 10'd0 && r_o_hdot == 10'd16) tall_prev <= 1'b0;
  // Out of the compare, where the shipped module differs from the pre-change text on purpose: the SYNC C/R byte loads the text pitch and the 24 kHz x floor is 90, not NP2kai's 100
  // (docs/probes/KIT2-XE10-TXTMODE.TXT:36); the digital palette is live (docs/probes/XE10T-XE10-RASTER.TXT:28); status bit 6 rises at the VSYNC fall
  // (docs/probes/XE10Y-XE10-K3M.TXT:38); hs_out porches follow the uPD7220 field map (MAME upd7220.cpp:1243-1246), vs_out moves on the HSYNC edge (MAME update_vsync_timer).
  // Black-box trackers for the intentional DUT-vs-ref differences (SYNC C/R loads pitch; HACTIVE < 640 clamps last cell).
  reg [7:0] tb_sync [0:7];
  reg [7:0] tb_dut_pitch;
  reg       tb_sync_pend, tb_cmd_act, tb_pram_act;
  reg [2:0] tb_sync_cnt, tb_cur_k, tb_param_cnt;
  reg [3:0] tb_pram_ptr;
  reg       tb_lc_diff;
  wire      tb_rst_cmd = (io_din == 8'h00) || (io_din == 8'h01) || (io_din == 8'h09);
  function automatic [9:0] tb_hact_of(input [7:0] b1, b2, b3, b4);
    reg [9:0] cr, x_raw, x_cl, hactmax;
    reg [12:0] hact8;
    begin
      cr      = {2'b00, b1} + 10'd2;
      x_raw   = cr + {5'd0, b2[4:0]} + {4'd0, b3[7:2]} + {4'd0, b4[5:0]} + 10'd3;
      x_cl    = (x_raw < 10'd90) ? 10'd90 : (x_raw > 10'd112) ? 10'd112 : x_raw;
      hact8   = {cr, 3'b000};
      hactmax = (x_cl * 10'd8) - 10'd8;
      tb_hact_of = (hact8 > {3'b000, hactmax}) ? hactmax : hact8[9:0];
    end
  endfunction
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      tb_sync[0] <= 8'h10; tb_sync[1] <= 8'h4e; tb_sync[2] <= 8'h07; tb_sync[3] <= 8'h25;
      tb_sync[4] <= 8'h07; tb_sync[5] <= 8'h07; tb_sync[6] <= 8'h90; tb_sync[7] <= 8'h65;
      tb_dut_pitch <= 8'd80;
      tb_sync_pend <= 1'b0; tb_sync_cnt <= 3'd0;
      tb_cmd_act   <= 1'b0; tb_cur_k <= 3'd0; tb_param_cnt <= 3'd0;
      tb_pram_act  <= 1'b0; tb_pram_ptr <= 4'd0;
      tb_lc_diff   <= 1'b0;
    end else begin
      if (pixel_ce && d_o_frame_end)
        tb_lc_diff <= (tb_hact_of(tb_sync[1], tb_sync[2], tb_sync[3], tb_sync[4]) < 10'd640);
      if (io_wr && io_addr == 8'h60) begin
        if (tb_sync_pend) begin
          tb_sync[tb_sync_cnt] <= io_din;
          if (tb_sync_cnt == 3'd1) tb_dut_pitch <= {io_din[7:1], 1'b0};
          if (tb_sync_cnt == 3'd7) begin tb_sync_pend <= 1'b0; tb_sync_cnt <= 3'd0; end
          else tb_sync_cnt <= tb_sync_cnt + 3'd1;
        end else if (tb_pram_act) begin
          tb_pram_ptr <= tb_pram_ptr + 4'd1;
          if (tb_pram_ptr == 4'd15) tb_pram_act <= 1'b0;
        end else if (tb_cmd_act) begin
          if (tb_param_cnt + 3'd1 == ((tb_cur_k == 3'd1 || tb_cur_k == 3'd2) ? 3'd3 : 3'd1)) begin
            tb_cmd_act <= 1'b0; tb_param_cnt <= 3'd0;
            if (tb_cur_k == 3'd0) tb_dut_pitch <= {io_din[7:1], 1'b0};
          end else tb_param_cnt <= tb_param_cnt + 3'd1;
        end
      end else if (io_wr && io_addr == 8'h62) begin
        tb_cur_k <= (io_din == 8'h47) ? 3'd0 : (io_din == 8'h49) ? 3'd1 : (io_din == 8'h4B) ? 3'd2 :
                    (io_din == 8'h06) ? 3'd3 : (io_din == 8'hE0) ? 3'd4 : 3'd5;
        tb_sync_pend <= (io_din == 8'h0E) || (io_din == 8'h0F) || tb_rst_cmd;
        tb_sync_cnt  <= 3'd0;
        tb_pram_act  <= (io_din[7:4] == 4'h7);
        tb_pram_ptr  <= io_din[3:0];
        if (io_din == 8'h0E || io_din == 8'h0F || io_din == 8'h0D || io_din == 8'h6B ||
            io_din == 8'h0C || io_din == 8'h05 || tb_rst_cmd)
          tb_cmd_act <= 1'b0;
        else if (io_din == 8'h06 || io_din == 8'h47 || io_din == 8'h49 || io_din == 8'h4B) begin
          tb_cmd_act <= 1'b1; tb_param_cnt <= 3'd0;
        end else tb_cmd_act <= 1'b0;
      end
    end
  end

  wire p_diff = (tb_dut_pitch != ref0.pitch) || (d_o_v_pitch != ref0.v_pitch) ||
                (d_o_v_row0_stale != r_o_v_row0_stale);
  wire lc_diff = tb_lc_diff;
  reg [1:0] p_tail = 2'd0, lc_tail = 2'd0;
  wire line_tick = pixel_ce && (r_o_hdot == r_o_htotal - 10'd1);
  always @(posedge clk_sys) begin
    if (p_diff) p_tail <= 2'd3; else if (line_tick && p_tail != 2'd0) p_tail <= p_tail - 2'd1;
    if (lc_diff) lc_tail <= 2'd3; else if (line_tick && lc_tail != 2'd0) lc_tail <= lc_tail - 2'd1;
  end
  wire p_cmp  = !p_diff && (p_tail == 2'd0);
  wire lc_cmp = !lc_diff && (lc_tail == 2'd0);
  wire fetch_cmp = r_pix_v_active && (r_o_vline < 10'd511) &&
                   !(tall_prev && r_o_vline == 10'd0 && r_o_hdot < 10'd16) && p_cmp && lc_cmp;
  wire [7:0] dm_o_v_pitch = p_cmp ? d_o_v_pitch : 8'd0;
  wire [7:0] rm_o_v_pitch = p_cmp ? r_o_v_pitch : 8'd0;
  wire [7:0] dm_dbg_pitch = p_cmp ? d_dbg_pitch : 8'd0;
  wire [7:0] rm_dbg_pitch = p_cmp ? r_dbg_pitch : 8'd0;
  wire dm_o_v_row0_stale = p_cmp ? d_o_v_row0_stale : 1'b0;
  wire rm_o_v_row0_stale = p_cmp ? r_o_v_row0_stale : 1'b0;
  integer text_cmp_cycles = 0;
  always @(posedge clk_sys) if (fetch_cmp) text_cmp_cycles = text_cmp_cycles + 1;
  wire [7:0] dm_o_tram_vid_q = fetch_cmp ? d_o_tram_vid_q : 8'd0;
  wire [7:0] rm_o_tram_vid_q = fetch_cmp ? r_o_tram_vid_q : 8'd0;
  wire [10:0] dm_ank_rd_addr = fetch_cmp ? d_ank_rd_addr : 11'd0;
  wire [10:0] rm_ank_rd_addr = fetch_cmp ? r_ank_rd_addr : 11'd0;
  wire [6:0] dm_jc_rd_cell = fetch_cmp ? d_jc_rd_cell : 7'd0;
  wire [6:0] rm_jc_rd_cell = fetch_cmp ? r_jc_rd_cell : 7'd0;
  wire [1:0] dm_jc_rd_word = fetch_cmp ? d_jc_rd_word : 2'd0;
  wire [1:0] rm_jc_rd_word = fetch_cmp ? r_jc_rd_word : 2'd0;
  wire [12:0] dm_cg_ram_vid_addr = fetch_cmp ? d_cg_ram_vid_addr : 13'd0;
  wire [12:0] rm_cg_ram_vid_addr = fetch_cmp ? r_cg_ram_vid_addr : 13'd0;
  wire [0:0] dm_text_opaque = fetch_cmp ? d_text_opaque : 1'd0;
  wire [0:0] rm_text_opaque = fetch_cmp ? r_text_opaque : 1'd0;
  wire [0:0] dm_text_cell = fetch_cmp ? d_text_cell : 1'd0;
  wire [0:0] rm_text_cell = fetch_cmp ? r_text_cell : 1'd0;
  wire [11:0] dm_text_colour = fetch_cmp ? d_text_colour : 12'd0;
  wire [11:0] rm_text_colour = fetch_cmp ? r_text_colour : 12'd0;
  wire [31:0] r_gfx_dig_live = {ref0.dig_a8, ref0.dig_aa, ref0.dig_ac, ref0.dig_ae};
  wire d_o_stat_blank_m = 1'b0, r_o_stat_blank_m = 1'b0;
  wire [7:0] d_io_dout_m = (io_addr == 8'h60) ? (d_io_dout & 8'hBF) : d_io_dout;
  wire [7:0] r_io_dout_m = (io_addr == 8'h60) ? (r_io_dout & 8'hBF) : r_io_dout;
  localparam integer OW = 275;
  wire [OW-1:0] d_all = {d_io_dout_m, d_gdc_ff2_state, d_tram_cpu_dout, dm_o_tram_vid_q, dm_ank_rd_addr, 2'b00 /* jc_rd_bank: see the note */, dm_jc_rd_cell, dm_jc_rd_word, dm_cg_ram_vid_addr, dm_o_v_pitch, d_o_v_col40, d_o_v_sad, dm_o_v_row0_stale, d_o_vline, d_o_hdot, d_o_htotal, d_o_vtotal, d_o_vbp, d_o_frame_end, d_o_cfg_snap, d_o_cfg_pending, d_o_display_page, d_o_stat_blank_m, d_o_stat_vsync, d_vsync_active, d_vsync_edge, d_vsync_irq, d_disp_on, d_gfx_access_page, d_gfx_egc_gate, d_dbg_sad, dm_dbg_pitch, d_dbg_col40, d_dbg_disp, dm_text_opaque, dm_text_cell, dm_text_colour, d_pix_dot, d_pix_h_active, d_pix_v_active, d_gfx_odd_line, d_gfx_mode16, d_gfx_dig, d_pal_wr_en, d_pal_wr_idx, d_pal_wr_chan, d_pal_wr_data, d_pal256_wr_en, d_pal256_wr_idx, d_pal256_wr_chan, d_pal256_wr_data, d_gfx_pegc_256, d_gfx_pegc_256e, 1'b0 /* hs_out: see below */, 1'b0 /* vs_out: see below */, d_de_out};
  wire [OW-1:0] r_all = {r_io_dout_m, r_gdc_ff2_state, r_tram_cpu_dout, rm_o_tram_vid_q, rm_ank_rd_addr, 2'b00 /* jc_rd_bank: see the note */, rm_jc_rd_cell, rm_jc_rd_word, rm_cg_ram_vid_addr, rm_o_v_pitch, r_o_v_col40, r_o_v_sad, rm_o_v_row0_stale, r_o_vline, r_o_hdot, r_o_htotal, r_o_vtotal, r_o_vbp, r_o_frame_end, r_o_cfg_snap, r_o_cfg_pending, r_o_display_page, r_o_stat_blank_m, r_o_stat_vsync, r_vsync_active, r_vsync_edge, r_vsync_irq, r_disp_on, r_gfx_access_page, r_gfx_egc_gate, r_dbg_sad, rm_dbg_pitch, r_dbg_col40, r_dbg_disp, rm_text_opaque, rm_text_cell, rm_text_colour, r_pix_dot, r_pix_h_active, r_pix_v_active, r_gfx_odd_line, r_gfx_mode16, r_gfx_dig_live /* gfx_dig: see the note */, r_pal_wr_en, r_pal_wr_idx, r_pal_wr_chan, r_pal_wr_data, r_pal256_wr_en, r_pal256_wr_idx, r_pal256_wr_chan, r_pal256_wr_data, r_gfx_pegc_256, r_gfx_pegc_256e, 1'b0 /* hs_out: see below */, 1'b0 /* vs_out: see below */, r_de_out};

  // ==== CHECKS ====
  integer errors = 0, cycles = 0, frames = 0, hs_edges = 0, vs_edges = 0;
  integer syncs = 0, edge_lands = 0, resets = 0, clamp_blocks = 0;
  integer seed = 12345;
  reg hs_d = 1, vs_d = 1;
  reg seen_reset = 0;
  always @(posedge clk_sys) begin
    cycles = cycles + 1;
    if (!rst_n_sys) seen_reset <= 1;
    if (seen_reset && d_all !== r_all) begin
      errors = errors + 1;
      if (errors <= 10)
        $display("MISMATCH cycle %0d at line %0d dot %0d: dut^ref %h (hs %b/%b vs %b/%b de %b/%b fe %b/%b htot %0d/%0d vtot %0d/%0d)",
                 cycles, r_o_vline, r_o_hdot, d_all ^ r_all, d_hs_out, r_hs_out, d_vs_out, r_vs_out, d_de_out, r_de_out,
                 d_o_frame_end, r_o_frame_end, d_o_htotal, r_o_htotal, d_o_vtotal, r_o_vtotal);
    end
    if (rst_n_sys && pixel_ce && r_o_frame_end) frames = frames + 1;
    hs_d <= r_hs_out; vs_d <= r_vs_out;
    if (hs_d && !r_hs_out) hs_edges = hs_edges + 1;
    if (vs_d && !r_vs_out) vs_edges = vs_edges + 1;
  end

  integer ce_mode = 0;
  always @(negedge clk_sys) begin
    ank_word     <= $random(seed);
    jc_rd_q      <= $random(seed);
    cg_ram_vid_q <= $random(seed);
    wk_tr_read   <= (($random(seed) & 63) == 0);
    wk_tr_addr   <= ($random(seed) & 14'h3FFF) % 14'd12288;
    tram_cpu_we  <= (($random(seed) & 31) == 0);
    tram_cpu_addr <= $random(seed);
    tram_cpu_din <= $random(seed);
    if (($random(seed) & 1023) == 0) vsync_irq_arm <= ~vsync_irq_arm;
    pixel_ce <= (ce_mode == 0) ? 1'b1 : (ce_mode == 1) ? (($random(seed) & 3) != 0)
                                                       : (($random(seed) & 1) != 0);
  end

  task automatic wr(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk_sys); io_addr = a; io_din = d; io_wr = 1;
      @(negedge clk_sys); io_wr = 0;
    end
  endtask
  task automatic rd(input [7:0] a);
    begin
      @(negedge clk_sys); io_addr = a; io_rd = 1;
      @(negedge clk_sys); io_rd = 0;
    end
  endtask

  reg [7:0] blk [0:7];
  integer x_floor_moves = 0;
  task automatic make_block(input integer k);
    integer f, x_raw;
    begin
      blk[0] = 8'h10; blk[1] = 8'h4e; blk[2] = 8'h07; blk[3] = 8'h25;
      blk[4] = 8'h07; blk[5] = 8'h07; blk[6] = 8'h90; blk[7] = 8'h65;
      if (k == 0) begin
        for (f = 0; f < 8; f = f + 1) blk[f] = $random(seed);
      end else if (k == 1) begin
        f = 1 + ({$random(seed)} % 7);
        blk[f] = blk[f] ^ (8'h01 << ({$random(seed)} % 8));
      end else begin
        clamp_blocks = clamp_blocks + 1;
        case ({$random(seed)} % 6)
          0: begin blk[1] = 8'hFF; end
          1: begin blk[2] = 8'h00; blk[3] = 8'h00; blk[4] = 8'h00;
                   blk[5] = 8'h00; blk[7] = blk[7] & 8'h03; end
          2: begin blk[6] = 8'h00; blk[7] = 8'h00; end
          3: begin blk[6] = 8'h01; blk[7] = 8'hFC; end
          4: begin blk[2] = 8'hFF; blk[3] = 8'hFF; blk[4] = 8'hFF;
                   blk[5] = 8'hFF; blk[6] = 8'hFF; blk[7] = 8'hFF; end
          default: begin blk[1] = 8'h00; blk[6] = 8'h40; blk[7] = 8'h02; end
        endcase
      end
      x_raw = blk[1] + 2 + (blk[2] & 8'h1F) + (blk[3] >> 2) + (blk[4] & 8'h3F) + 3;
      if (x_raw < 100) begin
        blk[1] = blk[1] + (100 - x_raw);
        x_floor_moves = x_floor_moves + 1;
      end
    end
  endtask

  task automatic sync_block(input integer land);
    integer i, g;
    begin
      wr(8'h62, ($random(seed) & 1) ? 8'h0F : 8'h0E);
      for (i = 0; i < 7; i = i + 1) begin
        wr(8'h60, blk[i]);
        for (g = {$random(seed)} % 4; g > 0; g = g - 1) @(negedge clk_sys);
      end
      if (land == 0) wr(8'h60, blk[7]);
      else begin
        @(negedge clk_sys);
        while (!(r_o_frame_end && pixel_ce)) @(negedge clk_sys);
        if (land == 1) begin
          @(negedge clk_sys);
          while (!(r_o_vline == r_o_vtotal - 10'd1 && r_o_hdot == r_o_htotal - 10'd2)) @(negedge clk_sys);
          io_addr = 8'h60; io_din = blk[7]; io_wr = 1;
          @(negedge clk_sys); io_wr = 0;
        end else if (land == 2) begin
          io_addr = 8'h60; io_din = blk[7]; io_wr = 1;
          @(negedge clk_sys); io_wr = 0;
        end else begin
          @(negedge clk_sys);
          io_addr = 8'h60; io_din = blk[7]; io_wr = 1;
          @(negedge clk_sys); io_wr = 0;
        end
        edge_lands = edge_lands + 1;
      end
      wr(8'h62, 8'h47);
      wr(8'h60, blk[1]);
      syncs = syncs + 1;
    end
  endtask

  localparam integer NPORTS = 18;
  reg [7:0] ports [0:NPORTS-1];
  initial begin
    ports[0] = 8'h62; ports[1] = 8'h60; ports[2] = 8'h64; ports[3] = 8'h68; ports[4] = 8'h6A;
    ports[5] = 8'h6E; ports[6] = 8'h70; ports[7] = 8'h72; ports[8] = 8'h74; ports[9] = 8'h76;
    ports[10] = 8'h78; ports[11] = 8'h7A; ports[12] = 8'h7C; ports[13] = 8'hA4;
    ports[14] = 8'hA6; ports[15] = 8'hA8; ports[16] = 8'hAA; ports[17] = 8'hAC;
  end
  task automatic noise(input integer n);
    integer i; reg [7:0] p, d;
    begin
      for (i = 0; i < n; i = i + 1) begin
        p = ports[{$random(seed)} % NPORTS];
        d = $random(seed);
        if (p == 8'h62 && (d == 8'h0E || d == 8'h0F)) d = 8'h0D;
        if (p == 8'h62 && (d == 8'h4B || d[7:4] == 4'h7)) d = 8'h0D;
        if (p == 8'h70 || p == 8'h76 || p == 8'h78 || p == 8'h7A) d = 8'h00;
        if (p == 8'h72) d = 8'h0F;
        if (p == 8'h74) d = 8'h10;
        if (($random(seed) & 3) == 0) rd(p); else wr(p, d);
        repeat ({$random(seed)} % 200) @(negedge clk_sys);
      end
    end
  endtask

  task automatic wait_frames(input integer n);
    integer f0;
    begin
      f0 = frames;
      while (frames < f0 + n) @(negedge clk_sys);
    end
  endtask

  task automatic pulse_reset(input integer n);
    begin
      @(negedge clk_sys); rst_n_sys = 0;
      repeat (n) @(negedge clk_sys);
      rst_n_sys = 1;
      resets = resets + 1;
    end
  endtask

  // ==== VERDICT ====
  integer phase;
  initial begin
    repeat (8) @(negedge clk_sys);
    rst_n_sys = 1;
    wr(8'h62, 8'h0D);
    wr(8'h68, 8'h0F);
    for (phase = 0; phase < 36; phase = phase + 1) begin
      ce_mode = (phase % 6 == 5) ? 1 + (phase / 6) % 2 : 0;
      make_block(phase % 3);
      noise(4);
      sync_block(phase % 4);
      noise(4);
      case (phase % 9)
        2: begin wait_frames(1); repeat ({$random(seed)} % 300000) @(negedge clk_sys); pulse_reset(3); end
        4: begin make_block(0); sync_block(0); pulse_reset(2); end
        7: begin
             @(negedge clk_sys);
             while (!(r_o_frame_end && pixel_ce)) @(negedge clk_sys);
             rst_n_sys = 0; @(negedge clk_sys); rst_n_sys = 1; resets = resets + 1;
           end
        default: ;
      endcase
      wait_frames(1);
    end
    if (frames < 30 || syncs < 36 || edge_lands < 20 || resets < 8 || clamp_blocks < 10 ||
        hs_edges < 10000 || vs_edges < 30 || text_cmp_cycles < 2000000)
      $fatal(1, "TB_PC9821_CRTC_GEOM_EQUIV: coverage short: frames %0d syncs %0d edge-lands %0d resets %0d clamp %0d hs %0d vs %0d text-compared cycles %0d",
             frames, syncs, edge_lands, resets, clamp_blocks, hs_edges, vs_edges, text_cmp_cycles);
    if (errors != 0) $fatal(1, "TB_PC9821_CRTC_GEOM_EQUIV: %0d mismatching cycles of %0d", errors, cycles);
    $display("TB_PC9821_CRTC_GEOM_EQUIV: PASS");
    $display("NOTE crtc_geom_equiv: %0d cycles, %0d frames, %0d blocks (%0d at the edge, %0d clamp, %0d raised to x 100), %0d resets, %0d hs / %0d vs pulses, %0d text-compared cycles, identical",
             cycles, frames, syncs, edge_lands, clamp_blocks, x_floor_moves, resets, hs_edges, vs_edges, text_cmp_cycles);
    $finish;
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_CRTC_GEOM_EQUIV: timeout");
  end
endmodule
