// tb_pc9821_pic: the 8259 in isolation. Expected values: NP2kai io/pic.c (`pic_o00` ICW1 `imr = 0; irr = 0;`,
// OCW2 EOI, `pic_irq` vector = base + IRQ and the IRR -> ISR acknowledge), which follows the 8259A
// datasheet; edge mode is the datasheet's (the ITF's ICW1 = 0x11), NP2kai is not its reference.
// The reset IMR is not asserted: NP2kai presets 0x7D, QEMU i8259 and MAME pic8259 reset to 0x00.

`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// The 8259: no INT out of reset (the reset IMR value itself is not asserted: no reference agrees on it and the ITF programs it), ICW1/ICW2, edge-triggered latching including no re-latch after INTA and a falling edge not withdrawing a request, INT with vector = base + IRQ, the IRR to ISR transfer on INTA, non-specific EOI, masking, no spurious INTA, and the same-cycle edge-set vs ack-clear collision (a new IR edge landing on the acknowledge edge of the same level must SURVIVE set-wins, docs/dev/single-cycle-event-discipline.md R3; FAIL-FIRST against the old clear-wins fold).

module tb_pc9821_pic;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, wr = 0, rd = 0, a0 = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  reg [7:0] ir_in = 0;
  wire int_out;
  wire [7:0] int_vec;
  reg inta = 0;

  // ==== DUT ====
  pc9821_pic #(.BASE_VEC(8'h08)) dut (
      .clk(clk),
      .rst_n(rst_n),
      .cs(cs),
      .wr(wr),
      .rd(rd),
      .a0(a0),
      .din(din),
      .dout(dout),
      .ir_in(ir_in),
      .int_out(int_out),
      .int_vec(int_vec),
      .inta(inta)
  );

  integer errors = 0;
  // ==== STIMULUS ====

  task fail(input [8*96-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task write_cmd(input [7:0] d);
    begin
      @(negedge clk); cs = 1; wr = 1; a0 = 0; din = d;
      @(negedge clk); cs = 0; wr = 0;
    end
  endtask
  task write_data(input [7:0] d);
    begin
      @(negedge clk); cs = 1; wr = 1; a0 = 1; din = d;
      @(negedge clk); cs = 0; wr = 0;
    end
  endtask
  task read_cmd(output [7:0] d);
    begin
      @(negedge clk); cs = 1; rd = 1; a0 = 0;
      @(negedge clk); d = dout; cs = 0; rd = 0;
    end
  endtask
  task read_data(output [7:0] d);
    begin
      @(negedge clk); cs = 1; rd = 1; a0 = 1;
      @(negedge clk); d = dout; cs = 0; rd = 0;
    end
  endtask

  task inta_pulse;
    begin
      @(negedge clk); inta = 1;
      @(negedge clk); inta = 0;
    end
  endtask

  task ir_rise(input [7:0] which);
    begin
      @(negedge clk); ir_in = 0;
      @(negedge clk); ir_in = which;
    end
  endtask

  task ir_fall;
    begin
      @(negedge clk); ir_in = 0;
    end
  endtask

  task wait_int_high;
    begin
      repeat (5) @(posedge clk);
    end
  endtask
  task wait_int_low;
    begin
      repeat (3) @(posedge clk);
    end
  endtask

  reg [7:0] value;
  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    repeat (2) @(negedge clk);

    if (int_out) fail("INT asserted at reset");

    write_cmd(8'h12);
    write_data(8'h08);

    write_data(8'hF9);

    ir_rise(8'h04);
    wait_int_high;
    if (!int_out) fail("INT did not assert on latched IRQ2");
    if (int_vec !== 8'h0A) fail("INT vector is not base+2");

    inta_pulse;
    wait_int_low;
    read_cmd(value);
    if (value !== 8'h00) fail("IRR not cleared after INTA");
    write_cmd(8'h0B);
    read_cmd(value);
    if (value !== 8'h04) fail("ISR did not show IRQ2 in service after INTA");

    repeat (4) @(posedge clk);
    if (int_out) fail("held IR level re-latched after INTA");
    write_cmd(8'h20);
    write_cmd(8'h0B);
    read_cmd(value);
    if (value !== 8'h00) fail("non-specific EOI did not clear the ISR");

    ir_rise(8'h02);
    wait_int_high;
    if (!int_out) fail("INT did not assert on latched IRQ1");
    ir_fall;
    repeat (3) @(posedge clk);
    if (!int_out) fail("falling edge withdrew an unacknowledged request");
    inta_pulse;
    wait_int_low;

    write_cmd(8'h20);
    repeat (3) @(posedge clk);
    if (int_out) fail("INT asserted after EOI with nothing pending");

    write_data(8'hFD);
    ir_rise(8'h04);
    repeat (6) @(posedge clk);
    if (int_out) fail("masked IRQ2 asserted INT");

    write_data(8'h00);
    wait_int_high;
    if (!int_out) fail("unmasked IRQ2 did not assert INT");
    inta_pulse;
    wait_int_low;

    write_cmd(8'h20);
    repeat (3) @(posedge clk);
    inta_pulse;
    repeat (5) @(posedge clk);
    if (int_out) fail("spurious INT after INTA with nothing pending");

    rst_n = 0;
    repeat (3) @(posedge clk);
    rst_n = 1;
    repeat (2) @(posedge clk);
    write_cmd(8'h10);
    write_data(8'h08);
    write_data(8'h80);
    write_data(8'h7F);
    read_data(value);
    if (value !== 8'h7F) fail("ICW1=0x10 left the data port unwritable");
    ir_rise(8'h04);
    repeat (3) @(posedge clk);
    if (int_out) fail("masked IRQ2 asserted INT after ICW1=0x10");
    write_data(8'hFB);
    repeat (3) @(posedge clk);
    if (!int_out) fail("unmasking IRQ2 did not assert INT after ICW1=0x10");
    inta_pulse;
    repeat (5) @(posedge clk);
    write_cmd(8'h20);

    rst_n = 0;
    repeat (3) @(posedge clk);
    rst_n = 1;
    repeat (2) @(posedge clk);
    write_cmd(8'h12);
    write_data(8'h08);
    write_data(8'h7F);
    read_data(value);
    if (value !== 8'h7F) fail("ICW1=0x12 ate the IMR write");

    rst_n = 0;
    repeat (3) @(posedge clk);
    rst_n = 1;
    repeat (2) @(posedge clk);
    write_cmd(8'h13);
    write_data(8'h08);
    write_data(8'h0D);
    write_data(8'h7F);
    read_data(value);
    if (value !== 8'h7F) fail("ICW1=0x13 did not reach the IMR");

    rst_n = 0;
    repeat (3) @(posedge clk);
    rst_n = 1;
    repeat (2) @(posedge clk);
    write_cmd(8'h11);
    write_data(8'h08);
    write_data(8'h80);
    write_data(8'h1D);
    write_data(8'h7F);
    read_data(value);
    if (value !== 8'h7F) fail("ICW1=0x11 sequence left a wrong IMR");

    rst_n = 0;
    repeat (3) @(posedge clk);
    rst_n = 1;
    repeat (2) @(posedge clk);
    write_cmd(8'h12);
    write_data(8'h08);
    write_data(8'hFB);
    ir_rise(8'h04);
    wait_int_high;
    ir_fall;
    repeat (3) @(posedge clk);
    if (!int_out) fail("collision setup: the first IRQ2 edge did not latch");
    @(negedge clk); inta = 1; ir_in = 8'h04;
    @(negedge clk); inta = 0;
    repeat (2) @(posedge clk);
    read_cmd(value);
    if (value !== 8'h04)
      fail("same-cycle edge-set was eaten by the ack clear (IRR != 0x04)");
  // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_PIC: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIC: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_PIC: timeout");
  end

endmodule
