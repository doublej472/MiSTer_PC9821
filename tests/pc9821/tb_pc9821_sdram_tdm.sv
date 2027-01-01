`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The time-sliced SDRAM schedule holds at 100 MHz: with a saturating z486 cache-line stream on requester 0 (4-dword read bursts and single-dword writes), the font/ROM line on requester 1, the 86-PCM on requester 2, and the GVRAM scanout's 80-dword line fetch on requester 3, the worst scanout line completes inside the 2014 clk_sys budget, the CPU sustains at least a 40 MB/s floor (a regression canary under the 56.1 MB/s it measures at CL3, not a requirement any reference sets), and the round-robin arbiter gives the scanout a bounded slot (no more than three other accepts between its own) where the fixed priority that stood there could not.

module tb_pc9821_sdram_tdm;
  localparam integer FREQ = 100_000_000;
  localparam integer CYCLE_NS = 10;
  localparam integer CAS = 3;
  localparam integer LINE_COLS = 80;
  localparam integer LINE_BUDGET_SYS = 2014;
  localparam integer LINE_BUDGET = LINE_BUDGET_SYS * 2;
  localparam integer CPU_BURST = 4;
  localparam integer SCAN_PACE = 15;
  localparam integer FONT_GAP = 100;
  localparam integer PCM_GAP = 2268;
  localparam integer WARMUP_LINES = 20;
  localparam integer MEAS_LINES = 200;
  localparam integer CPU_MIN_MBPS_NUM = 40;

  reg clk = 0;
  always #(CYCLE_NS/2) clk = ~clk;
  reg resetn = 0;
  reg run = 0;

  integer cyc = 0;
  always @(posedge clk) cyc <= cyc + 1;

  // ==== DUT ====
  wire        busy;
  reg  [1:0]  sdram_size = 2'd2;

  reg         cpu_valid = 0, cpu_wr = 0;
  reg  [26:0] cpu_addr = 0;
  reg  [31:0] cpu_din = 0;
  reg   [3:0] cpu_be = 4'hF;
  reg   [3:0] cpu_burst = CPU_BURST;
  wire        cpu_ready;
  wire [31:0] cpu_dout;
  wire        cpu_resp_valid, cpu_burst_done;

  reg         font_valid = 0, font_wr = 0;
  reg  [26:0] font_addr = 0;
  reg  [31:0] font_din = 0;
  reg   [3:0] font_be = 4'hF;
  reg   [3:0] font_burst = 4'd1;
  wire        font_ready;
  wire [31:0] font_dout;
  wire        font_resp_valid, font_burst_done;

  reg         pcm_valid = 0, pcm_wr = 0;
  reg  [26:0] pcm_addr = 0;
  reg  [31:0] pcm_din = 0;
  reg   [3:0] pcm_be = 4'hF;
  reg   [3:0] pcm_burst = 4'd1;
  wire        pcm_ready;
  wire [31:0] pcm_dout;
  wire        pcm_resp_valid, pcm_burst_done;

  reg         scan_valid = 0, scan_wr = 0;
  reg  [26:0] scan_addr = 0;
  reg  [31:0] scan_din = 0;
  reg   [3:0] scan_be = 4'hF;
  reg   [3:0] scan_burst = 4'd1;
  wire        scan_ready;
  wire [31:0] scan_dout;
  wire        scan_resp_valid, scan_burst_done;

  wire [15:0] DQ;
  wire [12:0] SDRAM_A;
  wire [1:0]  SDRAM_BA;
  wire [1:0]  SDRAM_DQM;
  wire        nWE, nRAS, nCAS, nCS, CKE;

  sdram #(
      .SYS_CLOCK_HZ(FREQ),
      .FAST_GRADE(1'b0)
  ) dut (
      .clk(clk), .resetn(resetn), .warm_reset(1'b0), .nce(1'b0), .refresh_allowed(1'b1),
      .busy(busy), .sdram_size(sdram_size),
      .valid0(cpu_valid), .ready0(cpu_ready), .wr0(cpu_wr), .addr0(cpu_addr),
      .din0(cpu_din),
      .din0_hi(32'd0), .dout0(cpu_dout), .resp_valid0(cpu_resp_valid),
      .be0(cpu_be), .burst_cnt0(cpu_burst), .burst_done0(cpu_burst_done),
      .valid1(font_valid), .ready1(font_ready), .wr1(font_wr), .addr1(font_addr),
      .din1(font_din), .dout1(font_dout), .resp_valid1(font_resp_valid),
      .be1(font_be), .burst_cnt1(font_burst), .burst_done1(font_burst_done),
      .valid2(pcm_valid), .ready2(pcm_ready), .wr2(pcm_wr), .addr2(pcm_addr),
      .din2(pcm_din), .dout2(pcm_dout), .resp_valid2(pcm_resp_valid),
      .be2(pcm_be), .burst_cnt2(pcm_burst), .burst_done2(pcm_burst_done),
      .valid3(scan_valid), .ready3(scan_ready), .wr3(scan_wr), .addr3(scan_addr),
      .din3(scan_din), .dout3(scan_dout), .resp_valid3(scan_resp_valid),
      .be3(scan_be), .burst_cnt3(scan_burst), .burst_done3(scan_burst_done),
      .SDRAM_DQ(DQ), .SDRAM_A(SDRAM_A), .SDRAM_BA(SDRAM_BA), .SDRAM_DQM(SDRAM_DQM),
      .SDRAM_nWE(nWE), .SDRAM_nRAS(nRAS), .SDRAM_nCAS(nCAS), .SDRAM_nCS(nCS),
      .SDRAM_CKE(CKE)
  );

  // tREFI = 64 ms / 8192 rows (AS4C32M16SB datasheet).
  sdram_chip_model #(.CAS(CAS), .FREQ_HZ(FREQ), .GRADE(7), .REFRESH_INTERVAL(FREQ / 128_000)) chip (
      .clk(clk), .DQ(DQ), .A(SDRAM_A), .BA(SDRAM_BA),
      .nRAS(nRAS), .nCAS(nCAS), .nWE(nWE), .nCS(nCS)
  );

  // ==== CHECKS ====
  integer errors = 0;
  task automatic fail(input [1023:0] what);
    begin
      errors = errors + 1;
      $display("FAIL sdram_tdm: %0s (cycle %0d)", what, cyc);
    end
  endtask

  // ==== THE ARBITER'S PER-PORT RESPONSE CONTRACT ====
  reg     sat_all   = 1'b0;
  reg     sat_solo  = 1'b0;
  reg     sat_drain = 1'b0;
  reg  [6:0] sat_settle = 7'd64;
  wire    sat_run  = sat_all  && (sat_settle == 7'd0);
  wire    solo_run = sat_solo && (sat_settle == 7'd0);
  integer sat_acc  [0:3];
  integer sat_resp [0:3];
  integer sat_bdone[0:3];
  integer solo_accepts = 0, solo_gap = 0, solo_worst_gap = 0;

  always @(posedge clk) begin
    if (sat_all || sat_solo) begin
      if (sat_settle != 7'd0) sat_settle <= sat_settle - 7'd1;
    end else begin
      sat_settle <= 7'd64;
    end
  end

  always @(posedge clk) begin
    if (sat_run) begin
      if (cpu_ready)       sat_acc[0]   <= sat_acc[0]   + 1;
      if (cpu_resp_valid)  sat_resp[0]  <= sat_resp[0]  + 1;
      if (cpu_burst_done)  sat_bdone[0] <= sat_bdone[0] + 1;
      if (font_ready)      sat_acc[1]   <= sat_acc[1]   + 1;
      if (font_resp_valid) sat_resp[1]  <= sat_resp[1]  + 1;
      if (font_burst_done) sat_bdone[1] <= sat_bdone[1] + 1;
      if (pcm_ready)       sat_acc[2]   <= sat_acc[2]   + 1;
      if (pcm_resp_valid)  sat_resp[2]  <= sat_resp[2]  + 1;
      if (pcm_burst_done)  sat_bdone[2] <= sat_bdone[2] + 1;
      if (scan_ready)      sat_acc[3]   <= sat_acc[3]   + 1;
      if (scan_resp_valid) sat_resp[3]  <= sat_resp[3]  + 1;
      if (scan_burst_done) sat_bdone[3] <= sat_bdone[3] + 1;
    end
  end

  always @(posedge clk) begin
    if (resetn && solo_run) begin
      solo_gap <= solo_gap + 1;
      if (pcm_ready) begin
        solo_accepts <= solo_accepts + 1;
        if (solo_gap > solo_worst_gap) solo_worst_gap <= solo_gap;
        solo_gap <= 0;
      end
    end
  end

  reg [1:0]  arb_last_acc = 2'd0;
  reg        arb_seen     = 1'b0;
  integer    misroute_violations   = 0;
  integer    multi_resp_violations = 0;
  wire [3:0] any_ready = {scan_ready, pcm_ready, font_ready, cpu_ready};
  wire [3:0] resp_vec  = {scan_resp_valid, pcm_resp_valid, font_resp_valid, cpu_resp_valid};
  wire       any_resp  = |resp_vec;
  wire [1:0] acc_port  = cpu_ready ? 2'd0 : font_ready ? 2'd1 : pcm_ready ? 2'd2 : 2'd3;
  wire [1:0] resp_port = cpu_resp_valid ? 2'd0 : font_resp_valid ? 2'd1 :
                         pcm_resp_valid ? 2'd2 : 2'd3;
  always @(posedge clk) begin
    if (resetn) begin
      if (any_resp) begin
        if (!arb_seen || (resp_port != arb_last_acc))
          misroute_violations <= misroute_violations + 1;
        if (resp_vec != (4'b0001 << resp_port))
          multi_resp_violations <= multi_resp_violations + 1;
      end
      if (|any_ready) begin
        arb_last_acc <= acc_port;
        arb_seen     <= 1'b1;
      end
    end
  end

  integer cpu_accepts = 0;
  integer cpu_dwords  = 0;
  reg [1:0] cpu_phase = 0;
  always @(posedge clk) begin
    if (!resetn) begin
      cpu_valid <= 1'b0;
      cpu_phase <= 2'd0;
    end else if (sat_all || sat_solo) begin
      cpu_valid <= sat_run && !sat_drain;
      cpu_wr    <= 1'b0;
      cpu_burst <= 4'd1;
      if (cpu_ready) cpu_addr <= cpu_addr + 27'd4;
    end else begin
      cpu_valid <= run;
      if (cpu_ready) begin
        cpu_accepts <= cpu_accepts + 1;
        cpu_dwords  <= cpu_dwords + (cpu_wr ? 1 : CPU_BURST);
        cpu_addr    <= cpu_addr + 27'd64;
        cpu_phase   <= cpu_phase + 2'd1;
        cpu_wr      <= (cpu_phase == 2'd3);
      end
    end
  end

  integer font_accepts = 0;
  reg [15:0] font_gap = 0;
  always @(posedge clk) begin
    if (!resetn) begin
      font_valid <= 1'b0;
      font_gap   <= 16'd0;
    end else if (sat_all || sat_solo) begin
      font_valid <= sat_run && !sat_drain;
      font_wr    <= 1'b0;
      font_burst <= 4'd1;
      if (font_ready) font_addr <= font_addr + 27'd4;
    end else begin
      if (font_ready) begin
        font_valid   <= 1'b0;
        font_accepts <= font_accepts + 1;
      end
      if (font_gap == 0 && !font_valid && run) begin
        font_valid <= 1'b1;
        font_gap   <= FONT_GAP[15:0];
        font_addr  <= font_addr + 27'd4;
      end else if (font_gap != 0) begin
        font_gap <= font_gap - 16'd1;
      end
    end
  end

  integer pcm_accepts = 0;
  reg [15:0] pcm_gap = 0;
  always @(posedge clk) begin
    if (!resetn) begin
      pcm_valid <= 1'b0;
      pcm_gap   <= 16'd0;
    end else if (sat_all || sat_solo) begin
      pcm_valid <= (sat_run || solo_run) && !sat_drain;
      pcm_wr    <= 1'b0;
      pcm_burst <= 4'd1;
      if (pcm_ready) pcm_addr <= pcm_addr + 27'd4;
    end else begin
      if (pcm_ready) begin
        pcm_valid   <= 1'b0;
        pcm_accepts <= pcm_accepts + 1;
      end
      if (pcm_gap == 0 && !pcm_valid && run) begin
        pcm_valid <= 1'b1;
        pcm_gap   <= PCM_GAP[15:0];
        pcm_wr    <= ~pcm_wr;
        pcm_addr  <= pcm_addr + 27'd4;
      end else if (pcm_gap != 0) begin
        pcm_gap <= pcm_gap - 16'd1;
      end
    end
  end

  reg [7:0]  scan_col = 0;
  reg [7:0]  scan_col_q = 0;
  reg [3:0]  scan_pace = 0;
  reg        scan_line_active = 0;
  reg        scan_outstanding = 0;
  integer    scan_start_cyc = 0;
  integer    worst_line = 0;
  integer    lines_done = 0;
  integer    scan_accepts = 0;
  always @(posedge clk) begin
    if (!resetn) begin
      scan_valid       <= 1'b0;
      scan_col         <= 8'd0;
      scan_col_q       <= 8'd0;
      scan_pace        <= 4'd0;
      scan_line_active <= 1'b0;
      scan_outstanding <= 1'b0;
    end else if (sat_all || sat_solo) begin
      scan_valid <= sat_run && !sat_drain;
      scan_wr    <= 1'b0;
      scan_burst <= 4'd1;
      if (scan_ready) scan_addr <= scan_addr + 27'd4;
    end else begin
      if (scan_ready) begin
        scan_valid   <= 1'b0;
        scan_accepts <= scan_accepts + 1;
      end

      if (!scan_line_active) begin
        scan_line_active <= run;
        scan_col         <= 8'd0;
        scan_pace        <= 4'd0;
        scan_start_cyc   <= cyc;
      end else if ((scan_col != LINE_COLS) && (scan_pace == 4'd0) && !scan_valid && !scan_outstanding) begin
        scan_valid       <= 1'b1;
        scan_col_q       <= scan_col;
        scan_outstanding <= 1'b1;
        scan_pace        <= SCAN_PACE[3:0];
        scan_col         <= scan_col + 8'd1;
      end else if (scan_pace != 4'd0) begin
        scan_pace <= scan_pace - 4'd1;
      end

      if (scan_resp_valid) begin
        scan_outstanding <= 1'b0;
        if (scan_col_q == LINE_COLS - 8'd1) begin
          if ((cyc - scan_start_cyc) > worst_line) worst_line <= cyc - scan_start_cyc;
          lines_done       <= lines_done + 1;
          scan_line_active <= 1'b0;
        end
      end
    end
  end

  integer scan_wait_accepts = 0;
  integer worst_scan_slots  = 0;
  integer slot_violations   = 0;
  always @(posedge clk) begin
    if (resetn) begin
      if (scan_valid && !scan_ready) begin
        if (cpu_ready || font_ready || pcm_ready)
          scan_wait_accepts <= scan_wait_accepts + 1;
      end
      if (scan_ready) begin
        if (scan_wait_accepts > worst_scan_slots) worst_scan_slots <= scan_wait_accepts;
        if (scan_wait_accepts > 3) slot_violations <= slot_violations + 1;
        scan_wait_accepts <= 0;
      end
    end
  end

  real    cpu_mbps;
  integer cpu_dwords0, cyc0, cpu_dwords1, cyc1;
  integer guard;

  initial begin
    repeat (8) @(posedge clk);
    resetn = 1;

    guard = 0;
    while (busy && guard < 40000) begin
      @(posedge clk);
      guard = guard + 1;
    end
    if (busy) fail("the controller never left init");
    run = 1;

    guard = 0;
    while ((lines_done < WARMUP_LINES) && (guard < 4_000_000)) begin
      @(posedge clk);
      guard = guard + 1;
    end
    if (lines_done < WARMUP_LINES) fail("the scanout did not complete its warm-up lines");

    cpu_dwords0 = cpu_dwords;
    cyc0        = cyc;

    guard = 0;
    while ((lines_done < WARMUP_LINES + MEAS_LINES) && (guard < 40_000_000)) begin
      @(posedge clk);
      guard = guard + 1;
    end
    if (lines_done < WARMUP_LINES + MEAS_LINES)
      fail("the scanout did not complete the measurement lines");

    cpu_dwords1 = cpu_dwords;
    cyc1        = cyc;

    if (cyc1 == cyc0)
      cpu_mbps = 0.0;
    else
      cpu_mbps = (cpu_dwords1 - cpu_dwords0) * 4.0 * 100.0 / (cyc1 - cyc0);

    $display("NOTE sdram_tdm: %0d lines measured; worst line fetch %0d bench cycles = %0d clk_sys (budget %0d clk_sys, %0d bench cycles)",
             MEAS_LINES, worst_line, worst_line / 2, LINE_BUDGET_SYS, LINE_BUDGET);
    $display("NOTE sdram_tdm: CPU sustained %0.1f MB/s over %0d cycles (%0d dwords); worst scanout slot wait %0d other accept(s)",
             cpu_mbps, cyc1 - cyc0, cpu_dwords1 - cpu_dwords0, worst_scan_slots);
    $display("NOTE sdram_tdm: accepts per requester: cpu=%0d font=%0d pcm=%0d scan=%0d",
             cpu_accepts, font_accepts, pcm_accepts, scan_accepts);

    if (worst_line > LINE_BUDGET)
      fail("the worst scanout line fetch EXCEEDED the 2014 clk_sys line budget -- the schedule does not hold");
    if (cpu_mbps < CPU_MIN_MBPS_NUM)
      fail("the CPU fell below the 40 MB/s canary (it measures 56.1 MB/s at CL3) -- the schedule regressed");
    if (slot_violations != 0)
      fail("the scanout waited through more than three other accepts -- the arbiter is not a bounded rotation");
    if (worst_line == 0)
      fail("no scanout line completed: the measurement is vacuous");

    for (integer p = 0; p < 4; p = p + 1) begin
      sat_acc[p] = 0; sat_resp[p] = 0; sat_bdone[p] = 0;
    end
    sat_all = 1'b1;
    repeat (4000) @(posedge clk);
    sat_drain = 1'b1;
    repeat (200) @(posedge clk);
    sat_drain = 1'b0;
    sat_all   = 1'b0;
    for (integer p = 0; p < 4; p = p + 1) begin
      $display("NOTE sdram_tdm arbiter-contract: port %0d accepts=%0d resp=%0d burst_done=%0d",
               p, sat_acc[p], sat_resp[p], sat_bdone[p]);
      if (sat_acc[p] == 0)
        fail("a requester got no slot under all-four saturation: the arbiter is not rotating");
      else if (sat_resp[p] != sat_acc[p])
        fail("a port's resp_valid count does not equal its accept count (a response was dropped or misrouted)");
      else if (sat_bdone[p] != sat_acc[p])
        fail("a port's burst_done count does not equal its accept count");
    end

    solo_accepts = 0; solo_gap = 0; solo_worst_gap = 0;
    sat_solo = 1'b1;
    repeat (4000) @(posedge clk);
    sat_solo = 1'b0;
    repeat (100) @(posedge clk);
    $display("NOTE sdram_tdm arbiter-contract: solo (port 2 only) accepts=%0d worst gap=%0d cycles",
             solo_accepts, solo_worst_gap);
    if (solo_accepts < 40)
      fail("a lone requester was starved while the other three were idle");
    if (solo_worst_gap > 100)
      fail("a lone requester waited unboundedly while the other three were idle");

    $display("NOTE sdram_tdm arbiter-contract: misroute=%0d multi-responder=%0d (both must be 0)",
             misroute_violations, multi_resp_violations);
    if (misroute_violations != 0)
      fail("a response reached a port other than the one whose request was accepted");
    if (multi_resp_violations != 0)
      fail("more than one port answered in a single cycle");

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SDRAM_TDM: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_SDRAM_TDM: FAIL (%0d problems)", errors);
      $fatal(1, "the time-sliced SDRAM schedule did not hold");
    end
  end

  initial begin
    repeat (60_000_000) @(posedge clk);
    $fatal(1, "TB_PC9821_SDRAM_TDM: FAIL (the bench did not finish -- a request never completed)");
  end
endmodule
