`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_WDG_TRIGGER: The stall watchdog's trigger decision distinguishes the three states it must report, and the one it exists for is reachable: a request held outstanding and never completed for the window reports 'W', no request at all reports 'S', and an unbroken stream of completions reports the 'P' heartbeat, so the wedge the old `!z_valid` condition could never fire on is now the case a test drives.

module tb_pc9821_wdg_trigger;

  // ==== DUT ====
  localparam [31:0] STALL  = 32'd8;
  localparam [31:0] PERIOD = 32'd32;

  reg        clk = 1'b0;
  reg        reset = 1'b1;
  reg        cpu_run = 1'b0;
  reg        hold = 1'b0;
  reg        z_valid = 1'b0;
  reg        z_ready = 1'b0;
  wire [7:0] path;
  wire       start;

  pc9821_wdg_trigger #(
      .WDG_STALL (STALL),
      .WDG_PERIOD(PERIOD)
  ) dut (
      .clk(clk), .reset(reset), .cpu_run(cpu_run),
      .hold(hold), .z_valid(z_valid), .z_ready(z_ready),
      .path(path), .start(start)
  );

  // Max-parameter instance: 32'hFFFF_FFFF must NOT overflow 32-bit $clog2(WDG_STALL + 1) to 1 bit.
  wire [7:0] max_path;
  wire       max_start;
  pc9821_wdg_trigger #(
      .WDG_STALL (32'hFFFF_FFFF),
      .WDG_PERIOD(32'd4)
  ) dut_max (
      .clk(clk), .reset(reset), .cpu_run(cpu_run),
      .hold(hold), .z_valid(z_valid), .z_ready(z_ready),
      .path(max_path), .start(max_start)
  );

  localparam [7:0] W = 8'h57;
  localparam [7:0] S = 8'h53;
  localparam [7:0] P = 8'h50;

  integer errors = 0;
  integer i;

  always #5 clk = ~clk;

  task automatic check_int(input [511:0] what, input integer got, input integer want);
    begin
      if (got !== want) begin
        $display("  FAIL %s: got %0d, want %0d", what, got, want);
        errors = errors + 1;
      end else begin
        $display("  ok   %s = %0d", what, got);
      end
    end
  endtask

  task automatic check_byte(input [511:0] what, input [7:0] got, input [7:0] want);
    begin
      if (got !== want) begin
        $display("  FAIL %s: got %02x, want %02x", what, got, want);
        errors = errors + 1;
      end else begin
        $display("  ok   %s = %02x", what, got);
      end
    end
  endtask

  task automatic tick();
    begin
      @(posedge clk);
      #1;
    end
  endtask

  task automatic until_trigger(output [7:0] got_path, output integer cycles);
    integer guard;
    begin
      guard = 0;
      while (!start && guard < 500) begin
        tick();
        guard = guard + 1;
      end
      got_path = path;
      tick();
      if (path !== got_path) begin
        $display("  FAIL path changed between start cycle (%02x) and latched cycle (%02x)", got_path, path);
        errors = errors + 1;
      end
      cycles = guard;
      hold <= 1'b1;
      tick();
      hold <= 1'b0;
    end
  endtask

  task automatic idle_reset();
    begin
      reset <= 1'b1; cpu_run <= 1'b0; hold <= 1'b0; z_valid <= 1'b0; z_ready <= 1'b0;
      repeat (3) tick();
      reset <= 1'b0;
      tick();
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] got;
  integer   cyc;
  integer   early;
  reg       pend6;

  initial begin
    idle_reset();

    $display("check 1: a request held outstanding and never completed reports the wedge");
    cpu_run <= 1'b1;
    z_valid <= 1'b1;
    z_ready <= 1'b0;
    until_trigger(got, cyc);
    check_byte("wedged path byte W", got, W);
    check_int("the wedge fired at the window", cyc, STALL);
    idle_reset();

    $display("check 2: nothing fires before the window expires");
    cpu_run <= 1'b1;
    z_valid <= 1'b1;
    z_ready <= 1'b0;
    early = 0;
    repeat (STALL - 1) begin
      tick();
      if (start) early = early + 1;
    end
    check_int("triggers before the window expired", early, 0);
    idle_reset();

    $display("check 3: no request at all for the window reports idle");
    cpu_run <= 1'b1;
    z_valid <= 1'b0;
    until_trigger(got, cyc);
    check_byte("idle path byte S", got, S);
    idle_reset();

    $display("check 4: an unbroken stream of completions reports the heartbeat");
    cpu_run <= 1'b1;
    z_valid <= 1'b1;
    z_ready <= 1'b1;
    until_trigger(got, cyc);
    check_byte("heartbeat path byte P", got, P);
    check_int("the heartbeat fired at the period", cyc, PERIOD);
    idle_reset();

    $display("check 5: a stall coinciding with the heartbeat wins");
    cpu_run <= 1'b1;
    z_valid <= 1'b1;
    z_ready <= 1'b1;
    repeat (PERIOD - STALL) tick();
    z_ready <= 1'b0;
    until_trigger(got, cyc);
    check_byte("coincident path byte W", got, W);
    check_int("the coincidence fired at the stall window", cyc, STALL);
    idle_reset();

    $display("check 6: completions inside the window never report a wedge");
    cpu_run <= 1'b1;
    pend6 = 0;
    for (i = 0; i < STALL * 4 + 1; i = i + 1) begin
      tick();
      if (pend6 && path == W) begin
        $display("  FAIL a wedge was reported while requests were completing");
        errors = errors + 1;
      end
      pend6 = start;
      z_valid  <= 1'b1;
      z_ready  <= ((i % 2) == 0);
    end
    idle_reset();

    $display("check 7: no trigger while the guest is not running");
    cpu_run <= 1'b0;
    z_valid <= 1'b1;
    z_ready <= 1'b0;
    repeat (PERIOD * 2) begin
      tick();
      if (start) begin
        $display("  FAIL the trigger fired with cpu_run low");
        errors = errors + 1;
      end
    end
    cpu_run <= 1'b1;
    until_trigger(got, cyc);
    check_byte("wedge after the guest starts W", got, W);
    check_int("the wedge after the guest starts fired at the full window", cyc, STALL);
    idle_reset();

    $display("check 8: reset initializes path to 'P' and hold freezes timers & path");
    check_byte("post-reset default path P", path, P);
    cpu_run <= 1'b1;
    z_valid <= 1'b1;
    z_ready <= 1'b0;
    repeat (STALL / 2) tick();
    hold <= 1'b1;
    repeat (PERIOD) begin
      tick();
      if (start) begin
        $display("  FAIL start asserted while hold=1");
        errors = errors + 1;
      end
      if (path !== P) begin
        $display("  FAIL path changed during hold: got %02x want %02x", path, P);
        errors = errors + 1;
      end
    end
    hold <= 1'b0;
    until_trigger(got, cyc);
    check_byte("post-hold wedge W", got, W);
    check_int("post-hold remaining stall cycles", cyc, STALL - (STALL / 2));
    idle_reset();

    $display("check 9: completion at exact stall boundary suppresses wedged/idle");
    cpu_run <= 1'b1;
    z_valid <= 1'b1;
    z_ready <= 1'b0;
    repeat (STALL - 1) tick();
    z_ready <= 1'b1; // completes on exact stalled cycle!
    tick();
    check_int("start suppressed by completion at stall boundary", start, 0);
    idle_reset();

    $display("check 10: idle beats period on coincidence");
    cpu_run <= 1'b1;
    z_valid <= 1'b1;
    z_ready <= 1'b1;
    repeat (PERIOD - STALL) tick();
    z_valid <= 1'b0;
    z_ready <= 1'b0;
    until_trigger(got, cyc);
    check_byte("coincident idle>period byte S", got, S);
    check_int("coincident idle>period cycles", cyc, STALL);
    idle_reset();

    $display("check 11: max WDG_STALL=0xFFFFFFFF keeps WDG_PERIOD=4 heartbeat alive without false wedge");
    cpu_run <= 1'b1;
    z_valid <= 1'b1;
    z_ready <= 1'b0;
    repeat (4) tick();
    check_int("max-stall instance fires period heartbeat at 4", max_start, 1);
    check_byte("max-stall instance reports P (not W)", max_path, P);
    idle_reset();

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_WDG_TRIGGER: %0d check(s) failed", errors);
    $display("TB_PC9821_WDG_TRIGGER: PASS");
    $finish;
  end

  initial begin
    #1_000_000;
    $fatal(1, "the watchdog trigger bench did not finish in 1 ms of simulated time");
  end

endmodule
