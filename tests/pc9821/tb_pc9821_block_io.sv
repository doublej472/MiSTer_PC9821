
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_BLOCK_IO:
// The MiSTer image metadata and SD-block handshake: an unmounted request fails immediately, metadata is latched, the request reaches hps_io, the buffer streams through, sd_rd clears on acknowledge, completion pulses with status, and a short block is rejected; words hps_io streams for ANOTHER slot's transfer while this request waits for its own acknowledge are ignored. And a remount empties the read-ahead window: after a third sequential read bursts 8 sectors into it, a window sector is replayed with no handshake and carries the image's words, and after the slot is remounted the same LBA goes back to hps_io and returns the new image's words. A write drops the window too: with LBA 12..19 in it, a write of LBA 16 sends the next read of LBA 16 back to hps_io, which returns the written sector, never the window's stale copy.

module tb_pc9821_block_io;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg img_mounted = 0, img_readonly = 0;
  reg win_flush_en = 1;
  reg [63:0] img_size = 0;
  wire mounted, readonly;
  wire [31:0] capacity;
  reg req_read = 0;
  reg req_write = 0;
  reg [31:0] req_lba = 0;
  wire req_done, req_error, buf_we, busy;
  wire [7:0] buf_addr;
  wire [15:0] buf_data;
  wire [7:0] buf_rd_addr;
  reg [15:0] buf_rd_data = 0;
  wire [31:0] sd_lba;
  wire [5:0] sd_blk_cnt;
  wire sd_rd, sd_wr;
  wire [15:0] sd_buff_din;
  reg sd_ack = 0, sd_buff_wr = 0;
  reg [12:0] sd_buff_addr = 0;
  reg [15:0] sd_buff_dout = 0;
  wire [31:0] dbg_hps_cycles;
  integer errors = 0;
  integer hps_cycles_start = 0;
  integer word_index;
  integer foreign_we = 0;

  // ==== DUT ====
  pc9821_block_io dut (
      .clk(clk),
      .rst_n(rst_n),
      .img_mounted(img_mounted),
      .img_readonly(img_readonly),
      .img_size(img_size),
      .mounted(mounted),
      .readonly(readonly),
      .capacity(capacity),
      .req_read(req_read),
      .req_write(req_write),
      .req_lba(req_lba),
      .req_window(1'b1),
      .win_flush(win_flush_en && img_mounted),
      .req_done(req_done),
      .req_error(req_error),
      .buf_we(buf_we),
      .buf_addr(buf_addr),
      .buf_data(buf_data),
      .buf_rd_addr(buf_rd_addr),
      .buf_rd_data(buf_rd_data),
      .sd_lba(sd_lba),
      .sd_blk_cnt(sd_blk_cnt),
      .sd_rd(sd_rd),
      .sd_wr(sd_wr),
      .sd_ack(sd_ack),
      .sd_buff_wr(sd_buff_wr),
      .sd_buff_addr(sd_buff_addr),
      .sd_buff_dout(sd_buff_dout),
      .dbg_hps_cycles(dbg_hps_cycles),
      .sd_buff_din(sd_buff_din),
      .busy(busy)
  );
  // ==== STIMULUS ====

  integer done_count = 0, done_err_count = 0;
  reg [15:0] cap [0:255];
  always @(posedge clk) begin
    if (req_done) begin
      done_count <= done_count + 1;
      if (req_error) done_err_count <= done_err_count + 1;
    end
    if (buf_we) cap[buf_addr] <= buf_data;
  end
  function automatic [15:0] hword(input [3:0] img, input [31:0] lba, input integer w);
    hword = {img, lba[3:0], 8'(w)};
  endfunction
  task automatic host_serve(input [3:0] img);
    integer b, w, nb;
    reg [31:0] base;
    begin
      nb = sd_blk_cnt + 1;
      base = sd_lba;
      @(negedge clk);
      sd_ack = 1;
      for (b = 0; b < nb; b = b + 1)
        for (w = 0; w < 256; w = w + 1) begin
          sd_buff_wr = 1;
          sd_buff_addr = 13'(b * 256 + w);
          sd_buff_dout = hword(img, base + b, w);
          @(posedge clk);
          @(negedge clk);
        end
      sd_buff_wr = 0;
      sd_ack = 0;
      repeat (4) @(negedge clk);
    end
  endtask

  task fail(input [8*80-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task pulse_request(input [31:0] lba);
    begin
      @(negedge clk);
      req_lba  = lba;
      req_read = 1;
      @(posedge clk);
      @(negedge clk);
      req_read = 0;
    end
  endtask

  task pulse_mount(input [63:0] size, input ro);
    begin
      @(negedge clk);
      img_size = size;
      img_readonly = ro;
      img_mounted = 1;
      @(posedge clk);
      @(negedge clk);
      img_mounted = 0;
    end
  endtask

  task pulse_write_request(input [31:0] lba);
    begin
      @(negedge clk);
      req_lba   = lba;
      req_write = 1;
      @(posedge clk);
      @(negedge clk);
      req_write = 0;
    end
  endtask
  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;

    pulse_request(0);
    if (!req_done || !req_error || sd_rd) fail("unmounted request did not fail immediately");

    pulse_mount(64'd2048, 1'b1);
    if (!mounted || !readonly || capacity !== 32'd4) fail("image metadata was not latched");

    pulse_request(2);
    if (!sd_rd || !busy || sd_lba !== 32'd2) fail("block request was not presented to hps_io");

    @(negedge clk);
    sd_ack = 1;
    for (word_index = 0; word_index < 256; word_index = word_index + 1) begin
      sd_buff_wr = 1;
      sd_buff_addr = word_index;
      sd_buff_dout = 16'hA500 | word_index[7:0];
      @(posedge clk);
      #1;
      // Every word, not a sample: a stream that shifts by one would still hit a
      // single probe index.
      if (!buf_we || buf_addr !== word_index[7:0] ||
          buf_data !== (16'hA500 | word_index[7:0]))
        fail("SD buffer stream passthrough (word mismatch)");
      @(negedge clk);
    end
    sd_buff_wr = 0;
    if (sd_rd) fail("sd_rd remained asserted after acknowledge");
    sd_ack = 0;
    @(posedge clk);
    @(posedge clk);
    #1;
    if (!req_done || req_error || busy) fail("block completion pulse/status");
    if (dbg_hps_cycles < 256) begin
      $display("FAIL the HPS round-trip counter reads %0d cycles, under the 256-word stream",
               dbg_hps_cycles);
      errors = errors + 1;
    end
    if (dbg_hps_cycles > 300) begin
      $display("FAIL the HPS round-trip counter reads %0d cycles, past the whole modelled transfer",
               dbg_hps_cycles);
      errors = errors + 1;
    end

    pulse_request(1);
    @(negedge clk);
    sd_ack = 1;
    sd_buff_wr = 1;
    sd_buff_addr = 0;
    sd_buff_dout = 16'h1234;
    @(posedge clk);
    @(negedge clk);
    sd_buff_wr = 0;
    sd_ack = 0;
    @(posedge clk);
    @(posedge clk);
    #1;
    if (!req_done || !req_error || busy) fail("short block was not rejected");

    pulse_request(4);
    if (!req_done || !req_error || busy || sd_rd) fail("out-of-range request did not fail");

    pulse_request(1);
    @(negedge clk);
    sd_ack = 1;
    for (word_index = 0; word_index < 255; word_index = word_index + 1) begin
      sd_buff_wr = 1;
      sd_buff_addr = word_index[7:0];
      sd_buff_dout = 16'hA500 | word_index[7:0];
      @(posedge clk);
      @(negedge clk);
    end
    sd_buff_addr = 13'h100;
    @(posedge clk);
    @(negedge clk);
    sd_buff_addr = 8'd255;
    @(posedge clk);
    @(negedge clk);
    sd_buff_wr = 0;
    sd_ack = 0;
    @(posedge clk);
    @(posedge clk);
    #1;
    if (!req_done || !req_error || busy)
      fail("out-of-window buffer word did not fail the transfer");

    pulse_request(1);
    if (!busy) fail("second valid request did not start");
    pulse_mount(0, 1'b1);
    if (mounted || busy || !req_done || !req_error || sd_rd)
      fail("in-flight unmount did not abort");

    pulse_mount(64'd512 * 100, 1'b1);
    pulse_request(32'd3);
    if (!sd_rd || !busy) fail("foreign-stream case: request not presented");
    foreign_we = 0;
    for (word_index = 0; word_index < 1024; word_index = word_index + 1) begin
      @(negedge clk);
      sd_buff_wr = 1;
      sd_buff_addr = word_index[12:0];
      sd_buff_dout = 16'hCD00 | word_index[7:0];
      #1;
      if (buf_we) foreign_we = foreign_we + 1;
      if (req_done) fail("a foreign slot's stream completed this request");
    end
    @(negedge clk);
    sd_buff_wr = 0;
    if (foreign_we != 0) begin
      $display("FAIL %0d words of another slot's stream were written into this drive's buffer",
               foreign_we);
      errors = errors + 1;
    end
    if (!sd_rd) fail("foreign-stream case: sd_rd dropped without this slot's acknowledge");
    @(negedge clk);
    sd_ack = 1;
    for (word_index = 0; word_index < 256; word_index = word_index + 1) begin
      sd_buff_wr = 1;
      sd_buff_addr = word_index;
      sd_buff_dout = 16'h5A00 | word_index[7:0];
      @(posedge clk);
      #1;
      if (!buf_we || buf_addr !== word_index[7:0] ||
          buf_data !== (16'h5A00 | word_index[7:0]))
        fail("own transfer after a foreign stream (word mismatch)");
      @(negedge clk);
    end
    sd_buff_wr = 0;
    sd_ack = 0;
    @(posedge clk);
    @(posedge clk);
    #1;
    if (!req_done || req_error || busy) fail("own transfer after a foreign stream did not complete cleanly");

    pulse_mount(64'd512 * 100, 1'b0);
    if (!mounted || readonly) fail("writable image did not mount");
    pulse_write_request(32'd7);
    if (!busy || !sd_wr || sd_rd) fail("block write did not raise sd_wr");
    if (sd_lba !== 32'd7) fail("block write LBA");
    sd_buff_addr = 13'd5;
    buf_rd_data  = 16'hBEEF;
    @(negedge clk);
    if (sd_buff_din !== 16'hBEEF) fail("sd_buff_din did not follow the buffer");
    buf_rd_data  = 16'h1234;
    sd_buff_addr = 13'd9;
    @(negedge clk);
    if (sd_buff_din !== 16'h1234) fail("sd_buff_din did not track the address");
    if (buf_rd_addr !== 8'd9) fail("buffer read address not driven from sd_buff_addr");
    sd_ack = 1;
    @(negedge clk);
    @(negedge clk);
    if (sd_wr) fail("sd_wr held after acknowledgement");
    sd_ack = 0;
    @(negedge clk);
    @(negedge clk);
    if (!req_done || req_error || busy) fail("block write did not complete cleanly");

    pulse_mount(64'd512 * 100, 1'b1);
    if (!readonly) fail("read-only image did not latch");
    pulse_write_request(32'd7);
    if (!req_done || !req_error || busy || sd_wr)
      fail("write to a read-only image was not rejected");

    pulse_mount(64'd512 * 100, 1'b0);
    pulse_write_request(32'd1000);
    if (!req_done || !req_error || busy || sd_wr)
      fail("out-of-range write was not rejected");

    pulse_mount(64'd512 * 100, 1'b1);
    pulse_request(32'd10); host_serve(4'd1);
    pulse_request(32'd11); host_serve(4'd1);
    pulse_request(32'd12);
    if (!sd_rd || sd_blk_cnt == 6'd0) fail("window case: the third sequential read did not burst");
    host_serve(4'd1);
    done_count = 0; done_err_count = 0;
    pulse_request(32'd13);
    if (sd_rd) fail("window case (control): LBA 13 was not served from the window");
    repeat (300) @(negedge clk);
    if (done_count != 1 || done_err_count != 0) fail("window case (control): the window replay did not complete once, cleanly");
    for (word_index = 0; word_index < 256; word_index = word_index + 1)
      if (cap[word_index] !== hword(4'd1, 32'd13, word_index)) begin
        fail("window case (control): the replayed sector is not image A's LBA 13");
        word_index = 256;
      end
    pulse_mount(64'd512 * 100, 1'b1);
    done_count = 0; done_err_count = 0;
    pulse_request(32'd13);
    if (!sd_rd || sd_lba !== 32'd13)
      fail("after a remount LBA 13 was served from the OLD image's window instead of hps_io");
    else begin
      host_serve(4'd2);
      if (done_count != 1 || done_err_count != 0) fail("after a remount the fresh read did not complete once, cleanly");
      for (word_index = 0; word_index < 256; word_index = word_index + 1)
        if (cap[word_index] !== hword(4'd2, 32'd13, word_index)) begin
          fail("after a remount the sector is not image B's LBA 13");
          word_index = 256;
        end
    end

    pulse_mount(64'd512 * 100, 1'b0);
    pulse_request(32'd10); host_serve(4'd1);
    pulse_request(32'd11); host_serve(4'd1);
    pulse_request(32'd12);
    if (!sd_rd || sd_blk_cnt == 6'd0) fail("write case: the third sequential read did not burst");
    host_serve(4'd1);
    pulse_write_request(32'd16);
    if (!sd_wr || sd_lba !== 32'd16) fail("write case: the write of LBA 16 did not reach hps_io");
    sd_ack = 1;
    @(negedge clk);
    @(negedge clk);
    sd_ack = 0;
    repeat (4) @(negedge clk);
    done_count = 0; done_err_count = 0;
    pulse_request(32'd16);
    if (!sd_rd || sd_lba !== 32'd16)
      fail("a read of LBA 16 after its write was served from the read-ahead window (stale data)");
    else begin
      host_serve(4'd3);
      if (done_count != 1 || done_err_count != 0) fail("write case: the read after the write did not complete once, cleanly");
      for (word_index = 0; word_index < 256; word_index = word_index + 1)
        if (cap[word_index] !== hword(4'd3, 32'd16, word_index)) begin
          fail("a read of LBA 16 after its write did not return the written sector");
          word_index = 256;
        end
    end

    // Standalone (EXT_MEDIA=0) remount with win_flush tied low still flushes the cache window.
    win_flush_en = 1'b0;
    pulse_mount(64'd512 * 100, 1'b0);
    pulse_request(32'd20); host_serve(4'd4);
    pulse_request(32'd21); host_serve(4'd4);
    pulse_request(32'd22);
    if (!sd_rd || sd_blk_cnt == 6'd0) fail("standalone remount case: third sequential read did not burst");
    host_serve(4'd4);
    pulse_mount(64'd512 * 100, 1'b0);
    done_count = 0; done_err_count = 0;
    pulse_request(32'd23);
    if (!sd_rd || sd_lba !== 32'd23)
      fail("standalone remount with win_flush=0 served stale LBA 23 from cache");
    else begin
      host_serve(4'd5);
      if (done_count != 1 || done_err_count != 0) fail("standalone remount fresh read failed");
      for (word_index = 0; word_index < 256; word_index = word_index + 1)
        if (cap[word_index] !== hword(4'd5, 32'd23, word_index)) begin
          fail("standalone remount LBA 23 did not return new image data");
          word_index = 256;
        end
    end

    // Same-cycle req_read + img_mounted (with win_flush=0) must not replay stale cached data.
    pulse_request(32'd30); host_serve(4'd6);
    pulse_request(32'd31); host_serve(4'd6);
    pulse_request(32'd32); host_serve(4'd6);
    done_count = 0; done_err_count = 0;
    @(negedge clk);
    img_size = 64'd512 * 100; img_readonly = 1'b0; img_mounted = 1'b1;
    req_lba = 32'd33; req_read = 1'b1;
    @(posedge clk);
    @(negedge clk);
    img_mounted = 1'b0; req_read = 1'b0;
    if (!sd_rd || sd_lba !== 32'd33)
      fail("same-cycle req_read + img_mounted replayed stale cached LBA 33");
    else begin
      host_serve(4'd7);
      if (done_count != 1 || done_err_count != 0) fail("same-cycle mount+read did not complete cleanly");
      for (word_index = 0; word_index < 256; word_index = word_index + 1)
        if (cap[word_index] !== hword(4'd7, 32'd33, word_index)) begin
          fail("same-cycle mount+read LBA 33 did not return new image data");
          word_index = 256;
        end
    end

    // Same-cycle remount (100->10-sector read-only) + new request must judge against new metadata.
    pulse_mount(64'd512 * 100, 1'b0);
    if (!mounted || readonly || capacity !== 32'd100) fail("same-cycle shrink setup: expected 100-sector RW");
    @(negedge clk);
    img_size = 64'd512 * 10; img_readonly = 1'b1; img_mounted = 1'b1;
    req_lba = 32'd50; req_read = 1'b1;
    @(posedge clk);
    @(negedge clk);
    img_mounted = 1'b0; req_read = 1'b0;
    if (!req_done || !req_error || sd_rd || busy)
      fail("same-cycle remount 100->10 + read LBA 50 was not rejected immediately");
    if (!mounted || !readonly || capacity !== 32'd10)
      fail("same-cycle remount 100->10 did not latch new metadata");

    pulse_mount(64'd512 * 100, 1'b0);
    @(negedge clk);
    img_size = 64'd512 * 10; img_readonly = 1'b1; img_mounted = 1'b1;
    req_lba = 32'd2; req_write = 1'b1;
    @(posedge clk);
    @(negedge clk);
    img_mounted = 1'b0; req_write = 1'b0;
    if (!req_done || !req_error || sd_wr || busy)
      fail("same-cycle remount RW->RO + write LBA 2 was not rejected immediately");

  // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_BLOCK_IO: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_BLOCK_IO: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000;
    $fatal(1, "TB_PC9821_BLOCK_IO: TIMEOUT");
  end

endmodule
