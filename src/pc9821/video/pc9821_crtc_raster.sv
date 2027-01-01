// Raster timing, SYNC-block geometry conversion, sync/DE outputs, status synchronizers, and VSYNC IRQ latch.
//
// Port-group contract:
// 1. Dual resets (clk_sys domain):
//    - `rst_n_sys` (active-low sync) resets SYNC-block snapshots (`v_sync`, `s_*`, `geom_d`),
//      status synchronizers (`vs_sync_ff`, `de_ff`), and VSYNC IRQ state (`vsync_irq_armed`, `vsync_req`).
//    - `rst_n_vid` (active-low sync) resets only the raster counters (`hdot`, `vline`) so an
//      external raster reseeder can restart the raster phase independently of register state.
//    - `pixel_ce` advances `hdot`/`vline` and latches `sync_live_bus` on `frame_end`.
// 2. SYNC-block geometry input (`sync_live_bus[63:0]`, `crt31k`, `gfx_win_on`):
//    - `sync_live_bus[k*8 +: 8]` carries live master GDC SYNC byte `k` (`0..7`).
//    - Snapshotted on `pixel_ce && frame_end`; `geom_d` is registered one `clk_sys` cycle behind
//      the clamped totals so every raster comparator reads a register. Horizontal character total
//      clamps to `90..112` (24 kHz, floor 90 per `docs/probes/KIT2-XE10-TXTMODE.TXT`) or `92..108`
//      (31 kHz); vertical total clamps to `400..575`.
//    - `gfx_win_on` extends `v_disp_any` and `de_out` through `vline < VS_ON` when the companion
//      graphics window is taller than the text window (e.g., 31 kHz BIOS 640x480: master 475 lines,
//      slave 480 lines).
// 3. Status, sync, and VSYNC IRQ outputs:
//    - `hs_out`/`vs_out` are active-low; `vs_out` changes on HSYNC's leading edge (`hdot >= HS_ON`).
//    - `stat_blank` and `stat_vsync` come from 2-stage `clk_sys` synchronizers (`de_ff`, `vs_sync_ff`);
//      `stat_blank` rises on VSYNC fall with ~24% HBLANK duty (`docs/probes/GDC.TXT`,
//      `docs/probes/XE10Y-XE10-K3M.TXT`).
//    - `vsync_irq` is a held level lowered by a `0x64` write (`vsync_irq_arm` 1-cycle pulse) and
//      rising at VSYNC end (`vsync_fall`), including when armed inside the VSYNC pulse
//      (`docs/probes/KIT13-XE10-VSYNC.TXT`, `docs/probes/KIT14-XE10-VSYNC3.TXT`); follows R3
//      set-wins on coincident `vsync_irq_arm` and `vsync_fall` when armed.
// 4. Interleave parity (`v_mode1_200` -> `gfx_odd_line`):
//    - `gfx_odd_line` reports the 200-line interleave parity of the active display line, advancing
//      across odd-length frame wraps at `hdot == htot_m1`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_crtc_raster (
    input  wire        clk_sys,
    input  wire        rst_n_sys,
    input  wire        rst_n_vid,
    input  wire        pixel_ce,
    input  wire        crt31k,
    // The picture is as tall as the taller GDC window (NP2kai dispsync_renewalvertical). BIOS 640x480 programs master
    // 475 and slave 480 lines (Xe10 BANK3@0x1F8E, 0x1E2D).
    input  wire        gfx_win_on,
    input  wire        v_mode1_200,
    input  wire        vsync_irq_arm,
    input  wire [63:0] sync_live_bus,

    output wire [9:0]  hdot,
    output wire [9:0]  vline,
    output wire [9:0]  htotal,
    output wire [9:0]  htot_m1,
    output wire [9:0]  vtotal,
    output wire [9:0]  vtot_m1,
    output wire [9:0]  vact_m1,
    output wire [6:0]  lc80,
    output wire [5:0]  lc40,
    output wire [9:0]  wk_slot,
    output wire        wk_snap,
    output wire        wk_slot_end,
    output wire        frame_end,
    output wire        h_active,
    output wire        v_active,
    output wire        v_disp_any,
    output wire [5:0]  vbp,
    output wire        stat_blank,
    output wire        stat_vsync,
    output wire        vsync_active,
    output wire        vsync_edge,
    output wire        vsync_irq,
    output wire        gfx_odd_line,
    output wire        hs_out,
    output wire        vs_out,
    output wire        de_out
);

  // SYNC block to raster: NP2kai gdc_updateclock (io/gdc.c:370-444), porch order from MAME upd7220.cpp:347-358,
  // :428-429. Line-length clamps gdcclk[1] and [2] (io/gdc.c:35-36), but the floor is 90, not 100
  // (docs/probes/KIT2-XE10-TXTMODE.TXT:36). NP2kai's rescaling at the clamp is not modelled.
  localparam [9:0] CLK_MINX   = 10'd90,  CLK_MAXX   = 10'd112;
  localparam [9:0] CLK_MINY   = 10'd400, CLK_MAXY   = 10'd575;
  localparam [9:0] CLK31_MINX = 10'd92,  CLK31_MAXX = 10'd108;
  localparam [8:0] HBP_CH     = 9'd3;
  localparam [9:0] HSYNC_MIN  = 10'd8,   VSYNC_MIN  = 10'd1;

  wire [7:0] sync_live0 = sync_live_bus[ 7: 0];
  wire [7:0] sync_live1 = sync_live_bus[15: 8];
  wire [7:0] sync_live2 = sync_live_bus[23:16];
  wire [7:0] sync_live3 = sync_live_bus[31:24];
  wire [7:0] sync_live4 = sync_live_bus[39:32];
  wire [7:0] sync_live5 = sync_live_bus[47:40];
  wire [7:0] sync_live6 = sync_live_bus[55:48];
  wire [7:0] sync_live7 = sync_live_bus[63:56];

  // The geometry changes once per frame, as NP2kai's (pccore.c:1492, :1511).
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
    reg [9:0] htotal_v, vtotal_v, hblank, hfp8, hs8, hfp, hsync_w;
    reg [9:0] vblank, vfp10, vfp_c, vs10, vs_room, vsync_w, wk_slot_v;
    begin
      // Porch split: MAME upd7220.cpp:1243-1246.
      hs_f     = {1'b0, b2[4:0]} + 6'd1;
      hfp_f    = {1'b0, b3[7:2]} + 7'd1;
      vs_f     = {b3[1:0], b2[7:5]};
      vfp_f    = b5[5:0];
      htotal_v = x * 10'd8;
      vtotal_v = y;
      hblank   = htotal_v - hactive;
      hfp8     = {hfp_f, 3'b000};
      hs8      = {1'b0, hs_f, 3'b000};
      hfp      = (hfp8 <= (hblank - 10'd8)) ? hfp8 : (hblank - 10'd8);
      hsync_w  = (hs8 == 10'd0) ? HSYNC_MIN
               : (hs8 <= (hblank - hfp)) ? hs8 : (hblank - hfp);
      vblank   = vtotal_v - vactive;
      vfp10    = {4'b0000, vfp_f};
      vfp_c    = (vfp10 > (vblank - 10'd1)) ? (vblank - 10'd1) : vfp10;
      vs10     = {5'b00000, vs_f};
      vs_room  = vblank - vfp_c;
      vsync_w  = (vs10 == 10'd0) ? VSYNC_MIN
               : (vs10 > vs_room) ? vs_room : vs10;
      // The row-0 re-walk needs up to 8 lines before the frame ends.
      wk_slot_v = ((vtotal_v - 10'd8) > vactive) ? (vtotal_v - 10'd8) : vactive;
      crtc_d = {hblank, vsync_w, vfp_c, wk_slot_v - 10'd1, wk_slot_v,
                vactive + vfp_c + vsync_w, vactive + vfp_c, vactive - 10'd1,
                vtotal_v - 10'd1,
                hactive + hfp + hsync_w, hactive + hfp, htotal_v - 10'd1};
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

  wire [9:0] htotal_w  = s_x_r * 10'd8;
  wire [9:0] vtotal_w  = s_y_r;
  wire [9:0] htot_m1_w = geom_d[G_HTOT_M1 +: 10];
  wire [9:0] hactive_w = s_ha_r;
  wire [9:0] hs_on_w   = geom_d[G_HS_ON   +: 10];
  wire [9:0] hs_off_w  = geom_d[G_HS_OFF  +: 10];
  wire [9:0] vtot_m1_w = geom_d[G_VTOT_M1 +: 10];
  wire [9:0] vactive_w = s_va_r;
  wire [9:0] vact_m1_w = geom_d[G_VACT_M1 +: 10];
  wire [9:0] vs_on_w   = geom_d[G_VS_ON   +: 10];
  wire [9:0] vs_off_w  = geom_d[G_VS_OFF  +: 10];
  wire [9:0] wk_slot_w = geom_d[G_WK_SLOT +: 10];
  wire [9:0] wk_snap_line = geom_d[G_WK_SNAP +: 10];
  /* verilator lint_off UNUSEDSIGNAL */
  wire [9:0] vfp_w     = geom_d[G_VFP     +: 10];
  wire [9:0] vsync_w_w = geom_d[G_VSYNC_W +: 10];
  /* verilator lint_on UNUSEDSIGNAL */
  wire [9:0] hblank_w  = geom_d[G_HBLANK  +: 10];
  wire [5:0] vbp_w     = v_sync[7][7:2];

  /* verilator lint_off PROCASSINIT */
  reg [9:0] hdot_r  = 10'd0;
  reg [9:0] vline_r = 10'd0;
  /* verilator lint_on PROCASSINIT */

  wire in_hsync    = (hdot_r >= hs_on_w) && (hdot_r < hs_off_w);
  // MAME update_vsync_timer (upd7220.cpp:347-358, :428-429).
  wire in_vsync    = (vline_r >= vs_on_w) && (vline_r < vs_off_w);
  wire h_active_w  = (hdot_r < hactive_w);
  wire v_active_w  = (vline_r < vactive_w);
  wire v_disp_w    = v_active_w || (gfx_win_on && (vline_r < vs_on_w));
  wire frame_end_w = (vline_r == vtot_m1_w) && (hdot_r == htot_m1_w);
  wire wk_snap_w   = (vline_r == wk_snap_line) && (hdot_r == htot_m1_w);

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      v_sync[0] <= 8'h10; v_sync[1] <= 8'h4e; v_sync[2] <= 8'h07; v_sync[3] <= 8'h25;
      v_sync[4] <= 8'h07; v_sync[5] <= 8'h07; v_sync[6] <= 8'h90; v_sync[7] <= 8'h65;
      s_x_r    <= 8'd106;
      s_y_r    <= 10'd440;
      s_ha_r   <= 10'd640;
      s_va_r   <= 10'd400;
      s_lc80_r <= 7'd79;
      s_lc40_r <= 6'd39;
    end else if (pixel_ce && frame_end_w) begin
      v_sync[0] <= sync_live0; v_sync[1] <= sync_live1;
      v_sync[2] <= sync_live2; v_sync[3] <= sync_live3;
      v_sync[4] <= sync_live4; v_sync[5] <= sync_live5;
      v_sync[6] <= sync_live6; v_sync[7] <= sync_live7;
      s_x_r    <= crtc_x(crt31k, sync_live1, sync_live2, sync_live3, sync_live4);
      s_y_r    <= crtc_y(sync_live2, sync_live3, sync_live5, sync_live6, sync_live7);
      s_ha_r   <= crtc_hact(crtc_x(crt31k, sync_live1, sync_live2, sync_live3, sync_live4),
                            sync_live1);
      s_va_r   <= crtc_vact(crtc_y(sync_live2, sync_live3, sync_live5, sync_live6, sync_live7),
                            crtc_lf(sync_live6, sync_live7));
      s_lc80_r <= crtc_lc80(crtc_hact(crtc_x(crt31k, sync_live1, sync_live2, sync_live3,
                                             sync_live4), sync_live1));
      s_lc40_r <= crtc_lc40(crtc_hact(crtc_x(crt31k, sync_live1, sync_live2, sync_live3,
                                             sync_live4), sync_live1));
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
      hdot_r  <= 10'd0;
      vline_r <= 10'd0;
    end else if (pixel_ce && frame_end_w) begin
      hdot_r  <= 10'd0;
      vline_r <= 10'd0;
    end else if (pixel_ce && hdot_r == htot_m1_w) begin
      hdot_r  <= 10'd0;
      vline_r <= vline_r + 10'd1;
    end else if (pixel_ce) begin
      hdot_r <= hdot_r + 10'd1;
    end
  end

  // Bit duties: docs/probes/GDC.TXT. Bit 6 rises as VSYNC falls and stays about 0.24 line (XE10Y-XE10-K3M.TXT:38-39).
  /* verilator lint_off PROCASSINIT */
  reg [1:0] vs_sync_ff = 2'b00;
  reg [1:0] de_ff = 2'b00;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      vs_sync_ff <= 2'b00;
      de_ff      <= 2'b00;
    end else begin
      vs_sync_ff[0] <= in_vsync;
      vs_sync_ff[1] <= vs_sync_ff[0];
      de_ff[0] <= (hdot_r >= hblank_w);
      de_ff[1] <= de_ff[0];
    end
  end

  // Touhou's INT 0Ah handler re-arms 0x64 after its EOI (ReC98 vsync.cpp).
  // The request is a level that the 0x64 write lowers: docs/probes/KIT13-XE10-VSYNC.TXT:154
  // `VD drop  edges=3 irr_eoi=85/81 irqs_pre_eoi=0 irqs_post_eoi=0 irqs_next_edge=1`.
  // It rises at the end of the VSYNC pulse, about 100 ARTIC ticks after 0xA0 bit 5 rises; an arm inside the pulse
  // fires at its end: docs/probes/KIT14-XE10-VSYNC3.TXT:31 `X VSYNC3 VH d=-1 pre=010000 n=010101 del=67,67,67
  // r1=5411,5413,5412` docs/probes/KIT14-XE10-VSYNC3.TXT:33 `X VSYNC3 VH d=0 pre=000000 n=010101 del=5443,5443,5443
  // r1=5342,5343,5344`
  wire vsync_rise    = vs_sync_ff[0] & ~vs_sync_ff[1];
  wire vsync_fall    = ~vs_sync_ff[0] & vs_sync_ff[1];
  reg  vsync_irq_armed;
  reg  vsync_req;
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

  // Parity follows the display line (NP2kai vram/makegrph.c:155).
  wire feed_odd     = vline_r[0] ^ ((vline_r + 10'd2 >= vtotal_w) && vtotal_w[0]);
  wire at_line_tick = (hdot_r == htot_m1_w);

  // VSYNC changes on HSYNC's leading edge (MAME upd7220.cpp update_hsync_timer).
  wire [9:0] vline_hs     = (hdot_r < hs_on_w) ? vline_r : (vline_r == vtot_m1_w) ? 10'd0 : vline_r + 10'd1;
  wire       in_vsync_pin = (vline_hs >= vs_on_w) && (vline_hs < vs_off_w);

  assign hdot         = hdot_r;
  assign vline        = vline_r;
  assign htotal       = htotal_w;
  assign htot_m1      = htot_m1_w;
  assign vtotal       = vtotal_w;
  assign vtot_m1      = vtot_m1_w;
  assign vact_m1      = vact_m1_w;
  assign lc80         = s_lc80_r;
  assign lc40         = s_lc40_r;
  assign wk_slot      = wk_slot_w;
  assign wk_snap      = wk_snap_w;
  assign wk_slot_end  = (vline_r == wk_slot_w) && (hdot_r == htot_m1_w);
  assign frame_end    = frame_end_w;
  assign h_active     = h_active_w;
  assign v_active     = v_active_w;
  assign v_disp_any   = v_disp_w;
  assign vbp          = vbp_w;
  assign stat_blank   = ~de_ff[1];
  assign stat_vsync   = vs_sync_ff[1];
  assign vsync_active = vs_sync_ff[1];
  assign vsync_edge   = vsync_rise;
  assign vsync_irq    = vsync_req | vsync_req_set;
  assign gfx_odd_line = v_mode1_200 && (at_line_tick ? feed_odd : vline_r[0]);
  assign hs_out       = ~in_hsync;
  assign vs_out       = ~in_vsync_pin;
  assign de_out       = h_active_w && v_disp_w;

  // synthesis translate_off
  /* verilator lint_off PROCASSINIT */
  reg rst_seen = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk_sys) begin
    if (!rst_n_sys) rst_seen <= 1'b1;
    else if (rst_seen && rst_n_vid && (hdot_r > htot_m1_w || vline_r > vtot_m1_w))
      $fatal(1, "pc9821_crtc_raster: raster counter hdot %0d vline %0d past htot_m1 %0d vtot_m1 %0d",
             hdot_r, vline_r, htot_m1_w, vtot_m1_w);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
