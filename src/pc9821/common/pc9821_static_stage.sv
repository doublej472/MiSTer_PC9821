`default_nettype none

// pc9821_static_stage: DEPTH free-running registers on an input that is static at its consumer;
// in simulation, d must have held for the DEPTH cycles before each chk_en strobe.
module pc9821_static_stage #(
    parameter integer W     = 1,
    parameter integer DEPTH = 1
) (
    input  wire         clk,
    input  wire [W-1:0] d,
    output wire [W-1:0] q,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire         chk_en
    /* verilator lint_on UNUSEDSIGNAL */
);

  wire [W-1:0] tap [0:DEPTH];
  assign tap[0] = d;
  genvar k;
  generate
    for (k = 0; k < DEPTH; k = k + 1) begin : g_stage
      reg [W-1:0] r;
      initial r = {W{1'b0}};
      always @(posedge clk) r <= tap[k];
      assign tap[k + 1] = r;
    end
  endgenerate
  assign q = tap[DEPTH];

  // synthesis translate_off
  reg [W-1:0] hist [0:DEPTH-1];
  integer     seen;
  initial seen = 0;
  integer     i;
  always @(posedge clk) begin
    if (chk_en) begin
      if (seen < DEPTH)
        $fatal(1, "pc9821_static_stage %m: consumed %0d cycle(s) after power-up, before its %0d-cycle settle",
               seen, DEPTH);
      for (i = 0; i < DEPTH; i = i + 1)
        if (hist[i] != d)
          $fatal(1, "pc9821_static_stage %m: consumed with d %0h, which was %0h %0d cycle(s) earlier (DEPTH %0d): the input was not static",
                 d, hist[i], i + 1, DEPTH);
    end
    for (i = DEPTH - 1; i > 0; i = i - 1) hist[i] <= hist[i - 1];
    hist[0] <= d;
    if (seen < DEPTH) seen <= seen + 1;
  end
  // synthesis translate_on

endmodule

`default_nettype wire
