// tb_pc9821_8251 — conformance audit of every uPD8251A behaviour the PC-98

`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_8251:
// The keyboard's uPD8251A is pinned against NP2kai io/serial.c + keystat.c, qemu-pc98 hw/input/pc98-kbd.c and the NEC uPD8251A datasheet, every check carrying its reference: status bits DSR/TXEMPTY/TXRDY set at rest (0x85) and SYNDET 0, RXRDY set by a delivery and cleared by the 0x41 read (including a read while RXRDY=0, which returns the last latch as both software references do), RxEN/RTS not gating reception, delivery winning a same-clk read without losing the new byte, TxEN gating the 0x41 command path, unknown commands answered 0xFC, 0x95/0x9C/0x96/0x9F answered as the references do, 0x99 answered FA FB and the 0x9D 0x60 LED query FA then the lock state with high nibble 0 as the Xe10 answers them (docs/probes/XAUTO2-XE10-KBDK.TXT), an unrecognized 0x9D LED parameter answered with NO second byte (NP2kai and QEMU both ignore it), 0x9C 0x70 inhibiting typematic repeat, the bit-3 keyboard reset flushing the receive side while KEEPING the held-key state so the held key's break still reaches the guest, and the FIFO's 16-entry overrun semantics. The known, recorded divergences (the 8251's mode-after-IR phase, the die's overwrite-old overrun, the 0x96 and 0x95 answers (one FC each on the Xe10; QEMU's 0x96 ID byte 0x85), and TXEMPTY returning with TxRDY) are printed as WAIVED lines with both values instead of being asserted.

module tb_pc9821_8251;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  wire dbg_rts, dbg_rx_en;
  reg [10:0] ps2_key = 0;

  // ==== DUT ====
  localparam integer TICK = 4;
  pc9821_kbd #(
      .SYS_CLOCK_HZ(50_000_000), .REPEAT_DELAY(26'd400),
      .REPEAT_INTERVAL(26'd100),
      .XFER_TICK_CYCLES(26'(TICK)), .TX_BUSY_CYCLES(16'd2)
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
      .ps2_key(ps2_key),
      .dbg_rts(dbg_rts),
      .dbg_rx_en(dbg_rx_en)
  );

  integer errors = 0;
  integer timeout_count;
  reg [7:0] value;
  reg toggle = 0;
  integer i;

  // ==== CHECKS ====
  task fail(input [8*120-1:0] message);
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

  task do_reset;
    begin
      @(negedge clk);
      ps2_key = 0;
      rst_n   = 0;
      repeat (4) @(posedge clk);
      @(negedge clk);
      rst_n = 1;
      #1;
    end
  endtask

  task status_read(output [7:0] got);
    begin
      @(negedge clk);
      a0 = 1;
      cs = 1;
      rd = 1;
      #1 got = dout;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      rd = 0;
      #1;
    end
  endtask

  task data_read(output [7:0] got);
    begin
      @(negedge clk);
      a0 = 0;
      cs = 1;
      rd = 1;
      #1 got = dout;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      rd = 0;
      #1;
    end
  endtask

  task wait_irq;
    begin
      timeout_count = 0;
      while (!irq && timeout_count < TICK + 40) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
      end
      if (!irq) fail("keyboard receive IRQ timeout");
    end
  endtask

  task read_byte(input [7:0] expected);
    begin
      wait_irq();
      data_read(value);
      if (value !== expected) begin
        $display("FAIL: keyboard byte got %02x want %02x", value, expected);
        errors = errors + 1;
      end
      if (irq) fail("data read did not clear IRQ");
    end
  endtask

  task expect_no_byte(input [8*72-1:0] who);
    begin
      repeat (8) @(posedge clk);
      #1;
      if (irq) begin
        $display("FAIL: %0s: an unexpected byte was delivered", who);
        errors = errors + 1;
      end
    end
  endtask

  task expect_status85(input [8*72-1:0] who);
    begin
      status_read(value);
      if ((value & 8'hC5) !== 8'h85) begin
        $display("FAIL: %0s: status %02x, DSR/TXEMPTY/TXRDY must be 111 at rest (PROBE.TXT 0043=85)",
                 who, value);
        errors = errors + 1;
      end
      if (value & 8'h40) begin
        $display("FAIL: %0s: SYNDET/BD bit 6 set in async mode (status %02x)", who, value);
        errors = errors + 1;
      end
    end
  endtask

  task config_tx_rx;
    begin
      write_port(1'b1, 8'h5E);
      write_port(1'b1, 8'h05);
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    #1;

    // 1. RESET STATE (NP2kai keyboard_reset: data 0xFF, mode 0x5E; QEMU
    //    capture docs/probes/PROBE.TXT `0041=9c 0043=85`).
    data_read(value);
    if (value !== 8'hFF) fail("reset data latch is not FF (NP2kai keyboard_reset data=0xff)");
    expect_status85("reset status");
    if (dbg_rx_en || !dbg_rts)
      fail("reset command state is not RxEN=0/RTS=1 (NP2kai keyboard_reset cmd=0)");
    // TxEN=0 at reset: a 0x41 command write must produce no reply.
    write_port(1'b0, 8'h9F);
    expect_no_byte("reset TxEN=0: 0x41 write answered before TX enabled");

    // NP2kai keyboard_i41 returns keybrd.data after `status &= ~2`; QEMU
    // pc98_kbd_data_read returns rx_latch; the datasheet's only rule is that a
    // fetch resets RxRDY.
    status_read(value);
    if (value[1]) fail("RXRDY set with no delivery");
    data_read(value);
    if (value !== 8'hFF) fail("read with RXRDY=0 did not return the last latch (NP2kai i41 returns keybrd.data)");
    expect_status85("read with RXRDY=0");

    config_tx_rx();

    //    NP2kai keyboard_callback gates only on `!(status & 2)`; the PC-98
    //    BIOS asserts RTS in every command byte (0x16 on each IRQ, BIOS.ROM
    //    @0x16670) and the machine still types.
    write_port(1'b1, 8'h21);
    send_key(1'b1, 1'b0, 8'h15);
    read_byte(8'h10);
    write_port(1'b1, 8'h05);
    send_key(1'b0, 1'b0, 8'h15);
    read_byte(8'h90);
    $display("WAIVED: QEMU pc98-kbd.c gates the receive pump on rx_enabled and !rts; NP2kai io/serial.c does not, and RTS is a modem output rather than a receiver enable on the die, so the model follows NP2kai there. RxEN is different: the die's command bit 2 does disable the receiver, and no capture tests a key with RxEN=0 (the BIOS and the ITF leave it set in normal operation), so the model's NP2kai-style no-gate is a recorded divergence for a guest that deliberately receives with the receiver off.");

    //    status_reg[1] gates delivery in both references (NP2kai
    //    keyboard_callback `if (!(keybrd.status & 2))`).
    send_key(1'b1, 1'b0, 8'h1C);
    wait_irq();
    send_key(1'b1, 1'b0, 8'h1D);
    repeat (TICK + 2) @(posedge clk); #1;
    // Hold a0=0, cs=1, rd=1 across posedge 1 (consumes A, clears RXRDY) and posedge 2
    // (same-clk delivery of W wins over read).
    @(negedge clk);
    a0 = 0; cs = 1; rd = 1;
    #1;
    if (dout !== 8'h1D) fail("concurrent-read: the first read is not A (0x1D)");
    @(posedge clk);
    #1;
    if (irq) fail("concurrent-read: IRQ did not clear on the read");
    if (dout !== 8'h1D) fail("concurrent-read: the read in the delivery clk did not return the previous latch");
    @(posedge clk);
    #1;
    if (dout !== 8'h11) fail("concurrent-read: the delivered W byte (0x11) was not loaded");
    // Switch a0=1 before posedge 3 to read public status (RXRDY must be 1, proving same-clk delivery was not lost),
    // then read W out via data_read and verify RXRDY and IRQ clear.
    @(negedge clk);
    a0 = 1;
    #1;
    if (!dout[1]) fail("concurrent-read: the same-clk delivery was lost (RXRDY clear)");
    a0 = 0;
    @(posedge clk);
    @(negedge clk);
    cs = 0; rd = 0;
    #1;
    status_read(value);
    if (value[1] || irq) fail("concurrent-read: RXRDY/IRQ survived the read that consumed W");
    send_key(1'b0, 1'b0, 8'h1D);
    read_byte(8'h91);
    send_key(1'b0, 1'b0, 8'h1C);
    read_byte(8'h9D);

    //    NP2kai keyboard_o41: TxEN (`cmd & 1`) set -> keystat_ctrlsend(dat),
    //    keystat.c's 0x9C/0x9D ACK both bytes. QEMU's 0x96 ID byte is 0x85,
    //    NP2kai's (and this model's) is 0x83.
    // TxEN=0: a 0x41 write is a mode byte in NP2kai, produces no reply.
    write_port(1'b1, 8'h04);
    write_port(1'b0, 8'h9F);
    expect_no_byte("0x41 write with TxEN=0 answered");
    config_tx_rx();

    // Unknown opcode -> 0xFC (NP2kai keystat_ctrlsend default; QEMU default).
    write_port(1'b0, 8'h55);
    read_byte(8'hFC);
    expect_status85("after an unknown command");

    // 0x96 keyboard ID: NP2kai FA A0 83 (keystat_ctrlsend case 0x96, SUPPORT_PC9801_119).
    write_port(1'b0, 8'h96);
    read_byte(8'hFA);
    read_byte(8'hA0);
    read_byte(8'h83);
    $display("WAIVED: the Xe10 answers 0x96 and 0x95 with one FC each (docs/probes/XAUTO2-XE10-KBDK.TXT:28, :52), its keyboard not being a PC-9801-119; the model answers both as NP2kai built with SUPPORT_PC9801_119 does (0x96 FA A0 83, QEMU FA A0 85; 0x95 FA, FA), the extended-key path the Windows keys use (docs/dev/policies.md, fixed design decisions).");

    // 0x9F identity: NP2kai/QEMU/the ITF's BANK4@0x1992 probe: FA A0 80.
    write_port(1'b0, 8'h9F);
    read_byte(8'hFA);
    read_byte(8'hA0);
    read_byte(8'h80);

    // 0x99: FA FB on the Xe10 (docs/probes/XAUTO2-XE10-KBDK.TXT:46, run 1
    // XAUTO-XE10-KBDK.TXT:46) and in QEMU; NP2kai has no 0x99 case.
    write_port(1'b0, 8'h99);
    read_byte(8'hFA);
    read_byte(8'hFB);

    // 0x9C two-byte command: ACK at the opcode and at the parameter (NP2kai
    // keystat_ctrlsend case 0x9c queues FA on both; the Xe10's PC-9801-119
    // keyboard logs `s9C r00FA s70 r00FA`).
    write_port(1'b0, 8'h9C);
    read_byte(8'hFA);
    write_port(1'b0, 8'h21);
    read_byte(8'hFA);

    // 0x9D 0x60 LED query: the Xe10 answers FA then FA 04, the state byte's
    // high nibble 0 (docs/probes/XAUTO2-XE10-KBDK.TXT:48-50, run 1
    // XAUTO-XE10-KBDK.TXT:48-50); the low nibble is the lock state (NP2kai
    // getledstat: KANA bit 3, CAPS bit 2), 0 here, as no lock is set.
    write_port(1'b0, 8'h9D);
    read_byte(8'hFA);
    write_port(1'b0, 8'h60);
    read_byte(8'hFA);
    read_byte(8'h00);

    // 0x9D 0x7x LED set: FA at the opcode and FA at the parameter, then the
    // query reports the new state (NP2kai stores bits 3/2/0).
    write_port(1'b0, 8'h9D);
    read_byte(8'hFA);
    write_port(1'b0, 8'h74);
    read_byte(8'hFA);
    write_port(1'b0, 8'h9D);
    read_byte(8'hFA);
    write_port(1'b0, 8'h60);
    read_byte(8'hFA);
    read_byte(8'h04);
    write_port(1'b0, 8'h9D);
    read_byte(8'hFA);
    write_port(1'b0, 8'h70);
    read_byte(8'hFA);

    // 0x9D with an UNRECOGNIZED parameter: NP2kai keystat_ctrlsend case 0x9d
    // does nothing (no ACK, no NACK); QEMU pc98-kbd.c sends no rejection byte.
    write_port(1'b0, 8'h9D);
    read_byte(8'hFA);
    write_port(1'b0, 8'h00);
    expect_no_byte("0x9D 0x00: an unrecognized LED parameter was answered");
    send_key(1'b1, 1'b0, 8'h16);
    read_byte(8'h01);
    send_key(1'b0, 1'b0, 8'h16);
    read_byte(8'h81);

    // 0x95 0x03 (enable Windows/Menu keys): two ACKs (NP2kai case 0x95).
    write_port(1'b0, 8'h95);
    read_byte(8'hFA);
    write_port(1'b0, 8'h03);
    read_byte(8'hFA);

    // 5. STATUS BITS. DSR(7)/TXEMPTY(2)/TXRDY(0) are forced 1 by NP2kai
    write_port(1'b0, 8'h9F);
    read_byte(8'hFA);
    read_byte(8'hA0);
    read_byte(8'h80);
    expect_status85("status after a command burst");
    $display("WAIVED: TXEMPTY returns with TxRDY after a 0x41 write; on the die it waits for the frame to leave the shift register. The Xe10 captures time TxRDY only.");

    //    The die returns to AWAIT_MODE (datasheet: "a reset operation ... will
    //    cause the 8251A to interpret the next control write ... as a mode
    //    instruction") and QEMU pc98-kbd.c does the same (cfg_phase =
    //    CFG_AWAIT_MODE). NP2kai keyboard_o43 stores the byte as the command and
    //    ignores bit 6.
    config_tx_rx();
    if (!dbg_rx_en) fail("setup did not enable RX before IR");
    write_port(1'b1, 8'h40);
    if (dbg_rx_en || !dbg_rts)
      fail("IR (command bit 6) did not clear RxEN and set RTS (datasheet, QEMU CFG_AWAIT_MODE)");
    // Verify TxEN was also cleared by IR: a 0x41 write must not reply.
    write_port(1'b0, 8'h9F);
    expect_no_byte("IR (command bit 6) did not clear TxEN");
    expect_status85("status after IR");
    $display("WAIVED: after IR the die and QEMU pc98-kbd.c require the next 0x43 write to be a MODE word; NP2kai and this model keep treating every 0x43 write as a command. Every async mode word has bit 6 set, so the model's IR branch swallows the mode and the following command works - the standard `IR, 0x5E, 0x05` sequence is equivalent, and changing the phase would risk every guest (owner review).");
    config_tx_rx();

    //    The bit-3 keyboard reset (the ITF's 0x3A -> 0x32 pair,
    //    BANK4@0x04BEA/0x04BF6; NP2kai keyboard_o43 -> keyboard_resetsignal)
    //    keeps the physical key state: NP2kai keeps keystat.ref and keystat_resendstat
    //    re-announces held keys.
    config_tx_rx();
    send_key(1'b1, 1'b0, 8'h1C);
    read_byte(8'h1D);
    send_key(1'b1, 1'b0, 8'h1D);
    wait_irq();
    write_port(1'b1, 8'h3A);
    status_read(value);
    if (!value[1]) fail("a bit-3 write without the 1->0 transition cleared RXRDY");
    write_port(1'b1, 8'h32);
    status_read(value);
    if (value[1]) fail("bit-3 reset left RXRDY set (NP2kai keyboard_resetsignal status=0)");
    if (irq) fail("bit-3 reset left the receive IRQ asserted");
    repeat (TICK + 8) @(posedge clk);
    status_read(value);
    if (value[1] || irq) fail("bit-3 reset did not discard the queued W byte (NP2kai buffers=0)");
    config_tx_rx();
    send_key(1'b0, 1'b0, 8'h1C);
    read_byte(8'h9D);
    $display("WAIVED: NP2kai keyboard_resetsignal -> keystat_resendstat RE-ANNOUNCES every held key after the reset; this model keeps the held state (so the break matches) but does not re-send, because the 8251 reset does not clear the guest's own key table and a resend walk would re-announce a key pressed during it. The one cost is a make still queued in the receive buffer at the reset.");
    send_key(1'b1, 1'b0, 8'h1C);
    read_byte(8'h1D);
    send_key(1'b1, 1'b0, 8'h1C);
    expect_no_byte("a duplicate make after the bit-3 reset");
    send_key(1'b0, 1'b0, 8'h1C);
    read_byte(8'h9D);
    // The reset still abandons a half-written command (NP2kai keystat_ctrlreset
    // reqparam=0): 0x9D opcode, reset, then 0x9F must be a command, not 0x9D's
    // parameter.
    write_port(1'b0, 8'h9D);
    read_byte(8'hFA);
    write_port(1'b1, 8'h3A);
    write_port(1'b1, 8'h32);
    config_tx_rx();
    write_port(1'b0, 8'h9F);
    read_byte(8'hFA);
    read_byte(8'hA0);
    read_byte(8'h80);

    //    Protocol: tmk_keyboard wiki PC-9801-Keyboard, "Inhibiting key
    //    repeating 0x9C 0x70"; the Xe10's PC-9801-119 ACKs both bytes. NP2kai
    //    stores it as keyctrl.keyrep and keystat_down refuses a repeat when it
    //    is 0x70.
    config_tx_rx();
    write_port(1'b0, 8'h9C);
    read_byte(8'hFA);
    write_port(1'b0, 8'h70);
    read_byte(8'hFA);
    send_key(1'b1, 1'b0, 8'h1C);
    read_byte(8'h1D);
    repeat (1200) @(posedge clk);
    #1;
    if (irq) fail("0x9C 0x70 did not inhibit typematic repeat (a break+make pair appeared)");
    write_port(1'b0, 8'h9C);
    read_byte(8'hFA);
    write_port(1'b0, 8'h21);
    read_byte(8'hFA);
    repeat (430) @(posedge clk);
    read_byte(8'h9D);
    read_byte(8'h1D);
    $display("INFO: 0x9C repeat pair seen at %0t", $time);
    send_key(1'b0, 1'b0, 8'h1C);
    read_byte(8'h9D);
    repeat (600) @(posedge clk);
    if (irq) begin
      status_read(value);
      $display("INFO: quiet check irq=1 status=%02x", value);
      fail("typematic kept repeating after the key's break");
    end

    //    NP2kai keyboard_send: a full buffer drops the NEW byte and sets
    //    status 0x10; QEMU kbd_enqueue does the same at 256 entries; the die's
    //    1-byte RBR instead overwrites the OLD character and sets OE (datasheet:
    //    "the previously received character is overwritten and lost").
    do_reset;
    config_tx_rx();
    send_key(1'b1, 1'b0, 8'h76);
    send_key(1'b1, 1'b0, 8'h75);   send_key(1'b0, 1'b0, 8'h75);
    send_key(1'b1, 1'b0, 8'h16);   send_key(1'b0, 1'b0, 8'h16);
    send_key(1'b1, 1'b0, 8'h1E);   send_key(1'b0, 1'b0, 8'h1E);
    send_key(1'b1, 1'b0, 8'h26);   send_key(1'b0, 1'b0, 8'h26);
    send_key(1'b1, 1'b0, 8'h25);   send_key(1'b0, 1'b0, 8'h25);
    send_key(1'b1, 1'b0, 8'h2E);   send_key(1'b0, 1'b0, 8'h2E);
    send_key(1'b1, 1'b0, 8'h36);   send_key(1'b0, 1'b0, 8'h36);
    send_key(1'b0, 1'b0, 8'h76);
    send_key(1'b1, 1'b0, 8'h58);
    repeat (4) @(posedge clk); #1;
    status_read(value);
    if (value & 8'h10) fail("OE set prematurely before FIFO exceeded capacity 16");
    send_key(1'b1, 1'b0, 8'h0B);
    repeat (4) @(posedge clk); #1;
    status_read(value);
    if (!(value & 8'h10)) fail("a byte arriving with the receive side full did not set OE (NP2kai keyboard_send status|=0x10)");
    // The error clear (bit 4) clears OE without touching RXRDY (NP2kai o43).
    write_port(1'b1, 8'h11);
    status_read(value);
    if (value & 8'h10) fail("command bit 4 (ER) did not clear OE (NP2kai keyboard_o43)");
    if (!(value & 8'h02)) fail("ER cleared RXRDY: the unread byte is still there");
    // Drain all queued bytes: 1 in rx_latch + 16 in FIFO = 17 bytes total; the overrun byte (0x0B -> 0x67) was dropped.
    begin : drain_fifo
      integer drained;
      drained = 0;
      for (i = 0; i < 20; i = i + 1) begin
        timeout_count = 0;
        while (!irq && timeout_count < TICK + 10) begin
          @(posedge clk);
          timeout_count = timeout_count + 1;
        end
        if (irq) begin
          data_read(value);
          drained = drained + 1;
          if (value === 8'h67) fail("overrun byte (0x67) entered the full FIFO");
        end
      end
      if (drained != 17)
        fail("FIFO did not hold exactly 16 entries (+1 rx_latch = 17 drained bytes)");
    end
    $display("WAIVED: the die's 1-byte receiver OVERWRITES the previously received character on overrun (uPD8251A datasheet, OE); NP2kai (KB_BUF=128) and QEMU (256) drop the NEW byte, and this model follows them. Only a guest 17 bytes behind ever sees this, so changing the direction is a maintainer decision; a BREAK is never the byte dropped either way (each owed break keeps a queue slot, tb_pc9821_kbd_overrun_break).");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_8251: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_8251: FAIL (%0d errors)", errors);
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_8251: TIMEOUT");
  end

endmodule
