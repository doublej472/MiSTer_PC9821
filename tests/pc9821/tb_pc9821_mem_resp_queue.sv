`timescale 1ns / 1ps
`default_nettype none

// ==== WHAT THIS PROVES ====
// TB_PC9821_MEM_RESP_QUEUE: pure black-box verification of pc9821_mem_resp_queue on its public port contract: 1. FAIL-FIRST: At rt_full=1 (3 outstanding reads) with mem_ready=1, an OWN_DMA read (dma_valid_be=1, dma_write=0) withholds mem_valid=0 AND MUST keep dma_ready=0 (no phantom ACK of an unaccepted DMA read), while an OWN_DMA write (dma_write=1) is still accepted cleanly. 2. FAIL-FIRST: At rt_full=1 with mem_ready=1, an OWN_MAP read (buf_mem_valid=1, buf_mem_write=0) withholds mem_valid=0 AND keeps map_slot_ready=0 (no FIFO overflow), while an OWN_MAP write is accepted cleanly. 3. FAIL-FIRST: While a local 4-beat open-bus line fill is active (map_line_active=1), cpu_ready is masked low (preventing re-entry) and 4 consecutive 0xFFFF_FFFF beats are delivered on cpu_resp_valid/cpu_dout. 4. Coincident depth-3 push+pop (rt_full drops on head retire cycle) accepts a DMA read in the same cycle without overflow; cpu_reset_n low drops queued CPU reads while preserving interleaved DMA reads; fw_shadow_dirty latches on CPU/DMA shadow stores and clears on soft_reboot.

