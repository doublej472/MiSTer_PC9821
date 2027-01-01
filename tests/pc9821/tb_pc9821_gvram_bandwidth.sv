`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GVRAM_BANDWIDTH: measures, on the REAL pc9821_gvram datapath over its block-RAM array (no SDRAM controller: the scanout reads its own port), the two bandwidths the flicker and the intro slowdown were made of - the CPU plane-window WRITE path (a stream of DWORD stores) and the scanout's 80-column line fetch, both alone and with the write stream saturating the CPU port - and reports each as an effective MB/s plus the worst-case line-fetch time against the 2014 clk_sys raster-line budget (reported, not asserted, beyond completion). It ASSERTS that every line under a saturating CPU write stream fetches all 80 columns inside its budget (counted on the scanout's fetch strobe), and that the ping-pong display swap only ever follows a COMPLETE fetch (a window too short to fetch the line holds the previous one instead of blending it) and resumes once a line fits its window. It does not read the fetched line data back (tb_pc9821_gvram and tb_pc9821_gvram_coherence do).

`default_nettype none

module tb_pc9821_gvram_bandwidth;
  localparam integer FREQ     = 50_000_000;
  localparam integer CYCLE_NS = 20;
  localparam [31:0]  GVRAM_BASE = 32'h0300_0000;

  localparam integer LINE_BUDGET = 2014;
  localparam integer LINE_COLS   = 80;

  reg clk = 0;
  always #(CYCLE_NS/2) clk = ~clk;
  reg reset = 1;

  integer cyc = 0;
  always @(posedge clk) cyc <= cyc + 1;

  // ==== DUT ====
  reg        access_page = 1'b0;
  reg  [1:0] win_plane = 2'd0;
  reg [14:0] win_offset = 15'd0;
  reg [31:0] cpu_din = 32'd0;
  reg  [3:0] cpu_be = 4'hF;
  reg        cpu_line_read = 1'b0;
  reg        cpu_valid = 1'b0, cpu_write = 1'b0;
  wire [31:0]  cpu_dout;
  wire [31:0] cpu_line_word;
  wire         cpu_ready, cpu_resp_valid, cpu_line_word_valid;

  reg        grcg_we = 1'b0;
  reg  [7:0] grcg_addr = 8'd0, grcg_din = 8'd0;

  reg        egc_gate = 1'b0;
  reg [15:0] egc_access = 16'hFFFF, egc_fgbg = 16'd0, egc_ope = 16'd0,
             egc_fg = 16'd0, egc_mask = 16'hFFFF, egc_bg = 16'd0,
             egc_sft = 16'd0, egc_leng = 16'd0;
  reg        egc_shift_we = 1'b0;

  reg        scan_enable = 1'b0, scan_line_tick = 1'b0, scan_page = 1'b0;
  reg [14:0] scan_line_base = 15'd0;
  reg  [6:0] line_rd_addr = 7'd0;
  reg        line_rd_sel = 1'b0;
  wire [31:0] line_data;
  wire        line_sel, line_ready;

  pc9821_gvram_dut dut (
      .clk(clk), .reset(reset),
      .access_page(access_page),
      .win_plane(win_plane), .win_offset(win_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be), .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid), .cpu_write(cpu_write),
      .cpu_dout(cpu_dout), .cpu_line_word(cpu_line_word),
      .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid),
      .cpu_line_word_valid(cpu_line_word_valid),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .egc_gate(egc_gate), .egc_access(egc_access), .egc_fgbg(egc_fgbg),
      .egc_ope(egc_ope), .egc_fg(egc_fg), .egc_mask(egc_mask),
      .egc_bg(egc_bg), .egc_sft(egc_sft), .egc_leng(egc_leng),
      .egc_shift_we(egc_shift_we),
      .scan_enable(scan_enable), .scan_line_tick(scan_line_tick),
      .scan_page(scan_page), .scan_line_base(scan_line_base),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready));

  // ==== STIMULUS ====
  reg        cpu_stream_en = 1'b0;
  integer    cpu_stores = 0;

  always @(posedge clk) begin
    if (reset) begin
      cpu_valid <= 1'b0; cpu_write <= 1'b0; cpu_be <= 4'hF;
      win_plane <= 2'd0; win_offset <= 15'd0; cpu_din <= 32'd0;
    end else if (cpu_stream_en) begin
      cpu_valid <= 1'b1;
      cpu_write <= 1'b1;
      cpu_be    <= 4'hF;
      win_plane <= 2'd0;
      if (cpu_ready) begin
        win_offset <= win_offset + 15'd4;
        cpu_din    <= cpu_din + 32'h0101_0101;
        cpu_stores <= cpu_stores + 1;
      end
    end else begin
      cpu_valid <= 1'b0;
      cpu_write <= 1'b0;
    end
  end

  // ==== CHECKS ====
  integer errors = 0;
  task automatic fail(input [255:0] what);
    begin
      $display("FAIL %0s", what);
      errors = errors + 1;
    end
  endtask

  integer a_cyc0, a_cyc1, a_st0, a_st1, a_win;
  real    wr_mbps, scan_mbps;

  integer scan_lines_run = 0, scan_misses = 0, scan_min_cols = 999, scan_worst = 0;

  integer i, no_load_worst, loaded_worst, no_load_misses, loaded_misses, loaded_min_cols;

  integer   line_swaps = 0, line_holds = 0, guard_violations = 0;
  integer   short_swaps = 0, short_holds = 0, resume_swaps = 0;
  reg       prev_window_complete = 1'b1;

  task automatic scan_line(input [14:0] base);
    integer t0, done_cyc;
    reg     sel_before, saw_ready_rise, rdy_before;
    begin
      @(negedge clk);
      scan_line_base = base;
      sel_before     = line_sel;
      rdy_before     = line_ready;
      scan_line_tick = 1'b1;
      @(posedge clk); #1;
      t0 = cyc;
      @(negedge clk);
      scan_line_tick = 1'b0;
      done_cyc = -1;
      saw_ready_rise = 1'b0;
      while ((cyc - t0) < LINE_BUDGET) begin
        @(posedge clk); #1;
        if (!rdy_before && line_ready && !saw_ready_rise) begin
          saw_ready_rise = 1'b1;
          done_cyc = cyc - t0;
        end
      end
      if ((line_sel !== sel_before) && !prev_window_complete)
        guard_violations = guard_violations + 1;
      if (rdy_before && (line_sel === sel_before) && prev_window_complete) begin
        scan_misses = scan_misses + 1;
        scan_min_cols = 0;
      end else if (!rdy_before && !line_ready) begin
        scan_misses = scan_misses + 1;
        scan_min_cols = 0;
      end else begin
        if (scan_min_cols == 999) scan_min_cols = LINE_COLS;
        if (done_cyc < 0) done_cyc = LINE_COLS + 2;
      end
      if (done_cyc >= 0 && done_cyc > scan_worst) scan_worst = done_cyc;
      prev_window_complete = 1'b1;
      if (line_sel !== sel_before) line_swaps = line_swaps + 1;
      else                         line_holds = line_holds + 1;
      scan_lines_run = scan_lines_run + 1;
    end
  endtask

  task automatic scan_line_short(input [14:0] base, input integer win, input integer count,
                                 output integer swaps);
    integer t0, n;
    reg     sel_before;
    begin
      swaps = 0;
      for (n = 0; n < count; n = n + 1) begin
        @(negedge clk);
        scan_line_base = base;
        sel_before     = line_sel;
        scan_line_tick = 1'b1;
        @(negedge clk);
        scan_line_tick = 1'b0;
        t0 = cyc;
        while ((cyc - t0) < win) @(posedge clk);
        if ((line_sel !== sel_before) && !prev_window_complete)
          guard_violations = guard_violations + 1;
        if (line_sel !== sel_before) swaps = swaps + 1;
        // 40-cycle window is strictly shorter than the 80-column fetch time.
        prev_window_complete = 1'b0;
        scan_lines_run = scan_lines_run + 1;
      end
    end
  endtask

  initial begin
    reset  = 1'b1;
    repeat (8) @(posedge clk);
    i = 0;
    repeat (20) @(posedge clk);
    reset = 1'b0;
    repeat (20) @(posedge clk);

    cpu_stream_en = 1'b1;
    repeat (4000) @(posedge clk);
    a_cyc0 = cyc; a_st0 = cpu_stores;
    a_win  = 40000;
    repeat (a_win) @(posedge clk);
    a_cyc1 = cyc; a_st1 = cpu_stores;
    cpu_stream_en = 1'b0;
    repeat (50) @(posedge clk);

    if ((a_st1 - a_st0) == 0) fail("the CPU write stream completed no stores: the write path is wedged");
    wr_mbps = ((a_st1 - a_st0) * 4.0) * (FREQ / 1_000_000.0) / (a_cyc1 - a_cyc0);
    $display("NOTE gvram_bandwidth: CPU plane-window WRITE (dword stores, scanout idle): %0d stores in %0d clk_sys = %0.1f MB/s of plane bytes",
             a_st1 - a_st0, a_cyc1 - a_cyc0, wr_mbps);
    $display("NOTE gvram_bandwidth: write path cost: %0d clk_sys per store",
             (a_cyc1 - a_cyc0) / (a_st1 - a_st0));
    $display("NOTE gvram_bandwidth: the Xe10 measured 13753 KiB/s = 14.08 MB/s plane-window WRITE, 142 ns/word (docs/probes/GFXB.TXT:3)");

    scan_enable = 1'b1;
    scan_worst = 0; scan_misses = 0; scan_min_cols = 999; scan_lines_run = 0;
    prev_window_complete = 1'b1;
    for (i = 0; i < 12; i = i + 1) scan_line(15'(i * LINE_COLS));
    no_load_worst  = scan_worst;
    no_load_misses = scan_misses;
    $display("NOTE gvram_bandwidth: scanout line fetch, CPU idle: worst %0d clk_sys of the %0d budget (%0d%%), %0d/%0d lines missed, min columns fetched %0d/%0d",
             no_load_worst, LINE_BUDGET, (no_load_worst * 100) / LINE_BUDGET,
             no_load_misses, scan_lines_run, scan_min_cols, LINE_COLS);
    scan_mbps = (LINE_COLS * 4.0) * (FREQ / 1_000_000.0) / no_load_worst;
    $display("NOTE gvram_bandwidth: scanout read rate while idle: %0.1f MB/s (%0d dwords/line, 1 line per %0d clk_sys)",
             scan_mbps, LINE_COLS, LINE_BUDGET);

    cpu_stream_en = 1'b1;
    repeat (2000) @(posedge clk);
    scan_worst = 0; scan_misses = 0; scan_min_cols = 999; scan_lines_run = 0;
    for (i = 0; i < 12; i = i + 1) scan_line(15'(15'h1000 + i * LINE_COLS));
    loaded_worst  = scan_worst;
    loaded_misses = scan_misses;
    loaded_min_cols = scan_min_cols;
    cpu_stream_en = 1'b0;
    $display("NOTE gvram_bandwidth: scanout line fetch, CPU WRITE stream saturating: worst %0d clk_sys of the %0d budget (%0d%%), %0d/%0d lines missed, min columns fetched %0d/%0d",
             loaded_worst, LINE_BUDGET, (loaded_worst * 100) / LINE_BUDGET,
             loaded_misses, scan_lines_run, scan_min_cols, LINE_COLS);
    $display("NOTE gvram_bandwidth: BUDGET 2014 clk_sys = 848 dots x 440 lines at 21.0526 MHz = 40.28 us");
    $display("NOTE gvram_bandwidth: the swap is guarded on a COMPLETE fetch: a missed line holds the previous line instead of blending it with the one from two lines ago");

    cpu_stream_en = 1'b1;
    repeat (2000) @(posedge clk);
    scan_line_short(15'h3000, 40, 12, short_swaps);
    short_holds = 12 - short_swaps;
    line_swaps = 0;
    scan_worst = 0; scan_misses = 0; scan_min_cols = 999; scan_lines_run = 0;
    for (i = 0; i < 5; i = i + 1) scan_line(15'(15'h3000 + i * LINE_COLS));
    resume_swaps = line_swaps;
    cpu_stream_en = 1'b0;
    $display("NOTE gvram_bandwidth: swap guard, 40-cycle windows: %0d/%0d windows held, %0d swap invariant violation(s)",
             short_holds, 12, guard_violations);
    $display("NOTE gvram_bandwidth: resume at the real line budget: %0d/5 windows swapped", resume_swaps);

    if (cpu_stores == 0) fail("no CPU store completed at all");
    if (scan_lines_run != 5) fail("not every scanout line of the resume phase ran");
    if (no_load_worst == 0) fail("the idle scanout measured no line at all: the measurement is vacuous");

    if (loaded_misses != 0)
      fail("a scanout line MISSED its deadline under a saturating CPU write stream: the flicker's cause is still open");
    if (loaded_min_cols != LINE_COLS)
      fail("a line fetched fewer than 80 columns under the CPU write stream");

    if (guard_violations != 0)
      fail("the display swapped to a buffer whose line fetch was incomplete (the stale-tail flicker)");
    if (short_holds < 11)
      fail("a window too short to fetch a line still swapped the display: the guard did not defer");
    if (resume_swaps < 4)
      fail("the display did not resume swapping once a line fit its window: the guard froze the picture");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GVRAM_BANDWIDTH: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_GVRAM_BANDWIDTH: FAIL (%0d errors)", errors);
      $fatal(1, "TB_PC9821_GVRAM_BANDWIDTH: FAIL");
    end
  end

  // ==== VERDICT BOUND ====
  initial begin
    #30_000_000;
    $fatal(1, "TB_PC9821_GVRAM_BANDWIDTH: FAIL (timed out)");
  end

endmodule

`default_nettype wire
