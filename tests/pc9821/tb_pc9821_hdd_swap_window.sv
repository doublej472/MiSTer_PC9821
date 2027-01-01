// ==== WHAT THIS PROVES ====
// TB_PC9821_HDD_SWAP_WINDOW: once a hard disk's image is swapped (mounted, remounted or ejected in the OSD) nothing the running guest issues can reach the new image before the machine reset that swap triggers has been asserted and released: with the reset path wired as the top wires it (pc9821_disk_change_reset, pc9821_reset_align on a frame-end strobe, the three-stage synchroniser and a reset-copy stage) in front of the real pc9821_hdd_image, pc9821_block_share and pc9821_block_io under an hps_io host model, every guest request is judged against the window the requirement defines - from a mount made with the firmware pack loaded (or an IDE bank 1 switch to HDD2) until the release of a machine reset taken in or after the swap's clock - and every read or write issued inside it is answered with req_error while every one issued outside it to a drive holding an image is served; the old guest's reads and writes to the swapped unit between the mount and the reset - before and after the new image's own probe has marked the drive mounted again - are refused and the host takes no guest sd_rd or sd_wr on that slot from any guest that was running at the mount, while the other unit's writes keep landing without an error until the reset; a write issued on the guest's first clock out of that reset, or 1 or 2 clocks later, lands on the new image without an error; a second mount of the same unit in the middle of the frame, or 3 clocks before to 8 clocks after the first mount's reset is taken (through the take, the held reset and its release), keeps the window open until a reset taken after the second mount has been released, after which the next guest writes to the last image; an eject is refused the same way and leaves the drive empty after its reset, and an image inserted into the empty slot is refused the same way until its reset; a slot-3 mount while the IDE bank 1 field puts the CD-ROM on bank 1 raises no reset and opens no window (unit 1 is not on the IDE bus; switching bank 1 to HDD2 then raises a reset and refuses unit 1 until that reset releases while unit 0 keeps working); and mounts made before the firmware pack is loaded (the MGL's boot order, no guest running) open no window and raise no reset. The old guest's write issued 40 clocks before to 3 clocks after a mount, on either unit, never reaches the new image: one the host took before the mount stays on the old image, one still queued or waiting for the host is withdrawn, and one issued from the mount's clock on is refused. Expected values come from the requirement that a swap's reset leaves nothing of the previous guest able to reach the new image, and from the eject contract (a request with no image is answered with an error). FAIL-FIRST: without the window (pc9821_hdd_image accepting a request once the new image's probe has marked the drive mounted, and queueing one issued during the probe) the old guest's writes and reads land on the new image with no error.

