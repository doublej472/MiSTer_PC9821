`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIC_CMD:
// The 8259A's COMMAND and REQUEST-LATCH semantics, which the init-sequence bench does not reach: an ICW1 clears the mask and the latched requests but deliberately keeps the in-service register (NP2kai io/pic.c:326-337 leaves the isr clear disabled inside #if 0; FAIL-FIRST against the old clear); OCW3 selects whether a command-port read returns the IRR or the ISR and only when RR is set; a masked request is latched but not forwarded; a non-specific EOI clears the highest-priority in-service level and only that one; a specific EOI clears exactly the level it names; a spurious acknowledge (nothing pending) is answered with the ICW2|7 vector, both while idle and through the acknowledge and the hold window after it (QEMU hw/intc/i8259.c:197-199); and after an acknowledge a still-held line does not re-request while a fresh rising edge does, which is the edge-triggered behaviour the authentic ITF selects.

// ICW1 keeps the ISR: NP2kai io/pic.c:326-337 (`#if 0`); QEMU pic_reset_common clears it; the 8259A datasheet's ICW1 reset list does not name it.
// OCW3 RIS counts only with RR: QEMU hw/intc/i8259.c:250; NP2kai pic_o00 folds the stored RIS in only when RR is set.
// Edge latch persists: docs/probes/VSYNC.TXT in-service hold (`VC hold ... post_eoi=1`); docs/probes/PROBE.TXT:16 and T.TXT:16 `7d 00 00`.
// Non-specific EOI clears the highest-priority level: QEMU hw/intc/i8259.c:97 get_priority().
// Spurious ack answers ICW2 | 7: QEMU hw/intc/i8259.c:197-199.
// The ITF programs ICW1 = 0x11 (bios/xe10/BANK4.BIN @ 0x4BA5): D3 LTIM=0, edge-triggered.

