// tb_pc9821_ata_bankwindow - the 0x0432 bank window covers the task file's SIDE

`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_BANKWINDOW:
// The 0x0432 bank window covers the ATA task file's SIDE EFFECTS and its data port, not just the bytes they answer with: a 0x064E status poll at a floating bank leaves a pending interrupt set (only the interface bank acknowledges, NP2kai ideio_i64e's getidedrv() NULL arm), a 0x0642 ERROR read at a floating bank does not clear the drive's latched STATUS.ERR (NP2kai ideio_i642), and a 16-bit data-port write at a floating bank neither enters the sector buffer nor moves the word pointer in either direction (NP2kai ideio_w16) - the sector then round-trips through the modelled block adapter byte-exact, so no stray word consumed a slot.

module tb_pc9821_ata_bankwindow;

  localparam [31:0] LBA_W = 32'h0090;
  localparam [31:0] LBA_R = 32'h00A0;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] io_dout;
  reg mounted = 1, readonly = 0;
  reg [31:0] capacity = 32'd100000;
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
  wire [15:0] dbg_sec;

  // ==== DUT ====
  `PC9821_ATA_ADDR_DECODE(ata_dec, io_addr)
  pc9821_ata dut (

      .clk(clk),
      .rst_n(rst_n),
      .io_rd(io_rd),
      .io_wr(io_wr),
      .tf_sel(ata_dec_tf_sel), .tf_reg(ata_dec_tf_reg), .ctl_sel(ata_dec_ctl_sel), .ctl_addr(ata_dec_ctl_addr), .aux_sel(ata_dec_aux_sel), .aux_reg(ata_dec_aux_reg),
      .io_din(io_din),
      .io_dout(io_dout),
      .mounted(mounted),
      .readonly(readonly),
      .capacity(capacity),
      .block_read(block_read),
      .block_write(block_write),
      .block_lba(block_lba),
      .block_done(block_done),
      .block_error(block_error),
      .block_buf_we(block_buf_we),
      .block_buf_addr(block_buf_addr),
      .block_buf_data(block_buf_data),
      .block_rd_addr(block_rd_addr),
      .block_rd_data(block_rd_data),
      .irq(irq),
      .dbg_state(dbg_state),
      .dbg_cmd(dbg_cmd),
      .dbg_sec(dbg_sec)
  );

  integer errors = 0;
  integer n, w;
  reg [7:0] value;
  reg [15:0] word_value;

  task fail(input [8*152-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task write_byte(input [15:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr;
      io_din  = data;
      io_wr   = 1;
      @(posedge clk);
      @(negedge clk);
      io_wr = 0;
      if (addr == 16'h064E) repeat (4) @(negedge clk);
    end
  endtask

  task read_byte(input [15:0] addr, output [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr;
      io_rd   = 1;
      #1 data = io_dout;
      @(posedge clk);
      @(negedge clk);
      io_rd = 0;
    end
  endtask

  task read_word(output [15:0] data);
    reg [7:0] lo, hi;
    begin
      read_byte(16'h0640, lo);
      read_byte(16'h0641, hi);
      data = {hi, lo};
    end
  endtask

  task write_word(input [15:0] data);
    begin
      write_byte(16'h0640, data[7:0]);
      write_byte(16'h0641, data[15:8]);
    end
  endtask

  function [15:0] sector_word_for(input [31:0] lba, input [7:0] index);
    begin
      sector_word_for = {
          lba[7:0] ^ {index[6:0], 1'b1},
          lba[7:0] ^ {index[6:0], 1'b0}
      };
    end
  endfunction

  // ==== the block adapter ====
  reg        ad_active = 0;
  reg [31:0] ad_lba = 0;
  integer    ad_wait = 0;
  integer    ad_index = 0;
  integer    ad_writes = 0;
  integer    write_errors = 0;
  reg        drain_active = 0;

  always @(negedge clk) begin
    block_done   = 0;
    block_buf_we = 0;
    if (!ad_active) begin
      if (block_read) begin
        ad_active = 1;
        ad_lba    = block_lba;
        ad_wait   = 4;
        ad_index  = 0;
      end
    end else if (ad_wait != 0) begin
      ad_wait = ad_wait - 1;
    end else begin
      block_buf_we   = 1;
      block_buf_addr = ad_index[7:0];
      block_buf_data = sector_word_for(ad_lba, ad_index[7:0]);
      if (ad_index == 255) begin
        ad_active  = 0;
        block_done = 1;
      end else ad_index = ad_index + 1;
    end

    if (!drain_active && block_write) begin
      drain_active  = 1;
      block_rd_addr = 8'd0;
      ad_writes     = ad_writes + 1;
    end else if (drain_active) begin
      if (block_rd_data !== sector_word_for(block_lba, block_rd_addr))
        write_errors = write_errors + 1;
      if (block_rd_addr == 8'd255) begin
        drain_active = 0;
        block_done   = 1;
      end else block_rd_addr = block_rd_addr + 8'd1;
    end
  end

  task wait_drq;
    begin
      n = 0;
      while (!dbg_state[0] && n < 20000) begin
        @(posedge clk);
        n = n + 1;
      end
      if (!dbg_state[0]) fail("ATA DRQ timeout");
    end
  endtask

  task select_interface_bank;
    begin
      write_byte(16'h0432, 8'h00);
    end
  endtask

  task select_floating_bank;
    begin
      write_byte(16'h0432, 8'h01);
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    repeat (80) @(negedge clk);
    select_interface_bank;
    read_byte(16'h064E, value);

    write_byte(16'h064E, 8'h40);
    if (!irq) fail("A: READ VERIFY did not raise the interrupt");
    select_floating_bank;
    read_byte(16'h064E, value);
    if (value !== 8'h0E) fail("A: the floating bank does not answer the measured 0x0E float");
    if (!irq) fail("A: a 0x064E poll at a floating bank swallowed the pending interrupt");
    select_interface_bank;
    read_byte(16'h064E, value);
    if (value !== 8'h50) fail("A: the interface bank did not answer READY|DSC");
    if (irq) fail("A: the 0x064E read at the interface bank did not acknowledge");

    write_byte(16'h064E, 8'h9A);
    read_byte(16'h074C, value);
    if (dbg_sec[7:0] !== 8'h04 || value[0] !== 1'b1)
      fail("B: the rejected command did not latch ABRT with STATUS.ERR");
    select_floating_bank;
    read_byte(16'h0642, value);
    if (value !== 8'h0E) fail("B: the floating bank does not answer the 0x0E float at 0x0642");
    if (dbg_sec[7:0] !== 8'h04)
      fail("B: a 0x0642 read at a floating bank cleared the drive's ERR snapshot");
    select_interface_bank;
    read_byte(16'h074C, value);
    if (value[0] !== 1'b1)
      fail("B: a 0x0642 read at a floating bank cleared STATUS.ERR");
    read_byte(16'h0642, value);
    if (value !== 8'h04) fail("B: the interface bank does not answer the latched ABRT");
    // And at the interface bank the read does not clear it either: the machine keeps ERR
    // across an ERROR read (docs/probes/IDE.TXT:343,349), where NP2kai ideio_i642 clears it.
    read_byte(16'h074C, value);
    if (value[0] !== 1'b1)
      fail("B: the 0x0642 read at the interface bank cleared STATUS.ERR (machine keeps it)");

    write_byte(16'h0644, 8'd1);
    write_byte(16'h0646, LBA_W[7:0]);
    write_byte(16'h0648, LBA_W[15:8]);
    write_byte(16'h064A, LBA_W[23:16]);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h30);
    if (!dbg_state[0] || dbg_state[4:2] !== 3'd4)
      fail("C: WRITE SECTORS did not arm the data phase");
    select_floating_bank;
    write_byte(16'h0640, 8'hAB);
    write_byte(16'h0641, 8'hCD);
    select_interface_bank;
    for (w = 0; w < 255; w = w + 1)
      write_word(sector_word_for(LBA_W, w[7:0]));
    if (ad_writes != 0)
      fail("C: a 16-bit write at a floating bank moved the word pointer (sector committed early)");
    write_word(sector_word_for(LBA_W, 8'd255));
    n = 0;
    while (ad_writes == 0 && n < 20000) begin
      @(posedge clk);
      n = n + 1;
    end
    if (ad_writes != 1) fail("C: WRITE SECTORS never committed its sector");
    while (dbg_state[4:2] !== 3'd0 && n < 40000) begin
      @(posedge clk);
      n = n + 1;
    end
    if (dbg_state[4:2] !== 3'd0) fail("C: WRITE SECTORS did not complete");
    if (write_errors != 0)
      fail("C: the drained sector is not the guest's - a stray word entered the buffer");

    select_interface_bank;
    read_byte(16'h064E, value);
    write_byte(16'h0644, 8'd1);
    write_byte(16'h0646, LBA_R[7:0]);
    write_byte(16'h0648, LBA_R[15:8]);
    write_byte(16'h064A, LBA_R[23:16]);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h20);
    wait_drq;
    select_floating_bank;
    read_byte(16'h0640, value);
    read_byte(16'h0641, value);
    select_interface_bank;
    wait_drq;
    for (w = 0; w < 256; w = w + 1) begin
      read_word(word_value);
      if (word_value !== sector_word_for(LBA_R, w[7:0]))
        fail("C2: the sector is misaligned after the stray read");
    end
    read_byte(16'h064E, value);
    if (value !== 8'h50) fail("C2: READ SECTORS did not complete READY|DSC");
    if (irq) fail("C2: the final ack left the interrupt pending");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATA_BANKWINDOW: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_BANKWINDOW: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_ATA_BANKWINDOW: TIMEOUT");
  end

endmodule
