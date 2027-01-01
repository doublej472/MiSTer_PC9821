`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_L1_COUNTERS:
// The two L1 caches' MISSES ARE THE FILLS, counted from the FSM's OWN STATE REGISTER (the rewritten z486 exports no L1 observation port): against the real src/z486/l1_cache.sv and src/z486/l1_icache.sv at the platform's deliberate 2 KiB (SET_BITS=5), a warm loop that fits the cache hits, a stream that misses every line misses, the S_FILL entries equal the fill requests launched on the memory port, and the lookups are the S_LOOKUP entries whose arm actually consults tags - while an uncacheable access (the D-cache's bypass arm; the I-cache's non-installing line read, fill_uncached_r, since upstream 6613858 removed its S_BYPASS_WAIT, which this bench counts on its own and checks it takes exactly once) and a protection-fault write (the req_protect_write arm) produce NO miss at all (no S_FILL entry and no 4-dword fill launch), so the counters cannot inflate the miss rate in the region the aperture and MMIO traffic live; the lookup count leaves those two arms out by its own definition, so it is not evidence about them.

`default_nettype none

module tb_pc9821_l1_counters;

  // ==== DUT ====

  localparam integer SET_BITS = 5;
  localparam integer WARM_D   = 8;
  localparam integer WARM_I   = 12;
  localparam integer STREAM   = 16;
  localparam [31:0]  PROTMEM  = 32'h000C_0000;

  reg clk = 1'b0, reset = 1'b1;
  integer cyc = 0;
  always #5 clk = ~clk;
  always @(posedge clk) cyc <= cyc + 1;

  reg  [31:0] d_cpu_addr = 32'd0, d_cpu_din = 32'd0;
  reg   [3:0] d_cpu_be = 4'hF;
  reg         d_cpu_valid = 1'b0, d_cpu_write = 1'b0, d_cpu_uncacheable = 1'b0;
  wire [31:0] d_cpu_dout;
  wire        d_cpu_ready, d_cpu_resp_valid, d_stores_drained;
  wire [31:0] d_mem_addr, d_mem_din, d_mem_dout;
  wire  [3:0] d_mem_be;
  wire  [7:0] d_mem_burst;
  wire        d_mem_valid, d_mem_write, d_mem_ready, d_mem_resp_valid;
  wire        d_mem_busy, d_mem_line_resp_valid;

  l1_cache #(.SET_BITS(SET_BITS), .PROTECT_UMA_ROM(1)) dcache (
    .clk(clk), .reset(reset),
    .cpu_addr(d_cpu_addr), .cpu_preread_offset(d_cpu_addr[11:0]),
    .cpu_preread_priority(1'b0), .cpu_din(d_cpu_din), .cpu_dout(d_cpu_dout),
    .cpu_be(d_cpu_be), .cpu_valid(d_cpu_valid), .cpu_write(d_cpu_write),
    .cpu_uncacheable(d_cpu_uncacheable), .cpu_ready(d_cpu_ready),
    .cpu_resp_valid(d_cpu_resp_valid), .stores_drained(d_stores_drained),
    .vipt_probe_offset(12'd0), .vipt_probe_valid(1'b0), .vipt_probe_ready(),
    .vipt_probe_accepted(), .vipt_probe_direct_accepted(),
    .vipt_resolve_phys_addr(32'd0), .vipt_resolve_valid(1'b0),
    .vipt_resolve_data(), .vipt_resolve_hit(),
    .mem_addr(d_mem_addr), .mem_din(d_mem_din), .mem_dout(d_mem_dout),
    .mem_line_dout(128'd0), .mem_be(d_mem_be), .mem_burstcount(d_mem_burst),
    .mem_busy(d_mem_busy), .mem_valid(d_mem_valid), .mem_write(d_mem_write),
    .mem_ready(d_mem_ready), .mem_resp_valid(d_mem_resp_valid),
    .mem_line_resp_valid(d_mem_line_resp_valid),
    .snoop_addr(32'd0), .snoop_valid(1'b0), .cache_enable(1'b1)
  );

  reg  [31:0] i_cpu_addr = 32'd0;
  reg         i_cpu_valid = 1'b0, i_cache_enable = 1'b1;
  wire [127:0] i_cpu_line;
  wire        i_cpu_ready, i_cpu_resp_valid;
  wire [31:0] i_mem_addr, i_mem_dout;
  wire  [3:0] i_mem_be;
  wire  [7:0] i_mem_burst;
  wire        i_mem_valid, i_mem_ready, i_mem_resp_valid;
  wire        i_mem_busy, i_mem_line_resp_valid;

  l1_icache #(.SET_BITS(SET_BITS)) icache (
    .clk(clk), .reset(reset),
    .cpu_addr(i_cpu_addr), .cpu_line(i_cpu_line), .cpu_valid(i_cpu_valid),
    .cpu_ready(i_cpu_ready), .cpu_resp_valid(i_cpu_resp_valid),
    .mem_addr(i_mem_addr), .mem_dout(i_mem_dout), .mem_line_dout(128'd0),
    .mem_be(i_mem_be), .mem_burstcount(i_mem_burst), .mem_busy(i_mem_busy),
    .mem_valid(i_mem_valid), .mem_ready(i_mem_ready),
    .mem_resp_valid(i_mem_resp_valid), .mem_line_resp_valid(i_mem_line_resp_valid),
    .invalidate_addr(32'd0), .invalidate_valid(1'b0),
    .cache_enable(i_cache_enable)
  );

  sdram_backend_model #(
    .ACCEPT_TO_RESP(0), .WRITE_BUSY(0), .LINE_RESP(0), .WORDS_LOG2(16)
  ) d_mem (
    .clk(clk), .reset(reset),
    .valid(d_mem_valid), .ready(d_mem_ready), .write(d_mem_write),
    .addr(d_mem_addr), .din(d_mem_din), .din_hi(32'd0), .be(d_mem_be),
    .burstcount(d_mem_burst),
    .dout(d_mem_dout), .resp_valid(d_mem_resp_valid),
    .line_dout(), .line_resp_valid(d_mem_line_resp_valid),
    .busy(d_mem_busy), .accepts(), .beats()
  );

  sdram_backend_model #(
    .ACCEPT_TO_RESP(0), .WRITE_BUSY(0), .LINE_RESP(0), .WORDS_LOG2(16)
  ) i_mem (
    .clk(clk), .reset(reset),
    .valid(i_mem_valid), .ready(i_mem_ready), .write(1'b0),
    .addr(i_mem_addr), .din(32'd0), .din_hi(32'd0), .be(i_mem_be),
    .burstcount(i_mem_burst),
    .dout(i_mem_dout), .resp_valid(i_mem_resp_valid),
    .line_dout(), .line_resp_valid(i_mem_line_resp_valid),
    .busy(i_mem_busy), .accepts(), .beats()
  );

  // ==== STIMULUS ====

  integer n_fill_launch = 0, n_dbypass_launch = 0, n_dwr_launch = 0;
  integer n_ifill_launch = 0, n_iunc_launch = 0;
  integer n_lookup_d = 0, n_lookup_i = 0;
  reg     i_req_unc_q = 1'b0;

  always @(posedge clk) begin
    if (reset) begin
      i_req_unc_q <= 1'b0;
    end else begin
      if (d_cpu_valid && d_cpu_ready && !d_cpu_uncacheable &&
          !(d_cpu_write && (d_cpu_addr >= 32'h000C_0000) && (d_cpu_addr < 32'h0010_0000)))
        n_lookup_d <= n_lookup_d + 1;
      if (i_cpu_valid && i_cpu_ready) begin
        i_req_unc_q <= !i_cache_enable;
        if (i_cache_enable) n_lookup_i <= n_lookup_i + 1;
      end
      if (d_mem_valid && d_mem_ready) begin
        if (d_mem_write)             n_dwr_launch     <= n_dwr_launch     + 1;
        else if (d_mem_burst == 8'd4) n_fill_launch   <= n_fill_launch    + 1;
        else                          n_dbypass_launch <= n_dbypass_launch + 1;
      end
      if (i_mem_valid && i_mem_ready && (i_mem_burst == 8'd4)) begin
        if (i_req_unc_q) n_iunc_launch  <= n_iunc_launch  + 1;
        else             n_ifill_launch <= n_ifill_launch + 1;
      end
    end
  end

  task automatic settle(input integer n);
    integer k;
    begin
      for (k = 0; k < n; k = k + 1) @(negedge clk);
    end
  endtask

  task automatic d_access(input [31:0] a, input wr, input unc, input expect_resp);
    integer g;
    begin
      g = 0;
      while (!d_cpu_ready && g < 200) begin @(negedge clk); g = g + 1; end
      if (!d_cpu_ready) $fatal(1, "the D-cache never became ready for %08x", a);
      d_cpu_addr = a; d_cpu_din = 32'd0; d_cpu_be = 4'hF;
      d_cpu_write = wr; d_cpu_uncacheable = unc; d_cpu_valid = 1'b1;
      @(negedge clk);
      d_cpu_valid = 1'b0;
      if (expect_resp) begin
        g = 0;
        while (!d_cpu_resp_valid && g < 200) begin @(negedge clk); g = g + 1; end
        if (!d_cpu_resp_valid)
          $fatal(1, "a D-cache read of %08x never produced a response", a);
      end
      settle(3);
    end
  endtask

  task automatic i_access(input [31:0] a);
    integer g;
    begin
      g = 0;
      while (!i_cpu_ready && g < 200) begin @(negedge clk); g = g + 1; end
      if (!i_cpu_ready) $fatal(1, "the I-cache never became ready for %08x", a);
      i_cpu_addr = a; i_cpu_valid = 1'b1;
      @(negedge clk);
      i_cpu_valid = 1'b0;
      g = 0;
      while (!i_cpu_resp_valid && g < 200) begin @(negedge clk); g = g + 1; end
      if (!i_cpu_resp_valid)
        $fatal(1, "an I-cache fetch of %08x never produced a response", a);
      settle(3);
    end
  endtask

  // ==== CHECKS ====

  initial begin
    integer dl0, il0, fl0, db0, dw0, ifl0, iul0, k;
    reset = 1'b1;
    settle(4);
    reset = 1'b0;

    k = 0;
    while (!(d_cpu_ready && i_cpu_ready) && k < 400) begin @(negedge clk); k = k + 1; end
    if (!(d_cpu_ready && i_cpu_ready))
      $fatal(1, "the caches never left reset init");
    if (n_lookup_d != 0 || n_fill_launch != 0 || n_lookup_i != 0 || n_ifill_launch != 0)
      $fatal(1, "a lookup or a miss was counted before any access was issued");

    dl0 = n_lookup_d; fl0 = n_fill_launch;
    for (k = 0; k < WARM_D; k = k + 1) d_access(32'(k * 16), 1'b0, 1'b0, 1'b1);
    if (n_lookup_d - dl0 != WARM_D || n_fill_launch - fl0 != WARM_D)
      $fatal(1, "the D-cache's first pass over %0d cold lines made %0d lookups and %0d misses",
             WARM_D, n_lookup_d - dl0, n_fill_launch - fl0);
    dl0 = n_lookup_d; fl0 = n_fill_launch;
    for (k = 0; k < WARM_D; k = k + 1) d_access(32'(k * 16), 1'b0, 1'b0, 1'b1);
    if (n_lookup_d - dl0 != WARM_D || n_fill_launch != fl0)
      $fatal(1, "re-reading the %0d warm lines made %0d lookups and %0d misses, want %0d and 0",
             WARM_D, n_lookup_d - dl0, n_fill_launch - fl0, WARM_D);

    dl0 = n_lookup_d; fl0 = n_fill_launch;
    for (k = 1; k <= STREAM; k = k + 1) d_access(32'(k * 32'h2000), 1'b0, 1'b0, 1'b1);
    if (n_lookup_d - dl0 != STREAM || n_fill_launch - fl0 != STREAM)
      $fatal(1, "the D-cache's miss stream made %0d lookups and %0d misses, want %0d and %0d",
             n_lookup_d - dl0, n_fill_launch - fl0, STREAM, STREAM);

    if (n_fill_launch != WARM_D + STREAM)
      $fatal(1, "the D-cache launched %0d 4-dword fill reads, want %0d",
             n_fill_launch, WARM_D + STREAM);
    if (n_lookup_d != 2 * WARM_D + STREAM)
      $fatal(1, "the D-cache made %0d lookups, want %0d", n_lookup_d, 2 * WARM_D + STREAM);

    fl0 = n_fill_launch; db0 = n_dbypass_launch;
    d_access(32'h000A_0000, 1'b0, 1'b1, 1'b1);
    if (n_fill_launch != fl0 || (n_dbypass_launch - db0) != 1)
      $fatal(1, "an uncacheable D-cache read launched %0d fills and %0d bypass reads, want 0 and 1",
             n_fill_launch - fl0, n_dbypass_launch - db0);

    fl0 = n_fill_launch; dw0 = n_dwr_launch;
    d_access(PROTMEM, 1'b1, 1'b0, 1'b0);
    if (n_fill_launch != fl0 || n_dwr_launch != dw0)
      $fatal(1, "a protection-fault write launched %0d fills and %0d mem writes, want 0 and 0",
             n_fill_launch - fl0, n_dwr_launch - dw0);

    il0 = n_lookup_i; ifl0 = n_ifill_launch;
    for (k = 0; k < WARM_I; k = k + 1) i_access(32'(k * 16));
    if (n_lookup_i - il0 != WARM_I || n_ifill_launch - ifl0 != WARM_I)
      $fatal(1, "the I-cache's first pass over %0d cold lines made %0d lookups and %0d misses",
             WARM_I, n_lookup_i - il0, n_ifill_launch - ifl0);
    il0 = n_lookup_i; ifl0 = n_ifill_launch;
    for (k = 0; k < WARM_I; k = k + 1) i_access(32'(k * 16));
    if (n_lookup_i - il0 != WARM_I || n_ifill_launch != ifl0)
      $fatal(1, "re-fetching the %0d warm lines made %0d lookups and %0d misses, want %0d and 0",
             WARM_I, n_lookup_i - il0, n_ifill_launch - ifl0, WARM_I);
    il0 = n_lookup_i; ifl0 = n_ifill_launch;
    for (k = 1; k <= STREAM; k = k + 1) i_access(32'(k * 32'h2000));
    if (n_lookup_i - il0 != STREAM || n_ifill_launch - ifl0 != STREAM)
      $fatal(1, "the I-cache's miss stream made %0d lookups and %0d misses, want %0d and %0d",
             n_lookup_i - il0, n_ifill_launch - ifl0, STREAM, STREAM);
    if (n_ifill_launch != WARM_I + STREAM)
      $fatal(1, "the I-cache launched %0d 4-dword fill reads, want %0d",
             n_ifill_launch, WARM_I + STREAM);
    if (n_lookup_i != 2 * WARM_I + STREAM)
      $fatal(1, "the I-cache made %0d lookups, want %0d", n_lookup_i, 2 * WARM_I + STREAM);

    ifl0 = n_ifill_launch; iul0 = n_iunc_launch;
    i_cache_enable = 1'b0;
    i_access(32'h000A_4000);
    i_cache_enable = 1'b1;
    if (n_ifill_launch != ifl0 || (n_iunc_launch - iul0) != 1)
      $fatal(1, "the uncacheable fetch launched %0d cacheable fills and %0d uncached line reads, want 0 and 1",
             n_ifill_launch - ifl0, n_iunc_launch - iul0);
    // Re-fetching 0x000A_4000 with cache enabled must miss, proving the uncacheable fetch did not install a line.
    ifl0 = n_ifill_launch;
    i_access(32'h000A_4000);
    if (n_ifill_launch - ifl0 != 1)
      $fatal(1, "uncacheable fetch installed a line in the I-cache (cacheable re-fetch did not miss)");

    if (n_lookup_d != 2 * WARM_D + STREAM || n_lookup_i != 2 * WARM_I + STREAM + 1)
      $fatal(1, "final lookup totals are %0d (D) and %0d (I), want %0d and %0d",
             n_lookup_d, n_lookup_i, 2 * WARM_D + STREAM, 2 * WARM_I + STREAM + 1);

    $display("L1-COUNTERS d: lookups=%0d misses=%0d launches=%0d",
             n_lookup_d, n_fill_launch, n_fill_launch);
    $display("L1-COUNTERS i: lookups=%0d misses=%0d launches=%0d",
             n_lookup_i, n_ifill_launch, n_ifill_launch);
    // ==== VERDICT ====
    $display("TB_PC9821_L1_COUNTERS: PASS");
    $finish;
  end

  initial begin
    #2_000_000;
    $fatal(1, "the L1 counter bench did not finish in 2 ms of simulated time");
  end

endmodule
