`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GVRAM_CLUSTER: pc9821_gvram_cluster arbitrates colliding simultaneous DMA and GDC GVRAM visits cleanly through its visitor lock (vis_lock_q) with strict DMA-over-GDC priority when unlocked, maintains mutual exclusion on ready/resp pulses, holds the lock across ungranted GDC waits behind CPU priority until vis_done before handing off back-to-back to DMA, preserves exact byte data across planar read-backs through CPU/DMA/GDC, enforces 512 KiB aligned pmem_addr = {peg_base_hi, word_addr, 2'b00} on PEGC scanout, and recovers cleanly from a mid-transaction cluster reset.

`default_nettype none

module tb_pc9821_gvram_cluster;
  reg clk = 1'b0;
  always #10 clk = ~clk; // 50 MHz

  reg rst = 1'b1;

  reg        gvram_access_page = 1'b0;
  reg        gvram_timing_xe10 = 1'b0;
  reg        gvram_gfx_scan_on = 1'b0;
  reg  [1:0] xe10_mode         = 2'd0;
  reg        pegc_256          = 1'b0;
  reg        pegc_256e         = 1'b0;
  reg  [7:0] peg_base_hi       = 8'h24;

  reg        cpu_req       = 1'b0;
  reg        cpu_write     = 1'b0;
  reg        cpu_line_read = 1'b0;
  reg  [1:0] cpu_plane     = 2'd0;
  reg [14:0] cpu_offset    = 15'd0;
  reg [31:0] cpu_din       = 32'd0;
  reg  [3:0] cpu_be        = 4'd0;
  wire       cpu_ready, cpu_resp_valid;
  wire [31:0] cpu_dout;

  reg        dma_valid  = 1'b0;
  reg        dma_write  = 1'b0;
  reg  [1:0] dma_plane  = 2'd0;
  reg [14:0] dma_offset = 15'd0;
  reg [31:0] dma_din    = 32'd0;
  reg  [3:0] dma_be     = 4'd0;
  wire       dma_ready, dma_resp_valid;
  wire [31:0] vis_rdata;

  reg        gdc_mem_valid      = 1'b0;
  wire       gdc_mem_ready;
  reg        gdc_mem_write      = 1'b0;
  reg        gdc_mem_route_egc  = 1'b0;
  reg        gdc_mem_route_grcg = 1'b0;
  reg        gdc_mem_page       = 1'b0;
  reg  [1:0] gdc_mem_plane      = 2'd0;
  reg [14:0] gdc_mem_offset     = 15'd0;
  reg [31:0] gdc_mem_din        = 32'd0;
  reg  [3:0] gdc_mem_be         = 4'd0;
  wire       gdc_mem_resp;
  wire [31:0] gdc_mem_rdata;

  reg        grcg_we   = 1'b0;
  reg  [7:0] grcg_addr = 8'd0;
  reg  [7:0] grcg_din  = 8'd0;

  reg        egc_enable   = 1'b0;
  reg [15:0] egc_access   = 16'hFFF0;
  reg [15:0] egc_fgbg     = 16'd0;
  reg [15:0] egc_ope      = 16'd0;
  reg [15:0] egc_fg       = 16'd0;
  reg [15:0] egc_mask     = 16'hFFFF;
  reg [15:0] egc_bg       = 16'd0;
  reg [15:0] egc_sft      = 16'd0;
  reg [15:0] egc_leng     = 16'd0;
  reg        egc_shift_we = 1'b0;

  reg        scan_enable     = 1'b0;
  reg        scan_line_tick  = 1'b0;
  reg        scan_page       = 1'b0;
  reg [14:0] scan_line_base  = 15'd0;
  reg        scan_walk_page  = 1'b0;
  reg        gfx_odd_line    = 1'b0;
  reg        gfx_line_double = 1'b0;
  reg  [6:0] line_rd_addr    = 7'd0;
  reg        line_rd_sel     = 1'b0;
  reg  [2:0] scan_dot        = 3'd0;
  reg        scan_dot_ce     = 1'b0;
  reg        scan_dot_act    = 1'b0;
  wire        line_ready;
  wire        peg_line_ready;

  wire [26:0] pmem_addr;
  wire        pmem_valid;
  reg         pmem_ready      = 1'b0;
  reg  [31:0] pmem_dout       = 32'd0;
  reg         pmem_resp_valid = 1'b0;

  wire        gvr_arb_busy, gvr_gdc_own;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] gma_addr_o;
  wire [31:0] gma_din_o;
  wire  [3:0] gma_be_o;
  wire        gma_we_o, gma_en_o;
  wire [127:0] dbg_gfx_stats;
  wire dbg_walk_start, dbg_walk_cycle, dbg_egc_txn, dbg_egc_unit, dbg_grcg_store;
  wire dbg_gr_owned, dbg_eg_owned, dbg_pw_owned, dbg_access_page, dbg_scan_page_q;
  wire        cpu_line_word_valid;
  wire [31:0] cpu_line_word;
  wire        grcg_expand, grcg_expand_nx;
  wire [31:0] line_data;
  wire        line_sel;
  wire  [7:0] peg_packed_idx;
  wire        peg_line_sel;
  wire  [3:0] pmem_burst;
  /* verilator lint_on UNUSEDSIGNAL */

  // ==== DUT ====
  pc9821_gvram_cluster #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk               (clk),
      .rst_vis           (rst),
      .rst_share         (rst),
      .rst_arb           (rst),
      .rst_pscan         (rst),
      .rst_gscan         (rst),
      .rst_grcg          (rst),
      .rst_egc           (rst),
      .gvram_access_page (gvram_access_page),
      .gvram_timing_xe10 (gvram_timing_xe10),
      .gvram_gfx_scan_on (gvram_gfx_scan_on),
      .xe10_mode         (xe10_mode),
      .pegc_256          (pegc_256),
      .pegc_256e         (pegc_256e),
      .peg_base_hi       (peg_base_hi),
      .cpu_req           (cpu_req),
      .cpu_write         (cpu_write),
      .cpu_line_read     (cpu_line_read),
      .cpu_plane         (cpu_plane),
      .cpu_offset        (cpu_offset),
      .cpu_din           (cpu_din),
      .cpu_be            (cpu_be),
      .cpu_ready         (cpu_ready),
      .cpu_resp_valid    (cpu_resp_valid),
      .cpu_dout          (cpu_dout),
      .cpu_line_word_valid(cpu_line_word_valid),
      .cpu_line_word     (cpu_line_word),
      .dma_valid         (dma_valid),
      .dma_write         (dma_write),
      .dma_plane         (dma_plane),
      .dma_offset        (dma_offset),
      .dma_din           (dma_din),
      .dma_be            (dma_be),
      .dma_ready         (dma_ready),
      .dma_resp_valid    (dma_resp_valid),
      .vis_rdata         (vis_rdata),
      .gdc_mem_valid     (gdc_mem_valid),
      .gdc_mem_ready     (gdc_mem_ready),
      .gdc_mem_write     (gdc_mem_write),
      .gdc_mem_route_egc (gdc_mem_route_egc),
      .gdc_mem_route_grcg(gdc_mem_route_grcg),
      .gdc_mem_page      (gdc_mem_page),
      .gdc_mem_plane     (gdc_mem_plane),
      .gdc_mem_offset    (gdc_mem_offset),
      .gdc_mem_din       (gdc_mem_din),
      .gdc_mem_be        (gdc_mem_be),
      .gdc_mem_resp      (gdc_mem_resp),
      .gdc_mem_rdata     (gdc_mem_rdata),
      .grcg_we           (grcg_we),
      .grcg_addr         (grcg_addr),
      .grcg_din          (grcg_din),
      .grcg_expand       (grcg_expand),
      .grcg_expand_nx    (grcg_expand_nx),
      .egc_enable        (egc_enable),
      .egc_access        (egc_access),
      .egc_fgbg          (egc_fgbg),
      .egc_ope           (egc_ope),
      .egc_fg            (egc_fg),
      .egc_mask          (egc_mask),
      .egc_bg            (egc_bg),
      .egc_sft           (egc_sft),
      .egc_leng          (egc_leng),
      .egc_shift_we      (egc_shift_we),
      .scan_enable       (scan_enable),
      .scan_line_tick    (scan_line_tick),
      .scan_page         (scan_page),
      .scan_line_base    (scan_line_base),
      .scan_walk_page    (scan_walk_page),
      .gfx_odd_line      (gfx_odd_line),
      .gfx_line_double   (gfx_line_double),
      .line_rd_addr      (line_rd_addr),
      .line_rd_sel       (line_rd_sel),
      .scan_dot          (scan_dot),
      .scan_dot_ce       (scan_dot_ce),
      .scan_dot_act      (scan_dot_act),
      .line_data         (line_data),
      .line_sel          (line_sel),
      .line_ready        (line_ready),
      .peg_packed_idx    (peg_packed_idx),
      .peg_line_sel      (peg_line_sel),
      .peg_line_ready    (peg_line_ready),
      .pmem_addr         (pmem_addr),
      .pmem_valid        (pmem_valid),
      .pmem_burst        (pmem_burst),
      .pmem_ready        (pmem_ready),
      .pmem_dout         (pmem_dout),
      .pmem_resp_valid   (pmem_resp_valid),
      .gvr_arb_busy      (gvr_arb_busy),
      .gvr_gdc_own       (gvr_gdc_own),
      .gma_addr_o        (gma_addr_o),
      .gma_din_o         (gma_din_o),
      .gma_be_o          (gma_be_o),
      .gma_we_o          (gma_we_o),
      .gma_en_o          (gma_en_o),
      .dbg_gfx_stats     (dbg_gfx_stats),
      .dbg_walk_start    (dbg_walk_start),
      .dbg_walk_cycle    (dbg_walk_cycle),
      .dbg_egc_txn       (dbg_egc_txn),
      .dbg_egc_unit      (dbg_egc_unit),
      .dbg_grcg_store    (dbg_grcg_store),
      .dbg_gr_owned      (dbg_gr_owned),
      .dbg_eg_owned      (dbg_eg_owned),
      .dbg_pw_owned      (dbg_pw_owned),
      .dbg_access_page   (dbg_access_page),
      .dbg_scan_page_q   (dbg_scan_page_q)
  );

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_GVRAM_CLUSTER: watchdog timeout");
  end

  integer cyc = 0;
  integer errors = 0;

  task automatic check(input bit ok, input string msg);
    if (!ok) begin
      $display("FAIL gvram_cluster (cyc %0d): %0s", cyc, msg);
      errors = errors + 1;
    end
  endtask

  // Continuous invariant monitor on public outputs.
  always @(posedge clk) begin
    cyc <= cyc + 1;
    if (!rst) begin
      if (dma_ready && gdc_mem_ready)
        check(1'b0, "dma_ready and gdc_mem_ready asserted simultaneously");
      if (dma_resp_valid && gdc_mem_resp)
        check(1'b0, "dma_resp_valid and gdc_mem_resp asserted simultaneously");
      if (cpu_ready && (dma_ready || gdc_mem_ready))
        check(1'b0, "cpu_ready coincided with visitor ready");
      if (cpu_resp_valid && (dma_resp_valid || gdc_mem_resp))
        check(1'b0, "cpu_resp_valid coincided with visitor resp");
    end
  end

  task automatic cpu_do_read(
      input  [1:0]  plane,
      input  [14:0] off,
      input  [3:0]  be,
      output [31:0] rdata
  );
    integer g;
    reg got_rdy, got_rv;
    begin
      got_rdy = 1'b0;
      got_rv  = 1'b0;
      rdata   = 32'd0;
      @(negedge clk);
      cpu_req       = 1'b1;
      cpu_write     = 1'b0;
      cpu_line_read = 1'b0;
      cpu_plane     = plane;
      cpu_offset    = off;
      cpu_be        = be;
      for (g = 0; g < 200 && !got_rv; g = g + 1) begin
        @(posedge clk);
        if (cpu_ready && !got_rdy) begin
          got_rdy = 1'b1;
          @(negedge clk);
          cpu_req = 1'b0;
        end
        if (cpu_resp_valid) begin
          got_rv = 1'b1;
          rdata  = cpu_dout;
        end
      end
      if (!got_rdy || !got_rv)
        check(1'b0, $sformatf("cpu_do_read timeout plane=%0d off=%04x (rdy=%b rv=%b)",
                              plane, off, got_rdy, got_rv));
    end
  endtask

  task automatic cpu_do_write(
      input [1:0]  plane,
      input [14:0] off,
      input [31:0] data,
      input [3:0]  be
  );
    integer g;
    reg got_rdy;
    begin
      got_rdy = 1'b0;
      @(negedge clk);
      cpu_req       = 1'b1;
      cpu_write     = 1'b1;
      cpu_line_read = 1'b0;
      cpu_plane     = plane;
      cpu_offset    = off;
      cpu_din       = data;
      cpu_be        = be;
      for (g = 0; g < 200 && !got_rdy; g = g + 1) begin
        @(posedge clk);
        if (cpu_ready) begin
          got_rdy = 1'b1;
          @(negedge clk);
          cpu_req = 1'b0;
        end
      end
      if (!got_rdy)
        check(1'b0, $sformatf("cpu_do_write timeout plane=%0d off=%04x", plane, off));
    end
  endtask

  // ==== CHECKS ====
  integer g;
  integer dma_rdy_cyc, gdc_rdy_cyc, dma_rv_cyc, gdc_rv_cyc;
  reg [31:0] rd_a, rd_b, dma_got, gdc_got;
  reg        dma_done_f, gdc_done_f, cpu_done_f, pmem_seen;
  integer    turn;

  initial begin
    // 1. Reset check: all ready/resp/busy outputs clear on synchronous reset.
    rst = 1'b1;
    repeat (6) @(posedge clk);
    #1;
    check(!cpu_ready && !cpu_resp_valid && !dma_ready && !dma_resp_valid &&
          !gdc_mem_ready && !gdc_mem_resp && !gvr_arb_busy && !gvr_gdc_own &&
          !line_ready && !peg_line_ready,
          "reset clears ready/resp/busy/line_ready outputs");

    @(negedge clk);
    rst = 1'b0;
    // Wait for EGC 32-cycle internal post-reset scrub to complete cleanly.
    repeat (40) @(posedge clk);

    // Seed two target dwords via CPU so partial-lane visitor writes have known background.
    cpu_do_write(2'd0, 15'h0100, 32'h0000_0000, 4'hF);
    cpu_do_write(2'd1, 15'h0200, 32'h0000_0000, 4'hF);
    repeat (10) @(posedge clk);

    // 2. Colliding simultaneous DMA write + GDC write while unlocked:
    //    DMA MUST win priority (dma_rdy_cyc < gdc_rdy_cyc), then GDC completes with no drop.
    dma_rdy_cyc = -1;
    gdc_rdy_cyc = -1;
    @(negedge clk);
    dma_valid      = 1'b1;
    dma_write      = 1'b1;
    dma_plane      = 2'd0;
    dma_offset     = 15'h0100;
    dma_din        = 32'hA5A5_A5A5;
    dma_be         = 4'b0101;
    gdc_mem_valid  = 1'b1;
    gdc_mem_write  = 1'b1;
    gdc_mem_page   = 1'b0;
    gdc_mem_plane  = 2'd1;
    gdc_mem_offset = 15'h0200;
    gdc_mem_din    = 32'h3C7E_19F1;
    gdc_mem_be     = 4'b1111;

    for (g = 0; g < 300 && (dma_rdy_cyc < 0 || gdc_rdy_cyc < 0); g = g + 1) begin
      @(posedge clk);
      if (dma_ready && dma_rdy_cyc < 0) begin
        dma_rdy_cyc = cyc;
        @(negedge clk);
        dma_valid = 1'b0;
      end
      if (gdc_mem_ready && gdc_rdy_cyc < 0) begin
        gdc_rdy_cyc = cyc;
        @(negedge clk);
        gdc_mem_valid = 1'b0;
      end
    end
    check(dma_rdy_cyc >= 0 && gdc_rdy_cyc >= 0,
          $sformatf("colliding writes completed (dma=%0d gdc=%0d)", dma_rdy_cyc, gdc_rdy_cyc));
    check(dma_rdy_cyc < gdc_rdy_cyc,
          $sformatf("DMA priority when unlocked: dma_rdy=%0d must precede gdc_rdy=%0d",
                    dma_rdy_cyc, gdc_rdy_cyc));

    // Read back both locations via CPU to verify exact data written.
    repeat (12) @(posedge clk);
    cpu_do_read(2'd0, 15'h0100, 4'hF, rd_a);
    cpu_do_read(2'd1, 15'h0200, 4'hF, rd_b);
    check(rd_a === 32'h00A5_00A5,
          $sformatf("DMA plane0 readback=%08x exp=00A500A5", rd_a));
    check(rd_b === 32'h3C7E_19F1,
          $sformatf("GDC plane1 readback=%08x exp=3C7E19F1", rd_b));

    // 3. Colliding simultaneous DMA read + GDC read while unlocked:
    //    DMA wins first (ready + resp), then GDC acquires lock and reads exact data.
    dma_rdy_cyc = -1; gdc_rdy_cyc = -1;
    dma_rv_cyc  = -1; gdc_rv_cyc  = -1;
    dma_got     = 32'd0; gdc_got  = 32'd0;
    @(negedge clk);
    dma_valid      = 1'b1;
    dma_write      = 1'b0;
    dma_plane      = 2'd0;
    dma_offset     = 15'h0100;
    dma_be         = 4'b1111;
    gdc_mem_valid  = 1'b1;
    gdc_mem_write  = 1'b0;
    gdc_mem_page   = 1'b0;
    gdc_mem_plane  = 2'd1;
    gdc_mem_offset = 15'h0200;
    gdc_mem_be     = 4'b1111;

    for (g = 0; g < 400 && (dma_rv_cyc < 0 || gdc_rv_cyc < 0); g = g + 1) begin
      @(posedge clk);
      if (dma_ready && dma_rdy_cyc < 0) begin
        dma_rdy_cyc = cyc;
        @(negedge clk);
        dma_valid = 1'b0;
      end
      if (dma_resp_valid && dma_rv_cyc < 0) begin
        dma_rv_cyc = cyc;
        dma_got    = vis_rdata;
      end
      if (gdc_mem_ready && gdc_rdy_cyc < 0) begin
        gdc_rdy_cyc = cyc;
        @(negedge clk);
        gdc_mem_valid = 1'b0;
      end
      if (gdc_mem_resp && gdc_rv_cyc < 0) begin
        gdc_rv_cyc = cyc;
        gdc_got    = gdc_mem_rdata;
      end
    end
    check(dma_rv_cyc >= 0 && gdc_rv_cyc >= 0,
          $sformatf("colliding reads completed (dma_rv=%0d gdc_rv=%0d)", dma_rv_cyc, gdc_rv_cyc));
    check(dma_rv_cyc < gdc_rdy_cyc,
          $sformatf("GDC must wait until DMA vis_done (dma_rv=%0d < gdc_rdy=%0d)",
                    dma_rv_cyc, gdc_rdy_cyc));
    check(dma_got === 32'h00A5_00A5,
          $sformatf("colliding DMA read data=%08x exp=00A500A5", dma_got));
    check(gdc_got === 32'h3C7E_19F1,
          $sformatf("colliding GDC read data=%08x exp=3C7E19F1", gdc_got));

    // 4. Visitor lock persistence across ungranted GDC wait behind CPU priority + handoff to DMA:
    //    Launch CPU read + GDC read together (GDC locks vis_lock_q with vis_dma_q=0 while blocked
    //    behind CPU); on the next cycle assert DMA write; GDC MUST complete before DMA is accepted!
    cpu_done_f  = 1'b0;
    gdc_rv_cyc  = -1;
    dma_rdy_cyc = -1;
    gdc_got     = 32'd0;
    @(negedge clk);
    cpu_req        = 1'b1;
    cpu_write      = 1'b0;
    cpu_line_read  = 1'b0;
    cpu_plane      = 2'd0;
    cpu_offset     = 15'h0100;
    cpu_be         = 4'hF;
    gdc_mem_valid  = 1'b1;
    gdc_mem_write  = 1'b0;
    gdc_mem_page   = 1'b0;
    gdc_mem_plane  = 2'd1;
    gdc_mem_offset = 15'h0200;
    gdc_mem_be     = 4'hF;
    // Wait 1 clock edge so vis_lock_q locks on GDC while CPU holds u_gvr_share.
    @(posedge clk);
    if (cpu_ready) begin
      @(negedge clk); cpu_req = 1'b0;
    end
    @(negedge clk);
    dma_valid  = 1'b1;
    dma_write  = 1'b1;
    dma_plane  = 2'd2;
    dma_offset = 15'h0300;
    dma_din    = 32'hCAFE_BABE;
    dma_be     = 4'hF;

    for (g = 0; g < 400 && (!cpu_done_f || gdc_rv_cyc < 0 || dma_rdy_cyc < 0); g = g + 1) begin
      @(posedge clk);
      if (cpu_ready) begin
        @(negedge clk); cpu_req = 1'b0;
      end
      if (cpu_resp_valid) begin
        cpu_done_f = 1'b1;
        check(cpu_dout === 32'h00A5_00A5, "CPU read during GDC+DMA contention mismatch");
      end
      if (gdc_mem_ready) begin
        @(negedge clk); gdc_mem_valid = 1'b0;
      end
      if (gdc_mem_resp && gdc_rv_cyc < 0) begin
        gdc_rv_cyc = cyc;
        gdc_got    = gdc_mem_rdata;
      end
      if (dma_ready && dma_rdy_cyc < 0) begin
        dma_rdy_cyc = cyc;
        @(negedge clk); dma_valid = 1'b0;
      end
    end
    check(cpu_done_f && gdc_rv_cyc >= 0 && dma_rdy_cyc >= 0,
          "CPU + locked GDC + waiting DMA all completed");
    check(gdc_rv_cyc < dma_rdy_cyc,
          $sformatf("vis_lock_q held for GDC until vis_done (gdc_rv=%0d < dma_rdy=%0d)",
                    gdc_rv_cyc, dma_rdy_cyc));
    check(gdc_got === 32'h3C7E_19F1, "locked GDC readback mismatch");

    repeat (10) @(posedge clk);
    cpu_do_read(2'd2, 15'h0300, 4'hF, rd_a);
    check(rd_a === 32'hCAFE_BABE,
          $sformatf("handed-off DMA write plane2 readback=%08x exp=CAFEBABE", rd_a));

    // 5. Back-to-back alternating lock handoffs (GDC write -> DMA read -> GDC read -> DMA write).
    for (turn = 0; turn < 2; turn = turn + 1) begin
      // GDC writes plane 3, DMA simultaneously queued to read plane 2.
      dma_done_f = 1'b0; gdc_done_f = 1'b0;
      @(negedge clk);
      gdc_mem_valid  = 1'b1;
      gdc_mem_write  = 1'b1;
      gdc_mem_plane  = 2'd3;
      gdc_mem_offset = 15'h0400 + 15'(turn * 4);
      gdc_mem_din    = 32'h1357_9BDF ^ {32{turn[0]}};
      gdc_mem_be     = 4'hF;
      @(posedge clk);
      if (gdc_mem_ready) begin
        gdc_done_f = 1'b1;
        @(negedge clk); gdc_mem_valid = 1'b0;
      end
      @(negedge clk);
      dma_valid  = 1'b1;
      dma_write  = 1'b0;
      dma_plane  = 2'd2;
      dma_offset = 15'h0300;
      dma_be     = 4'hF;
      for (g = 0; g < 300 && (!gdc_done_f || !dma_done_f); g = g + 1) begin
        @(posedge clk);
        if (gdc_mem_ready) begin
          gdc_done_f = 1'b1;
          @(negedge clk); gdc_mem_valid = 1'b0;
        end
        if (dma_ready) begin
          @(negedge clk); dma_valid = 1'b0;
        end
        if (dma_resp_valid) begin
          dma_done_f = 1'b1;
          check(vis_rdata === 32'hCAFE_BABE, "back-to-back handoff DMA read mismatch");
        end
      end
      check(gdc_done_f && dma_done_f, $sformatf("turn %0d back-to-back handoff completed", turn));
      repeat (6) @(posedge clk);
      cpu_do_read(2'd3, 15'h0400 + 15'(turn * 4), 4'hF, rd_a);
      check(rd_a === (32'h1357_9BDF ^ {32{turn[0]}}),
            $sformatf("turn %0d GDC plane3 readback=%08x", turn, rd_a));
    end

    // 6. PEGC scanout pmem_addr packing/alignment check: {peg_base_hi, word_addr, 2'b00}.
    @(negedge clk);
    pegc_256       = 1'b1;
    pegc_256e      = 1'b0;
    peg_base_hi    = 8'h3A;
    scan_enable    = 1'b1;
    scan_page      = 1'b0;
    scan_line_base = 15'h0040;
    scan_line_tick = 1'b1;
    pmem_ready     = 1'b0;
    pmem_seen      = 1'b0;
    for (g = 0; g < 30 && !pmem_seen; g = g + 1) begin
      @(posedge clk); #1;
      if (g == 1) begin
        @(negedge clk); scan_line_tick = 1'b0;
      end
      if (pmem_valid) begin
        pmem_seen = 1'b1;
        check(pmem_addr[26:19] === 8'h3A && pmem_addr[1:0] === 2'b00,
              $sformatf("pmem_addr packing/alignment=%07x (hi=%02x lo2=%b)",
                        pmem_addr, pmem_addr[26:19], pmem_addr[1:0]));
      end
    end
    check(pmem_seen, "PEGC scanout emitted pmem_valid with aligned pmem_addr");
    @(negedge clk);
    scan_enable = 1'b0;
    pegc_256    = 1'b0;

    // 7. Mid-transaction reset while colliding DMA + GDC + CPU requests are in flight.
    @(negedge clk);
    cpu_req       = 1'b1; cpu_write = 1'b0; cpu_plane = 2'd0; cpu_offset = 15'h0100; cpu_be = 4'hF;
    dma_valid     = 1'b1; dma_write = 1'b0; dma_plane = 2'd1; dma_offset = 15'h0200; dma_be = 4'hF;
    gdc_mem_valid = 1'b1; gdc_mem_write = 1'b1; gdc_mem_plane = 2'd2; gdc_mem_offset = 15'h0300;
    gdc_mem_din   = 32'hDEAD_BEEF; gdc_mem_be = 4'hF;
    repeat (2) @(posedge clk);
    @(negedge clk);
    rst           = 1'b1;
    cpu_req       = 1'b0;
    dma_valid     = 1'b0;
    gdc_mem_valid = 1'b0;
    repeat (4) @(posedge clk);
    #1;
    check(!cpu_ready && !cpu_resp_valid && !dma_ready && !dma_resp_valid &&
          !gdc_mem_ready && !gdc_mem_resp && !gvr_arb_busy && !gvr_gdc_own,
          "mid-transaction reset cleared all cluster handshakes and visitor lock");
    @(negedge clk);
    rst = 1'b0;
    repeat (40) @(posedge clk);

    // Post-reset colliding DMA + GDC write/read recovers cleanly.
    dma_rdy_cyc = -1; gdc_rdy_cyc = -1;
    @(negedge clk);
    dma_valid     = 1'b1; dma_write = 1'b1; dma_plane = 2'd0; dma_offset = 15'h0500;
    dma_din       = 32'h4433_2211; dma_be = 4'hF;
    gdc_mem_valid = 1'b1; gdc_mem_write = 1'b1; gdc_mem_plane = 2'd1; gdc_mem_offset = 15'h0504;
    gdc_mem_din   = 32'h8877_6655; gdc_mem_be = 4'hF;
    for (g = 0; g < 300 && (dma_rdy_cyc < 0 || gdc_rdy_cyc < 0); g = g + 1) begin
      @(posedge clk);
      if (dma_ready && dma_rdy_cyc < 0) begin
        dma_rdy_cyc = cyc; @(negedge clk); dma_valid = 1'b0;
      end
      if (gdc_mem_ready && gdc_rdy_cyc < 0) begin
        gdc_rdy_cyc = cyc; @(negedge clk); gdc_mem_valid = 1'b0;
      end
    end
    check(dma_rdy_cyc >= 0 && gdc_rdy_cyc > dma_rdy_cyc,
          "post-reset colliding DMA+GDC writes preserve DMA priority");
    repeat (12) @(posedge clk);
    cpu_do_read(2'd0, 15'h0500, 4'hF, rd_a);
    cpu_do_read(2'd1, 15'h0504, 4'hF, rd_b);
    check(rd_a === 32'h4433_2211 && rd_b === 32'h8877_6655,
          $sformatf("post-reset readback rd_a=%08x rd_b=%08x", rd_a, rd_b));

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GVRAM_CLUSTER: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_GVRAM_CLUSTER: FAIL (%0d errors)", errors);
    end
  end
endmodule

`default_nettype wire
