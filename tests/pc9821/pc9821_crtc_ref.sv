// TEST REFERENCE: pc9821_crtc as of ad9ed84c (before the V1-a registered geometry), renamed. Held in lockstep: a deliberate behaviour change to pc9821_crtc is mirrored here in the same commit (git log names each), and the lockstep bench tb_pc9821_crtc_geom_equiv proves the shipped module against it. The evidence behind each rule is in pc9821_crtc.sv.

`default_nettype none

module pc9821_crtc_ref (
    input wire clk_sys,
    input wire rst_n_sys,
    input wire pixel_ce,

    input  wire       io_wr,
    input  wire       io_rd,
    input  wire [7:0] io_addr,
    input  wire [7:0] io_din,
    output wire [7:0] io_dout,
    output wire [10:0] gdc_ff2_state,

    input  wire [13:0] tram_cpu_addr,
    input  wire [ 7:0] tram_cpu_din,
    input  wire        tram_cpu_we,
    output wire [ 7:0] tram_cpu_dout,

    input  wire [2:0] boot_order_sel,

    input  wire        wk_tr_read,
    input  wire [13:0] wk_tr_addr,
    output wire [ 7:0] o_tram_vid_q,

    output wire [10:0] ank_rd_addr,
    input  wire [15:0] ank_word,
    output wire [1:0]  jc_rd_bank,
    output wire [6:0]  jc_rd_cell,
    output wire [1:0]  jc_rd_word,
    input  wire [31:0] jc_rd_q,
    output wire [12:0] cg_ram_vid_addr,
    input  wire [7:0]  cg_ram_vid_q,

    output wire [7:0]  o_v_pitch,
    output wire        o_v_col40,
    output wire [15:0] o_v_sad,
    output wire        o_v_row0_stale,
    output wire [9:0]  o_vline,
    output wire [9:0]  o_hdot,
    output wire [9:0]  o_htotal,
    output wire [9:0]  o_vtotal,
    // The displayed SYNC block's VBP, byte 7 >> 2: pc9821_gdc2 places the slave's graphics
    // window relative to it - NP2kai dispsync_renewalvertical's text_vbp.
    output wire [5:0]  o_vbp,

    output wire o_frame_end,
    output wire o_cfg_snap,
    output wire o_cfg_pending,
    output wire o_display_page,
    output wire o_stat_blank,
    output wire o_stat_vsync,

    output wire vsync_active,
    output wire vsync_edge,
    input  wire vsync_irq_arm,
    output wire vsync_irq,

    output wire disp_on,
    output wire gfx_access_page,
    output wire gfx_egc_gate,

    output wire [15:0] dbg_sad,
    output wire  [7:0] dbg_pitch,
    output wire        dbg_col40,
    output wire        dbg_disp,

    output wire        text_opaque,
    output wire        text_cell,
    output wire [11:0] text_colour,

    output wire [9:0]  pix_dot,
    output wire        pix_h_active,
    output wire        pix_v_active,
    output wire        gfx_odd_line,

    output wire        gfx_mode16,
    output wire [31:0] gfx_dig,
    output wire        pal_wr_en,
    output wire [3:0]  pal_wr_idx,
    output wire [1:0]  pal_wr_chan,
    output wire [3:0]  pal_wr_data,
    output wire        pal256_wr_en,
    output wire [7:0]  pal256_wr_idx,
    output wire [1:0]  pal256_wr_chan,
    output wire [7:0]  pal256_wr_data,

    output wire        gfx_pegc_256,
    output wire        gfx_pegc_256e,

    output wire       hs_out,
    output wire       vs_out,
    output wire       de_out
);

  localparam [9:0] CLK_MINX = 10'd100, CLK_MAXX = 10'd112;
  localparam [9:0] CLK_MINY = 10'd400, CLK_MAXY = 10'd575;
  localparam [8:0] HBP_CH   = 9'd3;
  localparam [9:0] HSYNC_MIN = 10'd8, VSYNC_MIN = 10'd1;

  reg [7:0] sync_live[0:7];
  reg [7:0] v_sync[0:7];

  // ---- NP2kai's fields ----
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] s_tmp    = {v_sync[3], v_sync[2]};
  wire [15:0] s_n_tmp  = {sync_live[3], sync_live[2]};
  wire [15:0] s_n_tmp2 = {sync_live[7], sync_live[6]};
  /* verilator lint_on UNUSEDSIGNAL */
  wire [9:0]  s_cr    = {2'b00, v_sync[1]} + 10'd2;
  wire [4:0]  s_hs_f  = s_tmp[4:0];
  wire [6:0]  s_hfp_f = {1'b0, s_tmp[15:10]} + {1'b0, v_sync[4][5:0]};
  wire [4:0]  s_vs_f  = s_tmp[9:5];
  wire [5:0]  s_vfp_f = v_sync[5][5:0];
  wire [4:0]  s_n_vs_f  = s_n_tmp[9:5];
  wire [5:0]  s_n_vfp_f = sync_live[5][5:0];
  wire [5:0]  s_n_vbp_f = s_n_tmp2[15:10];
  wire [9:0]  s_n_lfm1 = s_n_tmp2[9:0] - 10'd1;
  wire [10:0] s_n_lf   = {1'b0, s_n_lfm1} + 11'd1;

  // ---- NP2kai's roots, then the clamp ----
  wire [8:0]  s_hfbs  = {4'b0000, s_hs_f} + {2'b00, s_hfp_f} + HBP_CH;
  wire [9:0]  s_x_raw = s_cr + {1'b0, s_hfbs};
  wire [7:0]  s_x     = (s_x_raw < CLK_MINX) ? CLK_MINX[7:0]
                      : (s_x_raw > CLK_MAXX) ? CLK_MAXX[7:0] : s_x_raw[7:0];
  wire [7:0]  s_n_vfbs0 = {3'b000, s_n_vs_f} + {2'b00, s_n_vfp_f} + {2'b00, s_n_vbp_f};
  wire [7:0]  s_n_vfbs  = (s_n_vfbs0 == 8'd0) ? 8'd1 : s_n_vfbs0;
  wire [11:0] s_n_y_raw = {1'b0, s_n_lf} + {4'b0000, s_n_vfbs};
  wire [9:0]  s_n_y     = (s_n_y_raw < {2'b00, CLK_MINY}) ? CLK_MINY
                        : (s_n_y_raw > {2'b00, CLK_MAXY}) ? CLK_MAXY : s_n_y_raw[9:0];

  reg [10:0] s_lf_r;
  reg  [9:0] s_y_r;

  wire [9:0] HTOTAL   = s_x * 10'd8;
  wire [9:0] VTOTAL   = s_y_r;
  wire [12:0] s_hact8  = {s_cr, 3'b000};
  wire [9:0]  s_hactmax= HTOTAL - 10'd8;
  wire [9:0]  HACTIVE  = (s_hact8 > {3'b000, s_hactmax}) ? s_hactmax : s_hact8[9:0];
  wire [9:0]  s_hblank = HTOTAL - HACTIVE;
  wire [9:0]  s_hfp8   = {s_hfp_f, 3'b000};
  wire [9:0]  s_hs8    = {2'b00, s_hs_f, 3'b000};
  wire [9:0]  HFP      = (s_hfp8 <= (s_hblank - 10'd8)) ? s_hfp8 : (s_hblank - 10'd8);
  wire [9:0]  HSYNC_W  = (s_hs8 == 10'd0) ? HSYNC_MIN
                       : (s_hs8 <= (s_hblank - HFP)) ? s_hs8 : (s_hblank - HFP);
  wire [9:0]  s_lfmax  = VTOTAL - 10'd1;
  wire [9:0]  VACTIVE  = (s_lf_r > {1'b0, s_lfmax}) ? s_lfmax : s_lf_r[9:0];
  wire [9:0]  s_vblank = VTOTAL - VACTIVE;
  wire [9:0]  s_vfp10  = {4'b0000, s_vfp_f};
  wire [9:0]  VFP      = (s_vfp10 > (s_vblank - 10'd1)) ? (s_vblank - 10'd1) : s_vfp10;
  wire [9:0]  s_vs10   = {5'b00000, s_vs_f};
  wire [9:0]  s_vs_room= s_vblank - VFP;
  wire [9:0]  VSYNC_W  = (s_vs10 == 10'd0) ? VSYNC_MIN
                       : (s_vs10 > s_vs_room) ? s_vs_room : s_vs10;

  reg [9:0] hdot;
  reg [9:0] vline;
  wire in_hsync = (hdot >= HACTIVE + HFP) && (hdot < HACTIVE + HFP + HSYNC_W);
  wire in_vsync = (vline >= VACTIVE + VFP) && (vline < VACTIVE + VFP + VSYNC_W);
  wire h_active = (hdot < HACTIVE);
  wire v_active = (vline < VACTIVE);
  wire frame_end = (vline == VTOTAL - 1) && (hdot == HTOTAL - 1);
  wire [9:0] wk_slot = ((VTOTAL - 10'd8) > VACTIVE) ? (VTOTAL - 10'd8) : VACTIVE;
  wire wk_cfg_snap = (vline == wk_slot - 10'd1) && (hdot == HTOTAL - 1);

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      v_sync[0] <= 8'h10; v_sync[1] <= 8'h4e; v_sync[2] <= 8'h07; v_sync[3] <= 8'h25;
      v_sync[4] <= 8'h07; v_sync[5] <= 8'h07; v_sync[6] <= 8'h90; v_sync[7] <= 8'h65;
      s_lf_r <= 11'd400;
      s_y_r  <= 10'd440;
    end else if (pixel_ce && frame_end) begin
      v_sync[0] <= sync_live[0]; v_sync[1] <= sync_live[1];
      v_sync[2] <= sync_live[2]; v_sync[3] <= sync_live[3];
      v_sync[4] <= sync_live[4]; v_sync[5] <= sync_live[5];
      v_sync[6] <= sync_live[6]; v_sync[7] <= sync_live[7];
      s_lf_r <= s_n_lf;
      s_y_r  <= s_n_y;
    end
  end

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      hdot  <= 10'd0;
      vline <= 10'd0;
    end else if (pixel_ce && frame_end) begin
      hdot  <= 10'd0;
      vline <= 10'd0;
    end else if (pixel_ce && hdot == HTOTAL - 1) begin
      hdot  <= 10'd0;
      vline <= vline + 10'd1;
    end else if (pixel_ce) hdot <= hdot + 10'd1;
  end

  reg [7:0] mode1;
  // 0x6E is WRITE-ONLY on this machine: the probe captures (docs/probes/) record it
  // reading back 0xFF, and the read path below answers 0xFF rather than a latch.
  reg [7:0] crtc_pl, crtc_bl, crtc_cl, crtc_ssl, crtc_sur, crtc_sdr;
  reg [7:0] pitch;
  reg [7:0] pram_scr[0:1];
  reg [7:0] csr_ead[0:1];
  // CSRW's THIRD byte, the address bits 16+. It is not dropped after all: the
  // CSRR command (0xE0) answers it masked to 2 bits as parameter byte 2
  // (NP2kai gdc_work fills para[GDC_CSRR+2] = para[GDC_CSRW+2] & 3, io/gdc.c:327-337).
  reg [7:0] csr_ead2;
  reg [7:0] csr_form[0:2];
  reg cmd_active;
  reg [7:0] cur_cmd;
  reg [2:0] param_cnt;
  reg sync_pending;
  reg [2:0] sync_cnt;
  reg gdc_start;

  reg mode2_ff2b1;
  reg mode2_256e;
  reg [1:0] gdc_clock;

  reg [7:0] gdc_snd[0:4];
  reg [2:0] gdc_snd_cnt;
  reg [2:0] gdc_snd_ptr;
  reg [7:0] gdc_snd_q;

  reg [7:0] dig_a8, dig_aa, dig_ac, dig_ae;

  // Graphics page selection (ReC98 page_show/page_access): 0xA4 chooses the page
  // the display scans out, 0xA6 the page the CPU's A8000/E0000 window shows.
  reg        display_page;
  reg        access_page;

  reg       mode2_16color;
  reg       mode2_egc;
  reg       mode2_wren;
  /* verilator lint_off UNUSEDSIGNAL */
  reg       mode2_256col;
  reg       mode2_textshift;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [7:0] pal_sel;
  reg [3:0] pal16_sel;
  (* ramstyle = "M10K" *) reg [7:0] pal_g[0:15];
  (* ramstyle = "M10K" *) reg [7:0] pal_r[0:15];
  (* ramstyle = "M10K" *) reg [7:0] pal_b[0:15];
  reg [7:0] pal_g_q, pal_r_q, pal_b_q;
  wire [23:0] pal_rd_q = {pal_b_q, pal_r_q, pal_g_q};

  function [3:0] cmd_params(input [7:0] c);
    case (c)
      8'h06:                      cmd_params = 4'd1;
      8'h47:                      cmd_params = 4'd1;
      8'h49:                      cmd_params = 4'd3;
      8'h4B:                      cmd_params = 4'd3;
      8'h0E, 8'h0F:               cmd_params = 4'd8;
      8'h70, 8'h74, 8'h78, 8'h7C: cmd_params = 4'd4;
      default:                    cmd_params = 4'd0;
    endcase
  endfunction

  localparam [4:0] PC_NONE = 5'd31;
  function automatic [4:0] port_code(input [7:0] a);
    case (a)
      8'h60:   port_code = 5'd0;
      8'h62:   port_code = 5'd1;
      8'h64:   port_code = 5'd2;
      8'h68:   port_code = 5'd3;
      8'h6A:   port_code = 5'd4;
      8'h6E:   port_code = 5'd5;
      8'h70:   port_code = 5'd6;
      8'h72:   port_code = 5'd7;
      8'h74:   port_code = 5'd8;
      8'h76:   port_code = 5'd9;
      8'h78:   port_code = 5'd10;
      8'h7A:   port_code = 5'd11;
      8'h7C:   port_code = 5'd12;
      8'hA4:   port_code = 5'd17;
      8'hA6:   port_code = 5'd19;
      8'hA8:   port_code = 5'd20;
      8'hAA:   port_code = 5'd22;
      8'hAC:   port_code = 5'd23;
      8'hAE:   port_code = 5'd24;
      default: port_code = PC_NONE;
    endcase
  endfunction
  wire [4:0] pc = port_code(io_addr);

  integer i;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      mode1    <= 8'h98;
      gdc_start <= 1'b0;
      crtc_pl  <= 8'h00;
      crtc_bl  <= 8'h0F;
      crtc_cl  <= 8'h10;
      crtc_ssl <= 8'h00;
      crtc_sur <= 8'h00;
      crtc_sdr <= 8'h00;
      pitch    <= 8'd80;
      cmd_active <= 1'b0;
      sync_pending <= 1'b0;
      sync_cnt  <= 3'd0;
      param_cnt <= 3'd0;
      dig_a8 <= 8'h37;
      dig_aa <= 8'h15;
      dig_ac <= 8'h26;
      dig_ae <= 8'h04;
      mode2_16color <= 1'b0;
      mode2_egc <= 1'b0;
      mode2_wren <= 1'b0;
      mode2_256col <= 1'b0;
      mode2_textshift <= 1'b0;
      mode2_ff2b1 <= 1'b0;
      mode2_256e <= 1'b0;
      gdc_clock <= 2'b00;   // NP2kai gdc_biosreset: gdc.clock = 0 (io/gdc.c:1121)
      pal_sel <= 8'd0;
      pal16_sel <= 4'd0;
      display_page <= 1'b0;
      access_page  <= 1'b0;
      csr_ead[0] <= 8'h00;
      csr_ead[1] <= 8'h00;
      csr_ead2 <= 8'h00;
      csr_form[0] <= 8'h0F;
      csr_form[1] <= 8'hC0;  // NP2kai's power-on CSRFORM[1] (io/gdc.c:1084)
      csr_form[2] <= 8'h7B;
      gdc_snd_cnt <= 3'd0;
      gdc_snd_ptr <= 3'd0;
      gdc_snd_q   <= 8'hFF;
      sync_live[0] <= 8'h10; sync_live[1] <= 8'h4e;
      sync_live[2] <= 8'h07; sync_live[3] <= 8'h25;
      sync_live[4] <= 8'h07; sync_live[5] <= 8'h07;
      sync_live[6] <= 8'h90; sync_live[7] <= 8'h65;
      for (i = 0; i < 2; i = i + 1) pram_scr[i] <= 8'h00;
    end else begin
      if (io_rd && (pc == 5'd1)) begin
        if (gdc_snd_cnt != 3'd0) begin
          gdc_snd_q   <= gdc_snd[gdc_snd_ptr];
          gdc_snd_ptr <= gdc_snd_ptr + 3'd1;
          gdc_snd_cnt <= gdc_snd_cnt - 3'd1;
        end else gdc_snd_q <= 8'hFF;
      end
    if (io_wr) begin
      case (pc)
        5'd0: begin
          if (sync_pending) begin
            // The SYNC block's eight bytes, in arrival order (NP2kai gdc_work stores each
            // parameter byte into para[ptr++] as it arrives, io/gdc.c:341-345).
            sync_live[sync_cnt] <= io_din;
            if (sync_cnt == 3'd7) begin
              sync_pending <= 1'b0;
              sync_cnt <= 3'd0;
            end else sync_cnt <= sync_cnt + 3'd1;
          end else if (cmd_active) begin
            if ((cur_cmd == 8'h49) && (param_cnt[1:0] < 2'd2)) begin
              csr_ead[param_cnt[0]] <= io_din;   // ead = p0 | p1<<8 (QEMU gdc_cmd_csrw)
            end
            if ((cur_cmd == 8'h49) && (param_cnt[1:0] == 2'd2)) begin
              csr_ead2 <= io_din;
            end
            if (cur_cmd == 8'h4B) begin
              case (param_cnt[1:0])
                2'd0:    csr_form[0] <= io_din;
                2'd1:    csr_form[1] <= io_din;
                default: csr_form[2] <= io_din;
              endcase
            end
            if ((cur_cmd == 8'h70) && (param_cnt[1:0] < 2'd2)) begin
              pram_scr[param_cnt[0]] <= io_din;
            end
            if (param_cnt + 3'd1 == cmd_params(cur_cmd)) begin
              cmd_active <= 1'b0;
              param_cnt  <= 3'd0;
              if (cur_cmd == 8'h47) pitch <= {io_din[7:1], 1'b0};  // odd bit dropped (NP2kai maketext.c:194)
            end else param_cnt <= param_cnt + 3'd1;
          end
        end
        5'd1: begin
          cur_cmd <= io_din;
          gdc_snd_ptr <= 3'd0;
          case (io_din)
            8'hE0: begin
              gdc_snd[0] <= csr_ead[0];
              gdc_snd[1] <= csr_ead[1];
              gdc_snd[2] <= csr_ead2 & 8'h03;
              gdc_snd[3] <= 8'h00;
              gdc_snd[4] <= 8'h00;
              gdc_snd_cnt <= 3'd5;
            end
            8'hC0: begin
              // No pen fitted (docs/probes/XUNI-XE10-GDCM.TXT:26-40).
              gdc_snd[0] <= 8'hFF;
              gdc_snd[1] <= 8'hFF;
              gdc_snd[2] <= 8'hFF;
              gdc_snd_cnt <= 3'd3;
            end
            default: gdc_snd_cnt <= 3'd0;
          endcase
          sync_pending <= (io_din == 8'h0E) || (io_din == 8'h0F);
          sync_cnt     <= 3'd0;
          if (io_din == 8'h0E || io_din == 8'h0F) begin
            cmd_active   <= 1'b0;
            gdc_start    <= io_din[0];
          end else if (io_din == 8'h0D || io_din == 8'h6B) begin
            gdc_start  <= 1'b1;
            cmd_active <= 1'b0;
          end else if (io_din == 8'h0C || io_din == 8'h05) begin
            gdc_start  <= 1'b0;
            cmd_active <= 1'b0;
          end else if (io_din == 8'h00) begin
            cmd_active <= 1'b0;
          end else if (cmd_params(io_din) != 4'd0) begin
            cmd_active <= 1'b1;
            param_cnt  <= 3'd0;
          end else begin
            cmd_active <= 1'b0;
          end
        end
        5'd3: begin
          // NP2kai drops a write whose bits 4-7 are set: the register is a bit number and
          // value pair, so only the low nibble is meaningful (io/gdc.c:485).
          if (io_din[7:4] == 4'h0) begin
            if (io_din[0]) mode1 <= mode1 | (8'h01 << io_din[3:1]);
            else mode1 <= mode1 & ~(8'h01 << io_din[3:1]);
          end
        end
        5'd4: begin
          case ((io_din >> 1) & 8'h7F)
            8'h00: mode2_16color <= io_din[0];
            // num 1: mode2 bit 1. It moves no pixel in any reference, but a guest
            // RMW of 0x6A must round-trip it (NP2kai returns the live gdc.mode2,
            // io/gdc.c:703).
            8'h01: mode2_ff2b1 <= io_din[0];
            // num 3: the EGC/PEGC register write enable. A real guard, not decoration:
            // the firmware always brackets the bits below with it (master.lib EGC_ON;
            // BANK6@0xFFD4F-0xFFD87), and QEMU takes num 2 only while it is set.
            8'h03: mode2_wren <= io_din[0];
            8'h02: if (mode2_wren) mode2_egc <= io_din[0];
            8'h10: if (mode2_wren) mode2_256col <= io_din[0];
            8'h20, 8'h40: mode2_textshift <= io_din[0];
            8'h34: mode2_256e <= io_din[0];
            8'h41: gdc_clock[0] <= io_din[0];
            8'h42: gdc_clock[1] <= io_din[0];
            default: ;
          endcase
        end
        5'd6:    crtc_pl  <= io_din & 8'h1F;
        5'd7:    crtc_bl  <= io_din & 8'h1F;
        5'd8:    crtc_cl  <= io_din & 8'h1F;
        5'd9:    crtc_ssl <= io_din & 8'h1F;
        5'd10:   crtc_sur <= io_din & 8'h1F;
        5'd11:   crtc_sdr <= io_din & 8'h1F;
        5'd17:   display_page <= io_din[0];
        5'd19:   access_page  <= io_din[0];
        // 0xA8 is the palette INDEX register: the full byte in analogue modes
        // (NP2kai gdc_oa8 `gdc.palnum = dat`, io/gdc.c:841), degpal[3] in digital.
        5'd20:   if (mode2_256col) pal_sel <= io_din;
                 else if (mode2_16color) pal16_sel <= io_din[3:0];
                 else dig_a8 <= io_din;
        5'd22:   if (!mode2_16color && !mode2_256col) dig_aa <= io_din;
        5'd23:   if (!mode2_16color && !mode2_256col) dig_ac <= io_din;
        5'd24:   if (!mode2_16color && !mode2_256col) dig_ae <= io_din;
        default: ;
      endcase
      end
    end
  end

    /* verilator lint_off PROCASSINIT */
    reg [1:0] vs_sync_ff = 2'b00;
    reg [1:0] de_ff = 2'b00;
    reg       stat_dr = 1'b0;
    /* verilator lint_on PROCASSINIT */
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      vs_sync_ff <= 2'b00;
      de_ff      <= 2'b00;
    end else begin
      vs_sync_ff[0] <= in_vsync;
      vs_sync_ff[1] <= vs_sync_ff[0];
      de_ff[0] <= h_active;
      de_ff[1] <= de_ff[0];
    end
    if (io_rd && (pc == 5'd0)) stat_dr <= ~stat_dr;
  end
  assign o_stat_blank = ~de_ff[1];
  assign o_stat_vsync = vs_sync_ff[1];

  reg       cfg_data_d;
  reg       cfg_dirty;
  reg       cfg_ack;
  reg [1:0] cfg_ack_sync;
  reg       cfg_ack_seen;
  wire      cfg_ack_edge = cfg_ack_sync[1] != cfg_ack_seen;
  reg [7:0] cfg_epoch;
  reg [7:0] cfg_epoch_snap;

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      cfg_data_d   <= 1'b0;
      cfg_dirty    <= 1'b1;
      cfg_ack_sync <= 2'b00;
      cfg_ack_seen <= 1'b0;
      cfg_epoch    <= 8'd0;
    end else begin
      cfg_data_d <= io_wr;
      if (cfg_data_d)   cfg_dirty <= 1'b1;
      else if (cfg_ack_edge && (cfg_epoch == cfg_epoch_snap)) cfg_dirty <= 1'b0;
      if (io_wr) cfg_epoch <= cfg_epoch + 8'd1;
      cfg_ack_sync <= {cfg_ack_sync[0], cfg_ack};
      cfg_ack_seen <= cfg_ack_sync[1];
    end
  end

  wire vsync_rise = vs_sync_ff[0] & ~vs_sync_ff[1];
  wire vsync_fall = ~vs_sync_ff[0] & vs_sync_ff[1];
  reg vsync_irq_armed;
  reg vsync_req;
  wire vsync_req_set = vsync_fall & vsync_irq_armed;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      vsync_irq_armed <= 1'b0;
      vsync_req       <= 1'b0;
    end else begin
      vsync_irq_armed <= vsync_irq_arm | (vsync_irq_armed & ~vsync_fall);
      vsync_req       <= (vsync_req & ~vsync_irq_arm) | vsync_req_set;
    end
  end
  assign vsync_irq = vsync_req | vsync_req_set;

  wire [ 7:0] tram_vid_q;
  wire [13:0] tram_vid_addr;
  assign o_tram_vid_q = tram_vid_q;
  pc9821_text_mem u_text_mem (
      .clk          (clk_sys),
      .rst_n        (rst_n_sys),
      .pixel_ce     (pixel_ce),
      .cpu_addr     (tram_cpu_addr),
      .cpu_din      (tram_cpu_din),
      .cpu_we       (tram_cpu_we),
      .cpu_dout     (tram_cpu_dout),
      .vid_addr     (tram_vid_addr),
      .vid_q        (tram_vid_q),
      .mode1_bit6   (mode1[6]),
      .boot_order_sel (boot_order_sel)
  );

  reg v_disp, v_col40, v_mode16;
  reg v_mode1_sg;
  reg [7:0] v_pitch;
  reg [7:0] v_sad_lo, v_sad_hi;
  reg v_row0_stale;
  reg [7:0] v_dig_a8, v_dig_aa, v_dig_ac, v_dig_ae;
  reg [7:0] v_csrform[0:2];
  reg [7:0] v_csread[0:1];

  reg [1:0] cfg_dirty_sync;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      cfg_dirty_sync <= 2'b00;
      cfg_ack        <= 1'b0;
      v_disp <= 1'b0;
      v_col40 <= 1'b0;
      v_mode1_sg <= 1'b0;
      v_mode16 <= 1'b0;
      v_pitch <= 8'd80;
      v_sad_lo <= 8'h00;
      v_sad_hi <= 8'h00;
      v_csrform[0] <= 8'h0F;
      v_csrform[1] <= 8'hC0;   // NP2kai's power-on CSRFORM[1] (io/gdc.c:1084)
      v_csrform[2] <= 8'h7B;
      v_csread[0] <= 8'h00;
      v_csread[1] <= 8'h00;
      v_dig_a8 <= 8'hFF;
      v_dig_aa <= 8'hFF;
      v_dig_ac <= 8'hFF;
      v_dig_ae <= 8'hFF;
      v_row0_stale <= 1'b0;
      cfg_epoch_snap <= 8'd0;
    end else if (pixel_ce) begin
      cfg_dirty_sync <= {cfg_dirty_sync[0], cfg_dirty};
      if (wk_cfg_snap && cfg_dirty_sync[1]) begin
        if ((v_sad_lo != pram_scr[0]) || (v_sad_hi != pram_scr[1]) ||
            (v_pitch != pitch) || (v_col40 != mode1[2]))
          v_row0_stale <= 1'b1;
        v_sad_lo <= pram_scr[0];
        v_sad_hi <= pram_scr[1];
        v_pitch  <= pitch;
        v_col40  <= mode1[2];
      end
      if (frame_end && cfg_dirty_sync[1]) begin
        v_disp <= mode1[7] && gdc_start;
        v_col40 <= mode1[2];
        v_mode1_sg <= mode1[0];
        v_mode16 <= mode2_16color;
        v_pitch <= pitch;
        v_sad_lo <= pram_scr[0];
        v_sad_hi <= pram_scr[1];
        v_csrform[0] <= csr_form[0];
        v_csrform[1] <= csr_form[1];
        v_csrform[2] <= csr_form[2];
        v_csread[0] <= csr_ead[0];
        v_csread[1] <= csr_ead[1];
        v_dig_a8 <= dig_a8;
        v_dig_aa <= dig_aa;
        v_dig_ac <= dig_ac;
        v_dig_ae <= dig_ae;
        cfg_epoch_snap <= cfg_epoch;
        cfg_ack <= ~cfg_ack;
      end
      if ((vline == wk_slot) && (hdot == HTOTAL - 1)) v_row0_stale <= 1'b0;
    end
  end

  assign o_frame_end    = frame_end;
  assign o_cfg_snap     = frame_end && cfg_dirty_sync[1];
  assign o_cfg_pending  = cfg_dirty_sync[1];
  assign o_display_page = display_page;
  assign o_v_pitch      = v_pitch;
  assign o_v_col40      = v_col40;
  assign o_v_sad        = {v_sad_hi, v_sad_lo};
  assign o_v_row0_stale = v_row0_stale;
  assign o_vline        = vline;
  assign o_hdot         = hdot;
  assign o_htotal       = HTOTAL;
  assign o_vtotal       = VTOTAL;
  assign o_vbp          = v_sync[7][7:2];

  wire txt_on = h_active && v_active && v_disp;
  wire [9:0] adot = hdot;
  wire f_lo_d = v_col40 ? (adot[3:0] == 4'd11) : (adot[2:0] == 3'd3);
  wire f_hi_d = v_col40 ? (adot[3:0] == 4'd12) : (adot[2:0] == 3'd4);
  wire f_at_d = v_col40 ? (adot[3:0] == 4'd13) : (adot[2:0] == 3'd5);
  wire f_fo_d = v_col40 ? (adot[3:0] == 4'd14) : (adot[2:0] == 3'd6);
  wire cell_end = v_col40 ? (adot[3:0] == 4'd15) : (adot[2:0] == 3'd7);
  wire last_cell = v_col40 ? (adot[9:4] == 6'd39) : (adot[9:3] == 7'd79);
  wire txt_pre  = h_active && (vline == VTOTAL - 10'd1) && last_cell;
  wire txt_fetch = txt_on || txt_pre;
  wire fetch_lo = txt_fetch && f_lo_d;
  wire fetch_hi = txt_fetch && f_hi_d;
  wire fetch_at = txt_fetch && f_at_d;
  wire fetch_fo = txt_fetch && f_fo_d;
  wire cell_done = txt_fetch && cell_end;
  wire [5:0] f_c40 = last_cell ? 6'd0 : (adot[9:4] + 6'd1);
  wire [6:0] f_c80 = last_cell ? 7'd0 : (adot[9:3] + 7'd1);
  reg f_wrap_r;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) f_wrap_r <= 1'b0;
    else if (pixel_ce) f_wrap_r <= (vline == VACTIVE - 10'd1) || (vline == VTOTAL - 10'd1);
  end
  /* verilator lint_off UNUSEDSIGNAL */
  wire [9:0] f_line = last_cell ? (f_wrap_r ? 10'd0 : vline + 10'd1) : vline;
  /* verilator lint_on UNUSEDSIGNAL */
  wire [4:0] f_row = f_line[8:4];
  wire [3:0] f_raster = f_line[3:0];

  wire [15:0] f_sad = {v_sad_hi, v_sad_lo};
  reg [15:0] f_rowbase_r;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) f_rowbase_r <= 16'h0000;
    else if (pixel_ce) f_rowbase_r <= {11'd0, f_row} * {8'd0, v_pitch};
  end
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] f_wordidx = v_col40
	? (f_rowbase_r + {9'd0, f_c40, 1'b0} + f_sad)
	: (f_rowbase_r + {9'd0, f_c80}        + f_sad);
  /* verilator lint_on UNUSEDSIGNAL */

  assign tram_vid_addr =
	  wk_tr_read ? wk_tr_addr
	: fetch_lo ?  {1'b0, f_wordidx[11:0], 1'b0}
	: fetch_hi ?  {1'b0, f_wordidx[11:0], 1'b1}
	: fetch_at ?  {2'b10, f_wordidx[11:0]}
	: 14'h0000;

  reg [7:0] code_lo_r, code_hi_r, attr_r;
  reg r_valid;

  wire        f_two_byte = |code_hi_r;
  wire        f_gaiji    = f_two_byte &&
                           (((code_lo_r & 8'h7F) == 8'h56) ||
                            ((code_lo_r & 8'h7F) == 8'h57));
  // The render's ver0.78 test is the MASKED low byte, exactly maketext.c:281 (`kc &= 0x7f`).
  wire        f_ver078   = (code_lo_r[6:0] >= 7'h09) && (code_lo_r[6:0] < 7'h0c);
  wire        f_jis      = f_two_byte && !f_gaiji && !f_ver078;
  wire        f_jis_any  = f_two_byte && !f_gaiji;
  // The gaiji half is POSITIONAL, not code bit 7: on the Xe10, KTDEMO's lone [0xD6,'A'] then
  // [0x56,'B'][0xD6,'B'] draws A-left, B-right, B-left (docs/probes/KTDEMO-XE10.jpg).
  reg         f_half;
  reg         f_jis2nd;
  reg         f_jis_ok;

  /* verilator lint_off WIDTHEXPAND */
  wire [7:0]  f_ku_i  = {1'b0, code_lo_r[6:0]} - 8'h01;
  wire        f_row_in = (f_ku_i < 92) && (code_hi_r[6:0] >= 7'h20);
  wire        f_pair2nd = f_jis2nd && !last_cell;
  wire        f_half_here = f_half && !last_cell;
  wire        f_jis_here = f_pair2nd ? f_jis_ok : (f_row_in && f_jis_any);
  reg         f_jis_here_r;
  reg         f_pair2nd_r;

  assign ank_rd_addr = fetch_fo ? {code_lo_r, f_raster[3:1]} : {11{1'b0}};
  /* verilator lint_on WIDTHEXPAND */

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      f_jis2nd <= 1'b0; f_jis_ok <= 1'b0;
      f_jis_here_r <= 1'b0;
      f_pair2nd_r  <= 1'b0;
    end else if (pixel_ce && fetch_fo) begin
      f_jis_here_r <= f_jis_here;
      f_pair2nd_r  <= f_pair2nd;
      if (f_jis && !f_pair2nd) begin
        f_jis2nd <= 1'b1;
        f_jis_ok  <= f_row_in;
      end else begin
        f_jis2nd <= 1'b0;
        f_jis_ok  <= 1'b0;
      end
    end
  end

  assign jc_rd_bank = (f_row == 5'd0) ? 2'd2 : {1'b0, f_row[0]};
  assign jc_rd_cell = v_col40 ? {1'b0, f_c40} : f_c80;
  assign jc_rd_word = f_raster[3:2];

  reg [1:0] font_byte_sel_r;
  reg       font_jis_cls_r;
  reg       font_lsb_r;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      font_lsb_r <= 1'b0; font_byte_sel_r <= 2'd0; font_jis_cls_r <= 1'b0;
    end else if (pixel_ce && fetch_fo) begin
      font_lsb_r      <= f_raster[0];
      font_byte_sel_r <= f_raster[1:0];
      font_jis_cls_r  <= f_jis_here;
    end
  end
  wire [7:0] jis_vid_byte = jc_rd_q[{font_byte_sel_r, 3'b000} +: 8];
  wire [7:0] ank_vid_byte = font_lsb_r ? ank_word[15:8] : ank_word[7:0];
  wire [7:0] font_vid_q   = font_jis_cls_r ? jis_vid_byte : ank_vid_byte;
  wire [1:0] f_sg_q    = f_raster[3:2];
  wire [7:0] f_sg_byte = ((code_lo_r == 8'hF2) && (f_raster[3:1] == 3'd0)) ? 8'h00 :
                         {{4{code_lo_r[{1'b0, f_sg_q}]}}, {4{code_lo_r[{1'b1, f_sg_q}]}}};
  wire       f_sg      = v_mode1_sg && attr_r[4] && (code_hi_r == 8'h00) && !f_pair2nd_r;
  wire       f_gaiji_here = f_gaiji && !f_pair2nd_r;  // SYNC: right cell of a JIS kanji pair is never gaiji

  assign cg_ram_vid_addr = {code_hi_r[6:0], code_lo_r[0], f_half_here, f_raster};

  /* verilator lint_off UNUSEDSIGNAL */
  reg [15:0] r_wordidx;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [ 3:0] r_raster;
  reg [ 7:0] r_code_hi;
  reg [ 7:0] r_code_lo;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [ 7:0] r_attr;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [ 7:0] r_font;
  reg        r_jis_ok;
  reg        r_jis_2nd;
  reg        r_gaiji_2nd;
  // The previous fetched cell's class and code: the pair-coherence test for
  // r_gaiji_2nd below (NP2kai maketext.c:284-286 `curx[x-1] |= 0x80;` propagates the cursor across a
  // gaiji pair only when the two cells carry the same code).
  reg        p_gaiji;
  reg [7:0]  p_code_lo;
  reg [7:0]  p_code_hi;

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      r_valid <= 1'b0;
      code_lo_r <= 8'h00;
      code_hi_r <= 8'h00;
      attr_r    <= 8'h00;
      r_wordidx <= 16'h0;
      r_raster <= 4'd0;
      r_code_hi <= 8'h00;
      r_code_lo <= 8'h00;
      r_attr   <= 8'h00;
      r_font <= 8'h00;
      r_jis_ok <= 1'b0;
      r_jis_2nd <= 1'b0;
      r_gaiji_2nd <= 1'b0;
      p_gaiji <= 1'b0;
      p_code_lo <= 8'h00;
      p_code_hi <= 8'h00;
      f_half <= 1'b0;
    end else if (pixel_ce) begin
      if (fetch_hi) code_lo_r <= tram_vid_q;
      if (fetch_at) code_hi_r <= tram_vid_q;
      if (fetch_fo) attr_r    <= tram_vid_q;
      if (cell_done) begin
        r_font    <= f_gaiji_here ? cg_ram_vid_q : f_sg ? f_sg_byte : font_vid_q;
        r_jis_ok  <= f_jis_here_r;
        r_jis_2nd <= f_pair2nd_r;
        r_gaiji_2nd <= f_gaiji_here && f_half_here && p_gaiji &&
                       ((code_lo_r & 8'h7F) == (p_code_lo & 8'h7F)) &&
                       ((code_hi_r & 8'h7F) == (p_code_hi & 8'h7F));
        p_gaiji   <= f_gaiji_here;
        p_code_lo <= code_lo_r;
        p_code_hi <= code_hi_r;
        r_wordidx <= f_wordidx;
        r_raster  <= f_raster;
        r_code_hi <= code_hi_r;
        r_code_lo <= code_lo_r;
        r_attr    <= attr_r;
        r_valid   <= 1'b1;
        f_half    <= f_gaiji_here & ~f_half_here;
      end
    end
  end

  wire       render_on = r_valid && txt_on;
  wire [2:0] px80 = adot[2:0];
  wire [2:0] px40 = adot[3:1];
  wire       glyph_bit = v_col40 ? r_font[~px40] : r_font[~px80];
  wire       ank_ok   = (r_code_hi == 8'h00);
  wire       gaiji_ok = !r_jis_2nd && (|r_code_hi) &&
                        (((r_code_lo & 8'h7F) == 8'h56) ||
                         ((r_code_lo & 8'h7F) == 8'h57));
  wire       jis_ok   = (|r_code_hi) && !gaiji_ok && r_jis_ok;
  wire       glyph_on = (ank_ok || gaiji_ok || jis_ok) && glyph_bit && !(r_jis_2nd && !r_jis_ok);

  wire [2:0] colour_idx = r_attr[7:5];
  wire       reverse = r_attr[2];
  wire       blink = r_attr[1];
  wire       underline = r_attr[3];
  wire       vl_attr = r_attr[4];

  wire [4:0] csr_blink_field = {v_csrform[2][2:0], v_csrform[1][7:6]};
  wire [6:0] cur_timing = |csr_blink_field ? {1'b0, csr_blink_field, 1'b0} : 7'd64;
  reg  [6:0] cur_div;
  reg        cur_phase;
  reg  [5:0] frame_cnt;
  always @(posedge clk_sys)
    if (!rst_n_sys) begin
      cur_div   <= 7'd0;
      cur_phase <= 1'b0;
      frame_cnt <= 6'd0;
    end else if (pixel_ce && frame_end) begin
      if (cur_div + 7'd1 >= cur_timing) begin
        cur_div   <= 7'd0;
        cur_phase <= ~cur_phase;
        frame_cnt <= frame_cnt + 6'd16;
      end else cur_div <= cur_div + 7'd1;
    end
  // The blink blanks the glyph on ONE count in four (NP2kai vram/maketext.c:114 `tramflag.blinkdisp = ((tramflag.count & 3)?1:0);`), so a
  // blinkable cell is visible 3/4 of the blink cycle.
  wire blink_off = blink && (frame_cnt[5:4] == 2'b00);

  wire csr_enable = v_csrform[0][7];
  wire csr_blink = v_csrform[1][5] || !cur_phase;
  wire [4:0] csr_top = v_csrform[1][4:0];
  wire [4:0] csr_bot = v_csrform[2][7:3];
  wire [15:0] csr_word = {v_csread[1], v_csread[0]};
  wire        csr_row_ok = ({2'b0, r_raster} >= {1'b0, csr_top}) &&
                           ({2'b0, r_raster} <= {1'b0, csr_bot});
  // The compare uses the 12-bit TRAM word index, not the 16-bit register: NP2kai's edi is
  // LOW12, so a CSRW at or above 0x1000 can never match a cell (vram/maketext.c:244).
  wire        csr_own  = csr_enable && csr_blink &&
                         ({4'b0, r_wordidx[11:0]} == csr_word) && csr_row_ok;
  wire [11:0] csr_prev = r_wordidx[11:0] - (v_col40 ? 12'd2 : 12'd1);
  wire        csr_pair = csr_enable && csr_blink && (r_jis_2nd || r_gaiji_2nd) &&
                         ({4'b0, csr_prev} == csr_word) && csr_row_ok;
  wire        csr_here = csr_own || csr_pair;

  wire ul_on = underline && (r_raster == 4'd15);
  wire vl_on = vl_attr && !v_mode1_sg && ((v_col40 ? px40 : px80) == 3'd4);
  wire glyph_data = glyph_on && r_attr[0] && !blink_off;
  wire pix_on = (glyph_data ^ reverse ^ csr_here) || ul_on || vl_on;

  wire [11:0] colour = {colour_idx[1] ? 4'hF : 4'h0,
                        colour_idx[2] ? 4'hF : 4'h0,
                        colour_idx[0] ? 4'hF : 4'h0};

  assign text_colour = colour;
  assign text_opaque = render_on && pix_on;
  assign text_cell   = render_on && r_attr[0];

  reg v_mode1_200;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) v_mode1_200 <= 1'b1;
    else if (pixel_ce && frame_end) v_mode1_200 <= mode1[4];
  end

  assign pix_dot      = adot;
  assign pix_h_active = h_active;
  assign pix_v_active = v_active;
  wire feed_odd = vline[0] ^ ((vline + 10'd2 >= VTOTAL) && VTOTAL[0]);
  wire at_line_tick = (hdot == HTOTAL - 10'd1);
  assign gfx_odd_line = v_mode1_200 && (at_line_tick ? feed_odd : vline[0]);
  assign gfx_mode16   = v_mode16;
  assign gfx_dig      = {v_dig_a8, v_dig_aa, v_dig_ac, v_dig_ae};
  assign pal_wr_en   = io_wr && mode2_16color && !mode2_256col &&
                       (pc == 5'd22 || pc == 5'd23 || pc == 5'd24);
  // The DISPLAYED entry takes palnum & 15 (NP2kai gdc_setanalogpal(gdc.palnum & 15),
  // io/gdc.c:862) while the mirror write below keeps the full index.
  assign pal_wr_idx  = pal16_sel;
  assign pal_wr_chan = (pc == 5'd22) ? 2'd0 : (pc == 5'd23) ? 2'd1 : 2'd2;
  assign pal_wr_data = io_din[3:0];
  assign gfx_pegc_256  = mode2_256col;
  assign gfx_pegc_256e = mode2_256e;
  assign pal256_wr_en   = io_wr && mode2_256col &&
                          (pc == 5'd22 || pc == 5'd23 || pc == 5'd24);
  assign pal256_wr_idx  = pal_sel;
  assign pal256_wr_chan = (pc == 5'd22) ? 2'd0 : (pc == 5'd23) ? 2'd1 : 2'd2;
  assign pal256_wr_data = io_din;

  (* ramstyle = "M10K" *) reg [7:0] pal256_g [0:255];
  (* ramstyle = "M10K" *) reg [7:0] pal256_r [0:255];
  (* ramstyle = "M10K" *) reg [7:0] pal256_b [0:255];
  reg [7:0] pal256_g_q, pal256_r_q, pal256_b_q;
  wire [23:0] pal256_rd_q = {pal256_b_q, pal256_r_q, pal256_g_q};
  integer pal256_i;
  initial begin
    for (pal256_i = 0; pal256_i < 256; pal256_i = pal256_i + 1) begin
      pal256_g[pal256_i] = 8'h00;
      pal256_r[pal256_i] = 8'h00;
      pal256_b[pal256_i] = 8'h00;
    end
    pal256_g_q = 8'h00;
    pal256_r_q = 8'h00;
    pal256_b_q = 8'h00;
  end
  always @(posedge clk_sys) begin
    if (pal256_wr_en && pal256_wr_chan == 2'd0) pal256_g[pal_sel] <= io_din;
    if (pal256_wr_en && pal256_wr_chan == 2'd1) pal256_r[pal_sel] <= io_din;
    if (pal256_wr_en && pal256_wr_chan == 2'd2) pal256_b[pal_sel] <= io_din;
  end
  always @(posedge clk_sys) begin
    pal256_g_q <= pal256_g[pal_sel];
    pal256_r_q <= pal256_r[pal_sel];
    pal256_b_q <= pal256_b[pal_sel];
  end
  function [11:0] pal_power_on(input [3:0] e);
    case (e)
      4'd0:  pal_power_on = 12'h000;
      4'd1:  pal_power_on = 12'h007;
      4'd2:  pal_power_on = 12'h700;
      4'd3:  pal_power_on = 12'h707;
      4'd4:  pal_power_on = 12'h070;
      4'd5:  pal_power_on = 12'h077;
      4'd6:  pal_power_on = 12'h770;
      4'd7:  pal_power_on = 12'h777;
      4'd8:  pal_power_on = 12'h444;
      4'd9:  pal_power_on = 12'h00F;
      4'd10: pal_power_on = 12'hF00;
      4'd11: pal_power_on = 12'hF0F;
      4'd12: pal_power_on = 12'h0F0;
      4'd13: pal_power_on = 12'h0FF;
      4'd14: pal_power_on = 12'hFF0;
      default: pal_power_on = 12'hFFF;
    endcase
  endfunction
  integer pal_i;
  reg [11:0] po;
  initial begin
    for (pal_i = 0; pal_i < 16; pal_i = pal_i + 1) begin
      po = pal_power_on(pal_i[3:0]);
      pal_g[pal_i] = po[7:0];
      pal_r[pal_i] = {4'h0, po[11:8]};
      pal_b[pal_i] = 8'h00;
    end
    pal_g_q = 8'h00;
    pal_r_q = 8'h00;
    pal_b_q = 8'h00;
  end
  always @(posedge clk_sys) begin
    if (pal_wr_en && pal_wr_chan == 2'd0) pal_g[pal16_sel] <= io_din;
    if (pal_wr_en && pal_wr_chan == 2'd1) pal_r[pal16_sel] <= io_din;
    if (pal_wr_en && pal_wr_chan == 2'd2) pal_b[pal16_sel] <= io_din;
  end
  always @(posedge clk_sys) begin
    pal_g_q <= pal_g[pal16_sel];
    pal_r_q <= pal_r[pal16_sel];
    pal_b_q <= pal_b[pal16_sel];
  end

  assign dbg_sad   = {v_sad_hi, v_sad_lo};
  assign dbg_pitch = v_pitch;
  assign dbg_col40 = v_col40;
  assign dbg_disp  = v_disp;

  assign hs_out = ~in_hsync;
  assign vs_out = ~in_vsync;
  assign de_out = h_active && v_active;
  assign vsync_active = vs_sync_ff[1];
  assign vsync_edge = vsync_rise;
  assign disp_on = mode1[7];
  assign gfx_access_page = access_page;
  assign gfx_egc_gate = mode2_egc;

  reg [7:0] io_dout_r;
  always @(*) begin
    case (pc)
      5'd0:  io_dout_r = {1'b0, ~de_ff[1], vs_sync_ff[1], 2'b00, 1'b1, 1'b0, stat_dr};
      // 0x62 is the parameter read-back: the head of the send queue, or 0xFF
      // with nothing pending (NP2kai gdc_i62, io/gdc.c:684). The pop is in the
      // sequential block; gdc_snd_q is the byte the pop returns.
      5'd1:  io_dout_r = gdc_snd_q;
      5'd3:  io_dout_r = {mode1[5], mode1[6], 1'b0, mode1[4:0]};
      5'd5:  io_dout_r = 8'hFF;
      5'd6:  io_dout_r = crtc_pl;
      5'd7:  io_dout_r = crtc_bl;
      5'd8:  io_dout_r = crtc_cl;
      5'd9:  io_dout_r = crtc_ssl;
      5'd10: io_dout_r = crtc_sur;
      5'd11: io_dout_r = crtc_sdr;
      5'd12: io_dout_r = 8'hFF;
      // NP2kai gdc_i6a returns gdc.mode2 itself, so a set bit reads back (io/gdc.c:703),
      // bit 1 included (P6: the FF2 num-1 latch round-trips).
      5'd4:  io_dout_r = 8'h00;
      5'd20: io_dout_r = mode2_256col ? pal_sel : mode2_16color ? {4'h0, pal16_sel} : (dig_a8 & 8'h77);
      5'd22: io_dout_r = mode2_256col ? pal256_rd_q[7:0]  :
                         mode2_16color ? pal_rd_q[7:0]   : (dig_aa & 8'h77);
      5'd23: io_dout_r = mode2_256col ? pal256_rd_q[15:8] :
                         mode2_16color ? pal_rd_q[15:8]  : (dig_ac & 8'h77);
      5'd24: io_dout_r = mode2_256col ? pal256_rd_q[23:16]:
                         mode2_16color ? pal_rd_q[23:16] : (dig_ae & 8'h77);
      5'd17: io_dout_r = {7'b0, display_page};
      5'd19: io_dout_r = {7'b0, access_page};
      5'd2:  io_dout_r = 8'h1F;
      default: io_dout_r = 8'hFF;
    endcase
  end
  assign io_dout = io_dout_r;

  assign gdc_ff2_state = {mode2_256e, mode2_256col, gdc_clock[1], gdc_clock[0],
                          mode2_textshift, mode2_wren, mode2_egc, mode2_16color,
                          mode1[7], mode1[4], mode1[1]};

endmodule

`default_nettype wire
