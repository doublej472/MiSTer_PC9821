// Folds one dot's four bitplane bits into a 4-bit palette index `{E, G, R, B}`.
//
// Port-group contract:
//   1. Clock / reset / parameters: clockless, resetless, parameterless purely combinational leaf.
//   2. Handshake: unregistered level inputs (`column`, `dot`) and combinational level output (`idx`).
//   3. Latency / mode asymmetry: 0-clock combinational path with no mode asymmetry.
//   4. Packing / valid ranges:
//      - `column[31:0]`: 4 packed bitplane bytes `{plane3_E[7:0], plane2_G[7:0], plane1_R[7:0],
//        plane0_B[7:0]}` (`column[8*n +: 8]` = plane `n`, `n = 0..3` for B/R/G/E).
//      - `dot[2:0]`: pixel offset `0..7` within the 8-pixel byte, MSB-first (`dot == 0` selects
//        bit 7, leftmost pixel; `dot == 7` selects bit 0, rightmost pixel; index `7 - dot`).
//      - `idx[3:0]`: 4-bit palette index `{E[3], G[2], R[1], B[0]}` (`0..15`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_plane_fold (
    input  wire [31:0] column,
    input  wire [2:0]  dot,
    output wire [3:0]  idx
);

  assign idx[3] = column[8*3 + 7 - dot];
  assign idx[2] = column[8*2 + 7 - dot];
  assign idx[1] = column[8*1 + 7 - dot];
  assign idx[0] = column[8*0 + 7 - dot];

endmodule

`default_nettype wire
