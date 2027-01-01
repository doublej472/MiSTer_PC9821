// tb_pc9821_ata_cmd_race - a COMMAND write landing in the SAME clk_sys cycle as

`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// A0x64E COMMAND write landing in the SAME clk as the block_done completion that retires the old transfer must not vanish against the stale transfer state: the dispatch guard reads pre-update BSY/xfer_state, so post-fix the dispatch takes over against the POST-retire device exactly as if the completion had been observed a cycle earlier (the serialized NP2kai order), while a command write in a NON-completing busy cycle waits for the outstanding sector, reading 0xD0, and then replaces the READ with no further sector requested (the Xe10's docs/probes/XAUTO-XE10-IDEK.TXT C2B_EC: one IDENTIFY page, no sector). The retiring handler's read-ahead re-issue is folded out of the takeover so the adapter serves exactly the requests the surviving transfers own.

module tb_pc9821_ata_cmd_race;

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
      .dbg_state(dbg_state),
      .dbg_cmd(dbg_cmd),
      .dbg_sec(dbg_sec)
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

  // ==== the block adapter, under the bench's full control ====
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

  task cmd_write_with_done(input [7:0] data);
    begin
      @(negedge clk);
      io_addr    = 16'h064E;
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

  task wait_issued;
    integer k;
    begin
      k = 0;
      while (ad_reqs == 0 && k < 16) begin
        @(negedge clk);
        k = k + 1;
      end
      repeat (2) @(negedge clk);
    end
  endtask

  task poll_state(input [2:0] want);
    integer k;
    begin
      k = 0;
      while ((dbg_state[4:2] !== want || (want == 3'd2 && dbg_state[1])) && k < 160) begin
        @(negedge clk);
        k = k + 1;
      end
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

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    repeat (80) @(negedge clk);
    write_byte(16'h0432, 8'h00);

    read_sectors_lba(8'h02, 8'h10);
    wait_issued;
    if (ad_reqs != 1) fail("S1 setup: the READ never reached the block adapter");
    if (dbg_state[4:2] !== 3'd1) fail("S1 setup: expected X_WAIT_BLOCK");
    cmd_write_with_done(8'hEC);
    poll_state(3'd2);
    if (dbg_state[4:2] !== 3'd2)
      fail("S1: the IDENTIFY command write was dropped against the stale transfer state");
    read_byte(16'h0640, value);
    if (value !== 8'h4A)
      fail("S1: 0x640 does not present the IDENTIFY word (command byte vanished)");
    if (ad_reqs != 1)
      fail("S1: the takeover let the retiring handler's read-ahead re-issue out");

    reset_drive;
    read_sectors_lba(8'h02, 8'h30);
    wait_issued;
    // A command written while a READ is busy replaces it once the outstanding sector is in:
    // docs/probes/XAUTO-XE10-IDEK.TXT C2B_EC (`c2_over=D0`, one 256-word block, no further sector; the block's content is
    // not logged, NP2kai ideio_o64e makes it the IDENTIFY page).
    write_byte(16'h064E, 8'hEC);
    repeat (8) @(negedge clk);
    read_byte(16'h074C, value);
    if (value !== 8'hD0)
      fail("S2: a command write mid-transfer does not read the busy 0xD0");
    if (ad_reqs != 1)
      fail("S2: a command write mid-transfer sent a request before the outstanding sector");
    fire_done;
    poll_state(3'd2);
    if (dbg_state[4:2] !== 3'd2)
      fail("S2: the command written while BSY did not replace the READ");
    read_byte(16'h0640, value);
    if (value !== 8'h4A)
      fail("S2: 0x640 does not present the IDENTIFY word after the busy");
    if (ad_reqs != 1)
      fail("S2: the replaced READ requested another sector");

    reset_drive;
    read_sectors_lba(8'h01, 8'h50);
    wait_issued;
    fire_done;
    repeat (3) @(negedge clk);
    drain_sector;
    if (dbg_state[4:2] !== 3'd0) fail("S3 setup: the drained transfer did not retire");
    write_byte(16'h064E, 8'hEC);
    poll_state(3'd2);
    if (dbg_state[4:2] !== 3'd2) fail("S3: IDENTIFY after a normal completion failed");
    read_byte(16'h0640, value);
    if (value !== 8'h4A) fail("S3: IDENTIFY word 0 wrong after the race fix");
    reset_drive;
    read_sectors_lba(8'h01, 8'h70);
    wait_issued;
    if (ad_reqs != 1) fail("S3: READ SECTORS after the takeover path did not issue");

    // S4: X_WAIT_WRITE block_done + media command (0x20) on same cycle must settle u_chs/u_lba_room.
    reset_drive;
    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h10);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h30); // WRITE SECTORS
    poll_state(3'd4);
    for (n = 0; n < 256; n = n + 1) begin
      write_byte(16'h0640, 8'h55);
      write_byte(16'h0641, 8'hAA);
    end
    wait_issued;
    if (dbg_state[4:2] !== 3'd5) fail("S4 setup: expected X_WAIT_WRITE");
    ad_reqs = 0;
    cmd_write_with_done(8'h20); // media READ colliding with X_WAIT_WRITE block_done
    wait_issued;
    if (ad_reqs != 1) fail("S4: media READ colliding with X_WAIT_WRITE retire did not dispatch");

    // S5: X_DRAIN with cmd_pend=0x20 + TF write immediately before block_done must settle u_chs/u_lba_room.
    reset_drive;
    read_sectors_lba(8'h02, 8'h20);
    wait_issued;
    write_byte(16'h064E, 8'h20); // deferred into X_DRAIN cmd_pend
    repeat (4) @(negedge clk);
    if (dbg_state[4:2] !== 3'd6 || !dbg_state[1]) fail("S5 setup: expected X_DRAIN + BSY");
    ad_reqs = 0;
    // Write sector_number (TF mutation) right before block_done fires.
    write_byte(16'h0646, 8'h25);
    fire_done;
    wait_issued;
    if (ad_reqs != 1 || block_lba !== 32'h25)
      fail("S5: X_DRAIN deferred READ after TF write failed or used stale LBA");

    // S6: 0x91 IDP immediately followed by CHS READ (0x20) must wait for idp_stride -> u_chs -> u_lba_room.
    reset_drive;
    write_byte(16'h0644, 8'h10); // 16 sectors/track
    write_byte(16'h064C, 8'hA3); // 4 heads (max=3)
    write_byte(16'h064E, 8'h91); // INITIALIZE DEVICE PARAMETERS
    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h01);
    write_byte(16'h0648, 8'h01); // cyl=1 -> LBA = 1 * (4*16) + 0 = 64
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hA0); // CHS mode
    ad_reqs = 0;
    write_byte(16'h064E, 8'h20);
    wait_issued;
    if (ad_reqs != 1 || block_lba !== 32'd64)
      fail("S6: CHS READ immediately after 0x91 used wrong LBA (expected 64)");

    // S7: X_WAIT_WRITE block_done with block_error=1 + 0xEC IDENTIFY takeover must NOT leak error_reg/abort.
    reset_drive;
    write_byte(16'h0644, 8'h01);
    write_byte(16'h0646, 8'h10);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h30);
    poll_state(3'd4);
    for (n = 0; n < 256; n = n + 1) begin
      write_byte(16'h0640, 8'h11);
      write_byte(16'h0641, 8'h22);
    end
    wait_issued;
    @(negedge clk);
    io_addr = 16'h064E; io_din = 8'hEC; io_wr = 1'b1;
    block_done = 1'b1; block_error = 1'b1; ad_busy = 1'b0;
    @(posedge clk);
    @(negedge clk);
    io_wr = 1'b0; block_done = 1'b0; block_error = 1'b0;
    poll_state(3'd2);
    if (dbg_state[4:2] !== 3'd2 || dbg_sec[7:0] !== 8'h00)
      fail("S7: errored X_WAIT_WRITE leaked err_abort_en/error_reg into 0xEC takeover");

    // S8: X_WAIT_WRITE block_done + coincident guest write to 0x0644 (tf_reg==4):
    // completion decrement/zero must win over the guest write so sector_count stays consistent with sectors_left.
    reset_drive;
    write_byte(16'h0644, 8'h02);
    write_byte(16'h0646, 8'h10);
    write_byte(16'h0648, 8'h00);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    write_byte(16'h064E, 8'h30); // 2-sector WRITE SECTORS
    poll_state(3'd4);
    for (n = 0; n < 256; n = n + 1) begin
      write_byte(16'h0640, 8'h33);
      write_byte(16'h0641, 8'h44);
    end
    wait_issued;
    if (dbg_state[4:2] !== 3'd5) fail("S8a setup: expected X_WAIT_WRITE");
    @(negedge clk);
    io_addr = 16'h0644; io_din = 8'h55; io_wr = 1'b1;
    block_done = 1'b1; block_error = 1'b0; ad_busy = 1'b0;
    @(posedge clk);
    @(negedge clk);
    io_wr = 1'b0; block_done = 1'b0;
    read_byte(16'h0644, value);
    if (dbg_state[4:2] !== 3'd4 || value !== 8'h01)
      fail("S8a: X_WAIT_WRITE block_done + 0x0644 write diverged sector_count from sectors_left (expected 0x01)");
    // Second (final) sector: block_done + coincident 0x0644 write must zero sector_count.
    for (n = 0; n < 256; n = n + 1) begin
      write_byte(16'h0640, 8'h66);
      write_byte(16'h0641, 8'h77);
    end
    wait_issued;
    if (dbg_state[4:2] !== 3'd5) fail("S8b setup: expected X_WAIT_WRITE");
    @(negedge clk);
    io_addr = 16'h0644; io_din = 8'h77; io_wr = 1'b1;
    block_done = 1'b1; block_error = 1'b0; ad_busy = 1'b0;
    @(posedge clk);
    @(negedge clk);
    io_wr = 1'b0; block_done = 1'b0;
    read_byte(16'h0644, value);
    if (dbg_state[4:2] !== 3'd0 || value !== 8'h00)
      fail("S8b: final X_WAIT_WRITE block_done + 0x0644 write failed to zero sector_count (expected 0x00)");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATA_CMD_RACE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_CMD_RACE: FAIL (%0d errors)", errors);
  end

  initial begin
    #10_000_000;
    $fatal(1, "TB_PC9821_ATA_CMD_RACE: TIMEOUT");
  end

endmodule
