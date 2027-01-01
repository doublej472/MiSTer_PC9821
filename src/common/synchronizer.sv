// SPDX-License-Identifier: BSD-2-Clause
// Copyright (c) 2014, Aleksander Osman, and the ao486_MiSTer contributors.
// From ao486_MiSTer rtl/common/synchronizer.sv
// (https://github.com/MiSTer-devel/ao486_MiSTer). Licence text: NOTICE, part 4.

// Port-group contract:
//   1. Clock / reset: `clk` is the destination clock domain; `in` is asynchronous to `clk`.
//      Resetless: internal 2-FF chain (`sync_regs`) powers up to `'0`, so `out` starts at `'0`.
//   2. Handshake: level/toggle 2-FF metastability synchronizer (no backpressure or handshake).
//      Source transitions must remain stable long enough to be sampled by `clk`; single-cycle
//      pulses from a faster source clock can be missed.
//   3. Latency / mode asymmetry: 2 `clk` rising edges (plus up to 1 `clk` cycle sampling phase)
//      from an `in` transition to `out`.
//   4. Packing / valid ranges: `DATA_WIDTH >= 1` (enforced by elaboration guard). WARNING: each
//      bit is synchronized independently with no cross-bit skew guarantee; `DATA_WIDTH > 1` is
//      safe ONLY for independent 1-bit signals or Gray-coded vectors — never for coherent multi-bit
//      binary values (use `cdc_vector_handshake_continuous` or an async FIFO instead).

`timescale 1ns / 1ps

`default_nettype none

module synchronizer #(
    parameter DATA_WIDTH = 1
) (
    input clk,   // clock domain of out
    input [DATA_WIDTH-1:0] in,
    output reg [DATA_WIDTH-1:0] out
);
  generate
    if (DATA_WIDTH < 1) begin : g_bad_width
      synchronizer_requires_data_width_ge_1 bad_width ();
    end
  endgenerate

  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) logic [1:0] [DATA_WIDTH-1:0] sync_regs = 0;

  always_ff @(posedge clk)
    {sync_regs[1], sync_regs[0]} <= {sync_regs[0], in};

  always_comb out = sync_regs[1];
endmodule

`default_nettype wire
