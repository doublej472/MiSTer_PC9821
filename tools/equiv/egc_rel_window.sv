// SPAN: src/pc9821/core/pc9821_egc.sv | wire [2:0] sft_src8 | wire [3:0] e_s8r
// SPAN: src/pc9821/core/pc9821_egc.sv | wire [5:0]  win_k | endfunction
// SPAN: src/pc9821/core/pc9821_egc.sv | function [7:0] sub_data(input [5:0] o | endfunction
// SPAN: src/pc9821/core/pc9821_egc.sv | function [5:0] sub_move(input [3:0] db | endfunction
// SPAN: src/pc9821/core/pc9821_egc.sv | wire  [5:0] lane_d_lo | wire [7:0]  prod_hi
// PLANT: wire [5:0]  win_k = sft_dir ? 6'd2 : 6'd0; => wire [5:0]  win_k = sft_dir ? 6'd1 : 6'd0;
// PLANT: 6'd1:    rd = base3[0] ? win_e : win_o; => 6'd1:    rd = base3[0] ? win_o : win_e;
// PLANT: wire  [5:0] lane_d_lo  = (unit_word && sft_dir) ? mv1 : 6'd0; => wire  [5:0] lane_d_lo  = sft_dir ? mv1 : 6'd0;
// PLANT: wire  [5:0] lane_d_hi  = sft_dir ? 6'd0 : mv1; => wire  [5:0] lane_d_hi  = sft_dir ? 6'd0 : 6'd1;
// PLANT: k  = !sft_moved ? 4'd0 : sft_dir ? e_s8r : e_s8l; => k  = !sft_moved ? 4'd0 : sft_dir ? e_s8l : e_s8r;
// PLANT: z  = !sft_moved || (!sft_right && (db != 4'd0)); => z  = !sft_moved || (db != 4'd0);
// PLANT: nb = rd(o + (sft_dir ? 6'h3F : 6'd1)); => nb = rd(o + (sft_dir ? 6'd1 : 6'h3F));
// Equivalence: pc9821_egc 3-slot SDP produce window (base3, win_0/win_e/win_o), positions relative to
// outptr_feed and one funnel shift per lane, against the 4-slot absolute form with the six per-case shifts.
module m(input [5:0] outptr_feed, input [8:0] acc_sft, input unit_word, unit_ext, prod_lo_ok, prod_hi_ok,
         input [3:0] dstbit, pr_db_lo, input [3:0] state,
         input [15:0] sd_r0, sd_r1, input [7:0] win_e0, win_e1, win_o0, win_o1,
         output mismatch);
  localparam [3:0] S_STEP_HI = 4'd10;
  // SPAN-HERE
  wire [5:0]  ebuf_base = outptr_feed - (sft_dir ? 6'd2 : 6'd1);
  function [7:0] o_rd(input [5:0] a);
    begin
      case (a - ebuf_base)
        6'd0:    o_rd = ebuf_base[0] ? win_o0 : win_e0;
        6'd1:    o_rd = ebuf_base[0] ? win_e0 : win_o0;
        6'd2:    o_rd = ebuf_base[0] ? win_o1 : win_e1;
        default: o_rd = ebuf_base[0] ? win_e1 : win_o1;
      endcase
    end
  endfunction
  // 3-slot SDP window loaded by S_FEED (slot 0 -> win_0) and S_STEP_LO (slots 1,2 -> win_e/win_o).
  wire [5:0]  base3 = sft_dir ? (outptr_feed - 6'd2) : outptr_feed;
  wire [7:0]  win_0 = o_rd(base3);
  wire [7:0]  win_e = base3[0] ? o_rd(base3 + 6'd1) : o_rd(base3 + 6'd2);
  wire [7:0]  win_o = base3[0] ? o_rd(base3 + 6'd2) : o_rd(base3 + 6'd1);
  // SPAN-HERE
  // SPAN-HERE
  // SPAN-HERE
  wire [5:0]  mv1 = sub_move(dstbit);
  // SPAN-HERE
  function [7:0] o_sub_data(input [5:0] o, input [3:0] db);
    reg [7:0] b0, b1, bm0, bm1;
    begin
      b0 = o_rd(o); b1 = o_rd(o + 6'd1);
      case (efunc)
        3'd0, 3'd1: o_sub_data = b0;
        3'd2: o_sub_data = (db != 4'd0) ? (b0 >> e_s8r)
                                      : ((b0 << e_s8l) | (b1 >> e_s8r));
        3'd4: o_sub_data = (b0 << e_s8l) | (b1 >> e_s8r);
        3'd3: begin bm0 = o_rd(o - 6'd1); bm1 = o_rd(o);
                    o_sub_data = (db != 4'd0) ? (b0 << e_s8r)
                                            : ((bm1 >> e_s8l) | (bm0 << e_s8r)); end
        default: begin bm0 = o_rd(o - 6'd1); bm1 = o_rd(o);
                    o_sub_data = (bm1 >> e_s8l) | (bm0 << e_s8r); end
      endcase
    end
  endfunction
  wire  [5:0] lane_o_lo  = (unit_word && sft_dir) ? outptr_feed + mv1 : outptr_feed;
  wire  [5:0] lane_o_hi  = sft_dir ? outptr_feed : outptr_feed + mv1;
  wire [7:0]  o_prod_lo  = prod_lo_ok ? o_sub_data(lane_o_lo, lane_db_lo)
                                      : (unit_ext ? sd_a[15:8] : sd_a[7:0]);
  wire [7:0]  o_prod_hi  = prod_hi_ok ? o_sub_data(lane_o_hi, lane_db_hi) : sd_a[15:8];
  assign mismatch = {prod_lo, prod_hi} != {o_prod_lo, o_prod_hi};
endmodule
