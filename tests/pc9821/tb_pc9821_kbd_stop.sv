// ==== WHAT THIS PROVES ====
// No host stream puts a STOP make (0x60) in the guest's key stream unless the user pressed the one key NP2kai maps to STOP (Pause): an F11 tap must reach the guest as VF1 (0x52/0xD2) and a NumLock tap (the non-extended set-2 0x77) as keypad = (0x4D/0xCD), never as STOP, and the framework's normalized Pause token (Main_MiSTer sends the E1 14 77 E1 F0 14 F0 77 make sequence at key RELEASE with no break, user_io.cpp "pause does not have a break code"; hps_io normalizes it to one {pressed,extended,0x77} event, sys/hps_io.sv:340 `if(ps2_key_raw == 'hF014F077) ps2_key[9:0] <= 'h377;`) must reach the guest as the NP2kai tap pair 0x60 make + 0xE0 break and then SILENCE - no stuck STOP make and no typematic flood of a key that can never break.
// Main_MiSTer user_io.cpp send_keycode(): Pause ("pause does not have a break code") sends { 0xe1, 0x14, 0x77, 0xe1, 0xf0, 0x14, 0xf0, 0x77 } when press != 1.
// sys/hps_io.sv:340 `if(ps2_key_raw == 'hF014F077) ps2_key[9:0] <= 'h377; // pause  pressed`.
// NP2kai sdl/kbtrans.c {RETROK_PAUSE, 0x60} -> keystat.c keystat_send: make on down, code|0x80 on up; keyrepeat_proc returns while the repeat buffer is empty.