`default_nettype none

module tb_pc9821_pic_cmd;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  reg        cs = 0, wr = 0, rd = 0;
  reg        a0 = 0;
  reg  [7:0] din = 0;
  wire [7:0] dout;
  reg  [7:0] ir_in = 0;
  wire       int_out;
  wire [7:0] int_vec;
  wire [2:0] int_irq;
  reg        inta = 0;
  wire [7:0] dbg_imr, dbg_irr, dbg_isr;

  // ==== DUT ====
  pc9821_pic #(.BASE_VEC(8'h08), .CASCADE_IRQ(7)) dut (
      .clk(clk), .rst_n(rst_n), .cs(cs), .wr(wr), .rd(rd), .a0(a0),
      .din(din), .dout(dout), .ir_in(ir_in), .int_out(int_out),
      .int_vec(int_vec), .int_irq(int_irq), .inta(inta),
      .dbg_imr(dbg_imr), .dbg_irr(dbg_irr), .dbg_isr(dbg_isr)
  );

  integer errors = 0;

  // ==== CHECKS ====

  task automatic check(input bit ok, input [1023:0] what);
    begin
      if (!ok) begin
        errors = errors + 1;
        $display("FAIL pic_cmd: %0s", what);
      end
    end
  endtask

  task automatic write_cmd(input [7:0] v);
    begin
      @(negedge clk); cs = 1; wr = 1; rd = 0; a0 = 0; din = v;
      @(negedge clk); cs = 0; wr = 0;
    end
  endtask

  task automatic write_dat(input [7:0] v);
    begin
      @(negedge clk); cs = 1; wr = 1; rd = 0; a0 = 1; din = v;
      @(negedge clk); cs = 0; wr = 0;
    end
  endtask

  task automatic read_cmd(output [7:0] v);
    begin
      @(negedge clk); cs = 1; rd = 1; wr = 0; a0 = 0;
      @(negedge clk); cs = 0; rd = 0;
      v = dout;
    end
  endtask

  task automatic ack;
    begin
      @(negedge clk); inta = 1;
      @(negedge clk); inta = 0;
    end
  endtask

  task automatic init_itf(input [7:0] mask);
    begin
      write_cmd(8'h11);
      write_dat(8'h08);
      write_dat(8'h80);
      write_dat(8'h1D);
      write_dat(mask);
    end
  endtask

  reg [7:0] rv;
  integer   i;

  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1;
    repeat (4) @(negedge clk);

    init_itf(8'h00);
    ir_in = 8'h02;
    repeat (4) @(negedge clk);
    ack();
    repeat (4) @(negedge clk);
    check(dbg_isr == 8'h02, "IRQ1 was not put in service by the acknowledge");
    check(dbg_imr == 8'h00, "the IMR is not what ICW2..IMR left it as");

    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    write_cmd(8'h11);
    repeat (2) @(negedge clk);
    check(dbg_isr == 8'h02,
          "ICW1 cleared the in-service register: NP2kai keeps it (io/pic.c:331-334)");
    check(dbg_imr == 8'h00, "ICW1 cleared the IMR to something other than 0");
    check(int_out == 1'b0,  "ICW1 left INT asserted");
    write_cmd(8'h20);
    repeat (2) @(negedge clk);
    check(dbg_isr == 8'h00,
          "a non-specific EOI did not clear the ICW1-surviving ISR bit");

    init_itf(8'h00);
    ir_in = 8'h10;
    repeat (4) @(negedge clk);
    write_cmd(8'h0A);
    read_cmd(rv);
    check(rv == 8'h10, "OCW3 RR=1 RIS=0 did not select the IRR");

    ack();
    repeat (4) @(negedge clk);
    write_cmd(8'h0B);
    read_cmd(rv);
    check(rv == 8'h10, "OCW3 RR=1 RIS=1 did not select the ISR");

    write_cmd(8'h08);
    read_cmd(rv);
    check(rv == 8'h10, "OCW3 RIS without RR changed the selected register");

    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    write_cmd(8'h20);
    repeat (4) @(negedge clk);
    init_itf(8'hFF);
    ir_in = 8'h04;
    repeat (6) @(negedge clk);
    check(dbg_irr == 8'h04, "a masked request was not latched into the IRR");
    check(int_out == 1'b0,  "a masked request asserted INT");

    ir_in = 8'h00;
    write_cmd(8'h11);
    repeat (2) @(negedge clk);
    init_itf(8'h00);
    ir_in = 8'h04;
    repeat (4) @(negedge clk);
    ack();
    repeat (4) @(negedge clk);
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    check(dbg_isr == 8'h04, "IRQ2 did not enter service");

    ir_in = 8'h01;
    repeat (4) @(negedge clk);
    ack();
    repeat (4) @(negedge clk);
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    check(dbg_isr == 8'h05, "IRQ0 and IRQ2 are not both in service");

    write_cmd(8'h20);
    repeat (4) @(negedge clk);
    check(dbg_isr == 8'h04,
          "a non-specific EOI did not clear exactly the highest-priority level");

    write_cmd(8'h62);
    repeat (4) @(negedge clk);
    check(dbg_isr == 8'h00, "specific EOI level 2 did not clear IRQ2");

    ir_in = 8'h04;
    repeat (4) @(negedge clk);
    ack();
    repeat (4) @(negedge clk);
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    check(dbg_isr == 8'h04, "IRQ2 did not re-enter service on a fresh edge");
    write_cmd(8'h67);
    repeat (4) @(negedge clk);
    check(dbg_isr == 8'h04, "specific EOI cleared a level that was not in service");
    write_cmd(8'h62);
    repeat (4) @(negedge clk);

    ir_in = 8'h00;
    write_cmd(8'h11);
    repeat (2) @(negedge clk);
    init_itf(8'h00);
    repeat (4) @(negedge clk);
    check(int_out == 1'b0, "INT is asserted with nothing pending");
    check(int_vec == (8'h08 | 8'h07),
          "the spurious vector is not ICW2 | 7");
    // Spurious INTA answers irq_base + 7: QEMU i8259.c:197-199.
    ack();
    for (i = 0; i < 6; i = i + 1) begin
      check(int_vec == (8'h08 | 8'h07),
            "the vector published by a spurious acknowledge is not ICW2 | 7");
      @(negedge clk);
    end
    check(dbg_isr == 8'h00, "a spurious acknowledge set an in-service bit");

    ir_in = 8'h08;
    repeat (4) @(negedge clk);
    check(int_out == 1'b1, "IRQ3 did not assert INT");
    ack();
    repeat (8) @(negedge clk);
    check(dbg_isr == 8'h08, "IRQ3 did not enter service");
    write_cmd(8'h20);
    repeat (8) @(negedge clk);
    check(int_out == 1'b0,
          "a still-held line re-requested after its acknowledge: this is level-triggered behaviour, and the ITF selects edge (ICW1 0x11 at BANK4@0x4BA5)");

    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    ir_in = 8'h08;
    repeat (4) @(negedge clk);
    check(int_out == 1'b1, "a fresh rising edge did not re-request");

    ir_in = 8'h00;
    write_cmd(8'h11);
    repeat (2) @(negedge clk);
    init_itf(8'h00);
    for (i = 0; i < 7; i = i + 1) begin
      ir_in = 8'h01 << i;
      repeat (4) @(negedge clk);
      check(int_vec == (8'h08 | i[7:0]),
            "a single pending line did not publish ICW2 | IRQ");
      ir_in = 8'h00;
      repeat (4) @(negedge clk);
      ack();
      repeat (2) @(negedge clk);
      write_cmd(8'h20);
      repeat (4) @(negedge clk);
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PIC_CMD: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIC_CMD: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_PIC_CMD: FAIL (watchdog)");
  end

endmodule

`default_nettype wire
