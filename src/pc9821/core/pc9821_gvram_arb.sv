`default_nettype none

module pc9821_gvram_arb #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input wire clk,
    input wire reset,

    input wire        access_page,

    input wire        timing_xe10,
    input wire        gfx_scan_on,
    input wire  [1:0] xe10_mode,

    input  wire [1:0]   win_plane,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [14:0]  win_offset,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [31:0]  cpu_din,
    input  wire [3:0]   cpu_din_z,
    input  wire [3:0]   cpu_din_f,
    input  wire [3:0]   cpu_be,
    input  wire         cpu_line_read,
    input  wire         cpu_valid,
    input  wire         cpu_write,
    output wire [31:0]  cpu_dout,
    output wire [31:0]  cpu_line_word,
    output wire         cpu_ready,
    output wire         cpu_resp_valid,
    output wire         cpu_line_word_valid,

    input wire grcg_expand_gate,
    input wire grcg_tcr_gate,
    input wire egc_gate,

    input  wire        grcg_cl_cap,
    input  wire        grcg_cl_arm,
    input  wire        grcg_cl_cap_rmw,
    input  wire        grcg_cl_cap_burst,
    input  wire        grcg_cl_cap_pair_high,
    input  wire [15:0] grcg_cl_cap_addr,
    input  wire [3:0]  grcg_cl_cap_wbe,
    input  wire [31:0] grcg_cl_cap_wdata,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [63:0] grcg_cl_cap_wdata2,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [3:0]  grcg_cl_cap_be,
    input  wire        grcg_cl_hold_valid,
    input  wire        grcg_cl_hold_write,
    input  wire        grcg_cl_hold_burst,
    input  wire [15:0] grcg_cl_hold_addr,
    input  wire [3:0]  grcg_cl_hold_wbe,
    input  wire [31:0] grcg_cl_hold_wdata,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [63:0] grcg_cl_hold_wdata2,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [3:0]  grcg_cl_hold_be,
    input  wire        grcg_cl_hold_rmw,
    input  wire [3:0]  grcg_cl_hold_datum0,
    input  wire [3:0]  grcg_cl_hold_mergeable,
    input  wire [31:0] grcg_cl_tile,
    output wire        grcg_cl_ready,
    input  wire [31:0] grcg_cpu_dout,
    input  wire        grcg_cpu_ready,
    output wire        grcg_rd_hold,
    input  wire        grcg_cpu_resp_valid,
    input  wire        grcg_dbg_busy,
    input  wire        grcg_dbg_rmw,
    input  wire        grcg_dbg_write,

    input  wire        egc_cl_valid,
    input  wire        egc_cl_write,
    input  wire [15:0] egc_cl_addr,
    input  wire [31:0] egc_cl_wdata,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [3:0]  egc_cl_datum0,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [3:0]  egc_cl_wbe,
    input  wire        egc_cl_burst,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [63:0] egc_cl_wdata2,
    /* verilator lint_on UNUSEDSIGNAL */
    output wire        egc_cl_ready,
    input  wire [31:0] egc_cpu_dout,
    input  wire        egc_cpu_ready,
    input  wire        egc_cpu_resp_valid,
    input  wire        egc_dbg_busy,

    output wire        own_grcg,
    output wire        own_egc,

    output wire [31:0] cl_rdata,
    output wire        grcg_cl_done,
    output wire        egc_cl_done,

    output reg  [15:0] gma_addr,
    output reg  [31:0] gma_din,
    output reg   [3:0] gma_be,
    output reg         gma_we,
    output reg         gma_en,
    input  wire [31:0] gma_dout,

    output wire [127:0] dbg_gfx_stats,
    output wire         dbg_walk_start,
    output wire         dbg_walk_cycle,
    output wire         dbg_gr_owned,
    output wire         dbg_eg_owned,
    output wire         dbg_pw_owned,
    output wire         dbg_access_page
);
  import pc9821_xe10_timing_pkg::*;

  wire        cc_valid;
  wire        cc_ready;
  wire        cc_write;
  wire [15:0] cc_addr;
  wire [3:0]  cc_wbe;
  wire [31:0] cc_rdata;
  wire        cc_done;

  wire        grcg_cl_valid  = grcg_cl_cap | grcg_cl_hold_valid;
  wire        grcg_cl_write  = grcg_cl_cap ? 1'b1               : grcg_cl_hold_write;
  wire        grcg_cl_burst  = grcg_cl_cap ? grcg_cl_cap_burst  : grcg_cl_hold_burst;
  wire [15:0] grcg_cl_addr   = grcg_cl_cap ? grcg_cl_cap_addr   : grcg_cl_hold_addr;
  wire  [3:0] grcg_cl_wbe    = grcg_cl_cap ? grcg_cl_cap_wbe    : grcg_cl_hold_wbe;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [31:0] grcg_cl_wdata  = grcg_cl_cap ? grcg_cl_cap_wdata  : grcg_cl_hold_wdata;
  wire [31:0] grcg_cl_wdata2_hi = grcg_cl_cap ? grcg_cl_cap_wdata2[63:32] : grcg_cl_hold_wdata2[63:32];
  /* verilator lint_on UNUSEDSIGNAL */
  wire  [3:0] grcg_cl_be     = grcg_cl_cap ? grcg_cl_cap_be     : grcg_cl_hold_be;
  wire        grcg_cl_rmw    = grcg_cl_cap ? grcg_cl_cap_rmw    : grcg_cl_hold_rmw;

  localparam [3:0] C_IDLE  = 4'd0,
                   C_VAL   = 4'd1,
                   C_WAIT  = 4'd2,
                   C_RESP  = 4'd3,
                   C_RESP2 = 4'd4,
                   C_MWAIT = 4'd5;

  // EGC, then GRCG, then plain. The GRCG takes a read only in tile-compare mode, 0x80 (NP2kai vacctbl).
  reg  [2:0]  gstate;
  reg         m_mode;
  reg  [3:0]  cs;

  wire        any_inflight = (gstate != G_IDLE) || m_mode || (cs != C_IDLE) ||
                             grcg_dbg_busy || egc_dbg_busy;
  wire        cc_owns_egc_comb  = egc_gate && !cpu_line_read;
  wire        cc_owns_grcg_comb = !cc_owns_egc_comb &&
                                  ((cpu_write && grcg_expand_gate) ||
                                   (!cpu_write && grcg_tcr_gate && !cpu_line_read));
  reg         own_egc_q, own_grcg_q;
  always @(posedge clk) begin
    if (reset) begin
      own_egc_q  <= 1'b0;
      own_grcg_q <= 1'b0;
    end else if (!any_inflight) begin
      own_egc_q  <= cc_owns_egc_comb;
      own_grcg_q <= cc_owns_grcg_comb;
    end
  end
  wire cc_owns_egc   = any_inflight ? own_egc_q  : cc_owns_egc_comb;
  wire cc_owns_grcg  = any_inflight ? own_grcg_q : cc_owns_grcg_comb;
  wire cc_owns_plain = !cc_owns_egc && !cc_owns_grcg;

  reg         c_cl_valid;
  reg [15:0]  c_cl_addr;
  reg [31:0]  c_cl_wdata;
  reg [3:0]   c_cl_wbe;

  assign cc_valid = cc_owns_plain ? c_cl_valid :
                    cc_owns_grcg  ? grcg_cl_valid : egc_cl_valid;
  assign cc_write = cc_owns_plain ? cpu_write :
                    cc_owns_grcg  ? grcg_cl_write : egc_cl_write;
  assign cc_addr  = cc_owns_plain ? c_cl_addr :
                    cc_owns_grcg  ? grcg_cl_addr : egc_cl_addr;
  assign cc_wbe   = cc_owns_plain ? c_cl_wbe :
                    cc_owns_grcg  ? grcg_cl_wbe : egc_cl_wbe;
  wire        cc_burst;
  assign cc_burst     = (cc_owns_egc && egc_cl_burst) || (cc_owns_grcg && grcg_cl_burst);

  wire cc_plain_ready = cc_owns_plain && cc_ready;
  wire cc_grcg_ready  = cc_owns_grcg  && cc_ready;
  wire cc_egc_ready   = cc_owns_egc   && cc_ready;
  wire cc_plain_done  = cc_owns_plain && cc_done;
  wire cc_egc_done    = cc_owns_egc   && cc_done;
  assign grcg_cl_ready = cc_grcg_ready;
  assign egc_cl_ready  = cc_egc_ready;
  assign grcg_cl_done  = cc_done;
  assign egc_cl_done   = cc_egc_done;
  assign own_grcg      = cc_owns_grcg;
  assign own_egc       = cc_owns_egc;

  reg [3:0]   c_be;
  reg [1:0]   c_plane;
  reg         c_page;
  reg [31:0]  c_line_word_r;
  reg         c_line_beat_q;
  reg         c_line_ready_q;
  reg [4:0]   c_line_n;
  reg [14:0]  c_line_base;
  reg         c_line_mode;
  reg         c_write_q;
  reg         c_store_ready_q;

  wire [14:0] c_col  = c_line_base + {10'd0, c_line_n[3:0]};

  wire  [3:0] cpu_din_datum0 = cpu_din_z;
  wire  [3:0] cpu_din_datmid = ~cpu_din_z & ~cpu_din_f;

  // docs/dev/gvram-timing.md (docs/probes GFX2, GFXB, XE10X RDLAT and MISAL).
  localparam [15:0] GVRAM_RD_HOLD = 16'((SYS_CLOCK_HZ * 64'd478 + 64'd500_000_000) / 64'd1_000_000_000);
  localparam [15:0] GVRAM_WR_HOLD = 16'((SYS_CLOCK_HZ * 64'd142 + 64'd500_000_000) / 64'd1_000_000_000);
  localparam [15:0] GVRAM_GR_HOLD = 16'((SYS_CLOCK_HZ * 64'd104 + 64'd500_000_000) / 64'd1_000_000_000);

  // Line reads, one period per line: docs/dev/gvram-timing.md#line-reads-code-fetched-from-the-planes.
  localparam [15:0] GVRAM_LINE_HOLD = 16'(4 * GVRAM_RD_HOLD);
  localparam integer XE10_CODE_LINE_NS = 2910;
  localparam [15:0] XE10_LINE_HOLD = 16'((SYS_CLOCK_HZ * 64'(XE10_CODE_LINE_NS) + 64'd500_000_000) / 64'd1_000_000_000);

  // docs/dev/gvram-timing.md
  localparam integer XE10_MEM_CPU_CYC = 8;
  localparam integer XE10_RD_PORT_PLAIN = 2;
  localparam integer XE10_RD_PORT_TCR   = 3;

  reg         timing_xe10_q, gfx_scan_q;
  reg  [1:0]  mode_q;
  always @(posedge clk) begin
    if (reset) begin
      timing_xe10_q <= 1'b0;
      gfx_scan_q    <= 1'b0;
      mode_q        <= 2'd0;
    end else begin
      timing_xe10_q <= timing_xe10;
      gfx_scan_q    <= gfx_scan_on;
      mode_q        <= xe10_mode;
    end
  end

  wire        acc_wr    = cc_owns_plain ? c_write_q : cc_write;
  wire [15:0] acc_hold_fast = (cc_owns_grcg && acc_wr) ? GVRAM_GR_HOLD :
                              acc_wr                    ? GVRAM_WR_HOLD : GVRAM_RD_HOLD;
  localparam [15:0] HOLD_FAST_MAX = (GVRAM_RD_HOLD > GVRAM_WR_HOLD)
                                    ? ((GVRAM_RD_HOLD > GVRAM_GR_HOLD) ? GVRAM_RD_HOLD : GVRAM_GR_HOLD)
                                    : ((GVRAM_WR_HOLD > GVRAM_GR_HOLD) ? GVRAM_WR_HOLD : GVRAM_GR_HOLD);
  localparam [15:0] HOLD_XE10_MAX = 16'((64'(SYS_CLOCK_HZ) * 64'(XE10_GV_MAX_NS_X10) + 64'd5_000_000_000) /
                                         64'd10_000_000_000);
  localparam [15:0] HOLD_RD_MAX = (HOLD_FAST_MAX > HOLD_XE10_MAX) ? HOLD_FAST_MAX : HOLD_XE10_MAX;
  localparam [15:0] HOLD_LINE_MAX = (GVRAM_LINE_HOLD > XE10_LINE_HOLD) ? GVRAM_LINE_HOLD : XE10_LINE_HOLD;
  localparam [15:0] HOLD_MAX = (HOLD_RD_MAX > HOLD_LINE_MAX) ? HOLD_RD_MAX : HOLD_LINE_MAX;
  localparam integer HOLD_BITS = ($clog2(HOLD_MAX + 1) < 1) ? 1 : $clog2(HOLD_MAX + 1);

  wire [2:0] gv_sel = {mode_q, 1'b0} + {2'b00, gfx_scan_q};
  reg  [2:0] gv_sel_q;
  always @(posedge clk) gv_sel_q <= gv_sel;
  wire [10*HOLD_BITS-1:0] gv_ld;
  genvar gc;
  generate
    for (gc = 0; gc < 10; gc = gc + 1) begin : g_gv_row
      localparam integer BASE = XE10_GV_RD_PLAIN_1W + XE10_PER_CLASS * gc;
      localparam integer SUBI = (gc == 0 || gc == 1) ? XE10_MEM_CPU_CYC + XE10_RD_PORT_PLAIN :
                                (gc == 2 || gc == 3) ? XE10_MEM_CPU_CYC + XE10_RD_PORT_TCR : 1;
      localparam [63:0]  SUB  = 64'(SUBI);
      wire [XE10_PER_CLASS*16-1:0] e;
      genvar ge;
      for (ge = 0; ge < XE10_PER_CLASS; ge = ge + 1) begin : g_e
        localparam [63:0] C = (64'(SYS_CLOCK_HZ) * {48'd0, XE10_NS_X10[16 * (BASE + ge) +: 16]} + 64'd5_000_000_000) / 64'd10_000_000_000;
        assign e[16 * ge +: 16] = 16'((C > SUB) ? (C - SUB) : 64'd0);
      end
      wire [HOLD_BITS-1:0] ld = HOLD_BITS'(e[16 * gv_sel_q +: 16]);
      assign gv_ld[HOLD_BITS * gc +: HOLD_BITS] = ld;
    end
  endgenerate

  wire        acc_gr_2w = (|grcg_cl_be[1:0]) && (|grcg_cl_be[3:2]);
  wire        acc_pl_2w = (|c_be[1:0]) && (|c_be[3:2]);
  wire        acc_2w    = cc_owns_grcg ? acc_gr_2w : acc_pl_2w;
  wire [3:0]  acc_cls   = !acc_wr      ? (cc_owns_grcg ? 4'd2 : 4'd0) :
                          !cc_owns_grcg ? 4'd4 :
                          grcg_cl_rmw   ? 4'd8 : 4'd6;
  wire [3:0]  acc_idx   = acc_cls + {3'b000, acc_2w};
  wire [HOLD_BITS-1:0] acc_ld_x = gv_ld[HOLD_BITS * {28'd0, acc_idx} +: HOLD_BITS];
  wire [HOLD_BITS-1:0] acc_ld_f = (acc_hold_fast == 16'd0) ? {HOLD_BITS{1'b0}}
                                                           : HOLD_BITS'(acc_hold_fast - 16'd1);
  // A line's period is armed by its first byte; its other fifteen bytes run inside it.
  wire        line_acc   = cc_owns_plain && c_line_mode;
  wire        line_inner = line_acc && (c_line_n != 5'd0);
  wire [HOLD_BITS-1:0] line_ld  = HOLD_BITS'((timing_xe10_q ? XE10_LINE_HOLD : GVRAM_LINE_HOLD) - 16'd1);
  wire [HOLD_BITS-1:0] acc_ld   = line_acc ? line_ld : timing_xe10_q ? acc_ld_x : acc_ld_f;
  reg         gr_arm_pend;
  wire        acc_arm   = cc_owns_plain ? !line_inner :
                          cc_owns_grcg  ? (cc_write ? (grcg_cl_cap || gr_arm_pend) : 1'b1) : 1'b0;
  reg  [HOLD_BITS-1:0] hold_left;
  wire        hold_busy = (hold_left != {HOLD_BITS{1'b0}});
  wire        rd_hold   = timing_xe10_q && hold_busy;
  assign grcg_rd_hold   = rd_hold;

  wire        gr_same_store = timing_xe10_q && cc_owns_grcg && cc_write &&
                              !grcg_cl_cap && !gr_arm_pend;
  wire        accept_ok = (gstate == G_IDLE) && !m_mode &&
                          (cc_owns_egc || !hold_busy || gr_same_store || line_inner);

  always @(posedge clk) begin
    if (reset) begin
      hold_left   <= {HOLD_BITS{1'b0}};
      gr_arm_pend <= 1'b0;
    end else begin
      if (cc_ready && cc_owns_grcg) gr_arm_pend <= 1'b0;
      else if (grcg_cl_arm)         gr_arm_pend <= 1'b1;
      if (cc_ready && acc_arm)
        hold_left <= acc_ld;
      else if (hold_left != {HOLD_BITS{1'b0}}) hold_left <= hold_left - 1'b1;
    end
  end

`ifdef VERILATOR
  reg cap_taken_q;
  always @(posedge clk) begin
    if (reset) cap_taken_q <= 1'b0;
    else begin
      if (cap_taken_q && gr_arm_pend)
        $error("pc9821_gvram_arb: a capture accepted in its own cycle left gr_arm_pend set - the next request of that CPU store would re-arm a period already charged (R2/R3/R8)");
      cap_taken_q <= grcg_cl_cap && cc_ready;
    end
  end
