// PLANT: wire inv = (!r2 || p) && (!gr || g) && (!er || (!r2 && !gr)); => wire inv = (!r2 || p) && (!er || (!r2 && !gr));
// PLANT: wire answered = !er || e; => wire answered = 1'b1;
// PLANT: egc_cpu_resp_valid  ? egc_cpu_dout : cc_rdata; => cc_rdata;
// Equivalence: pc9821_gvram_arb response routing against the owner mux it replaced (invariants: tools/formal/check_arb_resp_inv.py).
module m(input egc_raw, input grcg_raw, input r2, input lm,
         input grcg_cpu_resp_valid, input egc_cpu_resp_valid,
         input [31:0] cc_rdata, input [31:0] grcg_cpu_dout, input [31:0] egc_cpu_dout,
         output mismatch);
  wire e = egc_raw;
  wire g = !e && grcg_raw;
  wire p = !e && !g;
  wire gr = grcg_cpu_resp_valid, er = egc_cpu_resp_valid;
  wire inv = (!r2 || p) && (!gr || g) && (!er || (!r2 && !gr));
  wire answered = !er || e;
  wire        o_rv   = p ? (r2 && !lm) : g ? gr : er;
  wire [31:0] o_d    = p ? cc_rdata : g ? grcg_cpu_dout : egc_cpu_dout;
  wire        o_line = p && r2 && lm;
  wire        n_rv   = (r2 && !lm) || grcg_cpu_resp_valid ||
                       egc_cpu_resp_valid;
  wire [31:0] n_d    = grcg_cpu_resp_valid ? grcg_cpu_dout :
                       egc_cpu_resp_valid  ? egc_cpu_dout : cc_rdata;
  wire        n_line = r2 && lm;
  assign mismatch = inv && answered &&
                    ((o_rv != n_rv) || (o_line != n_line) || (o_rv && (o_d != n_d)));
endmodule
