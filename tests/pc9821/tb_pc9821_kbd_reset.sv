`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_KBD_RESET:
// The 8251 command register's bit 3 resets the keyboard on its 1-to-0 transition: the receive status, the IRQ, the pending command responses (an unread 0x9F answer and the bytes still owed after it) and the queued key bytes are all discarded, while a bit-3-clear write after a bit-3-clear command discards nothing, which is the transition the ITF's own POST performs and which NP2kai implements as keyboard_resetsignal().
// ITF init writes 0x3A (BANK4@0x04BEA), 0x32 (BANK4@0x04BF6), 0x16 (BANK4@0x04C02) to 0x43; the pair differs in bit 3 only (also BANK4@0x04BDF, BANK4@0x06709, BANK7@0x067B5, BIOS.ROM@0x167B5).
// NP2kai io/serial.c keyboard_o43: `if ((!(dat & 0x08)) && (keybrd.cmd & 0x08)) keyboard_resetsignal();` then `keybrd.cmd = dat`;
// keyboard_resetsignal() clears the pending event, cmd, status and both queues (ctrls, buffers).
// docs/probes/MEMSW.TXT line 73: 0x0043 reads 0x85 (TxRDY | TxE | DSR); 0x0041 was never sampled.

module tb_pc9821_kbd_reset;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;
  wire       dbg_rx_en;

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
      .ps2_key(ps2_key),
      .dbg_rx_en(dbg_rx_en)
  );

  integer errors = 0;
  integer timeout_count;
  reg [7:0] value;
  reg [7:0] st;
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

  task read_byte_budget(input [7:0] expected, input integer budget);
    begin
      timeout_count = 0;
      while (!irq && timeout_count < budget) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
      end
      if (!irq) begin
        fail("no receive IRQ: the byte never arrived");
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

  task read_byte(input [7:0] expected);
    begin
      read_byte_budget(expected, 40);
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    #1;

    write_port(1'b1, 8'h5E);
    write_port(1'b1, 8'h05);
    if (!dbg_rx_en) fail("8251 command did not enable RX");

    send_key(1'b1, 1'b0, 8'h15);
    send_key(1'b1, 1'b0, 8'h1D);
    send_key(1'b1, 1'b0, 8'h24);
    send_key(1'b1, 1'b0, 8'h1C);
    read_status(st);
    if (!st[1]) fail("RXRDY is not set after a delivered byte");
    if (!irq)   fail("IRQ is not asserted after a delivered byte");
    @(posedge clk); @(posedge clk); #1;

    // A command write with bit 3 clear that FOLLOWS one with bit 3 clear is no transition
    // (NP2kai keyboard_o43 tests `!(dat & 0x08) && (keybrd.cmd & 0x08)`): nothing is discarded.
    write_port(1'b1, 8'h05);
    read_status(st);
    if (!st[1]) fail("RXRDY cleared by a bit-3-clear write after a bit-3-clear command");
    // Read the delivered first byte (0x10) and wait for the next queued byte (0x11) to prove
    // the FIFO survived the non-transition write (leaving 0x11 unread and 0x12, 0x1D queued).
    read_byte(8'h10);
    timeout_count = 0;
    while (!irq && timeout_count < 50_000) begin
      @(posedge clk);
      timeout_count = timeout_count + 1;
    end
    if (!irq) fail("queued bytes did not survive a bit-3-clear write after a bit-3-clear command");

    write_port(1'b1, 8'h3A);
    read_status(st);
    if (!st[1]) fail("RXRDY cleared by a bit-3 write that does not transition");
    write_port(1'b1, 8'h32);

    repeat (16) @(posedge clk);
    read_status(st);
    if (st[1]) fail("RXRDY or queued bytes survived the bit-3 1-to-0 transition");
    if (irq)   fail("IRQ survived the bit-3 1-to-0 transition");

    write_port(1'b1, 8'h05);
    send_key(1'b1, 1'b0, 8'h76);
    read_byte(8'h00);

    write_port(1'b0, 8'h9F);
    repeat (8) @(posedge clk); #1;
    read_status(st);
    if (!st[1]) fail("0x9F: its first response byte was not delivered");
    write_port(1'b1, 8'h3A);
    write_port(1'b1, 8'h32);
    write_port(1'b1, 8'h05);
    read_status(st);
    if (st[1]) fail("RXRDY of the 0x9F response survived the bit-3 transition");
    timeout_count = 0;
    while (!irq && timeout_count < 120_000) begin
      @(posedge clk);
      timeout_count = timeout_count + 1;
    end
    if (irq) begin
      @(negedge clk); a0 = 0; cs = 1; rd = 1;
      #1 value = dout;
      @(posedge clk); @(negedge clk); cs = 0; rd = 0;
      $display("FAIL: the guest got %02x after the reset: a pending 0x9F response survived", value);
      errors = errors + 1;
    end
    send_key(1'b0, 1'b0, 8'h76);
    read_byte(8'h80);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_RESET: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_RESET: FAIL (%0d errors)", errors);
  end

  initial begin
    #6_000_000;
    $fatal(1, "TB_PC9821_KBD_RESET: TIMEOUT");
  end

endmodule
