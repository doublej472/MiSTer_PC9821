// 480i for a 15 kHz monitor from the 24 kHz 640x400 raster, one field per PC-98 frame. Timing, buffer and standards:
// docs/dev/video-clock.md#the-15-khz-interlaced-output. The field whose VSYNC starts mid-line (`field` high) carries
// lines 2k and is the upper one; sys/video_cleaner.sv's `interlace & f1` keeps that VSYNC mid-line. In a progressive
// frame every field is a whole-line frame of lines 2k and `field` stays low. `prog` asks for progressive frames;
// `prog_out` is the setting in use, which changes only at a frame's first DE (docs/dev/video-clock.md).
`timescale 1ns / 1ps

module pc9821_interlacer #(
    parameter bit    POOL = 1'b0
) (
    input            clk,
    input            ce,
    input      [3:0] r_in,
    input      [3:0] g_in,
    input      [3:0] b_in,
    input            vs_in,
    input            de_in,
    input            prog,
    input      [1:0] deflicker,
    input      [3:0] h_off,
    input      [3:0] v_off,
    output           prog_out,
    output           ce_out,
    output     [7:0] r_out,
    output     [7:0] g_out,
    output     [7:0] b_out,
    output           hs_out,
    output           vs_out,
    output           de_out,
    output           field,
    // POOL: ring banks 0..5 also hold the line doubler's two slots; pool_own is high while the interlacer has them.
    input            pool_own,
    input            pool_we,
    input     [10:0] pool_waddr,
    input     [26:0] pool_wdata,
    input     [10:0] pool_raddr,
    output    [26:0] pool_q
);

  import pc9821_vclk_pkg::*;

  localparam integer PIC_W  = 640;
  localparam integer NLINES = 43;
  localparam integer DEPTH  = NLINES * PIC_W;
  localparam integer AW     = $clog2(DEPTH);

  localparam [9:0] LINE_LAST = 10'd784;
  localparam [9:0] L277_LAST = 10'd786;
  localparam [9:0] L555_LAST = 10'd787;
  localparam [9:0] LN_LAST   = 10'd556;
  localparam [9:0] F1_LN     = 10'd278;
  localparam [9:0] F1_PX     = 10'd393;
  localparam [9:0] VS_LINES  = 10'd3;
  localparam [9:0] DE_LN0    = IL_DE_LN0;
  localparam [9:0] PIC_LN0   = IL_PIC_LN0;
  localparam [9:0] PIC_LINES = IL_PIC_LINES;
  localparam [9:0] DE_LINES  = 10'd240;
  localparam [9:0] HS_PX     = 10'd58;
  localparam [9:0] ACT_PX0   = 10'd118;
  localparam [9:0] EV0_LN = 10'd262, EV0_PX = 10'd769;
  localparam [9:0] EV1_LN = 10'd541, EV1_PX = 10'd377;
  localparam [1:0] EV_PH  = 2'd1;
  // Progressive: 279 lines, all 240 DE lines of 784 pixels (15 734.09 Hz, 227.503 NTSC subcarrier cycles/line) and
  // 39 vertical-blank lines (33 of 781, 6 of 782 at lines 273..278), one PC-98 frame (874 500 clocks) exactly. A
  // frame's first DE sets the same line and pixel as in field 0.
  localparam [9:0] PL_LAST  = 10'd783;
  localparam [9:0] PVB_LAST = 10'd780;
  localparam [9:0] PVB2_LN  = 10'd273;
  localparam [9:0] PN_LAST  = 10'd278;
  localparam [9:0] EVP_LN   = EV0_LN;
  localparam [9:0] EVP_PX   = EV0_PX;

  function automatic [AW-1:0] inc(input [AW-1:0] a);
    inc = (a == AW'(DEPTH - 1)) ? '0 : a + 1'd1;
  endfunction

  /* verilator lint_off PROCASSINIT */
  reg  [9:0]    ln = '0, lp = '0;
  reg  [1:0]    ph = '0;
  reg           de_q = 1'b0, armed = 1'b0, wpar = 1'b0, ypar = 1'b0;
  reg  [AW-1:0] waddr = '0, raddr = '0;
  reg  [9:0]    wx = '0;
  reg  [1:0]    wy = '0, df_q = 2'd0;
  reg  [3:0]    ho_q = 4'd0, vo_q = 4'd0;
  reg           o_ce = 1'b0, o_hs = 1'b1, o_vs = 1'b1, o_de = 1'b0, o_pic = 1'b0, o_f = 1'b0;
  reg           ev_own = 1'b0, pic_go = 1'b0, pq = 1'b0;
  /* verilator lint_on PROCASSINIT */

  // H-offset: 2-px steps in [-12, +16] px around ACT_PX0 = 118 (HBP >= 48 px clear of NTSC colourburst, HFP >= 10 px).
  // Codes 0..8 -> +0..+16 px; codes 9..14 -> -12..-2 px (-2 * ~ho_q); code 15 -> 0 px.
  wire [9:0] act_px0 = (ho_q <= 4'd8) ? (ACT_PX0 + {5'd0, ho_q, 1'b0})
                                      : (ACT_PX0 - {5'd0, ~ho_q, 1'b0});
  wire [9:0] act_px1 = act_px0 + 10'(PIC_W);

  // V-offset: 4-bit two's complement [-8, +7] field lines; positive shifts VSYNC earlier (picture moves down on CRT).
  wire [9:0] n_tot  = pq ? (PN_LAST + 10'd1) : (LN_LAST + 10'd1);
  wire [3:0] vo_neg = 4'd0 - vo_q;
  wire [9:0] ln_fwd = ln + {7'd0, vo_q[2:0]};
  wire [9:0] ln_vs  = vo_q[3] ? ((ln < {6'd0, vo_neg}) ? (ln + n_tot - {6'd0, vo_neg}) : (ln - {6'd0, vo_neg}))
                              : ((ln_fwd >= n_tot)     ? (ln_fwd - n_tot)               : ln_fwd);
  wire f_vs       = !pq && ((ln_vs > F1_LN) || (ln_vs == F1_LN && lp >= F1_PX));
  wire vs_out_now = f_vs ? (ln_vs < F1_LN + VS_LINES || (ln_vs == F1_LN + VS_LINES && lp < F1_PX)) : (ln_vs < VS_LINES);

  wire f_now  = !pq && ((ln > F1_LN) || (ln == F1_LN && lp >= F1_PX));
  wire de_ln;
  wire [9:0] last_px = pq ? (de_ln ? PL_LAST : (ln >= PVB2_LN) ? PVB_LAST + 10'd1 : PVB_LAST) :
                       (ln == F1_LN - 10'd1) ? L277_LAST : (ln == 10'd555) ? L555_LAST : LINE_LAST;
  wire px_end   = (ph == 2'd3);
  wire line_end = px_end && (lp == last_px);

  wire [9:0] fl     = f_now ? ln - F1_LN : ln;
  wire vs_now  = f_now ? (ln < F1_LN + VS_LINES || (ln == F1_LN + VS_LINES && lp < F1_PX)) : (ln < VS_LINES);
  wire hact    = (lp >= act_px0) && (lp < act_px1);
  assign de_ln = fl >= DE_LN0 && fl < DE_LN0 + DE_LINES;
  wire de_now  = de_ln && hact;
  wire pic_ln  = fl >= PIC_LN0 && fl < PIC_LN0 + PIC_LINES;
  wire pic_now = pic_ln && hact;

  wire de_rise = ce & de_in & ~de_q;
  wire ev      = de_rise & armed;
  wire pq_n    = ev ? prog & (pq | ~f_vs) : pq;
  wire wpar_n  = ev ? f_vs : wpar;
  wire ypar_n  = ev ? 1'b0 : de_rise ? ~ypar : ypar;
  wire we      = ce & de_in & (ypar_n == wpar_n);
  wire [AW-1:0] wa = ev ? '0 : waddr;

  wire [9:0] wx_now   = de_rise ? 10'd0 : wx;
  wire [1:0] wy_now   = ev ? 2'd0 : de_rise ? ((wy == 2'd2) ? 2'd2 : wy + 2'd1) : wy;
  wire [9:0] lb_raddr = (ce & de_in) ? ((wx_now == 10'(PIC_W - 1)) ? 10'd0 : wx_now + 10'd1) :
                        de_in ? wx : 10'd0;

  (* ramstyle = "M10K, no_rw_check" *) reg [11:0] lb1 [0:PIC_W-1];
  (* ramstyle = "M10K, no_rw_check" *) reg [11:0] lb2 [0:PIC_W-1];
  reg [11:0] lb1_q, lb2_q;
  always @(posedge clk) begin
    if (ce & de_in) begin
      lb1[wx_now] <= {r_in, g_in, b_in};
      lb2[wx_now] <= lb1_q;
    end
    lb1_q <= lb1[lb_raddr];
    lb2_q <= lb2[lb_raddr];
  end

  function automatic [3:0] df_ch(input [3:0] p2, input [3:0] p1, input [3:0] c, input [1:0] m);
    case (m)
      2'd1:    df_ch = 4'(({1'b0, p1} + {1'b0, c} + 5'd1) >> 1);
      2'd2:    df_ch = 4'(({2'b0, p2} + {1'b0, p1, 1'b0} + {2'b0, c} + 6'd2) >> 2);
      default: df_ch = c;
    endcase
  endfunction
  wire [11:0] cur_rgb = {r_in, g_in, b_in};
  wire [11:0] p1_rgb  = (wy_now == 2'd0) ? cur_rgb : lb1_q;
  wire [11:0] p2_rgb  = (wy_now == 2'd0) ? cur_rgb : (wy_now == 2'd1) ? lb1_q : lb2_q;
  wire [1:0]  eff_df  = pq_n ? 2'd0 : (ev ? deflicker : df_q);
  wire [3:0]  w_r     = df_ch(p2_rgb[11:8], p1_rgb[11:8], r_in, eff_df);
  wire [3:0]  w_g     = df_ch(p2_rgb[7:4],  p1_rgb[7:4],  g_in, eff_df);
  wire [3:0]  w_b     = df_ch(p2_rgb[3:0],  p1_rgb[3:0],  b_in, eff_df);

  always @(posedge clk) begin
    if (ce) begin
      de_q <= de_in;
      wx   <= de_in ? ((wx_now == 10'(PIC_W - 1)) ? 10'd0 : wx_now + 10'd1) : 10'd0;
    end
    wy    <= wy_now;
    if (ev) begin
      df_q <= deflicker;
      ho_q <= h_off;
      vo_q <= v_off;
    end
    armed <= (armed & ~ev) | (ce & ~vs_in);
    wpar  <= wpar_n;
    ypar  <= ypar_n;
    waddr <= we ? inc(wa) : wa;
    ev_own <= POOL & pool_own & (ev_own | ev);
    pic_go <= POOL & pool_own & (pic_go | (ev_own & (ph == 2'd0) & vs_now));
    pq    <= pq_n;
    if (ev) begin
      ln <= pq_n ? EVP_LN : f_vs ? EV1_LN : EV0_LN;
      lp <= pq_n ? EVP_PX : f_vs ? EV1_PX : EV0_PX;
      ph <= EV_PH;
    end else begin
      ph <= ph + 1'd1;
      if (px_end) lp <= line_end ? 10'd0 : lp + 1'd1;
      if (line_end) ln <= (ln == LN_LAST || (pq && ln == PN_LAST)) ? 10'd0 : ln + 1'd1;
    end
  end

  (* ramstyle = "M10K, no_rw_check", max_depth = 4096 *) reg [1:0] mem_lo [0:DEPTH-1];
  reg [1:0] q_lo;
  always @(posedge clk) begin
    if (we) mem_lo[wa] <= w_b[1:0];
    if (ph == 2'd0) q_lo <= mem_lo[raddr];
  end

  wire [9:0] q_hi;
  wire       pic_ok;
  generate if (POOL) begin : g_pool
    localparam integer NB = 6;
    localparam [AW-1:0] UP0 = AW'(NB * 1024);
    (* ramstyle = "M10K, no_rw_check", max_depth = 2048 *) reg [9:0] mem_up [0:DEPTH-NB*1024-1];
    reg [9:0] q_up;
    always @(posedge clk) begin
      if (we && wa >= UP0) mem_up[wa - UP0] <= {w_r, w_g, w_b[3:2]};
      if (ph == 2'd0) q_up <= mem_up[raddr - UP0];
    end
    wire [9:0] bq [0:NB-1];
    genvar k;
    for (k = 0; k < NB; k = k + 1) begin : g_bank
      wire       bwe = pool_own ? (we && wa[AW-1:10] == (AW-10)'(k)) : (pool_we && pool_waddr[10] == 1'(k % 2));
      wire [9:0] bwa = pool_own ? wa[9:0] : pool_waddr[9:0];
      wire [9:0] bwd = pool_own ? {w_r, w_g, w_b[3:2]} : 10'(pool_wdata >> (10 * (k / 2)));
      wire [9:0] bra = pool_own ? raddr[9:0] : pool_raddr[9:0];
      pc9821_interlacer_bank bank (
          .clk(clk), .we(bwe), .waddr(bwa), .wdata(bwd), .re(!pool_own || ph == 2'd0), .raddr(bra), .q(bq[k])
      );
    end
    reg [AW-11:0] rsel;
    reg           dsel;
    always @(posedge clk) begin
      if (ph == 2'd0) rsel <= raddr[AW-1:10];
      dsel <= pool_raddr[10];
    end
    assign q_hi   = (rsel < (AW-10)'(NB)) ? bq[rsel[2:0]] : q_up;
    assign pool_q = dsel ? {bq[5][6:0], bq[3], bq[1]} : {bq[4][6:0], bq[2], bq[0]};
    assign pic_ok = pic_go;
  end else begin : g_flat
    (* ramstyle = "M10K, no_rw_check", max_depth = 1024 *) reg [9:0] mem_hi [0:DEPTH-1];
    reg [9:0] mq;
    always @(posedge clk) begin
      if (we) mem_hi[wa] <= {w_r, w_g, w_b[3:2]};
      if (ph == 2'd0) mq <= mem_hi[raddr];
    end
    assign q_hi   = mq;
    assign pool_q = '0;
    assign pic_ok = 1'b1;
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_go = pic_go;
    /* verilator lint_on UNUSEDSIGNAL */
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_pool = pool_own ^ pool_we ^ (^pool_waddr) ^ (^pool_wdata) ^ (^pool_raddr);
    /* verilator lint_on UNUSEDSIGNAL */
  end endgenerate

  always @(posedge clk) begin
    o_ce <= (ph == 2'd0);
    if (ph == 2'd0) begin
      o_hs  <= ~(lp < HS_PX);
      o_vs  <= ~vs_out_now;
      o_de  <= de_now;
      o_pic <= pic_now & pic_ok;
      o_f   <= f_vs;
      raddr <= vs_now ? '0 : pic_now ? inc(raddr) : raddr;
    end
  end

  // As pc9821_video_mixer expands the palettes.
  wire [3:0] q_r = q_hi[9:6], q_g = q_hi[5:2], q_b = {q_hi[1:0], q_lo};
  assign r_out  = o_pic ? {q_r, q_r} : 8'd0;
  assign g_out  = o_pic ? {q_g, q_g} : 8'd0;
  assign b_out  = o_pic ? {q_b, q_b} : 8'd0;
  assign ce_out = o_ce;
  assign hs_out = o_hs;
  assign vs_out = o_vs;
  assign de_out = o_de;
  assign field  = o_f;
  assign prog_out = pq;

endmodule

// Its own module, because a memory declared in a generate loop loses its ramstyle in Quartus.
/* verilator lint_off DECLFILENAME */
module pc9821_interlacer_bank (
    input            clk,
    input            we,
    input      [9:0] waddr,
    input      [9:0] wdata,
    input            re,
    input      [9:0] raddr,
    output reg [9:0] q
);
  (* ramstyle = "M10K, no_rw_check" *) reg [9:0] m [0:1023];
  always @(posedge clk) begin
    if (we) m[waddr] <= wdata;
    if (re) q <= m[raddr];
  end
endmodule
/* verilator lint_on DECLFILENAME */
