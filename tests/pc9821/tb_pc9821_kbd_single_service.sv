// ==== WHAT THIS PROVES ====
// One delivered byte produces exactly ONE interrupt request and the request dies with its 0x41 read: the re-poke's one-clk dip may not arm the edge-latched PIC in a normal service's dispatch-to-read window (the BIOS IRQ1 handler at BIOS.ROM 0x16640 reads 0x41 without checking RXRDY - so any request that survives the read re-processes the stale byte as a second keypress) and a read landing on the dip's recovery cycle cancels that edge atomically - while a genuinely unread byte still re-fires (tb_pc9821_kbd_repoke pins that side).
// BIOS IRQ1 handler BIOS.ROM 0x16640 reads 0x41 without checking RXRDY; its `in al,0x43; test al,0x38` gates only the error flags.

`timescale 1ns / 1ps

module tb_pc9821_kbd_single_service;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;

  // NP2kai keyboard_changeclock: 2,457,600 / 1920 = 1280 byte-times/s.
  localparam integer TICK_CYCLES = 50_000_000 / 1280;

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

  reg pic_prev  = 1'b0;
  reg pic_latch = 1'b0;
  reg pic_ack   = 1'b0;
  integer edges = 0;
  always @(posedge clk) begin
    pic_prev  <= irq;
    pic_latch <= (pic_latch & ~pic_ack) | (irq & ~pic_prev);
    if (irq && !pic_prev) edges = edges + 1;
  end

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

  task pic_dispatch;
    begin
      @(negedge clk);
      pic_ack = 1'b1;
      @(posedge clk);
      @(negedge clk);
      pic_ack = 1'b0;
    end
  endtask

  task wait_request;
    begin
      timeout_count = 0;
      while (!irq && timeout_count < 40) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
      end
      if (!irq) fail("no receive IRQ: the delivered byte never requested");
      #1;
    end
  endtask

  task read_byte(input [7:0] expected);
    begin
      wait_request();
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
  endtask

  task expect_exactly_one(input integer want, input [8*64-1:0] who);
    begin
      repeat (2 * TICK_CYCLES + 100) @(posedge clk);
      #1;
      if (edges != want) begin
        $display("FAIL: %0s: %0d request edges, want %0d (a re-fire re-processes the stale byte)", who, edges, want);
        errors = errors + 1;
      end
      if (pic_latch) fail("the PIC still holds a pending request after the byte was read");
      if (irq)       fail("the IRQ line is asserted after the byte was read");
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

    edges = 0;
    // Align 100 clocks before the post-reset transfer-tick wrap so a free-running divider
    // would expire inside the 200-clock service window below.
    repeat (TICK_CYCLES - 105) @(posedge clk);
    send_key(1'b1, 1'b0, 8'h1C);
    wait_request();
    if (edges != 1) fail("the delivery did not make exactly one request");
    pic_dispatch();
    repeat (200) @(posedge clk);
    read_byte(8'h1D);
    expect_exactly_one(1, "service window");

    edges = 0;
    send_key(1'b1, 1'b0, 8'h1D);
    wait_request();
    if (edges != 1) fail("the second delivery did not make exactly one request");
    pic_dispatch();
    timeout_count = 0;
    while (irq && timeout_count < 2 * TICK_CYCLES) begin
      @(posedge clk);
      #1;
      timeout_count = timeout_count + 1;
    end
    a0 = 1;
    #1;
    if (irq || !dout[1]) fail("no re-stroke low phase observed: scenario 2 is vacuous");
    @(posedge clk);
    @(negedge clk);
    a0 = 0;
    cs = 1;
    rd = 1;
    #1 value = dout;
    if (value !== 8'h11) begin
      $display("FAIL: keyboard byte got %02x want 11 @ %0t", value, $time);
      errors = errors + 1;
    end
    @(posedge clk);
    @(negedge clk);
    cs = 0;
    rd = 0;
    expect_exactly_one(1, "read-on-recovery");

    edges = 0;
    send_key(1'b0, 1'b0, 8'h1C);
    wait_request();
    pic_dispatch();
    read_byte(8'h9D);
    expect_exactly_one(1, "second byte");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_SINGLE_SERVICE: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_SINGLE_SERVICE: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_KBD_SINGLE_SERVICE: TIMEOUT");
  end

endmodule
