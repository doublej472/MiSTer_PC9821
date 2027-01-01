// Turns the OSD's Aspect ratio into video_freak's ARX/ARY. Option 0 is square dots, 640 to the displayed lines: NEC's
// LCD sheets (support.nec-lavie.jp/support/product/data/spec/dsp/ d077, d059, d087) give 240*150 mm for 640:400 and
// 260*195 for 640:480. Lines are counted as video_freak counts them, on the pixel enable
// (sys/video_freak.sv:55 `if (CE_PIXEL) begin`, sys/video_freak.sv:66 `if (~VGA_DE_IN & old_de) begin`).
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk, no reset port, no parameters. Power-up state via
//    PROCASSINIT: de_q=0, vs_q=0, lcnt=0, cand=0, vlin=400, arx=640, ary=400.
// 2. Handshake: vs and de edges are sampled only when ce=1 (de_fall = ce & de_q & ~de,
//    vs_rise = ce & vs & ~vs_q); ar is registered on every posedge clk.
// 3. Latency & mode asymmetry: ar -> arx/ary has 1-clk registered latency. vlin updates only after
//    two consecutive frames report identical sane line counts (1..4094 lines matching cand == rows
//    at vs_rise), suppressing transient line counts during mode changes.
// 4. Packing & valid ranges:
//    - vs and de are ACTIVE-HIGH (opposite polarity to raw active-low sync streams!).
//    - ar[2:0] -> {arx, ary} table:
//        3'd0    : Original square-dot ratio (arx = 12'd640, ary = vlin [default 400])
//        3'd1    : Full-screen preset        (arx = 12'd3,   ary = 12'd0)
//        3'd2..7 : Preset ratio index        (arx = ar - 1,  ary = 12'd0)
//      Non-zero arx with ary == 0 follows the downstream preset-aspect encoding convention.

`timescale 1ns / 1ps

`default_nettype none

module pc9821_aspect (
    input             wire clk,
    input             wire ce,
    input             wire vs,
    input             wire de,
    input       wire [2:0] ar,
    output     wire [11:0] arx,
    output     wire [11:0] ary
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

`default_nettype wire
