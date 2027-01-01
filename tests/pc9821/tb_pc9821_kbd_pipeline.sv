`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_KBD_PIPELINE:
// The keyboard's event pipeline depth is a PINNED CONTRACT, not a comment: a ps2_key toggle edge posts its FIFO byte on the THIRD clk_sys after the toggle (clk 1 = the translation ROM's registered read, clk 2 = the dedup table's clocked read, clk 3 = the event decision's enqueue), the deliver follows one clk later, and NOTHING is enqueued or delivered on the first two clk_sys. The event STREAM survives that pipeline: a burst of makes and breaks on consecutive clk_sys - including a duplicate make of a key pressed two clks earlier, a duplicate make on the very next clk, and a back-to-back make/break pair for one key - reaches the guest as one byte per event in order with both duplicates dropped; a locking key gives one alternating byte per physical press; the 8251 bit-3 reset keeps the held-key state.
// NP2kai io/serial.c keyboard_callback: one byte per key event, make on press and |0x80 on release; keystat.c mechanical-lock path: one alternating byte per physical press.

`default_nettype none

module tb_pc9821_kbd_pipeline;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;
  wire [7:0] dbg_events;
  wire [7:0] dbg_delivered;

  // ==== DUT ====
  pc9821_kbd #(.SYS_CLOCK_HZ(50_000_000), .XFER_TICK_CYCLES(26'd8)) dut (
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
      .dbg_events(dbg_events),
      .dbg_delivered(dbg_delivered)
  );

  integer errors = 0;
  integer timeout_count;
  reg [7:0] value;
  reg toggle = 0;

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

  // From a negedge: the toggle lands on the next posedge, one clk after the previous send_key's.
  task send_key_next(input pressed, input extended, input [7:0] code);
    begin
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

  task expect_silent(input [8*60-1:0] who);
    integer k;
    reg [7:0] st;
    begin
      for (k = 0; k < 16; k = k + 1) begin
        @(posedge clk);
        if (irq) begin
          $display("FAIL: %0s queued a byte (irq=%b)", who, irq);
          errors = errors + 1;
        end
      end
      @(negedge clk);
      a0 = 1; cs = 1; rd = 1;
      #1 st = dout;
      @(posedge clk);
      @(negedge clk);
      cs = 0; rd = 0;
      if (st[1]) begin
        $display("FAIL: %0s left RXRDY set (status=%02x)", who, st);
        errors = errors + 1;
      end
    end
  endtask

  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    #1;

    write_port(1'b1, 8'h5E);
    write_port(1'b1, 8'h05);

    @(negedge clk);
    a0      = 0;
    toggle  = ~toggle;
    ps2_key = {toggle, 1'b1, 1'b0, 8'h1C};
    @(posedge clk); #1;
    if (dbg_events !== 8'd0 || dbg_delivered !== 8'd0 || irq) begin
      fail("depth clk 1: the event already reached stage 3 (want stage 1 only)");
    end
    @(posedge clk); #1;
    if (dbg_events !== 8'd0 || dbg_delivered !== 8'd0 || irq) begin
      fail("depth clk 2: the event already reached stage 3 (want the table's read, not the decision)");
    end
    @(posedge clk); #1;
    if (dbg_events !== 8'd1) begin
      $display("FAIL: depth clk 3: the enqueue is not there (dbg_events=%0d)", dbg_events);
      errors = errors + 1;
    end
    if (dbg_delivered !== 8'd0 || irq)
      fail("depth clk 3: the deliver is on the enqueue's own clk (want one clk later)");
    @(posedge clk); #1;
    if (dout !== 8'h1D || !irq || dbg_delivered !== 8'd1) begin
      $display("FAIL: depth clk 4: dout=%02x irq=%b del=%0d, want 1D/1/1 (the deliver)",
               dout, irq, dbg_delivered);
      errors = errors + 1;
    end
    read_byte(8'h1D);
    send_key(1'b0, 1'b0, 8'h1C);
    read_byte(8'h9D);
    $display("KBD_PIPE: the event lands on clk 3 and delivers on clk 4");

    send_key(1'b1, 1'b0, 8'h1D);
    send_key_next(1'b1, 1'b0, 8'h1C);
    send_key_next(1'b1, 1'b0, 8'h1D);
    send_key_next(1'b1, 1'b0, 8'h24);
    send_key_next(1'b1, 1'b0, 8'h76);
    send_key_next(1'b1, 1'b0, 8'h16);
    send_key_next(1'b1, 1'b0, 8'h1E);
    send_key_next(1'b1, 1'b0, 8'h15);
    send_key_next(1'b1, 1'b0, 8'h15);
    send_key_next(1'b0, 1'b0, 8'h15);
    send_key_next(1'b0, 1'b0, 8'h1D);
    send_key_next(1'b0, 1'b0, 8'h1C);
    send_key_next(1'b0, 1'b0, 8'h24);
    send_key_next(1'b0, 1'b0, 8'h76);
    send_key_next(1'b0, 1'b0, 8'h16);
    send_key_next(1'b0, 1'b0, 8'h1E);
    @(posedge clk); @(posedge clk); #1;
    read_byte(8'h11);
    read_byte(8'h1D);
    read_byte(8'h12);
    read_byte(8'h00);
    read_byte(8'h01);
    read_byte(8'h02);
    read_byte(8'h10);
    read_byte(8'h90);
    read_byte(8'h91);
    read_byte(8'h9D);
    read_byte(8'h92);
    read_byte(8'h80);
    read_byte(8'h81);
    read_byte(8'h82);
    expect_silent("after the 14-byte burst (2 dropped duplicates)");
    $display("KBD_PIPE: the make/break stream is one byte per event, in order");

    send_key(1'b1, 1'b0, 8'h58);
    read_byte(8'h71);
    send_key(1'b1, 1'b0, 8'h58);
    send_key(1'b0, 1'b0, 8'h58);
    send_key(1'b0, 1'b0, 8'h58);
    expect_silent("a duplicate CAPS make / release pair");
    send_key(1'b1, 1'b0, 8'h58);
    read_byte(8'hF1);
    send_key(1'b0, 1'b0, 8'h58);
    expect_silent("a CAPS release after the toggle");

    // NP2kai keyboard_resetsignal keeps keystat.ref.
    send_key(1'b1, 1'b0, 8'h12);
    read_byte(8'h70);
    write_port(1'b1, 8'h3A);
    write_port(1'b1, 8'h32);
    write_port(1'b1, 8'h05);
    send_key(1'b1, 1'b0, 8'h12);
    expect_silent("a duplicate make after the bit-3 reset");
    send_key(1'b0, 1'b0, 8'h12);
    read_byte(8'hF0);
    $display("KBD_PIPE: the bit-3 reset keeps the dedup state (duplicate make silent, held break delivered)");

    send_key(1'b1, 1'b0, 8'h12);
    read_byte(8'h70);
    send_key(1'b1, 1'b0, 8'h12);
    expect_silent("a duplicate LShift make of a held key");
    send_key(1'b0, 1'b0, 8'h12);
    read_byte(8'hF0);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_PIPELINE: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_PIPELINE: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000;
    $fatal(1, "TB_PC9821_KBD_PIPELINE: TIMEOUT");
  end

endmodule

`default_nettype wire
