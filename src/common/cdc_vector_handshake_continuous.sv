// SPDX-License-Identifier: BSD-2-Clause
// Copyright (c) 2014, Aleksander Osman, and the ao486_MiSTer contributors.
// From ao486_MiSTer rtl/common/cdc_vector_handshake_continuous.sv
// (https://github.com/MiSTer-devel/ao486_MiSTer). Licence text: NOTICE, part 4.

/*
Can be used in place of asynchronous FIFO for applications with infrequent transitions
to pass vector across CDC. Continuously passes value across but holds current value for
single bit synchronized handshaking feedback loop. Works for both fast->slow and
slow->fast clock differences.

Port-group contract:
  1. Clock / reset: dual asynchronous clocks (`clk_in` source domain, `clk_out` destination domain).
     Resetless: internal hold, handshake, and output registers (`data_out_r`) power up to `'0` and
     persist across system reset (any in-flight transfer continues to completion), so `data_out`
     starts at `'0` until the first handshake completes.
  2. Handshake: continuous closed-loop request/acknowledge CDC (coalescing, non-lossless). `data_in`
     is sampled into `data_hold_clk_in` when `!new_value_clk_in && !ack_clk_in` and held constant
     while synchronized across to `clk_out`. Fast pulses or intermediate transitions changing faster
     than one round-trip are coalesced/dropped; only a settled value is guaranteed to arrive.
  3. Latency / mode asymmetry: forward latency is 2..3 `clk_out` edges after `new_value_clk_in`
     rises (2-FF `new_value_sync` + `data_out_r` capture, plus sampling phase); full round-trip
     latency >= 2 `clk_out` + 2 `clk_in` cycles per transfer. `data_out` updates atomically on
     `clk_out` without bit tearing once STA/SDC bounds data skew.
  4. Packing / valid ranges & STA requirement: `DATA_WIDTH >= 1` opaque vector (enforced by
     elaboration guard). Mandatory STA/SDC constraint: constrain `data_hold_clk_in -> data_out_r`
     with `set_net_delay -max` and `set_max_skew` (or `set_max_delay` when clocks are not in
     exclusive groups) shorter than the 2-FF `new_value_sync` latency so all vector bits settle
     before `new_value_clk_out` captures them.
*/
`timescale 1ns / 1ps
`default_nettype none

module cdc_vector_handshake_continuous #(
    parameter DATA_WIDTH = 0
) (
    input wire clk_in,
    input wire clk_out,
    input wire [DATA_WIDTH-1:0] data_in,
    output logic [DATA_WIDTH-1:0] data_out
);
  generate if (DATA_WIDTH < 1) begin : g_bad_width
    cdc_vector_handshake_continuous_requires_data_width_ge_1 bad_width ();
  end endgenerate

  logic [DATA_WIDTH-1:0] data_hold_clk_in = '0;
  logic [DATA_WIDTH-1:0] data_out_r = '0;
  logic new_value_clk_in = 1'b0;
  logic new_value_clk_out;
  logic ack_clk_in;

  assign data_out = data_out_r;

  always_ff @(posedge clk_in)
    if (ack_clk_in)
      new_value_clk_in <= 1'b0;
    else if (!new_value_clk_in) begin
      new_value_clk_in <= 1'b1;
      data_hold_clk_in <= data_in;
    end

  synchronizer #(.DATA_WIDTH(1)) new_value_sync (
      .clk(clk_out),
      .in(new_value_clk_in),
      .out(new_value_clk_out)
  );

  synchronizer #(.DATA_WIDTH(1)) ack_sync (
      .clk(clk_in),
      .in(new_value_clk_out),
      .out(ack_clk_in)
  );

  always_ff @(posedge clk_out)
    if (new_value_clk_out)
      data_out_r <= data_hold_clk_in;
endmodule
`default_nettype wire
