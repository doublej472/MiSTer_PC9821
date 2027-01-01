`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_IRQ9_SHARE: shared IDE (ATA) and CD-ROM (ATAPI) interrupts on IRQ9 (slave 8259A IR1, vector 0x11) routed through pc9821_irq_share deliver every overlapping interrupt without withdrawal or loss: (1) with ata_irq holding IR1 pending, cd_irq rising at every offset 0..23 cycles before INTA emits a 1-cycle low bubble on slave_irq[1] that does NOT withdraw IRQ9 (slave WD_FILTER bit 1 = 1), answering vector 0x11 (never spurious 0x17 or 0x0F); (2) after the first IRQ9 is acknowledged (with ata_irq still high) and cd_irq rises, pc9821_irq_share generates a second rising edge so a second IRQ9 (0x11) is delivered (a bare OR gate loses it); (3) the slave IR1 withdraw-filter boundary is exact: a 1-cycle low withdraws nothing while a 2-cycle low withdraws the pending IRQ9.
// ==== DUT ====
// ==== CHECKS ====
// ==== VERDICT ====

module tb_pc9821_irq9_share;

  localparam integer CLK_HZ = 50_000_000;

  reg clk = 0;
  always #10 clk = ~clk;

  reg reset = 1;
  reg ata_irq = 0, cd_irq = 0;
  wire ide_irq;

  pc9821_irq_share share (
      .clk(clk), .reset(reset), .irq_a(ata_irq), .irq_b(cd_irq), .irq(ide_irq)
  );

  reg  [15:0] pic_addr = 16'h0000;
  reg         pic_wr = 0, pic_rd = 0;
  reg  [7:0]  pic_din = 8'h00;
  reg         pic_master_cs = 0, pic_slave_cs = 0;
  reg         pic_rst_n = 0;
  wire [7:0]  pic_slave_irq = {6'b000000, ide_irq, 1'b0};
  wire        cpu_intr;
  reg         cpu_inta = 0;
  wire [31:0] inta_din;
  wire        inta_ready;
  wire [7:0]  pic_dout, dbg_imr, dbg_irr, dbg_isr, dbg_s_imr, dbg_s_isr;
  wire        pit_out0, pit_out1, pit_out2;

  pc9821_interrupts #(.SYS_CLOCK_HZ(CLK_HZ)) pic (
    .clk(clk), .reset_n(pic_rst_n), .cpu_reset_n(1'b1),
    .io_wr(pic_wr), .io_rd(pic_rd), .io_addr(pic_addr), .io_din(pic_din),
    .master_cs(pic_master_cs), .slave_cs(pic_slave_cs), .pit_cs(1'b0),
    .io_dout(pic_dout),
    .keyboard_irq(1'b0), .vsync_irq(1'b0),
    .master_aux_irq(4'b0000),
    .slave_irq(pic_slave_irq),
    .cpu_intr(cpu_intr), .cpu_inta(cpu_inta),
    .cpu_inta_din(inta_din), .cpu_inta_ready(inta_ready),
    .pit_out0(pit_out0), .pit_out1(pit_out1), .pit_out2(pit_out2),
    .dbg_imr(dbg_imr), .dbg_irr(dbg_irr), .dbg_isr(dbg_isr),
    .dbg_s_imr(dbg_s_imr), .dbg_s_isr(dbg_s_isr)
  );

  integer errors = 0;

  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic pic_write(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk);
      pic_addr = portnum;
      pic_master_cs = (portnum == 16'h0000) || (portnum == 16'h0002);
      pic_slave_cs  = (portnum == 16'h0008) || (portnum == 16'h000A);
      pic_din = data;
      pic_wr = 1;
      @(negedge clk);
      pic_wr = 0;
      pic_master_cs = 0; pic_slave_cs = 0;
    end
  endtask

  task automatic inta_cycle(output [7:0] vec);
    begin
      @(negedge clk);
      cpu_inta = 1;
      while (!inta_ready) @(negedge clk);
      vec = inta_din[7:0];
      @(negedge clk);
      cpu_inta = 0;
      repeat (2) @(negedge clk);
    end
  endtask

  task automatic wait_intr(input integer limit, output integer got);
    integer n;
    begin
      n = 0;
      while (!cpu_intr && n < limit) begin @(negedge clk); n = n + 1; end
      got = cpu_intr ? 1 : 0;
    end
  endtask

  task automatic init_pics;
    begin
      pic_rst_n = 0;
      repeat (4) @(negedge clk);
      pic_rst_n = 1;
      repeat (4) @(negedge clk);
      // Master PIC: base 0x08, cascade on IR7, SFNM, unmask IR7 only.
      pic_write(16'h0000, 8'h11); pic_write(16'h0002, 8'h08);
      pic_write(16'h0002, 8'h80); pic_write(16'h0002, 8'h1D);
      pic_write(16'h0002, 8'h7F);
      // Slave PIC: base 0x10, cascade ID 7, unmask IR1 (IRQ9) only.
      pic_write(16'h0008, 8'h11); pic_write(16'h000A, 8'h10);
      pic_write(16'h000A, 8'h07); pic_write(16'h000A, 8'h01);
      pic_write(16'h000A, 8'hFD);
      repeat (8) @(negedge clk);
    end
  endtask

  task automatic eois;
    begin
      pic_write(16'h0008, 8'h61); // specific EOI for slave IR1 (IRQ9)
      pic_write(16'h0000, 8'h67); // specific EOI for master IR7
    end
  endtask

  integer d, got, dropped;
  reg [7:0] v;

  // ==== STIMULUS ====
  initial begin
    repeat (10) @(negedge clk);
    reset = 0;
    repeat (10) @(negedge clk);

    // 1. Overlapping cd_irq while ata_irq is pending: 1-cycle bubble must NOT withdraw IRQ9
    //    across any INTA offset 0..23 (FAIL-FIRST before slave WD_FILTER bit 1 = 1).
    for (d = 0; d < 24; d = d + 1) begin
      ata_irq = 0; cd_irq = 0;
      init_pics();
      ata_irq = 1;
      wait_intr(50, got);
      if (!got) fail("precondition: ata_irq edge was not requested");
      cd_irq = 1;
      repeat (d) @(negedge clk);
      inta_cycle(v);
      inta_cycle(v);
      if (v !== 8'h11) begin
        $display("FAIL: offset %0d: pending IRQ9 answered vector %02x, want 11 @ %0t", d, v, $time);
        errors = errors + 1;
      end
      eois();
    end

    // 2. Second device (cd_irq) asserting while ata_irq is ALREADY acknowledged & held high must
    //    generate a fresh IRQ9 edge via pc9821_irq_share (bare OR loses it).
    ata_irq = 0; cd_irq = 0;
    init_pics();
    ata_irq = 1;
    wait_intr(50, got);
    if (!got) fail("precondition: first ata_irq did not raise INTR");
    inta_cycle(v); inta_cycle(v);
    if (v !== 8'h11) fail("first ata_irq did not return vector 0x11");
    eois();
    repeat (8) @(negedge clk);
    if (cpu_intr) fail("INTR stayed high with ata_irq steady after EOI");
    // Now cd_irq asserts while ata_irq is still high!
    cd_irq = 1;
    wait_intr(50, got);
    if (!got) fail("overlapping cd_irq while ata_irq held high was lost");
    if (got) begin
      inta_cycle(v); inta_cycle(v);
      if (v !== 8'h11) begin
        $display("FAIL: second overlapping IRQ9 answered %02x, want 11", v);
        errors = errors + 1;
      end
      eois();
    end

    // 3. Exact slave IR1 withdraw-filter boundary: 1-cycle low withdraws nothing; 2-cycle low withdraws.
    for (d = 1; d <= 2; d = d + 1) begin
      ata_irq = 0; cd_irq = 0;
      init_pics();
      ata_irq = 1;
      wait_intr(50, got);
      if (!got) fail("precondition: boundary test edge was not requested");
      repeat (4) @(negedge clk);
      ata_irq = 0;
      repeat (d) @(negedge clk);
      ata_irq = 1;
      dropped = 0;
      repeat (12) begin
        @(negedge clk);
        if (dbg_irr[7] !== 1'b1) dropped = 1;
      end
      if (d == 1 && dropped)
        fail("BOUNDARY: 1-cycle low withdrew pending IRQ9 (WD_FILTER[1] must block 1-cycle bubble)");
      if (d == 2 && !dropped)
        fail("BOUNDARY: 2-cycle low did not withdraw pending IRQ9");
      if (!cpu_intr) fail("BOUNDARY: no IRQ9 pending after line returned high");
      inta_cycle(v); inta_cycle(v);
      if (v !== 8'h11) begin
        $display("FAIL: boundary %0d-cycle low: vector %02x, want 11", d, v);
        errors = errors + 1;
      end
      eois();
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_IRQ9_SHARE: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_IRQ9_SHARE: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_IRQ9_SHARE: TIMEOUT");
  end

endmodule
