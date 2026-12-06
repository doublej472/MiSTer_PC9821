`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_HDD_PROBE_ERR: a mount probe that the block engine answers with an ERROR at the earliest the engine contract allows - req_done with req_error one, two or three clk_sys after the request pulse (pc9821_block_io answers a rejected request in the cycle after it, its `req_reject` arm), with no word streamed - takes pc9821_hdd_image's not-an-HDI verdict on the PROBED drive's own size even when the size mux switched drives in the cycle before the probe started (two drives mounted on consecutive cycles, the second probed straight after the first's last completion; and a mount of drive 0 while drive 1 is idle): a drive whose file is a whole number of sectors of at least 1024 bytes gets its tail probe at LBA size/512 - 1 and, when that also fails, is mounted raw with capacity size/512, and a drive too small for a footer is mounted raw with capacity size/512 and no tail probe, so neither drive ever takes the other drive's size; at the rule's boundaries a 512-byte file gets no tail probe and a 1024-byte one gets it at LBA 1, while 1500 and 8448 bytes (not whole sectors) get none and mount raw with floor(size/512); the staged verdict terms' static premise (pc9821_static_stage, DEPTH 1 per stage) holds at every one of those completions.
//
// ==== DUT ====

module tb_pc9821_hdd_probe_err;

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

  pc9821_hdd_image dut (
      .clk(clk), .rst_n(rst_n), .ata_reset(1'b0),
      .img_mounted(img_mounted), .img_mounted1(img_mounted1), .img_readonly(img_readonly),
      .img_size(img_size),
      .mounted(mounted), .readonly(readonly), .capacity(capacity),
      .mounted1(mounted1), .readonly1(readonly1), .capacity1(capacity1),
      .req_read(1'b0), .req_write(1'b0), .req_lba(32'd0), .req_unit(1'b0),
      .req_done(req_done), .req_error(req_error), .busy(busy),
      .buf_we(buf_we), .buf_addr(buf_addr), .buf_data(buf_data),
      .a_req_read(a_req_read), .a_req_write(a_req_write), .a_req_lba(a_req_lba),
      .a_req_window(a_req_window), .a_req_unit(a_req_unit),
      .a_req_done(a_req_done), .a_req_error(a_req_error),
      .a_buf_we(1'b0), .a_buf_addr(8'd0), .a_buf_data(16'd0));

  integer lat = 1;
  integer pend_at = -1;
  integer cyc = 0;
  integer nreq = 0;
  reg     dup_req = 1'b0;
  reg [31:0] req_lba_log [0:255];
  reg        req_unit_log [0:255];
  always @(posedge clk) begin
    cyc <= cyc + 1;
    a_req_done  <= 1'b0;
    a_req_error <= 1'b0;
    if (a_req_read || a_req_write) begin
      if (pend_at >= 0) begin
        $display("  FAIL: a second request while one is outstanding");
        dup_req = 1'b1;
      end
      if (nreq < 256) begin req_lba_log[nreq] = a_req_lba; req_unit_log[nreq] = a_req_unit; end
      nreq = nreq + 1;
      pend_at = cyc + lat;
    end
    if (pend_at >= 0 && cyc + 1 == pend_at) begin
      a_req_done  <= 1'b1;
      a_req_error <= 1'b1;
      pend_at = -1;
    end
  end

  // ==== CHECKS ====
  task automatic expect_eq(input [31:0] got, input [31:0] want, input [8*72-1:0] what);
    if (got !== want) begin
      $display("  FAIL [lat %0d] %0s: got %0d, want %0d", lat, what, got, want);
      fails = fails + 1;
    end
  endtask

  function automatic tail_probed(input [63:0] sz);
    tail_probed = (sz >= 64'd1024) && (sz[8:0] == 9'd0);
  endfunction

  integer wd;
  initial begin
    for (wd = 0; wd < 200000; wd = wd + 1) @(posedge clk);
    $fatal(1, "TB_PC9821_HDD_PROBE_ERR: watchdog timeout (no verdict reached)");
  end

  task automatic pulse_mount(input m0, input m1, input [63:0] sz);
    begin
      @(negedge clk);
      img_mounted = m0; img_mounted1 = m1; img_size = sz;
      @(negedge clk);
      img_mounted = 0; img_mounted1 = 0;
    end
  endtask

  task automatic settle;
    integer i;
    begin
      for (i = 0; i < 64; i = i + 1) @(negedge clk);
      if (busy) begin
        $display("  FAIL [lat %0d]: the probes never finished", lat);
        fails = fails + 1;
      end
    end
  endtask

  task automatic expect_probes(input integer first, input unit, input [63:0] sz, output integer next);
    begin
      expect_eq(req_unit_log[first], unit, "front probe's drive");
      expect_eq(req_lba_log[first], 32'd0, "front probe's LBA");
      next = first + 1;
      if (tail_probed(sz)) begin
        expect_eq(req_unit_log[next], unit, "tail probe's drive");
        expect_eq(req_lba_log[next], 32'(sz / 512) - 32'd1, "tail probe's LBA");
        next = next + 1;
      end
    end
  endtask

  localparam [63:0] SZ_TAIL  = 64'd8192;
  localparam [63:0] SZ_SMALL = 64'd600;

  // ==== STIMULUS ====
  integer n, b;
  reg [63:0] bsz;
  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1;
    for (lat = 1; lat <= 3; lat = lat + 1) begin
      b = nreq;
      @(negedge clk);
      img_mounted = 1; img_size = SZ_SMALL;
      @(negedge clk);
      img_mounted = 0; img_mounted1 = 1; img_size = SZ_TAIL;
      @(negedge clk);
      img_mounted1 = 0;
      settle;
      expect_probes(b, 1'b0, SZ_SMALL, n);
      expect_probes(n, 1'b1, SZ_TAIL, n);
      expect_eq(nreq, n, "requests issued (case 1)");
      expect_eq(mounted, 1, "drive 0 mounted (case 1)");
      expect_eq(capacity, 32'(SZ_SMALL / 512), "drive 0 capacity (case 1)");
      expect_eq(mounted1, 1, "drive 1 mounted (case 1)");
      expect_eq(capacity1, 32'(SZ_TAIL / 512), "drive 1 capacity (case 1)");

      b = nreq;
      @(negedge clk);
      img_mounted = 1; img_size = SZ_TAIL;
      @(negedge clk);
      img_mounted = 0; img_mounted1 = 1; img_size = SZ_SMALL;
      @(negedge clk);
      img_mounted1 = 0;
      settle;
      expect_probes(b, 1'b0, SZ_TAIL, n);
      expect_probes(n, 1'b1, SZ_SMALL, n);
      expect_eq(nreq, n, "requests issued (case 2)");
      expect_eq(capacity, 32'(SZ_TAIL / 512), "drive 0 capacity (case 2)");
      expect_eq(capacity1, 32'(SZ_SMALL / 512), "drive 1 capacity (case 2)");

      b = nreq;
      pulse_mount(1'b1, 1'b0, SZ_SMALL);
      settle;
      expect_probes(b, 1'b0, SZ_SMALL, n);
      expect_eq(nreq, n, "requests issued (case 3)");
      expect_eq(capacity, 32'(SZ_SMALL / 512), "drive 0 capacity (case 3)");
      expect_eq(capacity1, 32'(SZ_SMALL / 512), "drive 1 untouched (case 3)");
      b = nreq;
      pulse_mount(1'b0, 1'b1, SZ_TAIL);
      settle;
      b = nreq;
      pulse_mount(1'b1, 1'b0, SZ_TAIL);
      settle;
      expect_probes(b, 1'b0, SZ_TAIL, n);
      expect_eq(nreq, n, "requests issued (case 3, tail-sized)");
      expect_eq(capacity, 32'(SZ_TAIL / 512), "drive 0 capacity (case 3, tail-sized)");
      pulse_mount(1'b1, 1'b0, SZ_SMALL);
      settle;
      pulse_mount(1'b0, 1'b1, SZ_SMALL);
      settle;
    end

    for (n = 0; n < 4; n = n + 1) begin
      bsz = (n == 0) ? 64'd512 : (n == 1) ? 64'd1024 : (n == 2) ? 64'd1500 : 64'd8448;
      b = nreq;
      pulse_mount(1'b1, 1'b0, bsz);
      settle;
      expect_eq(req_lba_log[b], 32'd0, "boundary: the front probe's LBA");
      if (n == 1) begin
        expect_eq(nreq, b + 2, "boundary: a 1024-byte file gets a front and a tail probe");
        expect_eq(req_lba_log[b + 1], 32'd1, "boundary: the 1024-byte file's tail probe is LBA 1");
      end
      else
        expect_eq(nreq, b + 1, "boundary: a file with no whole sector before a footer gets no tail probe");
      expect_eq(mounted, 1, "boundary: drive 0 mounted");
      expect_eq(capacity, 32'(bsz / 512), "boundary: drive 0 raw capacity floor(size/512)");
    end

    // ==== VERDICT ====
    if (dup_req) fails = fails + 1;
    if (fails == 0) begin
      $display("TB_PC9821_HDD_PROBE_ERR: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_HDD_PROBE_ERR: FAIL (%0d errors)", fails);
  end

endmodule