`timescale 1ns / 1ps

module tb_pc9821_hdd_swap_window;

  reg clk = 0;
  always #5 clk = ~clk;
  integer fails = 0;
  integer cyc = 0;
  always @(posedge clk) cyc <= cyc + 1;

  // ==== THE RESET PATH (z486_mister.sv: reset_req -> pc9821_reset_align -> reset_sync_r; pc9821_system's reset tree) ====
  localparam integer FRAME = 4000;
  reg        reset_async = 1;
  reg        img_m0 = 0, img_m3 = 0;
  reg [63:0] img_size = 64'd0;
  reg        pack_loaded = 0;
  reg        bank1_hdd = 1;
  reg        osd_reset = 0;
  wire       frame_end = (cyc % FRAME) == (FRAME - 1);
  wire       disk_reset_req, reset_go;
  wire [1:0] hdd_quiet;
  /* verilator lint_off PROCASSINIT */
  reg  [2:0] reset_sync_r = 3'b111;
  /* verilator lint_on PROCASSINIT */
  wire       reset_req = osd_reset | disk_reset_req;

  pc9821_disk_change_reset dcr (
      .clk(clk), .reset(reset_async), .img_mounted({1'b0, img_m0}),
      .pack_loaded(pack_loaded), .hdd1_mounted(img_m3), .ide_bank1_hdd(bank1_hdd),
      .reset_go(reset_go), .reset_out(reset_sync_r[2]),
      .reset_req(disk_reset_req), .hdd_quiet(hdd_quiet));

  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_reset_align ra (
      .clk(clk), .req(reset_req), .wrap(frame_end), .active(reset_sync_r[1]),
      .go(reset_go), .waiting());
  /* verilator lint_on PINCONNECTEMPTY */

  always @(posedge clk or posedge reset_async) begin
    if (reset_async)   reset_sync_r <= 3'b111;
    else if (reset_go) reset_sync_r <= 3'b111;
    else               reset_sync_r <= {reset_sync_r[1:0], 1'b0};
  end

  wire [0:0] mrst_q;
  pc9821_reset_tree #(.N(1)) rtree (.clk(clk), .reset(reset_sync_r[2]), .q(mrst_q));
  wire mrst = mrst_q[0];

  // ==== DUT ====
  // pc9821_hdd_image and pc9821_block_share as pc9821_system wires them.
  reg         req_read = 0, req_write = 0, req_unit = 0;
  reg  [31:0] req_lba = 32'd5;
  wire        req_done, req_error;
  wire        mounted, mounted1;
  /* verilator lint_off UNUSEDSIGNAL */
  wire        readonly, readonly1, busy, buf_we, a_mounted, a_readonly, a_busy, b_buf_we;
  wire [31:0] capacity, capacity1, a_capacity, b_sd_lba, c_sd_lba, dbg_hps;
  wire [7:0]  buf_addr, b_buf_addr, b_buf_rd_addr;
  wire [15:0] buf_data, b_buf_data, b_din, c_din, a_din, d_din;
  wire        b_req_done, b_req_error, b_busy, b_sd_rd, b_sd_wr, c_sd_rd, c_sd_wr;
  wire [5:0]  b_sd_blk_cnt, c_sd_blk_cnt;
  /* verilator lint_on UNUSEDSIGNAL */
  wire        h_rd, h_wr, h_win, h_unit, h_done, h_err, h_bwe;
  wire [31:0] h_lba;
  wire [7:0]  h_baddr, a_buf_rd_addr;
  wire [15:0] h_bdata;
  wire [31:0] a_sd_lba, d_sd_lba;
  wire [5:0]  a_sd_blk_cnt, d_sd_blk_cnt;
  wire        a_sd_rd, a_sd_wr, d_sd_rd, d_sd_wr;
  reg         a_sd_ack = 0, d_sd_ack = 0, sd_buff_wr = 0;
  reg  [12:0] sd_buff_addr = 0;
  reg  [15:0] sd_buff_dout = 0;

  pc9821_hdd_image himg (
      .clk(clk), .rst_n(!mrst), .ata_reset(mrst), .quiet(hdd_quiet),
      .img_mounted(img_m0), .img_mounted1(img_m3), .img_readonly(1'b0), .img_size(img_size),
      .mounted(mounted), .readonly(readonly), .capacity(capacity),
      .mounted1(mounted1), .readonly1(readonly1), .capacity1(capacity1),
      .req_read(req_read), .req_write(req_write), .req_lba(req_lba), .req_unit(req_unit),
      .req_done(req_done), .req_error(req_error), .busy(busy),
      .buf_we(buf_we), .buf_addr(buf_addr), .buf_data(buf_data),
      .a_req_read(h_rd), .a_req_write(h_wr), .a_req_lba(h_lba), .a_req_window(h_win),
      .a_req_unit(h_unit), .a_req_done(h_done), .a_req_error(h_err),
      .a_buf_we(h_bwe), .a_buf_addr(h_baddr), .a_buf_data(h_bdata));

  pc9821_block_share bsh (
      .clk(clk), .rst_n(!mrst),
      .a_img_mounted(img_m0), .a_img_readonly(1'b0), .a_img_size(img_size),
      .a_mounted(a_mounted), .a_readonly(a_readonly), .a_capacity(a_capacity),
      .a_req_read(h_rd), .a_req_write(h_wr), .a_req_lba(h_lba),
      .a_req_window(h_win), .a_req_unit(h_unit),
      .a_req_done(h_done), .a_req_error(h_err), .a_busy(a_busy),
      .a_buf_we(h_bwe), .a_buf_addr(h_baddr), .a_buf_data(h_bdata),
      .a_buf_rd_addr(a_buf_rd_addr), .a_buf_rd_data(16'h1234),
      .a_sd_lba(a_sd_lba), .a_sd_blk_cnt(a_sd_blk_cnt), .a_sd_rd(a_sd_rd), .a_sd_wr(a_sd_wr),
      .a_sd_ack(a_sd_ack), .a_sd_buff_din(a_din),
      .d_img_mounted(img_m3), .d_img_readonly(1'b0), .d_img_size(img_size),
      .d_sd_lba(d_sd_lba), .d_sd_blk_cnt(d_sd_blk_cnt), .d_sd_rd(d_sd_rd), .d_sd_wr(d_sd_wr),
      .d_sd_ack(d_sd_ack), .d_sd_buff_din(d_din),
      .b_img_mounted(1'b0), .b_img_readonly(1'b0), .b_img_size(64'd0),
      .b_req_read(1'b0), .b_req_write(1'b0), .b_req_lba(16'd0), .b_req_slot(1'b0),
      .b_req_done(b_req_done), .b_req_error(b_req_error), .b_busy(b_busy),
      .b_buf_we(b_buf_we), .b_buf_addr(b_buf_addr), .b_buf_data(b_buf_data),
      .b_buf_rd_addr(b_buf_rd_addr), .b_buf_rd_data(16'd0),
      .b_sd_lba(b_sd_lba), .b_sd_blk_cnt(b_sd_blk_cnt), .b_sd_rd(b_sd_rd), .b_sd_wr(b_sd_wr),
      .b_sd_ack(1'b0), .b_sd_buff_din(b_din),
      .c_img_mounted(1'b0), .c_img_readonly(1'b0), .c_img_size(64'd0),
      .c_sd_lba(c_sd_lba), .c_sd_blk_cnt(c_sd_blk_cnt), .c_sd_rd(c_sd_rd), .c_sd_wr(c_sd_wr),
      .c_sd_ack(1'b0), .c_sd_buff_din(c_din),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
      .dbg_hps_cycles(dbg_hps));

  // ==== GUEST EPOCHS: a guest runs from one release of the machine reset to the next ====
  integer epoch = 0;
  always @(posedge clk) if (mrst && !reset_sync_r[2]) epoch <= epoch + 1;
  integer resets_taken = 0;
  reg     rs2_d = 1;
  always @(posedge clk) begin
    rs2_d <= reset_sync_r[2];
    if (!rs2_d && reset_sync_r[2]) resets_taken <= resets_taken + 1;
  end

  // The requirement's window, per unit: from a mount made with the pack loaded (unit 1 only while IDE bank 1
  // selects HDD2, or on a bank-1 switch) until the release of a machine reset taken (reset_go) in or after that clock.
  reg  [1:0] bw_open = 2'b00, bw_take = 2'b00;
  reg        bank1_hdd_q = 1'b1;
  always @(posedge clk) bank1_hdd_q <= bank1_hdd;
  wire [1:0] bw_s = {(img_m3 && bank1_hdd) || (bank1_hdd ^ bank1_hdd_q), img_m0} & {2{pack_loaded}};
  always @(posedge clk) begin : bw
    integer u;
    for (u = 0; u < 2; u = u + 1) begin
      if (bw_s[u]) begin
        bw_open[u] <= 1'b1;
        bw_take[u] <= reset_go;
      end else if (bw_open[u]) begin
        if (bw_take[u] && !reset_sync_r[2]) begin
          bw_open[u] <= 1'b0;
          bw_take[u] <= 1'b0;
        end else if (reset_go) bw_take[u] <= 1'b1;
      end
    end
  end
  reg [1:0] img_ok = 2'b00;
  integer in_win = 0, out_win = 0;

  // Per unit: the image generation (one per mount pulse) and the first guest epoch that began after its mount.
  integer gen [0:1];
  integer first_new [0:1];
  integer wr_epoch [0:1];
  integer rd_epoch [0:1];
  integer wr_gen0 [0:1023];
  integer wr_gen1 [0:1023];
  integer gi;
  initial begin
    gen[0] = 0; gen[1] = 0; first_new[0] = 0; first_new[1] = 0;
    wr_epoch[0] = 0; wr_epoch[1] = 0; rd_epoch[0] = 0; rd_epoch[1] = 0;
    for (gi = 0; gi < 1024; gi = gi + 1) begin wr_gen0[gi] = 0; wr_gen1[gi] = 0; end
  end

  // ==== THE HOST (hps_io): takes a slot's request HOST_LAT cycles after it rises ====
  // The host reads a request with one command (sys/hps_io.sv:360 `'h16: begin io_dout <= {1'b1, sd_blk_cnt[sdn], BLKSZ[2:0], sdn, sd_wr[sdn], sd_rd[sdn]}; sdn_r <= sdn; end`)
  // and a mount is another (sys/hps_io.sv:517 `'h1c: begin`), so a request standing at a mount is read again after it.
  localparam integer HOST_LAT = 12;
  localparam [31:0] GUEST_LBA = 32'd5;
  reg        hbusy = 0, hwrite = 0, hlast = 0;
  reg [12:0] widx = 0, wtotal = 0;
  integer    hwait = 0;
  wire req_a = a_sd_rd || a_sd_wr;
  wire req_d = d_sd_rd || d_sd_wr;

  always @(posedge clk) begin
    if (!hbusy) begin
      sd_buff_wr <= 0;
      if (!(req_a || req_d) || img_m0 || img_m3) hwait <= 0;
      else if (hwait < HOST_LAT) hwait <= hwait + 1;
      else begin
        hwait    <= 0;
        hbusy    <= 1;
        hlast    <= 0;
        widx     <= 0;
        hwrite   <= req_a ? a_sd_wr : d_sd_wr;
        a_sd_ack <= req_a;
        d_sd_ack <= !req_a;
        wtotal   <= ({7'd0, req_a ? a_sd_blk_cnt : d_sd_blk_cnt} + 13'd1) * 13'd256 - 13'd1;
        if (req_a && a_sd_wr) begin
          wr_gen0[gen[0]] <= wr_gen0[gen[0]] + 1;
          if (wr_epoch[0] < first_new[0]) begin
            $display("  FAIL: t=%0d an old guest's write (epoch %0d) reached unit 0's image %0d", cyc, wr_epoch[0], gen[0]);
            fails = fails + 1;
          end
        end
        if (!req_a && d_sd_wr) begin
          wr_gen1[gen[1]] <= wr_gen1[gen[1]] + 1;
          if (wr_epoch[1] < first_new[1]) begin
            $display("  FAIL: t=%0d an old guest's write (epoch %0d) reached unit 1's image %0d", cyc, wr_epoch[1], gen[1]);
            fails = fails + 1;
          end
        end
        if (req_a && a_sd_rd && a_sd_lba == GUEST_LBA && rd_epoch[0] < first_new[0]) begin
          $display("  FAIL: t=%0d an old guest's read reached unit 0's image %0d", cyc, gen[0]);
          fails = fails + 1;
        end
        if (!req_a && d_sd_rd && d_sd_lba == GUEST_LBA && rd_epoch[1] < first_new[1]) begin
          $display("  FAIL: t=%0d an old guest's read reached unit 1's image %0d", cyc, gen[1]);
          fails = fails + 1;
        end
      end
    end else begin
      sd_buff_wr   <= !hwrite;
      sd_buff_addr <= widx;
      sd_buff_dout <= {3'd0, widx};
      if (hlast) begin
        hbusy <= 0; sd_buff_wr <= 0; a_sd_ack <= 0; d_sd_ack <= 0;
      end else if (widx == wtotal) hlast <= 1;
      else widx <= widx + 13'd1;
    end
  end

  // ==== CHECKS ====
  integer wd;
  initial begin
    for (wd = 0; wd < 2_000_000; wd = wd + 1) @(posedge clk);
    $fatal(1, "TB_PC9821_HDD_SWAP_WINDOW: watchdog timeout");
  end

  task automatic settle(input integer n);
    integer i;
    begin for (i = 0; i < n; i = i + 1) @(negedge clk); end
  endtask

  task automatic expect_i(input integer got, input integer want, input [8*80-1:0] what);
    begin
      if (got !== want) begin
        $display("  FAIL: %0s: got %0d, want %0d", what, got, want);
        fails = fails + 1;
      end
    end
  endtask

  // One OSD mount pulse on a unit (img_mounted with its size), as pc9821_mount_eject delivers it.
  // Before the pack is loaded no guest has run (pc9821_rom_loader holds cpu_run low), so the next guest is the current epoch.
  task automatic mount(input integer unit, input [63:0] sz);
    begin
      img_size = sz;
      if (unit == 1) img_m3 = 1; else img_m0 = 1;
      img_ok[unit] = (sz >= 64'd512);
      gen[unit] = gen[unit] + 1;
      first_new[unit] = pack_loaded ? epoch + 1 : epoch;
      @(negedge clk);
      img_m0 = 0; img_m3 = 0;
    end
  endtask

  // The ATA's side: one request, answered by req_done or abandoned by the ATA's reset. res: 0 ok, 1 error, 2 abandoned.
  task automatic guest(input integer unit, input wr, output integer res);
    integer k;
    reg exp_ref, have;
    begin
      while (mrst) @(negedge clk);
      exp_ref = bw_open[unit];
      have = img_ok[unit];
      req_unit = (unit == 1); req_lba = GUEST_LBA;
      if (wr) begin req_write = 1; wr_epoch[unit] = epoch; end
      else    begin req_read  = 1; rd_epoch[unit] = epoch; end
      res = 3;
      k = 0;
      @(posedge clk); #1;
      if (req_done) res = req_error ? 1 : 0;
      @(negedge clk);
      req_write = 0; req_read = 0;
      while (res == 3 && k < 4 * FRAME) begin
        @(posedge clk); #1;
        if (req_done) res = req_error ? 1 : 0;
        else if (mrst) res = 2;
        k = k + 1;
        @(negedge clk);
      end
      if (res == 3) begin
        $display("  FAIL: t=%0d a unit %0d request was never answered", cyc, unit);
        fails = fails + 1;
      end
      if (exp_ref) in_win = in_win + 1; else out_win = out_win + 1;
      if (exp_ref && res == 0) begin
        $display("  FAIL: t=%0d a unit %0d request inside the swap window was served", cyc, unit);
        fails = fails + 1;
      end
      if (!exp_ref && have && res == 1) begin
        $display("  FAIL: t=%0d a unit %0d request outside the swap window was refused", cyc, unit);
        fails = fails + 1;
      end
    end
  endtask

  task automatic wait_mounted(input integer unit);
    integer k;
    begin
      k = 0;
      while (!(unit == 1 ? mounted1 : mounted) && k < 4 * FRAME) begin @(negedge clk); k = k + 1; end
      if (!(unit == 1 ? mounted1 : mounted)) begin
        $display("  FAIL: unit %0d never mounted its image", unit);
        fails = fails + 1;
      end
    end
  endtask

  task automatic wait_release;
    integer k;
    begin
      k = 0;
      while (!mrst && k < 3 * FRAME) begin @(negedge clk); k = k + 1; end
      k = 0;
      while (mrst && k < 3 * FRAME) begin @(negedge clk); k = k + 1; end
      if (mrst) begin $display("  FAIL: the machine reset never released"); fails = fails + 1; end
    end
  endtask

  // Wait for a whole frame in which no machine reset is asserted.
  task automatic wait_idle;
    integer r0, n;
    begin
      n = 0;
      r0 = -1;
      while ((r0 != resets_taken || mrst) && n < 8) begin
        r0 = resets_taken;
        settle(FRAME + 1);
        n = n + 1;
      end
    end
  endtask

  // Wait until `cycle` mod FRAME == pos.
  task automatic frame_pos(input integer pos);
    begin
      @(negedge clk);
      while ((cyc % FRAME) != pos) @(negedge clk);
    end
  endtask

  // The old guest keeps issuing requests until the reset takes it; unit `u` must be refused, unit `o` served.
  integer old_err, old_ok, old_after_probe, other_ok, other_err;
  task automatic old_guest(input integer u, input integer exp_unit_mounted, input integer check_other);
    integer r, wasm, e0;
    begin
      old_err = 0; old_ok = 0; old_after_probe = 0; other_ok = 0; other_err = 0;
      e0 = epoch;
      while (!mrst && epoch == e0) begin
        wasm = (u == 1) ? mounted1 : mounted;
        guest(u, 1'b1, r);
        if (r == 0) old_ok = old_ok + 1;
        if (r == 1) old_err = old_err + 1;
        if (wasm && r != 2) old_after_probe = old_after_probe + 1;
        if (!mrst && epoch == e0) begin
          guest(u, 1'b0, r);
          if (r == 0) old_ok = old_ok + 1;
          if (r == 1) old_err = old_err + 1;
        end
        if (check_other && !mrst && epoch == e0) begin
          guest(1 - u, 1'b1, r);
          if (r == 0) other_ok = other_ok + 1;
          if (r == 1) other_err = other_err + 1;
        end
        settle(40);
      end
      expect_i(old_ok, 0, "the old guest's requests to the swapped unit served");
      if (old_err < 4) begin
        $display("  FAIL: only %0d old-guest requests were refused", old_err); fails = fails + 1;
      end
      if (exp_unit_mounted && old_after_probe == 0) begin
        $display("  FAIL: no old-guest write was issued after the new image's probe"); fails = fails + 1;
      end
      if (check_other) begin
        expect_i(other_err, 0, "the other unit's writes answered with an error");
        if (other_ok < 3) begin
          $display("  FAIL: only %0d writes to the other unit were served", other_ok); fails = fails + 1;
        end
      end
    end
  endtask

  // One write the old guest issues around a mount, run beside mount() under fork. res: 0 ok, 1 error, 2 abandoned.
  task automatic raw_write(input integer unit, output integer res);
    begin
      while (mrst) @(negedge clk);
      req_unit = (unit == 1); req_lba = GUEST_LBA; req_write = 1; wr_epoch[unit] = epoch;
      res = 3;
      @(posedge clk); #1;
      if (req_done) res = req_error ? 1 : 0;
      @(negedge clk);
      req_write = 0;
      while (res == 3) begin
        @(posedge clk); #1;
        if (req_done) res = req_error ? 1 : 0;
        else if (mrst) res = 2;
        @(negedge clk);
      end
    end
  endtask

  // ==== STIMULUS ====
  integer r, f0, g, rt0, k, d, ok, tries, u8, rw;
  initial begin
    settle(4);
    reset_async = 0;
    settle(8);

    // B: the boot order - both images mounted before the pack: no window, no reset.
    mount(0, 64'd65536);
    mount(1, 64'd65536);
    wait_mounted(0); wait_mounted(1);
    pack_loaded = 1;
    settle(FRAME + 10);
    rt0 = resets_taken;
    guest(0, 1'b1, r); expect_i(r, 0, "B unit 0 write after a boot-order mount");
    guest(1, 1'b1, r); expect_i(r, 0, "B unit 1 write after a boot-order mount");
    guest(0, 1'b0, r); expect_i(r, 0, "B unit 0 read after a boot-order mount");
    expect_i(resets_taken - rt0, 0, "B resets raised by boot-order mounts");

    $display("  t=%0d S1", cyc);
    // S1 (cases 1 and 3): unit 0 remounted early in a frame; the old guest keeps writing both units until the reset.
    f0 = fails;
    frame_pos(100);
    rt0 = resets_taken;
    mount(0, 64'd65536);
    old_guest(0, 1, 1);
    // S2 (case 2): the first request on the guest's first clock out of the reset lands on the new image.
    g = gen[0];
    while (mrst) @(negedge clk);
    guest(0, 1'b1, r); expect_i(r, 0, "S2 the new guest's first write");
    expect_i(wr_gen0[g], 1, "S2 the new guest's first write lands on the new image");
    guest(1, 1'b1, r); expect_i(r, 0, "S2 the new guest's unit 1 write");
    expect_i(resets_taken - rt0, 1, "S1 resets taken for one swap");
    if (fails != f0) $display("  (S1/S2)");

    for (d = 1; d <= 2; d = d + 1) begin
      f0 = fails;
      frame_pos(200);
      mount(0, 64'd65536);
      g = gen[0];
      wait_release;
      settle(d);
      guest(0, 1'b1, r); expect_i(r, 0, "S2 a write d clocks after the release");
      expect_i(wr_gen0[g], 1, "S2 that write lands on the new image");
      if (fails != f0) $display("  (S2 d=%0d)", d);
    end

    $display("  t=%0d S3", cyc);
    // S3: unit 1 swapped; unit 0 keeps working.
    f0 = fails;
    frame_pos(100);
    mount(1, 64'd65536);
    old_guest(1, 1, 1);
    g = gen[1];
    while (mrst) @(negedge clk);
    guest(1, 1'b1, r); expect_i(r, 0, "S3 the new guest's unit 1 write");
    expect_i(wr_gen1[g], 1, "S3 it lands on unit 1's new image");
    if (fails != f0) $display("  (S3)");

    $display("  t=%0d S4", cyc);
    // S4 (case 4a): a second mount in the middle of the window.
    f0 = fails;
    frame_pos(100);
    rt0 = resets_taken;
    mount(0, 64'd65536);
    settle(1500);
    mount(0, 64'd32768);
    old_guest(0, 1, 0);
    g = gen[0];
    while (mrst) @(negedge clk);
    guest(0, 1'b1, r); expect_i(r, 0, "S4 the new guest's write after two swaps");
    expect_i(wr_gen0[g], 1, "S4 it lands on the last image");
    expect_i(resets_taken - rt0, 1, "S4 resets taken for two swaps in one frame");
    if (fails != f0) $display("  (S4)");

    $display("  t=%0d S5", cyc);
    // S5 (case 4b): the second mount -3..+8 clocks around the first mount's reset take (the frame end).
    for (k = -3; k <= 8; k = k + 1) begin
      f0 = fails;
      wait_idle;
      frame_pos(200);
      mount(0, 64'd65536);
      wait_mounted(0);
      guest(0, 1'b1, r); expect_i(r, 1, "S5 the old guest's write in the window");
      frame_pos((FRAME - 1 + k + FRAME) % FRAME);
      mount(0, 64'd65536);
      g = gen[0];
      // A guest that starts after the last reset writes the last image; the old one never does (host monitor).
      ok = 0; tries = 0;
      while (!ok && tries < 400) begin
        guest(0, 1'b1, r);
        if (r == 0) ok = 1;
        else settle(40);
        tries = tries + 1;
      end
      expect_i(ok, 1, "S5 a later guest's write is served");
      expect_i(wr_gen0[g], 1, "S5 it lands on the last image");
      if (fails != f0) $display("  (S5 k=%0d)", k);
    end

    $display("  t=%0d S6", cyc);
    // S6: an eject, then an image inserted into the empty slot.
    f0 = fails;
    frame_pos(100);
    mount(0, 64'd0);
    old_guest(0, 0, 1);
    while (mrst) @(negedge clk);
    guest(0, 1'b1, r); expect_i(r, 1, "S6 a write to the ejected drive");
    frame_pos(100);
    mount(0, 64'd65536);
    old_guest(0, 1, 1);
    g = gen[0];
    while (mrst) @(negedge clk);
    guest(0, 1'b1, r); expect_i(r, 0, "S6 the new guest's write after the insert");
    expect_i(wr_gen0[g], 1, "S6 it lands on the inserted image");
    if (fails != f0) $display("  (S6)");

    $display("  t=%0d S7", cyc);
    // S7: slot 3 mounted while bank 1 is the CD-ROM: no reset and hdd_quiet[1] stays low (unit 1 is not on the IDE
    // bus, matching pc9821_disk_change_reset C5); switching bank 1 back to HDD2 then raises a reset and holds unit 1
    // quiet until that reset releases while unit 0 keeps working.
    f0 = fails;
    bank1_hdd = 0;
    wait_release;
    rt0 = resets_taken;
    mount(1, 64'd65536);
    first_new[1] = epoch;
    wait_mounted(1);
    settle(2 * FRAME);
    expect_i(resets_taken - rt0, 0, "S7 resets raised by a slot-3 mount on the CD bank");
    expect_i(hdd_quiet[1], 0, "S7 hdd_quiet[1] stays low on a slot-3 mount in CD-ROM mode");
    guest(0, 1'b1, r); expect_i(r, 0, "S7 unit 0 write");
    frame_pos(100);
    g = gen[1];
    first_new[1] = epoch + 1;
    bank1_hdd = 1;
    @(negedge clk);
    guest(1, 1'b1, r); expect_i(r, 1, "S7 unit 1 write after CD->HDD2 switch before reset");
    guest(0, 1'b1, r); expect_i(r, 0, "S7 unit 0 write before reset");
    wait_release;
    guest(1, 1'b1, r); expect_i(r, 0, "S7 unit 1 write after the reset");
    expect_i(wr_gen1[g], 1, "S7 it lands on unit 1's image");
    if (fails != f0) $display("  (S7)");

    $display("  t=%0d S8", cyc);
    // S8: the old guest's write issued 40 clocks before to 3 clocks after the mount, on each unit: one the host took
    // before the mount stays on the old image, one issued from the mount's clock on is refused, and none reaches the new image.
    for (u8 = 0; u8 < 2; u8 = u8 + 1)
    for (k = -40; k <= 3; k = k + 1) begin
      f0 = fails;
      wait_idle;
      frame_pos(200);
      fork
        begin settle(50); mount(u8, 64'd65536); end
        begin settle(50 + k); raw_write(u8, rw); end
      join
      if (k >= 0 && rw != 1) begin
        $display("  FAIL: a write issued %0d clocks after the mount was not refused (res %0d)", k, rw); fails = fails + 1;
      end
      g = gen[u8];
      while (!mrst) @(negedge clk);
      while (mrst) @(negedge clk);
      guest(u8, 1'b1, r); expect_i(r, 0, "S8 the new guest's write");
      if (u8 == 0) expect_i(wr_gen0[g], 1, "S8 it lands on the new image");
      else         expect_i(wr_gen1[g], 1, "S8 it lands on the new image");
      if (fails != f0) $display("  (S8 u=%0d k=%0d)", u8, k);
    end

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_HDD_SWAP_WINDOW: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_HDD_SWAP_WINDOW: FAIL (%0d errors)", fails);
  end

endmodule
