// PC-98 ATAPI CD-ROM: bank 1's master (IDE unit 2), the stock CD-equipped Xe10's layout and NP2kai's default (HDD at unit 0, CD at unit 2).
// The Xe10 capture's disk on bank 1 (docs/probes/IDE.TXT) is a CF card in the CD connector, not the layout to model.
// Reference: NP2kai cbus/ideio.c (task file, ATA commands, data port) and cbus/atapicmd.c (packet commands, CD-DA player state).
// NP2kai stores a task-file write only into the selected drive (ideio_o644..o64a call getidedrv()); 0x064C and 0x074C reach both drives (ideio_o64c, ideio_o74c).
// CD-DA follows atapicmd.c's daflag/dacurpos/dalength model. After RESUME NP2kai's mixer continues mid-sector from its one-sector dabuf
// (ideio.c playdevaudio); here the sector is refetched and up to one sector (13 ms) is heard twice.

`default_nettype none

/* verilator lint_off PROCASSINIT */
module pc9821_atapi #(
    // Without CD-DA the audio commands abort as unknown opcodes (atapicmd_a0 default).
    parameter AUDIO_EN = 1'b1,
    parameter LOG_EN = 1'b0,
    parameter integer LOG_CLK_HZ = 50_000_000,
    parameter MSF_SERIAL = 1'b1
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        io_rd,
    input  wire        io_wr,
    input  wire [15:0] io_addr,
    input  wire [ 7:0] io_din,
    output reg  [ 7:0] io_dout,
    output wire        io_own,
    output wire        irq,
    // GET EVENT STATUS NOTIFICATION 0x4A is not decoded and takes `default: t_sendabort;`, as NP2kai atapicmd_a0's default arm `sendabort(drv);`.
    output wire        xfer,

    input  wire        img_mounted,
    input  wire [63:0] img_size,
    output reg  [31:0] sd_lba = 32'd0,
    output reg  [ 5:0] sd_blk_cnt = 6'd0,
    output reg         sd_rd = 1'b0,
    input  wire        sd_ack,
    input  wire        sd_buff_wr,
    input  wire [12:0] sd_buff_addr,
    input  wire [15:0] sd_buff_dout,

    input  wire        cdda_req,
    input  wire        cdda_req4,
    input  wire        cdda_played,
    output wire        cdda_flush,
    output reg         cdda_wr = 1'b0,
    output reg  [31:0] cdda_data = 32'd0,

    output wire [ 7:0] log_byte,
    output wire        log_we,
    input  wire        log_accept
);

  // NP2kai's constants (cbus/ideio.h, cbus/atapicmd.h)
  localparam [7:0] ST_BSY = 8'h80, ST_DRDY = 8'h40, ST_DMRD = 8'h20, ST_DSC = 8'h10,
                   ST_DRQ = 8'h08, ST_ERR = 8'h01;
  localparam [7:0] INTR_IO = 8'h02, INTR_CD = 8'h01;
  localparam [7:0] ERR_ABRT = 8'h04, ERR_AMNF = 8'h01;
  localparam [3:0] SK_NO_SENSE = 4'h0, SK_NOT_READY = 4'h2, SK_ILLEGAL = 4'h5,
                   SK_ABORTED = 4'hB;
  localparam [15:0] ASC_NONE = 16'h0000, ASC_INVALID_FIELD = 16'h0024,
                    ASC_NOT_READY_TO_READY = 16'h0028, ASC_NO_MEDIUM = 16'h003A,
                    ASC_LBA_OUT_OF_RANGE = 16'h0021;
  localparam [1:0] SKC_NONE = 2'd0, SKC_NOT_READY = 2'd1, SKC_ILLEGAL = 2'd2, SKC_ABORTED = 2'd3;
  localparam [2:0] ASCC_NONE = 3'd0, ASCC_INVALID_FIELD = 3'd1, ASCC_NOT_READY_TO_READY = 3'd2,
                   ASCC_NO_MEDIUM = 3'd3, ASCC_LBA_OUT_OF_RANGE = 3'd4;
  function automatic [3:0] sk_val(input [1:0] c);
    case (c)
      SKC_NOT_READY: sk_val = SK_NOT_READY;
      SKC_ILLEGAL:   sk_val = SK_ILLEGAL;
      SKC_ABORTED:   sk_val = SK_ABORTED;
      default:       sk_val = SK_NO_SENSE;
    endcase
  endfunction
  function automatic [1:0] sk_enc(input [3:0] k);
    case (k)
      SK_NOT_READY: sk_enc = SKC_NOT_READY;
      SK_ILLEGAL:   sk_enc = SKC_ILLEGAL;
      SK_ABORTED:   sk_enc = SKC_ABORTED;
      default:      sk_enc = SKC_NONE;
    endcase
  endfunction
  function automatic [15:0] asc_val(input [2:0] c);
    case (c)
      ASCC_INVALID_FIELD:      asc_val = ASC_INVALID_FIELD;
      ASCC_NOT_READY_TO_READY: asc_val = ASC_NOT_READY_TO_READY;
      ASCC_NO_MEDIUM:          asc_val = ASC_NO_MEDIUM;
      ASCC_LBA_OUT_OF_RANGE:   asc_val = ASC_LBA_OUT_OF_RANGE;
      default:                 asc_val = ASC_NONE;
    endcase
  endfunction
  function automatic [2:0] asc_enc(input [15:0] a);
    case (a)
      ASC_INVALID_FIELD:      asc_enc = ASCC_INVALID_FIELD;
      ASC_NOT_READY_TO_READY: asc_enc = ASCC_NOT_READY_TO_READY;
      ASC_NO_MEDIUM:          asc_enc = ASCC_NO_MEDIUM;
      ASC_LBA_OUT_OF_RANGE:   asc_enc = ASCC_LBA_OUT_OF_RANGE;
      default:                asc_enc = ASCC_NONE;
    endcase
  endfunction
  // atapicmd.c's daflag values; DA_ERR 0x14 is ideio.c playdevaudio `drv->daflag = 0x14;` when the sxsi device is not READY.
  localparam [2:0] DA_PLAY = 3'd1, DA_PAUSE = 3'd2, DA_DONE = 3'd3, DA_ERR = 3'd4,
                   DA_NONE = 3'd5;

  reg bank1;
  reg dev1;
  // NECCDD.SYS selects 0xE0, NECCD.SYS talks to whatever DEV the BIOS left (DEV 0), both at bank 1 only. DEV 1 is an absent slave (ATA-3 r6 s.9.5.1:
  // STATUS and ALTERNATE STATUS read 0x00, commands not executed except EXECUTE DEVICE DIAGNOSTIC).
  wire mine = !dev1;
  wire sel = bank1 && mine;
  wire tf_port = (io_addr[15:4] == 12'h064 && !io_addr[0]) ||
                 io_addr == 16'h0641 || io_addr == 16'h074C;
  // With 0x0432 bit 2 set the task file reads the 0x0432 read-back at either bank (docs/probes/KIT2-XE10-IDE2.TXT:8); pc9821_ata answers it.
  reg bank_b2;
  always @(posedge clk) begin
    if (!rst_n) bank_b2 <= 1'b0;
    else if (io_wr && io_addr == 16'h0432 && !io_din[7]) bank_b2 <= io_din[2];
  end
  // The data port keeps the bank window in that state, as pc9821_ata's does
  // (todo/storage/ide-bank-select.md).
  wire data_port = (io_addr == 16'h0640) || (io_addr == 16'h0641);
  assign io_own = bank1 && tf_port && (!bank_b2 || data_port);

  // FEATURES is not stored: ideio.c's CD arms never read drv->wp but SET FEATURES', which aborts every subcommand for a CD.
  reg [7:0] status, error, sc, sn, drhd;
  reg [15:0] cy;
  reg       nien, srst;
  // ATA-3 s.7.2.9: with nIEN=1 or the device not selected INTRQ is high impedance. The banks' INTRQs are ORed onto IRQ9 (MAME pc9801.cpp INPUT_MERGER_ANY_HIGH "ideirq").
  reg       irq_pend;
  assign    irq = irq_pend && !nien;
  reg [1:0] skc;
  reg [2:0] ascc;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] asc_w = asc_val(ascc);
  /* verilator lint_on UNUSEDSIGNAL */

  reg        loaded = 1'b0, changed = 1'b0, is_pcd = 1'b0, mounting = 1'b0;
  // NP2kai openiso takes raw images (fdd/sxsicd.c issec2352: `fsize % 2352`, sec2352_read at `(pos * 2352) + 16`). MODE2 form 1 (user data at +24)
  // goes beyond NP2kai, whose issec2352 rejects such an image.
  reg        is_raw = 1'b0, raw_sync = 1'b0, raw_m2 = 1'b0;
  reg [19:0] iso_cap = 20'd0;
  reg [19:0] leadout = 20'd0;
  reg [7:0]  tracks = 8'd0, first_trk = 8'd1, ctrl0 = 8'h00;
  wire [19:0] totals = !loaded ? 20'd0 : (is_pcd ? leadout : iso_cap);
  reg        damsfbcd;         // atapicmd.c: NEC mode (BCD MSF), set by MODE SENSE page 0x0F
  reg [7:0]  lo_m = 8'd0; reg [5:0] lo_s = 6'd0; reg [6:0] lo_f = 7'd0;
  reg [7:0]  lo_mb = 8'd0, lo_sb = 8'd0, lo_fb = 8'd0;

  // NP2kai runs ideio_reset on every machine reset (cbus/cbuscore.c resetfn[]): zeroes `ideio` (the play stops) and re-runs devinit (`drv->daflag = 0x15;`).
  reg [2:0]  daflag = 3'd5;
  // The reported position is NP2kai's dacurpos: playdevaudio increments `drv->dacurpos++;` right after sxsicd_readraw (ideio.c), one past the sector being heard.
  reg [19:0] dacurpos = 20'd0;
  reg [19:0] dalength = 20'd0;
  reg [19:0] daplaypos = 20'd0;
  reg        da_lead = 1'b0;
  reg [2:0]  e_nsec = 3'd1;
  // NP2kai's player is synchronous (atapicmd.c playaudio sets dacurpos/dalength and streams from there).
  reg        da_stale = 1'b0;

  reg [7:0] cdb [0:11];
  reg [2:0] pkt_words;
  reg [7:0] data_lo;

  reg [15:0] buf_mem [0:2047];
  reg [10:0] buf_raddr;
  reg [15:0] buf_q;
  reg        buf_we;
  reg [10:0] buf_waddr;
  reg [15:0] buf_wdata;
  always @(posedge clk) buf_q <= buf_mem[buf_raddr];
  always @(posedge clk) if (buf_we) buf_mem[buf_waddr] <= buf_wdata;

  localparam [2:0] S_IDLE = 3'd0, S_PKT = 3'd1, S_EXEC = 3'd2, S_PREP = 3'd3, S_BUILD = 3'd4,
                   S_FETCH = 3'd5, S_DATA = 3'd6;
  reg [2:0]  st;
  reg [7:0]  cmd;
  reg [9:0]  ptr;
  reg [10:0] dp_words;
  reg        dp_read;
  reg [19:0] rd_lba;
  reg [15:0] rd_left;

  localparam [3:0] K_IDENT = 4'd0, K_INQ = 4'd1, K_SENSE = 4'd2, K_CAP = 4'd3, K_MSENSE = 4'd4,
                   K_SUBCH = 4'd5, K_TOC0 = 4'd6, K_TOC1 = 4'd7, K_GETCFG = 4'd8;
  reg [3:0]  bk;
  reg [8:0]  bi_a, bi_b;
  reg        bv_b;
  reg [11:0] b_full;
  reg [15:0] b_alloc;
  reg [6:0]  toc_e0;
  reg [9:0]  toc_base;
  reg [5:0]  ms_page;
  reg        ms_chg;
  reg        sub_full;
  reg [7:0]  sub_ctrl, sub_point;
  reg [7:0]  ab_m, ab_s, ab_f, rl_m, rl_s, rl_f;

  reg        hs_ack = 1'b0, hs_wr = 1'b0;
  reg [12:0] hs_addr = 13'd0;
  reg [15:0] hs_dout = 16'd0;
  always @(posedge clk) begin
    hs_ack  <= sd_ack;
    hs_wr   <= sd_buff_wr;
    hs_addr <= sd_buff_addr;
    hs_dout <= sd_buff_dout;
  end

  localparam [2:0] E_IDLE = 3'd0, E_CALC = 3'd1, E_WAIT = 3'd2, E_STREAM = 3'd3, E_SET = 3'd4;
  localparam [1:0] EK_HDR = 2'd0, EK_DATA = 2'd1, EK_AUDIO = 2'd2;
  reg [2:0]  e_st = 3'd0;
  reg [1:0]  e_kind = 2'd0;
  reg [31:0] e_prod_q = 32'd0;
  reg [19:0] e_pos = 20'd0;
  reg [8:0]  e_w0 = 9'd0;
  reg [12:0] e_n = 13'd0;
  reg        hdr_pend = 1'b0, data_pend = 1'b0;
  reg        e_odd = 1'b0;
  wire e_done = (e_st == E_STREAM) && !hs_ack;
  wire audio_in_flight = (e_st != E_IDLE) && (e_kind == EK_AUDIO);
  assign xfer = (e_st != E_IDLE) && (e_kind == EK_DATA);
  wire [12:0] e_rel = hs_addr - {4'd0, e_w0};
  wire e_word = (e_st == E_STREAM) && hs_ack && hs_wr &&
                (hs_addr >= {4'd0, e_w0}) && (e_rel < e_n);

  reg        cv_busy = 1'b0, cv_ph = 1'b0, cv_owner_mount = 1'b0, iso_msf_pend = 1'b0;
  reg [20:0] cv_x = 21'd0;
  reg [7:0]  cv_m = 8'd0; reg [5:0] cv_s = 6'd0;
  wire [20:0] cv_step = cv_ph ? 21'd75 : 21'd4500;
  wire [21:0] cv_dif     = {1'b0, cv_x} - {1'b0, cv_step};
  wire        cv_step_ge = !cv_dif[21];
  wire       cv_done = cv_busy && cv_ph && !cv_step_ge;

  function automatic [7:0] bcd(input [6:0] v);
    reg [3:0] t;
    begin
      t = (v >= 7'd90) ? 4'd9 : (v >= 7'd80) ? 4'd8 : (v >= 7'd70) ? 4'd7 : (v >= 7'd60) ? 4'd6 :
          (v >= 7'd50) ? 4'd5 : (v >= 7'd40) ? 4'd4 : (v >= 7'd30) ? 4'd3 : (v >= 7'd20) ? 4'd2 :
          (v >= 7'd10) ? 4'd1 : 4'd0;
      bcd = {t, 4'(v - 7'(t) * 7'd10)};
    end
  endfunction
  // A BCD time past 99 minutes is FF:59:74 as NP2kai storemsf (atapicmd.c `if (pos > 99) { ptr[1] = 0xff; ptr[2] = 0x59; ptr[3] = 0x74;`).
  wire       cv_m99 = (cv_m > 8'd99);
  wire [7:0] cv_mb = cv_m99 ? 8'hFF : bcd(cv_m[6:0]);
  wire [7:0] cv_sb = cv_m99 ? 8'h59 : bcd({1'b0, cv_s});
  wire [7:0] cv_fb = cv_m99 ? 8'h74 : bcd(cv_x[6:0]);
  wire [7:0] cv_mf = damsfbcd ? cv_mb : cv_m;
  wire [7:0] cv_sf = damsfbcd ? cv_sb : {2'b00, cv_s};
  wire [7:0] cv_ff = damsfbcd ? cv_fb : {1'b0, cv_x[6:0]};
  function automatic [7:0] unbcd(input [7:0] b);
    unbcd = 8'(b[7:4]) * 8'd10 + 8'(b[3:0]);
  endfunction
  // atapicmd.c atapi_cmd_playaudiomsf
  function automatic [19:0] frames(input [7:0] m, input [7:0] s, input [7:0] f);
    frames = 20'(m) * 20'd4500 + 20'(s) * 20'd75 + 20'(f);
  endfunction

  // IDENTIFY PACKET: ideio.c setidentify IDETYPE_CDROM arm (word 0 0x8580, model "NEC CD-ROM DRIVE:98", word 93 0x4B00 for a slave). INQUIRY: atapicmd.c
  // cdrom_inquiry, YUIDEBUG form (type 5, removable, "NEC     " "CD-ROM DRIVE:98 " "1.0 "); NECCDD.SYS compares vendor+product against
  // "NEC     CD-ROM DRIVE" (storage-expand report appendix A). MODE SENSE pages: atapicmd.c defval_/chgval_pagecode_01/0d/0e/2a; NEC page 0x0F
  // bytes 4/5 derive from page 0x2A bytes 4..7 (0x11/0x18 default, 0/0 changeable).
  localparam [9:0] ROM_INQ = 10'd256;
  // MODE SENSE 0x3F and any unknown code return all four pages: atapicmd.c falls through 0x01, 0x0D, 0x0E, 0x2A in that order.
  (* romstyle = "M10K" *) reg [15:0] rom [0:1023];
  initial begin
    for (int k = 0; k < 1024; k++) rom[k] = 16'h0000;
    rom[0] = 16'h8580;
    rom[10] = 16'h312E;
    rom[11] = 16'h3020;
    rom[12] = 16'h0032;   // '0' + sxsidrv: unit 2 (bank 1's master)
    rom[13] = 16'h2020;
    rom[14] = 16'h2020;
    rom[15] = 16'h2020;
    rom[16] = 16'h2020;
    rom[17] = 16'h2020;
    rom[18] = 16'h2020;
    rom[19] = 16'h2020;
    rom[23] = 16'h2020;
    rom[24] = 16'h2020;
    rom[25] = 16'h2020;
    rom[26] = 16'h2020;
    rom[27] = 16'h4E45;
    rom[28] = 16'h4320;
    rom[29] = 16'h4344;
    rom[30] = 16'h2D52;
    rom[31] = 16'h4F4D;
    rom[32] = 16'h2044;
    rom[33] = 16'h5249;
    rom[34] = 16'h5645;
    rom[35] = 16'h3A39;
    rom[36] = 16'h3820;
    rom[37] = 16'h2020;
    rom[38] = 16'h2020;
    rom[39] = 16'h2020;
    rom[40] = 16'h2020;
    rom[41] = 16'h2020;
    rom[42] = 16'h2020;
    rom[43] = 16'h2020;
    rom[44] = 16'h2020;
    rom[45] = 16'h2020;
    rom[46] = 16'h2020;
    rom[49] = 16'h0200;
    rom[51] = 16'h0278;
    rom[53] = 16'h0003;
    rom[64] = 16'h0003;
    rom[80] = 16'h003E;
    rom[82] = 16'h0214;
    rom[93] = 16'h407B;   // ideio.c setidentify: the master's value
    rom[256] = 16'h8005;
    rom[257] = 16'h2100;
    rom[258] = 16'h001F;
    rom[260] = 16'h454E;
    rom[261] = 16'h2043;
    rom[262] = 16'h2020;
    rom[263] = 16'h2020;
    rom[264] = 16'h4443;
    rom[265] = 16'h522D;
    rom[266] = 16'h4D4F;
    rom[267] = 16'h4420;
    rom[268] = 16'h4952;
    rom[269] = 16'h4556;
    rom[270] = 16'h393A;
    rom[271] = 16'h2038;
    rom[272] = 16'h2E31;
    rom[273] = 16'h2030;
    rom[512] = 16'h0601;
    rom[517] = 16'hFF37;
    rom[520] = 16'h060D;
    rom[522] = 16'h3C00;
    rom[523] = 16'h4B00;
    rom[525] = 16'h0F00;
    rom[526] = 16'hFFFF;
    rom[527] = 16'hFFFF;
    rom[528] = 16'h0E0E;
    rom[529] = 16'h0004;
    rom[531] = 16'h4B00;
    rom[532] = 16'hFF01;
    rom[533] = 16'hFF02;
    rom[537] = 16'h0002;
    rom[539] = 16'hFFFF;
    rom[540] = 16'hFF0F;
    rom[541] = 16'hFF0F;
    rom[545] = 16'hFF37;
    rom[548] = 16'h060D;
    rom[550] = 16'h3C00;
    rom[551] = 16'h4B00;
    rom[553] = 16'h0F00;
    rom[554] = 16'hFFFF;
    rom[555] = 16'hFFFF;
    rom[556] = 16'h0E0E;
    rom[557] = 16'h0004;
    rom[559] = 16'h4B00;
    rom[560] = 16'hFF01;
    rom[561] = 16'hFF02;
    rom[565] = 16'h0002;
    rom[567] = 16'hFFFF;
    rom[568] = 16'hFF0F;
    rom[569] = 16'hFF0F;
    rom[572] = 16'h122A;
    rom[574] = 16'h6571;
    rom[575] = 16'h0729;
    rom[576] = 16'h060D;
    rom[578] = 16'h3C00;
    rom[579] = 16'h4B00;
    rom[581] = 16'h0F00;
    rom[582] = 16'hFFFF;
    rom[583] = 16'hFFFF;
    rom[584] = 16'h0E0E;
    rom[585] = 16'h0004;
    rom[587] = 16'h4B00;
    rom[588] = 16'hFF01;
    rom[589] = 16'hFF02;
    rom[593] = 16'h0002;
    rom[595] = 16'hFFFF;
    rom[596] = 16'hFF0F;
    rom[597] = 16'hFF0F;
    rom[600] = 16'h122A;
    rom[602] = 16'h6571;
    rom[603] = 16'h0729;
    rom[604] = 16'hC202;
    rom[605] = 16'hFF00;
    rom[606] = 16'h8000;
    rom[607] = 16'hC202;
    rom[609] = 16'h0F00;
    rom[610] = 16'hFFFF;
    rom[611] = 16'hFFFF;
    rom[612] = 16'h0E0E;
    rom[613] = 16'h0004;
    rom[615] = 16'h4B00;
    rom[616] = 16'hFF01;
    rom[617] = 16'hFF02;
    rom[621] = 16'h0002;
    rom[623] = 16'hFFFF;
    rom[624] = 16'hFF0F;
    rom[625] = 16'hFF0F;
    rom[628] = 16'h122A;
    rom[630] = 16'h6571;
    rom[631] = 16'h0729;
    rom[632] = 16'hC202;
    rom[633] = 16'hFF00;
    rom[634] = 16'h8000;
    rom[635] = 16'hC202;
    rom[640] = 16'h0E0E;
    rom[641] = 16'h0004;
    rom[643] = 16'h4B00;
    rom[644] = 16'hFF01;
    rom[645] = 16'hFF02;
    rom[649] = 16'h0002;
    rom[651] = 16'hFFFF;
    rom[652] = 16'hFF0F;
    rom[653] = 16'hFF0F;
    rom[656] = 16'h122A;
    rom[658] = 16'h6571;
    rom[659] = 16'h0729;
    rom[660] = 16'hC202;
    rom[661] = 16'hFF00;
    rom[662] = 16'h8000;
    rom[663] = 16'hC202;
    rom[670] = 16'hC202;
    rom[671] = 16'h0200;
    rom[673] = 16'h0002;
    rom[675] = 16'hFFFF;
    rom[676] = 16'hFF0F;
    rom[677] = 16'hFF0F;
    rom[680] = 16'h122A;
    rom[682] = 16'h6571;
    rom[683] = 16'h0729;
    rom[684] = 16'hC202;
    rom[685] = 16'hFF00;
    rom[686] = 16'h8000;
    rom[687] = 16'hC202;
    rom[694] = 16'hC202;
    rom[695] = 16'h0200;
    rom[697] = 16'hC202;
    rom[700] = 16'h100F;
    rom[702] = 16'h1811;
    rom[704] = 16'h122A;
    rom[706] = 16'h6571;
    rom[707] = 16'h0729;
    rom[708] = 16'hC202;
    rom[709] = 16'hFF00;
    rom[710] = 16'h8000;
    rom[711] = 16'hC202;
    rom[718] = 16'hC202;
    rom[719] = 16'h0200;
    rom[721] = 16'hC202;
    rom[724] = 16'h100F;
    rom[726] = 16'h1811;
    rom[732] = 16'h100F;
    rom[740] = 16'hC202;
    rom[741] = 16'h0200;
    rom[743] = 16'hC202;
    rom[746] = 16'h100F;
    rom[748] = 16'h1811;
    rom[754] = 16'h100F;
    rom[768] = 16'h100F;
    rom[770] = 16'h1811;
    rom[776] = 16'h100F;
    rom[800] = 16'h100F;
    rom[832] = 16'h0601;
    rom[836] = 16'h060D;
    rom[838] = 16'h3C00;
    rom[839] = 16'h4B00;
    rom[840] = 16'h0E0E;
    rom[841] = 16'h0004;
    rom[843] = 16'h4B00;
    rom[844] = 16'hFF01;
    rom[845] = 16'hFF02;
    rom[848] = 16'h122A;
    rom[850] = 16'h6571;
    rom[851] = 16'h0729;
    rom[852] = 16'hC202;
    rom[853] = 16'hFF00;
    rom[854] = 16'h8000;
    rom[855] = 16'hC202;
    rom[862] = 16'hC202;
    rom[863] = 16'h0200;
    rom[865] = 16'hFF37;
    rom[869] = 16'h0F00;
    rom[870] = 16'hFFFF;
    rom[871] = 16'hFFFF;
    rom[873] = 16'h0002;
    rom[875] = 16'hFFFF;
    rom[876] = 16'hFF0F;
    rom[877] = 16'hFF0F;
    rom[884] = 16'hC202;
    rom[885] = 16'h0200;
    rom[887] = 16'hC202;
    rom[890] = 16'h100F;
    rom[892] = 16'h1811;
  end

  function automatic [15:0] iso_word(input [9:0] a, input [19:0] cap, input [7:0] m,
                                     input [5:0] sec, input [6:0] fr,
                                     input [7:0] mb, input [7:0] sb, input [7:0] fb);
    case (a)
      10'd4:   iso_word = 16'h0101;
      10'd8:   iso_word = 16'h0014;
      10'd10:  iso_word = {cap[7:0], 8'h14};
      10'd11:  iso_word = {4'd0, cap[19:8]};
      10'd258: iso_word = {4'd0, cap[19:16], 8'h00};
      10'd259: iso_word = {cap[7:0], cap[15:8]};
      10'd513, 10'd769: iso_word = 16'h0002;
      10'd514: iso_word = {m, 8'h00};
      10'd515: iso_word = {1'b0, fr, 2'b00, sec};
      10'd770: iso_word = {mb, 8'h00};
      10'd771: iso_word = {fb, sb};
      default: iso_word = 16'h0000;
    endcase
  endfunction

  reg [9:0]  hdr_addr;
  reg [15:0] vh_q;
  wire [15:0] hq = is_pcd ? buf_q : vh_q;
  always @(posedge clk) vh_q <= iso_word(hdr_addr, iso_cap, lo_m, lo_s, lo_f, lo_mb, lo_sb, lo_fb);

  reg [2:0]  pp;
  reg [6:0]  sc_e, sc_r;
  reg [19:0] sc_rel;
  // atapicmd.c readsubch: `pos = drv->dacurpos; if ((daflag == 0x12) || (daflag == 0x13)) pos += (rand() & 7);` - a paused or completed drive's position wanders
  // by up to 7 frames. Policenauts' ITP.EXE leaves the end-of-clip wait only when the Q channel's relative position goes backwards.
  reg [19:0] sc_pos;
  reg [7:0]  sc_rnd = 8'h5A;
  reg [3:0]  sc_hi;

  wire [20:0] sc_diff = {1'b0, sc_pos} - {1'b0, sc_hi, hq[7:0], hq[15:8]};

  wire [8:0] bt   = bi_a - 9'd2;
  wire [6:0] te_a = toc_e0 + 7'(bt[8:2]);
  always @* begin
    hdr_addr = 10'd0;
    if (st == S_BUILD) begin
      case (bt[1:0])
        2'd0: hdr_addr = 10'd8 + {2'd0, te_a, 1'b0};
        2'd2: hdr_addr = toc_base + {2'd0, te_a, 1'b0};
        2'd3: hdr_addr = toc_base + {2'd0, te_a, 1'b1};
        default: ;
      endcase
    end else if (st == S_PREP) begin
      case (pp)
        3'd0: hdr_addr = 10'd256 + {2'd0, sc_e, 1'b0};
        3'd1: hdr_addr = 10'd257 + {2'd0, sc_e, 1'b0};
        default: hdr_addr = 10'd8 + {2'd0, sc_r, 1'b0};
      endcase
    end
  end
  always @* begin
    if (st == S_BUILD || st == S_PREP) buf_raddr = {1'b1, hdr_addr};
    else                               buf_raddr = {1'b0, ptr};
  end

  wire [4:0] mq = bi_a[4:0] - 5'd4;
  reg  [2:0] ms_pidx;
  always @* begin
    case (ms_page)
      6'h01:   ms_pidx = 3'd0;
      6'h0D:   ms_pidx = 3'd1;
      6'h0E:   ms_pidx = 3'd2;
      6'h2A:   ms_pidx = 3'd3;
      6'h0F:   ms_pidx = 3'd4;
      default: ms_pidx = 3'd5;
    endcase
  end
  reg  [9:0] rom_addr;
  always @* begin
    case (bk)
      K_IDENT: rom_addr = {1'b0, bi_a};
      K_INQ:   rom_addr = ROM_INQ + {1'b0, bi_a};
      default: rom_addr = {1'b1, ms_pidx, ms_chg, mq};
    endcase
  end
  reg [15:0] rom_q;
  always @(posedge clk) rom_q <= rom[rom_addr];

  wire [8:0] bt_b = bi_b - 9'd2;
  wire [6:0] te_b = toc_e0 + 7'(bt_b[8:2]);
  reg  [15:0] bword;
  always @* begin
    bword = 16'h0000;
    case (bk)
      K_IDENT, K_INQ: bword = rom_q;
      // REQUEST SENSE (atapicmd.c 0x03).
      K_SENSE: case (bi_b[3:0])
                 4'd0: bword = 16'h0070;
                 4'd1: bword = {12'd0, sk_val(skc)};
                 4'd3: bword = 16'h0B00;
                 4'd6: bword = asc_val(ascc);
                 default: ;
               endcase
      // READ CAPACITY: NP2kai returns sxsi->totals (the sector count, not the last LBA MMC defines) and 2048.
      K_CAP:   case (bi_b[1:0])
                 2'd0: bword = {4'd0, totals[19:16], 8'h00};
                 2'd1: bword = {totals[7:0], totals[15:8]};
                 2'd3: bword = 16'h0008;
                 default: ;
               endcase
      K_MSENSE: begin
        if (bi_b == 9'd0) bword = {ms_len[7:0], ms_len[15:8]};
        else if (bi_b == 9'd1)
          bword = {8'h00, !loaded ? 8'h70 :
                          (ctrl0 == 8'h10) ? 8'h02 : (tracks > 8'd1) ? 8'h03 : 8'h01};
        else if (bi_b >= 9'd4) bword = rom_q;
      end
      // READ SUB-CHANNEL (atapicmd.c 0x42).
      K_SUBCH: case (bi_b[2:0])
                 3'd0: bword = {5'h02, daflag, 8'h00};
                 3'd1: bword = sub_full ? 16'h1200 : 16'h0000;
                 3'd2: bword = (daflag == DA_NONE) ? 16'h0001 : {sub_ctrl, 8'h01};
                 3'd3: bword = (daflag == DA_NONE) ? 16'h0000 : {8'h01, sub_point};
                 3'd4: bword = (daflag == DA_NONE) ? 16'h0000 : {ab_m, 8'h00};
                 3'd5: bword = (daflag == DA_NONE) ? 16'h0000 : {ab_f, ab_s};
                 3'd6: bword = (daflag == DA_NONE) ? 16'h0000 : {rl_m, 8'h00};
                 default: bword = (daflag == DA_NONE) ? 16'h0000 : {rl_f, rl_s};
               endcase
      // READ TOC format 0 (atapicmd.c 0x43).
      K_TOC0: begin
        if (bi_b == 9'd0)      bword = {toc_ds[7:0], toc_ds[15:8]};
        else if (bi_b == 9'd1) bword = {tracks, 8'h01};
        else case (bt_b[1:0])
          2'd0: bword = {hq[7:0], 8'h00};
          2'd1: bword = {8'h00, (te_b == tracks[6:0]) ? 8'hAA : (first_trk + 8'(te_b))};
          default: bword = hq;
        endcase
      end
      K_TOC1: case (bi_b[2:0])
                3'd0: bword = 16'h0A00;
                3'd1: bword = 16'h0101;
                3'd2: bword = 16'h1400;
                3'd3: bword = 16'h0001;
                3'd5: bword = cdb[1][1] ? 16'h0002 : 16'h0000;
                default: ;
              endcase
      // GET CONFIGURATION (atapicmd.c 0x46): 512 zero bytes but [6] = 8 and [10] = 3.
      K_GETCFG: bword = (bi_b == 9'd3) ? 16'h0008 : (bi_b == 9'd5) ? 16'h0003 : 16'h0000;
      default: ;
    endcase
  end

  wire data_in = (st == S_DATA) && status[3];
  always @* begin
    io_dout = 8'hFF;
    // DEV 1 on bank 1: docs/probes/XAUTO2-XE10-IDE640.TXT:7 `IDE bank=01 dh=B0 r640=0E r641=FF FF r64E=0E r64C=0E`.
    // No capture reads 0x0642-0x064A or 0x074C there (todo/storage/ide-absent-readback.md).
    if (!sel && (io_addr == 16'h0640 || io_addr == 16'h064C || io_addr == 16'h064E)) io_dout = 8'h0E;
    else if (!sel && io_addr == 16'h0641) io_dout = 8'hFF;
    else if (!sel && io_addr == 16'h074C) io_dout = 8'h00;
    else case (io_addr)
      16'h0640: io_dout = data_in ? buf_q[7:0]  : 8'h00;
      16'h0641: io_dout = data_in ? buf_q[15:8] : 8'h00;
      16'h0642: io_dout = error;
      16'h0644: io_dout = sc;
      16'h0646: io_dout = sn;
      16'h0648: io_dout = cy[7:0];
      16'h064A: io_dout = cy[15:8];
      16'h064C: io_dout = drhd;
      16'h064E, 16'h074C: io_dout = status;
      default: ;
    endcase
  end

  reg mounted_d = 1'b0;
  wire mount_edge = img_mounted && !mounted_d;

  wire [31:0] cdb_lba  = {cdb[2], cdb[3], cdb[4], cdb[5]};
  wire [15:0] cdb_len78 = {cdb[7], cdb[8]};
  wire [19:0] msf_pos_q, msf_len_q;
  wire        msf_hold;
  // READ TOC's start track (atapicmd.c: 0 = 1, 0xAA = the lead-out)
  wire [7:0]  toc_st = (cdb[6] == 8'h00) ? 8'd1 : (cdb[6] == 8'hAA) ? tracks + 8'd1 : cdb[6];
  wire        toc_ok = (toc_st >= 8'd1) && (toc_st <= tracks + 8'd1);
  wire [7:0]  toc_ent = tracks - toc_st + 8'd2;
  wire [5:0]  pcode = cdb[2][5:0];
  wire [11:0] ms_cnt = (pcode == 6'h0F) ? 12'd24 : (pcode == 6'h01) ? 12'd16 :
                       (pcode == 6'h0D) ? 12'd16 : (pcode == 6'h0E) ? 12'd24 :
                       (pcode == 6'h2A) ? 12'd28 : 12'd60;
  wire        ms_known = (pcode == 6'h0F) || (pcode == 6'h01) || (pcode == 6'h0D) ||
                         (pcode == 6'h0E) || (pcode == 6'h2A) || (pcode == 6'h3F);

  wire [11:0] bxfer12 = (b_alloc[15:12] != 4'd0 || b_alloc[11:0] > b_full) ? b_full : b_alloc[11:0];
  wire [15:0] bxfer  = {4'd0, bxfer12};
  wire [8:0]  bn     = 9'((bxfer + 16'd1) >> 1);
  wire [15:0] ms_len = bxfer - 16'd2;
  wire [15:0] toc_ds = {4'd0, b_full} - 16'd2;

  wire abort_now = io_wr && bank1 &&
                   ((io_addr == 16'h064E && (io_din == 8'h90 || (mine && io_din == 8'h08))) ||
                    (io_addr == 16'h074C && io_din[2] != srst));

  wire exec_go = (st == S_EXEC) && !abort_now && rst_n && !mount_edge &&
                 !((e_st != E_IDLE) && (e_kind != EK_AUDIO)) && !data_pend && !msf_hold;
  generate if (MSF_SERIAL) begin : g_msf_serial
    wire pkt_w4 = rst_n && io_wr && sel && io_addr == 16'h0641 && st == S_PKT && status[3] &&
                  pkt_words == 3'd4;
    reg  msf_is47 = 1'b0;
    always @(posedge clk) if (pkt_w4) msf_is47 <= (cdb[0] == 8'h47);
    wire msf_busy;
    pc9821_atapi_msf_seq u_msf (
        .clk(clk), .start(pkt_w4), .bcd(damsfbcd),
        .bytes({cdb[8], cdb[7], cdb[6], cdb[5], cdb[4], cdb[3]}),
        .busy(msf_busy), .pos(msf_pos_q), .len(msf_len_q),
        .chk_en(exec_go && cmd == 8'hA0 && cdb[0] == 8'h47));
    assign msf_hold = msf_busy && msf_is47 && cmd == 8'hA0;
  end else begin : g_msf_staged
    wire [7:0] ms_a = damsfbcd ? unbcd(cdb[3]) : cdb[3];
    wire [7:0] ms_b = damsfbcd ? unbcd(cdb[4]) : cdb[4];
    wire [7:0] ms_c = damsfbcd ? unbcd(cdb[5]) : cdb[5];
    wire [7:0] me_a = damsfbcd ? unbcd(cdb[6]) : cdb[6];
    wire [7:0] me_b = damsfbcd ? unbcd(cdb[7]) : cdb[7];
    wire [7:0] me_c = damsfbcd ? unbcd(cdb[8]) : cdb[8];
    wire [47:0] msf_b_q;
    wire [39:0] msf_f_q;
    wire [19:0] msf_start_f = frames(msf_b_q[7:0],   msf_b_q[15:8],  msf_b_q[23:16]);
    wire [19:0] msf_end_f   = frames(msf_b_q[31:24], msf_b_q[39:32], msf_b_q[47:40]);
    wire [20:0] msf_pos_s = {1'b0, msf_f_q[19:0]} - 21'd150;
    wire [20:0] msf_len_s = {1'b0, msf_f_q[39:20]} - {1'b0, msf_f_q[19:0]};
    wire [19:0] msf_pos_n = msf_pos_s[20] ? 20'd0 : msf_pos_s[19:0];
    wire [19:0] msf_len_n = msf_len_s[20] ? 20'd0 : msf_len_s[19:0];
    pc9821_static_stage #(.W(48), .DEPTH(1)) u_msf_bytes (
        .clk(clk), .d({me_c, me_b, me_a, ms_c, ms_b, ms_a}), .q(msf_b_q), .chk_en(exec_go));
    pc9821_static_stage #(.W(40), .DEPTH(1)) u_msf_frames (
        .clk(clk), .d({msf_end_f, msf_start_f}), .q(msf_f_q), .chk_en(exec_go));
    pc9821_static_stage #(.W(40), .DEPTH(1)) u_msf_clamp (
        .clk(clk), .d({msf_len_n, msf_pos_n}), .q({msf_len_q, msf_pos_q}), .chk_en(exec_go));
    assign msf_hold = 1'b0;
  end endgenerate
  // READ(10) out of range: sxsi_read fails with ILLEGAL REQUEST, ASC 0x21 (atapicmd.c atapi_dataread).
  function automatic in_range(input [31:0] lba, input [19:0] tot);
    in_range = (lba[31:20] == 12'd0) && (lba[19:0] < tot);
  endfunction
  wire tur_change = (cdb[0] == 8'h00) && loaded && changed;
  // A disc change fails the READ(10) in flight: NP2kai reads one sector per data phase (atapicmd.c atapi_dataread) and a swap ejects the old disc
  // (fdd/sxsi.c sxsi_devopen `sxsi->flag = 0;`), so the next sxsi_read fails: `drv->asc = 0x21; senderror(drv);`.
  wire read_active = (cmd == 8'hA0) && ((st == S_FETCH) || (st == S_DATA && dp_read));
  reg  rd_medchg = 1'b0;
  wire rd_fail = rd_medchg || mount_edge;
  wire player_pos_cmd  = AUDIO_EN && exec_go && cmd == 8'hA0 &&
                         (tur_change || cdb[0] == 8'h1B || cdb[0] == 8'h2B ||
                          cdb[0] == 8'h45 || cdb[0] == 8'h47);
  // A mount event takes the medium from a playing drive: NP2kai's mixer then finds the sxsi device not READY and stops the play with 0x14
  // (ideio.c playdevaudio `drv->daflag = 0x14;`), dacurpos kept. A paused play (0x12) is included: NP2kai's paused mixer is not running and
  // atapi_cmd_pauseresume tests only `if (drv->daflag == 0x12)`, so RESUME after a disc swap resumes on the new disc there too.
  wire mount_stop      = AUDIO_EN && mount_edge;
  // The core reset stops the player (NP2kai ideio_reset): daflag 0x15, positions 0.
  wire reset_stop      = AUDIO_EN && !rst_n;
  wire player_flag_cmd = player_pos_cmd || mount_stop || reset_stop ||
                         (AUDIO_EN && exec_go && cmd == 8'hA0 && cdb[0] == 8'h4B);
  wire pause_now       = AUDIO_EN && exec_go && cmd == 8'hA0 && cdb[0] == 8'h4B &&
                         !cdb[8][0] && daflag == DA_PLAY;
  assign cdda_flush    = player_pos_cmd || pause_now || mount_stop || reset_stop;
  wire da_lead_now     = (daflag == DA_PLAY) ? (dacurpos != daplaypos)
                       : ((daflag == DA_PAUSE || daflag == DA_ERR) && da_lead);
  wire audio_stale_now = da_stale || (cdda_flush && audio_in_flight);
  wire audio_adv       = e_done && (e_kind == EK_AUDIO) && !da_stale;
  wire [19:0] play_next = daplaypos + {19'd0, cdda_played};
  // NP2kai's dacurpos counts a sector the moment its mixer reads it (ideio.c playdevaudio: `drv->dacurpos++;` right after sxsicd_readraw).
  wire        stop_lead = (dacurpos + (audio_adv ? {17'd0, e_nsec} : 20'd0)) != play_next;
  wire        fetch4    = cdda_req4 && dalength >= 20'd4 && (dacurpos + 20'd4) <= totals;
  wire cv_start_abs = (st == S_PREP) && (pp == 3'd4) && !cv_busy;
  wire cv_start_rel = (st == S_PREP) && (pp == 3'd5) && cv_done && !cv_owner_mount;
  wire cv_start_iso = iso_msf_pend && !cv_busy && !cv_start_abs;
  wire hdr_done = e_done && (e_kind == EK_HDR);
  reg [26:0] rd_q = 27'd0;
  reg [7:0]  rd_r = 8'd0;
  reg [4:0]  rd_n = 5'd0;
  reg        rd_ok = 1'b0;
  wire [8:0] rd_t  = {rd_r, rd_q[26]};
  /* verilator lint_off UNUSEDSIGNAL */
  wire [9:0] rd_dif = {1'b0, rd_t} - 10'd147;
  /* verilator lint_on UNUSEDSIGNAL */
  wire       rd_ge = !rd_dif[9];
  wire       raw_size_ok = rd_ok && rd_n == 5'd0 && rd_r == 8'd0;
  wire toc_success = loaded && ((cdb[9][7:6] == 2'd0 && toc_ok) || cdb[9][7:6] == 2'd1);

  // Completion forms of atapicmd.c (senddata / cmddone / senderror / sendabort) and ideio.c cmdabort.
  task automatic t_cmddone;
    begin
      sc <= INTR_IO | INTR_CD;
      status <= (status & ~(ST_BSY | ST_DRQ | ST_DSC | ST_ERR)) | ST_DRDY | ST_DSC;
      error <= 8'h00; skc <= SKC_NONE; ascc <= ASCC_NONE;
      st <= S_IDLE;
      if (!nien) irq_pend <= 1'b1;
    end
  endtask
  task automatic t_senderror(input [3:0] key, input [15:0] code, input set);
    begin
      sc <= INTR_IO | INTR_CD;
      status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_DRQ)) | ST_ERR | ST_DSC;
      if (set) begin error <= {key, error[3:0]}; skc <= sk_enc(key); ascc <= asc_enc(code); end
      st <= S_IDLE;
      if (!nien) irq_pend <= 1'b1;
    end
  endtask
  task automatic t_sendabort;
    begin
      skc <= SKC_ABORTED; error <= ERR_ABRT;
      sc <= INTR_IO | INTR_CD;
      status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_DRQ)) | ST_ERR | ST_DSC;
      st <= S_IDLE;
      if (!nien) irq_pend <= 1'b1;
    end
  endtask
  task automatic t_ata_abort;
    begin
      status <= ST_DRDY | ST_ERR; error <= ERR_ABRT;
      st <= S_IDLE;
      if (!nien) irq_pend <= 1'b1;
    end
  endtask
  task automatic t_signature;
    begin
      drhd[3:0] <= 4'd0; sc <= 8'h01; sn <= 8'h01; cy <= 16'hEB14;
    end
  endtask
  task automatic t_build(input [3:0] kind, input [11:0] full, input [15:0] alloc);
    begin
      bk <= kind; b_full <= full; b_alloc <= alloc;
      bi_a <= 9'd0; bv_b <= 1'b0;
      st <= S_BUILD;
    end
  endtask

  always @(posedge clk) begin
    if (!rst_n) begin
      bank1 <= 1'b0; dev1 <= 1'b0;
      // STATUS 0x00 and ERROR 0x01 after reset: NP2kai's devinit clears ERROR for a CD, but the Xe10 IDE ROM's pre-reset presence test reads STATUS,
      // the ATAPI signature (0x64A = 0xEB, 0x648 = 0x14), then 0x642 and accepts only 0x01 for a master (BANK3@0x0D39-0x0DA6); with 0x00 the ROM drops the CD.
      status <= 8'h00; error <= ERR_AMNF;
      sc <= 8'h01; sn <= 8'h01; cy <= 16'hEB14; drhd <= 8'h00;
      nien <= 1'b0; srst <= 1'b0; skc <= SKC_NONE; ascc <= ASCC_NONE;
      irq_pend <= 1'b0;
      st <= S_IDLE; cmd <= 8'h00; pkt_words <= 3'd0; data_lo <= 8'h00;
      ptr <= 10'd0; dp_words <= 11'd0; dp_read <= 1'b0; rd_lba <= 20'd0; rd_left <= 16'd0;
      bk <= K_IDENT; bi_a <= 9'd0; bi_b <= 9'd0; bv_b <= 1'b0; b_full <= 12'd0; b_alloc <= 16'd0;
      toc_e0 <= 7'd0; toc_base <= 10'd256; ms_page <= 6'h00; ms_chg <= 1'b0;
      sub_full <= 1'b0; sub_ctrl <= 8'h00; sub_point <= 8'h00;
      ab_m <= 8'd0; ab_s <= 8'd0; ab_f <= 8'd0; rl_m <= 8'd0; rl_s <= 8'd0; rl_f <= 8'd0;
      damsfbcd <= 1'b0;
      pp <= 3'd0; sc_e <= 7'd0; sc_r <= 7'd0; sc_rel <= 20'd0; sc_hi <= 4'h0;
      buf_we <= 1'b0; buf_waddr <= 11'd0; buf_wdata <= 16'd0;
      rd_medchg <= 1'b0;
      for (int i = 0; i < 12; i++) cdb[i] <= 8'h00;
    end else begin
      buf_we <= 1'b0;
      rd_medchg <= (rd_medchg && !exec_go) || (mount_edge && read_active);

      if (io_wr) begin
        case (io_addr)
          16'h0432: if (!io_din[7]) bank1 <= io_din[0];
          16'h064C: if (bank1) begin
                      dev1 <= io_din[4];
                      drhd <= io_din;
                    end
          16'h074C: if (bank1) begin
                      nien <= io_din[1];
                      srst <= io_din[2];
                      // ideio_o74c: SRST set clears status and error of both drives; its release re-establishes the signature with DRDY|DSC|ERR and ERROR = AMNF.
                      if (io_din[2] && !srst) begin
                        status <= 8'h00; error <= 8'h00; st <= S_IDLE;
                      end else if (!io_din[2] && srst) begin
                        t_signature;
                        status <= ST_DRDY | ST_DSC | ST_ERR; error <= ERR_AMNF; st <= S_IDLE;
                      end
                    end
          default: ;
        endcase
        if (sel) case (io_addr)
          16'h0644: sc <= io_din;
          16'h0646: sn <= io_din;
          16'h0648: cy[7:0] <= io_din;
          16'h064A: cy[15:8] <= io_din;
          16'h0640: data_lo <= io_din;
          16'h0641: if (st == S_PKT && status[3]) begin
                      cdb[{pkt_words, 1'b0}]        <= data_lo;
                      cdb[{pkt_words, 1'b0} + 4'd1] <= io_din;
                      pkt_words <= pkt_words + 3'd1;
                      if (pkt_words == 3'd5) begin
                        status <= (status & ~ST_DRQ) | ST_BSY;
                        st <= S_EXEC;
                      end
                    end
          default: ;
        endcase
        // ATA commands (ideio_o64e). 0x90 reaches both drives of the bank.
        if (io_addr == 16'h064E && bank1 && (mine || io_din == 8'h90)) begin
          case (io_din)
            8'h90: begin   // EXECUTE DEVICE DIAGNOSTIC: drvreset, ERROR 0x01, no interrupt
              t_signature; status <= 8'h00; error <= ERR_AMNF; st <= S_IDLE;
            end
            8'h08: begin   // DEVICE RESET: drvreset (status 0), ERROR 0x01, interrupt
              t_signature; status <= 8'h00; error <= ERR_AMNF; st <= S_IDLE;
              if (!nien) irq_pend <= 1'b1;
            end
            default: if (st == S_IDLE || st == S_PKT || st == S_DATA) case (io_din)
              8'hA0: begin   // PACKET: DRDY|DRQ|DSC, interrupt reason CoD, no interrupt
                sc <= (sc & ~8'h06) | INTR_CD;
                status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_ERR)) |
                          ST_DRDY | ST_DRQ | ST_DSC;
                error <= 8'h00; pkt_words <= 3'd0; cmd <= 8'hA0; st <= S_PKT;
              end
              8'hA1: begin   // IDENTIFY PACKET DEVICE (built in S_EXEC, like a packet reply)
                status <= ST_DRDY | ST_DSC | ST_BSY; error <= 8'h00; cmd <= 8'hA1;
                st <= S_EXEC;
              end
              8'hEC: begin t_signature; t_ata_abort; end   // drvreset + cmdabort
              8'h40, 8'h41: begin status <= status & ~ST_BSY; if (!nien) irq_pend <= 1'b1; end
              8'hE0: if (!nien) irq_pend <= 1'b1;
              8'hE1: if (status[6]) begin
                       status <= ST_DRDY | ST_DSC; error <= 8'h00; if (!nien) irq_pend <= 1'b1;
                     end else t_ata_abort;
              8'hE5: begin sc <= 8'hFF; status <= status & ~ST_BSY; if (!nien) irq_pend <= 1'b1; end
              8'hE7: begin status <= ST_DRDY; error <= 8'h00; if (!nien) irq_pend <= 1'b1; end
              8'hDE, 8'hDF: begin
                status <= (status | ST_DRDY) & ~(ST_BSY | ST_DMRD | ST_DRQ | ST_ERR);
                if (!nien) irq_pend <= 1'b1;
              end
              8'hF8: begin
                sn <= totals[7:0]; cy <= {4'd0, totals[19:8]}; drhd[3:0] <= 4'd0;
                if (!nien) irq_pend <= 1'b1;
              end
              8'h10, 8'h11, 8'h12, 8'h13, 8'h14, 8'h15, 8'h16, 8'h17,
              8'h18, 8'h19, 8'h1A, 8'h1B, 8'h1C, 8'h1D, 8'h1E, 8'h1F,
              8'h20, 8'h21, 8'h30, 8'h31, 8'h91, 8'hB0, 8'hC4, 8'hC5, 8'hC6, 8'hDA,
              8'hEF: t_ata_abort;
              default: ;   // NOP (0x00) and the opcodes ideio.c only traces
            endcase
          endcase
        end
      end

      if (io_rd && sel) begin
        // ideio_i64e: a status read lowers the interrupt (when nIEN is clear)
        if (io_addr == 16'h064E && !nien) irq_pend <= 1'b0;
        // An ERROR read does not clear STATUS.ERR: NP2kai ideio_i642 clears it, but the Xe10 IDE ROM's interrupt handler reads ERROR then STATUS (BANK3@0x1A1C-0x1A27)
        // and classifies IDENTIFY DEVICE by that STATUS's ERR (BANK3@0x1514/0x1533); with the clear it registered the CD as a hard disk.
      end
      if (io_rd && sel && io_addr == 16'h0641 && data_in) begin
        if ({1'b0, ptr} + 11'd1 < dp_words) ptr <= ptr + 10'd1;
        else begin
          ptr <= 10'd0;
          if (cmd != 8'hA0) begin
            status <= status & ~ST_DRQ; st <= S_IDLE;
          end else if (!dp_read || rd_left == 16'd0) t_cmddone;
          else if (rd_fail || !(rd_lba < totals))
            t_senderror(SK_ILLEGAL, ASC_LBA_OUT_OF_RANGE, 1'b1);
          else begin
            status <= (status & ~ST_DRQ) | ST_BSY;
            st <= S_FETCH;
          end
        end
      end

      if (st == S_BUILD && !abort_now) begin
        bi_a <= bi_a + 9'd1;
        bi_b <= bi_a; bv_b <= (bi_a < bn);
        if (bv_b) begin
          buf_we <= 1'b1; buf_waddr <= {2'b00, bi_b}; buf_wdata <= bword;
        end
        if (bi_a == bn) begin
          // senddata: interrupt reason IO, the byte count, DRQ|DSC, the sense cleared (atapicmd.c).
          if (cmd == 8'hA0) begin
            sc <= INTR_IO; cy <= bxfer; skc <= SKC_NONE; ascc <= ASCC_NONE;
          end
          status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_ERR)) | ST_DRQ | ST_DSC;
          error <= 8'h00;
          ptr <= 10'd0; dp_words <= {2'd0, bn}; dp_read <= 1'b0;
          st <= S_DATA;
          if (!nien) irq_pend <= 1'b1;
        end
      end

      if (exec_go) begin
        if (cmd == 8'hA1) t_build(K_IDENT, 12'd512, 16'd512);
        else case (cdb[0])
          8'h00: begin   // TEST UNIT READY
            if (!loaded) t_senderror(SK_NOT_READY, ASC_NO_MEDIUM, 1'b1);
            else if (changed) begin
              // The first TUR after a change: NOT READY with ASC 0x28 in NEC mode (NECCDD) or 0x3A otherwise (atapicmd.c, not MMC's UNIT ATTENTION 6/28).
              t_senderror(SK_NOT_READY, damsfbcd ? ASC_NOT_READY_TO_READY : ASC_NO_MEDIUM, 1'b1);
            end else t_cmddone;
          end
          8'h03: t_build(K_SENSE, 12'd18, {8'd0, cdb[4]});
          8'h12: t_build(K_INQ, 12'd36, {8'd0, cdb[4]});
          8'h1B: begin   // START/STOP UNIT (stops the player; no tray to move)
            if (cdb[4][7:4] != 4'd0 || cdb[4][1]) t_senderror(SK_ILLEGAL, ASC_INVALID_FIELD, 1'b1);
            else if (!loaded) begin
              if (cdb[4][0]) t_senderror(4'd0, 16'd0, 1'b0);
              else t_senderror(SK_NOT_READY, ASC_NO_MEDIUM, 1'b1);
            end else t_cmddone;
          end
          8'h1E: t_cmddone;   // PREVENT/ALLOW MEDIUM REMOVAL
          8'h25: t_build(K_CAP, 12'd8, 16'd8);
          8'h28: begin   // READ(10)
            rd_lba <= cdb_lba[19:0]; rd_left <= cdb_len78;
            if (cdb_len78 == 16'd0) t_sendabort;
            else if (!in_range(cdb_lba, totals))
              t_senderror(SK_ILLEGAL, ASC_LBA_OUT_OF_RANGE, 1'b1);
            else st <= S_FETCH;
          end
          8'h2B: t_cmddone;   // SEEK (the player side is below)
          8'h55: begin   // MODE SELECT: accepted without its parameter list (NP2kai workaround)
            if (cdb[1][0]) t_senderror(SK_ILLEGAL, ASC_INVALID_FIELD, 1'b1);
            else t_cmddone;
          end
          8'h5A: begin   // MODE SENSE(10)
            if (cdb_len78 >= 16'd8 && !ms_known) t_senderror(SK_ILLEGAL, ASC_INVALID_FIELD, 1'b1);
            else begin
              ms_page <= pcode;
              ms_chg <= cdb[2][6];
              // NEC page 0x0F switches the drive to BCD MSF (atapicmd.c damsfbcd)
              if (pcode == 6'h0F && cdb_len78 >= 16'd24) damsfbcd <= 1'b1;
              t_build(K_MSENSE, ms_cnt, cdb_len78);
            end
          end
          8'h42: begin   // READ SUB-CHANNEL
            sub_full <= cdb[2][6];
            if (!loaded) t_senderror(4'd0, 16'd0, 1'b0);
            else if (!cdb[2][6]) t_build(K_SUBCH, 12'd4, cdb_len78);
            else if (cdb[3] != 8'h01) t_senderror(4'd0, 16'd0, 1'b0);
            else if (!AUDIO_EN || daflag == DA_NONE) t_build(K_SUBCH, 12'd16, cdb_len78);
            else begin
              pp <= 3'd0; sc_e <= 7'd0; sc_r <= 7'd0; sc_rel <= 20'd0; st <= S_PREP;
              sc_pos <= daplaypos + {19'd0, da_lead_now} +
                        ((daflag == DA_PAUSE || daflag == DA_DONE) ? {17'd0, sc_rnd[2:0]} : 20'd0);
              sc_rnd <= {sc_rnd[6:0], 1'b0} ^ (sc_rnd[7] ? 8'h1D : 8'h00);
            end
          end
          8'h43: begin   // READ TOC
            toc_base <= !cdb[1][1] ? 10'd256 : damsfbcd ? 10'd768 : 10'd512;
            if (!loaded) t_senderror(4'd0, 16'd0, 1'b0);
            else if (cdb[9][7:6] == 2'd0) begin
              if (!toc_ok) t_senderror(4'd0, 16'd0, 1'b0);
              else begin
                toc_e0 <= 7'(toc_st - 8'd1);
                t_build(K_TOC0, {1'b0, toc_ent, 3'd0} + 12'd4, cdb_len78);
              end
            end else if (cdb[9][7:6] == 2'd1) t_build(K_TOC1, 12'd12, cdb_len78);
            else t_senderror(4'd0, 16'd0, 1'b0);
          end
          8'h46: t_build(K_GETCFG, 12'd512,   // NP2kai reads the length byte-swapped
                         ({cdb[8], cdb[7]} == 16'd0) ? 16'd12 : {cdb[8], cdb[7]});
          8'h45, 8'h47, 8'h4B: if (AUDIO_EN) t_cmddone; else t_sendabort;
          // 0x4E STOP PLAY/SCAN and 0xBD MECHANISM STATUS abort as in NP2kai (atapicmd_a0's default `sendabort(drv);`). 0xBE READ CD / 0xB9 READ CD MSF
          // are implemented by NP2kai (atapi_cmd_read_cd, atapi_cmd_read_cd_msf) and not here.
          default: t_sendabort;
        endcase
      end

      if (st == S_PREP && !abort_now) begin
        case (pp)
          3'd0: pp <= 3'd1;
          3'd1: begin sc_hi <= hq[11:8]; pp <= 3'd2; end
          3'd2: begin
            if (!sc_diff[20] || sc_e == 7'd0) begin
              sc_r <= sc_e; sc_rel <= sc_diff[19:0];
            end
            if (sc_e + 7'd1 >= tracks[6:0]) pp <= 3'd3;
            else begin sc_e <= sc_e + 7'd1; pp <= 3'd0; end
          end
          3'd3: pp <= 3'd4;
          3'd4: begin
            sub_ctrl <= hq[7:0]; sub_point <= first_trk + {1'b0, sc_r};
            if (cv_start_abs) pp <= 3'd5;
          end
          3'd5: if (cv_start_rel) begin
            ab_m <= cv_mf; ab_s <= cv_sf; ab_f <= cv_ff; pp <= 3'd6;
          end
          3'd6: if (cv_done && !cv_owner_mount) begin
            rl_m <= cv_mf; rl_s <= cv_sf; rl_f <= cv_ff;
            t_build(K_SUBCH, 12'd16, cdb_len78);
          end
          default: ;
        endcase
      end

      if (st == S_FETCH && e_done && e_kind == EK_DATA && !abort_now && rd_medchg)
        t_senderror(SK_ILLEGAL, ASC_LBA_OUT_OF_RANGE, 1'b1);
      else if (st == S_FETCH && e_done && e_kind == EK_DATA && !abort_now) begin
        // atapi_dataread: interrupt reason IO, 2048 bytes, DRQ, interrupt
        rd_lba <= rd_lba + 20'd1; rd_left <= rd_left - 16'd1;
        sc <= INTR_IO; cy <= 16'd2048;
        status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_ERR)) | ST_DRQ;
        error <= 8'h00; skc <= SKC_NONE; ascc <= ASCC_NONE;
        ptr <= 10'd0; dp_words <= 11'd1024; dp_read <= 1'b1;
        st <= S_DATA;
        if (!nien) irq_pend <= 1'b1;
      end

    end

    if (e_word && e_kind != EK_AUDIO) begin
      buf_we <= 1'b1;
      buf_waddr <= {(e_kind == EK_HDR), e_rel[9:0]};
      buf_wdata <= hs_dout;
    end
  end

  wire read_first = exec_go && cmd == 8'hA0 && cdb[0] == 8'h28 && cdb_len78 != 16'd0 &&
                    in_range(cdb_lba, totals);
  wire read_next  = io_rd && sel && io_addr == 16'h0641 && data_in && cmd == 8'hA0 &&
                    !({1'b0, ptr} + 11'd1 < dp_words) && dp_read && rd_left != 16'd0 &&
                    !rd_fail && (rd_lba < totals);
  wire fetch_req = (read_first || read_next) && rst_n && !abort_now;
  wire e_take_data = (e_st == E_IDLE) && data_pend && !hdr_pend;

  always @(posedge clk) begin
    cdda_wr <= 1'b0;
    mounted_d <= img_mounted;

    if (cv_start_abs || cv_start_rel || cv_start_iso) begin
      cv_busy <= 1'b1; cv_ph <= 1'b0; cv_m <= 8'd0; cv_s <= 6'd0;
      cv_owner_mount <= cv_start_iso;
      cv_x <= cv_start_rel ? {1'b0, sc_rel} : {1'b0, cv_start_iso ? iso_cap : sc_pos} + 21'd150;
      if (cv_start_iso) iso_msf_pend <= 1'b0;
    end else if (cv_done) begin cv_busy <= 1'b0; cv_owner_mount <= 1'b0; end
    else if (cv_busy) begin
      if (!cv_ph && !cv_step_ge) cv_ph <= 1'b1;
      else begin
        cv_x <= cv_dif[20:0];
        if (cv_ph) cv_s <= cv_s + 6'd1;
        else       cv_m <= cv_m + 8'd1;
      end
    end

    if (mount_edge) begin
      rd_q <= img_size[30:4]; rd_r <= 8'd0; rd_n <= 5'd27;
      rd_ok <= !(|img_size[63:31]) && img_size[3:0] == 4'd0;
    end else if (rd_n != 5'd0) begin
      rd_r <= rd_ge ? rd_dif[7:0] : rd_t[7:0];
      rd_q <= {rd_q[25:0], rd_ge};
      rd_n <= rd_n - 5'd1;
    end
    if (mount_edge) begin
      loaded <= 1'b0; changed <= 1'b0; iso_msf_pend <= 1'b0; is_raw <= 1'b0;
      hdr_pend <= (img_size >= 64'd2048);
      mounting <= (img_size >= 64'd2048);
      iso_cap <= (|img_size[63:31]) ? 20'hFFFFF : img_size[30:11];
    end else if (hdr_done && !hdr_pend) begin
      if (is_pcd) begin loaded <= 1'b1; changed <= 1'b1; mounting <= 1'b0; end
      else begin
        iso_msf_pend <= 1'b1;
        if (raw_sync && raw_size_ok) begin is_raw <= 1'b1; iso_cap <= rd_q[19:0]; end
      end
    end else if (mounting && cv_done && cv_owner_mount && !hdr_pend &&
                 !(e_st != E_IDLE && e_kind == EK_HDR)) begin
      lo_m <= cv_m; lo_s <= cv_s; lo_f <= cv_x[6:0];
      lo_mb <= cv_mb; lo_sb <= cv_sb; lo_fb <= cv_fb;
      tracks <= 8'd1; first_trk <= 8'd1; ctrl0 <= 8'h14;
      loaded <= 1'b1; changed <= 1'b1; mounting <= 1'b0;
    end else if (exec_go && cmd == 8'hA0 &&
                 ((cdb[0] == 8'h00 && loaded) || (cdb[0] == 8'h43 && toc_success))) begin
      changed <= 1'b0;
    end

    // the player (atapicmd.c playaudio / stop_daplay / pauseresume / seek)
    if (AUDIO_EN) begin
      if (reset_stop) begin
        // ideio_reset: `ZeroMemory(&ideio, ...)` stops the play, devinit sets daflag 0x15
        daflag <= DA_NONE; dacurpos <= 20'd0; dalength <= 20'd0; daplaypos <= 20'd0;
        da_lead <= 1'b0;
      end else if (mount_stop) begin
        if (daflag == DA_PLAY) begin
          daflag    <= DA_ERR;
          dacurpos  <= play_next;
          daplaypos <= play_next;
          dalength  <= dacurpos + dalength - play_next;
          da_lead   <= stop_lead;
        end
      end else if (player_pos_cmd) begin
        da_lead <= 1'b0;
        if (tur_change || cdb[0] == 8'h1B) begin
          daflag <= DA_DONE; dacurpos <= 20'd0; dalength <= 20'd0; daplaypos <= 20'd0;
        end else if (cdb[0] == 8'h2B) begin
          daflag <= DA_DONE; dalength <= 20'd0;
          dacurpos  <= in_range(cdb_lba, totals) ? cdb_lba[19:0] : 20'd0;
          daplaypos <= in_range(cdb_lba, totals) ? cdb_lba[19:0] : 20'd0;
        end else if (cdb[0] == 8'h45) begin
          // NP2kai reads the PLAY AUDIO length as (cdb[7] << 16) | cdb[8], a typo for MMC's (cdb[7] << 8) | cdb[8]; MMC's field is used here.
          daflag <= DA_PLAY; dacurpos <= cdb_lba[19:0]; dalength <= {4'd0, cdb_len78};
          daplaypos <= cdb_lba[19:0];
        end else begin
          daflag <= DA_PLAY;
          dacurpos  <= msf_pos_q;
          daplaypos <= msf_pos_q;
          dalength  <= msf_len_q;
        end
      end else if (player_flag_cmd) begin
        if (cdb[8][0]) begin if (daflag == DA_PAUSE) daflag <= DA_PLAY; end
        else if (daflag == DA_PLAY) daflag <= DA_PAUSE;
        if (pause_now) begin
          dacurpos  <= play_next;
          daplaypos <= play_next;
          dalength  <= dacurpos + dalength - play_next;
          da_lead   <= stop_lead;
        end else begin
          if (audio_adv) begin
            dacurpos <= dacurpos + {17'd0, e_nsec}; dalength <= dalength - {17'd0, e_nsec};
          end
          daplaypos <= play_next;
        end
      end else begin
        if (audio_adv) begin
          dacurpos <= dacurpos + {17'd0, e_nsec}; dalength <= dalength - {17'd0, e_nsec};
        end
        daplaypos <= play_next;
        // No medium is 0x14, not 0x13: NP2kai's mixer tests the device first (ideio.c playdevaudio `if ((sxsi == NULL) || (sxsi->devtype != SXSIDEV_CDROM) ||` ...
        // `drv->daflag = 0x14;`) and an eject clears its READY flag (fdd/sxsi.c `sxsi->flag = 0;`).
        if (e_st == E_IDLE && daflag == DA_PLAY &&
            (((dalength == 20'd0 || dacurpos >= totals) && daplaypos >= dacurpos) || !is_pcd ||
             !loaded))
          daflag <= loaded ? DA_DONE : DA_ERR;
      end
    end

    if (AUDIO_EN)
      da_stale <= (cdda_flush && audio_in_flight && !e_done) ||
                  (da_stale && !(e_done && e_kind == EK_AUDIO));

    case (e_st)
      E_IDLE: begin
        if (hdr_pend && !mount_edge && st != S_EXEC && st != S_BUILD && st != S_PREP) begin
          hdr_pend <= 1'b0; e_kind <= EK_HDR; e_st <= E_CALC; is_pcd <= 1'b0;
        end else if (e_take_data) begin
          e_kind <= EK_DATA; e_pos <= rd_lba; e_st <= E_CALC;
        end else if (AUDIO_EN && daflag == DA_PLAY && !hdr_pend && !data_pend &&
                     !player_flag_cmd && cdda_req && dalength != 20'd0 &&
                     dacurpos < totals && is_pcd) begin
          e_kind <= EK_AUDIO; e_pos <= dacurpos; e_st <= E_CALC;
          e_nsec <= fetch4 ? 3'd4 : 3'd1;
        end
      end
      E_CALC: begin
        e_prod_q <= e_l * 32'd2352; e_st <= E_SET;
      end
      E_SET: begin
        e_st <= E_WAIT; sd_rd <= 1'b1; e_odd <= 1'b0;
        if (e_kind == EK_HDR) begin
          sd_lba <= 32'd0; sd_blk_cnt <= 6'd3; e_w0 <= 9'd0; e_n <= 13'd1024;
        end else begin
          sd_lba <= {9'd0, e_off_s[31:9]};
          sd_blk_cnt <= (e_kind != EK_AUDIO) ? 6'(({5'd0, e_off_s[8:0]} + 14'd2047) >> 9)
                      : (e_nsec == 3'd4)     ? 6'(({5'd0, e_off_s[8:0]} + 14'd9407) >> 9)
                                             : 6'(({5'd0, e_off_s[8:0]} + 14'd2351) >> 9);
          e_w0 <= {1'b0, e_off_s[8:1]};
          e_n <= (e_kind != EK_AUDIO) ? 13'd1024 : (e_nsec == 3'd4) ? 13'd4704 : 13'd1176;
        end
      end
      E_WAIT: if (hs_ack) begin sd_rd <= 1'b0; e_st <= E_STREAM; end
      E_STREAM: if (!hs_ack) e_st <= E_IDLE;
      default: e_st <= E_IDLE;
    endcase
    if (fetch_req) data_pend <= 1'b1;
    else if (e_take_data) data_pend <= 1'b0;

    if (e_word) begin
      if (e_kind == EK_HDR) begin
        case (e_rel[9:0])
          10'd0: begin is_pcd <= (hs_dout == 16'h4350); raw_sync <= (hs_dout == 16'hFF00); end
          10'd1: begin is_pcd <= is_pcd && (hs_dout == 16'h3839); raw_sync <= raw_sync && (hs_dout == 16'hFFFF); end
          10'd2: begin is_pcd <= is_pcd && (hs_dout == 16'h4443); raw_sync <= raw_sync && (hs_dout == 16'hFFFF); end
          10'd3: begin is_pcd <= is_pcd && (hs_dout == 16'h3130); raw_sync <= raw_sync && (hs_dout == 16'hFFFF); end
          10'd4: begin
            // NP2kai keeps at most 99 tracks (diskimage/cd/cdd_cue.c `_CDTRK trk[99];`, `if (index < NELEMENTS(trk))`).
            if (is_pcd) begin tracks <= (hs_dout[7:0] > 8'd99) ? 8'd99 : hs_dout[7:0]; first_trk <= hs_dout[15:8]; end
            raw_sync <= raw_sync && (hs_dout == 16'hFFFF);
          end
          10'd5: raw_sync <= raw_sync && (hs_dout == 16'h00FF);
          10'd6: if (is_pcd) leadout[15:0] <= hs_dout;
          10'd7: begin
            if (is_pcd) leadout[19:16] <= hs_dout[3:0];
            raw_sync <= raw_sync && (hs_dout[15:8] == 8'h01 || hs_dout[15:8] == 8'h02);
            raw_m2   <= (hs_dout[15:8] == 8'h02);
          end
          10'd8: if (is_pcd) ctrl0 <= hs_dout[7:0];
          default: ;
        endcase
      end else if (AUDIO_EN && e_kind == EK_AUDIO) begin
        e_odd <= !e_odd;
        if (!e_odd) cdda_data[15:0] <= hs_dout;
        else begin cdda_wr <= !audio_stale_now; cdda_data[31:16] <= hs_dout; end
      end
    end
  end

  wire [31:0] e_l = {12'd0, e_pos};
  wire [31:0] e_off_add = is_raw ? (raw_m2 ? 32'd24 : 32'd16)
                                 : ((e_kind == EK_DATA) ? 32'd2368 : 32'd2352);
  wire [31:0] e_off_s = !(is_pcd || is_raw) ? (e_l << 11) : (e_prod_q + e_off_add);
  /* verilator lint_off UNUSEDSIGNAL */
  wire [31:0] e_off = !(is_pcd || is_raw) ? (e_l << 11) : (e_l * 32'd2352 + e_off_add);
  /* verilator lint_on UNUSEDSIGNAL */

  // synthesis translate_off
  always @(posedge clk)
    if (e_st == E_SET && e_off_s != e_off)
      $fatal(1, "pc9821_atapi: E_SET's offset %08h differs from the live %08h", e_off_s, e_off);
  always @(posedge clk)
    if (AUDIO_EN && cdda_played && !cdda_flush && is_pcd &&
        daplaypos >= dacurpos + (audio_in_flight ? {17'd0, e_nsec} : 20'd0))
      $error("pc9821_atapi: CDDA_PLAYED for a sector never fetched (played %0d, fetched %0d)",
             daplaypos, dacurpos);
  // synthesis translate_on

  // LOG_EN: the CD's conversation on the debug UART; record format in tools/debug/decode_cdlog.py.
  generate if (LOG_EN) begin : g_log
    localparam integer MS_DIV = LOG_CLK_HZ / 1000;
    reg [31:0] lg_div = 32'd0;
    reg [15:0] lg_ms = 16'd0;
    always @(posedge clk) begin
      if (lg_div == MS_DIV - 1) begin lg_div <= 32'd0; lg_ms <= lg_ms + 16'd1; end
      else lg_div <= lg_div + 32'd1;
    end
    reg [2:0] lg_st_d = 3'd0;
    reg       lg_loaded_d = 1'b0;
    reg       lg_rst_d = 1'b0;
    always @(posedge clk) begin lg_st_d <= st; lg_loaded_d <= loaded; lg_rst_d <= rst_n; end
    wire ev_cmd  = io_wr && bank1 && io_addr == 16'h064E;
    wire ev_cdb  = exec_go && cmd == 8'hA0;
    reg  lg_cmd_d = 1'b0;
    always @(posedge clk) lg_cmd_d <= io_wr && bank1 && io_addr == 16'h064E;
    wire ev_end  = ((st != lg_st_d) && (st == S_IDLE || st == S_DATA)) ||
                   (lg_cmd_d && st == S_IDLE && lg_st_d == S_IDLE);
    wire ev_mnt  = mount_edge;
    wire ev_rdy  = loaded && !lg_loaded_d;
    wire ev_ctl  = io_wr && bank1 && io_addr == 16'h074C;
    reg  [2:0] lg_daflag_d = 3'd0;
    always @(posedge clk) lg_daflag_d <= daflag;
    wire ev_play = AUDIO_EN && ((daflag != lg_daflag_d) ||
                   (e_done && e_kind == EK_AUDIO &&
                    ({1'b0, dacurpos[3:0]} + {2'd0, e_nsec}) >= 5'd16));
    reg  p_cmd = 0, p_cdb = 0, p_end = 0, p_mnt = 0, p_rdy = 0, p_ctl = 0, p_play = 0;
    reg  p_alive = 1'b1;
    wire ev_alive = rst_n && !lg_rst_d;
    reg  [7:0] l_cmd = 0, l_cmd_st = 0, l_ctl = 0;
    reg        l_end_data = 0;
    reg  [7:0] lost = 0;
    reg  [15:0] d_sum = 0, d_xor = 0, d_n = 0;
    reg        busy = 0;
    reg  [3:0] r_type = 0;
    reg  [4:0] r_i = 0, r_len = 0;
    reg  [15:0] r_t = 0;
    (* ramstyle = "M10K" *) reg [7:0] ring [0:2047];
    reg [11:0] wp = 0, rp = 0;
    wire [11:0] used = wp - rp;
    wire room = used < 12'd2000;
    function automatic [4:0] plen(input [3:0] t);
      case (t)
        4'd1: plen = 5'd8;  4'd2: plen = 5'd16; 4'd3: plen = 5'd12; 4'd4: plen = 5'd18;
        4'd5, 4'd6: plen = 5'd9; 4'd11: plen = 5'd12; default: plen = 5'd5;
      endcase
    endfunction
    reg [7:0] r_byte;
    always @* begin
      r_byte = 8'h00;
      case (r_i)
        5'd0: r_byte = 8'hA5;
        5'd1: r_byte = {4'd0, r_type};
        5'd2: r_byte = r_t[15:8];
        5'd3: r_byte = r_t[7:0];
        default: case (r_type)
          4'd1: case (r_i) 5'd4: r_byte = l_cmd; 5'd5: r_byte = drhd; 5'd6: r_byte = {7'd0, dev1};
                           default: r_byte = l_cmd_st; endcase
          4'd2: r_byte = cdb[4'(r_i - 5'd4)];
          4'd3, 4'd4: case (r_i) 5'd4: r_byte = status; 5'd5: r_byte = error; 5'd6: r_byte = sc;
                           5'd7: r_byte = cy[7:0]; 5'd8: r_byte = cy[15:8]; 5'd9: r_byte = {4'd0, sk_val(skc)};
                           5'd10: r_byte = asc_w[7:0]; 5'd11: r_byte = asc_w[15:8];
                           5'd12: r_byte = d_sum[15:8]; 5'd13: r_byte = d_sum[7:0];
                           5'd14: r_byte = d_xor[15:8]; 5'd15: r_byte = d_xor[7:0];
                           5'd16: r_byte = d_n[15:8];   default: r_byte = d_n[7:0]; endcase
          4'd5: case (r_i) 5'd4: r_byte = img_size[39:32]; 5'd5: r_byte = img_size[31:24];
                           5'd6: r_byte = img_size[23:16]; 5'd7: r_byte = img_size[15:8];
                           default: r_byte = img_size[7:0]; endcase
          4'd6: case (r_i) 5'd4: r_byte = {7'd0, is_pcd}; 5'd5: r_byte = tracks;
                           5'd6: r_byte = {4'd0, totals[19:16]}; 5'd7: r_byte = totals[15:8];
                           default: r_byte = totals[7:0]; endcase
          4'd7: r_byte = l_ctl;
          4'd11: case (r_i) 5'd4: r_byte = {5'h02, daflag}; 5'd5: r_byte = {4'd0, dacurpos[19:16]};
                            5'd6: r_byte = dacurpos[15:8]; 5'd7: r_byte = dacurpos[7:0];
                            5'd8: r_byte = {4'd0, dalength[19:16]}; 5'd9: r_byte = dalength[15:8];
                            5'd10: r_byte = dalength[7:0]; default: r_byte = {6'd0, e_st == E_IDLE, cdda_req}; endcase
          4'd10: r_byte = 8'h5A;
          default: r_byte = lost;
        endcase
      endcase
    end
    wire       any_p = p_alive | p_cmd | p_cdb | p_end | p_mnt | p_rdy | p_ctl | p_play | (lost != 8'd0);
    wire [3:0] nxt = p_alive ? 4'd10 : p_ctl ? 4'd7 : p_cmd ? 4'd1 : p_cdb ? 4'd2 :
                     p_end ? (l_end_data ? 4'd3 : 4'd4) : p_mnt ? 4'd5 : p_rdy ? 4'd6 : p_play ? 4'd11 : 4'd9;
    wire start = !busy && any_p && room;
    wire done_rec = busy && (r_i == r_len - 5'd1);
    always @(posedge clk) begin
      if (ev_cmd)  begin if (p_cmd)  lost <= lost + 8'd1; p_cmd <= 1'b1; l_cmd <= io_din; l_cmd_st <= status; end
      if (ev_cdb)  begin if (p_cdb)  lost <= lost + 8'd1; p_cdb <= 1'b1; end
      if (ev_end)  begin if (p_end)  lost <= lost + 8'd1; p_end <= 1'b1; l_end_data <= (st == S_DATA); end
      if (ev_mnt)  p_mnt <= 1'b1;
      if (ev_rdy)  p_rdy <= 1'b1;
      if (ev_ctl)  begin p_ctl <= 1'b1; l_ctl <= io_din; end
      if (ev_play) p_play <= 1'b1;
      if (ev_alive) p_alive <= 1'b1;
      if (ev_cmd) begin d_sum <= 16'd0; d_xor <= 16'd0; d_n <= 16'd0; end
      else if (io_rd && sel && io_addr == 16'h0641 && data_in) begin
        d_sum <= d_sum + buf_q; d_xor <= d_xor ^ buf_q; d_n <= d_n + 16'd1;
      end
      if (start) begin
        busy <= 1'b1; r_type <= nxt; r_len <= plen(nxt); r_i <= 5'd0; r_t <= lg_ms;
        case (nxt)
          4'd1: if (!ev_cmd)  p_cmd  <= 1'b0;
          4'd2: if (!ev_cdb)  p_cdb  <= 1'b0;
          4'd3, 4'd4: if (!ev_end) p_end <= 1'b0;
          4'd5: if (!ev_mnt)  p_mnt  <= 1'b0;
          4'd6: if (!ev_rdy)  p_rdy  <= 1'b0;
          4'd7: if (!ev_ctl)  p_ctl  <= 1'b0;
          4'd11: if (!ev_play) p_play <= 1'b0;
          4'd10: if (!ev_alive) p_alive <= 1'b0;
          default: ;
        endcase
      end else if (!busy && any_p && !room && lost != 8'hFF && (p_cmd | p_cdb | p_end)) begin
        lost <= lost + 8'd1;
        if (p_cmd) p_cmd <= 1'b0; else if (p_cdb) p_cdb <= 1'b0; else p_end <= 1'b0;
      end
      if (busy) begin
        ring[wp[10:0]] <= r_byte;
        wp <= wp + 12'd1;
        r_i <= r_i + 5'd1;
        if (done_rec) begin
          busy <= 1'b0;
          if (r_type == 4'd9) lost <= 8'd0;
        end
      end
    end
    reg [7:0] q;
    reg       qv = 1'b0;
    always @(posedge clk) begin
      if (!qv && rp != wp) begin q <= ring[rp[10:0]]; rp <= rp + 12'd1; qv <= 1'b1; end
      else if (qv && log_accept) qv <= 1'b0;
    end
    assign log_byte = q;
    assign log_we   = qv;
  end else begin : g_no_log
    assign log_byte = 8'h00;
    assign log_we   = 1'b0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire log_unused = log_accept;
    /* verilator lint_on UNUSEDSIGNAL */
  end endgenerate

endmodule
/* verilator lint_on PROCASSINIT */

// NP2kai atapicmd.c atapi_cmd_playaudiomsf: `pos = (((M * 60) + S) * 75) + F;` per triple with `BCD2HEX(bcd) ( (((bcd>>4)&0xf)*10)+((bcd)&0xf) )` in NEC (BCD) mode,
// then `if (leng > pos) leng -= pos; else leng = 0;` and `if (pos >= 150) pos -= 150; else pos = 0;`.
/* verilator lint_off DECLFILENAME */
/* verilator lint_off PROCASSINIT */
module pc9821_atapi_msf_seq (
    input  wire        clk,
    input  wire        start,
    input  wire        bcd,
    input  wire [47:0] bytes,
    output wire        busy,
    output wire [19:0] pos,
    output wire [19:0] len,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire        chk_en
    /* verilator lint_on UNUSEDSIGNAL */
);
  reg        busy_r = 1'b0;
  reg        tri_e = 1'b0;
  reg [1:0]  fld = 2'd0;
  reg [7:0]  nb = 8'd0;
  reg [19:0] acc = 20'd0;
  reg [19:0] sf = 20'd0;

  wire [2:0] idx = {tri_e, fld};
  function automatic [7:0] byte_at(input [47:0] b, input [2:0] i);
    case (i)
      3'd0: byte_at = b[7:0];   3'd1: byte_at = b[15:8];  3'd2: byte_at = b[23:16];
      3'd4: byte_at = b[31:24]; 3'd5: byte_at = b[39:32]; default: byte_at = b[47:40];
    endcase
  endfunction
  wire       last_fld = (fld == 2'd2);
  wire [2:0] idx_n    = last_fld ? {1'b1, 2'd0} : {tri_e, fld + 2'd1};
  wire       hi_ph    = (nb[7:4] != 4'd0);
  reg  [16:0] step;
  always @* begin
    case ({fld, hi_ph, bcd})
      4'b00_1_1: step = 17'd45000;  4'b00_1_0: step = 17'd72000;  4'b00_0_1, 4'b00_0_0: step = 17'd4500;
      4'b01_1_1: step = 17'd750;    4'b01_1_0: step = 17'd1200;   4'b01_0_1, 4'b01_0_0: step = 17'd75;
      4'b10_1_1: step = 17'd10;     4'b10_1_0: step = 17'd16;     default:            step = 17'd1;
    endcase
  end
  wire        byte_end = !hi_ph && (nb[3:0] == 4'd0);
  wire [20:0] pos_s = {1'b0, sf} - 21'd150;
  wire [20:0] len_s = {1'b0, acc} - {1'b0, sf};

  always @(posedge clk) begin
    if (start) begin
      busy_r <= 1'b1; tri_e <= 1'b0; fld <= 2'd0; acc <= 20'd0;
      nb <= bytes[7:0];
    end else if (busy_r) begin
      if (!byte_end) begin
        acc <= acc + {3'd0, step};
        if (hi_ph) nb[7:4] <= nb[7:4] - 4'd1;
        else       nb[3:0] <= nb[3:0] - 4'd1;
      end else begin
        nb <= byte_at(bytes, idx_n);
        tri_e <= idx_n[2]; fld <= idx_n[1:0];
        if (idx == 3'd2) begin sf <= acc; acc <= 20'd0; end
        if (idx == 3'd6) begin
          busy_r <= 1'b0;
          sf  <= pos_s[20] ? 20'd0 : pos_s[19:0];
          acc <= len_s[20] ? 20'd0 : len_s[19:0];
        end
      end
    end
  end
  assign busy = busy_r;
  assign pos = sf;
  assign len = acc;

  // synthesis translate_off
  reg        cap_pend = 1'b0;
  reg [48:0] cap = 49'd0;
  always @(posedge clk) begin
    if (start) cap_pend <= 1'b1;
    else if (cap_pend) begin cap <= {bcd, bytes}; cap_pend <= 1'b0; end
    if (chk_en) begin
      if (busy || start || cap_pend)
        $fatal(1, "pc9821_atapi_msf_seq %m: consumed before the walk finished");
      if (cap != {bcd, bytes})
        $fatal(1, "pc9821_atapi_msf_seq %m: consumed with bytes %0h, which were %0h when the walk began: the input was not static",
               {bcd, bytes}, cap);
    end
  end
  // synthesis translate_on
endmodule
/* verilator lint_on PROCASSINIT */
/* verilator lint_on DECLFILENAME */
`default_nettype wire