`timescale 1ns / 1ps

module tb_pc9821_kbd_stop;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, a0 = 0, wr = 0, rd = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg [10:0] ps2_key = 0;

  // ==== DUT ====
  pc9821_kbd #(
      .SYS_CLOCK_HZ(50_000_000), .XFER_TICK_CYCLES(26'd8),
      .REPEAT_DELAY(26'd30),
      .REPEAT_INTERVAL(26'd20)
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
  integer n_makes, n_breaks;
  reg [7:0] value;
  reg toggle = 0;

  reg [7:0] tx_bytes [0:15];
  integer   tx_count;
  reg [31:0] ps2_key_raw;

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

  // sys/hps_io.sv:383 `if(io_din == 5) ps2_key_raw <= 0;` clears at the command byte,
  // sys/hps_io.sv:427 `ps2_key_raw[31:0] <= {ps2_key_raw[23:0], io_din[7:0]};` shifts,
  // sys/hps_io.sv:337 `ps2_key <= {~ps2_key[10], pressed, extended, ps2_key_raw[7:0]};` emits.
  task host_event;
    begin
      ps2_key_raw = 32'd0;
      for (i = 0; i < tx_count; i = i + 1) begin
        ps2_key_raw = {ps2_key_raw[23:0], tx_bytes[i]};
      end
      @(negedge clk);
      toggle  = ~toggle;
      ps2_key = {toggle, (ps2_key_raw[15:8] != 8'hf0),
                 ((ps2_key_raw[15:8] != 8'hf0) ? (ps2_key_raw[15:8] == 8'he0)
                                               : (ps2_key_raw[23:16] == 8'he0)),
                 ps2_key_raw[7:0]};
      if (ps2_key_raw == 32'hE012E07C) ps2_key[9:0] = 10'h37C;
      if (ps2_key_raw == 32'h7CE0F012) ps2_key[9:0] = 10'h17C;
      if (ps2_key_raw == 32'hF014F077) ps2_key[9:0] = 10'h377;
      @(posedge clk);
      @(negedge clk);
    end
  endtask

  task host_key(input pressed, input extended, input [7:0] code);
    begin
      tx_count = 0;
      if (extended) begin
        tx_bytes[0] = 8'hE0;
        tx_count = 1;
      end
      if (!pressed) begin
        tx_bytes[tx_count] = 8'hF0;
        tx_count = tx_count + 1;
      end
      tx_bytes[tx_count] = code;
      tx_count = tx_count + 1;
      host_event();
    end
  endtask

  task host_pause_tap;
    begin
      tx_bytes[0] = 8'hE1; tx_bytes[1] = 8'h14; tx_bytes[2] = 8'h77; tx_bytes[3] = 8'hE1;
      tx_bytes[4] = 8'hF0; tx_bytes[5] = 8'h14; tx_bytes[6] = 8'hF0; tx_bytes[7] = 8'h77;
      tx_count = 8;
      host_event();
    end
  endtask

  task host_pause_tap_tight_pair;
    begin
      @(negedge clk);
      toggle = ~toggle;
      ps2_key = {toggle, 1'b1, 1'b1, 8'h77};
      @(posedge clk);
      @(negedge clk);
      toggle = ~toggle;
      ps2_key = {toggle, 1'b1, 1'b1, 8'h77};
      @(posedge clk);
      @(negedge clk);
    end
  endtask

  task read_byte_within(input [7:0] expected, input integer budget);
    begin
      timeout_count = 0;
      while (!irq && timeout_count < budget) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
      end
      if (!irq) begin
        $display("FAIL: keyboard byte %02x never arrived within %0d clk @ %0t",
                 expected, budget, $time);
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

  task expect_silent(input integer cycles, input [8*48-1:0] who);
    begin
      a0 = 1;
      for (i = 0; i < cycles; i = i + 1) begin
        @(posedge clk);
        #1;
        if (irq || dout[1]) begin
          @(negedge clk);
          a0 = 0;
          cs = 1;
          rd = 1;
          #1 value = dout;
          $display("FAIL: %0s produced a byte the stream must not contain (rx=%02x) @ %0t",
                   who, value, $time);
          errors = errors + 1;
          @(posedge clk);
          @(negedge clk);
          cs = 0;
          rd = 0;
          a0 = 1;
        end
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

    // NP2kai sdl/kbtrans.c lrcnv101/lrcnv106 have no RETROK_F11 row; wx/kbtrans.cpp labels it "VF1" (keystat.tbl 0x52); qemu-pc98 maps set-1 0x57 to 0x60 (secondary).
    // NumLock: Main_MiSTer ev2ps2 KEY_NUMLOCK -> keystat.tbl 0x4d.
    host_key(1'b1, 1'b0, 8'h78);
    read_byte_within(8'h52, 40);
    host_key(1'b0, 1'b0, 8'h78);
    read_byte_within(8'hD2, 40);
    expect_silent(16, "F11 tap");
    host_key(1'b1, 1'b0, 8'h77);
    read_byte_within(8'h4D, 40);
    host_key(1'b0, 1'b0, 8'h77);
    read_byte_within(8'hCD, 40);
    expect_silent(16, "NumLock tap");

    host_pause_tap();
    read_byte_within(8'h60, 40);
    read_byte_within(8'hE0, 12);

    // NP2kai keystat.tbl kbexflag row 0x60 is 0 (repeatable).
    expect_silent(3 * 30 + 3 * 20, "the Pause tap's aftermath");

    host_pause_tap();
    read_byte_within(8'h60, 40);
    read_byte_within(8'hE0, 12);
    expect_silent(3 * 30 + 3 * 20, "the second Pause tap's aftermath");

    host_key(1'b1, 1'b0, 8'h1C);
    read_byte_within(8'h1D, 40);
    host_key(1'b0, 1'b0, 8'h1C);
    read_byte_within(8'h9D, 40);
    expect_silent(16, "A key aftermath");

    // NP2kai keystat_send: make on down, code|0x80 on up, per tap.
    host_pause_tap_tight_pair();
    n_makes = 0;
    n_breaks = 0;
    for (i = 0; i < 4; i = i + 1) begin
      timeout_count = 0;
      while (!irq && timeout_count < 60) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
      end
      if (!irq) begin
        $display("FAIL: tight pair: only %0d of 4 STOP bytes arrived @ %0t", i, $time);
        errors = errors + 1;
        i = 4;
      end else begin
        @(negedge clk);
        a0 = 0;
        cs = 1;
        rd = 1;
        #1 value = dout;
        @(posedge clk);
        @(negedge clk);
        cs = 0;
        rd = 0;
        #1;
        if (value == 8'h60)      n_makes = n_makes + 1;
        else if (value == 8'hE0) n_breaks = n_breaks + 1;
        else begin
          $display("FAIL: tight pair produced %02x (not a STOP make/break) @ %0t", value, $time);
          errors = errors + 1;
        end
      end
    end
    if (n_makes != 2 || n_breaks != 2) begin
      $display("FAIL: tight pair: got %0d makes / %0d breaks, want 2 / 2 @ %0t",
               n_makes, n_breaks, $time);
      errors = errors + 1;
    end
    expect_silent(3 * 30 + 3 * 20, "the tight-pair aftermath");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_STOP: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_STOP: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000;
    $fatal(1, "TB_PC9821_KBD_STOP: TIMEOUT");
  end

endmodule
