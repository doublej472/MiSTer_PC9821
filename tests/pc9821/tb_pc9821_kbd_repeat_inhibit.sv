`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_KBD_REPEAT_INHIBIT: the 0x9C 0x70 stop-auto-repeat parameter (NP2kai keystat.c:283-284) stops the typematic of a held key even when its write lands in the very cycle of a typematic event: written in the cycle the delay expires, no repeat byte follows; written in the cycle a repeat's break is queued, that pair's make still follows (keyrepeat_proc sends break and make together) and then nothing - FAIL-FIRST, the typematic update overrode the parameter's clear of the pending count, which then never drained, and the key's break (or make) streamed into the FIFO until the key was released.

`default_nettype none

module tb_pc9821_kbd_repeat_inhibit;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;

  localparam integer REP_DELAY    = 400;
  localparam integer REP_INTERVAL = 200;

  // ==== DUT ====
  pc9821_kbd #(
      .SYS_CLOCK_HZ(50_000_000), .XFER_TICK_CYCLES(26'd8),
      .REPEAT_DELAY(26'(REP_DELAY)),
      .REPEAT_INTERVAL(26'(REP_INTERVAL))
  ) dut (
      .clk(clk), .rst_n(rst_n), .cs(cs), .a0(a0), .wr(wr), .rd(rd), .din(din),
      .dout(dout), .irq(irq), .ps2_key(ps2_key)
  );

  integer cyc = 0;
  always @(posedge clk) cyc <= rst_n ? (cyc + 1) : 0;

  // ==== STIMULUS ====
  reg toggle = 0;

  task write_port(input control_port, input [7:0] data);
    begin
      @(negedge clk);
      a0 = control_port; din = data; cs = 1; wr = 1;
      @(negedge clk);
      cs = 0; wr = 0;
    end
  endtask

  // Write the 0x70 parameter byte on the exact target cycle `target_cyc` (sampled at posedge target_cyc).
  task write_inhibit_at(input integer target_cyc);
    begin
      @(negedge clk);
      if (cyc >= target_cyc) fail("target coincidence cycle already passed");
      while (cyc < target_cyc - 1) @(negedge clk);
      a0 = 0; din = 8'h70; cs = 1; wr = 1;
      @(negedge clk);
      cs = 0; wr = 0;
    end
  endtask

  task read_byte_timed(input [7:0] expected, output integer at_cyc);
    integer guard;
    reg [7:0] val;
    begin
      guard = 0;
      while (!irq && guard < 1000) begin
        @(posedge clk);
        #1;
        guard = guard + 1;
      end
      at_cyc = cyc;
      if (!irq) begin
        fail("timed byte never arrived");
      end else begin
        @(negedge clk);
        a0 = 0; cs = 1; rd = 1;
        #1 val = dout;
        @(posedge clk);
        @(negedge clk);
        cs = 0; rd = 0;
        if (val !== expected) begin
          $display("FAIL: timed byte got %02x want %02x @ %0t", val, expected, $time);
          errors = errors + 1;
        end
      end
    end
  endtask

  task send_key(input pressed, input [7:0] code);
    begin
      @(negedge clk);
      toggle  = ~toggle;
      ps2_key = {toggle, pressed, 1'b0, code};
      @(negedge clk);
    end
  endtask

  // Read every byte the keyboard sends until `quiet` clocks pass without one.
  reg [7:0] got [0:63];
  integer   ngot;
  task collect(input integer quiet);
    integer q;
    begin
      ngot = 0;
      q = 0;
      while (q < quiet) begin
        @(negedge clk);
        if (irq) begin
          a0 = 0; cs = 1; rd = 1;
          #1;
          if (ngot < 64) got[ngot] = dout;
          ngot = ngot + 1;
          @(negedge clk);
          cs = 0; rd = 0;
          q = 0;
        end
        else q = q + 1;
      end
    end
  endtask

  // The key bytes (not the 0xFA responses) of the last collect, in order.
  reg [7:0] keyb [0:63];
  integer   nkey;
  task keys_only;
    integer k;
    begin
      nkey = 0;
      for (k = 0; k < ngot && k < 64; k = k + 1)
        if (got[k] != 8'hFA) begin keyb[nkey] = got[k]; nkey = nkey + 1; end
      if (ngot > 64) nkey = ngot;
    end
  endtask

  // ==== CHECKS ====
  integer errors = 0;
  task fail(input [8*80-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  integer t_make, t_rep1, t_ack;

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    write_port(1'b1, 8'h5E);
    write_port(1'b1, 8'h05);

    // Case 1: the 0x70 write in the exact cycle the delay expires.
    // Make delivers at t_make (1 cycle after rep_load loaded ~REP_DELAY); carry-out lands
    // at posedge (t_make + REP_DELAY).
    send_key(1'b1, 8'h1D);
    read_byte_timed(8'h11, t_make);
    write_port(1'b0, 8'h9C);
    collect(40);
    keys_only;
    if (nkey != 0) fail("unexpected key byte before the delay expired");
    write_inhibit_at(t_make + REP_DELAY);
    collect(2000);
    keys_only;
    $display("case 1 (write on the delay's expiry): %0d key bytes after 0x9C 0x70", nkey);
    if (nkey != 0) fail("a repeat followed 0x9C 0x70 written in the delay-expiry cycle");

    // Re-enable (0x9C 0x00): the held key repeats again immediately on the frozen timer.
    write_port(1'b0, 8'h9C);
    collect(40);
    write_port(1'b0, 8'h00);
    read_byte_timed(8'hFA, t_ack);
    read_byte_timed(8'h91, t_rep1);
    collect(40);
    keys_only;
    if (!(nkey == 1 && keyb[0] == 8'h11)) fail("the key did not repeat cleanly after 0x9C 0x00");

    // Case 2: the 0x70 write in the exact cycle a repeat's break is queued.
    // Break 0x91 delivered at t_rep1 (when rep_timer still held ~REP_INTERVAL); next expiry
    // sets rep_pend=2 at posedge (t_rep1 + REP_INTERVAL + 1), and break enqueues at +2.
    write_port(1'b0, 8'h9C);
    collect(40);
    write_inhibit_at(t_rep1 + REP_INTERVAL + 2);
    collect(2000);
    keys_only;
    $display("case 2 (write as a break is queued): %0d key bytes after 0x9C 0x70", nkey);
    if (!(nkey == 2 && keyb[0] == 8'h91 && keyb[1] == 8'h11))
      fail("not exactly that repeat's break and make after 0x9C 0x70");

    send_key(1'b0, 8'h1D);
    collect(100);
    keys_only;
    if (!(nkey == 1 && keyb[0] == 8'h91)) fail("the release did not send one break");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_REPEAT_INHIBIT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_KBD_REPEAT_INHIBIT: FAIL (%0d errors)", errors);
  end

  initial begin
    #10_000_000;
    $fatal(1, "TB_PC9821_KBD_REPEAT_INHIBIT: timeout");
  end

endmodule
