// ==== WHAT THIS PROVES ====
// TB_PC9821_KBD_PACE: the keyboard presents one byte per transfer tick (NP2kai io/serial.c keyboard_changeclock: pccore.realclock / 1920 = 2,457,600 / 1920 = 1280 byte-times/s), not one clk after the previous byte is read. The first byte after idle is still immediate; after a delivery the next FIFO byte is presented only after XFER_TICK_CYCLES, so a guest interrupt hook that reads port 0x41 itself BEFORE chaining (a disk image's HSB.EXE INT 09h hook at 0x2CE5/0x2C3D, which tracks the 0x70-0x74 modifiers) and then lets the chained BIOS handler read 0x41 again sees the SAME stale latch both times, instead of the peek consuming the next queued make or break and leaving a modifier stuck. A host burst is delivered with consecutive presentations a full tick apart and no byte is lost or reordered;  slow/ordinary typing (an idle longer than a tick) still presents its first byte immediately. The 8251 bit-3 keyboard reset clears the divider (the first byte after it is immediate again) while keeping the held-key dedup epoch, so a held key is never forgotten and its break still arrives.

`timescale 1ns / 1ps

module tb_pc9821_kbd_pace;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;

  localparam integer TICK = 64;

  // ==== DUT ====
  pc9821_kbd #(
      .SYS_CLOCK_HZ(50_000_000), .XFER_TICK_CYCLES(26'(TICK))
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

  integer errors = 0;
  integer timeout_count;
  integer i;
  integer gap;
  integer last_rx_time;
  reg [7:0] value;
  reg [7:0] peek;
  reg [7:0] chained;
  reg [7:0] collected [0:7];
  reg toggle = 0;

  reg irq_prev = 1'b0;
  integer rx_rise_time = 0;
  always @(posedge clk) begin
    #1;
    if (irq && !irq_prev) rx_rise_time = $time;
    irq_prev = irq;
  end

  // ==== CHECKS ====

  task fail(input [8*160-1:0] message);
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

  // NP2kai keyboard_i41: `status &= ~2`.
  task read_raw(output [7:0] v);
    begin
      @(negedge clk);
      a0 = 0;
      cs = 1;
      rd = 1;
      #1 v = dout;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      rd = 0;
      #1;
    end
  endtask

  task read_status(output [7:0] st);
    begin
      @(negedge clk);
      a0 = 1;
      cs = 1;
      rd = 1;
      #1 st = dout;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      rd = 0;
      #1;
    end
  endtask

  task wait_rx(input integer budget, output integer at);
    begin
      timeout_count = 0;
      while (!irq && timeout_count < budget) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
      end
      at = $time;
      if (!irq) fail("no keyboard byte presented within the budget");
      #1;
    end
  endtask

  task read_byte(input [7:0] expected);
    integer at;
    begin
      wait_rx(2 * TICK + 80, at);
      read_raw(value);
      if (value !== expected) begin
        $display("FAIL: keyboard byte got %02x want %02x @ %0t", value, expected, $time);
        errors = errors + 1;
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
    send_key(1'b0, 1'b0, 8'h1C);
    send_key(1'b1, 1'b0, 8'h1D);
    send_key(1'b0, 1'b0, 8'h1D);
    begin : burst
      reg [7:0] want [0:3];
      integer at;
      want[0] = 8'h1D; want[1] = 8'h9D; want[2] = 8'h11; want[3] = 8'h91;
      wait_rx(2 * TICK + 80, at);
      last_rx_time = rx_rise_time;
      read_raw(value);
      if (value !== want[0]) fail("burst byte 0 is not the first make (1D)");
      for (i = 1; i < 4; i = i + 1) begin
        wait_rx(3 * TICK + 80, at);
        gap = (rx_rise_time - last_rx_time) / 20;
        if (gap < TICK) begin
          $display("FAIL: burst byte %0d presented %0d clk after the previous one, not a transfer tick (%0d clk) @ %0t",
                   i, gap, TICK, $time);
          errors = errors + 1;
        end
        if (gap > TICK + 4) begin
          $display("FAIL: burst byte %0d presented %0d clk after the previous one, later than the tick (%0d clk) @ %0t",
                   i, gap, TICK, $time);
          errors = errors + 1;
        end
        last_rx_time = rx_rise_time;
        read_raw(value);
        if (value !== want[i]) begin
          $display("FAIL: burst byte %0d got %02x want %02x (lost or reordered) @ %0t",
                   i, value, want[i], $time);
          errors = errors + 1;
        end
      end
    end

    repeat (TICK + 8) @(posedge clk);

    send_key(1'b1, 1'b0, 8'h1C);
    send_key(1'b0, 1'b0, 8'h1C);
    begin : peek_case
      integer at;
      wait_rx(2 * TICK + 80, at);
      read_raw(peek);
      if (peek !== 8'h1D) fail("case (b): the first byte is not the make 1D");
      repeat (4) @(posedge clk);
      read_raw(chained);
      if (chained !== peek) begin
        $display("FAIL: the chained 0x41 read returned %02x, not the stale latch %02x (the peek consumed the next key) @ %0t",
                 chained, peek, $time);
        errors = errors + 1;
      end
      repeat (4) @(posedge clk);
      read_raw(chained);
      if (chained !== peek) begin
        $display("FAIL: an early 0x41 read returned %02x before the tick, not the stale latch %02x @ %0t",
                 chained, peek, $time);
        errors = errors + 1;
      end
      read_byte(8'h9D);
    end

    repeat (2000) @(posedge clk);
    begin : normal_typing
      integer at;
      reg [7:0] st;
      send_key(1'b1, 1'b0, 8'h1C);
      wait_rx(20, at);
      read_status(st);
      if (!st[1]) fail("case (c): an idle-time byte was delayed past its bound");
      read_raw(value);
      if (value !== 8'h1D) fail("case (c): the idle byte is not the make 1D");
      repeat (2000) @(posedge clk);
      send_key(1'b0, 1'b0, 8'h1C);
      wait_rx(20, at);
      read_status(st);
      if (!st[1]) fail("case (c): a normal-typing byte was delayed past its bound");
      read_raw(value);
      if (value !== 8'h9D) fail("case (c): the normal-typing byte is not the break 9D");
    end

    repeat (TICK + 8) @(posedge clk);
    send_key(1'b1, 1'b0, 8'h15);
    send_key(1'b0, 1'b0, 8'h15);
    send_key(1'b1, 1'b0, 8'h24);
    send_key(1'b0, 1'b0, 8'h24);
    read_byte(8'h10);
    read_byte(8'h90);
    read_byte(8'h12);
    read_byte(8'h92);

    repeat (TICK + 8) @(posedge clk);
    send_key(1'b1, 1'b0, 8'h12);
    send_key(1'b1, 1'b0, 8'h1C);
    send_key(1'b0, 1'b0, 8'h1C);
    send_key(1'b0, 1'b0, 8'h12);
    begin : modifier_overlap
      reg [7:0] want [0:3];
      integer at;
      integer got;
      want[0] = 8'h70; want[1] = 8'h1D; want[2] = 8'h9D; want[3] = 8'hF0;
      got = 0;
      for (i = 0; i < 4; i = i + 1) begin
        timeout_count = 0;
        while (!irq && timeout_count < 3 * TICK + 80) begin
          @(posedge clk);
          timeout_count = timeout_count + 1;
        end
        if (!irq) begin
          $display("FAIL: case (e): only %0d of 4 modifier bytes reached the guest (missing %02x) @ %0t",
                   got, want[i], $time);
          errors = errors + 1;
          i = 4;
        end else begin
          #1;
          read_raw(peek);
          collected[got] = peek;
          got = got + 1;
          repeat (4) @(posedge clk);
          read_raw(chained);
          if (chained !== peek) begin
            $display("FAIL: case (e): chained read got %02x, not the stale %02x (a modifier byte was stolen) @ %0t",
                     chained, peek, $time);
            errors = errors + 1;
          end
          if (peek !== want[i]) begin
            $display("FAIL: case (e): byte %0d is %02x want %02x (order/modifier state corrupted) @ %0t",
                     i, peek, want[i], $time);
            errors = errors + 1;
          end
        end
      end
      if (!(collected[0] === 8'h70 && collected[1] === 8'h1D &&
            collected[2] === 8'h9D && collected[3] === 8'hF0))
        fail("case (e): the delivered stream is not Shift make, A make, A break, Shift break");
    end

    // NP2kai keyboard_resetsignal keeps keystat.ref.
    repeat (TICK + 8) @(posedge clk);
    send_key(1'b1, 1'b0, 8'h1C);
    read_byte(8'h1D);
    begin : bit3_reset_join
      integer at;
      reg [7:0] st;
      // Immediately after 0x1D delivery (~60 clk of TICK still left), fire the 8251 bit-3 reset.
      write_port(1'b1, 8'h3A);
      write_port(1'b1, 8'h32);
      write_port(1'b1, 8'h05);
      // Duplicate make of the still-held key must remain silent (dedup state survived).
      send_key(1'b1, 1'b0, 8'h1C);
      repeat (8) @(posedge clk);
      if (irq)
        fail("case (f): the 8251 bit-3 reset cleared held-key state (duplicate make delivered)");
      // Release must deliver immediately (< 10 clk, well inside the original TICK=64 window),
      // proving both that bit-3 reset cleared the presentation pace AND kept held-key dedup.
      send_key(1'b0, 1'b0, 8'h1C);
      wait_rx(10, at);
      read_status(st);
      if (!st[1])
        fail("case (f): the byte after a bit-3 reset was not presented immediately");
      read_raw(value);
      if (value !== 8'h9D)
        fail("case (f): the held key's break did not survive the bit-3 reset");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_PACE: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_PACE: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_KBD_PACE: TIMEOUT");
  end

endmodule
