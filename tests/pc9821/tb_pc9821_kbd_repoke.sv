// ==== WHAT THIS PROVES ====
// While a delivered byte waits unread the IRQ line holds (RXRDY's own level - qemu pc98-kbd.c raises it from KST_RXRDY and tb_pc9821_kbd_reset pins the hold) but re-strokes once per keyboard transfer tick (NP2kai io/serial.c keyboard_callback pokes pic_setirq(1) at every xferclock tick; keyboard_changeclock: realclock/1920 -> 1280 byte-times/s), so an acknowledge that is NOT followed by a 0x41 read is re-requested within one tick by the edge-latched PIC and the re-strokes stop the moment the byte is read; and the receive status has ONE next-state, so a same-clk data read + overflow cannot resurrect RXRDY after the guest's read (the old last-wins chain handed the guest its already-read byte again) while the overflow flag still lands.
// NP2kai io/serial.c keyboard_callback pokes pic_setirq(1) at every transfer tick while the receive side is not empty;
// qemu pc98-kbd.c:470/514 holds the level with no re-poke; NP2kai wins.

`timescale 1ns / 1ps

module tb_pc9821_kbd_repoke;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;

  // ==== DUT ====
  localparam integer XFER = 32;
  pc9821_kbd #(
      .SYS_CLOCK_HZ(50_000_000), .XFER_TICK_CYCLES(26'(XFER))
  ) dut (
      .clk(clk),
      .rst_n(rst_n),
      .cs(cs),
      .a0(a0),
      .wr(wr),
      .rd(rd),
      .din(din),
      .dout(dout),
      .irq(irq),
      .ps2_key(ps2_key)
  );

  reg pic_prev  = 1'b0;
  reg pic_latch = 1'b0;
  reg pic_ack   = 1'b0;
  always @(posedge clk) begin
    pic_prev  <= irq;
    pic_latch <= (pic_latch & ~pic_ack) | (irq & ~pic_prev);
  end

  integer errors = 0;
  integer timeout_count;
  integer i;
  integer low_clks;
  reg [7:0] value;
  reg [7:0] st;
  reg toggle = 0;
  reg [7:0] fill_set2 [0:15];
  initial begin
    fill_set2[ 0] = 8'h16; fill_set2[ 1] = 8'h1e; fill_set2[ 2] = 8'h26; fill_set2[ 3] = 8'h25;
    fill_set2[ 4] = 8'h2e; fill_set2[ 5] = 8'h36; fill_set2[ 6] = 8'h3d; fill_set2[ 7] = 8'h3e;
    fill_set2[ 8] = 8'h46; fill_set2[ 9] = 8'h45; fill_set2[10] = 8'h4e; fill_set2[11] = 8'h55;
    fill_set2[12] = 8'h66; fill_set2[13] = 8'h0d; fill_set2[14] = 8'h1d; fill_set2[15] = 8'h24;
  end

  // ==== CHECKS ====
  task fail(input [8*110-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task write_port(input control_port, input [7:0] data);
    begin
      @(negedge clk);
      a0  = control_port;
      din = data;
      cs  = 1;
      wr  = 1;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      wr = 0;
    end
  endtask

  task send_key(input pressed, input extended, input [7:0] code);
    begin
      @(negedge clk);
      toggle  = ~toggle;
      ps2_key = {toggle, pressed, extended, code};
      @(posedge clk);
      @(negedge clk);
    end
  endtask

  task pic_dispatch;
    begin
      @(negedge clk);
      pic_ack = 1'b1;
      @(posedge clk);
      @(negedge clk);
      pic_ack = 1'b0;
    end
  endtask

  task read_status(output [7:0] s);
    begin
      @(negedge clk);
      a0 = 1;
      cs = 1;
      rd = 1;
      #1 s = dout;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      rd = 0;
      #1;
    end
  endtask

  task read_byte(input [7:0] expected);
    begin
      timeout_count = 0;
      while (!irq && timeout_count < 60) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
      end
      if (!irq) begin
        $display("FAIL: no receive IRQ: byte %02x never arrived @ %0t", expected, $time);
        errors = errors + 1;
      end else begin
        @(negedge clk);
        a0 = 0;
        cs = 1;
        rd = 1;
        #1 value = dout;
        if (value !== expected) begin
          $display("FAIL: keyboard byte got %02x want %02x @ %0t", value, expected, $time);
          errors = errors + 1;
        end
        @(posedge clk);
        @(negedge clk);
        cs = 0;
        rd = 0;
        #1;
      end
    end
  endtask

  // ==== STIMULUS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    #1;
    write_port(1'b1, 8'h5E);
    write_port(1'b1, 8'h05);

    send_key(1'b1, 1'b0, 8'h1C);
    timeout_count = 0;
    st = 8'd0;
    while (!st[1] && timeout_count < 20) begin
      read_status(st);
      timeout_count = timeout_count + 1;
    end
    if (!st[1]) fail("the delivered byte did not set RXRDY (NP2kai serial.c status |= 2)");
    low_clks = 0;
    for (i = 0; i < 20; i = i + 1) begin
      @(posedge clk);
      #1;
      if (!irq) low_clks = low_clks + 1;
    end
    if (low_clks > 2) fail("the IRQ level is not held while the byte waits (only one-clk re-strokes are allowed)");

    pic_dispatch();
    if (pic_latch) fail("the PIC latch was not consumed by the acknowledge");
    timeout_count = 0;
    while (!pic_latch && timeout_count < 3 * XFER) begin
      @(posedge clk);
      timeout_count = timeout_count + 1;
    end
    if (!pic_latch) fail("no re-fire: an acknowledged-but-unread byte left IRQ1 dead forever (the EMM386 wedge)");

    read_byte(8'h1D);
    read_status(st);
    if (st[1]) fail("RXRDY survived the 0x41 read (NP2kai serial.c status &= ~2)");
    if (irq)   fail("the IRQ line is still asserted after the read");
    pic_dispatch();
    repeat (3 * XFER + 4) @(posedge clk);
    if (pic_latch) fail("a read byte still re-fires IRQ1: the re-strokes did not stop");
    if (irq)       fail("the IRQ line re-asserted after the byte was read");

    send_key(1'b0, 1'b0, 8'h1C);
    timeout_count = 0;
    st = 8'd0;
    while (!st[1] && timeout_count < 20) begin
      read_status(st);
      timeout_count = timeout_count + 1;
    end
    if (!st[1]) fail("the second delivery did not re-arm RXRDY");
    if (!irq)   fail("the second delivery did not re-arm the IRQ level");
    read_byte(8'h9D);

    repeat (XFER + 4) @(posedge clk);
    send_key(1'b1, 1'b0, 8'h15);
    repeat (4) @(posedge clk);
    read_status(st);
    if (!st[1]) fail("the in-flight byte for the overflow collision never set RXRDY");
    for (i = 0; i < 7; i = i + 1) begin
      send_key(1'b1, 1'b0, fill_set2[i]);
      repeat (2) @(posedge clk);
      send_key(1'b0, 1'b0, fill_set2[i]);
      repeat (2) @(posedge clk);
    end
    send_key(1'b0, 1'b0, 8'h15);
    repeat (2) @(posedge clk);
    send_key(1'b1, 1'b0, 8'h58);
    repeat (2) @(posedge clk);
    read_status(st);
    if (st[4]) fail("FIFO overflowed prematurely before reaching 16 queued bytes");
    send_key(1'b1, 1'b0, 8'h31);
    @(negedge clk);
    a0 = 0; cs = 1; rd = 1;
    @(posedge clk);
    @(negedge clk);
    // Sample 0x43 status immediately after the collision posedge (before next posedge delivers 0x01).
    a0 = 1; cs = 1; rd = 1;
    #1 st = dout;
    @(posedge clk);
    @(negedge clk);
    cs = 0; rd = 0;
    #1;
    if (st[1])  fail("same-clk read + overflow resurrected RXRDY: the guest would re-read its stale byte");
    if (!st[4]) fail("the overflow flag did not land alongside the read's clear");
    read_byte(8'h01);
    // Drain the remaining 15 queued bytes to confirm capacity 16 was reached before overflow.
    read_byte(8'h81); read_byte(8'h02); read_byte(8'h82); read_byte(8'h03); read_byte(8'h83);
    read_byte(8'h04); read_byte(8'h84); read_byte(8'h05); read_byte(8'h85); read_byte(8'h06);
    read_byte(8'h86); read_byte(8'h07); read_byte(8'h87); read_byte(8'h90); read_byte(8'h71);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_REPOKE: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_REPOKE: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_KBD_REPOKE: TIMEOUT");
  end

endmodule
