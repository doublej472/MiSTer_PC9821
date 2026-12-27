// SPAN: src/pc9821/video/pc9821_dot_ce.sv | wire [W-1:0] sum = acc + (c31 | assign ce = !dif[W];
// SPAN: src/pc9821/video/pc9821_gdc2.sv | wire [W-1:0] sum = acc + W'(NUM); | wire [W-1:0] acc_n
// SPAN: src/pc9821/timers/pc9821_pit.sv | localparam [PHASE_W-1:0] PHASE_LAST | wire [PHASE_W-1:0] pit_phase_n
// PLANT: wire [W:0]   dif = {1'b0, sum} - {1'b0, W'(DEN)}; => wire [W:0]   dif = {1'b0, sum} - {1'b0, W'(DEN - 1)};
// PLANT: assign ce = !restart && !dif[W]; => assign ce = !restart && !dif[W-1];
// PLANT: (pit_phase >= PHASE_LAST); => (pit_phase > PHASE_LAST);
// PLANT: PHASE_W'(INC_VAL - MOD_VAL); => PHASE_W'(INC_VAL - MOD_VAL + 1);
// Equivalence: dot_ce and gdc2_pace take `sum >= MOD` from the wrap subtract's borrow; pit compares the phase, which
// is always below MOD, with MOD - INC.
module dce #(parameter longint DEN = 64'd1, parameter longint NUM31 = 64'd1,
             parameter longint NUM24 = 64'd1) (input c31, input [63:0] acc_in, output mismatch);
  localparam integer W = $clog2(DEN + NUM31 + 1);
  wire [W-1:0] acc = acc_in[W-1:0];
  wire ce;
  // SPAN-HERE
  wire [W-1:0] o_sum = acc + (c31 ? W'(NUM31) : W'(NUM24));
  wire         o_ce  = (o_sum >= W'(DEN));
  wire [W-1:0] o_acc_n = o_ce ? o_sum - W'(DEN) : o_sum;
  assign mismatch = {ce, acc_n} != {o_ce, o_acc_n};
endmodule
module gpace #(parameter longint DEN = 64'd2, parameter longint NUM = 64'd1)
    (input restart, input [63:0] acc_in, output mismatch);
  localparam integer W = $clog2(DEN + NUM + 1);
  wire [W-1:0] acc = acc_in[W-1:0];
  wire ce;
  // SPAN-HERE
  wire [W-1:0] o_sum = acc + W'(NUM);
  wire         o_ce  = !restart && (o_sum >= W'(DEN));
  wire [W-1:0] o_acc_n = restart ? '0 : o_ce ? o_sum - W'(DEN) : o_sum;
  assign mismatch = {ce, acc_n} != {o_ce, o_acc_n};
endmodule
module pitp #(parameter integer INC_VAL = 1, parameter integer MOD_VAL = 2)
    (input [63:0] ph_in, output mismatch);
  localparam integer PHASE_W = $clog2(MOD_VAL + 1);
  wire [PHASE_W-1:0] pit_phase = ph_in[PHASE_W-1:0];
  // SPAN-HERE
  wire [PHASE_W:0] pit_sum = {1'b0, pit_phase} + INC_VAL[PHASE_W-1:0];
  wire [PHASE_W:0] o_pit_diff = pit_sum - MOD_VAL[PHASE_W:0];
  wire o_pit_tick = (pit_sum >= MOD_VAL[PHASE_W:0]);
  wire [PHASE_W-1:0] o_pit_phase_n = o_pit_tick ? o_pit_diff[PHASE_W-1:0] : pit_sum[PHASE_W-1:0];
  assign mismatch = (pit_phase < PHASE_W'(MOD_VAL)) && {pit_tick, pit_phase_n} != {o_pit_tick, o_pit_phase_n};
endmodule
module m(input c31, restart, input [63:0] a, output mismatch);
  wire [7:0] mm;
  dce #(.DEN(64'd1000), .NUM31(64'd317), .NUM24(64'd213)) u0 (.c31(c31), .acc_in(a), .mismatch(mm[0]));
  dce #(.DEN(64'd34359738368), .NUM31(64'd8589934591), .NUM24(64'd6871947673)) u1 (.c31(c31), .acc_in(a), .mismatch(mm[1]));
  gpace #(.DEN(64'd126), .NUM(64'd1)) u2 (.restart(restart), .acc_in(a), .mismatch(mm[2]));
  gpace #(.DEN(64'd7), .NUM(64'd3)) u3 (.restart(restart), .acc_in(a), .mismatch(mm[3]));
  pitp #(.INC_VAL(256), .MOD_VAL(9375)) u4 (.ph_in(a), .mismatch(mm[4]));
  pitp #(.INC_VAL(1536), .MOD_VAL(15625)) u5 (.ph_in(a), .mismatch(mm[5]));
  assign mm[7:6] = 2'b00;
  assign mismatch = |mm;
endmodule
