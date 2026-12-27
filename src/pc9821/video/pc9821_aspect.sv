// Turns the OSD's Aspect ratio into video_freak's ARX/ARY. Option 0 is square dots, 640 to the displayed lines: NEC's
// LCD sheets (support.nec-lavie.jp/support/product/data/spec/dsp/ d077, d059, d087) give 240*150 mm for 640:400 and
// 260*195 for 640:480. Lines are counted as video_freak counts them, on the pixel enable
// (sys/video_freak.sv:55 `if (CE_PIXEL) begin`, sys/video_freak.sv:66 `if (~VGA_DE_IN & old_de) begin`).

`timescale 1ns / 1ps

module pc9821_aspect (
    input             clk,
    input             ce,
    input             vs,
    input             de,
    input       [2:0] ar,
    output     [11:0] arx,
    output     [11:0] ary
);

  localparam [11:0] DOTS = 12'd640;

  /* verilator lint_off PROCASSINIT */
  reg        de_q = 1'b0, vs_q = 1'b0;
  reg [11:0] lcnt = '0;
  reg [11:0] cand = '0;
  reg [11:0] vlin = 12'd400;
  reg [11:0] arx_r = 12'd640, ary_r = 12'd400;
  /* verilator lint_on PROCASSINIT */

  wire de_fall = ce & de_q & ~de;
  wire vs_rise = ce & vs & ~vs_q;
  wire [12:0] lines  = {1'b0, lcnt} + {12'd0, de_fall};
  wire [11:0] rows   = lines[11:0];
  wire        sane   = (rows != 12'd0) && (lines < 13'd4095);
  wire [11:0] lcnt_n = vs_rise ? 12'd0 : (lcnt + {11'd0, (de_fall && lcnt != 12'hFFF)});
  wire [11:0] vlin_n = (vs_rise && sane && rows == cand) ? rows : vlin;

  always @(posedge clk) begin
    if (ce) begin
      de_q <= de;
      vs_q <= vs;
    end
    lcnt <= lcnt_n;
    if (vs_rise) cand <= rows;
    vlin <= vlin_n;
    arx_r <= (ar == 3'd0) ? DOTS : (ar == 3'd1) ? 12'd3 : (12'(ar) - 12'd1);
    ary_r <= (ar == 3'd0) ? vlin : 12'd0;
  end

  assign arx = arx_r;
  assign ary = ary_r;

endmodule
