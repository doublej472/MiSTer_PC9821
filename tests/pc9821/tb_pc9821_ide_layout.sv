`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_IDE_LAYOUT: At the OSD IDE bank 1 field's default (the CD-ROM; tb_pc9821_ide_bank1_hdd covers the second hard disk) the built-in IDE layout is fixed in pc9821_system whatever the build and the media: in the build WITHOUT the CD (CDROM_EN 0) and in the build WITH it (CDROM_EN 1), the one hard disk (hps_io slot 0) answers as bank 0's master - 0x0432 = 0x00, 0x064C = 0xA0: STATUS 0x50, ERROR 0x01, cylinder 0x00/0x00 (an ATA, not a packet, signature) and 0x0433 = 0x00 with nothing pending - and the CD-ROM, when built, as bank 1's master - STATUS 0x00, 0x0642 = 0x01 and the 0x14/0xEB ATAPI signature the Xe10 IDE ROM's presence test reads - with bank 1 an empty connector without it (the measured empty-bank float: 0x064E = 0x064C = 0x0E, 0x074E = 0x0F); port 0xF0 reports exactly that, bit 5 = the hard disk (clear once it is mounted) and bit 6 = the CD drive (clear only in the CD build), so the Xe10 strap reads 0xE9 then 0xC9 without the CD and 0xA9 then 0x89 with it, the stock CD-equipped Xe10's 0x89; and in the CD build a disc mount and an eject move none of it. And a SOFTWARE REBOOT resets the drives in both builds: after INITIALIZE DEVICE PARAMETERS has left ERROR at 0x00, the SHUT0/SHUT1 BSR bytes and the BIOS reset entry's 0x534 toggle (BANK7@0xFD81F) bring back bank 0's post-reset signature (STATUS 0x50, ERROR 0x01) that the Xe10 IDE ROM's presence check requires, as NP2kai's ideio_basereset on its CPU reset (devinit `drv->error = IDEERR_AMNF`) and QEMU's armed-0x534 machine reset do; FAIL-FIRST, because the task file kept ERROR 0x00 and the re-POST after a Windows 95 restart found no disk.
//
// The reference for the layout is the stock CD-equipped PC-9821Xe10 (its hard disk on the first
// IDE connector, bank 0; its CD-ROM on the second, bank 1) and NP2kai's default (the hard disk at
// IDE unit 0, the CD-ROM at unit 2). The probed Xe10 answers at bank 1 (docs/probes/IDE.TXT)
// only because its CF card sits in the CD connector; the core follows the stock layout.
// The individual values:
//   * port 0xF0 bits 5/6 are the two connectors' drive-present lines, active low (the Xe10 ITF's
//     IDE drive bitmap, BANK4@0x19DF-0x19F2, and its 0x457 byte, BANK4@0x1B6C-0x1B8F); the
//     measured Xe10 byte 0xA9 (docs/probes/PORTS.TXT) has bit 5 set (bank 0 empty) and bit 6
//     clear (the CF card on bank 1). So: no hard disk and no CD -> 0xA9 | 0x40 = 0xE9; the disk
//     alone -> 0xC9; the CD alone -> 0xA9; both -> 0x89.
//   * an ATA hard disk's idle STATUS at its live bank is 0x50 (docs/probes/ATA.TXT: 0x064E = 0x50),
//     its ERROR after the power-on diagnostic 0x01 (the Xe10 IDE ROM accepts the unit only so),
//     its cylinder registers 0x00/0x00 (ATA-3: the packet signature 0x14/0xEB is a CD's), and
//     0x0433 = 0x00 there with nothing pending: it is the per-bank interrupt-pending port,
//     00 at every bank on the machine (docs/probes/KIT1-XE10-IDE1.TXT:4-14 `433=00`), not
//     NP2kai ideio_i433's connect flag.
//   * an ATAPI master at power-on: STATUS 0x00, ERROR 0x01, 0x0648/0x064A = 0x14/0xEB - the Xe10
//     IDE ROM's pre-reset presence test (BANK3@0x0D39), NP2kai's signature.
//   * an empty bank floats 0x0E across 0x0642-0x064E and 0x0F at 0x074C/0x074E (the probed Xe10
//     at its empty bank 0: probes/R10.TXT, JOY.TXT, WIN.TXT).

`default_nettype none

