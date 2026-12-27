`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// Drives the real pc9821_pic with every 8259 register the machine can reach - ICW1-4, OCW1/OCW2/OCW3 - and checks each result against NP2kai io/pic.c, one named case per register semantics. OCW3 special mask mode (ESMM/SMM) and OCW2 priority rotation (R/SL/EOI) are implemented and asserted, so those cases pass. The six cases where NP2kai's model diverges from the datasheet or the Xe10 (its RIS latches without RR, its ICW3 count ignores SNGL, its ICW4 ignores AEOI, its reset presets the IMR, its cascade scan has no SFNM flag, its ICW1 keeps the in-service register) print a WAIVED line instead of asserting NP2kai: five of them assert the RTL against QEMU hw/intc/i8259.c instead (RIS gated on RR, SNGL ending the sequence after ICW2, AEOI setting no ISR bit, an IC4=0 ICW1 clearing SFNM, an ICW1 clearing the ISR as the Xe10 does in docs/probes/D3-XE10-PIR1.TXT; FAIL-FIRST against the old keep), and the reset IMR (RTL 0xFF; QEMU and MAME 0x00) is not asserted because the ITF programs the IMR before enabling interrupts. The vector takes ICW2 bits 7:3 only (pic.c `(icw[1] & 0xf8) | num`), asserted both tracked and at the acknowledge edge. AEOI is implemented in full against that datasheet/QEMU/ao486 answer: no ISR bit is set in AEOI mode and an OCW2 with R=1, SL=0, EOI=0 arms rotate-on-auto-EOI, so each acknowledge advances the priority pointer and the second of two pending levels is serviced (asserted). The in-service block is asserted to follow that rotation base too: with pry=3 an IRQ4 already in service blocks IRQ0 and permits IRQ3. An ICW1 with IC4=0 zeroes the ICW4 functions (the 8259A data sheet's ICW1 sequence; QEMU pic_reset_common): after an ICW4 that set AEOI an acknowledge sets the ISR bit again, and after the ITF's SFNM ICW4 an in-service IR7 blocks a fresh IR7 (FAIL-FIRST: the old RTL kept both flags from the previous ICW4). OCW2 80h with a level in service leaves the priority pointer, the Xe10's answer (docs/probes/XAUTO-XE10-PICROT.TXT rows RB, IR0 still first after 80h and a specific EOI) where NP2kai rotates; that case's expected value is the capture's, not NP2kai's (FAIL-FIRST: the old RTL served IR2 first). The rotate-in-AEOI set and clear (OCW2 R/SL/EOI = 100 and 000) ignore the L bits, the data sheet's OCW2 table, QEMU `cmd = val >> 5` and MAME `data & 0xe0`: 87h arms the rotation and 07h disarms it (FAIL-FIRST: the old RTL acted only on 80h and 00h). Under SFNM with the priority rotated, a slave in service still blocks the master levels ranked below it and admits another slave request (NP2kai io/pic.c, MAME irq_timer_tick; FAIL-FIRST: the old RTL let the lower levels nest).

`default_nettype none

