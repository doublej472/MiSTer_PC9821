`default_nettype none

module pc9821_gvram_arb_ref #(
    parameter integer SYS_CLOCK_HZ = 50_000_000
) (
    input wire clk,
    input wire reset,

    input wire        access_page,

    input  wire [1:0]   win_plane,
    /* verilator lint_off UNUSEDSIGNAL */  // only [14:2] is the plane-window word here; the low two
    input  wire [14:0]  win_offset,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [31:0]  cpu_din,
    input  wire [3:0]   cpu_be,
    input  wire         cpu_line_read,
    input  wire         cpu_valid,
    input  wire         cpu_write,
    output wire [31:0]  cpu_dout,
    output wire [127:0] cpu_line_dout,
    output wire         cpu_ready,
    output wire         cpu_resp_valid,
    output wire         cpu_line_resp_valid,

    input wire grcg_expand_gate,
    input wire grcg_tcr_gate,
    input wire egc_gate,

    input  wire        grcg_cl_valid,
    input  wire        grcg_cl_write,
    input  wire [15:0] grcg_cl_addr,
    input  wire [3:0]  grcg_cl_be,
    input  wire [31:0] grcg_cl_wdata,
    input  wire [3:0]  grcg_cl_wbe,
    input  wire        grcg_cl_cap,
    input  wire        grcg_cl_cap_rmw,
    input  wire [3:0]  grcg_cl_hold_be,
    input  wire        grcg_cl_hold_rmw,
    input  wire [3:0]  grcg_cl_hold_datum0,
    input  wire [3:0]  grcg_cl_hold_mergeable,
    input  wire [31:0] grcg_cl_tile,
    input  wire        grcg_cl_rmw,
    input  wire        grcg_cl_burst,
    input  wire [63:0] grcg_cl_wdata2,
    output wire        grcg_cl_ready,
    input  wire [31:0] grcg_cpu_dout,
    input  wire        grcg_cpu_ready,
    input  wire        grcg_cpu_resp_valid,
    input  wire        grcg_dbg_busy,
    input  wire        grcg_dbg_rmw,
    input  wire        grcg_dbg_write,

    input  wire        egc_cl_valid,
    input  wire        egc_cl_write,
    input  wire [15:0] egc_cl_addr,
    input  wire [31:0] egc_cl_wdata,
    input  wire [3:0]  egc_cl_datum0,
    input  wire [3:0]  egc_cl_wbe,
    input  wire        egc_cl_burst,
    input  wire [63:0] egc_cl_wdata2,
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

  wire        cc_valid;
  wire        cc_ready;
  wire        cc_write;
  wire [15:0] cc_addr;
  wire [31:0] cc_wdata;
  wire [3:0]  cc_wbe;
  wire [31:0] cc_rdata;
  wire        cc_done;

  localparam [3:0] C_IDLE  = 4'd0,
                   C_VAL   = 4'd1,
                   C_WAIT  = 4'd2,
                   C_RESP  = 4'd3,
                   C_RESP2 = 4'd4,
                   C_MWAIT = 4'd5;

  // Arbitration order EGC, GRCG, plain path: NP2kai vacctbl.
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
  reg [3:0]   c_cl_datum0;
  reg [3:0]   c_cl_wbe;

  assign cc_valid = cc_owns_plain ? c_cl_valid :
                    cc_owns_grcg  ? grcg_cl_valid : egc_cl_valid;
  assign cc_write = cc_owns_plain ? cpu_write :
                    cc_owns_grcg  ? grcg_cl_write : egc_cl_write;
  assign cc_addr  = cc_owns_plain ? c_cl_addr :
                    cc_owns_grcg  ? grcg_cl_addr : egc_cl_addr;
  assign cc_wdata = cc_owns_plain ? c_cl_wdata :
                    cc_owns_grcg  ? grcg_cl_wdata : egc_cl_wdata;
  assign cc_wbe   = cc_owns_plain ? c_cl_wbe :
                    cc_owns_grcg  ? grcg_cl_wbe : egc_cl_wbe;
  wire        cc_burst;
  wire [63:0] cc_wdata2;
  assign cc_burst  = (cc_owns_egc && egc_cl_burst) || (cc_owns_grcg && grcg_cl_burst);
  assign cc_wdata2 = cc_owns_grcg ? grcg_cl_wdata2 : egc_cl_wdata2;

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
  reg [31:0]  c_dout_r;
  reg [127:0] c_line_r;
  reg [4:0]   c_line_n;
  reg [14:0]  c_line_base;
  reg         c_line_mode;
  reg         c_write_q;
  reg         c_store_ready_q;

  wire [14:0] c_col  = c_line_base + {10'd0, c_line_n[3:0]};

  wire  [3:0] cpu_din_datum0 = {(cpu_din[31:24] == 8'h00), (cpu_din[23:16] == 8'h00),
                                (cpu_din[15:8]  == 8'h00), (cpu_din[7:0]   == 8'h00)};
  wire  [3:0] cpu_din_datmid = {(cpu_din[31:24] != 8'h00) && (cpu_din[31:24] != 8'hFF),
                                (cpu_din[23:16] != 8'h00) && (cpu_din[23:16] != 8'hFF),
                                (cpu_din[15:8]  != 8'h00) && (cpu_din[15:8]  != 8'hFF),
                                (cpu_din[7:0]   != 8'h00) && (cpu_din[7:0]   != 8'hFF)};

  // Holds from docs/probes/GFX2.TXT (plain READ 478) and docs/probes/GFXB.TXT (plain WRITE 142).
  localparam [15:0] GVRAM_RD_HOLD = 16'((SYS_CLOCK_HZ * 64'd478 + 64'd500_000_000) / 64'd1_000_000_000);
  localparam [15:0] GVRAM_WR_HOLD = 16'((SYS_CLOCK_HZ * 64'd142 + 64'd500_000_000) / 64'd1_000_000_000);
  localparam [15:0] GVRAM_GR_HOLD = 16'((SYS_CLOCK_HZ * 64'd104 + 64'd500_000_000) / 64'd1_000_000_000);

  wire        acc_wr    = cc_owns_plain ? c_write_q : cc_write;
  wire [15:0] acc_hold  = (cc_owns_grcg && acc_wr) ? GVRAM_GR_HOLD :
                          acc_wr                    ? GVRAM_WR_HOLD : GVRAM_RD_HOLD;
  reg         gr_arm_pend;
  wire        acc_arm   = cc_owns_plain ? 1'b1 :
                          cc_owns_grcg  ? (cc_write ? (grcg_cl_cap || gr_arm_pend) : 1'b1) : 1'b0;
  localparam integer HOLD_BITS = ($clog2(GVRAM_RD_HOLD) < 1) ? 1 : $clog2(GVRAM_RD_HOLD);
  generate
    if ((GVRAM_WR_HOLD > GVRAM_RD_HOLD) || (GVRAM_GR_HOLD > GVRAM_RD_HOLD)) begin : gen_hold_width_check
      initial
        $error("pc9821_gvram_arb: a non-READ period is wider than GVRAM_RD_HOLD, which HOLD_BITS is $clog2 of: hold_left could not name the load");
    end
  endgenerate
  reg  [HOLD_BITS-1:0] hold_left;
  wire        hold_busy = (hold_left != {HOLD_BITS{1'b0}});

  wire        accept_ok = (gstate == G_IDLE) && !m_mode && (cc_owns_egc || !hold_busy);

  always @(posedge clk) begin
    if (reset) begin
      hold_left   <= {HOLD_BITS{1'b0}};
      gr_arm_pend <= 1'b0;
    end else begin
      if (cc_ready && cc_owns_grcg) gr_arm_pend <= 1'b0;
      else if (grcg_cl_cap)         gr_arm_pend <= 1'b1;
      if (cc_ready && acc_arm)
        hold_left <= (acc_hold == 16'd0) ? {HOLD_BITS{1'b0}} : acc_hold[HOLD_BITS-1:0] - 1'b1;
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
  wire [3:0]  cc_lane_be   = cc_owns_grcg ? grcg_cl_be : c_be;
  wire [1:0]  cc_byte_lane = c_plane;

  always @(posedge clk) begin
    if (reset) begin
      cs          <= C_IDLE;
      c_be        <= 4'd0;
      c_plane     <= 2'd0;
      c_dout_r    <= 32'd0;
      c_line_r    <= 128'd0;
      c_line_n    <= 5'd0;
      c_line_base <= 15'd0;
      c_line_mode <= 1'b0;
      c_write_q   <= 1'b0;
      c_store_ready_q <= 1'b0;
      c_cl_valid  <= 1'b0;
      c_cl_addr   <= 16'd0;
      c_cl_wdata  <= 32'd0;
      c_cl_datum0 <= 4'b1111;
      c_cl_wbe    <= 4'hF;
    end else begin
      if (cc_plain_ready) c_cl_valid <= 1'b0;
      c_store_ready_q <= 1'b0;
      case (cs)
        C_IDLE: if (cpu_valid && cc_owns_plain) begin
          c_be        <= cpu_be;
          c_plane     <= win_plane;
          c_dout_r    <= 32'd0;
          c_line_n    <= 5'd0;
          c_line_base <= {win_offset[14:4], 4'b0000};
          c_line_mode <= cpu_line_read;
          c_write_q   <= cpu_write;
          if (cpu_line_read) begin
            cs <= C_VAL;
          end else begin
            c_cl_valid <= 1'b1;
            c_cl_addr  <= {access_page, {win_offset[14:2], 2'b00}};
            c_cl_wdata <= cpu_din;
            c_cl_datum0 <= cpu_din_datum0;
            c_cl_wbe   <= 4'hF;
            if (cpu_write) c_store_ready_q <= 1'b1;
            cs         <= C_MWAIT;
          end
        end

        C_VAL: begin
          c_cl_valid <= 1'b1;
          c_cl_addr  <= {access_page, c_col};
          c_cl_wdata <= 32'd0;
          c_cl_datum0 <= 4'b1111;
          c_cl_wbe   <= 4'hF;
          cs         <= C_WAIT;
        end

        C_WAIT: if (cc_plain_done) begin
          c_line_r[{c_line_n[3:0], 3'b000} +: 8] <=
              cc_rdata[{c_plane, 3'b000} +: 8];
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
            c_dout_r <= cc_rdata;
            cs       <= C_RESP;
          end else begin
            cs <= C_IDLE;
          end
        end

        C_RESP:  if (c_write_q) cs <= C_IDLE; else cs <= C_RESP2;
        C_RESP2: cs <= C_IDLE;
        default: cs <= C_IDLE;
      endcase
    end
  end

  reg        m_write;
  reg  [2:0] m_lane;
  reg [15:2] m_base;

  localparam [2:0] G_IDLE = 3'd0,
                   G_RDC  = 3'd1,
                   G_RMWC = 3'd2,
                   G_W2B  = 3'd3,
                   G_RBC  = 3'd4;

  reg [31:0] b_rdata;
  reg        b_done_r;
  reg [15:0] b_addr_q;
  reg [31:0] b_w2_hi_q;
  reg [15:0] rb_word;
  reg  [2:0] rb_left_n;

  wire        ef_wr   = m_mode ? m_write : (cc_owns_plain ? c_write_q : cc_write);

  reg  [3:0]  m_lane_be;
  reg [31:0]  m_tile;
  wire [31:0] w_tile    = m_mode ? m_tile    : grcg_cl_tile;

  wire [3:0]  lane_datum0_hold = cc_owns_plain ? c_cl_datum0 :
                                 cc_owns_grcg  ? grcg_cl_hold_datum0 : egc_cl_datum0;
  wire        lane_rmw_hold = ef_wr && cc_owns_grcg && grcg_cl_hold_rmw;
  wire        lane_rmw_cap  = ef_wr && cc_owns_grcg && grcg_cl_cap_rmw;
  wire [3:0]  lane_skip_hold  = lane_rmw_hold ? lane_datum0_hold : 4'd0;
  wire [3:0]  lane_live_hold  = (m_mode ? m_lane_be :
                                (cc_owns_grcg ? grcg_cl_hold_be : c_be)) & ~lane_skip_hold;
  wire [3:0]  lane_live_cap   = cpu_be & ~(lane_rmw_cap ? cpu_din_datum0 : 4'd0);
  wire        cap_arm         = grcg_cl_cap && !m_mode;
`ifdef VERILATOR
  always @(posedge clk) begin
    if (!reset && grcg_cl_cap && !(cc_owns_grcg && !m_mode))
      $error("pc9821_gvram_arb: cl_cap high while !(cc_owns_grcg && !m_mode) - the capture arm is only valid under its owner with no walk in flight (cap_arm invariant, step 5)");
  end
