
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_REGS:
// Every ATA task-file register read back through its own port (0x0640..0x064E and the alternate status 0x074C), so a swapped pair or a lane permutation inside the ATA module is caught. The historical 16-bit data-read shift lived in pc9821_iobus.sv, which this bench does not build: that seam is guarded only by the integrated user-disk bench.

module tb_pc9821_ata_regs;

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
  pc9821_ata dut (

      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr), .io_addr(io_addr), .io_din(io_din),
      .io_dout(io_dout),
      .mounted(mounted), .readonly(readonly), .capacity(capacity),
      .block_read(block_read), .block_write(block_write), .block_lba(block_lba),
      .block_done(block_done), .block_error(block_error),
      .block_buf_we(block_buf_we), .block_buf_addr(block_buf_addr),
      .block_buf_data(block_buf_data),
      .block_rd_addr(block_rd_addr), .block_rd_data(block_rd_data),
      .irq(irq), .dbg_state(dbg_state), .dbg_cmd(dbg_cmd));

  integer errors = 0;
  reg [7:0] dstat, dlo, dlo2, dhi;
  // ==== STIMULUS ====

  task write_byte(input [15:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr; io_din = data; io_wr = 1;
      @(posedge clk);
      @(negedge clk);
      io_wr = 0;
    end
  endtask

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

  task expect_port(input [15:0] addr, input [7:0] expected,
                   input [8*48-1:0] what);
    reg [7:0] got;
    begin
      read_byte(addr, got);
      if (got !== expected) begin
        $display("FAIL: %0s port %04x expected %02x got %02x @ %0t",
                 what, addr, expected, got, $time);
        errors = errors + 1;
      end
    end
  endtask

  task expect_writeback(input [15:0] addr, input [7:0] value,
                        input [8*48-1:0] what);
    begin
      write_byte(addr, value);
      expect_port(addr, value, what);
    end
  endtask
  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    repeat (4) @(posedge clk);

    write_byte(16'h0432, 8'h00);

    expect_port(16'h074C, 8'h50, "0x74C alternate status");
    expect_port(16'h064E, 8'h50, "0x64E status");

    expect_port(16'h0642, 8'h01, "0x642 error (ATA-1 device-0 diagnostic signature)");
    expect_port(16'h0644, 8'h01, "0x644 sector count");
    expect_port(16'h064C, 8'hA0, "0x64C drive/head (power-on)");

    expect_port(16'h0646, 8'h01, "0x646 sector number");
    expect_port(16'h0648, 8'h00, "0x648 cylinder low");
    expect_port(16'h064A, 8'h00, "0x64A cylinder high");

    // DRQ clear: 0x0640 reads 0 (NP2kai ideio_r16, qemu ide_data_readw); 0x0641 reads FF (docs/probes/IDE.TXT:21 `0641=FF`, the capture outranks them).
    expect_port(16'h0640, 8'h00, "0x640 data, DRQ clear");
    expect_port(16'h0641, 8'hFF, "0x641 data high, DRQ clear (Xe10 capture)");

    expect_writeback(16'h0644, 8'h07, "0x644 sector count writeback");
    expect_writeback(16'h0646, 8'h02, "0x646 sector number writeback");
    expect_writeback(16'h0648, 8'h34, "0x648 cylinder low writeback");
    expect_writeback(16'h064A, 8'h12, "0x64A cylinder high writeback");
    expect_writeback(16'h064C, 8'hA5, "0x64C drive/head writeback");
    // With the absent device 1 selected 0x064C reads 0x0E: docs/probes/XAUTO-XE10-IDEK.TXT UNIT1 `regs=0E0E0E0E0E0E00`.
    write_byte(16'h064C, 8'hB0);
    expect_port(16'h064C, 8'h0E, "0x64C drive/head with absent device 1 selected");

    // Absent device 1 reads status 0x00: ATA-3 r6 s.9.5.1; Linux/98 pc98_ide.c relies on it.
    expect_port(16'h074C, 8'h00, "0x74C alternate status with absent device 1 selected");
    expect_writeback(16'h064C, 8'hA0, "0x64C drive/head writeback (device 0)");
    expect_port(16'h074C, 8'h50, "0x74C alternate status after re-selecting device 0");

    write_byte(16'h064C, 8'hA0);
    write_byte(16'h064E, 8'hEC);
    repeat (60) @(posedge clk);
    read_byte(16'h064E, dstat);
    if ((dstat & 8'h08) === 8'h00) begin
      $display("FAIL: 0x64E shows no DRQ after IDENTIFY (status %02x)", dstat);
      errors = errors + 1;
    end
    read_byte(16'h0640, dlo);
    read_byte(16'h0640, dlo2);
    if (dlo !== dlo2) begin
      $display("FAIL: 0x640 advanced the word pointer (%02x then %02x)", dlo, dlo2);
      errors = errors + 1;
    end
    read_byte(16'h0641, dhi);
    if ({dhi, dlo} !== 16'h044A) begin
      $display("FAIL: IDENTIFY word 0 read through the ports = %04x, want 044A", {dhi, dlo});
      errors = errors + 1;
    end
    read_byte(16'h0640, dlo2);
    read_byte(16'h0641, dhi);
    if ({dhi, dlo2} === 16'h044A) begin
      $display("FAIL: reading 0x640/0x641 twice returned the same word (pointer did not advance)");
      errors = errors + 1;
    end
  // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_ATA_REGS: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_ATA_REGS: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_ATA_REGS: TIMEOUT");
  end

endmodule