module tb_pc9821_pic_ref;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  reg        cs = 0, wr = 0, rd = 0, a0 = 0;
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

  integer errors = 0, cases = 0, waivers = 0;

  // ==== STIMULUS ====

  task automatic check(input [8*40-1:0] name, input [15:0] got, input [15:0] want);
    begin
      cases = cases + 1;
      if (got !== want) begin
        $display("MISMATCH %0s: rtl=0x%02x np2kai=0x%02x", name, got[7:0], want[7:0]);
        errors = errors + 1;
      end
      else $display("ok       %0s = 0x%02x", name, got[7:0]);
    end
  endtask

  task automatic waive(input [8*40-1:0] name, input [15:0] rtl, input [15:0] np2);
    begin
      cases = cases + 1;
      waivers = waivers + 1;
      $display("WAIVED   %0s: rtl=0x%02x np2kai=0x%02x (RTL follows the datasheet/QEMU)",
               name, rtl[7:0], np2[7:0]);
    end
  endtask

  task automatic waive_qemu(input [8*40-1:0] name, input [15:0] rtl, input [15:0] np2,
                            input [15:0] qemu);
    begin
      waive(name, rtl, np2);
      if (rtl[7:0] !== qemu[7:0]) begin
        $display("MISMATCH %0s: rtl=0x%02x qemu=0x%02x (the answer the waiver credits)",
                 name, rtl[7:0], qemu[7:0]);
        errors = errors + 1;
      end
    end
  endtask

  task automatic reset_pic;
    begin
      rst_n = 0; ir_in = 0; inta = 0;
      repeat (3) @(negedge clk);
      rst_n = 1;
      repeat (2) @(negedge clk);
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
      @(negedge clk); cs = 0; rd = 0; v = dout;
    end
  endtask

  task automatic read_dat(output [7:0] v);
    begin
      @(negedge clk); cs = 1; rd = 1; wr = 0; a0 = 1;
      @(negedge clk); cs = 0; rd = 0; v = dout;
    end
  endtask

  task automatic ack;
    begin
      @(negedge clk); inta = 1;
      @(negedge clk); inta = 0;
      repeat (6) @(negedge clk);
    end
  endtask

  // The ITF's own init (BANK4@0x4BA5): ICW1=0x11, ICW2=0x08, ICW3=0x80, ICW4=0x1D.
  task automatic init_itf(input [7:0] mask);
    begin
      write_cmd(8'h11); write_dat(8'h08); write_dat(8'h80);
      write_dat(8'h1D); write_dat(mask);
    end
  endtask

  reg [7:0] rv;

  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;

    reset_pic();
    init_itf(8'h7D);
    read_dat(rv);
    check("icw_imr_roundtrip", rv, 8'h7D);

    reset_pic();
    init_itf(8'h00);
    ir_in = 8'h02;
    repeat (6) @(negedge clk);
    check("vec_base_plus_irq", int_vec, 8'h09);
    ack();

    reset_pic();
    init_itf(8'h00);
    ir_in = 8'h10;
    repeat (6) @(negedge clk);
    write_cmd(8'h0A);
    read_cmd(rv);
    check("ocw3_rr_reads_irr", rv, 8'h10);
    ack();
    write_cmd(8'h0B);
    read_cmd(rv);
    check("ocw3_rr_ris_reads_isr", rv, 8'h10);

    reset_pic();
    init_itf(8'h00);
    ir_in = 8'h04;
    repeat (6) @(negedge clk);
    ack();
    write_cmd(8'h0B); read_cmd(rv);
    check("eoi_precondition_isr", rv, 8'h04);
    write_cmd(8'h20);
    write_cmd(8'h0B); read_cmd(rv);
    check("ocw2_non_specific_eoi", rv, 8'h00);

    reset_pic();
    init_itf(8'h00);
    ir_in = 8'h04;
    repeat (6) @(negedge clk);
    ack();
    write_cmd(8'h62);
    write_cmd(8'h0B); read_cmd(rv);
    check("ocw2_specific_eoi", rv, 8'h00);

    reset_pic();
    init_itf(8'h00);
    ir_in = 8'h04;
    repeat (6) @(negedge clk);
    ack();
    write_cmd(8'h68);
    write_dat(8'h04);
    ir_in = 8'h14;
    repeat (8) @(negedge clk);
    check("smm_lower_priority_forwarded", {15'b0, int_out}, 16'h0001);
    check("smm_lower_priority_vector", int_vec, 8'h0C);

    reset_pic();
    init_itf(8'h00);
    ir_in = 8'h04;
    repeat (6) @(negedge clk);
    ack();
    write_cmd(8'h68);
    write_dat(8'h04);
    write_cmd(8'h08);
    ir_in = 8'h14;
    repeat (8) @(negedge clk);
    check("smm_esmm_preserved", {15'b0, int_out}, 16'h0001);

    reset_pic();
    init_itf(8'h00);
    write_cmd(8'hC2);
    ir_in = 8'h09;
    repeat (6) @(negedge clk);
    check("ocw2_rotate_set_priority", int_vec, 8'h0B);

    reset_pic();
    init_itf(8'h00);
    ir_in = 8'h04;
    repeat (6) @(negedge clk);
    ack();
    write_cmd(8'hA0);
    ir_in = 8'h09;
    repeat (6) @(negedge clk);
    check("ocw2_rotate_on_eoi", int_vec, 8'h0B);

    reset_pic();
    init_itf(8'h00);
    ir_in = 8'h04;
    repeat (6) @(negedge clk);
    ack();
    write_cmd(8'hE2);
    ir_in = 8'h09;
    repeat (6) @(negedge clk);
    check("ocw2_specific_eoi_rotate", int_vec, 8'h0B);

    // OCW2 80h with IR0 in service, then the specific EOI 60h: IR0 still ranks first (the Xe10,
    // docs/probes/XAUTO-XE10-PICROT.TXT rows RB `order= 08 0A` 3/3; NP2kai io/pic.c:305 rotates).
    reset_pic();
    init_itf(8'h00);
    ir_in = 8'h01;
    repeat (6) @(negedge clk);
    ack();
    ir_in = 8'h00;
    write_cmd(8'h80);
    write_cmd(8'h60);
    repeat (2) @(negedge clk);
    ir_in = 8'h05;
    repeat (6) @(negedge clk);
    check("ocw2_80_in_service_keeps_pointer", int_vec, 8'h08);

    // In-service block counts from pry: QEMU hw/intc/i8259.c:80-105; NP2kai io/pic.c:156-166.
    reset_pic();
    init_itf(8'h00);
    write_cmd(8'hC2);
    ir_in = 8'h10;
    repeat (6) @(negedge clk);
    check("rot_precondition_vec", int_vec, 8'h0C);
    ack();
    write_cmd(8'h0B); read_cmd(rv);
    check("rot_precondition_isr", rv, 8'h10);
    ir_in = 8'h11;
    repeat (8) @(negedge clk);
    check("rot_isr_blocks_lower", {15'b0, int_out}, 16'h0000);
    ir_in = 8'h19;
    repeat (8) @(negedge clk);
    check("rot_isr_permits_higher", {15'b0, int_out}, 16'h0001);
    check("rot_isr_permits_higher_vec", int_vec, 8'h0B);

    // NP2kai def_master imr=0x7d (pic.c:45); QEMU imr = 0 (hw/intc/i8259_common.c:40); MAME m_imr = 0 (pic8259.cpp:437). Not asserted.
    reset_pic();
    read_dat(rv);
    waive("reset_imr", rv, 8'h7D);

    // ICW1 and the ISR: NP2kai keeps it (io/pic.c:326-337, the clear under `#if 0`); QEMU pic_reset_common and the Xe10
    // clear it (docs/probes/D3-XE10-PIR1.TXT:8 `ROW IC  tr=01 irr0=-- b=-- irr=00 isr=00 pre=01`).
    reset_pic();
    init_itf(8'h00);
    ir_in = 8'h04;
    repeat (6) @(negedge clk);
    ack();
    write_cmd(8'h11);
    write_cmd(8'h0B); read_cmd(rv);
    waive_qemu("icw1_clears_isr", rv, 8'h04, 8'h00);

    // NP2kai latches RIS without RR (pic.c:315-318, :378).
    reset_pic();
    init_itf(8'h00);
    ir_in = 8'h02;
    repeat (6) @(negedge clk);
    ack();
    write_cmd(8'h09);
    read_cmd(rv);
    waive("ocw3_ris_without_rr", rv, 8'h02);
    // QEMU hw/intc/i8259.c:249-250 and MAME pic8259.cpp:266-267 gate RIS on RR.
    check("ocw3_ris_without_rr_keeps_irr", rv, 8'h00);
    // With the ISR selected, OCW3 RR=0 RIS=0 keeps it: all three references agree.
    write_cmd(8'h0B);
    write_cmd(8'h08);
    read_cmd(rv);
    check("ocw3_rr0_keeps_isr_selected", rv, 8'h02);

    reset_pic();
    write_cmd(8'h11); write_dat(8'h0D); write_dat(8'h80);
    write_dat(8'h1D); write_dat(8'h00);
    ir_in = 8'h02;
    repeat (6) @(negedge clk);
    check("vec_icw2_low_bits_ignored", int_vec, 8'h09);
    @(negedge clk); inta = 1;
    @(negedge clk); inta = 0;
    check("vec_icw2_low_bits_ignored_at_ack", int_vec, 8'h09);
    repeat (6) @(negedge clk);

    // NP2kai stores ICW4 but never reads AEOI (pic.c:336/363): it sets the ISR and reads 0x02; QEMU/ao486/datasheet model AEOI.
    reset_pic();
    write_cmd(8'h11); write_dat(8'h08); write_dat(8'h80);
    write_dat(8'h0B);
    write_dat(8'h00);
    ir_in = 8'h02;
    repeat (6) @(negedge clk);
    ack();
    write_cmd(8'h0B); read_cmd(rv);
    // QEMU i8259.c:159 `if (s->auto_eoi)` acknowledges without setting the ISR bit.
    waive_qemu("icw4_aeoi", rv, 8'h02, 8'h00);

    // AEOI rotate: ao486 rtl/soc/pic/pic.v; NP2kai has none.
    reset_pic();
    write_cmd(8'h11); write_dat(8'h08); write_dat(8'h80);
    write_dat(8'h0B);
    write_dat(8'h00);
    write_cmd(8'h80);
    ir_in = 8'h01;
    repeat (6) @(negedge clk);
    check("aeoi_first_service", int_vec, 8'h08);
    ack();
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    ir_in = 8'h03;
    repeat (8) @(negedge clk);
    check("aeoi_rotate_second_service", int_vec, 8'h09);

    // Rotate advances from the acked IRQ: QEMU pic_intack `priority_add = (irq + 1) & 7`.
    reset_pic();
    write_cmd(8'h11); write_dat(8'h08); write_dat(8'h80);
    write_dat(8'h0B);
    write_dat(8'h00);
    write_cmd(8'h80);
    ir_in = 8'h08;
    repeat (6) @(negedge clk);
    check("aeoi_lone_irq3_service", int_vec, 8'h0B);
    ack();
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    ir_in = 8'h11;
    repeat (8) @(negedge clk);
    check("aeoi_rotate_irq4_over_irq0", int_vec, 8'h0C);
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    ir_in = 8'h13;
    repeat (8) @(negedge clk);
    check("aeoi_rotate_from_acked_irq", int_vec, 8'h0C);

    // Rotate-in-AEOI set/clear ignores L: 8259A data sheet OCW2 table (L used only with SL=1);
    // QEMU hw/intc/i8259.c `cmd = val >> 5`; MAME pic8259.cpp `switch (data & 0xe0)`. NP2kai has no AEOI.
    reset_pic();
    write_cmd(8'h11); write_dat(8'h08); write_dat(8'h80);
    write_dat(8'h0B);
    write_dat(8'h00);
    write_cmd(8'h87);
    ir_in = 8'h01;
    repeat (6) @(negedge clk);
    ack();
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    ir_in = 8'h03;
    repeat (8) @(negedge clk);
    check("ocw2_87_sets_aeoi_rotate", int_vec, 8'h09);

    reset_pic();
    write_cmd(8'h11); write_dat(8'h08); write_dat(8'h80);
    write_dat(8'h0B);
    write_dat(8'h00);
    write_cmd(8'h80);
    write_cmd(8'h07);
    ir_in = 8'h01;
    repeat (6) @(negedge clk);
    ack();
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    ir_in = 8'h03;
    repeat (8) @(negedge clk);
    check("ocw2_07_clears_aeoi_rotate", int_vec, 8'h08);

    // NP2kai's ICW3 count ignores SNGL (pic.c:365).
    reset_pic();
    write_cmd(8'h12); write_dat(8'h08); write_dat(8'h7F);
    read_dat(rv);
    // QEMU i8259.c:303 ends the sequence after ICW2 when single.
    waive_qemu("icw1_sngl_sequence", rv, 8'h00, 8'h7F);

    // ICW1 with IC4=0 zeroes the ICW4 functions: Intel 8259A datasheet ICW1 item f; QEMU hw/intc/i8259_common.c:48,:50.
    // NP2kai agrees only because it has no AEOI (io/pic.c:200).
    reset_pic();
    write_cmd(8'h11); write_dat(8'h08); write_dat(8'h80);
    write_dat(8'h0B);
    write_dat(8'h00);
    write_cmd(8'h12);
    write_dat(8'h08);
    write_dat(8'h00);
    ir_in = 8'h02;
    repeat (6) @(negedge clk);
    check("icw1_ic4_0_clears_aeoi_vec", int_vec, 8'h09);
    ack();
    write_cmd(8'h0B); read_cmd(rv);
    check("icw1_ic4_0_clears_aeoi", rv, 8'h02);
    // SFNM: QEMU hw/intc/i8259.c:91 (cascade exemption only under special_fully_nested_mode && master); NP2kai has no SFNM flag (io/pic.c:172-185), waived.
    reset_pic();
    init_itf(8'h00);
    write_cmd(8'h10);
    write_dat(8'h08);
    write_dat(8'h80);
    write_dat(8'h00);
    ir_in = 8'h80;
    repeat (6) @(negedge clk);
    check("icw1_ic4_0_sfnm_first_vec", int_vec, 8'h0F);
    ack();
    ir_in = 8'h00;
    repeat (4) @(negedge clk);
    ir_in = 8'h80;
    repeat (8) @(negedge clk);
    waive_qemu("icw1_ic4_0_clears_sfnm", {15'b0, int_out}, 16'h0001, 16'h0000);

    // SFNM after a rotate: the slave in service still blocks the master levels ranked below it (NP2kai io/pic.c:169-173;
    // MAME pic8259.cpp irq_timer_tick `if sfnm and in-service don't continue`), and not itself.
    reset_pic();
    init_itf(8'h00);
    write_cmd(8'hC1);
    ir_in = 8'h80;
    repeat (6) @(negedge clk);
    check("sfnm_rot_cascade_vec", int_vec, 8'h0F);
    ack();
    ir_in = 8'h02;
    repeat (8) @(negedge clk);
    check("sfnm_rot_blocks_lower", {15'b0, int_out}, 16'h0000);
    ir_in = 8'h82;
    repeat (8) @(negedge clk);
    check("sfnm_rot_cascade_again", {15'b0, int_out}, 16'h0001);
    check("sfnm_rot_cascade_again_vec", int_vec, 8'h0F);
    ack();
    write_cmd(8'h67);
    repeat (8) @(negedge clk);
    check("sfnm_rot_lower_after_eoi_vec", int_vec, 8'h09);
    check("sfnm_rot_lower_after_eoi", {15'b0, int_out}, 16'h0001);

    // ==== VERDICT ====
    $display("NOTE pic_ref: %0d cases, %0d mismatched, %0d waived", cases, errors, waivers);
    if (errors == 0) begin
      $display("TB_PC9821_PIC_REF: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIC_REF: FAIL (%0d of %0d cases)", errors, cases);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_PIC_REF: TIMEOUT");
  end

endmodule

`default_nettype wire
