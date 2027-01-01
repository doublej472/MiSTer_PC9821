`timescale 1ns/1ps
`default_nettype none

// ==== WHAT THIS PROVES ====
// TB_PC9821_PEGC_STOREBUF_WIN_GUARD: pc9821_pegc_storebuf guards postable with same_win so a posted store targeting a different 512 KiB window while buffered stores exist stalls and forces drain before accepting the new window, preserving the upper address bits [26:19] of every buffered store and preventing cross-window false merges in match_hit.

module tb_pc9821_pegc_storebuf_win_guard;

  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg reset = 1'b1;

  reg         in_valid      = 1'b0;
  reg         in_write      = 1'b0;
  reg  [31:0] in_addr       = 32'd0;
  reg  [31:0] in_din        = 32'd0;
  reg   [3:0] in_be         = 4'd0;
  reg   [7:0] in_burstcount = 8'd1;
  reg         in_peg_route  = 1'b1;
  reg         in_rd_block   = 1'b0;
  reg   [1:0] sdram_size    = 2'd3;
  reg         mem_ready     = 1'b0;

  wire        in_ready;
  wire [31:0] mem_addr;
  wire [31:0] mem_din;
  wire [31:0] mem_din_hi;
  wire  [3:0] mem_be;
  wire  [7:0] mem_burstcount;
  wire        mem_valid;
  wire        mem_write;
  wire        mem_gath;
  wire [440:0] mem_gath_extra;
  wire        busy;
  wire        pass_locked;
  wire        pass_orphaned;

  // ==== DUT ====
  pc9821_pegc_storebuf #(
      .HOLD_CYCLES(20),
      .GATHER_K(4)
  ) dut (
      .clk(clk),
      .reset(reset),
      .in_valid(in_valid),
      .in_write(in_write),
      .in_addr(in_addr),
      .in_din(in_din),
      .in_be(in_be),
      .in_burstcount(in_burstcount),
      .in_peg_route(in_peg_route),
      .in_ready(in_ready),
      .in_rd_block(in_rd_block),
      .sdram_size(sdram_size),
      .mem_addr(mem_addr),
      .mem_din(mem_din),
      .mem_din_hi(mem_din_hi),
      .mem_be(mem_be),
      .mem_burstcount(mem_burstcount),
      .mem_valid(mem_valid),
      .mem_write(mem_write),
      .mem_gath(mem_gath),
      .mem_gath_extra(mem_gath_extra),
      .mem_ready(mem_ready),
      .busy(busy),
      .pass_locked(pass_locked),
      .pass_orphaned(pass_orphaned)
  );

  // ==== STIMULUS ====
  localparam integer GENT_W = 27 + 32 + 4;
  localparam integer MAX_LOG = 32;
  reg [31:0] log_addr [0:MAX_LOG-1];
  reg [31:0] log_din  [0:MAX_LOG-1];
  reg  [3:0] log_be   [0:MAX_LOG-1];
  integer    log_n = 0;
  integer    errors = 0;

  task automatic fail(input [8*120-1:0] msg);
    begin
      $display("FAIL: %0s @ %0t", msg, $time);
      errors = errors + 1;
    end
  endtask

  // Capture every accepted backend write (single, pair, or gather) via public ports only.
  integer ge;
  reg [GENT_W-1:0] gent;
  always @(posedge clk) begin
    if (reset) begin
      log_n <= 0;
    end else if (mem_valid && mem_ready) begin
      if (!mem_write) begin
        $display("FAIL: unexpected backend read at %08h", mem_addr);
        errors <= errors + 1;
      end else if (mem_gath) begin
        if (log_n < MAX_LOG) begin
          log_addr[log_n] <= mem_addr;
          log_din[log_n]  <= mem_din;
          log_be[log_n]   <= mem_be;
        end
        for (ge = 1; ge < 4; ge = ge + 1) begin
          if (ge < {24'd0, mem_burstcount} && (log_n + ge) < MAX_LOG) begin
            gent = mem_gath_extra[(ge - 1) * GENT_W +: GENT_W];
            log_addr[log_n + ge] <= {5'd0, gent[62:36]};
            log_din[log_n + ge]  <= gent[35:4];
            log_be[log_n + ge]   <= gent[3:0];
          end
        end
        log_n <= log_n + {24'd0, mem_burstcount};
      end else if (mem_burstcount == 8'd2) begin
        if (log_n + 1 < MAX_LOG) begin
          log_addr[log_n]     <= mem_addr;
          log_din[log_n]      <= mem_din;
          log_be[log_n]       <= mem_be;
          log_addr[log_n + 1] <= mem_addr + 32'd4;
          log_din[log_n + 1]  <= mem_din_hi;
          log_be[log_n + 1]   <= 4'hF;
          log_n               <= log_n + 2;
        end
      end else begin
        if (log_n < MAX_LOG) begin
          log_addr[log_n] <= mem_addr;
          log_din[log_n]  <= mem_din;
          log_be[log_n]   <= mem_be;
          log_n           <= log_n + 1;
        end
      end
    end
  end

  task automatic post_one(input [31:0] addr, input [31:0] din, input [3:0] be);
    integer guard;
    begin
      @(negedge clk);
      in_valid      = 1'b1;
      in_write      = 1'b1;
      in_peg_route  = 1'b1;
      in_burstcount = 8'd1;
      in_addr       = addr;
      in_din        = din;
      in_be         = be;
      #1;
      guard = 0;
      while (!in_ready && guard < 100) begin
        @(posedge clk);
        @(negedge clk);
        #1;
        guard = guard + 1;
      end
      if (!in_ready) fail("post_one timed out waiting for in_ready");
      @(posedge clk);
      @(negedge clk);
      in_valid = 1'b0;
    end
  endtask

  // ==== CHECKS ====
  integer cyc, accepted_win5_at_log;
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    mem_ready = 1'b0;

    // Case 1: Enqueue 2 partial writes in window hi=8'h04 while mem_ready=0 so both remain buffered.
    post_one({5'd0, 8'h04, 17'h0010, 2'b00}, 32'h1122_3344, 4'b0011);
    post_one({5'd0, 8'h04, 17'h0020, 2'b00}, 32'h5566_7788, 4'b0101);
    #1;
    if (!busy) fail("case1: storebuf should be busy with 2 buffered hi=8'h04 writes");
    if (log_n != 0) fail("case1: nothing should have drained while mem_ready=0");

    // Present a postable write in window hi=8'h05 at the SAME [18:2] offset (17'h0010).
    // Before the fix, postable stays 1 -> match_hit falsely merges into entry 0 and overwrites hi_r to 8'h05 (or trips $fatal).
    @(negedge clk);
    in_valid      = 1'b1;
    in_write      = 1'b1;
    in_peg_route  = 1'b1;
    in_burstcount = 8'd1;
    in_addr       = {5'd0, 8'h05, 17'h0010, 2'b00};
    in_din        = 32'hAABB_CCDD;
    in_be         = 4'b1111;
    #1;
    if (in_ready)
      fail("case1: in_ready asserted immediately for different 512 KiB window while hi=8'h04 entries were buffered");

    // Enable backend acceptance and hold the hi=8'h05 write until accepted.
    accepted_win5_at_log = -1;
    for (cyc = 0; cyc < 100; cyc = cyc + 1) begin
      @(negedge clk);
      mem_ready = mem_valid;
      #1;
      if (in_valid && in_ready) begin
        @(posedge clk);
        #1;
        accepted_win5_at_log = log_n;
        @(negedge clk);
        in_valid  = 1'b0;
        mem_ready = 1'b0;
        cyc = 100;
      end else begin
        @(posedge clk);
      end
    end
    if (accepted_win5_at_log < 0)
      fail("case1: hi=8'h05 write was never accepted after drain");
    if (accepted_win5_at_log < 2)
      fail("case1: hi=8'h05 write was accepted before both hi=8'h04 entries drained");

    // Let the hi=8'h05 write age out and drain.
    for (cyc = 0; cyc < 80; cyc = cyc + 1) begin
      @(negedge clk);
      mem_ready = mem_valid;
      @(posedge clk);
      #1;
      if (!busy && log_n >= 3) cyc = 80;
    end
    @(negedge clk);
    mem_ready = 1'b0;

    if (log_n != 3) begin
      $display("FAIL: case1 expected 3 drained writes, got %0d", log_n);
      errors = errors + 1;
    end else begin
      if (log_addr[0] !== 32'h0020_0040 || log_be[0] !== 4'b0011 || log_din[0][15:0] !== 16'h3344) begin
        $display("FAIL: case1 entry0 addr=%08h be=%h din=%08h (want 00200040 be=3 lo=3344)",
                 log_addr[0], log_be[0], log_din[0]);
        errors = errors + 1;
      end
      if (log_addr[1] !== 32'h0020_0080 || log_be[1] !== 4'b0101 || log_din[1] !== 32'h5566_7788) begin
        $display("FAIL: case1 entry1 addr=%08h be=%h din=%08h (want 00200080 be=5 din=55667788)",
                 log_addr[1], log_be[1], log_din[1]);
        errors = errors + 1;
      end
      if (log_addr[2] !== 32'h0028_0040 || log_be[2] !== 4'b1111 || log_din[2] !== 32'hAABB_CCDD) begin
        $display("FAIL: case1 entry2 addr=%08h be=%h din=%08h (want 00280040 be=f din=AABBCCDD)",
                 log_addr[2], log_be[2], log_din[2]);
        errors = errors + 1;
      end
    end

    // Case 2: Adjacent full-dword pair in hi=8'h0A followed by write in hi=8'h0B at same offset as second word.
    @(negedge clk);
    reset = 1'b1;
    repeat (2) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    mem_ready = 1'b0;

    post_one({5'd0, 8'h0A, 17'h0000, 2'b00}, 32'hCAFE_0001, 4'hF);
    post_one({5'd0, 8'h0A, 17'h0001, 2'b00}, 32'hCAFE_0002, 4'hF);

    @(negedge clk);
    in_valid      = 1'b1;
    in_write      = 1'b1;
    in_peg_route  = 1'b1;
    in_burstcount = 8'd1;
    in_addr       = {5'd0, 8'h0B, 17'h0001, 2'b00};
    in_din        = 32'hDEAD_BEEF;
    in_be         = 4'hF;
    #1;
    if (in_ready)
      fail("case2: in_ready asserted for hi=8'h0B while hi=8'h0A pair was buffered");

    accepted_win5_at_log = -1;
    for (cyc = 0; cyc < 100; cyc = cyc + 1) begin
      @(negedge clk);
      mem_ready = mem_valid;
      #1;
      if (in_valid && in_ready) begin
        @(posedge clk);
        #1;
        accepted_win5_at_log = log_n;
        @(negedge clk);
        in_valid  = 1'b0;
        mem_ready = 1'b0;
        cyc = 100;
      end else begin
        @(posedge clk);
      end
    end
    for (cyc = 0; cyc < 80; cyc = cyc + 1) begin
      @(negedge clk);
      mem_ready = mem_valid;
      @(posedge clk);
      #1;
      if (!busy && log_n >= 3) cyc = 80;
    end
    @(negedge clk);
    mem_ready = 1'b0;

    if (accepted_win5_at_log < 2)
      fail("case2: hi=8'h0B write accepted before hi=8'h0A pair drained");
    if (log_n != 3) begin
      $display("FAIL: case2 expected 3 drained writes, got %0d", log_n);
      errors = errors + 1;
    end else begin
      if (log_addr[0] !== 32'h0050_0000 || log_din[0] !== 32'hCAFE_0001 ||
          log_addr[1] !== 32'h0050_0004 || log_din[1] !== 32'hCAFE_0002 ||
          log_addr[2] !== 32'h0058_0004 || log_din[2] !== 32'hDEAD_BEEF) begin
        $display("FAIL: case2 mismatch: [0]=%08h:%08h [1]=%08h:%08h [2]=%08h:%08h",
                 log_addr[0], log_din[0], log_addr[1], log_din[1], log_addr[2], log_din[2]);
        errors = errors + 1;
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PEGC_STOREBUF_WIN_GUARD: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_PEGC_STOREBUF_WIN_GUARD: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #1_000_000;
    $fatal(1, "TB_PC9821_PEGC_STOREBUF_WIN_GUARD: TIMEOUT");
  end

endmodule

`default_nettype wire
