`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ADPCMB_RAM_HAZARDS: standalone direct hazard check on pc9821_adpcmb_ram proving rd_take waits when a deferred chip write (wt_v) for the same entry is delayed by an SDRAM fill response (f_resp) on another entry. FAIL-FIRST: before gating rd_take with !(wt_v && (wt_idx == rd_idx)), reading the just-written byte returns stale 0x00 instead of 0xA5.

module tb_pc9821_adpcmb_ram_hazards;
  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg         reset = 1'b1;
  reg  [17:0] ram_addr = 18'd0;
  reg         ram_oe = 1'b0;
  reg         ram_wr = 1'b0;
  reg   [7:0] ram_wdata = 8'd0;
  wire  [7:0] ram_din;
  wire        ram_rdy;
  reg  [15:0] s_cur = 16'd0;
  reg  [15:0] s_nxt = 16'd0;
  wire        ready_next, ready_start, wr_room;

  wire        sdram_valid;
  reg         sdram_ready = 1'b1;
  wire        sdram_write;
  wire [15:0] mem_word_addr;
  wire [31:0] sdram_din;
  reg  [31:0] sdram_dout = 32'd0;
  reg         sdram_resp_valid = 1'b0;
  wire  [3:0] sdram_be;

  // ==== DUT ====
  pc9821_adpcmb_ram dut (
      .clk(clk), .reset(reset),
      .ram_addr(ram_addr), .ram_oe(ram_oe), .ram_wr(ram_wr), .ram_wdata(ram_wdata),
      .ram_din(ram_din), .ram_rdy(ram_rdy),
      .s_cur(s_cur), .s_nxt(s_nxt),
      .ready_next(ready_next), .ready_start(ready_start), .wr_room(wr_room),
      .mem_valid(sdram_valid), .mem_ready(sdram_ready), .mem_write(sdram_write),
      .mem_word_addr(mem_word_addr), .mem_din(sdram_din), .mem_dout(sdram_dout),
      .mem_resp_valid(sdram_resp_valid), .mem_be(sdram_be)
  );

  integer errors = 0;

  initial begin
    #1_000_000;
    $fatal(1, "TB_PC9821_ADPCMB_RAM_HAZARDS: FAIL watchdog");
  end

  // Simple backing memory model for phases T2..T5 (disabled during manual phase H3/T4).
  reg        auto_mem = 1'b0;
  reg        hold_read_resp = 1'b0;
  reg        rd_pending = 1'b0;
  reg [15:0] rd_pend_addr = 16'd0;
  reg [31:0] backing [0:63];
  integer    wb_count = 0;
  integer    rd_count = 0;
  integer    bi;

  initial begin
    for (bi = 0; bi < 64; bi = bi + 1)
      backing[bi] = {8'hA0 | bi[7:0], 8'hB0 | bi[7:0], 8'hC0 | bi[7:0], 8'hD0 | bi[7:0]};
  end

  always @(posedge clk) begin
    if (reset) begin
      rd_pending <= 1'b0;
      if (auto_mem) begin
        sdram_resp_valid <= 1'b0;
        sdram_dout       <= 32'd0;
      end
    end else if (auto_mem) begin
      sdram_resp_valid <= 1'b0;
      if (rd_pending && !hold_read_resp) begin
        sdram_resp_valid <= 1'b1;
        sdram_dout       <= backing[rd_pend_addr[5:0]];
        rd_pending       <= 1'b0;
      end
      if (sdram_valid && sdram_ready) begin
        if (sdram_write) begin
          if (sdram_be[0]) backing[mem_word_addr[5:0]][7:0]   <= sdram_din[7:0];
          if (sdram_be[1]) backing[mem_word_addr[5:0]][15:8]  <= sdram_din[15:8];
          if (sdram_be[2]) backing[mem_word_addr[5:0]][23:16] <= sdram_din[23:16];
          if (sdram_be[3]) backing[mem_word_addr[5:0]][31:24] <= sdram_din[31:24];
          wb_count <= wb_count + 1;
        end else begin
          rd_pending   <= 1'b1;
          rd_pend_addr <= mem_word_addr;
          rd_count     <= rd_count + 1;
        end
      end
    end
  end

  integer w;
  reg [7:0] got;

  task automatic do_chip_read(input [17:0] addr, output [7:0] val, output ok);
    integer t;
    begin
      @(negedge clk);
      ram_addr = addr;
      ram_oe   = 1'b1;
      t = 0;
      while (!ram_rdy && t < 30) begin
        @(posedge clk);
        t = t + 1;
      end
      ok  = ram_rdy;
      val = ram_din;
      @(negedge clk);
      ram_oe = 1'b0;
      @(posedge clk);
    end
  endtask

  task automatic do_chip_write(input [17:0] addr, input [7:0] data, output ok);
    integer t;
    begin
      t = 0;
      while (!wr_room && t < 100) begin
        @(posedge clk);
        t = t + 1;
      end
      ok = wr_room;
      if (wr_room) begin
        @(negedge clk);
        ram_addr  = addr;
        ram_wdata = data;
        ram_wr    = 1'b1;
        @(posedge clk);
        @(negedge clk);
        ram_wr    = 1'b0;
      end
    end
  endtask

  // ==== CHECKS ====
  reg ok;
  integer cyc, rd_before;
  initial begin
    // -----------------------------------------------------------------------
    // H3 (existing fail-first): deferred wt_v vs f_resp read hazard
    // -----------------------------------------------------------------------
    auto_mem = 1'b0;
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;

    // Wait for the initial word-0 fill request to be accepted by SDRAM, then hold its response
    // so a fill is in flight for word 0.
    w = 0;
    while (!(sdram_valid && !sdram_write) && w < 50) begin
      @(posedge clk);
      w = w + 1;
    end
    if (!(sdram_valid && !sdram_write))
      $fatal(1, "FAIL setup: initial word-0 fill request did not appear");
    @(posedge clk); // accepted (sdram_ready==1), fill in flight for word 0

    // Cycle T: chip writes 0xA5 to word 1, lane 0 (sets wt_v <= 1).
    @(negedge clk);
    if (!wr_room) begin
      errors = errors + 1;
      $display("FAIL H3: wr_room unexpectedly low before initial write");
    end
    ram_addr  = 18'h00004;
    ram_wdata = 8'hA5;
    ram_wr    = 1'b1;
    @(posedge clk);

    // Cycle T+1: wt_v is pending so wr_room must be 0. Simultaneously deliver f_resp for word 0
    // (stealing the RAM write port, deferring wt_v to T+2) AND assert ram_oe for word 1, lane 0.
    @(negedge clk);
    if (wr_room) begin
      errors = errors + 1;
      $display("FAIL H3: wr_room stayed high immediately after write strobe");
    end
    ram_wr           = 1'b0;
    ram_oe           = 1'b1;
    sdram_resp_valid = 1'b1;
    sdram_dout       = 32'h1122_3344;
    @(posedge clk);

    // Cycle T+2: f_resp deferred wt_v, so wr_room must STILL be 0.
    @(negedge clk);
    if (wr_room) begin
      errors = errors + 1;
      $display("FAIL H3: wr_room rose early while wt_v was deferred by f_resp");
    end
    sdram_resp_valid = 1'b0;

    // Wait for ram_rdy and check returned byte.
    w = 0;
    while (!ram_rdy && w < 20) begin
      @(posedge clk);
      w = w + 1;
    end
    got = ram_din;
    @(negedge clk);
    ram_oe = 1'b0;

    if (!ram_rdy) begin
      errors = errors + 1;
      $display("FAIL H3: ram_rdy never asserted after deferred wt_v hazard");
    end else if (got !== 8'hA5) begin
      errors = errors + 1;
      $display("FAIL H3: stale byte read during deferred wt_v hazard: got %02h want a5", got);
    end

    // -----------------------------------------------------------------------
    // T4: write-strobe hazard when previous byte fill (f_resp) collides with wt_v
    // -----------------------------------------------------------------------
    @(negedge clk);
    reset            = 1'b1;
    ram_oe           = 1'b0;
    ram_wr           = 1'b0;
    s_cur            = 16'd0;
    s_nxt            = 16'd0;
    sdram_ready      = 1'b1;
    sdram_resp_valid = 1'b0;
    repeat (2) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;

    // Accept initial word-0 fill request and hold its response.
    w = 0;
    while (!(sdram_valid && !sdram_write) && w < 50) begin
      @(posedge clk);
      w = w + 1;
    end
    if (!(sdram_valid && !sdram_write))
      $fatal(1, "FAIL T4 setup: initial word-0 fill request did not appear");
    @(posedge clk);

    // Cycle T: write 0x3C to word 1 lane 0.
    @(negedge clk);
    ram_addr  = 18'h00004;
    ram_wdata = 8'h3C;
    ram_wr    = 1'b1;
    @(posedge clk);

    // Cycle T+1: deliver f_resp for word 0, colliding with wt_v. wr_room must be 0.
    @(negedge clk);
    ram_wr           = 1'b0;
    if (wr_room) begin
      errors = errors + 1;
      $display("FAIL T4: wr_room high on T+1 while wt_v active");
    end
    sdram_resp_valid = 1'b1;
    sdram_dout       = 32'hCAFE_BABE;
    @(posedge clk);

    // Cycle T+2: wt_v was deferred by f_resp, so wr_room must STILL be 0.
    @(negedge clk);
    sdram_resp_valid = 1'b0;
    if (wr_room) begin
      errors = errors + 1;
      $display("FAIL T4: wr_room high on T+2 while wt_v deferred by f_resp");
    end
    @(posedge clk);

    // Cycle T+3: wt_v committed on edge T+2, so wr_room must now be 1. Write lane 1 = 0x5A.
    @(negedge clk);
    if (!wr_room) begin
      errors = errors + 1;
      $display("FAIL T4: wr_room stayed low on T+3 after deferred wt_v commit");
    end
    ram_addr  = 18'h00005;
    ram_wdata = 8'h5A;
    ram_wr    = 1'b1;
    @(posedge clk);
    @(negedge clk);
    ram_wr    = 1'b0;

    // Read back both lane 0 (0x3C) and lane 1 (0x5A) of word 1.
    do_chip_read(18'h00004, got, ok);
    if (!ok || got !== 8'h3C) begin
      errors = errors + 1;
      $display("FAIL T4: word 1 lane 0 readback got %02h (ok=%0b) want 3c", got, ok);
    end
    do_chip_read(18'h00005, got, ok);
    if (!ok || got !== 8'h5A) begin
      errors = errors + 1;
      $display("FAIL T4: word 1 lane 1 readback got %02h (ok=%0b) want 5a", got, ok);
    end

    // -----------------------------------------------------------------------
    // T2: deterministic post-reset ready_start / ready_next / s_nxt_q
    // -----------------------------------------------------------------------
    auto_mem       = 1'b1;
    hold_read_resp = 1'b0;
    @(negedge clk);
    reset       = 1'b1;
    s_cur       = 16'h0000;
    s_nxt       = 16'h0007; // non-zero during reset: s_nxt_q must still reset to 0
    ram_oe      = 1'b0;
    ram_wr      = 1'b0;
    sdram_ready = 1'b1;
    repeat (2) @(posedge clk);
    @(negedge clk);
    if (ready_next !== 1'b0 || ready_start !== 1'b0 || ram_rdy !== 1'b0 || sdram_valid !== 1'b0) begin
      errors = errors + 1;
      $display("FAIL T2: reset did not clear outputs (rn=%0b rs=%0b rdy=%0b mv=%0b)",
               ready_next, ready_start, ram_rdy, sdram_valid);
    end
    reset = 1'b0;
    @(posedge clk);
    @(negedge clk);
    if (ready_next !== 1'b0 || ready_start !== 1'b0) begin
      errors = errors + 1;
      $display("FAIL T2: ready flags asserted on first cycle after reset (rn=%0b rs=%0b)",
               ready_next, ready_start);
    end

    // Wait for word 0, word 1, and s_nxt=7 to fill and validate.
    w = 0;
    while (!(ready_next && ready_start) && w < 80) begin
      @(posedge clk);
      w = w + 1;
    end
    if (!(ready_next && ready_start)) begin
      errors = errors + 1;
      $display("FAIL T2: ready_next/ready_start never asserted after reset (rn=%0b rs=%0b)",
               ready_next, ready_start);
    end

    // Warm reset while ready_start=1 and s_nxt=7: must clear immediately on reset edge.
    @(negedge clk);
    reset = 1'b1;
    @(posedge clk);
    @(negedge clk);
    if (ready_next !== 1'b0 || ready_start !== 1'b0) begin
      errors = errors + 1;
      $display("FAIL T2: warm reset did not clear ready_next/ready_start (rn=%0b rs=%0b)",
               ready_next, ready_start);
    end
    s_nxt = 16'h0000;
    reset = 1'b0;
    w = 0;
    while (!(ready_next && ready_start) && w < 80) begin
      @(posedge clk);
      w = w + 1;
    end
    if (!(ready_next && ready_start)) begin
      errors = errors + 1;
      $display("FAIL T2: ready_next/ready_start did not recover after warm reset");
    end

    // -----------------------------------------------------------------------
    // T3: s_nxt change while ready_start=1 (resident re-validation + miss fill + back-to-back)
    // -----------------------------------------------------------------------
    // At this point cw=0, s_cur=0, s_nxt=0; words 0 and 1 (cw+1) are both resident and full.
    // Step s_nxt from 0 -> 1 (already resident): verify ready_start drops on edge N, stays low
    // on edge N+1 (tag scan updates sq/mq[2]), and re-asserts on edge N+2 with zero SDRAM reads.
    rd_before = rd_count;
    @(negedge clk);
    if (!ready_start) begin
      errors = errors + 1;
      $display("FAIL T3a setup: ready_start not high before s_nxt step");
    end
    s_nxt = 16'h0001;
    @(posedge clk); // Edge N: s_nxt_q <= 1, ready_start <= 0
    @(negedge clk);
    if (ready_start !== 1'b0) begin
      errors = errors + 1;
      $display("FAIL T3a: ready_start did not drop on edge after s_nxt change");
    end
    @(posedge clk); // Edge N+1: sc_go re-scans word 1 into mq[2]/sq; ready_start <= 0
    @(negedge clk);
    if (ready_start !== 1'b0) begin
      errors = errors + 1;
      $display("FAIL T3a: ready_start asserted prematurely before s_nxt tag scan completed");
    end
    @(posedge clk); // Edge N+2: rfull[2] && (s_nxt == s_nxt_q) -> ready_start <= 1
    @(negedge clk);
    if (ready_start !== 1'b1) begin
      errors = errors + 1;
      $display("FAIL T3a: ready_start did not re-validate on edge N+2 for resident s_nxt");
    end
    if (rd_count != rd_before) begin
      errors = errors + 1;
      $display("FAIL T3a: unexpected SDRAM read (%0d) for already-resident s_nxt",
               rd_count - rd_before);
    end

    // T3b: step s_nxt to a non-resident word (0x0009) with fill response held.
    // ready_start must drop on edge N and stay 0 until backing-memory fill arrives.
    hold_read_resp = 1'b1;
    @(negedge clk);
    s_nxt = 16'h0009;
    @(posedge clk);
    @(negedge clk);
    if (ready_start !== 1'b0) begin
      errors = errors + 1;
      $display("FAIL T3b: ready_start did not drop on s_nxt step to non-resident word");
    end
    // Wait for backing read request for word 0x0009 and hold response for 6 cycles.
    w = 0;
    while (!rd_pending && w < 30) begin
      @(posedge clk);
      if (ready_start !== 1'b0) begin
        errors = errors + 1;
        $display("FAIL T3b: ready_start asserted while non-resident fill pending");
      end
      w = w + 1;
    end
    if (!rd_pending || rd_pend_addr !== 16'h0009) begin
      errors = errors + 1;
      $display("FAIL T3b: expected backing read for word 0009, got pend=%0b addr=%04h",
               rd_pending, rd_pend_addr);
    end
    repeat (6) begin
      @(posedge clk);
      if (ready_start !== 1'b0) begin
        errors = errors + 1;
        $display("FAIL T3b: ready_start asserted before fill response delivered");
      end
    end
    @(negedge clk);
    hold_read_resp = 1'b0;
    w = 0;
    while (!ready_start && w < 20) begin
      @(posedge clk);
      w = w + 1;
    end
    if (!ready_start) begin
      errors = errors + 1;
      $display("FAIL T3b: ready_start never asserted after fill response for word 0009");
    end

    // T3c: back-to-back s_nxt steps (0x0009 -> 0x0001 -> 0x0009) must never falsely assert
    // ready_start while s_nxt is changing every cycle.
    @(negedge clk);
    s_nxt = 16'h0001;
    @(posedge clk);
    @(negedge clk);
    if (ready_start !== 1'b0) begin
      errors = errors + 1;
      $display("FAIL T3c: ready_start did not drop on first back-to-back s_nxt step");
    end
    s_nxt = 16'h0009;
    @(posedge clk);
    @(negedge clk);
    if (ready_start !== 1'b0) begin
      errors = errors + 1;
      $display("FAIL T3c: ready_start falsely asserted on second back-to-back s_nxt step");
    end
    w = 0;
    while (!ready_start && w < 10) begin
      @(posedge clk);
      w = w + 1;
    end
    if (!ready_start) begin
      errors = errors + 1;
      $display("FAIL T3c: ready_start did not recover once s_nxt stabilized");
    end

    // -----------------------------------------------------------------------
    // T5: cw_last boundary waiting on wr_room when all tagged entries are dirty
    // -----------------------------------------------------------------------
    @(negedge clk);
    reset          = 1'b1;
    s_cur          = 16'h0000;
    s_nxt          = 16'h0000;
    ram_oe         = 1'b0;
    ram_wr         = 1'b0;
    sdram_ready    = 1'b1;
    hold_read_resp = 1'b0;
    repeat (2) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;

    // Let initial fills settle (word 0 and word 1 resident).
    w = 0;
    while (!(ready_next && ready_start) && w < 80) begin
      @(posedge clk);
      w = w + 1;
    end
    if (!(ready_next && ready_start))
      $fatal(1, "FAIL T5 setup: initial fills did not settle");

    // Stall SDRAM so dirty write-backs cannot retire, then dirty all 5 tagged entries (words 1..5)
    // by writing lane 3 of words 0..4 (each wr_room wait guarantees cw+1 is allocated).
    @(negedge clk);
    sdram_ready = 1'b0;
    wb_count    = 0;

    do_chip_write(18'h00003, 8'h10, ok); if (!ok) begin errors = errors + 1; $display("FAIL T5: write w0.3"); end
    do_chip_write(18'h00007, 8'h11, ok); if (!ok) begin errors = errors + 1; $display("FAIL T5: write w1.3"); end
    do_chip_write(18'h0000B, 8'h22, ok); if (!ok) begin errors = errors + 1; $display("FAIL T5: write w2.3"); end
    do_chip_write(18'h0000F, 8'h33, ok); if (!ok) begin errors = errors + 1; $display("FAIL T5: write w3.3"); end
    do_chip_write(18'h00013, 8'h44, ok); if (!ok) begin errors = errors + 1; $display("FAIL T5: write w4.3"); end

    // Now write word 5 lane 3 (cw_last=1, cw+1=word 6). All 5 tagged entries are dirty and
    // sdram_ready=0, so word 6 cannot be allocated and wr_room must stay low beyond wt_v.
    do_chip_write(18'h00017, 8'h55, ok);
    if (!ok) begin
      errors = errors + 1;
      $display("FAIL T5: write w5.3 did not see wr_room");
    end

    for (cyc = 0; cyc < 12; cyc = cyc + 1) begin
      @(posedge clk);
      @(negedge clk);
      if (wr_room !== 1'b0) begin
        errors = errors + 1;
        $display("FAIL T5: wr_room asserted at cyc=%0d while cw_last=1 and word 6 unallocated", cyc);
      end
    end
    if (!(sdram_valid && sdram_write)) begin
      errors = errors + 1;
      $display("FAIL T5: expected dirty write-back stalled on sdram_ready=0");
    end

    // Release SDRAM: write-back retires, word 6 allocates, and wr_room rises.
    @(negedge clk);
    sdram_ready = 1'b1;
    w = 0;
    while (!wr_room && w < 40) begin
      @(posedge clk);
      w = w + 1;
    end
    if (!wr_room) begin
      errors = errors + 1;
      $display("FAIL T5: wr_room never rose after sdram_ready released");
    end

    // Write word 6 lane 0 and read it back via public ports.
    do_chip_write(18'h00018, 8'hC3, ok);
    if (!ok) begin
      errors = errors + 1;
      $display("FAIL T5: write w6.0 failed");
    end
    do_chip_read(18'h00018, got, ok);
    if (!ok || got !== 8'hC3) begin
      errors = errors + 1;
      $display("FAIL T5: word 6 lane 0 readback got %02h (ok=%0b) want c3", got, ok);
    end
    if (wb_count < 1) begin
      errors = errors + 1;
      $display("FAIL T5: expected at least one dirty write-back, got %0d", wb_count);
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ADPCMB_RAM_HAZARDS: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_ADPCMB_RAM_HAZARDS: FAIL (%0d errors)", errors);
  end
endmodule
