`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PEGC_PACE_HOLD: the PEGC packed-bank pacer never withdraws a request it has presented: with a packed read (and, separately, a packed store) held because the store buffer cannot take it, switching the OSD CPU IO port timing option to Xe10 (and back and forth) keeps out_valid up until the request is accepted, which happens exactly once, so the store buffer's locked presentation (pc9821_pegc_storebuf pres_locked) always belongs to a request the CPU side is still offering - FAIL-FIRST, the option's change priced the held read at once, out_valid fell while the store buffer kept presenting the read, and the read was issued and answered twice.

module tb_pc9821_pegc_pace_hold;

  // ==== DUT ====
  reg clk = 0;
  always #5.5556 clk = ~clk;
  reg reset = 1;
  reg timing_xe10 = 0;
  reg in_valid = 0, in_write = 0, in_packed = 1;
  reg out_ready = 0;
  wire in_ready, out_valid;

  pc9821_pegc_xe10_pace #(.SYS_CLOCK_HZ(90_000_000)) dut (
      .clk(clk), .reset(reset), .timing_xe10(timing_xe10), .gfx_scan_on(1'b0), .xe10_mode(2'd0),
      .in_valid(in_valid), .in_write(in_write), .in_packed(in_packed), .in_ready(in_ready),
      .out_valid(out_valid), .out_ready(out_ready));

  // ==== CHECKS ====
  integer errors = 0, accepts = 0, presented = 0, fell = 0;
  reg     ov_q = 0;
  always @(posedge clk) begin
    if (in_valid && in_ready) accepts = accepts + 1;
    if (ov_q && !out_valid && in_valid && !(in_ready)) fell = fell + 1;
    ov_q <= out_valid && !(in_valid && in_ready);
  end

  task automatic fail(input string msg);
    begin
      errors = errors + 1;
      $display("FAIL: %s", msg);
    end
  endtask

  // ==== STIMULUS ====
  // One request: presented while the downstream is busy, the option toggled under it, then taken.
  task automatic held_request(input wr, input string what);
    integer n, a0;
    begin
      a0 = accepts;
      @(negedge clk);
      in_valid = 1; in_write = wr; out_ready = 0;
      n = 0;
      while (!out_valid && n < 2000) begin @(negedge clk); n = n + 1; end
      if (!out_valid) fail({what, ": the request was never presented"});
      repeat (3) @(negedge clk);
      timing_xe10 = ~timing_xe10;
      repeat (5) @(negedge clk);
      timing_xe10 = ~timing_xe10;
      repeat (5) @(negedge clk);
      timing_xe10 = ~timing_xe10;
      repeat (5) @(negedge clk);
      out_ready = 1;
      n = 0;
      while (accepts == a0 && n < 2000) begin @(negedge clk); n = n + 1; end
      in_valid = 0; out_ready = 0;
      repeat (2) @(negedge clk);
      if (accepts - a0 != 1) fail({what, ": not exactly one accept"});
    end
  endtask

  initial begin
    repeat (4) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);
    held_request(1'b0, "read, the option switched to Xe10 under it");
    held_request(1'b0, "read, the option switched back under it");
    held_request(1'b1, "store, the option switched under it");
    // A priced store, then the next store held across the option going off and on again.
    @(negedge clk); in_valid = 1; in_write = 1; out_ready = 1;
    while (!(in_valid && in_ready)) @(negedge clk);
    @(negedge clk); in_valid = 0;
    held_request(1'b1, "store after a priced store, the option switched under it");
    $display("accepts %0d, out_valid withdrawn under a held request %0d times", accepts, fell);
    if (fell != 0) fail("out_valid fell under a request that was not accepted");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PEGC_PACE_HOLD: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PEGC_PACE_HOLD: FAIL (%0d errors)", errors);
  end

  initial begin
    #5_000_000;
    $fatal(1, "TB_PC9821_PEGC_PACE_HOLD: timeout");
  end

endmodule
