// ==== WHAT THIS PROVES ====
// TB_PC9821_BLOCK_SHARE_BWRITE: pc9821_block_share accepts a standalone b_req_write=1 (with b_req_read=0) on both floppy slots B and C, forwards all 256 words from b_buf_rd_data to the slot's sd_buff_din in order, and completes with b_req_done=1 and b_req_error=0; a standalone b_req_write=1 arriving on the same cycle as the slot's img_mounted pulse is killed with b_req_done=1, b_req_error=1 and no host write; combined b_req_read=1 && b_req_write=1 (pc9821_fdd_media's encoding) continues to succeed identically; and simultaneous sd_ack assertions across slots trigger the mutual-exclusion $fatal contract check under +EXPECT_ACK_FATAL. FAIL-FIRST: before the fix, standalone b_req_write=1 with b_req_read=0 is silently dropped by `if (b_req_read && !b_pend)` so b_sd_wr never asserts and b_req_done never fires.

`timescale 1ns / 1ps
`default_nettype none

// ==== DUT ====
module tb_pc9821_block_share_bwrite;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  integer fails = 0;

  localparam integer BLOCKS = 64;

  // Source buffer for B/C writes (1-cycle synchronous read like pc9821_fdd_media's blk[])
  reg  [15:0] tx_buf [0:255];
  wire [ 7:0] b_buf_rd_addr;
  reg  [15:0] b_buf_rd_data = 16'd0;
  always @(posedge clk) b_buf_rd_data <= tx_buf[b_buf_rd_addr];

  reg         a_img_mounted = 0, a_img_readonly = 0;
  reg  [63:0] a_img_size = 0;
  wire        a_mounted, a_readonly;
  wire [31:0] a_capacity;
  reg         a_req_read = 0, a_req_write = 0, a_req_window = 0, a_req_unit = 0;
  reg  [31:0] a_req_lba = 0;
  wire        a_req_done, a_req_error, a_busy;
  wire        a_buf_we;
  wire [ 7:0] a_buf_addr, a_buf_rd_addr;
  wire [15:0] a_buf_data;
  wire [31:0] a_sd_lba;
  wire [ 5:0] a_sd_blk_cnt;
  wire        a_sd_rd, a_sd_wr;
  reg         a_sd_ack = 0;
  wire [15:0] a_sd_buff_din;

  reg         d_img_mounted = 0, d_img_readonly = 0;
  reg  [63:0] d_img_size = 0;
  wire [31:0] d_sd_lba;
  wire [ 5:0] d_sd_blk_cnt;
  wire        d_sd_rd, d_sd_wr;
  reg         d_sd_ack = 0;
  wire [15:0] d_sd_buff_din;

  reg         b_img_mounted = 0, b_img_readonly = 0;
  reg  [63:0] b_img_size = 0;
  reg         b_req_read = 0, b_req_write = 0, b_req_slot = 0;
  reg  [15:0] b_req_lba = 0;
  wire        b_req_done, b_req_error, b_busy;
  wire        b_buf_we;
  wire [ 7:0] b_buf_addr;
  wire [15:0] b_buf_data;
  wire [31:0] b_sd_lba;
  wire [ 5:0] b_sd_blk_cnt;
  wire        b_sd_rd, b_sd_wr;
  reg         b_sd_ack = 0;
  wire [15:0] b_sd_buff_din;

  reg         c_img_mounted = 0, c_img_readonly = 0;
  reg  [63:0] c_img_size = 0;
  wire [31:0] c_sd_lba;
  wire [ 5:0] c_sd_blk_cnt;
  wire        c_sd_rd, c_sd_wr;
  reg         c_sd_ack = 0;
  wire [15:0] c_sd_buff_din;

  reg         sd_buff_wr = 0;
  reg  [12:0] sd_buff_addr = 0;
  reg  [15:0] sd_buff_dout = 0;
  wire [31:0] dbg_hps_cycles;

  pc9821_block_share dut (
      .clk(clk), .rst_n(!reset),
      .a_img_mounted(a_img_mounted), .a_img_readonly(a_img_readonly), .a_img_size(a_img_size),
      .a_mounted(a_mounted), .a_readonly(a_readonly), .a_capacity(a_capacity),
      .a_req_read(a_req_read), .a_req_write(a_req_write), .a_req_lba(a_req_lba),
      .a_req_window(a_req_window), .a_req_unit(a_req_unit),
      .a_req_done(a_req_done), .a_req_error(a_req_error), .a_busy(a_busy),
      .a_buf_we(a_buf_we), .a_buf_addr(a_buf_addr), .a_buf_data(a_buf_data),
      .a_buf_rd_addr(a_buf_rd_addr), .a_buf_rd_data(16'd0),
      .a_sd_lba(a_sd_lba), .a_sd_blk_cnt(a_sd_blk_cnt), .a_sd_rd(a_sd_rd), .a_sd_wr(a_sd_wr),
      .a_sd_ack(a_sd_ack), .a_sd_buff_din(a_sd_buff_din),
      .d_img_mounted(d_img_mounted), .d_img_readonly(d_img_readonly), .d_img_size(d_img_size),
      .d_sd_lba(d_sd_lba), .d_sd_blk_cnt(d_sd_blk_cnt), .d_sd_rd(d_sd_rd), .d_sd_wr(d_sd_wr),
      .d_sd_ack(d_sd_ack), .d_sd_buff_din(d_sd_buff_din),
      .b_img_mounted(b_img_mounted), .b_img_readonly(b_img_readonly), .b_img_size(b_img_size),
      .b_req_read(b_req_read), .b_req_write(b_req_write),
      .b_req_lba(b_req_lba), .b_req_slot(b_req_slot),
      .b_req_done(b_req_done), .b_req_error(b_req_error), .b_busy(b_busy),
      .b_buf_we(b_buf_we), .b_buf_addr(b_buf_addr), .b_buf_data(b_buf_data),
      .b_buf_rd_addr(b_buf_rd_addr), .b_buf_rd_data(b_buf_rd_data),
      .b_sd_lba(b_sd_lba), .b_sd_blk_cnt(b_sd_blk_cnt), .b_sd_rd(b_sd_rd), .b_sd_wr(b_sd_wr),
      .b_sd_ack(b_sd_ack), .b_sd_buff_din(b_sd_buff_din),
      .c_img_mounted(c_img_mounted), .c_img_readonly(c_img_readonly), .c_img_size(c_img_size),
      .c_sd_lba(c_sd_lba), .c_sd_blk_cnt(c_sd_blk_cnt), .c_sd_rd(c_sd_rd), .c_sd_wr(c_sd_wr),
      .c_sd_ack(c_sd_ack), .c_sd_buff_din(c_sd_buff_din),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
      .dbg_hps_cycles(dbg_hps_cycles)
  );

  // ==== Host write responder for slots B and C ====
  reg        host_enable = 1;
  reg        hbusy = 0, hlast = 0, hslot_c = 0;
  reg  [1:0] hph = 0;
  reg [12:0] widx = 0;
  reg [31:0] cap_lba = 0;
  reg [15:0] cap_buf [0:255];
  integer    b_wr_starts = 0, c_wr_starts = 0;
  integer    spurious_rd = 0, spurious_ad_wr = 0;
  integer    cap_words = 0;

  always @(posedge clk) begin
    if (reset) begin
      hbusy <= 1'b0; hlast <= 1'b0; hslot_c <= 1'b0; hph <= 2'd0; widx <= 13'd0;
      b_sd_ack <= 1'b0; c_sd_ack <= 1'b0; sd_buff_addr <= 13'd0;
    end else if (host_enable) begin
      if (a_sd_rd || b_sd_rd || c_sd_rd || d_sd_rd) spurious_rd <= spurious_rd + 1;
      if (a_sd_wr || d_sd_wr) spurious_ad_wr <= spurious_ad_wr + 1;
      if (!hbusy) begin
        if (b_sd_wr) begin
          hbusy <= 1'b1; hslot_c <= 1'b0; b_sd_ack <= 1'b1;
          cap_lba <= b_sd_lba; widx <= 13'd0; hph <= 2'd0; sd_buff_addr <= 13'd0;
          cap_words <= 0; b_wr_starts <= b_wr_starts + 1;
        end else if (c_sd_wr) begin
          hbusy <= 1'b1; hslot_c <= 1'b1; c_sd_ack <= 1'b1;
          cap_lba <= c_sd_lba; widx <= 13'd0; hph <= 2'd0; sd_buff_addr <= 13'd0;
          cap_words <= 0; c_wr_starts <= c_wr_starts + 1;
        end
      end else begin
        if (hlast) begin
          hbusy <= 1'b0; hlast <= 1'b0; b_sd_ack <= 1'b0; c_sd_ack <= 1'b0;
        end else if (hph == 2'd0) begin
          sd_buff_addr <= widx;
          hph <= 2'd1;
        end else if (hph == 2'd1) begin
          hph <= 2'd2;
        end else begin
          cap_buf[widx[7:0]] <= hslot_c ? c_sd_buff_din : b_sd_buff_din;
          cap_words <= cap_words + 1;
          hph <= 2'd0;
          if (widx == 13'd255) hlast <= 1'b1;
          else widx <= widx + 13'd1;
        end
      end
    end
  end

  // ==== CHECKS ====
  integer done_cnt = 0;
  reg     last_err = 0;
  always @(posedge clk) begin
    if (reset) begin
      done_cnt <= 0; last_err <= 1'b0;
    end else if (b_req_done) begin
      done_cnt <= done_cnt + 1;
      last_err <= b_req_error;
    end
  end

  task automatic fill_pattern(input [15:0] seed);
    integer idx;
    begin
      for (idx = 0; idx < 256; idx = idx + 1)
        tx_buf[idx] = seed ^ {idx[7:0], ~idx[7:0]};
    end
  endtask

  task automatic wait_b_done(input integer prev_done, input integer limit,
                             input [8*48-1:0] label);
    integer k;
    begin
      k = 0;
      while ((done_cnt == prev_done) && (k < limit)) begin
        @(negedge clk);
        k = k + 1;
      end
      if (done_cnt == prev_done) begin
        $display("  FAIL: %0s: b_req_done never pulsed within %0d cycles", label, limit);
        fails = fails + 1;
      end
    end
  endtask

  task automatic check_words(input [8*48-1:0] label);
    integer idx, bad;
    begin
      if (cap_words !== 256) begin
        $display("  FAIL: %0s: captured %0d words, expected 256", label, cap_words);
        fails = fails + 1;
      end
      bad = 0;
      for (idx = 0; idx < 256; idx = idx + 1) begin
        if (cap_buf[idx] !== tx_buf[idx]) begin
          if (bad < 4)
            $display("  FAIL: %0s: word %0d got %04x, expected %04x",
                     label, idx, cap_buf[idx], tx_buf[idx]);
          bad = bad + 1;
        end
      end
      if (bad != 0) fails = fails + 1;
    end
  endtask

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_BLOCK_SHARE_BWRITE: watchdog timeout (no verdict reached)");
  end

  integer d0, w0, k;

  initial begin
    repeat (10) @(negedge clk);
    reset = 0;
    repeat (6) @(negedge clk);

    // Mount writable 64-block images on slots B and C
    b_img_size = BLOCKS * 512; b_img_readonly = 1'b0;
    c_img_size = BLOCKS * 512; c_img_readonly = 1'b0;
    @(negedge clk); b_img_mounted = 1'b1; c_img_mounted = 1'b1;
    @(negedge clk); b_img_mounted = 1'b0; c_img_mounted = 1'b0;
    repeat (6) @(negedge clk);

    // ---- Optional negative contract test (+EXPECT_ACK_FATAL) ----
    if ($test$plusargs("EXPECT_ACK_FATAL")) begin
      host_enable = 0;
      @(negedge clk);
      a_sd_ack = 1'b1;
      b_sd_ack = 1'b1;
      repeat (4) @(negedge clk);
      $fatal(1, "TB_PC9821_BLOCK_SHARE_BWRITE: FAIL - concurrent a_sd_ack & b_sd_ack did not trigger $fatal");
    end

    // ---- T1: standalone b_req_write=1 with b_req_read=0 on slot B ----
    fill_pattern(16'hB107);
    d0 = done_cnt;
    w0 = b_wr_starts;
    @(negedge clk);
    b_req_slot  = 1'b0;
    b_req_lba   = 16'd7;
    b_req_read  = 1'b0;
    b_req_write = 1'b1;
    @(negedge clk);
    b_req_write = 1'b0;
    wait_b_done(d0, 5000, "T1 standalone b_req_write slot B");
    if (done_cnt != d0 + 1) begin
      $display("  FAIL: T1 expected 1 done pulse, got %0d", done_cnt - d0);
      fails = fails + 1;
    end
    if (last_err !== 1'b0) begin
      $display("  FAIL: T1 unexpected b_req_error=1");
      fails = fails + 1;
    end
    if (b_wr_starts != w0 + 1) begin
      $display("  FAIL: T1 b_sd_wr asserted %0d time(s), expected 1", b_wr_starts - w0);
      fails = fails + 1;
    end
    if (cap_lba !== 32'd7) begin
      $display("  FAIL: T1 b_sd_lba got %0d, expected 7", cap_lba);
      fails = fails + 1;
    end
    check_words("T1 standalone b_req_write slot B");
    repeat (6) @(negedge clk);

    // ---- T2: standalone b_req_write=1 with b_req_read=0 on slot C ----
    fill_pattern(16'hC20B);
    d0 = done_cnt;
    w0 = c_wr_starts;
    @(negedge clk);
    b_req_slot  = 1'b1;
    b_req_lba   = 16'd11;
    b_req_read  = 1'b0;
    b_req_write = 1'b1;
    @(negedge clk);
    b_req_write = 1'b0;
    wait_b_done(d0, 5000, "T2 standalone b_req_write slot C");
    if (last_err !== 1'b0) begin
      $display("  FAIL: T2 unexpected b_req_error=1");
      fails = fails + 1;
    end
    if (c_wr_starts != w0 + 1) begin
      $display("  FAIL: T2 c_sd_wr asserted %0d time(s), expected 1", c_wr_starts - w0);
      fails = fails + 1;
    end
    if (cap_lba !== 32'd11) begin
      $display("  FAIL: T2 c_sd_lba got %0d, expected 11", cap_lba);
      fails = fails + 1;
    end
    check_words("T2 standalone b_req_write slot C");
    repeat (6) @(negedge clk);

    // ---- T3: standalone b_req_write=1 coincident with b_img_mounted (kill path) ----
    fill_pattern(16'hDEAD);
    d0 = done_cnt;
    w0 = b_wr_starts;
    @(negedge clk);
    b_req_slot    = 1'b0;
    b_req_lba     = 16'd9;
    b_req_read    = 1'b0;
    b_req_write   = 1'b1;
    b_img_mounted = 1'b1;
    @(negedge clk);
    b_req_write   = 1'b0;
    b_img_mounted = 1'b0;
    wait_b_done(d0, 5000, "T3 standalone b_req_write kill on mount");
    if (last_err !== 1'b1) begin
      $display("  FAIL: T3 expected b_req_error=1 on mount-coincident write, got %0b", last_err);
      fails = fails + 1;
    end
    repeat (20) @(negedge clk);
    if (b_wr_starts != w0) begin
      $display("  FAIL: T3 b_sd_wr fired %0d time(s) despite coincident mount kill",
               b_wr_starts - w0);
      fails = fails + 1;
    end

    // ---- T4: combined b_req_read=1 && b_req_write=1 (pc9821_fdd_media encoding) ----
    fill_pattern(16'h5A0F);
    d0 = done_cnt;
    w0 = b_wr_starts;
    @(negedge clk);
    b_req_slot  = 1'b0;
    b_req_lba   = 16'd15;
    b_req_read  = 1'b1;
    b_req_write = 1'b1;
    k = 0;
    while (!b_busy && (k < 200)) begin @(negedge clk); k = k + 1; end
    b_req_read  = 1'b0;
    b_req_write = 1'b0;
    wait_b_done(d0, 5000, "T4 combined b_req_read && b_req_write");
    if (last_err !== 1'b0) begin
      $display("  FAIL: T4 unexpected b_req_error=1");
      fails = fails + 1;
    end
    if (b_wr_starts != w0 + 1) begin
      $display("  FAIL: T4 b_sd_wr asserted %0d time(s), expected 1", b_wr_starts - w0);
      fails = fails + 1;
    end
    if (cap_lba !== 32'd15) begin
      $display("  FAIL: T4 b_sd_lba got %0d, expected 15", cap_lba);
      fails = fails + 1;
    end
    check_words("T4 combined b_req_read && b_req_write");

    if (spurious_rd != 0) begin
      $display("  FAIL: unexpected sd_rd asserted %0d cycle(s)", spurious_rd);
      fails = fails + 1;
    end
    if (spurious_ad_wr != 0) begin
      $display("  FAIL: unexpected a_sd_wr/d_sd_wr asserted %0d cycle(s)", spurious_ad_wr);
      fails = fails + 1;
    end

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_BLOCK_SHARE_BWRITE: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_BLOCK_SHARE_BWRITE: FAIL (%0d failures)", fails);
    end
  end

endmodule

`default_nettype wire
