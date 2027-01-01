`timescale 1ns/1ps
`default_nettype none

// ==== WHAT THIS PROVES ====
// TB_PC9821_BLOCK_IO_FLUSH_RACE: pc9821_block_io stops populating the read-ahead cache when win_flush fires mid-stream so a subsequent read of lba+1 issues a fresh HPS sd_rd handshake, and in !SERIAL_REQ mode re-validates a queued S_WAIT request against current media capacity and readonly state before launching so remounting a smaller or read-only image never reads past EOF or writes to a read-only image.

module tb_pc9821_block_io_flush_race;

  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n = 1'b0;

  reg         img_mounted  = 1'b0;
  reg         img_readonly = 1'b0;
  reg  [63:0] img_size     = 64'd0;
  reg         win_flush    = 1'b0;
  wire        mounted;
  wire        readonly;
  wire [31:0] capacity;

  reg         req_read   = 1'b0;
  reg         req_write  = 1'b0;
  reg  [31:0] req_lba    = 32'd0;
  reg         req_window = 1'b1;
  wire        req_done;
  wire        req_error;

  wire        buf_we;
  wire  [7:0] buf_addr;
  wire [15:0] buf_data;
  wire  [7:0] buf_rd_addr;
  reg  [15:0] buf_rd_data = 16'd0;

  wire [31:0] sd_lba;
  wire  [5:0] sd_blk_cnt;
  wire        sd_rd;
  wire        sd_wr;
  reg         sd_ack       = 1'b0;
  reg         sd_buff_wr   = 1'b0;
  reg  [12:0] sd_buff_addr = 13'd0;
  reg  [15:0] sd_buff_dout = 16'd0;
  wire [15:0] sd_buff_din;
  wire        busy;
  wire [31:0] dbg_hps_cycles;

  // ==== DUT ====
  pc9821_block_io #(
      .BURST_SECTORS(8),
      .SERIAL_REQ(0),
      .EXT_MEDIA(0)
  ) dut (
      .clk(clk),
      .rst_n(rst_n),
      .ext_mounted(1'b0),
      .ext_readonly(1'b0),
      .ext_capacity(32'd0),
      .img_mounted(img_mounted),
      .img_readonly(img_readonly),
      .img_size(img_size),
      .win_flush(win_flush),
      .mounted(mounted),
      .readonly(readonly),
      .capacity(capacity),
      .req_read(req_read),
      .req_write(req_write),
      .req_lba(req_lba),
      .req_window(req_window),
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
      .sd_buff_din(sd_buff_din),
      .busy(busy),
      .dbg_hps_cycles(dbg_hps_cycles)
  );

  // ==== STIMULUS ====
  integer errors = 0;
  integer done_cnt = 0;
  integer done_err_cnt = 0;
  reg [15:0] cap [0:255];

  always @(posedge clk) begin
    if (req_done) begin
      done_cnt <= done_cnt + 1;
      if (req_error) done_err_cnt <= done_err_cnt + 1;
    end
    if (buf_we) cap[buf_addr] <= buf_data;
  end

  function automatic [15:0] hword(input [3:0] img, input [31:0] lba, input integer w);
    hword = {img, lba[3:0], 8'(w)};
  endfunction

  task automatic fail(input [8*96-1:0] msg);
    begin
      $display("FAIL: %0s @ %0t", msg, $time);
      errors = errors + 1;
    end
  endtask

  task automatic pulse_mount(input [63:0] size, input ro);
    begin
      @(negedge clk);
      img_size     = size;
      img_readonly = ro;
      img_mounted  = 1'b1;
      @(posedge clk);
      @(negedge clk);
      img_mounted  = 1'b0;
    end
  endtask

  task automatic pulse_read(input [31:0] lba);
    begin
      @(negedge clk);
      req_lba  = lba;
      req_read = 1'b1;
      @(posedge clk);
      @(negedge clk);
      req_read = 1'b0;
    end
  endtask

  task automatic pulse_write(input [31:0] lba);
    begin
      @(negedge clk);
      req_lba   = lba;
      req_write = 1'b1;
      @(posedge clk);
      @(negedge clk);
      req_write = 1'b0;
    end
  endtask

  task automatic stream_sectors(input [3:0] img, input [31:0] base, input integer s0, input integer s1);
    integer b, w;
    begin
      for (b = s0; b < s1; b = b + 1) begin
        for (w = 0; w < 256; w = w + 1) begin
          @(negedge clk);
          sd_buff_wr   = 1'b1;
          sd_buff_addr = 13'(b * 256 + w);
          sd_buff_dout = hword(img, base + b, w);
          @(posedge clk);
        end
      end
      @(negedge clk);
      sd_buff_wr = 1'b0;
    end
  endtask

  task automatic host_serve_full(input [3:0] img);
    integer nb;
    reg [31:0] base;
    begin
      nb   = {26'd0, sd_blk_cnt} + 32'd1;
      base = sd_lba;
      @(negedge clk);
      sd_ack = 1'b1;
      stream_sectors(img, base, 0, nb);
      @(negedge clk);
      sd_ack = 1'b0;
      repeat (4) @(negedge clk);
    end
  endtask

  // ==== CHECKS ====
  integer w, nb, guard;
  reg [31:0] burst_base;
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;

    // -------------------------------------------------------------------------
    // Case 1: Mid-stream win_flush during burst read-ahead -> lba+1 must issue fresh sd_rd.
    // -------------------------------------------------------------------------
    pulse_mount(64'd512 * 100, 1'b0);
    pulse_read(32'd10); host_serve_full(4'd1);
    pulse_read(32'd11); host_serve_full(4'd1);
    pulse_read(32'd12);
    if (!sd_rd || sd_blk_cnt == 6'd0)
      fail("case1: third sequential read did not start burst read-ahead");
    nb         = {26'd0, sd_blk_cnt} + 32'd1;
    burst_base = sd_lba;

    @(negedge clk);
    sd_ack = 1'b1;
    // Stream sector 0 (completes LBA 12) and half of sector 1.
    stream_sectors(4'd1, burst_base, 0, 1);
    for (w = 0; w < 128; w = w + 1) begin
      @(negedge clk);
      sd_buff_wr   = 1'b1;
      sd_buff_addr = 13'(256 + w);
      sd_buff_dout = hword(4'd1, burst_base + 32'd1, w);
      @(posedge clk);
    end
    // Pulse win_flush mid-stream while streaming sector 1!
    @(negedge clk);
    win_flush  = 1'b1;
    sd_buff_wr = 1'b0;
    @(posedge clk);
    @(negedge clk);
    win_flush  = 1'b0;
    // Finish streaming the rest of sector 1 and sectors 2..nb-1.
    for (w = 128; w < 256; w = w + 1) begin
      @(negedge clk);
      sd_buff_wr   = 1'b1;
      sd_buff_addr = 13'(256 + w);
      sd_buff_dout = hword(4'd1, burst_base + 32'd1, w);
      @(posedge clk);
    end
    stream_sectors(4'd1, burst_base, 2, nb);
    @(negedge clk);
    sd_ack = 1'b0;
    repeat (4) @(negedge clk);

    // Request lba+1 (LBA 13): must issue a fresh HPS sd_rd handshake, never replay stale cache.
    done_cnt = 0; done_err_cnt = 0;
    pulse_read(32'd13);
    if (!sd_rd || sd_lba !== 32'd13)
      fail("case1: lba+1 after mid-stream win_flush did not issue fresh sd_rd");
    else begin
      host_serve_full(4'd2);
      if (done_cnt != 1 || done_err_cnt != 0)
        fail("case1: fresh read of lba+1 did not complete cleanly");
      for (w = 0; w < 256; w = w + 1)
        if (cap[w] !== hword(4'd2, 32'd13, w)) begin
          fail("case1: lba+1 data did not match fresh HPS image");
          w = 256;
        end
    end

    // -------------------------------------------------------------------------
    // Case 2: S_WAIT queued read near end of image 1, remount smaller image 2 before S_WAIT launches -> req_error=1.
    // -------------------------------------------------------------------------
    pulse_mount(64'd512 * 100, 1'b0);
    pulse_read(32'd20); host_serve_full(4'd3);
    pulse_read(32'd21); host_serve_full(4'd3);
    pulse_read(32'd22);
    if (!sd_rd || sd_blk_cnt == 6'd0)
      fail("case2: third sequential read did not start burst");
    nb         = {26'd0, sd_blk_cnt} + 32'd1;
    burst_base = sd_lba;

    @(negedge clk);
    sd_ack = 1'b1;
    // Stream sector 0 -> LBA 22 completes (serve_st == S_NONE), while fetch_active stays 1 for sectors 1..7.
    stream_sectors(4'd3, burst_base, 0, 1);
    repeat (3) @(negedge clk);

    // Queue a read near the end of 100-sector image 1 (LBA 90) -> enters S_WAIT.
    done_cnt = 0; done_err_cnt = 0;
    pulse_read(32'd90);
    if (sd_rd) fail("case2: queued LBA 90 should wait in S_WAIT while old burst streams");

    // Remount a smaller 50-sector image 2 BEFORE the old stream finishes (LBA 90 >= 50 -> past EOF).
    pulse_mount(64'd512 * 50, 1'b0);

    // Finish streaming the old burst and release sd_ack.
    stream_sectors(4'd3, burst_base, 1, nb);
    @(negedge clk);
    sd_ack = 1'b0;

    guard = 0;
    while (done_cnt == 0 && guard < 30) begin
      if (sd_rd) fail("case2: sd_rd asserted past EOF of smaller remounted image 2");
      @(negedge clk);
      guard = guard + 1;
    end
    if (done_cnt != 1 || done_err_cnt != 1)
      fail("case2: S_WAIT read past EOF of remounted image 2 did not return req_error=1");

    // -------------------------------------------------------------------------
    // Case 3: S_WAIT queued multi-sector read, remount smaller image 2 where req_lba is still valid
    //         but req_lba + req_blocks > new capacity -> sd_blk_cnt must clamp to new room!
    // -------------------------------------------------------------------------
    pulse_mount(64'd512 * 100, 1'b0);
    pulse_read(32'd10); host_serve_full(4'd4);
    pulse_read(32'd11); host_serve_full(4'd4);
    pulse_read(32'd12);
    if (!sd_rd || sd_blk_cnt != 6'd7)
      fail("case3: expected 8-sector burst for LBA 12");
    nb         = {26'd0, sd_blk_cnt} + 32'd1;
    burst_base = sd_lba;

    @(negedge clk);
    sd_ack = 1'b1;
    // Stream sector 0 only (LBA 12 completes; slot 1 = LBA 13 is NOT yet in win_mask!).
    stream_sectors(4'd4, burst_base, 0, 1);
    repeat (3) @(negedge clk);

    // Queue sequential LBA 13 -> enters S_WAIT with req_blocks = 8 (burst_blocks on 100-sector image).
    done_cnt = 0; done_err_cnt = 0;
    pulse_read(32'd13);

    // Remount a 16-sector image 2 (capacity=16 -> only 3 sectors remain from LBA 13: LBAs 13, 14, 15).
    pulse_mount(64'd512 * 16, 1'b0);

    // Finish old burst and release sd_ack.
    stream_sectors(4'd4, burst_base, 1, nb);
    @(negedge clk);
    sd_ack = 1'b0;

    guard = 0;
    while (!sd_rd && guard < 30) begin
      @(negedge clk);
      guard = guard + 1;
    end
    if (!sd_rd || sd_lba !== 32'd13)
      fail("case3: S_WAIT did not launch LBA 13 on smaller image");
    else if (sd_blk_cnt !== 6'd2) begin
      $display("FAIL: case3 sd_blk_cnt=%0d (want 2 = 3 sectors clamped to capacity 16, not stale 7)",
               sd_blk_cnt);
      errors = errors + 1;
      host_serve_full(4'd5);
    end else begin
      host_serve_full(4'd5);
      if (done_cnt != 1 || done_err_cnt != 0)
        fail("case3: clamped S_WAIT read did not complete cleanly");
    end

    // -------------------------------------------------------------------------
    // Case 4: S_WAIT queued write, remount read-only image 2 before S_WAIT launches -> req_error=1, no sd_wr.
    // -------------------------------------------------------------------------
    pulse_mount(64'd512 * 100, 1'b0);
    pulse_read(32'd30); host_serve_full(4'd6);
    pulse_read(32'd31); host_serve_full(4'd6);
    pulse_read(32'd32);
    nb         = {26'd0, sd_blk_cnt} + 32'd1;
    burst_base = sd_lba;

    @(negedge clk);
    sd_ack = 1'b1;
    stream_sectors(4'd6, burst_base, 0, 1);
    repeat (3) @(negedge clk);

    done_cnt = 0; done_err_cnt = 0;
    pulse_write(32'd40);
    pulse_mount(64'd512 * 100, 1'b1);

    stream_sectors(4'd6, burst_base, 1, nb);
    @(negedge clk);
    sd_ack = 1'b0;

    guard = 0;
    while (done_cnt == 0 && guard < 30) begin
      if (sd_wr) fail("case4: sd_wr asserted to read-only remounted image 2");
      @(negedge clk);
      guard = guard + 1;
    end
    if (done_cnt != 1 || done_err_cnt != 1)
      fail("case4: S_WAIT write to read-only remounted image 2 did not return req_error=1");

    // -------------------------------------------------------------------------
    // Case 5: Coincident win_flush + sequential 3rd read must reset run_len (no stale burst promotion).
    // -------------------------------------------------------------------------
    pulse_mount(64'd512 * 100, 1'b0);
    pulse_read(32'd50); host_serve_full(4'd7);
    pulse_read(32'd51); host_serve_full(4'd7);
    done_cnt = 0; done_err_cnt = 0;
    @(negedge clk);
    req_lba   = 32'd52;
    req_read  = 1'b1;
    win_flush = 1'b1;
    @(posedge clk);
    @(negedge clk);
    req_read  = 1'b0;
    win_flush = 1'b0;
    if (!sd_rd || sd_lba !== 32'd52)
      fail("case5: coincident win_flush + sequential read did not launch sd_rd");
    else if (sd_blk_cnt !== 6'd0) begin
      $display("FAIL: case5 sd_blk_cnt=%0d (want 0 = single sector, win_flush must reset run_len)",
               sd_blk_cnt);
      errors = errors + 1;
      host_serve_full(4'd7);
    end else begin
      host_serve_full(4'd7);
      if (done_cnt != 1 || done_err_cnt != 0)
        fail("case5: single-sector read on win_flush cycle did not complete cleanly");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_BLOCK_IO_FLUSH_RACE: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_BLOCK_IO_FLUSH_RACE: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #4_000_000;
    $fatal(1, "TB_PC9821_BLOCK_IO_FLUSH_RACE: TIMEOUT");
  end

endmodule

`default_nettype wire
