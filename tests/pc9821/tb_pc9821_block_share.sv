// ==== WHAT THIS PROVES ====
// TB_PC9821_BLOCK_SHARE: The hard disk and the floppy share ONE pc9821_block_io engine instead of owning one each, and this bench pins what that changes: a request presented while the engine is serving the other device is QUEUED and completed rather than dropped (the disk asks with a one-cycle pulse, the floppy with a level held until b_busy takes it, both modelled from their own sources), each device receives exactly its own image's 256 words per block in order and nothing else or extra (also while hps_io streams ANOTHER slot's transfer as the request waits for its own acknowledge), only one slot's request ever reaches the host, and neither device can hold the engine for more than a few consecutive transfers. Both images deliberately overlap in LBA space (both devices read blocks 0..7 contended) and the window phase has the floppy read blocks the disk just cached into its read-ahead window (only the disk has one: the floppy is served one block per handshake and caches nothing), so a wrong-slot fetch or a stale window hit is a byte mismatch named by block and word - while the DISK's own window must SURVIVE the floppy's hand-over, so a disk block inside the burst it just fetched is replayed from the window with no host handshake at all (the bench FAILS at one handshake there while a hand-over still flushed the window). FAIL-FIRST: with the queue removed (the named noqueue variant) the request presented while the other device owns the engine is dropped and the phase reports sent/received counts. A disk request presented while the floppy's transfer holds the engine is queued and served next, four times in a row, not dropped.

