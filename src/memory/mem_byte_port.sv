// Byte-addressed window adapter onto a 32-bit single-word SDRAM port.
// Combinational on requests and responses (zero added cycles); latches only the 2-bit read byte lane.
//
// Port-group contract:
//   1. Clock / reset: single clock `clk`; active-high synchronous `reset` clears the internal read-lane
//      register `rd_lane_q` only. `sdram_valid` is a combinational passthrough of `req_valid` (not gated
//      by `reset`), so the client must hold `req_valid == 0` during reset if downstream requires it.
//   2. Handshake: combinational zero-cycle valid/ready passthrough (`sdram_valid = req_valid`,
//      `req_ready = sdram_ready`). Client holds request signals and `base_addr` stable until `req_ready`.
//      At most one read may be in flight at a time, and `sdram_resp_valid` must arrive >= 1 cycle after
//      read acceptance (enforced in simulation).
//   3. Latency / mode asymmetry: 0 added request or response cycles. `resp_valid`/`resp_rdata` are
//      read-only (writes produce no `resp_valid`). `rd_lane_q` latches `req_addr[1:0]` on each accepted
//      read and holds that lane selection until the next accepted read.
//   4. Packing / valid ranges: `2 <= AW <= 27` (enforced by elaboration guard). When `AW < 27`,
//      `base_addr[AW-1:0]` must be 0 whenever `req_valid` is asserted; when `AW == 27`, `base_addr` is
//      ignored. Little-endian lane order: lane `req_addr[1:0]` maps to `sdram_dout[lane*8 +: 8]`; writes
//      replicate `req_wdata` across all 4 lanes with `sdram_be = 4'b0001 << req_addr[1:0]`; reads drive
//      `sdram_be = 4'b1111`. `sdram_addr[1:0]` passes `req_addr[1:0]` through unmasked (downstream 32-bit
//      word port ignores `[1:0]`).

`timescale 1ns / 1ps
`default_nettype none

module mem_byte_port #(
    parameter integer AW = 15  // local byte-address width (window = 2^AW bytes, 2 <= AW <= 27)
) (
    input  wire          clk,
    input  wire          reset,

    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [26:0]   base_addr,  // 2^AW-aligned SDRAM base; bits [26:AW] are used
    /* verilator lint_on UNUSEDSIGNAL */

    // Byte-wide client interface
    input  wire          req_valid,
    output wire          req_ready,
    input  wire          req_write,
    input  wire [AW-1:0] req_addr,
    input  wire  [7:0]   req_wdata,
    output wire  [7:0]   resp_rdata,
    output wire          resp_valid,

    // Single-word 32-bit SDRAM channel
    output wire          sdram_valid,
    input  wire          sdram_ready,
    output wire          sdram_write,
    output wire [26:0]   sdram_addr,
    output wire [31:0]   sdram_din,
    input  wire [31:0]   sdram_dout,
    input  wire          sdram_resp_valid,
    output wire  [3:0]   sdram_be
);

  generate
    if (AW < 2 || AW > 27) begin : gen_aw_check
      mem_byte_port_aw_out_of_range aw_check ();
    end
    if (AW == 27) begin : gen_full_addr
      assign sdram_addr = req_addr;
    end else begin : gen_window_addr
      assign sdram_addr = {base_addr[26:AW], req_addr};
    end
  endgenerate

  assign sdram_valid = req_valid;
  assign req_ready   = sdram_ready;
  assign sdram_write = req_write;
  assign sdram_din   = {4{req_wdata}};
  assign sdram_be    = req_write ? (4'b0001 << req_addr[1:0]) : 4'b1111;

  reg [1:0] rd_lane_q;
  always @(posedge clk) begin
    if (reset) begin
      rd_lane_q <= 2'd0;
    end else if (req_valid && req_ready && !req_write) begin
      rd_lane_q <= req_addr[1:0];
    end
  end

  assign resp_rdata = sdram_dout[{rd_lane_q, 3'b000} +: 8];
  assign resp_valid = sdram_resp_valid;

  // synthesis translate_off
  generate
    if (AW < 27) begin : g_base_align_check
      always @(posedge clk) begin
        if (!reset && req_valid && (base_addr[AW-1:0] != {AW{1'b0}}))
          $fatal(1, "mem_byte_port: base_addr=%07x is not 2^%0d-byte aligned", base_addr, AW);
      end
    end
  endgenerate

  reg rd_inflight_q;
  wire rd_accept = req_valid && req_ready && !req_write;
  always @(posedge clk) begin
    if (reset) begin
      rd_inflight_q <= 1'b0;
    end else begin
      if (rd_accept && rd_inflight_q && !sdram_resp_valid)
        $fatal(1, "mem_byte_port: second read accepted while previous read is still in flight");
      if (rd_accept && sdram_resp_valid && !rd_inflight_q)
        $fatal(1, "mem_byte_port: same-cycle read response violates >=1 cycle latency contract");
      else if (sdram_resp_valid && !rd_inflight_q)
        $fatal(1, "mem_byte_port: unexpected sdram_resp_valid with no read in flight");
      rd_inflight_q <= rd_accept ? 1'b1 : (sdram_resp_valid ? 1'b0 : rd_inflight_q);
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
