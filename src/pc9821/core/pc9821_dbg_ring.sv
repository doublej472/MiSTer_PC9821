// Single-clock byte ring buffer with record-headroom backpressure hint.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`; no reset port (power-up-initialized state only:
//      `wp`, `rp`, `qv` start at 0; `q` and `mem` are written before read).
// 2. Handshake Type:
//    - Input: strobe + headroom hint (`push`, `din`, `room`). `push` writes `din` on
//      `posedge clk` without gating; producer must never push into a full ring (`$fatal` in
//      simulation).
//    - Output: valid/accept (`log_we`, `log_byte`, `log_accept`). `log_we` and `log_byte`
//      hold steady until `log_accept` is sampled high on `posedge clk`.
// 3. Latency / Mode Asymmetry:
//    - Headroom guarantee: `room` is high iff `(wp - rp) <= (DEPTH - MAX_REC)`, guaranteeing
//      at least `MAX_REC` consecutive `push` cycles can complete without overflow even if the
//      consumer does not drain during that burst.
//    - Drain throughput: output uses a 1-byte holding register (`q`/`qv`) that clears on
//      `qv && log_accept` and refills on a subsequent cycle when `!qv && (rp != wp)`, so
//      maximum sustained output throughput is 1 byte per 2 `clk` cycles (2-cycle push-to-out
//      latency into an empty ring).
// 4. Packing / Valid Ranges:
//    - Parameters: `AW >= 1` (`DEPTH = 1 << AW`) and `0 < MAX_REC < DEPTH` (both
//      elaboration-guarded; prevents `ROOM_MAX` underflow disabling backpressure).
//    - `din` / `log_byte` are raw 8-bit bytes transferred in strict FIFO order.
`timescale 1ns / 1ps
`default_nettype none
/* verilator lint_off PROCASSINIT */
module pc9821_dbg_ring #(
    parameter integer AW = 11,
    parameter integer MAX_REC = 40
) (
    input  wire       clk,
    input  wire       push,
    input  wire [7:0] din,
    output wire       room,
    output wire [7:0] log_byte,
    output wire       log_we,
    input  wire       log_accept
);
  localparam integer DEPTH = 1 << AW;
  generate if (AW < 1) begin : g_bad_aw
    pc9821_dbg_ring_requires_aw_ge_1 bad_aw ();
  end endgenerate
  generate if (MAX_REC <= 0 || MAX_REC >= DEPTH) begin : g_bad_max_rec
    pc9821_dbg_ring_requires_max_rec_in_range bad_max_rec ();
  end endgenerate
  (* ramstyle = "M10K" *) reg [7:0] mem [0:DEPTH-1];
  reg [AW:0] wp = {(AW+1){1'b0}};
  reg [AW:0] rp = {(AW+1){1'b0}};
  wire [AW:0] used = wp - rp;
  localparam [AW:0] ROOM_MAX = (AW+1)'(DEPTH - MAX_REC);
  assign room = used <= ROOM_MAX;

  always @(posedge clk) if (push) begin
    mem[wp[AW-1:0]] <= din;
    wp <= wp + 1'b1;
  end

  reg [7:0] q;
  reg       qv = 1'b0;
  always @(posedge clk) begin
    if (!qv && rp != wp) begin q <= mem[rp[AW-1:0]]; rp <= rp + 1'b1; qv <= 1'b1; end
    else if (qv && log_accept) qv <= 1'b0;
  end
  assign log_byte = q;
  assign log_we   = qv;
  // synthesis translate_off
  always @(posedge clk)
    if (push && (used == (AW+1)'(DEPTH)))
      $fatal(1, "pc9821_dbg_ring: push into full ring (used == %0d)", DEPTH);
  // synthesis translate_on
endmodule
/* verilator lint_on PROCASSINIT */
`default_nettype wire
