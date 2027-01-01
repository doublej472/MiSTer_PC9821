// The pixel enable with the lines removed that the HDMI scaler must not see. The scaler ignores a pixel whose enable
// is low (sys/ascal.vhd:1210 `IF i_pce='1' THEN`). Only enables inside DE are dropped, so every sync edge stays.
// Doubled: the line sys/scanlines.v darkens, in phase with its counter
// (sys/scanlines.v:22 `if(old_hs && ~hs_in) begin`). Interlaced: the black lines above and below each field. vs_frame
// rises once per two fields there, because video_freak takes the DE lines between two rises as the height, and ascal
// weaves two fields (sys/ascal.vhd:1328 `i_vsize<=2*i_vmaxmin;`).
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk, no reset port, no parameters (imports IL_DE_LN0,
//    IL_PIC_LN0, IL_PIC_LINES from pc9821_vclk_pkg; requires IL_TOP + IL_LINES < 1024). State
//    (hs_q, vs_q, de_q, odd, fr, il_frame, lc) powers up to 0 via PROCASSINIT; on every falling
//    edge of active-high vs, odd and lc resync to 0, fr toggles free-running across mode switches,
//    and il_frame samples il so vs_frame suppression only changes while vs=0.
// 2. Handshake: hs, vs, and de edges are sampled on EVERY posedge clk (ungated by ce!), so all
//    inputs (including dbl and il) must be clean clk-synchronous signals; dbl and il should only
//    change while de=0 to avoid mid-line ce_out toggling. ce_out and vs_frame are combinational.
// 3. Latency & mode asymmetry:
//    - 0-clock combinational pass-through when dbl=0 and il=0 (ce_out = ce; vs_frame = vs once
//      il_frame=0 is latched on vs_fall).
//    - vs_fall has priority over coincident hs_fall/de_fall (R4 tie-break).
//    - dbl=1 (doubled): masks ce_out inside de on odd lines (odd toggles on falling hs while dbl=1).
//    - il=1 (interlaced): masks ce_out inside de for border lines lc < IL_TOP (IL_PIC_LN0 - IL_DE_LN0
//      = 20) or lc >= IL_TOP + IL_LINES (220); saturating 10-bit lc increments on falling de.
//      vs_frame = vs & ~(il_frame & fr) suppresses every alternate active-high vs pulse (one pulse
//      per 2 fields) without glitching if il toggles while vs is high.
//    - dbl and il are mutually exclusive (enforced by sim-only $fatal).
// 4. Packing & valid ranges: hs, vs, de, and vs_frame are all ACTIVE-HIGH (post-cleaner polarity);
//    ce, ce_out, dbl, il are 1-bit active-high controls.
`timescale 1ns / 1ps

`default_nettype none

module pc9821_hdmi_ce (
    input      wire clk,
    input      wire ce,
    input      wire hs,
    input      wire vs,
    input      wire de,
    input      wire dbl,
    input      wire il,
    output     wire ce_out,
    output     wire vs_frame
);

  import pc9821_vclk_pkg::*;

  localparam [9:0] IL_TOP   = IL_PIC_LN0 - IL_DE_LN0;
  localparam [9:0] IL_LINES = IL_PIC_LINES;

  /* verilator lint_off PROCASSINIT */
  reg       hs_q = 1'b0, vs_q = 1'b0, de_q = 1'b0, odd = 1'b0, fr = 1'b0, il_frame = 1'b0;
  reg [9:0] lc = '0;
  /* verilator lint_on PROCASSINIT */

  wire hs_fall = hs_q & ~hs;
  wire vs_fall = vs_q & ~vs;
  wire de_fall = de_q & ~de;

  always @(posedge clk) begin
    hs_q <= hs;
    vs_q <= vs;
    de_q <= de;
    if (vs_fall) begin
      odd      <= 1'b0;
      lc       <= '0;
      fr       <= ~fr;
      il_frame <= il;
    end else begin
      if (hs_fall && dbl) odd <= ~odd;
      if (de_fall && (lc != '1)) lc <= lc + 1'd1;
    end
  end

  wire il_border = (lc < IL_TOP) || (lc >= IL_TOP + IL_LINES);
  assign ce_out = ce & ~(de & ((dbl & odd) | (il & il_border)));
  assign vs_frame = vs & ~(il_frame & fr);

  // synthesis translate_off
  always @(posedge clk) begin
    if (dbl && il)
      $fatal(1, "pc9821_hdmi_ce: mutually exclusive dbl and il both asserted");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