`endif

  wire        c_many       = (cs == C_MWAIT);
  wire        cc_lane_many = (cc_owns_plain && c_many && !c_line_mode) ||
                             (cc_owns_grcg && grcg_cl_write && !grcg_cl_burst);
  wire [1:0]  cc_byte_lane = c_plane;

  always @(posedge clk) begin
    if (reset) begin
      cs          <= C_IDLE;
      c_be        <= 4'd0;
      c_plane     <= 2'd0;
      c_page      <= 1'b0;
      c_line_word_r <= 32'd0;
      c_line_beat_q <= 1'b0;
      c_line_ready_q <= 1'b0;
      c_line_n    <= 5'd0;
      c_line_base <= 15'd0;
      c_line_mode <= 1'b0;
      c_write_q   <= 1'b0;
      c_store_ready_q <= 1'b0;
      c_cl_valid  <= 1'b0;
      c_cl_addr   <= 16'd0;
      c_cl_wdata  <= 32'd0;
      c_cl_wbe    <= 4'hF;
    end else begin
      if (cc_plain_ready) c_cl_valid <= 1'b0;
      c_store_ready_q <= 1'b0;
      c_line_beat_q  <= 1'b0;
      c_line_ready_q <= 1'b0;
      case (cs)
        C_IDLE: if (cpu_valid && cc_owns_plain) begin
          c_be        <= cpu_be;
          c_plane     <= win_plane;
          c_page      <= access_page;
          c_line_n    <= 5'd0;
          c_line_base <= {win_offset[14:4], 4'b0000};
          c_line_mode <= cpu_line_read;
          c_write_q   <= cpu_write;
          if (cpu_line_read) begin
            c_line_ready_q <= 1'b1;
            cs <= C_VAL;
          end else begin
            c_cl_valid <= 1'b1;
            c_cl_addr  <= {access_page, {win_offset[14:2], 2'b00}};
            c_cl_wdata <= cpu_din;
            c_cl_wbe   <= 4'hF;
            if (cpu_write) c_store_ready_q <= 1'b1;
            cs         <= C_MWAIT;
          end
        end

        C_VAL: begin
          c_cl_valid <= 1'b1;
          c_cl_addr  <= {c_page, c_col};
          c_cl_wdata <= 32'd0;
          c_cl_wbe   <= 4'hF;
          cs         <= C_WAIT;
        end

        C_WAIT: if (cc_plain_done) begin
          c_line_word_r <= {cc_rdata[{c_plane, 3'b000} +: 8], c_line_word_r[31:8]};
          if (c_line_n[1:0] == 2'd3) c_line_beat_q <= 1'b1;
          if (c_line_n == 5'd15) begin
            c_line_n <= 5'd16;
            cs       <= C_RESP;
          end else begin
            c_line_n <= c_line_n + 5'd1;
            cs       <= C_VAL;
          end
        end

        C_MWAIT: if (cc_plain_done) begin
          if (!c_write_q) begin
            cs       <= C_RESP;
          end else begin
            cs <= C_IDLE;
          end
        end

        C_RESP:  if (!rd_hold || c_line_mode) cs <= C_RESP2;
        C_RESP2: cs <= C_IDLE;
        default: cs <= C_IDLE;
      endcase
    end
  end

  reg  [2:0] m_lane;

  localparam [2:0] G_IDLE = 3'd0,
                   G_RDC  = 3'd1,
                   G_RMWC = 3'd2,
                   G_W2B  = 3'd3,
                   G_RBC  = 3'd4;

  reg [31:0] b_rdata;
  reg        b_done_r;
  reg [15:0] b_addr_q;
  reg  [2:0] rb_left_n;
  wire [15:0] b_addr_inc = {b_addr_q[15], (b_addr_q[14:0] + 15'd1)};

  wire        ef_wr   = cc_owns_plain ? c_write_q : cc_write;

  wire [3:0]  lane_datum0_hold = grcg_cl_hold_datum0;
  wire        lane_rmw_hold = ef_wr && cc_owns_grcg && grcg_cl_hold_rmw;
  wire        lane_rmw_cap  = ef_wr && cc_owns_grcg && grcg_cl_cap_rmw;
  wire [3:0]  lane_skip_hold  = lane_rmw_hold ? lane_datum0_hold : 4'd0;
  wire [3:0]  lane_live_hold  = (cc_owns_grcg ? grcg_cl_hold_be : c_be) & ~lane_skip_hold;
  wire [3:0]  lane_live_cap   = cpu_be & ~(lane_rmw_cap ? cpu_din_datum0 : 4'd0);
  wire        cap_arm         = grcg_cl_cap && !m_mode;
`ifdef VERILATOR
  always @(posedge clk) begin
    if (!reset && grcg_cl_cap && !(cc_owns_grcg && !m_mode))
      $error("pc9821_gvram_arb: cl_cap high while !(cc_owns_grcg && !m_mode) - the capture arm is only valid under its owner with no walk in flight (cap_arm invariant, step 5)");
  end
