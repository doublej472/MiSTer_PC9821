`include "pc9821_ide_addr_decode.svh"
// tb_pc9821_ata_dbg - the ATA's two diagnostic bytes, which the stall watchdog prints.

`default_nettype none

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_DBG:
// The ATA's two diagnostic bytes, which the watchdog prints as the telemetry's A, K, X and Z fields and from which a MiSTer was diagnosed, are asserted for the first time: the state byte packs {device_present, mounted, channel_reg[0], xfer_state, BSY, DRQ} and reads 0xC0 with an image mounted and the bank at its power-up 0x00 - the disk's bank 0 since the layout was fixed (an A=0x40 is the same byte with the disk on bank 1) - selecting bank 0x01 drops device_present (0x60) and re-selecting bank 0x00 raises it again and so bit 7, the command word packs {aborts, last_cmd, commands, reason} and is zero on a card that has issued nothing, an accepted command increments only the command count while a rejected one increments both and carries its reason, and the IDENTIFY state is visible in the packed xfer_state field with DRQ set and BSY clear.

module tb_pc9821_ata_dbg;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] io_dout;
  reg mounted = 1, readonly = 0;
  reg [31:0] capacity = 32'd1000;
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

      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr), .tf_sel(ata_dec_tf_sel), .tf_reg(ata_dec_tf_reg), .ctl_sel(ata_dec_ctl_sel), .ctl_addr(ata_dec_ctl_addr), .aux_sel(ata_dec_aux_sel), .aux_reg(ata_dec_aux_reg), .io_din(io_din),
      .io_dout(io_dout),
      .mounted(mounted), .readonly(readonly), .capacity(capacity),
      .block_read(block_read), .block_write(block_write), .block_lba(block_lba),
      .block_done(block_done), .block_error(block_error),
      .block_buf_we(block_buf_we), .block_buf_addr(block_buf_addr),
      .block_buf_data(block_buf_data),
      .block_rd_addr(block_rd_addr), .block_rd_data(block_rd_data),
      .irq(irq), .dbg_state(dbg_state), .dbg_cmd(dbg_cmd));

  integer errors = 0;

  // ==== STIMULUS ====

  task fail(input [8*110-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task write_byte(input [15:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr; io_din = data; io_wr = 1;
      @(posedge clk);
      @(negedge clk);
      io_wr = 0;
    end
  endtask

  task expect_state(input dp, input mnt, input ch0, input [2:0] st,
                    input bsy, input drq, input [8*72-1:0] what);
    reg [7:0] want;
    begin
      want = {dp, mnt, ch0, st, bsy, drq};
      if (dbg_state !== want) begin
        $display("       wanted %02x, got %02x", want, dbg_state);
        fail({what, " -- dbg_state"});
      end
    end
  endtask

  task expect_cmd(input [7:0] aborts, input [7:0] last, input [7:0] cmds,
                  input [3:0] reason, input [8*72-1:0] what);
    reg [31:0] want;
    begin
      want = {aborts, last, cmds, 4'b0, reason};
      if (dbg_cmd !== want) begin
        $display("       wanted %08x, got %08x", want, dbg_cmd);
        fail({what, " -- dbg_cmd"});
      end
    end
  endtask

  reg [7:0] ignored;

  initial begin
    rst_n = 0;
    repeat (4) @(negedge clk);
    rst_n = 1;
    repeat (4) @(negedge clk);

    // ==== CHECKS ====

    //    IDE bank never selected, and that is not a defect: the Xe10's ITF does not write
    expect_state(1'b1, 1'b1, 1'b0, 3'd0, 1'b0, 1'b0,
                 "mounted, bank unprogrammed (0x00, the disk's bank)");
    if (dbg_state !== 8'hC0) begin
      $display("       wanted C0, got %02x", dbg_state);
      fail("that combination is 0xC0");
    end

    expect_cmd(8'd0, 8'd0, 8'd0, 4'd0, "nothing issued: the captured K=X=Z=0");
    if (dbg_cmd !== 32'd0) begin
      $display("       wanted 00000000, got %08x", dbg_cmd);
      fail("a card that issued no command reports a zero command word");
    end

    write_byte(16'h0432, 8'h01);
    expect_state(1'b0, 1'b1, 1'b1, 3'd0, 1'b0, 1'b0,
                 "bank 0x01 selected: device_present clear (0x60)");
    if (dbg_state !== 8'h60) fail("mounted at the other bank is 0x60");
    write_byte(16'h0432, 8'h00);
    expect_state(1'b1, 1'b1, 1'b0, 3'd0, 1'b0, 1'b0,
                 "bank 0x00 selected: device_present rises as channel_reg[0] clears");

    write_byte(16'h064E, 8'hE7);
    expect_cmd(8'd0, 8'hE7, 8'd1, 4'd0, "an accepted command counts one command");
    expect_state(1'b1, 1'b1, 1'b0, 3'd0, 1'b0, 1'b0,
                 "an accepted command leaves the packed state idle");

    write_byte(16'h064E, 8'h9A);
    expect_cmd(8'd1, 8'h9A, 8'd2, 4'd8,
               "a rejected command counts an abort and records reason 8");

    write_byte(16'h064E, 8'hEC);
    begin : wait_ident_ready
      integer g;
      reg [7:0] st;
      g = 0;
      read_byte(16'h074C, st);
      while (st[7] && g < 100) begin
        read_byte(16'h074C, st);
        g = g + 1;
      end
    end
    expect_state(1'b1, 1'b1, 1'b0, 3'd2, 1'b0, 1'b1,
                 "IDENTIFY: xfer_state=2 with DRQ set and BSY clear");
    expect_cmd(8'd1, 8'hEC, 8'd3, 4'd8, "IDENTIFY counts a command and no abort");

    write_byte(16'h074C, 8'h04);
    write_byte(16'h074C, 8'h00);
    expect_state(1'b1, 1'b1, 1'b0, 3'd0, 1'b0, 1'b0,
                 "soft reset returns the IDENTIFY data phase to idle");

    mounted = 0;
    repeat (3) @(negedge clk);
    expect_state(1'b0, 1'b0, 1'b0, 3'd0, 1'b0, 1'b0,
                 "unmounted: device_present and mounted both clear");
    mounted = 1;
    repeat (3) @(negedge clk);
    expect_state(1'b1, 1'b1, 1'b0, 3'd0, 1'b0, 1'b0,
                 "remounted: the device returns with the image");

    read_byte(16'h064E, ignored);
    expect_state(1'b1, 1'b1, 1'b0, 3'd0, 1'b0, 1'b0,
                 "a status read leaves the diagnostic byte alone");

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATA_DBG: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_ATA_DBG: FAIL (%0d errors)", errors);
    end
  end

  task read_byte(input [15:0] addr, output [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr; io_rd = 1;
      #1 data = io_dout;
      @(posedge clk);
      @(negedge clk);
      io_rd = 0;
    end
  endtask

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_ATA_DBG: TIMEOUT");
  end

endmodule

`default_nettype wire
