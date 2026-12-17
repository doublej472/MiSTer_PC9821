// PC-98 ATA device. Behaviour reference: NP2kai cbus/ideio.c.

`default_nettype none

module pc9821_ata (
    input wire clk,
    input wire rst_n,

    input  wire        io_rd,
    input  wire        io_wr,
    input  wire [15:0] io_addr,
    input  wire [ 7:0] io_din,
    output reg  [ 7:0] io_dout,

    input wire mounted,
    input wire readonly,
    input wire [31:0] capacity,

    input wire mounted1,
    input wire readonly1,
    input wire [31:0] capacity1,

    output reg         block_read,
    output reg         block_write,
    output wire [31:0] block_lba,
    output wire        block_unit,
    input  wire        block_done,
    input  wire        block_error,
    input  wire        block_buf_we,
    input  wire [ 7:0] block_buf_addr,
    input  wire [15:0] block_buf_data,

    input  wire [ 7:0] block_rd_addr,
    output wire [15:0] block_rd_data,

    output wire irq,

    output wire xfer,

    output wire [7:0] dbg_state,

    output wire [31:0] dbg_cmd,

    output wire [31:0] dbg_lba,
    output wire [15:0] dbg_sec
);

  localparam [7:0] ATA_ERR_ABRT = 8'h04;
  localparam [7:0] ATA_ERR_IDNF = 8'h10;
  localparam [7:0] ATA_ST_ERR = 8'h01;
  localparam [7:0] ATA_ST_DRQ = 8'h08;
  localparam [7:0] ATA_ST_DSC = 8'h10;
  localparam [7:0] ATA_ST_DRDY = 8'h40;
  localparam [7:0] ATA_ST_BSY = 8'h80;
  localparam [7:0] ATA_READY = ATA_ST_DRDY | ATA_ST_DSC;
  // A READ SECTORS, IDENTIFY or SET FEATURES in progress reads 0xD0 at 0x064E and 0x074C: docs/probes/XAUTO2-XE10-IDEKI.TXT RD_0M, RD_0S, EC_0M;
  // so does a command taking over a READ: docs/probes/XAUTO-XE10-IDEK.TXT C2B_EC, C2D_EC.
  localparam [7:0] ATA_BUSY = ATA_ST_BSY | ATA_READY;

  localparam [2:0] X_IDLE = 3'd0, X_WAIT_BLOCK = 3'd1, X_PIO_IDENT = 3'd2,
                   X_PIO_READ = 3'd3, X_PIO_WRITE = 3'd4, X_WAIT_WRITE = 3'd5,
                   X_DRAIN = 3'd6, X_PIO_RBUF = 3'd7;

  // READ MULTIPLE interrupts once per block: NP2kai ideio.c readsec (mulcnt == 0), drv->mulmode = drv->sc. Word 47 stays 0:
  // the Xe10 ROM's READ MULTIPLE does not check DRQ (see identify_word).
  reg [7:0] set_multiple;
  reg [7:0] block_pos;
  reg [7:0] block_size;

  reg [2:0] xfer_state;
  reg       mounted_seen;
  reg       mounted1_seen;
  reg [7:0] error_reg;
  reg [7:0] features_reg;
  reg [7:0] sector_count;
  reg [7:0] sector_number;
  reg [7:0] cylinder_low;
  reg [7:0] cylinder_high;
  reg [7:0] drive_head;
  reg [7:0] status_reg;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0] channel_reg;
  /* verilator lint_on UNUSEDSIGNAL */
  // 0x0432 bank select. Bit 0 picks the channel: QEMU `cur_bus = &bus[val & 1]`, NP2kai `(bank & 0x7f) < 2`.
  // Banks 0x02/0x03 read status 00/04 on the Xe10 (docs/probes/KIT1-XE10-IDE1.TXT:8,10), not modelled.
  // NP2kai drops the whole access when getidedrv() is NULL: cbus/ideio.c:50-60, ideio_i64e:1421-1442, ideio_i642:1324-1338,
  // ideio_w16:1503-1515.
  // Which bank holds the disk is the machine's setup: bank 1 with bank 0 floating in docs/probes/IDE.TXT, bank 0 in
  // docs/probes/XAUTO2-XE10-IDE640.TXT:2-4; NP2kai's default is HDD at unit 0, CD at unit 2.
  // Xe10 IDE ROM registers an ATA disk at any master: BANK3@0x0A96 `or [0x5ba],1<<slot`; DA/UA numbered in slot order BANK3@0x0DC0-0x0DFB.
  wire bank_has_interface = !channel_reg[0] || mounted1;
  // NP2kai keeps one IDEDEV per bank (getidedev, `ideio.dev + bank`) and models no overlap; the Xe10 IDE ROM's INT 1Bh runs one command to completion.
  reg  act_bank;
  wire sel_live = (channel_reg[0] == act_bank);
  wire live_if  = bank_has_interface && sel_live;
  wire c432_wr  = io_wr && (io_addr == 16'h0432) && !io_din[7];
  // Bit 6 set reads FF (only w=40 measured): docs/probes/KIT2-XE10-IDE2.TXT:18.
  wire [7:0] c432_rd = channel_reg[6] ? 8'hFF :
                       {2'b00, channel_reg[5:4], 2'b00, channel_reg[1] & channel_reg[5], channel_reg[0]};
  // Bit 2 set: 0x0642-0x064E, 0x074C and 0x074E read back the 0x0432 byte, 0x0433 stays 00: docs/probes/KIT2-XE10-IDE2.TXT:4-8.
  // Data port and writes not measured (IDE2C w=07 did not run, KIT2-XE10-IDE2.TXT:22). NECCDD.SYS writes 01 before its first task-file access (file offsets 0x2007-0x201A).
  wire tf_b2_echo = channel_reg[2] &&
                    ((io_addr[15:4] == 12'h064 && !io_addr[0] && io_addr[3:0] != 4'h0) ||
                     io_addr == 16'h074C || io_addr == 16'h074E);
  wire bank_eff_next = (c432_wr ? io_din[0] : channel_reg[0]) && mounted1;
  wire swap_now = (xfer_state == X_IDLE) && (act_bank != bank_eff_next);
  assign block_unit = act_bank;
  reg  [7:0] idle_status, idle_error;
  reg  [7:0] idle_sector_count, idle_sector_number, idle_cylinder_low, idle_cylinder_high;
  reg  [7:0] idle_drive_head;
  reg        idle_irq, idle_nien, idle_srst;
  reg  [3:0] idle_idp_head_max;
  reg  [7:0] idle_idp_sectors, idle_set_multiple;
  wire        act_mounted  = act_bank ? mounted1  : mounted;
  wire        idle_mounted = act_bank ? mounted   : mounted1;
  wire [31:0] act_capacity = act_bank ? capacity1 : capacity;
  // IDENTIFY words 60-61 max 0FFFFFFFh (ATA/ATAPI-6); NP2kai ideio.c clamps `tmp[60] = 0xffff; tmp[61] = 0xfff`.
  wire [31:0] lba28_capacity = (|act_capacity[31:28]) ? 32'h0FFF_FFFF : act_capacity;
  wire        act_readonly = act_bank ? readonly1 : readonly;
  // Absent device 1: STATUS reads 0x00 and commands are not executed except EXECUTE DEVICE DIAGNOSTIC (ATA-3 r6 s.9.5.1).
  // The Xe10 firmware never probes a slave (BANK3@0x0789-0x07B7); Linux/98 pc98ide_identify (pc98_ide.c) gives up on STATUS 0x00 or 0xFF.
  wire        slave_sel     = drive_head[4];
  // NP2kai getidedrv() is NULL for an absent drivesel (cbus/ideio.c:50-62): ideio_r16 then returns without touching bufpos
  // (:1584-1595) and ideio_w16 skips the buffer (:1503-1515).
  wire        data_live     = live_if && !slave_sel;
  function automatic slave_ignores(input [7:0] cmd);
    slave_ignores = drive_head[4] && (cmd != 8'h90);
  endfunction
  reg irq_disable;
  // Pending follows NP2kai ideio.c: setintr under nIEN neither raises nor clears it, and a status read under nIEN (ideio_i64e) does not acknowledge it.
  // INTRQ is high impedance under nIEN (ATA-3 s.7.2.9); ORed IRQ9: MAME pc9801.cpp ideirq INPUT_MERGER_ANY_HIGH.
  reg irq_pend;
  // One IDE interrupt line for both banks: NP2kai setintr `pic_setirq(IDE_IRQ)` for any drive.
  assign irq = (irq_pend && !irq_disable) || (idle_irq && !idle_nien);
  wire live_intrq  = irq_pend && !irq_disable;
  wire idle_intrq  = idle_irq && !idle_nien;
  wire bank0_intrq = act_bank ? idle_intrq : live_intrq;
  wire bank1_intrq = act_bank ? live_intrq : idle_intrq;
  reg soft_reset;
  reg [8:0] pio_byte;
  reg [8:0] sectors_left;
  reg [27:0] current_lba;
  reg        lba_plus1;
  assign block_lba = {4'd0, current_lba + {27'd0, lba_plus1}};

  reg active_buf, fill_buf;
  reg prefetch_busy, prefetch_valid, prefetch_error;

  // IDENTIFY geometry of the 7,880,544-sector drive (docs/probes/IDE.TXT): factory w1=0x1E8A w3=0x0010 w4=0x7E00 w6=0x003F; current
  // w54=0xE259 w55=0x0008 w56=0x0011 w57/58=0x00783F48 (capacity rounded down to the geometry) w60/61=0x00783F60.
  // NP2kai setidentify puts the host geometry in w1/3/6 (ideio.c:92-95 `tmp[1] = sxsi->cylinders;` ... `tmp[6] = sxsi->sectors;`); the capture wins.
  reg [31:0] div_sq;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [12:0] div_remainder;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [4:0]  div_count;
  reg        div_pass;
  reg [15:0] default_cylinders;
  reg [15:0] current_cylinders;
  reg [31:0] current_capacity;
  // INITIALIZE DEVICE PARAMETERS adopts the host geometry: NP2kai ideio.c, QEMU cmd_init_drive_params.
  reg [3:0]  idp_head_max;
  reg [7:0]  idp_sectors;

  (* ramstyle = "M10K, no_rw_check" *) reg [15:0] sector_buf[0:511];

  reg  [7:0] pio_lo;
  wire       buf_wr_guest = (xfer_state == X_PIO_WRITE);
  wire       buf_wr_fetch = block_buf_we &&
                            (xfer_state == X_WAIT_BLOCK || xfer_state == X_PIO_READ);
  wire       buf_wr_en    = buf_wr_guest
                          ? (io_wr && io_addr == 16'h0641 && status_reg[3] &&
                             data_live)
                          : buf_wr_fetch;
  wire [8:0]  buf_wr_addr = buf_wr_guest ? {active_buf, pio_byte[8:1]}
                                         : {fill_buf, block_buf_addr};
  wire [15:0] buf_wr_data = buf_wr_guest ? {io_din, pio_lo} : block_buf_data;

  // NP2kai readsec raises the interrupt while its counter is 0, then advances it.
  function automatic [7:0] block_step(input [7:0] pos, input [7:0] size);
    begin
      block_step = ((size == 8'd0) || (pos + 8'd1 >= size)) ? 8'd0 : (pos + 8'd1);
    end
  endfunction

  // NP2kai writesec increments its in-block counter and then tests it.
  wire [7:0] write_pos_next = block_step(block_pos, block_size);

  always @(posedge clk) if (buf_wr_en) sector_buf[buf_wr_addr] <= buf_wr_data;

  // hps_io serves a write's 'h18 words from sd_buff_din whatever sd_wr does once the host has latched it (sys/hps_io.sv:456 `io_dout <= sd_buff_din[sdn_ack];`).
  wire        buf_rd_block = (xfer_state != X_PIO_READ) && (xfer_state != X_PIO_RBUF);
  wire [8:0]  buf_rd_addr  = buf_rd_block ? {1'b0, block_rd_addr}
                                          : {active_buf, pio_byte[8:1]};
  reg  [15:0] sector_word_q;
  always @(posedge clk) sector_word_q <= sector_buf[buf_rd_addr];
  wire [15:0] sector_word  = sector_word_q;

  assign block_rd_data = sector_word;

  wire [15:0] chk_word = identify_word(pio_byte[8:1]);
  wire [15:0] pio_word = (xfer_state == X_PIO_IDENT)
      ? ((pio_byte[8:1] == 8'd255) ? identify_integrity
                                   : chk_word)
      : sector_word;

  // NP2kai ideio_r16 gates the data read on drv->bufdir == IDEDIR_IN; QEMU ide_data_readw requires ide_is_pio_out.
  wire data_dir_in = (xfer_state == X_PIO_READ) || (xfer_state == X_PIO_IDENT) || (xfer_state == X_PIO_RBUF);

  // Float of a bank with no interface: even task-file registers 0x0E, 0x74C/0x74E pair 0x0F, 0x0641 0xFF; the ROM's poll `test al,0x27` passes 0xFF but not 0x0E.
  wire aux_port = (io_addr == 16'h0430) || (io_addr == 16'h0432) ||
                  (io_addr == 16'h0433) || (io_addr == 16'h0435);
  wire device_present = act_mounted && live_if;
  wire [27:0] lba28 = {drive_head[3:0], cylinder_high, cylinder_low, sector_number};
  reg [15:0] idp_stride;
  always @(posedge clk) begin
    if (!rst_n)
      idp_stride <= 16'd136;
    else
      idp_stride <= ({12'd0, idp_head_max} + 16'd1) * {8'd0, idp_sectors};
  end
  wire [12:0] div_divisor = div_pass ? 13'd1008 : idp_stride[12:0];
  wire [12:0] div_trial = {div_remainder[11:0], div_sq[31]};
  wire [13:0] div_dif   = {1'b0, div_trial} - {1'b0, div_divisor};
  wire        div_ge    = !div_dif[13];
  wire [12:0] div_remainder_next = div_ge ? div_dif[12:0] : div_trial;
  wire [31:0] div_quotient_next = {div_sq[30:0], div_ge};
  reg        act_bank_q;
  reg [1:0]  geo_laps;
  wire       geo_busy = (geo_laps != 2'd0) || (act_bank != act_bank_q);
  always @(posedge clk) begin
    if (!rst_n) begin
      act_bank_q <= 1'b0;
      geo_laps   <= 2'd0;
    end else begin
      act_bank_q <= act_bank;
      if (act_bank != act_bank_q) geo_laps <= 2'd3;
      else if ((div_count == 5'd31) && (geo_laps != 2'd0)) geo_laps <= geo_laps - 2'd1;
    end
  end
  wire       chs_sec_ok, chs_head_ok;
  wire [27:0] chs_lba_q;
  wire       chs_sec_ok_n  = (sector_number >= 8'd1) && (sector_number <= idp_sectors);
  wire       chs_head_ok_n = (drive_head[3:0] <= idp_head_max);
  wire [27:0] chs_lba_n    = 28'(({16'd0, cylinder_high, cylinder_low} * idp_stride) +
                                 ({28'd0, drive_head[3:0]} * {24'd0, idp_sectors}) +
                                 ({24'd0, sector_number} - 32'd1));
  wire chs_valid = chs_sec_ok && chs_head_ok;
  wire [27:0] chs_lba = chs_lba_q;
  wire [27:0] requested_lba = drive_head[6] ? lba28 : chs_lba;

  wire [8:0] data_count = (sector_count == 8'd0) ? 9'd256 : {1'b0, sector_count};
  wire [32:0] lba_room_q;
  wire range_ok = !lba_room_q[32] && ({23'd0, data_count} <= lba_room_q[31:0]);
  wire start_past_end = lba_room_q[32] || (lba_room_q[31:0] == 32'd0);

  wire block_in_flight = (xfer_state == X_WAIT_BLOCK) ||
                         (xfer_state == X_WAIT_WRITE) ||
                         (xfer_state == X_DRAIN) ||
                         prefetch_busy;

  wire block_done_retired = block_done &&
      ((xfer_state == X_DRAIN) ||
       (xfer_state == X_WAIT_WRITE) ||
       ((xfer_state == X_PIO_READ) && prefetch_busy) ||
       ((xfer_state == X_WAIT_BLOCK) && (block_error || (sectors_left <= 9'd1))));

  wire prefetch_retire = (xfer_state == X_PIO_READ) && prefetch_busy && block_done;
  wire last_word_take = io_rd && (io_addr == 16'h0641) && status_reg[3] && !slave_sel &&
                        (xfer_state == X_PIO_READ) && (pio_byte == 9'd510) &&
                        (sectors_left > 9'd1) && prefetch_retire;

  // NP2kai ideio_o64e executes a command written during a PIO data phase (no BSY/DRQ test before `drv->cmd = dat`) and restarts
  // the buffer (`drv->bufpos = 0`); NOP (`case 0x00:`) leaves the data phase standing.
  wire pio_phase = (xfer_state == X_PIO_READ) || (xfer_state == X_PIO_WRITE) ||
                   (xfer_state == X_PIO_IDENT) || (xfer_state == X_PIO_RBUF);
  reg       cmd_pend;
  reg [7:0] cmd_pend_byte;
  wire      takeover_defer = (xfer_state == X_PIO_READ) && prefetch_busy && !block_done;
  wire      srst_wr_now = io_wr && live_if && (io_addr == 16'h074C) &&
                          (io_din[2] || soft_reset);

  wire block_done_retire_now = block_done &&
      ((xfer_state == X_DRAIN && !cmd_pend) || (xfer_state == X_WAIT_WRITE) ||
       (xfer_state == X_WAIT_BLOCK) || ((xfer_state == X_PIO_READ) && prefetch_busy));

  // NP2kai executes a command against the drive's current task file (cbus/ideio.c ideio_o64e).
  localparam integer CHS_DEPTH  = 1;
  localparam integer ROOM_DEPTH = 1;
  localparam integer LANE_GAP   = 2;
  localparam integer MEDIA_WAIT = 1 + CHS_DEPTH + ROOM_DEPTH - LANE_GAP;
  function automatic media_cmd(input [7:0] c);
    media_cmd = (c == 8'h20) || (c == 8'h21) || (c == 8'h30) || (c == 8'h31) ||
                (c == 8'hC4) || (c == 8'hC5);
  endfunction
  // A command written while a READ is busy replaces it once the outstanding sector is in: docs/probes/XAUTO-XE10-IDEK.TXT C2B_EC
  // (one 256-word block, no further sector) and C2B_91 (no data, status 50). The capture does not log the block's content; NP2kai
  // ideio_o64e, which has no BSY test, makes it the IDENTIFY page.
  wire       busy_replace = !soft_reset && !block_done &&
                            ((xfer_state == X_WAIT_BLOCK) || (xfer_state == X_DRAIN && cmd_pend));
  wire       cmdw_guest   = io_wr && live_if && (io_addr == 16'h064E);
  wire       cmdw_ignored = (status_reg[7] ||
                             (xfer_state != X_IDLE && !(pio_phase && io_din != 8'h00))) &&
                            !block_done_retire_now && !(busy_replace && io_din != 8'h00);
  wire       cmd_hold_set = cmdw_guest && media_cmd(io_din) && !cmdw_ignored;
  reg        cmd_hold;
  reg [7:0]  cmd_hold_byte;
  reg [1:0]  cmd_hold_cnt;
  wire       cmdw_fire    = cmd_hold && (cmd_hold_cnt == 2'd0) && !srst_wr_now;
  wire       cmdw_go      = (cmdw_guest && !media_cmd(io_din)) || cmdw_fire;
  wire [7:0] cmdw_byte    = cmdw_fire ? cmd_hold_byte : io_din;
  wire command_takeover = cmdw_go && device_present && !slave_ignores(cmdw_byte) &&
      block_done_retire_now && (status_reg[7] || (xfer_state != X_IDLE));
  wire       media_dispatch_chk =
      (cmdw_fire && media_cmd(cmd_hold_byte)) ||
      ((xfer_state == X_DRAIN) && block_done && cmd_pend && media_cmd(cmd_pend_byte));
  pc9821_static_stage #(.W(30), .DEPTH(CHS_DEPTH)) u_chs (
      .clk(clk), .d({chs_sec_ok_n, chs_head_ok_n, chs_lba_n}),
      .q({chs_sec_ok, chs_head_ok, chs_lba_q}), .chk_en(media_dispatch_chk && !drive_head[6]));
  pc9821_static_stage #(.W(33), .DEPTH(ROOM_DEPTH)) u_lba_room (
      .clk(clk), .d({1'b0, lba28_capacity} - {5'd0, requested_lba}), .q(lba_room_q),
      .chk_en(media_dispatch_chk));

  function automatic [15:0] identify_word(input [7:0] index);
    begin
      case (index)
        8'd0: identify_word = 16'h044A;
        8'd1: identify_word = default_cylinders;
        8'd3: identify_word = 16'h0010;
        8'd4: identify_word = 16'h7E00;
        8'd5: identify_word = 16'h0200;
        8'd6: identify_word = 16'h003F;
        // Model string and serial follow NP2kai setidentify (cbus/ideio.c:65-66, :100-106), not the captured CF card.
        8'd10: identify_word = 16'h3832;
        8'd11: identify_word = 16'h3439;
        8'd12: identify_word = 16'h3139;
        8'd13: identify_word = 16'h3334;
        8'd14: identify_word = 16'h3131;
        8'd15: identify_word = 16'h3932;
        8'd16, 8'd17, 8'd18, 8'd19: identify_word = 16'h2020;
        8'd20: identify_word = 16'h0002;
        8'd21: identify_word = 16'h0002;
        // NP2kai tmp[22] = 4 ECC bytes.
        8'd22: identify_word = 16'h0004;
        8'd23: identify_word = 16'h4135;
        8'd24: identify_word = 16'h552E;
        8'd25: identify_word = 16'h3132;
        8'd26: identify_word = 16'h3030;
        8'd27: identify_word = 16'h5155;
        8'd28: identify_word = 16'h414E;
        8'd29: identify_word = 16'h5455;
        8'd30: identify_word = 16'h4D20;
        8'd31: identify_word = 16'h4649;
        8'd32: identify_word = 16'h5245;
        8'd33: identify_word = 16'h4241;
        8'd34: identify_word = 16'h4C4C;
        8'd35: identify_word = 16'h2043;
        8'd36: identify_word = 16'h5220;
        8'd37, 8'd38, 8'd39, 8'd40, 8'd41, 8'd42, 8'd43, 8'd44,
        8'd45, 8'd46: identify_word = 16'h2020;
        // NP2kai tmp[47] = 0x8000 | IDEIO_MULTIPLE_MAX; withdrawn here: the Xe10 ROM's READ MULTIPLE (BANK3@0x9603) consumes 256*M words
        // after ONE interrupt without checking DRQ.
        8'd47: identify_word = 16'h0000;
        // The Xe10's word 49 is 0x0B00 (DMA bit 8, IORDY bit 11); this model is PIO-only.
        8'd49: identify_word = 16'h0200;
        8'd51: identify_word = 16'h0200;
        8'd53: identify_word = 16'h0003;
        8'd54: identify_word = current_cylinders;
        8'd55: identify_word = {12'd0, idp_head_max} + 16'd1;
        8'd56: identify_word = {8'd0, idp_sectors};
        8'd57: identify_word = current_capacity[15:0];
        8'd58: identify_word = current_capacity[31:16];
        // NP2kai tmp[59] = 0x0100 | mulmode.
        8'd59: identify_word = 16'h0000;
        8'd60: identify_word = lba28_capacity[15:0];
        8'd61: identify_word = lba28_capacity[31:16];
        // NP2kai tmp[64] = 0x0003.
        8'd64: identify_word = 16'h0003;
        8'd80: identify_word = 16'h0000;
        // NOP (bit 14) as NP2kai's 0x4200 and the Xe10's 0x7003 (docs/probes/IDE.TXT:72); DEVICE RESET (bit 9) clear as the Xe10's,
        // which aborts 0x08 (docs/probes/IDE.TXT:343).
        8'd82: identify_word = 16'h4000;
        // Word 93: the Xe10 reads 0x4000; NP2kai's 0x407b (cbus/ideio.c:200) is a different device's.
        8'd93: identify_word = 16'h4000;
        8'd217: identify_word = 16'h0001;
        default: identify_word = 16'd0;
      endcase
    end
  endfunction

  reg [ 7:0] chk_sum8;
  wire [15:0] identify_integrity = {8'h00 - chk_sum8 - 8'hA5, 8'hA5};
  wire ident_step = io_rd && io_addr == 16'h0641 && status_reg[3] && data_live &&
                    (xfer_state == X_PIO_IDENT) && (pio_byte[8:1] != 8'd255);
  always @(posedge clk) begin
    if (!rst_n || xfer_state != X_PIO_IDENT) chk_sum8 <= 8'd0;
    else if (ident_step) chk_sum8 <= ((pio_byte == 9'd0) ? 8'd0 : chk_sum8) + chk_word[7:0] + chk_word[15:8];
  end

  always @* begin
    io_dout = 8'hFF;
    if (tf_b2_echo) begin
      io_dout = c432_rd;
    end else if (!aux_port && !bank_has_interface) begin
      // Xe10 float of a bank with no interface: task file 0x0642-0x064E at 0x0E, data 0x0640 at 0xFF, 0x740-0x74A and 0x74C/0x74E at 0x0F.
      case (io_addr)
        16'h0640: io_dout = 8'hFF;
        16'h0642, 16'h0644, 16'h0646, 16'h0648, 16'h064A,
        16'h064C, 16'h064E: io_dout = 8'h0E;
        // Second channel floats at 0x0F, not 0x0E: `0740 0F 0742 0F... 074A 0F` and the 0x74C/0x74E pair ("ATA BLOCK as left by POST/DOS").
        16'h0740, 16'h0742, 16'h0744, 16'h0746, 16'h0748, 16'h074A,
        16'h074C, 16'h074E: io_dout = 8'h0F;
        default: ;
      endcase
    end else if (!aux_port && !sel_live) begin
      if (!idle_mounted && io_addr >= 16'h0640 && io_addr <= 16'h064E) io_dout = 8'hFF;
      else case (io_addr)
        16'h0642: io_dout = idle_error;
        16'h0644: io_dout = idle_sector_count;
        16'h0646: io_dout = idle_sector_number;
        16'h0648: io_dout = idle_cylinder_low;
        16'h064A: io_dout = idle_cylinder_high;
        16'h064C: io_dout = idle_drive_head;
        16'h064E, 16'h074C: io_dout = idle_drive_head[4] ? 8'h00 : ATA_ST_BSY;
        16'h0640, 16'h0641, 16'h0740, 16'h0742, 16'h0744, 16'h0746, 16'h0748, 16'h074A:
          io_dout = 8'h00;
        16'h074E: io_dout = idle_drive_head[4] ? 8'h0F : 8'h00;
        default: ;
      endcase
    end else if (!device_present && io_addr >= 16'h0640 && io_addr <= 16'h064E) begin
      // No drive on the selected channel: NP2kai getidedrv() returns NULL and every task-file handler returns 0xff (ideio_i64e, ideio_i646); QEMU pc98_ide_cmd_read the same.
      io_dout = 8'hFF;
    end else case (io_addr)
      // 0x0430 reads 40 on the Xe10 cold, after 0x0432 <- 00 and <- 01, and after DOS
      // (docs/probes/XUNI-XE10-BOOTC.TXT `p430=40`, XUNI-XE10-XPBANK.TXT, XUNI-XE10-XPIDE.TXT
      // `p430=40,40`); NP2kai and QEMU define bit 6 as slave present, so it is a strap bit here.
      16'h0430: io_dout = 8'h40;
      // 0x0432 reads back masked. docs/probes/KIT1-XE10-IDE1.TXT:4-14 writes 00 01 02 03 2A 80, reads 00 01 00 01 22 00 (80 is the no-op write;
      // KIT1-XE10-IDEPROBE.TXT:15); KIT2-XE10-IDE2.TXT:4-18 writes 04 06 07 10 20 22 23 40, reads 00 00 01 10 20 22 23 FF.
      16'h0432: io_dout = c432_rd;
      // 0x0433 is the interrupt-pending port: bit 0 is bank 0's, 00 for every bank written (KIT1-XE10-IDE1.TXT:4-14), and the IRQ433 row
      // (KIT1-XE10-IDE1.TXT:18) reads 01 until the 0x064E status read; NP2kai's connect flag (ideio_i433) is not the machine.
      // Bit 1 as bank 1's follows qemu-pc98 hw/ide/pc98-ide.c:203 `s->irq_levels & 0x03`, gated by nIEN as hw/ide/core.c:2828.
      16'h0433: io_dout = {6'd0, bank1_intrq, bank0_intrq};
      16'h0435: io_dout = 8'h00;
      // With BSY and DRQ clear, 0x0641 reads 0xFF on the Xe10 (docs/probes/IDE.TXT:21, KIT1-XE10-IDEPROBE.TXT:21, :94 "odd partners 0641/0643 = FF FF"),
      // while NP2kai ideio_r16 and QEMU ide_data_readw return 0; the capture wins. 0x0640 reads changing bytes (06, 50, 51), not reproduced.
      // With the absent device 1 selected 0x0641 reads 0xFF too: docs/probes/XAUTO2-XE10-IDE640.TXT:4 `IDE bank=00 dh=B0 r640=06 r641=FF FF`.
      16'h0640: io_dout = (status_reg[3] && data_dir_in && !slave_sel) ? pio_word[7:0] : 8'h00;
      16'h0641: io_dout = slave_sel ? 8'hFF :
                          (status_reg[3] && data_dir_in) ? pio_word[15:8] :
                          (!status_reg[7] && !status_reg[3]) ? 8'hFF : 8'h00;
      // With the absent device 1 selected, 0x0642-0x064C read 0x0E: docs/probes/XAUTO-XE10-IDEK.TXT UNIT1 `regs=0E0E0E0E0E0E00`,
      // docs/probes/XAUTO2-XE10-IDEKI.TXT U1_* `err=0E`.
      16'h0642: io_dout = slave_sel ? 8'h0E : error_reg;
      16'h0644: io_dout = slave_sel ? 8'h0E : sector_count;
      16'h0646: io_dout = slave_sel ? 8'h0E : sector_number;
      16'h0648: io_dout = slave_sel ? 8'h0E : cylinder_low;
      16'h064A: io_dout = slave_sel ? 8'h0E : cylinder_high;
      16'h064C: io_dout = slave_sel ? 8'h0E : drive_head;
      16'h064E: io_dout = slave_sel ? 8'h00 : status_reg;
      16'h074C: io_dout = slave_sel ? 8'h00 : status_reg;
      // 0x74C reads the idle status 0x50 and 0x74E reads 0x00 with the bank mapped, both 0x0F when it floats (docs/probes/ATA.TXT);
      // with DEV 1 selected 0x0F: docs/probes/KIT1-XE10-IDE1.TXT:16 `IDES dh=A3 da=0F`.
      16'h074E: io_dout = slave_sel ? 8'h0F : 8'h00;
      // Second channel's task file at the live bank reads 0x00 at every even register, 0xFF at odd: docs/probes/IDE.TXT, "task file with 0432=01 (live bank)".
      16'h0740, 16'h0742, 16'h0744, 16'h0746, 16'h0748, 16'h074A: io_dout = 8'h00;
      default:  ;
    endcase
  end

  reg [7:0] dbg_cmd_cnt, dbg_last_cmd, dbg_abort_cnt;
  reg [3:0] dbg_abort_reason;
  assign dbg_cmd = {dbg_abort_cnt, dbg_last_cmd, dbg_cmd_cnt,
                    {4'b0, dbg_abort_reason}};
  assign dbg_lba = {4'd0, current_lba};
  assign dbg_sec = {sector_count, error_reg};

  // Xe10 aborts read STATUS 0x51 (DSC set), not NP2kai's 0x41 (cbus/ideio.c cmdabort): SET FEATURES AA, docs/probes/XAUTO2-XE10-IDEKI.TXT EF_0M;
  // SET MULTIPLE 2-255, docs/probes/XAUTO-XE10-IDEK.TXT SETMULT `st=51 err=04`.
  task automatic abort_command(input [3:0] reason);
    abort_with_status(reason, ATA_ERR_ABRT);
  endtask

  // Xe10 aborts answer ERROR 0x04, STATUS 0x51, Sector Count/Number 01/01: docs/probes/XE10Y-XE10-K3M.TXT:43 (IDENTIFY PACKET DEVICE),
  // docs/probes/XE10Z-XE10.TXT:218 (READ NATIVE MAX). Other aborts leave the task file as it was.
  task automatic abort_measured(input [3:0] reason);
    begin
      abort_with_status(reason, ATA_ERR_ABRT);
      sector_count  <= 8'h01;
      sector_number <= 8'h01;
    end
  endtask

  task automatic abort_with_status(input [3:0] reason, input [7:0] err);
    begin
      dbg_abort_reason <= reason;
      error_reg <= err;
      status_reg <= ATA_READY | ATA_ST_ERR;
      xfer_state <= X_IDLE;
      pio_byte <= 9'd0;
      prefetch_busy  <= 1'b0;
      prefetch_valid <= 1'b0;
      prefetch_error <= prefetch_retire && block_error;
      // BANK3 clears nIEN on the second write of the SRST pair: BANK3@0xF9135 `out 0x74C,0x06`, then @0xF9140 `out 0x74C,0x00`.
      irq_pend <= irq_pend || !irq_disable;
      dbg_abort_cnt <= dbg_abort_cnt + 8'd1;
    end
  endtask

  task automatic begin_block_write(input [27:0] lba, input [8:0] count,
                                   input [7:0] block);
    begin
      current_lba  <= lba;
      sectors_left <= count;
      block_size <= block;
      block_pos  <= 8'd0;
      error_reg  <= 8'd0;
      status_reg <= ATA_READY | ATA_ST_DRQ;
      xfer_state <= X_PIO_WRITE;
      pio_byte   <= 9'd0;
      pio_lo     <= 8'd0;
      active_buf     <= 1'b0;
      prefetch_valid <= 1'b0;
      // NP2kai lowers irq only at the 0x064E status read (ideio_i64e pic_resetirq); its command dispatch never does.
    end
  endtask

  task automatic begin_block_read(input [27:0] lba, input [8:0] count,
                                  input [7:0] block);
    begin
      current_lba <= lba;
      lba_plus1 <= 1'b0;
      block_read <= 1'b1;
      sectors_left <= count;
      block_size <= block;
      block_pos  <= 8'd0;
      status_reg <= ATA_BUSY;
      error_reg <= 8'd0;
      xfer_state <= X_WAIT_BLOCK;
      pio_byte <= 9'd0;
      active_buf     <= 1'b0;
      fill_buf       <= 1'b0;
      prefetch_busy  <= 1'b0;
      prefetch_valid <= 1'b0;
      prefetch_error <= 1'b0;
    end
  endtask

  // NP2kai incsec() (drv->sn++ in LBA mode; the sn/hd/cy carry in CHS mode, cbus/ideio.c) and QEMU ide_set_sector().
  /* verilator lint_off UNUSEDSIGNAL */
  task automatic advance_taskfile(input [27:0] next_lba);
    begin
      if (drive_head[6]) begin
        sector_number <= next_lba[7:0];
        cylinder_low  <= next_lba[15:8];
        cylinder_high <= next_lba[23:16];
        drive_head    <= {drive_head[7:4], next_lba[27:24]};
      end else if (sector_number >= idp_sectors) begin
        sector_number <= 8'd1;
        if (drive_head[3:0] >= idp_head_max) begin
          drive_head[3:0] <= 4'd0;
          if (cylinder_low == 8'hFF) begin
            cylinder_low  <= 8'h00;
            cylinder_high <= cylinder_high + 8'd1;
          end else cylinder_low <= cylinder_low + 8'd1;
        end else drive_head[3:0] <= drive_head[3:0] + 4'd1;
      end else sector_number <= sector_number + 8'd1;
    end
  endtask
  /* verilator lint_on UNUSEDSIGNAL */

  task automatic command_write(input [7:0] cmdw_b);
    begin
      if ((status_reg[7] ||
           (xfer_state != X_IDLE && !(pio_phase && cmdw_b != 8'h00))) &&
          !block_done_retire_now && !(busy_replace && cmdw_b != 8'h00)) begin
        ;
      end else if (!device_present) begin
        status_reg <= 8'd0;
        irq_pend <= 1'b0;
      end else if (slave_ignores(cmdw_b)) begin
        ;
      end else begin
        // NP2kai ideio_o64e dispatches a command against the drive whatever it was doing (cbus/ideio.c).
        if (takeover_defer || busy_replace) begin
          status_reg    <= ATA_BUSY;
          xfer_state    <= X_DRAIN;
          cmd_pend      <= 1'b1;
          cmd_pend_byte <= cmdw_b;
        end else dispatch_command(cmdw_b);
      end
    end
  endtask

  task automatic dispatch_command(input [7:0] cmd);
    begin
      xfer_state <= X_IDLE;
      case (cmd)
        8'h20, 8'h21: begin  // READ SECTORS (with/without retry)
          // NP2kai `case 0x20: case 0x21:` share one readsec (cbus/ideio.c:902-912). The IDE option ROM's command byte is
          // `(flags & 0xF7) | table[class]` (BANK3 file 0x1085-0x10A9), flags bit 0 from INT 1Bh fn bit 5 (BANK3 file 0x03B0-0x03B8): without-retry arrives as 0x21.
          // A first sector past the capacity ends ERROR 0x10 (IDNF), STATUS 0x51, INTRQ: docs/probes/XAUTO2-XE10-IDEKI.TXT RNX_0M, RNX_0S.
          if (!drive_head[6] && !chs_valid)
            abort_command(4'd2);
          else if (start_past_end)
            abort_with_status(4'd10, ATA_ERR_IDNF);
          else if (!range_ok)
            abort_command(4'd2);
          else
            begin_block_read(requested_lba, data_count, 8'd1);
        end
        8'h91: begin  // INITIALIZE DEVICE PARAMETERS
          if (sector_count == 8'd0)
            abort_command(4'd3);
          else begin
            idp_head_max <= drive_head[3:0];
            idp_sectors  <= sector_count;
            error_reg <= 8'd0;
            status_reg <= ATA_READY;
            irq_pend <= irq_pend || !irq_disable;
          end
        end
        8'hC4: begin  // READ MULTIPLE
          if ((!drive_head[6] && !chs_valid) ||
              !range_ok)
            abort_command(4'd2);
          else
            begin_block_read(requested_lba, data_count, set_multiple);
        end
        8'hC6: begin  // SET MULTIPLE MODE
          // NP2kai accepts exactly 2, 4, 8, 16, 32, 64 and 128 and aborts anything else.
          if (sector_count == 8'd2 || sector_count == 8'd4 ||
              sector_count == 8'd8 || sector_count == 8'd16 ||
              sector_count == 8'd32 || sector_count == 8'd64 ||
              sector_count == 8'd128) begin
            set_multiple <= sector_count;
            error_reg    <= 8'd0;
            status_reg   <= ATA_READY;
            irq_pend      <= irq_pend || !irq_disable;
          end else abort_command(4'd5);
        end
        8'hEC: begin  // IDENTIFY DEVICE
          // Sector count reads 00 while the page is presented and FF once taken: docs/probes/XE10Y-XE10-K3M.TXT:42
          // (`tf1=00.00.A5...`, `tf2=00.FF.A5...`). NP2kai leaves the count alone; the capture wins.
          sector_count <= 8'h00;
          error_reg <= 8'd0;
          xfer_state <= X_PIO_IDENT;
          pio_byte <= 9'd0;
          sectors_left <= 9'd1;
          if (geo_busy) status_reg <= ATA_BUSY;
          else begin
            status_reg <= ATA_READY | ATA_ST_DRQ;
            irq_pend <= irq_pend || !irq_disable;
          end
        end
        // The PC-98 IDE BIOS polls for exactly READY|DSC (0x50) after IDLE IMMEDIATE; NP2kai and QEMU complete these successfully.
        8'hE0, 8'hE1: begin
          error_reg  <= 8'd0;
          status_reg <= ATA_READY;
          irq_pend    <= irq_pend || !irq_disable;
        end
        // READ NATIVE MAX ADDRESS aborts (no HPA feature set, word 82 bit 10 clear): ERROR 04, STATUS 51, Sector Count/Number 01/01 on the Xe10,
        // docs/probes/XE10Z-XE10.TXT:217-219. NP2kai answers with the sector count (ideio.c:1162-1173, sn = totals & 0xff).
        8'hF8: abort_measured(4'd9);
        // IDENTIFY PACKET DEVICE aborts: docs/probes/XE10Y-XE10-K3M.TXT:43 (`IDENT cmd=A1 ... tf1=04.01.01.3C.C3.A0.51`).
        8'hA1: abort_measured(4'd8);
        // READ BUFFER: one 256-word block with INTRQ, then STATUS 50, ERROR 00 on the Xe10 (docs/probes/XAUTO-XE10-IDEK.TXT ABT_E4
        // `st=50 err=00 blk=1 words=256 ... seq=0D0@7,158@12,050@60`); the words are the sector buffer's (ATA-3 READ BUFFER).
        8'hE4: begin
          error_reg  <= 8'd0;
          status_reg <= ATA_READY | ATA_ST_DRQ;
          xfer_state <= X_PIO_RBUF;
          pio_byte   <= 9'd0;
          irq_pend   <= irq_pend || !irq_disable;
        end
        8'h00: ;  // NOP: NP2kai `case 0x00:` is an empty break (cbus/ideio.c).
        8'h40, 8'h41: begin  // READ VERIFY (with/without retry)
          // READ VERIFY: NP2kai clears BSY and raises the interrupt with no error; QEMU routes it to cmd_verify.
          status_reg <= ATA_READY;
          irq_pend    <= irq_pend || !irq_disable;
        end
        8'hE5: begin  // CHECK POWER MODE
          sector_count <= 8'hFF;
          error_reg    <= 8'd0;
          status_reg   <= ATA_READY;
          irq_pend      <= irq_pend || !irq_disable;
        end
        8'h08: begin  // DEVICE RESET
          // DEVICE RESET aborts: ERROR 04, STATUS 51 (docs/probes/IDE.TXT:343, tools/hwprobe/ideprobe/ideprobe.s:826).
          error_reg     <= ATA_ERR_ABRT;
          sector_count  <= 8'd1;
          sector_number <= 8'd1;
          cylinder_low  <= 8'd0;
          cylinder_high <= 8'd0;
          status_reg    <= (device_present ? ATA_READY : 8'd0) | ATA_ST_ERR;
          xfer_state    <= X_IDLE;
          irq_pend       <= irq_pend || !irq_disable;
        end
        8'h90: begin  // EXECUTE DEVICE DIAGNOSTIC
          // The Xe10 reads ERROR 01, SC/SN 01/01, cylinder 00/00, drive/head 00 and raises INTRQ (docs/probes/XAUTO-XE10-IDEK.TXT DIAG
          // `regs=01010100000050`, `seq=0D0@7,050@208,150@215`); ATA/ATAPI-4 gives the signature Device/Head 00h.
          error_reg     <= 8'h01;
          sector_count  <= 8'd1;
          sector_number <= 8'd1;
          cylinder_low  <= 8'd0;
          cylinder_high <= 8'd0;
          drive_head    <= 8'h00;
          status_reg    <= ATA_READY;
          irq_pend       <= irq_pend || !irq_disable;
        end
        8'h10, 8'h11, 8'h12, 8'h13, 8'h14, 8'h15, 8'h16, 8'h17,
        8'h18, 8'h19, 8'h1A, 8'h1B, 8'h1C, 8'h1D, 8'h1E, 8'h1F: begin
          cylinder_low  <= 8'd0;
          cylinder_high <= 8'd0;
          error_reg     <= 8'd0;
          status_reg    <= ATA_READY;
          irq_pend       <= irq_pend || !irq_disable;
        end
        // SET FEATURES AA (read look-ahead, IDENTIFY word 82 bit 6 clear) aborts: docs/probes/XAUTO2-XE10-IDEKI.TXT EF_0M.
        8'hEF: begin
          if (features_reg == 8'hAA) abort_command(4'd6);
          else begin
            error_reg  <= 8'd0;
            status_reg <= ATA_READY;
            irq_pend    <= irq_pend || !irq_disable;
          end
        end
        8'hE7: begin  // FLUSH CACHE
          error_reg <= 8'd0;
          status_reg <= ATA_READY;
          irq_pend <= irq_pend || !irq_disable;
        end
        8'h30, 8'h31: begin  // WRITE SECTORS (with/without retry)
          // NP2kai `case 0x30: case 0x31:` share one writeinit (cbus/ideio.c:914-923).
          if (act_readonly || (!drive_head[6] && !chs_valid) ||
              !range_ok)
            abort_command(4'd7);
          else
            begin_block_write(requested_lba, data_count, 8'd1);
        end
        8'hC5: begin  // WRITE MULTIPLE
          // WRITE MULTIPLE: NP2kai `0xc5` -> writeinit.
          if (act_readonly || (!drive_head[6] && !chs_valid) ||
              !range_ok)
            abort_command(4'd7);
          else
            begin_block_write(requested_lba, data_count, set_multiple);
        end
        default: abort_command(4'd8);
      endcase
    end
  endtask

  always @(posedge clk) begin
    if (!rst_n) begin
      xfer_state     <= X_IDLE;
      // The PC-98 disk BIOS treats ERROR 0x01 (AMNF) after the power-on diagnostic as a usable drive.
      error_reg      <= 8'h01;
      features_reg   <= 8'd0;
      sector_count   <= 8'd1;
      sector_number  <= 8'd1;
      cylinder_low   <= 8'd0;
      cylinder_high  <= 8'd0;
      drive_head     <= 8'hA0;
      status_reg     <= ATA_READY;
      channel_reg    <= 8'd0;
      irq_disable    <= 1'b0;
      soft_reset     <= 1'b0;
      pio_byte       <= 9'd0;
      sectors_left   <= 9'd0;
      current_lba    <= 28'd0;
      div_sq          <= capacity;
      div_remainder   <= 13'd0;
      div_count       <= 5'd0;
      div_pass        <= 1'b0;
      default_cylinders <= 16'd0;
      current_cylinders <= 16'd0;
      current_capacity  <= 32'd0;
      idp_head_max <= 4'd7;
      idp_sectors  <= 8'd17;
      // NP2kai devinit leaves mulmode at IDEIO_MULTIPLE_MAX (128), the value IDENTIFY word 59 reports.
      set_multiple <= 8'd128;
      block_size   <= 8'd1;
      block_pos    <= 8'd0;
      block_read     <= 1'b0;
      block_write    <= 1'b0;
      lba_plus1      <= 1'b0;
      pio_lo         <= 8'd0;
      active_buf     <= 1'b0;
      fill_buf       <= 1'b0;
      prefetch_busy  <= 1'b0;
      prefetch_valid <= 1'b0;
      prefetch_error <= 1'b0;
      cmd_pend       <= 1'b0;
      cmd_pend_byte  <= 8'd0;
      cmd_hold       <= 1'b0;
      cmd_hold_byte  <= 8'd0;
      cmd_hold_cnt   <= 2'd0;
      irq_pend       <= 1'b0;
      dbg_cmd_cnt    <= 8'd0;
      dbg_last_cmd   <= 8'd0;
      dbg_abort_cnt  <= 8'd0;
      mounted_seen   <= mounted;
      mounted1_seen  <= mounted1;
      act_bank           <= 1'b0;
      idle_status        <= ATA_READY;
      idle_error         <= 8'h01;
      idle_sector_count  <= 8'd1;
      idle_sector_number <= 8'd1;
      idle_cylinder_low  <= 8'd0;
      idle_cylinder_high <= 8'd0;
      idle_drive_head    <= 8'hA0;
      idle_irq           <= 1'b0;
      idle_nien          <= 1'b0;
      idle_srst          <= 1'b0;
      idle_idp_head_max  <= 4'd7;
      idle_idp_sectors   <= 8'd17;
      idle_set_multiple  <= 8'd128;
    end else begin
      block_read <= 1'b0;
      block_write <= 1'b0;

      // NP2kai ideio_i64e calls pic_resetirq only inside its `if (drv)` arm and returns 0xff otherwise (cbus/ideio.c:1421-1442),
      // and only under `if (!(drv->ctrl & IDECTRL_NIEN))`.
      if (io_rd && io_addr == 16'h064E && live_if && !irq_disable) irq_pend <= 1'b0;
      // A read of ERROR does not clear STATUS.ERR: after DEVICE RESET ERROR is 04 and status stays 51, docs/probes/IDE.TXT:343,349;
      // tools/hwprobe/ideprobe sec_diag/sec_irq. NP2kai ideio_i642 clears it (`drv->status &= ~IDESTAT_ERR;`); QEMU does not.

      // The PC-98 disk BIOS accepts the unit after SRST only if 0x0642 reads 0x01 (BANK3@0xF9170-0xF9176; pre-SRST probe BANK3@0xF8D76-0xF8D7D).
      if (!swap_now) begin
        mounted_seen <= mounted;
        if (mounted != mounted_seen) begin
          if (!act_bank) begin
            if (xfer_state == X_IDLE) begin
              status_reg <= mounted ? ATA_READY : 8'd0;
              error_reg  <= mounted ? 8'h01 : 8'd0;
            end
          end else begin
            idle_status <= mounted ? ATA_READY : 8'd0;
            idle_error  <= mounted ? 8'h01 : 8'd0;
          end
        end
        mounted1_seen <= mounted1;
        if (mounted1 != mounted1_seen) begin
          if (act_bank) begin
            if (xfer_state == X_IDLE) begin
              status_reg <= mounted1 ? ATA_READY : 8'd0;
              error_reg  <= mounted1 ? 8'h01 : 8'd0;
            end
          end else begin
            idle_status <= mounted1 ? ATA_READY : 8'd0;
            idle_error  <= mounted1 ? 8'h01 : 8'd0;
          end
        end
      end

      div_sq        <= {div_sq[30:0], div_ge};
      div_remainder <= div_remainder_next;
      if (div_count == 5'd31) begin
        div_pass      <= ~div_pass;
        div_sq        <= act_capacity;
        div_remainder <= 13'd0;
        if (div_pass)
          default_cylinders <= (|div_quotient_next[31:16]) ? 16'hFFFF : div_quotient_next[15:0];
        else begin
          current_cylinders <= (|div_quotient_next[31:16]) ? 16'hFFFF : div_quotient_next[15:0];
          // Words 57-58 are words 54 x 55 x 56 (NP2kai ideio.c `size = (FILELEN)tmp[54] * tmp[55] * tmp[56]; tmp[57] = (UINT16)size;`).
          current_capacity  <= (|div_quotient_next[31:16]) ? ({idp_stride, 16'd0} - {16'd0, idp_stride})
                                                          : act_capacity - {19'd0, div_remainder_next};
        end
      end
      div_count <= div_count + 5'd1;

      if (xfer_state == X_DRAIN && block_done) begin
        prefetch_busy  <= 1'b0;
        prefetch_valid <= 1'b0;
        prefetch_error <= 1'b0;
        cmd_pend       <= 1'b0;
        if (cmd_pend && !srst_wr_now) dispatch_command(cmd_pend_byte);
        else begin
          xfer_state <= X_IDLE;
          status_reg <= device_present ? ATA_READY : 8'd0;
        end
      end

      if (prefetch_retire && !last_word_take) begin
        prefetch_busy  <= 1'b0;
        prefetch_valid <= 1'b1;
        prefetch_error <= block_error;
      end

      if (xfer_state == X_WAIT_BLOCK && block_done) begin
        if (block_error) abort_command(4'd1);
        else begin
          active_buf <= fill_buf;
          fill_buf   <= ~fill_buf;
          status_reg <= ATA_READY | ATA_ST_DRQ;
          xfer_state <= X_PIO_READ;
          pio_byte   <= 9'd0;
          // NP2kai readsec raises the interrupt only while its in-block counter is zero and never lowers it.
          if (block_pos == 8'd0) irq_pend <= irq_pend || !irq_disable;
          block_pos  <= block_step(block_pos, block_size);
          prefetch_busy  <= 1'b0;
          prefetch_valid <= 1'b0;
          if (sectors_left > 9'd1 && !command_takeover) begin
            lba_plus1     <= 1'b1;
            block_read    <= 1'b1;
            prefetch_busy <= 1'b1;
          end
        end
      end

      if (xfer_state == X_PIO_IDENT && status_reg[7] && !geo_busy &&
          !(io_wr && live_if && (io_addr == 16'h074C))) begin
        status_reg <= ATA_READY | ATA_ST_DRQ;
        irq_pend   <= irq_pend || !irq_disable;
      end

      if (io_wr && io_addr == 16'h0640 && data_live) pio_lo <= io_din;

      if (io_wr && io_addr == 16'h0641 && status_reg[3] && data_live &&
          xfer_state == X_PIO_WRITE) begin
        if (pio_byte == 9'd510) begin
          pio_byte    <= 9'd0;
          lba_plus1   <= 1'b0;
          block_write <= 1'b1;
          status_reg  <= ATA_ST_BSY;
          xfer_state  <= X_WAIT_WRITE;
          // NP2kai never lowers irq outside the 0x064E ack.
        end else pio_byte <= pio_byte + 9'd2;
      end

      if (xfer_state == X_WAIT_WRITE && block_done) begin
        if (block_error) abort_command(4'd1);
        else if (sectors_left <= 9'd1) begin
          status_reg   <= ATA_READY;
          xfer_state   <= X_IDLE;
          sector_count <= 8'd0;
          // NP2kai's final sector always interrupts, even a partial block (`ideio_w16`: `if (sc) writesec() else setintr()`).
          irq_pend      <= irq_pend || !irq_disable;
          advance_taskfile(current_lba + 28'd1);
        end else begin
          sector_count <= sector_count - 8'd1;
          current_lba  <= current_lba + 28'd1;
          sectors_left <= sectors_left - 9'd1;
          status_reg   <= ATA_READY | ATA_ST_DRQ;
          xfer_state   <= X_PIO_WRITE;
          pio_byte     <= 9'd0;
          block_pos    <= write_pos_next;
          if (write_pos_next == 8'd0) irq_pend <= irq_pend || !irq_disable;
          advance_taskfile(current_lba + 28'd1);
        end
      end

      if (io_rd && io_addr == 16'h0641 && status_reg[3] && data_live &&
          ((xfer_state == X_PIO_READ) || (xfer_state == X_PIO_IDENT) ||
           (xfer_state == X_PIO_RBUF))) begin
        if (pio_byte == 9'd510) begin
          pio_byte <= 9'd0;
          if (xfer_state != X_PIO_READ || sectors_left <= 9'd1) begin
            status_reg <= ATA_READY;
            xfer_state <= X_IDLE;
            // NP2kai ideio_r16 `drv->sc--` for 0x20/0x21/0x24/0xC4/0x29. After IDENTIFY's page the Xe10's count reads FF
            // (docs/probes/XE10Y-XE10-K3M.TXT:42 `tf2=00.FF`); NP2kai leaves it alone there.
            if (xfer_state == X_PIO_READ) sector_count <= 8'd0;
            else if (xfer_state == X_PIO_IDENT) sector_count <= sector_count - 8'd1;
            // NP2kai does not lower the data-phase interrupt at the last word: readsec's setintr stays pending until a 0x064E read (ideio_i64e).
            if (xfer_state == X_PIO_READ) advance_taskfile(current_lba + 28'd1);
          end else if (prefetch_valid || last_word_take) begin
            if (prefetch_error || (last_word_take && block_error))
              abort_command(4'd1);
            else begin
              active_buf     <= fill_buf;
              fill_buf       <= ~fill_buf;
              prefetch_valid <= 1'b0;
              prefetch_busy  <= 1'b0;
              prefetch_error <= block_error;
              sector_count   <= sector_count - 8'd1;
              current_lba    <= current_lba + 28'd1;
              sectors_left   <= sectors_left - 9'd1;
              status_reg     <= ATA_READY | ATA_ST_DRQ;
              if (block_pos == 8'd0) irq_pend <= irq_pend || !irq_disable;
              block_pos      <= block_step(block_pos, block_size);
              advance_taskfile(current_lba + 28'd1);
              if (sectors_left > 9'd2) begin
                lba_plus1     <= 1'b1;
                block_read    <= 1'b1;
                prefetch_busy <= 1'b1;
              end
            end
          end else begin
            sector_count <= sector_count - 8'd1;
            current_lba  <= current_lba + 28'd1;
            sectors_left <= sectors_left - 9'd1;
            status_reg   <= ATA_BUSY;
            xfer_state   <= X_WAIT_BLOCK;
            advance_taskfile(current_lba + 28'd1);
          end
        end else pio_byte <= pio_byte + 9'd2;
      end

      if (io_wr) begin
        if (!live_if &&
            !(io_addr == 16'h0430 || io_addr == 16'h0432 ||
              io_addr == 16'h0433)) begin
          ;
        end else case (io_addr)
          16'h0430: ;
          16'h0432: begin
            // A write with bit 7 set is a no-op: NP2kai `ideio_o430` `if (!(dat & 0x80))`, QEMU `pc98_ide_chsel_write`. The ROM's `out 0x432,0x80`
            // sites are save/restore brackets; its bank writes are `(slot & 0x0E) >> 1`.
            if (!io_din[7]) begin
              channel_reg <= io_din;
              // BANK3's ISR latches {ERROR,STATUS} around a bank write and classifies from it (BANK3 file offsets 0x1A1C-0x1A27, 0x906F-0x907C, 0x0A53);
              // QEMU's pc98-ide does not touch IDE status on a bank write.
            end
          end
          // 0x433 is read-only on real hardware: QEMU states the Xa7 BIOS writes 0x01 after reading status and a no-op matches; NP2kai's write handler is empty.
              16'h0433: ;
          16'h0642: features_reg <= io_din;
          16'h0644: sector_count <= io_din;
          16'h0646: sector_number <= io_din;
          16'h0648: cylinder_low <= io_din;
          16'h064A: cylinder_high <= io_din;
          16'h064C: begin
            drive_head <= io_din;
            // A device/head write leaves STATUS alone: docs/probes/IDE.TXT:349 "pre/final status = 51 58" after `out 0x064C,0xA0`; NP2kai ideio_o64c only latches dr/hd.
          end
          16'h064E: begin
            dbg_cmd_cnt  <= dbg_cmd_cnt + 8'd1;
            dbg_last_cmd <= io_din;
            if (!media_cmd(io_din)) command_write(io_din);
          end
          16'h074C: begin
            irq_disable <= io_din[1];
            soft_reset  <= io_din[2];
            if (srst_wr_now) cmd_pend <= 1'b0;
            if (io_din[2]) begin
              // SRST: NP2kai ideio_o74c clears status and error for both drives on the set edge (cbus/ideio.c); QEMU ide_ctrl_write resets the bus.
              error_reg <= 8'd0;
              if (block_in_flight && !block_done_retired) begin
                status_reg <= ATA_ST_BSY;
                xfer_state <= X_DRAIN;
              end else begin
                status_reg <= 8'd0;
                xfer_state <= X_IDLE;
              end
              irq_pend <= 1'b0;
            end else if (soft_reset) begin
              // Post-diagnostic signature: ERROR 0x01, task file back to CHS 0/0/1, as NP2kai drvreset().
              error_reg     <= 8'h01;
              sector_count  <= 8'd1;
              sector_number <= 8'd1;
              cylinder_low  <= 8'd0;
              cylinder_high <= 8'd0;
              // NP2kai drvreset reloads hd = 0 but leaves the high nibble alone.
              drive_head[3:0] <= 4'd0;
              pio_byte <= 9'd0;
              irq_pend <= 1'b0;
              if (block_in_flight && !block_done_retired) begin
                status_reg <= ATA_ST_BSY;
                xfer_state <= X_DRAIN;
              end else begin
                status_reg <= device_present ? ATA_READY : 8'd0;
                xfer_state <= X_IDLE;
              end
            end
          end
          16'h074E: ;
          default:  ;
        endcase
      end

      if (cmdw_fire) command_write(cmd_hold_byte);
      if (cmd_hold_set) begin
        cmd_hold      <= 1'b1;
        cmd_hold_byte <= io_din;
        cmd_hold_cnt  <= 2'(MEDIA_WAIT - 1);
      end else if (cmd_hold) begin
        if (srst_wr_now || (cmd_hold_cnt == 2'd0)) cmd_hold <= 1'b0;
        else cmd_hold_cnt <= cmd_hold_cnt - 2'd1;
      end

      if (swap_now) begin
        act_bank           <= bank_eff_next;
        status_reg         <= idle_status;         idle_status        <= status_reg;
        error_reg          <= idle_error;          idle_error         <= error_reg;
        sector_count       <= idle_sector_count;   idle_sector_count  <= sector_count;
        sector_number      <= idle_sector_number;  idle_sector_number <= sector_number;
        cylinder_low       <= idle_cylinder_low;   idle_cylinder_low  <= cylinder_low;
        cylinder_high      <= idle_cylinder_high;  idle_cylinder_high <= cylinder_high;
        drive_head         <= idle_drive_head;     idle_drive_head    <= drive_head;
        irq_pend           <= idle_irq;            idle_irq           <= irq_pend;
        irq_disable        <= idle_nien;           idle_nien          <= irq_disable;
        soft_reset         <= idle_srst;           idle_srst          <= soft_reset;
        idp_head_max       <= idle_idp_head_max;   idle_idp_head_max  <= idp_head_max;
        idp_sectors        <= idle_idp_sectors;    idle_idp_sectors   <= idp_sectors;
        set_multiple       <= idle_set_multiple;   idle_set_multiple  <= set_multiple;
      end
    end
  end

  // synthesis translate_off
  initial
    if (MEDIA_WAIT < 1 || MEDIA_WAIT > 4)
      $fatal(1, "pc9821_ata: MEDIA_WAIT %0d (from CHS_DEPTH %0d, ROOM_DEPTH %0d, LANE_GAP %0d) is outside 1..4",
             MEDIA_WAIT, CHS_DEPTH, ROOM_DEPTH, LANE_GAP);
  always @(posedge clk)
    if (rst_n && cmd_hold && ((io_wr && live_if && !cmd_hold_set &&
                               (((io_addr[15:4] == 12'h064) && (!io_addr[0] || io_addr == 16'h0641)) ||
                                io_addr == 16'h0432 || io_addr == 16'h074C)) ||
                              swap_now))
      $error("pc9821_ata: an I/O write or a bank exchange inside a held media command's wait");
  always @(posedge clk)
    if (rst_n && swap_now && live_if && (io_rd || io_wr) && !aux_port)
      $error("pc9821_ata: a task-file access reached the live context in an exchange cycle");
  always @(posedge clk)
    if (rst_n && cmd_pend && (xfer_state != X_DRAIN))
      $error("pc9821_ata: a deferred command outside X_DRAIN");
  // synthesis translate_on

  assign xfer = block_in_flight;

  assign dbg_state = {device_present, mounted, channel_reg[0],
                      xfer_state, status_reg[7], status_reg[3]};

endmodule
`default_nettype wire
