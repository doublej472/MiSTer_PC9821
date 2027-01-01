`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_HDD_MOUNT_IN_RESET: an image mounted or ejected while pc9821_hdd_image is held in reset (the board's reset button held through an OSD mount) is the one the drive reports after the reset, as pc9821_block_share and pc9821_block_io, which latch the same hps_io img_mounted pulse outside their reset, see it: a 16 KiB image mounted over an 8 KiB one in reset is probed after the reset and comes up with capacity 32, and an eject in reset leaves the drive empty with no probe - FAIL-FIRST, the mount handler ran only outside reset, so the drive kept the replaced image's capacity (or stayed mounted after an eject) while the engine held the new size.

module tb_pc9821_hdd_mount_in_reset;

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
    $fatal(1, "TB_PC9821_HDD_MOUNT_IN_RESET: watchdog timeout");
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
  integer p0;
  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1;
    pulse_mount(1'b0, 64'd8192); settle;
    if (!mounted || capacity != 32'd16) fail("drive 0 did not mount the 8 KiB image");

    @(negedge clk); rst_n = 0;
    repeat (3) @(negedge clk);
    p0 = probes;
    pulse_mount(1'b0, 64'd16384);
    repeat (3) @(negedge clk); rst_n = 1;
    settle;
    $display("mount in reset: mounted %0d capacity %0d probes %0d", mounted, capacity, probes - p0);
    if (!mounted || capacity != 32'd32) fail("the image mounted in reset is not the one the drive reports");
    if (probes - p0 < 1) fail("the image mounted in reset was not probed");

    @(negedge clk); rst_n = 0;
    repeat (3) @(negedge clk);
    p0 = probes;
    pulse_mount(1'b0, 64'd0);
    repeat (3) @(negedge clk); rst_n = 1;
    settle;
    $display("eject in reset: mounted %0d capacity %0d probes %0d", mounted, capacity, probes - p0);
    if (mounted || capacity != 32'd0) fail("the drive ejected in reset still reports an image");
    if (probes != p0) fail("an ejected drive was probed");

    // T3: eject while a probe is in flight, then reset before a_req_done: must not resurrect probe_pending.
    hold = 1'b1;
    p0 = probes;
    pulse_mount(1'b0, 64'd8192);
    repeat (4) @(negedge clk);
    if (probes == p0 || !busy) fail("T3 setup: probe did not go in flight");
    pulse_mount(1'b0, 64'd0);
    @(negedge clk); rst_n = 0;
    repeat (3) @(negedge clk);
    p0 = probes;
    hold = 1'b0;
    rst_n = 1;
    settle;
    if (mounted || busy || (probes != p0))
      fail("T3: reset after eject during in-flight probe resurrected probe_pending / stuck busy");

    // T4: eject on the exact cycle probe_go would launch a pending probe (first cycle out of reset).
    @(negedge clk); rst_n = 0;
    pulse_mount(1'b0, 64'd8192);
    repeat (2) @(negedge clk);
    p0 = probes;
    @(negedge clk);
    rst_n = 1;
    img_mounted = 1;
    img_size = 64'd0;
    @(negedge clk);
    img_mounted = 0;
    settle;
    if (probes != p0) fail("T4: probe_go launched a probe on the same cycle as an eject");
    if (mounted || busy) fail("T4: drive stayed mounted or busy after same-cycle eject");

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_HDD_MOUNT_IN_RESET: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_HDD_MOUNT_IN_RESET: FAIL (%0d errors)", fails);
  end

endmodule
