
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIT_RELOAD_EDGE:
// A count write to a RUNNING mode-2/3 PIT channel never drives OUT, so it can never make an IRQ0 edge: master.lib's BGM timer (bgm_timer.asm _BGM_TIMER_INIT: control 0x36 to 0x77, count to 0x71; bgm_timerhook.asm _BGM_TIMERHOOK: the INT 08h handler rewrites the ch0 count on EVERY tick) is replayed with handler latencies that land in both halves of the square wave, and every OUT0 rising edge must be a counted-down half-period end, never the cycle after a count write. NP2kai's ch0 write (io/pit.c pit_o71) restarts the count as an absolute event and raises no interrupt; the 8254 loads a mode-3 count at the next half-cycle and leaves OUT alone. Only the CONTROL WORD drives OUT high in modes 2/3 (8254 datasheet), and that edge is kept and asserted here too.

module tb_pc9821_pit_reload_edge;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, wr = 0, rd = 0;
  reg  [1:0] addr = 0;
  reg  [7:0] din = 0;
  wire [7:0] dout;
  wire out0, out1, out2;

  // ==== DUT ====
  pc9821_pit #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk(clk), .rst_n(rst_n), .cs(cs), .addr(addr), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .out0(out0), .out1(out1), .out2(out2)
  );

  localparam [15:0] DIVISOR   = 16'd64;
  localparam integer HALF_CLK = 651;

  integer errors = 0;
  integer rises = 0;
  integer phantoms = 0;
  integer reloads = 0;
  integer late_reloads = 0;
  integer since_write = 1000;
  reg     out0_q = 0;
  integer k;
  integer lat;

  // ==== STIMULUS ====
  task write_pit(input [1:0] port, input [7:0] value);
    begin
      @(negedge clk);
      addr = port; din = value; cs = 1; wr = 1;
      @(posedge clk);
      @(negedge clk);
      cs = 0; wr = 0;
    end
  endtask

  always @(posedge clk) begin
    out0_q <= out0;
    if (since_write < 1000) since_write <= since_write + 1;
    if (rst_n && out0 && !out0_q) begin
      rises = rises + 1;
      if (since_write <= 3) phantoms = phantoms + 1;
    end
  end

  task reload_count;
    begin
      write_pit(2'd0, DIVISOR[7:0]);
      write_pit(2'd0, DIVISOR[15:8]);
      since_write = 0;
      reloads = reloads + 1;
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;

    write_pit(2'd3, 8'h36);
    reload_count();

    @(negedge out0);
    repeat (HALF_CLK / 3) @(posedge clk);
    if (out0 !== 1'b0) begin
      $display("FAIL setup: OUT0 not low one third into the low half");
      errors = errors + 1;
    end
    reload_count();
    // 8254: the current half finishes; NP2kai: the restarted count runs out.
    for (k = 0; k < HALF_CLK / 2; k = k + 1) begin
      @(posedge clk);
      if (out0 !== 1'b0) begin
        $display("FAIL case 1: OUT0 rose %0d clk_sys after a count write in the low half (a phantom IRQ0 edge)", k);
        errors = errors + 1;
        k = HALF_CLK;
      end
    end

    phantoms = 0;
    for (k = 0; k < 24; k = k + 1) begin
      @(posedge out0);
      lat = (HALF_CLK * ((k * 37) % 34 + 1)) / 20;
      if (lat > HALF_CLK) late_reloads = late_reloads + 1;
      repeat (lat) @(posedge clk);
      reload_count();
    end
    repeat (4 * HALF_CLK) @(posedge clk);
    if (late_reloads == 0) begin
      $display("FAIL bench: no reload landed in the low half, the replay proves nothing");
      errors = errors + 1;
    end
    if (phantoms != 0) begin
      $display("FAIL case 2: %0d OUT0 rising edges followed a count write within 3 clk_sys (%0d reloads, %0d in the low half)",
               phantoms, reloads, late_reloads);
      errors = errors + 1;
    end

    @(negedge out0);
    repeat (HALF_CLK / 3) @(posedge clk);
    write_pit(2'd3, 8'h36);
    @(posedge clk);
    if (out0 !== 1'b1) begin
      $display("FAIL case 3: a mode-3 control word left OUT0 low (the 8254 sets OUT high on the control word)");
      errors = errors + 1;
    end

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("reloads=%0d late=%0d rises=%0d phantoms=%0d", reloads, late_reloads, rises, phantoms);
      $display("TB_PC9821_PIT_RELOAD_EDGE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIT_RELOAD_EDGE: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_PIT_RELOAD_EDGE: TIMEOUT");
  end

endmodule
