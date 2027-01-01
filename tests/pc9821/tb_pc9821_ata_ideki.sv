// tb_pc9821_ata_ideki - the hard disk's status answers against the Xe10's IDEKI and IDEK rows.

`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_IDEKI: the hard disk answers the way the Xe10's drive does in the XE10N /IDEKI rows (docs/probes/XAUTO2-XE10-IDEKI.TXT) and /IDEK rows (docs/probes/XAUTO-XE10-IDEK.TXT): a READ SECTORS waiting for its sector reads 0xD0 at 0x074C and 0x064E, then 0x58 with INTRQ (RD_0M, RD_0S); an IDENTIFY held busy reads 0xD0 (EC_0M); a READ SECTORS at the LBA one past the capacity ends with STATUS 0x51, ERROR 0x10, INTRQ and 0x0433 bit 0 set and no sector request (RNX_0M); SET FEATURES AA aborts with STATUS 0x51, ERROR 0x04 and INTRQ (EF_0M) while SET FEATURES 03 still completes 0x50; SET MULTIPLE 3 aborts with STATUS 0x51, ERROR 0x04 (IDEK SETMULT n=3); with device 1 selected and absent, 0x0642-0x064C read 0x0E and 0x064E/0x074C read 0x00, an IDENTIFY to it raises no INTRQ, and device 0 reads 0x50 again (IDEK UNIT1, IDEKI U1_0M); a command written while a READ SECTORS is busy replaces it once the outstanding sector is in: IDENTIFY presents one 256-word block with 0x58 and one INTRQ, its word 0 the IDENTIFY page's 0x044A as NP2kai ideio_o64e makes it (the capture counts the block and logs no content), INITIALIZE DEVICE PARAMETERS ends 0x50 with no data phase, the busy reading 0xD0 throughout and no further sector requested (IDEK C2B_EC, C2B_91); a command written in a data phase whose read-ahead is outstanding reads 0xD0 (IDEK C2D_EC); EXECUTE DEVICE DIAGNOSTIC raises INTRQ and leaves 0x0642-0x064E reading 01 01 01 00 00 00 50, drive/head 0x00 (IDEK DIAG); and READ BUFFER (0xE4) completes rather than aborting: 0x58 with INTRQ, one 256-word block holding the sector buffer (the sector just read, ATA-3 READ BUFFER), then STATUS 0x50 and ERROR 0x00 with no sector request (IDEK ABT_E4).

module tb_pc9821_ata_ideki;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  reg        io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg  [7:0] io_din = 0;
  wire [ 7:0] io_dout;
  wire        block_read, block_write;
  wire [31:0] block_lba;
  reg         block_done = 0, block_error = 0;
  reg         block_buf_we = 0;
  reg  [ 7:0] block_buf_addr = 0;
  reg  [15:0] block_buf_data = 0;
  reg  [ 7:0] block_rd_addr = 0;
  wire [15:0] block_rd_data;
  wire        irq;
  wire [ 7:0] dbg_state;
  wire [31:0] dbg_cmd;
  reg         mounted1 = 0;

  integer errors = 0;
  reg [7:0] value;
  reg [7:0] lo, hi;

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
      .mounted(1'b1),
      .readonly(1'b0),
      .capacity(32'd2000),
      .mounted1(mounted1),
      .readonly1(1'b0),
      .capacity1(32'd2000),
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

  // ==== CHECKS ====
  task fail(input [8*160-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task expect8(input [8*96-1:0] what, input [7:0] got, input [7:0] want);
    begin
      if (got !== want) begin
        $display("FAIL: %0s: read %02h, the Xe10 reads %02h @ %0t", what, got, want, $time);
        errors = errors + 1;
      end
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

  // ==== the block adapter: counts requests, completes them when the bench says ====
  integer ad_reqs = 0;
  reg [31:0] ad_lba = 0;
  always @(negedge clk) begin
    if (block_read || block_write) begin
      ad_reqs = ad_reqs + 1;
      ad_lba  = block_lba;
    end
  end

  // the sector's words are {lba[7:0], word index}
  task fire_done;
    integer w;
    begin
      for (w = 0; w < 256; w = w + 1) begin
        @(negedge clk);
        block_buf_we   = 1;
        block_buf_addr = w[7:0];
        block_buf_data = {ad_lba[7:0], w[7:0]};
      end
      @(negedge clk);
      block_buf_we = 0;
      block_done   = 1;
      @(negedge clk);
      block_done = 0;
      repeat (3) @(negedge clk);
    end
  endtask

  task wait_issued(input integer want);
    integer k;
    begin
      k = 0;
      while (ad_reqs < want && k < 32) begin
        @(negedge clk);
        k = k + 1;
      end
      repeat (2) @(negedge clk);
    end
  endtask

  task reset_drive;
    begin
      @(negedge clk);
      rst_n = 0;
      repeat (4) @(negedge clk);
      rst_n = 1;
      repeat (80) @(negedge clk);
      ad_reqs = 0;
      write_byte(16'h0432, 8'h00);
    end
  endtask

  task taskfile_lba(input [7:0] count, input [15:0] lba);
    begin
      write_byte(16'h0644, count);
      write_byte(16'h0646, lba[7:0]);
      write_byte(16'h0648, lba[15:8]);
      write_byte(16'h064A, 8'h00);
      write_byte(16'h064C, 8'hE0);
    end
  endtask

  task read_word(output [15:0] word);
    begin
      read_byte(16'h0640, lo);
      read_byte(16'h0641, hi);
      word = {hi, lo};
    end
  endtask

  reg [15:0] word;
  integer    w;

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset_drive;

    // ==== RD_0M / RD_0S: READ SECTORS busy reads 0xD0, then 0x58 with INTRQ ====
    taskfile_lba(8'd1, 16'd1000);
    write_byte(16'h064E, 8'h20);
    wait_issued(1);
    if (ad_reqs != 1) fail("RD: the READ SECTORS never reached the block adapter");
    read_byte(16'h074C, value);
    expect8("RD_0M: alternate status while the sector is outstanding", value, 8'hD0);
    read_byte(16'h064E, value);
    expect8("RD_0S: status while the sector is outstanding", value, 8'hD0);
    fire_done;
    if (irq !== 1'b1) fail("RD: no INTRQ when the sector is ready");
    read_byte(16'h074C, value);
    expect8("RD_0M: alternate status at the data phase", value, 8'h58);
    read_word(word);
    if (word !== 16'hE800) fail("RD: word 0 is not the sector's");
    for (w = 1; w < 256; w = w + 1) read_word(word);
    read_byte(16'h064E, value);
    expect8("RD: status after the sector", value, 8'h50);

    // ==== RNX_0M: READ SECTORS at the LBA one past the capacity ====
    reset_drive;
    taskfile_lba(8'd1, 16'd2000);
    write_byte(16'h064E, 8'h20);
    repeat (8) @(negedge clk);
    if (ad_reqs != 0) fail("RNX_0M: an out-of-range READ sent a sector request");
    read_byte(16'h0433, value);
    expect8("RNX_0M: 0x0433 after the out-of-range READ", value, 8'h01);
    if (irq !== 1'b1) fail("RNX_0M: no INTRQ after the out-of-range READ");
    read_byte(16'h074C, value);
    expect8("RNX_0M: alternate status", value, 8'h51);
    read_byte(16'h0642, value);
    expect8("RNX_0M: error register (IDNF)", value, 8'h10);
    read_byte(16'h064E, value);
    expect8("RNX_0M: status", value, 8'h51);

    // ==== EF_0M: SET FEATURES AA aborts; 03 completes ====
    reset_drive;
    write_byte(16'h064C, 8'hA0);
    write_byte(16'h0642, 8'hAA);
    write_byte(16'h064E, 8'hEF);
    repeat (4) @(negedge clk);
    if (irq !== 1'b1) fail("EF_0M: no INTRQ after SET FEATURES AA");
    read_byte(16'h0642, value);
    expect8("EF_0M: error register after SET FEATURES AA", value, 8'h04);
    read_byte(16'h064E, value);
    expect8("EF_0M: status after SET FEATURES AA", value, 8'h51);
    write_byte(16'h0642, 8'h03);
    write_byte(16'h0644, 8'h0C);
    write_byte(16'h064E, 8'hEF);
    repeat (4) @(negedge clk);
    read_byte(16'h064E, value);
    expect8("SET FEATURES 03 (transfer mode) status", value, 8'h50);

    // ==== IDEK SETMULT n=3: the generic abort reads 0x51 ====
    write_byte(16'h0644, 8'd3);
    write_byte(16'h064E, 8'hC6);
    repeat (4) @(negedge clk);
    read_byte(16'h0642, value);
    expect8("SETMULT n=3: error register", value, 8'h04);
    read_byte(16'h064E, value);
    expect8("SETMULT n=3: status", value, 8'h51);

    // ==== IDEK UNIT1, IDEKI U1_0M: device 1 absent ====
    reset_drive;
    write_byte(16'h064E, 8'h90);
    repeat (4) @(negedge clk);
    read_byte(16'h064E, value);
    write_byte(16'h064C, 8'hB0);
    read_byte(16'h0642, value); expect8("UNIT1: 0x0642 with device 1 selected", value, 8'h0E);
    read_byte(16'h0644, value); expect8("UNIT1: 0x0644 with device 1 selected", value, 8'h0E);
    read_byte(16'h0646, value); expect8("UNIT1: 0x0646 with device 1 selected", value, 8'h0E);
    read_byte(16'h0648, value); expect8("UNIT1: 0x0648 with device 1 selected", value, 8'h0E);
    read_byte(16'h064A, value); expect8("UNIT1: 0x064A with device 1 selected", value, 8'h0E);
    read_byte(16'h064C, value); expect8("UNIT1: 0x064C with device 1 selected", value, 8'h0E);
    read_byte(16'h064E, value); expect8("UNIT1: 0x064E with device 1 selected", value, 8'h00);
    read_byte(16'h074C, value); expect8("UNIT1: 0x074C with device 1 selected", value, 8'h00);
    write_byte(16'h064E, 8'hEC);
    repeat (8) @(negedge clk);
    if (irq !== 1'b0) fail("U1_0M: IDENTIFY to the absent device 1 raised INTRQ");
    read_byte(16'h0433, value); expect8("U1_0M: 0x0433", value, 8'h00);
    read_byte(16'h074C, value); expect8("U1_0M: alternate status", value, 8'h00);
    read_byte(16'h0642, value); expect8("U1_0M: error register", value, 8'h0E);
    write_byte(16'h064C, 8'hA0);
    read_byte(16'h064E, value); expect8("U1_0M: device 0 status after selecting it back", value, 8'h50);

    // ==== IDEK C2B_EC: IDENTIFY written while a READ SECTORS is busy ====
    reset_drive;
    taskfile_lba(8'd17, 16'd1000);
    write_byte(16'h064E, 8'h20);
    wait_issued(1);
    write_byte(16'h064E, 8'hEC);
    repeat (4) @(negedge clk);
    read_byte(16'h074C, value);
    expect8("C2B_EC: alternate status after the IDENTIFY write", value, 8'hD0);
    fire_done;
    read_byte(16'h074C, value);
    expect8("C2B_EC: alternate status once the busy ends", value, 8'h58);
    if (irq !== 1'b1) fail("C2B_EC: no INTRQ for the IDENTIFY page");
    read_word(word);
    // The capture counts one 256-word block but logs no content; IDENTIFY's page is NP2kai ideio_o64e's (no BSY test).
    if (word !== 16'h044A) fail("C2B_EC: the page offered is not IDENTIFY's (word 0 != 044A)");
    for (w = 1; w < 256; w = w + 1) read_word(word);
    read_byte(16'h064E, value);
    expect8("C2B_EC: status after the page", value, 8'h50);
    repeat (8) @(negedge clk);
    if (ad_reqs != 1) fail("C2B_EC: the replaced READ requested another sector");

    // ==== IDEK C2B_91: INITIALIZE DEVICE PARAMETERS written while a READ SECTORS is busy ====
    reset_drive;
    taskfile_lba(8'd17, 16'd1000);
    write_byte(16'h064E, 8'h20);
    wait_issued(1);
    write_byte(16'h064E, 8'h91);
    repeat (4) @(negedge clk);
    read_byte(16'h074C, value);
    expect8("C2B_91: alternate status after the 0x91 write", value, 8'hD0);
    fire_done;
    if (irq !== 1'b1) fail("C2B_91: no INTRQ for INITIALIZE DEVICE PARAMETERS");
    read_byte(16'h064E, value);
    expect8("C2B_91: status (no data phase)", value, 8'h50);
    repeat (8) @(negedge clk);
    if (ad_reqs != 1) fail("C2B_91: the replaced READ requested another sector");

    // ==== IDEK C2D_EC: a command written at the DRQ while the read-ahead is outstanding ====
    reset_drive;
    taskfile_lba(8'd2, 16'd1000);
    write_byte(16'h064E, 8'h20);
    wait_issued(1);
    fire_done;
    wait_issued(2);
    if (ad_reqs != 2) fail("C2D_EC setup: no read-ahead request");
    write_byte(16'h064E, 8'hEC);
    read_byte(16'h074C, value);
    expect8("C2D_EC: alternate status after the IDENTIFY write at DRQ", value, 8'hD0);
    fire_done;
    read_word(word);
    // Content as C2B_EC: NP2kai's, the capture logs none.
    if (word !== 16'h044A) fail("C2D_EC: the IDENTIFY page is not offered after the busy");

    // ==== EC_0M: IDENTIFY while the drive is busy reads 0xD0 (the bank change's geometry pass) ====
    reset_drive;
    mounted1 = 1;
    repeat (4) @(negedge clk);
    write_byte(16'h0432, 8'h01);
    write_byte(16'h064C, 8'hA0);
    write_byte(16'h064E, 8'hEC);
    read_byte(16'h074C, value);
    expect8("EC_0M: alternate status while IDENTIFY is busy", value, 8'hD0);
    w = 0;
    while (value !== 8'h58 && w < 400) begin
      read_byte(16'h074C, value);
      w = w + 1;
    end
    expect8("EC_0M: alternate status at the page", value, 8'h58);
    mounted1 = 0;

    // ==== IDEK DIAG: EXECUTE DEVICE DIAGNOSTIC, no status read until the register dump ====
    // XE10N nk_cmd writes 0x064C = A0, 0x0642-0x064A = 00, then 0x90; the 0x064E read comes last
    // (tools/hwprobe/xe10t/sec_idek.inc `mov dx, 0x0642` ... `cmp dx, 0x064E`).
    reset_drive;
    write_byte(16'h064C, 8'hA0);
    write_byte(16'h0642, 8'h00);
    write_byte(16'h0644, 8'h00);
    write_byte(16'h0646, 8'h00);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064E, 8'h90);
    repeat (8) @(negedge clk);
    read_byte(16'h074C, value);
    expect8("DIAG: alternate status", value, 8'h50);
    read_byte(16'h0642, value);
    if (irq !== 1'b1) fail("DIAG: no INTRQ after EXECUTE DEVICE DIAGNOSTIC (IDEK DIAG seq 150@215)");
    expect8("DIAG: 0x0642 (diagnostic code)", value, 8'h01);
    read_byte(16'h0644, value); expect8("DIAG: 0x0644", value, 8'h01);
    read_byte(16'h0646, value); expect8("DIAG: 0x0646", value, 8'h01);
    read_byte(16'h0648, value); expect8("DIAG: 0x0648", value, 8'h00);
    read_byte(16'h064A, value); expect8("DIAG: 0x064A", value, 8'h00);
    read_byte(16'h064C, value); expect8("DIAG: 0x064C (drive/head)", value, 8'h00);
    read_byte(16'h064E, value); expect8("DIAG: 0x064E", value, 8'h50);

    // ==== IDEK ABT_E4: READ BUFFER completes with one DRQ block and INTRQ ====
    // The capture does not record the data; ATA-3 READ BUFFER (E4h): "This command enables the host
    // to read the current contents of the device's sector buffer", here the sector just read.
    reset_drive;
    taskfile_lba(8'd1, 16'd1000);
    write_byte(16'h064E, 8'h20);
    wait_issued(1);
    fire_done;
    for (w = 0; w < 256; w = w + 1) read_word(word);
    read_byte(16'h064E, value);
    expect8("ABT_E4 setup: status after READ SECTORS", value, 8'h50);
    write_byte(16'h064C, 8'hA0);
    write_byte(16'h0642, 8'h00);
    write_byte(16'h0644, 8'h00);
    write_byte(16'h0646, 8'h00);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064E, 8'hE4);
    repeat (8) @(negedge clk);
    if (irq !== 1'b1) fail("ABT_E4: no INTRQ at the READ BUFFER data phase");
    read_byte(16'h064E, value);
    expect8("ABT_E4: status at the data phase", value, 8'h58);
    for (w = 0; w < 256; w = w + 1) begin
      read_word(word);
      if (word !== {8'hE8, w[7:0]}) begin
        $display("FAIL: ABT_E4: word %0d reads %04h, the sector buffer holds %04h", w, word, {8'hE8, w[7:0]});
        errors = errors + 1;
      end
    end
    read_byte(16'h064E, value);
    expect8("ABT_E4: status after the 256 words", value, 8'h50);
    read_byte(16'h0642, value);
    expect8("ABT_E4: error register", value, 8'h00);
    if (ad_reqs != 1) fail("ABT_E4: READ BUFFER sent a sector request");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATA_IDEKI: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_IDEKI: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_ATA_IDEKI: TIMEOUT");
  end

endmodule
