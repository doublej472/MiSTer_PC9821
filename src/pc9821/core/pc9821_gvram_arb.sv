// GVRAM Port-A arbiter, lane/burst walker, Xe10 hold pacer, and plain/GRCG/EGC response router.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single clock clk, active-high synchronous reset.
//    - SYS_CLOCK_HZ > 0 (elaboration-guarded); sets Fast hold periods (GVRAM_RD/WR/GR/LINE_HOLD)
//      and measured Xe10 hold lookup rows from pc9821_xe10_timing_pkg.
// 2. Handshakes & client seams:
//    - Pulse vs level table:
//      * Plain CPU/visitor port: `cpu_valid` held level (stable with `access_page`, `win_plane`,
//        `win_offset`, `cpu_din`/`din_z`/`din_f`, `cpu_be`, `cpu_line_read`, `cpu_write` until
//        accept); `cpu_ready`, `cpu_resp_valid`, and `cpu_line_word_valid` are 1-cycle pulses
//        (`cpu_dout` valid with `cpu_resp_valid`; `cpu_line_word` valid with `cpu_line_word_valid`).
//      * Mode gates: `grcg_expand_gate`, `grcg_tcr_gate`, `egc_gate`, `timing_xe10`,
//        `gfx_scan_on`, `xe10_mode` are held levels (`timing_xe10`/`gfx_scan_on`/`xe10_mode`
//        registered 1 cycle internally).
//      * GRCG seam: `grcg_cl_cap` (1-cycle speculative write-only capture strobe; sender
//        precondition write-only, `cc_owns_grcg && !m_mode` sim-asserted), `grcg_cl_arm` (1-cycle
//        Xe10 hold-arm strobe), `grcg_cl_hold_valid` (held level stable until `grcg_cl_ready`),
//        `grcg_cl_ready` (1-cycle combinational accept pulse), `grcg_cl_done` (1-cycle registered
//        completion pulse; per beat on TCR read bursts), `grcg_rd_hold` (held level stalling TCR
//        read ready while `hold_left != 0`), `grcg_cpu_ready`/`grcg_cpu_resp_valid` (1-cycle
//        pulses muxed onto `cpu_ready`/`cpu_resp_valid`).
//      * EGC seam: `egc_cl_valid` (held level stable until `egc_cl_ready`), `egc_cl_ready`
//        (1-cycle combinational accept pulse), `egc_cl_done` (1-cycle registered completion pulse;
//        per beat on read bursts), `cl_rdata` (registered beat data valid with `*_cl_done`),
//        `egc_cpu_ready`/`egc_cpu_resp_valid` (1-cycle pulses muxed onto `cpu_ready`/`cpu_resp_valid`).
//      * GVRAM Port-A master: `gma_en`/`gma_we`/`gma_addr`/`gma_din`/`gma_be` combinational
//        commands (`gma_we` never asserts without `gma_en`, sim-asserted); `gma_dout` 1-cycle
//        synchronous read return.
//    - Arbitration & ownership: priority is EGC > GRCG > plain (GRCG takes reads only in TCR
//      mode and never takes line reads; EGC never takes line reads). `own_egc_q`/`own_grcg_q` latch
//      the active owner while `!any_inflight` and hold for the transaction's life (sim-asserted);
//      `b_owner_q` latches the backend owner on `G_IDLE` accept so `b_done_r` completions route
//      strictly to the owning client without `!cc_ready` suppression (R5).
//    - Speculative GRCG capture-vs-hold seam: `pq[0..3]` precompute GVRAM Port-A outputs for
//      `{hold, cap-single, cap-burst-lo, cap-burst-hi}` and mux on `{grcg_cl_cap,
//      grcg_cl_cap_burst, grcg_cl_cap_pair_high}` (verified cycle-for-cycle against non-speculative
//      decode via sim-only `$fatal`). 2-word GRCG write bursts (`G_W2B`) write `grcg_cl_tile` on
//      both beats.
//    - Telemetry: `dbg_gfx_stats` (`{GRCG RMW, GRCG TDW, EGC, plain write}` 32-bit cycle counters),
//      `dbg_walk_start`/`dbg_walk_cycle`, `dbg_gr/eg/pw_owned`, `dbg_access_page`, `any_inflight_o`.
// 3. Latency & mode asymmetry:
//    - Exact accept-to-ready/resp/done cycle counts (assuming `accept_ok=1` and `hold_busy=0`):
//      * Plain single write (posted): `C_IDLE` accepts on cycle T -> `cpu_ready` (`c_store_ready_q`)
//        pulses at T+1; backend `c_cl_valid` accepts at T+1 and walks 1 cycle per enabled byte lane
//        (`cc_done` at T+1+N_lanes, or T+2 when `cpu_be==0`), then `C_MWAIT -> C_IDLE`.
//      * Plain single read: `C_IDLE` accepts at T -> backend accepts at T+1 and walks 2 cycles per
//        enabled lane (`G_IDLE -> G_RDC`, `cc_done` at T+1+2*N_lanes, or T+2 when `cpu_be==0`),
//        enters `C_RESP` 1 cycle later, asserts `cpu_ready` in `C_RESP` once `!rd_hold`, and
//        asserts 1-cycle `cpu_resp_valid` with `cpu_dout` 1 cycle later in `C_RESP2`.
//      * Plain 16-byte line read: `C_IDLE` accepts at T -> `cpu_ready` (`c_line_ready_q`) pulses at
//        T+1; each of the 16 column reads takes `C_VAL` (1) + `G_IDLE->G_RDC` (2) + `C_WAIT` (1) =
//        4 cycles, emitting 4 beats of `cpu_line_word_valid` every 4th column, then `C_RESP -> C_RESP2`.
//      * GRCG client (`grcg_cl_ready` at cycle T): single-word non-merge write takes 1 cycle/active
//        lane (`grcg_cl_done` at T+N_lanes); RMW merge lane takes 2 cycles (`G_IDLE->G_RMWC`);
//        2-word burst (`G_W2B`) asserts `grcg_cl_done` at T+2; TCR read burst (`G_RBC`, K=1..4
//        columns) emits K consecutive `grcg_cl_done` pulses at T+2..T+1+K.
//      * EGC client (`egc_cl_ready` at cycle T): single write asserts `egc_cl_done` at T+1; 2-word
//        write burst (`G_W2B`) asserts `egc_cl_done` at T+2; single read (`G_RDC`) asserts
//        `egc_cl_done` at T+2; multi-column read burst (`G_RBC`, K=1..4 columns) emits K consecutive
//        `egc_cl_done` pulses at T+2..T+1+K.
//    - Xe10 vs Fast pacing: `timing_xe10`, `gfx_scan_on`, and `xe10_mode` (registered 1 cycle)
//      select Xe10 hold counts (with `grcg_rd_hold` stalling plain/TCR read ready until `hold_left`
//      drains); EGC bypasses `hold_busy`, and inner beats of a line read or multi-request GRCG
//      store run inside the initial hold period.
//    - `G_W2B` beat-1 address wraps within the 15-bit page offset (`{b_addr_q[15], b_addr_q[14:0]+1}`).
// 4. Packing & valid ranges:
//    - `win_offset[1:0]` is ignored (byte lanes travel in `cpu_be`; line reads align to 16 bytes).
//    - `cpu_din_z[k]` MUST equal `(cpu_din[8*k+:8]==8'h00)` and `cpu_din_f[k]` MUST equal `(==8'hFF)`
//      whenever `cpu_valid || grcg_cl_cap` (sim-asserted).
//    - Asserted sender preconditions (sim-only `$fatal`):
//      * Write bursts (`cc_burst && cc_write && !m_mode`) require full-plane `ef_wbe == 4'hF`;
//      * GRCG RMW bursts on `cc_ready` require `grcg_cl_wdata == 32'hFFFF_FFFF`;
//      * EGC write bursts on `G_IDLE` accept require `egc_cl_wdata == egc_cl_wdata2[31:0]`;
//      * `grcg_cl_cap` requires `cc_owns_grcg && !m_mode`, `grcg_cl_cap_addr[1:0] ==
//        {grcg_cl_cap_burst && grcg_cl_cap_pair_high, 1'b0}`, `grcg_cl_cap_wdata ==
//        (grcg_cl_cap_burst ? 32'hFFFF_FFFF : cpu_din)`, and `grcg_cl_cap_be == cpu_be`;
//      * TCR read bursts require `grcg_cl_hold_tcr_be != 4'b0`;
//      * Mid-walk stability: `ef_wr`, `w_base`, walk byte-enables, `grcg_cl_rmw`,
//        `grcg_cl_plane_mask`, `grcg_cl_wdata`, `grcg_cl_tile`, and `G_W2B` beat-1 data MUST stay
//        stable until completion; `G_RBC` bursts MUST NOT cross a 4-byte dword boundary.

