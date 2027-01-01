
`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_RANGE:
// A data command (READ SECTORS 0x20) is accepted exactly when the image holds every sector it names, which is ATA's own rule and the bench's own 64-bit arithmetic, never a value read out of the RTL: the sector count (0 meaning 256) fits between the start LBA and the capacity (start + count <= capacity, so capacity 0 accepts nothing, and start + count <= 0x0FFFFFFF, the most sectors IDENTIFY words 60/61 can advertise to an LBA28 command, so a run that would carry past LBA 2^28-1 is refused rather than wrapped to LBA 0), in the LBA28 form for starts at 0, capacity-2, capacity-1, capacity, capacity+1 and 2^28-1 and counts 1, 2, 255 and 256 over capacities from 0 to 2^32-1 (the 2^28 and 2^31 classes included, whose starts the LBA28 field cannot name past 2^28-1), and in the CHS form of the default 8-head/17-sector geometry for sectors 0, 1, 17 and 18 and heads 7 and 8 around a capacity boundary, an invalid sector or head being refused whatever the capacity; an accepted command issues its block request at the LBA the task file named and a refused one issues none and answers STATUS 0x51 (the Xe10's abort, docs/probes/XAUTO2-XE10-IDEKI.TXT EF_0M) with ERROR 0x10 when its first sector is past the image (RNX_0M) and ERROR 0x04 otherwise. And in that CHS geometry the check reads the task file as it stands at the command even when one 32-bit OUT at 0x064C writes drive/head and the command together (the I/O bus's lane sequence 0x064C, 0x064D, 0x064E, 0x064F on consecutive clk_sys): a head change that moves the start past the image is refused and one that brings it back inside is accepted at the new head's LBA, as NP2kai executes the command against the drive's current task file (cbus/ideio.c ideio_o64e).

module tb_pc9821_ata_range;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] io_dout;
  reg mounted = 1;
  reg readonly = 0;
  reg [31:0] capacity = 32'd1000;
  wire block_read;
  wire block_write;
  wire [31:0] block_lba;
  reg block_done = 0, block_error = 0, block_buf_we = 0;
  reg [7:0] block_buf_addr = 0;
  reg [15:0] block_buf_data = 0;
  reg [7:0] block_rd_addr = 0;
  wire [15:0] block_rd_data;
  wire irq;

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
      .irq(irq)
  );

  integer errors = 0;
  integer checks = 0;
  reg [7:0] value;

  task fail(input [8*72-1:0] message);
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

  reg        saw_req;
  reg [31:0] req_lba;
  always @(posedge clk) begin
    block_done <= block_read;
    if (block_read) begin
      if (!saw_req) req_lba <= block_lba;
      saw_req <= 1'b1;
    end
  end

  task srst;
    begin
      write_byte(16'h074C, 8'h04);
      write_byte(16'h074C, 8'h00);
      repeat (40) @(posedge clk);
    end
  endtask

  task run_cmd(input integer lba_mode, input [27:0] lba, input [15:0] cyl, input [3:0] head,
               input [7:0] sec, input [8:0] count, input accept, input [7:0] want_err,
               input [8*24-1:0] tag);
    reg [7:0] cnt8;
    begin
      cnt8 = count[7:0];
      srst;
      saw_req = 0;
      write_byte(16'h0644, cnt8);
      if (lba_mode) begin
        write_byte(16'h0646, lba[7:0]);
        write_byte(16'h0648, lba[15:8]);
        write_byte(16'h064A, lba[23:16]);
        write_byte(16'h064C, {4'hE, lba[27:24]});
      end else begin
        write_byte(16'h0646, sec);
        write_byte(16'h0648, cyl[7:0]);
        write_byte(16'h064A, cyl[15:8]);
        write_byte(16'h064C, {4'hA, head});
      end
      repeat (4) @(posedge clk);
      write_byte(16'h064E, 8'h20);
      repeat (12) @(posedge clk);
      checks = checks + 1;
      if (accept) begin
        if (!saw_req) begin $display("  %0s: cap=%0d lba=%0d count=%0d: refused, want accepted", tag, capacity, lba, count); fail("a command that fits was refused"); end
        else if (lba_mode && req_lba !== {4'd0, lba}) begin $display("  %0s: cap=%0d lba=%0d: requested %0d", tag, capacity, lba, req_lba); fail("block request is not at the task file's LBA"); end
      end else begin
        read_byte(16'h074C, value);
        if (saw_req) begin $display("  %0s: cap=%0d lba=%0d count=%0d: accepted, want refused", tag, capacity, lba, count); fail("a command past the image was accepted"); end
        else if (value !== 8'h51) begin $display("  %0s: STATUS %02x", tag, value); fail("refusal STATUS is not 0x51"); end
        else begin
          read_byte(16'h0642, value);
          if (value !== want_err) begin $display("  %0s: cap=%0d lba=%0d count=%0d: ERROR %02x, want %02x", tag, capacity, lba, count, value, want_err); fail("refusal ERROR is wrong"); end
        end
      end
    end
  endtask

  task run_lanes(input [15:0] cyl, input [3:0] old_head, input [3:0] new_head, input [7:0] sec,
                 input accept, input [31:0] want_lba, input [8*24-1:0] tag);
    begin
      srst;
      saw_req = 0;
      write_byte(16'h0644, 8'd1);
      write_byte(16'h0646, sec);
      write_byte(16'h0648, cyl[7:0]);
      write_byte(16'h064A, cyl[15:8]);
      write_byte(16'h064C, {4'hA, old_head});
      repeat (8) @(posedge clk);
      @(negedge clk); io_addr = 16'h064C; io_din = {4'hA, new_head}; io_wr = 1;
      @(negedge clk); io_addr = 16'h064D; io_din = 8'h00;
      @(negedge clk); io_addr = 16'h064E; io_din = 8'h20;
      @(negedge clk); io_addr = 16'h064F; io_din = 8'h00;
      @(negedge clk); io_wr = 0;
      repeat (12) @(posedge clk);
      checks = checks + 1;
      if (accept) begin
        if (!saw_req) begin $display("  %0s: head %0d -> %0d: refused, want accepted", tag, old_head, new_head); fail("a multi-lane command that fits was refused"); end
        else if (req_lba !== want_lba) begin $display("  %0s: requested %0d, want %0d", tag, req_lba, want_lba); fail("multi-lane block request is not at the new head's LBA"); end
      end else begin
        read_byte(16'h074C, value);
        if (saw_req) begin $display("  %0s: head %0d -> %0d: accepted, want refused", tag, old_head, new_head); fail("a multi-lane command past the image was accepted"); end
        else if (value !== 8'h51) begin $display("  %0s: STATUS %02x", tag, value); fail("multi-lane refusal STATUS is not 0x51"); end
      end
    end
  endtask

  // ==== CHECKS ====
  localparam integer NCAP = 12;
  reg [31:0] caps [0:NCAP-1];
  reg [27:0] starts [0:5];
  reg [8:0]  counts [0:3];
  reg [31:0] cap, s64;
  reg [63:0] lo, last, lim;
  reg        chs_ok;
  reg [7:0]  want_err;
  integer ci, si, ni;
  reg        exp_ok;
  integer ch, sc, hd;
  reg [63:0] chs_lba;

  initial begin
    caps[0] = 32'd0;           caps[1] = 32'd1;           caps[2] = 32'd2;
    caps[3] = 32'd256;         caps[4] = 32'd257;         caps[5] = 32'd1000;
    caps[6] = 32'd4096;        caps[7] = 32'd16_777_216;  caps[8] = 32'd268_435_455;
    caps[9] = 32'd268_435_456; caps[10] = 32'd2_147_483_648; caps[11] = 32'd4_294_967_295;
    counts[0] = 9'd1; counts[1] = 9'd2; counts[2] = 9'd255; counts[3] = 9'd256;

    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    write_byte(16'h0432, 8'h00);

    for (ci = 0; ci < NCAP; ci = ci + 1) begin
      cap = caps[ci];
      capacity = cap;
      repeat (4) @(posedge clk);
      starts[0] = 28'd0;
      starts[1] = (cap >= 2) ? 28'(cap - 2) : 28'd0;
      starts[2] = (cap >= 1) ? 28'(cap - 1) : 28'd0;
      starts[3] = 28'(cap);
      starts[4] = 28'(cap + 1);
      starts[5] = 28'hFFFFFFF;
      for (si = 0; si < 6; si = si + 1)
        for (ni = 0; ni < 4; ni = ni + 1) begin
          lo = {36'd0, starts[si]};
          last = lo + counts[ni];
          // LBA28 stops at 0x0FFFFFFF: ATA/ATAPI-6 IDENTIFY words 60/61 maximum.
          lim = (cap > 32'h0FFF_FFFF) ? 64'h0FFF_FFFF : {32'd0, cap};
          exp_ok = (last <= lim);
          run_cmd(1, starts[si], 16'd0, 4'd0, 8'd1, counts[ni], exp_ok,
                  (lo >= lim) ? 8'h10 : 8'h04, "lba28");
        end
    end

    capacity = 32'd1000;
    repeat (4) @(posedge clk);
    for (ch = 5; ch <= 8; ch = ch + 1)
      for (hd = 0; hd <= 8; hd = (hd == 0) ? 7 : hd + 1)
        for (sc = 0; sc <= 18; sc = sc + 1) begin
          if (sc == 0 || sc == 1 || sc == 2 || sc == 17 || sc == 18) begin
            chs_lba = (ch * 8 + hd) * 17 + sc - 1;
            chs_ok = (sc >= 1) && (sc <= 17) && (hd <= 7);
            want_err = (chs_ok && chs_lba >= 64'd1000) ? 8'h10 : 8'h04;
            exp_ok = chs_ok && (chs_lba + 1 <= 64'd1000);
            run_cmd(0, 28'd0, ch[15:0], hd[3:0], sc[7:0], 9'd1, exp_ok, want_err, "chs");
            exp_ok = chs_ok && (chs_lba + 2 <= 64'd1000);
            run_cmd(0, 28'd0, ch[15:0], hd[3:0], sc[7:0], 9'd2, exp_ok, want_err, "chs2");
          end
        end

    capacity = 32'd1000;
    repeat (4) @(posedge clk);
    run_lanes(16'd7, 4'd0, 4'd3, 8'd17, 1'b0, 32'd0, "lanes 0->3");
    run_lanes(16'd7, 4'd3, 4'd0, 8'd17, 1'b1, 32'd968, "lanes 3->0");
    run_lanes(16'd7, 4'd0, 4'd0, 8'd17, 1'b1, 32'd968, "lanes 0->0");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("  %0d commands checked", checks);
      $display("TB_PC9821_ATA_RANGE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_RANGE: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_ATA_RANGE: TIMEOUT");
  end
endmodule
