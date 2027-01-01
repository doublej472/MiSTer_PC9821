
`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_INTEGRITY:
// The disk-read data path is byte-exact all the way from the host's 16-bit sector word to the guest's 0x640/0x641 PIO lanes: a known image is read back through the real pc9821_ata + pc9821_block_io pair with a host model that carries the full hps_io multi-block handshake (sd_blk_cnt+1 sectors in one ack session), so a long sequential run, an unaligned run, an odd-length/short run, a far random read and a re-read served out of the read-ahead window are each compared word-for-word against the image, the low lane is shown to be the even byte and the high lane the odd byte with the word pointer advancing only on 0x641, and the host is shown to have fetched every sector the guest consumed (none skipped, none served stale, no re-fetch loop) with the window re-read costing no host handshake at all.

module tb_pc9821_ata_integrity;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  reg        io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0]  io_din = 0;
  wire [7:0] io_dout;
  wire       irq;
  wire [7:0]  dbg_state;
  wire [31:0] dbg_cmd;

  reg         img_mounted = 0, img_readonly = 0;
  reg  [63:0] img_size = 0;
  wire        mounted, readonly;
  wire [31:0] capacity;
  wire [31:0] sd_lba;
  wire [5:0]  sd_blk_cnt;
  wire        sd_rd, sd_wr;
  reg         sd_ack = 0, sd_buff_wr = 0;
  reg  [12:0] sd_buff_addr = 0;
  reg  [15:0] sd_buff_dout = 0;
  wire [15:0] sd_buff_din;
  wire [31:0] dbg_hps_cycles;
  wire        busy;

  wire        ata_block_read, ata_block_write;
  wire [31:0] ata_block_lba;
  // pc9821_hdd_image sits between the drive and the share in pc9821_system and holds its out_lba from a request to
  // its done, as pc9821_block_share's a_req_lba requires; this register stands in for it.
  reg  [31:0] ata_lba_hold = 32'd0;
  always @(posedge clk) if (ata_block_read || ata_block_write) ata_lba_hold <= ata_block_lba;
  wire [31:0] share_a_lba = (ata_block_read || ata_block_write) ? ata_block_lba : ata_lba_hold;
  wire        ata_block_done, ata_block_error;
  wire        ata_buf_we;
  wire [7:0]  ata_buf_addr;
  wire [15:0] ata_buf_data;
  wire [7:0]  ata_buf_rd_addr;
  wire [15:0] ata_buf_rd_data;

  // ==== DUT ====
  `PC9821_ATA_ADDR_DECODE(ata_dec, io_addr)
  pc9821_ata ata (

      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr), .tf_sel(ata_dec_tf_sel), .tf_reg(ata_dec_tf_reg), .ctl_sel(ata_dec_ctl_sel), .ctl_addr(ata_dec_ctl_addr), .aux_sel(ata_dec_aux_sel), .aux_reg(ata_dec_aux_reg), .io_din(io_din),
      .io_dout(io_dout),
      .mounted(mounted), .readonly(readonly), .capacity(capacity),
      .block_read(ata_block_read), .block_write(ata_block_write),
      .block_lba(ata_block_lba),
      .block_done(ata_block_done), .block_error(ata_block_error),
      .block_buf_we(ata_buf_we), .block_buf_addr(ata_buf_addr),
      .block_buf_data(ata_buf_data),
      .block_rd_addr(ata_buf_rd_addr), .block_rd_data(ata_buf_rd_data),
      .irq(irq), .dbg_state(dbg_state), .dbg_cmd(dbg_cmd)
  );

  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_block_share block_io (
      .clk(clk), .rst_n(rst_n),
      .a_img_mounted(img_mounted), .a_img_readonly(img_readonly), .a_img_size(img_size),
      .a_mounted(mounted), .a_readonly(readonly), .a_capacity(capacity),
      .a_req_read(ata_block_read), .a_req_write(ata_block_write), .a_req_lba(share_a_lba),
      .a_req_window(1'b1), .a_req_done(ata_block_done), .a_req_error(ata_block_error),
      .a_buf_we(ata_buf_we), .a_buf_addr(ata_buf_addr), .a_buf_data(ata_buf_data),
      .a_buf_rd_addr(ata_buf_rd_addr), .a_buf_rd_data(ata_buf_rd_data), .a_sd_lba(sd_lba),
      .a_sd_blk_cnt(sd_blk_cnt), .a_sd_rd(sd_rd), .a_sd_wr(sd_wr),
      .a_sd_ack(sd_ack), .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr),
      .sd_buff_dout(sd_buff_dout), .a_sd_buff_din(sd_buff_din), .a_busy(busy),
      .dbg_hps_cycles(dbg_hps_cycles),
      .a_req_unit(1'b0),
      .d_img_mounted(1'b0), .d_img_readonly(1'b1), .d_img_size(64'd0),
      .d_sd_lba(), .d_sd_blk_cnt(), .d_sd_rd(), .d_sd_wr(), .d_sd_ack(1'b0), .d_sd_buff_din(),
      .b_img_mounted(1'b0), .b_img_readonly(1'b1), .b_img_size(64'd0),
      .b_req_read(1'b0), .b_req_write(1'b0), .b_req_lba(16'd0), .b_req_slot(1'b0),
      .b_req_done(), .b_req_error(), .b_busy(),
      .b_buf_we(), .b_buf_addr(), .b_buf_data(), .b_buf_rd_addr(), .b_buf_rd_data(16'd0),
      .b_sd_lba(), .b_sd_blk_cnt(), .b_sd_rd(), .b_sd_wr(), .b_sd_ack(1'b0), .b_sd_buff_din(),
      .c_img_mounted(1'b0), .c_img_readonly(1'b1), .c_img_size(64'd0),
      .c_sd_lba(), .c_sd_blk_cnt(), .c_sd_rd(), .c_sd_wr(), .c_sd_ack(1'b0), .c_sd_buff_din()
  );
  /* verilator lint_on PINCONNECTEMPTY */

  function [7:0] image_byte(input [31:0] lba, input [31:0] off);
    reg [31:0] t;
    begin
      t = (lba * 32'd101) + (off * 32'd37) + ((lba >> 8) * 32'd1293) + 32'h5B;
      image_byte = t[7:0];
    end
  endfunction

  function [15:0] image_word(input [31:0] lba, input [7:0] widx);
    begin
      image_word = {image_byte(lba, {24'd0, widx, 1'b1}),
                    image_byte(lba, {24'd0, widx, 1'b0})};
    end
  endfunction

  integer errors = 0, cases = 0;
  integer data_bad = 0;
  integer w, w2;
  reg [7:0] value, lo, hi;

  task automatic fail(input [8*72-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic check(input [8*40-1:0] name, input [31:0] got, input [31:0] want);
    begin
      cases = cases + 1;
      if (got !== want) begin
        $display("MISMATCH %0s: rtl=0x%08x image=0x%08x", name, got, want);
        errors = errors + 1;
      end
    end
  endtask

  // ==== STIMULUS ====
  task automatic write_byte(input [15:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr; io_din = data; io_wr = 1;
      @(posedge clk);
      @(negedge clk);
      io_wr = 0;
    end
  endtask

  task automatic read_byte(input [15:0] addr, output [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr; io_rd = 1;
      #1 data = io_dout;
      @(posedge clk);
      @(negedge clk);
      io_rd = 0;
    end
  endtask

  task automatic set_lba28(input [31:0] lba, input [7:0] count);
    begin
      write_byte(16'h0644, count);
      write_byte(16'h0646, lba[7:0]);
      write_byte(16'h0648, lba[15:8]);
      write_byte(16'h064A, lba[23:16]);
      write_byte(16'h064C, 8'hE0 | lba[27:24]);
    end
  endtask

  task automatic wait_drq;
    integer n;
    begin
      n = 0;
      read_byte(16'h074C, value);
      while (!value[3] && n < 200000) begin
        read_byte(16'h074C, value);
        n = n + 1;
      end
      if (!value[3]) fail("DRQ timeout");
    end
  endtask

  task automatic wait_idle;
    integer n;
    begin
      n = 0;
      while (dbg_state[4:2] !== 3'd0 && n < 400000) begin
        @(posedge clk);
        n = n + 1;
      end
      if (dbg_state[4:2] !== 3'd0) fail("transfer did not return to X_IDLE");
    end
  endtask

  task automatic settle;
    begin
      wait_idle;
      read_byte(16'h064E, value);
    end
  endtask

  task automatic check_sector(input [31:0] lba);
    integer wi;
    reg [7:0] l, h;
    begin
      for (wi = 0; wi < 256; wi = wi + 1) begin
        read_byte(16'h0640, l);
        read_byte(16'h0641, h);
        if ({h, l} !== image_word(lba, wi[7:0])) begin
          if (data_bad < 8)
            $display("DATA MISMATCH lba=%08x word=%0d even_off=%0d got=%04x image=%04x (lo=%02x hi=%02x)",
                     lba, wi, wi * 2, {h, l}, image_word(lba, wi[7:0]), l, h);
          data_bad = data_bad + 1;
        end
      end
    end
  endtask

  task automatic read_run(input [31:0] base, input integer count);
    integer s;
    begin
      set_lba28(base, count[7:0]);
      write_byte(16'h064E, 8'h20);
      for (s = 0; s < count; s = s + 1) begin
        wait_drq;
        check_sector(base + s);
        read_byte(16'h064E, value);
      end
      settle;
    end
  endtask

  integer host_wait = 0, host_addr = 0;
  integer host_lba = 0, host_blocks = 0;
  integer host_reads = 0, host_blocks_sum = 0;
  integer host_reads0 = 0, host_blocks0 = 0;
  localparam integer SD_LAT = 3;
  localparam [1:0] HS_IDLE = 2'd0, HS_LAT = 2'd1, HS_STREAM = 2'd2, HS_DROP = 2'd3;
  reg [1:0] host_state = HS_IDLE;

  always @(negedge clk) begin
    sd_buff_wr = 0;
    case (host_state)
      HS_IDLE: begin
        sd_ack = 0;
        if (sd_rd) begin
          host_lba      = sd_lba;
          host_blocks   = sd_blk_cnt + 1;
          host_reads    = host_reads + 1;
          host_blocks_sum = host_blocks_sum + host_blocks;
          host_wait     = SD_LAT;
          host_addr     = 0;
          host_state    = HS_LAT;
        end
      end
      HS_LAT: begin
        if (host_wait > 0) host_wait = host_wait - 1;
        else begin
          sd_ack     = 1;
          host_addr  = 0;
          host_state = HS_STREAM;
        end
      end
      HS_STREAM: begin
        sd_buff_wr   = 1;
        sd_buff_addr = host_addr[12:0];
        sd_buff_dout = image_word(host_lba + (host_addr >> 8), host_addr[7:0]);
        if (host_addr == host_blocks * 256 - 1) host_state = HS_DROP;
        else host_addr = host_addr + 1;
      end
      default: begin
        sd_ack     = 0;
        host_state = HS_IDLE;
      end
    endcase
  end

  task automatic mount(input [63:0] bytes, input ro);
    begin
      @(negedge clk);
      img_size = bytes; img_readonly = ro; img_mounted = 1;
      @(posedge clk);
      @(negedge clk);
      img_mounted = 0;
      repeat (4) @(posedge clk);
    end
  endtask

  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    mount(64'd200000 * 64'd512, 1'b0);
    repeat (80) @(negedge clk);
    write_byte(16'h0432, 8'h00);

    // 0x641 advances the word pointer, 0x640 does not: NP2kai ideio_r16 (cbus/ideio.c), QEMU ide_data_readw.
    data_bad = 0;
    set_lba28(32'h00000101, 8'h01);
    write_byte(16'h064E, 8'h20);
    wait_drq;
    read_byte(16'h0640, lo);
    check("lane_0x640_is_even_byte", lo, image_byte(32'h00000101, 32'd0));
    read_byte(16'h0640, hi);
    check("lane_0x640_query_no_advance", hi, lo);
    read_byte(16'h0641, hi);
    check("lane_0x641_is_odd_byte", hi, image_byte(32'h00000101, 32'd1));
    read_byte(16'h0640, lo);
    check("lane_0x641_advanced_to_word1", lo, image_byte(32'h00000101, 32'd2));
    for (w = 0; w < 255; w = w + 1) begin
      read_byte(16'h0641, hi);
      if ({hi, lo} !== image_word(32'h00000101, (w + 1) & 255)) begin
        if (data_bad < 8) $display("DATA MISMATCH lane drain word=%0d", w + 1);
        data_bad = data_bad + 1;
      end
      read_byte(16'h0640, lo);
    end
    check("lane_drain_byte_exact", data_bad, 0);
    settle;

    set_lba28(32'h00000102, 8'h01);
    write_byte(16'h064E, 8'h20);
    wait_drq;
    read_byte(16'h0641, hi);
    check("high_first_returns_odd_byte", hi, image_byte(32'h00000102, 32'd1));
    read_byte(16'h0640, lo);
    check("high_first_advanced_whole_word", lo, image_byte(32'h00000102, 32'd2));
    read_byte(16'h0641, hi);
    read_byte(16'h0640, lo);
    for (w2 = 0; w2 < 254; w2 = w2 + 1) begin
      read_byte(16'h0641, hi);
      read_byte(16'h0640, lo);
    end
    settle;

    data_bad = 0;
    host_reads0 = host_reads; host_blocks0 = host_blocks_sum;
    read_run(32'h00000247, 40);
    check("unaligned_run_byte_exact", data_bad, 0);
    if ((host_blocks_sum - host_blocks0) < 40)
      fail("the host fetched fewer sectors than the guest consumed: a sector was skipped or served from a stale window");
    if ((host_blocks_sum - host_blocks0) > 48)
      fail("the host fetched far more sectors than the guest consumed: a duplicate/re-fetch loop");
    if ((host_reads - host_reads0) > 20)
      fail("40-sector run cost more than 20 host handshakes: the multi-block burst never engaged");
    $display("NOTE integrity: 40-sector unaligned run host handshakes=%0d",
             host_reads - host_reads0);

    data_bad = 0;
    host_reads0 = host_reads; host_blocks0 = host_blocks_sum;
    read_run(32'h00000247 + 39, 1);
    check("window_reread_byte_exact", data_bad, 0);
    check("window_reread_no_host_fetch", host_reads - host_reads0, 0);
    check("window_reread_no_sector_fetched", host_blocks_sum - host_blocks0, 0);

    data_bad = 0;
    read_run(32'h00001001, 5);
    read_run(32'h00001006, 2);
    read_run(32'h00001008, 1);
    read_run(32'h00001009, 3);
    check("odd_length_runs_byte_exact", data_bad, 0);

    data_bad = 0;
    read_run(32'h00005000, 1);
    read_run(32'h0000100A, 1);
    check("far_then_return_byte_exact", data_bad, 0);

    data_bad = 0;
    read_run(32'h00000000, 1);
    read_run(32'h0000FFFF, 1);
    check("sector_index_mapping_byte_exact", data_bad, 0);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("NOTE ata_integrity: %0d cases, %0d data mismatches, %0d host handshakes total",
               cases, data_bad, host_reads);
      $display("TB_PC9821_ATA_INTEGRITY: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_INTEGRITY: FAIL (%0d errors)", errors);
  end

  initial begin
    #120_000_000;
    $fatal(1, "TB_PC9821_ATA_INTEGRITY: TIMEOUT");
  end

endmodule
