`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// The IDE interface's own registers read back as the Xe10 reads them (docs/probes/KIT1-XE10-IDE1.TXT, XE10CFG /IDE): 0x0432 written 00, 01, 02, 03, 2A and 80 reads back 00, 01, 00, 01, 22 and 00 - bit 0 and bit 5 read back, bit 3 never, bit 1 only beside bit 5, and a bit-7 write is a no-op that leaves the bank as it was (KIT1-XE10-IDEPROBE.TXT `0432<-80 rb=01`) - while the bank select itself still follows bit 0 of the written byte; 0x0433 reads 00 after every one of those bank writes, and is the interrupt-pending port: a CHECK POWER MODE completion on bank 0 reads 01 (twice), and an alternate-status read leaves it set by the ATA-3 Alternate Status rule (reading it does not acknowledge an interrupt; the capture's IDEI row reads 0x0433 only before the alternate status and after the status read), until the 0x064E status read acknowledges it, then 00, where NP2kai's ideio_i433 connect flag answered 02 in every row; bit 1 is bank 1's interrupt (qemu-pc98 irq_levels), set by a completion on a second disk on bank 1 whichever bank is selected, and a completion under nIEN sets neither bit; and 0x074E reads 0F with the slave selected (`IDES dh=A3 da=0F`) and 00 with the master (`IDEB w=00 ... da=00`). Kit 2's sweep (docs/probes/KIT2-XE10-IDE2.TXT, XE10CFG /IDE2): 0x0432 written 04, 06, 07, 10, 20, 22, 23 and 40 reads back 00, 00, 01, 10, 20, 22, 23 and FF; with bit 2 set (04, 06, 07) every task-file register 0x0642-0x064E, 0x074C and 0x074E reads that read-back byte and 0x0433 reads 00, and with 10, 20, 22 and 40 the task file is bank 0's (status and alternate status 50, 0x074E 00).

module tb_pc9821_readback_ata;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] io_dout;
  reg mounted = 1, readonly = 0;
  reg [31:0] capacity = 32'd1000;
  reg mounted1 = 0, readonly1 = 0;
  reg [31:0] capacity1 = 32'd2000;
  wire block_read, block_write, block_unit;
  wire [31:0] block_lba;
  reg block_done = 0, block_error = 0, block_buf_we = 0;
  reg [7:0] block_buf_addr = 0;
  reg [15:0] block_buf_data = 0;
  reg [7:0] block_rd_addr = 0;
  wire [15:0] block_rd_data;
  wire irq, xfer;
  wire ide_bank1_sel, ide_b2_sel;
  wire [7:0] dbg_state;
  wire [31:0] dbg_cmd;
  wire [31:0] dbg_lba;
  wire [15:0] dbg_sec;

  // ==== DUT ====
  `PC9821_ATA_ADDR_DECODE(ata_dec, io_addr)
  pc9821_ata dut (
      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr), .tf_sel(ata_dec_tf_sel), .tf_reg(ata_dec_tf_reg), .ctl_sel(ata_dec_ctl_sel), .ctl_addr(ata_dec_ctl_addr), .aux_sel(ata_dec_aux_sel), .aux_reg(ata_dec_aux_reg), .io_din(io_din),
      .io_dout(io_dout),
      .ide_bank1_sel(ide_bank1_sel), .ide_b2_sel(ide_b2_sel),
      .mounted(mounted), .readonly(readonly), .capacity(capacity),
      .mounted1(mounted1), .readonly1(readonly1), .capacity1(capacity1),
      .block_read(block_read), .block_write(block_write), .block_lba(block_lba),
      .block_unit(block_unit),
      .block_done(block_done), .block_error(block_error),
      .block_buf_we(block_buf_we), .block_buf_addr(block_buf_addr),
      .block_buf_data(block_buf_data),
      .block_rd_addr(block_rd_addr), .block_rd_data(block_rd_data),
      .irq(irq), .xfer(xfer), .dbg_state(dbg_state), .dbg_cmd(dbg_cmd),
      .dbg_lba(dbg_lba), .dbg_sec(dbg_sec));

  integer errors = 0, cases = 0;

  // ==== CHECKS ====
  task write_byte(input [15:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr; io_din = data; io_wr = 1;
      @(posedge clk);
      @(negedge clk);
      io_wr = 0;
      repeat (2) @(posedge clk);
    end
  endtask

  task read_byte(input [15:0] addr, output [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr; io_rd = 1;
      #1 data = io_dout;
      @(posedge clk);
      @(negedge clk);
      io_rd = 0;
      repeat (2) @(posedge clk);
    end
  endtask

  task expect_port(input [15:0] addr, input [7:0] expected,
                   input [8*72-1:0] what);
    reg [7:0] got;
    begin
      cases = cases + 1;
      read_byte(addr, got);
      if (got !== expected) begin
        $display("MISMATCH %0s: port %04x expected %02x got %02x", what, addr, expected, got);
        errors = errors + 1;
      end
      else $display("ok       %0s = %02x", what, got);
    end
  endtask

  task bank_row(input [7:0] w, input [7:0] want432);
    begin
      write_byte(16'h0432, w);
      expect_port(16'h0432, want432, "0x0432 read-back of the written bank byte");
      expect_port(16'h0433, 8'h00, "0x0433 after the bank write, nothing pending");
      write_byte(16'h0432, 8'h00);
    end
  endtask

  task b2_row(input [7:0] w, input [7:0] want);
    reg [15:0] a;
    begin
      write_byte(16'h0432, w);
      if (ide_bank1_sel !== w[0] || ide_b2_sel !== 1'b1) begin
        $display("MISMATCH IDE2B bit-2 row: ide_bank1_sel=%b ide_b2_sel=%b want %b/1",
                 ide_bank1_sel, ide_b2_sel, w[0]);
        errors = errors + 1;
      end
      expect_port(16'h0432, want, "IDE2B bit-2 row: 0x0432");
      for (a = 16'h0642; a <= 16'h064E; a = a + 16'd2)
        expect_port(a, want, "IDE2B bit-2 row: the task file reads the 0x0432 byte");
      expect_port(16'h074C, want, "IDE2B bit-2 row: ast");
      expect_port(16'h074E, want, "IDE2B bit-2 row: da");
      expect_port(16'h0433, 8'h00, "IDE2B bit-2 row: 433");
      write_byte(16'h0432, 8'h00);
    end
  endtask

  task b0_row(input [7:0] w, input [7:0] want432);
    begin
      write_byte(16'h0432, w);
      expect_port(16'h0432, want432, "IDE2B bank-0 row: 0x0432");
      expect_port(16'h064E, 8'h50, "IDE2B bank-0 row: st");
      expect_port(16'h074C, 8'h50, "IDE2B bank-0 row: ast");
      expect_port(16'h074E, 8'h00, "IDE2B bank-0 row: da");
      expect_port(16'h0433, 8'h00, "IDE2B bank-0 row: 433");
      write_byte(16'h0432, 8'h00);
    end
  endtask

  task run_cmd(input [7:0] cmd);
    reg [7:0] st;
    integer n;
    begin
      write_byte(16'h064E, cmd);
      n = 0;
      do begin read_byte(16'h074C, st); n = n + 1; end while (st[7] && n < 1000);
      repeat (20) @(posedge clk);
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    repeat (40) @(posedge clk);

    bank_row(8'h00, 8'h00);
    bank_row(8'h01, 8'h01);
    bank_row(8'h02, 8'h00);
    bank_row(8'h03, 8'h01);
    bank_row(8'h2A, 8'h22);
    bank_row(8'h80, 8'h00);
    write_byte(16'h0432, 8'h01);
    write_byte(16'h0432, 8'h80);
    if (ide_bank1_sel !== 1'b1 || ide_b2_sel !== 1'b0) begin
      $display("MISMATCH 0x0432 <- 80 after 01: ide_bank1_sel=%b ide_b2_sel=%b want 1/0",
               ide_bank1_sel, ide_b2_sel);
      errors = errors + 1;
    end
    expect_port(16'h0432, 8'h01, "0x0432 <- 80 after 01 reads 01: the write is a no-op");
    write_byte(16'h0432, 8'h2A);
    expect_port(16'h064E, 8'h50, "bank 0x2A is bank 0: the disk's status");
    write_byte(16'h0432, 8'h09);
    expect_port(16'h0432, 8'h01, "0x0432 <- 09 (bit 3, DWORD PIO) reads back 01");
    expect_port(16'h064E, 8'h0E, "bank 0x09 is bank 1: the empty bank's float");
    write_byte(16'h0432, 8'h00);

    b2_row(8'h04, 8'h00);
    b2_row(8'h06, 8'h00);
    b2_row(8'h07, 8'h01);
    b0_row(8'h10, 8'h10);
    b0_row(8'h20, 8'h20);
    b0_row(8'h22, 8'h22);
    write_byte(16'h0432, 8'h23);
    expect_port(16'h0432, 8'h23, "IDE2B w=23: 0x0432");
    write_byte(16'h0432, 8'h00);
    b0_row(8'h40, 8'hFF);

    write_byte(16'h064C, 8'hA3);
    expect_port(16'h074E, 8'h00, "0x074E with the master selected (da=00)");
    write_byte(16'h064C, 8'hB0);
    expect_port(16'h074E, 8'h0F, "0x074E with the slave selected (IDES da=0F)");
    expect_port(16'h064E, 8'h00, "the absent slave's status (IDES st=00)");
    expect_port(16'h074C, 8'h00, "the absent slave's alternate status (IDES ast=00)");
    write_byte(16'h064C, 8'hA3);
    expect_port(16'h064C, 8'hA3, "0x064C put back reads A3 (IDES back=A3)");

    expect_port(16'h0433, 8'h00, "IDEI pre433 = 00");
    run_cmd(8'hE5);
    if (irq !== 1'b1) begin
      $display("MISMATCH CHECK POWER MODE did not raise the interrupt: the rows below are vacuous");
      errors = errors + 1;
    end
    expect_port(16'h0433, 8'h01, "IDEI 433 = 01 with bank 0's interrupt pending");
    expect_port(16'h0433, 8'h01, "IDEI 433b = 01: the read does not clear it");
    expect_port(16'h074C, 8'h50, "IDEI ast = 50");
    // ATA-3 Alternate Status: reading it does not acknowledge an interrupt. IDEI reads 0x0433 only before it and after 0x064E.
    expect_port(16'h0433, 8'h01, "0x0433 still 01 after the alternate-status read (ATA-3)");
    expect_port(16'h064E, 8'h50, "IDEI st = 50 (the acknowledge)");
    expect_port(16'h0433, 8'h00, "IDEI 433ack = 00 after the status read");
    expect_port(16'h0644, 8'hFF, "IDEI count = FF (the power mode: active)");
    expect_port(16'h0642, 8'h00, "IDEI err = 00");

    // A completion under nIEN raises no interrupt and sets no bit (qemu-pc98).
    write_byte(16'h074C, 8'h02);
    run_cmd(8'hE5);
    expect_port(16'h0433, 8'h00, "a completion under nIEN sets no 0x0433 bit");
    expect_port(16'h064E, 8'h50, "status read under nIEN");
    write_byte(16'h074C, 8'h00);

    // Bank 1 interrupt: qemu-pc98 irq_levels.
    mounted1 = 1;
    repeat (200) @(posedge clk);
    write_byte(16'h0432, 8'h01);
    repeat (40) @(posedge clk);
    expect_port(16'h0432, 8'h01, "bank 1 selected");
    write_byte(16'h064C, 8'hA0);
    run_cmd(8'hE5);
    expect_port(16'h0433, 8'h02, "bank 1's interrupt pending reads bit 1");
    write_byte(16'h0432, 8'h00);
    repeat (40) @(posedge clk);
    expect_port(16'h0433, 8'h02, "bank 1's interrupt is still bit 1 with bank 0 selected");
    run_cmd(8'hE5);
    expect_port(16'h0433, 8'h03, "both banks' interrupts pending read 03");
    expect_port(16'h064E, 8'h50, "bank 0's status read (its acknowledge)");
    expect_port(16'h0433, 8'h02, "bank 0's acknowledge leaves bank 1's bit");
    write_byte(16'h0432, 8'h01);
    repeat (40) @(posedge clk);
    expect_port(16'h064E, 8'h50, "bank 1's status read (its acknowledge)");
    expect_port(16'h0433, 8'h00, "both acknowledged: 0x0433 reads 00");
    write_byte(16'h0432, 8'h00);

    expect_port(16'h0435, 8'h00, "0x0435 stays 0x00");

    // ==== VERDICT ====
    $display("NOTE readback_ata: %0d cases, %0d mismatched, sim %0t", cases, errors, $time);
    if (errors == 0) begin
      $display("TB_PC9821_READBACK_ATA: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_READBACK_ATA: FAIL (%0d of %0d cases)", errors, cases);
  end

  initial begin
    #4_000_000;
    $fatal(1, "TB_PC9821_READBACK_ATA: TIMEOUT");
  end

endmodule
