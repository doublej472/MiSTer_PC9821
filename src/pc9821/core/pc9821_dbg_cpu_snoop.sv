// CPU memory-bus snoop read-queue, event FIFO, and overflow loss tracker.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`, active-high synchronous `reset`.
//    - All control/pointer/counter state initializes to 0 via internal register initializers
//      and resets synchronously to 0 when `reset` is asserted. No output-port initializers.
//    - When `SNOOP_EN == 0`, no registers or RAMs are instantiated (`ev_empty` is tied 1,
//      all other outputs are tied 0).
// 2. Handshake Type:
//    - Bus tap (`m_valid`, `m_ready`, `m_write`, `m_addr`, `m_be`, `m_burst`, `m_line`,
//      `m_wdata`, `m_resp_valid`, `m_rdata`): passive snooping of accepted transactions
//      (`m_valid && m_ready`) and returning read beats (`m_resp_valid`, 1-cycle pulse per beat).
//      Bus preconditions: `m_burst` is the beat count (`8'd0` encodes 1 beat), multi-beat reads
//      increment `m_addr` by `+4` bytes per beat, and `m_resp_valid` beats arrive in strict FIFO
//      order 1:1 with accepted reads (`m_valid && m_ready && !m_write`).
//    - Event FIFO pop (`ev_pop`, `ev_empty`, `ev_q`): `ev_q` presents the head entry
//      `eq[eq_rp]` via a 1-cycle synchronous M10K read with lookahead (`eq_rp + ev_pop`) and
//      same-address RDW bypass, so consecutive `ev_pop` cycles advance cleanly without
//      duplicating the head. Consumer must only assert `ev_pop` when `!ev_empty`; popping an
//      empty FIFO is `$fatal` in simulation.
//    - Loss clear (`lost_clr`, `ev_lost`, `ev_lost_nxt`, `lost_cyc`): consumer snapshots
//      `{lost_cyc, ev_lost_nxt}` on cycle T and asserts `lost_clr` for 1 cycle on T+1;
//      coincident losses on the `lost_clr` cycle are preserved (R4 merge).
// 3. Latency / Mode Asymmetry:
//    - Read requests enqueue into an 8-entry FIFO (with same-cycle bypass `rd_byp` when the
//      queue is empty, no dropped beats are pending, and the first beat returns on the accept
//      cycle). A coincident accept and first-beat dequeue when full (`rq_cnt == 8`) merges
//      without dropping (R4). Overflowing the read queue (or accepting a read while prior
//      dropped beats remain outstanding) adds the full beat count `(m_burst == 0) ? 1 : m_burst`
//      to `lost_inc` and tracks exact outstanding dropped beats (`drop_beats`) so returning
//      dropped beats emit no phantom events and empty-queue `$fatal` resumes once drained.
//    - Simultaneous write + read beat within `[SNOOP_LO, SNOOP_HI)` writes one entry into
//      the 256-entry M10K FIFO (`eq`) and defers the second into a 1-entry holding register
//      (`hold_v`/`hold`); three simultaneous events drop one into `lost_inc`.
//    - `eq_full` asserts at occupancy >= 254 (leaving headroom so write and read addresses
//      never collide while `!ev_empty`).
// 4. Packing / Valid Ranges:
//    - Parameters: `SNOOP_EN` (0 = disabled, non-zero = enabled), half-open byte address
//      window `[SNOOP_LO, SNOOP_HI)`.
//    - Bus beat encoding: `m_burst[7:0]` in `0..255` (`0` = 1 beat, `N > 0` = `N` beats, `+4`
//      byte address stride per beat); `m_addr` is a 32-bit byte address.
//    - `ev_q[100:0]` layout: `[100]=is_read`, `[99:68]=cyc[31:0]`, `[67:36]=addr[31:0]`,
//      `[35:32]=aux[3:0]` (`m_be` for writes, `{m_line, m_burst[2:0]}` for reads),
//      `[31:0]=data[31:0]`.
//    - `ev_lost` / `ev_lost_nxt` saturate at `16'hFFFF`; `lost_cyc` records `cyc` of the
//      first lost event since the last `lost_clr` (or `reset`).
`timescale 1ns / 1ps
`default_nettype none
/* verilator lint_off PROCASSINIT */  // internal register power-up values match synchronous reset
/* verilator lint_off UNUSEDSIGNAL */ // inputs/bits unused when SNOOP_EN == 0 or upper m_burst[7:3]
/* verilator lint_off UNUSEDPARAM */  // SNOOP_LO/SNOOP_HI unused when SNOOP_EN == 0
module pc9821_dbg_cpu_snoop #(
    parameter integer SNOOP_EN = 0,
    parameter [31:0]  SNOOP_LO = 32'h0,
    parameter [31:0]  SNOOP_HI = 32'h0
) (
    input  wire         clk,
    input  wire         reset,
    input  wire [31:0]  cyc,
    input  wire         m_valid,
    input  wire         m_ready,
    input  wire         m_write,
    input  wire [31:0]  m_addr,
    input  wire [3:0]   m_be,
    input  wire [7:0]   m_burst,
    input  wire         m_line,
    input  wire [31:0]  m_wdata,
    input  wire         m_resp_valid,
    input  wire [31:0]  m_rdata,
    input  wire         ev_pop,
    output wire         ev_empty,
    output wire [100:0] ev_q,
    input  wire         lost_clr,
    output wire [15:0]  ev_lost,
    output wire [15:0]  ev_lost_nxt,
    output wire [31:0]  lost_cyc
);
  localparam integer EQW = 101;

  generate if (SNOOP_EN != 0) begin : g_snoop
    wire acc_rd = m_valid && m_ready && !m_write;
    wire acc_wr = m_valid && m_ready && m_write;

    reg [31:0] rq_addr [0:7];
    reg [7:0]  rq_n    [0:7];
    reg [3:0]  rq_k    [0:7];
    reg [2:0]  rq_wp      = 3'd0;
    reg [2:0]  rq_rp      = 3'd0;
    reg [3:0]  rq_cnt     = 4'd0;
    reg [3:0]  rd_k       = 4'd0;
    reg [31:0] rd_addr    = 32'd0;
    reg [7:0]  rd_left    = 8'd0;
    reg [15:0] drop_beats = 16'd0;

    wire [7:0]  acc_beats    = (m_burst == 8'd0) ? 8'd1 : m_burst;
    wire        rq_full      = (rq_cnt == 4'd8);
    wire        rd_first     = m_resp_valid && (rd_left == 8'd0);
    wire        drop_consume = rd_first && (rq_cnt == 4'd0) && (drop_beats != 16'd0);
    wire [15:0] drop_after   = drop_beats - {15'd0, drop_consume};
    wire        rd_byp       = rd_first && (rq_cnt == 4'd0) && (drop_beats == 16'd0) && acc_rd;
    wire        rq_deq       = rd_first && (rq_cnt != 4'd0);
    wire        rq_drop      = acc_rd && ((rq_full && !rq_deq) || (drop_after != 16'd0));
    wire        rq_enq       = acc_rd && !rd_byp && !rq_drop;
    wire        rd_valid     = (rd_left != 8'd0) || rd_byp || (rq_cnt != 4'd0);
    wire [31:0] beat_addr    = (rd_left != 8'd0) ? rd_addr : rd_byp ? m_addr : rq_addr[rq_rp];
    wire [3:0]  beat_k       = (rd_left != 8'd0) ? rd_k    : rd_byp ? {m_line, m_burst[2:0]} : rq_k[rq_rp];
    wire [16:0] drop_sum     = {1'b0, drop_after} + (rq_drop ? {9'd0, acc_beats} : 17'd0);

    always @(posedge clk) begin
      if (reset) begin
        rq_wp      <= 3'd0;
        rq_rp      <= 3'd0;
        rq_cnt     <= 4'd0;
        rd_k       <= 4'd0;
        rd_addr    <= 32'd0;
        rd_left    <= 8'd0;
        drop_beats <= 16'd0;
      end else begin
        drop_beats <= drop_sum[16] ? 16'hFFFF : drop_sum[15:0];
        if (rq_enq) begin
          rq_addr[rq_wp] <= m_addr;
          rq_k[rq_wp]    <= {m_line, m_burst[2:0]};
          rq_n[rq_wp]    <= acc_beats;
          rq_wp          <= rq_wp + 3'd1;
        end
        if (m_resp_valid) begin
          if (rd_left == 8'd0) begin
            if (rd_byp) begin
              rd_k    <= {m_line, m_burst[2:0]};
              rd_addr <= m_addr + 32'd4;
              rd_left <= acc_beats - 8'd1;
            end else if (rq_deq) begin
              rd_k    <= rq_k[rq_rp];
              rd_addr <= rq_addr[rq_rp] + 32'd4;
              rd_left <= rq_n[rq_rp] - 8'd1;
              rq_rp   <= rq_rp + 3'd1;
            end
          end else begin
            rd_addr <= rd_addr + 32'd4;
            rd_left <= rd_left - 8'd1;
          end
        end
        rq_cnt <= rq_cnt + {3'd0, rq_enq} - {3'd0, rq_deq};
      end
    end

    (* ramstyle = "M10K" *) reg [EQW-1:0] eq [0:255];
    reg [8:0]     eq_wp    = 9'd0;
    reg [8:0]     eq_rp    = 9'd0;
    reg           hold_v   = 1'b0;
    reg [EQW-1:0] hold;
    reg [EQW-1:0] ev_q_r;
    reg           eq_byp_v = 1'b0;
    reg [EQW-1:0] eq_byp_d = {EQW{1'b0}};

    wire           in_win_w   = (m_addr >= SNOOP_LO) && (m_addr < SNOOP_HI);
    wire           in_win_r   = (beat_addr >= SNOOP_LO) && (beat_addr < SNOOP_HI);
    wire           ev_w       = acc_wr && in_win_w;
    wire           ev_r       = m_resp_valid && rd_valid && in_win_r;
    wire           eq_full    = (eq_wp - eq_rp) >= 9'd254;
    wire [EQW-1:0] ent_w      = {1'b0, cyc, m_addr, m_be, m_wdata};
    wire [EQW-1:0] ent_r      = {1'b1, cyc, beat_addr, beat_k, m_rdata};
    wire           any_ev     = hold_v || ev_w || ev_r;
    wire [EQW-1:0] pick       = hold_v ? hold : ev_w ? ent_w : ent_r;
    wire           left_w     = hold_v && ev_w;
    wire           left_r     = (hold_v || ev_w) && ev_r;
    wire           two_left   = left_w && left_r;
    wire [EQW-1:0] keep       = left_w ? ent_w : ent_r;
    wire [7:0]     eq_rd_addr = eq_rp[7:0] + {7'd0, ev_pop};
    wire           eq_wr_en   = !reset && any_ev && !eq_full;
    wire           eq_rdw_hit = eq_wr_en && (eq_rd_addr == eq_wp[7:0]);

    always @(posedge clk) begin
      if (eq_wr_en) begin
        eq[eq_wp[7:0]] <= pick;
      end
    end

    always @(posedge clk) begin
      ev_q_r <= eq[eq_rd_addr];
    end

    always @(posedge clk) begin
      if (reset) begin
        eq_wp    <= 9'd0;
        eq_rp    <= 9'd0;
        hold_v   <= 1'b0;
        eq_byp_v <= 1'b0;
        eq_byp_d <= {EQW{1'b0}};
      end else begin
        if (any_ev && !eq_full) eq_wp <= eq_wp + 9'd1;
        if (ev_pop)             eq_rp <= eq_rp + 9'd1;
        hold_v   <= left_w || left_r;
        hold     <= keep;
        eq_byp_v <= eq_rdw_hit;
        if (eq_rdw_hit) eq_byp_d <= pick;
      end
    end

    reg [15:0] ev_lost_r  = 16'd0;
    reg [31:0] lost_cyc_r = 32'd0;
    wire [8:0] lost_inc   = {8'd0, any_ev && eq_full} +
                            {8'd0, two_left} +
                            (rq_drop ? {1'b0, acc_beats} : 9'd0);
    wire [16:0] ev_lost_sum   = {1'b0, ev_lost_r} + {8'd0, lost_inc};
    wire [15:0] ev_lost_nxt_w = ev_lost_sum[16] ? 16'hFFFF : ev_lost_sum[15:0];

    always @(posedge clk) begin
      if (reset) begin
        ev_lost_r  <= 16'd0;
        lost_cyc_r <= 32'd0;
      end else if (lost_clr) begin
        ev_lost_r <= {7'd0, lost_inc};
        if (lost_inc != 9'd0) lost_cyc_r <= cyc;
      end else if (lost_inc != 9'd0) begin
        if (ev_lost_r == 16'd0) lost_cyc_r <= cyc;
        ev_lost_r <= ev_lost_nxt_w;
      end
    end

    assign ev_empty    = (eq_wp == eq_rp);
    assign ev_q        = eq_byp_v ? eq_byp_d : ev_q_r;
    assign ev_lost     = ev_lost_r;
    assign ev_lost_nxt = ev_lost_nxt_w;
    assign lost_cyc    = lost_cyc_r;

    // synthesis translate_off
    always @(posedge clk) begin
      if (!reset && rd_first && (rq_cnt == 4'd0) && !rd_byp && !drop_consume)
        $fatal(1, "pc9821_dbg_cpu_snoop: m_resp_valid arrived with empty read queue (rq_cnt == 0)");
      if (!reset && ev_pop && (eq_wp == eq_rp))
        $fatal(1, "pc9821_dbg_cpu_snoop: ev_pop asserted on empty event FIFO");
    end
    // synthesis translate_on
  end else begin : g_no_snoop
    assign ev_empty    = 1'b1;
    assign ev_q        = {EQW{1'b0}};
    assign ev_lost     = 16'd0;
    assign ev_lost_nxt = 16'd0;
    assign lost_cyc    = 32'd0;
  end endgenerate
endmodule
/* verilator lint_on UNUSEDPARAM */
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on PROCASSINIT */
`default_nettype wire
