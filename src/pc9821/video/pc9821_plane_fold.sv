// Folds one dot's four plane bits into a palette index {E,G,R,B}.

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
