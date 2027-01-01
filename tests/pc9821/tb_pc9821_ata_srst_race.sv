
`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// An SRST write to 0x074C landing in the same clk_sys cycle as the one-shot block_done completion pulse must not wedge the drive: the drain/prefetch/X_WAIT_BLOCK/X_WAIT_WRITE handlers run before the task-file write handler and retire the pulse, so the SRST arm's block_in_flight test sees the pre-consumption state and parks in X_DRAIN to wait for a completion that never recurs. The collision is driven in every consuming state - X_DRAIN, X_WAIT_WRITE, X_PIO_READ with a prefetch in flight, X_WAIT_BLOCK with sectors_left 1 and > 1, and against the SRST deassert write - and after the pair's deassert the drive must reach X_IDLE with BSY clear and the post-diagnostic signature within a bounded number of cycles, then still accept the next command.

module tb_pc9821_ata_srst_race;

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
  wire        xfer;
  wire [ 7:0] dbg_state;
  wire [31:0] dbg_cmd;
  wire [15:0] dbg_sec;

  integer errors = 0;
  integer n;
  reg [7:0] value;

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
      .xfer(xfer),
      .dbg_state(dbg_state),
      .dbg_cmd(dbg_cmd),
      .dbg_sec(dbg_sec)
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

  reg     ad_busy = 0;
  integer ad_reqs = 0;

  always @(negedge clk) begin
    if (!ad_busy && (block_read || block_write)) begin
      ad_busy = 1;
      ad_reqs = ad_reqs + 1;
    end
  end

  task fire_done;
    begin
      @(negedge clk);
      block_done = 1;
      ad_busy    = 0;
      @(negedge clk);
      block_done = 0;
    end
  endtask

  task ctrl_write_with_done(input [7:0] data);
    begin
      @(negedge clk);
      io_addr    = 16'h074C;
      io_din     = data;
      io_wr      = 1;
      block_done = 1;
      ad_busy    = 0;
      @(posedge clk);
      @(negedge clk);
      io_wr      = 0;
      block_done = 0;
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
      read_byte(16'h074C, value);
      if (value !== 8'h50) fail("reset_drive: not READY at scenario start");
    end
  endtask

  // Error 0x01 = device 0 passed its self-test: ATA-1 X3T10/2008D EXECUTE DEVICE DIAGNOSTIC. Waived divergence: NP2kai drvreset (cbus/ideio.c:356-374) does not model it.
  task expect_recovered(input [8*80-1:0] what);
    reg [7:0] st;
    begin
      n = 0;
      while ((dbg_state[4:2] !== 3'd0 || dbg_state[1]) && n < 300) begin
        @(negedge clk);
        n = n + 1;
      end
      if (dbg_state[4:2] !== 3'd0) fail({what, ": stayed out of X_IDLE (X_DRAIN wedge)"});
      if (dbg_state[1])            fail({what, ": BSY never cleared (permanent wedge)"});
      read_byte(16'h074C, st);
      if (st !== 8'h50) fail({what, ": no READY|DSC after the SRST pair"});
      $display("WAIVED %0s: error_reg=0x01 asserts the ATA-1 device-0 diagnostic signature; NP2kai drvreset does not model it", what);
      if (dbg_sec[7:0] !== 8'h01)  fail({what, ": no ATA-1 device-0 diagnostic signature"});
      ad_reqs = 0;
      read_sectors_lba(8'h01, 8'h01);
      repeat (4) @(negedge clk);
      if (ad_reqs != 1) fail({what, ": the drive ignored the command after recovery"});
    end
  endtask

  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    repeat (80) @(negedge clk);
    write_byte(16'h0432, 8'h00);

    read_sectors_lba(8'h01, 8'h10);
    repeat (3) @(negedge clk);
    if (ad_reqs != 1) fail("S1 setup: the READ never reached the block adapter");
    write_byte(16'h074C, 8'h06);
    write_byte(16'h074C, 8'h00);
    if (dbg_state[4:2] !== 3'd6) fail("S1 setup: SRST with a transfer in flight did not park in X_DRAIN");
    if (!dbg_state[1])           fail("S1 setup: X_DRAIN must hold BSY until the adapter finishes");
    ctrl_write_with_done(8'h06);
    write_byte(16'h074C, 8'h00);
    expect_recovered("S1 X_DRAIN+done+SRST");

    reset_drive;
    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h20);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h30);
    for (n = 0; n < 256; n = n + 1) begin
      write_byte(16'h0640, n[7:0]);
      write_byte(16'h0641, 8'h5A);
    end
    repeat (3) @(negedge clk);
    if (dbg_state[4:2] !== 3'd5) fail("S2 setup: the sector commit did not reach X_WAIT_WRITE");
    ctrl_write_with_done(8'h06);
    write_byte(16'h074C, 8'h00);
    expect_recovered("S2 X_WAIT_WRITE+done+SRST");

    reset_drive;
    read_sectors_lba(8'h02, 8'h30);
    fire_done;
    repeat (3) @(negedge clk);
    if (dbg_state[4:2] !== 3'd3) fail("S3 setup: first fetch did not present in X_PIO_READ");
    if (xfer !== 1'b1)           fail("S3 setup: no read-ahead was left in flight");
    ctrl_write_with_done(8'h06);
    write_byte(16'h074C, 8'h00);
    expect_recovered("S3 X_PIO_READ+prefetch+done+SRST");

    reset_drive;
    read_sectors_lba(8'h02, 8'h40);
    fire_done;
    drain_sector;
    repeat (3) @(negedge clk);
    if (dbg_state[4:2] !== 3'd1) fail("S4a setup: last word with the fetch in flight did not wait in X_WAIT_BLOCK");
    if (dbg_sec[15:8] !== 8'd1)  fail("S4a setup: expected sectors_left == 1");
    ctrl_write_with_done(8'h06);
    write_byte(16'h074C, 8'h00);
    expect_recovered("S4a X_WAIT_BLOCK(1)+done+SRST");

    reset_drive;
    read_sectors_lba(8'h03, 8'h50);
    fire_done;
    drain_sector;
    repeat (3) @(negedge clk);
    if (dbg_state[4:2] !== 3'd1) fail("S4b setup: expected X_WAIT_BLOCK");
    if (dbg_sec[15:8] !== 8'd2)  fail("S4b setup: expected sectors_left == 2");
    ctrl_write_with_done(8'h06);
    write_byte(16'h074C, 8'h00);
    if (ad_reqs != 3) fail("S4b: the re-prefetch of the > 1 sub-case was not issued");
    fire_done;
    expect_recovered("S4b X_WAIT_BLOCK(2)+done+SRST");

    reset_drive;
    read_sectors_lba(8'h01, 8'h60);
    repeat (3) @(negedge clk);
    write_byte(16'h074C, 8'h06);
    if (dbg_state[4:2] !== 3'd6) fail("S5 setup: expected X_DRAIN");
    ctrl_write_with_done(8'h00);
    expect_recovered("S5 X_DRAIN+done+SRST deassert");

    // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_ATA_SRST_RACE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_SRST_RACE: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_ATA_SRST_RACE: TIMEOUT");
  end

endmodule
