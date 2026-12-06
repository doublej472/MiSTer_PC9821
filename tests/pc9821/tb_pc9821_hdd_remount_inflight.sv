`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_HDD_REMOUNT_INFLIGHT: a guest request pc9821_hdd_image has already handed to the engine when its drive is remounted (img_size >= 512) or ejected is completed with req_error even when the engine then answers it without one, so a transfer that straddles a change of image is never reported to the ATA as done on the replaced image, as the eject arm answers a queued one; a read and a write, held in the engine across a remount with an 8 KiB image and across an eject, each get exactly one req_done with req_error and the drive then mounts the new image and serves the next request without one, while the same request held across a mount of the OTHER drive completes without an error. FAIL-FIRST: the in-flight completion passed the engine's own error, so a request straddling a remount reported success.
//
// ==== DUT ====

module tb_pc9821_hdd_remount_inflight;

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
    $fatal(1, "TB_PC9821_HDD_REMOUNT_INFLIGHT: watchdog timeout");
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
  integer mode, g0, d0, e0;
  reg wr, other;
  reg [63:0] sz;
  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1;
    pulse_mount(1'b0, 64'd8192); settle;
    pulse_mount(1'b1, 64'd8192); settle;
    if (!mounted || !mounted1) begin $display("  FAIL: the drives did not mount"); fails = fails + 1; end

    for (mode = 0; mode < 6; mode = mode + 1) begin
      wr    = mode[0];
      other = (mode >= 4);
      sz    = (mode < 2 || other) ? 64'd8192 : 64'd0;
      d0 = ndone; e0 = nerr; g0 = guest0;
      hold = 1'b1;
      guest_req(wr, 1'b0);
      repeat (6) @(negedge clk);
      if (guest0 - g0 != 1) begin
        $display("  FAIL [wr %0d size %0d other %0d]: the request did not reach the engine", wr, sz, other);
        fails = fails + 1;
      end
      pulse_mount(other, sz);
      repeat (8) @(negedge clk);
      hold = 1'b0;
      settle;
      if (ndone - d0 != 1 || nerr - e0 != (other ? 0 : 1)) begin
        $display("  FAIL [wr %0d size %0d other %0d]: a request in flight across the mount: completions %0d, errors %0d (want 1, %0d)",
                 wr, sz, other, ndone - d0, nerr - e0, other ? 0 : 1);
        fails = fails + 1;
      end
      if (!other && sz < 64'd512) begin
        pulse_mount(1'b0, 64'd8192);
        settle;
      end
      if (!mounted || !mounted1 || busy) begin
        $display("  FAIL [wr %0d size %0d other %0d]: after the mount: mounted %0d mounted1 %0d busy %0d",
                 wr, sz, other, mounted, mounted1, busy);
        fails = fails + 1;
      end
      d0 = ndone; e0 = nerr; g0 = guest0;
      guest_req(wr, 1'b0);
      settle;
      if (ndone - d0 != 1 || nerr != e0 || guest0 - g0 != 1) begin
        $display("  FAIL [wr %0d size %0d other %0d]: the next request: completions %0d, errors %0d, engine requests %0d (want 1, 0, 1)",
                 wr, sz, other, ndone - d0, nerr - e0, guest0 - g0);
        fails = fails + 1;
      end
    end

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_HDD_REMOUNT_INFLIGHT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_HDD_REMOUNT_INFLIGHT: FAIL (%0d errors)", fails);
  end

endmodule
