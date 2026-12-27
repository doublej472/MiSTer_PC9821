// Sends each 24 kHz line twice at twice the dot rate to the analog VGA port. A line too long for a slot passes
// unchanged.
`timescale 1ns / 1ps

module pc9821_line_doubler #(
    parameter integer SLOT_AW = 10,
    parameter bit     POOL    = 1'b0
) (
    input            clk,
    input            en,
    input            ce,
    input            ce2,
    input      [7:0] r_in,
    input      [7:0] g_in,
    input      [7:0] b_in,
    input            hs_in,
    input            vs_in,
    input            de_in,
    output     [7:0] r_out,
    output     [7:0] g_out,
    output     [7:0] b_out,
    output           hs_out,
    output           vs_out,
    output           de_out,
    output           ce_out,
    output           doubling,
    // POOL: the slots live in the interlacer's ring; pool_own is high while the doubler has them.
    input            pool_own,
    input     [26:0] pool_q,
    output           pool_we,
    output [SLOT_AW:0] pool_waddr,
    output    [26:0] pool_wdata,
    output [SLOT_AW:0] pool_raddr
);

  localparam integer SLOT_SAMPLES = 1 << SLOT_AW;
  localparam integer DW = 27;

  /* verilator lint_off PROCASSINIT */
  reg hs_q = 1'b1;
  wire line_ref = ce & hs_q & ~hs_in;

  reg              wslot = 1'b0;
  reg [SLOT_AW:0]  wptr = '0;
  reg              wovf  = 1'b0;
  wire             w_full     = wptr[SLOT_AW];
  wire [SLOT_AW:0] line_count = wptr;
  wire             line_fits  = ~wovf;
  wire             we         = ce;
  wire [SLOT_AW:0] waddr      = line_ref ? {~wslot, {SLOT_AW{1'b0}}} : {wslot, wptr[SLOT_AW-1:0]};

  always @(posedge clk) begin
    if (ce) begin
      hs_q  <= hs_in;
      wslot <= line_ref ? ~wslot : wslot;
      wptr  <= line_ref ? (SLOT_AW+1)'(1) : (w_full ? wptr : wptr + 1'd1);
      wovf  <= line_ref ? 1'b0 : (wovf | w_full);
    end
  end

  wire [DW-1:0] wdata = {vs_in, hs_in, de_in, r_in, g_in, b_in};
  wire [DW-1:0] q;

  reg              rslot = 1'b0;
  reg [SLOT_AW-1:0] rptr = '0;
  reg              rcopy = 1'b1;
  reg [SLOT_AW:0]  rlen  = '0;
  reg              active = 1'b0;
  reg              clean  = !POOL;
  /* verilator lint_on PROCASSINIT */
  wire [SLOT_AW:0]  rptr_inc = {1'b0, rptr} + 1'd1;
  wire             r_last = (rlen == '0) | (rptr_inc == rlen);

  wire              rslot_n  = line_ref ? wslot : rslot;
  wire [SLOT_AW-1:0] rptr_n  = line_ref ? '0 :
                               !ce2     ? rptr :
                               r_last   ? (rcopy ? rptr : '0) : rptr_inc[SLOT_AW-1:0];
  wire              rcopy_n  = line_ref ? 1'b0 : (ce2 & r_last) ? 1'b1 : rcopy;
  wire [SLOT_AW:0]  raddr    = {rslot_n, rptr_n};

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
  assign pool_we    = we;
  assign pool_waddr = waddr;
  assign pool_wdata = wdata;
  assign pool_raddr = raddr;

  /* verilator lint_off PROCASSINIT */
  reg  [7:0] d_r = '0, d_g = '0, d_b = '0;
  reg        d_hs = 1'b1, d_vs = 1'b1, d_de = 1'b0, vs_hold = 1'b1, d_ce = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    rslot  <= rslot_n;
    rptr   <= rptr_n;
    rcopy  <= rcopy_n;
    rlen   <= line_ref ? line_count : rlen;
    active <= line_ref ? (en & line_fits & clean) : active;
    clean  <= !POOL | ((line_ref | clean) & pool_own);
    d_ce   <= ce2;
    if (ce2) begin
      {d_hs, d_de, d_r, d_g, d_b} <= q[DW-2:0];
      d_vs    <= rcopy ? vs_hold : q[DW-1];
      vs_hold <= rcopy ? vs_hold : q[DW-1];
    end
  end

  assign r_out    = active ? d_r  : r_in;
  assign g_out    = active ? d_g  : g_in;
  assign b_out    = active ? d_b  : b_in;
  assign hs_out   = active ? d_hs : hs_in;
  assign vs_out   = active ? d_vs : vs_in;
  assign de_out   = active ? d_de : de_in;
  assign ce_out   = active ? d_ce : ce;
  assign doubling = active;

  // synthesis translate_off
  always @(posedge clk) if (ce & ~ce2) $fatal(1, "pc9821_line_doubler: ce without ce2");
  // synthesis translate_on

endmodule
