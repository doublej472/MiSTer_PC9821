`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_DCR_RESET_EDGE: pc9821_disk_change_reset enforces its synchronous-reset and R3/R4 swap-collision contracts purely at public ports: holding img_mounted[0] across synchronous reset release (or asserting it on the first cycle after reset deasserts) produces zero spurious reset_req pulses; a bank-1 HDD2 swap colliding with reset_go on the exact same cycle asserts hdd_quiet[1] and holds it until reset_out drops (and a second swap colliding with release_now holds hdd_quiet[1] high); a between-clock glitch on reset is ignored so a subsequent img_mounted[0] rise still pulses reset_req once; and floppy hot-swap (img_mounted[1]) never pulses reset_req or asserts hdd_quiet.
`default_nettype none

module tb_pc9821_dcr_reset_edge;
  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg        reset         = 1'b1;
  reg  [1:0] img_mounted   = 2'b00;
  reg        pack_loaded   = 1'b0;
  reg        hdd1_mounted  = 1'b0;
  reg        ide_bank1_hdd = 1'b0;
  reg        reset_go      = 1'b0;
  reg        reset_out     = 1'b0;
  wire       reset_req;
  wire [1:0] hdd_quiet;

  // ==== DUT ====
  pc9821_disk_change_reset dut (
      .clk          (clk),
      .reset        (reset),
      .img_mounted  (img_mounted),
      .pack_loaded  (pack_loaded),
      .hdd1_mounted (hdd1_mounted),
      .ide_bank1_hdd(ide_bank1_hdd),
      .reset_go     (reset_go),
      .reset_out    (reset_out),
      .reset_req    (reset_req),
      .hdd_quiet    (hdd_quiet)
  );

  // ==== CHECKS ====
  integer fails    = 0;
  reg     counting = 1'b0;
  integer pulses   = 0;

  always @(posedge clk) begin
    if (counting && reset_req) pulses = pulses + 1;
  end

  task automatic check(input bit ok, input string what);
    if (!ok) begin
      $display("TB_PC9821_DCR_RESET_EDGE: FAIL %s", what);
      fails = fails + 1;
    end
  endtask

  initial begin
    // ---- 1a. Synchronous reset held while img_mounted[0] is high, then released -> 0 spurious reset_req
    reset       = 1'b1;
    pack_loaded = 1'b1;
    img_mounted = 2'b01;
    repeat (6) @(negedge clk);
    pulses   = 0;
    counting = 1'b1;
    reset    = 1'b0;
    repeat (8) @(negedge clk);
    counting = 1'b0;
    check(pulses == 0, "1a: img_mounted[0] held across reset release must emit 0 reset_req pulses");
    check(hdd_quiet == 2'b00, "1a: img_mounted[0] held across reset release must keep hdd_quiet=00");

    // ---- 1b. img_mounted[0] rising on the very first cycle after reset deasserts (!armed) is absorbed
    img_mounted = 2'b00;
    reset       = 1'b1;
    repeat (4) @(negedge clk);
    pulses      = 0;
    counting    = 1'b1;
    reset       = 1'b0;
    img_mounted = 2'b01; // asserted on first non-reset clock edge while !armed
    repeat (6) @(negedge clk);
    counting    = 1'b0;
    check(pulses == 0, "1b: img_mounted[0] on first cycle after reset release (!armed) must be absorbed");
    check(hdd_quiet == 2'b00, "1b: absorbed mount on !armed must keep hdd_quiet=00");

    // Drop and re-mount now that module is armed -> 1 reset_req pulse and hdd_quiet[0] asserted.
    img_mounted = 2'b00;
    repeat (2) @(negedge clk);
    pulses      = 0;
    counting    = 1'b1;
    img_mounted = 2'b01;
    @(negedge clk);
    check(hdd_quiet == 2'b01, "1c: armed img_mounted[0] rise must assert hdd_quiet[0]");
    reset_go  = 1'b1;
    reset_out = 1'b1;
    @(negedge clk);
    reset_go  = 1'b0;
    @(negedge clk);
    reset_out = 1'b0;
    repeat (2) @(negedge clk);
    counting    = 1'b0;
    img_mounted = 2'b00;
    check(pulses == 1, "1c: armed img_mounted[0] rise must emit 1 reset_req pulse");
    check(hdd_quiet == 2'b00, "1c: hdd_quiet[0] must clear after reset_go/reset_out finish");

    // ---- 2a. swap (hdd1_mounted rise with ide_bank1_hdd=1) colliding with reset_go=1 on exact same cycle
    // First enable ide_bank1_hdd and clear its bank-switch quiet window.
    @(negedge clk);
    ide_bank1_hdd = 1'b1;
    @(negedge clk);
    reset_go  = 1'b1;
    reset_out = 1'b1;
    @(negedge clk);
    reset_go  = 1'b0;
    @(negedge clk);
    reset_out = 1'b0;
    repeat (3) @(negedge clk);
    check(hdd_quiet == 2'b00, "2a precondition: hdd_quiet must be 00 before collision");

    // Now collide hdd1_mounted rise (swap[1]=1) with reset_go=1 on the EXACT same posedge clk.
    pulses       = 0;
    counting     = 1'b1;
    hdd1_mounted = 1'b1;
    reset_go     = 1'b1;
    reset_out    = 1'b0;
    @(negedge clk); // posedge sampled swap[1]=1 & reset_go=1 -> quiet[1]<=1, taken[1]<=1
    check(hdd_quiet[1] === 1'b1, "2a: hdd_quiet[1] must assert after swap+reset_go collision");
    // Platform reset_out rises on the cycle after reset_go (matching reset_sync_r).
    reset_go  = 1'b0;
    reset_out = 1'b1;
    repeat (5) begin
      @(negedge clk);
      check(hdd_quiet[1] === 1'b1, "2a: hdd_quiet[1] must remain high while reset_out is asserted");
    end
    // Drop reset_out: since taken[1] was latched on the collision cycle, hdd_quiet[1] must release now.
    reset_out = 1'b0;
    @(negedge clk);
    check(hdd_quiet[1] === 1'b0, "2a: hdd_quiet[1] must clear once reset_out drops");
    counting     = 1'b0;
    hdd1_mounted = 1'b0;
    repeat (2) @(negedge clk);
    check(pulses == 1, "2a: swap+reset_go collision must emit 1 reset_req pulse");

    // ---- 2b. Back-to-back swap colliding with release_now (reset_go=0): quiet stays 1, clears old taken
    @(negedge clk);
    hdd1_mounted = 1'b1;
    @(negedge clk);
    hdd1_mounted = 1'b0;
    reset_go     = 1'b1;
    reset_out    = 1'b1;
    @(negedge clk);
    reset_go     = 1'b0;
    // Now quiet[1]=1, taken[1]=1. Drop reset_out while simultaneously issuing a new hdd1_mounted rise!
    reset_out    = 1'b0;
    hdd1_mounted = 1'b1;
    @(negedge clk);
    check(hdd_quiet[1] === 1'b1, "2b: swap colliding with release_now must keep hdd_quiet[1]=1");
    // With reset_go=0, old taken must have been cleared by ~swap so hdd_quiet[1] stays 1 while reset_out=0!
    hdd1_mounted = 1'b0;
    repeat (3) @(negedge clk);
    check(hdd_quiet[1] === 1'b1, "2b: new swap must hold hdd_quiet[1]=1 until its own reset_go arrives");
    // Now deliver its reset_go/reset_out and verify release.
    reset_go  = 1'b1;
    reset_out = 1'b1;
    @(negedge clk);
    reset_go  = 1'b0;
    @(negedge clk);
    reset_out = 1'b0;
    @(negedge clk);
    check(hdd_quiet[1] === 1'b0, "2b: hdd_quiet[1] must clear after second swap's reset completes");

    // ---- 3. Between-clock glitch on reset leaves reset_req functional on immediate next img_mounted[0] rise
    img_mounted = 2'b00;
    repeat (2) @(negedge clk);
    @(posedge clk);
    #1;
    reset = 1'b1;
    #2;
    reset = 1'b0;
    #2; // now at negedge clk (t+5), strictly before next posedge clk (t+10)
    pulses      = 0;
    counting    = 1'b1;
    img_mounted = 2'b01;
    repeat (4) @(negedge clk);
    img_mounted = 2'b00;
    repeat (2) @(negedge clk);
    counting    = 1'b0;
    check(pulses == 1, "3: between-clock reset glitch must not suppress immediate next img_mounted[0] reset_req");
    check(hdd_quiet[0] === 1'b1, "3: between-clock reset glitch must not suppress hdd_quiet[0]");
    // Clear hdd_quiet[0].
    reset_go  = 1'b1;
    reset_out = 1'b1;
    @(negedge clk);
    reset_go  = 1'b0;
    @(negedge clk);
    reset_out = 1'b0;
    @(negedge clk);
    check(hdd_quiet == 2'b00, "3: hdd_quiet[0] must clear cleanly after reset");

    // ---- 4. Floppy hot-swap (img_mounted[1]) never pulses reset_req or asserts hdd_quiet
    pulses   = 0;
    counting = 1'b1;
    repeat (4) begin
      img_mounted = 2'b10;
      repeat (3) @(negedge clk);
      check(hdd_quiet == 2'b00, "4: floppy mount must not assert hdd_quiet");
      img_mounted = 2'b00;
      repeat (2) @(negedge clk);
    end
    counting = 1'b0;
    check(pulses == 0, "4: floppy hot-swap (img_mounted[1]) must emit 0 reset_req pulses");

    // ==== VERDICT ====
    if (fails != 0) $fatal(1, "TB_PC9821_DCR_RESET_EDGE: FAIL (%0d)", fails);
    $display("TB_PC9821_DCR_RESET_EDGE: PASS");
    $finish;
  end

  initial begin
    #10_000_000;
    $fatal(1, "TB_PC9821_DCR_RESET_EDGE: TIMEOUT");
  end
endmodule

`default_nettype wire
