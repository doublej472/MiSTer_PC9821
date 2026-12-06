// SPAN: src/pc9821/video/pc9821_line_doubler.sv | wire [SLOT_AW:0]  rptr_inc | wire [SLOT_AW:0]  raddr
// PLANT: wire [SLOT_AW:0]  rptr_inc = {1'b0, rptr} + 1'd1; => wire [SLOT_AW:0]  rptr_inc = {1'b0, rptr} + 2'd2;
// PLANT: (rptr_inc == rlen) => (rptr_inc[SLOT_AW-1:0] == rlen[SLOT_AW-1:0])
// Equivalence: pc9821_line_doubler last-sample test and next pointer from one rptr + 1.
module ld_rl #(parameter integer SLOT_AW = 10) (
    input line_ref, ce2, rcopy, wslot, rslot, input [SLOT_AW-1:0] rptr, input [SLOT_AW:0] rlen,
    output mismatch);
  // SPAN-HERE
  wire             o_r_last = (rlen == '0) | ({1'b0, rptr} == rlen - 1'd1);
  wire [SLOT_AW-1:0] o_rptr_n  = line_ref ? '0 :
                               !ce2     ? rptr :
                               o_r_last ? (rcopy ? rptr : '0) : rptr + 1'd1;
  assign mismatch = (r_last != o_r_last) || ({rslot_n, rptr_n} != {(line_ref ? wslot : rslot), o_rptr_n})
                    || (raddr != {rslot_n, o_rptr_n});
endmodule
module m(input line_ref, ce2, rcopy, wslot, rslot, input [9:0] rptr, input [10:0] rlen,
         input [2:0] rptr3, input [3:0] rlen3, output mismatch);
  wire m10, m3;
  ld_rl #(.SLOT_AW(10)) u10 (.line_ref(line_ref), .ce2(ce2), .rcopy(rcopy), .wslot(wslot), .rslot(rslot),
                             .rptr(rptr), .rlen(rlen), .mismatch(m10));
  ld_rl #(.SLOT_AW(3)) u3 (.line_ref(line_ref), .ce2(ce2), .rcopy(rcopy), .wslot(wslot), .rslot(rslot),
                           .rptr(rptr3), .rlen(rlen3), .mismatch(m3));
  assign mismatch = m10 || m3;
endmodule
