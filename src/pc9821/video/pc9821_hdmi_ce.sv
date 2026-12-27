// The pixel enable with the lines removed that the HDMI scaler must not see. The scaler ignores a pixel whose enable
// is low (sys/ascal.vhd:1210 `IF i_pce='1' THEN`). Only enables inside DE are dropped, so every sync edge stays.
// Doubled: the line sys/scanlines.v darkens, in phase with its counter
// (sys/scanlines.v:22 `if(old_hs && ~hs_in) begin`). Interlaced: the black lines above and below each field. vs_frame
// rises once per two fields there, because video_freak takes the DE lines between two rises as the height, and ascal
// weaves two fields (sys/ascal.vhd:1328 `i_vsize<=2*i_vmaxmin;`).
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
