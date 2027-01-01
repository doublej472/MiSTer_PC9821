// tb_pc9821_ata_blockmap - port 0x0432, the IDE bank select, ports only.
// ROM: BANK3@0x0D0D re-selects the bank before every drive access; the ISR writes the drive's bank
// byte before its 0x0642/0x064E reads (BANK3@0x1A17-0x1A24, save/restore at 0x1A0C).
// Probe: docs/probes/KIT1-XE10-IDE1.TXT:6,8,10 (0432 read-backs); empty-bank float 0x0E: probes/JOY.TXT, WIN.TXT.
// Reference: NP2kai ideio_o430 ignores writes with bit 7 set; QEMU hw/ide/pc98-ide.c:120-137 `cur_bus = &bus[val & 1]`.

`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_BLOCKMAP:
// The 0x0432 IDE bank select as the machine has it: a write with bit 7 set is a no-op (so the ROM's own save-and-restore bracket leaves the interface connected), which channel is connected is decided by bit 0 rather than a byte comparison, the task file answers at the hard disk's channel - bit 0 clear, bank 0's master, the fixed layout (the stock Xe10's and NP2kai's unit 0) - and floats at the other (the values measured on the probed Xe10, whose empty bank was 0x00 and live bank 0x01: an empty bank leaves every task-file register at 0x0E with 0x74C/0x74E at 0x0F and their odd partners at 0xFF; the live bank answers 0x064E = 0x50 with 0x074C = 0x50 and 0x074E = 0x00), a task-file write follows the same window, and a command issued after the bank select reaches the drive.

module tb_pc9821_ata_blockmap;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] io_dout;
  reg mounted = 1, readonly = 0;
  reg [31:0] capacity = 32'd1000;
  wire block_read, block_write;
  wire [31:0] block_lba;
  reg block_done = 0, block_error = 0, block_buf_we = 0;
  reg [7:0] block_buf_addr = 0;
  reg [15:0] block_buf_data = 0;
  reg [7:0] block_rd_addr = 0;
  wire [15:0] block_rd_data;
  wire irq;
  wire [7:0] dbg_state;
  wire [31:0] dbg_cmd;

  // ==== DUT ====
  `PC9821_ATA_ADDR_DECODE(ata_dec, io_addr)
  pc9821_ata dut (

      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr), .tf_sel(ata_dec_tf_sel), .tf_reg(ata_dec_tf_reg), .ctl_sel(ata_dec_ctl_sel), .ctl_addr(ata_dec_ctl_addr), .aux_sel(ata_dec_aux_sel), .aux_reg(ata_dec_aux_reg), .io_din(io_din),
      .io_dout(io_dout),
      .mounted(mounted), .readonly(readonly), .capacity(capacity),
      .block_read(block_read), .block_write(block_write), .block_lba(block_lba),
      .block_done(block_done), .block_error(block_error),
      .block_buf_we(block_buf_we), .block_buf_addr(block_buf_addr),
      .block_buf_data(block_buf_data),
      .block_rd_addr(block_rd_addr), .block_rd_data(block_rd_data),
      .irq(irq), .dbg_state(dbg_state), .dbg_cmd(dbg_cmd));

  integer errors = 0;
  // ==== STIMULUS ====

  task fail(input [8*96-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task write_byte(input [15:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr; io_din = data; io_wr = 1;
      @(posedge clk);
      @(negedge clk);
      io_wr = 0;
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
    end
  endtask

  task expect_port(input [15:0] addr, input [7:0] expected,
                   input [8*48-1:0] what);
    reg [7:0] got;
    begin
      read_byte(addr, got);
      if (got !== expected) begin
        $display("FAIL: %0s port %04x expected %02x got %02x @ %0t",
                 what, addr, expected, got, $time);
        errors = errors + 1;
      end
    end
  endtask

  task expect_bank_answers(input [8*40-1:0] what);
    integer i;
    begin
      write_byte(16'h0432, 8'h00);
      expect_port(16'h064E, 8'h50, what);
      expect_port(16'h074C, 8'h50, "0x74C mirrors the live status");
      expect_port(16'h074E, 8'h00, "0x74E reads 0x00 with the bank mapped");
      // (docs/probes/IDE.TXT, "task file with 0432=01 (live bank)":
      for (i = 0; i < 6; i = i + 1)
        expect_port(16'h0740 + (i * 2), 8'h00, "0x740-0x74A even: 00, live bank");
      expect_port(16'h0741, 8'hFF, "its odd partner stays 0xFF");
      // The data port follows the primary reference (NP2kai ideio_r16 / qemu
      // ide_data_readw): 0 with a drive present and DRQ clear, not the ATA 0xFF.
      expect_port(16'h0640, 8'h00, "0x640 data port, DRQ clear");
    end
  endtask

  task expect_bank_floats(input [7:0] bank, input [8*40-1:0] what);
    integer i;
    begin
      write_byte(16'h0432, bank);
      expect_port(16'h064E, 8'h0E, what);
      for (i = 0; i < 7; i = i + 1) begin
        expect_port(16'h0642 + (i * 2), 8'h0E, "every task-file register floats");
        expect_port(16'h0643 + (i * 2), 8'hFF, "its odd partner floats at 0xFF");
      end
      expect_port(16'h074C, 8'h0F, "0x74C floats at 0x0F");
      expect_port(16'h074E, 8'h0F, "0x74E floats at 0x0F like 0x74C");
      for (i = 0; i < 6; i = i + 1) begin
        expect_port(16'h0740 + (i * 2), 8'h0F, "second-channel task file floats at 0x0F");
        expect_port(16'h0741 + (i * 2), 8'hFF, "its odd partner floats at 0xFF");
      end
      // Called with 0x01 and 0x03, which both read back 01 on the machine
      // (docs/probes/KIT1-XE10-IDE1.TXT:6 `w=01 r432=01`, :10 `w=03 r432=01`).
      expect_port(16'h0432, {7'd0, bank[0]}, "0x0432 still reads back the bank");
    end
  endtask
  // ==== CHECKS ====

  integer bank;
  reg [7:0] value;
  reg [7:0] saved_bank;

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    repeat (4) @(posedge clk);

    expect_port(16'h0432, 8'h00, "0x0432 reset readback");

    expect_bank_floats(8'h01, "bank 0x01 floats (R10.TXT values)");

    //    docs/probes/KIT1-XE10-IDE1.TXT:8,10), which is not modelled (a core design choice,
    //    floated both. QEMU models the channel select as `val & 1` and masks
    //    only the stored byte; NP2kai's task file follows `(bank & 0x7f) < 2`.
    expect_bank_floats(8'h03, "bank 0x03 has no disk (bit 0 set)");
    write_byte(16'h0432, 8'h02);
    expect_port(16'h064E, 8'h50, "bank 0x02 is the same channel as 0x00");
    expect_port(16'h0432, 8'h00, "0x0432 <- 02 reads back 00");

    write_byte(16'h0432, 8'h01);
    write_byte(16'h0644, 8'h03);
    write_byte(16'h0432, 8'h00);
    expect_port(16'h0644, 8'h01, "a floating-bank write reached nothing");

    write_byte(16'h0432, 8'h01);
    expect_port(16'h0640, 8'hFF, "0x0640 floats at 0xFF");

    expect_bank_answers("0x64E status at the disk's bank");

    // 5b. A DWORD-capable driver writes bank|0x08: QEMU's bit 3 is the
    write_byte(16'h0432, 8'h08);
    expect_port(16'h064E, 8'h50, "bank 0x08 is still channel 0 (bit 3 is not a bank bit)");
    expect_port(16'h0432, 8'h00, "0x0432 <- 08 reads back 00 (bit 3 never)");
    expect_bank_answers("the disk's bank again after 0x08");

    write_byte(16'h0644, 8'h03);
    expect_port(16'h0644, 8'h03, "0x644 sector count write reached the drive");
    expect_port(16'h064E, 8'h50, "status before the command");
    write_byte(16'h064E, 8'h10);
    // 0x0433 is the interrupt-pending port: bit 0 is bank 0's interrupt, 01 while the
    // completion pends and 00 once the status read acknowledges it
    // (docs/probes/KIT1-XE10-IDE1.TXT:18, the IRQ433 row `00 10 01 12 01 50 50 00`).
    expect_port(16'h0433, 8'h01, "0x0433 reports bank 0's pending interrupt");
    expect_port(16'h064E, 8'h50, "RECALIBRATE completed READY|DSC");
    expect_port(16'h0642, 8'h00, "0x642 ERROR clear after a completed command");
    expect_port(16'h0433, 8'h00, "0x0433 clears with the status ack");
    //     window at 0x01, a write of 0x80 must leave it there (NP2kai ideio_o430
    //     `if (!(dat & 0x80))`; QEMU pc98_ide_chsel_write). A latching model would take 0x80,
    write_byte(16'h0432, 8'h01);
    write_byte(16'h0432, 8'h80);
    expect_port(16'h0432, 8'h01, "0x80 written at bank 0x01 is a no-op: the readback stays 01");
    expect_port(16'h064E, 8'h0E, "bank 0x01 still floats after the 0x80 no-op");
    write_byte(16'h0432, 8'h00);

    // 7. The ROM's own ISR bracket, in its own order (BANK3 file offset 0x1A0C):
    //    next `rep insw` from 0x0640 (BANK3@0x9917) then reads 0x0E/0xFF instead
    write_byte(16'h0432, 8'h00);
    expect_port(16'h064E, 8'h50, "task file live before the bracket");
    write_byte(16'h0432, 8'h80);
    expect_port(16'h0432, 8'h00, "the 0x80 park write is a no-op: the readback is unchanged");
    expect_port(16'h064E, 8'h50, "the task file stays connected through the park write");
    read_byte(16'h0432, saved_bank);
    if (saved_bank !== 8'h00) fail("0x0432 readback of the park write (the ISR's es:0x2075)");
    write_byte(16'h0432, 8'h00);
    expect_port(16'h0642, 8'h00, "ERROR readable inside the bracket");
    expect_port(16'h064E, 8'h50, "STATUS readable inside the bracket");
    write_byte(16'h0433, 8'h01);
    write_byte(16'h0432, saved_bank);
    expect_port(16'h0432, 8'h00, "0x0432 after the bracket restore");
    expect_port(16'h064E, 8'h50, "task file live after the bracket restore");

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATA_BLOCKMAP: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_ATA_BLOCKMAP: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_ATA_BLOCKMAP: TIMEOUT");
  end

endmodule
