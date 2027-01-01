// 256 KiB (64K x 32-bit) byte-enabled dual-port GVRAM backing store.
//
// Port-group contract:
// 1. Clock/Reset: single clock clk, no reset (RAM contents and pipeline registers
//    start uninitialized; RDW bypass registers settle after 1 clock).
// 2. Handshake:
//    - Port A (a_addr, a_din, a_be, a_we -> a_dout): continuous synchronous read
//      with per-byte write enables (a_we & a_be[3:0]).
//    - Port B (b_addr -> b_dout): continuous synchronous read-only scanout port.
// 3. Latency & mode asymmetry:
//    - 1-cycle synchronous read latency on both Port A and Port B.
//    - Port A uses M10K no_rw_check (same-cycle write-to-a_dout is undefined).
//    - Port B provides explicit byte-lane read-during-write (RDW) forwarding via
//      rdw_hit_q/rdw_din_q/rdw_be_q when a_we && (a_addr == b_addr).
// 4. Packing & valid ranges: 64K x 32-bit (a_addr/b_addr [15:0] = {page, offset};
//    byte lanes [7:0]..[31:24] map to GVRAM planes 0..3).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_gvram_mem (
    input  wire        clk,

    input  wire [15:0] a_addr,
    input  wire [31:0] a_din,
    input  wire  [3:0] a_be,
    input  wire        a_we,
    output reg  [31:0] a_dout,

    input  wire [15:0] b_addr,
    output wire [31:0] b_dout
);

  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] mem0 [0:65535];
  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] mem1 [0:65535];
  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] mem2 [0:65535];
  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] mem3 [0:65535];

  wire        wr_any  = a_we;
  wire  [3:0] lane_we = {4{wr_any}} & a_be;

  always @(posedge clk) begin
    if (lane_we[0]) mem0[a_addr] <= a_din[ 7: 0];
    if (lane_we[1]) mem1[a_addr] <= a_din[15: 8];
    if (lane_we[2]) mem2[a_addr] <= a_din[23:16];
    if (lane_we[3]) mem3[a_addr] <= a_din[31:24];
    a_dout <= {mem3[a_addr], mem2[a_addr], mem1[a_addr], mem0[a_addr]};
  end

  reg  [31:0] b_rd;
  reg         rdw_hit_q;
  reg  [31:0] rdw_din_q;
  reg   [3:0] rdw_be_q;

  wire rdw_hit = a_we && (a_addr == b_addr);

  always @(posedge clk) begin
    b_rd <= {mem3[b_addr], mem2[b_addr], mem1[b_addr], mem0[b_addr]};
  end

  always @(posedge clk) begin
    rdw_hit_q <= rdw_hit;
    rdw_din_q <= a_din;
    rdw_be_q  <= a_be;
  end

  assign b_dout = rdw_hit_q
                ? { rdw_be_q[3] ? rdw_din_q[31:24] : b_rd[31:24],
                    rdw_be_q[2] ? rdw_din_q[23:16] : b_rd[23:16],
                    rdw_be_q[1] ? rdw_din_q[15: 8] : b_rd[15: 8],
                    rdw_be_q[0] ? rdw_din_q[ 7: 0] : b_rd[ 7: 0] }
                : b_rd;

endmodule

`default_nettype wire
