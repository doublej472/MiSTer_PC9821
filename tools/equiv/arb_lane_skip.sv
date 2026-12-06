// PLANT: wire [3:0] n_skip = lane_rmw_hold ? g_datum : 4'd0; => wire [3:0] n_skip = lane_rmw_hold ? c_datum : 4'd0;
// Equivalence: pc9821_gvram_arb GRCG zero-lane skip, owner mux dropped for the GRCG flags alone.
module m(input owns_egc_raw, input owns_grcg_raw, input ef_wr, input hold_rmw,
         input [3:0] c_datum, input [3:0] g_datum, input [3:0] e_datum, output mismatch);
  wire cc_owns_egc   = owns_egc_raw;
  wire cc_owns_grcg  = !cc_owns_egc && owns_grcg_raw;
  wire cc_owns_plain = !cc_owns_egc && !cc_owns_grcg;
  wire lane_rmw_hold = ef_wr && cc_owns_grcg && hold_rmw;
  wire [3:0] o_hold = cc_owns_plain ? c_datum : cc_owns_grcg ? g_datum : e_datum;
  wire [3:0] o_skip = lane_rmw_hold ? o_hold : 4'd0;
  wire [3:0] n_skip = lane_rmw_hold ? g_datum : 4'd0;
  assign mismatch = o_skip != n_skip;
endmodule
