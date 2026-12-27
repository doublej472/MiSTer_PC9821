`default_nettype none

module pc9821_gdc2_ref (
    input wire clk_sys,
    input wire rst_n_sys,
    input wire pixel_ce,

    input  wire       io_wr,
    // 0xA2's parameter read-back queue pops once per CPU read (NP2kai gdc_ia2, io/gdc.c:813-820).
    input  wire       io_rd,
    input  wire [7:0] io_addr,
    input  wire [7:0] io_din,
    output wire [7:0] io_dout,

    input wire        frame_end,
    input wire        cfg_snap,
    input wire        cfg_pending,
    input wire [9:0]  vline,
    input wire [9:0]  vtotal,
    // The master's displayed VBP (SYNC byte 7 >> 2): NP2kai dispsync_renewalvertical.
    input wire [5:0]  m_vbp,
    input wire        display_page,
    // PEGC 256-colour select: NP2kai makegrphex partition walk.
    input wire        pegc_256,
    input wire        gdc_5m,
    input wire        stat_blank,
    input wire        stat_vsync,

    output wire [15:0] gfx_line_addr,
    // Packed walk page bit: NP2kai LOW16(vad << 1), vram/makegrex.c:199; MAME `& 0xffff`, pc9821.cpp:112.
    output wire        gfx_walk_page,
    output wire        gfx_disp,
    // Outside the slave SYNC's graphics window the compositor shows black (NP2kai dispsync_renewalvertical).
    output wire        gfx_win_off,
    // NP2kai makegrphex starts at `mg.liney = dsync.grph_vbp` and stops at `>= dsync.grphymax` like the planar walk; MAME applies no window.
    output wire        gfx_grph_on,

    // EGC route latched once per draw: NP2kai gdcpset_prepare, io/gdc_pset.c:117-137; the GRCG's per unit (mirrored). `grcg_cg_gate` is mode
    // bit 7 = bit 3 of `grcg.gdcwithgrcg = (dat >> 4) & 0x0c`, io/crtc.c:28; the EGC gate adds VOPBIT_EGC.
    input  wire        egc_mem_gate,
    input  wire        grcg_cg_gate,
    // Draw page latched at the command: NP2kai gdcpset_prepare/gdcsub_write take `gdcs.access`.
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

  // SCROLL block: 16 bytes, NP2kai io/gdc_cmd.h GDC_SCROLL = 12, io/gdc_cmd.tbl row 0x70; 0x78+k writes
  // para[GDC_TEXTW + k] = para[GDC_SCROLL + 8 + k] (rows 0x78-0x7F).
  reg [7:0] gdc2_scr[0:15];
  reg [3:0] gdc2_ptr;
  reg [4:0] gdc2_left;
  // CSRFORM lr-1 from 0xA2 <- 0x4B + one 0xA0 byte (BANK6@0x787e-0x788c); lr-1 = 1 doubles the 200-line display;
  // the odd line shows text only with MODE FF1 bit 4 (NP2kai vram/makegrph.c:155, vram/sdraw.mcr:199-243).
  reg [4:0] gdc2_lr;
  // One display flag per GDC from one command space: NP2kai io/gdc.c:268.
  reg       gdc2_grph_start;
  // The raster timing is the master's block (NP2kai gdc_updateclock, io/gdc.c:383-391); the slave's VBP and AL set the vertical window.
  reg [9:0] gdc2_sal;
  reg [5:0] gdc2_svbp;
  reg       gdc2_sync_pend;
  reg [2:0] gdc2_sync_cnt;

  // Slave CSRW block for CSRR (NP2kai gdc.s.para); 0xC0 LPEN answers para[29..31], not CSRFORM (io/gdc_cmd.h:34,38).
  reg [7:0] gdc2_csrw[0:2];
  reg       gdc2_wg;
  // One armed parameter capture; a new command discards it (NP2kai gdc_work). VECTW keeps 11 bytes, MASK 2 (io/gdc_cmd.tbl rows 0x4c, 0x4a);
  // WRITE data bytes go to GDC_CODE (`item->ptr = GDC_CODE; item->rcv = 2/1/0`, io/gdc.c gdc_work).
  localparam [2:0] RCV_NONE = 3'd0, RCV_CSRW = 3'd1, RCV_CSRFORM = 3'd2,
                   RCV_VECTW = 3'd3, RCV_CODE = 3'd4, RCV_MASK = 3'd5,
                   RCV_PITCH = 3'd6;
  reg [7:0] gdc2_pitch;
  reg [7:0] gdc2_dpitch;   // the draw's pitch
  reg [3:0] gdc2_recv_left;
  reg [2:0] gdc2_recv_tgt;
  reg [3:0] gdc2_recv_ptr;
  // Slave read-back queue: loaded by gdc_cmd.tbl's indatas rows (0xE0 = 5 bytes, 0xC0 = 3), replaced by any new command (io/gdc.c:327).
  reg [7:0] gdc2_snd[0:4];
  reg [2:0] gdc2_snd_cnt;
  reg [2:0] gdc2_snd_ptr;
  reg [7:0] gdc2_snd_q;

  // WRITE family: command bytes 0x20..0x3F (NP2kai gdc_work `(data & 0x60) == 0x20`); data bytes go to GDC_CODE, the command to GDC_WRITE.
  reg [7:0] gdc2_wcmd;
  reg [7:0] gdc2_code[0:1];
  reg [7:0] gdc2_vect[0:10];
  reg [7:0] gdc2_mask[0:1];
  reg [3:0]  draw_drops;

  // Plane = CSRW bits 15:14 via NP2kai gdcplaneseg[] = {VRAM_E, VRAM_B, VRAM_R, VRAM_G} (io/gdc_sub.c): GDC plane n -> lane n-1 mod 4.
  localparam [2:0] D_IDLE = 3'd0, D_RD = 3'd1, D_RDW = 3'd2,
                   D_WR = 3'd3, D_NEXT = 3'd4;
  reg [2:0]  d_state;
  reg [16:0] d_left;      // units still to paint: VECTW[1..2] + 1, NP2kai's leng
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
  reg  [7:0] pend_vect1, pend_vect2;
  reg        pend_egc, pend_page;
  reg        pend_valid;

  // The uPD7220 bit order: bit 0 of a word is the leftmost pixel, so a CPU read reverses each byte's bits
  // (docs/probes/gdc-conformance/xe10-2.5MHz/GDCCURS.CSV `MASK_0001 ... mask-gdc=0001 expected-cpu=0080`).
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

  // NP2kai gdcsub_write case 0x02 is old & (data & mask); the Xe10 W_2 rows refute it.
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

  // Trigger: the last data byte of an executing WRITE command (NP2kai gdc_work).
  wire draw_fire_w = io_wr && (io_addr == 8'hA0) && !gdc2_sync_pend &&
                     (gdc2_recv_tgt == RCV_CODE) && (gdc2_recv_left == 4'd1) &&
                     ((gdc2_wcmd & 8'hE4) == 8'h20);

  // Width decode: NP2kai gdcsub_write `gdc.s.cmd & 0x18`; WG is CSRW byte 3 bit 3 (CURD byte 3 reads F8 / F0, GDCCURS, GDCWG; ITF writes 0x08, BANK4@0xFA73D).
  wire [15:0] pend_data_w = (pend_wctl[3:2] == 2'b00) ? {pend_code1, pend_code0} :
                            (pend_wctl[3:2] == 2'b11) ? {pend_code0, 8'h00} :
                            {8'h00, pend_code0};
  // The Xe10's byte WDAT (mirrored): the whole MASK, and bit 0 of the data word without WG.
  wire [15:0] pend_mask_w = {pend_mask1, pend_mask0};
  // Kit 15's CLEAR WDAT through the GRCG writes no bit (mirrored).
  wire        pend_grcg_clr_w = (pend_wctl[1:0] == 2'd2) && grcg_cg_gate && !pend_egc;
  wire [15:0] pend_raw_col_w  = pend_wg ? pend_data_w : {16{pend_data_w[0]}};
  wire [15:0] pend_col_w      = pend_grcg_clr_w ? 16'h0000 : pend_raw_col_w;
  wire [15:0] pend_msk_w = pend_mask_w;
  wire        pend_plain_w = !pend_egc && !grcg_cg_gate;
  wire        pend_need_rd_w = pend_plain_w &&
                               !((pend_wctl[1:0] == 2'd00) && (pend_msk_w == 16'hFFFF));
  wire  [3:0] pend_be_w = pend_csrw0[0] ? 4'b1100 : 4'b0011;
  wire [31:0] pend_din_w = pend_csrw0[0] ? {rev16(pend_col_w & pend_msk_w), 16'h0000}
                                         : {16'h0000, rev16(pend_col_w & pend_msk_w)};

  wire d_plain_w = !d_route_egc && !grcg_cg_gate;
  wire d_need_rd_w = d_plain_w && !((d_rop == 2'd00) && (d_mask == 16'hFFFF));
  wire        d_grcg_clr_w = (d_rop == 2'd2) && grcg_cg_gate && !d_route_egc;
  wire [15:0] d_col_w = d_grcg_clr_w ? 16'h0000 : d_color;
  wire [3:0]  d_be_w = d_waddr[0] ? 4'b1100 : 4'b0011;
  wire [31:0] d_din_w = d_waddr[0] ? {rev16(d_col_w & d_mask), 16'h0000}
                                   : {16'h0000, rev16(d_col_w & d_mask)};
  wire [15:0] d_rd_i = rev16(d_waddr[0] ? mem_rdata[31:16] : mem_rdata[15:0]);
  wire [15:0] d_res_i = gdc_rop16(d_rop, d_rd_i, d_col_w, d_mask);
  wire [31:0] d_din_merge_w = d_waddr[0] ? {rev16(d_res_i), 16'h0000}
                                         : {16'h0000, rev16(d_res_i)};
  wire d_load_w = pend_valid && (d_state == D_IDLE);

  // 40 is the chip's reset value (NP2kai io/gdc.c:1107). Step per line follows SCROLL "im" (bit 14), per partition:
  // NP2kai vram/makegrph.c:146-148 `if (!(remain & (1 << 14))) pitch <<= 1; pitch &= 0xfe;`; MAME upd7220.cpp:611 / pc9821.cpp:103-106 agree.
  // Partition fields from para[GDC_SCROLL + 4k ..] (NP2kai vram/makegrph.c grphput_*).
  wire [15:0] g_start_w [0:3];
  wire [9:0]  g_lines_w [0:3];
  wire [3:0]  g_im_w;
  genvar gp;
  generate for (gp = 0; gp < 4; gp = gp + 1) begin : g_part
    assign g_start_w[gp] = {gdc2_scr[4*gp+1][6:0], gdc2_scr[4*gp], 1'b0};
    assign g_lines_w[gp] = {gdc2_scr[4*gp+3][5:0], gdc2_scr[4*gp+2][7:4]};
    assign g_im_w[gp]    = gdc2_scr[4*gp+3][6];
  end endgenerate

  // The Xe10's WDAT-STEP rows (INFO class, observed pixels) refute NP2kai gdcsub_write's linear `adrs + 2`.
  wire        adv_xp_w = (d_ope == 3'd1) || (d_ope == 3'd2) || (d_ope == 3'd3);
  wire        adv_xm_w = (d_ope == 3'd5) || (d_ope == 3'd6) || (d_ope == 3'd7);
  wire        adv_yp_w = (d_ope == 3'd0) || (d_ope == 3'd1) || (d_ope == 3'd7);
  wire        adv_ym_w = (d_ope == 3'd3) || (d_ope == 3'd4) || (d_ope == 3'd5);
  // +x shifts the mask one dot, wrapping into the neighbouring word (NP2kai `(adrs + 2) & 0x7ffe`).
  wire        adv_wrap_p_w = adv_xp_w && d_mask[15];
  wire        adv_wrap_m_w = adv_xm_w && d_mask[0];
  wire [15:0] adv_mask_w = adv_xp_w ? {d_mask[14:0], d_mask[15]} :
                           adv_xm_w ? {d_mask[0], d_mask[15:1]} :
                           d_mask;
  // The y step is PITCH, halved by DGD, at either GDC clock (mirrored).
  wire [15:0] adv_pitch_w = {8'd0, d_gd ? {1'b0, gdc2_dpitch[7:1]} : gdc2_dpitch};
  wire [19:0] adv_waddr_w = (adv_yp_w ? d_waddr + {4'd0, adv_pitch_w} :
                             adv_ym_w ? d_waddr - {4'd0, adv_pitch_w} : d_waddr) +
                            (adv_wrap_p_w ? 20'd1 :
                             adv_wrap_m_w ? (20'd0 - 20'd1) : 20'd0);
  reg  d_csrw_touch, d_mask_touch;
  wire wb_csrw_w = io_wr && (io_addr == 8'hA0) && !gdc2_sync_pend &&
                   (gdc2_recv_tgt == RCV_CSRW) && (gdc2_recv_left != 4'd0);
  wire wb_mask_w = io_wr && (io_addr == 8'hA0) && !gdc2_sync_pend && (gdc2_recv_left != 4'd0) &&
                   ((gdc2_recv_tgt == RCV_MASK) ||
                    ((gdc2_recv_tgt == RCV_CSRW) && (gdc2_recv_ptr[1:0] == 2'd2)));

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
      gdc2_dpitch <= 8'd40;
      gdc2_recv_ptr <= 4'd0;
      gdc2_snd_cnt <= 3'd0;
      gdc2_snd_ptr <= 3'd0;
      gdc2_snd_q   <= 8'hFF;
      gdc2_sync_pend <= 1'b0;
      gdc2_sync_cnt  <= 3'd0;
      gdc2_sal       <= 10'h190;
      gdc2_svbp      <= 6'd25;
      gdc2_wcmd <= 8'h00;
      for (i = 0; i < 16; i = i + 1) gdc2_scr[i] <= 8'h00;
      for (i = 0; i < 3; i = i + 1) gdc2_csrw[i] <= 8'h00;
      gdc2_wg <= 1'b0;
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
      pend_vect2 <= 8'h00;
      pend_egc <= 1'b0;
      pend_page <= 1'b0;
      draw_drops <= 4'd0;
      d_csrw_touch <= 1'b0;
      d_mask_touch <= 1'b0;
      d_state <= D_IDLE;
      d_left <= 17'd0;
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
    end else begin
      // Read-back pop: NP2kai gdc_ia2, io/gdc.c:813-820 (0xff when empty).
      if (io_rd && (io_addr == 8'hA2)) begin
        if (gdc2_snd_cnt != 3'd0) begin
          gdc2_snd_q   <= gdc2_snd[gdc2_snd_ptr];
          gdc2_snd_ptr <= gdc2_snd_ptr + 3'd1;
          gdc2_snd_cnt <= gdc2_snd_cnt - 3'd1;
        end else gdc2_snd_q <= 8'hFF;
      end
    if (io_wr && (io_addr == 8'hA2)) begin
      // The scanout reads the block every line (NP2kai vram/makegrph.c:145-148), so bytes take effect on arrival.
      gdc2_snd_ptr <= 3'd0;
      case (io_din)
        8'hE0: begin
          gdc2_snd[0] <= gdc2_csrw[0];
          gdc2_snd[1] <= gdc2_csrw[1];
          gdc2_snd[2] <= {4'hF, gdc2_csrw[2][3], gdc2_csrw[2][2:0]};
          gdc2_snd[3] <= gdc2_mask[0];
          gdc2_snd[4] <= gdc2_mask[1];
          gdc2_snd_cnt <= 3'd5;
        end
        8'hC0: begin
          gdc2_snd[0] <= 8'h00;
          gdc2_snd[1] <= 8'h00;   // para[30] (io/gdc.c:1160)
          gdc2_snd[2] <= 8'hF0;   // docs/probes/XUNI-XE10-GDCM.TXT:26-40
          gdc2_snd_cnt <= 3'd3;
        end
        default: gdc2_snd_cnt <= 3'd0;
      endcase
      // Every command byte ends an unfinished SYNC block (NP2kai gdc_work reloads ptr/rcv, io/gdc.c).
      gdc2_sync_pend <= (io_din == 8'h0F) || (io_din == 8'h0E) ||
                        (io_din == 8'h00) || (io_din == 8'h01) || (io_din == 8'h09);
      gdc2_sync_cnt  <= 3'd0;
      if (io_din[7:4] == 4'h7) begin
        gdc2_ptr  <= io_din[3:0];
        gdc2_left <= 5'd16 - {1'b0, io_din[3:0]};
        gdc2_recv_left <= 4'd0;
      end else begin
        // Same bytes as the text GDC's 0x62 (NP2kai io/gdc_cmd.h CMD_START = 0x0d, CMD_STOP = 0x0c, CMD_SYNC_ON = 0x0f, CMD_SYNC_OFF = 0x0e).
        if (io_din == 8'h0D || io_din == 8'h6B) begin
          gdc2_grph_start <= 1'b1;
        end else if (io_din == 8'h0C || io_din == 8'h05) begin
          gdc2_grph_start <= 1'b0;
        end else if (io_din == 8'h0F || io_din == 8'h0E) begin
          gdc2_grph_start <= io_din[0];
        end
        // RESET of an idle engine, mirrored from the shipped module.
        if (io_din == 8'h00 || io_din == 8'h01 || io_din == 8'h09) begin
          if (io_din != 8'h09) gdc2_grph_start <= 1'b0;
        end
        // A command byte discards a pending parameter count (NP2kai gdc_work). CSRFORM's first byte is the line step (BANK6@0x787e-0x788c).
        if (io_din == 8'h49) begin
          gdc2_recv_tgt  <= RCV_CSRW;
          gdc2_recv_left <= 4'd3;
          gdc2_recv_ptr  <= 4'd0;
        end else if (io_din == 8'h4B) begin
          gdc2_recv_tgt  <= RCV_CSRFORM;
          gdc2_recv_left <= 4'd3;
          gdc2_recv_ptr  <= 4'd0;
        end else if (io_din == 8'h4C) begin
          // Bytes 2-3 are the unit count: NP2kai gdcsub_write `leng = LOADINTELWORD(gdc.s.para + GDC_VECTW + 1) + 1`.
          gdc2_recv_tgt  <= RCV_VECTW;
          gdc2_recv_left <= 4'd11;
          gdc2_recv_ptr  <= 4'd0;
        end else if (io_din == 8'h47) begin
          gdc2_recv_tgt  <= RCV_PITCH;
          gdc2_recv_left <= 4'd1;
          gdc2_recv_ptr  <= 4'd0;
        end else if (io_din == 8'h4A) begin
          // io/gdc_cmd.tbl row 0x4a, NP2kai gdcsub_write GDC_MASK.
          gdc2_recv_tgt  <= RCV_MASK;
          gdc2_recv_left <= 4'd2;
          gdc2_recv_ptr  <= 4'd0;
        end else if ((io_din & 8'h60) == 8'h20) begin
          // NP2kai gdc_work `(data & 0x60) == 0x20` arm: width 8'h08 takes no data byte (rcv = 0, never reaches gdcsub_write), 8'h00 two, byte widths one.
          gdc2_wcmd      <= io_din;
          gdc2_recv_tgt  <= RCV_CODE;
          gdc2_recv_ptr  <= 4'd0;
          case (io_din & 8'h18)
            8'h00:   gdc2_recv_left <= 4'd2;
            8'h08:   gdc2_recv_left <= 4'd0;
            default: gdc2_recv_left <= 4'd1;
          endcase
        end else gdc2_recv_left <= 4'd0;
        gdc2_left <= 5'd0;
      end
    end else if (io_wr && (io_addr == 8'hA0)) begin
      if (gdc2_sync_pend) begin
        if (gdc2_sync_cnt == 3'd1) gdc2_dpitch <= io_din;   // mirrored: RESET's and SYNC's C/R byte loads the draw pitch
        if (gdc2_sync_cnt == 3'd6) gdc2_sal[7:0] <= io_din;
        if (gdc2_sync_cnt == 3'd7) begin
          gdc2_sal[9:8] <= io_din[1:0];
          gdc2_svbp     <= io_din[7:2];
          gdc2_sync_pend <= 1'b0;
          gdc2_sync_cnt  <= 3'd0;
        end else gdc2_sync_cnt <= gdc2_sync_cnt + 3'd1;
      end else if (gdc2_recv_left != 4'd0) begin
        case (gdc2_recv_tgt)
          RCV_CSRW: begin
            gdc2_csrw[gdc2_recv_ptr[1:0]] <= io_din;
            if (gdc2_recv_ptr[1:0] == 2'd2) begin
              gdc2_wg <= io_din[3];
              // Kit 15: with WG set the mask is 0001 (mirrored).
              gdc2_mask[0] <= io_din[3] ? 8'h01 : (io_din[7] == 1'b0) ? (8'h01 << io_din[6:4]) : 8'h00;
              gdc2_mask[1] <= (io_din[7] == 1'b1) && !io_din[3] ? (8'h01 << io_din[6:4]) : 8'h00;
            end
          end
          RCV_CSRFORM: if (gdc2_recv_ptr == 4'd0)
                         gdc2_lr <= io_din[4:0];   // CSRFORM[4:0] = lr-1 (NP2kai vram/makegrph.c:362)
          RCV_VECTW:   gdc2_vect[gdc2_recv_ptr[3:0]] <= io_din;
          RCV_CODE:    gdc2_code[gdc2_recv_ptr[0]] <= io_din;
          RCV_MASK:    gdc2_mask[gdc2_recv_ptr[0]] <= io_din;
          RCV_PITCH:   begin gdc2_pitch <= io_din; gdc2_dpitch <= io_din; end
          default: ;
        endcase
        if (draw_fire_w) begin
          gdc2_recv_ptr  <= 4'd0;
          gdc2_recv_left <= ((gdc2_wcmd & 8'h18) == 8'h00) ? 4'd2 : 4'd1;
        end else begin
          gdc2_recv_ptr  <= gdc2_recv_ptr + 4'd1;
          gdc2_recv_left <= gdc2_recv_left - 4'd1;
        end
      end else if (gdc2_left != 5'd0) begin
        gdc2_scr[gdc2_ptr] <= io_din;
        gdc2_ptr  <= gdc2_ptr + 4'd1;
        gdc2_left <= gdc2_left - 5'd1;
      end
    end

    if (draw_fire_w && (!pend_valid || d_load_w)) begin
      pend_wctl  <= {gdc2_wcmd[4:3], gdc2_wcmd[1:0]};
      pend_wg    <= gdc2_wg;
      pend_code0 <= (gdc2_recv_ptr[0] == 1'b0) ? io_din : gdc2_code[0];
      pend_code1 <= (gdc2_recv_ptr[0] == 1'b0) ? gdc2_code[1] : io_din;
      pend_csrw0 <= gdc2_csrw[0];
      pend_csrw1 <= gdc2_csrw[1];
      pend_csrw2 <= gdc2_csrw[2][3:0];
      pend_mask0 <= gdc2_mask[0];
      pend_mask1 <= gdc2_mask[1];
      pend_dir   <= gdc2_vect[0][2:0];
      pend_vect1 <= gdc2_vect[1];
      pend_vect2 <= gdc2_vect[2];
      // Once-per-draw dispatch: NP2kai gdcpset_prepare, io/gdc_pset.c:117-137.
      pend_egc   <= egc_mem_gate;
      pend_page  <= access_page;
      pend_valid <= 1'b1;
    end else if (d_load_w) begin
      pend_valid <= 1'b0;
    end else if (draw_fire_w) begin
      draw_drops <= draw_drops + 4'd1;
    end
    d_csrw_touch <= wb_csrw_w || (d_csrw_touch && !d_load_w);
    d_mask_touch <= wb_mask_w || (d_mask_touch && !d_load_w);

    case (d_state)
      D_IDLE: if (d_load_w) begin
        d_rop        <= pend_wctl[1:0];
        d_ope        <= pend_dir;
        d_color      <= pend_raw_col_w;
        d_mask       <= pend_msk_w;
        d_waddr      <= {pend_csrw2, pend_csrw1, pend_csrw0};
        d_gd         <= pend_vect2[6];
        d_route_egc  <= pend_egc;
        d_left       <= {3'd0, pend_vect2[5:0], pend_vect1} + 17'd1;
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
      D_WR: if (mem_ready) begin
        mem_valid <= 1'b0;
        if (d_left == 17'd1) begin
          d_state <= D_IDLE;
          if (!d_csrw_touch && !wb_csrw_w) begin
            gdc2_csrw[0] <= adv_waddr_w[7:0];
            gdc2_csrw[1] <= adv_waddr_w[15:8];
            gdc2_csrw[2][3:0] <= adv_waddr_w[19:16];
          end
          if (!d_mask_touch && !wb_mask_w) begin
            gdc2_mask[0] <= adv_mask_w[7:0];
            gdc2_mask[1] <= adv_mask_w[15:8];
          end
        end else begin
          d_left  <= d_left - 17'd1;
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
      default: d_state <= D_IDLE;
    endcase
    end
  end

  // NP2kai partition walk (vram/makegrph.c makegrph + grphput_*); a zero length never expires (32-bit `remain--` wraps).
  localparam [9:0] SCANOUT_LINE_LATENCY = 10'd2;
  wire [9:0] v_oline_next = vline + SCANOUT_LINE_LATENCY;
  wire        v_wrap     = (v_oline_next >= vtotal);
  reg         v_wrap_d;
  wire        w_start    = v_wrap && !v_wrap_d;
  wire        snap_now   = (w_start && cfg_pending) || (pixel_ce && cfg_snap);
  wire [9:0]  v_oline    = v_wrap ? {9'd0, (v_oline_next != vtotal)} : v_oline_next;

  // Slave SYNC vertical window: NP2kai vram/dispsync.c dispsync_renewalvertical.
  reg  [5:0]  v_gvbp;
  reg  [10:0] v_gymax;
  wire [5:0]  n_gvbp  = (gdc2_svbp > m_vbp) ? gdc2_svbp - m_vbp : 6'd0;
  wire [9:0]  n_al_m1 = gdc2_sal - 10'd1;
  always @(posedge clk_sys) begin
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
  reg [7:0]  v_pstride;
  reg [7:0]  v_gpitch;
  reg [4:0]  v_lr2;
                            // makegrph.c:362 `mg.lr = (gdc.s.para[GDC_CSRFORM] & 0x1f) + 1`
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
  wire        w_lag    = (vline[0] != w_ph) || ((vline == 10'd0) && w_nz);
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

  // 0xA0 bit 0 is read-back data available (NP2kai gdc_ia0, io/gdc.c:764-765); the dead bit 0 in docs/probes/GDC.TXT's
  // histogram does not refute it: probe2.s:1684-1730 `sec_gdc:` never arms a slave read-back.
  wire [7:0] gdc2_status = {1'b0, stat_blank, stat_vsync, 1'b0,
                            (d_state != D_IDLE) || pend_valid,
                            (gdc2_snd_cnt == 3'd0), 1'b0,
                            (gdc2_snd_cnt != 3'd0)};
  assign io_dout = (io_addr == 8'hA0) ? gdc2_status :
                   (io_addr == 8'hA2) ? gdc2_snd_q  : 8'hFF;

endmodule

`default_nettype wire
