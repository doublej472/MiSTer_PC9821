// ==== WHAT THIS PROVES ====
// A command response loaded in the exact clk the old response's last byte delivers must not be lost (defer-not-lose): the in-flight byte still reaches the guest, the new FA A0 83 of the 0x96 ID command is installed intact (resp_count 3, 0x83 at the shift top) instead of being clobbered by the deliver's bookkeeping, and the guest sees the whole ack sequence byte by byte.
// NP2kai io/serial.c keyboard_ctrl: keystat_ctrlsend clears keybrd.ctrls on the leading FA/FC before queueing new bytes.

`timescale 1ns / 1ps

module tb_pc9821_kbd_resp_race;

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

    @(negedge clk);
    a0 = 0; din = 8'hEE; cs = 1; wr = 1;
    @(negedge clk);
    din = 8'h96;
    @(negedge clk);
    cs = 0; wr = 0;

    repeat (2) @(negedge clk);
    if (dut.rx_latch !== 8'hFC) begin
      $display("FAIL: rx_latch = %02x want FC (the in-flight byte must still reach the guest)", dut.rx_latch);
      errors = errors + 1;
    end
    if (dut.resp_count !== 2'd3) begin
      $display("FAIL: resp_count = %0d want 3: the same-cycle command response was lost", dut.resp_count);
      errors = errors + 1;
    end
    if (dut.resp_id !== dut.RS_ID83) begin
      $display("FAIL: resp_id = %0d want the FA A0 83 sequence: the new response was clobbered by the deliver", dut.resp_id);
      errors = errors + 1;
    end

    read_byte(8'hFC);
    read_byte(8'hFA);
    read_byte(8'hA0);
    read_byte(8'h83);                      // byte 3 (NP2kai keystat_ctrlsend: FA A0 83)

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_RESP_RACE: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_RESP_RACE: FAIL (%0d errors)", errors);
  end

  initial begin
    #100_000;
    $fatal(1, "TB_PC9821_KBD_RESP_RACE: TIMEOUT");
  end

endmodule
