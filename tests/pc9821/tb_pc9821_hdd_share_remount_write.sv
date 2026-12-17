// ==== WHAT THIS PROVES ====
// TB_PC9821_HDD_SHARE_REMOUNT_WRITE: a hard-disk write still in pc9821_block_share's queue when its drive's image is replaced never reaches the replacement image: with the shared engine held by a floppy read, a write to unit 0 (and to unit 1) queued behind it and the drive remounted with another image, the host takes no sd_wr on that drive's slot and the request is answered with exactly one a_req_done carrying a_req_error, as the floppy side's withdrawn write and the eject arm answer; the same holds for an ejected drive, and for a write on an idle engine whose remount lands 0 to 6 cycles after the request, with the engine still loaded for that drive and after a floppy transfer (through the take, the grant, the metadata cycle and the engine's request cycle); a remount of the OTHER drive, queued or 0 to 6 cycles after the request, leaves the write to land on its own slot without an error; a floppy write with a hard disk remounted 0 to 6 cycles after it lands on its slot without an error and the disk side is answered nothing; and a write issued after the remount lands on the new image without an error. FAIL-FIRST: the disk side had no withdrawal, so the queued write was granted after the mount and the host took its sd_wr on the new image with no error.

`timescale 1ns / 1ps

module tb_pc9821_hdd_share_remount_write;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  integer fails = 0;

  // ==== DUT ====
  reg        a_img_mounted = 0, d_img_mounted = 0, b_img_mounted = 0;
  reg [63:0] a_img_size = 0, d_img_size = 0, b_img_size = 0;
  reg        a_req_read = 0, a_req_write = 0, a_req_unit = 0;
  reg [31:0] a_req_lba = 0;
  reg        b_req_read = 0, b_req_write = 0;
  reg [15:0] b_req_lba = 0;

  reg        a_sd_ack = 0, d_sd_ack = 0, b_sd_ack = 0, c_sd_ack = 0, sd_buff_wr = 0;
  reg [12:0] sd_buff_addr = 0;
  reg [15:0] sd_buff_dout = 0;

  wire        a_req_done, a_req_error, a_busy, b_req_done, b_req_error, b_busy;
  wire        a_sd_rd, a_sd_wr, d_sd_rd, d_sd_wr, b_sd_rd, b_sd_wr, c_sd_rd, c_sd_wr;
  wire [5:0]  a_sd_blk_cnt, d_sd_blk_cnt, b_sd_blk_cnt, c_sd_blk_cnt;
  /* verilator lint_off UNUSEDSIGNAL */
  wire        a_mounted, a_readonly, a_buf_we, b_buf_we;
  wire [31:0] a_capacity, a_sd_lba, d_sd_lba, b_sd_lba, c_sd_lba, dbg_hps;
  wire [7:0]  a_buf_addr, a_buf_rd_addr, b_buf_addr, b_buf_rd_addr;
  wire [15:0] a_buf_data, b_buf_data, a_din, d_din, b_din, c_din;
  /* verilator lint_on UNUSEDSIGNAL */

  pc9821_block_share dut (
      .clk(clk), .rst_n(!reset),
      .a_img_mounted(a_img_mounted), .a_img_readonly(1'b0), .a_img_size(a_img_size),
      .a_mounted(a_mounted), .a_readonly(a_readonly), .a_capacity(a_capacity),
      .a_req_read(a_req_read), .a_req_write(a_req_write), .a_req_lba(a_req_lba),
      .a_req_window(1'b1), .a_req_unit(a_req_unit),
      .a_req_done(a_req_done), .a_req_error(a_req_error), .a_busy(a_busy),
      .a_buf_we(a_buf_we), .a_buf_addr(a_buf_addr), .a_buf_data(a_buf_data),
      .a_buf_rd_addr(a_buf_rd_addr), .a_buf_rd_data(16'h1234),
      .a_sd_lba(a_sd_lba), .a_sd_blk_cnt(a_sd_blk_cnt), .a_sd_rd(a_sd_rd), .a_sd_wr(a_sd_wr),
      .a_sd_ack(a_sd_ack), .a_sd_buff_din(a_din),
      .d_img_mounted(d_img_mounted), .d_img_readonly(1'b0), .d_img_size(d_img_size),
      .d_sd_lba(d_sd_lba), .d_sd_blk_cnt(d_sd_blk_cnt), .d_sd_rd(d_sd_rd), .d_sd_wr(d_sd_wr),
      .d_sd_ack(d_sd_ack), .d_sd_buff_din(d_din),
      .b_img_mounted(b_img_mounted), .b_img_readonly(1'b0), .b_img_size(b_img_size),
      .b_req_read(b_req_read), .b_req_write(b_req_write), .b_req_lba(b_req_lba), .b_req_slot(1'b0),
      .b_req_done(b_req_done), .b_req_error(b_req_error), .b_busy(b_busy),
      .b_buf_we(b_buf_we), .b_buf_addr(b_buf_addr), .b_buf_data(b_buf_data),
      .b_buf_rd_addr(b_buf_rd_addr), .b_buf_rd_data(16'h5678),
      .b_sd_lba(b_sd_lba), .b_sd_blk_cnt(b_sd_blk_cnt), .b_sd_rd(b_sd_rd), .b_sd_wr(b_sd_wr),
      .b_sd_ack(b_sd_ack), .b_sd_buff_din(b_din),
      .c_img_mounted(1'b0), .c_img_readonly(1'b0), .c_img_size(64'd0),
      .c_sd_lba(c_sd_lba), .c_sd_blk_cnt(c_sd_blk_cnt), .c_sd_rd(c_sd_rd), .c_sd_wr(c_sd_wr),
      .c_sd_ack(c_sd_ack), .c_sd_buff_din(c_din),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
      .dbg_hps_cycles(dbg_hps));

  // ==== the host (hps_io): takes a slot's request after HOST_LAT cycles; hold_b keeps the floppy's waiting ====
  localparam integer HOST_LAT = 12;
  reg        hold_b = 0;
  reg        hbusy = 0, hwrite = 0, hlast = 0;
  reg [1:0]  hslot = 0;
  reg [12:0] widx = 0, wtotal = 0;
  integer    hwait = 0;
  // A slot's image generation counts its mount pulses; a write taken is filed under the generation it lands in.
  integer    gen_a = 0, gen_d = 0, wr_b = 0;
  localparam integer N_GEN = 64;
  integer    wr_a_gen [0:N_GEN-1];
  integer    wr_d_gen [0:N_GEN-1];
  integer    gi;
  initial for (gi = 0; gi < N_GEN; gi = gi + 1) begin wr_a_gen[gi] = 0; wr_d_gen[gi] = 0; end
  always @(posedge clk)
    if (gen_a >= N_GEN || gen_d >= N_GEN)
      $fatal(1, "TB_PC9821_HDD_SHARE_REMOUNT_WRITE: FAIL (a mount generation reached the N_GEN counters' end)");

  wire req_a = a_sd_rd || a_sd_wr;
  wire req_d = d_sd_rd || d_sd_wr;
  wire req_b = b_sd_rd || b_sd_wr;
  wire req_c = c_sd_rd || c_sd_wr;
  wire req_any = req_a || req_d || (req_b && !hold_b) || req_c;

  always @(posedge clk) begin
    if (reset) begin
      hbusy <= 0; a_sd_ack <= 0; d_sd_ack <= 0; b_sd_ack <= 0; c_sd_ack <= 0;
      sd_buff_wr <= 0; hwait <= 0;
    end else if (!hbusy) begin
      sd_buff_wr <= 0;
      if (!req_any) hwait <= 0;
      else if (hwait < HOST_LAT) hwait <= hwait + 1;
      else begin
        hwait  <= 0;
        hbusy  <= 1;
        hlast  <= 0;
        widx   <= 0;
        hslot  <= req_a ? 2'd0 : req_d ? 2'd1 : req_b ? 2'd2 : 2'd3;
        hwrite <= req_a ? a_sd_wr : req_d ? d_sd_wr : req_b ? b_sd_wr : c_sd_wr;
        a_sd_ack <= req_a;
        d_sd_ack <= !req_a && req_d;
        b_sd_ack <= !req_a && !req_d && req_b;
        c_sd_ack <= !req_a && !req_d && !req_b && req_c;
        wtotal <= ({7'd0, req_a ? a_sd_blk_cnt : req_d ? d_sd_blk_cnt :
                          req_b ? b_sd_blk_cnt : c_sd_blk_cnt} + 13'd1) * 13'd256 - 13'd1;
        if (req_a && a_sd_wr) wr_a_gen[gen_a] <= wr_a_gen[gen_a] + 1;
        if (!req_a && req_d && d_sd_wr) wr_d_gen[gen_d] <= wr_d_gen[gen_d] + 1;
        if (!req_a && !req_d && req_b && b_sd_wr) wr_b <= wr_b + 1;
      end
    end else begin
      sd_buff_wr   <= !hwrite;
      sd_buff_addr <= widx;
      sd_buff_dout <= {3'd0, widx};
      if (hlast) begin
        hbusy <= 0; sd_buff_wr <= 0;
        a_sd_ack <= 0; d_sd_ack <= 0; b_sd_ack <= 0; c_sd_ack <= 0;
      end else if (widx == wtotal) hlast <= 1;
      else widx <= widx + 13'd1;
    end
  end

  // ==== CHECKS ====
  integer a_done, a_err, b_done, b_err;
  always @(posedge clk) begin
    if (reset) begin a_done <= 0; a_err <= 0; b_done <= 0; b_err <= 0; end
    if (a_req_done) begin a_done <= a_done + 1; if (a_req_error) a_err <= a_err + 1; end
    if (b_req_done) begin b_done <= b_done + 1; if (b_req_error) b_err <= b_err + 1; end
  end

  integer wd;
  initial begin
    for (wd = 0; wd < 400000; wd = wd + 1) @(posedge clk);
    $fatal(1, "TB_PC9821_HDD_SHARE_REMOUNT_WRITE: watchdog timeout");
  end

  task automatic settle(input integer n);
    integer i;
    begin for (i = 0; i < n; i = i + 1) @(negedge clk); end
  endtask

  task automatic mount(input unit, input [63:0] sz);
    begin
      if (unit) begin d_img_mounted = 1; d_img_size = sz; gen_d = gen_d + 1; end
      else      begin a_img_mounted = 1; a_img_size = sz; gen_a = gen_a + 1; end
      @(negedge clk);
      a_img_mounted = 0; d_img_mounted = 0;
    end
  endtask

  task automatic mount_b;
    begin
      b_img_mounted = 1; b_img_size = 64'd8192;
      @(negedge clk);
      b_img_mounted = 0;
    end
  endtask

  task automatic disk_write(input unit);
    begin
      a_req_write = 1; a_req_unit = unit; a_req_lba = 32'd5;
      @(negedge clk);
      a_req_write = 0;
    end
  endtask

  // The floppy asks with a level held until b_busy takes it (pc9821_fdd_media).
  task automatic floppy_read_held;
    integer k;
    begin
      hold_b = 1;
      b_req_lba = 16'd2; b_req_read = 1;
      k = 0;
      while (!b_busy && k < 50) begin @(negedge clk); k = k + 1; end
      @(negedge clk);
      b_req_read = 0;
      while (!b_sd_rd && k < 100) begin @(negedge clk); k = k + 1; end
      if (!b_sd_rd) begin
        $display("  FAIL: the floppy read never reached its slot");
        fails = fails + 1;
      end
    end
  endtask

  task automatic expect_i(input integer got, input integer want, input [8*72-1:0] what);
    begin
      if (got !== want) begin
        $display("  FAIL: %0s: got %0d, want %0d", what, got, want);
        fails = fails + 1;
      end
    end
  endtask

  // ==== STIMULUS ====
  integer d0, e0, bd0, be0, f0, k, unit, ga, gd, other, pass, w0;
  reg [63:0] sz;
  initial begin
    settle(4);
    reset = 0;
    settle(2);
    mount(1'b0, 64'd65536); mount(1'b1, 64'd65536); mount_b;
    settle(8);

    // R1: the engine held by a floppy read, a disk write queued behind it, its drive remounted or ejected.
    for (k = 0; k < 6; k = k + 1) begin
      unit  = k % 2;
      other = (k >= 4);
      sz    = (k == 2 || k == 3) ? 64'd0 : 64'd32768;
      d0 = a_done; e0 = a_err; bd0 = b_done; be0 = b_err; f0 = fails;
      floppy_read_held;
      disk_write(unit[0]);
      settle(4);
      mount(other ? !unit[0] : unit[0], sz);
      ga = gen_a; gd = gen_d;
      settle(4);
      hold_b = 0;
      settle(1600);
      expect_i(b_done - bd0, 1, "R1 the floppy read completes");
      expect_i(b_err - be0, 0, "R1 the floppy read has no error");
      expect_i(a_done - d0, 1, "R1 the queued disk write is answered once");
      if (other) begin
        expect_i(a_err - e0, 0, "R1 a write across the OTHER drive's mount has no error");
        expect_i(unit ? wr_d_gen[gd] : wr_a_gen[ga], 1, "R1 a write across the OTHER drive's mount lands");
      end else begin
        expect_i(a_err - e0, 1, "R1 the queued write across its drive's mount errs");
        expect_i(unit ? wr_d_gen[gd] : wr_a_gen[ga], 0, "R1 no host write on the replacement image");
      end
      if (sz == 64'd0) begin mount(unit[0], 64'd65536); settle(8); end
      if (fails != f0) $display("  (R1 case %0d: unit %0d other %0d size %0d)", k, unit, other, sz);
    end

    // R2: an idle engine; the remount lands 0..6 cycles after the write is presented, first with the engine
    // still loaded for this drive (the grant goes straight to the request), then after a floppy read (the grant loads metadata first).
    for (pass = 0; pass < 2; pass = pass + 1)
      for (k = 0; k <= 6; k = k + 1) begin
        if (pass == 1) begin
          floppy_read_held;
          hold_b = 0;
          settle(1600);
        end
        d0 = a_done; e0 = a_err; f0 = fails;
        a_req_write = 1; a_req_unit = pass[0]; a_req_lba = 32'd7;
        if (k == 0) begin
          if (pass == 1) begin d_img_mounted = 1; d_img_size = 64'd32768; gen_d = gen_d + 1; end
          else           begin a_img_mounted = 1; a_img_size = 64'd32768; gen_a = gen_a + 1; end
          @(negedge clk);
          a_req_write = 0; a_img_mounted = 0; d_img_mounted = 0;
        end else begin
          @(negedge clk);
          a_req_write = 0;
          settle(k - 1);
          mount(pass[0], 64'd32768);
        end
        ga = gen_a; gd = gen_d;
        settle(600);
        expect_i(a_done - d0, 1, "R2 the write is answered once");
        expect_i(a_err - e0, 1, "R2 the write across its drive's mount errs");
        expect_i(pass ? wr_d_gen[gd] : wr_a_gen[ga], 0, "R2 no host write on the replacement image");
        if (fails != f0) $display("  (R2 pass %0d offset %0d)", pass, k);
      end

    // R4: the OTHER drive remounted 0..6 cycles after a write, through the same take, grant, metadata and request cycles:
    // the write lands on its own drive with no error.
    for (pass = 0; pass < 2; pass = pass + 1)
      for (k = 0; k <= 6; k = k + 1) begin
        if (pass == 1) begin
          floppy_read_held;
          hold_b = 0;
          settle(1600);
        end
        d0 = a_done; e0 = a_err; f0 = fails;
        ga = gen_a; gd = gen_d; w0 = pass ? wr_d_gen[gd] : wr_a_gen[ga];
        a_req_write = 1; a_req_unit = pass[0]; a_req_lba = 32'd7;
        if (k == 0) begin
          if (pass == 1) begin a_img_mounted = 1; a_img_size = 64'd32768; gen_a = gen_a + 1; end
          else           begin d_img_mounted = 1; d_img_size = 64'd32768; gen_d = gen_d + 1; end
          @(negedge clk);
          a_req_write = 0; a_img_mounted = 0; d_img_mounted = 0;
        end else begin
          @(negedge clk);
          a_req_write = 0;
          settle(k - 1);
          mount(!pass[0], 64'd32768);
        end
        settle(600);
        expect_i(a_done - d0, 1, "R4 the write is answered once");
        expect_i(a_err - e0, 0, "R4 a write across the OTHER drive's mount has no error");
        expect_i((pass ? wr_d_gen[gd] : wr_a_gen[ga]) - w0, 1, "R4 the write lands on its own drive");
        if (fails != f0) $display("  (R4 pass %0d offset %0d)", pass, k);
      end

    // R5: a floppy write with a disk drive remounted 0..6 cycles after it: the floppy write lands on its slot with no
    // error and the disk side is answered nothing; first after a disk write (the grant loads metadata), then after a floppy read.
    for (pass = 0; pass < 2; pass = pass + 1)
      for (k = 0; k <= 6; k = k + 1) begin
        if (pass == 0) begin disk_write(1'b0); settle(600); end
        else begin floppy_read_held; hold_b = 0; settle(1600); end
        d0 = a_done; bd0 = b_done; be0 = b_err; f0 = fails; w0 = wr_b;
        b_req_lba = 16'd3; b_req_read = 1; b_req_write = 1;
        if (k == 0) begin
          a_img_mounted = 1; a_img_size = 64'd32768; gen_a = gen_a + 1;
          @(negedge clk);
          b_req_read = 0; b_req_write = 0; a_img_mounted = 0;
        end else begin
          @(negedge clk);
          b_req_read = 0; b_req_write = 0;
          settle(k - 1);
          mount(1'b0, 64'd32768);
        end
        settle(1600);
        expect_i(b_done - bd0, 1, "R5 the floppy write is answered once");
        expect_i(b_err - be0, 0, "R5 the floppy write across a disk mount has no error");
        expect_i(wr_b - w0, 1, "R5 the floppy write lands on its slot");
        expect_i(a_done - d0, 0, "R5 the disk side is answered nothing");
        if (fails != f0) $display("  (R5 pass %0d offset %0d)", pass, k);
      end

    // R3: a write issued after the remount lands on the new image.
    d0 = a_done; e0 = a_err; ga = gen_a;
    disk_write(1'b0);
    settle(600);
    expect_i(a_done - d0, 1, "R3 the next write is answered once");
    expect_i(a_err - e0, 0, "R3 the next write has no error");
    expect_i(wr_a_gen[ga], 1, "R3 the next write lands on the new image");

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_HDD_SHARE_REMOUNT_WRITE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_HDD_SHARE_REMOUNT_WRITE: FAIL (%0d errors)", fails);
  end

endmodule
