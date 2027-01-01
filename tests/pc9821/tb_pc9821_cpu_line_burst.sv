`timescale 1ns/1ps
`include "sdram_sync_bench.svh"

// ==== WHAT THIS PROVES ====
// What the CPU's cache-line fill ACTUALLY issues: the real z486 L1 data cache (src/z486/l1_cache.sv), through the real SDRAM bridge (the controller on clk_sys) and the real src/memory/sdram.v controller against the chip model, fills its 16-byte line as ONE 4-dword BURST -- a single request carrying burst_cnt=4, accepted as ONE SDRAM transaction (one BankActivate, one auto-precharged row), returning all four dwords correctly -- where the same 16 bytes read as four single-word requests is FOUR accepted transactions. The fill is therefore already the authentic 486 burst and already the minimum number of SDRAM slots, so the earlier 'already batched, nothing left' is pinned here rather than asserted, and the premise -- that the fill might be several shorter requests -- is refuted by measurement.

`default_nettype none

module tb_pc9821_cpu_line_burst;
  localparam integer SYS_NS   = 20;
  localparam integer CAS      = 2;
  localparam integer SETTLE   = 40;

  // ==== DUT ====
  reg clk_sys = 0;
  always #(SYS_NS/2) clk_sys = ~clk_sys;

  reg reset  = 1;
  reg resetn = 0;

  integer cyc = 0;
  always @(posedge clk_sys) cyc <= cyc + 1;

  reg        tb_drive = 1'b0;
  reg        tb_valid = 1'b0, tb_write = 1'b0;
  reg [26:0] tb_addr = 27'd0;
  reg [31:0] tb_din = 32'd0;
  reg  [3:0] tb_be = 4'hF;
  reg  [3:0] tb_burst = 4'd1;

  reg  [31:0] cpu_addr = 32'd0, cpu_din = 32'd0;
  reg   [3:0] cpu_be = 4'hF;
  reg         cpu_valid = 1'b0, cpu_write = 1'b0;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid, stores_drained;

  wire [31:0] cache_addr, cache_din;
  wire  [3:0] cache_be;
  wire  [7:0] cache_burst;
  wire        cache_valid, cache_write;

  wire [31:0] p0_addr, p0_din;
  wire  [3:0] p0_be;
  wire  [7:0] p0_burst;
  wire        p0_valid, p0_write;
  wire        p0_ready;
  wire [31:0] p0_dout;
  wire        p0_resp_valid;
  wire        busy;

  assign p0_valid = tb_drive ? tb_valid : cache_valid;
  assign p0_write = tb_drive ? tb_write : cache_write;
  assign p0_addr  = tb_drive ? {5'd0, tb_addr} : cache_addr;
  assign p0_din   = tb_drive ? tb_din : cache_din;
  assign p0_be    = tb_drive ? tb_be : cache_be;
  assign p0_burst = tb_drive ? {4'd0, tb_burst} : cache_burst;

  l1_cache #(.SET_BITS(3)) cache (
      .clk(clk_sys), .reset(reset),
      .cpu_addr(cpu_addr), .cpu_preread_offset(cpu_addr[11:0]),
      .cpu_preread_priority(cpu_valid), .cpu_din(cpu_din), .cpu_dout(cpu_dout),
      .cpu_be(cpu_be), .cpu_valid(cpu_valid), .cpu_write(cpu_write),
      .cpu_uncacheable(1'b0), .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid),
      .stores_drained(stores_drained),
      .vipt_probe_offset(12'd0), .vipt_probe_valid(1'b0), .vipt_probe_ready(),
      .vipt_probe_accepted(), .vipt_probe_direct_accepted(),
      .vipt_resolve_phys_addr(32'd0), .vipt_resolve_valid(1'b0),
      .vipt_resolve_data(), .vipt_resolve_hit(),
      .mem_addr(cache_addr), .mem_din(cache_din), .mem_dout(p0_dout),
      .mem_line_dout(128'd0), .mem_be(cache_be), .mem_burstcount(cache_burst),
      .mem_busy(busy), .mem_valid(cache_valid), .mem_write(cache_write),
      .mem_ready(p0_ready), .mem_resp_valid(p0_resp_valid),
      .mem_line_resp_valid(1'b0),
      .snoop_addr(32'd0), .snoop_valid(1'b0), .cache_enable(1'b1)
  );

  reg  [1:0] sdram_size = 2'd2;
  wire [15:0] DQ;
  wire [12:0] SDRAM_A;
  wire [1:0]  SDRAM_BA, SDRAM_DQM;
  wire        nWE, nRAS, nCAS, nCS, CKE;

  sdram_backend #(.SYS_CLOCK_HZ(`TB_SDRAM_FREQ), .FAST_GRADE(1'b0)) backend (
      .clk(clk_sys), .reset(~resetn), .warm_reset(1'b0),
      .refresh_allowed(1'b1), .busy(busy), .sdram_size(sdram_size),
      .mem0_valid(p0_valid), .mem0_ready(p0_ready), .mem0_write(p0_write), .mem0_addr(p0_addr[26:0]),
      .mem0_din(p0_din), .mem0_din_hi(32'd0), .mem0_gath(1'b0), .mem0_gath_extra(441'd0),
      .mem0_dout(p0_dout), .mem0_resp_valid(p0_resp_valid),
      .mem0_be(p0_be), .mem0_burst(p0_burst[3:0]),
      .mem1_valid(1'b0), .mem1_ready(), .mem1_addr(27'd0),
      .mem1_dout(), .mem1_resp_valid(), .mem1_burst(4'd1),
      .mem2_valid(1'b0), .mem2_ready(), .mem2_write(1'b0), .mem2_addr(27'd0), .mem2_din(32'd0),
      .mem2_dout(), .mem2_resp_valid(), .mem2_be(4'hF),
      .mem3_valid(1'b0), .mem3_ready(), .mem3_addr(27'd0),
      .mem3_dout(), .mem3_resp_valid(), .mem3_burst(4'd1),
      .sdram_dq(DQ), .sdram_a(SDRAM_A), .sdram_ba(SDRAM_BA), .sdram_dqm(SDRAM_DQM),
      .sdram_nwe(nWE), .sdram_nras(nRAS), .sdram_ncas(nCAS), .sdram_ncs(nCS),
      .sdram_cke(CKE)
  );

  sdram_chip_model #(.CAS(CAS), .T_RP(`TB_CHIP_TRP), .T_WR(`TB_CHIP_TWR)) chip (
      .clk(clk_sys), .DQ(DQ), .A(SDRAM_A), .BA(SDRAM_BA),
      .nRAS(nRAS), .nCAS(nCAS), .nWE(nWE), .nCS(nCS)
  );

  integer accepts = 0, beats = 0;
  integer acts = 0, rds_ap = 0, pres = 0;
  reg [7:0] last_burst = 8'd0;
  reg       clr = 1'b0;
  wire cmd_act = !nCS && !nRAS &&  nCAS &&  nWE;
  wire cmd_rd  = !nCS &&  nRAS && !nCAS &&  nWE;
  wire cmd_pre = !nCS && !nRAS &&  nCAS && !nWE;
  always @(posedge clk_sys) begin
    if (clr) begin
      accepts <= 0;
      beats   <= 0;
      acts    <= 0;
      rds_ap  <= 0;
      pres    <= 0;
    end else begin
      if (cmd_act) acts <= acts + 1;
      if (cmd_rd && SDRAM_A[10]) rds_ap <= rds_ap + 1;
      if (cmd_pre) pres <= pres + 1;
      if (p0_ready) begin
        accepts <= accepts + 1;
        last_burst <= p0_burst;
      end
      if (p0_resp_valid) beats <= beats + 1;
    end
  end

  // ==== CHECKS ====
  integer errors = 0;
  task automatic fail(input [1023:0] what);
    begin
      errors = errors + 1;
      $display("FAIL cpu_line_burst: %0s (cycle %0d)", what, cyc);
    end
  endtask

  task automatic zero_counts;
    begin
      @(negedge clk_sys);
      clr = 1'b1;
      @(negedge clk_sys);
      clr = 1'b0;
      @(negedge clk_sys);
    end
  endtask

  task automatic wait_init;
    integer g;
    begin
      g = 0;
      while (busy && g < 40000) begin @(posedge clk_sys); g = g + 1; end
    end
  endtask

  task automatic tb_write_word(input [26:0] a, input [31:0] d);
    begin
      @(negedge clk_sys);
      tb_drive = 1'b1; tb_valid = 1'b1; tb_write = 1'b1;
      tb_addr = a; tb_din = d; tb_be = 4'hF; tb_burst = 4'd1;
      @(posedge clk_sys);
      while (!p0_ready) @(posedge clk_sys);
      @(negedge clk_sys);
      tb_valid = 1'b0; tb_write = 1'b0;
      repeat (SETTLE) @(posedge clk_sys);
    end
  endtask

  task automatic tb_read_word(input [26:0] a, output [31:0] d);
    begin
      @(negedge clk_sys);
      tb_drive = 1'b1; tb_valid = 1'b1; tb_write = 1'b0;
      tb_addr = a; tb_be = 4'hF; tb_burst = 4'd1;
      @(posedge clk_sys);
      while (!p0_ready) @(posedge clk_sys);
      @(negedge clk_sys);
      tb_valid = 1'b0;
      while (!p0_resp_valid) @(posedge clk_sys);
      d = p0_dout;
      repeat (SETTLE) @(posedge clk_sys);
    end
  endtask

  task automatic cache_read(input [31:0] addr, input [31:0] expected);
    begin
      do @(negedge clk_sys); while (!cpu_ready);
      cpu_addr = addr; cpu_be = 4'hF; cpu_din = 32'd0;
      cpu_write = 1'b0; cpu_valid = 1'b1;
      @(negedge clk_sys);
      cpu_valid = 1'b0;
      if (!cpu_resp_valid) do @(negedge clk_sys); while (!cpu_resp_valid);
      if (cpu_dout !== expected) begin
        fail("a CPU line-fill read returned the wrong dword");
        $display("     addr=%08x got %08x want %08x", addr, cpu_dout, expected);
      end
    end
  endtask

  initial begin
    integer ref_accepts, fill_accepts, fill2_accepts;
    integer b1, fill_acts, fill_rds_ap, fill_pres;
    reg [31:0] got;

    repeat (4) @(posedge clk_sys);
    reset  = 1'b0;
    resetn = 1'b1;
    repeat (60) @(posedge clk_sys);
    repeat (30000) @(posedge clk_sys);
    wait_init;

    tb_write_word(27'h000_0040, 32'h4433_2211);
    tb_write_word(27'h000_0044, 32'h8877_6655);
    tb_write_word(27'h000_0048, 32'hCCBB_AA99);
    tb_write_word(27'h000_004C, 32'h00FF_EEDD);

    zero_counts;
    tb_read_word(27'h000_0040, got);
    if (got !== 32'h4433_2211) fail("reference read of 0x40 was wrong");
    tb_read_word(27'h000_0044, got);
    if (got !== 32'h8877_6655) fail("reference read of 0x44 was wrong");
    tb_read_word(27'h000_0048, got);
    if (got !== 32'hCCBB_AA99) fail("reference read of 0x48 was wrong");
    tb_read_word(27'h000_004C, got);
    if (got !== 32'h00FF_EEDD) fail("reference read of 0x4C was wrong");
    repeat (8) @(posedge clk_sys);
    ref_accepts = accepts;

    tb_drive = 1'b0;
    repeat (SETTLE) @(posedge clk_sys);
    zero_counts;
    cache_read(32'h0000_0040, 32'h4433_2211);
    cache_read(32'h0000_0044, 32'h8877_6655);
    cache_read(32'h0000_0048, 32'hCCBB_AA99);
    cache_read(32'h0000_004C, 32'h00FF_EEDD);
    repeat (8) @(posedge clk_sys);
    fill_accepts = accepts;
    b1 = beats;
    fill_acts = acts;
    fill_rds_ap = rds_ap;
    fill_pres = pres;

    tb_drive = 1'b1;
    repeat (SETTLE) @(posedge clk_sys);
    tb_write_word(27'h000_0080, 32'h1122_3344);
    tb_write_word(27'h000_0084, 32'h5566_7788);
    tb_write_word(27'h000_0088, 32'h99AA_BBCC);
    tb_write_word(27'h000_008C, 32'hDDEE_FF00);
    tb_drive = 1'b0;
    repeat (SETTLE) @(posedge clk_sys);
    zero_counts;
    cache_read(32'h0000_008C, 32'hDDEE_FF00);
    repeat (8) @(posedge clk_sys);
    fill2_accepts = accepts;

    // ==== VERDICT ====
    $display("NOTE cpu_line_burst: reference 4 single-word reads = %0d port-0 accepts; the SAME 16 bytes as ONE L1 line fill = %0d accept (burst_cnt=%0d), %0d response beats",
             ref_accepts, fill_accepts, last_burst, b1);
    $display("NOTE cpu_line_burst: the second line's fill (miss at the LAST dword) = %0d accept", fill2_accepts);

    if (ref_accepts != 4)
      fail("four single-word reads did not issue exactly four accepts (the reference is wrong)");
    if (fill_accepts != 1)
      fail("the L1 line fill did not issue exactly ONE SDRAM transaction");
    if (last_burst != 8'd4)
      fail("the L1 line fill's request did not carry burst_cnt = 4");
    if (b1 != 4)
      fail("the L1 line fill did not return exactly four response beats");
    if (fill2_accepts != 1)
      fail("a second line's fill was not exactly one transaction");
    $display("NOTE cpu_line_burst: the line fill issued %0d ACT, %0d READ with auto-precharge, %0d PRECHARGE on the chip pins",
             fill_acts, fill_rds_ap, fill_pres);
    if (fill_acts != 1)
      fail("the L1 line fill did not open exactly ONE row (BankActivate count on the chip pins)");
    if (fill_rds_ap != 1 || fill_pres != 0)
      fail("the L1 line fill's row was not closed by exactly one auto-precharged READ (and no PRECHARGE)");

    if (errors == 0) begin
      $display("TB_PC9821_CPU_LINE_BURST: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_CPU_LINE_BURST: FAIL (%0d errors)", errors);
      $fatal(1, "TB_PC9821_CPU_LINE_BURST: FAIL");
    end
  end

  initial begin
    repeat (400000) @(posedge clk_sys);
    $fatal(1, "TB_PC9821_CPU_LINE_BURST: FAIL (the bench did not finish)");
  end
endmodule
