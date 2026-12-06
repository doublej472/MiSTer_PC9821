`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_HDD_REMOUNT_REQ: a guest request pc9821_hdd_image has queued for a drive and not yet handed to the engine is completed with req_error, as the eject arm completes it, when a replacement image (img_size >= 512) is mounted on that drive, and it never reaches the engine: with the engine held on the other drive's mount probe, a queued read or write for drive 0 and a remount of drive 0 with a 4 KiB or 8 KiB image answer exactly one req_done with req_error and no engine request for drive 0 except the new image's own probes; swept with an idle engine from four cycles before to four cycles after the request, a remount in the request's own cycle or in its dispatch cycle errors it the same way with no guest request handed to the engine, a remount before it leaves the request to be served on the new image after its probe, and every alignment answers exactly one req_done. FAIL-FIRST: the mount arm left the queued request in place, so after the new probe it was dispatched to the replacement image with no error.
//
// ==== DUT ====

module tb_pc9821_hdd_remount_req;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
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
  reg         a_req_done = 0, a_req_error = 0;
  reg         req_read = 0;
  reg         req_write = 0;
  reg  [31:0] req_lba = 32'd0;
  reg         req_unit = 0;

  pc9821_hdd_image dut (
      .clk(clk), .rst_n(rst_n), .ata_reset(1'b0),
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
      .a_buf_we(1'b0), .a_buf_addr(8'd0), .a_buf_data(16'd0));

  // ==== the model engine ====
  // A probe (window 0) is answered with an error, so every mount takes the raw-image verdict.
  localparam integer LAT = 3;
  reg     hold = 1'b0;
  integer pend_at = -1;
  reg     pend_err = 1'b0;
  reg     pend_open = 1'b0;
  integer cyc = 0;
  integer guest0 = 0;
  always @(posedge clk) begin
    cyc <= cyc + 1;
    a_req_done  <= 1'b0;
    a_req_error <= 1'b0;
    if (a_req_read || a_req_write) begin
      pend_open = 1'b1;
      pend_at   = cyc + LAT;
      pend_err  = !a_req_window;
      if (a_req_window && !a_req_unit) guest0 = guest0 + 1;
    end
    if (pend_open && !hold && cyc + 1 >= pend_at) begin
      a_req_done  <= 1'b1;
      a_req_error <= pend_err;
      pend_open = 1'b0;
    end
  end

  // ==== CHECKS ====
  integer ndone = 0, nerr = 0;
  always @(posedge clk) if (req_done) begin
    ndone = ndone + 1;
    if (req_error) nerr = nerr + 1;
  end

  integer wd;
  initial begin
    for (wd = 0; wd < 400000; wd = wd + 1) @(posedge clk);
    $fatal(1, "TB_PC9821_HDD_REMOUNT_REQ: watchdog timeout");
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

  task automatic guest_req(input wr, input unit);
    begin
      @(negedge clk);
      if (wr) req_write = 1; else req_read = 1;
      req_unit = unit; req_lba = 32'd3;
      @(negedge clk);
      req_read = 0; req_write = 0;
    end
  endtask

  // ==== STIMULUS ====
  integer off, c, mode, g0, d0, e0;
  reg wr;
  reg [63:0] sz;
  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1;
    pulse_mount(1'b0, 64'd8192); settle;
    pulse_mount(1'b1, 64'd8192); settle;
    if (!mounted || !mounted1) begin $display("  FAIL: the drives did not mount"); fails = fails + 1; end

    for (mode = 0; mode < 4; mode = mode + 1) begin
      wr = mode[0];
      sz = mode[1] ? 64'd4096 : 64'd8192;
      d0 = ndone; e0 = nerr; g0 = guest0;
      hold = 1'b1;
      pulse_mount(1'b1, 64'd8192);
      repeat (4) @(negedge clk);
      guest_req(wr, 1'b0);
      repeat (4) @(negedge clk);
      pulse_mount(1'b0, sz);
      repeat (8) @(negedge clk);
      hold = 1'b0;
      settle;
      if (ndone - d0 != 1 || nerr - e0 != 1 || guest0 != g0) begin
        $display("  FAIL [held wr %0d size %0d]: a request queued at drive 0's remount: completions %0d, errors %0d, guest requests to the engine %0d (want 1, 1, 0)",
                 wr, sz, ndone - d0, nerr - e0, guest0 - g0);
        fails = fails + 1;
      end
      if (!mounted || capacity !== sz[40:9] || !mounted1 || busy) begin
        $display("  FAIL [held wr %0d size %0d]: after the remounts: mounted %0d cap %0d mounted1 %0d busy %0d",
                 wr, sz, mounted, capacity, mounted1, busy);
        fails = fails + 1;
      end
    end

    for (mode = 0; mode < 2; mode = mode + 1)
    for (off = -4; off <= 4; off = off + 1) begin
      wr = mode[0];
      d0 = ndone; e0 = nerr; g0 = guest0;
      for (c = -4; c <= 4; c = c + 1) begin
        @(negedge clk);
        req_read = 0; req_write = 0; img_mounted = 0;
        if (c == 0) begin
          if (wr) req_write = 1; else req_read = 1;
          req_unit = 0; req_lba = 32'd3;
        end
        if (c == off) begin img_mounted = 1; img_size = 64'd8192; end
      end
      @(negedge clk);
      req_read = 0; req_write = 0; img_mounted = 0;
      settle;
      if (ndone - d0 != 1) begin
        $display("  FAIL [wr %0d off %0d]: the request got %0d completions, want exactly 1", wr, off, ndone - d0);
        fails = fails + 1;
      end
      if (off < 0 && (nerr != e0 || guest0 - g0 != 1)) begin
        $display("  FAIL [wr %0d off %0d]: a request after the remount: errors %0d, engine requests %0d (want 0, 1: served on the new image)",
                 wr, off, nerr - e0, guest0 - g0);
        fails = fails + 1;
      end
      if ((off == 0 || off == 1) && (nerr - e0 != 1 || guest0 != g0)) begin
        $display("  FAIL [wr %0d off %0d]: a remount in the request's or its dispatch's cycle: errors %0d, engine requests %0d (want 1, 0)",
                 wr, off, nerr - e0, guest0 - g0);
        fails = fails + 1;
      end
      if (busy) begin $display("  FAIL [wr %0d off %0d]: still busy", wr, off); fails = fails + 1; end
    end

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_HDD_REMOUNT_REQ: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_HDD_REMOUNT_REQ: FAIL (%0d errors)", fails);
  end

endmodule
