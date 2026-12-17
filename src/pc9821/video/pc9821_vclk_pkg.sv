// The PC-98's two dot clocks and the video PLL settings (fractional-N, 50 MHz reference, C0 = 24,
// CLK_VIDEO = 50 MHz x (M + K/2^32) / 24, dot clock = CLK_VIDEO / 2) shared by pc9821_dot_ce,
// pc9821_vpll_ctl and tools/fit/profile_gen.py VCLK_SETTINGS. Derivation and capture: docs/dev/video-clock.md.
// The 15 kHz output setting runs CLK_VIDEO at VCE15_DEN/VCE15_NUM x the 24 kHz dot clock (docs/dev/video-clock.md).
// 24 kHz: 400/19 MHz, M 20 K 0x35E5_0000. 31 kHz: 25.168 MHz, the Xe10's 31K/24K frame-period ratio in
// docs/probes/CRT31K.TXT:4-13 times 400/19 MHz (31K rows quantised to 3.3 ppm, 24K rows spread 6 ppm)
// (NP2kai io/gdc.c:36 has {25260000 / 8} and says the clock is unknown); M 24 K 0x294C_0000.
// K/2^32 must stay inside 0.05..0.95 (Quartus 17 fractional-N PLL legal range).
// The 15 kHz output's field: the first DE line, the first picture line and the picture's lines, drawn by
// pc9821_interlacer and masked from the scaler by pc9821_hdmi_ce (docs/dev/video-clock.md).
`timescale 1ns / 1ps

package pc9821_vclk_pkg;
	localparam int unsigned VPLL_C     = 24;
	localparam int unsigned VPLL_M24   = 20;
	localparam int unsigned VPLL_K24   = 32'h35E5_0000;
	localparam int unsigned VPLL_M31   = 24;
	localparam int unsigned VPLL_K31   = 32'h294C_0000;
	/* verilator lint_off UNUSEDPARAM */ // read by pc9821_vpll_ctl and pc9821_video_out only, not by every design that imports this
	localparam int unsigned VPLL_M15   = 23;
	localparam int unsigned VPLL_K15   = 32'hAF28_5C00;
	localparam int unsigned VCE15_NUM  = 32;
	localparam int unsigned VCE15_DEN  = 75;
	/* verilator lint_on UNUSEDPARAM */
	/* verilator lint_off UNUSEDPARAM */
	localparam int unsigned VPLL_GEN_31 = 0;
	/* verilator lint_on UNUSEDPARAM */
	localparam int unsigned FRAC_BITS  = 16;
	/* verilator lint_off UNUSEDPARAM */
	localparam logic [9:0] IL_DE_LN0    = 10'd18;
	localparam logic [9:0] IL_PIC_LN0   = 10'd38;
	localparam logic [9:0] IL_PIC_LINES = 10'd200;
	/* verilator lint_on UNUSEDPARAM */
endpackage
