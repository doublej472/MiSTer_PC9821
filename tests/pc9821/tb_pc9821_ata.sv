// tb_pc9821_ata - focused PC-98 ATA task-file, PIO read and PIO write checks.

`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA:
// The ATA task file as the machine has it: the measured 0x0430 connection report (0x41), the DRDY|DSC reset status, IDENTIFY raising DRQ and IRQ, a status read acknowledging that IRQ, the IDENTIFY words, PIO reads and writes through the block adapter, both data phases as the ROM's own 0x0432 save/restore bracket leaves them, and rejected commands honouring nIEN. Its single-sector write is preceded by one STRAY read of the high data port mid-transfer, which the read serializer must ignore because DRQ is set on the write path too: gating that read on DRQ alone advances the byte index by a word and hands the sector over two words early, which the drain of the modelled block adapter sees.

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

  // ==== DUT ====
  pc9821_ata dut (

      .clk(clk),
      .rst_n(rst_n),
      .io_rd(io_rd),
      .io_wr(io_wr),
      .io_addr(io_addr),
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
      .irq(irq)
  );

  integer errors = 0;
  integer n;
  reg [7:0] value;
  reg [15:0] word_value;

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
      while (dut.xfer_state !== 3'd0 && n < 8000) begin
        @(posedge clk);
        n = n + 1;
      end
      if (dut.xfer_state !== 3'd0) fail("ATA transfer did not complete");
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

  task wait_drq;
    begin
      n = 0;
      while (!dut.status_reg[3] && n < 2000) begin
        @(posedge clk);
        n = n + 1;
      end
      if (!dut.status_reg[3]) fail("ATA DRQ timeout");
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
  reg [31:0] seen_lba[0:3];
  integer seen_count = 0;

  reg        drain_active = 0;
  integer    write_errors = 0;
  reg [31:0] seen_write_lba[0:3];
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

    while (dut.current_cylinders !== 16'd7) @(negedge clk);

    read_byte(16'h0430, value);
    if (value !== 8'h41) fail("0x0430 connection report (measured 0x41)");
    write_byte(16'h0432, 8'h00);
    read_byte(16'h064E, value);
    if (value !== 8'h50) fail("reset status is not DRDY|DSC");

    write_byte(16'h064E, 8'hEC);
    if (!irq || dut.status_reg !== 8'h58) fail("IDENTIFY did not raise DRQ/IRQ");
    read_byte(16'h064E, value);
    if (irq || value !== 8'h58) fail("status read did not acknowledge IDENTIFY IRQ");
    for (n = 0; n < 256; n = n + 1) begin
      read_word(word_value);
      case (n)
        0: if (word_value !== 16'h044A) fail("IDENTIFY word 0");
        1: if (word_value !== 16'd0) fail("IDENTIFY default cylinders");
        3: if (word_value !== 16'd16) fail("IDENTIFY default heads");
        6: if (word_value !== 16'd63) fail("IDENTIFY default sectors/track");
        // NP2kai's setidentify advertises multiple-block mode (word 47 = 0x8080);
        // this model withdraws it. It buffers one sector at a time and the Xe10
        47: if (word_value !== 16'h0000) fail("IDENTIFY multiple count");
        49: if (word_value !== 16'h0200) fail("IDENTIFY LBA capability");
        60: if (word_value !== 16'd1000) fail("IDENTIFY LBA capacity low");
        61: if (word_value !== 16'd0) fail("IDENTIFY LBA capacity high");
        default: ;
      endcase
    end
    if (dut.status_reg !== 8'h50 || dut.xfer_state !== 0) fail("IDENTIFY did not finish");

    seen_count = 0;
    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h05);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h20);
    // A READ SECTORS waiting for its sector reads 0xD0: docs/probes/XAUTO2-XE10-IDEKI.TXT RD_0M.
    if (dut.status_reg !== 8'hD0) fail("READ did not enter BSY");
    wait_drq();
    if (seen_count != 1 || seen_lba[0] !== 32'd5) fail("LBA28 block request");
    read_word(word_value);
    if (word_value !== 16'h0405) fail("sector first PIO word");
    for (n = 1; n < 256; n = n + 1) begin
      read_word(word_value);
      if (word_value !== sector_word_for(32'd5, n[7:0]))
        fail("LBA 5 sector word mismatch");
    end
    if (dut.status_reg !== 8'h50) fail("single-sector read did not finish");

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
    if (dut.status_reg !== 8'h50 || dut.sector_count !== 8'h00)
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
        if (!dut.status_reg[3] || dut.xfer_state !== 3'd4)
          fail("a stray 0x641 read during a PIO write disturbed the write phase");
      end
      write_word(sector_word_for(32'h20, n[7:0]));
    end
    wait_idle();
    if (write_errors != 0)
      fail("single-sector write pattern mismatch (a stray 0x641 read during the PIO write was not ignored)");
    if (seen_write_count != 1 || seen_write_lba[0] !== 32'd32)
      fail("single-sector write LBA");
    if (dut.status_reg !== 8'h50 || dut.sector_count !== 8'h00)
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
    if (dut.status_reg !== 8'h51 || dut.error_reg !== 8'h04)
      fail("write to a read-only image was not rejected");
    readonly = 0;

    // power-up multiple count is NP2kai's IDEIO_MULTIPLE_MAX (128), so a write-only
    write_byte(16'h0644, 8'd1);
    write_byte(16'h0646, 8'h60);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'hC5);
    if (dut.status_reg !== 8'h58 || dut.error_reg !== 8'h00)
      fail("WRITE MULTIPLE did not arm the write path");
    for (n = 0; n < 256; n = n + 1) write_word(sector_word_for(32'h60, n[7:0]));
    wait_write_count(4, "WRITE MULTIPLE did not request its block");
    wait_idle();
    if (dut.status_reg !== 8'h50) fail("WRITE MULTIPLE did not finish READY|DSC");
    if (seen_write_lba[3] !== 32'd96) fail("WRITE MULTIPLE LBA");
    if (write_errors != 0) fail("WRITE MULTIPLE pattern mismatch");

    write_byte(16'h064E, 8'hE1);
    if (dut.status_reg !== 8'h50 || dut.error_reg !== 8'h00)
      fail("IDLE IMMEDIATE did not complete successfully");
    write_byte(16'h064E, 8'hE5);
    if (dut.status_reg !== 8'h50 || dut.sector_count !== 8'hFF)
      fail("CHECK POWER MODE did not report the drive active");
    write_byte(16'h064E, 8'h90);
    if (dut.status_reg !== 8'h50 || dut.error_reg !== 8'h01)
      fail("EXECUTE DEVICE DIAGNOSTIC did not leave the pass signature");
    write_byte(16'h064E, 8'h08);
    // The machine, not NP2kai: its own DIAG section polls 0x064E for !BSY and then
    // (docs/probes/IDE.TXT:343, tools/hwprobe/ideprobe/ideprobe.s:826 (`/* DEVICE RESET */`)). The ATA
    if (dut.status_reg !== 8'h51 || dut.error_reg !== 8'h04)
      fail("DEVICE RESET did not leave the machine's 0x51/0x04 abort signature");

    write_byte(16'h0644, 8'd17);
    // The head nibble is the highest head number, so the platform's 8 heads are
    // encoded as 7 (NP2kai: surfaces = hd + 1; QEMU: heads = (select & 0xF) + 1).
    write_byte(16'h064C, 8'hA7);
    write_byte(16'h064E, 8'h91);
    if (dut.status_reg !== 8'h50 || dut.error_reg !== 8'h00)
      fail("INITIALIZE DEVICE PARAMETERS with the PC-98 geometry");
    write_byte(16'h0644, 8'd16);
    write_byte(16'h064E, 8'h91);
    // that to narrow the power-on 16-head/63-sector geometry; QEMU's
    // cmd_init_drive_params and NP2kai's ideio.c both adopt. The previous
    if (dut.status_reg !== 8'h50 || dut.error_reg !== 8'h00)
      fail("INITIALIZE DEVICE PARAMETERS did not adopt a foreign geometry");
    write_byte(16'h0644, 8'd17);
    write_byte(16'h064E, 8'h91);
    if (dut.status_reg !== 8'h50 || dut.error_reg !== 8'h00)
      fail("INITIALIZE DEVICE PARAMETERS did not restore the PC-98 geometry");

    write_byte(16'h0644, 8'h01);
    write_byte(16'h064C, 8'hA0);
    write_byte(16'h0646, 8'h00);
    write_byte(16'h064C, 8'hA0);
    write_byte(16'h064E, 8'h20);
    if (dut.status_reg !== 8'h51 || dut.error_reg !== 8'h04)
      fail("invalid CHS request was not rejected");

    // unit now reads the ATA-3 0x00 instead (below).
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
    // device 1 reads STATUS 0x00 (ATA-3 r6 s.9.5.1) - the answer
    // the Linux/98 IDE driver, which boots on the real Xe10, needs to give the unit up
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
    while (dut.current_cylinders !== 16'd2) @(negedge clk);
    write_byte(16'h064E, 8'hEC);
    if (!irq || dut.status_reg !== 8'h58) fail("IDENTIFY after capacity change");
    read_byte(16'h064E, value);
    for (n = 0; n < 256; n = n + 1) begin
      read_word(word_value);
      if (n == 54 && word_value !== 16'd2) fail("IDENTIFY current cylinders after capacity change");
    end

    // through. This reproduces the ISR sequence exactly (BANK3 file offset
    // flag (BANK3@0x9917 for READ, @0x952C for IDENTIFY).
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
    if (dut.status_reg !== 8'h50) fail("the bracketed READ did not finish");

    // (BANK3@0x8A4B classifies from the [es:0x200C] pair), so a floating data phase
    // derives from words 1/3/6 (BANK3@0x8A6B) nonsense and leaves the failure to
    write_byte(16'h0432, 8'h80);
    read_byte(16'h0432, value);
    write_byte(16'h0432, 8'h00);
    write_byte(16'h064E, 8'hEC);
    write_byte(16'h0433, 8'h01);
    write_byte(16'h0432, value);
    if (!irq || dut.status_reg !== 8'h58)
      fail("IDENTIFY through the bracket did not raise DRQ/IRQ");
    read_byte(16'h064E, value);
    for (n = 0; n < 256; n = n + 1) begin
      read_word(word_value);
      if (n == 0 && word_value !== 16'h044A)
        fail("IDENTIFY word 0 read through the ROM's bracket");
    end
    if (dut.status_reg !== 8'h50) fail("the bracketed IDENTIFY did not finish");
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
