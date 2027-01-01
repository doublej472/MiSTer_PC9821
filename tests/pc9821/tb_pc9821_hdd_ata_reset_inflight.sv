`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_HDD_ATA_RESET_INFLIGHT: a guest read pc9821_hdd_image has handed to the block engine when pc9821_ata alone is reset (a soft reboot through 0x0534, or the CPU stopping), which leaves the image layer and the engine running, is absorbed when the engine answers it, and one queued behind it is dropped: the reset ATA's first request after the reset gets exactly one req_done, without an error, and only its own sector's words reach the ATA's buffer, never the abandoned read's - the transaction-owner rule (docs/dev/single-cycle-event-discipline.md R5) that pc9821_ata's own SRST drain keeps for its in-flight read-ahead - FAIL-FIRST, the abandoned read's completion and words were credited to the next request, which then read the wrong sector with no error.

module tb_pc9821_hdd_ata_reset_inflight;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg ata_reset = 0;
  integer fails = 0;

  reg         img_mounted = 0, img_mounted1 = 0, img_readonly = 0;
  reg  [63:0] img_size = 64'd0;
  wire        mounted, readonly, mounted1, readonly1;
  wire [31:0] capacity, capacity1;
  wire        req_done, req_error, busy, buf_we;
  wire [7:0]  buf_addr;
  wire [15:0] buf_data;
  wire        a_req_read, a_req_write, a_req_window, a_req_unit;
  wire [31:0] a_req_lba;
  reg         a_req_done = 0, a_req_error = 0, a_buf_we = 0;
  reg  [15:0] a_buf_data = 16'd0;
  reg         req_read = 0;
  reg         req_write = 0;
  reg  [31:0] req_lba = 32'd0;
  reg         req_unit = 0;

  // ==== DUT ====
  pc9821_hdd_image dut (
      .clk(clk), .rst_n(rst_n), .ata_reset(ata_reset),
      .img_mounted(img_mounted), .img_mounted1(img_mounted1), .img_readonly(img_readonly),
      .img_size(img_size),
      .mounted(mounted), .readonly(readonly), .capacity(capacity),
      .mounted1(mounted1), .readonly1(readonly1), .capacity1(capacity1),
      .req_read(req_read), .req_write(req_write), .req_lba(req_lba), .req_unit(req_unit),
      .req_done(req_done), .req_error(req_error), .busy(busy),
      .buf_we(buf_we), .buf_addr(buf_addr), .buf_data(buf_data),
      .a_req_read(a_req_read), .a_req_write(a_req_write), .a_req_lba(a_req_lba),
      .a_req_window(a_req_window), .a_req_unit(a_req_unit),
      .a_req_done(a_req_done), .a_req_error(a_req_error),
      .a_buf_we(a_buf_we), .a_buf_addr(8'd0), .a_buf_data(a_buf_data));

  // The model engine: one request at a time; a probe (window 0) is answered with an error, so
  // every mount takes the raw-image verdict; a guest read's completion carries one buffer word, its LBA.
  localparam integer LAT = 3;
  reg     hold = 1'b0;
  integer pend_at = -1;
  reg     pend_err = 1'b0;
  reg     pend_open = 1'b0;
  reg [15:0] pend_lba = 16'd0;
  integer cyc = 0;
  integer guest = 0, probes = 0;
  always @(posedge clk) begin
    cyc <= cyc + 1;
    a_req_done  <= 1'b0;
    a_req_error <= 1'b0;
    a_buf_we    <= 1'b0;
    if (a_req_read || a_req_write) begin
      pend_open = 1'b1;
      pend_at   = cyc + LAT;
      pend_err  = !a_req_window;
      pend_lba  = a_req_lba[15:0];
      if (a_req_window) guest = guest + 1; else probes = probes + 1;
    end
    if (pend_open && !hold && cyc + 1 >= pend_at) begin
      a_req_done  <= 1'b1;
      a_req_error <= pend_err;
      a_buf_we    <= !pend_err;
      a_buf_data  <= pend_lba;
      pend_open = 1'b0;
    end
  end

  // ==== CHECKS ====
  integer ndone = 0, nerr = 0, nwords = 0, bad_words = 0;
  reg [15:0] want_word = 16'd0;
  always @(posedge clk) begin
    if (req_done) begin
      ndone = ndone + 1;
      if (req_error) nerr = nerr + 1;
    end
    if (buf_we) begin
      nwords = nwords + 1;
      if (buf_data != want_word) bad_words = bad_words + 1;
    end
  end

  integer wd;
  initial begin
    for (wd = 0; wd < 400000; wd = wd + 1) @(posedge clk);
    $fatal(1, "TB_PC9821_HDD_ATA_RESET_INFLIGHT: watchdog timeout");
  end

  task automatic settle;
    integer i;
    begin
      for (i = 0; i < 64; i = i + 1) @(negedge clk);
    end
  endtask

  task automatic pulse_mount(input unit, input [63:0] sz);
    begin
      @(negedge clk);
      if (unit) img_mounted1 = 1; else img_mounted = 1;
      img_size = sz;
      @(negedge clk);
      img_mounted = 0; img_mounted1 = 0;
    end
  endtask

  task automatic guest_read(input [31:0] lba);
    begin
      @(negedge clk);
      req_read = 1; req_unit = 1'b0; req_lba = lba;
      @(negedge clk);
      req_read = 0;
    end
  endtask

  task automatic fail(input [8*100-1:0] msg);
    begin
      $display("  FAIL: %0s", msg);
      fails = fails + 1;
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1;
    pulse_mount(1'b0, 64'd8192); settle;
    if (!mounted) fail("drive 0 did not mount");

    // A read of LBA 3 is held in the engine; the ATA alone is reset; its next read is LBA 7.
    hold = 1'b1;
    want_word = 16'd3;
    guest_read(32'd3);
    repeat (6) @(negedge clk);
    if (guest != 1) fail("the first read did not reach the engine");
    @(negedge clk); ata_reset = 1;
    repeat (4) @(negedge clk); ata_reset = 0;
    ndone = 0; nerr = 0; nwords = 0; bad_words = 0;
    want_word = 16'd7;
    guest_read(32'd7);
    repeat (8) @(negedge clk);
    hold = 1'b0;
    settle;
    $display("after the ATA reset: completions %0d, errors %0d, words %0d (%0d not LBA 7), engine requests %0d",
             ndone, nerr, nwords, bad_words, guest);
    if (ndone != 1) fail("the ATA's request after its reset did not get exactly one completion");
    if (nerr != 0) fail("the ATA's request after its reset completed with an error");
    if (bad_words != 0) fail("the abandoned read's words reached the ATA's buffer");
    if (nwords != 1) fail("the request's own word did not reach the ATA's buffer once");
    if (guest != 2) fail("the request after the reset was not handed to the engine");
    if (busy) fail("the image layer is still busy");

    // A read in the engine and a second one queued behind it, then the ATA reset: neither is credited.
    hold = 1'b1;
    guest = 0;
    want_word = 16'd3;
    guest_read(32'd3);
    repeat (6) @(negedge clk);
    guest_read(32'd5);
    repeat (4) @(negedge clk);
    @(negedge clk); ata_reset = 1;
    repeat (4) @(negedge clk); ata_reset = 0;
    ndone = 0; nerr = 0; nwords = 0; bad_words = 0;
    want_word = 16'd7;
    guest_read(32'd7);
    repeat (8) @(negedge clk);
    hold = 1'b0;
    settle;
    $display("queued read across the ATA reset: completions %0d, errors %0d, words %0d (%0d not LBA 7), engine requests %0d",
             ndone, nerr, nwords, bad_words, guest);
    if (ndone != 1 || nerr != 0) fail("with a read queued across the ATA reset, the next request did not get one clean completion");
    if (bad_words != 0 || nwords != 1) fail("with a read queued across the ATA reset, another sector's words reached the buffer");
    if (guest != 2) fail("the queued read of the reset ATA was handed to the engine");

    // S3: ata_reset asserted on the exact cycle a_buf_we/a_req_done arrives for an in-flight read
    // must suppress buf_we and req_done on that very cycle (zero 1-word leak).
    hold = 1'b1;
    guest = 0;
    guest_read(32'd3);
    repeat (6) @(negedge clk);
    if (guest != 1) fail("S3 setup: read did not reach the engine");
    ndone = 0; nerr = 0; nwords = 0; bad_words = 0;
    want_word = 16'd9;
    // Release hold so the model engine drives a_buf_we=1 and a_req_done=1 on the next posedge;
    // assert ata_reset on that exact active cycle before the sampling posedge.
    hold = 1'b0;
    @(posedge clk);
    #1;
    if (!a_buf_we) fail("S3 setup: model engine did not assert a_buf_we as expected");
    ata_reset = 1'b1;
    #1;
    if (buf_we) fail("S3: buf_we leaked a word on the ata_reset assertion cycle");
    @(posedge clk);
    @(negedge clk);
    ata_reset = 1'b0;
    settle;
    if (nwords != 0 || bad_words != 0) fail("S3: orphaned word leaked through buf_we during ata_reset");
    if (ndone != 0) fail("S3: orphaned completion pulsed req_done on ata_reset cycle");
    guest_read(32'd9);
    settle;
    if (ndone != 1 || nerr != 0 || nwords != 1 || bad_words != 0)
      fail("S3: post-reset read did not complete cleanly with its own word");

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_HDD_ATA_RESET_INFLIGHT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_HDD_ATA_RESET_INFLIGHT: FAIL (%0d errors)", fails);
  end

endmodule
