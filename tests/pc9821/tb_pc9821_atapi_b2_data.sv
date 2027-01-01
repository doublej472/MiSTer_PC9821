`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATAPI_B2_DATA: with the CD on the selected bank in a data phase, setting 0x0432 bit 2 (05) leaves the data port 0x0640/0x0641 with the CD, as the hard-disk bank's data port is left with its drive (pc9821_ata's bit-2 echo covers the task file 0x0642-0x064E only; todo/storage/ide-bank-select.md, docs/probes/KIT2-XE10-IDE2.TXT:8): an IDENTIFY PACKET DEVICE read with 05 written after its first word returns the same 256 words as one read wholly at 01, every data-port read is answered by the CD (io_own), and the drive leaves DRQ only after its last word, while the task file in that state is still handed to the bit-2 echo - FAIL-FIRST, the CD gave up the data port in the bit-2 state while still advancing its buffer pointer on the read, so the guest read FF FF and the CD consumed the word.

module tb_pc9821_atapi_b2_data;
  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  integer errors = 0;
  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] cd_dout;
  wire cd_own, cd_irq;
  wire [7:0] dout = cd_own ? cd_dout : 8'hFF;

  reg         img_mounted = 0;
  reg  [63:0] img_size = 0;
  wire [31:0] sd_lba;
  wire [5:0]  sd_blk_cnt;
  wire        sd_rd;
  reg         sd_ack = 0, sd_buff_wr = 0;
  reg  [12:0] sd_buff_addr = 0;
  reg  [15:0] sd_buff_dout = 0;
  wire        cdda_wr, cdda_flush;
  wire [31:0] cdda_data;

  // ==== DUT ====
  `PC9821_ATAPI_ADDR_DECODE(cd_dec, io_addr)
  `PC9821_ATAPI_BANK_LATCH(cd_dec, clk, rst_n, io_wr, io_addr, io_din)
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_atapi #(.SYS_CLOCK_HZ(50_000_000), .AUDIO_EN(1'b0)) cd (
      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr),
      .tf_sel(cd_dec_tf_sel), .tf_reg(cd_dec_tf_reg),
      .ctl_sel(cd_dec_ctl_sel), .ctl_addr(cd_dec_ctl_addr),
      .bank1_in(cd_dec_bank1), .bank_b2_in(cd_dec_bank_b2),
      .io_din(io_din), .io_dout(cd_dout),
      .io_own(cd_own), .irq(cd_irq), .xfer(),
      .img_mounted(img_mounted), .img_size(img_size),
      .sd_lba(sd_lba), .sd_blk_cnt(sd_blk_cnt), .sd_rd(sd_rd), .sd_ack(sd_ack),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
      .cdda_req(1'b1), .cdda_req4(1'b1), .cdda_played(1'b0),
      .cdda_flush(cdda_flush), .cdda_wr(cdda_wr), .cdda_data(cdda_data),
      .log_byte(), .log_we(), .log_accept(1'b1)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  // ==== STIMULUS ====
  localparam integer ISO_SECS = 20;
  function automatic [7:0] dbyte(input integer l, input integer i);
    dbyte = 8'((i ^ (i >> 8) * 29) + l * 13 + 1);
  endfunction
  always @(negedge clk) begin : host
    reg [31:0] lba; integer words;
    if (sd_rd && !sd_ack) begin
      lba = sd_lba; words = (sd_blk_cnt + 1) * 256;
      repeat (6) @(negedge clk);
      sd_ack = 1;
      repeat (3) @(negedge clk);
      for (int w = 0; w < words; w++) begin
        longint o; o = longint'(lba) * 512 + w * 2;
        sd_buff_addr = 13'(w);
        sd_buff_dout = {dbyte(int'((o + 1) / 2048), int'((o + 1) % 2048)),
                        dbyte(int'(o / 2048), int'(o % 2048))};
        sd_buff_wr = 1; @(negedge clk); sd_buff_wr = 0; @(negedge clk);
      end
      repeat (2) @(negedge clk);
      sd_ack = 0;
    end
  end

  task automatic fail(input string msg);
    begin
      errors = errors + 1;
      $display("FAIL: %s", msg);
    end
  endtask
  task automatic wr(input [15:0] a, input [7:0] d);
    begin
      @(negedge clk); io_addr = a; io_din = d; io_wr = 1;
      @(negedge clk); io_wr = 0;
    end
  endtask
  task automatic rd(input [15:0] a, output [7:0] d);
    begin
      @(negedge clk); io_addr = a; io_rd = 1; #1 d = dout;
      @(negedge clk); io_rd = 0;
    end
  endtask
  task automatic rdw(output [15:0] w);
    reg [7:0] lo, hi;
    begin rd(16'h0640, lo); rd(16'h0641, hi); w = {hi, lo}; end
  endtask
  task automatic wait_notbusy(input string what);
    reg [7:0] s; integer n;
    begin
      n = 0;
      do begin rd(16'h074C, s); n = n + 1; end while (s[7] && n < 20000);
      if (s[7]) $fatal(1, "TB_PC9821_ATAPI_B2_DATA: FAIL - %s: BSY never cleared", what);
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] st;
  reg [15:0] ref_w [0:255];
  reg [15:0] w;
  integer n, not_own;
  always @(posedge clk)
    if (io_rd && (io_addr == 16'h0640 || io_addr == 16'h0641) && !cd_own) not_own = not_own + 1;

  task automatic identify;
    begin
      wr(16'h064E, 8'hA1);
      n = 0;
      do begin rd(16'h074C, st); n++; end while ((st[7] || !st[3]) && !st[0] && n < 20000);
      if (st !== 8'h58) fail("IDENTIFY PACKET DEVICE did not reach DRQ");
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    not_own = 0;
    repeat (4) @(negedge clk);
    rst_n = 1;
    img_size = 20 * 2048;
    @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
    repeat (2000) @(negedge clk);

    wr(16'h0432, 8'h01);
    wr(16'h064C, 8'hA0);
    wait_notbusy("select");
    identify;
    for (int k = 0; k < 256; k++) begin rdw(w); ref_w[k] = w; end
    rd(16'h074C, st);
    if (st[3]) fail("DRQ still set after the 256 words at 01");
    if (not_own != 0) fail("the CD did not answer the data port at 01");

    identify;
    rdw(w);
    if (w !== ref_w[0]) fail("word 0 differs");
    wr(16'h0432, 8'h05);
    for (int k = 1; k < 256; k++) begin
      rdw(w);
      if (w !== ref_w[k]) begin
        $display("  word %0d: %04x, at 01 %04x", k, w, ref_w[k]);
        fail("a data word read in the bit-2 state differs from the word read at 01");
        k = 256;
      end
      if (k == 128) begin
        @(negedge clk); io_addr = 16'h074C; #1;
        if (cd_own) fail("the CD kept the task file in the bit-2 state (the echo's)");
      end
    end
    wr(16'h0432, 8'h01);
    rd(16'h074C, st);
    if (st[3]) fail("DRQ still set after the 256th word");
    $display("data-port reads not answered by the CD: %0d", not_own);
    if (not_own != 0) fail("the CD gave up the data port in the bit-2 state");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATAPI_B2_DATA: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATAPI_B2_DATA: FAIL (%0d errors)", errors);
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_ATAPI_B2_DATA: timeout");
  end

endmodule
