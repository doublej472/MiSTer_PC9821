`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIC_CMD:
// The 8259A's COMMAND and REQUEST-LATCH semantics, which the init-sequence bench does not reach: an ICW1 clears the mask, the latched requests and the in-service register (docs/probes/D3-XE10-PIR1.TXT:8 isr=00 after the ICWs with IR0 in service; FAIL-FIRST against the old keep); the OCW3 poll command answers the next command-port read as an acknowledge, 80|level or 07 with nothing pending, and an OCW3 without P cancels it (docs/probes/D3-XE10-PICP.TXT rows PL1-PL3; FAIL-FIRST); ICW1's LTIM makes the request follow the line, so a held line re-requests after its EOI (docs/probes/D3-XE10-PIR5.TXT:8 storm=01; FAIL-FIRST); OCW3 selects whether a command-port read returns the IRR or the ISR and only when RR is set; a masked request is latched but not forwarded; a non-specific EOI clears the highest-priority in-service level and only that one; a specific EOI clears exactly the level it names; a spurious acknowledge (nothing pending) is answered with the ICW2|7 vector, both while idle and through the acknowledge and the hold window after it (QEMU hw/intc/i8259.c:197-199); and after an acknowledge a still-held line does not re-request while a fresh rising edge does, which is the edge-triggered behaviour the authentic ITF selects.

// ICW1 clears the ISR: docs/probes/D3-XE10-PIR1.TXT:8 `ROW IC  tr=01 irr0=-- b=-- irr=00 isr=00 pre=01`.
// Poll: docs/probes/D3-XE10-PICP.TXT:8 `ROW PL1 tr=01 irr0=85 b=0785`, :11 `ROW PL2 tr=01 irr0=05 b=800401010782 irr=00 isr=00`,
// :14 `ROW PL3 tr=01 irr0=05 b=0505`.
// LTIM: docs/probes/D3-XE10-PIR5.TXT:8 `ROW LT  tr=01 irr0=-- b=-- irr=2D isr=00 pre=-- n0=40`.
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

  // Second instance with falling-edge withdraw enabled for LTIM+WD verification.
  reg        wd_cs = 0, wd_wr = 0, wd_rd = 0, wd_a0 = 0, wd_inta = 0;
  reg  [7:0] wd_din = 0, wd_ir_in = 0;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [7:0] wd_dout, wd_imr;
  wire [2:0] wd_irq, wd_acked_irq;
  wire       wd_hi7;
  /* verilator lint_on UNUSEDSIGNAL */
  wire [7:0] wd_vec, wd_irr, wd_isr;
  wire       wd_int_out, wd_any, wd_acked_valid;

  pc9821_pic #(.BASE_VEC(8'h08), .CASCADE_IRQ(-1), .WD_MASK(8'h01), .WD_UNMASKED(8'h01)) dut_wd (
      .clk(clk), .rst_n(rst_n), .cs(wd_cs), .wr(wd_wr), .rd(wd_rd), .a0(wd_a0),
      .din(wd_din), .dout(wd_dout), .ir_in(wd_ir_in), .int_out(wd_int_out),
      .int_vec(wd_vec), .int_irq(wd_irq), .int_hi7(wd_hi7), .int_any(wd_any),
      .late7_ok(1'b1), .int_acked_irq(wd_acked_irq), .int_acked_valid(wd_acked_valid),
      .inta(wd_inta), .dbg_imr(wd_imr), .dbg_irr(wd_irr), .dbg_isr(wd_isr)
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

  // The bus samples the read data in the read cycle itself (pc9821_iobus S_BYTE).
  task automatic read_live(output [7:0] v);
    begin
      @(negedge clk); cs = 1; rd = 1; wr = 0; a0 = 0;
      #1 v = dout;
      @(negedge clk); cs = 0; rd = 0;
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

  task automatic wd_write_cmd(input [7:0] v);
    begin
      @(negedge clk); wd_cs = 1; wd_wr = 1; wd_rd = 0; wd_a0 = 0; wd_din = v;
      @(negedge clk); wd_cs = 0; wd_wr = 0;
    end
  endtask

  task automatic wd_write_dat(input [7:0] v);
    begin
      @(negedge clk); wd_cs = 1; wd_wr = 1; wd_rd = 0; wd_a0 = 1; wd_din = v;
      @(negedge clk); wd_cs = 0; wd_wr = 0;
    end
  endtask

  task automatic wd_ack;
    begin
      @(negedge clk); wd_inta = 1;
      @(negedge clk); wd_inta = 0;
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
    check(dbg_isr == 8'h00,
          "ICW1 kept the in-service register: the Xe10 clears it (D3-XE10-PIR1.TXT:8 isr=00)");
    check(dbg_imr == 8'h00, "ICW1 cleared the IMR to something other than 0");
    check(int_out == 1'b0,  "ICW1 left INT asserted");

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

    // ---- the poll command, PICP rows PL1-PL3: IR0 and IR2 latched under IMR FF
    ir_in = 8'h00;
    write_cmd(8'h11);
    repeat (2) @(negedge clk);
    init_itf(8'hFF);
    ir_in = 8'h05;
    repeat (4) @(negedge clk);
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    write_cmd(8'h0C);
    read_live(rv);
    check(rv == 8'h07, "PL1: a poll with every request masked did not read 07 (D3-XE10-PICP.TXT:8 b=07..)");
    read_live(rv);
    check(rv == 8'h05, "PL1: the read after the poll did not return the IRR (D3-XE10-PICP.TXT:8 b=..85)");
    check(dbg_irr == 8'h05 && dbg_isr == 8'h00, "PL1: a poll with nothing unmasked moved the IRR or ISR");
    write_dat(8'hFA);
    write_cmd(8'h0C);
    read_live(rv);
    check(rv == 8'h80, "PL2: the poll did not read 80 for IR0 (D3-XE10-PICP.TXT:11 b=80..)");
    write_cmd(8'h0A);
    read_live(rv);
    check(rv == 8'h04, "PL2: the poll did not take IR0 from the IRR (b=..04..)");
    write_cmd(8'h0B);
    read_live(rv);
    check(rv == 8'h01, "PL2: the poll did not put IR0 in service (b=..01..)");
    read_live(rv);
    check(rv == 8'h01, "PL2: a plain read after OCW3 0B did not return the ISR (b=..01..)");
    write_cmd(8'h0C);
    read_live(rv);
    check(rv == 8'h07, "PL2: a poll with IR2 blocked by IR0 in service did not read 07 (b=..07..)");
    write_cmd(8'h20);
    write_cmd(8'h0C);
    read_live(rv);
    check(rv == 8'h82, "PL2: the poll after the EOI did not read 82 for IR2 (b=..82)");
    write_cmd(8'h20);
    check(dbg_irr == 8'h00 && dbg_isr == 8'h00, "PL2: the IRR or ISR is not 00 after the two EOIs (irr=00 isr=00)");
    write_dat(8'hFF);
    ir_in = 8'h05;
    repeat (4) @(negedge clk);
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    write_cmd(8'h0C);
    write_cmd(8'h0A);
    read_live(rv);
    check(rv == 8'h05, "PL3: OCW3 0A did not cancel the poll (D3-XE10-PICP.TXT:14 b=05..)");
    read_live(rv);
    check(rv == 8'h05, "PL3: the second read is not the IRR (b=..05)");
    check(dbg_isr == 8'h00, "PL3: a cancelled poll put a level in service");

    // ---- LTIM, PIR5 row LT: IR0 held high, level-triggered
    ir_in = 8'h00;
    write_cmd(8'h19);
    write_dat(8'h08);
    write_dat(8'h80);
    write_dat(8'h1D);
    write_dat(8'hFE);
    ir_in = 8'h01;
    repeat (4) @(negedge clk);
    check(int_out == 1'b1, "LTIM: a held line did not request");
    ack();
    repeat (4) @(negedge clk);
    write_cmd(8'h20);
    repeat (4) @(negedge clk);
    check(int_out == 1'b1,
          "LTIM: a line still high did not re-request after its EOI (D3-XE10-PIR5.TXT:8 n0=40 storm=01)");
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    check(dbg_irr == 8'h00 && int_out == 1'b0, "LTIM: the request did not follow the line down");
    ir_in = 8'h00;
    write_cmd(8'h11);
    repeat (2) @(negedge clk);
    init_itf(8'hFE);
    ir_in = 8'h01;
    repeat (4) @(negedge clk);
    ack();
    repeat (4) @(negedge clk);
    write_cmd(8'h20);
    repeat (4) @(negedge clk);
    check(int_out == 1'b0, "edge mode after LTIM: a held line re-requested");
    ir_in = 8'h00;

    // ---- Fail-first LTIM + WD: falling edge on a WD-enabled line in level mode (ICW1 LTIM=1)
    //      must NOT arm late-withdraw recovery; an INTA after the level drops must answer spurious
    //      (ICW2 | 7, int_acked_valid=0, ISR=0) per Intel 8259A datasheet & QEMU i8259.c:197-199.
    wd_ir_in = 8'h00;
    wd_write_cmd(8'h19); // ICW1: LTIM=1, SNGL=0, IC4=1
    wd_write_dat(8'h08); // ICW2: base 0x08
    wd_write_dat(8'h00); // ICW3
    wd_write_dat(8'h0D); // ICW4: 8086 mode
    wd_write_dat(8'hFE); // OCW1: unmask IR0
    wd_ir_in = 8'h01;
    repeat (4) @(negedge clk);
    check(wd_int_out == 1'b1 && wd_any == 1'b1, "LTIM+WD: held IR0 did not assert INT/int_any");
    wd_ir_in = 8'h00;    // Level drops before INTA
    repeat (2) @(negedge clk);
    check(wd_irr == 8'h00 && wd_int_out == 1'b0, "LTIM+WD: IRR/INT did not follow IR0 low");
    check(wd_any == 1'b0, "LTIM+WD: falling edge armed late_oh in level mode (int_any stayed 1)");
    wd_ack();
    repeat (2) @(negedge clk);
    check(wd_vec == 8'h0F, "LTIM+WD: INTA after dropped level returned non-spurious vector (want 0x0F)");
    check(wd_acked_valid == 1'b0, "LTIM+WD: INTA after dropped level set int_acked_valid=1");
    check(wd_isr == 8'h00, "LTIM+WD: INTA after dropped level set ISR bit for deasserted level");

    // Control: edge-triggered mode (ICW1 LTIM=0) with WD_UNMASKED=0x01 still recovers late INTA.
    wd_write_cmd(8'h11); // ICW1: LTIM=0, SNGL=0, IC4=1
    wd_write_dat(8'h08);
    wd_write_dat(8'h00);
    wd_write_dat(8'h0D);
    wd_write_dat(8'hFE);
    wd_ir_in = 8'h01;
    repeat (4) @(negedge clk);
    wd_ir_in = 8'h00;    // Falling edge withdraws IRR and arms late_oh in edge mode
    repeat (2) @(negedge clk);
    check(wd_irr == 8'h00 && wd_any == 1'b1, "Edge+WD control: falling edge did not arm late_oh");
    wd_ack();
    repeat (2) @(negedge clk);
    check(wd_vec == 8'h08 && wd_acked_valid == 1'b1 && wd_isr == 8'h01,
          "Edge+WD control: late-withdraw INTA did not recover IR0 vector/ISR");
    wd_write_cmd(8'h20);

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
