// Video PLL settings and 15 kHz framing constants for the three PC-98 video modes:
//   24 kHz (~42.105 MHz video clock; 400/19 MHz dot clock = CLK_VIDEO / 2)
//   31 kHz (~50.336 MHz video clock; 25.168 MHz dot clock = CLK_VIDEO / 2)
//   15 kHz (~49.342 MHz video clock; 12.3355 MHz output pixel clock = CLK_VIDEO / 4)
// PLL formula: CLK_VIDEO = 50 MHz * (M + K / 2^32) / VPLL_C, shared with
// tools/profile/profile_gen.py VCLK_SETTINGS. K / 2^32 must stay inside 0.05..0.95,
// the legal fractional-N range of Quartus 17's Cyclone V fractional PLL.
//
// Package contract:
// 1. Clock/Reset & Parameters: pure compile-time constant package; no state, clocks, or reset.
// 2. Handshake: none (imported by video clock-enable, PLL-control, and framing modules).
// 3. Latency & mode asymmetry: 24/31 kHz use CLK_VIDEO = 2x dot clock; 15 kHz uses
//    CLK_VIDEO = (VCE15_DEN / VCE15_NUM) * 24 kHz dot clock = 75/32 * (400/19 MHz).
// 4. Packing & valid ranges: VPLL_K24 and VPLL_K31 must have zero bits below 32 - FRAC_BITS;
//    VPLL_GEN_31 in {0, 1} must match the compiled PLL power-up configuration; IL_PIC_LN0 >= IL_DE_LN0.
`timescale 1ns / 1ps

`default_nettype none

package pc9821_vclk_pkg;
  // Shared PLL post-divider C and per-mode {M, K} fractional-N multipliers (50 MHz reference).
  localparam int unsigned VPLL_C     = 24;
  localparam int unsigned VPLL_M24   = 20;
  localparam int unsigned VPLL_K24   = 32'h35E5_0000;
  localparam int unsigned VPLL_M31   = 24;
  localparam int unsigned VPLL_K31   = 32'h294C_0000;
  /* verilator lint_off UNUSEDPARAM */  // not read by every design that imports this
  localparam int unsigned VPLL_M15   = 23;
  localparam int unsigned VPLL_K15   = 32'hAF28_5C00;
  // Exact rational ratio (32/75) recovering the 24 kHz source dot clock (400/19 MHz) from the
  // 15 kHz video clock (~49.342105 MHz = 75/32 * 400/19 MHz).
  localparam int unsigned VCE15_NUM  = 32;
  localparam int unsigned VCE15_DEN  = 75;
  /* verilator lint_on UNUSEDPARAM */
  /* verilator lint_off UNUSEDPARAM */
  // Compiled power-up video PLL mode: 0 = 24 kHz, 1 = 31 kHz (must match profile_gen.py).
  localparam int unsigned VPLL_GEN_31 = 0;
  /* verilator lint_on UNUSEDPARAM */
  // Fractional bits of VPLL_K24 / VPLL_K31 kept by rational dot-enable accumulators (low 16 bits must be 0).
  localparam int unsigned FRAC_BITS  = 16;
  /* verilator lint_off UNUSEDPARAM */
  // 15 kHz (480i/240p) field vertical geometry (0-indexed from field VSYNC start):
  //   IL_DE_LN0    = first field line of the 240-line active DE window
  //   IL_PIC_LN0   = first field line carrying source picture (20 black border lines above, 20 below)
  //   IL_PIC_LINES = source picture lines per field (2 * 200 = 400 source lines)
  localparam logic [9:0] IL_DE_LN0    = 10'd18;
  localparam logic [9:0] IL_PIC_LN0   = 10'd38;
  localparam logic [9:0] IL_PIC_LINES = 10'd200;
  /* verilator lint_on UNUSEDPARAM */
endpackage

`default_nettype wire
