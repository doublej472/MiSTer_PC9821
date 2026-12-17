// OSD "Aspect ratio" into video_freak's ARX/ARY. Option 0 is square dots, 640 : displayed lines:
// NEC display sheets support.nec-lavie.jp/support/product/data/spec/dsp/ d077 (表示面積 240*150 = 640:400),
// d059 (260*163 / 260*195 = 640:400 / 640:480), d087 (200/400 lines: 240*150).
// ARX/ARY are 12-bit multiply/divide factors, not reduced: sys/video_freak.sv:226-236 `mul_arg2  <= arx_i;`.
// Width is the constant 640: the Xe10 runs 512 active dots in a 720-dot line (docs/probes/KIT2-XE10-TXTMODE.TXT:36
// `FRAME 16 VSYNC ticks=000120F1 lines=01B8`), the sheets give the width of the 640-dot modes only.
// INT 18h AH=42h 200-line mode sets only CSRFORM repeat and MODE FF1 bit 4: NP2kai bios/bios18.c:685-686.
// video_freak samples ARX on every clock, outside any VS test: sys/video_freak.sv `arx <= ARX;`.
// de_q and vs_q advance only on ce, so a line whose pixels the scaler's enable all drops ends in no DE fall
// and is not counted, as video_freak counts it (sys/video_freak.sv:55 `if (CE_PIXEL) begin`,
// :66 `if (~VGA_DE_IN & old_de) begin`).

`timescale 1ns / 1ps

module pc9821_aspect (
	input             clk,
	input             ce,
	input             vs,
	input             de,
	input       [2:0] ar,
	output     [11:0] arx,
	output     [11:0] ary
);

localparam [11:0] DOTS = 12'd640;

/* verilator lint_off PROCASSINIT */
reg        de_q = 1'b0, vs_q = 1'b0;
reg [11:0] lcnt = '0;
reg [11:0] cand = '0;
reg [11:0] vlin = 12'd400;
reg [11:0] arx_r = 12'd640, ary_r = 12'd400;
/* verilator lint_on PROCASSINIT */

wire de_fall = ce & de_q & ~de;
wire vs_rise = ce & vs & ~vs_q;
wire [12:0] lines  = {1'b0, lcnt} + {12'd0, de_fall};
wire [11:0] rows   = lines[11:0];
wire        sane   = (rows != 12'd0) && (lines < 13'd4095);
wire [11:0] lcnt_n = vs_rise ? 12'd0 : (lcnt + {11'd0, (de_fall && lcnt != 12'hFFF)});
wire [11:0] vlin_n = (vs_rise && sane && rows == cand) ? rows : vlin;

always @(posedge clk) begin
	if (ce) begin
		de_q <= de;
		vs_q <= vs;
	end
	lcnt <= lcnt_n;
	if (vs_rise) cand <= rows;
	vlin <= vlin_n;
	arx_r <= (ar == 3'd0) ? DOTS : (ar == 3'd1) ? 12'd3 : (12'(ar) - 12'd1);
	ary_r <= (ar == 3'd0) ? vlin : 12'd0;
end

assign arx = arx_r;
assign ary = ary_r;

endmodule