`timescale 1ns / 1ps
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

    // GRCG column-access seam: capture phase (grcg_cl_cap=1, write-only, PRESENT_REG=0)
    // vs held phase (grcg_cl_hold_valid=1). Write plane masks live on grcg_cl_*_plane_mask;
    // TCR read-burst column-span byte-enables live separately on grcg_cl_hold_tcr_be.
    input  wire        grcg_cl_cap,
    input  wire        grcg_cl_arm,
    input  wire        grcg_cl_cap_rmw,
    input  wire        grcg_cl_cap_burst,
    input  wire        grcg_cl_cap_pair_high,
    input  wire [15:0] grcg_cl_cap_addr,
    input  wire [3:0]  grcg_cl_cap_plane_mask,
    input  wire [31:0] grcg_cl_cap_wdata,
    input  wire [3:0]  grcg_cl_cap_be,
    input  wire        grcg_cl_hold_valid,
    input  wire        grcg_cl_hold_write,
    input  wire        grcg_cl_hold_burst,
    input  wire [15:0] grcg_cl_hold_addr,
    input  wire [3:0]  grcg_cl_hold_plane_mask,
    input  wire [3:0]  grcg_cl_hold_tcr_be,
    input  wire [31:0] grcg_cl_hold_wdata,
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
    output wire         dbg_access_page,
    output wire         any_inflight_o
);
  import pc9821_xe10_timing_pkg::*;

  generate
    if (SYS_CLOCK_HZ <= 0) begin : g_bad_sysclk
      pc9821_gvram_arb_requires_positive_sys_clock_hz u_err ();
    end
  endgenerate
  localparam integer EFF_SYS_CLOCK_HZ = (SYS_CLOCK_HZ > 0) ? SYS_CLOCK_HZ : 50_000_000;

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
  wire [15:0] grcg_cl_addr       = grcg_cl_cap ? grcg_cl_cap_addr       : grcg_cl_hold_addr;
  wire  [3:0] grcg_cl_plane_mask = grcg_cl_cap ? grcg_cl_cap_plane_mask : grcg_cl_hold_plane_mask;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [31:0] grcg_cl_wdata      = grcg_cl_cap ? grcg_cl_cap_wdata      : grcg_cl_hold_wdata;
  /* verilator lint_on UNUSEDSIGNAL */
  wire  [3:0] grcg_cl_be         = grcg_cl_cap ? grcg_cl_cap_be         : grcg_cl_hold_be;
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
  assign any_inflight_o = any_inflight;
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
                    cc_owns_grcg  ? grcg_cl_plane_mask : egc_cl_wbe;
  wire        cc_burst;
  assign cc_burst     = (cc_owns_egc && egc_cl_burst) || (cc_owns_grcg && grcg_cl_burst);

  localparam [1:0] OWN_PLAIN = 2'd0,
                   OWN_GRCG  = 2'd1,
                   OWN_EGC   = 2'd2;
  reg [1:0] b_owner_q;

  wire cc_plain_ready = cc_owns_plain && cc_ready;
  wire cc_grcg_ready  = cc_owns_grcg  && cc_ready;
  wire cc_egc_ready   = cc_owns_egc   && cc_ready;
  // Route registered b_done_r completions strictly to the backend transaction owner latched at
  // G_IDLE accept (R5); cc_owns_* may switch on the cycle G_W2B finishes after EGC goes idle.
  wire cc_plain_done  = (b_owner_q == OWN_PLAIN) && cc_done;
  wire cc_grcg_done   = (b_owner_q == OWN_GRCG)  && cc_done;
  wire cc_egc_done    = (b_owner_q == OWN_EGC)   && cc_done;
  assign grcg_cl_ready = cc_grcg_ready;
  assign egc_cl_ready  = cc_egc_ready;
  assign grcg_cl_done  = cc_grcg_done;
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

  // Measured Xe10 GVRAM single-read hold period (~478 ns).
  localparam [15:0] GVRAM_RD_HOLD = 16'((EFF_SYS_CLOCK_HZ * 64'd478 + 64'd500_000_000) / 64'd1_000_000_000);
  localparam [15:0] GVRAM_WR_HOLD = 16'((EFF_SYS_CLOCK_HZ * 64'd142 + 64'd500_000_000) / 64'd1_000_000_000);
  localparam [15:0] GVRAM_GR_HOLD = 16'((EFF_SYS_CLOCK_HZ * 64'd104 + 64'd500_000_000) / 64'd1_000_000_000);

  // Line reads (code fetched from GVRAM planes): four single-read periods per line.
  localparam [15:0] GVRAM_LINE_HOLD = 16'(4 * GVRAM_RD_HOLD);
  localparam integer XE10_CODE_LINE_NS = 2910;
  localparam [15:0] XE10_LINE_HOLD = 16'((EFF_SYS_CLOCK_HZ * 64'(XE10_CODE_LINE_NS) + 64'd500_000_000) / 64'd1_000_000_000);

  // Nominal Xe10 CPU cycles per GVRAM memory access (for cycle-ratio scaling).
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
  localparam [15:0] HOLD_XE10_MAX = 16'((64'(EFF_SYS_CLOCK_HZ) * 64'(XE10_GV_MAX_NS_X10) + 64'd5_000_000_000) /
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
        localparam [63:0] C = (64'(EFF_SYS_CLOCK_HZ) * {48'd0, XE10_NS_X10[16 * (BASE + ge) +: 16]} + 64'd5_000_000_000) / 64'd10_000_000_000;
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

  // synthesis translate_off
  reg cap_taken_q;
  always @(posedge clk) begin
    if (reset) cap_taken_q <= 1'b0;
    else begin
      if (cap_taken_q && gr_arm_pend)
        $fatal(1, "pc9821_gvram_arb: a capture accepted in its own cycle left gr_arm_pend set - the next request of that CPU store would re-arm a period already charged (R2/R3/R8)");
      cap_taken_q <= grcg_cl_cap && cc_ready;
    end
  end
  // synthesis translate_on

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
  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && grcg_cl_cap && !(cc_owns_grcg && !m_mode))
      $fatal(1, "pc9821_gvram_arb: cl_cap high while !(cc_owns_grcg && !m_mode) - the capture arm is only valid under its owner with no walk in flight (cap_arm invariant, step 5)");
  end
  // synthesis translate_on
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

  wire [3:0]  rb_span   = cc_owns_grcg ? grcg_cl_hold_tcr_be : egc_cl_wbe;
  wire [1:0]  rb_c0     = rb_span[0] ? 2'd0 : rb_span[1] ? 2'd1 : rb_span[2] ? 2'd2 : 2'd3;
  wire [1:0]  rb_c1     = rb_span[3] ? 2'd3 : rb_span[2] ? 2'd2 : rb_span[1] ? 2'd1 : 2'd0;
  wire [2:0]  rd_cnt    = {1'b0, rb_c1} - {1'b0, rb_c0} + 3'd1;
  wire cc_rd_burst = cc_burst && !cc_write && !m_mode;

  wire burst_fits = cc_burst && cc_write && !m_mode;
  // synthesis translate_off
  reg txn_live_q;
  always @(posedge clk) begin
    if (!reset && cc_burst && cc_write && !m_mode && (ef_wbe != 4'hF))
      $fatal(1, "pc9821_gvram_arb: partial write burst (ef_wbe=%b) - the two-word path writes full words",
             ef_wbe);
    if (!reset && b_done_r && !txn_live_q)
      $fatal(1, "pc9821_gvram_arb: a done pulse with no transaction accepted or in flight the cycle before (check 1)");
    if (!reset && b_done_r && cc_ready && any_inflight)
      $fatal(1, "pc9821_gvram_arb: same-cycle completion and accept while a client is in flight (check 2)");
    if (!reset && b_done_r &&
        (((b_owner_q == OWN_EGC)   != own_egc_q) ||
         ((b_owner_q == OWN_GRCG)  != own_grcg_q) ||
         ((b_owner_q == OWN_PLAIN) != (!own_egc_q && !own_grcg_q))))
      $fatal(1, "pc9821_gvram_arb: completion owner b_owner_q=%0d disagrees with latched owner (egc=%b grcg=%b)",
             b_owner_q, own_egc_q, own_grcg_q);
    if (!reset && gma_we && !gma_en)
      $fatal(1, "pc9821_gvram_arb: gma_we asserted without gma_en");
    if (!reset && cc_ready && ((gstate != G_IDLE) || m_mode))
      $fatal(1, "pc9821_gvram_arb: a client accepted mid-drain - the posted write's read-after-write ordering has no WCB to fall back on (check 3)");
    if (!reset && cc_ready && cc_burst && cc_write && cc_owns_grcg && grcg_cl_rmw &&
        (grcg_cl_wdata != 32'hFFFF_FFFF))
      $fatal(1, "pc9821_gvram_arb: GRCG RMW burst with datum %08x - the burst path drops the merge, so a burst needs a 0xFF datum (check 4)",
             grcg_cl_wdata);
    if (!reset && (cpu_valid || grcg_cl_cap)) begin
      if (cpu_din_z !== {(cpu_din[31:24] == 8'h00), (cpu_din[23:16] == 8'h00),
                         (cpu_din[15:8]  == 8'h00), (cpu_din[7:0]   == 8'h00)})
        $fatal(1, "pc9821_gvram_arb: cpu_din_z=%b disagrees with cpu_din=%08x", cpu_din_z, cpu_din);
      if (cpu_din_f !== {(cpu_din[31:24] == 8'hFF), (cpu_din[23:16] == 8'hFF),
                         (cpu_din[15:8]  == 8'hFF), (cpu_din[7:0]   == 8'hFF)})
        $fatal(1, "pc9821_gvram_arb: cpu_din_f=%b disagrees with cpu_din=%08x", cpu_din_f, cpu_din);
    end
    if (!reset && grcg_cl_cap) begin
      if (grcg_cl_cap_addr[1:0] !== {(grcg_cl_cap_burst && grcg_cl_cap_pair_high), 1'b0})
        $fatal(1, "pc9821_gvram_arb: pq[1..3] cap_addr[1:0]=%b disagrees with {cap_burst && cap_pair_high, 0}=%b",
               grcg_cl_cap_addr[1:0], {(grcg_cl_cap_burst && grcg_cl_cap_pair_high), 1'b0});
      if (grcg_cl_cap_wdata !== (grcg_cl_cap_burst ? 32'hFFFF_FFFF : cpu_din))
        $fatal(1, "pc9821_gvram_arb: pq[1..3] cap_wdata=%08x disagrees with speculative %08x",
               grcg_cl_cap_wdata, grcg_cl_cap_burst ? 32'hFFFF_FFFF : cpu_din);
      if (grcg_cl_cap_be !== cpu_be)
        $fatal(1, "pc9821_gvram_arb: pq[1..3] cap_be=%b disagrees with cpu_be=%b",
               grcg_cl_cap_be, cpu_be);
    end
    if (!reset && cc_owns_grcg && grcg_cl_hold_valid && !grcg_cl_hold_write &&
        grcg_cl_hold_burst && (grcg_cl_hold_tcr_be == 4'b0000))
      $fatal(1, "pc9821_gvram_arb: TCR read burst with empty grcg_cl_hold_tcr_be");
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
        $fatal(1, "pc9821_gvram_arb: the in-flight owner moved mid-transaction (egc %b->%b grcg %b->%b) - the owner latch must hold for the transaction's life",
               own_egc_d, cc_owns_egc, own_grcg_d, cc_owns_grcg);
      in_flight_d <= any_inflight;
      own_egc_d   <= cc_owns_egc;
      own_grcg_d  <= cc_owns_grcg;
    end
  end

  reg        gr_walk_d, grcg_cl_rmw_d;
  reg  [3:0] grcg_cl_plane_mask_d;
  reg [31:0] grcg_cl_wdata_d;
  always @(posedge clk) begin
    if (reset) begin
      gr_walk_d            <= 1'b0;
      grcg_cl_rmw_d        <= 1'b0;
      grcg_cl_plane_mask_d <= 4'hF;
      grcg_cl_wdata_d      <= 32'd0;
    end else begin
      if (walk_gr && gr_walk_d &&
          ((grcg_cl_rmw != grcg_cl_rmw_d) || (grcg_cl_plane_mask != grcg_cl_plane_mask_d) ||
           (grcg_cl_wdata != grcg_cl_wdata_d)))
        $fatal(1, "pc9821_gvram_arb: the GRCG's cl_rmw/cl_plane_mask/cl_wdata moved mid-walk - it must hold them until its own cl_done (check 6)");
      gr_walk_d            <= walk_gr;
      grcg_cl_rmw_d        <= grcg_cl_rmw;
      grcg_cl_plane_mask_d <= grcg_cl_plane_mask;
      grcg_cl_wdata_d      <= grcg_cl_wdata;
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
          $fatal(1, "pc9821_gvram_arb: ef_wr moved mid-walk");
        if (w_base !== chk_w_base_d)
          $fatal(1, "pc9821_gvram_arb: w_base moved mid-walk");
        if ((cc_owns_grcg ? grcg_cl_hold_be : c_be) !== chk_w_be_d)
          $fatal(1, "pc9821_gvram_arb: walk byte-enables moved mid-walk");
        if (cc_owns_grcg && (grcg_cl_tile !== chk_w_tile_d))
          $fatal(1, "pc9821_gvram_arb: grcg_cl_tile moved mid-walk");
      end
      if (gstate == G_IDLE && cc_valid && accept_ok && !cc_lane_many && burst_fits) begin
        chk_w2_hi_d <= cc_owns_grcg ? grcg_cl_tile : egc_cl_wdata2[63:32];
        if (cc_owns_egc && (egc_cl_wdata !== egc_cl_wdata2[31:0]))
          $fatal(1, "pc9821_gvram_arb: EGC write burst beat 0 egc_cl_wdata != egc_cl_wdata2[31:0]");
      end
      if (gstate == G_W2B && ((cc_owns_grcg ? grcg_cl_tile : egc_cl_wdata2[63:32]) !== chk_w2_hi_d))
        $fatal(1, "pc9821_gvram_arb: G_W2B beat-1 write data moved or disagrees with beat-0 burst data");
      if (gstate == G_RBC && (rb_left_n != 3'd1) && (b_addr_q[1:0] == 2'b11))
        $fatal(1, "pc9821_gvram_arb: G_RBC increment crossed dword boundary (b_addr_q=%04x)", b_addr_q);
      chk_m_mode_d  <= m_mode || walk_first;
      if (walk_first) begin
        chk_w_write_d <= ef_wr;
        chk_w_base_d  <= cc_addr[15:2];
        chk_w_be_d    <= cc_owns_grcg ? (cap_arm ? grcg_cl_cap_be : grcg_cl_hold_be) : c_be;
        chk_w_tile_d  <= grcg_cl_tile;
      end
    end
  end
  // synthesis translate_on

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
      wire [15:0] a_addr       = CAP ? {grcg_cl_cap_addr[15:2], PH, 1'b0} : grcg_cl_hold_addr;
      wire  [3:0] a_plane_mask = CAP ? grcg_cl_cap_plane_mask : grcg_cl_hold_plane_mask;
      wire [31:0] a_wdata      = CAP ? (BURST ? 32'hFFFF_FFFF : cpu_din) : grcg_cl_hold_wdata;
      wire        a_rmw        = CAP ? grcg_cl_cap_rmw : grcg_cl_hold_rmw;
      wire        x_valid      = cc_owns_plain ? c_cl_valid : cc_owns_grcg ? a_valid      : egc_cl_valid;
      wire        x_write      = cc_owns_plain ? cpu_write  : cc_owns_grcg ? a_write      : egc_cl_write;
      wire [15:0] x_addr       = cc_owns_plain ? c_cl_addr  : cc_owns_grcg ? a_addr       : egc_cl_addr;
      wire  [3:0] x_wbe        = cc_owns_plain ? c_cl_wbe   : cc_owns_grcg ? a_plane_mask : egc_cl_wbe;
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

  // synthesis translate_off
  wire [3:0]  ns_cap_datum0 = {(grcg_cl_cap_wdata[31:24] == 8'h00),
                               (grcg_cl_cap_wdata[23:16] == 8'h00),
                               (grcg_cl_cap_wdata[15:8]  == 8'h00),
                               (grcg_cl_cap_wdata[7:0]   == 8'h00)};
  wire [3:0]  ns_cap_datmid = ~ns_cap_datum0 &
                              ~{(grcg_cl_cap_wdata[31:24] == 8'hFF),
                                (grcg_cl_cap_wdata[23:16] == 8'hFF),
                                (grcg_cl_cap_wdata[15:8]  == 8'hFF),
                                (grcg_cl_cap_wdata[7:0]   == 8'hFF)};
  wire [3:0]  ns_live_cap   = grcg_cl_cap_be & ~(lane_rmw_cap ? ns_cap_datum0 : 4'd0);
  wire [3:0]  ns_live_hold  = (cc_owns_grcg ? grcg_cl_hold_be : c_be) & ~lane_skip_hold;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [2:0]  ns_first_cap  = first_live(ns_live_cap);
  wire [2:0]  ns_first_hold = first_live(ns_live_hold);
  /* verilator lint_on UNUSEDSIGNAL */
  wire [1:0]  ns_lane_hold  = m_mode ? m_lane[1:0] : ns_first_hold[1:0];
  wire [1:0]  ns_lane       = cap_arm ? ns_first_cap[1:0] : ns_lane_hold;
  wire        ns_walk_first = (gstate == G_IDLE) && accept_ok && !m_mode && cc_valid && cc_lane_many &&
                              (cap_arm ? (|ns_live_cap) : (|ns_live_hold));
  wire        ns_walk_act   = m_mode || ns_walk_first;
  wire        ns_walk_gr    = ns_walk_act && cc_owns_grcg;
  wire [15:0] ns_ef_addr    = ns_walk_act ? {cc_addr[15:2], ns_lane} : cc_addr;
  wire  [3:0] ns_ef_wbe     = ns_walk_gr   ? cc_wbe :
                              !ns_walk_act ? cc_wbe :
                              (4'h1 << cc_byte_lane);
  wire        ns_gr_merge   = ns_walk_gr &&
                              (cap_arm ? (lane_rmw_cap  && ns_cap_datmid[ns_first_cap[1:0]])
                                       : (lane_rmw_hold && grcg_cl_hold_mergeable[ns_lane_hold]));
  wire  [7:0] ns_ef_byte_nog = c_cl_wdata[{ns_lane, 3'b000} +: 8];
  wire [31:0] ns_gr_emask   = { {8{cc_wbe[3]}}, {8{cc_wbe[2]}}, {8{cc_wbe[1]}}, {8{cc_wbe[0]}} };
  wire  [7:0] ns_gr_d_m     = grcg_cl_wdata[{m_lane[1:0], 3'b000} +: 8];
  wire [31:0] ns_gr_mask    = grcg_cl_rmw ? (ns_gr_emask & {4{ns_gr_d_m}}) : ns_gr_emask;
  wire        ns_g_walk     = (gstate == G_IDLE) && ns_walk_act;
  wire        ns_g_single   = (gstate == G_IDLE) && accept_ok && !m_mode && cc_valid && !cc_lane_many;
  reg         ns_en, ns_we;
  reg  [15:0] ns_addr;
  reg  [31:0] ns_din;
  reg   [3:0] ns_be;
  always @* begin
    ns_en   = 1'b0;
    ns_we   = 1'b0;
    ns_addr = b_addr_q;
    ns_din  = 32'd0;
    ns_be   = 4'hF;
    case (gstate)
      G_IDLE: begin
        ns_addr = ns_ef_addr;
        ns_din  = cc_owns_grcg  ? grcg_cl_tile :
                  cc_owns_plain ? {4{ns_ef_byte_nog}} : egc_cl_wdata;
        ns_be   = (burst_fits && !cc_lane_many) ? 4'hF : ns_ef_wbe;
        if (ns_g_walk) begin
          ns_en = 1'b1;
          ns_we = ef_wr && !ns_gr_merge;
        end else if (ns_g_single) begin
          ns_en = 1'b1;
          ns_we = cc_rd_burst ? 1'b0 : burst_fits ? 1'b1 : ef_wr;
        end
      end
      G_RMWC: begin
        ns_en   = 1'b1;
        ns_we   = 1'b1;
        ns_addr = b_addr_q;
        ns_din  = (gma_dout & ~ns_gr_mask) | (grcg_cl_tile & ns_gr_mask);
        ns_be   = 4'hF;
      end
      G_W2B: begin
        ns_en   = 1'b1;
        ns_we   = 1'b1;
        ns_addr = b_addr_inc;
        ns_din  = cc_owns_grcg ? grcg_cl_tile : egc_cl_wdata2[63:32];
        ns_be   = 4'hF;
      end
      G_RBC: if (rb_left_n != 3'd1) begin
        ns_en   = 1'b1;
        ns_we   = 1'b0;
        ns_addr = b_addr_inc;
      end
      default: ;
    endcase
  end
  always @(posedge clk) begin
    if (!reset &&
        ({gma_en, gma_we, gma_addr, gma_din, gma_be} !==
         {ns_en,  ns_we,  ns_addr,  ns_din,  ns_be}))
      $fatal(1, "pc9821_gvram_arb: speculative pq[k] output {en=%b,we=%b,addr=%04x,din=%08x,be=%b} != non-speculative {en=%b,we=%b,addr=%04x,din=%08x,be=%b} (cap=%b,burst=%b,ph=%b,gstate=%0d)",
             gma_en, gma_we, gma_addr, gma_din, gma_be,
             ns_en,  ns_we,  ns_addr,  ns_din,  ns_be,
             grcg_cl_cap, grcg_cl_cap_burst, grcg_cl_cap_pair_high, gstate);
  end
  // synthesis translate_on

  assign cc_rdata = b_rdata;
  assign cl_rdata = cc_rdata;
  assign cc_ready = cc_valid && accept_ok;
  assign cc_done  = b_done_r;

  wire [1:0] cc_accept_owner = cc_owns_egc  ? OWN_EGC  :
                               cc_owns_grcg ? OWN_GRCG : OWN_PLAIN;

  always @(posedge clk) begin
    if (reset) begin
      gstate    <= G_IDLE;
      b_rdata   <= 32'd0;
      b_done_r  <= 1'b0;
      b_owner_q <= OWN_PLAIN;
      b_addr_q  <= 16'd0;
      rb_left_n <= 3'd0;
      m_mode    <= 1'b0;
      m_lane    <= 3'd0;
    end else begin
      b_done_r <= 1'b0;

      case (gstate)
        G_IDLE: begin
          if (cc_valid && accept_ok && cc_lane_many) begin
            b_owner_q <= cc_accept_owner;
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
            b_owner_q <= cc_accept_owner;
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
  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && plain_resp2 && !cc_owns_plain)
      $fatal(1, "pc9821_gvram_arb: cs == C_RESP2 without the plain owner - the response routing's first implication failed");
    if (!reset && grcg_cpu_resp_valid && !cc_owns_grcg)
      $fatal(1, "pc9821_gvram_arb: a GRCG response strobe without the GRCG owner - the response routing's second implication failed");
    if (!reset && egc_cpu_resp_valid && (plain_resp2 || grcg_cpu_resp_valid))
      $fatal(1, "pc9821_gvram_arb: an EGC response strobe beside a plain or GRCG one - the response routing's third implication failed");
  end
  // synthesis translate_on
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
