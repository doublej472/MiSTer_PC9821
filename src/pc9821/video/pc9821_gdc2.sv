// PC-9821 GDC2 (graphics GDC): SCROLL block, START/STOP latch, display-address walk and WRITE/figure draw engine.
`default_nettype none

module pc9821_gdc2 #(
    parameter integer SYS_FREQ = 50_000_000,
    // Draw pacing, compile-time (0 = unpaced). The Xe10's 2.5 MHz GDC takes 1.40 us per word and per dot: docs/probes/gdc-conformance/xe10-2.5MHz/GDCTIME.CSV (WDAT_N0001/N0257, LINE_N1025/N2049).
    parameter integer WRITE_PACE_NS = 0,
    parameter integer FIG_PACE_NS = 0
) (
    input wire clk_sys,
    input wire rst_n_sys,
    input wire pixel_ce,

    input  wire       io_wr,
    // NP2kai gdc_ia2, io/gdc.c:813-820: one byte per CPU read.
    input  wire       io_rd,
    input  wire [7:0] io_addr,
    input  wire [7:0] io_din,
    output wire [7:0] io_dout,

    input wire        frame_end,
    input wire        cfg_snap,
    input wire        cfg_pending,
    input wire [9:0]  vline,
    input wire [9:0]  vtotal,
    // NP2kai dispsync_renewalvertical.
    input wire [5:0]  m_vbp,
    input wire        display_page,
    input wire        pegc_256,
    // 5 MHz GDC clock (FF2 clock bits, 0x6A dat 0x83 and 0x85): NP2kai's packed walk steps PITCH words there and 2 x PITCH
    // at 2.5 MHz (vram/makegrex.c:287-291; pccore.c:1550-1551).
    input wire        gdc_5m,
    input wire        stat_blank,
    input wire        stat_vsync,

    output wire [15:0] gfx_line_addr,
    // Packed page bit: NP2kai `LOW16(vad << 1)`, vram/makegrex.c:204, :247; MAME pc9821.cpp:112 `& 0xffff`.
    output wire        gfx_walk_page,
    output wire        gfx_disp,
    output wire        gfx_win_off,
    // NP2kai makegrphex and makegrph both start at grph_vbp and stop at grphymax (MAME applies no window and is outranked).
    output wire        gfx_grph_on,

    // EGC route latched per draw (NP2kai gdcpset_prepare io/gdc_pset.c:117-137); the GRCG's taken per unit as it is written
    // (docs/probes/XAUTO2-XE10-GDCRUN.TXT:272-275 GCH_D104US: R and G hold 14 of 28 words after an off write mid-draw).
    input  wire        egc_mem_gate,
    input  wire        grcg_cg_gate,
    // NP2kai gdcpset_prepare/gdcsub_write take gdcs.access as the VRAM half.
    input  wire        access_page,
    output reg         mem_valid,
    input  wire        mem_ready,
    output reg         mem_write,
    output reg         mem_route_egc,
    output reg         mem_route_grcg,
    output reg         mem_page,
    output reg  [1:0]  mem_plane,
    output reg  [14:0] mem_offset,
    output reg  [31:0] mem_din,
    output reg  [3:0]  mem_be,
    input  wire        mem_resp,
    input  wire [31:0] mem_rdata
);

  // SCROLL block: 16 bytes, four partitions (NP2kai io/gdc_cmd.tbl row 0x70; gdc_cmd.h GDC_TEXTW = GDC_SCROLL+8).
  // All four are displayed: NP2kai makegrph walks 1, 2, 3, 4, 1 ...
  reg [7:0] gdc2_scr[0:15];
  reg [3:0] gdc2_ptr;
  reg [4:0] gdc2_left;
  // Slave CSRFORM lr-1 from 0xA2 <- 0x4B + one 0xA0 byte (BANK6@0x787e-0x788c); odd line of a 200-line pair is text only (NP2kai vram/makegrph.c:155, vram/sdraw.mcr:199-243).
  reg [4:0] gdc2_lr;
  // One display flag per GDC (NP2kai io/gdc.c:268): 0x0D/0x6B set, 0x0C/0x05 clear, 0x0F/0x0E follow bit 0.
  reg       gdc2_grph_start;
  // Slave SYNC bytes 6/7 (AL, VBP) set the graphics vertical window: NP2kai io/gdc_cmd.tbl:24-25, gdc_dirtyflag[1],
  // pccore.c:1529-1533, vram/dispsync.c, vram/makegrph.c:363 and :169. Power-on `90 65` is the firmware's slave block.
  reg [9:0] gdc2_sal;
  reg [5:0] gdc2_svbp;
  reg       gdc2_sync_pend;
  reg [2:0] gdc2_sync_cnt;

  // CSRR answers {CSRW0, CSRW1, CSRW2&3, 0, 0}; LPEN is para[29..31], never written, zero from gdc_reset (io/gdc_cmd.h:34,38; io/gdc.c:1160).
  reg [7:0] gdc2_csrw[0:2];
  // RCV_VECTW 11 bytes (io/gdc_cmd.tbl row 0x4c), MASK 2 (row 0x4a), WRITE data to GDC_CODE (io/gdc.c gdc_work `(data & 0x60) == 0x20`), PITCH 1 (row 0x47).
  localparam [2:0] RCV_NONE = 3'd0, RCV_CSRW = 3'd1, RCV_CSRFORM = 3'd2,
                   RCV_VECTW = 3'd3, RCV_CODE = 3'd4, RCV_MASK = 3'd5,
                   RCV_ZOOM = 3'd6, RCV_PITCH = 3'd7;
  reg [3:0] gdc2_recv_left;
  // Reset PITCH 40: NP2kai gdc_biosreset, io/gdc.c:1107.
  reg [7:0] gdc2_pitch;
  reg [2:0] gdc2_recv_tgt;
  reg [3:0] gdc2_recv_ptr;
  // Read-back queue: NP2kai gdc_cmd.tbl indatas rows (0xE0 = 5 bytes, 0xC0 = 3), replaced by any command (io/gdc.c:327).
  reg [7:0] gdc2_snd[0:4];
  reg [2:0] gdc2_snd_cnt;
  reg [2:0] gdc2_snd_ptr;
  reg [7:0] gdc2_snd_q;

  // WRITE family: NP2kai gdc_work `(data & 0x60) == 0x20`; executes after the last data byte when `(cmd & 0xe4) == 0x20`.
  reg [7:0] gdc2_wcmd;
  reg [7:0] gdc2_code[0:1];
  reg [7:0] gdc2_vect[0:10];
  reg [7:0] gdc2_mask[0:1];

  // Plane = CSRW bits 15:14 through NP2kai gdcplaneseg[] = {VRAM_E, VRAM_B, VRAM_R, VRAM_G} (io/gdc_sub.c).
  localparam [2:0] D_IDLE = 3'd0, D_RD = 3'd1, D_RDW = 3'd2,
                   D_WR = 3'd3, D_NEXT = 3'd4,
                   D_FSTEP = 3'd5, D_FADV = 3'd6,
                   D_WPACE = 3'd7;
  reg [2:0]  d_state;
  reg [15:0] d_left;
  reg [19:0] d_waddr;
  reg  [1:0] d_rop;
  reg        d_gd;
  reg  [2:0] d_ope;
  reg [15:0] d_color;
  reg [15:0] d_mask;
  reg        d_route_egc;
  reg  [3:0] pend_wctl;
  reg        pend_wg;
  reg  [7:0] pend_code0, pend_code1;
  reg  [7:0] pend_csrw0, pend_csrw1;
  reg  [3:0] pend_csrw2;
  reg  [7:0] pend_mask0, pend_mask1;
  reg  [2:0] pend_dir;
  reg  [7:0] pend_vect1;
  reg  [6:0] pend_vect2;
  reg        pend_egc, pend_page;
  reg        pend_valid;

  // Figure rules follow the Xe10 conformance capture (docs/probes/gdc-conformance/xe10-2.5MHz: GDCDRAW, GDCGCHR, GDCROP) and MAME
  // upd7220.cpp draw_line/draw_rectangle/draw_char/next_pixel. NP2kai gdcsub_vectl ignores D and D2, which the machine refutes
  // (GDCDRAW RAW_DDA_00/01). Where the capture is silent: NP2kai (gdcsub_vectp/vectr, gdcpset, gdc_vectreset), then the uPD7220 datasheet.
  // A step takes FIG_PACE + 1 dot clocks; the Xe10 draws a dot per 1.40 us (GDCTIME LINE_N1025/N2049), NP2kai charges 0.72 us (gdc_sub.c calc_gdcslavewait).
  localparam [3:0] FIG_PACE = 4'd13;
  localparam [2:0] T_DOT = 3'd0, T_LINE = 3'd1, T_ARC = 3'd2, T_RECT = 3'd3, T_CHAR = 3'd4;
  reg        fig_pend;
  reg        fig_gc;
  // GCHRD's first dot and DRAWING come 2.24 us after the command: in XAUTO2-XE10-GDCRUN.TXT's GCH_D0 and GCH_IDLE rows (:261-293)
  // the status reads clear up to the third GDC-port access after it and set by the fifth, none of the character reaching the
  // GRCG written off at the first or second; at XE10T's 639 ns a 0xA0 read and 317 ns a 0x7C write
  // (docs/probes/XE10T-XE10.TXT:312, :396) the rows put the rise at the fourth, 2.24 us. A FIGD reads DRAWING at once
  // (docs/probes/gdc-conformance/xe10-2.5MHz/GDCFIFO.CSV DRAW_BURST, immediate-after-FIGD).
  localparam integer GCH_START_NS = 2240;
  localparam longint GCH_START_RAW = (longint'(GCH_START_NS) * longint'(SYS_FREQ) + 64'd999_999_999) / 64'd1_000_000_000;
  localparam integer GCH_START_W = $clog2(GCH_START_RAW + 1);
  localparam [GCH_START_W-1:0] GCH_START_CYC = GCH_START_W'(GCH_START_RAW);
  reg  [GCH_START_W-1:0] f_wait;
  wire       f_wait_done = (f_wait == '0);
  reg        d_fig;
  reg  [2:0] f_type;
  reg        f_slant;
  reg [13:0] f_d;
  reg [13:0] f_d1;
  reg [13:0] f_d2;
  reg [13:0] f_dm;
  reg  [1:0] f_side;
  reg        f_sstart;
  reg  [3:0] f_zd, f_zdc;
  reg  [2:0] f_row;
  reg        f_par;
  reg  [3:0] f_pace;
  // ZOOM low nibble = magnification - 1: NP2kai gdc_cmd.tbl row 0x46, gdc_sub.c `(para[GDC_ZOOM] & 15) + 1`.
  reg  [3:0] gdc2_zoom;

  // uPD7220 16-entry command FIFO: the Xe10 reads status 0x0C throughout a draw (GDCFIFO DRAW_BURST); NP2kai gdc_work runs each WRITE to
  // completion before parsing the next byte (io/gdc.c:347-349).
  (* ramstyle = "M10K" *) reg [8:0] cf_mem [0:15];
  reg  [8:0] cf_q;
  reg  [3:0] cf_wp, cf_rp;
  reg  [4:0] cf_cnt;
  reg        cf_pop_v;

  // Bit 0 of a GDC word is the leftmost pixel: GDCCURS.CSV MASK rows (`MASK_0001 ... expected-cpu=0080`, docs/probes/gdc-conformance/xe10-2.5MHz).
  // NP2kai gdcsub_write stores it unreversed and is refuted.
  function automatic [7:0] rev8(input [7:0] b);
    begin
      rev8 = {b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]};
    end
  endfunction
  function automatic [15:0] rev16(input [15:0] w);
    begin
      rev16 = {rev8(w[15:8]), rev8(w[7:0])};
    end
  endfunction

  // Word ROP per the machine's WDAT_WORD rows (psettbl, io/gdc_pset.c); NP2kai gdcsub_write case 0x02 (old & (data & mask)) is refuted by `W_2_FFFF_0001_A55A` -> 5AA5.
  function automatic [15:0] gdc_rop16(input [1:0] op, input [15:0] old,
                                      input [15:0] col, input [15:0] msk);
    reg [15:0] paint;
    begin
      paint = col & msk;
      case (op)
        2'd0:    gdc_rop16 = (old & ~msk) | paint;
        2'd1:    gdc_rop16 = old ^ paint;
        2'd2:    gdc_rop16 = old & ~paint;
        default: gdc_rop16 = old | paint;
      endcase
    end
  endfunction

  wire cf_hold_w = fig_pend || d_fig || pend_valid || (d_state != D_IDLE);
  wire cf_busy_w = (cf_cnt != 5'd0) || cf_pop_v;
  wire wr_gdc_w  = io_wr && ((io_addr == 8'hA0) || (io_addr == 8'hA2));
  wire byp_w     = wr_gdc_w && !cf_hold_w && !cf_busy_w;
  wire cf_push_w = wr_gdc_w && !byp_w && (cf_cnt != 5'd16);
  wire cf_pop_w  = !cf_hold_w && (cf_cnt != 5'd0) && !cf_pop_v;
  wire cf_take_w = cf_pop_v && !(io_rd && (io_addr == 8'hA2));
  wire       p_cmd = byp_w ? (io_addr == 8'hA2) : (cf_take_w && cf_q[8]);
  wire       p_par = byp_w ? (io_addr == 8'hA0) : (cf_take_w && !cf_q[8]);
  wire [7:0] p_din = byp_w ? io_din : cf_q[7:0];
  // A parameter-RAM byte parsed from the FIFO lands with no bus write behind it.
  wire       scr_fifo_wr_w = p_par && !byp_w && !gdc2_sync_pend &&
                             (gdc2_recv_left == 4'd0) && (gdc2_left != 5'd0);

  wire draw_fire_w = p_par && !gdc2_sync_pend &&
                     (gdc2_recv_tgt == RCV_CODE) && (gdc2_recv_left == 4'd1) &&
                     ((gdc2_wcmd & 8'hE4) == 8'h20);

  // Width: NP2kai gdcsub_write `switch(gdc.s.cmd & 0x18)`. WG is CSRW byte 2 bit 3 (GDCWG rows; the ITF writes 0x08, BANK4@0xFA73D).
  wire [15:0] pend_data_w = (pend_wctl[3:2] == 2'b00) ? {pend_code1, pend_code0} :
                            (pend_wctl[3:2] == 2'b11) ? {pend_code0, 8'h00} :
                            {8'h00, pend_code0};
  wire [15:0] pend_mask_w = (pend_wctl[3:2] == 2'b11) ? {pend_mask1, pend_mask0} & 16'hFF00 :
                            (pend_wctl[3:2] == 2'b10) ? {pend_mask1, pend_mask0} & 16'h00FF :
                            {pend_mask1, pend_mask0};
  wire [15:0] pend_col_w = pend_wg ? pend_data_w :
                           (pend_code0[0] ? 16'hFFFF : 16'h0000);
  wire [15:0] pend_msk_w = pend_mask_w;
  wire        pend_plain_w = !pend_egc && !grcg_cg_gate;
  wire        pend_need_rd_w = pend_plain_w &&
                               !((pend_wctl[1:0] == 2'd00) && (pend_msk_w == 16'hFFFF));
  wire  [3:0] pend_be_w = pend_csrw0[0] ? 4'b1100 : 4'b0011;
  wire [31:0] pend_din_w = pend_csrw0[0] ? {rev16(pend_col_w & pend_msk_w), 16'h0000}
                                         : {16'h0000, rev16(pend_col_w & pend_msk_w)};

  wire d_plain_w = !d_route_egc && !grcg_cg_gate;
  wire d_need_rd_w = d_plain_w && !((d_rop == 2'd00) && (d_mask == 16'hFFFF));
  // Figure pattern bit: MAME upd7220.cpp get_pattern; Xe10 FIGD_ROP rows.
  wire [15:0] d_col_w = d_fig ? {16{d_color[0]}} : d_color;
  wire [3:0]  d_be_w = d_waddr[0] ? 4'b1100 : 4'b0011;
  wire [31:0] d_din_w = d_waddr[0] ? {rev16(d_col_w & d_mask), 16'h0000}
                                   : {16'h0000, rev16(d_col_w & d_mask)};
  wire [15:0] d_rd_i = rev16(d_waddr[0] ? mem_rdata[31:16] : mem_rdata[15:0]);
  wire [15:0] d_res_i = gdc_rop16(d_rop, d_rd_i, d_col_w, d_mask);
  wire [31:0] d_din_merge_w = d_waddr[0] ? {rev16(d_res_i), 16'h0000}
                                         : {16'h0000, rev16(d_res_i)};
  wire d_load_w = pend_valid && (d_state == D_IDLE);

  // Draw PITCH: Xe10 GDCADDR ADDR_PITCH_CARRY (GDCADDR.CSV), MAME next_pixel `m_ead += get_pitch()`; at 5 MHz the step stays 40 words
  // (NP2kai io/gdc.c:1107). Display stride, im bit and the guests' PITCH values: NP2kai vram/makegrph.c:147-151, MAME upd7220.cpp:611/624; docs/dev/gdc.md.
  localparam [7:0] GDC2_PITCH    = 8'd40;
  // Partition fields: NP2kai vram/makegrph.c grphput_* (gpos 0, 4, 8, 12); start = LOW16(word << 1), lines = LOW14(length) >> 4, im = length bit 14.
  wire [15:0] g_start_w [0:3];
  wire [9:0]  g_lines_w [0:3];
  wire [3:0]  g_im_w;
  genvar gp;
  generate for (gp = 0; gp < 4; gp = gp + 1) begin : g_part
    assign g_start_w[gp] = {gdc2_scr[4*gp+1][6:0], gdc2_scr[4*gp], 1'b0};
    assign g_lines_w[gp] = {gdc2_scr[4*gp+3][5:0], gdc2_scr[4*gp+2][7:4]};
    assign g_im_w[gp]    = gdc2_scr[4*gp+3][6];
  end endgenerate

  // A WRITE unit advances one dot along the VECTW direction (vectdir, io/gdc_sub.c); the Xe10's WDAT_STEP rows refute NP2kai gdcsub_write's
  // `adrs + 2`. x step rotates the mask: MAME next_pixel; GDCWDAT.CSV STEP_DC15_D2, GDCADDR.CSV BND_04000_D2. Evidence: docs/dev/gdc.md.
  wire  [2:0] f_eff_w;
  wire  [2:0] adv_dir_w = d_fig ? f_eff_w : d_ope;
  wire        adv_xp_w = (adv_dir_w == 3'd1) || (adv_dir_w == 3'd2) || (adv_dir_w == 3'd3);
  wire        adv_xm_w = (adv_dir_w == 3'd5) || (adv_dir_w == 3'd6) || (adv_dir_w == 3'd7);
  wire        adv_yp_w = (adv_dir_w == 3'd0) || (adv_dir_w == 3'd1) || (adv_dir_w == 3'd7);
  wire        adv_ym_w = (adv_dir_w == 3'd3) || (adv_dir_w == 3'd4) || (adv_dir_w == 3'd5);
  wire        adv_wrap_p_w = adv_xp_w && d_mask[15];
  wire        adv_wrap_m_w = adv_xm_w && d_mask[0];
  wire [15:0] adv_mask_w = adv_xp_w ? {d_mask[14:0], d_mask[15]} :
                           adv_xm_w ? {d_mask[0], d_mask[15:1]} :
                           d_mask;
  // DGD halves the pitch: GDPIT P063_D1_VLINE rows; MAME get_pitch `m_pitch >> m_figs.m_gd`.
  wire [15:0] adv_pitch_w = {8'd0, gdc_5m ? GDC2_PITCH : (d_gd ? {1'b0, gdc2_pitch[7:1]} : gdc2_pitch)};
  wire [19:0] adv_delta_w = (adv_yp_w ? {4'd0, adv_pitch_w} :
                             adv_ym_w ? (20'd0 - {4'd0, adv_pitch_w}) : 20'd0) +
                            (adv_wrap_p_w ? 20'd1 :
                             adv_wrap_m_w ? (20'd0 - 20'd1) : 20'd0);
  wire [19:0] adv_sum_w   = d_waddr + adv_delta_w;
  // Carries and borrows reach plane bits 15:14 and CSRR byte 2: GDCADDR BND_* and VP_039_D0 rows, GDCDRAW RECT_1x1_D*; docs/dev/gdc.md.
  wire [19:0] adv_waddr_w = adv_sum_w;

  wire p_fig_w   = p_cmd && ((p_din == 8'h6C) || (p_din == 8'h68));
  wire f_start_w = fig_pend && (d_state == D_IDLE) && !pend_valid && f_wait_done;
  // FIGS P1: MAME upd7220.cpp COMMAND_FIGS; one figure in NP2kai vectdraw's test order (io/gdc.c:211-225).
  wire [7:0]  v0_w = gdc2_vect[0];
  wire [2:0]  f_ntype_w = (fig_gc && v0_w[4]) ? T_CHAR :
                          v0_w[3] ? T_LINE : v0_w[5] ? T_ARC : v0_w[6] ? T_RECT : T_DOT;
  wire [13:0] v_dc_w = {gdc2_vect[2][5:0], gdc2_vect[1]};
  wire [13:0] v_d_w  = {gdc2_vect[4][5:0], gdc2_vect[3]};
  wire [13:0] v_d2_w = {gdc2_vect[6][5:0], gdc2_vect[5]};
  wire [13:0] v_d1_w = {gdc2_vect[8][5:0], gdc2_vect[7]};
  wire [13:0] v_dm_w = {gdc2_vect[10][5:0], gdc2_vect[9]};

  // MAME draw_line/draw_arc/draw_rectangle/draw_char. The arc is round(r - sqrt(r^2 - i^2)), r = D + 1; NP2kai gdcsub_vectc misrounds and takes r = D.
  // The Xe10's arcs match dot for dot: docs/probes/KIT1-XE10-GDCFIG.BIN against the core build's docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-GDCFIG.BIN; derivation: docs/dev/gdc.md.
  wire        f_axial_w = (f_type == T_LINE) ? f_d[13] : (!f_d[13] && (f_d != 14'd0));
  wire  [2:0] f_ldir_w  = d_ope + {2'd0, d_ope[0] ? f_axial_w : !f_axial_w};
  wire [13:0] f_d1m_w   = f_d1 - 14'd2;
  wire [13:0] f_dsum_w  = f_d + ((f_type == T_LINE) ? (f_axial_w ? f_d1 : f_d2) : f_d1m_w) +
                          (((f_type == T_ARC) && !f_axial_w) ? f_d2 : 14'd0);
  // Rectangle: sides D, D2, D, D2 whatever DC (NP2kai gdcsub_vectr), zero length = 16384 dots. Character rows: MAME draw_char `m_ra[15 - (i & 7)]`.
  wire        f_zd_end_w   = (f_zd == gdc2_zoom);
  wire        f_pix_last_w = (d_left[13:0] == 14'd1);
  wire        f_pass_end_w = f_zd_end_w && f_pix_last_w;
  wire  [2:0] f_c0_w = f_par ? (f_slant ? 3'd5 : 3'd6) : (f_slant ? 3'd1 : 3'd2);
  assign f_eff_w = ((f_type == T_LINE) || (f_type == T_ARC)) ? f_ldir_w :
                   (f_type == T_RECT) ? (f_sstart ? d_ope + 3'd2 : d_ope) :
                   ((f_type == T_CHAR) && f_pass_end_w) ? d_ope + f_c0_w :
                   d_ope;
  wire  [2:0] f_nrow_w = (f_zdc == gdc2_zoom) ? f_row + 3'd1 : f_row;
  wire  [7:0] f_rb_w   = gdc2_scr[4'd15 - {1'b0, f_nrow_w}];
  wire [15:0] f_rpat_w = f_par ? {f_rb_w, f_rb_w} : {rev8(f_rb_w), rev8(f_rb_w)};
  wire        f_last_w = (f_type == T_DOT) ||
                         (((f_type == T_LINE) || (f_type == T_ARC)) && (d_left[13:0] == 14'd0)) ||
                         ((f_type == T_RECT) && f_pix_last_w && (f_side == 2'd3)) ||
                         ((f_type == T_CHAR) && f_pass_end_w && f_zd_end_w &&
                          (f_zdc == gdc2_zoom) && (f_d == 14'd0));
  // A 0 pattern bit paints only on REPLACE: NP2kai psettbl `{_nop, _complemnt}`, gdcpset_prepare `func[0] = _nop`; Xe10 FIGD_PATTERN rows.
  wire        f_plot_w  = !((f_type == T_ARC) && (f_dm != 14'd0));
  wire        f_visit_w = f_plot_w && (d_color[0] || (d_plain_w && (d_rop == 2'd0)));
  localparam W_PACED = (WRITE_PACE_NS != 0);
  localparam F_PACED = (FIG_PACE_NS != 0);
  wire w_pace_ce, f_pace_ce;
  generate if (W_PACED) begin : g_wpace
    pc9821_gdc2_pace #(.SYS_FREQ(SYS_FREQ), .PERIOD_NS(WRITE_PACE_NS)) u_wpace (
        .clk_sys(clk_sys), .restart(d_load_w), .ce(w_pace_ce));
  end else begin : g_wnopace
    assign w_pace_ce = 1'b0;
  end endgenerate
  generate if (F_PACED) begin : g_fpace
    pc9821_gdc2_pace #(.SYS_FREQ(SYS_FREQ), .PERIOD_NS(FIG_PACE_NS)) u_fpace (
        .clk_sys(clk_sys), .restart(f_start_w), .ce(f_pace_ce));
  end else begin : g_fnopace
    assign f_pace_ce = 1'b0;
  end endgenerate

  wire        f_adv_go_w = (d_state == D_FADV) &&
                           (F_PACED ? f_pace_ce : ((f_pace == 4'd0) && pixel_ce));
  wire        d_wr_done_w = (d_state == D_WR) && mem_ready && !d_fig;
  wire        d_unit_end_w = W_PACED ? ((d_state == D_WPACE) && w_pace_ce) : d_wr_done_w;

  integer i;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      gdc2_ptr <= 4'd0;
      gdc2_left <= 5'd0;
      gdc2_lr <= 5'd0;
      gdc2_grph_start <= 1'b0;
      gdc2_recv_left <= 4'd0;
      gdc2_recv_tgt <= RCV_NONE;
      gdc2_pitch <= 8'd40;
      gdc2_recv_ptr <= 4'd0;
      gdc2_snd_cnt <= 3'd0;
      gdc2_snd_ptr <= 3'd0;
      gdc2_snd_q   <= 8'hFF;   // machine: `05 04 ff` (docs/probes/PROBE.TXT)
      gdc2_sync_pend <= 1'b0;
      gdc2_sync_cnt  <= 3'd0;
      gdc2_sal       <= 10'h190;
      gdc2_svbp      <= 6'd25;
      gdc2_wcmd <= 8'h00;
      for (i = 0; i < 16; i = i + 1) gdc2_scr[i] <= 8'h00;
      for (i = 0; i < 3; i = i + 1) gdc2_csrw[i] <= 8'h00;
      for (i = 0; i < 2; i = i + 1) begin
        gdc2_code[i] <= 8'h00;
        gdc2_mask[i] <= 8'h00;
      end
      for (i = 0; i < 11; i = i + 1) gdc2_vect[i] <= 8'h00;
      pend_valid <= 1'b0;
      pend_wctl <= 4'd0;
      pend_wg <= 1'b0;
      pend_code0 <= 8'h00;
      pend_code1 <= 8'h00;
      pend_csrw0 <= 8'h00;
      pend_csrw1 <= 8'h00;
      pend_csrw2 <= 4'd0;
      pend_mask0 <= 8'h00;
      pend_mask1 <= 8'h00;
      pend_dir <= 3'd0;
      pend_vect1 <= 8'h00;
      pend_vect2 <= 7'h00;
      pend_egc <= 1'b0;
      pend_page <= 1'b0;
      d_state <= D_IDLE;
      d_left <= 16'd0;
      d_waddr <= 20'd0;
      d_rop <= 2'd0;
      d_gd <= 1'b0;
      d_ope <= 3'd0;
      d_color <= 16'd0;
      d_mask <= 16'd0;
      d_route_egc <= 1'b0;
      mem_valid <= 1'b0;
      mem_write <= 1'b0;
      mem_route_egc <= 1'b0;
      mem_route_grcg <= 1'b0;
      mem_page <= 1'b0;
      mem_plane <= 2'd0;
      mem_offset <= 15'd0;
      mem_din <= 32'd0;
      mem_be <= 4'd0;
      gdc2_zoom <= 4'd0;
      fig_pend <= 1'b0;
      fig_gc <= 1'b0;
      f_wait <= '0;
      d_fig <= 1'b0;
      f_type <= T_DOT;
      f_slant <= 1'b0;
      f_d <= 14'd0;
      f_d1 <= 14'd0;
      f_d2 <= 14'd0;
      f_dm <= 14'd0;
      f_side <= 2'd0;
      f_sstart <= 1'b0;
      f_zd <= 4'd0;
      f_zdc <= 4'd0;
      f_row <= 3'd0;
      f_par <= 1'b0;
      f_pace <= 4'd0;
      cf_wp <= 4'd0;
      cf_rp <= 4'd0;
      cf_cnt <= 5'd0;
      cf_pop_v <= 1'b0;
    end else begin
      // NP2kai gdc_ia2: `if (gdc.s.snd) { snd--; return para[ptr++]; } return 0xff;`, io/gdc.c:813-820.
      if (io_rd && (io_addr == 8'hA2)) begin
        if (gdc2_snd_cnt != 3'd0) begin
          gdc2_snd_q   <= gdc2_snd[gdc2_snd_ptr];
          gdc2_snd_ptr <= gdc2_snd_ptr + 3'd1;
          gdc2_snd_cnt <= gdc2_snd_cnt - 3'd1;
        end else gdc2_snd_q <= 8'hFF;
      end
    if (p_cmd) begin
      // Every command replaces the read-back queue (NP2kai io/gdc.c:327): 0xE0 CSRR five bytes, 0xC0 LPEN para[29..31] (gdc_cmd.tbl:214), zero since gdc_reset (io/gdc.c:1160).
      gdc2_snd_ptr <= 3'd0;
      case (p_din)
        8'hE0: begin
          gdc2_snd[0] <= gdc2_csrw[0];
          gdc2_snd[1] <= gdc2_csrw[1];
          // CURD bytes {EAD[7:0], EAD[15:8], 0xF0 | EAD[19:16], MASK}, bit 3 both CSRW's WG and the walk's carry (XAUTO2-XE10-GDCRUN.TXT:241 `02 00 F8`): GDCCURS.CSV raw_curd `00-00-F0-01-00`, GDCWG.CSV `28-88-F8-FF-FF`
          // (docs/probes/gdc-conformance/xe10-2.5MHz), GDCADDR `BND_3FFFF_D2` F4; NP2kai io/gdc.c:328-337 answers {CSRW0, CSRW1, CSRW2 & 3, 0, 0} and is refuted.
          gdc2_snd[2] <= {4'hF, gdc2_csrw[2][3], gdc2_csrw[2][2:0]};
          gdc2_snd[3] <= gdc2_mask[0];
          gdc2_snd[4] <= gdc2_mask[1];
          gdc2_snd_cnt <= 3'd5;
        end
        8'hC0: begin
          gdc2_snd[0] <= 8'h00;
          gdc2_snd[1] <= 8'h00;
          gdc2_snd[2] <= 8'h00;
          gdc2_snd_cnt <= 3'd3;
        end
        default: gdc2_snd_cnt <= 3'd0;
      endcase
      // Every command byte ends an unfinished SYNC block (NP2kai gdc_work reloads ptr/rcv, io/gdc.c).
      gdc2_sync_pend <= (p_din == 8'h0F) || (p_din == 8'h0E);
      gdc2_sync_cnt  <= 3'd0;
      if (p_din[7:4] == 4'h7) begin
        gdc2_ptr  <= p_din[3:0];
        gdc2_left <= 5'd16 - {1'b0, p_din[3:0]};
        gdc2_recv_left <= 4'd0;
      end else begin
        // NP2kai io/gdc_cmd.h CMD_START 0x0d, CMD_STOP 0x0c, CMD_SYNC_ON 0x0f, CMD_SYNC_OFF 0x0e; SYNC takes 8 parameter bytes (io/gdc_cmd.tbl:24-25).
        if (p_din == 8'h0D || p_din == 8'h6B) begin
          gdc2_grph_start <= 1'b1;
        end else if (p_din == 8'h0C || p_din == 8'h05) begin
          gdc2_grph_start <= 1'b0;
        end else if (p_din == 8'h0F || p_din == 8'h0E) begin
          gdc2_grph_start <= p_din[0];
        end
        // CSRFORM's first byte is the line step (the firmware sends one byte, BANK6@0x787e-0x788c); NP2kai takes three.
        if (p_din == 8'h49) begin
          gdc2_recv_tgt  <= RCV_CSRW;
          gdc2_recv_left <= 4'd3;
          gdc2_recv_ptr  <= 4'd0;
        end else if (p_din == 8'h4B) begin
          gdc2_recv_tgt  <= RCV_CSRFORM;
          gdc2_recv_left <= 4'd3;
          gdc2_recv_ptr  <= 4'd0;
        end else if (p_din == 8'h4C) begin
          // VECTW: eleven bytes (io/gdc_cmd.tbl row 0x4c); bytes 1-2 are the WRITE unit count (NP2kai gdcsub_write `leng = LOADINTELWORD(gdc.s.para + GDC_VECTW + 1) + 1`).
          gdc2_recv_tgt  <= RCV_VECTW;
          gdc2_recv_left <= 4'd11;
          gdc2_recv_ptr  <= 4'd0;
        end else if (p_din == 8'h47) begin
          // PITCH: io/gdc_cmd.tbl row 0x47.
          gdc2_recv_tgt  <= RCV_PITCH;
          gdc2_recv_left <= 4'd1;
          gdc2_recv_ptr  <= 4'd0;
        end else if (p_din == 8'h4A) begin
          // MASK: io/gdc_cmd.tbl row 0x4a.
          gdc2_recv_tgt  <= RCV_MASK;
          gdc2_recv_left <= 4'd2;
          gdc2_recv_ptr  <= 4'd0;
        end else if (p_din == 8'h46) begin
          gdc2_recv_tgt  <= RCV_ZOOM;
          gdc2_recv_left <= 4'd1;
          gdc2_recv_ptr  <= 4'd0;
        end else if ((p_din & 8'h60) == 8'h20) begin
          // WRITE family (NP2kai gdc_work `(data & 0x60) == 0x20`): width 0x08 takes no data byte and never executes.
          gdc2_wcmd      <= p_din;
          gdc2_recv_tgt  <= RCV_CODE;
          gdc2_recv_ptr  <= 4'd0;
          case (p_din & 8'h18)
            8'h00:   gdc2_recv_left <= 4'd2;
            8'h08:   gdc2_recv_left <= 4'd0;
            default: gdc2_recv_left <= 4'd1;
          endcase
        end else gdc2_recv_left <= 4'd0;
        gdc2_left <= 5'd0;
      end
    end else if (p_par) begin
      if (gdc2_sync_pend) begin
        if (gdc2_sync_cnt == 3'd6) gdc2_sal[7:0] <= p_din;
        if (gdc2_sync_cnt == 3'd7) begin
          gdc2_sal[9:8] <= p_din[1:0];
          gdc2_svbp     <= p_din[7:2];
          gdc2_sync_pend <= 1'b0;
          gdc2_sync_cnt  <= 3'd0;
        end else gdc2_sync_cnt <= gdc2_sync_cnt + 3'd1;
      end else if (gdc2_recv_left != 4'd0) begin
        case (gdc2_recv_tgt)
          RCV_CSRW: begin
            gdc2_csrw[gdc2_recv_ptr[1:0]] <= p_din;   // CSRW byte 2 bit 2 loads EAD[18]: XAUTO2-XE10-GDCRUN.TXT:251 `FA FF F7` after CSRW 7FFFE - 4
            // CURS dAD loads the one-hot mask (uPD7220; Xe10 DOT_DAD00..15, GDCCURS CURS_MASK/MASK_ORDER).
            if (gdc2_recv_ptr[1:0] == 2'd2) begin
              gdc2_mask[0] <= (p_din[7] == 1'b0) ? (8'h01 << p_din[6:4]) : 8'h00;
              gdc2_mask[1] <= (p_din[7] == 1'b1) ? (8'h01 << p_din[6:4]) : 8'h00;
            end
          end
          RCV_CSRFORM: if (gdc2_recv_ptr == 4'd0)
                         gdc2_lr <= p_din[4:0];   // NP2kai vram/makegrph.c:362
          RCV_VECTW:   gdc2_vect[gdc2_recv_ptr[3:0]] <= p_din;
          RCV_CODE:    gdc2_code[gdc2_recv_ptr[0]] <= p_din;
          RCV_MASK:    gdc2_mask[gdc2_recv_ptr[0]] <= p_din;
          RCV_ZOOM:    gdc2_zoom <= p_din[3:0];
          RCV_PITCH:   gdc2_pitch <= p_din;
          default: ;
        endcase
        // WDAT keeps taking parameters after the last data byte: GDCWDAT.CSV `WDAT_STREAM_3` (three units from 08800, dir 2, MASK FFFF);
        // byte widths re-arm alike (uPD7220, MAME WDAT arm), inferred.
        if (draw_fire_w) begin
          gdc2_recv_ptr  <= 4'd0;
          gdc2_recv_left <= ((gdc2_wcmd & 8'h18) == 8'h00) ? 4'd2 : 4'd1;
        end else begin
          gdc2_recv_ptr  <= gdc2_recv_ptr + 4'd1;
          gdc2_recv_left <= gdc2_recv_left - 4'd1;
        end
      end else if (gdc2_left != 5'd0) begin
        gdc2_scr[gdc2_ptr] <= p_din;
        gdc2_ptr  <= gdc2_ptr + 4'd1;
        gdc2_left <= gdc2_left - 5'd1;
      end
    end

    if (draw_fire_w) begin
      pend_wctl  <= {gdc2_wcmd[4:3], gdc2_wcmd[1:0]};
      pend_wg    <= gdc2_csrw[2][3];
      pend_code0 <= (gdc2_recv_ptr[0] == 1'b0) ? p_din : gdc2_code[0];
      pend_code1 <= (gdc2_recv_ptr[0] == 1'b0) ? gdc2_code[1] : p_din;
      pend_csrw0 <= gdc2_csrw[0];
      pend_csrw1 <= gdc2_csrw[1];
      pend_csrw2 <= gdc2_csrw[2][3:0];
      pend_mask0 <= gdc2_mask[0];
      pend_mask1 <= gdc2_mask[1];
      pend_dir   <= gdc2_vect[0][2:0];
      pend_vect1 <= gdc2_vect[1];
      pend_vect2 <= gdc2_vect[2][6:0];
      // NP2kai gdcpset_prepare dispatch, io/gdc_pset.c:117-137.
      pend_egc   <= egc_mem_gate;
      pend_page  <= access_page;
      pend_valid <= 1'b1;
    end else if (d_load_w) begin
      pend_valid <= 1'b0;
    end

    if (cf_push_w) cf_wp <= cf_wp + 4'd1;
    if (cf_pop_w)  cf_rp <= cf_rp + 4'd1;
    cf_cnt   <= cf_cnt + {4'd0, cf_push_w} - {4'd0, cf_pop_w};
    cf_pop_v <= cf_pop_w || (cf_pop_v && !cf_take_w);
    fig_pend <= p_fig_w || (fig_pend && !f_start_w);
    if (p_fig_w) fig_gc <= (p_din == 8'h68);
    f_wait <= (p_fig_w && (p_din == 8'h68)) ? GCH_START_CYC :
              f_wait_done ? f_wait : f_wait - 1'b1;
    f_pace <= (f_start_w || f_adv_go_w) ? FIG_PACE :
              (pixel_ce && (f_pace != 4'd0)) ? f_pace - 4'd1 : f_pace;

    case (d_state)
      D_IDLE: if (d_load_w) begin
        d_rop        <= pend_wctl[1:0];
        d_ope        <= pend_dir;
        d_color      <= pend_col_w;
        d_mask       <= pend_msk_w;
        d_waddr      <= {pend_csrw2, pend_csrw1, pend_csrw0};
        d_route_egc  <= pend_egc;
        // DC is 14 bits, P3 bit 6 is DGD: Xe10 GDPIT `P063_D1_WD0` rows; MAME `m_dc = (m_pr[2] | (m_pr[3] << 8)) & 0x3fff`. NP2kai's 16-bit leng is refuted.
        d_left       <= {2'd0, pend_vect2[5:0], pend_vect1};   // NP2kai's leng - 1
        d_gd         <= pend_vect2[6];
        mem_valid      <= 1'b1;
        mem_write      <= !pend_need_rd_w;
        mem_route_egc  <= pend_egc;
        mem_route_grcg <= grcg_cg_gate;
        mem_page       <= pend_page;
        mem_plane      <= pend_csrw1[7:6] - 2'd1;
        mem_offset     <= {pend_csrw1[5:0], pend_csrw0, 1'b0};
        mem_be         <= pend_be_w;
        mem_din        <= pend_need_rd_w ? 32'd0 : pend_din_w;
        d_state      <= pend_need_rd_w ? D_RD : D_WR;
      end else if (f_start_w) begin
        // FIGS block returns to defaults after a draw: NP2kai gdc_vectreset, io/gdc.c:185-197.
        d_fig        <= 1'b1;
        d_gd         <= gdc2_vect[2][6];
        f_type       <= f_ntype_w;
        f_slant      <= v0_w[7];
        d_ope        <= v0_w[2:0];
        d_rop        <= gdc2_wcmd[1:0];   // NP2kai vectdraw `ope = gdc.s.para[GDC_WRITE]`
        d_waddr      <= {gdc2_csrw[2][3:0], gdc2_csrw[1], gdc2_csrw[0]};
        d_mask       <= {gdc2_mask[1], gdc2_mask[0]};
        // FIGD line pattern is PRAM bytes 8-9 (NP2kai vectdraw `textw = LOADINTELWORD(gdc.s.para + GDC_TEXTW)`; Xe10 LINE_A53C); GCHRD row RA15 (NP2kai textdraw; MAME draw_char).
        d_color      <= fig_gc ? {gdc2_scr[15], gdc2_scr[15]} : {gdc2_scr[9], gdc2_scr[8]};
        d_route_egc  <= egc_mem_gate;
        mem_route_egc  <= egc_mem_gate;
        mem_route_grcg <= grcg_cg_gate;
        mem_page       <= access_page;
        d_left <= {2'd0, ((f_ntype_w == T_RECT) || (f_ntype_w == T_CHAR)) ? v_d_w :
                         (f_ntype_w == T_DOT) ? 14'd0 : v_dc_w};
        f_d    <= (f_ntype_w == T_CHAR) ? v_dc_w : v_d_w;
        // Arc D1/D2 start from D alone (MAME draw_arc; NP2kai gdcsub_vectc); NP2kai's BIOS sends D2 = (r - 1) >> 1 (bios18.c).
        f_d1   <= (f_ntype_w == T_RECT) ? v_d_w : (f_ntype_w == T_ARC) ? 14'h3FFF : v_d1_w;
        f_d2   <= (f_ntype_w == T_CHAR) ? v_d_w :
                  (f_ntype_w == T_ARC) ? {v_d_w[12:0], 1'b0} : v_d2_w;
        f_dm   <= v_dm_w;
        f_side <= 2'd0;
        f_sstart <= 1'b0;
        f_zd   <= 4'd0;
        f_zdc  <= 4'd0;
        f_row  <= 3'd0;
        f_par  <= 1'b0;
        gdc2_vect[1]  <= 8'h00;
        gdc2_vect[2]  <= 8'h00;
        gdc2_vect[3]  <= 8'h08;
        gdc2_vect[4]  <= 8'h00;
        gdc2_vect[5]  <= 8'h08;
        gdc2_vect[6]  <= 8'h00;
        gdc2_vect[7]  <= 8'hFF;
        gdc2_vect[8]  <= 8'hFF;
        gdc2_vect[9]  <= 8'hFF;
        gdc2_vect[10] <= 8'hFF;
        d_state      <= D_FSTEP;
      end
      D_RD: if (mem_ready) begin
        mem_valid <= 1'b0;
        d_state   <= D_RDW;
      end
      D_RDW: if (mem_resp) begin
        mem_valid <= 1'b1;
        mem_write <= 1'b1;
        mem_be    <= d_be_w;
        mem_din   <= d_din_merge_w;
        d_state   <= D_WR;
      end
      D_WR, D_WPACE: if ((d_state == D_WR) && mem_ready && d_fig) begin
        mem_valid <= 1'b0;
        d_state   <= D_FADV;
      end else if (d_wr_done_w && !d_unit_end_w) begin
        mem_valid <= 1'b0;
        d_state   <= D_WPACE;
      end else if (d_unit_end_w) begin
        mem_valid <= 1'b0;
        // CURD shows the cursor advanced even after a one-unit draw (STEP_DC00_*), and one step past a figure's last dot.
        if (d_left == 16'd0) begin
          d_state <= D_IDLE;
          gdc2_csrw[0] <= adv_waddr_w[7:0];
          gdc2_csrw[1] <= adv_waddr_w[15:8];
          gdc2_csrw[2][3:0] <= adv_waddr_w[19:16];
          gdc2_mask[0] <= adv_mask_w[7:0];
          gdc2_mask[1] <= adv_mask_w[15:8];
        end else begin
          d_left  <= d_left - 16'd1;
          d_waddr <= adv_waddr_w;
          d_mask  <= adv_mask_w;
          d_state <= D_NEXT;
        end
      end
      D_NEXT: begin
        mem_valid  <= 1'b1;
        mem_write  <= !d_need_rd_w;
        mem_be     <= d_be_w;
        mem_din    <= d_need_rd_w ? 32'd0 : d_din_w;
        mem_plane  <= d_waddr[15:14] - 2'd1;
        mem_offset <= {d_waddr[13:0], 1'b0};
        mem_route_grcg <= grcg_cg_gate;
        d_state    <= d_need_rd_w ? D_RD : D_WR;
      end
      D_FSTEP: if (f_visit_w) begin
        mem_valid  <= 1'b1;
        mem_write  <= !d_need_rd_w;
        mem_be     <= d_be_w;
        mem_din    <= d_need_rd_w ? 32'd0 : d_din_w;
        mem_plane  <= d_waddr[15:14] - 2'd1;
        mem_offset <= {d_waddr[13:0], 1'b0};
        mem_route_grcg <= grcg_cg_gate;
        d_state    <= d_need_rd_w ? D_RD : D_WR;
      end else d_state <= D_FADV;
      D_FADV: if (f_adv_go_w) begin
        d_waddr <= adv_waddr_w;
        d_mask  <= adv_mask_w;
        case (f_type)
          T_LINE: begin
            f_d    <= f_dsum_w;
            d_left <= d_left - 16'd1;
            d_color <= {d_color[0], d_color[15:1]};
          end
          T_ARC: begin
            f_d  <= f_dsum_w;
            f_d1 <= f_d1m_w;
            if (!f_axial_w) f_d2 <= f_d2 - 14'd2;
            if (f_plot_w) d_color <= {d_color[0], d_color[15:1]};
            else          f_dm <= f_dm - 14'd1;
            d_left <= d_left - 16'd1;
          end
          T_RECT: begin
            d_color  <= {d_color[0], d_color[15:1]};
            if (f_sstart) d_ope <= d_ope + 3'd2;
            f_sstart <= f_pix_last_w;
            if (f_pix_last_w) begin
              f_side <= f_side + 2'd1;
              d_left <= {2'd0, f_side[0] ? f_d1 : f_d2};
            end else d_left <= d_left - 16'd1;
          end
          T_CHAR: begin
            if (!f_zd_end_w) f_zd <= f_zd + 4'd1;
            else if (!f_pix_last_w) begin
              f_zd    <= 4'd0;
              d_left  <= d_left - 16'd1;
              d_color <= {d_color[0], d_color[15:1]};
            end else begin
              f_zd    <= 4'd0;
              d_left  <= {2'd0, f_d2};
              d_ope   <= d_ope + 3'd4;
              f_par   <= !f_par;
              d_color <= f_rpat_w;
              if (f_zdc != gdc2_zoom) f_zdc <= f_zdc + 4'd1;
              else begin
                f_zdc <= 4'd0;
                f_row <= f_row + 3'd1;
                f_d   <= f_d - 14'd1;
              end
            end
          end
          default: ;
        endcase
        if (f_last_w) begin
          d_fig   <= 1'b0;
          d_state <= D_IDLE;
          gdc2_csrw[0] <= adv_waddr_w[7:0];
          gdc2_csrw[1] <= adv_waddr_w[15:8];
          gdc2_csrw[2][3:0] <= adv_waddr_w[19:16];
          gdc2_mask[0] <= adv_mask_w[7:0];
          gdc2_mask[1] <= adv_mask_w[15:8];
        end else d_state <= D_FSTEP;
      end
      default: d_state <= D_IDLE;
    endcase
    end
  end

  always @(posedge clk_sys) begin
    if (cf_push_w) cf_mem[cf_wp] <= {(io_addr == 8'hA2), io_din};
    if (cf_pop_w)  cf_q <= cf_mem[cf_rp];
  end

  // synthesis translate_off
  always @(posedge clk_sys) if (rst_n_sys) begin
    if (byp_w && cf_pop_v)
      $fatal(1, "pc9821_gdc2: a bus byte and a FIFO byte reached the parser together");
    if (cf_take_w && io_rd && (io_addr == 8'hA2))
      $fatal(1, "pc9821_gdc2: a FIFO command met a read-back pop");
    if (p_fig_w && f_start_w)
      $fatal(1, "pc9821_gdc2: a figure was armed in its own start cycle");
    if ((p_cmd || p_par) && cf_hold_w)
      $fatal(1, "pc9821_gdc2: the parser took a byte while a draw held it");
    if (draw_fire_w && (pend_valid || (d_state != D_IDLE)))
      $fatal(1, "pc9821_gdc2: a WRITE fired while a job was queued or walking");
    if (d_load_w && f_start_w)
      $fatal(1, "pc9821_gdc2: a WRITE job and a figure started together");
  end
  // synthesis translate_on

  // Display walk: NP2kai vram/makegrph.c makegrph + grphput_*, partitions 1 -> 2 -> 3 -> 4 -> 1 (`while(1)` over gpos 0/4/8/12);
  // a frame is rendered from the parameter RAM as it stands.
  localparam [9:0] SCANOUT_LINE_LATENCY = 10'd2;
  wire [9:0] v_oline_next = vline + SCANOUT_LINE_LATENCY;
  wire        v_wrap     = (v_oline_next >= vtotal);
  reg         v_wrap_d;
  wire        w_start    = v_wrap && !v_wrap_d;
  // A SCROLL the FIFO ran after the frame's configuration ack is snapshotted at the next frame
  // boundary: the uPD7220 runs FIFO entries after the draw (NP2kai gdc_work, io/gdc.c:347-349) and the
  // frame is rendered from the parameter RAM as it stands (vram/makegrph.c:143-148).
  reg         scr_late;
  wire        snap_now   = (w_start && (cfg_pending || scr_late)) ||
                           (pixel_ce && (cfg_snap || (frame_end && scr_late)));
  wire [9:0]  v_oline    = v_wrap ? {9'd0, (v_oline_next != vtotal)} : v_oline_next;

  // Slave SYNC window: NP2kai vram/dispsync.c dispsync_renewalvertical.
  reg  [5:0]  v_gvbp;
  reg  [10:0] v_gymax;
  wire [5:0]  n_gvbp  = (gdc2_svbp > m_vbp) ? gdc2_svbp - m_vbp : 6'd0;
  wire [9:0]  n_al_m1 = gdc2_sal - 10'd1;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) scr_late <= 1'b0;
    else if (scr_fifo_wr_w) scr_late <= 1'b1;
    else if (snap_now) scr_late <= 1'b0;
    if (!rst_n_sys) begin
      v_gvbp  <= 6'd0;
      v_gymax <= 11'd400;
    end else if (w_start) begin
      v_gvbp  <= n_gvbp;
      v_gymax <= {1'b0, n_al_m1} + 11'd1 + {5'd0, n_gvbp};
    end
  end
  assign gfx_win_off = (vline < {4'd0, v_gvbp}) || ({1'b0, vline} >= v_gymax);

  reg [15:0] v_gstart1, v_gstart2, v_gstart3, v_gstart4;
  reg [9:0]  v_glines1, v_glines2, v_glines3, v_glines4;
  reg [3:0]  v_gim;
  // Packed stride: NP2kai makegrphex (vram/makegrex.c:286-291) `pitch = para[GDC_PITCH]; if (!(gdc.clock & 0x80)) pitch <<= 1; pitch &= 0xfe;`;
  // MAME `pitch << (im ^ 1)` (pc9821.cpp:103-106) is outranked. Win95 PEGCV8.DRV sends PITCH 0x80: docs/dev/gdc.md.
  reg [7:0]  v_pstride;
  // Planar PITCH: makegrph.c:147, one PITCH per rendered frame.
  reg [7:0]  v_gpitch;
  reg [4:0]  v_lr2;   // makegrph.c:362 `mg.lr = (para[GDC_CSRFORM] & 0x1f) + 1`
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      v_gstart1 <= 16'd0; v_gstart2 <= 16'd0; v_gstart3 <= 16'd0; v_gstart4 <= 16'd0;
      v_glines1 <= 10'd0; v_glines2 <= 10'd0; v_glines3 <= 10'd0; v_glines4 <= 10'd0;
      v_gim <= 4'd0;
      v_lr2 <= 5'd0;
      v_pstride <= 8'd80;
      v_gpitch  <= 8'd40;
    end else begin
      if (w_start || (pixel_ce && frame_end)) v_lr2 <= gdc2_lr;
      if (w_start || (pixel_ce && frame_end))
        v_pstride <= (gdc_5m ? gdc2_pitch : {gdc2_pitch[6:0], 1'b0}) & 8'hFE;
      if (w_start || (pixel_ce && frame_end)) v_gpitch <= gdc2_pitch;
      if (snap_now) begin
        v_gstart1 <= g_start_w[0]; v_gstart2 <= g_start_w[1];
        v_gstart3 <= g_start_w[2]; v_gstart4 <= g_start_w[3];
        v_glines1 <= g_lines_w[0]; v_glines2 <= g_lines_w[1];
        v_glines3 <= g_lines_w[2]; v_glines4 <= g_lines_w[3];
        v_gim <= g_im_w;
      end
    end
  end

  reg  [1:0]  w_part;
  reg  [9:0]  w_remain;
  reg  [4:0]  w_mulc;
  reg  [15:0] w_vad;
  reg         w_ph;
  reg         w_nz;
  // Packed walk (makegrex.c): stride v_pstride, partitions 1 and 2 only, `vad = LOW16(vad + mg.pitch)` every line, no CSRFORM repeat (MAME agrees).
  wire        w_pk2    = pegc_256 && (w_part == 2'd1);
  wire [4:0]  w_lr     = pegc_256 ? 5'd0 : v_lr2;
  wire [15:0] w_nstart = w_pk2 ? v_gstart1 :
                         (w_part == 2'd0) ? v_gstart2 : (w_part == 2'd1) ? v_gstart3 :
                         (w_part == 2'd2) ? v_gstart4 : v_gstart1;
  wire [9:0]  w_nlines = w_pk2 ? v_glines1 :
                         (w_part == 2'd0) ? v_glines2 : (w_part == 2'd1) ? v_glines3 :
                         (w_part == 2'd2) ? v_glines4 : v_glines1;
  wire [7:0]  w_gstep  = (v_gim[w_part] ? v_gpitch : {v_gpitch[6:0], 1'b0}) & 8'hFE;
  wire [15:0] w_pitch  = pegc_256 ? {8'd0, v_pstride} : {8'd0, w_gstep};
  wire        w_s_next = (w_remain == 10'd1);
  wire [15:0] w_s_vad  = w_s_next ? w_nstart :
                         (w_mulc == 5'd0) ? w_vad + w_pitch : w_vad;
  // The BIOS 31 kHz blocks are 449 and 525 lines (NP2kai bios/bios18.c gdcmastersync[2..5]).
  wire        w_lag    = (vline[0] != w_ph) || ((vline == 10'd0) && w_nz);
  // makegrph starts at mg.liney = grph_vbp.
  wire        w_adv    = w_lag && (v_oline > {4'd0, v_gvbp});
  wire [15:0] w_i_vad  = snap_now ? g_start_w[0] : v_gstart1;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      v_wrap_d <= 1'b0;
      w_part <= 2'd0; w_remain <= 10'd0; w_mulc <= 5'd0; w_vad <= 16'd0; w_ph <= 1'b0; w_nz <= 1'b0;
    end else begin
      v_wrap_d <= v_wrap;
      w_ph     <= vline[0];
      w_nz     <= (vline != 10'd0);
      if (w_start) begin
        w_part   <= 2'd0;
        w_vad    <= w_i_vad;
        w_remain <= snap_now ? g_lines_w[0] : v_glines1;
        w_mulc   <= pegc_256 ? 5'd0 : gdc2_lr;
      end else if (w_adv) begin
        w_vad <= w_s_vad;
        if (w_s_next) begin
          w_part   <= w_pk2 ? 2'd0 : w_part + 2'd1;
          w_remain <= w_nlines;
          w_mulc   <= w_lr;
        end else begin
          w_remain <= w_remain - 10'd1;
          w_mulc   <= (w_mulc == 5'd0) ? w_lr : w_mulc - 5'd1;
        end
      end
    end
  end

  wire [15:0] v_gline = w_start ? w_i_vad : w_adv ? w_s_vad : w_vad;
  assign gfx_line_addr = {display_page, v_gline[14:0]};
  assign gfx_walk_page = v_gline[15];
  assign gfx_disp = gdc2_grph_start;
  assign gfx_grph_on = gdc2_grph_start && !gfx_win_off;

  // 0xA0 bit 0 is read-back data available (NP2kai gdc_ia0, io/gdc.c:764-765); docs/probes/GDC.TXT's dead bit 0 does not refute it,
  // as the probe never arms a read-back (tools/hwprobe/probe2/probe2.s:1684-1730 `sec_gdc:`). 0xA2 pops the queue, 0xFF when empty
  // (docs/probes/PROBE.TXT `GDC status 60 A0 A2: 05 04 ff`).
  // Bit 2: Xe10 slave status 0x04 idle, 0x01 after arming a read-back (docs/probes/RDBACK.TXT:172). Bit 3 DRAWING: 0x0C through a draw, 0x04 after (GDCFIFO DRAW_BURST/POST_DRAW).
  wire       gdc2_drawing = (d_state != D_IDLE) || pend_valid || (fig_pend && f_wait_done);
  wire [7:0] gdc2_status = {1'b0, stat_blank, stat_vsync, 1'b0, gdc2_drawing,
                            (gdc2_snd_cnt == 3'd0) && !cf_busy_w, (cf_cnt == 5'd16),
                            (gdc2_snd_cnt != 3'd0)};
  assign io_dout = (io_addr == 8'hA0) ? gdc2_status :
                   (io_addr == 8'hA2) ? gdc2_snd_q  : 8'hFF;

endmodule

// Fixed-rate enable for pc9821_gdc2's draw pacing: one clk_sys cycle per PERIOD_NS ns of real time.
/* verilator lint_off DECLFILENAME */
module pc9821_gdc2_pace #(
    parameter integer SYS_FREQ = 50_000_000,
    parameter integer PERIOD_NS = 1400
) (
    input  wire clk_sys,
    input  wire restart,
    output wire ce
);
  function automatic longint gcd(input longint a, input longint b);
    longint x, y, t;
    x = a;
    y = b;
    while (y != 0) begin
      t = x % y;
      x = y;
      y = t;
    end
    return x;
  endfunction

  localparam longint NUM_RAW = 64'd1_000_000_000;
  localparam longint DEN_RAW = longint'(PERIOD_NS) * longint'(SYS_FREQ);
  localparam longint G       = gcd(NUM_RAW, DEN_RAW);
  localparam longint NUM     = NUM_RAW / G;
  localparam longint DEN     = DEN_RAW / G;
  localparam integer W       = $clog2(DEN + NUM + 1);

  generate if (NUM >= DEN) begin : g_too_fast
    pc9821_gdc2_pace_period_needs_more_than_one_clk_sys too_fast ();
  end endgenerate

  reg  [W-1:0] acc = '0;
  wire [W-1:0] sum = acc + W'(NUM);
  wire [W:0]   dif = {1'b0, sum} - {1'b0, W'(DEN)};
  assign ce = !restart && !dif[W];
  wire [W-1:0] acc_n = restart ? '0 : ce ? dif[W-1:0] : sum;
  always @(posedge clk_sys)
    acc <= acc_n;
endmodule
/* verilator lint_on DECLFILENAME */

`default_nettype wire
