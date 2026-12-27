// PLANT: wire signed [26:0] yc_rd = (yc_n + 27'sd128) >>> F; => wire signed [26:0] yc_rd = (yc_n + 27'sd64) >>> F;
// Equivalence: pc9821_snd86_analog's PCM-stage outputs take the low 18 bits of the 27-bit rounded sum
// (yc_rd) in place of the 26-bit one (ye_rd): a carry moves only upward, so bits 25:8 of x + 2^7 are the
// same at both widths.
module m(input signed [47:0] r16, output mismatch);
  localparam integer F = 8;
  wire signed [25:0] ye_n  = r16[25:0];
  wire signed [26:0] yc_n  = r16[26:0];
  wire signed [25:0] ye_rd = (ye_n + 26'sd128) >>> F;
// SPAN: src/pc9821/audio/pc9821_snd86_analog.sv | wire signed [26:0] yc_rd = | wire signed [26:0] yc_rd =
// SPAN-HERE
  assign mismatch = ye_rd[17:0] != yc_rd[17:0];
endmodule
