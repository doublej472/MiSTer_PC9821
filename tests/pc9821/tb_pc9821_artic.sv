`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ARTIC: standalone pc9821_artic 307.2 kHz Bresenham timestamp counter, tested purely on public ports: runs at 307.2 kHz within one tick at both 50 MHz and 90 MHz, exposes cnt[23:8] on hi, holds cnt and hi atomically frozen across the 0x00FFFF to 0x010000 carry without tearing, releases a single deferred tick on freeze deassertion, folds a deferred tick and a coincident fresh tick (+2) in one cycle, and zeros both counter and fractional phase on a 1-cycle soft_reboot pulse.

module tb_pc9821_artic;
  localparam integer HZ50 = 50_000_000;
  localparam integer HZ90 = 90_000_000;

  /* verilator lint_off PROCASSINIT */
  reg clk50 = 1'b0;
  always #(1e9 / HZ50 / 2) clk50 = ~clk50;

  reg clk90 = 1'b0;
  always #(1e9 / HZ90 / 2) clk90 = ~clk90;
  /* verilator lint_on PROCASSINIT */

  reg reset50       = 1'b1;
  reg soft_reboot50 = 1'b0;
  reg freeze50      = 1'b0;
  wire [31:0] cnt50;
  wire [15:0] hi50;

  reg reset90       = 1'b1;
  reg soft_reboot90 = 1'b0;
  reg freeze90      = 1'b0;
  wire [31:0] cnt90;
  wire [15:0] hi90;

  // Parameter-extreme instances: minimum valid clock (307200 Hz -> 1 tick/clk) and maximum
  // 32-bit unsigned clock (32'hFFFF_FFFF -> 1 tick per ~13981 clocks, fails pre-fix signed GCD!).
  reg reset_min = 1'b1;
  wire [31:0] cnt_min;
  wire [15:0] hi_min;
  reg reset_max = 1'b1;
  wire [31:0] cnt_max;
  wire [15:0] hi_max;

  // ==== DUT ====
  pc9821_artic #(.SYS_CLOCK_HZ(HZ50)) dut50 (
      .clk(clk50),
      .reset(reset50),
      .soft_reboot(soft_reboot50),
      .freeze(freeze50),
      .cnt(cnt50),
      .hi(hi50)
  );

  pc9821_artic #(.SYS_CLOCK_HZ(HZ90)) dut90 (
      .clk(clk90),
      .reset(reset90),
      .soft_reboot(soft_reboot90),
      .freeze(freeze90),
      .cnt(cnt90),
      .hi(hi90)
  );

  pc9821_artic #(.SYS_CLOCK_HZ(32'd307200)) dut_min (
      .clk(clk50),
      .reset(reset_min),
      .soft_reboot(1'b0),
      .freeze(1'b0),
      .cnt(cnt_min),
      .hi(hi_min)
  );

  pc9821_artic #(.SYS_CLOCK_HZ(32'hFFFF_FFFF)) dut_max (
      .clk(clk50),
      .reset(reset_max),
      .soft_reboot(1'b0),
      .freeze(1'b0),
      .cnt(cnt_max),
      .hi(hi_max)
  );

  // ==== CHECKS ====
  integer errors = 0;

  task automatic check_cond(input bit cond, input string msg);
    begin
      if (!cond) begin
        $display("FAIL: %0s @ %0t", msg, $time);
        errors = errors + 1;
      end
    end
  endtask

  // Independent 90 MHz rate check thread.
  reg done90 = 1'b0;
  initial begin : proc_90
    reg [31:0] c0, c1;
    integer d90;
    repeat (5) @(posedge clk90);
    @(negedge clk90);
    reset90 = 1'b0;
    @(posedge clk90); #1;
    check_cond(cnt90 === 32'd0 && hi90 === 16'd0, "90 MHz: non-zero after reset");
    c0 = cnt90;
    // 2 ms at 90 MHz = 180,000 cycles -> 614.4 ticks.
    repeat (180_000) @(posedge clk90);
    #1;
    c1  = cnt90;
    d90 = c1 - c0;
    $display("  90 MHz: 180000 cycles -> delta=%0d ticks (expected 614..615)", d90);
    check_cond(d90 >= 614 && d90 <= 615, "90 MHz: rate outside 307.2 kHz tolerance");
    check_cond(hi90 === cnt90[23:8], "90 MHz: hi != cnt[23:8]");
    done90 = 1'b1;
  end

  // Main 50 MHz check thread: rate, atomic 0x00FFFF->0x010000 freeze, R4 +2 merge, soft_reboot.
  initial begin : proc_50
    reg [31:0] c0, c1, c_pre, c_post;
    integer d50, k, cyc_to_next, waited;

    repeat (5) @(posedge clk50);
    @(negedge clk50);
    reset50 = 1'b0;
    @(posedge clk50); #1;
    check_cond(cnt50 === 32'd0 && hi50 === 16'd0, "50 MHz: non-zero after reset");

    // 1. 2 ms at 50 MHz = 100,000 cycles -> 614.4 ticks.
    c0 = cnt50;
    repeat (100_000) @(posedge clk50);
    #1;
    c1  = cnt50;
    d50 = c1 - c0;
    $display("  50 MHz: 100000 cycles -> delta=%0d ticks (expected 614..615)", d50);
    check_cond(d50 >= 614 && d50 <= 615, "50 MHz: rate outside 307.2 kHz tolerance");
    check_cond(hi50 === cnt50[23:8], "50 MHz: hi != cnt[23:8]");

    // 2. Advance naturally to cnt50 == 32'h0000_FFFF (~10.57M more cycles) and verify atomic freeze across carry.
    waited = 0;
    while (cnt50 < 32'h0000_FFFF) begin
      @(posedge clk50);
      waited = waited + 1;
      if (waited > 11_000_000) begin
        check_cond(1'b0, "50 MHz: timed out waiting for 0x0000_FFFF");
        break;
      end
    end
    #1;
    check_cond(cnt50 === 32'h0000_FFFF && hi50 === 16'h00FF, "50 MHz: expected 0x0000_FFFF before carry");
    // Wait 100 cycles into the 162.76-cycle tick interval, then freeze for 100 cycles so carry lands mid-freeze.
    repeat (100) @(posedge clk50);
    @(negedge clk50);
    freeze50 = 1'b1;
    for (k = 0; k < 100; k = k + 1) begin
      @(posedge clk50);
      #1;
      check_cond(cnt50 === 32'h0000_FFFF && hi50 === 16'h00FF,
                 "50 MHz: cnt/hi changed during freeze across 0x00FFFF->0x010000 carry");
    end
    // Release freeze; deferred tick must commit on the very next rising edge.
    @(negedge clk50);
    freeze50 = 1'b0;
    @(posedge clk50);
    #1;
    check_cond(cnt50 === 32'h0001_0000 && hi50 === 16'h0100,
               "50 MHz: deferred 0x00FFFF->0x010000 carry did not commit on freeze release");
    $display("  50 MHz: atomic carry freeze passed (0x0000FFFF -> 0x00010000, hi=0x%04x)", hi50);

    // 3. R4 coincident deferred + fresh tick (+2 in one cycle).
    // Synchronize to a fresh tick edge, wait 120 cycles, freeze so tick A lands ~42 cycles later while frozen,
    // and release on the exact cycle tick B fires (120 + off == ~325..326 cycles -> off in 200..210).
    begin : r4_coincident
      integer off;
      reg     saw_plus2;
      saw_plus2 = 1'b0;
      for (off = 200; off <= 210 && !saw_plus2; off = off + 1) begin
        c_pre = cnt50;
        while (cnt50 == c_pre) @(posedge clk50);
        repeat (120) @(posedge clk50);
        @(negedge clk50);
        freeze50 = 1'b1;
        c_pre = cnt50;
        repeat (off) @(posedge clk50);
        @(negedge clk50);
        freeze50 = 1'b0;
        @(posedge clk50);
        #1;
        c_post = cnt50;
        if (c_post == c_pre + 32'd2) saw_plus2 = 1'b1;
        else if (c_post != c_pre + 32'd1) begin
          $display("FAIL: R4 freeze release jump=%0d (expected +1 or +2)", c_post - c_pre);
          errors = errors + 1;
        end
      end
      check_cond(saw_plus2, "50 MHz: never observed R4 coincident deferred+fresh +2 jump");
      $display("  50 MHz: R4 coincident deferred+fresh +2 merge verified");
    end

    // 4. soft_reboot zeros counter and fractional phase, and counter resumes at 307.2 kHz.
    check_cond(cnt50 != 32'd0, "50 MHz: counter was already zero before soft_reboot");
    @(negedge clk50);
    soft_reboot50 = 1'b1;
    @(posedge clk50);
    #1;
    check_cond(cnt50 === 32'd0 && hi50 === 16'd0, "50 MHz: soft_reboot did not zero cnt/hi");
    @(negedge clk50);
    soft_reboot50 = 1'b0;
    repeat (10_000) @(posedge clk50);
    #1;
    // 10,000 cycles at 50 MHz = 61.44 ticks.
    check_cond(cnt50 >= 32'd61 && cnt50 <= 32'd62, "50 MHz: counter did not resume at 307.2 kHz after soft_reboot");
    $display("  50 MHz: soft_reboot zeroed counter and resumed (cnt=%0d after 10000 cycles)", cnt50);

    // 5. Parameter extremes (FAIL-FIRST on 32'hFFFF_FFFF signed GCD overflow):
    //    - SYS_CLOCK_HZ = 307200: 1 tick per clock -> 100 cycles yields cnt == 100.
    //    - SYS_CLOCK_HZ = 32'hFFFF_FFFF: 307200 / 4294967295 ticks/clk -> 28,000 cycles yields 2 ticks.
    @(negedge clk50);
    reset_min = 1'b0;
    reset_max = 1'b0;
    repeat (100) @(posedge clk50);
    #1;
    check_cond(cnt_min === 32'd100, $sformatf("307200 Hz: expected 100 ticks in 100 cycles, got %0d", cnt_min));
    repeat (27_900) @(posedge clk50);
    #1;
    // 28,000 * 307200 / 4294967295 = 2.0027 ticks -> expect 2 ticks.
    check_cond(cnt_max === 32'd2, $sformatf("0xFFFFFFFF Hz (FAIL-FIRST): expected 2 ticks in 28000 cycles, got %0d", cnt_max));
    $display("  extremes: 307200 Hz cnt=%0d, 0xFFFFFFFF Hz cnt=%0d", cnt_min, cnt_max);

    while (!done90) @(posedge clk50);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ARTIC: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_ARTIC: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_ARTIC: TIMEOUT");
  end
endmodule
