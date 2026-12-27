
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// The read-ahead block_done completion landing in the SAME clk the guest reads the last word of the current sector is consumed by exactly ONE handler: the last-word handler owns the collision and the prefetch-latch arm stands down, so the old source-order outcome (two consumers, the latch surviving only because its NBA lost) becomes a folded decision. The completion's error record is written once per retire: after the collision prefetch_error equals block_error even when the completion errored (pre-fix abort_command's later clear erased the record), and the clean collision swaps exactly one sector (no phantom prefetch_valid, no double buffer flip).

module tb_pc9821_ata_retire_race;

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

  integer errors = 0;
  integer n;
  reg [7:0] value;

  // ==== DUT ====
  pc9821_ata dut (

      .clk(clk),
      .rst_n(rst_n),
      .io_rd(io_rd),
      .io_wr(io_wr),
      .io_addr(io_addr),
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

  // ==== CHECKS ====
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

  reg     ad_busy = 0;
  integer ad_reqs = 0;

  always @(negedge clk) begin
    if (!ad_busy && (block_read || block_write)) begin
      ad_busy = 1;
      ad_reqs = ad_reqs + 1;
    end
  end

  task fire_done(input with_error);
    begin
      @(negedge clk);
      block_done  = 1;
      block_error = with_error;
      ad_busy     = 0;
      @(negedge clk);
      block_done  = 0;
      block_error = 0;
    end
  endtask

  task last_word_read_with_done(input with_error, output [7:0] data);
    begin
      @(negedge clk);
      io_addr     = 16'h0641;
      io_rd       = 1;
      block_done  = 1;
      block_error = with_error;
      ad_busy     = 0;
      #1 data = io_dout;
      @(posedge clk);
      @(negedge clk);
      io_rd       = 0;
      block_done  = 0;
      block_error = 0;
    end
  endtask

  task read_sectors_lba(input [7:0] count, input [7:0] lba_low);
    begin
      write_byte(16'h0644, count);
      write_byte(16'h0646, lba_low);
      write_byte(16'h0648, 8'h00);
      write_byte(16'h064A, 8'h00);
      write_byte(16'h064C, 8'hE0);
      write_byte(16'h064E, 8'h20);
    end
  endtask

  task drain_sector;
    integer w;
    begin
      for (w = 0; w < 256; w = w + 1) begin
        read_byte(16'h0640, value);
        read_byte(16'h0641, value);
      end
    end
  endtask

  task drain_to_last_word;
    integer w;
    begin
      for (w = 0; w < 255; w = w + 1) begin
        read_byte(16'h0640, value);
        read_byte(16'h0641, value);
      end
      read_byte(16'h0640, value);
    end
  endtask

  task reset_drive;
    begin
      @(negedge clk);
      rst_n = 0;
      repeat (4) @(negedge clk);
      rst_n = 1;
      repeat (4) @(negedge clk);
      ad_busy = 0;
      ad_reqs = 0;
      write_byte(16'h0432, 8'h00);
      if (dut.status_reg !== 8'h50) fail("reset_drive: not READY at scenario start");
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    while (dut.current_cylinders !== 16'd7) @(negedge clk);
    repeat (4) @(negedge clk);
    write_byte(16'h0432, 8'h00);

    read_sectors_lba(8'h03, 8'h10);
    fire_done(1'b0);
    repeat (3) @(negedge clk);
    if (dut.xfer_state !== 3'd3)    fail("S1 setup: first fetch did not present in X_PIO_READ");
    if (dut.prefetch_busy !== 1'b1) fail("S1 setup: no read-ahead was left in flight");
    drain_to_last_word;
    last_word_read_with_done(1'b1, value);
    @(negedge clk);
    if (dut.prefetch_error !== 1'b1)
      fail("S1: prefetch_error did not record the retired completion's error (== block_error)");
    if (dut.prefetch_valid !== 1'b0)
      fail("S1: sector swap AND prefetch_valid set - the completion was consumed twice");
    if (dut.prefetch_busy !== 1'b0)
      fail("S1: the retired completion left a phantom read-ahead in flight");
    if (dut.xfer_state !== 3'd0)
      fail("S1: an errored read-ahead must abort the command to X_IDLE");

    reset_drive;
    read_sectors_lba(8'h03, 8'h30);
    fire_done(1'b0);
    repeat (3) @(negedge clk);
    drain_to_last_word;
    last_word_read_with_done(1'b0, value);
    @(negedge clk);
    if (dut.prefetch_valid !== 1'b0)
      fail("S2: the latch handler also fired (prefetch_valid set) - two consumers");
    if (dut.prefetch_error !== 1'b0)
      fail("S2: prefetch_error != block_error after the clean collision");
    if (dut.sectors_left !== 9'd2)
      fail("S2: the sector swap did not advance exactly once");
    if (dut.xfer_state !== 3'd3)
      fail("S2: sector 2 was not presented after the collision");
    if (dut.status_reg[3] !== 1'b1)
      fail("S2: DRQ clear after the collision's swap");

    reset_drive;
    read_sectors_lba(8'h02, 8'h50);
    fire_done(1'b0);
    repeat (3) @(negedge clk);
    fire_done(1'b1);
    @(negedge clk);
    if (dut.prefetch_valid !== 1'b1)
      fail("S3: the read-ahead completion was not latched");
    if (dut.prefetch_error !== 1'b1)
      fail("S3: the latch record != block_error");
    drain_to_last_word;
    read_byte(16'h0641, value);
    @(negedge clk);
    if (dut.xfer_state !== 3'd0)
      fail("S3: an errored latched read-ahead must abort at the boundary");

    // S4: bank 1 selected (live_if == 0) when a CD-ROM 0x0641 read lands on the same clk as
    // bank 0's read-ahead block_done: last_word_take must NOT suppress the prefetch latch.
    reset_drive;
    read_sectors_lba(8'h03, 8'h70);
    fire_done(1'b0);
    repeat (3) @(negedge clk);
    drain_to_last_word;
    write_byte(16'h0432, 8'h01);
    last_word_read_with_done(1'b0, value);
    @(negedge clk);
    write_byte(16'h0432, 8'h00);
    if (dut.prefetch_busy !== 1'b0)
      fail("S4: bank-1 0x0641 read suppressed bank-0 prefetch retire (prefetch_busy stuck)");
    if (dut.prefetch_valid !== 1'b1)
      fail("S4: bank-1 0x0641 read dropped bank-0 prefetch_valid");
    read_byte(16'h0641, value);
    @(negedge clk);
    if (dut.xfer_state !== 3'd3 || dut.sectors_left !== 9'd2)
      fail("S4: bank-0 last-word read did not swap to the latched read-ahead sector");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATA_RETIRE_RACE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_RETIRE_RACE: FAIL (%0d errors)", errors);
  end

  initial begin
    #10_000_000;
    $fatal(1, "TB_PC9821_ATA_RETIRE_RACE: TIMEOUT");
  end

endmodule