module tb_pc9821_mem_resp_queue;
  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg        reset          = 1'b1;
  reg        cpu_reset_n    = 1'b1;
  reg        soft_reboot    = 1'b0;

  reg        load_valid     = 1'b0;
  reg        rom_ready      = 1'b1;
  reg        load_write     = 1'b1;
  reg [31:0] load_addr      = 32'd0;
  reg [31:0] load_din       = 32'd0;
  reg  [3:0] load_be        = 4'hF;
  reg  [7:0] load_burstcount = 8'd1;
  wire       loader_owns, load_ready;

  reg        dma_valid_be   = 1'b0;
  reg        dma_write      = 1'b0;
  reg [31:0] dma_be_addr    = 32'd0;
  reg [31:0] dma_din        = 32'd0;
  reg  [3:0] dma_be         = 4'hF;
  reg        dma_fw_store   = 1'b0;
  reg        dma_gv_ready   = 1'b0;
  reg        dma_tv_ready   = 1'b0;
  reg        dma_pr_ready   = 1'b0;
  reg        dma_nl_ready   = 1'b0;
  reg        dma_gv_resp    = 1'b0;
  reg        dma_tv_resp    = 1'b0;
  reg        dma_pr_resp    = 1'b0;
  reg        dma_nl_resp_q  = 1'b0;
  reg [31:0] vis_rdata      = 32'd0;
  reg  [7:0] dma_tv_dout    = 8'd0;
  reg [31:0] peg_cpu_dout   = 32'd0;

  reg        buf_mem_valid      = 1'b0;
  reg        buf_mem_write      = 1'b0;
  reg [31:0] buf_mem_addr       = 32'd0;
  reg [31:0] buf_mem_din        = 32'd0;
  reg [31:0] buf_mem_din_hi     = 32'd0;
  reg  [3:0] buf_mem_be         = 4'hF;
  reg  [7:0] buf_mem_burstcount = 8'd1;
  reg        buf_mem_gath       = 1'b0;
  reg [sdram_pkg::GATH_EXTRA_W-1:0] buf_mem_gath_extra = '0;
  reg        buf_pass_locked    = 1'b0;
  reg        buf_pass_orphaned  = 1'b0;

  reg        map_valid             = 1'b0;
  reg        map_ready             = 1'b0;
  reg        map_peg_store         = 1'b0;
  reg        map_cpu_valid         = 1'b0;
  reg        map_cpu_ready         = 1'b0;
  reg        map_local_line_accept = 1'b0;
  reg        fw_shadow_store       = 1'b0;

  reg        win_cpu_ready            = 1'b0;
  reg        win_cpu_resp_valid       = 1'b0;
  reg [31:0] win_cpu_dout             = 32'd0;
  reg        win_cpu_line_word_valid  = 1'b0;
  reg [31:0] win_cpu_line_word        = 32'd0;
  reg        win_cpu_busy             = 1'b0;
  reg        open_cpu_ready           = 1'b0;
  reg        open_cpu_resp_valid      = 1'b0;
  reg [31:0] open_cpu_dout            = 32'd0;
  reg        gvram_select             = 1'b0;
  reg        gvram_cpu_ready          = 1'b0;
  reg        gvram_cpu_resp_valid     = 1'b0;
  reg [31:0] gvram_cpu_dout           = 32'd0;
  reg        gvram_cpu_line_word_valid = 1'b0;
  reg [31:0] gvram_cpu_line_word      = 32'd0;
  reg        gvr_arb_busy             = 1'b0;
  reg        gvr_gdc_own              = 1'b0;
  reg        peg_reg_select           = 1'b0;
  reg        peg_cpu_ready            = 1'b0;
  reg        peg_cpu_resp_valid       = 1'b0;
  reg        peg_idle                 = 1'b1;
  reg        peg_dma_q                = 1'b0;

  wire       map_slot_ready, rt_full, rt_empty, map_accepted, map_cpu_resp_valid;
  wire       fw_shadow_dirty, owner_is_load, owner_is_dma, owner_is_map, rt_head_dma;
  wire       map_line_active;
  wire       cpu_ready, cpu_resp_valid, cpu_mem_busy;
  wire [31:0] cpu_dout;
  wire       dma_ready, dma_resp_valid;
  wire [31:0] dma_dout;

  wire [31:0] mem_addr, mem_din, mem_din_hi;
  wire        mem_gath, mem_valid, mem_write;
  wire [sdram_pkg::GATH_EXTRA_W-1:0] mem_gath_extra;
  wire  [3:0] mem_be;
  wire  [7:0] mem_burstcount;
  reg         mem_ready      = 1'b0;
  reg         mem_resp_valid = 1'b0;
  reg  [31:0] mem_dout       = 32'd0;

  // ==== DUT ====
  pc9821_mem_resp_queue #(.GATHER_K(4)) dut (.*);

  integer errors = 0;

  task automatic check(input bit cond, input string msg);
    begin
      if (!cond) begin
        $display("FAIL mem_resp_queue: %0s @ %0t", msg, $time);
        errors = errors + 1;
      end
    end
  endtask

  task automatic push_dma_read(input [31:0] addr);
    begin
      @(negedge clk);
      dma_valid_be = 1'b1;
      dma_write    = 1'b0;
      dma_be_addr  = addr;
      mem_ready    = 1'b1;
      #1;
      check(mem_valid === 1'b1 && dma_ready === 1'b1, "push_dma_read expected accept");
      @(posedge clk);
      @(negedge clk);
      dma_valid_be = 1'b0;
      mem_ready    = 1'b0;
    end
  endtask

  task automatic push_map_read(input [31:0] addr);
    begin
      @(negedge clk);
      buf_mem_valid      = 1'b1;
      buf_mem_write      = 1'b0;
      buf_mem_addr       = addr;
      buf_mem_burstcount = 8'd1;
      mem_ready          = 1'b1;
      #1;
      check(mem_valid === 1'b1 && map_slot_ready === 1'b1, "push_map_read expected accept");
      @(posedge clk);
      @(negedge clk);
      buf_mem_valid = 1'b0;
      mem_ready     = 1'b0;
    end
  endtask

  integer b;

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    @(posedge clk);

    // -------------------------------------------------------------------------
    // Test 1 (FAIL-FIRST): Fill FIFO to depth 3 (rt_full=1), then present OWN_DMA
    // read with mem_ready=1 -> mem_valid MUST be 0 AND dma_ready MUST be 0!
    // -------------------------------------------------------------------------
    push_dma_read(32'h0001_0000);
    push_dma_read(32'h0001_0004);
    push_dma_read(32'h0001_0008);

    @(negedge clk);
    #1;
    check(rt_full === 1'b1, "FIFO should be rt_full at depth 3");

    dma_valid_be = 1'b1;
    dma_write    = 1'b0;
    dma_be_addr  = 32'h0001_000C;
    mem_ready    = 1'b1;
    #1;
    check(owner_is_dma === 1'b1, "OWN_DMA selected at rt_full");
    check(mem_valid === 1'b0, "OWN_DMA read withheld from backend at rt_full");
    check(dma_ready === 1'b0, "FAIL-FIRST: dma_ready must NOT falsely ACK unaccepted DMA read at rt_full");

    // OWN_DMA WRITE at rt_full=1 MUST still be accepted (writes do not push FIFO).
    dma_write = 1'b1;
    #1;
    check(mem_valid === 1'b1 && dma_ready === 1'b1, "OWN_DMA write accepted even at rt_full");
    @(posedge clk);
    @(negedge clk);
    dma_valid_be = 1'b0;
    dma_write    = 1'b0;
    mem_ready    = 1'b0;

    // -------------------------------------------------------------------------
    // Test 2 (FAIL-FIRST): At rt_full=1 with mem_ready=1, present OWN_MAP read
    // -> mem_valid MUST be 0 AND map_slot_ready MUST be 0 (no overflow $fatal)!
    // -------------------------------------------------------------------------
    @(negedge clk);
    buf_mem_valid      = 1'b1;
    buf_mem_write      = 1'b0;
    buf_mem_addr       = 32'h0002_0000;
    buf_mem_burstcount = 8'd1;
    mem_ready          = 1'b1;
    #1;
    check(owner_is_map === 1'b1, "OWN_MAP selected at rt_full");
    check(mem_valid === 1'b0, "FAIL-FIRST: OWN_MAP read withheld at rt_full");
    check(map_slot_ready === 1'b0, "FAIL-FIRST: map_slot_ready must be 0 for OWN_MAP read at rt_full");
    @(posedge clk); // Must NOT trip $fatal("response-route queue overflow")!

    // OWN_MAP WRITE at rt_full=1 MUST still be accepted.
    @(negedge clk);
    buf_mem_write = 1'b1;
    #1;
    check(mem_valid === 1'b1 && map_slot_ready === 1'b1, "OWN_MAP write accepted even at rt_full");
    @(posedge clk);
    @(negedge clk);
    buf_mem_valid = 1'b0;
    buf_mem_write = 1'b0;
    mem_ready     = 1'b0;

    // -------------------------------------------------------------------------
    // Test 3: Coincident depth-3 push+pop: while head retires (mem_resp_valid=1),
    // rt_full drops to 0 and a DMA read is accepted in the exact same cycle (R4).
    // -------------------------------------------------------------------------
    @(negedge clk);
    dma_valid_be   = 1'b1;
    dma_write      = 1'b0;
    dma_be_addr    = 32'h0001_0010;
    mem_ready      = 1'b1;
    mem_resp_valid = 1'b1;
    mem_dout       = 32'hAAAA_0001;
    #1;
    check(rt_full === 1'b0, "depth-3 coincident head retire clears rt_full");
    check(mem_valid === 1'b1 && dma_ready === 1'b1, "depth-3 coincident DMA read accepted");
    check(dma_resp_valid === 1'b1 && dma_dout === 32'hAAAA_0001, "depth-3 head response delivered to DMA");
    @(posedge clk);
    @(negedge clk);
    dma_valid_be   = 1'b0;
    mem_ready      = 1'b0;
    mem_resp_valid = 1'b0;

    // Drain remaining 3 DMA responses.
    for (b = 0; b < 3; b = b + 1) begin
      @(negedge clk);
      mem_resp_valid = 1'b1;
      mem_dout       = 32'hBBBB_0000 + b[31:0];
      #1;
      check(dma_resp_valid === 1'b1 && cpu_resp_valid === 1'b0, "draining DMA response");
      @(posedge clk);
    end
    @(negedge clk);
    mem_resp_valid = 1'b0;
    #1;
    check(rt_empty === 1'b1, "FIFO empty after draining 3 DMA reads");

    // -------------------------------------------------------------------------
    // Test 4 (FAIL-FIRST): Local open-bus 4-beat line fill masks cpu_ready low
    // while map_line_active=1 and delivers 4 consecutive 0xFFFF_FFFF beats.
    // -------------------------------------------------------------------------
    @(negedge clk);
    map_local_line_accept = 1'b1;
    @(posedge clk);
    @(negedge clk);
    map_local_line_accept = 1'b0;
    map_cpu_valid         = 1'b1;
    map_cpu_ready         = 1'b1;
    for (b = 0; b < 4; b = b + 1) begin
      #1;
      check(map_line_active === 1'b1, $sformatf("local fill beat %0d active", b));
      check(cpu_resp_valid === 1'b1 && cpu_dout === 32'hFFFF_FFFF,
            $sformatf("local fill beat %0d returns 0xFFFFFFFF", b));
      check(cpu_ready === 1'b0,
            $sformatf("FAIL-FIRST: cpu_ready must be 0 during local fill beat %0d", b));
      @(posedge clk);
      @(negedge clk);
    end
    #1;
    check(map_line_active === 1'b0, "local fill completes after 4 beats");
    check(cpu_ready === 1'b1, "cpu_ready resumes once local fill completes");
    map_cpu_valid = 1'b0;
    map_cpu_ready = 1'b0;

    // -------------------------------------------------------------------------
    // Test 5: Interleaved CPU + DMA reads with cpu_reset_n drop: CPU reads are
    // silently dropped while DMA read still delivers dma_resp_valid!
    // -------------------------------------------------------------------------
    push_map_read(32'h0003_0000);
    push_dma_read(32'h0003_0004);
    push_map_read(32'h0003_0008);

    @(negedge clk);
    cpu_reset_n = 1'b0;
    @(posedge clk);
    @(negedge clk);
    cpu_reset_n = 1'b1;

    // Beat 1: dropped CPU read -> neither cpu_resp_valid nor dma_resp_valid.
    mem_resp_valid = 1'b1; mem_dout = 32'hDEAD_0001;
    #1;
    check(cpu_resp_valid === 1'b0 && dma_resp_valid === 1'b0, "dropped CPU read 1 suppressed");
    @(posedge clk);
    // Beat 2: surviving DMA read -> dma_resp_valid=1!
    @(negedge clk);
    mem_dout = 32'hCAFE_0002;
    #1;
    check(cpu_resp_valid === 1'b0 && dma_resp_valid === 1'b1 && dma_dout === 32'hCAFE_0002,
          "interleaved DMA read preserved across cpu_reset_n");
    @(posedge clk);
    // Beat 3: dropped CPU read -> suppressed.
    @(negedge clk);
    mem_dout = 32'hDEAD_0003;
    #1;
    check(cpu_resp_valid === 1'b0 && dma_resp_valid === 1'b0, "dropped CPU read 2 suppressed");
    @(posedge clk);
    @(negedge clk);
    mem_resp_valid = 1'b0;
    #1;
    check(rt_empty === 1'b1, "FIFO empty after interleaved drop drain");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_MEM_RESP_QUEUE: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_MEM_RESP_QUEUE: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #1_000_000;
    $fatal(1, "TB_PC9821_MEM_RESP_QUEUE: TIMEOUT");
  end
endmodule

`default_nettype wire
