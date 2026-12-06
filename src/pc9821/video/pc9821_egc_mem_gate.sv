`default_nettype none

module pc9821_egc_mem_gate (
    input wire clk,
    input wire reset,

    input wire egc_gate,
    input wire egc_gate_nx,
    input wire grcg_expand,
    input wire grcg_expand_nx,

    output wire gate
);

  reg gate_q;

  always @(posedge clk) begin
    if (reset) gate_q <= 1'b0;
    else       gate_q <= egc_gate_nx & grcg_expand_nx;
  end

  assign gate = gate_q;

`ifdef VERILATOR
  always @* if (!reset && (gate != (egc_gate & grcg_expand)))
    $fatal(1, "pc9821_egc_mem_gate: the registered gate is not the combinational EGC x GRCG gate this cycle");
`endif

endmodule

`default_nettype wire