`timescale 1ns / 1ps

module tb_pc9821_block_share;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  integer fails = 0;

  // ==== two overlapping 64-block images ====
  localparam [7:0] MED_A = 8'hA5;
  localparam [7:0] MED_B = 8'h5A;
  localparam integer BLOCKS = 64;

  function automatic [15:0] img_a_word(input [31:0] lba, input [7:0] w);
    begin img_a_word = {lba[7:0] ^ MED_A, w}; end
  endfunction

  function automatic [15:0] img_b_word(input [31:0] lba, input [7:0] w);
    begin img_b_word = {lba[7:0] ^ MED_B, w}; end
  endfunction

  // ==== DUT ====
  reg        a_sd_ack = 0, b_sd_ack = 0, sd_buff_wr = 0;
  reg [12:0] sd_buff_addr = 0;
  reg [15:0] sd_buff_dout = 0;
  wire [31:0] a_sd_lba, b_sd_lba;
  wire        a_sd_rd, a_sd_wr, b_sd_rd, b_sd_wr;
  wire [5:0]  a_sd_blk_cnt, b_sd_blk_cnt;

  reg [12:0] widx, wtotal;
  reg [31:0] hlba;
  reg        hbusy, hlast, hslot;
  integer    foreign_req = 0;
  integer    foreign_done;
  reg        hforeign;

  always @(posedge clk) begin
    if (reset) begin
      a_sd_ack <= 1'b0; b_sd_ack <= 1'b0; sd_buff_wr <= 1'b0;
      hbusy <= 1'b0; hlast <= 1'b0; hslot <= 1'b0; widx <= 13'd0;
      hforeign <= 1'b0; foreign_done <= 0;
    end else if (!hbusy && (foreign_done != foreign_req) && !hforeign) begin
      hbusy <= 1'b1; hforeign <= 1'b1; widx <= 13'd0; wtotal <= 13'd1023;
      a_sd_ack <= 1'b0; b_sd_ack <= 1'b0;
    end else if (!hbusy) begin
      sd_buff_wr <= 1'b0;
      if (a_sd_rd || b_sd_rd) begin
        hbusy     <= 1'b1;
        hslot     <= b_sd_rd;
        a_sd_ack  <= a_sd_rd;
        b_sd_ack  <= b_sd_rd;
        widx      <= 13'd0;
        hlba      <= b_sd_rd ? b_sd_lba : a_sd_lba;
        wtotal    <= ({7'd0, (b_sd_rd ? b_sd_blk_cnt : a_sd_blk_cnt)} + 13'd1) * 13'd256
                     - 13'd1;
      end
    end else begin
      sd_buff_wr   <= 1'b1;
      sd_buff_addr <= widx;
      sd_buff_dout <= hforeign ? (16'hCD00 | {8'd0, widx[7:0]}) :
                      hslot ? img_b_word(hlba + {19'd0, widx[12:8]}, widx[7:0])
                            : img_a_word(hlba + {19'd0, widx[12:8]}, widx[7:0]);
      if (hlast) begin
        if (hforeign) begin hforeign <= 1'b0; foreign_done <= foreign_done + 1; end
        hbusy      <= 1'b0;
        a_sd_ack   <= 1'b0;
        b_sd_ack   <= 1'b0;
        sd_buff_wr <= 1'b0;
        hlast      <= 1'b0;
      end else if (widx == wtotal) begin
        hlast <= 1'b1;
      end else begin
        widx <= widx + 13'd1;
      end
    end
  end

  // ==== the two requesters, each its own device's contract ====
  reg        a_req_read = 0, a_req_write = 0;
  reg [31:0] a_req_lba = 0;
  wire       a_req_done, a_req_error, a_busy;
  wire       a_buf_we;
  wire [ 7:0] a_buf_addr;
  wire [15:0] a_buf_data;
  wire [ 7:0] a_buf_rd_addr;
  reg  [15:0] a_buf_rd_data = 0;

  reg        b_req_read = 0;
  reg [15:0] b_req_lba = 0;
  wire       b_req_done, b_req_error, b_busy;
  wire       b_buf_we;
  wire [ 7:0] b_buf_addr;
  wire [15:0] b_buf_data;

  reg a_img_mounted = 0, b_img_mounted = 0, img_readonly = 1;
  reg [63:0] a_img_size = 0, b_img_size = 0;
  wire a_mounted, a_readonly, a_capacity_unused, b_sd_din_unused, a_sd_din_unused;
  wire [31:0] a_capacity;
  wire [31:0] dbg_hps_unused;

  pc9821_block_share dut (

      .clk(clk), .rst_n(!reset),

      .a_img_mounted(a_img_mounted), .a_img_readonly(img_readonly), .a_img_size(a_img_size),
      .a_mounted(a_mounted), .a_readonly(a_readonly), .a_capacity(a_capacity),
      .a_req_read(a_req_read), .a_req_write(a_req_write), .a_req_lba(a_req_lba),
      .a_req_window(1'b1),
      .a_req_done(a_req_done), .a_req_error(a_req_error), .a_busy(a_busy),
      .a_buf_we(a_buf_we), .a_buf_addr(a_buf_addr), .a_buf_data(a_buf_data),
      .a_buf_rd_addr(a_buf_rd_addr), .a_buf_rd_data(a_buf_rd_data),
      .a_sd_lba(a_sd_lba), .a_sd_blk_cnt(a_sd_blk_cnt), .a_sd_rd(a_sd_rd), .a_sd_wr(a_sd_wr),
      .a_sd_ack(a_sd_ack), .a_sd_buff_din(a_sd_din_unused),

      .b_img_mounted(b_img_mounted), .b_img_readonly(img_readonly), .b_img_size(b_img_size),
      .b_req_read(b_req_read), .b_req_lba(b_req_lba),
      .b_req_done(b_req_done), .b_req_error(b_req_error), .b_busy(b_busy),
      .b_buf_we(b_buf_we), .b_buf_addr(b_buf_addr), .b_buf_data(b_buf_data),
      .b_sd_lba(b_sd_lba), .b_sd_blk_cnt(b_sd_blk_cnt), .b_sd_rd(b_sd_rd), .b_sd_wr(b_sd_wr),
      .b_sd_ack(b_sd_ack), .b_sd_buff_din(b_sd_din_unused),

      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),

      .dbg_hps_cycles(dbg_hps_unused)
  );

  // ==== CHECKS ====
  integer a_sent = 0, a_got = 0, a_err = 0;
  integer b_sent = 0, b_got = 0, b_err = 0;
  integer a_words = 0, b_words = 0;
  reg [31:0] a_exp_lba = 0, b_exp_lba = 0;
  integer a_bad_addr = 0, b_bad_addr = 0, a_bad_data = 0, b_bad_data = 0;
  integer both_rd = 0;
  integer a_run = 0, b_run = 0;
  integer a_max_run = 0, b_max_run = 0;

  always @(posedge clk) begin
    if (a_req_done) begin
      a_got <= a_got + 1;
      if (a_words !== 256) begin
        $display("  FAIL: A received %0d words for one block, expected 256 (block %0d)",
                 a_words, a_exp_lba);
        fails <= fails + 1;
      end
      if (a_req_error) a_err <= a_err + 1;
      a_words <= 0;
      a_run   <= a_run + 1;
      b_run   <= 0;
      if (a_run + 1 > a_max_run) a_max_run <= a_run + 1;
    end
  end

  always @(posedge clk) begin
    if (b_req_done) begin
      b_got <= b_got + 1;
      if (b_words !== 256) begin
        $display("  FAIL: B received %0d words for one block, expected 256 (block %0d)",
                 b_words, b_exp_lba);
        fails <= fails + 1;
      end
      if (b_req_error) b_err <= b_err + 1;
      b_words <= 0;
      b_run   <= b_run + 1;
      a_run   <= 0;
      if (b_run + 1 > b_max_run) b_max_run <= b_run + 1;
    end
  end

  always @(posedge clk) if (a_buf_we) begin
    if (a_buf_addr !== a_words[7:0]) a_bad_addr <= a_bad_addr + 1;
    if (a_buf_data !== img_a_word(a_exp_lba, a_buf_addr)) begin
      if (a_bad_data == 0)
        $display("  FAIL: A block %0d word %0d: got %04x, expected %04x",
                 a_exp_lba, a_buf_addr, a_buf_data, img_a_word(a_exp_lba, a_buf_addr));
      a_bad_data <= a_bad_data + 1;
    end
    a_words <= a_words + 1;
  end

  always @(posedge clk) if (b_buf_we) begin
    if (b_buf_addr !== b_words[7:0]) b_bad_addr <= b_bad_addr + 1;
    if (b_buf_data !== img_b_word(b_exp_lba, b_buf_addr)) begin
      if (b_bad_data == 0)
        $display("  FAIL: B block %0d word %0d: got %04x, expected %04x",
                 b_exp_lba, b_buf_addr, b_buf_data, img_b_word(b_exp_lba, b_buf_addr));
      b_bad_data <= b_bad_data + 1;
    end
    b_words <= b_words + 1;
  end

  always @(posedge clk)
    if (!reset && (a_sd_rd || a_sd_wr) && (b_sd_rd || b_sd_wr)) both_rd <= both_rd + 1;

  integer a_host_reqs = 0, a_host_base = 0;

  integer a_worst_wait = 0, b_worst_wait = 0;
  reg a_sd_rd_q = 1'b0;
  always @(posedge clk) begin
    a_sd_rd_q <= a_sd_rd;
    if (!reset && a_sd_rd && !a_sd_rd_q) a_host_reqs <= a_host_reqs + 1;
  end

  integer k7;
  // ==== the sequences ====
  task automatic a_issue(input [31:0] lba);
    begin
      a_req_lba = lba; a_exp_lba = lba; a_words = 0;
      @(negedge clk); a_req_read = 1;
      @(negedge clk); a_req_read = 0;
      a_sent = a_sent + 1;
    end
  endtask

  task automatic a_wait(input integer limit);
    integer k;
    begin
      k = 0;
      while (!a_req_done && k < limit) begin @(negedge clk); k = k + 1; end
      if (!a_req_done) begin
        $display("  FAIL: A's request for block %0d never completed (%0d cycles)",
                 a_exp_lba, limit);
        fails = fails + 1;
      end
      if (k > a_worst_wait) a_worst_wait = k;
      @(negedge clk);
    end
  endtask

  task automatic b_issue(input [15:0] lba);
    begin
      b_req_lba = lba; b_exp_lba = lba; b_words = 0;
      @(negedge clk); b_req_read = 1;
      b_sent = b_sent + 1;
    end
  endtask

  task automatic b_wait(input integer limit);
    integer k;
    begin
      k = 0;
      while (!b_req_done && k < limit) begin
        @(negedge clk); k = k + 1;
        if (b_busy) b_req_read = 0;
      end
      if (!b_req_done) begin
        $display("  FAIL: B's request for block %0d never completed (%0d cycles)",
                 b_exp_lba, limit);
        fails = fails + 1;
      end
      if (k > b_worst_wait) b_worst_wait = k;
      b_req_read = 0;
      @(negedge clk);
    end
  endtask

  task automatic check_counts(input [8*48-1:0] what);
    begin
      if (a_sent !== a_got) begin
        $display("  FAIL: %0s: A issued %0d request(s) and received %0d completion(s)",
                 what, a_sent, a_got);
        fails = fails + 1;
      end
      if (b_sent !== b_got) begin
        $display("  FAIL: %0s: B issued %0d request(s) and received %0d completion(s)",
                 what, b_sent, b_got);
        fails = fails + 1;
      end
    end
  endtask

  integer i;

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_BLOCK_SHARE: watchdog timeout (no verdict reached)");
  end

  initial begin
    repeat (20) @(negedge clk);
    reset = 0;
    repeat (10) @(negedge clk);

    a_img_size = BLOCKS * 512; b_img_size = BLOCKS * 512;
    @(negedge clk); a_img_mounted = 1; b_img_mounted = 1;
    @(negedge clk); a_img_mounted = 0; b_img_mounted = 0;
    repeat (10) @(negedge clk);

    if (a_mounted !== 1'b1 || a_capacity !== BLOCKS) begin
      $display("  FAIL: the disk slot's metadata did not latch (mounted %0b, capacity %0d)",
               a_mounted, a_capacity);
      fails = fails + 1;
    end

    a_issue(32'd3);  a_wait(200000);
    b_issue(16'd3);  b_wait(200000);
    check_counts("single requests");

    a_issue(32'd12); a_wait(200000);
    a_issue(32'd13); a_wait(200000);
    a_issue(32'd14); a_wait(200000);
    b_issue(16'd15); b_wait(200000);
    a_host_base = a_host_reqs;
    a_issue(32'd19); a_wait(200000);
    if (a_host_reqs != a_host_base) begin
      $display("  FAIL: the disk's in-window block 19 cost %0d host handshake(s): the floppy's hand-over threw the disk's read-ahead window away",
               a_host_reqs - a_host_base);
      fails = fails + 1;
    end
    b_issue(16'd16); b_wait(200000);
    b_issue(16'd17); b_wait(200000);
    b_issue(16'd18); b_wait(200000);
    a_host_base = a_host_reqs;
    a_issue(32'd16); a_wait(200000);
    if (a_host_reqs != a_host_base) begin
      $display("  FAIL: after three floppy reads the disk's in-window block 16 cost %0d host handshake(s): the floppy's reads are destroying the disk's window",
               a_host_reqs - a_host_base);
      fails = fails + 1;
    end
    check_counts("cross-medium window test");

    a_sent = 0; a_got = 0; b_sent = 0; b_got = 0;
    for (i = 0; i < 8; i = i + 1) begin
      a_issue(i[31:0]);
      b_issue(i[15:0]);
      a_wait(200000);
      b_wait(200000);
    end
    check_counts("contended requests");
    if (a_got !== 8 || b_got !== 8) begin
      $display("  FAIL: contended requests completed A=%0d B=%0d of 8 each", a_got, b_got);
      fails = fails + 1;
    end
    if (a_max_run > 4 || b_max_run > 4) begin
      $display("  FAIL: a device held the engine for %0d/%0d consecutive transfers",
               a_max_run, b_max_run);
      fails = fails + 1;
    end

    a_sent = 0; a_got = 0; b_sent = 0; b_got = 0;
    for (i = 0; i < 4; i = i + 1) begin
      b_issue(16'd20 + i[15:0]);
      k7 = 0;
      while (!b_busy && k7 < 20000) begin @(negedge clk); k7 = k7 + 1; end
      b_req_read = 0;
      repeat (3) @(negedge clk);
      if (!b_busy) begin
        $display("  FAIL: S7: the floppy's request never took the engine");
        fails = fails + 1;
      end
      a_issue(32'd40 + i[31:0]);
      k7 = 0;
      while ((a_got < a_sent || b_got < b_sent) && k7 < 200000) begin @(negedge clk); k7 = k7 + 1; end
      if (a_got < a_sent) begin
        $display("  FAIL: S7: the disk's request for block %0d, presented while the floppy held the engine, was never served", 40 + i);
        fails = fails + 1;
      end
      @(negedge clk);
    end
    check_counts("disk request behind a floppy transfer");

    a_sent = 0; a_got = 0; b_sent = 0; b_got = 0;
    @(negedge clk); foreign_req = foreign_req + 1;
    a_issue(32'd40); a_wait(200000);
    @(negedge clk); foreign_req = foreign_req + 1;
    b_issue(16'd41); b_wait(200000);
    check_counts("requests behind another slot's transfer");
    if (foreign_done != 2) begin
      $display("  FAIL: the host ran %0d foreign transfer(s), expected 2", foreign_done);
      fails = fails + 1;
    end

    // Round-robin fairness under sustained simultaneous A+B demand:
    // keep both ports pending at every ARB_IDLE decision (re-issuing on each completion
    // before ARB_HELD->ARB_IDLE) and assert strict A/B alternation across 16 transfers.
    begin : rr_fairness
      integer fa_rem, fb_rem, f_idx, f_cyc, f_alt_bad;
      reg [15:0] f_seq;
      reg [31:0] fa_lba;
      reg [15:0] fb_lba;
      a_sent = 0; a_got = 0; b_sent = 0; b_got = 0;
      fa_rem = 8; fb_rem = 8; f_idx = 0; f_alt_bad = 0; f_seq = 16'd0;
      // Non-sequential LBAs (< 64) avoid window hits/bursts so every op goes to the host.
      fa_lba = 32'd5;
      fb_lba = 16'd5;
      // Issue A first, wait until it owns the engine (a_pend clears), then queue B.
      a_req_lba = fa_lba; a_exp_lba = fa_lba; a_words = 0;
      @(negedge clk); a_req_read = 1'b1;
      @(negedge clk); a_req_read = 1'b0;
      a_sent = a_sent + 1; fa_rem = fa_rem - 1;
      repeat (3) @(negedge clk);
      b_req_lba = fb_lba; b_exp_lba = {16'd0, fb_lba}; b_words = 0;
      @(negedge clk); b_req_read = 1'b1;
      @(negedge clk); b_req_read = 1'b0;
      b_sent = b_sent + 1; fb_rem = fb_rem - 1;

      for (f_cyc = 0; f_cyc < 200000 && f_idx < 16; f_cyc = f_cyc + 1) begin
        if (a_req_done) begin
          f_seq[f_idx] = 1'b0;
          if (f_idx > 0 && f_seq[f_idx] == f_seq[f_idx - 1]) f_alt_bad = f_alt_bad + 1;
          f_idx = f_idx + 1;
          if (fa_rem > 0) begin
            fa_lba = (fa_lba == 32'd5) ? 32'd35 : (fa_lba > 32'd30) ? (fa_lba - 32'd28) : (fa_lba + 32'd30);
            a_req_lba = fa_lba; a_exp_lba = fa_lba;
            a_req_read = 1'b1;
            a_sent = a_sent + 1; fa_rem = fa_rem - 1;
          end
        end else begin
          a_req_read = 1'b0;
        end
        if (b_req_done) begin
          f_seq[f_idx] = 1'b1;
          if (f_idx > 0 && f_seq[f_idx] == f_seq[f_idx - 1]) f_alt_bad = f_alt_bad + 1;
          f_idx = f_idx + 1;
          if (fb_rem > 0) begin
            fb_lba = (fb_lba == 16'd5) ? 16'd35 : (fb_lba > 16'd30) ? (fb_lba - 16'd28) : (fb_lba + 16'd30);
            b_req_lba = fb_lba; b_exp_lba = {16'd0, fb_lba};
            b_req_read = 1'b1;
            b_sent = b_sent + 1; fb_rem = fb_rem - 1;
          end
        end else begin
          b_req_read = 1'b0;
        end
        @(negedge clk);
      end
      a_req_read = 1'b0; b_req_read = 1'b0;
      repeat (4) @(negedge clk);
      check_counts("round-robin sustained contention");
      if (f_idx != 16) begin
        $display("  FAIL: round-robin fairness only completed %0d/16 transfers", f_idx);
        fails = fails + 1;
      end else if (f_alt_bad != 0) begin
        $display("  FAIL: round-robin fairness broke alternation (%0d repeats, seq=%016b, want 1010101010101010)",
                 f_alt_bad, f_seq);
        fails = fails + 1;
      end
    end

    if (a_bad_addr || b_bad_addr) begin
      $display("  FAIL: a block's words did not arrive in order (A %0d, B %0d)",
               a_bad_addr, b_bad_addr);
      fails = fails + 1;
    end
    if (a_bad_data) begin
      $display("  FAIL: the disk received %0d word(s) that are not its own image's", a_bad_data);
      fails = fails + 1;
    end
    if (b_bad_data) begin
      $display("  FAIL: the floppy received %0d word(s) that are not its own image's", b_bad_data);
      fails = fails + 1;
    end
    if (a_err || b_err) begin
      $display("  FAIL: a completion carried an error (A %0d, B %0d)", a_err, b_err);
      fails = fails + 1;
    end
    if (both_rd) begin
      $display("  FAIL: both slots requested in the same cycle %0d time(s)", both_rd);
      fails = fails + 1;
    end

    $display("BLOCK_SHARE WAIT: worst issue-to-completion A %0d clk, B %0d clk (a burst fetch is %0d blocks x 256 words + the arbitration)",
             a_worst_wait, b_worst_wait, 8);
    if (a_worst_wait > 4096 || b_worst_wait > 4096) begin
      $display("  FAIL: a request waited %0d/%0d clk (bound 4096, one burst fetch is ~2 kclk): a device is queueing behind the other's WHOLE transfer rather than its in-flight handshake",
               a_worst_wait, b_worst_wait);
      fails = fails + 1;
    end
    if (fails == 0)
      $display("BLOCK_SHARE SUMMARY: A %0d blocks, B %0d blocks, longest runs %0d/%0d",
               a_got, b_got, a_max_run, b_max_run);

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_BLOCK_SHARE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_BLOCK_SHARE: FAIL (%0d failures)", fails);
  end

endmodule
