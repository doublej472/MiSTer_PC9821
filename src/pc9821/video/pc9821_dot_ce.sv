// PC-98 dot enable on clk_sys: 400/19 MHz (24 kHz mode), or 25.168 MHz while 0x09A8 bit 0 is set (31 kHz mode).
// Rates, capture and exact ratios: pc9821_vclk_pkg. 400/19 MHz is a modelling assumption; the raster
// corroborates it (probed horizontal blank 208/848 of a line, docs/dev/pc9821-port-status.md "Pixel clock and the video pipeline").
`timescale 1ns / 1ps

module pc9821_dot_ce #(
	parameter integer SYS_FREQ = 50_000_000
) (
	input  clk,
	input  reset,
	input  c31,
	output ce
);

import pc9821_vclk_pkg::*;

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

localparam longint SCALE     = 64'd1 << FRAC_BITS;
localparam longint KSH       = 64'd32 - longint'(FRAC_BITS);
localparam longint MK24      = longint'(VPLL_M24) * SCALE + (longint'(VPLL_K24) >> KSH);
localparam longint MK31      = longint'(VPLL_M31) * SCALE + (longint'(VPLL_K31) >> KSH);
localparam longint NUM24_RAW = 64'd25_000_000 * MK24;
localparam longint NUM31_RAW = 64'd25_000_000 * MK31;
localparam longint DEN_RAW   = longint'(VPLL_C) * SCALE * longint'(SYS_FREQ);
localparam longint G         = gcd(gcd(NUM24_RAW, NUM31_RAW), DEN_RAW);
localparam longint NUM24     = NUM24_RAW / G;
localparam longint NUM31     = NUM31_RAW / G;
localparam longint DEN       = DEN_RAW / G;
localparam integer W         = $clog2(DEN + NUM31 + 1);

generate if (((longint'(VPLL_K24) | longint'(VPLL_K31)) & ((64'd1 << KSH) - 1)) != 0) begin : g_k_bits
	pc9821_dot_ce_k_has_bits_below_frac_bits k_bits ();
end endgenerate

generate if (NUM31 >= DEN || NUM24 >= DEN) begin : g_too_slow
	pc9821_dot_ce_needs_clk_sys_above_25_17_MHz too_slow ();
end endgenerate

/* verilator lint_off PROCASSINIT */
reg  [W-1:0] acc = '0;
/* verilator lint_on PROCASSINIT */
wire [W-1:0] sum = acc + (c31 ? W'(NUM31) : W'(NUM24));
wire [W:0]   dif = {1'b0, sum} - {1'b0, W'(DEN)};
wire [W-1:0] acc_n = dif[W] ? sum : dif[W-1:0];
assign ce = !dif[W];
always @(posedge clk) begin
	if (reset) acc <= '0;
	else       acc <= acc_n;
end

endmodule
