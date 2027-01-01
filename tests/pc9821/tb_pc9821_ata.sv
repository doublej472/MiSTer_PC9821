// tb_pc9821_ata - focused PC-98 ATA task-file, PIO read and PIO write checks.

`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA:
// The ATA task file as the machine has it: the measured 0x0430 connection report (0x40), the DRDY|DSC reset status, IDENTIFY raising DRQ and IRQ, a status read acknowledging that IRQ, the IDENTIFY words, PIO reads and writes through the block adapter, both data phases as the ROM's own 0x0432 save/restore bracket leaves them, and rejected commands honouring nIEN. Its single-sector write is preceded by one STRAY read of the high data port mid-transfer, which the read serializer must ignore because DRQ is set on the write path too: gating that read on DRQ alone advances the byte index by a word and hands the sector over two words early, which the drain of the modelled block adapter sees. With the absent device 1 selected inside device 0's READ or WRITE data phase, 0x0641 reads FF (docs/probes/XAUTO2-XE10-IDE640.TXT:4), the data port neither serves nor takes device 0's words, and device 0's sector goes on where it stopped once it is selected again (NP2kai getidedrv() NULL: ideio_r16/ideio_w16 leave bufpos alone).

module tb_pc9821_ata;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] io_dout;
  reg mounted = 1;
  reg readonly = 0;
  reg [31:0] capacity = 32'd1000;
  wire block_read;
  wire block_write;
  wire [31:0] block_lba;
  reg block_done = 0, block_error = 0, block_buf_we = 0;
  reg [7:0] block_buf_addr = 0;
  reg [15:0] block_buf_data = 0;
  reg [7:0] block_rd_addr = 0;
  wire [15:0] block_rd_data;
  wire irq;
  wire [7:0] dbg_state;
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
      .dbg_sec(dbg_sec)
  );

  integer errors = 0;
  integer n;
  reg [7:0] value;
  reg [15:0] word_value;
  integer    n_writes;

  task fail(input [8*96-1:0] message);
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
      @(negedge clk);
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

  task wait_idle;
    begin
      n = 0;
      while (dbg_state[4:2] !== 3'd0 && n < 8000) begin
        @(posedge clk);
        n = n + 1;
      end
      if (dbg_state[4:2] !== 3'd0) fail("ATA transfer did not complete");
    end
  endtask

  task wait_write_count(input integer want, input [8*56-1:0] what);
    begin
      n = 0;
      while (seen_write_count < want && n < 4000) begin
        @(posedge clk);
        n = n + 1;
      end
      if (seen_write_count < want) fail(what);
    end
  endtask

  task wait_not_bsy;
    reg [7:0] alt_st;
    begin
      n = 0;
      read_byte(16'h074C, alt_st);
      while (alt_st[7] && n < 200) begin
        read_byte(16'h074C, alt_st);
        n = n + 1;
      end
      if (alt_st[7]) fail("ATA BSY timeout");
    end
  endtask

  task wait_drq;
    begin
      n = 0;
      while (!dbg_state[0] && n < 2000) begin
        @(posedge clk);
        n = n + 1;
      end
      if (!dbg_state[0]) fail("ATA DRQ timeout");
    end
  endtask

  // ==== STIMULUS ====
  function [15:0] sector_word_for(input [31:0] lba, input [7:0] index);
    begin
      sector_word_for = {
          lba[7:0] ^ {index[6:0], 1'b1},
          lba[7:0] ^ {index[6:0], 1'b0}
      };
    end
  endfunction

  reg block_active = 0;
  reg [7:0] block_index = 0;
  reg [31:0] seen_lba[0:15];
  integer seen_count = 0;

  reg        drain_active = 0;
  integer    write_errors = 0;
  reg [31:0] seen_write_lba[0:15];
  integer    seen_write_count = 0;

  always @(negedge clk) begin
    block_buf_we = 0;
    block_done   = 0;
    block_error  = 0;
    if (!block_active && block_read) begin
      block_active = 1;
      block_index = 0;
      seen_lba[seen_count] = block_lba;
      seen_count = seen_count + 1;
    end else if (block_active) begin
      block_buf_we   = 1;
      block_buf_addr = block_index;
      block_buf_data = sector_word_for(block_lba, block_index);
      if (block_index == 8'd255) begin
        block_active = 0;
        block_done   = 1;
      end else block_index = block_index + 8'd1;
    end

    if (!drain_active && block_write) begin
      drain_active = 1;
      block_rd_addr = 0;
      seen_write_lba[seen_write_count] = block_lba;
      seen_write_count = seen_write_count + 1;
    end else if (drain_active) begin
      if (block_rd_data !== sector_word_for(block_lba, block_rd_addr))
        write_errors = write_errors + 1;
      if (block_rd_addr == 8'd255) begin
        drain_active = 0;
        block_done   = 1;
      end else block_rd_addr = block_rd_addr + 8'd1;
    end
  end
  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;

    repeat (80) @(negedge clk);

    read_byte(16'h0430, value);
    if (value !== 8'h40) fail("0x0430 connection report (measured 0x40, docs/probes/XUNI-XE10-XPIDE.TXT)");
    // XPBANK: 0x0430 reads 0x40 and 0x0435 reads 0x00 as-found and across all 0x0432 bank writes
    // (docs/probes/XUNI-XE10-XPBANK.TXT:25-36 `AF0`/`B00`..`B03`/`REST`: `p430=40,40 p435=00,00`).
    begin : xpbank_chk
      integer bk;
      reg [7:0] v2;
      read_byte(16'h0430, value); read_byte(16'h0430, v2);
      if (value !== 8'h40 || v2 !== 8'h40) fail("XPBANK AF0: 0x0430 != 40,40");
      read_byte(16'h0435, value); read_byte(16'h0435, v2);
      if (value !== 8'h00 || v2 !== 8'h00) fail("XPBANK AF0: 0x0435 != 00,00");
      for (bk = 0; bk < 5; bk = bk + 1) begin
        write_byte(16'h0432, (bk == 4) ? 8'h00 : bk[7:0]);
        read_byte(16'h0432, value);
        if (value !== ((bk == 4) ? 8'h00 : {7'd0, bk[0]}))
          fail("XPBANK: 0x0432 bank readback mismatch");
        read_byte(16'h0430, value); read_byte(16'h0430, v2);
        if (value !== 8'h40 || v2 !== 8'h40) fail("XPBANK: 0x0430 != 40,40 after bank select");
        read_byte(16'h0435, value); read_byte(16'h0435, v2);
        if (value !== 8'h00 || v2 !== 8'h00) fail("XPBANK: 0x0435 != 00,00 after bank select");
      end
    end
    write_byte(16'h0432, 8'h00);
    read_byte(16'h064E, value);
    if (value !== 8'h50) fail("reset status is not DRDY|DSC");

    write_byte(16'h064E, 8'hEC);
    wait_not_bsy();
    read_byte(16'h074C, value);
    if (!irq || value !== 8'h58) fail("IDENTIFY did not raise DRQ/IRQ");
    // A status read of the absent device 1 leaves device 0's request (NP2kai cbus/ideio.c ideio_i64e, getidedrv NULL;
    // MAME atahle.cpp `if (device_selected())`).
    write_byte(16'h064C, 8'hB0);
    read_byte(16'h064E, value);
    write_byte(16'h064C, 8'hA0);
    if (!irq) fail("a status read with the absent device 1 selected cleared device 0's IRQ");
    read_byte(16'h064E, value);
    if (irq || value !== 8'h58) fail("status read did not acknowledge IDENTIFY IRQ");
    for (n = 0; n < 256; n = n + 1) begin
      read_word(word_value);
      case (n)
        0: if (word_value !== 16'h044A) fail("IDENTIFY word 0");
        1: if (word_value !== 16'd0) fail("IDENTIFY default cylinders");
        3: if (word_value !== 16'd16) fail("IDENTIFY default heads");
        6: if (word_value !== 16'd63) fail("IDENTIFY default sectors/track");
        // NP2kai's setidentify advertises multiple-block mode (word 47 = 0x8080); the Xe10 ROM's READ MULTIPLE does
        // not check DRQ (BANK3@0x9603), so word 47 is 0 here.
        47: if (word_value !== 16'h0000) fail("IDENTIFY multiple count");
        49: if (word_value !== 16'h0200) fail("IDENTIFY LBA capability");
        54: if (word_value !== 16'd7) fail("IDENTIFY current cylinders");
        60: if (word_value !== 16'd1000) fail("IDENTIFY LBA capacity low");
        61: if (word_value !== 16'd0) fail("IDENTIFY LBA capacity high");
        default: ;
      endcase
    end
    read_byte(16'h074C, value);
    if (value !== 8'h50 || dbg_state[4:2] !== 3'd0) fail("IDENTIFY did not finish");

    seen_count = 0;
    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h05);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h20);
    // A READ SECTORS waiting for its sector reads 0xD0: docs/probes/XAUTO2-XE10-IDEKI.TXT RD_0M.
    read_byte(16'h074C, value);
    if (value !== 8'hD0) fail("READ did not enter BSY");
    wait_drq();
    if (seen_count != 1 || seen_lba[0] !== 32'd5) fail("LBA28 block request");
    read_word(word_value);
    if (word_value !== 16'h0405) fail("sector first PIO word");
    for (n = 1; n < 256; n = n + 1) begin
      read_word(word_value);
      if (word_value !== sector_word_for(32'd5, n[7:0]))
        fail("LBA 5 sector word mismatch");
    end
    read_byte(16'h074C, value);
    if (value !== 8'h50) fail("single-sector read did not finish");

    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h04);
    write_byte(16'h0648, 8'h02);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hA3);
    write_byte(16'h064E, 8'h20);
    wait_drq();
    if (seen_lba[1] !== 32'd326) fail("CHS block translation");
    for (n = 0; n < 256; n = n + 1) begin
      read_word(word_value);
      if (word_value !== sector_word_for(32'd326, n[7:0]))
        fail("CHS-translated sector word mismatch");
    end

    write_byte(16'h0644, 8'h02);
    write_byte(16'h0646, 8'h0A);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h20);
    wait_drq();
    for (n = 0; n < 256; n = n + 1) begin
      read_word(word_value);
      if (word_value !== sector_word_for(32'd10, n[7:0]))
        fail("multi-sector read, first sector word mismatch");
    end
    wait_drq();
    if (seen_lba[2] !== 32'd10 || seen_lba[3] !== 32'd11) fail("multi-sector LBA sequence");
    for (n = 0; n < 256; n = n + 1) begin
      read_word(word_value);
      if (word_value !== sector_word_for(32'd11, n[7:0]))
        fail("multi-sector read, second sector word mismatch");
    end
    read_byte(16'h074C, value);
    if (value !== 8'h50 || dbg_sec[15:8] !== 8'h00)
      fail("multi-sector read did not finish");

    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h20);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h30);
    wait_drq();
    for (n = 0; n < 256; n = n + 1) begin
      if (n == 100) begin
        read_byte(16'h0641, value);
        if (!dbg_state[0] || dbg_state[4:2] !== 3'd4)
          fail("a stray 0x641 read during a PIO write disturbed the write phase");
      end
      write_word(sector_word_for(32'h20, n[7:0]));
    end
    wait_idle();
    if (write_errors != 0)
      fail("single-sector write pattern mismatch (a stray 0x641 read during the PIO write was not ignored)");
    if (seen_write_count != 1 || seen_write_lba[0] !== 32'd32)
      fail("single-sector write LBA");
    read_byte(16'h074C, value);
    if (value !== 8'h50 || dbg_sec[15:8] !== 8'h00)
      fail("single-sector write did not finish");

    write_byte(16'h0644, 8'h02);
    write_byte(16'h0646, 8'h40);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h30);
    wait_drq();
    for (n = 0; n < 256; n = n + 1) write_word(sector_word_for(32'h40, n[7:0]));
    wait_write_count(2, "second write block not requested");
    wait_drq();
    for (n = 0; n < 256; n = n + 1) write_word(sector_word_for(32'h41, n[7:0]));
    wait_idle();
    wait_write_count(3, "write block count");
    if (seen_write_lba[1] !== 32'd64 || seen_write_lba[2] !== 32'd65)
      fail("multi-sector write LBA sequence");
    if (write_errors != 0) fail("multi-sector write pattern mismatch");

    readonly = 1;
    write_byte(16'h064E, 8'h30);
    // The Xe10's aborts read 0x51: docs/probes/XAUTO2-XE10-IDEKI.TXT EF_0M, docs/probes/XAUTO-XE10-IDEK.TXT SETMULT.
    read_byte(16'h074C, value);
    if (value !== 8'h51 || dbg_sec[7:0] !== 8'h04)
      fail("write to a read-only image was not rejected");
    readonly = 0;

    // WRITE MULTIPLE without SET MULTIPLE MODE: the power-up multiple count is NP2kai's IDEIO_MULTIPLE_MAX (128).
    write_byte(16'h0644, 8'd1);
    write_byte(16'h0646, 8'h60);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'hC5);
    read_byte(16'h074C, value);
    if (value !== 8'h58 || dbg_sec[7:0] !== 8'h00)
      fail("WRITE MULTIPLE did not arm the write path");
    for (n = 0; n < 256; n = n + 1) write_word(sector_word_for(32'h60, n[7:0]));
    wait_write_count(4, "WRITE MULTIPLE did not request its block");
    wait_idle();
    read_byte(16'h074C, value);
    if (value !== 8'h50) fail("WRITE MULTIPLE did not finish READY|DSC");
    if (seen_write_lba[3] !== 32'd96) fail("WRITE MULTIPLE LBA");
    if (write_errors != 0) fail("WRITE MULTIPLE pattern mismatch");

    write_byte(16'h064E, 8'hE1);
    read_byte(16'h074C, value);
    if (value !== 8'h50 || dbg_sec[7:0] !== 8'h00)
      fail("IDLE IMMEDIATE did not complete successfully");
    write_byte(16'h064E, 8'hE5);
    read_byte(16'h074C, value);
    if (value !== 8'h50 || dbg_sec[15:8] !== 8'hFF)
      fail("CHECK POWER MODE did not report the drive active");
    write_byte(16'h064E, 8'h90);
    read_byte(16'h074C, value);
    if (value !== 8'h50 || dbg_sec[7:0] !== 8'h01)
      fail("EXECUTE DEVICE DIAGNOSTIC did not leave the pass signature");
    write_byte(16'h064E, 8'h08);
    // The machine, not NP2kai: "after 0x08 status = 51 ; after 0x08 ERROR(0642) = 04"
    // (docs/probes/IDE.TXT:343, tools/hwprobe/ideprobe/ideprobe.s:1111 (`/* DEVICE RESET */`)).
    read_byte(16'h074C, value);
    if (value !== 8'h51 || dbg_sec[7:0] !== 8'h04)
      fail("DEVICE RESET did not leave the machine's 0x51/0x04 abort signature");

    write_byte(16'h0644, 8'd17);
    // The head nibble is the highest head number, so the platform's 8 heads are
    // encoded as 7 (NP2kai: surfaces = hd + 1; QEMU: heads = (select & 0xF) + 1).
    write_byte(16'h064C, 8'hA7);
    write_byte(16'h064E, 8'h91);
    read_byte(16'h074C, value);
    if (value !== 8'h50 || dbg_sec[7:0] !== 8'h00)
      fail("INITIALIZE DEVICE PARAMETERS with the PC-98 geometry");
    write_byte(16'h0644, 8'd16);
    write_byte(16'h064E, 8'h91);
    // QEMU's cmd_init_drive_params and NP2kai's ideio.c both adopt the host's geometry.
    read_byte(16'h074C, value);
    if (value !== 8'h50 || dbg_sec[7:0] !== 8'h00)
      fail("INITIALIZE DEVICE PARAMETERS did not adopt a foreign geometry");
    write_byte(16'h0644, 8'd17);
    write_byte(16'h064E, 8'h91);
    read_byte(16'h074C, value);
    if (value !== 8'h50 || dbg_sec[7:0] !== 8'h00)
      fail("INITIALIZE DEVICE PARAMETERS did not restore the PC-98 geometry");

    write_byte(16'h0644, 8'h01);
    write_byte(16'h064C, 8'hA0);
    write_byte(16'h0646, 8'h00);
    write_byte(16'h064C, 8'hA0);
    write_byte(16'h064E, 8'h20);
    read_byte(16'h074C, value);
    if (value !== 8'h51 || dbg_sec[7:0] !== 8'h04)
      fail("invalid CHS request was not rejected");

    write_byte(16'h0432, 8'h00);
    read_byte(16'h064E, value);
    if (value !== 8'h51) fail("0x0432 write clobbered the drive status");
    write_byte(16'h0432, 8'h03);
    read_byte(16'h064E, value);
    if (value !== 8'h0E) fail("bank 0x03 did not float at the measured 0x0E");
    write_byte(16'h064C, 8'hB0);
    write_byte(16'h0432, 8'h00);
    read_byte(16'h064E, value);
    if (value !== 8'h51) fail("a floating-bank write changed the drive state");
    // An absent device 1 reads STATUS 0x00 (ATA-3 r6 s.9.5.1), the answer the Linux/98 IDE driver
    // (pc98_ide.c pc98ide_identify), which boots on the real Xe10, needs to give the unit up.
    write_byte(16'h064C, 8'hB0);
    read_byte(16'h064E, value);
    if (value !== 8'h00) fail("an absent unit 1 did not read STATUS 0x00 (ATA-3 s.9.5.1)");
    // Re-selecting device 0 shows the master's status as it was left: the abort's 0x51.
    // A device/head write does not rewrite STATUS on the machine (docs/probes/IDE.TXT:349,
    // 'pre/final status = 51 58' after `out 0x064C,0xA0` following an abort).
    write_byte(16'h064C, 8'hA0);
    read_byte(16'h064E, value);
    if (value !== 8'h51) fail("primary master's status was rewritten by the device select");

    write_byte(16'h074C, 8'h02);
    write_byte(16'h064E, 8'h9A);
    if (irq) fail("abort raised IRQ with nIEN set");
    write_byte(16'h074C, 8'h00);
    read_byte(16'h064E, value);

    capacity = 32'd272;
    repeat (80) @(negedge clk);
    write_byte(16'h064E, 8'hEC);
    wait_not_bsy();
    read_byte(16'h074C, value);
    if (!irq || value !== 8'h58) fail("IDENTIFY after capacity change");
    read_byte(16'h064E, value);
    for (n = 0; n < 256; n = n + 1) begin
      read_word(word_value);
      if (n == 54 && word_value !== 16'd2) fail("IDENTIFY current cylinders after capacity change");
    end

    // The ROM's ISR bracket (BANK3 file offset 0x1A0C): park with 0x80, keep the read-back (es:0x2075), install the
    // drive's bank byte (es:0x2077), acknowledge 0x0433, restore; the data phase follows on the ISR's flag
    // (BANK3@0x9917 for READ, @0x952C for IDENTIFY).
    write_byte(16'h0432, 8'h00);
    write_byte(16'h0432, 8'h80);
    read_byte(16'h0432, value);
    if (value !== 8'h00) fail("the 0x80 park write was latched");
    write_byte(16'h0432, 8'h00);
    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h05);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h20);
    write_byte(16'h0433, 8'h01);
    write_byte(16'h0432, value);
    wait_drq();
    read_byte(16'h064E, value);
    if (value !== 8'h58) fail("status through the bracket is not DRQ|DRDY|DSC");
    for (n = 0; n < 256; n = n + 1) begin
      read_word(word_value);
      if (word_value !== sector_word_for(32'd5, n[7:0]))
        fail("sector word read through the ROM's bracket");
    end
    read_byte(16'h074C, value);
    if (value !== 8'h50) fail("the bracketed READ did not finish");

    // The ROM's IDENTIFY probe accepts on the completion status (BANK3@0x8A4B classifies from the [es:0x200C] pair)
    // and derives the geometry from words 1/3/6 (BANK3@0x8A6B).
    write_byte(16'h0432, 8'h80);
    read_byte(16'h0432, value);
    write_byte(16'h0432, 8'h00);
    write_byte(16'h064E, 8'hEC);
    write_byte(16'h0433, 8'h01);
    write_byte(16'h0432, value);
    read_byte(16'h074C, value);
    if (!irq || value !== 8'h58)
      fail("IDENTIFY through the bracket did not raise DRQ/IRQ");
    read_byte(16'h064E, value);
    for (n = 0; n < 256; n = n + 1) begin
      read_word(word_value);
      if (n == 0 && word_value !== 16'h044A)
        fail("IDENTIFY word 0 read through the ROM's bracket");
    end
    read_byte(16'h074C, value);
    if (value !== 8'h50) fail("the bracketed IDENTIFY did not finish");

    // The absent device 1 selected inside device 0's data phases: NP2kai getidedrv() is NULL (cbus/ideio.c:50-62), so ideio_r16
    // returns without advancing bufpos (:1584-1595) and ideio_w16 leaves the buffer alone (:1503-1515); 0x0641 reads FF
    // (docs/probes/XAUTO2-XE10-IDE640.TXT:4). Device 0's sector goes on where it stopped once it is selected again.
    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h07);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h20);
    wait_drq();
    for (n = 0; n < 10; n = n + 1) begin
      read_word(word_value);
      if (word_value !== sector_word_for(32'd7, n[7:0])) fail("LBA 7 word before the device-1 select");
    end
    write_byte(16'h064C, 8'hF0);
    for (n = 0; n < 4; n = n + 1) begin
      read_byte(16'h0641, value);
      if (value !== 8'hFF) fail("0x0641 with device 1 selected in device 0's READ data phase is not FF");
    end
    write_byte(16'h064C, 8'hE0);
    for (n = 10; n < 256; n = n + 1) begin
      read_word(word_value);
      if (word_value !== sector_word_for(32'd7, n[7:0]))
        fail("LBA 7 word after the device-1 select (device 0's pointer moved)");
    end
    read_byte(16'h074C, value);
    if (value !== 8'h50) fail("the READ around the device-1 select did not finish");

    n_writes = seen_write_count;
    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h48);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h30);
    wait_drq();
    for (n = 0; n < 100; n = n + 1) write_word(sector_word_for(32'h48, n[7:0]));
    write_byte(16'h064C, 8'hF0);
    for (n = 0; n < 4; n = n + 1) write_word(16'hDEAD);
    write_byte(16'h064C, 8'hE0);
    for (n = 100; n < 256; n = n + 1) write_word(sector_word_for(32'h48, n[7:0]));
    wait_idle();
    if (seen_write_count != n_writes + 1 || seen_write_lba[n_writes] !== 32'h48)
      fail("the WRITE around the device-1 select did not write LBA 0x48 once");
    if (write_errors != 0) fail("words written with device 1 selected reached device 0's sector");
    read_byte(16'h074C, value);
    if (value !== 8'h50) fail("the WRITE around the device-1 select did not finish");
  // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_ATA: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_ATA: TIMEOUT");
  end

endmodule
