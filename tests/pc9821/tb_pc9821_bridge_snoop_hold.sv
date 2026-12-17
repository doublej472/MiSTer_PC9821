`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_BRIDGE_SNOOP_HOLD: pc9821_cpu_bus_bridge hands the CPU every DMA snoop exactly once, with its own address, from the REGISTERED hold alone: c_snoop_valid and c_snoop_addr never follow p_snoop_valid/p_snoop_addr in the cycle they arrive (the platform's dma_ready cone ends at the hold, not at the CPU's caches), a write accepted in a cycle whose edge is the CPU's (cpu_ce=1) is held and taken at the CPU's NEXT enabled edge instead of being lost, and one accepted at a disabled edge is taken at the first enabled edge after it; p_snoop_busy is high exactly while a snoop waits or the CPU's rest edge is owed, and the DMA side that honours it never offers a second write over a waiting one; no more than five consecutive enabled CPU edges carry a snoop, the edge after five is free of one (the CPU's own work - the store-queue pop, fills, I/O - needs an edge without an invalidate, or an unpaced DMA burst freezes it at 12 MHz and below), and at full speed no write is ever held for that rest (two consecutive edges cannot both carry a snoop there). Swept at full speed (cpu_ce=1 every cycle: every write is taken one clk_sys after it lands) and at three throttled cadences (one enabled edge in 2, 7 and 49 clk_sys), with writes landing on every phase of the cadence.

`default_nettype none

module tb_pc9821_bridge_snoop_hold;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset_n = 0;
  reg cpu_ce = 1;
  reg p_snoop_valid = 0;
  reg [31:0] p_snoop_addr = 0;
  wire c_snoop_valid, p_snoop_busy;
  wire [31:0] c_snoop_addr;

  // ==== DUT ====
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_cpu_bus_bridge dut (
      .clk(clk), .reset_n(reset_n), .cpu_ce(cpu_ce),
      .c_valid(1'b0), .c_inta(1'b0), .p_valid(), .p_inta(), .p_ready(1'b0), .c_ready(),
      .p_resp_valid(1'b0), .p_din(32'd0), .c_resp_valid(), .c_din(),
      .p_flush_req(1'b0), .c_flush_req(), .c_flush_busy(1'b0), .p_flush_busy(),
      .c_flush_done(1'b0), .p_flush_done(),
      .p_snoop_valid(p_snoop_valid), .p_snoop_addr(p_snoop_addr),
      .c_snoop_valid(c_snoop_valid), .c_snoop_addr(c_snoop_addr), .p_snoop_busy(p_snoop_busy),
      .c_triple_fault(1'b0), .p_triple_fault(), .c_dbg_pulse(3'd0), .p_dbg_pulse());
  /* verilator lint_on PINCONNECTEMPTY */

  // ==== CHECKS ====
  reg  [31:0] q_addr [0:15];
  integer     q_cyc  [0:15];
  integer qh = 0, qt = 0, cyc = 0, taken = 0, errors = 0, sent = 0;
  integer last_en = -1;
  integer run = 0, rests = 0, rests_full = 0;
  reg     rest_owed = 1'b0;
  reg     full_speed = 1'b1;

  task automatic fail(input [8*96-1:0] what);
    begin
      errors = errors + 1;
      if (errors < 8) $display("FAIL cyc %0d: %0s", cyc, what);
    end
  endtask

  always @(posedge clk) if (reset_n) begin
    if (cpu_ce) begin
      if (rest_owed && c_snoop_valid) fail("a snoop taken on the rest edge after five snooped edges");
      if (rest_owed) begin rests = rests + 1; if (full_speed) rests_full = rests_full + 1; end
      rest_owed = c_snoop_valid && (run == 4);
      run = c_snoop_valid ? run + 1 : 0;
      if (run > 5) fail("more than five consecutive enabled edges carried a snoop");
    end
    if (cpu_ce && c_snoop_valid) begin
      if (qh == qt) fail("a snoop taken with no write outstanding (taken twice?)");
      else begin
        if (c_snoop_addr !== q_addr[qh[3:0]]) fail("a snoop taken with the wrong address");
        if (q_cyc[qh[3:0]] >= cyc) fail("a snoop taken in the cycle its write arrived (not from the hold)");
        if (last_en > q_cyc[qh[3:0]]) fail("a snoop not taken at the first enabled edge after its write");
        qh = qh + 1; taken = taken + 1;
      end
    end
    if (p_snoop_valid) begin
      q_addr[qt[3:0]] = p_snoop_addr; q_cyc[qt[3:0]] = cyc; qt = qt + 1; sent = sent + 1;
    end
    if (cpu_ce) last_en = cyc;
  end

  always @(negedge clk) if (reset_n) begin
    #2;
    if (p_snoop_busy !== ((qh != qt) || rest_owed)) fail("p_snoop_busy is not 'a snoop waits or the rest edge is owed'");
  end

  // ==== STIMULUS ====
  task automatic sweep(input integer period, input integer n_writes);
    integer k, ph, w;
    reg pre_v; reg [31:0] pre_a;
    begin
      w = 0; ph = 0;
      for (k = 0; k < n_writes * (period + 3) * 3 && w < n_writes; k = k + 1) begin
        @(negedge clk);
        cpu_ce = (ph == period - 1) || (period == 1);
        if (!p_snoop_busy && (($urandom % 3) != 0)) begin
          pre_v = c_snoop_valid; pre_a = c_snoop_addr;
          p_snoop_valid = 1; p_snoop_addr = 32'h0010_0000 + 32'(sent * 4 + period);
          #1;
          if (c_snoop_valid !== pre_v || c_snoop_addr !== pre_a)
            fail("c_snoop_valid/c_snoop_addr follow p_snoop_valid in its own cycle");
          w = w + 1;
        end else p_snoop_valid = 0;
        ph = (ph + 1) % period;
        cyc = cyc + 1;
      end
      @(negedge clk); p_snoop_valid = 0;
      for (k = 0; k < 2 * period + 2; k = k + 1) begin
        cpu_ce = (ph == period - 1) || (period == 1);
        ph = (ph + 1) % period;
        cyc = cyc + 1;
        @(negedge clk);
      end
      if (qh != qt) fail("a snoop left untaken after the sweep");
      $display("sweep period %0d: %0d writes, %0d taken so far", period, n_writes, taken);
    end
  endtask

  // ==== VERDICT ====
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk); reset_n = 1;
    sweep(1, 400);
    full_speed = 1'b0;
    if (rests_full != 0) fail("a rest edge at full speed (a write held there for it)");
    sweep(2, 300);
    sweep(7, 200);
    sweep(49, 60);
    if (taken != sent) fail("taken count differs from the writes sent");
    if (taken < 900) fail("too few writes exercised");
    if (rests < 10) fail("too few rest edges exercised");
    $display("%0d rest edges after five snooped edges", rests);
    if (errors != 0) $fatal(1, "TB_PC9821_BRIDGE_SNOOP_HOLD: FAIL (%0d errors)", errors);
    $display("%0d snoops, every one taken once, in order, from the hold", taken);
    $display("TB_PC9821_BRIDGE_SNOOP_HOLD: PASS");
    $finish;
  end
endmodule

`default_nettype wire
