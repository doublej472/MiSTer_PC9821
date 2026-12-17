// SPAN: src/pc9821/storage/pc9821_fdd_media.sv | wire [15:0] rq_sec_bytes = | wire [15:0] rq_sec_bytes =
// SPAN: src/pc9821/storage/pc9821_fdd_media.sv | wire [3:0]  f_nn | wire [23:0] f_koff_d
// PLANT: rq_sec_bytes + 16'd16; => rq_sec_bytes + 16'd8;
// PLANT: {16'd0, f_k} * {8'd0, f_fsz}; => {16'd0, f_k} * {8'd0, rq_sec_bytes};
// PLANT: f_need_d = {16'd0, f_w} => f_need_d = {16'd0, f_k}
// Equivalence: pc9821_fdd_media D88 FORMAT extent need and sector offset as products against the shift-add form.
// fdd_formating_d88 steps formatpos by 16 + (128 << N) per sector, NP2kai diskimage/fd/fdd_d88.c:603-736.
module m(input [7:0] rq_n, rq_r, rq_idx, output mismatch);
  // SPAN-HERE
  // SPAN-HERE
  wire [24:0] old_need = ({17'd0, f_w} << 4) + ({17'd0, f_w} << (4'd7 + f_nn));
  wire [24:0] old_koff = ({17'd0, f_k} << 4) + ({17'd0, f_k} << (4'd7 + f_nn));
  assign mismatch = (old_need != {1'b0, f_need_d}) || (old_koff != {1'b0, f_koff_d});
endmodule
