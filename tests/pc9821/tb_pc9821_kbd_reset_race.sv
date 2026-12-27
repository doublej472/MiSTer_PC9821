// ==== WHAT THIS PROVES ====
// The 8251 bit-3 keyboard reset is a priority fold over the receive side's same-cycle updates (the Single-Cycle Event Discipline): a key event in flight when the reset write lands, and a queued key whose delivery falls on the reset write's own cycle (the write placed on the clk the presentation pace reads zero, a deliver asserted there), and the reset must still win - fifo indices zeroed, no RXRDY/IRQ resurrection with the pre-reset byte, rx_latch untouched - and the next key must still be the next key, while a key held across the reset keeps its dedup state (NP2kai keeps keystat.ref), so a duplicate make stays silent and its break still delivers.
// NP2kai keyboard_resetsignal() clears keybrd.status, ctrls and buffers; keystat.ref is kept.

`timescale 1ns / 1ps

module tb_pc9821_kbd_reset_race;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;

  // ==== DUT ====
  pc9821_kbd #(.SYS_CLOCK_HZ(50_000_000)) dut (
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

  integer errors = 0;
  integer timeout_count;
  reg [7:0] value;
  reg toggle = 0;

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

  task read_byte(input [7:0] expected);
    begin
      timeout_count = 0;
      while (!irq && timeout_count < 40) begin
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
          $display("FAIL: keyboard byte got %02x want %02x", value, expected);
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

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    #1;

    write_port(1'b1, 8'h5E);
    write_port(1'b1, 8'h05);
    write_port(1'b1, 8'h3A);

    send_key(1'b1, 1'b0, 8'h5A);
    write_port(1'b1, 8'h32);

    repeat (2) @(negedge clk);
    if (dut.fifo_cnt !== 5'd0)    fail("fifo_cnt not zeroed by the keyboard reset (A)");
    if (dut.fifo_head !== 4'd0)   fail("fifo_head not zeroed by the keyboard reset (A)");
    if (dut.fifo_tail !== 4'd0)   fail("fifo_tail not zeroed by the keyboard reset (A)");
    if (dut.status_reg[1])        fail("RXRDY resurrected by a same-cycle enqueue: the pre-reset byte came back (A)");
    if (irq)                      fail("IRQ resurrected by a same-cycle enqueue (A)");
    if (dut.rx_latch !== 8'hFF) begin
      $display("FAIL: rx_latch = %02x, the pre-reset byte: the reset must discard it (A)", dut.rx_latch);
      errors = errors + 1;
    end

    write_port(1'b1, 8'h05);
    send_key(1'b1, 1'b0, 8'h1C);
    read_byte(8'h1D);

    write_port(1'b1, 8'h3A);
    send_key(1'b1, 1'b0, 8'h1D);
    @(posedge clk);
    @(posedge clk); #1;
    if (dut.fifo_cnt !== 5'd1) begin
      $display("FAIL: the pre-reset byte did not enqueue (%0d): the (B) collision would be vacuous",
               dut.fifo_cnt);
      errors = errors + 1;
    end
    // The 0x1D delivery reloaded the presentation pace: the queued 0x11 delivers on the first
    // clk the pace reads zero, and the 0x32 write is put on exactly that clk.
    @(negedge clk);
    while (!dut.pace_ready) @(negedge clk);
    a0  = 1'b1;
    din = 8'h32;
    cs  = 1;
    wr  = 1;
    #1;
    if (!dut.deliver_key || !dut.kbd_reset_now)
      fail("the 0x32 write's clk is not a deliver clk: the (B) collision would be vacuous");
    @(posedge clk);
    @(negedge clk);
    cs = 0;
    wr = 0;

    repeat (2) @(negedge clk);
    if (dut.fifo_cnt !== 5'd0)    fail("fifo_cnt not zeroed by the keyboard reset (B)");
    if (dut.fifo_head !== 4'd0)   fail("fifo_head not zeroed by the keyboard reset (B)");
    if (dut.fifo_tail !== 4'd0)   fail("fifo_tail not zeroed by the keyboard reset (B)");
    if (dut.status_reg[1])        fail("RXRDY resurrected by a same-cycle deliver: the pre-reset byte came back (B)");
    if (irq)                      fail("IRQ resurrected by a same-cycle deliver (B)");
    if (dut.rx_latch !== 8'h1D) begin
      $display("FAIL: rx_latch = %02x, want 1D (case A's byte): the pre-reset byte 0x11 delivered (B)",
               dut.rx_latch);
      errors = errors + 1;
    end

    // NP2kai keeps keystat.ref across keyboard_resetsignal.
    write_port(1'b1, 8'h05);
    send_key(1'b1, 1'b0, 8'h1D);
    repeat (4) @(posedge clk); #1;
    if (irq) fail("a duplicate make after the bit-3 reset was delivered: the dedup state did not survive");
    send_key(1'b0, 1'b0, 8'h1D);
    read_byte(8'h91);

    // (C) (#20): a held key's stage-2 release coinciding with kbd_reset_now must still clear
    // key_state and decrement brk_owed so the key does not stick down or leak a FIFO slot.
    // (0x1C is still held from case (A), so brk_owed == 1 here.)
    begin : case_c_release_race
      integer guard;
      if (dut.brk_owed !== 8'd1)
        fail("(C) setup: expected 0x1C still held from case (A) with brk_owed == 1");
      write_port(1'b1, 8'h3A);
      // Toggle ps2_key for release of 0x1C, then wait until stage-2 (ev2_valid && !ev2_pressed).
      @(negedge clk);
      toggle  = ~toggle;
      ps2_key = {toggle, 1'b0, 1'b0, 8'h1C};
      guard = 0;
      while (!(dut.ev2_valid && !dut.ev2_pressed) && guard < 20) begin
        @(negedge clk); guard = guard + 1;
      end
      if (!(dut.ev2_valid && !dut.ev2_pressed))
        fail("(C) setup: stage-2 release never reached ev2_valid");
      // Fire kbd_reset_now (0x32) on this exact stage-2 release cycle.
      a0  = 1'b1;
      din = 8'h32;
      cs  = 1'b1;
      wr  = 1'b1;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      wr = 0;
      repeat (2) @(negedge clk);
      if (dut.brk_owed !== 8'd0) begin
        $display("FAIL: (C) brk_owed = %0d after release on kbd_reset_now, want 0", dut.brk_owed);
        errors = errors + 1;
      end
      write_port(1'b1, 8'h05);
      send_key(1'b1, 1'b0, 8'h1C);
      read_byte(8'h1D);
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_RESET_RACE: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_RESET_RACE: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_KBD_RESET_RACE: TIMEOUT");
  end

endmodule
