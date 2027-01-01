// N registered copies of an active-high synchronous reset, one per consumer, each equal to $past(reset).
//
// Port contract:
// - Clock / reset: single `clk` domain; `reset` is active-high and sampled synchronously.
//   Internal fanout registers power up to `{N{1'b1}}` (asserted reset until the first `clk`
//   edge samples `reset == 1'b0`).
// - Handshake: continuous 1-stage synchronous register replication with `preserve` /
//   `DONT_MERGE_REGISTER` synthesis attributes to prevent register collapsing.
// - Latency / mode asymmetry: fixed 1-cycle latency on both assertion and deassertion.
// - Packing / valid ranges: `N` >= 1 (elaboration-guarded); `q[N-1:0]` carries `N`
//   identical active-high copies of `$past(reset)`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_reset_tree #(
    parameter int N = 1
) (
    input  wire         clk,
    input  wire         reset,
    output wire [N-1:0] q
);

  generate
    if (N < 1) begin : g_bad_n
      pc9821_reset_tree_requires_n_ge_1 bad_n ();
    end
  endgenerate

  /* verilator lint_off PROCASSINIT */
  (* preserve, altera_attribute = "-name DONT_MERGE_REGISTER ON" *) reg [N-1:0] q_r = {N{1'b1}};
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) q_r <= {N{reset}};
  assign q = q_r;

endmodule

`default_nettype wire
