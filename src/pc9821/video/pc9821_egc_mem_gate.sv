// Registered lookahead EGC x GRCG memory-enable gate: *_nx inputs MUST carry the
// next-cycle values of egc_gate/grcg_expand, and reset clears gate to 1'b0.
//
// Port-group contract:
// 1. Clock/Reset: single clock clk, active-high synchronous reset (resets gate=0).
// 2. Handshake: synchronous lookahead register (egc_gate_nx & grcg_expand_nx -> gate);
//    egc_gate/grcg_expand are assertion-checked current-cycle mirrors.
// 3. Latency & mode asymmetry: 1 cycle from *_nx to gate; 0-cycle effective latency
//    relative to egc_gate & grcg_expand (asserted every !reset cycle).
// 4. Packing & valid ranges: all data ports are 1-bit active-high enables.

`timescale 1ns / 1ps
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

  // synthesis translate_off
  always @* if (!reset && (gate != (egc_gate & grcg_expand)))
    $fatal(1, "pc9821_egc_mem_gate: the registered gate is not the combinational EGC x GRCG gate this cycle");
  // synthesis translate_on

endmodule

`default_nettype wire
