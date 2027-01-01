// Thin structural wrapper grouping the on-chip GVRAM array, DMA-vs-GDC visitor arbiter,
// CPU-vs-visitor share, GVRAM arbiter, GRCG, EGC, planar scanout, and PEGC 256-colour scanout.
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk; receives pre-fanned synchronous active-high reset
//    lines (rst_vis, rst_share, rst_arb, rst_pscan, rst_gscan, rst_grcg, rst_egc) directly from
//    the parent reset tree so fanout domains stay flat. `SYS_CLOCK_HZ` must be positive
//    (elaboration-checked and forwarded to `u_gvram_arb` and `u_grcg`).
// 2. Handshake:
//    - CPU GVRAM port (`cpu_req`/`cpu_write`/`cpu_line_read`/`cpu_plane`/`cpu_offset`/`cpu_din`/
//      `cpu_be` -> `cpu_ready`/`cpu_resp_valid`/`cpu_dout`/`cpu_line_word_valid`/`cpu_line_word`):
//      `cpu_req` is a held level stable with operands until `cpu_ready` (1-cycle accept pulse);
//      reads return a 1-cycle `cpu_resp_valid` (or 4-beat `cpu_line_word_valid` for line reads).
//    - Visitor ports: DMA (`dma_valid` held level until `dma_ready` accept; reads return 1-cycle
//      `dma_resp_valid` with `vis_rdata`) and GDC (`gdc_mem_valid` held level until `gdc_mem_ready`
//      accept; reads return 1-cycle `gdc_mem_resp` with `gdc_mem_rdata`) arbitrate via `vis_lock_q`
//      (DMA priority when unlocked; once locked on any presented visitor, including an ungranted
//      GDC waiting behind CPU priority, the lock persists until `vis_done`).
//    - GRCG / EGC register ports: `grcg_we` and `egc_shift_we` are 1-cycle strobes; `egc_*`
//      registers are live held levels.
//    - Scanout ports: `scan_enable` is a held level (`u_pegc_scan` gated by `scan_enable &&
//      pegc_256`; `u_gvram_scan` gated by `scan_enable && !pegc_256`), `scan_line_tick` is
//      rising-edge-detected, `scan_dot_ce` is a 1-cycle dot strobe; `line_data` has 1-clk read
//      latency from `line_rd_addr`/`line_rd_sel`.
//    - PEGC SDRAM port (`pmem_valid`/`pmem_addr`/`pmem_burst` -> `pmem_ready`/`pmem_dout`/
//      `pmem_resp_valid`): `pmem_valid` holds with stable address/burst until `pmem_ready` accept,
//      returning `pmem_burst` beats on `pmem_resp_valid` (1-cycle pulses).
// 3. Latency & mode asymmetry:
//    - Access latency follows `u_gvram_arb` (Fast vs measured Xe10 pacing selected by
//      `gvram_timing_xe10`, `gvram_gfx_scan_on`, `xe10_mode`) and active GRCG/EGC mode.
//    - DMA writes route through EGC/GRCG when `egc_enable` / `grcg_expand_gate` are set (NP2kai
//      VOPBIT_EGC && VOPBIT_GRCG).
//    - Planar scanout (`u_gvram_scan`) is active only while `scan_enable && !pegc_256`, and PEGC
//      scanout (`u_pegc_scan`) is active only while `scan_enable && pegc_256`.
// 4. Packing & valid ranges:
//    - `*_plane[1:0]` in `0..3`, `*_offset[14:0]` = 15-bit byte offset in 32 KiB plane, `*_be[3:0]`
//      = 4 dword byte enables, `xe10_mode[1:0]` = Xe10 timing class, `peg_base_hi[7:0]` = 512 KiB
//      base selector.
//    - `line_rd_addr[6:0]`: `0..79` when `scan_enable && !pegc_256` (planar), `0..126` when
//      `scan_enable && pegc_256` (PEGC 256-colour).
//    - `pmem_addr[26:0] = {peg_base_hi[7:0], pegc_scan_word_addr[16:0], 2'b00}` (512 KiB aligned).
//    - `gma_*_o` are passive observation taps of the on-chip GVRAM port-A pins.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_gvram_cluster #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input  wire        clk,
    input  wire        rst_vis,
    input  wire        rst_share,
    input  wire        rst_arb,
    input  wire        rst_pscan,
    input  wire        rst_gscan,
    input  wire        rst_grcg,
    input  wire        rst_egc,

    input  wire        gvram_access_page,
    input  wire        gvram_timing_xe10,
    input  wire        gvram_gfx_scan_on,
    input  wire [1:0]  xe10_mode,
    input  wire        pegc_256,
    input  wire        pegc_256e,
    input  wire [7:0]  peg_base_hi,

    input  wire        cpu_req,
    input  wire        cpu_write,
    input  wire        cpu_line_read,
    input  wire [1:0]  cpu_plane,
    input  wire [14:0] cpu_offset,
    input  wire [31:0] cpu_din,
    input  wire [3:0]  cpu_be,
    output wire        cpu_ready,
    output wire        cpu_resp_valid,
    output wire [31:0] cpu_dout,
    output wire        cpu_line_word_valid,
    output wire [31:0] cpu_line_word,

    input  wire        dma_valid,
    input  wire        dma_write,
    input  wire [1:0]  dma_plane,
    input  wire [14:0] dma_offset,
    input  wire [31:0] dma_din,
    input  wire [3:0]  dma_be,
    output wire        dma_ready,
    output wire        dma_resp_valid,
    output wire [31:0] vis_rdata,

    input  wire        gdc_mem_valid,
    output wire        gdc_mem_ready,
    input  wire        gdc_mem_write,
    input  wire        gdc_mem_route_egc,
    input  wire        gdc_mem_route_grcg,
    input  wire        gdc_mem_page,
    input  wire [1:0]  gdc_mem_plane,
    input  wire [14:0] gdc_mem_offset,
    input  wire [31:0] gdc_mem_din,
    input  wire [3:0]  gdc_mem_be,
    output wire        gdc_mem_resp,
    output wire [31:0] gdc_mem_rdata,

    input  wire        grcg_we,
    input  wire [7:0]  grcg_addr,
    input  wire [7:0]  grcg_din,
    output wire        grcg_expand,
    output wire        grcg_expand_nx,

    input  wire        egc_enable,
    input  wire [15:0] egc_access,
    input  wire [15:0] egc_fgbg,
    input  wire [15:0] egc_ope,
    input  wire [15:0] egc_fg,
    input  wire [15:0] egc_mask,
    input  wire [15:0] egc_bg,
    input  wire [15:0] egc_sft,
    input  wire [15:0] egc_leng,
    input  wire        egc_shift_we,

    input  wire        scan_enable,
    input  wire        scan_line_tick,
    input  wire        scan_page,
    input  wire [14:0] scan_line_base,
    input  wire        scan_walk_page,
    input  wire        gfx_odd_line,
    input  wire        gfx_line_double,
    input  wire [6:0]  line_rd_addr,
    input  wire        line_rd_sel,
    input  wire [2:0]  scan_dot,
    input  wire        scan_dot_ce,
    input  wire        scan_dot_act,
    output wire [31:0] line_data,
    output wire        line_sel,
    output wire        line_ready,
    output wire [7:0]  peg_packed_idx,
    output wire        peg_line_sel,
    output wire        peg_line_ready,

    output wire [26:0] pmem_addr,
    output wire        pmem_valid,
    output wire [3:0]  pmem_burst,
    input  wire        pmem_ready,
    input  wire [31:0] pmem_dout,
    input  wire        pmem_resp_valid,

    output wire        gvr_arb_busy,
    output wire        gvr_gdc_own,

    output wire [15:0] gma_addr_o,
    output wire [31:0] gma_din_o,
    output wire [3:0]  gma_be_o,
    output wire        gma_we_o,
    output wire        gma_en_o,

    output wire [127:0] dbg_gfx_stats,
    output wire         dbg_walk_start,
    output wire         dbg_walk_cycle,
    output wire         dbg_egc_txn,
    output wire         dbg_egc_unit,
    output wire         dbg_grcg_store,
    output wire         dbg_gr_owned,
    output wire         dbg_eg_owned,
    output wire         dbg_pw_owned,
    output wire         dbg_access_page,
    output wire         dbg_scan_page_q
);

  generate
    if (SYS_CLOCK_HZ <= 0) begin : g_bad_sysclk
      pc9821_gvram_cluster_requires_positive_sys_clock_hz u_err ();
    end
  endgenerate

  wire [15:0] gma_addr;
  wire [31:0] gma_din;
  wire  [3:0] gma_be;
  wire        gma_we, gma_en;
  wire [31:0] gma_dout;
  wire [15:0] gmb_addr;
  wire [31:0] gmb_dout;
  wire        grcg_expand_gate, grcg_tcr_gate;
  wire        grcg_expand_nx_gate;
  wire        grcg_cl_cap;
  wire        grcg_cl_arm;
  wire        grcg_cl_cap_rmw;
  wire  [3:0] grcg_cl_hold_be;
  wire        grcg_cl_hold_rmw;
  wire  [3:0] grcg_cl_hold_datum0;
  wire  [3:0] grcg_cl_hold_mergeable;
  wire [31:0] grcg_cl_tile;
  wire        grcg_cl_cap_pair_high;
  wire        grcg_cl_cap_burst, grcg_cl_hold_valid, grcg_cl_hold_write, grcg_cl_hold_burst;
  wire [15:0] grcg_cl_cap_addr, grcg_cl_hold_addr;
  wire  [3:0] grcg_cl_cap_plane_mask, grcg_cl_hold_plane_mask, grcg_cl_hold_tcr_be, grcg_cl_cap_be;
  wire [31:0] grcg_cl_cap_wdata, grcg_cl_hold_wdata;
  wire        grcg_cl_ready, grcg_cl_done;
  wire [31:0] grcg_cpu_dout;
  wire        grcg_cpu_ready, grcg_cpu_resp_valid;
  wire        grcg_rd_hold;
  wire        grcg_dbg_busy, grcg_dbg_rmw, grcg_dbg_write;
  wire        egc_cl_valid, egc_cl_write;
  wire [15:0] egc_cl_addr;
  wire [31:0] egc_cl_wdata;
  wire  [3:0] egc_cl_wbe;
  wire        egc_cl_burst;
  wire [63:0] egc_cl_wdata2;
  wire        egc_cl_ready, egc_cl_done;
  wire [31:0] egc_cpu_dout;
  wire        egc_cpu_ready, egc_cpu_resp_valid;
  wire        egc_dbg_busy;
  wire        gvram_own_grcg, gvram_own_egc;
  wire [31:0] gvram_cl_rdata;
  wire        gvr_valid, gvr_write, gvr_line_read, gvr_page;
  wire  [1:0] gvr_plane;
  wire [14:0] gvr_offset;
  wire [31:0] gvr_din;
  wire  [3:0] gvr_din_z, gvr_din_f;
  wire  [3:0] gvr_be;
  wire        gvr_gate_egc, gvr_gate_grcg, gvr_gate_tcr;
  wire        gvr_ready, gvr_resp_valid, gvr_line_word_valid;
  wire [31:0] gvr_dout;
  wire [31:0] gvr_line_word;

  assign gma_addr_o = gma_addr;
  assign gma_din_o  = gma_din;
  assign gma_be_o   = gma_be;
  assign gma_we_o   = gma_we;
  assign gma_en_o   = gma_en;

  pc9821_gvram_mem u_gmem (
      .clk(clk),
      .a_addr(gma_addr), .a_din(gma_din), .a_be(gma_be),
      .a_we(gma_we), .a_dout(gma_dout),
      .b_addr(gmb_addr), .b_dout(gmb_dout)
  );

  // NP2kai's VOPBIT_EGC && VOPBIT_GRCG.
  reg  vis_lock_q, vis_dma_q, vis_write_q;
  wire vis_pick_dma   = vis_lock_q ? vis_dma_q : dma_valid;
  wire        vis_valid      = vis_pick_dma ? dma_valid : gdc_mem_valid;
  wire        vis_write      = vis_pick_dma ? dma_write : gdc_mem_write;
  wire        vis_route_egc  = vis_pick_dma ? (dma_write && egc_enable) : gdc_mem_route_egc;
  wire        vis_route_grcg = vis_pick_dma ? (dma_write && grcg_expand_gate) : gdc_mem_route_grcg;
  wire        vis_page       = vis_pick_dma ? gvram_access_page : gdc_mem_page;
  wire  [1:0] vis_plane      = vis_pick_dma ? dma_plane : gdc_mem_plane;
  wire [14:0] vis_offset     = vis_pick_dma ? dma_offset : gdc_mem_offset;
  wire [31:0] vis_din        = vis_pick_dma ? dma_din : gdc_mem_din;
  wire  [3:0] vis_be         = vis_pick_dma ? dma_be : gdc_mem_be;
  wire        vis_ready, vis_resp;
  wire        vis_done = (vis_lock_q ? vis_write_q : vis_write) ? vis_ready : vis_resp;

  always @(posedge clk) begin
    if (rst_vis) begin
      vis_lock_q  <= 1'b0;
      vis_dma_q   <= 1'b0;
      vis_write_q <= 1'b0;
    end else if (!vis_lock_q) begin
      if (vis_valid && !vis_done) begin
        vis_lock_q  <= 1'b1;
        vis_dma_q   <= vis_pick_dma;
        vis_write_q <= vis_write;
      end
    end else if (vis_done) begin
      vis_lock_q <= 1'b0;
    end
  end

  assign gdc_mem_ready  = vis_ready && !vis_pick_dma;
  assign gdc_mem_resp   = vis_resp  && !vis_pick_dma;
  assign gdc_mem_rdata  = vis_rdata;
  assign dma_ready      = vis_ready &&  vis_pick_dma;
  assign dma_resp_valid = vis_resp  &&  vis_pick_dma;

  pc9821_gvram_share u_gvr_share (
      .clk(clk), .reset(rst_share),
      .cpu_req(cpu_req),
      .cpu_write(cpu_write),
      .cpu_line_read(cpu_line_read),
      .cpu_page(gvram_access_page),
      .cpu_plane(cpu_plane),
      .cpu_offset(cpu_offset),
      .cpu_din(cpu_din),
      .cpu_be(cpu_be),
      .gate_egc(egc_enable),
      .gate_grcg(grcg_expand_gate),
      .gate_tcr(grcg_tcr_gate),
      .cpu_ready(cpu_ready),
      .cpu_resp_valid(cpu_resp_valid),
      .cpu_dout(cpu_dout),
      .cpu_line_word_valid(cpu_line_word_valid),
      .cpu_line_word(cpu_line_word),
      .gdc_own(gvr_gdc_own),
      .gdc_valid(vis_valid),
      .gdc_write(vis_write),
      .gdc_route_egc(vis_route_egc),
      .gdc_route_grcg(vis_route_grcg),
      .gdc_page(vis_page),
      .gdc_plane(vis_plane),
      .gdc_offset(vis_offset),
      .gdc_din(vis_din),
      .gdc_be(vis_be),
      .gdc_ready(vis_ready),
      .gdc_resp_valid(vis_resp),
      .gdc_rdata(vis_rdata),
      .gvr_valid(gvr_valid),
      .gvr_write(gvr_write),
      .gvr_line_read(gvr_line_read),
      .gvr_page(gvr_page),
      .gvr_plane(gvr_plane),
      .gvr_offset(gvr_offset),
      .gvr_din(gvr_din), .gvr_din_z(gvr_din_z), .gvr_din_f(gvr_din_f),
      .gvr_be(gvr_be),
      .gvr_gate_egc(gvr_gate_egc),
      .gvr_gate_grcg(gvr_gate_grcg),
      .gvr_gate_tcr(gvr_gate_tcr),
      .gvr_ready(gvr_ready),
      .gvr_resp_valid(gvr_resp_valid),
      .gvr_dout(gvr_dout),
      .gvr_line_word_valid(gvr_line_word_valid),
      .gvr_line_word(gvr_line_word)
  );

  pc9821_gvram_arb #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_gvram_arb (
      .clk(clk), .reset(rst_arb),
      .access_page(gvr_page),
      .timing_xe10(gvram_timing_xe10), .gfx_scan_on(gvram_gfx_scan_on), .xe10_mode(xe10_mode),
      .win_plane(gvr_plane), .win_offset(gvr_offset),
      .cpu_din(gvr_din), .cpu_din_z(gvr_din_z), .cpu_din_f(gvr_din_f),
      .cpu_be(gvr_be), .cpu_line_read(gvr_line_read),
      .cpu_valid(gvr_valid),
      .cpu_write(gvr_write),
      .cpu_dout(gvr_dout),
      .cpu_line_word(gvr_line_word),
      .cpu_ready(gvr_ready), .cpu_resp_valid(gvr_resp_valid),
      .cpu_line_word_valid(gvr_line_word_valid),
      .grcg_expand_gate(gvr_gate_grcg), .grcg_tcr_gate(gvr_gate_tcr),
      .egc_gate(gvr_gate_egc),
      .grcg_cl_cap(grcg_cl_cap), .grcg_cl_arm(grcg_cl_arm), .grcg_cl_cap_rmw(grcg_cl_cap_rmw),
      .grcg_cl_cap_burst(grcg_cl_cap_burst), .grcg_cl_cap_pair_high(grcg_cl_cap_pair_high),
      .grcg_cl_cap_addr(grcg_cl_cap_addr),
      .grcg_cl_cap_plane_mask(grcg_cl_cap_plane_mask), .grcg_cl_cap_wdata(grcg_cl_cap_wdata),
      .grcg_cl_cap_be(grcg_cl_cap_be),
      .grcg_cl_hold_valid(grcg_cl_hold_valid), .grcg_cl_hold_write(grcg_cl_hold_write),
      .grcg_cl_hold_burst(grcg_cl_hold_burst), .grcg_cl_hold_addr(grcg_cl_hold_addr),
      .grcg_cl_hold_plane_mask(grcg_cl_hold_plane_mask), .grcg_cl_hold_tcr_be(grcg_cl_hold_tcr_be),
      .grcg_cl_hold_wdata(grcg_cl_hold_wdata),
      .grcg_cl_hold_be(grcg_cl_hold_be), .grcg_cl_hold_rmw(grcg_cl_hold_rmw),
      .grcg_cl_hold_datum0(grcg_cl_hold_datum0),
      .grcg_cl_hold_mergeable(grcg_cl_hold_mergeable),
      .grcg_cl_tile(grcg_cl_tile),
      .grcg_cl_ready(grcg_cl_ready),
      .grcg_cpu_dout(grcg_cpu_dout), .grcg_cpu_ready(grcg_cpu_ready),
      .grcg_rd_hold(grcg_rd_hold),
      .grcg_cpu_resp_valid(grcg_cpu_resp_valid),
      .grcg_dbg_busy(grcg_dbg_busy), .grcg_dbg_rmw(grcg_dbg_rmw),
      .grcg_dbg_write(grcg_dbg_write),
      .egc_cl_valid(egc_cl_valid), .egc_cl_write(egc_cl_write),
      .egc_cl_addr(egc_cl_addr), .egc_cl_wdata(egc_cl_wdata),
      .egc_cl_wbe(egc_cl_wbe), .egc_cl_burst(egc_cl_burst),
      .egc_cl_wdata2(egc_cl_wdata2), .egc_cl_ready(egc_cl_ready),
      .egc_cpu_dout(egc_cpu_dout), .egc_cpu_ready(egc_cpu_ready),
      .egc_cpu_resp_valid(egc_cpu_resp_valid), .egc_dbg_busy(egc_dbg_busy),
      .own_grcg(gvram_own_grcg), .own_egc(gvram_own_egc),
      .cl_rdata(gvram_cl_rdata),
      .grcg_cl_done(grcg_cl_done), .egc_cl_done(egc_cl_done),
      .gma_addr(gma_addr), .gma_din(gma_din), .gma_be(gma_be),
      .gma_we(gma_we), .gma_en(gma_en), .gma_dout(gma_dout),
      .dbg_gfx_stats(dbg_gfx_stats),
      .dbg_walk_start(dbg_walk_start), .dbg_walk_cycle(dbg_walk_cycle),
      .dbg_gr_owned(dbg_gr_owned), .dbg_eg_owned(dbg_eg_owned),
      .dbg_pw_owned(dbg_pw_owned),
      .dbg_access_page(dbg_access_page),
      .any_inflight_o(gvr_arb_busy)
  );

  wire [16:0] pegc_scan_word_addr;
  assign pmem_addr = {peg_base_hi, pegc_scan_word_addr, 2'b00};

  pc9821_pegc_scan u_pegc_scan (
      .clk(clk), .reset(rst_pscan),
      .scan_enable(scan_enable && pegc_256),
      .scan_line_tick(scan_line_tick),
      .scan_page(scan_page), .page_force_zero(pegc_256e),
      .scan_walk_page(scan_walk_page),
      .scan_line_base(scan_line_base),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .dot_in_col(scan_dot), .dot_ce(scan_dot_ce), .line_rd_act(scan_dot_act),
      .packed_idx(peg_packed_idx), .line_sel(peg_line_sel),
      .line_ready(peg_line_ready),
      .mem_word_addr(pegc_scan_word_addr), .mem_valid(pmem_valid), .mem_burst(pmem_burst),
      .mem_ready(pmem_ready), .mem_dout(pmem_dout), .mem_resp_valid(pmem_resp_valid)
  );

  pc9821_gvram_scan u_gvram_scan (
      .clk(clk), .reset(rst_gscan),
      .scan_enable(scan_enable && !pegc_256), .scan_line_tick(scan_line_tick),
      .scan_page(scan_page), .scan_line_base(scan_line_base),
      .gfx_odd_line(gfx_odd_line), .line_double(gfx_line_double),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready),
      .scan_page_q(dbg_scan_page_q),
      /* verilator lint_off PINCONNECTEMPTY */
      // gmb_en is unused because u_gmem port B reads continuously every cycle.
      .gmb_addr(gmb_addr), .gmb_en(), .gmb_dout(gmb_dout)
      /* verilator lint_on PINCONNECTEMPTY */
  );

  pc9821_grcg #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_grcg (
      .clk(clk), .reset(rst_grcg),
      .port_we(grcg_we), .port_addr(grcg_addr), .port_din(grcg_din),
      .expand_gate(grcg_expand_gate),
      .expand_gate_nx(grcg_expand_nx_gate),
      .tcr_gate(grcg_tcr_gate),
      .route_gate(gvr_gate_grcg),
      .cpu_valid(gvr_valid && gvram_own_grcg),
      .cpu_write(gvr_write), .cpu_addr({gvr_page, gvr_offset}),
      .cpu_din(gvr_din), .cpu_din_z(gvr_din_z), .cpu_din_f(gvr_din_f), .cpu_be(gvr_be),
      .cpu_dout(grcg_cpu_dout), .cpu_ready(grcg_cpu_ready),
      .cpu_resp_valid(grcg_cpu_resp_valid),
      .cl_ready(grcg_cl_ready),
      .cl_tile(grcg_cl_tile), .cl_cap(grcg_cl_cap), .cl_arm(grcg_cl_arm),
      .cl_cap_rmw(grcg_cl_cap_rmw), .cl_hold_be(grcg_cl_hold_be),
      .cl_hold_rmw(grcg_cl_hold_rmw), .cl_hold_datum0(grcg_cl_hold_datum0),
      .cl_hold_mergeable(grcg_cl_hold_mergeable),
      .cl_cap_burst(grcg_cl_cap_burst), .cl_cap_pair_high(grcg_cl_cap_pair_high),
      .cl_cap_addr(grcg_cl_cap_addr),
      .cl_cap_plane_mask(grcg_cl_cap_plane_mask), .cl_cap_wdata(grcg_cl_cap_wdata),
      .cl_cap_be(grcg_cl_cap_be),
      .cl_hold_valid(grcg_cl_hold_valid), .cl_hold_write(grcg_cl_hold_write),
      .cl_hold_burst(grcg_cl_hold_burst), .cl_hold_addr(grcg_cl_hold_addr),
      .cl_hold_plane_mask(grcg_cl_hold_plane_mask), .cl_hold_tcr_be(grcg_cl_hold_tcr_be),
      .cl_hold_wdata(grcg_cl_hold_wdata),
      .cl_rdata(gvram_cl_rdata), .cl_done(grcg_cl_done), .rd_hold(grcg_rd_hold),
      .dbg_busy(grcg_dbg_busy), .dbg_rmw(grcg_dbg_rmw), .dbg_write(grcg_dbg_write),
      .dbg_grcg_store(dbg_grcg_store)
  );

  assign grcg_expand    = grcg_expand_gate;
  assign grcg_expand_nx = grcg_expand_nx_gate;

  pc9821_egc u_egc (
      .clk(clk), .reset(rst_egc),
      .reg_access(egc_access), .reg_fgbg(egc_fgbg), .reg_ope(egc_ope),
      .reg_fg(egc_fg), .reg_mask(egc_mask), .reg_bg(egc_bg),
      .reg_sft(egc_sft), .reg_leng(egc_leng), .reg_shift_we(egc_shift_we),
      .cpu_page(gvr_page),
      .cpu_offset(gvr_offset), .cpu_din(gvr_din), .cpu_be(gvr_be),
      .cpu_write(gvr_write),
      .cpu_valid(gvr_valid && gvram_own_egc),
      .cpu_dout(egc_cpu_dout), .cpu_ready(egc_cpu_ready),
      .cpu_resp_valid(egc_cpu_resp_valid),
      .cl_valid(egc_cl_valid), .cl_ready(egc_cl_ready),
      .cl_write(egc_cl_write), .cl_addr(egc_cl_addr),
      .cl_wdata(egc_cl_wdata), .cl_wbe(egc_cl_wbe),
      .cl_burst(egc_cl_burst), .cl_wdata2(egc_cl_wdata2),
      .cl_rdata(gvram_cl_rdata), .cl_done(egc_cl_done),
      .dbg_busy(egc_dbg_busy),
      .dbg_egc_txn(dbg_egc_txn), .dbg_egc_unit(dbg_egc_unit)
  );

endmodule

`default_nettype wire
