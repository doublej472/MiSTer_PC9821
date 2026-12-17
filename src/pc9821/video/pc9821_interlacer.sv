// 480i for a 15 kHz monitor from the 24 kHz 640 x 400 raster, on CLK_VIDEO at VCE15_DEN/VCE15_NUM x the
// dot clock (pc9821_vclk_pkg): one field per PC-98 frame, 557 lines a frame, 4 clocks a pixel; the field
// whose VSYNC starts mid-line (`field` high) carries source lines 2k and sits half a line above the other,
// which carries 2k+1. Timing and buffer arithmetic: docs/dev/video-clock.md.
// sys/ascal.vhd puts the `i_fl` = 1 field on the upper line of each pair (`i_line<='0'`), and
// sys/video_cleaner.sv leaves VSYNC unaligned in that field (`interlace & f1`).
// HSYNC 4.7 us and the active line centred where the standard's sits (9.2 us after sync, 52.66 us
// long): SMPTE 170M. 3-line VSYNC and 15 lines of back porch above a 240-line field: CEA-861 720x480i.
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
	output           ce_out,
	output     [7:0] r_out,
	output     [7:0] g_out,
	output     [7:0] b_out,
	output           hs_out,
	output           vs_out,
	output           de_out,
	output           field,
	// POOL: ring banks 0..5 (1024 x 10 each) also hold the line doubler's two slots, column c of slot s
	// in bank 2c + s (pc9821_video_out); pool_own is high while the interlacer holds them.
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
localparam [9:0] ACT_PX1   = ACT_PX0 + 10'(PIC_W);
localparam [9:0] EV0_LN = 10'd262, EV0_PX = 10'd454;
localparam [9:0] EV1_LN = 10'd541, EV1_PX = 10'd62;
localparam [1:0] EV_PH  = 2'd1;

function automatic [AW-1:0] inc(input [AW-1:0] a);
	inc = (a == AW'(DEPTH - 1)) ? '0 : a + 1'd1;
endfunction

/* verilator lint_off PROCASSINIT */
reg  [9:0]    ln = '0, lp = '0;
reg  [1:0]    ph = '0;
reg           de_q = 1'b0, armed = 1'b0, wpar = 1'b0, ypar = 1'b0;
reg  [AW-1:0] waddr = '0, raddr = '0;
reg           o_ce = 1'b0, o_hs = 1'b1, o_vs = 1'b1, o_de = 1'b0, o_pic = 1'b0, o_f = 1'b0;
reg           ev_own = 1'b0, pic_go = 1'b0;
/* verilator lint_on PROCASSINIT */

wire f_now  = (ln > F1_LN) || (ln == F1_LN && lp >= F1_PX);
wire [9:0] last_px = (ln == F1_LN - 10'd1) ? L277_LAST : (ln == 10'd555) ? L555_LAST : LINE_LAST;
wire px_end   = (ph == 2'd3);
wire line_end = px_end && (lp == last_px);

wire [9:0] fl     = f_now ? ln - F1_LN : ln;
wire vs_now  = f_now ? (ln < F1_LN + VS_LINES || (ln == F1_LN + VS_LINES && lp < F1_PX)) : (ln < VS_LINES);
wire hact    = (lp >= ACT_PX0) && (lp < ACT_PX1);
wire de_now  = fl >= DE_LN0 && fl < DE_LN0 + DE_LINES && hact;
wire pic_now = fl >= PIC_LN0 && fl < PIC_LN0 + PIC_LINES && hact;

// docs/dev/video-clock.md#the-15-khz-interlaced-output
wire de_rise = ce & de_in & ~de_q;
wire ev      = de_rise & armed;
wire wpar_n  = ev ? f_now : wpar;
wire ypar_n  = ev ? 1'b0 : de_rise ? ~ypar : ypar;
wire we      = ce & de_in & (ypar_n == wpar_n);
wire [AW-1:0] wa = ev ? '0 : waddr;

always @(posedge clk) begin
	if (ce) de_q <= de_in;
	armed <= (armed & ~ev) | (ce & ~vs_in);
	wpar  <= wpar_n;
	ypar  <= ypar_n;
	waddr <= we ? inc(wa) : wa;
	ev_own <= POOL & pool_own & (ev_own | ev);
	pic_go <= POOL & pool_own & (pic_go | (ev_own & (ph == 2'd0) & vs_now));
	if (ev) begin
		ln <= f_now ? EV1_LN : EV0_LN;
		lp <= f_now ? EV1_PX : EV0_PX;
		ph <= EV_PH;
	end else begin
		ph <= ph + 1'd1;
		if (px_end) lp <= line_end ? 10'd0 : lp + 1'd1;
		if (line_end) ln <= (ln == LN_LAST) ? 10'd0 : ln + 1'd1;
	end
end

(* ramstyle = "M10K, no_rw_check", max_depth = 4096 *) reg [1:0] mem_lo [0:DEPTH-1];
reg [1:0] q_lo;
always @(posedge clk) begin
	if (we) mem_lo[wa] <= b_in[1:0];
	if (ph == 2'd0) q_lo <= mem_lo[raddr];
end

wire [9:0] q_hi;
wire       pic_ok;
generate if (POOL) begin : g_pool
	localparam integer NB = 6;
	localparam [AW-1:0] UP0 = AW'(NB * 1024);
	(* ramstyle = "M10K, no_rw_check", max_depth = 1024 *) reg [9:0] mem_up [0:DEPTH-NB*1024-1];
	reg [9:0] q_up;
	always @(posedge clk) begin
		if (we && wa >= UP0) mem_up[wa - UP0] <= {r_in, g_in, b_in[3:2]};
		if (ph == 2'd0) q_up <= mem_up[raddr - UP0];
	end
	wire [9:0] bq [0:NB-1];
	genvar k;
	for (k = 0; k < NB; k = k + 1) begin : g_bank
		wire       bwe = pool_own ? (we && wa[AW-1:10] == (AW-10)'(k)) : (pool_we && pool_waddr[10] == 1'(k % 2));
		wire [9:0] bwa = pool_own ? wa[9:0] : pool_waddr[9:0];
		wire [9:0] bwd = pool_own ? {r_in, g_in, b_in[3:2]} : 10'(pool_wdata >> (10 * (k / 2)));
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
		if (we) mem_hi[wa] <= {r_in, g_in, b_in[3:2]};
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
		o_vs  <= ~vs_now;
		o_de  <= de_now;
		o_pic <= pic_now & pic_ok;
		o_f   <= f_now;
		raddr <= vs_now ? '0 : pic_now ? inc(raddr) : raddr;
	end
end

// Nibble replication {n,n}: the 16- and 8-colour palettes' own expansion (pc9821_video_mixer).
wire [3:0] q_r = q_hi[9:6], q_g = q_hi[5:2], q_b = {q_hi[1:0], q_lo};
assign r_out  = o_pic ? {q_r, q_r} : 8'd0;
assign g_out  = o_pic ? {q_g, q_g} : 8'd0;
assign b_out  = o_pic ? {q_b, q_b} : 8'd0;
assign ce_out = o_ce;
assign hs_out = o_hs;
assign vs_out = o_vs;
assign de_out = o_de;
assign field  = o_f;

endmodule

// One ring bank as its own module, so Quartus keeps its ramstyle (a memory declared in a generate
// loop lost it in the map and was left to AUTO).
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
