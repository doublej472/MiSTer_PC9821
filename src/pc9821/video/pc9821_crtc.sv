// PC-9821 text/graphics raster: master GDC SYNC geometry, text line sequencer, GDC and CRTC register ports, palette ports.

`default_nettype none

module pc9821_crtc (
    input wire clk_sys,
    input wire rst_n_sys,
    input wire rst_n_vid,
    input wire pixel_ce,
    // Picture height is the taller of the two GDC windows: NP2kai dispsync_renewalvertical `scrnymax = MAX(grphymax, textymax)`. BIOS 640x480 programs master 475 / slave 480 lines (NP2kai bios/bios18.c gdcmastersync[4], gdcslavesync[1]; Xe10 BANK3@0x1F8E, 0x1E2D).
    input wire gfx_win_on,
    input wire crt31k,

    input  wire       io_wr,
    // One byte pops per read of 0x62: NP2kai gdc_i62, io/gdc.c:684.
    input  wire       io_rd,
    input  wire [7:0] io_addr,
    input  wire [7:0] io_din,
    output wire [7:0] io_dout,
    // 0x9A0 query bits: NP2kai gdc_i9a0, io/gdc.c:969-1030.
    output wire [10:0] gdc_ff2_state,

    input  wire [13:0] tram_cpu_addr,
    input  wire [ 7:0] tram_cpu_din,
    input  wire        tram_cpu_we,
    output wire [ 7:0] tram_cpu_dout,

    // Base memory (0xA3FEA bits 2:0) is the measured 640 KB code: the Xe10 SETUP has no item for it.
    input  wire [2:0] cfg_fdd_mode,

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
    output wire        o_wk_go,
    output wire [9:0]  o_wk_k,
    output wire [1:0]  o_wk_bank,
    output wire [9:0]  o_vline,
    output wire [9:0]  o_hdot,
    output wire [9:0]  o_htotal,
    output wire [9:0]  o_htot_m1,
    output wire [9:0]  o_vtotal,
    // Slave window placement: NP2kai dispsync_renewalvertical text_vbp.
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
    output wire gfx_egc_gate_nx,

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
    // NP2kai gdc_oaa/oac/oae write `anareg[(16*3) + palnum*4 + c] = dat` under GDCANALOG_256, checked first (io/gdc.c:852-904).
    output wire        pal256_wr_en,
    output wire [7:0]  pal256_wr_idx,
    output wire [1:0]  pal256_wr_chan,
    output wire [7:0]  pal256_wr_data,
    input  wire [23:0] pal256_rd_q,

    // PEGC select: NP2kai gdc_analogext sets GDCANALOG_256 + VOPBIT_VGA on 0x6A 0x21; MAME pc9821_video_ff_w selects m_pegc_mmio_view; mode2_256e per MAME pc9821.cpp:98.
    output wire        gfx_pegc_256,
    output wire        gfx_pegc_256e,

    output wire       hs_out,
    output wire       vs_out,
    output wire       de_out
);

  // SYNC block to raster: arithmetic from NP2kai gdc_updateclock (io/gdc.c:370-444, io/gdc_cmd.tbl:24-25), porch order from MAME upd7220.cpp:347-358, :428-429.
  // Clamp range gdcclk[1] (io/gdc.c:35), 31 kHz gdcclk[2] (io/gdc.c:36, :402-404); the x floor is 90, not 100: docs/probes/KIT2-XE10-TXTMODE.TXT:36 (AW 64 runs as a 720-dot line).
  // NP2kai also rescales cr/lf at the clamp (io/gdc.c:419-430); not modelled.
  // Default block NP2kai defsyncm24 (io/gdc.c:47, :1080-1086); VSYNC rises on vline 407 (docs/probes/FLIP.TXT) and lasts vs = 8 lines (docs/probes/GDC.TXT, MAME upd7220.cpp:1244). Field map: docs/dev/gdc.md.
  localparam [9:0] CLK_MINX = 10'd90, CLK_MAXX = 10'd112;
  localparam [9:0] CLK_MINY = 10'd400, CLK_MAXY = 10'd575;
  localparam [9:0] CLK31_MINX = 10'd92, CLK31_MAXX = 10'd108;
  localparam [8:0] HBP_CH   = 9'd3;
  localparam [9:0] HSYNC_MIN = 10'd8, VSYNC_MIN = 10'd1;

  // NP2kai recomputes the geometry once per frame: drawscreen() -> gdc_updateclock(), pccore.c:1492, :1511.
  reg [7:0] sync_live[0:7];
  reg [7:0] v_sync[0:7];

  /* verilator lint_off UNUSEDSIGNAL */
  function automatic [7:0] crtc_x;
    input       c31;
    input [7:0] b1, b2, b3, b4;
    reg  [9:0] cr; reg [4:0] hs_f; reg [6:0] hfp_f; reg [8:0] hfbs; reg [9:0] x_raw;
    reg  [9:0] minx, maxx;
    begin
      minx  = c31 ? CLK31_MINX : CLK_MINX;
      maxx  = c31 ? CLK31_MAXX : CLK_MAXX;
      cr    = {2'b00, b1} + 10'd2;
      hs_f  = b2[4:0];
      hfp_f = {1'b0, b3[7:2]} + {1'b0, b4[5:0]};
      hfbs  = {4'b0000, hs_f} + {2'b00, hfp_f} + HBP_CH;
      x_raw = cr + {1'b0, hfbs};
      crtc_x = (x_raw < minx) ? minx[7:0]
             : (x_raw > maxx) ? maxx[7:0] : x_raw[7:0];
    end
  endfunction
  function automatic [10:0] crtc_lf;
    input [7:0] b6, b7;
    reg [9:0] lfm1;
    begin
      lfm1    = {b7[1:0], b6} - 10'd1;
      crtc_lf = {1'b0, lfm1} + 11'd1;
    end
  endfunction
  function automatic [9:0] crtc_y;
    input [7:0] b2, b3, b5, b6, b7;
    reg [4:0] vs_f; reg [5:0] vfp_f, vbp_f; reg [7:0] vfbs0, vfbs; reg [11:0] y_raw;
    begin
      vs_f  = {b3[1:0], b2[7:5]};
      vfp_f = b5[5:0];
      vbp_f = b7[7:2];
      vfbs0 = {3'b000, vs_f} + {2'b00, vfp_f} + {2'b00, vbp_f};
      vfbs  = (vfbs0 == 8'd0) ? 8'd1 : vfbs0;
      y_raw = {1'b0, crtc_lf(b6, b7)} + {4'b0000, vfbs};
      crtc_y = (y_raw < {2'b00, CLK_MINY}) ? CLK_MINY
             : (y_raw > {2'b00, CLK_MAXY}) ? CLK_MAXY : y_raw[9:0];
    end
  endfunction
  function automatic [9:0] crtc_hact;
    input [7:0] x; input [7:0] b1;
    reg [12:0] hact8; reg [9:0] hactmax;
    begin
      hact8     = {({2'b00, b1} + 10'd2), 3'b000};
      hactmax   = (x * 10'd8) - 10'd8;
      crtc_hact = (hact8 > {3'b000, hactmax}) ? hactmax : hact8[9:0];
    end
  endfunction
  function automatic [6:0] crtc_lc80;
    input [9:0] hact;
    crtc_lc80 = (hact[9:3] > 7'd80) ? 7'd79 : (hact[9:3] - 7'd1);
  endfunction
  function automatic [5:0] crtc_lc40;
    input [9:0] hact;
    crtc_lc40 = (hact[9:4] > 6'd40) ? 6'd39 : (hact[9:4] - 6'd1);
  endfunction
  function automatic [9:0] crtc_vact;
    input [9:0] y; input [10:0] lf;
    reg [9:0] lfmax;
    begin
      lfmax     = y - 10'd1;
      crtc_vact = (lf > {1'b0, lfmax}) ? lfmax : lf[9:0];
    end
  endfunction
  localparam integer G_HTOT_M1 = 0,  G_HS_ON = 10,   G_HS_OFF = 20,  G_VTOT_M1 = 30,
                     G_VACT_M1 = 40, G_VS_ON = 50,   G_VS_OFF = 60,  G_WK_SLOT = 70,
                     G_WK_SNAP = 80, G_VFP = 90,     G_VSYNC_W = 100, G_HBLANK = 110,
                     G_W = 120;
  function automatic [G_W-1:0] crtc_d;
    input [7:0] x; input [9:0] y; input [9:0] hactive; input [9:0] vactive;
    input [7:0] b2, b3, b4, b5;
    reg [5:0] hs_f; reg [6:0] hfp_f; reg [4:0] vs_f; reg [5:0] vfp_f;
    reg [9:0] htotal, vtotal, hblank, hfp8, hs8, hfp, hsync_w;
    reg [9:0] vblank, vfp10, vfp, vs10, vs_room, vsync_w, wk_slot;
    begin
      // Horizontal porch split per MAME upd7220.cpp:1243-1246 (m_hs, m_hfp, m_hbp); NP2kai only sums them into the line total.
      hs_f    = {1'b0, b2[4:0]} + 6'd1;
      hfp_f   = {1'b0, b3[7:2]} + 7'd1;
      vs_f    = {b3[1:0], b2[7:5]};
      vfp_f   = b5[5:0];
      htotal  = x * 10'd8;
      vtotal  = y;
      hblank  = htotal - hactive;
      hfp8    = {hfp_f, 3'b000};
      hs8     = {1'b0, hs_f, 3'b000};
      hfp     = (hfp8 <= (hblank - 10'd8)) ? hfp8 : (hblank - 10'd8);
      hsync_w = (hs8 == 10'd0) ? HSYNC_MIN
              : (hs8 <= (hblank - hfp)) ? hs8 : (hblank - hfp);
      vblank  = vtotal - vactive;
      vfp10   = {4'b0000, vfp_f};
      vfp     = (vfp10 > (vblank - 10'd1)) ? (vblank - 10'd1) : vfp10;
      vs10    = {5'b00000, vs_f};
      vs_room = vblank - vfp;
      vsync_w = (vs10 == 10'd0) ? VSYNC_MIN
              : (vs10 > vs_room) ? vs_room : vs10;
      // The row-0 re-walk (80 cells, 16 dots or more each) runs 8 lines before the frame ends, inside
      // the vertical blank, so it is done before line 0's row prefetch (8 lines in the 440-line frame).
      wk_slot = ((vtotal - 10'd8) > vactive) ? (vtotal - 10'd8) : vactive;
      crtc_d = {hblank, vsync_w, vfp, wk_slot - 10'd1, wk_slot,
                vactive + vfp + vsync_w, vactive + vfp, vactive - 10'd1,
                vtotal - 10'd1,
                hactive + hfp + hsync_w, hactive + hfp, htotal - 10'd1};
    end
  endfunction

  /* verilator lint_on UNUSEDSIGNAL */

  reg  [7:0] s_x_r;
  reg  [9:0] s_y_r;
  reg  [9:0] s_ha_r;
  reg  [9:0] s_va_r;
  reg  [6:0] s_lc80_r;
  reg  [5:0] s_lc40_r;
  reg [G_W-1:0] geom_d;
  wire [9:0] HTOTAL   = s_x_r * 10'd8;
  wire [9:0] VTOTAL   = s_y_r;
  wire [9:0] HTOT_M1  = geom_d[G_HTOT_M1 +: 10];
  wire [9:0] HACTIVE  = s_ha_r;
  wire [9:0] HS_ON    = geom_d[G_HS_ON   +: 10];
  wire [9:0] HS_OFF   = geom_d[G_HS_OFF  +: 10];
  wire [9:0] VTOT_M1  = geom_d[G_VTOT_M1 +: 10];
  wire [9:0] VACTIVE  = s_va_r;
  wire [9:0] VACT_M1  = geom_d[G_VACT_M1 +: 10];
  wire [9:0] VS_ON    = geom_d[G_VS_ON   +: 10];
  wire [9:0] VS_OFF   = geom_d[G_VS_OFF  +: 10];
  wire [9:0] wk_slot  = geom_d[G_WK_SLOT +: 10];
  wire [9:0] WK_SNAP  = geom_d[G_WK_SNAP +: 10];
  /* verilator lint_off UNUSEDSIGNAL */
  wire [9:0] VFP      = geom_d[G_VFP     +: 10];
  wire [9:0] VSYNC_W  = geom_d[G_VSYNC_W +: 10];
  /* verilator lint_on UNUSEDSIGNAL */
  wire [9:0] HBLANK   = geom_d[G_HBLANK  +: 10];
  wire [5:0] VBP      = v_sync[7][7:2];

  /* verilator lint_off PROCASSINIT */
  reg [9:0] hdot = 10'd0;
  reg [9:0] vline = 10'd0;
  /* verilator lint_on PROCASSINIT */
  wire in_hsync = (hdot >= HS_ON) && (hdot < HS_OFF);
  // VSYNC placement per MAME update_vsync_timer (upd7220.cpp:347-358, :428-429).
  wire in_vsync = (vline >= VS_ON) && (vline < VS_OFF);
  wire h_active = (hdot < HACTIVE);
  wire v_active = (vline < VACTIVE);
  wire v_disp_any = v_active || (gfx_win_on && (vline < VS_ON));
  wire frame_end = (vline == VTOT_M1) && (hdot == HTOT_M1);
  wire wk_cfg_snap = (vline == WK_SNAP) && (hdot == HTOT_M1);

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      v_sync[0] <= 8'h10; v_sync[1] <= 8'h4e; v_sync[2] <= 8'h07; v_sync[3] <= 8'h25;
      v_sync[4] <= 8'h07; v_sync[5] <= 8'h07; v_sync[6] <= 8'h90; v_sync[7] <= 8'h65;
      s_x_r  <= 8'd106;
      s_y_r  <= 10'd440;
      s_ha_r <= 10'd640;
      s_va_r <= 10'd400;
      s_lc80_r <= 7'd79;
      s_lc40_r <= 6'd39;
    end else if (pixel_ce && frame_end) begin
      v_sync[0] <= sync_live[0]; v_sync[1] <= sync_live[1];
      v_sync[2] <= sync_live[2]; v_sync[3] <= sync_live[3];
      v_sync[4] <= sync_live[4]; v_sync[5] <= sync_live[5];
      v_sync[6] <= sync_live[6]; v_sync[7] <= sync_live[7];
      s_x_r  <= crtc_x(crt31k, sync_live[1], sync_live[2], sync_live[3], sync_live[4]);
      s_y_r  <= crtc_y(sync_live[2], sync_live[3], sync_live[5], sync_live[6], sync_live[7]);
      s_ha_r <= crtc_hact(crtc_x(crt31k, sync_live[1], sync_live[2], sync_live[3], sync_live[4]),
                          sync_live[1]);
      s_va_r <= crtc_vact(crtc_y(sync_live[2], sync_live[3], sync_live[5], sync_live[6],
                                 sync_live[7]), crtc_lf(sync_live[6], sync_live[7]));
      s_lc80_r <= crtc_lc80(crtc_hact(crtc_x(crt31k, sync_live[1], sync_live[2], sync_live[3],
                                             sync_live[4]), sync_live[1]));
      s_lc40_r <= crtc_lc40(crtc_hact(crtc_x(crt31k, sync_live[1], sync_live[2], sync_live[3],
                                             sync_live[4]), sync_live[1]));
    end
  end
  always @(posedge clk_sys) begin
    if (!rst_n_sys)
      geom_d <= crtc_d(8'd106, 10'd440, 10'd640, 10'd400, 8'h07, 8'h25, 8'h07, 8'h07);
    else
      geom_d <= crtc_d(s_x_r, s_y_r, s_ha_r, s_va_r, v_sync[2], v_sync[3], v_sync[4], v_sync[5]);
  end

  always @(posedge clk_sys) begin
    if (!rst_n_vid) begin
      hdot  <= 10'd0;
      vline <= 10'd0;
    end else if (pixel_ce && frame_end) begin
      hdot  <= 10'd0;
      vline <= 10'd0;
    end else if (pixel_ce && hdot == HTOT_M1) begin
      hdot  <= 10'd0;
      vline <= vline + 10'd1;
    end else if (pixel_ce) hdot <= hdot + 10'd1;
  end

  reg [7:0] mode1;
  // 0x6E is WRITE-ONLY on this machine: the probe captures (docs/probes/) record it
  // reading back 0xFF, and the read path below answers 0xFF rather than a latch.
  reg [7:0] crtc_pl, crtc_bl, crtc_cl, crtc_ssl, crtc_sur, crtc_sdr;
  reg [7:0] pitch;
  // Display partitions: NP2kai GDC_SCROLL + GDC_TEXTW (io/gdc_cmd.h:35-36, io/gdc_cmd.tbl:129-144); maketext reads partition i at offset 4i (vram/maketext.c:416-418). The PRAM has no read port.
  reg [7:0]  pram_scr[0:1];
  reg [9:0]  pram_len0;
  reg [11:0] pram_sad1, pram_sad2, pram_sad3;
  reg [9:0]  pram_len1, pram_len2, pram_len3;
  reg [3:0]  pram_ptr;
  reg        pram_act;
  reg [7:0] csr_ead[0:1];
  // CSRR answers the third CSRW byte masked to 2 bits (NP2kai gdc_work, io/gdc.c:327-337), then FF FF.
  reg [7:0] csr_ead2;
  reg [7:0] csr_form[0:2];
  reg cmd_active;
  reg [2:0] cur_k;
  reg [2:0] param_cnt;
  reg sync_pending;
  reg [2:0] sync_cnt;
  reg gdc_start;

  // NP2kai toggles these unconditionally (gdc_o6a, io/gdc.c:501-603) and reads them via the 0x9A0 query.
  reg mode2_256e;
  reg [1:0] gdc_clock;

  // Read-back queue: NP2kai gdc_work `item->snd = gdc_cmd[data].indatas` (gdc_cmd.tbl rows 0xC0 LPEN, 0xE0 CSRR); LPEN answers para[29..31], zero since gdc_reset (io/gdc.c:1160; gdc_cmd.h:34,38).
  reg [2:0] gdc_snd_cnt;
  reg [2:0] gdc_snd_ptr;
  wire [7:0] gdc_snd_head;
  assign gdc_snd_head = (cur_k != 3'd4)        ? 8'h00 :
                        (gdc_snd_ptr == 3'd0) ? csr_ead[0] :
                        (gdc_snd_ptr == 3'd1) ? csr_ead[1] :
                        (gdc_snd_ptr == 3'd2) ? (csr_ead2 & 8'h03) :
                        // CSRR's last two bytes read FF on the Xe10's master GDC
                        // (docs/probes/XUNI-XE10-GDCM.TXT `X GDCM CSRR d=24 03 00 FF FF`,
                        // XAUTO2-XE10-RAST2.TXT `CSRR_RAW ... d=75 03 00 FF FF FF FF FF`).
                        8'hFF;
  reg [7:0] gdc_snd_q;

  reg [7:0] dig_a8, dig_aa, dig_ac, dig_ae;

  // Page selection: ReC98 page_show/page_access.
  reg        display_page;
  reg        access_page;

  reg       mode2_16color;
  reg       mode2_egc;
  reg       mode2_wren;
  reg       mode2_256col;
  reg       mode2_textshift;
  // 0xA8: pal_sel the 256-colour index, pal16_sel the 16-colour one (docs/probes/XAUTO2-XE10-GDCM.TXT:53-55); the DAC takes palnum & 15 in NP2kai (gdc_setanalogpal, io/gdc.c:862).
  reg [7:0] pal_sel;
  reg [3:0] pal16_sel;
  // Analogue read mirror keeps the low nibble: docs/probes/PEGCRD-XE10.TXT `ENTRY=01 WROTE_R=12 G=34 B=56 READ_R=02 G=04 B=06`; NP2kai gdc_iaa/iac/iae answers the whole byte, the capture outranks it.
  (* ramstyle = "M10K" *) reg [2:0][7:0] pal[0:15];
  /* verilator lint_off UNUSEDSIGNAL */  // each colour is a byte lane of the byte-enabled M10K word; its high nibble is written 0 and never read
  reg [23:0] pal_q;
  /* verilator lint_on UNUSEDSIGNAL */
  wire [11:0] pal_rd_q = {pal_q[19:16], pal_q[11:8], pal_q[3:0]};

  // Parameter counts: NP2kai gdc_cmd.tbl `outdatas`.
  function [3:0] cmd_params(input [7:0] c);
    case (c)
      8'h06:                      cmd_params = 4'd1;
      8'h47:                      cmd_params = 4'd1;
      8'h49:                      cmd_params = 4'd3;
      8'h4B:                      cmd_params = 4'd3;
      8'h0E, 8'h0F:               cmd_params = 4'd8;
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

  wire mode2_egc_wr = io_wr && (pc == 5'd4) && (((io_din >> 1) & 8'h7F) == 8'h02);
  wire mode2_egc_nx = (!rst_n_sys) ? 1'b0 : ((mode2_egc_wr && mode2_wren) ? io_din[0] : mode2_egc);
  assign gfx_egc_gate_nx = mode2_egc_nx;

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
      mode2_256e <= 1'b0;
      gdc_clock <= 2'b00;   // NP2kai gdc_biosreset: gdc.clock = 0 (io/gdc.c:1105)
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
      // Power-on SYNC block: NP2kai defsyncm24 (io/gdc.c:47, :1080-1086); the Xe10 BANK0-7 never issue SYNC.
      sync_live[0] <= 8'h10; sync_live[1] <= 8'h4e;
      sync_live[2] <= 8'h07; sync_live[3] <= 8'h25;
      sync_live[4] <= 8'h07; sync_live[5] <= 8'h07;
      sync_live[6] <= 8'h90; sync_live[7] <= 8'h65;
      for (i = 0; i < 2; i = i + 1) pram_scr[i] <= 8'h00;
      pram_len0 <= 10'd0;
      pram_sad1 <= 12'd0; pram_sad2 <= 12'd0; pram_sad3 <= 12'd0;
      pram_len1 <= 10'd0; pram_len2 <= 10'd0; pram_len3 <= 10'd0;
      pram_ptr  <= 4'd0;
      pram_act  <= 1'b0;
    end else begin
      // NP2kai gdc_i62, io/gdc.c:684-692.
      if (io_rd && (pc == 5'd1)) begin
        if (gdc_snd_cnt != 3'd0) begin
          gdc_snd_q   <= gdc_snd_head;
          gdc_snd_ptr <= gdc_snd_ptr + 3'd1;
          gdc_snd_cnt <= gdc_snd_cnt - 3'd1;
        end else gdc_snd_q <= 8'hFF;
      end
    if (io_wr) begin
      case (pc)
        5'd0: begin
          if (sync_pending) begin
            // NP2kai gdc_work para[ptr++], io/gdc.c:341-345.
            sync_live[sync_cnt] <= io_din;
            // The SYNC C/R byte (0x0F and 0x0E) also loads the text pitch on the Xe10 and a later PITCH overrides it (docs/probes/KIT2-XE10-TXTMODE.TXT); MAME (upd7220.cpp) sets pitch = AW, NP2kai leaves it. Odd bit dropped as NP2kai maketext.c:194.
            if (sync_cnt == 3'd1) pitch <= {io_din[7:1], 1'b0};
            if (sync_cnt == 3'd7) begin
              sync_pending <= 1'b0;
              sync_cnt <= 3'd0;
            end else sync_cnt <= sync_cnt + 3'd1;
          end else if (pram_act) begin
            // NP2kai gdc_work para[ptr++], io/gdc.c:340-345.
            case (pram_ptr)
              4'd0:  pram_scr[0]       <= io_din;
              4'd1:  pram_scr[1]       <= io_din;
              4'd2:  pram_len0[3:0]    <= io_din[7:4];
              4'd3:  pram_len0[9:4]    <= io_din[5:0];
              4'd4:  pram_sad1[7:0]    <= io_din;
              4'd5:  pram_sad1[11:8]   <= io_din[3:0];
              4'd6:  pram_len1[3:0]    <= io_din[7:4];
              4'd7:  pram_len1[9:4]    <= io_din[5:0];
              4'd8:  pram_sad2[7:0]    <= io_din;
              4'd9:  pram_sad2[11:8]   <= io_din[3:0];
              4'd10: pram_len2[3:0]    <= io_din[7:4];
              4'd11: pram_len2[9:4]    <= io_din[5:0];
              4'd12: pram_sad3[7:0]    <= io_din;
              4'd13: pram_sad3[11:8]   <= io_din[3:0];
              4'd14: pram_len3[3:0]    <= io_din[7:4];
              default: pram_len3[9:4]  <= io_din[5:0];
            endcase
            pram_ptr <= pram_ptr + 4'd1;
            if (pram_ptr == 4'd15) pram_act <= 1'b0;
          end else if (cmd_active) begin
            // Per-byte application as NP2kai gdc_work and QEMU gdc_cmd_csrw/gdc_cmd_csrform; the BIOS sends two CSRW bytes and one CSRFORM byte (BANK6@0x49cf, BANK7@0x6a45).
            if ((cur_k == 3'd1) && (param_cnt[1:0] < 2'd2)) begin
              csr_ead[param_cnt[0]] <= io_din;
            end
            if ((cur_k == 3'd1) && (param_cnt[1:0] == 2'd2)) begin
              csr_ead2 <= io_din;
            end
            if (cur_k == 3'd2) begin
              case (param_cnt[1:0])
                2'd0:    csr_form[0] <= io_din;
                2'd1:    csr_form[1] <= io_din;
                default: csr_form[2] <= io_din;
              endcase
            end
            if (param_cnt + 3'd1 == ((cur_k == 3'd1 || cur_k == 3'd2) ? 3'd3 : 3'd1)) begin
              cmd_active <= 1'b0;
              param_cnt  <= 3'd0;
              if (cur_k == 3'd0) pitch <= {io_din[7:1], 1'b0};  // odd bit dropped (NP2kai maketext.c:194)
            end else param_cnt <= param_cnt + 3'd1;
          end
        end
        5'd1: begin
          cur_k <= (io_din == 8'h47) ? 3'd0 : (io_din == 8'h49) ? 3'd1 : (io_din == 8'h4B) ? 3'd2 :
                   (io_din == 8'h06) ? 3'd3 : (io_din == 8'hE0) ? 3'd4 : 3'd5;
          // NP2kai gdc_work reloads the queue per command: io/gdc.c:327-337, gdc_cmd.tbl:214 (LPEN).
          gdc_snd_ptr <= 3'd0;
          case (io_din)
            8'hE0: begin
              gdc_snd_cnt <= 3'd5;
            end
            8'hC0: begin
              gdc_snd_cnt <= 3'd3;
            end
            default: gdc_snd_cnt <= 3'd0;
          endcase
          // NP2kai gdc_work reloads ptr/rcv from each command's gdc_cmd.tbl row (io/gdc.c).
          sync_pending <= (io_din == 8'h0E) || (io_din == 8'h0F);
          sync_cnt     <= 3'd0;
          // NP2kai gdc_work `item->ptr = gdc_cmd[data].pos;`, io/gdc.c:325.
          pram_act     <= (io_din[7:4] == 4'h7);
          pram_ptr     <= io_din[3:0];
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
            // RESET: the uPD7220 datasheet clears the FIFO and blanks the display; not modelled.
            cmd_active <= 1'b0;
          end else if (cmd_params(io_din) != 4'd0) begin
            cmd_active <= 1'b1;
            param_cnt  <= 3'd0;
          end else begin
            cmd_active <= 1'b0;
          end
        end
        5'd3: begin
          // NP2kai drops a write with bits 4-7 set: io/gdc.c:485.
          if (io_din[7:4] == 4'h0) begin
            if (io_din[0]) mode1 <= mode1 | (8'h01 << io_din[3:1]);
            else mode1 <= mode1 & ~(8'h01 << io_din[3:1]);
          end
        end
        5'd4: begin
          case ((io_din >> 1) & 8'h7F)
            8'h00: mode2_16color <= io_din[0];
            // num 3: firmware brackets the EGC/PEGC bits with it (master.lib EGC_ON; BANK6@0xFFD4F-0xFFD87); QEMU takes num 2 only while it is set.
            8'h03: mode2_wren <= io_din[0];
            // The EGC gate is this bit AND GRCG CG mode 0x7C bit 7: ReC98 egc.hpp:58-64, QEMU pc98-vga.c:2465/2559, NP2kai io/gdc.c:534-541.
            8'h02: mode2_egc <= mode2_egc_nx;
            // num 0x10/0x20 firmware traffic: BANK4@0xFD6D8-0xFD6E2, BANK6@0xFFD4F-0xFFD87. NP2kai gdc_analogext GDCANALOG_256; dat 0x40/0x41/0x80/0x81 move GDCDISP_PLAZMA unguarded (io/gdc.c:572-581); MAME pc9821_video_ff_w guards dat 4/5 only.
            8'h10: if (mode2_wren) mode2_256col <= io_din[0];
            8'h20, 8'h40: mode2_textshift <= io_din[0];
            // dat 0x68/0x69, 0x82-0x85: NP2kai gdc_o6a, io/gdc.c:563-603, 996-1013.
            8'h34: mode2_256e <= io_din[0];
            8'h41: gdc_clock[0] <= io_din[0];
            8'h42: gdc_clock[1] <= io_din[0];
            default: ;
          endcase
        end
        // NP2kai crtc_o70 stores 5 bits: io/crtc.c:10-17.
        5'd6:    crtc_pl  <= io_din & 8'h1F;
        5'd7:    crtc_bl  <= io_din & 8'h1F;
        5'd8:    crtc_cl  <= io_din & 8'h1F;
        5'd9:    crtc_ssl <= io_din & 8'h1F;
        5'd10:   crtc_sur <= io_din & 8'h1F;
        5'd11:   crtc_sdr <= io_din & 8'h1F;
        5'd17:   display_page <= io_din[0];
        5'd19:   access_page  <= io_din[0];
        // 16- and 256-colour indices are separate registers, the 16-colour one 4 bits: docs/probes/XAUTO2-XE10-GDCM.TXT:53-55 `A16 was=0F a8=0B`, `A256 was=FF a8=AB`, `A16_AFTER was=0B` (0xAB written in each); NP2kai keeps one gdc.palnum (io/gdc.c:841).
        5'd20:   if (mode2_256col) pal_sel <= io_din;
                 else if (mode2_16color) pal16_sel <= io_din[3:0];
                 else dig_a8 <= io_din;
        // Palette order A8=index, AA=green, AC=red, AE=blue (master.lib/rec98, NP2kai, QEMU).
        5'd22:   if (!mode2_16color && !mode2_256col) dig_aa <= io_din;
        5'd23:   if (!mode2_16color && !mode2_256col) dig_ac <= io_din;
        5'd24:   if (!mode2_16color && !mode2_256col) dig_ae <= io_din;   // 0xAE, B
        default: ;
      endcase
      end
    end
  end

  // Status bit duties measured on the Xe10: docs/probes/GDC.TXT (2M-sample histogram of port 0060: bit 5 ~1.7%, bit 6 ~23.4%, bit 0 ~50%); NP2kai gdc_i60 raises bit 6 for ~75% of each line, which the capture refutes.
  // Bit 6 rises at the VSYNC fall and stays ~0.24 line: docs/probes/XE10Y-XE10-K3M.TXT:38-39. Bit 0 toggles once per CPU read of 0x60 on the Xe10, whatever the spacing, and not on 0x62, 0xA0 or 0x02 reads between: docs/probes/XAUTO2-XE10-RAST2.TXT `DRS cfg=N00 ... tr=4095`, `cfg=D00 ... tr=0`, `CSRR_RAW st=04 05 04 05`. NP2kai ties it to the parameter queue (gdc_i60 `if (gdc.m.snd) ret |= 0x01`); the capture outranks it.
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
      de_ff[0] <= (hdot >= HBLANK);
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
  reg [1:0] cfg_epoch;
  reg [1:0] cfg_epoch_snap;

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      cfg_data_d   <= 1'b0;
      cfg_dirty    <= 1'b1;
      cfg_ack_sync <= 2'b00;
      cfg_ack_seen <= 1'b0;
      cfg_epoch    <= 2'd0;
    end else begin
      cfg_data_d <= io_wr;
      if (cfg_data_d)   cfg_dirty <= 1'b1;
      else if (cfg_ack_edge && (cfg_epoch == cfg_epoch_snap)) cfg_dirty <= 1'b0;
      if (io_wr) cfg_epoch <= cfg_epoch + 2'd1;
      cfg_ack_sync <= {cfg_ack_sync[0], cfg_ack};
      cfg_ack_seen <= cfg_ack_sync[1];
    end
  end

  // ReC98 vsync.cpp: Touhou's INT 0Ah handler rearms 0x64 after the PIC EOI.
  wire vsync_rise = vs_sync_ff[0] & ~vs_sync_ff[1];
  reg vsync_irq_armed;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      vsync_irq_armed <= 1'b0;
    end else begin
      if (vsync_irq_arm) vsync_irq_armed <= 1'b1;
      else if (vsync_rise && vsync_irq_armed) vsync_irq_armed <= 1'b0;
    end
  end
  assign vsync_irq = vsync_rise & vsync_irq_armed;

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
      .cfg_fdd_mode (cfg_fdd_mode)
  );

  reg v_disp, v_col40, v_mode16;
  reg v_mode1_sg;
  reg [7:0] v_pitch;
  reg [7:0] v_sad_lo, v_sad_hi;
  reg v_row0_stale;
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
      v_row0_stale <= 1'b0;
      cfg_epoch_snap <= 2'd0;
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
        cfg_epoch_snap <= cfg_epoch;
        cfg_ack <= ~cfg_ack;
      end
      if ((vline == wk_slot) && (hdot == HTOT_M1)) v_row0_stale <= 1'b0;
    end
  end

  assign o_frame_end    = frame_end;
  assign o_cfg_snap     = frame_end && cfg_dirty_sync[1];
  assign o_cfg_pending  = cfg_dirty_sync[1];
  assign o_display_page = display_page;
  assign o_v_pitch      = v_pitch;
  assign o_v_col40      = v_col40;
  assign o_v_row0_stale = v_row0_stale;
  assign o_vline        = vline;
  assign o_hdot         = hdot;
  assign o_htotal       = HTOTAL;
  assign o_htot_m1      = HTOT_M1;
  assign o_vtotal       = VTOTAL;
  assign o_vbp          = VBP;

  // Per-line transcription of NP2kai maketext() (vram/maketext.c:162-435). CRTC defaults: docs/probes/RDBACK.TXT:82-87. NP2kai samples the registers once per frame, this reads them live (todo/video/txtmode-residuals.md).
  wire [4:0] t_lr   = csr_form[0][4:0];
  wire [6:0] t_top  = {{2{crtc_pl[4]}}, crtc_pl[4:0]};
  wire [4:0] t_lnm1 = crtc_pl[4] ? crtc_bl[4:0] : (crtc_bl[4:0] - crtc_pl[4:0]);
  wire [4:0] t_cl   = crtc_cl[4] ? 5'd16 : crtc_cl[4:0];         // TEXT_CL (CL > 16 -> 16)
  wire [4:0] t_ssl  = crtc_ssl[4:0];
  wire       t_sur0 = (crtc_sur[4:0] == 5'd0);
  wire [4:0] t_surn = 5'd0 - crtc_sur[4:0];
  wire [5:0] t_sdr1 = {1'b0, crtc_sdr[4:0]} + 6'd1;

  function automatic [1:0] ord_inc(input [1:0] o);
    ord_inc = (o == 2'd2) ? 2'd0 : (o + 2'd1);
  endfunction
  function automatic [1:0] ord_dec(input [1:0] o);
    ord_dec = (o == 2'd0) ? 2'd2 : (o - 2'd1);
  endfunction
  function automatic [9:0] len_of(input [1:0] p, input [9:0] l0, input [9:0] l1,
                                  input [9:0] l2, input [9:0] l3);
    case (p)
      2'd0: len_of = l0;
      2'd1: len_of = l1;
      2'd2: len_of = l2;
      default: len_of = l3;
    endcase
  endfunction

  reg [4:0] e_lr;
  reg [4:0] e_w1;
  reg [4:0] e_w2;
  reg       e_rl;
  reg [6:0] e_now;
  reg       e_sdrn;
  reg [5:0] e_sdr;
  reg [5:0] e_lc;
  reg [1:0] e_p;
  reg [9:0] e_scr;
  reg [9:0] e_kn;
  reg [9:0] e_k;
  reg [1:0] e_rp;
  reg [1:0] e_ord;
  reg       e_new;
  reg       e_busy;
  reg       e_r0;
  reg [1:0] fb;
  reg [9:0] n_k, c_k;
  reg [1:0] n_rp, c_rp;
  reg [6:0] n_now, c_now;
  reg [1:0] n_ord, c_ord;
  reg       n_new, c_new;
  reg [9:0] pr_k;
  reg [1:0] pr_p, pr_bank;

  wire       a_cnt  = (e_w1 == 5'd0);
  wire       a_rl   = a_cnt && (e_lr == 5'd0);
  wire [4:0] a_lr   = !a_cnt ? e_lr : a_rl ? t_lr : (e_lr - 5'd1);
  wire [4:0] a_w1   = a_cnt ? 5'd0 : (e_w1 - 5'd1);
  wire       b_rl   = e_rl || a_rl;
  wire [9:0] b_k    = b_rl ? e_kn : e_k;
  wire [9:0] b_kn   = b_rl ? (e_kn + 10'd1) : e_kn;
  wire [1:0] b_rp   = b_rl ? e_p : e_rp;
  wire [1:0] b_ord  = b_rl ? ord_inc(e_ord) : e_ord;
  wire       b_new  = e_new || b_rl;
  wire       sdr_z  = !e_sdrn && (e_sdr == 6'd0);
  wire [6:0] top_ssl = t_top + {2'b00, t_ssl};
  wire       c_hit  = sdr_z && ($signed(e_now) >= $signed(top_ssl));
  wire [6:0] c_nowv = c_hit ? t_top : e_now;
  wire       c_sdrn = e_sdrn || c_hit;
  wire [4:0] c_w1   = c_hit ? t_ssl : a_w1;
  wire       d_out  = (e_w2 == 5'd0);
  wire [9:0] d_dec  = e_scr - 10'd1;
  wire       d_sw   = d_out && (d_dec == 10'd0);
  wire [1:0] d_p    = d_sw ? (e_p + 2'd1) : e_p;
  wire [9:0] d_scr  = !d_out ? e_scr
                    : d_sw ? len_of(e_p + 2'd1, pram_len0, pram_len1, pram_len2, pram_len3)
                    : d_dec;
  wire [9:0] d_kn   = d_sw ? 10'd0 : b_kn;
  wire [4:0] d_w2   = d_out ? 5'd0 : (e_w2 - 5'd1);
  wire [6:0] x_inc  = c_nowv + 7'd1;
  wire       x_wrap = (c_sdrn || (e_sdr != 6'd0)) &&
                      ($signed(x_inc) > $signed({2'b00, t_lnm1}));
  wire [5:0] x_lci  = (e_lc == 6'd63) ? 6'd63 : (e_lc + 6'd1);
  wire       x_sur  = x_wrap && !t_sur0 && (x_lci == {1'b0, t_surn});
  wire [6:0] x_now  = x_wrap ? t_top : x_inc;
  wire [5:0] x_lc   = x_wrap ? x_lci : e_lc;
  wire       x_sdrn = x_sur ? 1'b0 : c_sdrn;
  wire [5:0] x_sdr  = x_sur ? t_sdr1 : (x_wrap && !c_sdrn) ? (e_sdr - 6'd1) : e_sdr;
  wire [4:0] x_w2   = x_sur ? t_ssl : d_w2;

  wire [5:0] n_lrm1 = {1'b0, c_w1} + {1'b0, a_lr};
  wire [9:0] e_y    = e_r0 ? 10'd0 : (vline + 10'd1);
  wire [9:0] rem    = VACT_M1 - e_y;
  wire       nx_sw  = d_sw || (d_scr <= {4'd0, n_lrm1});
  wire       nx_fr  = d_sw ? (rem == 10'd0)
                           : ((rem <= {4'd0, n_lrm1}) && (rem <= d_scr));

  reg  e_start;
  always @(posedge clk_sys)
    if (!rst_n_sys) e_start <= 1'b0;
    else            e_start <= pixel_ce && (hdot == 10'd0);
  wire e_frame = (vline == VACT_M1) || (vline == VTOT_M1);
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      e_lr <= 5'd15; e_w1 <= 5'd0; e_w2 <= 5'd0; e_rl <= 1'b0;
      e_now <= 7'd1; e_sdrn <= 1'b0; e_sdr <= 6'd1; e_lc <= 6'd0;
      e_p <= 2'd0; e_scr <= 10'h3FF; e_kn <= 10'd1; e_k <= 10'd0; e_rp <= 2'd0;
      e_ord <= 2'd0; e_new <= 1'b0; e_busy <= 1'b0; e_r0 <= 1'b0; fb <= 2'd0;
      n_k <= 10'd0; n_rp <= 2'd0; n_now <= 7'd1; n_ord <= 2'd0; n_new <= 1'b0;
      pr_k <= 10'd1; pr_p <= 2'd0; pr_bank <= 2'd1;
    end else if (e_start) begin
      // Loop locals re-initialised as maketext.c:183-206.
      e_busy <= 1'b1;
      e_r0   <= e_frame;
      if (e_frame) begin
        e_lr <= 5'd0; e_w1 <= 5'd0; e_rl <= 1'b0;
        e_w2 <= t_sur0 ? t_ssl : 5'd0;
        e_now <= t_top; e_sdrn <= !t_sur0; e_sdr <= t_sdr1; e_lc <= 6'd0;
        e_p <= 2'd0; e_scr <= pram_len0; e_kn <= 10'd0; e_k <= 10'd0; e_rp <= 2'd0;
        e_ord <= ord_dec(fb); e_new <= 1'b0;
      end
    end else if (e_busy) begin
      e_lr <= a_lr; e_w1 <= c_w1; e_w2 <= x_w2; e_rl <= d_sw;
      e_now <= x_now; e_sdrn <= x_sdrn; e_sdr <= x_sdr; e_lc <= x_lc;
      e_p <= d_p; e_scr <= d_scr; e_kn <= d_kn; e_k <= b_k; e_rp <= b_rp; e_ord <= b_ord;
      e_new <= b_new && !d_out;
      e_busy <= !d_out;
      if (d_out) begin
        n_k <= b_k; n_rp <= b_rp; n_now <= c_nowv; n_ord <= b_ord; n_new <= b_new;
        pr_k    <= nx_fr ? 10'd0 : nx_sw ? 10'd0 : b_kn;
        pr_p    <= nx_fr ? 2'd0 : nx_sw ? (e_p + 2'd1) : e_p;
        pr_bank <= ord_inc(b_ord);
        if (b_new && nx_fr) fb <= ord_inc(b_ord);
      end
    end
  end
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      c_k <= 10'd0; c_rp <= 2'd0; c_now <= 7'd0; c_ord <= 2'd0; c_new <= 1'b1;
    end else if (pixel_ce && (hdot == HTOT_M1)) begin
      c_k <= n_k; c_rp <= n_rp; c_now <= n_now; c_ord <= n_ord; c_new <= n_new;
    end
  end
`ifdef VERILATOR
  always @(posedge clk_sys)
    if (rst_n_sys && e_start && e_busy)
      $error("pc9821_crtc: the text line sequencer was still running at the next line's start");
