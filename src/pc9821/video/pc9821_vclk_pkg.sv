// The PC-98's two dot clocks and the video PLL settings (fractional-N, 50 MHz reference, C0 = 24,
// CLK_VIDEO = 50 MHz x (M + K/2^32) / 24, dot clock = CLK_VIDEO / 2) shared by pc9821_dot_ce,
// pc9821_vpll_ctl and tools/profile_gen.py VCLK_SETTINGS. Derivation and capture: docs/video-clock.md.
// 24 kHz: 400/19 MHz, M 20 K 0x35E5_0000. 31 kHz: 25.168 MHz measured on the Xe10, docs/probes/CRT31K.TXT
// (NP2kai io/gdc.c:36 has {25260000 / 8} and says the clock is unknown); M 24 K 0x294C_0000.
// K/2^32 must stay inside 0.05..0.95 (Quartus 17 fractional-N PLL legal range).
`timescale 1ns / 1ps

package pc9821_vclk_pkg;
	localparam int unsigned VPLL_C     = 24;
	localparam int unsigned VPLL_M24   = 20;
	localparam int unsigned VPLL_K24   = 32'h35E5_0000;
	localparam int unsigned VPLL_M31   = 24;
	localparam int unsigned VPLL_K31   = 32'h294C_0000;
	/* verilator lint_off UNUSEDPARAM */
	localparam int unsigned VPLL_GEN_31 = 0;
	/* verilator lint_on UNUSEDPARAM */
	localparam int unsigned FRAC_BITS  = 16;
endpackage
