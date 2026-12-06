// SPAN: src/pc9821/core/pc9821_iobus.sv | localparam [31:0] ARTIC_HZ = | wire [ARTIC_W-1:0] artic_wrap =
// PLANT: localparam integer ARTIC_TH = ARTIC_MOD - ARTIC_INC; => localparam integer ARTIC_TH = ARTIC_MOD - ARTIC_INC + 1;
// PLANT: wire [ARTIC_W-1:0] artic_wrap = artic_phase + ARTIC_ADJ; => wire [ARTIC_W-1:0] artic_wrap = artic_phase - ARTIC_ADJ;
// Equivalence: pc9821_iobus ARTIC phase step, compare-then-add against add-then-compare.
module at #(parameter integer SYS_CLOCK_HZ = 90_000_000) (input [15:0] ph, output mismatch);
  wire [15:0] dbg_artic_hi;
  // SPAN-HERE
  always @* artic_phase = ph[ARTIC_W-1:0];
  always @* artic_cnt = 32'd0;
  wire [ARTIC_W:0]   o_sum  = {1'b0, artic_phase} + ARTIC_INC[ARTIC_W-1:0];
  wire               o_tick = (o_sum >= ARTIC_MOD[ARTIC_W:0]);
  wire [ARTIC_W-1:0] o_wrap = o_sum[ARTIC_W-1:0] - ARTIC_MOD[ARTIC_W-1:0];
  wire [ARTIC_W-1:0] o_next = o_tick ? o_wrap : o_sum[ARTIC_W-1:0];
  wire [ARTIC_W-1:0] n_next = artic_tick ? artic_wrap : artic_sum[ARTIC_W-1:0];
  assign mismatch = (ph[15:ARTIC_W] == 0) && (artic_tick != o_tick || n_next != o_next);
endmodule
module m(input [15:0] ph, output mismatch);
  wire m90, m50, m80, m100;
  at #(.SYS_CLOCK_HZ(90_000_000))  u90  (.ph(ph), .mismatch(m90));
  at #(.SYS_CLOCK_HZ(50_000_000))  u50  (.ph(ph), .mismatch(m50));
  at #(.SYS_CLOCK_HZ(80_000_000))  u80  (.ph(ph), .mismatch(m80));
  at #(.SYS_CLOCK_HZ(100_000_000)) u100 (.ph(ph), .mismatch(m100));
  assign mismatch = m90 || m50 || m80 || m100;
endmodule