`endif

  function automatic [15:0] sad_of(input [1:0] p, input [15:0] s0, input [11:0] s1,
                                   input [11:0] s2, input [11:0] s3);
    case (p)
      2'd0: sad_of = s0;
      2'd1: sad_of = {4'h0, s1};
      2'd2: sad_of = {4'h0, s2};
      default: sad_of = {4'h0, s3};
    endcase
  endfunction

  wire stale_slot = v_row0_stale && (vline == wk_slot);
  assign o_wk_go   = stale_slot || (c_new && v_active);
  assign o_wk_k    = stale_slot ? 10'd0 : pr_k;
  assign o_wk_bank = stale_slot ? fb : pr_bank;
  assign o_v_sad   = (stale_slot || (pr_p == 2'd0)) ? {v_sad_hi, v_sad_lo}
                   : sad_of(pr_p, 16'h0000, pram_sad1, pram_sad2, pram_sad3);

  wire txt_on = h_active && v_active && v_disp;
  wire [9:0] adot = hdot;
  wire f_lo_d = v_col40 ? (adot[3:0] == 4'd11) : (adot[2:0] == 3'd3);
  wire f_hi_d = v_col40 ? (adot[3:0] == 4'd12) : (adot[2:0] == 3'd4);
  wire f_at_d = v_col40 ? (adot[3:0] == 4'd13) : (adot[2:0] == 3'd5);
  wire f_fo_d = v_col40 ? (adot[3:0] == 4'd14) : (adot[2:0] == 3'd6);
  wire cell_end = v_col40 ? (adot[3:0] == 4'd15) : (adot[2:0] == 3'd7);
  wire last_cell = v_col40 ? (adot[9:4] == s_lc40_r) : (adot[9:3] == s_lc80_r);
  // Cell 0 of line 0 is fetched again in the frame's last line, so a vertical-blank write to it is
  // drawn on line 0 too (NP2kai vram/maketext.c renders every row from the text RAM of that frame).
  wire txt_pre  = h_active && (vline == VTOT_M1) && last_cell;
  wire txt_fetch = txt_on || txt_pre;
  wire fetch_lo = txt_fetch && f_lo_d;
  wire fetch_hi = txt_fetch && f_hi_d;
  wire fetch_at = txt_fetch && f_at_d;
  wire fetch_fo = txt_fetch && f_fo_d;
  wire cell_done = txt_fetch && cell_end;

  wire [5:0] f_c40 = last_cell ? 6'd0 : (adot[9:4] + 6'd1);
  wire [6:0] f_c80 = last_cell ? 7'd0 : (adot[9:3] + 7'd1);
  // NP2kai steps the row address with no row limit: maketext.c:321.
  wire [9:0] f_k      = last_cell ? n_k   : c_k;
  wire [1:0] f_rp     = last_cell ? n_rp  : c_rp;
  wire [6:0] f_now    = last_cell ? n_now : c_now;
  wire [1:0] f_ord    = last_cell ? n_ord : c_ord;
  wire [3:0] f_raster = f_now[3:0];

  // Fetch address is LOW12: maketext.c:196/:416.
  // The re-fetch of cell 0 takes a start address the frame end is about to load, so line 0 is drawn from one
  // register set (NP2kai vram/maketext.c:196 reads gdc.m.para + GDC_SCROLL once per frame it draws).
  wire        pre_next = txt_pre && cfg_dirty_sync[1];
  wire [15:0] f_sad0   = pre_next ? {pram_scr[1], pram_scr[0]} : {v_sad_hi, v_sad_lo};
  wire [15:0] f_sad = sad_of(f_rp, f_sad0, pram_sad1, pram_sad2, pram_sad3);
  reg [15:0] f_rowbase_r;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) f_rowbase_r <= 16'h0000;
    else if (pixel_ce) f_rowbase_r <= {6'd0, f_k} * {8'd0, v_pitch};
  end
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] f_wordidx = v_col40
	? (f_rowbase_r + {9'd0, f_c40, 1'b0} + f_sad)
	: (f_rowbase_r + {9'd0, f_c80}        + f_sad);
  /* verilator lint_on UNUSEDSIGNAL */

  // Both planes use LOW12 word indices: vram/maketext.c:247, :279, :315, :321.
  assign tram_vid_addr =
	  wk_tr_read ? wk_tr_addr
	: fetch_lo ?  {1'b0, f_wordidx[11:0], 1'b0}
	: fetch_hi ?  {1'b0, f_wordidx[11:0], 1'b1}
	: fetch_at ?  {2'b10, f_wordidx[11:0]}
	: 14'h0000;

  reg [7:0] code_lo_r, code_hi_r, attr_r;
  reg r_valid;

  // Gaiji halves are positional, not 0xA5 bit 5: QEMU pc98-vga.c:4315-4320, NP2kai vram/maketext.c:283-294.
  wire        f_two_byte = |code_hi_r;
  wire        f_gaiji    = f_two_byte &&
                           (((code_lo_r & 8'h7F) == 8'h56) ||
                            ((code_lo_r & 8'h7F) == 8'h57));
  // The render's ver0.78 test is the MASKED low byte, exactly maketext.c:281 (`kc &= 0x7f`).
  wire        f_ver078   = (code_lo_r[6:0] >= 7'h09) && (code_lo_r[6:0] < 7'h0c);
  // NP2kai maketext.c:278-296; ver0.78 rows 0x09-0x0B draw the left half alone (:292-294).
  wire        f_jis      = f_two_byte && !f_gaiji && !f_ver078;
  wire        f_jis_any  = f_two_byte && !f_gaiji;
  // The gaiji half is POSITIONAL, not code bit 7: on the Xe10, KTDEMO's lone [0xD6,'A'] then
  // [0x56,'B'][0xD6,'B'] draws A-left, B-right, B-left (docs/probes/KTDEMO-XE10.jpg).
  reg         f_half;
  reg         f_jis2nd;
  reg         f_jis_ok;

  /* verilator lint_off WIDTHEXPAND */
  wire [7:0]  f_ku_i  = {1'b0, code_lo_r[6:0]} - 8'h01;
  // A column below 0x20 draws blank: NP2kai font/fontv98.c v98knjcpy `for (j=0x20; j<0x80; j++)`, QEMU pc98-vga.c kanji_copy.
  wire        f_row_in = (f_ku_i < 92) && (code_hi_r[6:0] >= 7'h20);
  // The right half ignores its own code (NP2kai kanji2nd arm); both references reset the pair per line (NP2kai maketext.c, QEMU pc98-vga.c).
  wire        f_pair2nd = f_jis2nd && !last_cell;
  // NP2kai resets gaiji1st per line: maketext.c:240.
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
      // A code outside the grid still consumes its right cell: NP2kai maketext.c:291-294, QEMU pc98-vga.c `if (lo2 < 0x09 || lo2 >= 0x0c) kanji2nd = 1`; the pair draws blank.
      if (f_jis && !f_pair2nd) begin
        f_jis2nd <= 1'b1;
        f_jis_ok  <= f_row_in;
      end else begin
        f_jis2nd <= 1'b0;
        f_jis_ok  <= 1'b0;
      end
    end
  end

  assign jc_rd_bank = f_ord;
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
  // Simple graphics (MODE FF1 bit 0): NP2kai maketext.c ANK arm `bitmap[x] += 0x1000`, font/font.c:39 font_setchargraph; the two-byte SG arm (`bitmap += 8`) is not modelled.
  wire [1:0] f_sg_q    = f_raster[3:2];
  wire [7:0] f_sg_byte = ((code_lo_r == 8'hF2) && (f_raster[3:1] == 3'd0)) ? 8'h00 :
                         {{4{code_lo_r[{1'b0, f_sg_q}]}}, {4{code_lo_r[{1'b1, f_sg_q}]}}};
  wire       f_sg      = v_mode1_sg && attr_r[4] && (code_hi_r == 8'h00) && !f_pair2nd_r;

  assign cg_ram_vid_addr = {code_hi_r[6:0], code_lo_r[0], f_half_here, f_raster};

  /* verilator lint_off UNUSEDSIGNAL */
  reg [15:0] r_wordidx;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [ 3:0] r_raster;
  reg [ 2:0] r_nowh;
  reg [ 7:0] r_code_hi;
  reg [ 7:0] r_code_lo;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [ 7:0] r_attr;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [ 7:0] r_font;
  reg        r_jis_ok;
  reg        r_jis_2nd;
  reg        r_gaiji_2nd;
  // NP2kai maketext.c:284-289.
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
      r_nowh   <= 3'd0;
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
        r_font    <= f_gaiji ? cg_ram_vid_q : f_sg ? f_sg_byte : font_vid_q;
        r_jis_ok  <= f_jis_here_r;
        r_jis_2nd <= f_pair2nd_r;
        // Cursor propagation to a gaiji pair with the same code: NP2kai maketext.c:256-257, :284-289.
        r_gaiji_2nd <= f_gaiji && f_half_here && p_gaiji &&
                       ((code_lo_r & 8'h7F) == (p_code_lo & 8'h7F)) &&
                       ((code_hi_r & 8'h7F) == (p_code_hi & 8'h7F));
        p_gaiji   <= f_gaiji;
        p_code_lo <= code_lo_r;
        p_code_hi <= code_hi_r;
        r_wordidx <= f_wordidx;
        r_raster  <= f_raster;
        r_nowh    <= f_now[6:4];
        r_code_hi <= code_hi_r;
        r_code_lo <= code_lo_r;
        r_attr    <= attr_r;
        r_valid   <= 1'b1;
        f_half    <= f_gaiji & ~f_half_here;
      end
    end
  end

  wire       render_on = r_valid && txt_on;
  wire [2:0] px80 = adot[2:0];
  wire [2:0] px40 = adot[3:1];
  wire       glyph_bit = v_col40 ? r_font[~px40] : r_font[~px80];
  wire       ank_ok   = (r_code_hi == 8'h00);
  wire       gaiji_ok = (|r_code_hi) &&
                        (((r_code_lo & 8'h7F) == 8'h56) ||
                         ((r_code_lo & 8'h7F) == 8'h57));
  // The ITF's TEXTDISP.X86 leaves the pair's right cell at 0x0020; NP2kai/QEMU ignore it (maketext.c:253-255).
  wire       jis_ok   = (|r_code_hi) && !gaiji_ok && r_jis_ok;
  wire       r_blank_2nd = r_jis_2nd && !r_jis_ok;
  wire       glyph_on = (ank_ok || gaiji_ok || jis_ok) && glyph_bit && !r_blank_2nd;

  // Attribute decode: ReC98, QEMU ATTR_COL, ReactOS sdk pc98/video.h.
  wire [2:0] colour_idx = r_attr[7:5];
  wire       reverse = r_attr[2];
  wire       blink = r_attr[1];
  wire       underline = r_attr[3];
  wire       vl_attr = r_attr[4];

  // Blink divider: NP2kai pccore.c:1498-1507, vram/maketext.c:92, :114, :308-312; the power-on CSRFORM (io/gdc.c:1084) gives a 30-frame count at 56.42 Hz.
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
  wire blink_off = blink && (frame_cnt[5:4] == 2'b00);

  // cs[1] bit 5 = non-blink: NP2kai maketext.c:96-97, QEMU pc98-vga.c:1353.
  wire csr_enable = v_csrform[0][7];
  wire csr_blink = v_csrform[1][5] || !cur_phase;
  wire [4:0] csr_top = v_csrform[1][4:0];
  wire [4:0] csr_bot = v_csrform[2][7:3];
  wire [15:0] csr_word = {v_csread[1], v_csread[0]};
  // The cursor line test is on nowline: NP2kai maketext.c:334-335.
  wire [6:0]  r_now      = {r_nowh, r_raster};
  wire        csr_row_ok = !r_now[6] &&
                           (r_now[5:0] >= {1'b0, csr_top}) &&
                           (r_now[5:0] <= {1'b0, csr_bot});
  // NP2kai edi is LOW12: vram/maketext.c:244, :315.
  wire        csr_own  = csr_enable && csr_blink &&
                         ({4'b0, r_wordidx[11:0]} == csr_word) && csr_row_ok;
  // The cursor propagates to the right cell: NP2kai maketext.c:337-338, :256-257, :284-289.
  wire [11:0] csr_prev = r_wordidx[11:0] - (v_col40 ? 12'd2 : 12'd1);
  wire        csr_pair = csr_enable && csr_blink && (r_jis_2nd || r_gaiji_2nd) &&
                         ({4'b0, csr_prev} == csr_word) && csr_row_ok;
  wire        csr_here = csr_own || csr_pair;

  // Underline on the last row line: NP2kai maketext.c:375-376.
  wire ul_on = underline && (r_now == {2'b00, t_lnm1});
  // NP2kai maketext.c:348-374.
  wire glyph_line = !r_now[6] && (r_now[5:0] < {1'b0, t_cl});
  // Underline and vertical line are overlays outside the visible test (NP2kai maketext.c:306, :375, :395); the vertical line is at pixel 4: NP2kai maketext40, QEMU pc98-vga.c:4349.
  wire vl_on = vl_attr && !v_mode1_sg && (px80 == 3'd4);
  // NP2kai maketext.c:306-313: ST and blink blank the data; :250-251, :336-338: reverse and cursor toggle the cell video.
  wire glyph_data = glyph_on && r_attr[0] && !blink_off && glyph_line;
  wire pix_on = (glyph_data ^ reverse ^ csr_here) || ul_on || vl_on;

  // Text colour is a fixed 8-entry table, not the graphics palette: QEMU pc98-vga.c:4214-4218, NP2kai vram/palettes.c:93-108.
  wire [11:0] colour = {colour_idx[1] ? 4'hF : 4'h0,
                        colour_idx[2] ? 4'hF : 4'h0,
                        colour_idx[0] ? 4'hF : 4'h0};

  assign text_colour = colour;
  assign text_opaque = render_on && pix_on;
  assign text_cell   = render_on && r_attr[0];

  // MODE FF1 bit 4 interleave: NP2kai vram/makegrph.c:155, :176-180, vram/sdraw.mcr:199-243, vram/scrndraw.c:227.
  reg v_mode1_200;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) v_mode1_200 <= 1'b1;
    else if (pixel_ce && frame_end) v_mode1_200 <= mode1[4];
  end

  assign pix_dot      = adot;
  assign pix_h_active = h_active;
  assign pix_v_active = v_disp_any;
  // Parity follows the display line: NP2kai vram/makegrph.c:155, vram/sdraw.mcr:199-243 p_2i.
  wire feed_odd = vline[0] ^ ((vline + 10'd2 >= VTOTAL) && VTOTAL[0]);
  wire at_line_tick = (hdot == HTOT_M1);
  assign gfx_odd_line = v_mode1_200 && (at_line_tick ? feed_odd : vline[0]);
  assign gfx_mode16   = v_mode16;
  // Digital palette bytes take effect live on the Xe10: docs/probes/XE10T-XE10-RASTER.TXT:28 `P RASTER DTOGGLE frames=283 to=0 target=1800`; NP2kai vram/scrndraw.c and MAME pc9801_v.cpp draw them per frame, the machine outranks them.
  assign gfx_dig      = {dig_a8, dig_aa, dig_ac, dig_ae};
  // NP2kai checks GDCANALOG_256 first in gdc_oaa/oac/oae.
  assign pal_wr_en   = io_wr && mode2_16color && !mode2_256col &&
                       (pc == 5'd22 || pc == 5'd23 || pc == 5'd24);
  // NP2kai gdc_setanalogpal(gdc.palnum & 15), io/gdc.c:862.
  assign pal_wr_idx  = pal16_sel;
  assign pal_wr_chan = (pc == 5'd22) ? 2'd0 : (pc == 5'd23) ? 2'd1 : 2'd2;
  assign pal_wr_data = io_din[3:0];
  assign gfx_pegc_256  = mode2_256col;
  assign gfx_pegc_256e = mode2_256e;
  // PEGC palette is NP2kai's anareg[16*3 + palnum*4 + c] (gdc_iaa/iac/iae, io/gdc.c:922-954); MAME reads 0 there (pc9821_a0_r `256 color mode [xx] R`); not measured on the machine.
  assign pal256_wr_en   = io_wr && mode2_256col &&
                          (pc == 5'd22 || pc == 5'd23 || pc == 5'd24);
  assign pal256_wr_idx  = pal_sel;
  assign pal256_wr_chan = (pc == 5'd22) ? 2'd0 : (pc == 5'd23) ? 2'd1 : 2'd2;
  assign pal256_wr_data = io_din;

`ifdef VERILATOR
  reg pal_port_wr_q;
  always @(posedge clk_sys) begin
    pal_port_wr_q <= !rst_n_sys ||
                     (io_wr && (pc == 5'd20 || pc == 5'd22 || pc == 5'd23 || pc == 5'd24));
    if (rst_n_sys && pal256_wr_en && pal_port_wr_q)
      $fatal(1, "pc9821_crtc: a 256-colour palette write on the clk_sys after a palette-port write");
  end
  reg stat_rd_q;
  always @(posedge clk_sys) begin
    stat_rd_q <= io_rd && (pc == 5'd0);
    if (stat_rd_q && io_rd && (pc == 5'd0))
      $fatal(1, "pc9821_crtc: a 0x60 read strobe held a second clk_sys (one IN must toggle status bit 0 once)");
  end
`endif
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
  // NP2kai's 256-entry anareg mirror (io/gdc.c:860/:928) is not modelled.
  initial begin
    for (pal_i = 0; pal_i < 16; pal_i = pal_i + 1) begin
      po = pal_power_on(pal_i[3:0]);
      pal[pal_i] = {4'h0, po[3:0], 4'h0, po[11:8], 4'h0, po[7:4]};
    end
    pal_q = 24'h0;
  end
  always @(posedge clk_sys) begin
    if (pal_wr_en && pal_wr_chan == 2'd0) pal[pal16_sel][0] <= {4'h0, pal_wr_data};
    if (pal_wr_en && pal_wr_chan == 2'd1) pal[pal16_sel][1] <= {4'h0, pal_wr_data};
    if (pal_wr_en && pal_wr_chan == 2'd2) pal[pal16_sel][2] <= {4'h0, pal_wr_data};
  end
  always @(posedge clk_sys) begin
    pal_q <= pal[pal16_sel];
  end

  assign dbg_sad   = {v_sad_hi, v_sad_lo};
  assign dbg_pitch = v_pitch;
  assign dbg_col40 = v_col40;
  assign dbg_disp  = v_disp;

  assign hs_out = ~in_hsync;
  // The VSYNC pin changes on the HSYNC leading edge: MAME upd7220.cpp update_hsync_timer / update_vsync_timer.
  wire [9:0] vline_hs = (hdot < HS_ON) ? vline : (vline == VTOT_M1) ? 10'd0 : vline + 10'd1;
  wire in_vsync_pin = (vline_hs >= VS_ON) && (vline_hs < VS_OFF);
  assign vs_out = ~in_vsync_pin;
  assign de_out = h_active && v_disp_any;
  assign vsync_active = vs_sync_ff[1];
  assign vsync_edge = vsync_rise;
  // Graphics scanout enable is DISP alone: NP2kai vram/scrndraw.c:188-200, QEMU pc98-vga.c:4495.
  assign disp_on = mode1[7];
  assign gfx_access_page = access_page;
  assign gfx_egc_gate = mode2_egc;

  reg [7:0] io_dout_r;
  always @(*) begin
    case (pc)
      5'd0:  io_dout_r = {1'b0, ~de_ff[1], vs_sync_ff[1], 2'b00, 1'b1, 1'b0, stat_dr};
      // NP2kai gdc_i62, io/gdc.c:684.
      5'd1:  io_dout_r = gdc_snd_q;
      // 0x68 reads bit 7 (DISP) as 0 on the Xe10: docs/probes/XE10CFG-XE10-CFGWR.TXT `MODE68 before/after-0C 18 18`, KIT1-XE10-CFGWR.TXT:11 (display off); FF6 reads as written (XE10CFG-XE10-P6INIT.TXT). NP2kai gdc_i68 returns the whole byte; the captures overrule it.
      5'd3:  io_dout_r = {1'b0, mode1[6:0]};
      5'd5:  io_dout_r = 8'hFF;
      5'd6:  io_dout_r = crtc_pl;
      5'd7:  io_dout_r = crtc_bl;
      5'd8:  io_dout_r = crtc_cl;
      5'd9:  io_dout_r = crtc_ssl;
      5'd10: io_dout_r = crtc_sur;
      5'd11: io_dout_r = crtc_sdr;
      // 0x7C reads open bus 0xFF: docs/probes/RDBACK.TXT:152 `port=007C before=FF wrote=5A after=FF back=FF`, XE10T-XE10-AUDIT.TXT W007C `w1=FFFF`; NP2kai reads live grcg.modereg (io/crtc.c:46-50).
      5'd12: io_dout_r = 8'hFF;
      // 0x6A reads 00 in 16- and 256-colour state: docs/probes/KIT1-XE10-PEGCRD.TXT:3, :14, PEGCRD-XE10.TXT; NP2kai gdc_i6a returns gdc.mode2 (io/gdc.c:703).
      5'd4:  io_dout_r = 8'h00;
      // 0xA8 reads the mode's own index (docs/probes/XAUTO2-XE10-GDCM.TXT:53-55, above); NP2kai gdc_ia8 answers gdc.palnum whole (io/gdc.c:913-919), MAME pal_entry & 0xf in 16-colour mode and 0 in 256 (pc9821.cpp:188-208); digital bytes read back masked 0x77: docs/probes/RDBACK.TXT:148-151 `port=00A8 before=37 wrote=AB after=23`.
      5'd20: io_dout_r = mode2_256col ? pal_sel : mode2_16color ? {4'h0, pal16_sel} : (dig_a8 & 8'h77);
      // 16-colour analogue reads the low nibble only (docs/probes/PEGCRD-XE10.TXT); NP2kai returns the full byte, MAME returns 0 in 256-colour mode.
      5'd22: io_dout_r = mode2_256col ? pal256_rd_q[7:0]  :
                         mode2_16color ? {4'b0, pal_rd_q[3:0]}   : (dig_aa & 8'h77);
      5'd23: io_dout_r = mode2_256col ? pal256_rd_q[15:8] :
                         mode2_16color ? {4'b0, pal_rd_q[7:4]}  : (dig_ac & 8'h77);
      5'd24: io_dout_r = mode2_256col ? pal256_rd_q[23:16]:
                         mode2_16color ? {4'b0, pal_rd_q[11:8]} : (dig_ae & 8'h77);
      5'd17: io_dout_r = {7'b0, display_page};
      5'd19: io_dout_r = {7'b0, access_page};
      // 0x64 is unobserved: the firmware writes it once (BANK7 0x6267) and never reads it.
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
