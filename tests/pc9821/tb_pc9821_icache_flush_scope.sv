`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ICACHE_FLUSH_SCOPE:
// The I$ half of the cache-flush migration is what the rewritten leaf still owns: its NATIVE whole-L1 flush clears EVERY line whatever the tag - a line whose tag matches nothing in the swept range, the 0xFFFF8000 fw_high alias of the banked ROM window, and one line in each of the 32 sets plus all four ways of the last set, every one confirmed resident before the flush and refilling after it - because the rewritten l1_icache's EXTERNAL invalidate is TAG-MATCHED ONLY (its own comment: there is no set-wide external invalidate) and the PC-98 platform stopped sweeping when it moved to this native port; the D$->I$ STORE PATCH path stays TAG-MATCHED - a same-set neighbour keeps its line - and the patched line's refill carries the patched bytes out of the leaf's own patch queue; and the lookup-vs-patch one-cycle race (src/z486/docs/coherency-audit.md C9) cannot answer a stale hit: swept over a lead of 0-4 cycles between the patch and the fetch, every response - hit or refill - must carry the patched word 0 (the backend never sees the patch, so a refill that missed the patch-queue merge is as stale as a stale hit). The fetch-on-the-commit-edge alignment the retired leg pinned is not one of the swept leads. Refills are measured at the backend's accept count, not read out of the FSM. Proven by mutants of the leaf (in the mutation plan): a walk that ends one set early fails (e), and a refill that skips the patch-queue merge fails (b) and (c).

`default_nettype none