`endif
  wire [3:0]  lane_live       = cap_arm ? lane_live_cap : lane_live_hold;

  wire [2:0]  w_first_cap  = first_live(lane_live_cap);
  wire [2:0]  w_first_hold = first_live(lane_live_hold);
  wire [2:0]  w_lane_hold  = m_mode ? m_lane : w_first_hold;
  wire [2:0]  w_lane = cap_arm ? w_first_cap : w_lane_hold;
  wire [15:2] w_base = cc_addr[15:2];

  function automatic [2:0] first_live(input [3:0] l);
    integer fi;
    begin
      first_live = 3'd4;
      for (fi = 3; fi >= 0; fi = fi - 1)
        if (l[fi]) first_live = fi[2:0];
    end
  endfunction
  wire [2:0] w_first_lane = cap_arm ? w_first_cap : w_first_hold;
  integer mi;
  reg [2:0] w_next_lane;
  always @* begin
    w_next_lane = 3'd4;
    for (mi = 3; mi >= 0; mi = mi - 1)
      if (lane_live[mi] && (mi[2:0] > w_lane)) w_next_lane = mi[2:0];
  end

  wire walk_first  = (gstate == G_IDLE) && accept_ok && !m_mode && cc_valid && cc_lane_many &&
                     (cap_arm ? (|lane_live_cap) : (|lane_live_hold));
  wire walk_act    = m_mode || walk_first;
  wire walk_gr     = walk_act && cc_owns_grcg;

  wire [15:0] ef_addr = !walk_act ? cc_addr : {w_base, w_lane[1:0]};
  wire  [3:0] ef_wbe  = walk_gr ? cc_wbe :
                        !walk_act ? cc_wbe :
                        (4'h1 << cc_byte_lane);

  wire        gr_merge  = walk_gr &&
              (cap_arm ? (lane_rmw_cap  && cpu_din_datmid[w_first_cap[1:0]])
                       : (lane_rmw_hold && grcg_cl_hold_mergeable[w_lane_hold[1:0]]));

  wire [1:0]  rb_c0     = ef_wbe[0] ? 2'd0 : ef_wbe[1] ? 2'd1 : ef_wbe[2] ? 2'd2 : 2'd3;
  wire [1:0]  rb_c1     = ef_wbe[3] ? 2'd3 : ef_wbe[2] ? 2'd2 : ef_wbe[1] ? 2'd1 : 2'd0;
  wire [2:0]  rd_cnt    = {1'b0, rb_c1} - {1'b0, rb_c0} + 3'd1;
  wire cc_rd_burst = cc_burst && !cc_write && !m_mode;

  wire burst_fits = cc_burst && cc_write && !m_mode;
`ifdef VERILATOR
  reg txn_live_q;
  always @(posedge clk) begin
    if (cc_burst && cc_write && !m_mode && (ef_wbe != 4'hF))
      $error("pc9821_gvram_arb: partial write burst (ef_wbe=%b) - the two-word path writes full words",
             ef_wbe);
    if (!reset && b_done_r && !txn_live_q)
      $error("pc9821_gvram_arb: a done pulse with no transaction accepted or in flight the cycle before (check 1)");
    if (!reset && b_done_r && cc_ready && any_inflight)
      $error("pc9821_gvram_arb: a done masked by a same-cycle accept while a client is in flight - the waiting client wedges (check 2)");
    if (!reset && cc_ready && ((gstate != G_IDLE) || m_mode))
      $error("pc9821_gvram_arb: a client accepted mid-drain - the posted write's read-after-write ordering has no WCB to fall back on (check 3)");
    if (!reset && cc_ready && cc_burst && cc_write && cc_owns_grcg && grcg_cl_rmw &&
        (grcg_cl_wdata != 32'hFFFF_FFFF))
      $error("pc9821_gvram_arb: GRCG RMW burst with datum %08x - the burst path drops the merge, so a burst needs a 0xFF datum (check 4)",
             grcg_cl_wdata);
  end

  reg  in_flight_d, own_egc_d, own_grcg_d;
  always @(posedge clk) begin
    if (reset) begin
      txn_live_q <= 1'b0;
      in_flight_d <= 1'b0;
      own_egc_d   <= 1'b0;
      own_grcg_d  <= 1'b0;
    end else begin
      txn_live_q <= any_inflight || cc_ready;
      if (any_inflight && in_flight_d &&
          ((cc_owns_egc != own_egc_d) || (cc_owns_grcg != own_grcg_d)))
        $error("pc9821_gvram_arb: the in-flight owner moved mid-transaction (egc %b->%b grcg %b->%b) - the owner latch must hold for the transaction's life",
               own_egc_d, cc_owns_egc, own_grcg_d, cc_owns_grcg);
      in_flight_d <= any_inflight;
      own_egc_d   <= cc_owns_egc;
      own_grcg_d  <= cc_owns_grcg;
    end
  end

  reg        gr_walk_d, grcg_cl_rmw_d;
  reg  [3:0] grcg_cl_wbe_d;
  reg [31:0] grcg_cl_wdata_d;
  always @(posedge clk) begin
    if (reset) begin
      gr_walk_d       <= 1'b0;
      grcg_cl_rmw_d   <= 1'b0;
      grcg_cl_wbe_d   <= 4'hF;
      grcg_cl_wdata_d <= 32'd0;
    end else begin
      if (walk_gr && gr_walk_d &&
          ((grcg_cl_rmw != grcg_cl_rmw_d) || (grcg_cl_wbe != grcg_cl_wbe_d) ||
           (grcg_cl_wdata != grcg_cl_wdata_d)))
        $error("pc9821_gvram_arb: the GRCG's cl_rmw/cl_wbe/cl_wdata moved mid-walk - it must hold them until its own cl_done (check 6)");
      gr_walk_d       <= walk_gr;
      grcg_cl_rmw_d   <= grcg_cl_rmw;
      grcg_cl_wbe_d   <= grcg_cl_wbe;
      grcg_cl_wdata_d <= grcg_cl_wdata;
    end
  end

  reg        chk_m_mode_d, chk_w_write_d;
  reg [15:2] chk_w_base_d;
  reg  [3:0] chk_w_be_d;
  reg [31:0] chk_w_tile_d, chk_w2_hi_d;
  always @(posedge clk) begin
    if (reset) begin
      chk_m_mode_d  <= 1'b0;
      chk_w_write_d <= 1'b0;
      chk_w_base_d  <= 14'd0;
      chk_w_be_d    <= 4'd0;
      chk_w_tile_d  <= 32'd0;
      chk_w2_hi_d   <= 32'd0;
    end else begin
      if (m_mode && chk_m_mode_d) begin
        if (ef_wr !== chk_w_write_d)
          $error("pc9821_gvram_arb: ef_wr moved mid-walk");
        if (w_base !== chk_w_base_d)
          $error("pc9821_gvram_arb: w_base moved mid-walk");
        if ((cc_owns_grcg ? grcg_cl_hold_be : c_be) !== chk_w_be_d)
          $error("pc9821_gvram_arb: walk byte-enables moved mid-walk");
        if (cc_owns_grcg && (grcg_cl_tile !== chk_w_tile_d))
          $error("pc9821_gvram_arb: grcg_cl_tile moved mid-walk");
      end
      if (gstate == G_IDLE && cc_valid && accept_ok && !cc_lane_many && burst_fits) begin
        chk_w2_hi_d <= cc_owns_grcg ? grcg_cl_wdata2_hi : egc_cl_wdata2[63:32];
        if (cc_owns_egc && (egc_cl_wdata !== egc_cl_wdata2[31:0]))
          $error("pc9821_gvram_arb: EGC write burst beat 0 egc_cl_wdata != egc_cl_wdata2[31:0]");
        if (cc_owns_grcg && ((grcg_cl_cap ? grcg_cl_cap_wdata2[31:0] : grcg_cl_hold_wdata2[31:0]) !== grcg_cl_tile))
          $error("pc9821_gvram_arb: GRCG write burst beat 0 wdata2[31:0] != grcg_cl_tile");
      end
      if (gstate == G_W2B && ((cc_owns_grcg ? grcg_cl_tile : egc_cl_wdata2[63:32]) !== chk_w2_hi_d))
        $error("pc9821_gvram_arb: G_W2B beat-1 write data moved or disagrees with wdata2[63:32]");
      if (gstate == G_RBC && (rb_left_n != 3'd1) && (b_addr_q[1:0] == 2'b11))
        $error("pc9821_gvram_arb: G_RBC increment crossed dword boundary (b_addr_q=%04x)", b_addr_q);
      chk_m_mode_d  <= m_mode || walk_first;
      if (walk_first) begin
        chk_w_write_d <= ef_wr;
        chk_w_base_d  <= cc_addr[15:2];
        chk_w_be_d    <= cc_owns_grcg ? (cap_arm ? grcg_cl_cap_be : grcg_cl_hold_be) : c_be;
        chk_w_tile_d  <= grcg_cl_tile;
      end
    end
  end
`endif

  assign dbg_walk_start = walk_first;
  assign dbg_walk_cycle = walk_act;

  genvar pk;
  generate
    for (pk = 0; pk < 4; pk = pk + 1) begin : pq
      localparam CAP   = (pk >= 1);
      localparam BURST = (pk >= 2);
      localparam PH    = (pk == 3);
      wire        a_valid  = CAP ? 1'b1               : grcg_cl_hold_valid;
      wire        a_write  = CAP ? 1'b1               : grcg_cl_hold_write;
      wire        a_burst  = CAP ? BURST              : grcg_cl_hold_burst;
      wire [15:0] a_addr   = CAP ? {grcg_cl_cap_addr[15:2], PH, 1'b0} : grcg_cl_hold_addr;
      wire  [3:0] a_wbe    = CAP ? grcg_cl_cap_wbe    : grcg_cl_hold_wbe;
      wire [31:0] a_wdata  = CAP ? (BURST ? 32'hFFFF_FFFF : cpu_din) : grcg_cl_hold_wdata;
      wire        a_rmw    = CAP ? grcg_cl_cap_rmw    : grcg_cl_hold_rmw;
      wire        x_valid  = cc_owns_plain ? c_cl_valid : cc_owns_grcg ? a_valid  : egc_cl_valid;
      wire        x_write  = cc_owns_plain ? cpu_write  : cc_owns_grcg ? a_write  : egc_cl_write;
      wire [15:0] x_addr   = cc_owns_plain ? c_cl_addr  : cc_owns_grcg ? a_addr   : egc_cl_addr;
      wire  [3:0] x_wbe    = cc_owns_plain ? c_cl_wbe   : cc_owns_grcg ? a_wbe    : egc_cl_wbe;
      wire        x_burst  = (cc_owns_egc && egc_cl_burst) || (cc_owns_grcg && a_burst);
      wire        x_lane_many = (cc_owns_plain && c_many && !c_line_mode) ||
                                (cc_owns_grcg && a_write && !a_burst);
      wire        x_ef_wr      = cc_owns_plain ? c_write_q : x_write;
      wire        x_cap_arm    = CAP && !m_mode;
      wire        xg_rmw_hold = a_write && grcg_cl_hold_rmw;
      wire        xg_rmw_cap  = a_write && grcg_cl_cap_rmw;
      wire  [3:0] xg_live_hold = grcg_cl_hold_be &
                                 ~(xg_rmw_hold ? lane_datum0_hold : 4'd0);
      wire  [3:0] xg_live_cap  = cpu_be & ~(xg_rmw_cap ? cpu_din_datum0 : 4'd0);
      /* verilator lint_off UNUSEDSIGNAL */
      wire  [2:0] xg_first_cap  = first_live(xg_live_cap);
      wire  [2:0] xg_first_hold = first_live(xg_live_hold);
      /* verilator lint_on UNUSEDSIGNAL */
      wire  [1:0] xg_lane_hold  = m_mode ? m_lane[1:0] : xg_first_hold[1:0];
      wire        xg_walk_first = (gstate == G_IDLE) && accept_ok && !m_mode && a_valid &&
                                  (a_write && !a_burst) &&
                                  (x_cap_arm ? (|xg_live_cap) : (|xg_live_hold));
      wire        xg_walk_act   = m_mode || xg_walk_first;
      wire        xg_merge      = xg_walk_act &&
                  (x_cap_arm ? (xg_rmw_cap  && cpu_din_datmid[xg_first_cap[1:0]])
                             : (xg_rmw_hold && grcg_cl_hold_mergeable[xg_lane_hold]));
      /* verilator lint_off UNUSEDSIGNAL */
      wire  [2:0] x_first_ng  = first_live(cpu_be);
      wire  [2:0] x_first_hng = first_live(c_be);
      /* verilator lint_on UNUSEDSIGNAL */
      wire  [1:0] x_lane_hold_ng = m_mode ? m_lane[1:0] : x_first_hng[1:0];
      wire  [1:0] x_lane_nog  = x_cap_arm ? x_first_ng[1:0] : x_lane_hold_ng;
      wire        x_walk_first_ng = (gstate == G_IDLE) && accept_ok && !m_mode && cc_owns_plain &&
                                    c_cl_valid && c_many && !c_line_mode &&
                                    (x_cap_arm ? (|cpu_be) : (|c_be));
      wire  [1:0] xg_lane      = x_cap_arm ? xg_first_cap[1:0] : xg_lane_hold;
      wire  [1:0] x_lane       = cc_owns_grcg ? xg_lane : x_lane_nog;
      wire [15:2] x_base       = x_addr[15:2];
      wire        x_walk_first = cc_owns_grcg ? xg_walk_first : x_walk_first_ng;
      wire        x_walk_act   = m_mode || x_walk_first;
      wire        x_walk_gr    = x_walk_act && cc_owns_grcg;
      wire  [7:0] x_ef_byte_nog = c_cl_wdata[{x_lane_nog, 3'b000} +: 8];
      wire [15:0] x_ef_addr = {x_base, x_walk_act ? x_lane[1:0] : x_addr[1:0]};
      wire  [3:0] x_ef_wbe  = x_walk_gr ? x_wbe :
                              !x_walk_act ? x_wbe :
                              (4'h1 << cc_byte_lane);
      wire [31:0] x_gr_emask = { {8{x_wbe[3]}}, {8{x_wbe[2]}}, {8{x_wbe[1]}}, {8{x_wbe[0]}} };
      wire  [7:0] x_gr_d_m   = a_wdata[{m_lane[1:0], 3'b000} +: 8];
      wire [31:0] x_gr_mask  = a_rmw ? (x_gr_emask & {4{x_gr_d_m}}) : x_gr_emask;
      wire        x_gr_merge = cc_owns_grcg && xg_merge;
      wire x_rd_burst   = x_burst && !x_write && !m_mode;
      wire x_burst_fits = x_burst && x_write && !m_mode;
      wire x_g_walk     = (gstate == G_IDLE) && x_walk_act;
      wire x_g_single   = (gstate == G_IDLE) && accept_ok && !m_mode && x_valid && !x_lane_many;
      reg         p_en, p_we;
      reg  [15:0] p_addr;
      reg  [31:0] p_din;
      reg   [3:0] p_be;
      always @* begin
        p_en   = 1'b0;
        p_we   = 1'b0;
        p_addr = b_addr_q;
        p_din  = 32'd0;
        p_be   = 4'hF;
        case (gstate)
          G_IDLE: begin
            p_addr = x_ef_addr;
            p_din  = cc_owns_grcg ? grcg_cl_tile :
                     cc_owns_plain ? {4{x_ef_byte_nog}} : egc_cl_wdata;
            p_be   = (x_burst_fits && !x_lane_many) ? 4'hF : x_ef_wbe;
            if (x_g_walk) begin
              p_en   = 1'b1;
              p_we   = x_ef_wr && !x_gr_merge;
            end else if (x_g_single) begin
              p_en   = 1'b1;
              p_we   = x_rd_burst ? 1'b0 : x_burst_fits ? 1'b1 : x_ef_wr;
            end
          end
          G_RMWC: begin
            p_en   = 1'b1;
            p_we   = 1'b1;
            p_addr = b_addr_q;
            p_din  = (gma_dout & ~x_gr_mask) | (grcg_cl_tile & x_gr_mask);
            p_be   = 4'hF;
          end
          G_W2B: begin
            p_en   = 1'b1;
            p_we   = 1'b1;
            // Wraps at 15 bits: NP2kai mem/memvram.c:42,114,136, mem/memegc.c:1131,1327.
            p_addr = b_addr_inc;
            p_din  = cc_owns_grcg ? grcg_cl_tile : egc_cl_wdata2[63:32];
            p_be   = 4'hF;
          end
          G_RBC: if (rb_left_n != 3'd1) begin
            p_en   = 1'b1;
            p_we   = 1'b0;
            p_addr = b_addr_inc;
          end
          default: ;
        endcase
      end
    end
  endgenerate

  always @* begin
    gma_en   = grcg_cl_cap ? (grcg_cl_cap_burst ? (grcg_cl_cap_pair_high ? pq[3].p_en : pq[2].p_en) : pq[1].p_en) : pq[0].p_en;
    gma_we   = grcg_cl_cap ? (grcg_cl_cap_burst ? (grcg_cl_cap_pair_high ? pq[3].p_we : pq[2].p_we) : pq[1].p_we) : pq[0].p_we;
    gma_addr = grcg_cl_cap ? (grcg_cl_cap_burst ? (grcg_cl_cap_pair_high ? pq[3].p_addr : pq[2].p_addr) : pq[1].p_addr) : pq[0].p_addr;
    gma_din  = grcg_cl_cap ? (grcg_cl_cap_burst ? (grcg_cl_cap_pair_high ? pq[3].p_din : pq[2].p_din) : pq[1].p_din) : pq[0].p_din;
    gma_be   = grcg_cl_cap ? (grcg_cl_cap_burst ? (grcg_cl_cap_pair_high ? pq[3].p_be : pq[2].p_be) : pq[1].p_be) : pq[0].p_be;
  end

  assign cc_rdata = b_rdata;
  assign cl_rdata = cc_rdata;
  assign cc_ready = cc_valid && accept_ok;
  assign cc_done  = b_done_r && !cc_ready;

  always @(posedge clk) begin
    if (reset) begin
      gstate    <= G_IDLE;
      b_rdata   <= 32'd0;
      b_done_r  <= 1'b0;
      b_addr_q  <= 16'd0;
      rb_left_n <= 3'd0;
      m_mode    <= 1'b0;
      m_lane    <= 3'd0;
    end else begin
      b_done_r <= 1'b0;

      case (gstate)
        G_IDLE: begin
          if (cc_valid && accept_ok && cc_lane_many) begin
            b_rdata  <= 32'd0;
            b_addr_q <= ef_addr;
            if (w_first_lane == 3'd4) begin
              b_done_r <= 1'b1;
            end else begin
              m_mode  <= 1'b1;
              if (ef_wr && gr_merge) begin
                m_lane <= w_first_lane;
                gstate <= G_RMWC;
              end else if (ef_wr) begin
                if (w_next_lane == 3'd4) begin m_mode <= 1'b0; b_done_r <= 1'b1; end
                else m_lane <= w_next_lane;
              end else begin
                m_lane <= w_first_lane;
                gstate <= G_RDC;
              end
            end
          end
          else if (m_mode) begin
            b_addr_q <= ef_addr;
            if (ef_wr && gr_merge) gstate <= G_RMWC;
            else if (ef_wr) begin
              if (w_next_lane == 3'd4) begin m_mode <= 1'b0; b_done_r <= 1'b1; end
              else m_lane <= w_next_lane;
            end else gstate <= G_RDC;
          end
          else if (cc_valid && accept_ok) begin
            b_addr_q <= ef_addr;
            if (cc_rd_burst) begin
              rb_left_n <= rd_cnt;
              gstate    <= G_RBC;
            end else if (burst_fits) begin
              gstate <= G_W2B;
            end
            else if (ef_wr) b_done_r <= 1'b1;
            else gstate <= G_RDC;
          end
        end

        G_RDC: begin
          if (m_mode) begin
            b_rdata[{m_lane[1:0], 3'b000} +: 8] <= gma_dout[{cc_byte_lane, 3'b000} +: 8];
            if (w_next_lane == 3'd4) begin m_mode <= 1'b0; b_done_r <= 1'b1; end
            else m_lane <= w_next_lane;
          end else begin
            b_rdata  <= gma_dout;
            b_done_r <= 1'b1;
          end
          gstate <= G_IDLE;
        end

        G_RMWC: begin
          if (w_next_lane == 3'd4) begin m_mode <= 1'b0; b_done_r <= 1'b1; end
          else m_lane <= w_next_lane;
          gstate <= G_IDLE;
        end

        G_W2B: begin
          b_done_r <= 1'b1;
          gstate   <= G_IDLE;
        end

        G_RBC: begin
          b_rdata  <= gma_dout;
          b_done_r <= 1'b1;
          if (rb_left_n == 3'd1) begin
            gstate <= G_IDLE;
          end else begin
            b_addr_q  <= b_addr_inc;
            rb_left_n <= rb_left_n - 3'd1;
            gstate    <= G_RBC;
          end
        end

        default: gstate <= G_IDLE;
      endcase
    end
  end

  assign cpu_ready           = cc_owns_plain ? (((cs == C_RESP) && !c_line_mode && !rd_hold) ||
                                                c_store_ready_q || c_line_ready_q) :
                               cc_owns_grcg  ? grcg_cpu_ready : egc_cpu_ready;
  wire plain_resp2 = (cs == C_RESP2);
  assign cpu_resp_valid      = (plain_resp2 && !c_line_mode) || grcg_cpu_resp_valid ||
                               egc_cpu_resp_valid;
  assign cpu_dout            = grcg_cpu_resp_valid ? grcg_cpu_dout :
                               egc_cpu_resp_valid  ? egc_cpu_dout : cc_rdata;
  assign cpu_line_word_valid = c_line_beat_q;
`ifdef VERILATOR
  always @(posedge clk) begin
    if (!reset && plain_resp2 && !cc_owns_plain)
      $error("pc9821_gvram_arb: cs == C_RESP2 without the plain owner - the response routing's first implication failed");
    if (!reset && grcg_cpu_resp_valid && !cc_owns_grcg)
      $error("pc9821_gvram_arb: a GRCG response strobe without the GRCG owner - the response routing's second implication failed");
    if (!reset && egc_cpu_resp_valid && (plain_resp2 || grcg_cpu_resp_valid))
      $error("pc9821_gvram_arb: an EGC response strobe beside a plain or GRCG one - the response routing's third implication failed");
  end
`endif
  assign cpu_line_word       = c_line_word_r;

  wire inc_gr = grcg_dbg_busy &&  grcg_dbg_write &&  grcg_dbg_rmw;
  wire inc_gt = grcg_dbg_busy &&  grcg_dbg_write && !grcg_dbg_rmw;
  wire inc_eg = egc_dbg_busy;
  wire inc_pw = (cs != C_IDLE) && !c_line_mode && c_write_q;
  assign dbg_gr_owned = inc_gr || inc_gt;
  assign dbg_eg_owned = inc_eg;
  assign dbg_pw_owned = inc_pw;
  assign dbg_access_page = access_page;

  reg [31:0] gf_gr, gf_gt, gf_eg, gf_pw;
  always @(posedge clk) begin
    if (reset) begin
      gf_gr <= 32'd0; gf_gt <= 32'd0; gf_eg <= 32'd0; gf_pw <= 32'd0;
    end else begin
      if (inc_gr) gf_gr <= gf_gr + 32'd1;
      if (inc_gt) gf_gt <= gf_gt + 32'd1;
      if (inc_eg) gf_eg <= gf_eg + 32'd1;
      if (inc_pw) gf_pw <= gf_pw + 32'd1;
    end
  end
  assign dbg_gfx_stats = {gf_gr, gf_gt, gf_eg, gf_pw};

endmodule

`default_nettype wire
