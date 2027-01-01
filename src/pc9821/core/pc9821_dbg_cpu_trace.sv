// Armed 1-/2-stage instruction trace trigger and M10K ring capture buffer.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`, active-high synchronous `reset`.
//    - All trigger, arming, bank-selection, and pointer state initializes via internal
//      register initializers and resets synchronously on `reset` (`armed <= (ARM_S == 0)`,
//      all other control/counter registers <= 0). No output-port initializers.
//    - When `TRIG_KIND == 0`, no registers or M10K RAMs are instantiated (all outputs tied 0).
// 2. Handshake Type:
//    - Passive instruction/bus/IO/timebase taps:
//      * 1-cycle active-high pulses: `ms_tick` (1 ms timebase tick), `issue` (instruction
//        commit; records `{cpu_cs, issue_eip, cpu_sp, cpu_flags}` into trace RAM while
//        `!tr_frozen`), `lio_stb` (I/O completion for `TRIG_KIND == 4`, sampling `lio_wr`,
//        `lio_addr`, `lio_data`), and `acc_wr` (accepted memory write `m_valid && m_ready &&
//        m_write` for `TRIG_KIND == 2/3` and stage-2 `[TRIG2_LO, TRIG2_HI)`, sampling `m_addr`,
//        `m_be`, `m_wdata`).
//      * Associated operand ports (`cpu_cs`, `cpu_sp`, `cpu_flags`, `issue_eip`, `lio_*`, `m_*`)
//        are levels valid on their qualifying pulse cycle.
//    - Readout interface (`tr_frozen`, `d_total`, `d_start`, `rd_addr`, `tr_q`, `trg_*`):
//      once `tr_frozen` asserts, writes cease and `d_total`, `d_start`, and `trg_*` hold
//      steady until `reset`. `tr_q` returns `tr[rd_addr]` (selected from `cand_bank` when
//      `LAST_MS != 0`) with 1-cycle synchronous M10K read latency.
// 3. Latency / Mode Asymmetry:
//    - Arming delay: stays disarmed until `ARM_S * 1000` `ms_tick` pulses have elapsed
//      (immediately armed when `ARM_S == 0`).
//    - First-occurrence mode (`LAST_MS == 0`): single-bank `2^TRACE_AW`-entry ring; optional
//      stage-2 write window (`TRIG2_LO < TRIG2_HI`) arms on stage 1 and triggers on stage 2;
//      freezes after `POST` subsequent `issue` pulses (or immediately when `POST == 0`).
//    - Last-occurrence mode (`LAST_MS != 0`): double-banked (`2^(TRACE_AW+1)`-entry M10K);
//      each match captures `POST` post-trigger issues (committing on the match cycle itself
//      when `POST == 0`) then commits that bank as candidate and switches to the other bank;
//      freezes once `LAST_MS` quiet `ms_tick` pulses pass without a new match, reporting only
//      the `cand_fill` entries recorded in the candidate bank.
// 4. Packing / Valid Ranges:
//    - Parameters: `TRIG_KIND` in `0..4` (0=off, 1=PC, 2=WR8, 3=RELOAD16 zero-then-nonzero,
//      4=IO OUT), `TRACE_AW` in `1..16`, `POST >= 0`, `ARM_S >= 0` (`ARM_S * 1000 < 2^32`),
//      `LAST_MS >= 0` (`LAST_MS < 2^32`), `TRIG2_LO <= TRIG2_HI` (`TRIG2_LO == TRIG2_HI`
//      disables stage 2; stage-2 half-open write window `[TRIG2_LO, TRIG2_HI)`), and
//      `POST <= (1 << TRACE_AW)` when `TRIG_KIND != 0 && LAST_MS != 0` (elaboration-guarded).
//    - `tr_q[79:0]` layout: `{cpu_cs[15:0], issue_eip[31:0], cpu_sp[15:0], cpu_flags[15:0]}`.
//    - Per-`TRIG_KIND` `TRIG_ADDR` and `trg_*` packing (`trg_stage[1:0]`: `0`=untriggered,
//      `1`=stage-1 hit, `2`=stage-2 hit with `trg_addr=m_addr`, `trg_data=m_wdata`, `trg_be=m_be`):
//      * `TRIG_KIND == 1` (PC): `TRIG_ADDR` = 32-bit `issue_eip`, `TRIG_CS` = 16-bit `cpu_cs`;
//        `trg_addr = issue_eip`, `trg_data = {16'd0, cpu_cs}`, `trg_be = 4'd0`.
//      * `TRIG_KIND == 2` (WR8): `TRIG_ADDR[31:2]` = dword address, `TRIG_ADDR[1:0]` = byte lane
//        tested in `m_be`; `trg_addr = m_addr`, `trg_data = m_wdata`, `trg_be = m_be`.
//      * `TRIG_KIND == 3` (RELOAD16): `WORD_ADDR = {TRIG_ADDR[31:1], 1'b0}` (`TRIG_ADDR[1]`
//        selects upper/lower 16-bit halfword of `m_wdata` and `m_be` pair); `trg_addr = m_addr`,
//        `trg_data = m_wdata`, `trg_be = m_be` (first-occurrence) or `4'd0` (last-occurrence).
//      * `TRIG_KIND == 4` (IO OUT): `TRIG_ADDR[23:8]` = I/O port, `TRIG_ADDR[7:0]` = match byte,
//        `TRIG_ADDR[24]` = any-byte match; `trg_addr = {16'd0, lio_addr}`, `trg_data =
//        {io_cnt_n[23:0], lio_data[7:0]}` (1-based saturating match count in `[31:8]`),
//        `trg_be = 4'd0`.
`timescale 1ns / 1ps
`default_nettype none
/* verilator lint_off PROCASSINIT */  // internal register power-up values match synchronous reset
/* verilator lint_off UNUSEDSIGNAL */ // inputs/bits unused depending on TRIG_KIND / LAST_MS mode
/* verilator lint_off UNUSEDPARAM */  // mode-specific parameters unused in other TRIG_KIND modes
/* verilator lint_off UNSIGNED */     // parameter range guards compare integer params against 0
module pc9821_dbg_cpu_trace #(
    parameter integer TRIG_KIND = 0,
    parameter [31:0]  TRIG_ADDR = 32'h0,
    parameter [15:0]  TRIG_CS   = 16'h0,
    parameter [31:0]  TRIG2_LO  = 32'h0,
    parameter [31:0]  TRIG2_HI  = 32'h0,
    parameter integer ARM_S     = 0,
    parameter integer POST      = 32,
    parameter integer TRACE_AW  = 9,
    parameter integer LAST_MS   = 0
) (
    input  wire                 clk,
    input  wire                 reset,
    input  wire                 ms_tick,
    input  wire [15:0]          cpu_cs,
    input  wire [15:0]          cpu_sp,
    input  wire [15:0]          cpu_flags,
    input  wire                 issue,
    input  wire [31:0]          issue_eip,
    input  wire                 lio_stb,
    input  wire                 lio_wr,
    input  wire [15:0]          lio_addr,
    input  wire [7:0]           lio_data,
    input  wire                 acc_wr,
    input  wire [31:0]          m_addr,
    input  wire [3:0]           m_be,
    input  wire [31:0]          m_wdata,
    output wire                 tr_frozen,
    output wire [TRACE_AW:0]    d_total,
    output wire [TRACE_AW-1:0]  d_start,
    input  wire [TRACE_AW-1:0]  rd_addr,
    output wire [79:0]          tr_q,
    output wire [1:0]           trg_stage,
    output wire [31:0]          trg_addr,
    output wire [31:0]          trg_data,
    output wire [3:0]           trg_be
);
  generate
    if (TRIG_KIND < 0 || TRIG_KIND > 4) begin : g_bad_trig_kind
      pc9821_dbg_cpu_trace_requires_trig_kind_0_to_4 u_err ();
    end
    if (TRACE_AW < 1 || TRACE_AW > 16) begin : g_bad_trace_aw
      pc9821_dbg_cpu_trace_requires_trace_aw_1_to_16 u_err ();
    end
    if (POST < 0) begin : g_bad_post
      pc9821_dbg_cpu_trace_requires_post_ge_0 u_err ();
    end
    if (ARM_S < 0) begin : g_bad_arm_s
      pc9821_dbg_cpu_trace_requires_arm_s_ge_0 u_err ();
    end
    if (LAST_MS < 0) begin : g_bad_last_ms
      pc9821_dbg_cpu_trace_requires_last_ms_ge_0 u_err ();
    end
    if (TRIG2_LO > TRIG2_HI) begin : g_bad_trig2_range
      pc9821_dbg_cpu_trace_requires_trig2_lo_le_hi u_err ();
    end
  endgenerate

  localparam integer EFF_TRACE_AW = (TRACE_AW >= 1 && TRACE_AW <= 16) ? TRACE_AW : 9;
  localparam integer TRACE_N      = 1 << EFF_TRACE_AW;
  localparam integer POST_W       = (POST < 2) ? 1 : $clog2(POST + 1);
  localparam [POST_W-1:0] POST_LAST = (POST > 0) ? POST_W'(POST - 1) : {POST_W{1'b0}};
  localparam         HAS_TRACE    = (TRIG_KIND != 0);
  localparam         HAS_STAGE2   = (TRIG2_LO < TRIG2_HI);
  localparam         IS_LAST      = HAS_TRACE && (LAST_MS != 0);
  localparam integer TAW          = EFF_TRACE_AW + (IS_LAST ? 1 : 0);
  localparam [EFF_TRACE_AW:0] D_FULL = (EFF_TRACE_AW + 1)'(TRACE_N);

  generate
    if (IS_LAST && (POST > TRACE_N)) begin : g_bad_last_post
      pc9821_dbg_cpu_trace_requires_post_le_depth u_err ();
    end
  endgenerate

  generate if (HAS_TRACE) begin : g_trace
    reg        armed  = (ARM_S == 0);
    reg [31:0] arm_ms = 32'd0;
    always @(posedge clk) begin
      if (reset) begin
        armed  <= (ARM_S == 0);
        arm_ms <= 32'd0;
      end else if (!armed && ms_tick) begin
        arm_ms <= arm_ms + 32'd1;
        if (arm_ms + 32'd1 >= ARM_S * 1000) armed <= 1'b1;
      end
    end

    localparam [31:0] WORD_ADDR = {TRIG_ADDR[31:1], 1'b0};
    wire        wr_hit  = acc_wr && m_addr[31:2] == TRIG_ADDR[31:2] && m_be[TRIG_ADDR[1:0]];
    wire        wrd_hit = acc_wr && m_addr[31:2] == WORD_ADDR[31:2] && (|m_be[{WORD_ADDR[1], 1'b0} +: 2]);
    wire [15:0] wrd_val = WORD_ADDR[1] ? m_wdata[31:16] : m_wdata[15:0];
    wire        pc_hit  = issue && cpu_cs == TRIG_CS && issue_eip == TRIG_ADDR;
    wire        io_hit  = lio_stb && lio_wr && lio_addr == TRIG_ADDR[23:8] &&
                          (TRIG_ADDR[24] || lio_data == TRIG_ADDR[7:0]);

    reg        tr_frozen_r = 1'b0;
    reg [1:0]  trg_stage_r = 2'd0;
    reg [31:0] trg_addr_r  = 32'd0;
    reg [31:0] trg_data_r  = 32'd0;
    reg [3:0]  trg_be_r    = 4'd0;

    reg  [23:0] io_cnt   = 24'd0;
    wire [23:0] io_cnt_n = (io_cnt == 24'hFFFFFF) ? io_cnt : io_cnt + 24'd1;
    always @(posedge clk) begin
      if (reset) io_cnt <= 24'd0;
      else if (TRIG_KIND == 4 && armed && !tr_frozen_r && io_hit) io_cnt <= io_cnt_n;
    end
    wire [31:0] io_tdata = {io_cnt_n, lio_data};

    wire tr_wr = !tr_frozen_r && issue;

    (* ramstyle = "M10K" *) reg [79:0] tr [0:(1 << TAW)-1];
    reg  [79:0]    tr_q_r;
    wire [TAW-1:0] wr_ix;
    wire [TAW-1:0] rd_ix;

    always @(posedge clk) begin
      if (!reset && tr_wr) tr[wr_ix] <= {cpu_cs, issue_eip, cpu_sp, cpu_flags};
    end
    always @(posedge clk) begin
      tr_q_r <= tr[rd_ix];
    end

    if (IS_LAST) begin : g_last
      reg                    hdr_zero  = 1'b0;
      reg [POST_W-1:0]       tr_post   = {POST_W{1'b0}};
      reg [EFF_TRACE_AW-1:0] tr_wp     = {EFF_TRACE_AW{1'b0}};
      reg                    rec_bank  = 1'b0;
      reg                    cand_bank = 1'b0;
      reg                    in_post   = 1'b0;
      reg                    have_cand = 1'b0;
      reg [EFF_TRACE_AW:0]   fill      = {(EFF_TRACE_AW + 1){1'b0}};
      reg [EFF_TRACE_AW:0]   cand_fill = {(EFF_TRACE_AW + 1){1'b0}};
      reg [EFF_TRACE_AW-1:0] cand_wp   = {EFF_TRACE_AW{1'b0}};
      reg [31:0]             quiet     = 32'd0;
      reg [31:0]             lv_addr   = 32'd0;
      reg [31:0]             lv_data   = 32'd0;
      reg [3:0]              lv_be     = 4'd0;

      assign wr_ix   = {rec_bank, tr_wp};
      assign rd_ix   = {cand_bank, rd_addr};
      assign d_total = cand_fill;
      assign d_start = cand_wp - cand_fill[EFF_TRACE_AW-1:0];

      wire l_hit = armed && !tr_frozen_r &&
                   ((TRIG_KIND == 1 && pc_hit) ||
                    (TRIG_KIND == 2 && wr_hit) ||
                    (TRIG_KIND == 3 && wrd_hit && wrd_val != 16'd0 && hdr_zero) ||
                    (TRIG_KIND == 4 && io_hit));
      wire [EFF_TRACE_AW-1:0] wp_n   = tr_wp + 1'b1;
      wire [EFF_TRACE_AW:0]   fill_n = (fill == D_FULL) ? D_FULL : fill + 1'b1;
      wire [31:0] hit_addr = (TRIG_KIND == 1) ? issue_eip : (TRIG_KIND == 4) ? {16'd0, lio_addr} : m_addr;
      wire [31:0] hit_data = (TRIG_KIND == 1) ? {16'd0, cpu_cs} : (TRIG_KIND == 4) ? io_tdata : m_wdata;
      wire [3:0]  hit_be   = (TRIG_KIND == 2) ? m_be : 4'd0;
      wire l_commit = (POST == 0) ? l_hit : (in_post && !l_hit && tr_wr && (tr_post == POST_LAST));

      always @(posedge clk) begin
        if (reset) begin
          hdr_zero    <= 1'b0;
          tr_wp       <= {EFF_TRACE_AW{1'b0}};
          fill        <= {(EFF_TRACE_AW + 1){1'b0}};
          tr_post     <= {POST_W{1'b0}};
          in_post     <= 1'b0;
          have_cand   <= 1'b0;
          quiet       <= 32'd0;
          rec_bank    <= 1'b0;
          cand_bank   <= 1'b0;
          cand_wp     <= {EFF_TRACE_AW{1'b0}};
          cand_fill   <= {(EFF_TRACE_AW + 1){1'b0}};
          lv_addr     <= 32'd0;
          lv_data     <= 32'd0;
          lv_be       <= 4'd0;
          tr_frozen_r <= 1'b0;
          trg_stage_r <= 2'd0;
          trg_addr_r  <= 32'd0;
          trg_data_r  <= 32'd0;
          trg_be_r    <= 4'd0;
        end else begin
          if (TRIG_KIND == 3 && armed && wrd_hit && !tr_frozen_r && wrd_val == 16'd0)
            hdr_zero <= 1'b1;
          tr_wp   <= l_commit ? {EFF_TRACE_AW{1'b0}}       : tr_wr ? wp_n   : tr_wp;
          fill    <= l_commit ? {(EFF_TRACE_AW + 1){1'b0}} : tr_wr ? fill_n : fill;
          tr_post <= (l_hit || l_commit) ? {POST_W{1'b0}} : (tr_wr && in_post) ? (tr_post + 1'b1) : tr_post;
          if (l_commit) begin
            in_post     <= 1'b0;
            have_cand   <= 1'b1;
            quiet       <= 32'd0;
            cand_bank   <= rec_bank;
            cand_wp     <= tr_wr ? wp_n   : tr_wp;
            cand_fill   <= tr_wr ? fill_n : fill;
            rec_bank    <= ~rec_bank;
            trg_stage_r <= 2'd1;
            trg_addr_r  <= (POST == 0) ? hit_addr : lv_addr;
            trg_data_r  <= (POST == 0) ? hit_data : lv_data;
            trg_be_r    <= (POST == 0) ? hit_be   : lv_be;
          end else if (l_hit) begin
            in_post <= 1'b1;
            lv_addr <= hit_addr;
            lv_data <= hit_data;
            lv_be   <= hit_be;
          end else if (have_cand && !in_post && !tr_frozen_r && ms_tick) begin
            quiet <= quiet + 32'd1;
            if (quiet + 32'd1 >= LAST_MS) tr_frozen_r <= 1'b1;
          end
        end
      end
    end else begin : g_tr
      reg                    hdr_zero = 1'b0;
      reg                    stage1   = 1'b0;
      reg                    tr_trig  = 1'b0;
      reg [POST_W-1:0]       tr_post  = {POST_W{1'b0}};
      reg [EFF_TRACE_AW-1:0] tr_wp    = {EFF_TRACE_AW{1'b0}};

      assign wr_ix   = tr_wp;
      assign rd_ix   = rd_addr;
      assign d_total = D_FULL;
      assign d_start = tr_wp;

      wire s1_fire = armed && !stage1 && !tr_trig && !tr_frozen_r &&
                     ((TRIG_KIND == 1 && pc_hit) ||
                      (TRIG_KIND == 2 && wr_hit) ||
                      (TRIG_KIND == 3 && wrd_hit && wrd_val != 16'd0 && hdr_zero) ||
                      (TRIG_KIND == 4 && io_hit));
      wire s2_fire = HAS_STAGE2 && stage1 && !tr_trig && !tr_frozen_r && acc_wr &&
                     m_addr >= TRIG2_LO && m_addr < TRIG2_HI;

      always @(posedge clk) begin
        if (reset) begin
          hdr_zero    <= 1'b0;
          stage1      <= 1'b0;
          tr_trig     <= 1'b0;
          tr_frozen_r <= 1'b0;
          tr_post     <= {POST_W{1'b0}};
          tr_wp       <= {EFF_TRACE_AW{1'b0}};
          trg_stage_r <= 2'd0;
          trg_addr_r  <= 32'd0;
          trg_data_r  <= 32'd0;
          trg_be_r    <= 4'd0;
        end else begin
          if (tr_wr) begin
            tr_wp <= tr_wp + 1'b1;
            if (tr_trig) begin
              tr_post <= tr_post + 1'b1;
              if (tr_post == POST_LAST) tr_frozen_r <= 1'b1;
            end
          end
          if (TRIG_KIND == 3 && armed && wrd_hit && !stage1 && !tr_trig && wrd_val == 16'd0)
            hdr_zero <= 1'b1;
          if (s1_fire) begin
            trg_stage_r <= 2'd1;
            trg_addr_r  <= (TRIG_KIND == 1) ? issue_eip : (TRIG_KIND == 4) ? {16'd0, lio_addr} : m_addr;
            trg_data_r  <= (TRIG_KIND == 1) ? {16'd0, cpu_cs} : (TRIG_KIND == 4) ? io_tdata : m_wdata;
            trg_be_r    <= (TRIG_KIND == 1 || TRIG_KIND == 4) ? 4'd0 : m_be;
            if (HAS_STAGE2) stage1 <= 1'b1;
            else tr_trig <= 1'b1;
          end
          if (s2_fire) begin
            tr_trig     <= 1'b1;
            trg_stage_r <= 2'd2;
            trg_addr_r  <= m_addr;
            trg_data_r  <= m_wdata;
            trg_be_r    <= m_be;
          end
          if (POST == 0 && (tr_trig || (s1_fire && !HAS_STAGE2) || s2_fire))
            tr_frozen_r <= 1'b1;
        end
      end
    end

    assign tr_frozen = tr_frozen_r;
    assign tr_q      = tr_q_r;
    assign trg_stage = trg_stage_r;
    assign trg_addr  = trg_addr_r;
    assign trg_data  = trg_data_r;
    assign trg_be    = trg_be_r;
  end else begin : g_no_trace
    assign tr_frozen = 1'b0;
    assign d_total   = {(EFF_TRACE_AW + 1){1'b0}};
    assign d_start   = {EFF_TRACE_AW{1'b0}};
    assign tr_q      = 80'd0;
    assign trg_stage = 2'd0;
    assign trg_addr  = 32'd0;
    assign trg_data  = 32'd0;
    assign trg_be    = 4'd0;
  end endgenerate
endmodule
/* verilator lint_on UNSIGNED */
/* verilator lint_on UNUSEDPARAM */
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on PROCASSINIT */
`default_nettype wire
