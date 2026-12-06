// SPAN: src/pc9821/storage/pc9821_ata.sv | wire [12:0] div_divisor = div_pass | wire [12:0] div_remainder_next
// PLANT: wire        div_ge    = !div_dif[13]; => wire        div_ge    = !div_dif[12];
// PLANT: div_ge ? div_dif[12:0] : div_trial; => div_ge ? div_dif[12:0] : div_dif[12:0];
// Equivalence: pc9821_ata geometry divider, borrow of one subtract against compare beside subtract.
module m(input div_pass, input [15:0] idp_stride, input [12:0] div_remainder, input [31:0] div_sq,
         output mismatch);
  // SPAN-HERE
  wire        o_div_ge    = (div_trial >= div_divisor);
  wire [12:0] o_div_remainder_next = o_div_ge ? (div_trial - div_divisor) : div_trial;
  assign mismatch = {div_ge, div_remainder_next} != {o_div_ge, o_div_remainder_next};
endmodule
