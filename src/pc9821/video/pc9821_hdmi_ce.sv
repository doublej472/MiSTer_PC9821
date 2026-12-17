// CE_PIXEL with the lines the HDMI scaler must not see taken out. The scaler takes it
// (sys/sys_top.v:750 `.i_ce     (ce_hpix),`) and ignores a pixel whose enable is low
// (sys/ascal.vhd:1210 `IF i_pce='1' THEN`). Two analog-side readers remain: sys/scanlines.v only delays
// it on to the scaler (sys/sys_top.v:1392 `.ce_in(ce_pix),`, :1722 `assign ce_hpix  = vga_ce_sl;`), and
// direct video samples HSYNC on it (sys/sys_top.v:1220 `if(ce_pix) begin`); the mask drops enables only
// inside DE, and the HSYNC and VSYNC edges lie outside DE, so both see every sync edge unchanged.
// Doubled: the line sys/scanlines.v darkens; its counter clears at the falling VSYNC edge and toggles at
// each falling HSYNC edge (sys/scanlines.v:22 `if(old_hs && ~hs_in) begin`) by XOR with VGA_SL
// (sys/scanlines.v:27 `else scanline <= scanline ^ scanlines;`), which the top level holds at 0 unless
// the doubler drives the port, so it toggles only while dbl is high.
// Interlaced: the black DE lines above and below the picture in each field.
// vs_frame is VSYNC for video_freak, which takes the DE lines between two VSYNC rises as the source
// height (sys/video_freak.sv:59-60 `vcpt  <= 0;` / `vtot  <= vcpt;`); ascal weaves two fields into one
// picture of twice the lines (sys/ascal.vhd:1328 `i_vsize<=2*i_vmaxmin;`), so in Interlaced vs_frame
// rises once every two fields.
`timescale 1ns / 1ps

module pc9821_hdmi_ce (
	input      clk,
	input      ce,
	input      hs,
	input      vs,
	input      de,
	input      dbl,
	input      il,
	output     ce_out,
	output     vs_frame
);

import pc9821_vclk_pkg::*;

localparam [9:0] IL_TOP   = IL_PIC_LN0 - IL_DE_LN0;
localparam [9:0] IL_LINES = IL_PIC_LINES;

/* verilator lint_off PROCASSINIT */
reg       hs_q = 1'b0, vs_q = 1'b0, de_q = 1'b0, odd = 1'b0, fr = 1'b0;
reg [9:0] lc = '0;
/* verilator lint_on PROCASSINIT */

always @(posedge clk) begin
	hs_q <= hs;
	vs_q <= vs;
	de_q <= de;
	if (hs_q & ~hs & dbl) odd <= ~odd;
	if (de_q & ~de && lc != '1) lc <= lc + 1'd1;
	if (vs_q & ~vs) begin
		odd <= 1'b0;
		lc  <= '0;
		fr  <= ~fr;
	end
end

wire il_border = (lc < IL_TOP) || (lc >= IL_TOP + IL_LINES);
assign ce_out = ce & ~(de & ((dbl & odd) | (il & il_border)));
assign vs_frame = vs & ~(il & fr);

endmodule
