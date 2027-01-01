// CPU bus response mux (memory vs I/O vs INTA) and per-epoch INTA rising-edge counter.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain with active-high synchronous `reset` (clears `inta_count`
//      and `z_inta_d` to 0 so each reset epoch starts cleanly). No parameters.
// 2. Handshake & Domain Semantics:
//    - Bus select inputs (levels): `z_io` selects the I/O bus; `zc_inta` is the CPU-domain INTA
//      select level; `z_inta` is the bridged platform-domain INTA level sampled for rising-edge
//      counting.
//    - Upstream response inputs & muxed outputs: `mem_cpu_ready`, `mem_cpu_resp_valid`,
//      `io_cpu_ready`, `io_cpu_resp_valid`, `inta_ready`, `z_ready`, and `z_resp_valid` are
//      1-cycle active-high pulses; `mem_cpu_dout`, `io_cpu_dout`, `inta_din`, and `z_din` are
//      data words valid on the corresponding response pulse.
//    - INTA edge telemetry: `z_inta_d` is the 1-cycle-delayed registered `z_inta` level;
//      `inta_pulse` is a 1-cycle combinational rising-edge pulse (`z_inta && !z_inta_d`) that
//      increments `inta_count` on the same `posedge clk`.
// 3. Latency & Mode Asymmetry:
//    - Response mux (`z_din`, `z_ready`, `z_resp_valid`): 0-cycle combinational latency with
//      strict priority `z_io` (I/O) > `zc_inta` (INTA) > memory.
//    - INTA valid asymmetry: when `!z_io && zc_inta`, BOTH `z_ready` and `z_resp_valid` are
//      driven from `inta_ready` (single-beat INTA vector ack); the memory and I/O arms pass
//      `*_ready` and `*_resp_valid` independently.
// 4. Packing & Valid Ranges:
//    - `mem_cpu_dout`, `io_cpu_dout`, `inta_din`, and `z_din` are 32-bit little-endian words
//      (on INTA, the 8-bit PIC vector rides in `inta_din[7:0]`).
//    - `inta_count[7:0]` is an unsigned counter in `0..255` (`8'h00..8'hFF`), saturating at
//      `8'hFF` per reset epoch.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_cpu_resp_mux (
    input  wire        clk,
    input  wire        reset,

    input  wire        z_io,
    input  wire        z_inta,
    input  wire        zc_inta,

    input  wire [31:0] mem_cpu_dout,
    input  wire        mem_cpu_ready,
    input  wire        mem_cpu_resp_valid,

    input  wire [31:0] io_cpu_dout,
    input  wire        io_cpu_ready,
    input  wire        io_cpu_resp_valid,

    input  wire [31:0] inta_din,
    input  wire        inta_ready,

    output reg  [31:0] z_din,
    output reg         z_ready,
    output reg         z_resp_valid,

    output wire [7:0]  inta_count,
    output wire        z_inta_d,
    output wire        inta_pulse
);

  reg [7:0] inta_count_r;
  reg       z_inta_d_r;

  always @(posedge clk) begin
    if (reset) begin
      z_inta_d_r   <= 1'b0;
      inta_count_r <= 8'd0;
    end else begin
      z_inta_d_r <= z_inta;
      if (z_inta && !z_inta_d_r && (inta_count_r != 8'hFF))
        inta_count_r <= inta_count_r + 8'd1;
    end
  end

  assign inta_count = inta_count_r;
  assign z_inta_d   = z_inta_d_r;
  assign inta_pulse = z_inta && !z_inta_d_r;

  always @* begin
    z_din        = mem_cpu_dout;
    z_ready      = mem_cpu_ready;
    z_resp_valid = mem_cpu_resp_valid;
    if (z_io) begin
      z_din        = io_cpu_dout;
      z_ready      = io_cpu_ready;
      z_resp_valid = io_cpu_resp_valid;
    end else if (zc_inta) begin
      z_din        = inta_din;
      z_ready      = inta_ready;
      z_resp_valid = inta_ready;
    end
  end

endmodule

`default_nettype wire
