// CPU reset hold, memory-ready latch, and synchronized release gate.
//
// Port contract:
// - Clock / reset: single `clk` domain; active-high synchronous `reset` input (must be
//   asserted at startup to initialize `sdram_ready`, `hold`, and `release_sync`, which
//   have no power-up initializers). Output `cpu_reset_n` is active-low and synchronized
//   via a 2-stage shift register (`release_sync[1]`) for an asynchronous-reset CPU consumer.
// - Handshake: active-high level control inputs — `cpu_run` (run permit),
//   `hps_apply_reset` and `cpu_reset_req` (reset triggers with identical behavior),
//   `mem_busy` (memory init/busy status), and `cpu_drain_busy` (pre-reset transaction
//   drain status); registered active-low `cpu_reset_n` output.
// - Latency / mode asymmetry: `sdram_ready` clears on `reset` and latches sticky `1` on
//   the first `!reset && !mem_busy` cycle. Asserting `reset`, `hps_apply_reset`,
//   `!cpu_run`, `!sdram_ready`, or `cpu_reset_req` reloads `hold <= HOLD_CYCLES` and
//   synchronously asserts `cpu_reset_n = 0` (`release_sync <= 2'b00`) on the next `clk`
//   edge. Once all reset causes are clear and `sdram_ready == 1`, `hold` counts down for
//   `HOLD_CYCLES` cycles, `cpu_drain_busy` gates release only while `cpu_reset_n == 0`
//   (never re-asserts reset once running), and `release_sync` shifts two `1`s (`+2` cycles),
//   giving `HOLD_CYCLES + 2` cycles total release latency.
// - Packing / valid ranges: all ports 1-bit; `HOLD_CYCLES[3:0]` in 0..15 (default 4'hF).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_cpu_reset_gate #(
    parameter [3:0] HOLD_CYCLES = 4'hF
) (
    input  wire clk,
    input  wire reset,
    input  wire cpu_run,
    input  wire hps_apply_reset,
    input  wire cpu_reset_req,
    input  wire mem_busy,
    input  wire cpu_drain_busy,
    output wire cpu_reset_n
);

  reg sdram_ready;
  always @(posedge clk) begin
    if (reset) sdram_ready <= 1'b0;
    else if (!mem_busy) sdram_ready <= 1'b1;
  end

  reg [3:0] hold;
  always @(posedge clk) begin
    if (reset || hps_apply_reset || !cpu_run || !sdram_ready) hold <= HOLD_CYCLES;
    else if (cpu_reset_req) hold <= HOLD_CYCLES;
    else if (hold != 4'd0) hold <= hold - 4'd1;
  end

  /* verilator lint_off SYNCASYNCNET */  // release_sync[1] drives z486's asynchronous reset_n
  reg [1:0] release_sync;
  /* verilator lint_on SYNCASYNCNET */
  // Hold reset release until any pre-reset CPU memory read/passthrough drains; never re-assert reset once running.
  wire drain_block = !release_sync[1] && cpu_drain_busy;
  wire release_ok  = !reset && cpu_run && !hps_apply_reset && !cpu_reset_req &&
                     (hold == 4'd0) && sdram_ready && !drain_block;
  always @(posedge clk) begin
    if (reset || !release_ok) release_sync <= 2'b00;
    else                      release_sync <= {release_sync[0], 1'b1};
  end
  assign cpu_reset_n = release_sync[1];

endmodule

`default_nettype wire