module tb_pc9821_ide_layout;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg reset = 1;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;
  integer errors = 0;

  // ==== DUT ====
  reg         ioctl_download = 1'b0;
  reg         ioctl_wr = 1'b0;
  reg  [26:0] ioctl_addr = 27'd0;
  reg  [15:0] ioctl_dout = 16'd0;
  wire        ioctl_wait_hd, ioctl_wait_cd;
  reg         hdd_mount_hd = 1'b0, hdd_mount_cd = 1'b0;
  reg         cd_mount = 1'b0;
  reg  [63:0] cd_size = 64'd0;
  localparam [63:0] HDD_BYTES = 64'd4_194_304;
  wire        img_rd_hd, img_wr_hd, img_rd_cd, img_wr_cd;
  wire [31:0] img_lba_hd, img_lba_cd;
  wire [5:0]  img_blk_hd, img_blk_cd;
  reg         img_ack_hd = 1'b0, img_ack_cd = 1'b0;
  reg  [12:0] hd_buff_addr = 13'd0;
  reg         hd_buff_wr = 1'b0;

  pc9821_system #(.SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .CDROM_EN(1'b0), .CDROM_AUDIO_EN(1'b0)) dut_hd (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0), .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0), .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(ioctl_download), .ioctl_index(16'd0), .ioctl_wr(ioctl_wr),
      .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait_hd),
      .img_mounted(hdd_mount_hd), .img_readonly(1'b0), .img_size(HDD_BYTES),
      .img_lba(img_lba_hd), .img_blk_cnt(img_blk_hd), .img_rd(img_rd_hd), .img_wr(img_wr_hd),
      .img_ack(img_ack_hd),
      .img_buff_addr(hd_buff_addr), .img_buff_din(16'd0), .img_buff_wr(hd_buff_wr),
      .cd_mounted(1'b0), .cd_size(64'd0), .cd_ack(1'b0), .cdda_req(1'b0), .cdda_req4(1'b0), .cdda_played(1'b0), .cdda_flush(),
      .ps2_key(11'd0),
      .dbg_uart_byte(), .dbg_uart_we(), .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7));

  wire        cd_rd;
  wire [31:0] cd_lba;
  wire [5:0]  cd_blk_cnt;
  reg         cd_ack = 1'b0, cd_buff_wr = 1'b0;
  reg  [12:0] cd_buff_addr = 13'd0;
  pc9821_system #(.SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .CDROM_EN(1'b1), .CDROM_AUDIO_EN(1'b1)) dut_cd (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0), .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0), .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(ioctl_download), .ioctl_index(16'd0), .ioctl_wr(ioctl_wr),
      .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait_cd),
      .img_mounted(hdd_mount_cd), .img_readonly(1'b0), .img_size(HDD_BYTES),
      .img_lba(img_lba_cd), .img_blk_cnt(img_blk_cd), .img_rd(img_rd_cd), .img_wr(img_wr_cd),
      .img_ack(img_ack_cd),
      .img_buff_addr(cd_buff_addr), .img_buff_din(16'd0), .img_buff_wr(cd_buff_wr),
      .cd_mounted(cd_mount), .cd_size(cd_size), .cd_ack(cd_ack), .cdda_req(1'b0), .cdda_req4(1'b0), .cdda_played(1'b0), .cdda_flush(),
      .cd_rd(cd_rd), .cd_lba(cd_lba), .cd_blk_cnt(cd_blk_cnt),
      .ps2_key(11'd0),
      .dbg_uart_byte(), .dbg_uart_we(), .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7));

  always @(negedge clk_sys) begin : hd_host
    integer words, w;
    if (img_rd_hd && !img_ack_hd) begin
      words = (img_blk_hd + 1) * 256;
      repeat (6) @(negedge clk_sys);
      img_ack_hd = 1;
      repeat (3) @(negedge clk_sys);
      for (w = 0; w < words; w = w + 1) begin
        hd_buff_addr = 13'(w);
        hd_buff_wr = 1; @(negedge clk_sys); hd_buff_wr = 0; @(negedge clk_sys);
      end
      repeat (2) @(negedge clk_sys);
      img_ack_hd = 0;
    end
  end

  always @(negedge clk_sys) begin : cd_host
    integer words, w;
    if (cd_rd && !cd_ack) begin
      words = (cd_blk_cnt + 1) * 256;
      repeat (6) @(negedge clk_sys);
      cd_ack = 1;
      repeat (3) @(negedge clk_sys);
      for (w = 0; w < words; w = w + 1) begin
        cd_buff_addr = 13'(w);
        cd_buff_wr = 1; @(negedge clk_sys); cd_buff_wr = 0; @(negedge clk_sys);
      end
      repeat (2) @(negedge clk_sys);
      cd_ack = 0;
    end else if (img_rd_cd && !img_ack_cd) begin
      words = (img_blk_cd + 1) * 256;
      repeat (6) @(negedge clk_sys);
      img_ack_cd = 1;
      repeat (3) @(negedge clk_sys);
      for (w = 0; w < words; w = w + 1) begin
        cd_buff_addr = 13'(w);
        cd_buff_wr = 1; @(negedge clk_sys); cd_buff_wr = 0; @(negedge clk_sys);
      end
      repeat (2) @(negedge clk_sys);
      img_ack_cd = 0;
    end
  end

  int id_hd, id_cd;

  task automatic fail(input string message);
    begin
      $display("FAIL: %s", message);
      errors = errors + 1;
    end
  endtask

  task automatic load_packs_and_wait_cpus();
    integer waited;
    begin
      @(negedge clk_sys);
      ioctl_download = 1'b1;
      repeat (4) @(negedge clk_sys);
      while (ioctl_wait_hd || ioctl_wait_cd) @(negedge clk_sys);
      ioctl_addr = 27'h00F_FFFE;
      ioctl_dout = 16'hFFFF;
      ioctl_wr   = 1'b1;
      @(negedge clk_sys);
      ioctl_wr   = 1'b0;
      while (ioctl_wait_hd || ioctl_wait_cd) @(negedge clk_sys);
      repeat (2) @(negedge clk_sys);
      ioctl_download = 1'b0;
      waited = 0;
      while (z486_bfm_pkg::obs_reset_n[id_hd] !== 1'b1 ||
             z486_bfm_pkg::obs_reset_n[id_cd] !== 1'b1) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 1_200_000) $fatal(1, "TB_PC9821_IDE_LAYOUT: FAIL - CPUs never left reset after pack load");
      end
      repeat (16) @(negedge clk_sys);
    end
  endtask

  task automatic io_byte(input bit cd, input [15:0] port, input bit wr, input [7:0] wdata,
                         output [7:0] rdata);
    int id;
    logic prev_rsp;
    integer waited;
    reg [31:0] got, din_w;
    begin
      id = cd ? id_cd : id_hd;
      din_w = 32'd0;
      din_w[{port[1:0], 3'b000} +: 8] = wdata;
      @(negedge clk_sys);
      prev_rsp = z486_bfm_pkg::rsp_tog[id];
      z486_bfm_pkg::req_io[id]    = 1'b1;
      z486_bfm_pkg::req_write[id] = wr;
      z486_bfm_pkg::req_line[id]  = 1'b0;
      z486_bfm_pkg::req_addr[id]  = {16'd0, port[15:2]};
      z486_bfm_pkg::req_be[id]    = 4'b0001 << port[1:0];
      z486_bfm_pkg::req_burst[id] = 8'd1;
      z486_bfm_pkg::req_wdata[id] = din_w;
      z486_bfm_pkg::req_tog[id]   = ~z486_bfm_pkg::req_tog[id];
      waited = 0;
      while (z486_bfm_pkg::rsp_tog[id] === prev_rsp) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 5000) $fatal(1, "TB_PC9821_IDE_LAYOUT: FAIL - an I/O access to %04x never completed", port);
      end
      got = z486_bfm_pkg::rsp_rdata[id];
      rdata = got[{port[1:0], 3'b000} +: 8];
      repeat (4) @(negedge clk_sys);
    end
  endtask

  task automatic wr(input bit cd, input [15:0] port, input [7:0] data);
    reg [7:0] ignored;
    io_byte(cd, port, 1'b1, data, ignored);
  endtask

  task automatic expect8(input bit cd, input [15:0] port, input [7:0] want, input string what);
    reg [7:0] got;
    begin
      io_byte(cd, port, 1'b0, 8'h00, got);
      if (got !== want)
        fail($sformatf("[%s] %s: port %04x read %02x, want %02x", cd ? "CD build" : "no-CD build",
                       what, port, got, want));
    end
  endtask

  task automatic expect_hdd_on_bank0(input bit cd, input string when);
    begin
      wr(cd, 16'h0432, 8'h00); wr(cd, 16'h064C, 8'hA0);
      expect8(cd, 16'h064E, 8'h50, {when, ": bank 0's master STATUS (the hard disk, idle)"});
      expect8(cd, 16'h0642, 8'h01, {when, ": bank 0's master ERROR (post-diagnostic)"});
      expect8(cd, 16'h0648, 8'h00, {when, ": bank 0's master cylinder low (ATA, not ATAPI)"});
      expect8(cd, 16'h064A, 8'h00, {when, ": bank 0's master cylinder high (ATA, not ATAPI)"});
      expect8(cd, 16'h0433, 8'h00, {when, ": 0x0433 at bank 0 with nothing pending"});
    end
  endtask

  task automatic expect_bank1(input bit cd, input string when);
    begin
      wr(cd, 16'h0432, 8'h01); wr(cd, 16'h064C, 8'hA0);
      if (cd) begin
        expect8(cd, 16'h064E, 8'h00, {when, ": bank 1's master STATUS (the ATAPI CD-ROM)"});
        expect8(cd, 16'h0642, 8'h01, {when, ": bank 1's master ERROR"});
        expect8(cd, 16'h0648, 8'h14, {when, ": bank 1's master signature low (ATAPI)"});
        expect8(cd, 16'h064A, 8'hEB, {when, ": bank 1's master signature high (ATAPI)"});
      end else begin
        expect8(cd, 16'h064E, 8'h0E, {when, ": bank 1 is an empty connector (STATUS floats)"});
        expect8(cd, 16'h064C, 8'h0E, {when, ": bank 1 is an empty connector (0x064C floats)"});
        expect8(cd, 16'h074E, 8'h0F, {when, ": bank 1 is an empty connector (0x074E floats)"});
      end
      wr(cd, 16'h0432, 8'h00);
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (8) @(negedge clk_sys);
    id_hd = z486_bfm_pkg::find_inst("dut_hd");
    id_cd = z486_bfm_pkg::find_inst("dut_cd");
    reset = 0;
    load_packs_and_wait_cpus();

    expect8(0, 16'h00F0, 8'hE9, "(a) port 0xF0 with no hard disk and no CD drive");
    expect8(1, 16'h00F0, 8'hA9, "(a) port 0xF0 with no hard disk, the CD drive built");
    expect_bank1(0, "(a)");
    expect_bank1(1, "(a)");

    @(negedge clk_sys); hdd_mount_hd = 1; hdd_mount_cd = 1;
    @(negedge clk_sys); hdd_mount_hd = 0; hdd_mount_cd = 0;
    repeat (2000) @(negedge clk_sys);
    expect8(0, 16'h00F0, 8'hC9, "(b) port 0xF0 with the hard disk, no CD drive");
    expect8(1, 16'h00F0, 8'h89, "(b) port 0xF0 with the hard disk and the CD drive (the stock Xe10)");
    expect_hdd_on_bank0(0, "(b)");
    expect_hdd_on_bank0(1, "(b)");
    expect_bank1(0, "(b)");
    expect_bank1(1, "(b)");
    if (errors != 0) $fatal(1, "TB_PC9821_IDE_LAYOUT: FAIL - the fixed layout does not hold (%0d errors)", errors);

    @(negedge clk_sys); cd_size = 64'd2048 * 64'd300; cd_mount = 1;
    @(negedge clk_sys); cd_mount = 0;
    repeat (20000) @(negedge clk_sys);
    expect8(1, 16'h00F0, 8'h89, "(c) port 0xF0 after a disc mount");
    expect_hdd_on_bank0(1, "(c) disc mounted");
    wr(1, 16'h0432, 8'h01); wr(1, 16'h064C, 8'hA0);
    expect8(1, 16'h0648, 8'h14, "(c) disc mounted: bank 1's master signature low (ATAPI)");
    expect8(1, 16'h064A, 8'hEB, "(c) disc mounted: bank 1's master signature high (ATAPI)");
    wr(1, 16'h0432, 8'h00);
    @(negedge clk_sys); cd_size = 64'd0; cd_mount = 1;
    @(negedge clk_sys); cd_mount = 0;
    repeat (2000) @(negedge clk_sys);
    expect8(1, 16'h00F0, 8'h89, "(c) port 0xF0 after an eject");
    expect_hdd_on_bank0(1, "(c) ejected");
    wr(1, 16'h0432, 8'h01); wr(1, 16'h064C, 8'hA0);
    expect8(1, 16'h0648, 8'h14, "(c) ejected: bank 1's master signature low (ATAPI)");
    expect8(1, 16'h064A, 8'hEB, "(c) ejected: bank 1's master signature high (ATAPI)");

    for (int b = 0; b < 2; b++) begin
      wr(b, 16'h0432, 8'h00); wr(b, 16'h064C, 8'hA7); wr(b, 16'h0644, 8'h11);
      wr(b, 16'h064E, 8'h91);
      repeat (200) @(negedge clk_sys);
      expect8(b, 16'h0642, 8'h00, "(d) ERROR after INITIALIZE DEVICE PARAMETERS (the precondition)");
      wr(b, 16'h0037, 8'h0B); wr(b, 16'h0037, 8'h0F);
      // Software reboot resets the drives: NP2kai pccore.c ideio_basereset, ideio.c devinit error = IDEERR_AMNF; Xe10 IDE ROM presence check BANK3 D800:0D7B wants ERROR 0x01.
      wr(b, 16'h0534, 8'h7F);
      begin : wait_soft_rst
        integer w_rst;
        int id_b;
        id_b = b ? id_cd : id_hd;
        w_rst = 0;
        repeat (4) @(negedge clk_sys);
        while (z486_bfm_pkg::obs_reset_n[id_b] !== 1'b1 && w_rst < 5000) begin
          @(negedge clk_sys);
          w_rst = w_rst + 1;
        end
      end
      repeat (200) @(negedge clk_sys);
      expect_hdd_on_bank0(b, "(d) after the 0x534 software reboot");
    end

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_IDE_LAYOUT: FAIL - %0d check(s) failed", errors);
    $display("TB_PC9821_IDE_LAYOUT: PASS");
    $finish;
  end

  initial begin
    #100_000_000;
    $fatal(1, "TB_PC9821_IDE_LAYOUT: TIMEOUT");
  end
endmodule
