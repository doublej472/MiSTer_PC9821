`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CPU_RESET_GATE: The CPU reset release waits for the SDRAM controller to leave its initialization sequence as well as for the platform hold, so an OSD reset - which keeps rom_ready and therefore cpu_run - holds the CPU for the whole re-run JEDEC initialization instead of releasing it 15 cycles later, and the release is synchronous: cpu_reset_n is still low on the clock the last condition clears and rises exactly two clocks after it, which is the difference between a machine that boots every time and one that boots sometimes.

module tb_pc9821_cpu_reset_gate;

  // ==== DUT ====
  localparam [3:0] HOLD = 4'd4;

  reg  clk = 1'b0;
  reg  reset = 1'b1;
  reg  cpu_run = 1'b0;
  reg  hps_apply_reset = 1'b0;
  reg  cpu_reset_req = 1'b0;
  reg  mem_busy = 1'b1;
  reg  cpu_drain_busy = 1'b0;
  wire cpu_reset_n;

  pc9821_cpu_reset_gate #(
      .HOLD_CYCLES(HOLD)
  ) dut (
      .clk(clk), .reset(reset),
      .cpu_run(cpu_run), .hps_apply_reset(hps_apply_reset),
      .cpu_reset_req(cpu_reset_req), .mem_busy(mem_busy),
      .cpu_drain_busy(cpu_drain_busy),
      .cpu_reset_n(cpu_reset_n)
  );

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

  task automatic power_on();
    begin
      reset = 1'b1; cpu_run = 1'b0; hps_apply_reset = 1'b0; cpu_reset_req = 1'b0;
      mem_busy = 1'b1;
      repeat (3) @(posedge clk);
      reset = 1'b0;
      @(posedge clk);
    end
  endtask

  // ==== CHECKS ====
  integer released;
  integer latency;

  initial begin
    power_on();

    $display("check 1: the CPU is held for the whole of a re-run SDRAM initialization");
    cpu_run = 1'b1;
    mem_busy = 1'b1;
    released = 0;
    repeat (20) begin
      @(posedge clk);
      if (cpu_reset_n !== 1'b0) released = released + 1;
    end
    check_int("cycles released while the SDRAM was busy", released, 0);

    $display("check 2: the release is synchronous, two clocks after the last term clears");
    mem_busy = 1'b0;
    // 1 cycle to latch sdram_ready + HOLD cycles to count hold down to 0 + 2 sync stages = HOLD + 3 cycles.
    latency = 0;
    while (cpu_reset_n !== 1'b1 && latency < 100) begin
      @(posedge clk);
      latency = latency + 1;
      if (latency == HOLD + 1) check_int("cpu_reset_n on the release cycle", cpu_reset_n, 0);
      if (latency == HOLD + 2) check_int("cpu_reset_n one clock after release", cpu_reset_n, 0);
    end
    check_int("cycles from SDRAM ready to release (1 + hold + 2)", latency, HOLD + 3);
    check_int("cpu_reset_n two clocks after release", cpu_reset_n, 1);

    $display("check 3: the warm CPU-reset class re-arms the hold and the CPU comes back");
    cpu_reset_req = 1'b1;
    @(posedge clk);
    cpu_reset_req = 1'b0;
    check_int("cpu_reset_n on the request cycle", cpu_reset_n, 0);
    latency = 0;
    while (cpu_reset_n !== 1'b1 && latency < 100) begin
      @(posedge clk);
      latency = latency + 1;
    end
    check_int("cycles from the request to the release (hold + 2)", latency, HOLD + 2);

    $display("check 4: no pack means no release, whatever the SDRAM reports");
    cpu_run = 1'b0;
    mem_busy = 1'b0;
    released = 0;
    repeat (20) begin
      @(posedge clk);
      if (cpu_reset_n !== 1'b0) released = released + 1;
    end
    check_int("cycles released with cpu_run low", released, 0);

    $display("check 5: a platform reset re-arms the SDRAM wait");
    cpu_run = 1'b1;
    reset = 1'b1;
    mem_busy = 1'b1;
    repeat (2) @(posedge clk);
    reset = 1'b0;
    released = 0;
    repeat (20) begin
      @(posedge clk);
      if (cpu_reset_n !== 1'b0) released = released + 1;
    end
    check_int("cycles released after a platform reset while the SDRAM initialises", released, 0);
    mem_busy = 1'b0;
    repeat (HOLD + 2) @(posedge clk);
    check_int("cpu_reset_n still low before 2-stage release completes", cpu_reset_n, 0);
    @(posedge clk);
    check_int("the CPU comes out once the SDRAM is ready", cpu_reset_n, 1);

    $display("check 6: cpu_drain_busy holds reset release until clear, without resetting a running CPU");
    cpu_drain_busy = 1'b1;
    repeat (4) begin
      @(posedge clk);
      if (cpu_reset_n !== 1'b1) errors = errors + 1;
    end
    cpu_reset_req = 1'b1;
    @(posedge clk);
    cpu_reset_req = 1'b0;
    released = 0;
    repeat (HOLD + 8) begin
      @(posedge clk);
      if (cpu_reset_n !== 1'b0) released = released + 1;
    end
    check_int("cycles released while cpu_drain_busy stayed high", released, 0);
    cpu_drain_busy = 1'b0;
    @(posedge clk);
    check_int("cpu_reset_n one clock after drain cleared", cpu_reset_n, 0);
    @(posedge clk);
    check_int("cpu_reset_n two clocks after drain cleared", cpu_reset_n, 1);

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_CPU_RESET_GATE: %0d check(s) failed", errors);
    $display("TB_PC9821_CPU_RESET_GATE: PASS");
    $finish;
  end

  initial begin
    #1_000_000;
    $fatal(1, "the CPU reset gate bench did not finish in 1 ms of simulated time");
  end

endmodule