`endif
  wire [3:0]  lane_live       = cap_arm ? lane_live_cap : lane_live_hold;

  wire [2:0]  w_lane = m_mode ? m_lane : w_first_lane;
  wire [15:2] w_base = m_mode ? m_base : cc_addr[15:2];

  integer mi;
  reg [2:0] w_first_lane, w_next_lane;
  always @* begin
    w_first_lane = 3'd4;
    for (mi = 3; mi >= 0; mi = mi - 1)
      if (lane_live[mi]) w_first_lane = mi[2:0];
    w_next_lane = 3'd4;
    for (mi = 3; mi >= 0; mi = mi - 1)
      if (lane_live[mi] && (mi[2:0] > w_lane)) w_next_lane = mi[2:0];
  end

  wire walk_first  = (gstate == G_IDLE) && accept_ok && !m_mode && cc_valid && cc_lane_many &&
                     (w_first_lane != 3'd4);
  wire walk_act    = m_mode || walk_first;
  wire walk_gr     = walk_act && cc_owns_grcg;

  wire [7:0]  ef_byte = cc_wdata[{w_lane[1:0], 3'b000} +: 8];
  wire [15:0] ef_addr = !walk_act ? cc_addr : {w_base, w_lane[1:0]};
  wire  [3:0] ef_wbe  = walk_gr ? cc_wbe :
                        !walk_act ? cc_wbe :
                        (4'h1 << cc_byte_lane);
  wire [31:0] ef_data = walk_gr ? w_tile :
                        !walk_act ? cc_wdata :
                        {4{ef_byte}};

  wire [31:0] gr_emask  = { {8{cc_wbe[3]}}, {8{cc_wbe[2]}}, {8{cc_wbe[1]}}, {8{cc_wbe[0]}} };
  wire  [7:0] gr_d      = cc_wdata[{w_lane[1:0], 3'b000} +: 8];
  wire [31:0] gr_mask   = grcg_cl_rmw ? (gr_emask & {4{gr_d}}) : gr_emask;
  wire        gr_merge  = walk_gr &&
              (cap_arm ? (lane_rmw_cap  && cpu_din_datmid[w_lane[1:0]])
                       : (lane_rmw_hold && grcg_cl_hold_mergeable[w_lane[1:0]]));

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
`endif

  assign dbg_walk_start = walk_first;
  assign dbg_walk_cycle = walk_act;

  wire g_walk   = (gstate == G_IDLE) && walk_act;
  wire g_single = (gstate == G_IDLE) && accept_ok && !m_mode && cc_valid && !cc_lane_many;

  always @* begin
    gma_en   = 1'b0;
    gma_we   = 1'b0;
    gma_addr = b_addr_q;
    gma_din  = 32'd0;
    gma_be   = 4'hF;
    case (gstate)
      G_IDLE: begin
        if (g_walk) begin
          gma_en   = 1'b1;
          gma_addr = ef_addr;
          gma_din  = ef_data;
          gma_be   = ef_wbe;
          gma_we   = ef_wr && !gr_merge;
        end else if (g_single) begin
          gma_en   = 1'b1;
          gma_addr = ef_addr;
          if (cc_rd_burst) begin
            gma_we = 1'b0;
          end else if (burst_fits) begin
            gma_din = cc_wdata2[31:0];
            gma_be  = 4'hF;
            gma_we  = 1'b1;
          end else if (!cc_burst) begin
            gma_din = ef_data;
            gma_be  = ef_wbe;
            gma_we  = ef_wr && !gr_merge;
          end
        end
      end
      G_RMWC: begin
        gma_en   = 1'b1;
        gma_we   = 1'b1;
        gma_addr = b_addr_q;
        gma_din  = (gma_dout & ~gr_mask) | (w_tile & gr_mask);
        gma_be   = 4'hF;
      end
      G_W2B: begin
        gma_en   = 1'b1;
        gma_we   = 1'b1;
        // NP2kai wraps the GVRAM offset at 15 bits: mem/memvram.c:42,114,136, mem/memegc.c:1131,1327.
        gma_addr = {b_addr_q[15], (b_addr_q[14:0] + 15'd1)};
        gma_din  = b_w2_hi_q;
        gma_be   = 4'hF;
      end
      G_RBC: if (rb_left_n != 3'd1) begin
        gma_en   = 1'b1;
        gma_we   = 1'b0;
        gma_addr = rb_word + 16'd1;
      end
      default: ;
    endcase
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
      b_w2_hi_q <= 32'd0;
      rb_word   <= 16'd0;
      rb_left_n <= 3'd0;
      m_mode    <= 1'b0;
      m_write   <= 1'b0;
      m_lane    <= 3'd0;
      m_base    <= 14'd0;
      m_lane_be <= 4'd0;
      m_tile    <= 32'd0;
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
              m_write <= ef_wr;
              m_base  <= cc_addr[15:2];
              m_lane_be <= cc_lane_be;
              m_tile    <= grcg_cl_tile;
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
              rb_word   <= ef_addr;
              rb_left_n <= rd_cnt;
              gstate    <= G_RBC;
            end else if (burst_fits) begin
              b_w2_hi_q <= cc_wdata2[63:32];
              gstate <= G_W2B;
            end
            else if (ef_wr && gr_merge) gstate <= G_RMWC;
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
          if (m_mode) begin
            if (w_next_lane == 3'd4) begin m_mode <= 1'b0; b_done_r <= 1'b1; end
            else m_lane <= w_next_lane;
          end else b_done_r <= 1'b1;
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
            rb_word   <= rb_word + 16'd1;
            rb_left_n <= rb_left_n - 3'd1;
            gstate    <= G_RBC;
          end
        end

        default: gstate <= G_IDLE;
      endcase
    end
  end

  assign cpu_ready           = cc_owns_plain ? ((cs == C_RESP) || c_store_ready_q) :
                               cc_owns_grcg  ? grcg_cpu_ready : egc_cpu_ready;
  assign cpu_resp_valid      = cc_owns_plain ? ((cs == C_RESP2) && !c_line_mode) :
                               cc_owns_grcg  ? grcg_cpu_resp_valid :
                                               egc_cpu_resp_valid;
  assign cpu_dout            = cc_owns_plain ? c_dout_r :
                               cc_owns_grcg  ? grcg_cpu_dout : egc_cpu_dout;
  assign cpu_line_resp_valid = cc_owns_plain && (cs == C_RESP2) && c_line_mode;
  assign cpu_line_dout       = c_line_r;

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
