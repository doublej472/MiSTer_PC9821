// Multi-source framed byte multiplexer for debug log streams.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`; no reset port (power-up-initialized state only:
//      `locked`, `sel`, `last`, `left`, `typed` start at 0).
// 2. Handshake Type:
//    - Input lanes `0..N-1`: valid/accept (`in_we[i]` / `in_accept[i]`). Each producer must
//      hold `in_we[i]` and `in_byte[8*i +: 8]` stable until `in_we[i] && in_accept[i]`.
//    - Output stream: valid/accept (`out_we` / `out_accept`). `out_we` and `out_byte` are
//      combinationally forwarded from the selected input; `in_accept` depends combinationally
//      on `out_accept` (sink must not derive `out_accept` combinationally from `in_accept`).
// 3. Latency / Mode Asymmetry:
//    - 0-cycle combinational arbitration and byte pass-through; state updates on `posedge clk`
//      when `out_we && out_accept`.
//    - Unlocked: round-robin across `0..N-1` starting after `last`. Any accepted non-0xA5
//      byte passes through as a 1-byte transfer and advances `last`.
//    - Locked: accepting `0xA5` locks onto that lane until all `dbg_rec_len(type)` bytes of
//      the record are transferred. No-stall-mid-record contract: while locked, all other lanes
//      are masked (`have = in_we[sel]`), so a source stalling mid-record blocks all other lanes.
// 4. Packing / Valid Ranges:
//    - Parameter `N >= 1` (elaboration-guarded). `in_byte` packs lane `i` in `in_byte[8*i +: 8]`.
//    - Record framing: `0xA5 <type> <payload...>` with fixed per-type total length in
//      `dbg_rec_len` (5..34 bytes). An unknown `<type>` after `0xA5` is fatal in simulation
//      and falls back to length 2 (releasing the lock immediately after `<type>`) in synthesis.
`timescale 1ns / 1ps
`default_nettype none
/* verilator lint_off PROCASSINIT */
module pc9821_dbg_mux #(
    parameter integer N = 3
) (
    input  wire         clk,
    input  wire [8*N-1:0] in_byte,
    input  wire [N-1:0] in_we,
    output wire [N-1:0] in_accept,
    output wire [7:0]   out_byte,
    output wire         out_we,
    input  wire         out_accept
);
  import pc9821_dbg_pkg::*;

  generate if (N < 1) begin : g_bad_n
    pc9821_dbg_mux_requires_n_ge_1 bad_n ();
  end endgenerate

  localparam integer SW = (N <= 1) ? 1 : $clog2(N);
  reg            locked = 1'b0;
  reg  [SW-1:0]  sel    = {SW{1'b0}};
  reg  [SW-1:0]  last   = {SW{1'b0}};
  reg  [5:0]     left   = 6'd0;
  reg            typed  = 1'b0;

  reg            have;
  reg  [SW-1:0]  cur;
  /* verilator lint_off UNUSEDSIGNAL */
  integer        k, ci;
  /* verilator lint_on UNUSEDSIGNAL */
  always @* begin
    have = 1'b0;
    cur  = sel;
    ci   = 0;
    if (locked) begin
      cur  = sel;
      have = in_we[sel];
    end else begin
      for (k = 1; k <= N; k = k + 1) begin
        ci = (int'(last) + k) % N;
        if (!have && in_we[ci]) begin have = 1'b1; cur = SW'(ci); end
      end
    end
  end

  assign out_byte = in_byte[8*cur +: 8];
  assign out_we   = have;
  genvar g;
  generate for (g = 0; g < N; g = g + 1) begin : g_acc
    assign in_accept[g] = have && out_accept && (cur == g);
  end endgenerate

  always @(posedge clk) begin
    if (have && out_accept) begin
      if (!locked) begin
        if (out_byte == 8'hA5) begin locked <= 1'b1; sel <= cur; last <= cur; typed <= 1'b0; end
        else last <= cur;
      end else if (!typed) begin
        typed <= 1'b1;
        left  <= dbg_rec_len(out_byte) - 6'd2;
        if (dbg_rec_len(out_byte) <= 6'd2) locked <= 1'b0;
      end else begin
        left <= left - 6'd1;
        if (left == 6'd1) locked <= 1'b0;
      end
    end
  end
  // synthesis translate_off
  always @(posedge clk)
    if (have && out_accept && locked && !typed && (dbg_rec_len(out_byte) == 6'd2))
      $fatal(1, "pc9821_dbg_mux: unknown record type 0x%02x (default length 2)", out_byte);
  // synthesis translate_on
endmodule
/* verilator lint_on PROCASSINIT */
`default_nettype wire
