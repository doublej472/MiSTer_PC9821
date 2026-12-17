// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2018 Sorgelig. Derived from Template_MiSTer sys/video_cleaner.sv

// Reduced copy of sys/video_cleaner.sv (Copyright (c) 2018 Sorgelig, GPL): one ce_pix stage and VS re-timed to
// the HS leading edge except in an interlaced odd field (`interlace & f1`). Upstream's two sync-polarity fixers
// (s_fix) are the inversion they settle to for an active-low sync whose every pulse is shorter than the
// inactive phases on both sides of it; tb_pc9821_video_cleaner_equiv.
`timescale 1ns / 1ps

module pc9821_video_cleaner (
	input            clk_vid,
	input            ce_pix,
	input      [7:0] R,
	input      [7:0] G,
	input      [7:0] B,
	input            HSync,
	input            VSync,
	input            DE_in,
	input            interlace,
	input            f1,
	output reg [7:0] VGA_R,
	output reg [7:0] VGA_G,
	output reg [7:0] VGA_B,
	output reg       VGA_VS,
	output reg       VGA_HS,
	output reg       DE_out
);

wire hs = ~HSync;
wire vs = ~VSync;

always @(posedge clk_vid) begin
	if(ce_pix) begin
		VGA_HS <= hs;
		VGA_R  <= R;
		VGA_G  <= G;
		VGA_B  <= B;
		DE_out <= DE_in;
		if (interlace & f1) VGA_VS <= vs;
		else if(~VGA_HS & hs) VGA_VS <= vs;
	end
end

endmodule
