// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2018 Sorgelig. Derived from Template_MiSTer sys/video_cleaner.sv

// Reduced copy of sys/video_cleaner.sv (Copyright (c) 2018 Sorgelig, GPL): the two sync-polarity fixers,
// one ce_pix stage and VS re-timed to the HS leading edge. The only change is the polarity detector's
// saturating COUNT_W-bit counters in place of upstream's 32-bit `integer` ones (bit-identical for active
// pulses under 62.5 ms; tb_pc9821_video_cleaner_equiv).
`timescale 1ns / 1ps

module pc9821_video_cleaner #(
	parameter integer CLOCK_RATE_HZ = 50_000_000
) (
	input            clk_vid,
	input            ce_pix,
	input      [7:0] R,
	input      [7:0] G,
	input      [7:0] B,
	input            HSync,
	input            VSync,
	input            DE_in,
	output reg [7:0] VGA_R,
	output reg [7:0] VGA_G,
	output reg [7:0] VGA_B,
	output reg       VGA_VS,
	output reg       VGA_HS,
	output reg       DE_out
);

localparam integer SAT_CYCLES = CLOCK_RATE_HZ / 16;
localparam integer COUNT_W    = $clog2(SAT_CYCLES);

wire hs, vs;
pc9821_sync_pol #(.COUNT_W(COUNT_W), .SAT(SAT_CYCLES - 1)) sync_v (clk_vid, HSync, hs);
pc9821_sync_pol #(.COUNT_W(COUNT_W), .SAT(SAT_CYCLES - 1)) sync_h (clk_vid, VSync, vs);

always @(posedge clk_vid) begin
	if(ce_pix) begin
		VGA_HS <= hs;
		VGA_R  <= R;
		VGA_G  <= G;
		VGA_B  <= B;
		DE_out <= DE_in;
		if(~VGA_HS & hs) VGA_VS <= vs;
	end
end

endmodule

/* verilator lint_off DECLFILENAME */
module pc9821_sync_pol #(
	parameter integer COUNT_W = 22,
	parameter integer SAT     = (1 << 22) - 1
) (
	input  clk,
	input  sync_in,
	output sync_out
);

assign sync_out = sync_in ^ pol;

reg pol;
/* verilator lint_off PROCASSINIT */
reg [COUNT_W-1:0] pos = '0, neg = '0, cnt = '0;
reg s1, s2;
/* verilator lint_on PROCASSINIT */
always @(posedge clk) begin
	s1 <= sync_in;
	s2 <= s1;

	if(~s2 & s1) neg <= cnt;
	if(s2 & ~s1) pos <= cnt;

	if(cnt != COUNT_W'(SAT)) cnt <= cnt + 1'd1;
	if(s2 != s1) cnt <= '0;

	pol <= pos > neg;
end

endmodule
/* verilator lint_on DECLFILENAME */
