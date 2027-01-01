// Priority record arbiter and byte serializer feeding a byte ring buffer.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`, active-high synchronous `reset`.
//    - All FSM, index, snapshot, and dump-cursor registers initialize via internal register
//      initializers and reset synchronously on `reset`. While `reset` is high, `push`,
//      `ev_pop`, and `take_smp` are forced low. No output-port initializers.
// 2. Handshake Type:
//    - Downstream ring (`push`, `din`, `room`): starts a record only when `room` is high
//      (headroom >= 34 bytes) and then pushes 1 byte/clk without mid-record backpressure.
//    - Snoop FIFO/loss (`ev_pop`, `ev_empty`, `ev_q`, `lost_clr`, `ev_lost`, `ev_lost_nxt`,
//      `lost_cyc`): asserts `ev_pop` during the 1-cycle `ld` state while capturing `ev_q`
//      into `e_cur`; snapshots `{lost_cyc, ev_lost_nxt}` on `K_LST` start and pulses
//      `lost_clr` on the following clock cycle.
//    - Sampler (`s_busy`, `take_smp`, `s_pend`, `s_lost`, `s_vec`): pulses `take_smp` when
//      starting `K_SMP` and holds `s_busy` high throughout the 34-byte transfer.
//    - Trace (`tr_frozen`, `d_total`, `d_start`, `rd_addr`, `tr_q`, `trg_*`): monotonic
//      held-level precondition — once `tr_frozen` asserts, it MUST remain high and `d_total`,
//      `d_start`, and `trg_*` MUST remain stable until `reset` (`d_state`, `d_done`, and
//      `trg_sent` clear only on `reset`). On the first idle cycle with `room` while `tr_frozen`
//      is high, initializes `rd_addr` (`d_rp`) to `d_start`, captures synchronous `tr_q` into
//      `t_cur` during the 1-cycle `ld` state while advancing `rd_addr`, dumps `d_total` `0x43`
//      records oldest-first, then emits one `0x44` trigger record.
// 3. Latency / Mode Asymmetry:
//    - Strict arbitration priority when idle and `room`:
//      `ev_lost != 0` (`K_LST`) > `!ev_empty` (`K_EVT`) > `s_pend` (`K_SMP`) >
//      `tr_frozen && !d_done` (`K_TRC`) > `d_done && !trg_sent` (`K_TRG`).
//    - `K_EVT` and `K_TRC` incur 1-cycle `ld` fetch latency before byte 0 is pushed,
//      matching synchronous M10K read ports. `K_SMP`, `K_LST`, and `K_TRG` push byte 0 on
//      the cycle immediately after selection.
// 4. Packing / Valid Ranges:
//    - Parameters: `SAMPLER_EN` / `SNOOP_EN` (0 = disabled, non-zero = enabled), `TRIG_KIND`
//      in `0..4`, `TRACE_AW` in `1..16` (elaboration-guarded), `LAST_MS >= 0` (0 = first-hit,
//      non-zero = last-occurrence mode).
//    - Input vector packing:
//      * `ev_q[100:0]` = `{is_read, cyc[31:0], addr[31:0], aux[3:0], data[31:0]}`.
//      * `s_vec[271:0]` = 34-byte big-endian `0xA5 0x20 ... 0x5A` sample record (byte 1 replaced
//        by `0x21` when `s_lost == 1`).
//      * `tr_q[79:0]` = `{cpu_cs[15:0], issue_eip[31:0], cpu_sp[15:0], cpu_flags[15:0]}`.
//    - Framed big-endian output records (`bi = 0` is MSB byte):
//      * `K_SMP` (34 B): `s_vec` with byte 1 = `s_lost ? 8'h21 : 8'h20`.
//      * `K_EVT` (15 B, `rec_e`): `[0]=0xA5, [1]=is_read?0x31:0x30, [2..5]=cyc, [6..9]=addr,
//        [10]={4'h0, aux}, [11..14]=data`.
//      * `K_LST` (8 B, `rec_l`): `[0]=0xA5, [1]=0x32, [2..5]=lost_cyc, [6..7]=ev_lost_nxt`.
//      * `K_TRC` (15 B, `rec_t`): `[0]=0xA5, [1]=0x43, [2..3]=d_idx[15:0] (0-based),
//        [4..13]=tr_q[79:0], [14]=0x5A`.
//      * `K_TRG` (13 B, `rec_g`): `[0]=0xA5, [1]=0x44, [2]={TRG_TAG[3:0], 1'b0, TRG_LAST,
//        trg_stage[1:0]}, [3..6]=trg_addr, [7..10]=trg_data, [11]={4'h0, trg_be}, [12]=0x5A`.
`timescale 1ns / 1ps
`default_nettype none
/* verilator lint_off PROCASSINIT */  // internal register power-up values match synchronous reset
/* verilator lint_off UNUSEDSIGNAL */ // inputs/bits unused when individual sources are disabled
/* verilator lint_off UNSIGNED */     // parameter range guards compare integer params against 0
module pc9821_dbg_cpu_ser #(
    parameter integer SAMPLER_EN = 1,
    parameter integer SNOOP_EN   = 0,
    parameter integer TRIG_KIND  = 0,
    parameter integer TRACE_AW   = 9,
    parameter integer LAST_MS    = 0
) (
    input  wire                 clk,
    input  wire                 reset,
    output wire                 ev_pop,
    input  wire                 ev_empty,
    input  wire [100:0]         ev_q,
    output wire                 lost_clr,
    input  wire [15:0]          ev_lost,
    input  wire [15:0]          ev_lost_nxt,
    input  wire [31:0]          lost_cyc,
    output wire                 s_busy,
    output wire                 take_smp,
    input  wire                 s_pend,
    input  wire                 s_lost,
    input  wire [271:0]         s_vec,
    input  wire                 tr_frozen,
    input  wire [TRACE_AW:0]    d_total,
    input  wire [TRACE_AW-1:0]  d_start,
    output wire [TRACE_AW-1:0]  rd_addr,
    input  wire [79:0]          tr_q,
    input  wire [1:0]           trg_stage,
    input  wire [31:0]          trg_addr,
    input  wire [31:0]          trg_data,
    input  wire [3:0]           trg_be,
    output wire                 push,
    output wire [7:0]           din,
    input  wire                 room
);
  generate
    if (TRIG_KIND < 0 || TRIG_KIND > 4) begin : g_bad_trig_kind
      pc9821_dbg_cpu_ser_requires_trig_kind_0_to_4 u_err ();
    end
    if (TRACE_AW < 1 || TRACE_AW > 16) begin : g_bad_trace_aw
      pc9821_dbg_cpu_ser_requires_trace_aw_1_to_16 u_err ();
    end
  endgenerate

  localparam integer EQW          = 101;
  localparam integer EFF_TRACE_AW = (TRACE_AW >= 1 && TRACE_AW <= 16) ? TRACE_AW : 9;
  localparam         HAS_TRACE    = (TRIG_KIND != 0);
  localparam         IS_LAST      = HAS_TRACE && (LAST_MS != 0);
  localparam [3:0]   TRG_TAG      = (TRIG_KIND == 4) ? 4'd4 : 4'd0;
  localparam [0:0]   TRG_LAST     = IS_LAST ? 1'b1 : 1'b0;

  localparam [2:0] K_NONE = 3'd0;
  localparam [2:0] K_SMP  = 3'd1;
  localparam [2:0] K_EVT  = 3'd2;
  localparam [2:0] K_LST  = 3'd3;
  localparam [2:0] K_TRC  = 3'd4;
  localparam [2:0] K_TRG  = 3'd5;

  reg [2:0]              kind       = K_NONE;
  reg [5:0]              bi         = 6'd0;
  reg                    ld         = 1'b0;
  reg [EQW-1:0]          e_cur      = {EQW{1'b0}};
  reg [79:0]             t_cur      = 80'd0;
  reg [7:0]              smp_t      = 8'h20;
  reg [47:0]             lst_snap   = 48'd0;
  reg [EFF_TRACE_AW-1:0] d_rp       = {EFF_TRACE_AW{1'b0}};
  reg [EFF_TRACE_AW:0]   d_n        = {(EFF_TRACE_AW + 1){1'b0}};
  reg                    d_state    = 1'b0;
  reg                    d_done     = 1'b0;
  reg                    trg_sent   = 1'b0;
  reg                    lost_clr_r = 1'b0;

  wire [31:0]  ev_cyc  = e_cur[99:68];
  wire [31:0]  ev_addr = e_cur[67:36];
  wire [3:0]   ev_be   = e_cur[35:32];
  wire [31:0]  ev_data = e_cur[31:0];
  wire [119:0] rec_e   = {8'hA5, e_cur[100] ? 8'h31 : 8'h30, ev_cyc, ev_addr, 4'h0, ev_be, ev_data};
  wire [63:0]  rec_l   = {8'hA5, 8'h32, lst_snap};
  wire [EFF_TRACE_AW:0] d_idx_w = d_n - 1'b1;
  wire [15:0]  d_idx   = 16'(d_idx_w);
  wire [119:0] rec_t   = {8'hA5, 8'h43, d_idx, t_cur, 8'h5A};
  wire [103:0] rec_g   = {8'hA5, 8'h44, TRG_TAG, 1'b0, TRG_LAST, trg_stage, trg_addr, trg_data, 4'h0, trg_be, 8'h5A};
  wire [5:0]   k_len   = (kind == K_SMP) ? 6'd34 : (kind == K_EVT) ? 6'd15 : (kind == K_LST) ? 6'd8 :
                         (kind == K_TRC) ? 6'd15 : 6'd13;

  wire idle    = !reset && (kind == K_NONE) && !ld && room;
  wire hi_pend = (SNOOP_EN != 0) && (ev_lost != 16'd0 || !ev_empty);

  assign ev_pop   = !reset && (SNOOP_EN != 0) && ld && (kind == K_EVT);
  assign lost_clr = lost_clr_r;
  assign rd_addr  = d_rp;
  assign s_busy   = (kind == K_SMP);
  assign take_smp = (SAMPLER_EN != 0) && idle && s_pend && !hi_pend;

  reg       push_c;
  reg [7:0] din_c;
  always @* begin
    push_c = 1'b0;
    din_c  = 8'h00;
    if (!reset && kind != K_NONE && !ld) begin
      push_c = 1'b1;
      case (kind)
        K_SMP:   din_c = (bi == 6'd1) ? smp_t : s_vec[271 - 8 * bi -: 8];
        K_EVT:   din_c = rec_e[119 - 8 * bi -: 8];
        K_LST:   din_c = rec_l[63 - 8 * bi -: 8];
        K_TRC:   din_c = rec_t[119 - 8 * bi -: 8];
        default: din_c = rec_g[103 - 8 * bi -: 8];
      endcase
    end
  end
  assign push = push_c;
  assign din  = din_c;

  always @(posedge clk) begin
    if (reset) begin
      kind       <= K_NONE;
      bi         <= 6'd0;
      ld         <= 1'b0;
      e_cur      <= {EQW{1'b0}};
      t_cur      <= 80'd0;
      smp_t      <= 8'h20;
      lst_snap   <= 48'd0;
      d_rp       <= {EFF_TRACE_AW{1'b0}};
      d_n        <= {(EFF_TRACE_AW + 1){1'b0}};
      d_state    <= 1'b0;
      d_done     <= 1'b0;
      trg_sent   <= 1'b0;
      lost_clr_r <= 1'b0;
    end else begin
      lost_clr_r <= 1'b0;
      if (ld) begin
        ld <= 1'b0;
        if (kind == K_EVT) begin
          e_cur <= ev_q;
        end
        if (kind == K_TRC) begin
          t_cur <= tr_q;
          d_rp  <= d_rp + 1'b1;
          d_n   <= d_n + 1'b1;
        end
      end else if (kind != K_NONE) begin
        bi <= bi + 6'd1;
        if (bi == k_len - 6'd1) begin
          if (kind == K_TRG) trg_sent <= 1'b1;
          kind <= K_NONE;
        end
      end else if (room) begin
        bi <= 6'd0;
        if (SNOOP_EN != 0 && ev_lost != 16'd0) begin
          kind       <= K_LST;
          lst_snap   <= {lost_cyc, ev_lost_nxt};
          lost_clr_r <= 1'b1;
        end else if (SNOOP_EN != 0 && !ev_empty) begin
          kind <= K_EVT;
          ld   <= 1'b1;
        end else if (take_smp) begin
          kind  <= K_SMP;
          smp_t <= s_lost ? 8'h21 : 8'h20;
        end else if (HAS_TRACE && tr_frozen && !d_done) begin
          if (!d_state) begin
            d_state <= 1'b1;
            d_rp    <= d_start;
            d_n     <= {(EFF_TRACE_AW + 1){1'b0}};
          end else if (d_n == d_total) begin
            d_done <= 1'b1;
          end else begin
            kind <= K_TRC;
            ld   <= 1'b1;
          end
        end else if (HAS_TRACE && d_done && !trg_sent) begin
          kind <= K_TRG;
        end
      end
    end
  end
endmodule
/* verilator lint_on UNSIGNED */
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on PROCASSINIT */
`default_nettype wire
