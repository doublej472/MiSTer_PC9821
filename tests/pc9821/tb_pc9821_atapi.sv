
`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATAPI: The CD-ROM answers as bank 1's ATAPI MASTER with the REAL pc9821_ata's one disk on bank 0, every expected value taken from NP2kai (cbus/ideio.c, cbus/atapicmd.c), from the Xe10's own IDE ROM or from the image the host model serves, never from the RTL: the IDE ROM's probe of bank 1's master (BANK3@0x0A0A) passes step by step - the pre-reset presence test (STATUS 0x00, the 0xEB/0x14 signature marking the unit ATAPI, ERROR 0x01), IDENTIFY DEVICE ending ERR+ABRT, the ready poll with its SRST-and-retry, and a PACKET INQUIRY whose byte 0 is 5 - so the ROM records a CD-ROM; device 0 on bank 1 reads the signature 0x01/0x01/0x14/0xEB with STATUS 0x00 after DEVICE RESET (ERROR 0x01, an interrupt) and 0x51/ERROR 0x01 after an SRST pulse, device 1 on bank 1 is an absent slave (0x0640, STATUS and drive/head read 0x0E and 0x0641 reads 0xFF as the Xe10 IDE640 row `IDE bank=01 dh=B0 r640=0E r641=FF FF r64E=0E r64C=0E`, FAIL-FIRST against the echoed drive/head byte and the ATA-3 STATUS 0x00, the other task-file registers read 0x0E and ALTERNATE STATUS and 0x074E 0x0F as the Xe10 IDETF row (docs/probes/KIT13-XE10-IDE6402.TXT:22), a command for it is not executed, and device 0 selected again reads drive/head 0xA0 and, with BSY and DRQ clear, 0x0641 0xFF as the row `IDE bank=01 dh=A0 r640=A0 r641=FF FF`, FAIL-FIRST against NP2kai's 0), and bank 0's master is the hard disk; IDENTIFY DEVICE aborts with the signature and IDENTIFY PACKET DEVICE returns word 0 = 0x8580 and the model "NEC CD-ROM DRIVE:98"; a PACKET command shows the CoD phase (0x644 = 0x01, DRQ, no interrupt), INQUIRY returns NP2kai's 36 bytes ("NEC     CD-ROM DRIVE:98 1.0 ", type 5, removable) in a data phase whose 0x644/0x648/0x64A say IO and the byte count, then completes with 0x50 and 0x644 = 0x03; TEST UNIT READY with no medium and the first one after a mount answer CHECK with NOT READY / 0x3A in REQUEST SENSE (0x28 once NEC mode is on via MODE SENSE page 0x0F), the next one GOOD; READ CAPACITY returns the sector count and 2048; READ(10) streams each 2048-byte sector of an ISO and of a PCD (from the raw sector's MODE1 user data) through the slot's block handshake in one data phase per sector whose byte count reads 2048 and which raises its own interrupt (one more at the completion, none under nIEN: NP2kai atapi_dataread / cmddone), and a read past the end answers ILLEGAL REQUEST / 0x21; READ TOC format 0 returns the descriptors (LBA, MSF and NEC BCD forms) of a one-track ISO and of a three-track PCD header, lead-out 0xAA; MODE SENSE page 0x2A returns NP2kai's page with medium type 0x03 for a data+audio disc; PLAY AUDIO MSF streams the audio sectors' {R,L} samples into the CD-DA port and READ SUB-CHANNEL reports playing/paused/completed with the current position, which wanders by NP2kai's rand() & 7 frames while paused or completed; and PATACD.SYS's unit probe (bank 0/1, master/slave, IDENTIFY PACKET with the 0xEC fallback, word 0 bits 15:14 = 10, INQUIRY type 5, polled with nIEN, NOP after the packet command) finds the CD at bank 1's master, skips the absent slave at either bank, whose drive/head reads 0x0E (docs/probes/XAUTO2-XE10-IDE640.TXT:4, :7), and finds nothing at the other three units; and the OSD's Eject CD-ROM (pc9821_mount_eject's size-0 event on slot 4, status[11] as the --cdrom top wires it) leaves no medium - TEST UNIT READY answers NOT READY / 0x3A every time and MODE SENSE reports medium type 0x70 - and a re-mount answers NOT READY / 0x28 once (NEC mode), then GOOD, and reads again; and a READ(10) whose block request waits while hps_io streams ANOTHER slot's words takes none of them; and a PLAY AUDIO MSF issued while the previous play's audio sector is still being fetched streams its own first sector whole and completes at its own end (NP2kai's synchronous playaudio: the superseded fetch's completion does not advance the new play); and with nIEN set a drive RELEASES INTRQ (ATA-3 Device Control: high impedance) so an unacknowledged CD request cannot hide the disk's next IRQ9 edge on the ORed line (MAME pc9801.cpp ideirq INPUT_MERGER_ANY_HIGH), while the request itself follows NP2kai's ideio.c - a completion under nIEN neither raises nor clears it and a status read under nIEN does not acknowledge it. 0x0433 reads 00 at bank 1 with nothing pending (the Xe10's `433=00`, not NP2kai ideio_i433's connected-device 0x02), and the CD's pending interrupt is its bit 1 at either bank selection until the status read (qemu-pc98 irq_levels); that bit 1 is ORed in by the bench's own copy of pc9821_system's 0x0433 glue (src/pc9821/core/pc9821_system.sv:840 `cd_irq && (device_io_addr == 16'h0433)`), not by the system decode itself. The MSF converter is pinned at its 4500-frame boundary: a mount of N sectors makes the converter's frame count N + 150 (atapicmd.c's 150-frame lead-in), so media of 4349/4350/4351 and 4424/4425/4426 sectors put the minute compare one frame below, exactly on and one frame above its edge and the seconds step's 74/75/76-frame tail there, and READ TOC MSF/BCD must answer 00:59:74, 01:00:00, 01:00:01, 01:00:74, 01:01:00 and 01:01:01; an ISO past 99 minutes answers NP2kai storemsf's FF:59:74 in the BCD form (449849 sectors 99:59:74, 449850 and 1048575 sectors FF:59:74) and its own 233:03:00 in the binary form at 1048575 sectors. The CD-DA player reads ahead: behind a host that takes 20 ms per slot-4 request (longer than the 13.3 ms one sector lasts) an 800 ms play reaches the real src/soc/cdda.v ring's output whole, every sample in order and equal to the disc with no silent sample inside it; READ SUB-CHANNEL reports NP2kai's dacurpos, the next sector its mixer loads - one past the sector being heard, exactly lba0 + ceil(k / 588) after k samples have reached the speakers (ideio.c playdevaudio increments dacurpos as it loads a sector, before mixing it) - and reports completed only once every sample has left the ring; PAUSE and STOP silence the output at once, a paused drive reports that same position plus NP2kai's rand() & 7, and RESUME refetches from the start of the paused sector with no gap (documented core difference from NP2kai's mid-sector resume: docs/dev/known-differences.md). A sector finishing in the very cycle of a PAUSE is merged into the held position (one past it: READ SUB-CHANNEL answers 0x12 there, and 0x11 after RESUME) and one finishing in a STOP's cycle is discarded with the play (0x13 at position 0, NP2kai stop_daplay). Another disc mounted over a playing one stops the play at once as NP2kai's mixer does when the medium goes away (ideio.c playdevaudio: daflag 0x14): no sample of the old disc reaches the speakers after the mount, no sector of the new disc is fetched, READ SUB-CHANNEL answers 0x14 at NP2kai's position, and the TEST UNIT READY that reports the new disc stops the player (0x13, position 0). A core reset in the middle of a play stops it as NP2kai's ideio_reset does on every machine reset (cbus/cbuscore.c resetfn[]; devinit daflag 0x15): the speakers go silent at once, no audio sector is fetched, the disc stays mounted and READ SUB-CHANNEL answers 0x15 with no position. A play's first sector completing in the very cycle of a PAUSE, or of another disc's mount over the playing one, counts as loaded, as NP2kai's dacurpos counts a sector the moment its mixer reads it (ideio.c playdevaudio): READ SUB-CHANNEL then reports one past it - 0x12 at lba0 + 1 + rand() & 7 with the lowest report (within the jitter's 255-report period) exactly lba0 + 1, and 0x14 at exactly lba0 + 1 - never lba0. A PAUSED play survives an eject and a different disc as it does in NP2kai (ideio_notify touches only the media flags; atapi_cmd_pauseresume tests only daflag 0x12): READ SUB-CHANNEL still answers 0x12 at the same position after the remount, a RESUME before any TEST UNIT READY answers GOOD and 0x11 and streams the NEW disc's samples from the paused sector, and the TEST UNIT READY that reports the new disc then stops the player (0x13, position 0). With NO disc in the drive (an eject clears NP2kai's READY flag) a RESUME of that pause, or a PLAY, answers GOOD with NO SENSE (atapi_cmd_pauseresume / playaudio_sub cmddone) and the play stops with 0x14, not 0x13, as NP2kai's playdevaudio stops it when the device is not READY: READ SUB-CHANNEL answers CHECK with the sense untouched while no disc is in, no sample is streamed, and after a remount it answers 0x14 at exactly the paused dacurpos (or the PLAY's start) with no rand(), a further RESUME changes nothing, and the TEST UNIT READY that reports the disc stops the player (0x13, position 0). A single-track image of raw 2352-byte sectors with no PCD header - the ECMA-130 sync at its start and a size that is a whole number of sectors, NP2kai's openiso/issec2352 image - mounts as one data track of size / 2352 sectors: READ CAPACITY answers that count and 2048, READ TOC one data track (0x14) with the lead-out at it, and READ(10) returns each sector's user bytes 16 bytes in (sec2352_read), or 24 in for MODE2 form 1 (after the CD-ROM XA subheader); the expected bytes are the image's own user data by construction of the ECMA-130 layout; a file that starts with the sync but is not a whole number of 2352-byte sectors reads as an ISO (size / 2048 sectors). A disc change in the middle of a READ(10) fails it as NP2kai's synchronous read does once the old disc is ejected (atapicmd.c atapi_dataread: sxsi_read fails, `drv->asc = 0x21; senderror(drv);`): a change during a data phase lets the buffered sector of the old disc drain whole and then answers CHECK, ILLEGAL REQUEST / 0x21 with no sector of the new disc, and a change while a sector's fetch is at the host presents no data phase and answers the same. A PCD header declaring 255 tracks reads as NP2kai's 99 (diskimage/cd/cdd_cue.c trk[99]): READ TOC answers tracks 1..99 and the lead-out with data length 802, a start track of 100 answers the lead-out alone and 101 answers CHECK. EXECUTE DEVICE DIAGNOSTIC raises INTRQ with nIEN clear and none with nIEN set, and DEVICE RESET, SRST and the diagnostic leave drive/head 0x00 with the signature 01 01 14 EB and ERROR 01, as the Xe10's ATAPI drive does (docs/probes/KIT15-XE10-IDEDG2.TXT:36, :40, :44; FAIL-FIRST: no interrupt and drive/head A0).

// ==== DUT ====

module tb_pc9821_atapi;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  integer errors = 0;

  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] ata_dout, cd_dout;
  wire cd_own, cd_irq, cd_xfer, ata_irq;
  wire ide_bank1_sel, ide_b2_sel;
  wire [7:0] dout = cd_own ? cd_dout : (ata_dout | {6'd0, cd_irq && (io_addr == 16'h0433), 1'b0});

  `PC9821_ATA_ADDR_DECODE(ata_dec, io_addr)
  `PC9821_ATAPI_ADDR_DECODE(cd_dec, io_addr)

  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_ata ata (
      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr),
      .tf_sel(ata_dec_tf_sel), .tf_reg(ata_dec_tf_reg),
      .ctl_sel(ata_dec_ctl_sel), .ctl_addr(ata_dec_ctl_addr),
      .aux_sel(ata_dec_aux_sel), .aux_reg(ata_dec_aux_reg),
      .io_din(io_din), .io_dout(ata_dout),
      .ide_bank1_sel(ide_bank1_sel), .ide_b2_sel(ide_b2_sel),
      .mounted(1'b1), .readonly(1'b0), .capacity(32'd20160),

      .block_read(), .block_write(), .block_lba(),
      .block_done(1'b0), .block_error(1'b0), .block_buf_we(1'b0), .block_buf_addr(8'd0),
      .block_buf_data(16'd0), .block_rd_addr(8'd0), .block_rd_data(),
      .irq(ata_irq), .dbg_state(), .dbg_cmd(), .dbg_lba(), .dbg_sec()
  );
  /* verilator lint_on PINCONNECTEMPTY */

  reg         img_mounted = 0;
  reg  [63:0] img_size = 0;
  wire [31:0] sd_lba;
  wire [5:0]  sd_blk_cnt;
  wire        sd_rd;
  reg         sd_ack = 0, sd_buff_wr = 0;
  reg  [12:0] sd_buff_addr = 0;
  reg  [15:0] sd_buff_dout = 0;
  reg         cdda_req = 1;
  wire        cdda_wr;
  wire [31:0] cdda_data;
  wire [7:0]  log_byte;
  reg  clk_audio = 0;
  always #20.345 clk_audio = ~clk_audio;
  reg  use_real_cdda = 0;
  wire real_cdda_req;
  wire [15:0] real_cdda_l, real_cdda_r;
  wire cdda_req_mux = use_real_cdda ? real_cdda_req : cdda_req;
  wire cdda_flush;
  reg  [9:0] pm_n = 0;
  reg        pm_played = 0;
  always @(posedge clk) begin
    pm_played <= 1'b0;
    if (cdda_flush) pm_n <= 10'd0;
    else if (cdda_wr) begin
      if (pm_n == 10'd587) begin pm_n <= 10'd0; pm_played <= 1'b1; end
      else pm_n <= pm_n + 10'd1;
    end
  end
  wire real_cdda_req4, real_cdda_played;
  reg  c23_quiet = 0;
  wire cdda_req4_mux   = use_real_cdda ? real_cdda_req4 : (cdda_req && !c23_quiet);
  // Public-I/O packet/fetch shadow tracker (replaces all hierarchical DUT peeks).
  reg       sh_dev1 = 1'b0;
  reg       sh_in_pkt = 1'b0;
  reg [2:0] sh_pkt_w = 3'd0;
  reg [7:0] sh_data_lo = 8'h00;
  reg [7:0] sh_cdb0 = 8'h00;
  reg       sh_exec_go = 1'b0;
  always @(posedge clk) begin
    if (!rst_n) begin
      sh_dev1    <= 1'b0;
      sh_in_pkt  <= 1'b0;
      sh_pkt_w   <= 3'd0;
      sh_data_lo <= 8'h00;
      sh_cdb0    <= 8'h00;
      sh_exec_go <= 1'b0;
    end else begin
      sh_exec_go <= 1'b0;
      if (io_wr && ide_bank1_sel) begin
        if (io_addr == 16'h064C) sh_dev1 <= io_din[4];
        else if (io_addr == 16'h074C && io_din[2]) sh_in_pkt <= 1'b0;
        else if (io_addr == 16'h064E) begin
          if (io_din == 8'h08 || io_din == 8'h90) begin
            sh_in_pkt <= 1'b0;
            sh_dev1   <= 1'b0;
          end else if (!sh_dev1 && io_din == 8'hA0) begin
            sh_in_pkt <= 1'b1;
            sh_pkt_w  <= 3'd0;
          end
        end else if (!sh_dev1 && sh_in_pkt && io_addr == 16'h0640) begin
          sh_data_lo <= io_din;
        end else if (!sh_dev1 && sh_in_pkt && io_addr == 16'h0641) begin
          if (sh_pkt_w == 3'd0) sh_cdb0 <= sh_data_lo;
          if (sh_pkt_w == 3'd5) begin
            sh_in_pkt  <= 1'b0;
            sh_exec_go <= 1'b1;
          end else begin
            sh_pkt_w <= sh_pkt_w + 3'd1;
          end
        end
      end
    end
  end
  reg  [7:0] c23_op = 8'h00;
  wire c23_hit = (c23_op != 8'h00) && sh_exec_go && (sh_cdb0 == c23_op);
  wire cdda_played_mux = use_real_cdda ? real_cdda_played : ((pm_played && !c23_quiet) || c23_hit);
  /* verilator lint_off PINMISSING */
  cdda #(24576000) real_cdda (
      .CLK(clk), .CDDA_REQ(real_cdda_req), .CDDA_REQ4(real_cdda_req4), .CDDA_PLAYED(real_cdda_played),
      .CDDA_FLUSH(cdda_flush && use_real_cdda),
      .CDDA_WR(cdda_wr && use_real_cdda), .CDDA_DATA(cdda_data),
      .VOLUME_L(4'hF), .VOLUME_R(4'hF), .CLK_AUDIO(clk_audio), .AUDIO_CE(real_cdda_ce),
      .AUDIO_L(real_cdda_l), .AUDIO_R(real_cdda_r));
  /* verilator lint_on PINMISSING */
  wire real_cdda_ce;
  integer c13_k = 0, c13_bad = 0, c13_lba0 = 0, c13_gap = 0, c13_want = 0;
  bit     c13_hold = 0;
  always @(posedge clk_audio) if (use_real_cdda && real_cdda_ce) begin
    automatic integer l = c13_lba0 + (c13_k * 4) / 2352;
    automatic integer i = (c13_k * 4) % 2352;
    automatic logic [15:0] wl = {abyte(l, i + 1), abyte(l, i)};
    automatic logic [15:0] wr = {abyte(l, i + 3), abyte(l, i + 2)};
    if (real_cdda_l != 0 || real_cdda_r != 0) begin
      if (real_cdda_l !== wl || real_cdda_r !== wr) c13_bad = c13_bad + 1;
      c13_k = c13_k + 1;
    end else if (!c13_hold && c13_k > 0 && c13_k < c13_want && (wl != 0 || wr != 0))
      c13_gap = c13_gap + 1;
  end
  wire        log_we;
  integer subq_k = 0;
`ifndef NO_CD
  always @(posedge clk) if (sh_exec_go && sh_cdb0 == 8'h42) subq_k <= c13_k;
`endif
  // dacurpos is the next sector NP2kai's mixer loads (ideio.c playdevaudio): after k samples lba0 + ceil(k / 588).
  function automatic integer np2_pos_lo(input integer lba0, input integer k);
    np2_pos_lo = lba0 + ((k < 3 ? 0 : k - 3) + 587) / 588;
  endfunction
  function automatic integer np2_pos_hi(input integer lba0, input integer k);
    np2_pos_hi = lba0 + (k + 3 + 587) / 588;
  endfunction

  reg         osd_eject_cd = 0;
  wire [4:0]  me_mounted;
  wire [63:0] me_size;
`ifdef NO_CD_EJECT
  wire [4:0]  me_eject = 5'b00000;
`else
  wire [4:0]  me_eject = {osd_eject_cd, 4'b0000};
`endif
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_mount_eject #(.N(5)) mount_eject (
      .clk(clk), .hps_mounted({img_mounted, 4'b0000}), .hps_size(img_size), .hps_readonly(1'b0),
      .eject_req(me_eject), .img_mounted(me_mounted), .img_size(me_size), .img_readonly()
  );
  /* verilator lint_on PINCONNECTEMPTY */

`ifndef NO_CD
  pc9821_atapi #(.AUDIO_EN(1'b1), .LOG_EN(1'b1), .SYS_CLOCK_HZ(100_000)) /* time-scaled instance */ cd (
      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr),
      .tf_sel(cd_dec_tf_sel), .tf_reg(cd_dec_tf_reg),
      .ctl_sel(cd_dec_ctl_sel), .ctl_addr(cd_dec_ctl_addr),
      .bank1_in(ide_bank1_sel), .bank_b2_in(ide_b2_sel),
      .io_din(io_din), .io_dout(cd_dout),
      .io_own(cd_own), .irq(cd_irq), .xfer(cd_xfer),
      .img_mounted(me_mounted[4]), .img_size(me_size),
      .sd_lba(sd_lba), .sd_blk_cnt(sd_blk_cnt), .sd_rd(sd_rd), .sd_ack(sd_ack),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
      .cdda_req(cdda_req_mux), .cdda_req4(cdda_req4_mux), .cdda_played(cdda_played_mux),
      .cdda_flush(cdda_flush), .cdda_wr(cdda_wr), .cdda_data(cdda_data),
      .log_byte(log_byte), .log_we(log_we), .log_accept(1'b1)
  );
`else
  assign cd_dout = 8'hFF; assign cd_own = 1'b0; assign cd_irq = 1'b0; assign cd_xfer = 1'b0;
  assign sd_lba = 32'd0; assign sd_blk_cnt = 6'd0; assign sd_rd = 1'b0;
  assign cdda_wr = 1'b0; assign cdda_data = 32'd0;
  assign log_byte = 8'h00; assign log_we = 1'b0;
`endif
  byte unsigned logq[$];
  always @(posedge clk) if (log_we) logq.push_back(log_byte);

  task automatic fail(input string msg);
    begin
      errors = errors + 1;
      $display("FAIL: %s", msg);
    end
  endtask

  // ==== the images ====
  localparam integer ISO_SECS = 20;
  localparam integer PCD_SECS = 30;
  function automatic [7:0] dbyte(input integer l, input integer i);
    dbyte = 8'((i ^ (i >> 8) * 29) + l * 13 + 1);
  endfunction
  integer disc_id = 0;
  function automatic [7:0] abyte(input integer l, input integer i);
    abyte = 8'(l * 91 + i * 7 + 3 + (i >> 8) + disc_id * 53);
  endfunction
  function automatic [7:0] bcd8(input integer v);
    bcd8 = 8'(((v / 10) << 4) | (v % 10));
  endfunction
  byte img [];
  integer pcd_mode = 0;
  integer pcd_secs = PCD_SECS;
  task automatic make_iso;
    begin
      img = new[ISO_SECS * 2048];
      for (int l = 0; l < ISO_SECS; l++)
        for (int i = 0; i < 2048; i++) img[l * 2048 + i] = dbyte(l, i);
      pcd_mode = 0;
    end
  endtask
  task automatic pcd_entry(input integer e, input [7:0] ctrl, input integer lba);
    integer f;
    begin
      img[16 + 4 * e] = ctrl;
      img[16 + 4 * e + 1] = 8'(lba); img[16 + 4 * e + 2] = 8'(lba >> 8);
      img[16 + 4 * e + 3] = 8'(lba >> 16);
      img[512 + 4 * e] = 8'(lba >> 24); img[512 + 4 * e + 1] = 8'(lba >> 16);
      img[512 + 4 * e + 2] = 8'(lba >> 8); img[512 + 4 * e + 3] = 8'(lba);
      f = lba + 150;
      img[1024 + 4 * e] = 0; img[1024 + 4 * e + 1] = 8'(f / 4500);
      img[1024 + 4 * e + 2] = 8'((f / 75) % 60); img[1024 + 4 * e + 3] = 8'(f % 75);
      img[1536 + 4 * e] = 0; img[1536 + 4 * e + 1] = bcd8(f / 4500);
      img[1536 + 4 * e + 2] = bcd8((f / 75) % 60); img[1536 + 4 * e + 3] = bcd8(f % 75);
    end
  endtask
  task automatic make_pcd;
    integer base;
    begin
      img = new[(pcd_secs + 1) * 2352];
      foreach (img[k]) img[k] = 0;
      img[0] = "P"; img[1] = "C"; img[2] = "9"; img[3] = "8";
      img[4] = "C"; img[5] = "D"; img[6] = "0"; img[7] = "1";
      img[8] = 3; img[9] = 1;
      img[12] = 8'(pcd_secs); img[13] = 8'(pcd_secs >> 8);
      pcd_entry(0, 8'h14, 0); pcd_entry(1, 8'h10, 10); pcd_entry(2, 8'h10, 20);
      pcd_entry(3, 8'h10, pcd_secs);
      for (int l = 0; l < pcd_secs; l++) begin
        base = (l + 1) * 2352;
        if (l < 10) begin
          img[base] = 0; for (int i = 1; i < 11; i++) img[base + i] = 8'hFF; img[base + 11] = 0;
          img[base + 15] = 1;
          for (int i = 0; i < 2048; i++) img[base + 16 + i] = dbyte(l, i);
        end else
          for (int i = 0; i < 2352; i++) img[base + i] = abyte(l, i);
      end
      pcd_mode = 1;
    end
  endtask

  localparam integer RAW_SECS = 20;
  task automatic make_raw(input integer n, input integer mode, input integer extra);
    integer base, f, u;
    begin
      img = new[n * 2352 + extra];
      foreach (img[k]) img[k] = 8'hE5;
      for (int l = 0; l < n; l++) begin
        base = l * 2352;
        img[base] = 0; for (int i = 1; i < 11; i++) img[base + i] = 8'hFF; img[base + 11] = 0;
        f = l + 150;
        img[base + 12] = bcd8(f / 4500); img[base + 13] = bcd8((f / 75) % 60);
        img[base + 14] = bcd8(f % 75); img[base + 15] = 8'(mode);
        u = (mode == 2) ? 24 : 16;
        if (mode == 2) begin
          for (int i = 16; i < 24; i++) img[base + i] = 8'h00;
          img[base + 18] = 8'h08; img[base + 22] = 8'h08;
        end
        for (int i = 0; i < 2048; i++) img[base + u + i] = dbyte(l, i);
      end
      pcd_mode = 0;
    end
  endtask
  task automatic mount_img;
    begin
      img_size = img.size();
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      repeat (20000) @(negedge clk);
    end
  endtask

  // ==== hps_io's side of slot 4 ====
  integer host_reqs = 0;
  integer host_sec_reqs = 0;
  integer host_delay = 6;
  bit host_foreign = 0;
  bit       host_hold = 0;
  reg [7:0] hold_op = 8'h00;
  integer   host_last_lba = -1;
`ifndef NO_CD
  integer e_fetches = 0;
  reg sd_rd_d = 1'b0;
  reg sh_hs_ack = 1'b0, sh_hs_ack_d = 1'b0;
  reg sh_audio_active = 1'b0;
  reg sh_me_mounted_d = 1'b0;
  wire sh_audio_done = sh_audio_active && sh_hs_ack_d && !sh_hs_ack;
  wire sh_mount_edge = me_mounted[4] && !sh_me_mounted_d;
  bit c26_pause_hit = 0, c26_mount_hit = 0;
  always @(posedge clk) begin
    sd_rd_d         <= sd_rd;
    sh_hs_ack       <= sd_ack;
    sh_hs_ack_d     <= sh_hs_ack;
    sh_me_mounted_d <= me_mounted[4];
    if (sd_rd && !sd_rd_d) begin
      e_fetches <= e_fetches + 1;
      if (!cd_xfer && sd_lba != 32'd0) sh_audio_active <= 1'b1;
    end else if (sh_audio_done) begin
      sh_audio_active <= 1'b0;
    end
    if (sh_audio_done && sh_exec_go && sh_cdb0 == 8'h4B) c26_pause_hit = 1;
    if (sh_audio_done && sh_mount_edge) c26_mount_hit = 1;
  end
`endif
  always @(negedge clk) begin : host
    reg [31:0] lba; integer words;
    if (sd_rd && !sd_ack) begin
      lba = sd_lba; words = (sd_blk_cnt + 1) * 256;
      host_reqs = host_reqs + 1;
      if (lba != 0) begin host_sec_reqs = host_sec_reqs + 1; host_last_lba = lba; end
      repeat (host_delay) @(negedge clk);
      if (host_foreign) begin
        for (int w = 0; w < 512; w++) begin
          sd_buff_addr = 13'(w); sd_buff_dout = 16'hD15C ^ 16'(w);
          sd_buff_wr = 1; @(negedge clk); sd_buff_wr = 0; @(negedge clk);
        end
        host_foreign = 0;
      end
      sd_ack = 1;
      repeat (3) @(negedge clk);
      for (int w = 0; w < words; w++) begin
        longint o; o = longint'(lba) * 512 + w * 2;
        sd_buff_addr = 13'(w);
        sd_buff_dout = {(o + 1 < img.size()) ? img[o + 1] : 8'h00, (o < img.size()) ? img[o] : 8'h00};
        sd_buff_wr = 1; @(negedge clk); sd_buff_wr = 0; @(negedge clk);
      end
      repeat (2) @(negedge clk);
`ifndef NO_CD
      if (host_hold && lba != 0) begin : held
        integer n;
        n = 0;
        #1;
        while (host_hold && !(hold_op != 8'h00 && io_wr && ide_bank1_sel && io_addr == 16'h0641 &&
                              sh_in_pkt && sh_pkt_w == 3'd5 && sh_cdb0 == hold_op) && n < 20000000) begin
          @(negedge clk); #1; n++;
        end
        if (n >= 20000000) $fatal(1, "TB_PC9821_ATAPI: FAIL - C26: the held fetch's event never came");
        host_hold = 0;
      end
`endif
      sd_ack = 0;
    end
  end

  task automatic mount(input bit pcd);
    begin
      if (pcd) make_pcd; else make_iso;
      img_size = img.size();
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      repeat (20000) @(negedge clk);
    end
  endtask
  task automatic mount_iso_size(input integer n);
    begin
      img = new[32 * 2048];
      pcd_mode = 0;
      img_size = 64'(n) * 64'd2048;
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      repeat (20000) @(negedge clk);
    end
  endtask
  task automatic mount_iso_sectors(input integer n);
    begin
      img = new[n * 2048];
      pcd_mode = 0;
      img_size = img.size();
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      repeat (20000) @(negedge clk);
    end
  endtask

  // ==== the CD-DA port ====
  integer cdda_n = 0;
  // C18: the two banks' INTRQs are ORed onto IRQ9 as MAME's INPUT_MERGER_ANY_HIGH "ideirq" does.
  wire    irq9_line = ata_irq | cd_irq;
  reg     irq9_q = 1'b0;
  integer irq9_rises = 0;
  always @(posedge clk) begin
    irq9_q <= irq9_line;
    if (irq9_line && !irq9_q) irq9_rises <= irq9_rises + 1;
  end
  reg  [31:0] c17_log [0:4095];
  integer     c17_n = 0;
  reg         c17_on = 0;
  always @(posedge clk) if (c17_on && cdda_wr) begin
    if (c17_n < 4096) c17_log[c17_n] <= cdda_data;
    c17_n <= c17_n + 1;
  end
  bit        c27_arm = 0, c27_got = 0;
  reg [31:0] c27_w = 0;
  always @(posedge clk) if (c27_arm && !c27_got && cdda_wr) begin c27_w = cdda_data; c27_got = 1; end
  reg [31:0] cdda_log [0:16383];
  always @(posedge clk) if (cdda_wr) begin
    if (cdda_n < 16384) cdda_log[cdda_n] <= cdda_data;
    cdda_n <= cdda_n + 1;
  end

  bit     sh_bank = 0;
  bit     sh_nien [0:1] = '{0, 0};
  integer cd_irq_rises = 0;
  reg     cd_irq_q = 1'b0;
  always @(posedge clk) begin
    if (!rst_n) begin sh_nien[0] = 0; sh_nien[1] = 0; end
    cd_irq_q <= cd_irq;
    if (cd_irq && !cd_irq_q) cd_irq_rises <= cd_irq_rises + 1;
  end

  // ==== port access (one strobe cycle, the iobus's shape) ====
  task automatic wr(input [15:0] a, input [7:0] d);
    begin
      @(negedge clk); io_addr = a; io_din = d; io_wr = 1;
      if (a == 16'h0432) sh_bank = d[0];
      if (a == 16'h074C) sh_nien[sh_bank] = d[1];
      @(negedge clk); io_wr = 0;
    end
  endtask
  task automatic rd(input [15:0] a, output [7:0] d);
    begin
      @(negedge clk); io_addr = a; io_rd = 1; #1 d = dout;
      @(negedge clk); io_rd = 0;
    end
  endtask
  task automatic rdw(output [15:0] w);
    reg [7:0] lo, hi;
    begin rd(16'h0640, lo); rd(16'h0641, hi); w = {hi, lo}; end
  endtask
  task automatic expect8(input [15:0] a, input [7:0] want, input string what);
    reg [7:0] got;
    begin
      rd(a, got);
      if (got !== want) begin
        errors = errors + 1;
        $display("FAIL: %s: port %04x read %02x, want %02x", what, a, got, want);
      end
    end
  endtask
  task automatic wait_notbusy(input string what);
    reg [7:0] s; integer n;
    begin
      n = 0;
      do begin rd(16'h074C, s); n = n + 1; end while (s[7] && n < 20000);
      if (s[7]) $fatal(1, "TB_PC9821_ATAPI: FAIL - %s: BSY never cleared", what);
    end
  endtask
  task automatic sel_cd;
    begin wr(16'h0432, 8'h01); wr(16'h064C, 8'hA0); end
  endtask
  reg [7:0] isr_err;
  task automatic wait_irq(output [7:0] st, input string what);
    integer n;
    begin
      n = 0;
      while (!cd_irq && n < 200000) begin @(negedge clk); n++; end
      if (!cd_irq) $fatal(1, "TB_PC9821_ATAPI: FAIL - %s: no interrupt", what);
      rd(16'h0642, isr_err);
      rd(16'h064E, st);
    end
  endtask

  // ==== a packet command, polled; the reply lands in rbuf[0..rlen-1] ====
  byte rbuf [0:8191];
  integer rlen;
  reg [7:0] pk_status;
  bit     pk_ack = 0;
  integer pk_phases;
  integer pk_cnt [0:63];
  bit     pk_irq [0:63];
  bit     pk_done_irq;
  task automatic packet(input byte c0, c1, c2, c3, c4, c5, c6, c7, c8, c9, input string what);
    reg [7:0] s, ir, bl, bh; reg [15:0] w; integer cnt, phases;
    begin
      byte cdb [0:11];
      cdb = '{c0, c1, c2, c3, c4, c5, c6, c7, c8, c9, 8'h00, 8'h00};
      rlen = 0;
      wr(16'h064E, 8'hA0);
      rd(16'h074C, s);
      if (s !== 8'h58) begin errors++; $display("FAIL: %s: packet phase status %02x, want 58", what, s); end
      rd(16'h0644, ir);
      if (ir !== 8'h01) begin errors++; $display("FAIL: %s: packet phase 0x644 %02x, want 01 (CoD)", what, ir); end
      for (int k = 0; k < 6; k++) begin
        wr(16'h0640, cdb[2 * k]); wr(16'h0641, cdb[2 * k + 1]);
      end
      phases = 0;
      forever begin
        wait_notbusy(what);
        rd(16'h074C, s);
        if (!s[3]) break;
        rd(16'h0644, ir); rd(16'h0648, bl); rd(16'h064A, bh);
        if (ir !== 8'h02) begin errors++; $display("FAIL: %s: data phase 0x644 %02x, want 02", what, ir); end
        cnt = {bh, bl};
        if (phases < 64) begin pk_cnt[phases] = cnt; pk_irq[phases] = cd_irq; end
        if (pk_ack) rd(16'h064E, s);
        for (int k = 0; k < (cnt + 1) / 2; k++) begin
          rdw(w);
          if (rlen < 8190) begin rbuf[rlen] = w[7:0]; rbuf[rlen + 1] = w[15:8]; end
          rlen = rlen + 2;
        end
        rlen = rlen - (cnt & 1);
        phases++;
        if (phases > 64) $fatal(1, "TB_PC9821_ATAPI: FAIL - %s: runaway data phases", what);
      end
      pk_phases = phases;
      pk_done_irq = cd_irq;
      rd(16'h064E, pk_status);
    end
  endtask
  task automatic expect_done(input string what);
    reg [7:0] ir;
    begin
      if (pk_status !== 8'h50) begin errors++; $display("FAIL: %s: completion status %02x, want 50", what, pk_status); end
      rd(16'h0644, ir);
      if (ir !== 8'h03) begin errors++; $display("FAIL: %s: completion 0x644 %02x, want 03", what, ir); end
    end
  endtask
  task automatic expect_check(input [3:0] key, input [7:0] code, input string what);
    begin
      if (pk_status !== 8'h51) begin errors++; $display("FAIL: %s: status %02x, want 51 (CHK)", what, pk_status); end
      packet(8'h03, 0, 0, 0, 8'd18, 0, 0, 0, 0, 0, {what, " / REQUEST SENSE"});
      if (rlen != 18 || rbuf[0] !== 8'h70 || rbuf[2][3:0] !== key || rbuf[12] !== code) begin
        errors++;
        $display("FAIL: %s: sense len %0d key %x asc %02x, want 18/%x/%02x", what, rlen,
                 rbuf[2], rbuf[12], key, code);
      end
      // NP2kai atapicmd.c case 0x03: `ZeroMemory(drv->buf, 18)`, `buf[7] = 11`; every other byte zero.
      else for (int k = 1; k < 18; k++)
        if (k != 2 && k != 12 && rbuf[k] !== ((k == 7) ? 8'h0B : 8'h00)) begin
          errors++;
          $display("FAIL: %s: sense byte %0d = %02x, want %02x", what, k, rbuf[k],
                   (k == 7) ? 8'h0B : 8'h00);
          break;
        end
    end
  endtask
  task automatic expect_bytes(input byte want [$], input string what);
    begin
      if (rlen != want.size()) begin errors++; $display("FAIL: %s: %0d bytes, want %0d", what, rlen, want.size()); end
      else foreach (want[k]) if (rbuf[k] !== want[k]) begin
        errors++; $display("FAIL: %s: byte %0d = %02x, want %02x", what, k, rbuf[k], want[k]);
        break;
      end
    end
  endtask

  // READ SUB-CHANNEL: atapicmd.c readsubch takes pos = dacurpos, adds rand() & 7 at 0x12/0x13, reports pos + 150 absolute.
  function automatic integer bcd2i(input byte b); return (b >> 4) * 10 + (b & 15); endfunction
  task automatic expect_subq_np2(input byte st, input integer base, input integer jit,
                                 input string what, output integer rel);
    integer a, r, pos, trk, tstart;
    begin
      rel = -1;
      // MSF bytes are BCD in NEC mode: atapicmd.c storemsf.
      for (int k = 9; k <= 15; k++) if (k != 12)
        if (rbuf[k][3:0] > 4'd9 || rbuf[k][7:4] > 4'd9)
          fail($sformatf("%s: MSF byte %0d = %02x is not BCD", what, k, rbuf[k]));
      a = bcd2i(rbuf[9]) * 4500 + bcd2i(rbuf[10]) * 75 + bcd2i(rbuf[11]);
      r = bcd2i(rbuf[13]) * 4500 + bcd2i(rbuf[14]) * 75 + bcd2i(rbuf[15]);
      pos = a - 150;
      trk = (pos >= 20) ? 3 : (pos >= 10) ? 2 : 1;
      tstart = (trk - 1) * 10;
      if (rlen != 16 || rbuf[1] !== st || rbuf[3] !== 8'h12 || rbuf[4] !== 8'h01)
        fail($sformatf("%s: header %02x %02x %02x %02x (%0d bytes), want 00 %02x 00 12 / 01",
                       what, rbuf[0], rbuf[1], rbuf[2], rbuf[3], rlen, st));
      else if (pos < base || pos > base + jit)
        fail($sformatf("%s: position %0d, want %0d..%0d (dacurpos + rand() & 7)", what, pos, base, base + jit));
      else if (rbuf[6] !== 8'(trk) || rbuf[7] !== 8'h01 || r != pos - tstart ||
               rbuf[5] !== ((trk == 1) ? 8'h14 : 8'h10))
        fail($sformatf("%s: track %02x index %02x ctrl %02x rel %0d, want track %0d index 1 rel %0d",
                       what, rbuf[6], rbuf[7], rbuf[5], r, trk, pos - tstart));
      else rel = r;
    end
  endtask

  task automatic c23_subq(input byte st, input integer want, input string what);
    integer pos, pmin;
    begin
      pmin = 1 << 30;
      for (int q = 0; q < 255 && pmin != want; q++) begin
        packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, {what, " / SUB-CHANNEL"});
        pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
        if (pos < pmin) pmin = pos;
        if (rbuf[1] !== st || pos < want || pos > want + 7) begin
          fail($sformatf("%s: status %02x at LBA %0d, want %02x at %0d..%0d", what, rbuf[1], pos, st, want, want + 7));
          return;
        end
      end
      if (pmin != want) fail($sformatf("%s: lowest of 255 reports %0d, want %0d", what, pmin, want));
    end
  endtask

  // READ(10): NP2kai atapi_dataread presents one 2048-byte sector per data phase and raises an interrupt each, cmddone one more (atapicmd.c).
  task automatic read10(input integer lba, input integer n, input string what);
    integer r0;
    bit     nien;
    begin
      nien = sh_nien[1];
      r0 = cd_irq_rises;
      pk_ack = 1;
      packet(8'h28, 0, 8'(lba >> 24), 8'(lba >> 16), 8'(lba >> 8), 8'(lba), 0, 8'(n >> 8), 8'(n), 0, what);
      pk_ack = 0;
      if (pk_phases != n) begin errors++; $display("FAIL: %s: %0d data phases, want one per sector (%0d)", what, pk_phases, n); end
      for (int k = 0; k < pk_phases && k < 64; k++) begin
        if (pk_cnt[k] != 2048) begin
          errors++; $display("FAIL: %s: data phase %0d byte count %0d, want 2048", what, k, pk_cnt[k]);
        end
        if (pk_irq[k] !== !nien) begin
          errors++; $display("FAIL: %s: data phase %0d INTRQ %0b with nIEN %0b", what, k, pk_irq[k], nien);
        end
      end
      if (pk_done_irq !== !nien) begin errors++; $display("FAIL: %s: completion INTRQ %0b with nIEN %0b", what, pk_done_irq, nien); end
      if (cd_irq_rises - r0 != (nien ? 0 : n + 1)) begin
        errors++; $display("FAIL: %s: %0d interrupts, want %0d (one per sector and the completion, nIEN %0b)",
                           what, cd_irq_rises - r0, nien ? 0 : n + 1, nien);
      end
      expect_done(what);
      if (rlen != n * 2048) begin errors++; $display("FAIL: %s: %0d bytes, want %0d", what, rlen, n * 2048); end
      else for (int s = 0; s < n; s++) for (int i = 0; i < 2048; i++)
        if (rbuf[s * 2048 + i] !== dbyte(lba + s, i)) begin
          errors++; $display("FAIL: %s: sector %0d byte %0d = %02x, want %02x", what, lba + s, i,
                             rbuf[s * 2048 + i], dbyte(lba + s, i));
          return;
        end
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] b;
  reg [15:0] w;
  byte    c30_cdb [0:11];
  integer c30_reqs;
  initial begin
    repeat (8) @(negedge clk);
    rst_n = 1;
    repeat (8) @(negedge clk);

    // ==== C0: the Xe10 IDE ROM's probe of bank 1's master (BANK3@0x0A0A, at power-on) ====
    begin
      reg [7:0] st; reg [15:0] wd; integer tries, cnt;
      wr(16'h0432, 8'h01);
      rd(16'h064E, st);
      if ((st & 8'hFD) !== 8'h00) fail("C0 presence: STATUS at power-on is not 0x00");
      expect8(16'h064A, 8'hEB, "C0 presence: 0x64A");
      expect8(16'h0648, 8'h14, "C0 presence: 0x648");
      expect8(16'h0642, 8'h01, "C0 presence: ERROR must be 0x01 (the ROM's master test)");
      wr(16'h064C, 8'hA0);
      rd(16'h064E, st);
      if ((st & 8'hFC) !== 8'h00 && (st & 8'hFC) !== 8'h50) fail("C0 the ready poll before IDENTIFY failed");
      wr(16'h064E, 8'hEC);
      wait_irq(st, "C0 IDENTIFY DEVICE");
      if (!st[0]) fail("C0 IDENTIFY DEVICE did not end with ERR");
      if (isr_err !== 8'h04) fail("C0 IDENTIFY DEVICE: the ISR's ERROR read is not ABRT");
      tries = 0;
      rd(16'h064E, st);
      while ((st & 8'hFC) !== 8'h00 && (st & 8'hFC) !== 8'h50 && tries < 3) begin
        wr(16'h074C, 8'h06); repeat (20) @(negedge clk); wr(16'h074C, 8'h00);
        cnt = 0;
        do begin rd(16'h064E, st); cnt++; end while (st[7] && cnt < 1000);
        expect8(16'h0642, 8'h01, "C0 the ROM's SRST: ERROR must read 0x01");
        rd(16'h064E, st);
        tries++;
      end
      if ((st & 8'hFC) !== 8'h00 && (st & 8'hFC) !== 8'h50) fail("C0 the ready poll never passed");
      wr(16'h0648, 8'h00); wr(16'h064A, 8'h08); wr(16'h064C, 8'hA0); wr(16'h064E, 8'hA0);
      cnt = 0;
      do begin rd(16'h064E, st); cnt++; end while ((st & 8'h88) !== 8'h08 && cnt < 1000);
      if ((st & 8'h88) !== 8'h08) fail("C0 PACKET: no DRQ for the command packet");
      wr(16'h0640, 8'h12); wr(16'h0641, 8'h00); wr(16'h0640, 8'h00); wr(16'h0641, 8'h00);
      wr(16'h0640, 8'h02); wr(16'h0641, 8'h00); wr(16'h0640, 8'h00); wr(16'h0641, 8'h00);
      wr(16'h0640, 8'h00); wr(16'h0641, 8'h00); wr(16'h0640, 8'h00); wr(16'h0641, 8'h00);
      wait_irq(st, "C0 INQUIRY data phase");
      if (!st[3]) fail("C0 INQUIRY: the first interrupt has no DRQ");
      rdw(wd);
      if (wd[5:0] !== 6'h05) fail("C0 INQUIRY byte 0 & 0x3F is not 5 (the ROM records no CD-ROM)");
      wait_irq(st, "C0 INQUIRY completion");
      if ((((st & 8'hF1) ^ 8'h50) & 8'hEF) !== 8'h00) fail("C0 INQUIRY completion status is not the ROM's success");
    end
    if (errors != 0) $fatal(1, "TB_PC9821_ATAPI: FAIL - the IDE ROM's probe of the CD fails (%0d errors)", errors);
    wr(16'h074C, 8'h04); wr(16'h074C, 8'h00);

    // ==== C1: the signature on bank 1's master; DEV 1 is an absent slave; the disk on bank 0 ====
    wr(16'h064E, 8'h08); rd(16'h064E, b);
    sel_cd;
    // SRST negates a pending INTRQ (MAME atahle.cpp:863-868 `set_irq(CLEAR_LINE)`).
    wr(16'h064E, 8'h08);
    repeat (200) @(negedge clk);
    if (!cd_irq) begin errors++; $display("FAIL: C1 DEVICE RESET left no interrupt for the SRST check"); end
    wr(16'h074C, 8'h04); repeat (4) @(negedge clk);
    if (cd_irq) begin errors++; $display("FAIL: C1 SRST left the CD's interrupt pending"); end
    wr(16'h074C, 8'h00); wr(16'h064E, 8'h08);
    repeat (200) @(negedge clk);
    expect8(16'h064E, 8'h00, "C1 STATUS after DEVICE RESET");
    expect8(16'h0644, 8'h01, "C1 sector count");
    expect8(16'h0646, 8'h01, "C1 sector number");
    expect8(16'h0648, 8'h14, "C1 signature low");
    expect8(16'h064A, 8'hEB, "C1 signature high");
    if (errors != 0) $fatal(1, "TB_PC9821_ATAPI: FAIL - no ATAPI signature on bank 1's master (%0d errors)", errors);
    // docs/probes/XAUTO2-XE10-IDE640.TXT:7 `IDE bank=01 dh=B0 r640=0E r641=FF FF r64E=0E r64C=0E`, then :6 `IDE bank=01 dh=A0 r640=A0 r641=FF FF r64E=50 r64C=A0`.
    wr(16'h064C, 8'hB0);
    expect8(16'h0640, 8'h0E, "C1 bank 1 device 1 is absent: 0x0640 0x0E");
    expect8(16'h0641, 8'hFF, "C1 bank 1 device 1 is absent: 0x0641 0xFF");
    expect8(16'h0641, 8'hFF, "C1 bank 1 device 1 is absent: 0x0641 0xFF again");
    expect8(16'h064E, 8'h0E, "C1 bank 1 device 1 is absent: STATUS 0x0E");
    expect8(16'h064C, 8'h0E, "C1 bank 1 device 1 is absent: drive/head 0x0E");
    // docs/probes/KIT13-XE10-IDE6402.TXT:22 `IDETF bank=01 dh=B0 tf=0E 0E 0E 0E 0E 0E 0E a74C=0F a74E=0F`.
    expect8(16'h0642, 8'h0E, "C1 bank 1 device 1 is absent: 0x0642 0x0E");
    expect8(16'h0644, 8'h0E, "C1 bank 1 device 1 is absent: 0x0644 0x0E");
    expect8(16'h0646, 8'h0E, "C1 bank 1 device 1 is absent: 0x0646 0x0E");
    expect8(16'h0648, 8'h0E, "C1 bank 1 device 1 is absent: 0x0648 0x0E");
    expect8(16'h064A, 8'h0E, "C1 bank 1 device 1 is absent: 0x064A 0x0E");
    expect8(16'h074C, 8'h0F, "C1 bank 1 device 1 is absent: ALTERNATE STATUS 0x0F");
    expect8(16'h074E, 8'h0F, "C1 bank 1 device 1 is absent: 0x074E 0x0F");
    wr(16'h064E, 8'hA1);
    wr(16'h064C, 8'hA0);
    expect8(16'h074C, 8'h00, "C1 a command for the absent slave is not executed");
    expect8(16'h064C, 8'hA0, "C1 device 0 selected again: drive/head 0xA0");
    // docs/probes/KIT13-XE10-IDE6402.TXT:23 `IDETF bank=01 dh=A0 tf=00 03 5A 02 00 A0 50 a74C=50 a74E=02`, after
    // 0x0644 <- 3C (tools/hwprobe/ide640/ide640.s:209 `mov     al, 0x3C`): 0x0644 keeps its read value and 0x074E reads 02.
    begin : c1_ir
      reg [7:0] ir0;
      rd(16'h0644, ir0);
      wr(16'h0644, 8'h3C);
      expect8(16'h0644, ir0, "C1 bank 1 device 0: a 0x0644 write leaves the interrupt reason");
    end
    expect8(16'h074E, 8'h02, "C1 bank 1 device 0: 0x074E 0x02");
    expect8(16'h0641, 8'hFF, "C1 bank 1 device 0, BSY and DRQ clear: 0x0641 0xFF");
    expect8(16'h0641, 8'hFF, "C1 bank 1 device 0, BSY and DRQ clear: 0x0641 0xFF again");
    wr(16'h0432, 8'h00); wr(16'h064C, 8'hA0);
    expect8(16'h064E, 8'h50, "C1 bank 0's master is the hard disk");
    expect8(16'h0648, 8'h00, "C1 the disk's cylinder low");
    wr(16'h0432, 8'h01); wr(16'h064C, 8'hA0);
    // 0x0433 reads 00 at every bank with nothing pending: docs/probes/KIT1-XE10-IDE1.TXT:4-14 `433=00`.
    begin : c1_ack reg [7:0] st; rd(16'h064E, st); end
    expect8(16'h0433, 8'h00, "C1 0x0433 reads 00 at bank 1 with nothing pending");

    // ==== C2: DEVICE RESET and SRST ====
    sel_cd;
    wr(16'h064E, 8'h08);
    if (!cd_irq) fail("C2 DEVICE RESET raised no interrupt");
    // Bank 1's pending interrupt is 0x0433 bit 1: qemu-pc98 hw/ide/pc98-ide.c:203 `irq_levels & 0x03`.
    expect8(16'h0433, 8'h02, "C2 0x0433 bit 1: the CD's interrupt pending");
    wr(16'h0432, 8'h00);
    expect8(16'h0433, 8'h02, "C2 0x0433 bit 1 with bank 0 selected");
    wr(16'h0432, 8'h01);
    expect8(16'h0642, 8'h01, "C2 ERROR after DEVICE RESET");
    expect8(16'h064E, 8'h00, "C2 STATUS after DEVICE RESET");
    if (cd_irq) fail("C2 the STATUS read did not lower the interrupt");
    expect8(16'h0433, 8'h00, "C2 0x0433 clears with the CD's status read");
    expect8(16'h0648, 8'h14, "C2 signature low after DEVICE RESET");
    expect8(16'h064A, 8'hEB, "C2 signature high after DEVICE RESET");
    wr(16'h074C, 8'h04); wr(16'h074C, 8'h00);
    expect8(16'h074C, 8'h51, "C2 STATUS after SRST (ideio_o74c: DRDY|DSC|ERR)");
    expect8(16'h0642, 8'h01, "C2 ERROR after SRST");
    expect8(16'h0648, 8'h14, "C2 signature low after SRST");
    expect8(16'h064A, 8'hEB, "C2 signature high after SRST");

    // ==== C2b: EXECUTE DEVICE DIAGNOSTIC; drive/head after a reset (Xe10 kit 15 IDEDG2) ====
    // docs/probes/KIT15-XE10-IDEDG2.TXT:45 `sig=EB14 dh=00 st=00` (SRST), :36 `ph=R pre=01.01.01.14.EB.00.00`
    // (DEVICE RESET, no 0x064C write between): drive/head reads 00. :36 `p1=02 err=01 sc=01 sn=01 sig=EB14 dh=00 st=00`
    // with nIEN 0 (mode M) and :40 `p1=00` with nIEN 1 (mode S): the diagnostic interrupts with nIEN clear.
    sel_cd;
    wr(16'h074C, 8'h04); wr(16'h074C, 8'h00);
    expect8(16'h064C, 8'h00, "C2b drive/head after SRST");
    sel_cd;
    wr(16'h064E, 8'h08);
    repeat (200) @(negedge clk);
    expect8(16'h064C, 8'h00, "C2b drive/head after DEVICE RESET");
    expect8(16'h064E, 8'h00, "C2b STATUS after DEVICE RESET");
    sel_cd;
    wr(16'h064E, 8'h90);
    repeat (200) @(negedge clk);
    if (!cd_irq) fail("C2b EXECUTE DEVICE DIAGNOSTIC with nIEN clear raised no interrupt (IDEDG2 DG_1A0MR p1=02)");
    expect8(16'h0642, 8'h01, "C2b ERROR after the diagnostic");
    expect8(16'h0644, 8'h01, "C2b sector count after the diagnostic");
    expect8(16'h0646, 8'h01, "C2b sector number after the diagnostic");
    expect8(16'h0648, 8'h14, "C2b signature low after the diagnostic");
    expect8(16'h064A, 8'hEB, "C2b signature high after the diagnostic");
    expect8(16'h064C, 8'h00, "C2b drive/head after the diagnostic");
    expect8(16'h064E, 8'h00, "C2b STATUS after the diagnostic");
    if (cd_irq) fail("C2b the STATUS read did not lower the diagnostic's interrupt");
    sel_cd;
    wr(16'h074C, 8'h02);
    wr(16'h064E, 8'h90);
    repeat (200) @(negedge clk);
    wr(16'h074C, 8'h00);
    if (cd_irq) fail("C2b EXECUTE DEVICE DIAGNOSTIC with nIEN set left an interrupt (IDEDG2 DG_1A0SR p1=00)");
    expect8(16'h064E, 8'h00, "C2b STATUS after the diagnostic under nIEN");
    sel_cd;

    // ==== C3: IDENTIFY DEVICE aborts; IDENTIFY PACKET DEVICE ====
    wr(16'h0648, 8'h00); wr(16'h064A, 8'h00);
    wr(16'h064E, 8'hEC);
    expect8(16'h064E, 8'h41, "C3 IDENTIFY DEVICE aborts (DRDY|ERR)");
    expect8(16'h0642, 8'h04, "C3 ABRT");
    expect8(16'h0648, 8'h14, "C3 the abort leaves the signature (drvreset)");
    expect8(16'h064A, 8'hEB, "C3 the abort leaves the signature (drvreset)");
    wr(16'h064E, 8'hA1);
    wait_notbusy("C3 IDENTIFY PACKET");
    expect8(16'h074C, 8'h58, "C3 IDENTIFY PACKET data phase");
    begin
      reg [15:0] id [0:255];
      for (int k = 0; k < 256; k++) rdw(id[k]);
      if (id[0] !== 16'h8580) fail("C3 word 0 is not 0x8580");
      if ({id[27], id[28], id[29], id[30], id[31], id[32], id[33], id[34], id[35], id[36]} !==
          {"NE", "C ", "CD", "-R", "OM", " D", "RI", "VE", ":9", "8 "})
        fail("C3 model is not \"NEC CD-ROM DRIVE:98\"");
      if (id[82] !== 16'h0214 || id[49] !== 16'h0200) fail("C3 words 49/82");
    end
    expect8(16'h064E, 8'h50, "C3 after the page: DRDY|DSC, no DRQ");

    // ==== C4: INQUIRY, the packet protocol ====
    packet(8'h12, 0, 0, 0, 8'd36, 0, 0, 0, 0, 0, "C4 INQUIRY");
    expect_done("C4 INQUIRY");
    expect_bytes('{8'h05, 8'h80, 8'h00, 8'h21, 8'h1F, 8'h00, 8'h00, 8'h00,
                   "N", "E", "C", " ", " ", " ", " ", " ",
                   "C", "D", "-", "R", "O", "M", " ", "D", "R", "I", "V", "E", ":", "9", "8", " ",
                   "1", ".", "0", " "}, "C4 INQUIRY bytes");
    packet(8'h12, 0, 0, 0, 8'd8, 0, 0, 0, 0, 0, "C4 INQUIRY alloc 8");
    if (rlen != 8) fail("C4 INQUIRY's allocation length did not cap the reply");

    // ==== C5: no medium ====
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C5 TUR, no medium");
    expect_check(4'h2, 8'h3A, "C5 TUR, no medium");

    // ==== C6: an ISO ====
    mount(0);
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C6 first TUR after the mount");
    expect_check(4'h2, 8'h3A, "C6 first TUR after the mount (not NEC mode: 0x3A)");
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C6 second TUR");
    expect_done("C6 second TUR");
    packet(8'h25, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C6 READ CAPACITY");
    expect_bytes('{8'h00, 8'h00, 8'h00, 8'(ISO_SECS), 8'h00, 8'h00, 8'h08, 8'h00}, "C6 READ CAPACITY");
    read10(3, 2, "C6 READ(10) ISO 3+2");
    read10(ISO_SECS - 1, 1, "C6 READ(10) ISO last sector");
    packet(8'h28, 0, 0, 0, 0, 8'(ISO_SECS - 1), 0, 0, 2, 0, "C6 READ(10) across the end");
    if (rlen != 2048) fail("C6 READ across the end did not deliver its in-range sector first");
    expect_check(4'h5, 8'h21, "C6 READ(10) across the end");
    packet(8'h43, 0, 0, 0, 0, 0, 0, 0, 8'd100, 0, "C6 READ TOC LBA");
    expect_done("C6 READ TOC LBA");
    expect_bytes('{8'h00, 8'h12, 8'h01, 8'h01,
                   8'h00, 8'h14, 8'h01, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00,
                   8'h00, 8'h14, 8'hAA, 8'h00, 8'h00, 8'h00, 8'h00, 8'(ISO_SECS)}, "C6 READ TOC LBA");
    packet(8'h43, 8'h02, 0, 0, 0, 0, 0, 0, 8'd100, 0, "C6 READ TOC MSF");
    expect_bytes('{8'h00, 8'h12, 8'h01, 8'h01,
                   8'h00, 8'h14, 8'h01, 8'h00, 8'h00, 8'h00, 8'h02, 8'h00,
                   8'h00, 8'h14, 8'hAA, 8'h00, 8'h00, 8'h00, 8'h02, 8'(ISO_SECS)}, "C6 READ TOC MSF");

    // ==== C7: a PCD, NEC mode ====
    packet(8'h5A, 0, 8'h0F, 0, 0, 0, 0, 0, 8'd24, 0, "C7 MODE SENSE page 0x0F");
    expect_done("C7 MODE SENSE 0x0F");
    expect_bytes('{8'h00, 8'h16, 8'h01, 0, 0, 0, 0, 0,
                   8'h0F, 8'h10, 0, 0, 8'h11, 8'h18, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
                 "C7 MODE SENSE 0x0F (ISO: data only)");
    mount(1);
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C7 first TUR after the mount");
    expect_check(4'h2, 8'h28, "C7 first TUR after the mount (NEC mode: 0x28)");
    packet(8'h5A, 0, 8'h2A, 0, 0, 0, 0, 0, 8'd28, 0, "C7 MODE SENSE page 0x2A");
    expect_bytes('{8'h00, 8'h1A, 8'h03, 0, 0, 0, 0, 0,
                   8'h2A, 8'h12, 8'h00, 8'h00, 8'h71, 8'h65, 8'h29, 8'h07,
                   8'h02, 8'hC2, 8'h00, 8'hFF, 8'h00, 8'h80, 8'h02, 8'hC2, 0, 0, 0, 0},
                 "C7 MODE SENSE 0x2A (data + audio)");
    packet(8'h25, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C7 READ CAPACITY");
    expect_bytes('{0, 0, 0, 8'(PCD_SECS), 0, 0, 8'h08, 0}, "C7 READ CAPACITY");
    read10(2, 3, "C7 READ(10) PCD 2+3");
    packet(8'h43, 0, 0, 0, 0, 0, 0, 0, 8'd100, 0, "C7 READ TOC LBA");
    expect_bytes('{8'h00, 8'h22, 8'h01, 8'h03,
                   0, 8'h14, 8'h01, 0, 0, 0, 0, 0,
                   0, 8'h10, 8'h02, 0, 0, 0, 0, 8'd10,
                   0, 8'h10, 8'h03, 0, 0, 0, 0, 8'd20,
                   0, 8'h10, 8'hAA, 0, 0, 0, 0, 8'(PCD_SECS)}, "C7 READ TOC LBA");
    packet(8'h43, 8'h02, 0, 0, 0, 0, 8'd2, 0, 8'd100, 0, "C7 READ TOC MSF (BCD) from track 2");
    expect_bytes('{8'h00, 8'h1A, 8'h01, 8'h03,
                   0, 8'h10, 8'h02, 0, 0, 8'h00, 8'h02, bcd8(10),
                   0, 8'h10, 8'h03, 0, 0, 8'h00, 8'h02, bcd8(20),
                   0, 8'h10, 8'hAA, 0, 0, 8'h00, 8'h02, bcd8(PCD_SECS)},
                 "C7 READ TOC MSF BCD");
    packet(8'h43, 0, 0, 0, 0, 0, 8'd5, 0, 8'd100, 0, "C7 READ TOC from track 5");
    if (pk_status !== 8'h51) fail("C7 READ TOC past the last track did not answer CHECK");

    // ==== C8: CD-DA ====
    packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C8 SUB-CHANNEL before play");
    // A TUR reporting a medium change stops the player (atapicmd.c TUR: daflag 0x13, position 0); NP2kai's 0..7-frame wander at 0x13.
    begin
      integer rl;
      expect_subq_np2(8'h13, 0, 7, "C8 SUB-CHANNEL before play (stopped at 0)", rl);
    end
    begin
      integer n0, f0, f1;
      f0 = 10 + 150; f1 = 13 + 150;
      n0 = cdda_n;
      packet(8'h47, 0, 0, bcd8(f0 / 4500), bcd8((f0 / 75) % 60), bcd8(f0 % 75),
             bcd8(f1 / 4500), bcd8((f1 / 75) % 60), bcd8(f1 % 75), 0, "C8 PLAY AUDIO MSF");
      expect_done("C8 PLAY AUDIO MSF");
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C8 SUB-CHANNEL playing");
      if (rbuf[1] !== 8'h11 || rbuf[5] !== 8'h10 || rbuf[6] !== 8'h02)
        fail("C8 SUB-CHANNEL while playing: not 0x11 in track 2");
      for (int t = 0; t < 400000 && cdda_n - n0 < 3 * 588; t++) @(negedge clk);
      repeat (20000) @(negedge clk);
      if (cdda_n - n0 != 3 * 588) begin
        errors++; $display("FAIL: C8 %0d stereo samples streamed, want %0d (3 sectors)", cdda_n - n0, 3 * 588);
      end else
        for (int s = 0; s < 3 * 588; s++) begin
          integer l, o;
          l = 10 + s / 588; o = (s % 588) * 4;
          if (cdda_log[n0 + s] !== {abyte(l, o + 3), abyte(l, o + 2), abyte(l, o + 1), abyte(l, o)}) begin
            errors++; $display("FAIL: C8 sample %0d = %08x, want {R,L} of sector %0d", s, cdda_log[n0 + s], l);
            break;
          end
        end
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C8 SUB-CHANNEL completed");
      if (rbuf[1] !== 8'h13) fail("C8 SUB-CHANNEL after the play: not 0x13 (completed)");
      begin
        integer rl;
        expect_subq_np2(8'h13, 13, 7, "C8 SUB-CHANNEL position", rl);
      end
      cdda_req = 0;
      packet(8'h47, 0, 0, bcd8(f0 / 4500), bcd8((f0 / 75) % 60), bcd8(f0 % 75),
             bcd8(f1 / 4500), bcd8((f1 / 75) % 60), bcd8(f1 % 75), 0, "C8 PLAY again");
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C8 PAUSE");
      expect_done("C8 PAUSE");
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C8 SUB-CHANNEL paused");
      if (rbuf[1] !== 8'h12) fail("C8 SUB-CHANNEL after PAUSE: not 0x12");
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 8'h01, 0, "C8 RESUME");
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C8 SUB-CHANNEL resumed");
      if (rbuf[1] !== 8'h11) fail("C8 SUB-CHANNEL after RESUME: not 0x11");
      cdda_req = 1;
      // a READ while playing does not stop the player (atapicmd.c atapi_cmd_read)
      read10(1, 1, "C8 READ(10) while playing");
      for (int t = 0; t < 400000; t++) begin
        @(negedge clk);
        if (t % 4096 == 0) begin
          packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C8 poll");
          if (rbuf[1] == 8'h13) break;
        end
      end
      if (rbuf[1] !== 8'h13) fail("C8 the second play never completed");
    end

    // ==== C9: PATACD.SYS's unit probe (storage-expand report appendix A) ====
    begin
      integer found, cds;
      found = -1;
      cds = 0;
      wr(16'h074C, 8'h02);
      for (int u = 0; u < 4; u++) begin
        reg [7:0] s, r; reg [15:0] w0; integer ok;
        wr(16'h0432, 8'(u >> 1));
        wr(16'h064C, (u & 1) ? 8'hB0 : 8'hA0);
        rd(16'h064C, r);
        // An absent slave's drive/head reads 0x0E at either bank: docs/probes/XAUTO2-XE10-IDE640.TXT:4 (bank 00) and :7 (bank 01).
        if ((u & 1) && r !== 8'h0E)
          fail($sformatf("C9 the absent slave at bank %0d reads drive/head %02x, want the Xe10's 0E", u >> 1, r));
        if (r[4] != u[0]) continue;
        wr(16'h064E, 8'hA1);
        rd(16'h074C, s);
        for (int k = 0; k < 2000 && s[7]; k++) rd(16'h074C, s);
        if (s[0]) begin
          wr(16'h064E, 8'hEC);
          rd(16'h074C, s);
          for (int k = 0; k < 2000 && s[7]; k++) rd(16'h074C, s);
        end
        if (s[0]) continue;
        rd(16'h064E, s);
        if (s[0]) continue;
        rdw(w0);
        for (int k = 1; k < 256; k++) rdw(w);
        if (w0[15:14] != 2'b10) continue;
        packet(8'h12, 0, 0, 0, 8'd36, 0, 0, 0, 0, 0, "C9 INQUIRY");
        ok = (rbuf[0][4:0] == 5);
        wr(16'h064E, 8'h00);
        rd(16'h074C, s);
        for (int k = 0; k < 2000 && s[7]; k++) rd(16'h074C, s);
        if (s[7]) $fatal(1, "TB_PC9821_ATAPI: FAIL - C9 NOP left the drive BSY");
        if (ok) begin
          if (found < 0) found = u;
          cds++;
        end
      end
      if (found != 2) begin errors++; $display("FAIL: C9 PATACD's probe found unit %0d, want 2 (bank 1 master)", found); end
      if (cds != 1) begin errors++; $display("FAIL: C9 PATACD's probe found %0d CD units, want 1 (only bank 1's master)", cds); end
      if (cd_irq) fail("C9 an interrupt was raised under nIEN");
    end

    // ==== C10: NEC's own drivers' probes (storage-expand report appendix A) ====
    wr(16'h074C, 8'h00);
    wr(16'h0432, 8'h07);
    // Bit 1 without bit 5 does not read back: docs/probes/KIT1-XE10-IDE1.TXT:10 `w=03 r432=01`; bit 2 is NP2kai's 0x71 mask (`ideio.bank[(port >> 1) & 1] = dat & 0x71;`).
    expect8(16'h0432, 8'h01, "C10 NECCDD: the bank register reads back 01");
    // NECCDD selects bank 1 with 01 before any task-file access: docs/probes/KIT2-XE10-IDE2.TXT:8.
    expect8(16'h064E, 8'h01, "C10 0x064E with 07 latched reads the 0x0432 read-back 01");
    wr(16'h0432, 8'h01);
    wr(16'h064C, 8'hE0);
    packet(8'h12, 0, 0, 0, 8'd36, 0, 0, 0, 0, 0, "C10 NECCDD INQUIRY");
    if (rlen < 28 || {rbuf[8], rbuf[9], rbuf[10], rbuf[11], rbuf[12], rbuf[13], rbuf[14], rbuf[15],
                      rbuf[16], rbuf[17], rbuf[18], rbuf[19], rbuf[20], rbuf[21], rbuf[22], rbuf[23],
                      rbuf[24], rbuf[25], rbuf[26], rbuf[27]} !== "NEC     CD-ROM DRIVE")
      fail("C10 NECCDD: INQUIRY does not start NEC     CD-ROM DRIVE at bank 1's master");
    wr(16'h0432, 8'h01); wr(16'h064C, 8'hA0);
    wr(16'h064E, 8'h08); rd(16'h064E, b);
    expect8(16'h074C, 8'h00, "C10 NECCD: ALTERNATE STATUS 0 at DEV 0 after a reset");
    expect8(16'h064A, 8'hEB, "C10 NECCD: 0x64A");
    expect8(16'h0648, 8'h14, "C10 NECCD: 0x648");

    // ==== C11: the command log (LOG_EN, tools/debug/decode_cdlog.py's format) ====
    begin
      int i, k, got_cmd, got_cdb, got_done;
      wr(16'h0432, 8'h01); wr(16'h064C, 8'hA0);
      repeat (2000) @(negedge clk);
      if (logq.size() < 5 || logq[0] != 8'hA5 || logq[1] != 8'h0A || logq[4] != 8'h5A)
        fail("C11 the log does not start with the ALIVE record");
      logq.delete();
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C11 TUR");
      repeat (2000) @(negedge clk);
      got_cmd = 0; got_cdb = 0; got_done = 0; i = 0;
      while (i + 4 <= logq.size()) begin
        if (logq[i] != 8'hA5) begin i++; continue; end
        k = logq[i+1];
        if (k == 1 && i + 8 <= logq.size() && logq[i+4] == 8'hA0 && logq[i+6] == 8'h00 && got_cmd == 0) got_cmd = 1;
        if (k == 2 && i + 16 <= logq.size() && got_cmd == 1 && got_cdb == 0) begin
          got_cdb = 1;
          for (int j = 4; j < 16; j++) if (logq[i+j] != 8'h00) got_cdb = 0;
        end
        if (k == 4 && i + 18 <= logq.size() && got_cdb == 1 && logq[i+16] == 8'h00 && logq[i+17] == 8'h00 &&
            logq[i+4] == 8'h50 && logq[i+5] == 8'h00 && logq[i+6] == 8'h03 &&
            logq[i+9] == 8'h00 && logq[i+10] == 8'h00 && logq[i+11] == 8'h00) got_done = 1;
        i += (k == 1) ? 8 : (k == 2) ? 16 : (k == 3 || k == 11) ? 12 : (k == 4) ? 18 : (k == 5 || k == 6) ? 9 : 5;
      end
      if (!(got_cmd && got_cdb && got_done))
        fail($sformatf("C11 the log lacks CMD/CDB/DONE for a TUR (%0d/%0d/%0d, %0d bytes)",
                       got_cmd, got_cdb, got_done, logq.size()));
      begin
        logic [15:0] es, ex, gs, gx, gn; int found;
        logq.delete();
        packet(8'h12, 0, 0, 0, 8'd36, 0, 0, 0, 0, 0, "C11 INQUIRY");
        repeat (2000) @(negedge clk);
        es = 0; ex = 0;
        for (int w = 0; w < 18; w++) begin es += {rbuf[2*w+1], rbuf[2*w]}; ex ^= {rbuf[2*w+1], rbuf[2*w]}; end
        found = 0; i = 0;
        while (i + 4 <= logq.size()) begin
          if (logq[i] != 8'hA5) begin i++; continue; end
          k = logq[i+1];
          if (k == 4 && i + 18 <= logq.size()) begin
            gs = {logq[i+12], logq[i+13]}; gx = {logq[i+14], logq[i+15]}; gn = {logq[i+16], logq[i+17]};
            found = 1;
            if (gs !== es || gx !== ex || gn !== 16'd18)
              fail($sformatf("C11 INQUIRY DONE read %0d words sum %04x xor %04x, the guest saw 18 / %04x / %04x", gn, gs, gx, es, ex));
          end
          i += (k == 1) ? 8 : (k == 2) ? 16 : (k == 3 || k == 11) ? 12 : (k == 4) ? 18 : (k == 5 || k == 6) ? 9 : 5;
        end
        if (!found) fail("C11 no DONE record for the INQUIRY");
      end
    end

    // ==== C12: a medium mounted while the core is held in reset (the MiSTer's MGL mounts slot 4
    // with delay="1" while the pack loads, and the drive is in reset until cpu_run) ====
    mount(0);
    rst_n = 0;
    mount(1);
    rst_n = 1;
    repeat (8) @(negedge clk);
    wr(16'h0432, 8'h01); wr(16'h064C, 8'hA0); wr(16'h074C, 8'h02);
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C12 first TUR after the mount");
    packet(8'h43, 0, 0, 0, 0, 0, 0, 0, 8'd100, 0, "C12 READ TOC LBA");
    expect_bytes('{8'h00, 8'h22, 8'h01, 8'h03,
                   0, 8'h14, 8'h01, 0, 0, 0, 0, 0,
                   0, 8'h10, 8'h02, 0, 0, 0, 0, 8'd10,
                   0, 8'h10, 8'h03, 0, 0, 0, 0, 8'd20,
                   0, 8'h10, 8'hAA, 0, 0, 0, 0, 8'(PCD_SECS)}, "C12 READ TOC LBA after a mount in reset");

    // ==== C13: CD-DA through the REAL cdda ring, with the medium mounted in reset and a slow host ====
    begin
      integer f0, f1, t, done_at;
      rst_n = 0;
      mount(1);
      rst_n = 1;
      repeat (8) @(negedge clk);
      use_real_cdda = 1; c13_lba0 = 10; c13_want = 6 * 588;
      host_delay = 100000;
      wr(16'h0432, 8'h01); wr(16'h064C, 8'hA0); wr(16'h074C, 8'h02);
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C13 first TUR after the mount");
      f0 = 10 + 150; f1 = 16 + 150;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C13 PLAY AUDIO MSF");
      expect_done("C13 PLAY AUDIO MSF");
      packet(8'h42, 0, 0, 8'h01, 0, 0, 0, 0, 8'd4, 0, "C13 SUB-CHANNEL header");
      if (rbuf[1] !== 8'h11) fail($sformatf("C13 audio status %02x right after PLAY, want 0x11", rbuf[1]));
      done_at = -1;
      for (t = 0; t < 400; t++) begin
        repeat (100000) @(negedge clk);
        packet(8'h42, 0, 0, 8'h01, 0, 0, 0, 0, 8'd4, 0, "C13 poll");
        if (rbuf[1] == 8'h13) begin done_at = t; break; end
        if (rbuf[1] !== 8'h11) begin fail($sformatf("C13 audio status %02x while playing", rbuf[1])); break; end
      end
      if (done_at < 0) fail("C13 the 80 ms play never completed in 400 ms (status stays 0x11)");
      // NP2kai counts a sector when its mixer consumes it, so 0x13 cannot come before the audio has played out.
      else if (done_at < 80 - 14) fail($sformatf("C13 the play completed after %0d ms, before its 80 ms of audio (less one sector) had played", done_at));
      else $display("C13: 6 sectors played in %0d ms", done_at);
      repeat (6000000) @(negedge clk);
      $display("C13: %0d samples out of the ring, %0d wrong", c13_k, c13_bad);
      if (c13_k < 6 * 588 - 600) fail($sformatf("C13 only %0d CD-DA samples reached cdda's AUDIO_L/R, want about %0d", c13_k, 6 * 588));
      if (c13_bad != 0) fail($sformatf("C13 %0d CD-DA samples at cdda's output differ from the disc", c13_bad));
      host_delay = 6;
      use_real_cdda = 0;
    end

    // ==== C14: a completed play's position wanders (atapicmd.c readsubch, rand() & 7) ====
    // NP2kai readsubch reports `dacurpos + (rand() & 7)` at status 0x12/0x13 (atapicmd.c).
    begin
      integer f0, f1, rl, prev, back, moved, first;
      wr(16'h074C, 8'h02);
      packet(8'h5A, 0, 8'h0F, 0, 0, 0, 0, 0, 8'd24, 0, "C14 MODE SENSE page 0x0F (NEC BCD MSF)");
      f0 = 10 + 150; f1 = 13 + 150;
      packet(8'h47, 0, 0, bcd8(f0 / 4500), bcd8((f0 / 75) % 60), bcd8(f0 % 75),
             bcd8(f1 / 4500), bcd8((f1 / 75) % 60), bcd8(f1 % 75), 0, "C14 PLAY AUDIO MSF");
      expect_done("C14 PLAY AUDIO MSF");
      for (int t = 0; t < 400000; t++) begin
        @(negedge clk);
        if (t % 4096 == 0) begin
          packet(8'h42, 0, 0, 8'h01, 0, 0, 0, 0, 8'd4, 0, "C14 poll");
          if (rbuf[1] == 8'h13) break;
        end
      end
      if (rbuf[1] !== 8'h13) fail("C14 the play never completed");
      prev = -1; back = 0; moved = 0; first = -1;
      for (int k = 0; k < 16; k++) begin
        packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C14 Q channel at 0x13");
        expect_subq_np2(8'h13, 13, 7, $sformatf("C14 Q channel poll %0d", k), rl);
        if (rl < 0) break;
        if (first < 0) first = rl;
        if (rl != first) moved = 1;
        if (prev >= 0 && rl < prev) back++;
        prev = rl;
      end
      if (rl >= 0 && !moved)
        fail($sformatf("C14 16 polls at 0x13 all report relative frame %0d: NP2kai's rand() & 7 never moves it", first));
      else if (rl >= 0 && back == 0)
        fail("C14 the relative position never went backwards in 16 polls at 0x13 (ITP.EXE's exit condition)");
      else if (rl >= 0) $display("C14: 16 polls at 0x13, the position went backwards %0d times", back);
    end
    // ==== C15: the OSD's Eject CD-ROM, and a re-mount ====
    // Eject = ideio_notify(drv, 0) (cbus/ideio.c:2090-2091); TUR then NOT READY / 0x3A every time (cbus/atapicmd.c:217-231); MODE SENSE medium type 0x70 (atapicmd.c:1067-1068);
    // re-mount sets LOADED and CHANGED (ideio.c:2083), first TUR 0x28 in NEC mode (atapicmd.c:234-243).
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C15 TUR before the eject");
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C15 TUR before the eject (2)");
    expect_done("C15 the medium is ready before the eject");
    @(negedge clk); osd_eject_cd = 1; repeat (200) @(negedge clk); osd_eject_cd = 0;
    repeat (100) @(negedge clk);
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C15 TUR after the OSD eject");
    expect_check(4'h2, 8'h3A, "C15 TUR after the OSD eject (no medium)");
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C15 second TUR after the eject");
    expect_check(4'h2, 8'h3A, "C15 second TUR after the eject (still no medium)");
    packet(8'h5A, 0, 8'h2A, 0, 0, 0, 0, 0, 8'd28, 0, "C15 MODE SENSE page 0x2A, ejected");
    if (rlen < 3 || rbuf[2] !== 8'h70)
      fail($sformatf("C15 MODE SENSE medium type %02x after the eject, want 0x70 (no disc)", rbuf[2]));
    mount(0);
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C15 first TUR after the re-mount");
    expect_check(4'h2, 8'h28, "C15 first TUR after the re-mount (NEC mode: 0x28)");
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C15 second TUR after the re-mount");
    expect_done("C15 second TUR after the re-mount");
    read10(3, 1, "C15 READ(10) after the re-mount");

    // ==== C16: another slot's transfer while the CD's request waits for its acknowledge ====
    host_foreign = 1;
    read10(5, 1, "C16 READ(10) behind another slot's transfer");

    // ==== C17: a PLAY issued while the previous play's audio sector is still being fetched ====
    // NP2kai's player is synchronous: atapicmd.c playaudio sets dacurpos/dalength, so a new PLAY supersedes any fetch in flight.
    mount(1);
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C17 TUR after the mount");
    packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C17 second TUR");
    expect_done("C17 the medium is ready");
    cdda_req = 1;
    begin
      integer f0, f1, g0, g1, hit, rl;
      f0 = 10 + 150; f1 = 13 + 150; g0 = 20 + 150; g1 = 21 + 150;
      packet(8'h47, 0, 0, bcd8(f0 / 4500), bcd8((f0 / 75) % 60), bcd8(f0 % 75),
             bcd8(f1 / 4500), bcd8((f1 / 75) % 60), bcd8(f1 % 75), 0, "C17 first PLAY");
      for (int t = 0; t < 200000 && !(sd_rd && !cd_xfer); t++) @(negedge clk);
      if (!(sd_rd && !cd_xfer)) fail("C17 setup: no audio fetch started");
      c17_on = 1;
      packet(8'h47, 0, 0, bcd8(g0 / 4500), bcd8((g0 / 75) % 60), bcd8(g0 % 75),
             bcd8(g1 / 4500), bcd8((g1 / 75) % 60), bcd8(g1 % 75), 0, "C17 PLAY during a fetch");
      expect_done("C17 PLAY during a fetch");
      for (int t = 0; t < 400000; t++) begin
        @(negedge clk);
        if (t % 4096 == 0) begin
          packet(8'h42, 0, 0, 8'h01, 0, 0, 0, 0, 8'd4, 0, "C17 poll");
          if (rbuf[1] == 8'h13) break;
        end
      end
      if (rbuf[1] !== 8'h13) fail("C17 the second play never completed");
      repeat (20000) @(negedge clk);
      c17_on = 0;
      hit = 0;
      for (int b = 0; b + 588 <= c17_n && b + 588 <= 4096 && !hit; b++) begin
        hit = 1;
        for (int s2 = 0; s2 < 588 && hit; s2++)
          if (c17_log[b + s2] !== {abyte(20, s2 * 4 + 3), abyte(20, s2 * 4 + 2),
                                   abyte(20, s2 * 4 + 1), abyte(20, s2 * 4)}) hit = 0;
      end
      if (!hit) fail($sformatf("C17 sector 20 was not streamed (%0d samples after the second PLAY)", c17_n));
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C17 SUB-CHANNEL completed");
      expect_subq_np2(8'h13, 21, 7, "C17 SUB-CHANNEL position after the superseding play", rl);
    end
    // ==== C18: nIEN and the shared IRQ9 line ====
    // nIEN releases INTRQ: ATA-3 s.7.2.9 (Device Control); the banks are ORed onto IRQ9: MAME pc9801.cpp ideirq.
    // NP2kai cbus/ideio.c: setintr does nothing under nIEN; ideio_i64e clears the request only with nIEN clear.
    begin
      integer r0;
      reg [7:0] s;
      wr(16'h0432, 8'h01); wr(16'h064C, 8'hA0); wr(16'h074C, 8'h00);
      wr(16'h064E, 8'h08);
      if (!cd_irq) fail("C18 setup: the CD DEVICE RESET raised no request");
      rd(16'h074C, s);
      wr(16'h074C, 8'h02);
      repeat (2) @(negedge clk);
      if (cd_irq) fail("C18 the CD holds INTRQ with nIEN set (ATA-3: high impedance)");
      wr(16'h0432, 8'h00); wr(16'h064C, 8'hA0); wr(16'h074C, 8'h00);
      r0 = irq9_rises;
      wr(16'h064E, 8'h10);
      repeat (20) @(negedge clk);
      if (irq9_rises - r0 != 1) fail("C18 the disk's interrupt made no IRQ9 edge behind the CD's request");
      rd(16'h064E, s);
      // (c) ideio_i64e resets the request only with nIEN clear.
      wr(16'h064E, 8'h10);
      repeat (20) @(negedge clk);
      if (!ata_irq) fail("C18 setup: RECALIBRATE raised no disk request");
      wr(16'h074C, 8'h02);
      repeat (2) @(negedge clk);
      if (ata_irq) fail("C18 the disk holds INTRQ with nIEN set (ATA-3: high impedance)");
      rd(16'h064E, s);
      wr(16'h074C, 8'h00);
      repeat (2) @(negedge clk);
      if (!ata_irq) fail("C18 a status read under nIEN cleared the disk's request (NP2kai ideio_i64e keeps it)");
      rd(16'h064E, s);
      if (ata_irq) fail("C18 the status read with nIEN clear did not acknowledge");
      // (d) a completion under nIEN neither raises nor clears the request (NP2kai setintr).
      wr(16'h064E, 8'h10);
      repeat (20) @(negedge clk);
      wr(16'h074C, 8'h02);
      wr(16'h064E, 8'h10);
      repeat (20) @(negedge clk);
      wr(16'h074C, 8'h00);
      repeat (2) @(negedge clk);
      if (!ata_irq) fail("C18 a completion under nIEN cleared the pending disk request (NP2kai setintr is a no-op)");
      rd(16'h064E, s);
      wr(16'h074C, 8'h02);
      wr(16'h064E, 8'h10);
      repeat (20) @(negedge clk);
      wr(16'h074C, 8'h00);
      repeat (2) @(negedge clk);
      if (ata_irq) fail("C18 a completion under nIEN raised a request (NP2kai setintr is a no-op)");
    end

    // ==== C19: the MSF converter at its 4500-frame boundary ====
    // The converter's input is N + 150 frames: the lead-in of atapicmd.c storemsf.
    begin
      integer n, mm, ss, ff;
      sel_cd;
      for (int t = 0; t < 6; t++) begin
        case (t)
          0: n = 4349;
          1: n = 4350;
          2: n = 4351;
          3: n = 4424;
          4: n = 4425;
          5: n = 4426;
          default: n = 20;
        endcase
        mount_iso_sectors(n);
        mm = (n + 150) / 4500;
        ss = ((n + 150) / 75) % 60;
        ff = (n + 150) % 75;
        packet(8'h43, 8'h02, 0, 0, 0, 0, 0, 0, 8'd100, 0, "C19 READ TOC MSF");
        expect_done("C19 READ TOC MSF");
        expect_bytes('{8'h00, 8'h12, 8'h01, 8'h01,
                       8'h00, 8'h14, 8'h01, 8'h00, 8'h00, 8'h00, 8'h02, 8'h00,
                       8'h00, 8'h14, 8'hAA, 8'h00, 8'h00, bcd8(mm), bcd8(ss), bcd8(ff)},
                     $sformatf("C19 READ TOC MSF at %0d sectors (%02d:%02d:%02d)", n, mm, ss, ff));
      end
      // storemsf answers BCD over 99 minutes with FF:59:74, binary over 255 with 255:59:74 (atapicmd.c storemsf `if (pos > 99)`).
      for (int t = 0; t < 3; t++) begin
        case (t)
          0: n = 449849;
          1: n = 449850;
          default: n = 1048575;
        endcase
        mount_iso_size(n);
        mm = (n + 150) / 4500;
        ss = ((n + 150) / 75) % 60;
        ff = (n + 150) % 75;
        packet(8'h43, 8'h02, 0, 0, 0, 0, 0, 0, 8'd100, 0, "C19b READ TOC MSF");
        expect_done("C19b READ TOC MSF");
        expect_bytes('{8'h00, 8'h12, 8'h01, 8'h01,
                       8'h00, 8'h14, 8'h01, 8'h00, 8'h00, 8'h00, 8'h02, 8'h00,
                       8'h00, 8'h14, 8'hAA, 8'h00, 8'h00,
                       (mm > 99) ? 8'hFF : bcd8(mm), (mm > 99) ? 8'h59 : bcd8(ss),
                       (mm > 99) ? 8'h74 : bcd8(ff)},
                     $sformatf("C19b READ TOC MSF (BCD) at %0d sectors (%0d:%02d:%02d)", n, mm, ss, ff));
      end
      rst_n = 0;
      repeat (8) @(negedge clk);
      rst_n = 1;
      repeat (8) @(negedge clk);
      sel_cd;
      wr(16'h074C, 8'h02);
      n = 1048575;
      mount_iso_size(n);
      mm = (n + 150) / 4500;
      ss = ((n + 150) / 75) % 60;
      ff = (n + 150) % 75;
      packet(8'h43, 8'h02, 0, 0, 0, 0, 0, 0, 8'd100, 0, "C19b READ TOC MSF binary");
      expect_done("C19b READ TOC MSF binary");
      expect_bytes('{8'h00, 8'h12, 8'h01, 8'h01,
                     8'h00, 8'h14, 8'h01, 8'h00, 8'h00, 8'h00, 8'h02, 8'h00,
                     8'h00, 8'h14, 8'hAA, 8'h00, 8'h00, 8'(mm), 8'(ss), 8'(ff)},
                   $sformatf("C19b READ TOC MSF (binary) at %0d sectors (%0d:%02d:%02d)", n, mm, ss, ff));
    end

    // ==== C20: CD-DA from a slow host: 20 ms from each slot-4 request to its acknowledge ====
    begin
      integer f0, f1, t, done_at;
      pcd_secs = 120;
      rst_n = 0;
      mount(1);
      rst_n = 1;
      repeat (8) @(negedge clk);
      sel_cd;
      wr(16'h074C, 8'h02);
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C20 first TUR after the mount");
      c13_k = 0; c13_bad = 0; c13_gap = 0; c13_lba0 = 30; c13_want = 60 * 588;
      use_real_cdda = 1;
      host_delay = 2000000;
      f0 = 30 + 150; f1 = 90 + 150;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C20 PLAY AUDIO MSF");
      expect_done("C20 PLAY AUDIO MSF");
      done_at = -1;
      for (t = 0; t < 200; t++) begin
        repeat (1000000) @(negedge clk);
        packet(8'h42, 0, 0, 8'h01, 0, 0, 0, 0, 8'd4, 0, "C20 poll");
        if (rbuf[1] == 8'h13) begin done_at = t; break; end
      end
      repeat (6000000) @(negedge clk);
      $display("C20: %0d of %0d samples reached the speakers, %0d wrong, %0d silent gaps, play done after %0d0 ms",
               c13_k, c13_want, c13_bad, c13_gap, done_at);
      if (done_at < 0) fail("C20 the 800 ms play never completed in 2 s");
      if (c13_gap != 0) fail($sformatf("C20 %0d silent samples inside the play: the ring ran dry behind a 20 ms host", c13_gap));
      if (c13_k != c13_want) fail($sformatf("C20 %0d samples reached the speakers, want %0d", c13_k, c13_want));
      if (c13_bad != 0) fail($sformatf("C20 %0d samples differ from the disc", c13_bad));
      host_delay = 6;
      use_real_cdda = 0;
    end

    // ==== C21: READ SUB-CHANNEL reports NP2kai's position, not the read-ahead ====
    // dacurpos is the next sector NP2kai's mixer loads (ideio.c playdevaudio): after k samples lba0 + ceil(k / 588) (np2_pos_lo/hi).
    begin
      integer f0, f1, t, pos, heard, worst, done_at, lo, hi;
      c13_k = 0; c13_bad = 0; c13_gap = 0; c13_lba0 = 30; c13_want = 40 * 588;
      use_real_cdda = 1;
      host_delay = 100000;
      f0 = 30 + 150; f1 = 70 + 150;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C21 PLAY AUDIO MSF");
      expect_done("C21 PLAY AUDIO MSF");
      worst = 0; done_at = -1;
      for (t = 0; t < 100; t++) begin
        repeat (1000000) @(negedge clk);
        packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C21 poll");
        heard = c13_lba0 + (subq_k + 587) / 588;   // NP2kai's dacurpos for these samples
        lo = np2_pos_lo(c13_lba0, subq_k); hi = np2_pos_hi(c13_lba0, subq_k);
        pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
        if (rbuf[1] == 8'h13) begin
          done_at = t;
          if (c13_k < c13_want - 588)
            fail($sformatf("C21 completed (0x13) with only %0d of %0d samples played", c13_k, c13_want));
          break;
        end
        if (pos - heard > worst) worst = pos - heard;
        if (heard - pos > worst) worst = heard - pos;
        if (pos < lo || pos > hi)
          fail($sformatf("C21 sub-channel reports LBA %0d after %0d samples, want NP2kai's %0d (%0d..%0d)",
                         pos, subq_k, heard, lo, hi));
      end
      $display("C21: the reported position was at most %0d sector(s) from NP2kai's; completed after %0d0 ms", worst, done_at);
      if (done_at < 0) fail("C21 the play never completed");
      repeat (6000000) @(negedge clk);
      if (c13_k != c13_want || c13_bad != 0 || c13_gap != 0)
        fail($sformatf("C21 %0d/%0d samples, %0d wrong, %0d gaps", c13_k, c13_want, c13_bad, c13_gap));
      use_real_cdda = 0;
    end

    // ==== C22: PAUSE, RESUME and STOP act on what is heard ====
    // NP2kai atapicmd.c pauseresume and stop_daplay stop the mixer taking any more of the disc.
    begin
      integer f0, f1, t, k_at, sec_at, pos, pmin;
      c13_k = 0; c13_bad = 0; c13_gap = 0; c13_lba0 = 30; c13_want = 40 * 588;
      use_real_cdda = 1;
      host_delay = 100000;
      f0 = 30 + 150; f1 = 70 + 150;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C22 PLAY AUDIO MSF");
      repeat (15000000) @(negedge clk);
      c13_hold = 1;
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C22 PAUSE");
      expect_done("C22 PAUSE");
      repeat (2000) @(negedge clk);
      k_at = c13_k; sec_at = c13_lba0 + c13_k / 588;
      repeat (5000000) @(negedge clk);
      if (c13_k != k_at)
        fail($sformatf("C22 %0d samples reached the speakers in the 50 ms after PAUSE", c13_k - k_at));
      // NP2kai: a PAUSE leaves dacurpos one past the sector heard; a paused drive reports dacurpos + (rand() & 7).
      pmin = 1 << 30;
      for (int q = 0; q < 32; q++) begin
        packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C22 SUB-CHANNEL paused");
        pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
        if (pos < pmin) pmin = pos;
        if (rbuf[1] !== 8'h12 || pos < np2_pos_lo(c13_lba0, k_at) || pos > np2_pos_hi(c13_lba0, k_at) + 7)
          fail($sformatf("C22 paused: status %02x at LBA %0d, want 0x12 at %0d..%0d (NP2kai's dacurpos + rand() & 7)",
                         rbuf[1], pos, np2_pos_lo(c13_lba0, k_at), np2_pos_hi(c13_lba0, k_at) + 7));
      end
      if (pmin > np2_pos_hi(c13_lba0, k_at))
        fail($sformatf("C22 paused: 32 reports never came down to NP2kai's dacurpos %0d (lowest %0d)",
                       np2_pos_hi(c13_lba0, k_at), pmin));
      // Core design difference (docs/dev/known-differences.md): PAUSE flushes the CD-DA ring and
      // RESUME refetches from the start of the paused sector (up to 13.3 ms replayed vs NP2kai).
      c13_k = (c13_k / 588) * 588;
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 8'h01, 0, "C22 RESUME");
      expect_done("C22 RESUME");
      begin
        integer k_res, n;
        k_res = c13_k; n = 0;
        while (c13_k == k_res && n < 1000000) begin @(negedge clk); n++; end
        if (c13_k == k_res) fail("C22 nothing reached the speakers in the 10 ms after RESUME");
      end
      c13_hold = 0;
      for (t = 0; t < 100; t++) begin
        repeat (1000000) @(negedge clk);
        packet(8'h42, 0, 0, 8'h01, 0, 0, 0, 0, 8'd4, 0, "C22 poll");
        if (rbuf[1] == 8'h13) break;
      end
      repeat (6000000) @(negedge clk);
      if (c13_k != c13_want || c13_bad != 0 || c13_gap != 0)
        fail($sformatf("C22 after RESUME: %0d/%0d samples, %0d wrong, %0d gaps", c13_k, c13_want, c13_bad, c13_gap));
      // STOP (START STOP UNIT, atapicmd.c stop_daplay) in the middle of a play
      c13_k = 0; c13_bad = 0; c13_gap = 0;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C22 PLAY again");
      repeat (15000000) @(negedge clk);
      c13_hold = 1;
      packet(8'h1B, 0, 0, 0, 8'h01, 0, 0, 0, 0, 0, "C22 START STOP UNIT");
      repeat (2000) @(negedge clk);
      k_at = c13_k;
      repeat (5000000) @(negedge clk);
      if (c13_k != k_at)
        fail($sformatf("C22 %0d samples reached the speakers in the 50 ms after STOP", c13_k - k_at));
      $display("C22: PAUSE held sector %0d, STOP after %0d samples, both silent at once", sec_at, k_at);
      c13_hold = 0;
      host_delay = 6;
      use_real_cdda = 0;
      pcd_secs = PCD_SECS;
    end

    // ==== C23: a sector finishing in the very cycle of a PAUSE or a STOP ====
    begin
      integer f0, f1, w0, t, pos;
      sel_cd;
      cdda_req = 0; c23_quiet = 1;
      f0 = 12 + 150; f1 = 19 + 150;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C23 PLAY AUDIO MSF");
      w0 = cdda_n;
      cdda_req = 1;
      t = 0; while (!(sd_rd && !cd_xfer) && t < 10000) begin @(negedge clk); t++; end
      cdda_req = 0;
      t = 0; while (((cdda_n - w0) < 588 || sd_ack) && t < 20000) begin @(negedge clk); t++; end
      repeat (4) @(negedge clk);
      if (cdda_n - w0 != 588)
        fail($sformatf("C23 setup: fetched %0d samples, want 588 (1 sector)", cdda_n - w0));
      repeat (4000) @(negedge clk);
      c23_op = 8'h4B;
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C23 PAUSE with a sector finishing in its cycle");
      c23_op = 8'h00;
      // readsubch at 0x12 reports dacurpos + rand() & 7 (atapicmd.c).
      c23_subq(8'h12, 13, "C23 PAUSE + played in one cycle");
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 8'h01, 0, "C23 RESUME");
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C23 SUB-CHANNEL after RESUME");
      pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
      if (rbuf[1] !== 8'h11 || pos != 13)
        fail($sformatf("C23 after RESUME: status %02x at LBA %0d, want 0x11 at exact LBA 13", rbuf[1], pos));
      // Verify remaining length == 6 sectors (13..18) by playing out the resumed stream.
      w0 = cdda_n;
      c23_quiet = 0; cdda_req = 1;
      for (t = 0; t < 200000; t++) begin
        @(negedge clk);
        if (t % 2048 == 0) begin
          packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C23 poll remaining");
          if (rbuf[1] == 8'h13) break;
        end
      end
      if (rbuf[1] !== 8'h13 || (cdda_n - w0) != 6 * 588)
        fail($sformatf("C23 PAUSE + played remaining length: status %02x samples %0d, want 0x13 and %0d (6 sectors)",
                       rbuf[1], cdda_n - w0, 6 * 588));
      // Now test STOP with a sector finishing in its cycle.
      cdda_req = 0; c23_quiet = 1;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C23 PLAY AUDIO MSF (for STOP)");
      w0 = cdda_n;
      cdda_req = 1;
      t = 0; while (!(sd_rd && !cd_xfer) && t < 10000) begin @(negedge clk); t++; end
      cdda_req = 0;
      t = 0; while (((cdda_n - w0) < 588 || sd_ack) && t < 20000) begin @(negedge clk); t++; end
      repeat (100) @(negedge clk);
      c23_op = 8'h1B;
      packet(8'h1B, 0, 0, 0, 8'h01, 0, 0, 0, 0, 0, "C23 STOP with a sector finishing in its cycle");
      c23_op = 8'h00;
      // NP2kai stop_daplay: daflag 0x13 (completed), dacurpos 0, whatever finished in the cycle.
      c23_subq(8'h13, 0, "C23 STOP + played in one cycle");
      $display("C23: PAUSE and STOP each merged a sector finishing in their own cycle");
      cdda_req = 1; c23_quiet = 0;
    end

    // ==== C24: another disc mounted over a playing one ====
    // A mount over a playing disc: NP2kai's mixer finds the sxsi device not READY, daflag 0x14, dacurpos unchanged (ideio.c playdevaudio);
    // the reporting TUR stops the player (atapicmd.c: 0x13, position 0).
    begin
      integer f0, f1, k_at, req_at, pos;
      pcd_secs = 120; disc_id = 0;
      host_delay = 100000;
      mount(1);
      repeat (500000) @(negedge clk);
      sel_cd;
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C24 TUR reporting the first disc");
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C24 TUR");
      expect_done("C24 TUR");
      c13_k = 0; c13_bad = 0; c13_gap = 0; c13_lba0 = 30; c13_want = 40 * 588;
      use_real_cdda = 1;
      f0 = 30 + 150; f1 = 70 + 150;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C24 PLAY AUDIO MSF");
      expect_done("C24 PLAY AUDIO MSF");
      repeat (15000000) @(negedge clk);
      if (c13_k < 100 || c13_bad != 0)
        fail($sformatf("C24 the first disc's play: %0d samples, %0d wrong", c13_k, c13_bad));
      c13_hold = 1;
      disc_id = 1; make_pcd;
      img_size = img.size();
      @(negedge clk); img_mounted = 1;
      repeat (2) @(negedge clk);
      req_at = host_sec_reqs;
      img_mounted = 0;
      repeat (2000) @(negedge clk);
      k_at = c13_k;
      repeat (20000000) @(negedge clk);
      if (c13_k != k_at)
        fail($sformatf("C24 %0d samples reached the speakers in the 200 ms after the mount", c13_k - k_at));
      if (host_sec_reqs != req_at)
        fail($sformatf("C24 %0d sector requests of the new disc after the mount", host_sec_reqs - req_at));
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C24 SUB-CHANNEL after the mount");
      expect_done("C24 SUB-CHANNEL after the mount");
      pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
      if (rlen != 16 || rbuf[1] !== 8'h14 || pos < np2_pos_lo(30, k_at) || pos > np2_pos_hi(30, k_at))
        fail($sformatf("C24 SUB-CHANNEL after the mount: status %02x at LBA %0d, want 0x14 at %0d..%0d",
                       rbuf[1], pos, np2_pos_lo(30, k_at), np2_pos_hi(30, k_at)));
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C24 TUR reporting the second disc");
      if (pk_status !== 8'h51) fail($sformatf("C24 TUR after the mount: status %02x, want 51 (the change)", pk_status));
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C24 SUB-CHANNEL after the TUR");
      pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
      if (rbuf[1] !== 8'h13 || pos < 0 || pos > 7)
        fail($sformatf("C24 SUB-CHANNEL after the TUR: status %02x at LBA %0d, want 0x13 at 0..7", rbuf[1], pos));
      $display("C24: a mount over a play after %0d samples: silent at once, no sector fetched, 0x14 at LBA %0d",
               k_at, np2_pos_lo(30, k_at));
      c13_hold = 0;
    end

    // ==== C25: the core reset stops CD-DA ====
    // NP2kai ideio_reset on every machine reset (cbus/cbuscore.c resetfn[]) stops the play; devinit sets daflag 0x15 (ideio.c);
    // readsubch fills no position for 0x15 (atapicmd.c).
    begin
      integer f0, f1, k_at, req_at;
      c13_k = 0; c13_bad = 0; c13_gap = 0; c13_lba0 = 30; c13_want = 40 * 588;
      f0 = 30 + 150; f1 = 70 + 150;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C25 PLAY AUDIO MSF");
      expect_done("C25 PLAY AUDIO MSF");
      repeat (15000000) @(negedge clk);
      if (c13_k < 100 || c13_bad != 0)
        fail($sformatf("C25 the play before the reset: %0d samples, %0d wrong", c13_k, c13_bad));
      c13_hold = 1;
      @(negedge clk); rst_n = 0;
      repeat (2) @(negedge clk);
      req_at = host_sec_reqs;
      repeat (98) @(negedge clk); rst_n = 1;
      repeat (2000) @(negedge clk);
      k_at = c13_k;
      repeat (20000000) @(negedge clk);
      if (c13_k != k_at)
        fail($sformatf("C25 %0d samples reached the speakers in the 200 ms after the reset", c13_k - k_at));
      if (host_sec_reqs != req_at)
        fail($sformatf("C25 %0d audio sector requests after the reset", host_sec_reqs - req_at));
      sel_cd;
      wr(16'h074C, 8'h02);
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C25 SUB-CHANNEL after the reset");
      expect_done("C25 SUB-CHANNEL after the reset");
      expect_bytes('{8'h00, 8'h15, 8'h00, 8'h12, 8'h01, 8'h00, 8'h00, 8'h00,
                     8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00},
                   "C25 SUB-CHANNEL after the reset (0x15, no position)");
      $display("C25: a reset after %0d samples of a play: silent at once, no sector fetched, 0x15", k_at);
      c13_hold = 0;
      host_delay = 6;
      use_real_cdda = 0;
      pcd_secs = PCD_SECS; disc_id = 0;
    end

    // ==== C26: the play's first sector completing in the very cycle of a PAUSE or a mount ====
    // NP2kai counts a sector as loaded the moment its mixer reads it (ideio.c playdevaudio); readsubch adds rand() & 7 (atapicmd.c).
    begin
      integer f0, f1, pos, pmin;
      sel_cd;
      pcd_secs = 120; disc_id = 0;
      mount(1);
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C26 TUR reporting the disc");
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C26 TUR");
      expect_done("C26 TUR");
      c23_quiet = 1; cdda_req = 1;
      host_hold = 1; hold_op = 8'h4B;
      f0 = 40 + 150; f1 = 60 + 150;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C26 PLAY AUDIO MSF");
      expect_done("C26 PLAY AUDIO MSF");
      repeat (6000) @(negedge clk);
      if (!host_hold) fail("C26 the first sector's fetch ended before the PAUSE");
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C26 PAUSE with the first sector completing in its cycle");
      expect_done("C26 PAUSE");
      if (host_hold) fail("C26 the held fetch did not complete in the PAUSE's cycle");
      pmin = 1 << 30;
      for (int q = 0; q < 255 && pmin != 41; q++) begin
        packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C26 SUB-CHANNEL paused");
        pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
        if (pos < pmin) pmin = pos;
        if (rbuf[1] !== 8'h12 || pos < 41 || pos > 48)
          fail($sformatf("C26 paused after the first sector: status %02x at LBA %0d, want 0x12 at 41..48 (dacurpos 41 + rand() & 7)",
                         rbuf[1], pos));
      end
      if (pmin != 41)
        fail($sformatf("C26 paused after the first sector: lowest of 255 reports %0d, want NP2kai's dacurpos 41", pmin));
      packet(8'h1B, 0, 0, 0, 8'h01, 0, 0, 0, 0, 0, "C26 STOP");
      host_hold = 1; hold_op = 8'h00;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C26 PLAY again");
      expect_done("C26 PLAY again");
      repeat (6000) @(negedge clk);
      if (!host_hold) fail("C26 the first sector's fetch ended before the mount");
      disc_id = 1; make_pcd;
      img_size = img.size();
      @(negedge clk); img_mounted = 1;
      @(negedge clk); sd_ack = 0; host_hold = 0;
      repeat (2) @(negedge clk); img_mounted = 0;
      repeat (20000) @(negedge clk);
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C26 SUB-CHANNEL after the mount");
      pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
      if (rbuf[1] !== 8'h14 || pos != 41)
        fail($sformatf("C26 mount after the first sector: status %02x at LBA %0d, want 0x14 at 41", rbuf[1], pos));
`ifndef NO_CD
      if (e_fetches < 10) fail("the offset-stage monitor saw too few fetches");
      if (!c26_pause_hit) fail("C26 the fetch's e_done never coincided with the PAUSE's exec_go");
      if (!c26_mount_hit) fail("C26 the fetch's e_done never coincided with the mount edge");
`endif
      $display("C26: the first sector completing in a PAUSE's and in a mount's cycle reports %0d (NP2kai: 41)", pmin);
      c23_quiet = 0;
      disc_id = 0;
    end

    // ==== C27: a PAUSED play survives an eject and a different disc; RESUME plays on ====
    // ideio_notify touches only drv->media (ideio.c) and pauseresume tests only daflag 0x12 (atapicmd.c): a paused play survives a media change; only the reporting TUR stops it.
    begin
      integer f0, f1, pos, pmin_a, pmin_b, pmax, n, sec0;
      reg [31:0] first_w;
      sel_cd;
      pcd_secs = 120; disc_id = 0;
      mount(1);
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C27 TUR reporting the disc");
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C27 TUR");
      expect_done("C27 TUR");
      host_delay = 100000;
      f0 = 30 + 150; f1 = 70 + 150;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C27 PLAY AUDIO MSF");
      expect_done("C27 PLAY AUDIO MSF");
      repeat (300000) @(negedge clk);
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C27 PAUSE");
      expect_done("C27 PAUSE");
      pmin_a = 1 << 30; pmax = -1;
      for (int q = 0; q < 64; q++) begin
        packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C27 SUB-CHANNEL paused");
        pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
        if (pos < pmin_a) pmin_a = pos;
        if (pos > pmax) pmax = pos;
        if (rbuf[1] !== 8'h12) fail($sformatf("C27 paused: status %02x, want 0x12", rbuf[1]));
      end
      if (pmin_a <= 30 || pmin_a >= 70)
        fail($sformatf("C27 paused at LBA %0d, want inside the play 31..69", pmin_a));
      img_size = 0;
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      repeat (20000) @(negedge clk);
      disc_id = 1; make_pcd;
      img_size = img.size();
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      repeat (500000) @(negedge clk);
      pmin_b = 1 << 30;
      for (int q = 0; q < 64; q++) begin
        packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C27 SUB-CHANNEL after the remount");
        pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
        if (pos < pmin_b) pmin_b = pos;
        if (pos > pmax) pmax = pos;
        if (rbuf[1] !== 8'h12)
          fail($sformatf("C27 after eject and remount: status %02x, want 0x12 (NP2kai keeps the pause)", rbuf[1]));
      end
      if (pmin_b < pmin_a) pmin_a = pmin_b;
      if (pmax - pmin_a > 7)
        fail($sformatf("C27 after eject and remount: reports span LBA %0d..%0d, more than one dacurpos + rand() & 7",
                       pmin_a, pmax));
      c27_got = 0; c27_arm = 1;
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 8'h01, 0, "C27 RESUME on the new disc");
      expect_done("C27 RESUME");
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C27 SUB-CHANNEL after RESUME");
      if (rbuf[1] !== 8'h11) fail($sformatf("C27 after RESUME: status %02x, want 0x11", rbuf[1]));
      n = 0;
      while (!c27_got && n < 1000000) begin @(negedge clk); n++; end
      c27_arm = 0;
      if (!c27_got) fail("C27 nothing was streamed in the 10 ms after RESUME");
      else begin
        first_w = c27_w;
        sec0 = -1;
        for (int l = pmax - 8; l <= pmin_a; l++)
          if (first_w == {abyte(l, 3), abyte(l, 2), abyte(l, 1), abyte(l, 0)}) sec0 = l;
        if (sec0 < 0)
          fail($sformatf("C27 after RESUME: first sample %08x is not the start of the new disc's sector %0d..%0d",
                         first_w, pmax - 8, pmin_a));
      end
      // the TEST UNIT READY that reports the new disc stops the player (atapicmd.c: 0x13, 0)
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C27 TUR reporting the new disc");
      if (pk_status !== 8'h51) fail($sformatf("C27 TUR after the remount: status %02x, want 51 (the change)", pk_status));
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C27 SUB-CHANNEL after the TUR");
      pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
      if (rbuf[1] !== 8'h13 || pos < 0 || pos > 7)
        fail($sformatf("C27 SUB-CHANNEL after the TUR: status %02x at LBA %0d, want 0x13 at 0..7", rbuf[1], pos));
      $display("C27: paused at LBA %0d across an eject and a new disc; RESUME played the new disc from sector %0d",
               pmin_a, sec0);
      host_delay = 6;
      pcd_secs = PCD_SECS; disc_id = 0;
    end

    // ==== C28: a single-track image of raw 2352-byte sectors (no PCD header) ====
    // NP2kai fdd/sxsicd.c openiso: 2048-byte sectors, else raw 2352 (issec2352 `fpos = (pos * 2352) + 16;`); layout per ECMA-130.
    begin
      sel_cd;
      make_raw(RAW_SECS, 1, 0);
      mount_img;
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C28 first TUR after the mount");
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C28 second TUR");
      expect_done("C28 second TUR");
      packet(8'h25, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C28 READ CAPACITY (MODE1/2352)");
      expect_bytes('{8'h00, 8'h00, 8'h00, 8'(RAW_SECS), 8'h00, 8'h00, 8'h08, 8'h00},
                   "C28 READ CAPACITY (MODE1/2352): the sector count, 2048");
      read10(0, 1, "C28 READ(10) MODE1/2352 sector 0");
      read10(3, 2, "C28 READ(10) MODE1/2352 3+2");
      read10(RAW_SECS - 1, 1, "C28 READ(10) MODE1/2352 last sector");
      packet(8'h28, 0, 0, 0, 0, 8'(RAW_SECS), 0, 0, 1, 0, "C28 READ(10) past the end");
      expect_check(4'h5, 8'h21, "C28 READ(10) past the end");
      packet(8'h43, 0, 0, 0, 0, 0, 0, 0, 8'd100, 0, "C28 READ TOC LBA");
      expect_done("C28 READ TOC LBA");
      expect_bytes('{8'h00, 8'h12, 8'h01, 8'h01,
                     8'h00, 8'h14, 8'h01, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00,
                     8'h00, 8'h14, 8'hAA, 8'h00, 8'h00, 8'h00, 8'h00, 8'(RAW_SECS)},
                   "C28 READ TOC LBA (one data track, lead-out at the sector count)");
      packet(8'h43, 8'h02, 0, 0, 0, 0, 0, 0, 8'd100, 0, "C28 READ TOC MSF");
      expect_bytes('{8'h00, 8'h12, 8'h01, 8'h01,
                     8'h00, 8'h14, 8'h01, 8'h00, 8'h00, 8'h00, 8'h02, 8'h00,
                     8'h00, 8'h14, 8'hAA, 8'h00, 8'h00, 8'h00, 8'h02, 8'(RAW_SECS)},
                   "C28 READ TOC MSF");
      make_raw(RAW_SECS, 2, 0);
      mount_img;
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C28 first TUR (MODE2)");
      packet(8'h25, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C28 READ CAPACITY (MODE2/2352)");
      expect_bytes('{8'h00, 8'h00, 8'h00, 8'(RAW_SECS), 8'h00, 8'h00, 8'h08, 8'h00},
                   "C28 READ CAPACITY (MODE2/2352)");
      read10(2, 3, "C28 READ(10) MODE2 form 1 2+3");
      make_raw(RAW_SECS, 1, 2048);
      mount_img;
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C28 first TUR (not whole sectors)");
      packet(8'h25, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C28 READ CAPACITY (not whole sectors)");
      expect_bytes('{8'h00, 8'h00, 8'h00, 8'((RAW_SECS * 2352 + 2048) / 2048), 8'h00, 8'h00, 8'h08, 8'h00},
                   "C28 READ CAPACITY (not whole 2352-byte sectors: an ISO, size / 2048)");
      $display("C28: raw 2352-byte MODE1 and MODE2 form 1 images read as one %0d-sector data track", RAW_SECS);
    end

    // ==== C29: RESUME (and PLAY) with no disc in the drive: the play stops with 0x14 ====
    // An eject clears the device READY flag (fdd/sxsi.c sxsi_disconnect); playdevaudio then sets daflag 0x14 (ideio.c); pauseresume and playaudio_sub still answer cmddone.
    begin
      integer f0, f1, pos, pmin, pmax, n, perr;
      sel_cd;
      pcd_secs = 120; disc_id = 0;
      mount(1);
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C29 TUR reporting the disc");
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C29 TUR");
      expect_done("C29 TUR");
      host_delay = 100000;
      f0 = 30 + 150; f1 = 70 + 150;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C29 PLAY AUDIO MSF");
      expect_done("C29 PLAY AUDIO MSF");
      repeat (300000) @(negedge clk);
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C29 PAUSE");
      expect_done("C29 PAUSE");
      pmin = 1 << 30; pmax = -1;
      for (int q = 0; q < 64; q++) begin
        packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C29 SUB-CHANNEL paused");
        pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
        if (pos < pmin) pmin = pos;
        if (pos > pmax) pmax = pos;
        if (rbuf[1] !== 8'h12) fail($sformatf("C29 paused: status %02x, want 0x12", rbuf[1]));
      end
      if (pmin <= 30 || pmin >= 70)
        fail($sformatf("C29 paused at LBA %0d, want inside the play 31..69", pmin));
      img_size = 0;
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      repeat (20000) @(negedge clk);
      c27_got = 0; c27_arm = 1;
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 8'h01, 0, "C29 RESUME with no disc");
      expect_done("C29 RESUME with no disc (NP2kai cmddone)");
      packet(8'h03, 0, 0, 0, 8'd18, 0, 0, 0, 0, 0, "C29 REQUEST SENSE after RESUME");
      if (rbuf[2][3:0] !== 4'h0 || rbuf[12] !== 8'h00)
        fail($sformatf("C29 sense after RESUME: key %x asc %02x, want NO SENSE", rbuf[2], rbuf[12]));
      repeat (200000) @(negedge clk);
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C29 SUB-CHANNEL with no disc");
      expect_check(4'h0, 8'h00, "C29 SUB-CHANNEL with no disc (senderror, sense untouched)");
      disc_id = 1; make_pcd;
      img_size = img.size();
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      repeat (500000) @(negedge clk);
      c27_arm = 0;
      if (c27_got) fail("C29 a sample was streamed after RESUME with no disc");
      for (int q = 0; q < 8; q++) begin
        packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C29 SUB-CHANNEL after the remount");
        pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
        if (rbuf[1] !== 8'h14 || pos < pmax - 7 || pos > pmin)
          fail($sformatf("C29 after RESUME with no disc: status %02x at LBA %0d, want 0x14 at the paused dacurpos (%0d..%0d)",
                         rbuf[1], pos, pmax - 7, pmin));
        if (q == 0) perr = pos;
        else if (pos != perr)
          fail($sformatf("C29 0x14 reports moved: LBA %0d then %0d (0x14 takes no rand())", perr, pos));
      end
      c27_got = 0; c27_arm = 1;
      packet(8'h4B, 0, 0, 0, 0, 0, 0, 0, 8'h01, 0, "C29 RESUME of a 0x14 drive");
      expect_done("C29 RESUME of a 0x14 drive");
      n = 0;
      while (!c27_got && n < 300000) begin @(negedge clk); n++; end
      c27_arm = 0;
      if (c27_got) fail("C29 RESUME of a 0x14 drive streamed a sample");
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C29 SUB-CHANNEL after the second RESUME");
      pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
      if (rbuf[1] !== 8'h14 || pos != perr)
        fail($sformatf("C29 after the second RESUME: status %02x at LBA %0d, want 0x14 at %0d", rbuf[1], pos, perr));
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C29 TUR reporting the new disc");
      if (pk_status !== 8'h51) fail($sformatf("C29 TUR after the remount: status %02x, want 51 (the change)", pk_status));
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C29 SUB-CHANNEL after the TUR");
      pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
      if (rbuf[1] !== 8'h13 || pos < 0 || pos > 7)
        fail($sformatf("C29 SUB-CHANNEL after the TUR: status %02x at LBA %0d, want 0x13 at 0..7", rbuf[1], pos));
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C29 TUR");
      img_size = 0;
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      repeat (20000) @(negedge clk);
      f0 = 50 + 150; f1 = 60 + 150;
      packet(8'h47, 0, 0, 8'(f0 / 4500), 8'((f0 / 75) % 60), 8'(f0 % 75),
             8'(f1 / 4500), 8'((f1 / 75) % 60), 8'(f1 % 75), 0, "C29 PLAY AUDIO MSF with no disc");
      expect_done("C29 PLAY AUDIO MSF with no disc (NP2kai cmddone)");
      repeat (200000) @(negedge clk);
      disc_id = 0; make_pcd;
      img_size = img.size();
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      repeat (500000) @(negedge clk);
      packet(8'h42, 8'h02, 8'h40, 8'h01, 0, 0, 0, 0, 8'd16, 0, "C29 SUB-CHANNEL after PLAY with no disc");
      pos = rbuf[9] * 4500 + rbuf[10] * 75 + rbuf[11] - 150;
      if (rbuf[1] !== 8'h14 || pos != 50)
        fail($sformatf("C29 after PLAY with no disc: status %02x at LBA %0d, want 0x14 at 50", rbuf[1], pos));
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C29 TUR reporting the disc again");
      $display("C29: RESUME with no disc stops with 0x14 at the paused LBA %0d (NP2kai playdevaudio)", perr);
      host_delay = 6;
      pcd_secs = PCD_SECS; disc_id = 0;
    end

    // ==== C30: a disc change in the middle of a READ(10) fails the command ====
    // NP2kai atapi_dataread reads one sector per data phase; a swap ejects the old disc (fdd/sxsi.c sxsi_devopen `sxsi->flag = 0;`), so the next sxsi_read fails: asc 0x21, senderror.
    begin
      reg [7:0] s, ir; reg [15:0] wd; integer bad;
      host_delay = 6;
      mount(1'b0);
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C30 TUR (change)");
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C30 TUR");
      wr(16'h064E, 8'hA0);
      foreach (c30_cdb[k]) c30_cdb[k] = 8'h00;
      c30_cdb[0] = 8'h28; c30_cdb[5] = 8'd2; c30_cdb[8] = 8'd3;
      for (int k = 0; k < 6; k++) begin wr(16'h0640, c30_cdb[2 * k]); wr(16'h0641, c30_cdb[2 * k + 1]); end
      wait_notbusy("C30a first sector");
      rd(16'h074C, s);
      if (!s[3]) fail($sformatf("C30a first data phase status %02x, want DRQ", s));
      foreach (img[k]) img[k] = img[k] ^ 8'hA5;
      c30_reqs = host_reqs;
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      repeat (20000) @(negedge clk);
      if (host_reqs == c30_reqs || sd_rd || sd_ack)
        fail("C30a setup: disc B header did not finish before the drain");
      bad = 0;
      c30_reqs = host_sec_reqs;
      for (int k = 0; k < 1024; k++) begin
        rdw(wd);
        if (wd !== {dbyte(2, 2 * k + 1), dbyte(2, 2 * k)}) bad++;
      end
      if (bad != 0) fail($sformatf("C30a the buffered sector of disc A changed (%0d words)", bad));
      wait_notbusy("C30a after the drain");
      rd(16'h064E, pk_status);
      if (host_sec_reqs != c30_reqs)
        fail("C30a the end of the data phase fetched a sector of the new disc");
      expect_check(4'h5, 8'h21, "C30a READ(10) across a disc change (NP2kai: the next sxsi_read fails)");
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C30a TUR (change)");
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C30a TUR");
      host_delay = 3000;
      c30_reqs = host_sec_reqs;
      wr(16'h064E, 8'hA0);
      c30_cdb[5] = 8'd4; c30_cdb[8] = 8'd2;
      for (int k = 0; k < 6; k++) begin wr(16'h0640, c30_cdb[2 * k]); wr(16'h0641, c30_cdb[2 * k + 1]); end
      while (host_sec_reqs == c30_reqs) @(negedge clk);
      repeat (10) @(negedge clk);
      foreach (img[k]) img[k] = img[k] ^ 8'h5A;
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
      host_delay = 6;
      wait_notbusy("C30b the fetch across the change");
      rd(16'h074C, s);
      if (s[3]) fail($sformatf("C30b a sector fetched across a disc change was presented (status %02x)", s));
      rd(16'h064E, pk_status);
      expect_check(4'h5, 8'h21, "C30b READ(10) whose fetch spans a disc change");
      repeat (20000) @(negedge clk);
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C30b TUR (change)");
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C30b TUR");
      $display("C30: a disc change fails the READ(10) in flight with 5/21h");
    end

    // ==== C31: a PCD header declaring 255 tracks reads as 99 tracks ====
    // NP2kai keeps at most 99 tracks (diskimage/cd/cdd_cue.c `_CDTRK trk[99];`, `if (index < NELEMENTS(trk))`); readtoc
    // (cbus/atapicmd.c) answers tracks 1..99 and the lead-out, `datasize = ((tracks - strack + 1U) * 8U) + 10`, and refuses
    // `strack > tracks + 1`. The header holds 99 tracks and the lead-out in entry 99 (the PCD layout, tools/images/cue2pcd.py).
    begin
      byte want [$];
      integer ds;
      sel_cd;
      pcd_secs = 120;
      img = new[(pcd_secs + 1) * 2352];
      foreach (img[k]) img[k] = 0;
      img[0] = "P"; img[1] = "C"; img[2] = "9"; img[3] = "8";
      img[4] = "C"; img[5] = "D"; img[6] = "0"; img[7] = "1";
      img[8] = 8'd255; img[9] = 1;
      img[12] = 8'(pcd_secs);
      for (int e = 0; e < 99; e++) pcd_entry(e, 8'h14, e);
      pcd_entry(99, 8'h14, pcd_secs);
      pcd_mode = 1;
      mount_img;
      packet(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, "C31 first TUR after the mount");
      packet(8'h43, 0, 0, 0, 0, 0, 0, 8'h04, 8'h00, 0, "C31 READ TOC LBA");
      expect_done("C31 READ TOC LBA");
      ds = 99 * 8 + 10;
      want = '{8'(ds >> 8), 8'(ds), 8'h01, 8'd99};
      for (int e = 0; e < 99; e++) want = {want, 8'h00, 8'h14, 8'(e + 1), 8'h00, 8'h00, 8'h00, 8'h00, 8'(e)};
      want = {want, 8'h00, 8'h14, 8'hAA, 8'h00, 8'h00, 8'h00, 8'h00, 8'(pcd_secs)};
      expect_bytes(want, "C31 READ TOC LBA of a 255-track header (99 tracks and the lead-out)");
      packet(8'h43, 0, 0, 0, 0, 0, 8'd100, 0, 8'd100, 0, "C31 READ TOC from track 100");
      expect_done("C31 READ TOC from track 100");
      expect_bytes('{8'h00, 8'h0A, 8'h01, 8'd99, 8'h00, 8'h14, 8'hAA, 8'h00, 8'h00, 8'h00, 8'h00, 8'(pcd_secs)},
                   "C31 READ TOC from track 100 (the lead-out alone)");
      packet(8'h43, 0, 0, 0, 0, 0, 8'd101, 0, 8'd100, 0, "C31 READ TOC from track 101");
      if (pk_status !== 8'h51) fail("C31 READ TOC from track 101 (past 99 tracks + 1) did not answer CHECK");
      $display("C31: a 255-track PCD header answers READ TOC with 99 tracks");
    end

    if (errors == 0) begin
      // ==== VERDICT ====
      $display("TB_PC9821_ATAPI: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_ATAPI: FAIL (%0d errors)", errors);
  end

  initial begin
    #5_000_000_000;
    $fatal(1, "TB_PC9821_ATAPI: TIMEOUT");
  end

endmodule
