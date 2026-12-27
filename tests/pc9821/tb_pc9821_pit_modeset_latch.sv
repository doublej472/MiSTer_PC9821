
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIT_MODESET_LATCH: a mode-set control word discards whatever a channel still holds for the reader: after a counter latch whose low byte alone was read, after a counter latch never read, and after a read-back status latch never read, reprogramming channel 2 (control 0xB0 or 0xB4) and loading a new count 0x0300 makes the next LSB+MSB read pair return the NEW live count (a pair within 0x02C0..0x0300, about 12 PIT clocks after the load), never the stale latched 0x1234 or the stale status byte, so a model whose mode-set leaves the count latch, its second byte or the status latch pending fails here; and the clear is per channel: a count latch pending on channel 0 survives a mode-set of channel 2 and still reads the held value (0x1220..0x1234, about 100 PIT clocks above the live count), so a broadened clear fails too.

// NP2kai io/pit.c:246-249 pit_setflag clears the C/L/S latch flags on a control word; 8254 datasheet (Intel 231164) holds a latch until read or reprogrammed. No Xe10 capture covers it; QEMU hw/timer/i8254.c keeps count_latched (lower-ranked).

module tb_pc9821_pit_modeset_latch;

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

  integer errors = 0;
  reg [7:0] lo, hi, junk;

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

  task read_pit(input [1:0] port, output [7:0] value);
    begin
      @(negedge clk);
      addr = port; cs = 1; rd = 1;
      #1 value = dout;
      @(posedge clk);
      @(negedge clk);
      cs = 0; rd = 0;
    end
  endtask

  task start_old;
    begin
      write_pit(2'd3, 8'hB0);
      write_pit(2'd2, 8'h34);
      write_pit(2'd2, 8'h12);
      repeat (100) @(posedge clk);
    end
  endtask

  task reprogram_and_check(input [7:0] ctrl, input string name);
    begin
      write_pit(2'd3, ctrl);
      write_pit(2'd2, 8'h00);
      write_pit(2'd2, 8'h03);
      repeat (200) @(posedge clk);
      read_pit(2'd2, lo);
      read_pit(2'd2, hi);
      $display("%s: pair after the mode-set = %02x%02x", name, hi, lo);
      if ({hi, lo} < 16'h02C0 || {hi, lo} > 16'h0300) begin
        $display("MISMATCH %s: read %02x%02x, want the live new count 0x02C0..0x0300", name, hi, lo);
        errors = errors + 1;
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (5) @(posedge clk);
    rst_n = 1;
    repeat (5) @(posedge clk);

    start_old;
    write_pit(2'd3, 8'h80);
    read_pit(2'd2, junk);
    reprogram_and_check(8'hB0, "latch half read, mode 0");

    start_old;
    write_pit(2'd3, 8'h80);
    reprogram_and_check(8'hB0, "latch unread, mode 0");

    start_old;
    write_pit(2'd3, 8'hE8);
    reprogram_and_check(8'hB4, "status unread, mode 2");

    start_old;
    write_pit(2'd3, 8'hC8);
    reprogram_and_check(8'hB0, "count+status unread, mode 0");

    // A mode-set clears only its own channel: NP2kai io/pit.c:246-249.
    write_pit(2'd3, 8'h30);
    write_pit(2'd0, 8'h34);
    write_pit(2'd0, 8'h12);
    repeat (100) @(posedge clk);
    write_pit(2'd3, 8'h00);
    repeat (2000) @(posedge clk);
    write_pit(2'd3, 8'hB0);
    write_pit(2'd2, 8'h00);
    write_pit(2'd2, 8'h03);
    read_pit(2'd0, lo);
    read_pit(2'd0, hi);
    $display("ch0 latch across a ch2 mode-set: pair = %02x%02x", hi, lo);
    if ({hi, lo} < 16'h1220 || {hi, lo} > 16'h1234) begin
      $display("MISMATCH ch0 latch across a ch2 mode-set: read %02x%02x, want the held latch 0x1220..0x1234 (a mode-set of ch2 dropped ch0's latch)", hi, lo);
      errors = errors + 1;
    end

    // P1 (#19): Mode 4 count reloaded during its 1-PIT-clock OUT=0 pulse must still return OUT high
    // on the very next PIT tick (must not stay LOW for the entire new reload period).
    begin : p1_mode4_reload
      integer guard;
      write_pit(2'd3, 8'h38); // ch0, LSB+MSB, Mode 4, binary
      write_pit(2'd0, 8'h02);
      write_pit(2'd0, 8'h00);
      guard = 0;
      while (out0 && guard < 2000) begin @(negedge clk); guard = guard + 1; end
      if (out0) begin
        $display("MISMATCH P1 setup: Mode 4 OUT0 never pulsed low");
        errors = errors + 1;
      end else begin
        // Reload count = 0x0100 while OUT0 is LOW.
        write_pit(2'd0, 8'h00);
        write_pit(2'd0, 8'h01);
        repeat (100) @(posedge clk); // ~5 PIT ticks (<< 256)
        if (!out0) begin
          $display("MISMATCH P1 Mode 4 OUT0 stuck LOW after reload during low pulse");
          errors = errors + 1;
        end
      end
    end

    // P2 (#22): A second Read-Back Status command while the first latched status is still unread
    // must preserve the first latched status (8254 datasheet / QEMU / MAME).
    begin : p2_status_no_overwrite
      reg [7:0] st;
      write_pit(2'd3, 8'h30); // ch0 Mode 0, null_count == 1
      write_pit(2'd3, 8'hE2); // latch ch0 status (null_count == 1)
      write_pit(2'd0, 8'h10);
      write_pit(2'd0, 8'h00); // load count -> null_count == 0 now
      write_pit(2'd3, 8'hE2); // second status latch while first is unread
      read_pit(2'd0, st);
      if (!st[6]) begin
        $display("MISMATCH P2 second read-back status overwrote unread status (got %02x, want bit6=1)", st);
        errors = errors + 1;
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PIT_MODESET_LATCH: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIT_MODESET_LATCH: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_PIT_MODESET_LATCH: TIMEOUT");
  end

endmodule

`default_nettype wire
