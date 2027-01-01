
`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_READAHEAD:
// Sector read-ahead across a modelled HPS round trip: with a block adapter that takes a realistic fetch latency before its 256-word stream, a multi-sector READ SECTORS overlaps sector N+1's fetch with sector N's PIO drain, so the per-sector cost is the longer of the two terms rather than their sum -- the fetch's 4856 cycles (5.3 MB/s, the measured 4600-cycle round trip plus the 256-word stream) against a 2304-cycle drain (256 words x 9 clk_sys, the data-port word cost tb_pc9821_ata_iowait measures through the real pc9821_iobus), where a serialized FSM pays 7160 (3.6 MB/s); the run must land under 16 x (4856 + 512), between the two regimes -- while raising exactly one IRQ per sector, issuing exactly one fetch per sector, keeping a fetch in flight for at least half of the 15 inner drains' cycles (so a fetch issued after the drain fails), and presenting each sector's data with DRQ.

module tb_pc9821_ata_readahead;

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

  localparam WORD_CYCLES = 9;
  localparam PIO_GAP     = WORD_CYCLES - 4;
  localparam DRAIN_SECTOR = 256 * (4 + PIO_GAP);
  localparam HPS_LAT   = 4600;
  localparam HPS_FETCH = HPS_LAT + 256;
  localparam SECTORS   = 16;
  localparam LBA_BASE  = 32'h1000;
  localparam SERIAL_BOUND = SECTORS * (HPS_FETCH + 512);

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
  integer n, s, w;
  reg [7:0] value;
  reg [15:0] word_value;
  reg [7:0] status;
  integer irq_count = 0;
  reg irq_prev = 0;
  integer cycles = 0;
  integer t_start = 0, t_end = 0;
  always @(posedge clk) cycles = cycles + 1;

  task fail(input [8*128-1:0] message);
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

  task read_pio_word(output [15:0] data);
    reg [7:0] lo, hi;
    begin
      read_byte(16'h0640, lo);
      read_byte(16'h0641, hi);
      data = {hi, lo};
      repeat (PIO_GAP) @(posedge clk);
    end
  endtask

  task wait_drq;
    begin
      n = 0;
      while (!dbg_state[0] && n < 200000) begin
        @(posedge clk);
        n = n + 1;
      end
      if (!dbg_state[0]) fail("ATA DRQ timeout");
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

  // ==== STIMULUS ====
  reg        ad_active = 0;
  reg [31:0] ad_lba = 0;
  integer    ad_wait = 0;
  integer    ad_index = 0;
  integer    ad_reqs = 0;
  integer    overlap_cycles = 0;

  always @(negedge clk) begin
    block_done   = 0;
    block_buf_we = 0;
    if (!ad_active) begin
      if (block_read) begin
        ad_active = 1;
        ad_lba    = block_lba;
        ad_wait   = HPS_LAT;
        ad_index  = 0;
        ad_reqs   = ad_reqs + 1;
      end
    end else if (ad_wait != 0) begin
      ad_wait = ad_wait - 1;
    end else begin
      block_buf_we   = 1;
      block_buf_addr = ad_index[7:0];
      block_buf_data = sector_word_for(ad_lba, ad_index[7:0]);
      if (ad_index == 255) begin
        ad_active = 0;
        block_done = 1;
      end else ad_index = ad_index + 1;
    end
  end

  always @(posedge clk)
    if (ad_active && dbg_state[0]) overlap_cycles = overlap_cycles + 1;

  always @(posedge clk) begin
    irq_prev <= irq;
    if (irq && !irq_prev) irq_count = irq_count + 1;
  end

  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;

    repeat (80) @(negedge clk);
    write_byte(16'h0432, 8'h00);

    write_byte(16'h0644, SECTORS[7:0]);
    write_byte(16'h0646, LBA_BASE[7:0]);
    write_byte(16'h0648, LBA_BASE[15:8]);
    write_byte(16'h064A, LBA_BASE[23:16]);
    write_byte(16'h064C, 8'hE0);
    t_start = cycles;
    write_byte(16'h064E, 8'h20);

    // A READ SECTORS waiting for its sector reads 0xD0: docs/probes/XAUTO2-XE10-IDEKI.TXT RD_0M.
    read_byte(16'h074C, status);
    if (status !== 8'hD0) fail("READ did not enter BSY");

    for (s = 0; s < SECTORS; s = s + 1) begin
      wait_drq();
      read_byte(16'h064E, status);
      if (!status[3]) fail("status read at the sector boundary dropped DRQ");
      for (w = 0; w < 256; w = w + 1) begin
        read_pio_word(word_value);
        if (word_value !== sector_word_for(LBA_BASE + s, w[7:0]))
          fail("sector data mismatch under read-ahead");
      end
    end
    t_end = cycles;

    read_byte(16'h074C, status);
    if (status !== 8'h50) fail("multi-sector READ did not finish READY|DSC");
    if (dbg_state[4:2] !== 3'd0) fail("multi-sector READ did not return to X_IDLE");
    if (ad_reqs != SECTORS)
      fail("one block request per sector expected (a lost or extra fetch)");
    if (irq_count != SECTORS)
      fail("exactly one IRQ per sector expected (per fetch is the defect)");
    if (overlap_cycles < ((SECTORS - 1) * DRAIN_SECTOR) / 2)
      fail("the HPS fetch barely overlapped the PIO drain (the read-ahead did nothing)");

    begin
      integer elapsed, mbps_x100;
      elapsed  = t_end - t_start;
      mbps_x100 = (SECTORS * 512 * 50 * 100) / elapsed;
      $display("READAHEAD sectors=%0d cycles=%0d per_sector=%0.1f MB/s=%0.2f",
               SECTORS, elapsed, elapsed * 1.0 / SECTORS, mbps_x100 / 100.0);
      $display("READAHEAD overlap=%0d serialized_bound=%0d HPS_FETCH=%0d",
               overlap_cycles, SERIAL_BOUND, HPS_FETCH);
      if (elapsed > SERIAL_BOUND)
        fail("throughput is in the serialized regime: the read-ahead did not hide the HPS fetch");
      if (mbps_x100 < 500)
        fail("throughput below 5.0 MB/s: the drain and the HPS fetch are both on the critical path");
    end

    // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_ATA_READAHEAD: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_READAHEAD: FAIL (%0d errors)", errors);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_ATA_READAHEAD: TIMEOUT");
  end

endmodule
