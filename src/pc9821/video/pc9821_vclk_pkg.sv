// The two PC-98 dot clocks and the video PLL settings (CLK_VIDEO = 50 MHz x (M + K/2^32) / 24, dot clock half of it),
// shared with tools/fit/profile_gen.py VCLK_SETTINGS. Derivation and captures: docs/dev/video-clock.md. K/2^32 must
// stay inside 0.05..0.95, the legal range of Quartus 17's fractional-N PLL.
`timescale 1ns / 1ps

package pc9821_vclk_pkg;
  localparam int unsigned VPLL_C     = 24;
  localparam int unsigned VPLL_M24   = 20;
  localparam int unsigned VPLL_K24   = 32'h35E5_0000;
  localparam int unsigned VPLL_M31   = 24;
  localparam int unsigned VPLL_K31   = 32'h294C_0000;
  /* verilator lint_off UNUSEDPARAM */  // not read by every design that imports this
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
