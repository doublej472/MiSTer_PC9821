// Non-lossless coalescing req/ack toggle CDC for a coherent multi-bit word across clock domains.
//
// Port-group contract:
//   1. Clock / reset / parameters: two independent clock domains — `clk_in` (source) and `clk_out`
//      (destination). Resetless: internal holding/output registers and toggle synchronizers power
//      up to `'0` and persist across system reset (any in-flight transfer completes).
//      `DATA_WIDTH >= 1` (default `40`, elaboration-guarded).
//   2. Handshake: free-running coalescing req/ack toggle (no backpressure or valid strobe). When
//      idle (`req_clk_in == ack_clk_in`) and `data_in != data_hold_clk_in`, `clk_in` latches
//      `data_in` and toggles `req_clk_in`; `clk_out` captures the stable held word into `data_out`
//      on each synchronized toggle edge and acknowledges back to `clk_in`. Intermediate `data_in`
//      transitions occurring while a transfer is in flight are coalesced (skipped), NOT queued.
//   3. Latency / mode asymmetry: destination observes a launched word after 2..3 `clk_out` cycles
//      (2-FF `req_sync` + 1 capture register); source cannot launch another change until the full
//      req+ack round-trip completes (2..3 `clk_out` cycles + 2..3 `clk_in` cycles). All bits of
//      `data_out` update coherently from a single `clk_in` snapshot once STA/SDC bounds data skew.
//   4. Packing / valid ranges & STA requirement: opaque `DATA_WIDTH`-bit vector (`DATA_WIDTH >= 1`).
//      Mandatory STA/SDC constraint: constrain `data_hold_clk_in -> data_out_q` with
//      `set_net_delay -max` and `set_max_skew` shorter than the 2-FF `req_sync` latency (e.g.
//      <= 1 `clk_sys` period; note `set_net_delay`/`set_max_skew` stay enforced even across
//      `set_clock_groups -exclusive`, whereas `set_max_delay` is overridden) so every bit of
//      `data_hold_clk_in` settles before `req_clk_out != req_seen` captures it.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_sample_cdc #(
    parameter integer DATA_WIDTH = 40
) (
    input  wire                  clk_in,
    input  wire                  clk_out,
    input  wire [DATA_WIDTH-1:0] data_in,
    output wire [DATA_WIDTH-1:0] data_out
);
  generate
    if (DATA_WIDTH < 1) begin : g_bad_width
      pc9821_sample_cdc_requires_data_width_ge_1 u_err ();
    end
  endgenerate
  /* verilator lint_off PROCASSINIT */
  reg [DATA_WIDTH-1:0] data_hold_clk_in = '0;
  reg                  req_clk_in       = 1'b0;
  reg [DATA_WIDTH-1:0] data_out_q       = '0;
  reg                  req_seen         = 1'b0;
  /* verilator lint_on PROCASSINIT */
  wire req_clk_out;
  wire ack_clk_in;

  synchronizer #(.DATA_WIDTH(1)) req_sync (
      .clk(clk_out),
      .in (req_clk_in),
      .out(req_clk_out)
  );

  synchronizer #(.DATA_WIDTH(1)) ack_sync (
      .clk(clk_in),
      .in (req_seen),
      .out(ack_clk_in)
  );

  always @(posedge clk_in)
    if ((req_clk_in == ack_clk_in) && (data_in != data_hold_clk_in)) begin
      data_hold_clk_in <= data_in;
      req_clk_in       <= ~req_clk_in;
    end

  always @(posedge clk_out) begin
    req_seen <= req_clk_out;
    if (req_clk_out != req_seen)
      data_out_q <= data_hold_clk_in;
  end

  assign data_out = data_out_q;
endmodule

`default_nettype wire
