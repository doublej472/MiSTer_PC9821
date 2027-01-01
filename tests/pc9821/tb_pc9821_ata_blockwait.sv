// tb_pc9821_ata_blockwait — the drive must not lose a block request while the engine is busy.

`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_BLOCKWAIT:
// The drive must account for a block transfer it has already issued before it issues another: pc9821_block_io accepts a request only while it is idle, so a request pulse that arrives while it is busy is never seen and the drive waits in X_WAIT_BLOCK forever. The sequence tested is one a guest can produce - a soft reset abandoning a transfer mid-flight, then a reissued READ SECTORS - and the assertion is that the adapter sees BOTH requests.
// THE PEER PROPERTY, quoted from pc9821_block_io.sv's own header: it "converts that
// level handshake into one request / one completion pulse", and it acts on req_read /
// req_write only in its B_IDLE state. A pulse that arrives while it is in B_ACK_HIGH or
// B_ACK_LOW is therefore not seen at all - it is not queued, and there is no busy
// output the drive could test before deciding to issue.
//
// WHY THIS IS MACHINE BEHAVIOUR AND NOT AN IMPLEMENTATION DETAIL. It does not matter
// whether the peer is a slow SD card or an image that is being swapped: what the guest
// observes is that it issued READ SECTORS, the drive reported BSY, and the command
// never completed. ATA device semantics allow a command to complete or to abort with
// ERR set, never to hang silently, and BANK3's IDE ROM polls 0x64E for the whole of a
// 0x136 x 0x4E20 timeout on exactly that assumption.
//
// WHAT THE EXISTING BENCHES DO NOT DO. tb_pc9821_ata models the block engine the same
// faithful way - it latches only when its own `block_active` is clear - but it never
// abandons a transfer, so it never presents a second request to a busy engine. Its
// transfers are 256 cycles long, which is long enough for the sequence below to land
// inside; the sequence is simply absent.
//
// THE ASSERTION IS A COUNT, NOT A TIMEOUT, on purpose: `seen` counts the requests the
// adapter actually latched, so a dropped one is reported by name rather than arriving
// as a mysterious DRQ timeout at the end of the run.

module tb_pc9821_ata_blockwait;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  reg        io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [ 7:0] io_din = 0;
  wire [ 7:0] io_dout;
  wire        block_read, block_write;
  wire [31:0] block_lba;
  reg         block_done = 0, block_error = 0, block_buf_we = 0;
  reg  [ 7:0] block_buf_addr = 0;
  reg  [15:0] block_buf_data = 0;
  reg  [ 7:0] block_rd_addr = 0;
  wire [15:0] block_rd_data;
  wire        irq;
  wire [ 7:0] dbg_state;
  wire [31:0] dbg_cmd;

  integer errors = 0;
  integer n;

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
      .capacity(32'd1000),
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

  task fail(input [8*160-1:0] message);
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

  reg     active = 0;
  integer index  = 0;
  integer seen   = 0;

  always @(negedge clk) begin
    block_done   = 0;
    block_buf_we = 0;
    if (!active && block_read) begin
      active = 1;
      index  = 0;
      seen   = seen + 1;
    end else if (active) begin
      block_buf_we   = 1;
      block_buf_addr = index[7:0];
      block_buf_data = {index[7:0], 8'hA5};
      if (index == 255) begin
        active     = 0;
        block_done = 1;
      end else index = index + 1;
    end
  end

  task wait_drq(input [8*80-1:0] what);
    begin
      n = 0;
      while (!dbg_state[0] && n < 2000) begin
        @(posedge clk);
        n = n + 1;
      end
      if (!dbg_state[0]) fail(what);
    end
  endtask

  task read_sectors_lba(input [7:0] lba_low);
    begin
      write_byte(16'h0644, 8'h01);
      write_byte(16'h0646, lba_low);
      write_byte(16'h0648, 8'h00);
      write_byte(16'h064A, 8'h00);
      write_byte(16'h064C, 8'hE0);
      write_byte(16'h064E, 8'h20);
    end
  endtask

  // ==== CHECKS ====

  reg [7:0] st;
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;

    repeat (80) @(negedge clk);

    read_byte(16'h074C, st);
    if (!st[6]) fail("drive is not ready at the start");

    write_byte(16'h0432, 8'h00);
    read_byte(16'h074C, st);
    if (st !== 8'h50) fail("the task file does not answer at bank 0x00 after the bank select");

    read_sectors_lba(8'h05);
    repeat (3) @(negedge clk);
    if (seen != 1) fail("the first READ SECTORS did not reach the block adapter");

    repeat (4) @(negedge clk);
    if (!active) fail("the adapter finished the first transfer before the reset landed, so the sequence did not test anything");

    // 2. SOFT RESET, exactly as BANK3 does it: 0x74C = 0x06 then 0x00.
    write_byte(16'h074C, 8'h06);
    write_byte(16'h074C, 8'h00);

    n = 0;
    while (dbg_state[1] && n < 4000) begin
      @(negedge clk);
      n = n + 1;
    end
    if (dbg_state[1])
      fail("the drive stayed BSY after the soft reset, so the guest can never issue another command");

    read_sectors_lba(8'h06);
    repeat (400) @(negedge clk);

    if (seen != 2)
      fail("the drive issued a second block request while the adapter was still busy: the adapter never saw it (it acts only in its idle state), so the command waits forever");

    wait_drq("the drive never reached DRQ after the reissued command");
    if (dbg_state[4:2] !== 3'd3)
      fail("the reissued command did not reach its data phase");

    // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_ATA_BLOCKWAIT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_BLOCKWAIT: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_ATA_BLOCKWAIT: TIMEOUT");
  end

endmodule
