// GVRAM plane fold: four plane bits of one dot -> one 4-bit palette index {E,G,R,B}.
// Plane windows: NP2kai i386c/cpumem.h:26-29 (VRAM_B 0x0a8000 ... VRAM_E 0x0e0000).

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
