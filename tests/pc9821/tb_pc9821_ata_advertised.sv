// tb_pc9821_ata_advertised - the mechanical "advertised => executable" cross-check.

`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_ADVERTISED:
// The mechanical advertised=>executable cross-check the multiple-mode defect needed: every capability bit the ATA model's IDENTIFY page sets is executed, judged through the ports (STATUS.ERR after BSY drops), or is not set - LBA support (word 49 bit 9) runs an LBA-mode READ SECTORS, the PIO-mode words (word 53 bit 1 / word 64) run SET FEATURES 03 with PIO mode 4, word 82's NOP bit runs 0x00, DEVICE RESET answers the machine's STATUS 0x51 / ERROR 0x04 abort (docs/probes/IDE.TXT:343) so word 82's DEVICE RESET bit 9 must be clear as in the machine's 0x7003 (docs/probes/IDE.TXT:72), a word 82 write-cache bit would run SET FEATURES 0x02/0x82 and a word 83 FLUSH CACHE bit 0xE7. It pins word 47 = 0 (multiple mode NOT advertised, because the model buffers one sector and the Xe10 ROM's READ MULTIPLE does not check DRQ) and that no DMA capability is advertised anywhere (word 49 bit 8, words 62/63/88 and word 53 bit 2 clear) because no 0xC8-0xCF command exists.

module tb_pc9821_ata_advertised;

  localparam [31:0] LBA_BASE = 32'h0400;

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
      .dbg_cmd(dbg_cmd)
  );

  integer errors = 0;
  integer n, w;
  reg [7:0] value;
  reg [15:0] word_value;
  reg [15:0] idw[0:255];

  task fail(input [8*144-1:0] message);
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
    reg [7:0] l, h;
    begin
      read_byte(16'h0640, l);
      read_byte(16'h0641, h);
      data = {h, l};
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

  task wait_idle;
    begin
      n = 0;
      while (dbg_state[4:2] !== 3'd0 && n < 20000) begin
        @(posedge clk);
        n = n + 1;
      end
      if (dbg_state[4:2] !== 3'd0) fail("ATA transfer did not complete");
    end
  endtask

  // An abort ends with STATUS.ERR set and ERROR.ABRT (NP2kai cmdabort `IDESTAT_DRDY | IDESTAT_ERR`, cbus/ideio.c).
  reg [7:0] cmd_st, cmd_er;
  integer   poll_n;

  task issue(input [7:0] cmd);
    begin
      write_byte(16'h064E, cmd);
      poll_n = 0;
      read_byte(16'h064E, cmd_st);
      while (cmd_st[7] && poll_n < 20000) begin
        read_byte(16'h064E, cmd_st);
        poll_n = poll_n + 1;
      end
      if (cmd_st[7]) fail("command left BSY set");
      read_byte(16'h0642, cmd_er);
    end
  endtask

  // ==== block adapter ====
  reg        ad_active = 0;
  reg [31:0] ad_lba = 0;
  integer    ad_wait = 0;
  integer    ad_index = 0;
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
    end else if (drain_active) begin
      if (block_rd_addr == 8'd255) begin
        drain_active = 0;
        block_done   = 1;
      end else block_rd_addr = block_rd_addr + 8'd1;
    end
  end

  task arm_lba_read(input [31:0] lba);
    begin
      write_byte(16'h0644, 8'd1);
      write_byte(16'h0646, lba[7:0]);
      write_byte(16'h0648, lba[15:8]);
      write_byte(16'h064A, lba[23:16]);
      write_byte(16'h064C, 8'hE0);
    end
  endtask

  task drain_read_sector(input [31:0] lba);
    begin
      wait_drq;
      for (w = 0; w < 256; w = w + 1) begin
        read_word(word_value);
        if (word_value !== sector_word_for(lba, w[7:0]))
          fail("advertised read data mismatch");
      end
      read_byte(16'h064E, value);
    end
  endtask

  task feed_write_sector(input [31:0] lba);
    begin
      wait_drq;
      for (w = 0; w < 256; w = w + 1)
        write_word(sector_word_for(lba, w[7:0]));
      read_byte(16'h064E, value);
    end
  endtask

  task clear_error;
    begin
      write_byte(16'h064E, 8'hE1);
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    repeat (200) @(posedge clk);
    write_byte(16'h0432, 8'h00);
    read_byte(16'h064E, value);

    write_byte(16'h064E, 8'hEC);
    if (!dbg_state[0]) fail("IDENTIFY did not raise DRQ");
    for (n = 0; n < 256; n = n + 1) read_word(idw[n]);
    read_byte(16'h074C, value);
    if (value !== 8'h50) fail("IDENTIFY did not finish");
    $display("  ADVERTISED word 47=0x%04x 49=0x%04x 53=0x%04x 59=0x%04x 63=0x%04x 64=0x%04x 80=0x%04x 82=0x%04x",
             idw[47], idw[49], idw[53], idw[59], idw[63], idw[64], idw[80], idw[82]);

    // because it buffers one sector at a time and the Xe10 ROM's READ MULTIPLE
    if (idw[47][15]) begin
      integer m;
      m = idw[47][7:0];
      if (!(m == 2 || m == 4 || m == 8 || m == 16 || m == 32 || m == 64 || m == 128)) begin
        fail("word 47 advertises a maximum that is not a legal multiple count");
      end else begin
        clear_error;
        write_byte(16'h0644, m[7:0]);
        issue(8'hC6);
        if (cmd_st[0]) fail("word 47 advertises multiple mode but SET MULTIPLE aborted");
        $display("  ok word 47 multiple mode: SET MULTIPLE %0d completed", m);

        read_byte(16'h064E, value);
        arm_lba_read(LBA_BASE);
        issue(8'hC4);
        if (cmd_st[0]) fail("word 47 advertises multiple mode but READ MULTIPLE aborted");
        drain_read_sector(LBA_BASE);
        while (dbg_state[1]) @(negedge clk);
        $display("  ok word 47 multiple mode: READ MULTIPLE completed");
      end

      read_byte(16'h064E, value);
      arm_lba_read(LBA_BASE + 32'd1);
      issue(8'hC5);
      if (cmd_st[0]) fail("word 47 advertises multiple mode but WRITE MULTIPLE aborted");
      feed_write_sector(LBA_BASE + 32'd1);
      while (dbg_state[1]) @(negedge clk);
      $display("  ok word 47 multiple mode: WRITE MULTIPLE completed");
    end
    // The model withdraws the multiple-mode advertisement outright (one-sector buffer, and
    // the Xe10 ROM's READ MULTIPLE does not check DRQ: pc9821_ata.sv word 47), so the
    // whole word must read 0 -- the arm above only guards a re-advertisement.
    if (idw[47] !== 16'h0000) fail("word 47 is not 0: multiple mode is advertised again");
    if (!idw[47][15]) begin
      if (idw[59][8]) fail("word 59 says the multiple setting is valid but word 47 advertises no multiple mode");
      $display("  ok word 47/59 do not advertise multiple mode (the model cannot stream a block)");
    end

    if (idw[49][9]) begin
      read_byte(16'h064E, value);
      arm_lba_read(LBA_BASE + 32'd2);
      issue(8'h20);
      if (cmd_st[0]) fail("word 49 advertises LBA but an LBA READ SECTORS aborted");
      drain_read_sector(LBA_BASE + 32'd2);
      while (dbg_state[1]) @(negedge clk);
      $display("  ok word 49 LBA: LBA-mode READ SECTORS completed");
    end else begin
      $display("  - word 49 does not advertise LBA; no LBA command owed");
    end
    if (idw[49][8]) begin
      fail("word 49 advertises DMA but the model implements no READ/WRITE DMA command");
    end

    if (idw[53][1]) begin
      if (idw[64] == 16'h0000) fail("word 53 bit 1 advertises words 64-70 valid but word 64 is zero");
      clear_error;
      // SET FEATURES 03 (set transfer mode) with Sector Count 0x08 | mode: PIO 4 (NP2kai cbus/ideio.c `case 0x03:`).
      write_byte(16'h0642, 8'h03);
      write_byte(16'h0644, 8'h0C);
      issue(8'hEF);
      if (cmd_st[0]) fail("word 53 bit 1 advertises PIO modes but SET FEATURES 03 (PIO 4) aborted");
      $display("  ok word 53/64 PIO modes: word 64=0x%04x, SET FEATURES completed", idw[64]);
    end else begin
      $display("  - word 53 does not advertise words 64-70; no PIO-mode command owed");
    end
    if (idw[53][2]) begin
      fail("word 53 advertises words 88-89 (Ultra DMA) but the model implements no UDMA command");
    end

    // Bits 1..14 name ATA-1..ATA-14 (Linux ATA_ID_MAJOR_VER, NP2kai "support ATA-1
    $display("  - word 80=0x%04x is the ATA major-version field (bit 1 = ATA-1), not a capability", idw[80]);

    if (idw[62] != 16'h0000) fail("word 62 advertises singleword DMA modes but the model is PIO-only");
    if (idw[63] != 16'h0000) fail("word 63 advertises multiword DMA modes but the model is PIO-only");
    if (idw[88] != 16'h0000) fail("word 88 advertises Ultra DMA modes but the model is PIO-only");
    if (idw[49][8] != 1'b0) fail("word 49 bit 8 (DMA) is set but the model is PIO-only");
    if (idw[53][2] != 1'b0) fail("word 53 bit 2 (words 88-89 valid) is set but the model is PIO-only");
    $display("  ok no DMA capability advertised (words 49/62/63/88 and word 53 bit 2 clear)");

    if (idw[82][14]) begin
      clear_error;
      issue(8'h00);
      if (cmd_st[0]) fail("word 82 advertises NOP but NOP aborted");
      $display("  ok word 82 NOP: 0x00 completed");
    end
    // DEVICE RESET answers the machine's abort, STATUS 0x51 / ERROR 0x04 (docs/probes/IDE.TXT:343), and the machine's
    // word 82 (0x7003, docs/probes/IDE.TXT:72) leaves bit 9 clear.
    clear_error;
    issue(8'h08);
    if (cmd_st !== 8'h51 || cmd_er !== 8'h04) begin
      $display("FAIL: DEVICE RESET answered STATUS 0x%02x ERROR 0x%02x, the machine's is 51/04 (docs/probes/IDE.TXT:343)",
               cmd_st, cmd_er);
      errors = errors + 1;
    end
    if (idw[82][9]) begin
      if (cmd_st[0]) fail("word 82 advertises DEVICE RESET but 0x08 aborted");
      else $display("  ok word 82 DEVICE RESET: 0x08 completed");
    end else begin
      $display("  - word 82 does not advertise DEVICE RESET; 0x08 aborts as the machine's");
    end
    if (idw[82][5]) begin
      clear_error;
      write_byte(16'h0642, 8'h02);
      issue(8'hEF);
      if (cmd_st[0]) fail("word 82 advertises WRITE CACHE but SET FEATURES 0x02 aborted");
      write_byte(16'h0642, 8'h82);
      issue(8'hEF);
      if (cmd_st[0]) fail("word 82 advertises WRITE CACHE but SET FEATURES 0x82 aborted");
      $display("  ok word 82 WRITE CACHE: SET FEATURES 0x02/0x82 completed");
    end
    if (idw[83][12]) begin
      clear_error;
      issue(8'hE7);
      if (cmd_st[0]) fail("word 83 advertises FLUSH CACHE but 0xE7 aborted");
      $display("  ok word 83 FLUSH CACHE: 0xE7 completed");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATA_ADVERTISED: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_ATA_ADVERTISED: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #5000000;
    $fatal(1, "TB_PC9821_ATA_ADVERTISED: FAIL (timeout)");
  end

endmodule