module tb_pc9821_icache_flush_scope;

  localparam integer SET_BITS = 5;

  reg clk = 1'b0, reset = 1'b1;
  always #5 clk = ~clk;

  // ==== DUT ====
  reg  [31:0] i_cpu_addr = 32'd0;
  reg         i_cpu_valid = 1'b0;
  wire [127:0] i_cpu_line;
  wire        i_cpu_ready, i_cpu_resp_valid;
  wire [31:0] i_mem_addr, i_mem_dout;
  wire  [3:0] i_mem_be;
  wire  [7:0] i_mem_burst;
  wire        i_mem_valid, i_mem_ready, i_mem_resp_valid, i_mem_line_resp_valid;
  wire        i_mem_busy;

  reg  [31:0] patch_addr = 32'd0;
  reg  [31:0] patch_data = 32'd0;
  reg   [3:0] patch_be   = 4'h0;
  reg         patch_valid = 1'b0;
  reg  [31:0] inv_addr = 32'd0;
  reg         inv_valid = 1'b0;
  reg         flush_start = 1'b0;
  wire        flush_busy, flush_done;

  l1_icache #(.SET_BITS(SET_BITS)) icache (
    .clk(clk), .reset(reset),
    .cpu_addr(i_cpu_addr), .cpu_line(i_cpu_line), .cpu_valid(i_cpu_valid),
    .cpu_ready(i_cpu_ready), .cpu_resp_valid(i_cpu_resp_valid),
    .cpu_no_alloc(1'b0),
    .mem_addr(i_mem_addr), .mem_dout(i_mem_dout), .mem_line_dout(128'd0),
    .mem_be(i_mem_be), .mem_burstcount(i_mem_burst), .mem_busy(i_mem_busy),
    .mem_valid(i_mem_valid), .mem_ready(i_mem_ready),
    .mem_resp_valid(i_mem_resp_valid), .mem_line_resp_valid(i_mem_line_resp_valid),
    .patch_addr(patch_addr), .patch_data(patch_data), .patch_be(patch_be),
    .patch_valid(patch_valid),
    .invalidate_addr(inv_addr), .invalidate_valid(inv_valid),
    .flush_req(flush_start), .flush_busy(flush_busy), .flush_done(flush_done),
    .cache_enable(1'b1)
  );

  wire [31:0] mem_accepts, mem_beats;
  sdram_backend_model #(
    .ACCEPT_TO_RESP(0), .WRITE_BUSY(0), .LINE_RESP(0), .WORDS_LOG2(16)
  ) i_mem (
    .clk(clk), .reset(reset),
    .valid(i_mem_valid), .ready(i_mem_ready), .write(1'b0),
    .addr(i_mem_addr), .din(32'd0), .din_hi(32'd0), .be(i_mem_be),
    .burstcount(i_mem_burst),
    .dout(i_mem_dout), .resp_valid(i_mem_resp_valid),
    .line_dout(), .line_resp_valid(i_mem_line_resp_valid),
    .busy(i_mem_busy), .accepts(mem_accepts), .beats(mem_beats)
  );

  integer errors = 0;
  integer checks = 0;
  integer coff;
  reg [31:0] acc_mark;

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_ICACHE_FLUSH_SCOPE: FAIL (watchdog, the run did not finish)");
  end

  task automatic settle(input integer n);
    integer k;
    begin
      for (k = 0; k < n; k = k + 1) @(negedge clk);
    end
  endtask

  task automatic fetch(input [31:0] a, output refilled, output [127:0] line);
    integer g;
    begin
      g = 0;
      while (!i_cpu_ready && g < 500) begin @(negedge clk); g = g + 1; end
      if (!i_cpu_ready) $fatal(1, "the I$ never became ready for %08x", a);
      acc_mark = mem_accepts;
      i_cpu_addr = a; i_cpu_valid = 1'b1;
      @(negedge clk);
      i_cpu_valid = 1'b0;
      g = 0;
      while (!i_cpu_resp_valid && g < 2000) begin @(negedge clk); g = g + 1; end
      if (!i_cpu_resp_valid) $fatal(1, "an I$ fetch of %08x never produced a response", a);
      line = i_cpu_line;
      refilled = (mem_accepts != acc_mark);
      settle(3);
    end
  endtask

  task automatic expect_miss(input [31:0] a, input [8*140-1:0] tag);
    reg refilled;
    reg [127:0] line;
    begin
      fetch(a, refilled, line);
      checks = checks + 1;
      if (!refilled) begin
        $display("FAIL %0s: %08x HIT after it must have been invalidated", tag, a);
        errors = errors + 1;
      end
    end
  endtask

  task automatic expect_hit(input [31:0] a, input [8*140-1:0] tag);
    reg refilled;
    reg [127:0] line;
    begin
      fetch(a, refilled, line);
      checks = checks + 1;
      if (refilled) begin
        $display("FAIL %0s: %08x refilled but must still HIT", tag, a);
        errors = errors + 1;
      end
    end
  endtask

  task automatic flush_all();
    integer g;
    begin
      @(negedge clk);
      flush_start = 1'b1;
      @(negedge clk);
      flush_start = 1'b0;
      g = 0;
      while (!flush_done && g < 200000) begin @(posedge clk); g = g + 1; end
      if (!flush_done) $fatal(1, "the I$ native flush never finished");
      settle(4);
    end
  endtask

  task automatic store_patch(input [31:0] a, input [31:0] data);
    begin
      patch_addr = a; patch_data = data; patch_be = 4'hF; patch_valid = 1'b1;
      @(negedge clk);
      patch_valid = 1'b0; patch_be = 4'h0;
      settle(3);
    end
  endtask

  reg        refilled;
  reg [127:0] line;
  integer    es;

  // ==== CHECKS ====
  initial begin
    settle(4);
    reset = 1'b0;
    settle(20);

    $display("NOTE icache_flush_scope: --- (a) the 0xA0 whole-cache pass ---");
    fetch(32'h0002_0000, refilled, line);              // warm 0x20000 (miss -> fill)
    expect_hit(32'h0002_0000, "(a) warm line hits");
    flush_all();
    expect_miss(32'h0002_0000, "(a) 0x20000 cleared by the native flush");
    fetch(32'h0000_1000, refilled, line);
    flush_all();
    expect_miss(32'h0000_1000, "(a) 0x1000 (in range) cleared");

    $display("NOTE icache_flush_scope: --- (b) the store patch stays tag-matched ---");
    fetch(32'h0003_0000, refilled, line);
    fetch(32'h0005_0000, refilled, line);
    expect_hit(32'h0005_0000, "(b) neighbour warms");
    store_patch(32'h0003_0004, 32'hA5A5_5A5A);
    expect_hit(32'h0005_0000, "(b) neighbour survives the patch");
    fetch(32'h0003_0000, refilled, line);
    checks = checks + 1;
    if (!refilled) begin
      $display("FAIL (b): the patched line 0x30000 still HIT");
      errors = errors + 1;
    end
    checks = checks + 1;
    if (line[32 +: 32] !== 32'hA5A5_5A5A) begin
      $display("FAIL (b): refetched word 1 is %08x, want a5a55a5a", line[32 +: 32]);
      errors = errors + 1;
    end

    $display("NOTE icache_flush_scope: --- (c) the lookup-vs-patch race, swept over its lead ---");
    for (coff = 0; coff <= 4; coff = coff + 1) begin : lead_sweep
      fetch(32'h0006_0010, refilled, line);
      expect_hit(32'h0006_0010, "(c) 0x60010 warms");
      while (!i_cpu_ready) @(negedge clk);
      settle(2);
      @(negedge clk);
      patch_addr = 32'h0006_0010; patch_data = 32'h5A5A_A5A5;
      patch_be = 4'hF; patch_valid = 1'b1;
      @(negedge clk);
      patch_valid = 1'b0; patch_be = 4'h0;
      repeat (coff) @(negedge clk);
      acc_mark = mem_accepts;
      i_cpu_addr = 32'h0006_0010; i_cpu_valid = 1'b1;
      @(negedge clk);
      i_cpu_valid = 1'b0;
      begin : race_wait
        integer g;
        g = 0;
        while (!i_cpu_resp_valid && g < 2000) begin @(negedge clk); g = g + 1; end
        if (!i_cpu_resp_valid)
          $fatal(1, "the raced fetch of 0x60010 never responded (lead %0d)", coff);
      end
      checks = checks + 1;
      if (i_cpu_line[0 +: 32] !== 32'h5A5A_A5A5) begin
        $display("FAIL (c) lead %0d: stale word 0 = %08x (%0s), want 5a5aa5a5",
                 coff, i_cpu_line[0 +: 32], (mem_accepts == acc_mark) ? "hit" : "refill");
        errors = errors + 1;
      end
      settle(4);
    end

    $display("NOTE icache_flush_scope: --- (d) the fw_high alias after a bank flip ---");
    fetch(32'hFFFF_8020, refilled, line);
    expect_hit(32'hFFFF_8020, "(d) 0xFFFF8020 warms");
    flush_all();
    expect_miss(32'hFFFF_8020, "(d) 0xFFFF8020 cleared with the bank window");

    $display("NOTE icache_flush_scope: --- (e) the native flush over every set and way ---");
    for (es = 0; es < 32; es = es + 1) fetch(32'h0004_0000 + es * 16, refilled, line);
    for (es = 1; es < 4; es = es + 1)  fetch(32'h0004_01F0 + es * 32'h200, refilled, line);
    for (es = 0; es < 32; es = es + 1) expect_hit(32'h0004_0000 + es * 16, "(e) set line warms");
    for (es = 1; es < 4; es = es + 1)  expect_hit(32'h0004_01F0 + es * 32'h200, "(e) last-set way warms");
    flush_all();
    for (es = 0; es < 32; es = es + 1) expect_miss(32'h0004_0000 + es * 16, "(e) set line cleared by the native flush");
    for (es = 1; es < 4; es = es + 1)  expect_miss(32'h0004_01F0 + es * 32'h200, "(e) last-set way cleared by the native flush");

    $display("TB_PC9821_ICACHE_FLUSH_SCOPE: %0d scope check(s), %0d mismatch(es)",
             checks, errors);
    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ICACHE_FLUSH_SCOPE: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_ICACHE_FLUSH_SCOPE: FAIL (%0d errors)", errors);
  end

endmodule

`default_nettype wire
