// SPAN: src/pc9821/video/pc9821_gfx_palette.sv | wire        hit_d | (hit_d && wchan_d[1])
// PLANT: wire        hit_d = we_d && (idx[3:0] == widx_d); => wire        hit_d = 1'b0;
// PLANT: (hit_d && wchan_d == 2'd1) ? wdata_d : rd_r => (hit_d && wchan_d == 2'd0) ? wdata_d : rd_r
// PLANT: (hit_d && wchan_d[1])      ? wdata_d : rd_b => (hit_d && wchan_d == 2'd2) ? wdata_d : rd_b
// Equivalence: pc9821_gfx_palette's 16-colour read from three MLAB lanes plus the *_d bypass equals the
// 192-flop table it replaces, at every clk. st is the settled table (flops and lanes are written alike);
// the lane a write hit at the last edge reads `junk` (any value) at that entry for one clk. The
// invariant (the bypass registers hold the last edge's write, which st already carries) is proven
// inductive by the step term.
module m(
    input  [191:0] st,
    input          we_d, input [3:0] widx_d, input [1:0] wchan_d, input [3:0] wdata_d,
    input  [11:0]  junk,
    input  [7:0]   idx,
    input          we, input [3:0] widx, input [1:0] wchan, input [3:0] wdata,
    output         mismatch);
  wire [11:0] ent   = st[idx[3:0]*12 +: 12];
  wire        hot   = we_d && (idx[3:0] == widx_d);
  wire [3:0]  rd_g  = (hot && wchan_d == 2'd0) ? junk[7:4]  : ent[7:4];
  wire [3:0]  rd_r  = (hot && wchan_d == 2'd1) ? junk[11:8] : ent[11:8];
  wire [3:0]  rd_b  = (hot && wchan_d[1])      ? junk[3:0]  : ent[3:0];
  // SPAN-HERE

  // The flop form's write (pc9821_gfx_palette before the MLAB lanes): wchan 0 -> [7:4], 1 -> [11:8], else [3:0].
  function [11:0] wr_ent(input [11:0] e, input [1:0] c, input [3:0] d);
    wr_ent = (c == 2'd0) ? {e[11:8], d, e[3:0]} : (c == 2'd1) ? {d, e[7:0]} : {e[11:4], d};
  endfunction
  function [3:0] lane(input [11:0] e, input [1:0] c);
    lane = (c == 2'd0) ? e[7:4] : (c == 2'd1) ? e[11:8] : e[3:0];
  endfunction
  wire        inv  = !we_d || (lane(st[widx_d*12 +: 12], wchan_d) == wdata_d);
  wire [11:0] ent_n = wr_ent(st[widx*12 +: 12], wchan, wdata);
  wire        inv_n = !we || (lane(ent_n, wchan) == wdata);
  assign mismatch = (inv && (disp_q != ent)) || !inv_n;
endmodule
