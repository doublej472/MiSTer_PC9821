`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_BLOCK_RESET_WRITE: a block write-back that hps_io has taken, or that is still queued for it, reaches the image as the bytes the guest wrote whatever reset lands during it: through the real pc9821_ata, pc9821_hdd_image and pc9821_block_share (with its pc9821_block_io engine) under a host model that, as Main_MiSTer does, keeps reading a write it has latched with the 'h16 poll through its 'h18 words whatever sd_wr does afterwards (sys/hps_io.sv: 'h18 serves sd_buff_din[sdn_ack] at sd_buff_addr), a floppy write-back cut by a platform reset (block_share, hdd_image and the ATA reset together, as the OSD Reset or a disk-change reset does) at word 100 lands as the floppy buffer's 256 words, never the disk buffer's; a hard-disk WRITE SECTORS cut by a one-cycle ATA-only reset (0x0534 soft reboot, the CPU stopping) at word 64 of its 'h18 transfer, between the host's latch and its acknowledge, while queued in block_share behind a floppy transfer, or by a platform reset at word 64 or between the host's latch and its read of the LBA, lands as the 256 words the guest wrote at the LBA the guest named, LBA 0 untouched, and each sector then reads back through READ SECTORS as written - FAIL-FIRST, the floppy block's tail came from the ATA's buffer, the disk sector's tail (or, for a queued write, the whole sector) repeated buffer word 0, and the sector whose LBA the reset cleared landed on LBA 0.

module tb_pc9821_block_reset_write;

  reg clk = 0;
  always #5 clk = ~clk;
  integer errors = 0;

  // The top's reset wiring (pc9821_system.sv): block_share and hdd_image take the platform reset; the ATA also takes
  // soft_reboot and !cpu_run, which hdd_image sees as ata_reset.
  reg plat_rst = 1;
  reg ata_only_rst = 0;
  reg init_rst = 1;
  wire ata_rst_n = !(plat_rst || ata_only_rst);

  // ==== DUT ====
  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] io_dout;
  wire ata_block_read, ata_block_write, ata_block_unit;
  wire [31:0] ata_block_lba;
  wire ata_block_done, ata_block_error, ata_buf_we;
  wire [7:0] ata_buf_addr;
  wire [15:0] ata_buf_data;
  wire [7:0] ata_rd_addr;
  wire [15:0] ata_rd_data;
  /* verilator lint_off UNUSEDSIGNAL */
  wire irq, ata_xfer;
  wire [7:0] dbg_state;
  wire [31:0] dbg_cmd, dbg_lba, hdd_capacity1, hps_cycles, d_sd_lba, c_sd_lba, fdd_sd_lba;
  wire [15:0] dbg_sec, d_din, c_din, fdd_sd_din;
  wire hdd_mounted1, hdd_readonly1, hdd_busy, d_sd_rd, d_sd_wr, c_sd_rd, c_sd_wr;
  wire [5:0] d_blk, c_blk, fdd_sd_blk_cnt;
  wire fdd_req_error, fdd_buf_we;
  wire [7:0] fdd_buf_addr;
  wire [15:0] fdd_buf_data;
  /* verilator lint_on UNUSEDSIGNAL */
  wire hdd_mounted, hdd_readonly;
  wire [31:0] hdd_capacity;

  reg         img_mounted = 0;
  reg  [63:0] img_size = 64'd0;
  reg         fdd_mounted = 0;
  reg  [63:0] fdd_size = 64'd0;

  wire        h_req_read, h_req_write, h_req_window, h_req_unit;
  wire [31:0] h_req_lba;
  wire        h_req_done, h_req_error, h_buf_we;
  wire [7:0]  h_buf_addr;
  wire [15:0] h_buf_data;

  wire [31:0] hdd_sd_lba;
  wire [5:0]  hdd_sd_blk_cnt;
  wire        hdd_sd_rd, hdd_sd_wr;
  wire [15:0] hdd_sd_din;
  wire        fdd_sd_rd, fdd_sd_wr;
  wire        fdd_req_done, fdd_busy, share_a_busy;
  wire [7:0]  fdd_rd_addr;
  reg  [15:0] fdd_rd_data = 16'd0;

  reg        a_ack = 0, b_ack = 0;
  reg        sd_buff_wr = 0;
  reg [12:0] sd_buff_addr = 0;
  reg [15:0] sd_buff_dout = 0;

  reg        fdd_req_read = 0, fdd_req_write = 0;
  reg [15:0] fdd_req_lba = 0;

  `PC9821_ATA_ADDR_DECODE(ata_dec, io_addr)
  pc9821_ata ata (
      .clk(clk), .rst_n(ata_rst_n),
      .io_rd(io_rd), .io_wr(io_wr), .tf_sel(ata_dec_tf_sel), .tf_reg(ata_dec_tf_reg), .ctl_sel(ata_dec_ctl_sel), .ctl_addr(ata_dec_ctl_addr), .aux_sel(ata_dec_aux_sel), .aux_reg(ata_dec_aux_reg), .io_din(io_din), .io_dout(io_dout),
      .mounted(hdd_mounted), .readonly(hdd_readonly), .capacity(hdd_capacity),
      .mounted1(1'b0), .readonly1(1'b1), .capacity1(32'd0),
      .block_read(ata_block_read), .block_write(ata_block_write),
      .block_lba(ata_block_lba), .block_unit(ata_block_unit),
      .block_done(ata_block_done), .block_error(ata_block_error),
      .block_buf_we(ata_buf_we), .block_buf_addr(ata_buf_addr), .block_buf_data(ata_buf_data),
      .block_rd_addr(ata_rd_addr), .block_rd_data(ata_rd_data),
      .irq(irq), .xfer(ata_xfer), .dbg_state(dbg_state), .dbg_cmd(dbg_cmd),
      .dbg_lba(dbg_lba), .dbg_sec(dbg_sec));

  pc9821_hdd_image hdd_image (
      .clk(clk), .rst_n(!plat_rst), .ata_reset(!ata_rst_n), .quiet(2'b00),
      .img_mounted(img_mounted), .img_mounted1(1'b0), .img_readonly(1'b0), .img_size(img_size),
      .mounted(hdd_mounted), .readonly(hdd_readonly), .capacity(hdd_capacity),
      .mounted1(hdd_mounted1), .readonly1(hdd_readonly1), .capacity1(hdd_capacity1),
      .req_read(ata_block_read), .req_write(ata_block_write), .req_lba(ata_block_lba),
      .req_unit(ata_block_unit),
      .req_done(ata_block_done), .req_error(ata_block_error), .busy(hdd_busy),
      .buf_we(ata_buf_we), .buf_addr(ata_buf_addr), .buf_data(ata_buf_data),
      .a_req_read(h_req_read), .a_req_write(h_req_write), .a_req_lba(h_req_lba),
      .a_req_window(h_req_window), .a_req_unit(h_req_unit),
      .a_req_done(h_req_done), .a_req_error(h_req_error),
      .a_buf_we(h_buf_we), .a_buf_addr(h_buf_addr), .a_buf_data(h_buf_data));

  pc9821_block_share share (
      .clk(clk), .rst_n(!plat_rst),
      .a_img_mounted(img_mounted), .a_img_readonly(1'b0), .a_img_size(img_size),
      /* verilator lint_off PINCONNECTEMPTY */
      .a_mounted(), .a_readonly(), .a_capacity(),
      /* verilator lint_on PINCONNECTEMPTY */
      .a_busy(share_a_busy),
      .a_req_read(h_req_read), .a_req_write(h_req_write), .a_req_lba(h_req_lba),
      .a_req_window(h_req_window), .a_req_unit(h_req_unit),
      .a_req_done(h_req_done), .a_req_error(h_req_error),
      .a_buf_we(h_buf_we), .a_buf_addr(h_buf_addr), .a_buf_data(h_buf_data),
      .a_buf_rd_addr(ata_rd_addr), .a_buf_rd_data(ata_rd_data),
      .a_sd_lba(hdd_sd_lba), .a_sd_blk_cnt(hdd_sd_blk_cnt),
      .a_sd_rd(hdd_sd_rd), .a_sd_wr(hdd_sd_wr), .a_sd_ack(a_ack), .a_sd_buff_din(hdd_sd_din),
      .d_img_mounted(1'b0), .d_img_readonly(1'b0), .d_img_size(64'd0),
      .d_sd_lba(d_sd_lba), .d_sd_blk_cnt(d_blk), .d_sd_rd(d_sd_rd), .d_sd_wr(d_sd_wr),
      .d_sd_ack(1'b0), .d_sd_buff_din(d_din),
      .b_img_mounted(fdd_mounted), .b_img_readonly(1'b0), .b_img_size(fdd_size),
      .b_req_read(fdd_req_read), .b_req_write(fdd_req_write), .b_req_lba(fdd_req_lba),
      .b_req_slot(1'b0),
      .b_req_done(fdd_req_done), .b_req_error(fdd_req_error), .b_busy(fdd_busy),
      .b_buf_we(fdd_buf_we), .b_buf_addr(fdd_buf_addr), .b_buf_data(fdd_buf_data),
      .b_buf_rd_addr(fdd_rd_addr), .b_buf_rd_data(fdd_rd_data),
      .b_sd_lba(fdd_sd_lba), .b_sd_blk_cnt(fdd_sd_blk_cnt),
      .b_sd_rd(fdd_sd_rd), .b_sd_wr(fdd_sd_wr), .b_sd_ack(b_ack), .b_sd_buff_din(fdd_sd_din),
      .c_img_mounted(1'b0), .c_img_readonly(1'b0), .c_img_size(64'd0),
      .c_sd_lba(c_sd_lba), .c_sd_blk_cnt(c_blk), .c_sd_rd(c_sd_rd), .c_sd_wr(c_sd_wr),
      .c_sd_ack(1'b0), .c_sd_buff_din(c_din),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
      .dbg_hps_cycles(hps_cycles));

  // The floppy's block buffer: a registered read port with no reset, as pc9821_fdd_media's `blk_rd_data <= blk[blk_rd_addr]`.
  function automatic [15:0] fdd_word(input [7:0] a);
    fdd_word = {8'hB0 ^ ~a, a};
  endfunction
  always @(posedge clk) fdd_rd_data <= fdd_word(fdd_rd_addr);

  // The bytes the guest writes to sector `lba`: every word distinct, word 0 unlike any other.
  function automatic [15:0] guest_word(input [31:0] lba, input [7:0] i);
    guest_word = {lba[7:0] ^ 8'hA5 ^ {i[3:0], i[7:4]}, i};
  endfunction

  // ==== the host (Main_MiSTer through hps_io) ====
  // 'h16 latches the first raised request (slot, direction, count) after LAT_LATCH clocks and reads its LBA LAT_LBA clocks
  // later, as the next words of the same SPI command (sys/hps_io.sv:441 `2: io_dout <= sd_lba[sdn_r][15:0];`); the transfer
  // itself starts ack_lat clocks after that. A request whose sd_rd/sd_wr falls before the latch is never seen. A latched transfer runs to
  // its end whatever the core does: 'h17 writes sd_buff_dout at sd_buff_addr, 'h18 reads sd_buff_din at sd_buff_addr.
  /* verilator lint_off PROCASSINIT */
  localparam integer LAT_LATCH = 6;
  localparam integer LAT_LBA = 12;
  localparam integer NSEC = 64;
  reg [15:0] himg [0:NSEC*256-1];
  reg [15:0] fimg [0:255];
  integer ack_lat = 8;
  reg     hold_fdd = 0;

  localparam [2:0] HS_IDLE = 3'd0, HS_LATCHED = 3'd1, HS_RD = 3'd2, HS_WR_ADDR = 3'd3, HS_WR_TAKE = 3'd4,
                   HS_END = 3'd5, HS_LBA = 3'd6;
  reg [2:0]  hs = HS_IDLE;
  integer    hcnt = 0;
  reg        h_fdd = 0, h_write = 0;
  reg [31:0] h_lba = 0;
  integer    h_words = 0, hi = 0;
  integer    host_wr_hdd = 0, host_wr_fdd = 0;

  // A reset fired by the host model at a given word of a write transfer, or at its latch.
  localparam integer RK_NONE = 0, RK_ATA = 1, RK_PLAT = 2;
  integer rst_kind = RK_NONE;
  integer rst_word = -1;
  integer rst_len = 1;
  integer rst_cnt = 0;
  reg     rst_at_latch = 0;
  integer rst_fired = 0;
  /* verilator lint_on PROCASSINIT */

  task automatic fire_reset;
    begin
      if (rst_kind == RK_ATA) ata_only_rst = 1;
      else if (rst_kind == RK_PLAT) plat_rst = 1;
      rst_cnt = rst_len;
      rst_fired = rst_fired + 1;
      rst_kind = RK_NONE;
    end
  endtask

  wire req_h = hdd_sd_rd || hdd_sd_wr;
  wire req_f = (fdd_sd_rd || fdd_sd_wr) && !hold_fdd;

  always @(negedge clk) begin
    if (rst_cnt > 0) begin
      rst_cnt = rst_cnt - 1;
      if (rst_cnt == 0) begin
        ata_only_rst = 0;
        if (!init_rst) plat_rst = 0;
      end
    end
    sd_buff_wr = 0;
    case (hs)
      HS_IDLE: begin
        if (!(req_h || req_f)) hcnt = 0;
        else if (hcnt < LAT_LATCH) hcnt = hcnt + 1;
        else begin
          h_fdd   = !req_h;
          h_write = req_h ? hdd_sd_wr : fdd_sd_wr;
          h_words = req_h ? ({26'd0, hdd_sd_blk_cnt} + 1) * 256 : 256;
          hcnt    = 0;
          hs      = HS_LBA;
          if (rst_at_latch && h_write) begin rst_at_latch = 0; fire_reset; end
        end
      end
      HS_LBA: begin
        if (hcnt < LAT_LBA) hcnt = hcnt + 1;
        else begin
          h_lba = h_fdd ? {16'd0, fdd_sd_lba[15:0]} : hdd_sd_lba;
          hcnt  = 0;
          hs    = HS_LATCHED;
        end
      end
      HS_LATCHED: begin
        if (hcnt < ack_lat) hcnt = hcnt + 1;
        else begin
          hcnt = 0;
          hi   = 0;
          if (h_fdd) b_ack = 1; else a_ack = 1;
          if (h_write) begin
            if (h_fdd) host_wr_fdd = host_wr_fdd + 1; else host_wr_hdd = host_wr_hdd + 1;
          end
          hs = h_write ? HS_WR_ADDR : HS_RD;
        end
      end
      HS_RD: begin
        if (hi < h_words) begin
          sd_buff_wr   = 1;
          sd_buff_addr = hi[12:0];
          sd_buff_dout = h_fdd ? 16'h0000 : himg[(h_lba + (hi >> 8)) * 256 + (hi & 255)];
          hi = hi + 1;
        end else hs = HS_END;
      end
      HS_WR_ADDR: begin
        if (hi < 256) begin
          sd_buff_addr = hi[12:0];
          hs = HS_WR_TAKE;
        end else hs = HS_END;
      end
      HS_WR_TAKE: begin
        if (h_fdd) fimg[hi] = fdd_sd_din;
        else himg[h_lba * 256 + hi] = hdd_sd_din;
        hi = hi + 1;
        if (hi == rst_word && rst_kind != RK_NONE) fire_reset;
        hs = HS_WR_ADDR;
      end
      default: begin
        a_ack = 0;
        b_ack = 0;
        hs = HS_IDLE;
      end
    endcase
  end

  // ==== CHECKS ====
  integer wd;
  initial begin
    for (wd = 0; wd < 3000000; wd = wd + 1) @(posedge clk);
    $fatal(1, "TB_PC9821_BLOCK_RESET_WRITE: FAIL - watchdog timeout (host state %0d, ATA state %0d)",
           hs, dbg_state[4:2]);
  end

  task automatic fail(input string msg);
    begin
      $display("FAIL: %0s", msg);
      errors = errors + 1;
    end
  endtask

  task automatic settle(input integer n);
    repeat (n) @(negedge clk);
  endtask

  task automatic tf_write(input [15:0] a, input [7:0] d);
    begin
      io_addr = a; io_din = d; io_wr = 1;
      @(negedge clk);
      io_wr = 0;
      settle(3);
    end
  endtask

  task automatic tf_read(input [15:0] a, output [7:0] d);
    begin
      io_addr = a; io_rd = 1;
      #1 d = io_dout;
      @(negedge clk);
      io_rd = 0;
      settle(3);
    end
  endtask

  task automatic wait_status(input [7:0] mask, input [7:0] want, input string what);
    reg [7:0] s;
    integer n;
    begin
      s = 8'hFF ^ want;
      for (n = 0; n < 200000 && ((s & mask) != want); n = n + 1) tf_read(16'h074C, s);
      if ((s & mask) != want) fail($sformatf("%0s: status %02x never matched %02x/%02x", what, s, want, mask));
    end
  endtask

  task automatic command(input [7:0] cmd, input [31:0] lba);
    begin
      tf_write(16'h0644, 8'd1);
      tf_write(16'h0646, lba[7:0]);
      tf_write(16'h0648, lba[15:8]);
      tf_write(16'h064A, lba[23:16]);
      tf_write(16'h064C, 8'hE0);
      tf_write(16'h064E, cmd);
    end
  endtask

  // WRITE SECTORS: the guest's 256 words go out through 0x0640/0x0641; the last one issues the block write.
  task automatic guest_write(input [31:0] lba);
    reg [15:0] v;
    begin
      command(8'h30, lba);
      wait_status(8'h88, 8'h08, "WRITE SECTORS DRQ");
      for (int w = 0; w < 256; w++) begin
        v = guest_word(lba, w[7:0]);
        tf_write(16'h0640, v[7:0]);
        tf_write(16'h0641, v[15:8]);
      end
    end
  endtask

  task automatic guest_read_check(input [31:0] lba, input string what);
    reg [7:0] lo, hi8, s;
    integer bad;
    begin
      bad = 0;
      wait_status(8'h80, 8'h00, {what, " drive idle"});
      command(8'h20, lba);
      wait_status(8'h88, 8'h08, {what, " READ SECTORS DRQ"});
      for (int w = 0; w < 256; w++) begin
        tf_read(16'h0640, lo);
        tf_read(16'h0641, hi8);
        if ({hi8, lo} !== guest_word(lba, w[7:0])) bad = bad + 1;
      end
      tf_read(16'h064E, s);
      if (bad != 0) fail($sformatf("%0s: READ SECTORS of LBA %0d returned %0d words the guest did not write", what, lba, bad));
    end
  endtask

  task automatic check_image(input [31:0] lba, input string what);
    integer bad, first;
    begin
      bad = 0; first = -1;
      for (int w = 0; w < 256; w++)
        if (himg[lba * 256 + w] !== guest_word(lba, w[7:0])) begin
          if (first < 0) first = w;
          bad = bad + 1;
        end
      if (bad != 0)
        fail($sformatf("%0s: the image's LBA %0d holds %0d words the guest did not write (first word %0d = %04x, want %04x)",
                       what, lba, bad, first, himg[lba * 256 + first], guest_word(lba, first[7:0])));
    end
  endtask

  // The host and every request quiet for 200 clocks in a row.
  task automatic wait_host_idle;
    integer n, quiet;
    begin
      quiet = 0;
      for (n = 0; n < 400000 && quiet < 200; n = n + 1) begin
        @(negedge clk);
        if (hs != HS_IDLE || req_h || req_f || dbg_state[4:2] != 3'd0) quiet = 0;
        else quiet = quiet + 1;
      end
      if (quiet < 200) fail("the host or the drive never went quiet");
    end
  endtask

  // ==== STIMULUS ====
  integer w0;
  initial begin
    for (int i = 0; i < NSEC * 256; i++) himg[i] = 16'h0000;
    for (int i = 0; i < 256; i++) fimg[i] = 16'h0000;
    settle(8);
    init_rst = 0;
    plat_rst = 0;
    settle(4);
    // The disk's image (raw: hdd_image's probe reads LBA 0 and the last LBA) and a floppy image.
    img_size = 64'd512 * NSEC; img_mounted = 1; fdd_size = 64'd8192; fdd_mounted = 1;
    @(negedge clk);
    img_mounted = 0; fdd_mounted = 0;
    for (int n = 0; n < 20000 && !hdd_mounted; n++) @(negedge clk);
    if (!hdd_mounted) $fatal(1, "TB_PC9821_BLOCK_RESET_WRITE: FAIL - the disk image never mounted");
    wait_host_idle;

    // Control: a write with no reset lands and reads back.
    guest_write(32'd3);
    wait_status(8'h80, 8'h00, "W0 write completes");
    wait_host_idle;
    check_image(32'd3, "W0 no reset");
    guest_read_check(32'd3, "W0 no reset");

    // ==== W1: a floppy write-back cut by a platform reset at word 100 (pc9821_block_share.sv's write-data source) ====
    w0 = host_wr_fdd;
    rst_kind = RK_PLAT; rst_word = 100; rst_len = 20;
    fdd_req_lba = 16'd2; fdd_req_read = 1; fdd_req_write = 1;
    for (int n = 0; n < 200 && !fdd_busy; n++) @(negedge clk);
    @(negedge clk);
    fdd_req_read = 0; fdd_req_write = 0;
    wait_host_idle;
    if (host_wr_fdd - w0 != 1) fail("W1 the floppy write never reached the host");
    if (rst_fired != 1) fail("W1 the platform reset never fired");
    begin
      integer bad, first;
      bad = 0; first = -1;
      for (int w = 0; w < 256; w++) if (fimg[w] !== fdd_word(w[7:0])) begin
        if (first < 0) first = w;
        bad = bad + 1;
      end
      if (bad != 0) fail($sformatf("W1 the floppy image holds %0d words the floppy buffer did not hold (first word %0d = %04x, want %04x)",
                                   bad, first, fimg[first], fdd_word(first[7:0])));
    end

    // ==== W2: a disk write cut by a one-cycle ATA-only reset at word 64 of its 'h18 transfer ====
    rst_kind = RK_ATA; rst_word = 64; rst_len = 1;
    guest_write(32'd5);
    wait_host_idle;
    if (rst_fired != 2) fail("W2 the ATA reset never fired");
    check_image(32'd5, "W2 ATA reset in the transfer");
    guest_read_check(32'd5, "W2 ATA reset in the transfer");

    // ==== W3: the ATA-only reset between the host's latch and its acknowledge ====
    ack_lat = 300; rst_kind = RK_ATA; rst_word = -1; rst_len = 1; rst_at_latch = 1;
    guest_write(32'd6);
    wait_host_idle;
    ack_lat = 8;
    if (rst_fired != 3) fail("W3 the ATA reset never fired");
    check_image(32'd6, "W3 ATA reset before the acknowledge");
    guest_read_check(32'd6, "W3 ATA reset before the acknowledge");

    // ==== W4: the ATA-only reset while the write waits in block_share behind a floppy read ====
    hold_fdd = 1;
    fdd_req_lba = 16'd1; fdd_req_read = 1;
    for (int n = 0; n < 200 && !fdd_busy; n++) @(negedge clk);
    @(negedge clk);
    fdd_req_read = 0;
    for (int n = 0; n < 200 && !fdd_sd_rd; n++) @(negedge clk);
    if (!fdd_sd_rd) fail("W4 the floppy read never reached its slot");
    guest_write(32'd7);
    for (int n = 0; n < 200 && !share_a_busy; n++) @(negedge clk);
    if (!share_a_busy) fail("W4 the disk write is not queued behind the floppy read");
    settle(10);
    ata_only_rst = 1;
    @(negedge clk);
    ata_only_rst = 0;
    settle(20);
    hold_fdd = 0;
    wait_host_idle;
    check_image(32'd7, "W4 ATA reset while queued");
    guest_read_check(32'd7, "W4 ATA reset while queued");

    // ==== W5: a disk write cut by a platform reset (the OSD Reset) at word 64 ====
    rst_kind = RK_PLAT; rst_word = 64; rst_len = 20;
    guest_write(32'd9);
    wait_host_idle;
    if (rst_fired != 4) fail("W5 the platform reset never fired");
    check_image(32'd9, "W5 platform reset in the transfer");
    guest_read_check(32'd9, "W5 platform reset in the transfer");

    // ==== W6: a platform reset between the host's latch of a disk write and its read of the LBA ====
    rst_kind = RK_PLAT; rst_word = -1; rst_len = 20; rst_at_latch = 1;
    guest_write(32'd11);
    wait_host_idle;
    if (rst_fired != 5) fail("W6 the platform reset never fired");
    for (int w = 0; w < 256; w++) if (himg[w] !== 16'h0000) begin
      fail($sformatf("W6 LBA 0, which the guest never wrote, holds %04x at word %0d", himg[w], w));
      break;
    end
    check_image(32'd11, "W6 platform reset before the LBA");
    guest_read_check(32'd11, "W6 platform reset before the LBA");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_BLOCK_RESET_WRITE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_BLOCK_RESET_WRITE: FAIL (%0d errors)", errors);
  end

endmodule
