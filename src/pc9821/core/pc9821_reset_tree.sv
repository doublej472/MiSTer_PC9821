// N registered copies of the platform reset, one per block, each equal to $past(reset).

`default_nettype none

module pc9821_reset_tree #(
    parameter int N = 1
) (
    input  wire         clk,
    input  wire         reset,
    output wire [N-1:0] q
);

  /* verilator lint_off PROCASSINIT */
  (* preserve, altera_attribute = "-name DONT_MERGE_REGISTER ON" *) reg [N-1:0] q_r = {N{1'b1}};
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) q_r <= {N{reset}};
  assign q = q_r;

endmodule

`default_nettype wire
