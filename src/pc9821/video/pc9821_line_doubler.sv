// Sends each 24 kHz line twice at twice the dot rate to the analog VGA port. A line too long for a slot passes
// unchanged.
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk, active-high synchronous rst (resets write/read state,
//    clears active=0, sets clean=!POOL, outputs bypass). SLOT_AW >= 1 (guarded at elaboration; slot
//    capacity = 2^SLOT_AW samples). POOL=1 uses external shared 2x(2^SLOT_AW)x27-bit RAM via pool_*;
//    POOL=0 uses private internal RAM and ties pool_we=0.
// 2. Handshake:
//    - Input video (r_in/g_in/b_in/hs_in/vs_in/de_in): sampled on ce. ce2 clocks doubled replay at
//      an exact 2:1 ratio to ce; ce MUST be a subset of ce2 (!rst && ce && !ce2 triggers sim-only
//      $fatal).
//    - Shared pool port (POOL=1, POOL_AW=SLOT_AW+1, POOL_DW=27, POOL_LATENCY=1):
//        * Ownership: pool_own=1 assigns the external 2x(2^SLOT_AW)x27b bank pool to the doubler;
//          pool_we = POOL & pool_own & we qualifies valid pool_waddr/pool_wdata (caller must still
//          arbitrate pool_own cleanly across mode switches). Dropping pool_own (held low >= 1 clk)
//          immediately forces bypass (doubling=0 via active_eff, pool_we=0 via pool_own gating),
//          clears active and clean on posedge clk (enforced by sim-only $fatal), and requires a
//          full clean line after pool_own returns.
//        * Read latency: pool_raddr -> pool_q MUST have exact POOL_LATENCY = 1 clk registered
//          latency.
// 3. Latency & mode asymmetry:
//    - Bypass (doubling=0): 0-clock combinational pass-through (r_out..ce_out = r_in..ce).
//    - Doubled (doubling=1): 1 source line + 1 clk registered output latency (d_*); replays each
//      stored line twice at ce2 rate (hold VSYNC constant across the second copy).
//    - en, line_count, and line_fits (~wovf) are latched once per input line on falling hs_in
//      (line_ref) for the just-completed line, introducing a one-line latency: an empty line
//      (line_count == 0) or a line exceeding 2^SLOT_AW samples (wovf == 1) continues outputting
//      the previous line's active state while being captured, and the FOLLOWING line bypasses
//      (doubling = 0).
// 4. Packing & valid ranges:
//    - hs_in, vs_in, hs_out, vs_out are ACTIVE-LOW; de_in, de_out, en, ce, ce2, doubling are ACTIVE-HIGH.
//    - pool_wdata / pool_q packing (27 bits): {vs_in[26], hs_in[25], de_in[24], r_in[23:16],
//      g_in[15:8], b_in[7:0]}; pool_waddr/pool_raddr = {slot[SLOT_AW], sample[SLOT_AW-1:0]}.
`timescale 1ns / 1ps

`default_nettype none

module pc9821_line_doubler #(
    parameter integer SLOT_AW = 10,
    parameter bit     POOL    = 1'b0
) (
    input            wire clk,
    input            wire rst,
    input            wire en,
    input            wire ce,
    input            wire ce2,
    input      wire [7:0] r_in,
    input      wire [7:0] g_in,
    input      wire [7:0] b_in,
    input            wire hs_in,
    input            wire vs_in,
    input            wire de_in,
    output     wire [7:0] r_out,
    output     wire [7:0] g_out,
    output     wire [7:0] b_out,
    output           wire hs_out,
    output           wire vs_out,
    output           wire de_out,
    output           wire ce_out,
    output           wire doubling,
    // POOL: the slots live in the interlacer's ring; pool_own is high while the doubler has them.
    input            wire pool_own,
    input     wire [26:0] pool_q,
    output           wire pool_we,
    output wire [SLOT_AW:0] pool_waddr,
    output    wire [26:0] pool_wdata,
    output wire [SLOT_AW:0] pool_raddr
);

  generate if (SLOT_AW < 1) begin : g_bad_slot_aw
    pc9821_line_doubler_requires_slot_aw_ge_1 bad_slot_aw ();
  end endgenerate

  localparam integer SLOT_AW_SAFE = (SLOT_AW >= 1) ? SLOT_AW : 1;
  localparam integer SLOT_SAMPLES = 1 << SLOT_AW_SAFE;
  localparam integer DW = 27;
  /* verilator lint_off UNUSEDPARAM */  // pool contract constants matching pc9821_interlacer
  localparam integer POOL_AW      = SLOT_AW_SAFE + 1;
  localparam integer POOL_DW      = DW;
  localparam integer POOL_LATENCY = 1;
  /* verilator lint_on UNUSEDPARAM */

  /* verilator lint_off PROCASSINIT */
  reg hs_q = 1'b1;
  wire line_ref = ce & hs_q & ~hs_in;

  reg              wslot = 1'b0;
  reg [SLOT_AW_SAFE:0]  wptr = '0;
  reg              wovf  = 1'b0;
  wire             w_full     = wptr[SLOT_AW_SAFE];
  wire [SLOT_AW_SAFE:0] line_count = wptr;
  wire             line_fits  = ~wovf;
  wire             we         = ce;
  wire [SLOT_AW_SAFE:0] waddr = line_ref ? {~wslot, {SLOT_AW_SAFE{1'b0}}} : {wslot, wptr[SLOT_AW_SAFE-1:0]};

  always @(posedge clk) begin
    if (rst) begin
      hs_q  <= 1'b1;
      wslot <= 1'b0;
      wptr  <= '0;
      wovf  <= 1'b0;
    end else if (ce) begin
      hs_q  <= hs_in;
      wslot <= line_ref ? ~wslot : wslot;
      wptr  <= line_ref ? (SLOT_AW_SAFE+1)'(1) : (w_full ? wptr : wptr + 1'd1);
      wovf  <= line_ref ? 1'b0 : (wovf | w_full);
    end
  end

  wire [DW-1:0] wdata = {vs_in, hs_in, de_in, r_in, g_in, b_in};
  wire [DW-1:0] q;

  reg              rslot = 1'b0;
  reg [SLOT_AW_SAFE-1:0] rptr = '0;
  reg              rcopy = 1'b1;
  reg [SLOT_AW_SAFE:0]  rlen  = '0;
  reg              active = 1'b0;
  reg              clean  = !POOL;
  /* verilator lint_on PROCASSINIT */
  wire [SLOT_AW_SAFE:0]  rptr_inc = {1'b0, rptr} + 1'd1;
  wire             r_last = (rlen == '0) | (rptr_inc == rlen);

  wire              rslot_n  = line_ref ? wslot : rslot;
  wire [SLOT_AW_SAFE-1:0] rptr_n  = line_ref ? '0 :
                               !ce2     ? rptr :
                               r_last   ? (rcopy ? rptr : '0) : rptr_inc[SLOT_AW_SAFE-1:0];
  wire              rcopy_n  = line_ref ? 1'b0 : (ce2 & r_last) ? 1'b1 : rcopy;
  wire [SLOT_AW_SAFE:0]  raddr    = {rslot_n, rptr_n};

  generate if (POOL) begin : g_pool
    assign q = pool_q;
  end else begin : g_mem
    reg [DW-1:0] mem [0:2*SLOT_SAMPLES-1];
    reg [DW-1:0] mq;
    always @(posedge clk) if (we) mem[waddr] <= wdata;
    always @(posedge clk) mq <= mem[raddr];
    assign q = mq;
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_pool = pool_own ^ (^pool_q);
    /* verilator lint_on UNUSEDSIGNAL */
  end endgenerate
  assign pool_we    = POOL & pool_own & we;
  assign pool_waddr = waddr[SLOT_AW:0];
  assign pool_wdata = wdata;
  assign pool_raddr = raddr[SLOT_AW:0];

  /* verilator lint_off PROCASSINIT */
  reg  [7:0] d_r = '0, d_g = '0, d_b = '0;
  reg        d_hs = 1'b1, d_vs = 1'b1, d_de = 1'b0, vs_hold = 1'b1, d_ce = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (rst) begin
      rslot   <= 1'b0;
      rptr    <= '0;
      rcopy   <= 1'b1;
      rlen    <= '0;
      active  <= 1'b0;
      clean   <= !POOL;
      d_ce    <= 1'b0;
      d_hs    <= 1'b1;
      d_vs    <= 1'b1;
      d_de    <= 1'b0;
      vs_hold <= 1'b1;
      d_r     <= '0;
      d_g     <= '0;
      d_b     <= '0;
    end else begin
      rslot  <= rslot_n;
      rptr   <= rptr_n;
      rcopy  <= rcopy_n;
      rlen   <= line_ref ? line_count : rlen;
      active <= (POOL & ~pool_own) ? 1'b0 :
                line_ref ? (en & line_fits & clean & (line_count != '0)) : active;
      clean  <= !POOL | ((line_ref | clean) & pool_own);
      d_ce   <= ce2;
      if (ce2) begin
        {d_hs, d_de, d_r, d_g, d_b} <= q[DW-2:0];
        d_vs    <= rcopy ? vs_hold : q[DW-1];
        vs_hold <= rcopy ? vs_hold : q[DW-1];
      end
    end
  end

  wire active_eff = active & (~POOL | pool_own);
  assign r_out    = active_eff ? d_r  : r_in;
  assign g_out    = active_eff ? d_g  : g_in;
  assign b_out    = active_eff ? d_b  : b_in;
  assign hs_out   = active_eff ? d_hs : hs_in;
  assign vs_out   = active_eff ? d_vs : vs_in;
  assign de_out   = active_eff ? d_de : de_in;
  assign ce_out   = active_eff ? d_ce : ce;
  assign doubling = active_eff;

  // synthesis translate_off
  reg pool_own_q;
  initial pool_own_q = 1'b0;
  always @(posedge clk) begin
    pool_own_q <= rst ? 1'b0 : pool_own;
    if (!rst && ce && ~ce2)
      $fatal(1, "pc9821_line_doubler: ce without ce2");
    if (!rst && POOL && !pool_own && (doubling || pool_we))
      $fatal(1, "pc9821_line_doubler: doubling or pool_we asserted without pool_own");
    if (!rst && POOL && !pool_own_q && (active || clean))
      $fatal(1, "pc9821_line_doubler: active or clean remained high after !pool_own cycle");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
