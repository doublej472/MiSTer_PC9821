// The PC-98 IDE hard disk: the task file, the PIO commands and the bank select. The reference is NP2kai cbus/ideio.c;
// where the Xe10 differs, the capture is cited.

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
  // A command in progress reads 0xD0 (docs/probes/XAUTO2-XE10-IDEKI.TXT RD_0M, RD_0S, EC_0M), one that replaces a
  // READ too (docs/probes/XAUTO-XE10-IDEK.TXT C2B_EC, C2D_EC).
  localparam [7:0] ATA_BUSY = ATA_ST_BSY | ATA_READY;

  localparam [2:0] X_IDLE = 3'd0, X_WAIT_BLOCK = 3'd1, X_PIO_IDENT = 3'd2,
                   X_PIO_READ = 3'd3, X_PIO_WRITE = 3'd4, X_WAIT_WRITE = 3'd5,
                   X_DRAIN = 3'd6, X_PIO_RBUF = 3'd7;

  // READ MULTIPLE interrupts once per block (NP2kai readsec).
  reg [6:0] set_multiple_m;
  reg [6:0] block_pos;
  reg [6:0] block_mask;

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
  // 0x0432 bit 0 selects the bank (QEMU `cur_bus = &bus[val & 1]`). Banks 0x02/0x03 read status 00/04 on the Xe10
  // (docs/probes/KIT1-XE10-IDE1.TXT:8,10), not modelled. An access to an absent drive is dropped (NP2kai getidedrv(),
  // cbus/ideio.c:50-60). The IDE ROM accepts a disk at either master (BANK3@0x0A96, 0x0DC0-0x0DFB).
  wire bank_has_interface = !channel_reg[0] || mounted1;
  // The IDE ROM runs one command to completion, so one engine serves both banks.
  reg  act_bank;
  wire sel_live = (channel_reg[0] == act_bank);
  wire live_if  = bank_has_interface && sel_live;
  wire c432_wr  = io_wr && (io_addr == 16'h0432) && !io_din[7];
  // Bit 6 set reads FF (docs/probes/KIT2-XE10-IDE2.TXT:18; only w=40 measured).
  wire [7:0] c432_rd = channel_reg[6] ? 8'hFF :
                       {2'b00, channel_reg[5:4], 2'b00, channel_reg[1] & channel_reg[5], channel_reg[0]};
  // Bit 2 set: the task file reads back the 0x0432 byte (docs/probes/KIT2-XE10-IDE2.TXT:4-8). The data port and
  // writes are unmeasured. NECCDD.SYS writes 01 before its first access.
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
  reg  [7:0] idle_idp_sectors;
  reg  [6:0] idle_set_multiple_m;
  wire        act_mounted  = act_bank ? mounted1  : mounted;
  wire        idle_mounted = act_bank ? mounted   : mounted1;
  wire [31:0] act_capacity = act_bank ? capacity1 : capacity;
  // The largest LBA28 capacity (ATA/ATAPI-6).
  wire [31:0] lba28_capacity = (|act_capacity[31:28]) ? 32'h0FFF_FFFF : act_capacity;
  wire        act_readonly = act_bank ? readonly1 : readonly;
  // Absent device 1: STATUS reads 0x00 and only EXECUTE DEVICE DIAGNOSTIC runs (ATA-3 r6 s.9.5.1).
  wire        slave_sel     = drive_head[4];
  // Its data port is dropped too (NP2kai ideio.c:1503-1515, :1584-1595).
  wire        data_live     = live_if && !slave_sel;
  function automatic slave_ignores(input [7:0] cmd);
    slave_ignores = drive_head[4] && (cmd != 8'h90);
  endfunction
  reg irq_disable;
  // With nIEN set, an interrupt is not raised and a status read does not acknowledge one (NP2kai setintr,
  // ideio_i64e).
  reg irq_pend;
  // Both banks share IRQ9 (NP2kai setintr; MAME pc9801.cpp ideirq INPUT_MERGER_ANY_HIGH).
  assign irq = (irq_pend && !irq_disable) || (idle_irq && !idle_nien);
  wire live_intrq  = irq_pend && !irq_disable;
  wire idle_intrq  = idle_irq && !idle_nien;
  wire bank0_intrq = act_bank ? idle_intrq : live_intrq;
  wire bank1_intrq = act_bank ? live_intrq : idle_intrq;
  reg soft_reset;
  reg [7:0] pio_widx;
  wire [8:0] pio_byte = {pio_widx, 1'b0};
  reg [8:0] sectors_left;
  reg [27:0] current_lba;
  reg        lba_plus1;
  assign block_lba = {4'd0, current_lba + {27'd0, lba_plus1}};

  reg active_buf, fill_buf;
  reg prefetch_busy, prefetch_valid, prefetch_error;

  // IDENTIFY geometry, from the 7,880,544-sector drive in docs/probes/IDE.TXT: factory words 1/3/4/6 = 1E8A 0010 7E00
  // 003F, current 54-58 = E259 0008 0011 and 00783F48, 60-61 = 00783F60. NP2kai puts the host geometry in words
  // 1/3/6.
  reg [27:0] div_sq;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [12:0] div_remainder;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [4:0]  div_count;
  reg        div_pass;
  reg [15:0] default_cylinders;
  reg [15:0] current_cylinders;
  wire [27:0] current_capacity;
  // INITIALIZE DEVICE PARAMETERS sets the host geometry (NP2kai, QEMU cmd_init_drive_params).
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

  // NP2kai readsec interrupts while its counter is 0, then advances it.
  function automatic [6:0] block_step(input [6:0] pos, input [6:0] mask);
    begin
      block_step = (pos + 7'd1) & mask;
    end
  endfunction

  // NP2kai writesec advances its counter, then tests it.
  wire [6:0] write_pos_next = block_step(block_pos, block_mask);

  always @(posedge clk) if (buf_wr_en) sector_buf[buf_wr_addr] <= buf_wr_data;

  // The host reads a write's data after it has latched sd_wr, whatever sd_wr does then
  // (sys/hps_io.sv:456 `io_dout <= sd_buff_din[sdn_ack];`).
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

  // A data read counts only in a read phase (NP2kai ideio_r16, QEMU ide_data_readw).
  wire data_dir_in = (xfer_state == X_PIO_READ) || (xfer_state == X_PIO_IDENT) || (xfer_state == X_PIO_RBUF);

  wire aux_port = (io_addr == 16'h0430) || (io_addr == 16'h0432) ||
                  (io_addr == 16'h0433) || (io_addr == 16'h0435);
  wire device_present = act_mounted && live_if;
  wire [27:0] lba28 = {drive_head[3:0], cylinder_high, cylinder_low, sector_number};
  // At most 16 heads of 255 sectors.
  reg [11:0] idp_stride;
  always @(posedge clk) begin
    if (!rst_n)
      idp_stride <= 12'd136;
    else
      idp_stride <= 12'(({8'd0, idp_head_max} + 12'd1) * {4'd0, idp_sectors});
  end
  wire [12:0] div_divisor = div_pass ? 13'd1008 : {1'b0, idp_stride};
  wire [12:0] div_trial = {div_remainder[11:0], div_sq[27]};
  wire [13:0] div_dif   = {1'b0, div_trial} - {1'b0, div_divisor};
  wire        div_ge    = !div_dif[13];
  wire [12:0] div_remainder_next = div_ge ? div_dif[12:0] : div_trial;
  wire [27:0] div_quotient_next = {div_sq[26:0], div_ge};
  // Words 57-58 = words 54 x 55 x 56 (NP2kai): registered 16x12 DSP multiply (max 65535*4080 < 2^28).
  wire cur_cap_chk = io_rd && (io_addr == 16'h0641) && status_reg[3] && data_live &&
                     (xfer_state == X_PIO_IDENT) &&
                     ((pio_byte[8:1] == 8'd57) || (pio_byte[8:1] == 8'd58));
  pc9821_static_stage #(.W(28), .DEPTH(1)) u_cur_cap (
      .clk(clk), .d(28'(current_cylinders * idp_stride)),
      .q(current_capacity), .chk_en(cur_cap_chk));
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
      else if ((div_count == 5'd0) && (geo_laps != 2'd0)) geo_laps <= geo_laps - 2'd1;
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
  wire last_word_take = io_rd && (io_addr == 16'h0641) && status_reg[3] && data_live &&
                        (xfer_state == X_PIO_READ) && (pio_byte == 9'd510) &&
                        (sectors_left > 9'd1) && prefetch_retire;

  // A command written during a data phase runs and restarts the buffer, NOP excepted (NP2kai ideio_o64e).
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

  localparam integer CHS_DEPTH  = 1;
  localparam integer ROOM_DEPTH = 1;
  localparam integer LANE_GAP   = 2;
  localparam integer MEDIA_WAIT = 1 + CHS_DEPTH + ROOM_DEPTH - LANE_GAP;
  function automatic media_cmd(input [7:0] c);
    media_cmd = (c == 8'h20) || (c == 8'h21) || (c == 8'h30) || (c == 8'h31) ||
                (c == 8'hC4) || (c == 8'hC5);
  endfunction
  // A command written during a READ replaces it once the sector in flight is in (docs/probes/XAUTO-XE10-IDEK.TXT
  // C2B_EC, C2B_91).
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

  function automatic [15:0] identify_const(input [7:0] index);
    begin
      case (index)
        8'd0: identify_const = 16'h044A;
        8'd3: identify_const = 16'h0010;
        8'd4: identify_const = 16'h7E00;
        8'd5: identify_const = 16'h0200;
        8'd6: identify_const = 16'h003F;
        // Model and serial are NP2kai's (cbus/ideio.c:65-66, :100-106).
        8'd10: identify_const = 16'h3832;
        8'd11: identify_const = 16'h3439;
        8'd12: identify_const = 16'h3139;
        8'd13: identify_const = 16'h3334;
        8'd14: identify_const = 16'h3131;
        8'd15: identify_const = 16'h3932;
        8'd16, 8'd17, 8'd18, 8'd19: identify_const = 16'h2020;
        8'd20: identify_const = 16'h0002;
        8'd21: identify_const = 16'h0002;
        // NP2kai: 4 ECC bytes.
        8'd22: identify_const = 16'h0004;
        8'd23: identify_const = 16'h4135;
        8'd24: identify_const = 16'h552E;
        8'd25: identify_const = 16'h3132;
        8'd26: identify_const = 16'h3030;
        8'd27: identify_const = 16'h5155;
        8'd28: identify_const = 16'h414E;
        8'd29: identify_const = 16'h5455;
        8'd30: identify_const = 16'h4D20;
        8'd31: identify_const = 16'h4649;
        8'd32: identify_const = 16'h5245;
        8'd33: identify_const = 16'h4241;
        8'd34: identify_const = 16'h4C4C;
        8'd35: identify_const = 16'h2043;
        8'd36: identify_const = 16'h5220;
        8'd37, 8'd38, 8'd39, 8'd40, 8'd41, 8'd42, 8'd43, 8'd44,
        8'd45, 8'd46: identify_const = 16'h2020;
        // Word 47 stays 0: the IDE ROM's READ MULTIPLE (BANK3@0x9603) reads 256*M words after one interrupt without
        // checking DRQ.
        8'd47: identify_const = 16'h0000;
        // PIO only. The Xe10 reads 0x0B00, with DMA and IORDY.
        8'd49: identify_const = 16'h0200;
        8'd51: identify_const = 16'h0200;
        8'd53: identify_const = 16'h0003;
        8'd59: identify_const = 16'h0000;
        // NP2kai tmp[64].
        8'd64: identify_const = 16'h0003;
        8'd80: identify_const = 16'h0000;
        // NOP only (docs/probes/IDE.TXT:72). DEVICE RESET aborts on the Xe10 (docs/probes/IDE.TXT:343).
        8'd82: identify_const = 16'h4000;
        // The Xe10's value; NP2kai's 0x407b is another device's (cbus/ideio.c:200).
        8'd93: identify_const = 16'h4000;
        8'd217: identify_const = 16'h0001;
        default: identify_const = 16'd0;
      endcase
    end
  endfunction

  (* romstyle = "M10K" *) reg [15:0] identify_rom [0:255];
  integer idr;
  initial for (idr = 0; idr < 256; idr = idr + 1) identify_rom[idr] = identify_const(8'(idr));
  reg [15:0] identify_rom_q;
  always @(posedge clk) identify_rom_q <= identify_rom[pio_byte[8:1]];

  function automatic [15:0] identify_word(input [7:0] index);
    begin
      case (index)
        8'd1:  identify_word = default_cylinders;
        8'd54: identify_word = current_cylinders;
        8'd55: identify_word = {12'd0, idp_head_max} + 16'd1;
        8'd56: identify_word = {8'd0, idp_sectors};
        8'd57: identify_word = current_capacity[15:0];
        8'd58: identify_word = {4'd0, current_capacity[27:16]};
        8'd60: identify_word = lba28_capacity[15:0];
        8'd61: identify_word = lba28_capacity[31:16];
        default: identify_word = identify_rom_q;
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
      // A bank with no interface, as the Xe10 floats (docs/probes/IDE.TXT).
      case (io_addr)
        16'h0640: io_dout = 8'hFF;
        16'h0642, 16'h0644, 16'h0646, 16'h0648, 16'h064A,
        16'h064C, 16'h064E: io_dout = 8'h0E;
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
      // No drive: 0xFF (NP2kai ideio_i64e, ideio_i646; QEMU pc98_ide_cmd_read).
      io_dout = 8'hFF;
    end else case (io_addr)
      // 0x40 in every bank on the Xe10 (docs/probes/XUNI-XE10-BOOTC.TXT `p430=40`, XUNI-XE10-XPBANK.TXT,
      // XUNI-XE10-XPIDE.TXT).
      16'h0430: io_dout = 8'h40;
      // docs/probes/KIT1-XE10-IDE1.TXT:4-14 (00 01 02 03 2A 80 read 00 01 00 01 22 00) and KIT2-XE10-IDE2.TXT:4-18.
      16'h0432: io_dout = c432_rd;
      // 0x0433 bit 0 is bank 0's pending interrupt, cleared by the 0x064E read (docs/probes/KIT1-XE10-IDE1.TXT:18);
      // bit 1 is bank 1's (qemu-pc98 hw/ide/pc98-ide.c:203). NP2kai's connect flag there is not the machine's.
      16'h0433: io_dout = {6'd0, bank1_intrq, bank0_intrq};
      16'h0435: io_dout = 8'h00;
      // Without DRQ 0x0641 reads FF (docs/probes/IDE.TXT:21, KIT1-XE10-IDEPROBE.TXT:21, XAUTO2-XE10-IDE640.TXT:4);
      // NP2kai and QEMU return 0. 0x0640 reads 06 from the Xe10's hard disk whatever the access before it, a
      // property of that drive, not modelled (docs/probes/KIT13-XE10-IDE6402.TXT:9 `step=S01 st=50 r640=06`).
      16'h0640: io_dout = (status_reg[3] && data_dir_in && !slave_sel) ? pio_word[7:0] : 8'h00;
      16'h0641: io_dout = slave_sel ? 8'hFF :
                          (status_reg[3] && data_dir_in) ? pio_word[15:8] :
                          (!status_reg[7] && !status_reg[3]) ? 8'hFF : 8'h00;
      // Absent device 1: 0x0E (docs/probes/XAUTO-XE10-IDEK.TXT UNIT1 `regs=0E0E0E0E0E0E00`; XAUTO2-XE10-IDEKI.TXT
      // `err=0E`).
      16'h0642: io_dout = slave_sel ? 8'h0E : error_reg;
      16'h0644: io_dout = slave_sel ? 8'h0E : sector_count;
      16'h0646: io_dout = slave_sel ? 8'h0E : sector_number;
      16'h0648: io_dout = slave_sel ? 8'h0E : cylinder_low;
      16'h064A: io_dout = slave_sel ? 8'h0E : cylinder_high;
      16'h064C: io_dout = slave_sel ? 8'h0E : drive_head;
      16'h064E: io_dout = slave_sel ? 8'h00 : status_reg;
      16'h074C: io_dout = slave_sel ? 8'h00 : status_reg;
      // docs/probes/ATA.TXT; 0x0F with device 1 selected (docs/probes/KIT1-XE10-IDE1.TXT:16 `IDES dh=A3 da=0F`).
      16'h074E: io_dout = slave_sel ? 8'h0F : 8'h00;
      // docs/probes/IDE.TXT, "task file with 0432=01 (live bank)".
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

  // STATUS 0x51, not NP2kai's 0x41 (docs/probes/XAUTO2-XE10-IDEKI.TXT EF_0M; XAUTO-XE10-IDEK.TXT SETMULT `st=51
  // err=04`).
  task automatic abort_with_status(input [3:0] reason, input [7:0] err);
    begin
      dbg_abort_reason <= reason;
      error_reg <= err;
      status_reg <= ATA_READY | ATA_ST_ERR;
      xfer_state <= X_IDLE;
      pio_widx <= 8'd0;
      prefetch_busy  <= 1'b0;
      prefetch_valid <= 1'b0;
      prefetch_error <= prefetch_retire && block_error;
      // The IDE ROM clears nIEN with the second write of its reset pair (BANK3@0xF9135, 0xF9140).
      irq_pend <= irq_pend || !irq_disable;
      dbg_abort_cnt <= dbg_abort_cnt + 8'd1;
    end
  endtask

  task automatic begin_block_write(input [27:0] lba, input [8:0] count,
                                   input [6:0] mask);
    begin
      current_lba  <= lba;
      sectors_left <= count;
      block_mask <= mask;
      block_pos  <= 7'd0;
      error_reg  <= 8'd0;
      status_reg <= ATA_READY | ATA_ST_DRQ;
      xfer_state <= X_PIO_WRITE;
      pio_widx   <= 8'd0;
      pio_lo     <= 8'd0;
      active_buf     <= 1'b0;
      prefetch_valid <= 1'b0;
      // Only the 0x064E read lowers the interrupt (NP2kai ideio_i64e).
    end
  endtask

  task automatic begin_block_read(input [27:0] lba, input [8:0] count,
                                  input [6:0] mask);
    begin
      current_lba <= lba;
      lba_plus1 <= 1'b0;
      block_read <= 1'b1;
      sectors_left <= count;
      block_mask <= mask;
      block_pos  <= 7'd0;
      status_reg <= ATA_BUSY;
      error_reg <= 8'd0;
      xfer_state <= X_WAIT_BLOCK;
      pio_widx <= 8'd0;
      active_buf     <= 1'b0;
      fill_buf       <= 1'b0;
      prefetch_busy  <= 1'b0;
      prefetch_valid <= 1'b0;
      prefetch_error <= 1'b0;
    end
  endtask

  // NP2kai incsec(), QEMU ide_set_sector().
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

  // Unified command-write and dispatch decode (#01): drain_disp and cmdw_disp are mutually exclusive,
  // and all block read/write/abort actions are factored to single call sites.
  wire       cmdw_ign_eff = (status_reg[7] ||
                             (xfer_state != X_IDLE && !(pio_phase && cmdw_byte != 8'h00))) &&
                            !block_done_retire_now && !(busy_replace && cmdw_byte != 8'h00);
  wire       cmdw_act   = cmdw_go && !cmdw_ign_eff;
  wire       cmdw_nodrv = cmdw_act && !device_present;
  wire       cmdw_live  = cmdw_act && device_present && !slave_ignores(cmdw_byte);
  wire       cmdw_defer = cmdw_live && (takeover_defer || busy_replace);
  wire       cmdw_disp  = cmdw_live && !(takeover_defer || busy_replace);
  wire       drain_disp = (xfer_state == X_DRAIN) && block_done && cmd_pend && !srst_wr_now;
  wire       any_disp   = drain_disp || cmdw_disp;
  wire [7:0] disp_cmd   = drain_disp ? cmd_pend_byte : cmdw_byte;

  wire       chs_bad    = !drive_head[6] && !chs_valid;
  wire       mult_ok    = (sector_count == 8'd1)  || (sector_count == 8'd2)  ||
                          (sector_count == 8'd4)  || (sector_count == 8'd8)  ||
                          (sector_count == 8'd16) || (sector_count == 8'd32) ||
                          (sector_count == 8'd64) || (sector_count == 8'd128);
  reg        d_rd, d_wr, d_abrt, d_abrt_idnf, d_abrt_meas;
  reg  [3:0] d_abrt_reason;
  wire [6:0] d_mask = (disp_cmd == 8'hC4 || disp_cmd == 8'hC5) ? set_multiple_m : 7'd0;
  always @* begin
    d_rd          = 1'b0;
    d_wr          = 1'b0;
    d_abrt        = 1'b0;
    d_abrt_idnf   = 1'b0;
    d_abrt_meas   = 1'b0;
    d_abrt_reason = 4'd8;
    case (disp_cmd)
      8'h20, 8'h21: begin
        if (chs_bad)             begin d_abrt = 1'b1; d_abrt_reason = 4'd2; end
        else if (start_past_end) begin d_abrt = 1'b1; d_abrt_reason = 4'd10; d_abrt_idnf = 1'b1; end
        else if (!range_ok)      begin d_abrt = 1'b1; d_abrt_reason = 4'd2; end
        else                     d_rd = 1'b1;
      end
      8'hC4: begin
        if (chs_bad || !range_ok) begin d_abrt = 1'b1; d_abrt_reason = 4'd2; end
        else                      d_rd = 1'b1;
      end
      8'h30, 8'h31, 8'hC5: begin
        if (act_readonly || chs_bad || !range_ok) begin d_abrt = 1'b1; d_abrt_reason = 4'd7; end
        else                                      d_wr = 1'b1;
      end
      8'h91: if (sector_count == 8'd0) begin d_abrt = 1'b1; d_abrt_reason = 4'd3; end
      8'hC6: if (!mult_ok)             begin d_abrt = 1'b1; d_abrt_reason = 4'd5; end
      8'hF8: begin d_abrt = 1'b1; d_abrt_reason = 4'd9; d_abrt_meas = 1'b1; end
      8'hA1: begin d_abrt = 1'b1; d_abrt_reason = 4'd8; d_abrt_meas = 1'b1; end
      8'hEF: if (features_reg == 8'hAA) begin d_abrt = 1'b1; d_abrt_reason = 4'd6; end
      8'hEC, 8'hE0, 8'hE1, 8'hE4, 8'h00, 8'h40, 8'h41, 8'hE5, 8'h08, 8'h90, 8'hE7,
      8'h10, 8'h11, 8'h12, 8'h13, 8'h14, 8'h15, 8'h16, 8'h17,
      8'h18, 8'h19, 8'h1A, 8'h1B, 8'h1C, 8'h1D, 8'h1E, 8'h1F: ;
      default: begin d_abrt = 1'b1; d_abrt_reason = 4'd8; end
    endcase
  end

  wire [27:0] lba_p1 = current_lba + 28'd1;
  wire        rd_641_hit  = io_rd && (io_addr == 16'h0641) && status_reg[3] && data_live &&
                            ((xfer_state == X_PIO_READ) || (xfer_state == X_PIO_IDENT) ||
                             (xfer_state == X_PIO_RBUF));
  wire        rd_641_last = rd_641_hit && (pio_byte == 9'd510);
  wire        rd_swap_err = (prefetch_valid || last_word_take) &&
                            (prefetch_error || (last_word_take && block_error));
  wire        adv_tf_en   = ((xfer_state == X_WAIT_WRITE) && block_done && !block_error) ||
                            (rd_641_last && (xfer_state == X_PIO_READ) &&
                             ((sectors_left <= 9'd1) || !rd_swap_err));
  wire        err_abort_en = ((xfer_state == X_WAIT_BLOCK) && block_done && block_error) ||
                             ((xfer_state == X_WAIT_WRITE) && block_done && block_error) ||
                             (rd_641_last && (xfer_state == X_PIO_READ) &&
                              (sectors_left > 9'd1) && rd_swap_err);

  task automatic dispatch_command(input [7:0] cmd);
    begin
      if (d_rd) begin
        begin_block_read(requested_lba, data_count, d_mask);
      end else if (d_wr) begin
        begin_block_write(requested_lba, data_count, d_mask);
      end else if (d_abrt) begin
        abort_with_status(d_abrt_reason, d_abrt_idnf ? ATA_ERR_IDNF : ATA_ERR_ABRT);
        if (d_abrt_meas) begin
          sector_count  <= 8'h01;
          sector_number <= 8'h01;
        end
      end else begin
        xfer_state <= X_IDLE;
        case (cmd)
          8'h91: begin  // INITIALIZE DEVICE PARAMETERS
            idp_head_max <= drive_head[3:0];
            idp_sectors  <= sector_count;
            error_reg    <= 8'd0;
            status_reg   <= ATA_READY;
            irq_pend     <= irq_pend || !irq_disable;
          end
          8'hC6: begin  // SET MULTIPLE MODE
            set_multiple_m <= sector_count[6:0] - 7'd1;
            error_reg      <= 8'd0;
            status_reg     <= ATA_READY;
            irq_pend       <= irq_pend || !irq_disable;
          end
          8'hEC: begin  // IDENTIFY DEVICE
            // 00 while the page is presented, FF once taken (docs/probes/XE10Y-XE10-K3M.TXT:42).
            sector_count <= 8'h00;
            error_reg    <= 8'd0;
            xfer_state   <= X_PIO_IDENT;
            pio_widx     <= 8'd0;
            sectors_left <= 9'd1;
            if (geo_busy) status_reg <= ATA_BUSY;
            else begin
              status_reg <= ATA_READY | ATA_ST_DRQ;
              irq_pend   <= irq_pend || !irq_disable;
            end
          end
          8'hE0, 8'hE1, 8'hE7, 8'hEF: begin
            error_reg  <= 8'd0;
            status_reg <= ATA_READY;
            irq_pend   <= irq_pend || !irq_disable;
          end
          8'hE4: begin  // READ BUFFER
            error_reg  <= 8'd0;
            status_reg <= ATA_READY | ATA_ST_DRQ;
            xfer_state <= X_PIO_RBUF;
            pio_widx   <= 8'd0;
            irq_pend   <= irq_pend || !irq_disable;
          end
          8'h00: ;  // NOP
          8'h40, 8'h41: begin  // READ VERIFY
            status_reg <= ATA_READY;
            irq_pend   <= irq_pend || !irq_disable;
          end
          8'hE5: begin  // CHECK POWER MODE
            sector_count <= 8'hFF;
            error_reg    <= 8'd0;
            status_reg   <= ATA_READY;
            irq_pend     <= irq_pend || !irq_disable;
          end
          8'h08: begin  // DEVICE RESET
            error_reg     <= ATA_ERR_ABRT;
            sector_count  <= 8'd1;
            sector_number <= 8'd1;
            cylinder_low  <= 8'd0;
            cylinder_high <= 8'd0;
            status_reg    <= (device_present ? ATA_READY : 8'd0) | ATA_ST_ERR;
            irq_pend      <= irq_pend || !irq_disable;
          end
          8'h90: begin  // EXECUTE DEVICE DIAGNOSTIC
            error_reg     <= 8'h01;
            sector_count  <= 8'd1;
            sector_number <= 8'd1;
            cylinder_low  <= 8'd0;
            cylinder_high <= 8'd0;
            drive_head    <= 8'h00;
            status_reg    <= ATA_READY;
            irq_pend      <= irq_pend || !irq_disable;
          end
          8'h10, 8'h11, 8'h12, 8'h13, 8'h14, 8'h15, 8'h16, 8'h17,
          8'h18, 8'h19, 8'h1A, 8'h1B, 8'h1C, 8'h1D, 8'h1E, 8'h1F: begin
            cylinder_low  <= 8'd0;
            cylinder_high <= 8'd0;
            error_reg     <= 8'd0;
            status_reg    <= ATA_READY;
            irq_pend      <= irq_pend || !irq_disable;
          end
          default: ;
        endcase
      end
    end
  endtask

  always @(posedge clk) begin
    if (!rst_n) begin
      xfer_state     <= X_IDLE;
      // The disk BIOS takes ERROR 0x01 after the power-on diagnostic as a usable drive.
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
      pio_widx       <= 8'd0;
      sectors_left   <= 9'd0;
      current_lba    <= 28'd0;
      div_sq          <= (|capacity[31:28]) ? 28'hFFF_FFFF : capacity[27:0];
      div_remainder   <= 13'd0;
      div_count       <= 5'd0;
      div_pass        <= 1'b0;
      default_cylinders <= 16'd0;
      current_cylinders <= 16'd0;
      idp_head_max <= 4'd7;
      idp_sectors  <= 8'd17;
      // NP2kai's default, reported in IDENTIFY word 59.
      set_multiple_m <= 7'd127;
      block_mask     <= 7'd0;
      block_pos      <= 7'd0;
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
      idle_set_multiple_m <= 7'd127;
    end else begin
      block_read <= 1'b0;
      block_write <= 1'b0;

      // Only for a present drive with nIEN clear (NP2kai cbus/ideio.c:1421-1442).
      if (io_rd && io_addr == 16'h064E && data_live && !irq_disable) irq_pend <= 1'b0;
      // A read of ERROR does not clear STATUS.ERR (docs/probes/IDE.TXT:343,349); NP2kai clears it.

      // The disk BIOS accepts the unit after SRST only if 0x0642 reads 0x01 (BANK3@0xF9170-0xF9176).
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

      div_sq        <= {div_sq[26:0], div_ge};
      div_remainder <= div_remainder_next;
      if (div_count == 5'd27) begin
        div_count     <= 5'd0;
        div_pass      <= ~div_pass;
        div_sq        <= lba28_capacity[27:0];
        div_remainder <= 13'd0;
        if (div_pass)
          default_cylinders <= (|div_quotient_next[27:16]) ? 16'hFFFF : div_quotient_next[15:0];
        else
          current_cylinders <= (|div_quotient_next[27:16]) ? 16'hFFFF : div_quotient_next[15:0];
      end else div_count <= div_count + 5'd1;

      if (xfer_state == X_DRAIN && block_done) begin
        prefetch_busy  <= 1'b0;
        prefetch_valid <= 1'b0;
        prefetch_error <= 1'b0;
        cmd_pend       <= 1'b0;
        if (!drain_disp) begin
          xfer_state <= X_IDLE;
          status_reg <= device_present ? ATA_READY : 8'd0;
        end
      end

      if (prefetch_retire && !last_word_take) begin
        prefetch_busy  <= 1'b0;
        prefetch_valid <= 1'b1;
        prefetch_error <= block_error;
      end

      if (xfer_state == X_WAIT_BLOCK && block_done && !block_error) begin
        active_buf <= fill_buf;
        fill_buf   <= ~fill_buf;
        status_reg <= ATA_READY | ATA_ST_DRQ;
        xfer_state <= X_PIO_READ;
        pio_widx   <= 8'd0;
        if (block_pos == 7'd0) irq_pend <= irq_pend || !irq_disable;
        block_pos  <= block_step(block_pos, block_mask);
        prefetch_busy  <= 1'b0;
        prefetch_valid <= 1'b0;
        if (sectors_left > 9'd1 && !command_takeover) begin
          lba_plus1     <= 1'b1;
          block_read    <= 1'b1;
          prefetch_busy <= 1'b1;
        end
      end

      if (xfer_state == X_PIO_IDENT && status_reg[7] && !geo_busy &&
          !(io_wr && live_if && (io_addr == 16'h074C))) begin
        status_reg <= ATA_READY | ATA_ST_DRQ;
        irq_pend   <= irq_pend || !irq_disable;
      end

      if (io_wr && io_addr == 16'h0641 && status_reg[3] && data_live &&
          xfer_state == X_PIO_WRITE) begin
        if (pio_byte == 9'd510) begin
          pio_widx    <= 8'd0;
          lba_plus1   <= 1'b0;
          block_write <= 1'b1;
          status_reg  <= ATA_ST_BSY;
          xfer_state  <= X_WAIT_WRITE;
        end else pio_widx <= pio_widx + 8'd1;
      end

      if (xfer_state == X_WAIT_WRITE && block_done && !block_error) begin
        if (sectors_left <= 9'd1) begin
          status_reg   <= ATA_READY;
          xfer_state   <= X_IDLE;
          sector_count <= 8'd0;
          // The last sector always interrupts, even in a partial block (NP2kai ideio_w16).
          irq_pend     <= irq_pend || !irq_disable;
        end else begin
          sector_count <= sector_count - 8'd1;
          current_lba  <= lba_p1;
          sectors_left <= sectors_left - 9'd1;
          status_reg   <= ATA_READY | ATA_ST_DRQ;
          xfer_state   <= X_PIO_WRITE;
          pio_widx     <= 8'd0;
          block_pos    <= write_pos_next;
          if (write_pos_next == 7'd0) irq_pend <= irq_pend || !irq_disable;
        end
      end

      if (rd_641_hit) begin
        if (pio_byte == 9'd510) begin
          pio_widx <= 8'd0;
          if (xfer_state != X_PIO_READ || sectors_left <= 9'd1) begin
            status_reg <= ATA_READY;
            xfer_state <= X_IDLE;
            // FF after IDENTIFY's page (docs/probes/XE10Y-XE10-K3M.TXT:42 `tf2=00.FF`).
            if (xfer_state == X_PIO_READ) sector_count <= 8'd0;
            else if (xfer_state == X_PIO_IDENT) sector_count <= sector_count - 8'd1;
          end else if (prefetch_valid || last_word_take) begin
            if (!rd_swap_err) begin
              active_buf     <= fill_buf;
              fill_buf       <= ~fill_buf;
              prefetch_valid <= 1'b0;
              prefetch_busy  <= 1'b0;
              prefetch_error <= block_error;
              sector_count   <= sector_count - 8'd1;
              current_lba    <= lba_p1;
              sectors_left   <= sectors_left - 9'd1;
              status_reg     <= ATA_READY | ATA_ST_DRQ;
              if (block_pos == 7'd0) irq_pend <= irq_pend || !irq_disable;
              block_pos      <= block_step(block_pos, block_mask);
              if (sectors_left > 9'd2) begin
                lba_plus1     <= 1'b1;
                block_read    <= 1'b1;
                prefetch_busy <= 1'b1;
              end
            end
          end else begin
            sector_count <= sector_count - 8'd1;
            current_lba  <= lba_p1;
            sectors_left <= sectors_left - 9'd1;
            status_reg   <= ATA_BUSY;
            xfer_state   <= X_WAIT_BLOCK;
          end
        end else pio_widx <= pio_widx + 8'd1;
      end

      if (adv_tf_en) advance_taskfile(lba_p1);
      if (err_abort_en) abort_with_status(4'd1, ATA_ERR_ABRT);

      if (cmdw_nodrv) begin
        status_reg <= 8'd0;
        irq_pend   <= 1'b0;
      end else if (cmdw_defer) begin
        status_reg    <= ATA_BUSY;
        xfer_state    <= X_DRAIN;
        cmd_pend      <= 1'b1;
        cmd_pend_byte <= cmdw_byte;
      end else if (any_disp) begin
        dispatch_command(disp_cmd);
      end

      if (io_wr) begin
        if (!live_if &&
            !(io_addr == 16'h0430 || io_addr == 16'h0432 ||
              io_addr == 16'h0433)) begin
          ;
        end else case (io_addr)
          16'h0430: ;
          16'h0432: begin
            // A write with bit 7 set does nothing (NP2kai ideio_o430, QEMU pc98_ide_chsel_write); the IDE ROM uses it
            // as a save and restore bracket.
            if (!io_din[7]) begin
              channel_reg <= io_din;
              // A bank write leaves the status alone: the IDE ROM's ISR latches ERROR and STATUS around one (BANK3
              // file offsets 0x1A1C-0x1A27, 0x906F-0x907C, 0x0A53).
            end
          end
          // Read-only (NP2kai's handler is empty; QEMU does the same).
          16'h0433: ;
          16'h0640: if (!slave_sel) pio_lo <= io_din;
          16'h0642: features_reg <= io_din;
          16'h0644: sector_count <= io_din;
          16'h0646: sector_number <= io_din;
          16'h0648: cylinder_low <= io_din;
          16'h064A: cylinder_high <= io_din;
          16'h064C: begin
            drive_head <= io_din;
            // A device/head write leaves STATUS alone (docs/probes/IDE.TXT:349 "pre/final status = 51 58").
          end
          16'h064E: begin
            dbg_cmd_cnt  <= dbg_cmd_cnt + 8'd1;
            dbg_last_cmd <= io_din;
          end
          16'h074C: begin
            irq_disable <= io_din[1];
            soft_reset  <= io_din[2];
            if (srst_wr_now) cmd_pend <= 1'b0;
            if (io_din[2]) begin
              // SRST clears both drives on its set edge (NP2kai ideio_o74c).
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
              // The signature after a reset, as NP2kai drvreset().
              error_reg     <= 8'h01;
              sector_count  <= 8'd1;
              sector_number <= 8'd1;
              cylinder_low  <= 8'd0;
              cylinder_high <= 8'd0;
              // drvreset keeps the high nibble.
              drive_head[3:0] <= 4'd0;
              pio_widx <= 8'd0;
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
        set_multiple_m     <= idle_set_multiple_m; idle_set_multiple_m <= set_multiple_m;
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
  // Block port: block_read/block_write are one-cycle pulses, never together. block_lba is below the 28-bit capacity
  // (ATA-3 s.7.2.14 words 60-61) at dispatch (range_ok); after a medium change pc9821_hdd_image answers one above
  // the new capacity with an error.
  always @(posedge clk)
    if (rst_n && block_read && block_write)
      $fatal(1, "pc9821_ata %m: block_read and block_write together");
  // synthesis translate_on

  assign xfer = block_in_flight;

  assign dbg_state = {device_present, mounted, channel_reg[0],
                      xfer_state, status_reg[7], status_reg[3]};

endmodule
`default_nettype wire
