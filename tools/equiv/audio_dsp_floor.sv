// PLANT: wire signed [19:0] n_bus = j0 + a1[GS +: 20]; => wire signed [19:0] n_bus = j0 + a1[GS - 1 +: 20];
// PLANT: wire signed [36:0] e_p = 37'({e, 1'b1}) * 37'sd8192 + p; => wire signed [36:0] e_p = 37'({e, 1'b0}) * 37'sd8192 + p;
// PLANT: wire signed [17:0] n_y = e_p[31:14]; => wire signed [17:0] n_y = e_p[32:15];
// PLANT: wire signed [47:0] n_h = (48'(ph) <<< 4) + 48'sd32768; => wire signed [47:0] n_h = (48'(ph) <<< 4) + 48'sd16384;
// Equivalence: the sums moved into DSP blocks against their earlier forms, for every product.
// pc9821_snd86_analog's join: the accumulator holding the first product with its low GAIN_SHIFT bits
// cleared, plus the second, read at GAIN_SHIFT == j0 (the first floored) plus the second floored.
// pc9821_audio_interp's evaluation: e + (p + 2^13) / 2^14 in 19 bits, taken to 18 ==
// ((2e + 1) * 2^13 + p) / 2^14 in 37 bits, taken to 18. pc9821_snd86_analog's hold: its product
// rounded at 2^11 and read at 2^12 == the product times 2^4 from the 2^15 preload, read at 2^16.
module m(input signed [45:0] p0, p1, ph, input signed [17:0] e, input signed [36:0] p,
         output mismatch);
  localparam integer GS = 17;
  wire signed [47:0] o_acc0 = 48'(p0);
  wire signed [47:0] o_acc1 = {o_acc0[47:GS], {GS{1'b0}}} + 48'(p1);
  wire signed [19:0] o_bus  = o_acc1[GS +: 20];
  wire signed [47:0] a0 = 48'(p0);
  wire signed [47:0] a1 = 48'(p1);
  wire signed [19:0] j0 = a0[GS +: 20];
  wire signed [19:0] n_bus = j0 + a1[GS +: 20];

  wire signed [36:0] ev_r = p + 37'sd8192;
  wire signed [18:0] y19  = 19'(e) + ev_r[32:14];
  wire signed [17:0] o_y  = y19[17:0];
  wire signed [36:0] e_p = 37'({e, 1'b1}) * 37'sd8192 + p;
  wire signed [17:0] n_y = e_p[31:14];

  wire signed [47:0] o_h = (48'(ph) + 48'sd2048) >>> 12;
  wire signed [47:0] n_h = (48'(ph) <<< 4) + 48'sd32768;
  wire signed [47:0] n_r = n_h >>> 16;

  assign mismatch = (o_bus != n_bus) || (o_y != n_y) || (o_h[17:0] != n_r[17:0]);
endmodule
