// The ATAPI CD-ROM at bank 1's master, NP2kai's default layout (docs/dev/pc9821-port-status.md, "IDE layout"). The
// references are NP2kai cbus/ideio.c (task file, ATA commands, data port) and cbus/atapicmd.c (packet commands,
// CD-DA). A task-file write reaches the selected drive only; 0x064C and 0x074C reach both (ideio_o64c, ideio_o74c).
// RESUME refetches its sector, so up to 13 ms is heard twice, where NP2kai continues inside it.

`default_nettype none

/* verilator lint_off PROCASSINIT */
module pc9821_atapi #(
    // 0: the audio commands abort as unknown (atapicmd_a0 default).
    parameter AUDIO_EN = 1'b1,
    parameter LOG_EN = 1'b0,
    parameter integer SYS_CLOCK_HZ = 0,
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

  // cbus/ideio.h, cbus/atapicmd.h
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
  // atapicmd.c's daflag; DA_ERR is 0x14, set when the medium is gone (ideio.c playdevaudio).
  localparam [2:0] DA_PLAY = 3'd1, DA_PAUSE = 3'd2, DA_DONE = 3'd3, DA_ERR = 3'd4,
                   DA_NONE = 3'd5;

  reg bank1;
  reg dev1;
  // Device 1 is absent: STATUS reads 0x00 and only EXECUTE DEVICE DIAGNOSTIC runs (ATA-3 r6 s.9.5.1). NECCDD.SYS
  // selects 0xE0, NECCD.SYS keeps the BIOS's choice.
  wire mine = !dev1;
  wire sel = bank1 && mine;
  wire tf_port = (io_addr[15:4] == 12'h064 && !io_addr[0]) ||
                 io_addr == 16'h0641 || io_addr == 16'h074C || io_addr == 16'h074E;
  // 0x0432 bit 2 set: pc9821_ata answers the task file (docs/probes/KIT2-XE10-IDE2.TXT:8).
  reg bank_b2;
  always @(posedge clk) begin
    if (!rst_n) bank_b2 <= 1'b0;
    else if (io_wr && io_addr == 16'h0432 && !io_din[7]) bank_b2 <= io_din[2];
  end
  // The data port is unmeasured in that state (todo/storage/ide-bank-select.md).
  wire data_port = (io_addr == 16'h0640) || (io_addr == 16'h0641);
  assign io_own = bank1 && tf_port && (!bank_b2 || data_port);

  // FEATURES is not stored: no CD command reads it but SET FEATURES, which aborts.
  reg [7:0] status, error, sc, sn, drhd;
  reg [15:0] cy;
  reg       nien, srst;
  // INTRQ is high impedance with nIEN set (ATA-3 s.7.2.9).
  reg       irq_pend;
  assign    irq = irq_pend && !nien;
  reg [1:0] skc;
  reg [2:0] ascc;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] asc_w = asc_val(ascc);
  /* verilator lint_on UNUSEDSIGNAL */

  reg        loaded = 1'b0, changed = 1'b0, is_pcd = 1'b0, mounting = 1'b0;
  // Raw images: user data at +16 in a 2352-byte sector (NP2kai fdd/sxsicd.c issec2352), and at +24 for MODE2 form 1,
  // which NP2kai rejects.
  reg        is_raw = 1'b0, raw_sync = 1'b0, raw_m2 = 1'b0;
  reg [19:0] iso_cap = 20'd0;
  reg [19:0] leadout = 20'd0;
  reg [7:0]  tracks = 8'd0, first_trk = 8'd1, ctrl0 = 8'h00;
  wire [19:0] totals = !loaded ? 20'd0 : (is_pcd ? leadout : iso_cap);
  reg        damsfbcd;         // NEC mode (BCD MSF), set by MODE SENSE page 0x0F
  reg [7:0]  lo_m = 8'd0; reg [5:0] lo_s = 6'd0; reg [6:0] lo_f = 7'd0;
  reg [7:0]  lo_mb = 8'd0, lo_sb = 8'd0, lo_fb = 8'd0;

  // 0x15 at every machine reset (NP2kai devinit).
  reg [2:0]  daflag = 3'd5;
  // One past the sector being heard (ideio.c playdevaudio): stored as signed 6-bit offset above daplaypos (#06;
  // may be transiently -4..-1 while an in-flight audio fetch has streamed sectors played before e_done).
  reg signed [5:0] da_ahead = 6'sd0;
  reg [19:0] dalength = 20'd0;
  reg [19:0] daplaypos = 20'd0;
  wire [19:0] dacurpos = daplaypos + {{14{da_ahead[5]}}, da_ahead};
  reg        da_lead = 1'b0;
  reg [2:0]  e_nsec = 3'd1;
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
  reg        cmd_is_pkt;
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
  reg [9:0]  bxfer10;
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
  reg [27:0] e_prod_q = 28'd0;
  reg [19:0] e_pos = 20'd0;
  reg [8:0]  e_w0 = 9'd0;
  reg        hdr_pend = 1'b0, data_pend = 1'b0;
  reg        e_odd = 1'b0;
  wire e_done = (e_st == E_STREAM) && !hs_ack;
  wire audio_in_flight = (e_st != E_IDLE) && (e_kind == EK_AUDIO);
  assign xfer = (e_st != E_IDLE) && (e_kind == EK_DATA);
  wire [13:0] e_rel_s = {1'b0, hs_addr} - {5'd0, e_w0};
  wire [12:0] e_rel = e_rel_s[12:0];
  wire [9:0]  e_n8  = (e_kind != EK_AUDIO) ? 10'd128 : (e_nsec == 3'd4) ? 10'd588 : 10'd147;
  wire e_word = (e_st == E_STREAM) && hs_ack && hs_wr &&
                !e_rel_s[13] && (e_rel[12:3] < e_n8);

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
  function automatic [7:0] bcd_s(input [5:0] v);
    reg [3:0] t;
    begin
      t = (v >= 6'd50) ? 4'd5 : (v >= 6'd40) ? 4'd4 : (v >= 6'd30) ? 4'd3 : (v >= 6'd20) ? 4'd2 :
          (v >= 6'd10) ? 4'd1 : 4'd0;
      bcd_s = {t, 4'(v - 6'(t) * 6'd10)};
    end
  endfunction
  function automatic [7:0] bcd_f(input [6:0] v);
    reg [3:0] t;
    begin
      t = (v >= 7'd70) ? 4'd7 : (v >= 7'd60) ? 4'd6 : (v >= 7'd50) ? 4'd5 : (v >= 7'd40) ? 4'd4 :
          (v >= 7'd30) ? 4'd3 : (v >= 7'd20) ? 4'd2 : (v >= 7'd10) ? 4'd1 : 4'd0;
      bcd_f = {t, 4'(v - 7'(t) * 7'd10)};
    end
  endfunction
  // NP2kai storemsf: past 99 minutes a BCD time is FF:59:74.
  wire       cv_m99 = (cv_m > 8'd99);
  wire [7:0] cv_mb = cv_m99 ? 8'hFF : bcd(cv_m[6:0]);
  wire [7:0] cv_sb = cv_m99 ? 8'h59 : bcd_s(cv_s);
  wire [7:0] cv_fb = cv_m99 ? 8'h74 : bcd_f(cv_x[6:0]);
  wire [7:0] cv_mf = damsfbcd ? cv_mb : cv_m;
  wire [7:0] cv_sf = damsfbcd ? cv_sb : {2'b00, cv_s};
  wire [7:0] cv_ff = damsfbcd ? cv_fb : {1'b0, cv_x[6:0]};
  function automatic [7:0] unbcd(input [7:0] b);
    unbcd = 8'(b[7:4]) * 8'd10 + 8'(b[3:0]);
  endfunction
  function automatic [19:0] frames(input [7:0] m, input [7:0] s, input [7:0] f);
    frames = 20'(m) * 20'd4500 + 20'(s) * 20'd75 + 20'(f);
  endfunction

  // IDENTIFY PACKET: ideio.c setidentify, IDETYPE_CDROM. INQUIRY: atapicmd.c cdrom_inquiry; NECCDD.SYS compares
  // vendor and product with "NEC     CD-ROM DRIVE". MODE SENSE pages: atapicmd.c defval_/chgval_pagecode_01/0d/0e/2a,
  // and NEC page 0x0F.
  localparam [9:0] ROM_INQ = 10'd256;
  // 0x3F and any unknown page code return all four, in this order.
  (* romstyle = "M10K" *) reg [15:0] rom [0:1023];
  initial begin
    for (int k = 0; k < 1024; k++) rom[k] = 16'h0000;
    rom[0] = 16'h8580;
    rom[10] = 16'h312E;
    rom[11] = 16'h3020;
    rom[12] = 16'h0032;   // unit 2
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
    rom[93] = 16'h407B;   // the master's value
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
  // A paused or finished drive's position wanders by up to 7 frames (atapicmd.c readsubch `pos += (rand() & 7);`).
  // Policenauts' ITP.EXE leaves its end-of-clip wait only when the relative position goes backwards.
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
      // REQUEST SENSE
      K_SENSE: case (bi_b[3:0])
        4'd0: bword = 16'h0070;
        4'd1: bword = {12'd0, sk_val(skc)};
        4'd3: bword = 16'h0B00;
        4'd6: bword = asc_val(ascc);
        default: ;
      endcase
      // READ CAPACITY: NP2kai returns the sector count, where MMC defines the last LBA.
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
      // READ SUB-CHANNEL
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
      // READ TOC format 0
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
      // GET CONFIGURATION
      K_GETCFG: bword = (bi_b == 9'd3) ? 16'h0008 : (bi_b == 9'd5) ? 16'h0003 : 16'h0000;
      default: ;
    endcase
  end

  wire data_in = (st == S_DATA) && status[3];
  always @* begin
    io_dout = 8'hFF;
    // Absent device 1 (docs/probes/XAUTO2-XE10-IDE640.TXT:7 `IDE bank=01 dh=B0 r640=0E r641=FF FF r64E=0E r64C=0E`,
    // docs/probes/KIT13-XE10-IDE6402.TXT:22 `IDETF bank=01 dh=B0 tf=0E 0E 0E 0E 0E 0E 0E a74C=0F a74E=0F`).
    if (!sel) begin
      if (io_addr == 16'h0641) io_dout = 8'hFF;
      else if (io_addr == 16'h074C || io_addr == 16'h074E) io_dout = 8'h0F;
      else io_dout = 8'h0E;
    end else case (io_addr)
      // With no transfer the Xe10's CD drive reads what the last task-file register accessed reads
      // (docs/probes/KIT13-XE10-IDE6402.TXT:18 `step=S02 st=50 r640=03`, 0x0644 <- 3C); not modelled.
      16'h0640: io_dout = data_in ? buf_q[7:0]  : 8'h00;
      // BSY and DRQ clear: FF (docs/probes/XAUTO2-XE10-IDE640.TXT:6 `IDE bank=01 dh=A0 r640=A0 r641=FF FF`).
      16'h0641: io_dout = data_in ? buf_q[15:8] : (!status[7] && !status[3]) ? 8'hFF : 8'h00;
      16'h0642: io_dout = error;
      16'h0644: io_dout = sc;
      16'h0646: io_dout = sn;
      16'h0648: io_dout = cy[7:0];
      16'h064A: io_dout = cy[15:8];
      16'h064C: io_dout = drhd;
      16'h064E, 16'h074C: io_dout = status;
      // Measured at head 0 (docs/probes/KIT13-XE10-IDE6402.TXT:23 `a74E=02`; KIT1-XE10-IDEPROBE.TXT:23 `074E=02`).
      16'h074E: io_dout = 8'h02;
      default: ;
    endcase
  end

  reg mounted_d = 1'b0;
  wire mount_edge = img_mounted && !mounted_d;

  wire [31:0] cdb_lba  = {cdb[2], cdb[3], cdb[4], cdb[5]};
  wire [15:0] cdb_len78 = {cdb[7], cdb[8]};
  wire [19:0] msf_pos_q, msf_len_q;
  wire        msf_hold;
  wire [7:0]  toc_top = tracks + 8'd1;
  // 0 = track 1, 0xAA = the lead-out
  wire [7:0]  toc_st = (cdb[6] == 8'h00) ? 8'd1 : (cdb[6] == 8'hAA) ? toc_top : cdb[6];
  wire [8:0]  toc_rem = {1'b0, toc_top} - {1'b0, toc_st};
  wire        toc_ok  = (toc_st != 8'd0) && !toc_rem[8];
  /* verilator lint_off UNUSEDSIGNAL */  // tracks <= 99 => toc_ent <= 100 fits in 7 bits
  wire [7:0]  toc_ent = toc_rem[7:0] + 8'd1;
  /* verilator lint_on UNUSEDSIGNAL */
  wire [5:0]  pcode = cdb[2][5:0];
  wire [9:0]  ms_cnt = (pcode == 6'h0F) ? 10'd24 : (pcode == 6'h01) ? 10'd16 :
                       (pcode == 6'h0D) ? 10'd16 : (pcode == 6'h0E) ? 10'd24 :
                       (pcode == 6'h2A) ? 10'd28 : 10'd60;
  wire        ms_known = (pcode == 6'h0F) || (pcode == 6'h01) || (pcode == 6'h0D) ||
                         (pcode == 6'h0E) || (pcode == 6'h2A) || (pcode == 6'h3F);

  function automatic [9:0] clamp_xfer(input [9:0] full, input [15:0] alloc);
    clamp_xfer = ((|alloc[15:10]) || (alloc[9:0] > full)) ? full : alloc[9:0];
  endfunction
  wire [15:0] bxfer  = {6'd0, bxfer10};
  wire [8:0]  bn     = 9'((bxfer10 + 10'd1) >> 1);
  wire [15:0] ms_len = bxfer - 16'd2;
  wire [15:0] toc_ds = {6'd0, (tracks[6:0] + 7'd1) - toc_e0, 3'd2};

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
        .chk_en(exec_go && cmd_is_pkt && cdb[0] == 8'h47));
    assign msf_hold = msf_busy && msf_is47 && cmd_is_pkt;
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
  // One comparator: the CDB's LBA in S_EXEC, the running READ's else.
  wire [19:0] rng_lba = (st == S_EXEC) ? cdb_lba[19:0] : rd_lba;
  wire        rng_lt  = rng_lba < totals;
  wire        cdb_in_range = (cdb_lba[31:20] == 12'd0) && rng_lt;
  // Out of range: ILLEGAL REQUEST, ASC 0x21 (atapicmd.c atapi_dataread).
  wire tur_change = (cdb[0] == 8'h00) && loaded && changed;
  // A disc change fails the READ(10) in flight with ASC 0x21 (atapicmd.c atapi_dataread; fdd/sxsi.c sxsi_devopen).
  wire read_active = cmd_is_pkt && ((st == S_FETCH) || (st == S_DATA && dp_read));
  reg  rd_medchg = 1'b0;
  wire rd_fail = rd_medchg || mount_edge;
  wire player_pos_cmd  = AUDIO_EN && exec_go && cmd_is_pkt &&
                         (tur_change || cdb[0] == 8'h1B || cdb[0] == 8'h2B ||
                          cdb[0] == 8'h45 || cdb[0] == 8'h47);
  // A mount stops a play with 0x14 and keeps the position (NP2kai cbus/ideio.c:1720 `drv->daflag = 0x14`). A paused
  // play is not stopped (atapicmd.c:1532 `ideio.daplaying &= ~`), so RESUME continues on the new disc.
  wire mount_stop      = AUDIO_EN && mount_edge;
  wire reset_stop      = AUDIO_EN && !rst_n;
  wire player_flag_cmd = player_pos_cmd || mount_stop || reset_stop ||
                         (AUDIO_EN && exec_go && cmd_is_pkt && cdb[0] == 8'h4B);
  wire pause_now       = AUDIO_EN && exec_go && cmd_is_pkt && cdb[0] == 8'h4B &&
                         !cdb[8][0] && daflag == DA_PLAY;
  assign cdda_flush    = player_pos_cmd || pause_now || mount_stop || reset_stop;
  wire da_lead_now     = (daflag == DA_PLAY) ? (da_ahead != 6'sd0)
                       : ((daflag == DA_PAUSE || daflag == DA_ERR) && da_lead);
  wire audio_stale_now = da_stale || (cdda_flush && audio_in_flight);
  wire audio_adv       = e_done && (e_kind == EK_AUDIO) && !da_stale;
  wire [19:0] play_next = daplaypos + {19'd0, cdda_played};
  // NP2kai counts a sector when its mixer reads it.
  wire [2:0]  adv_n3     = audio_adv ? e_nsec : 3'd0;
  wire signed [5:0] ahead_next = da_ahead + $signed({3'd0, adv_n3}) - $signed({5'd0, cdda_played});
  wire        stop_lead  = (ahead_next != 6'sd0);
  // A stop leaves what is past play_next; else the fetched sectors come off.
  wire        len_stop   = mount_stop || pause_now;
  wire [6:0]  len_delta  = len_stop ? ({da_ahead[5], da_ahead} - {6'd0, cdda_played})
                                    : (7'd0 - {4'd0, adv_n3});
  wire [19:0] len_n      = dalength + {{13{len_delta[6]}}, len_delta};
  wire [20:0] cur_rel   = {1'b0, dacurpos} - {1'b0, totals};
  wire        cur_in    = cur_rel[20];
  wire        fetch4    = cdda_req4 && dalength >= 20'd4 && !(&cur_rel[19:2] && |cur_rel[1:0]);
  wire        data_cancel = !rst_n || abort_now || mount_edge;
  wire        e_pre_sd  = (e_st == E_CALC) || (e_st == E_SET);
  wire        e_abort_pre = e_pre_sd &&
                            ((e_kind == EK_DATA && data_cancel) ||
                             (e_kind == EK_HDR && mount_edge) ||
                             (AUDIO_EN && e_kind == EK_AUDIO && cdda_flush));
  wire        fetch_abort_mnt = mount_edge && (data_pend || (e_pre_sd && (e_kind == EK_DATA)));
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

  // Factored S_EXEC / S_DATA / S_PREP / S_FETCH response decode (#07): single call sites for
  // t_cmddone, t_senderror, t_sendabort, and t_build with one shared clamp_xfer comparator.
  reg        ex_done, ex_err, ex_err_set, ex_abrt, ex_build, ex_fetch, ex_prep;
  reg  [3:0] ex_sk;
  reg [15:0] ex_asc;
  reg  [3:0] ex_bk;
  reg  [9:0] ex_full;
  reg [15:0] ex_alloc;
  always @* begin
    ex_done    = 1'b0;
    ex_err     = 1'b0;
    ex_err_set = 1'b0;
    ex_abrt    = 1'b0;
    ex_build   = 1'b0;
    ex_fetch   = 1'b0;
    ex_prep    = 1'b0;
    ex_sk      = 4'd0;
    ex_asc     = 16'd0;
    ex_bk      = K_IDENT;
    ex_full    = 10'd512;
    ex_alloc   = 16'd512;
    if (!cmd_is_pkt) begin
      ex_build = 1'b1; ex_bk = K_IDENT; ex_full = 10'd512; ex_alloc = 16'd512;
    end else case (cdb[0])
      8'h00: begin
        if (!loaded) begin
          ex_err = 1'b1; ex_err_set = 1'b1; ex_sk = SK_NOT_READY; ex_asc = ASC_NO_MEDIUM;
        end else if (changed) begin
          ex_err = 1'b1; ex_err_set = 1'b1; ex_sk = SK_NOT_READY;
          ex_asc = damsfbcd ? ASC_NOT_READY_TO_READY : ASC_NO_MEDIUM;
        end else ex_done = 1'b1;
      end
      8'h03: begin ex_build = 1'b1; ex_bk = K_SENSE; ex_full = 10'd18; ex_alloc = {8'd0, cdb[4]}; end
      8'h12: begin ex_build = 1'b1; ex_bk = K_INQ;   ex_full = 10'd36; ex_alloc = {8'd0, cdb[4]}; end
      8'h1B: begin
        if (cdb[4][7:4] != 4'd0 || cdb[4][1]) begin
          ex_err = 1'b1; ex_err_set = 1'b1; ex_sk = SK_ILLEGAL; ex_asc = ASC_INVALID_FIELD;
        end else if (!loaded) begin
          ex_err = 1'b1;
          if (!cdb[4][0]) begin ex_err_set = 1'b1; ex_sk = SK_NOT_READY; ex_asc = ASC_NO_MEDIUM; end
        end else ex_done = 1'b1;
      end
      8'h1E: ex_done = 1'b1;
      8'h25: begin ex_build = 1'b1; ex_bk = K_CAP; ex_full = 10'd8; ex_alloc = 16'd8; end
      8'h28: begin
        if (cdb_len78 == 16'd0) ex_abrt = 1'b1;
        else if (!cdb_in_range) begin
          ex_err = 1'b1; ex_err_set = 1'b1; ex_sk = SK_ILLEGAL; ex_asc = ASC_LBA_OUT_OF_RANGE;
        end else ex_fetch = 1'b1;
      end
      8'h2B: ex_done = 1'b1;
      8'h55: begin
        if (cdb[1][0]) begin
          ex_err = 1'b1; ex_err_set = 1'b1; ex_sk = SK_ILLEGAL; ex_asc = ASC_INVALID_FIELD;
        end else ex_done = 1'b1;
      end
      8'h5A: begin
        if (cdb_len78 >= 16'd8 && !ms_known) begin
          ex_err = 1'b1; ex_err_set = 1'b1; ex_sk = SK_ILLEGAL; ex_asc = ASC_INVALID_FIELD;
        end else begin
          ex_build = 1'b1; ex_bk = K_MSENSE; ex_full = ms_cnt; ex_alloc = cdb_len78;
        end
      end
      8'h42: begin
        if (!loaded) ex_err = 1'b1;
        else if (!cdb[2][6]) begin
          ex_build = 1'b1; ex_bk = K_SUBCH; ex_full = 10'd4; ex_alloc = cdb_len78;
        end else if (cdb[3] != 8'h01) ex_err = 1'b1;
        else if (!AUDIO_EN || daflag == DA_NONE) begin
          ex_build = 1'b1; ex_bk = K_SUBCH; ex_full = 10'd16; ex_alloc = cdb_len78;
        end else ex_prep = 1'b1;
      end
      8'h43: begin
        if (!loaded) ex_err = 1'b1;
        else if (cdb[9][7:6] == 2'd0) begin
          if (!toc_ok) ex_err = 1'b1;
          else begin
            ex_build = 1'b1; ex_bk = K_TOC0; ex_full = {toc_ent[6:0], 3'd4}; ex_alloc = cdb_len78;
          end
        end else if (cdb[9][7:6] == 2'd1) begin
          ex_build = 1'b1; ex_bk = K_TOC1; ex_full = 10'd12; ex_alloc = cdb_len78;
        end else ex_err = 1'b1;
      end
      8'h46: begin
        ex_build = 1'b1; ex_bk = K_GETCFG; ex_full = 10'd512;
        ex_alloc = ({cdb[8], cdb[7]} == 16'd0) ? 16'd12 : {cdb[8], cdb[7]};
      end
      8'h45, 8'h47, 8'h4B: if (AUDIO_EN) ex_done = 1'b1; else ex_abrt = 1'b1;
      default: ex_abrt = 1'b1;
    endcase
  end

  wire data_rd_end   = io_rd && sel && io_addr == 16'h0641 && data_in &&
                       !({1'b0, ptr} + 11'd1 < dp_words);
  wire data_done_ev  = data_rd_end && cmd_is_pkt && (!dp_read || rd_left == 16'd0);
  wire data_err_ev   = data_rd_end && cmd_is_pkt && dp_read && (rd_left != 16'd0) &&
                       (rd_fail || !rng_lt);
  wire prep_build_ev = (st == S_PREP) && !abort_now && (pp == 3'd6) && cv_done && !cv_owner_mount;
  wire fetch_err_ev  = (st == S_FETCH) && !abort_now &&
                       (fetch_abort_mnt || (e_done && e_kind == EK_DATA && rd_fail));

  wire        do_cmddone  = (exec_go && ex_done) || data_done_ev;
  wire        do_senderr  = (exec_go && ex_err)  || data_err_ev || fetch_err_ev;
  wire        do_err_set  = (data_err_ev || fetch_err_ev) ? 1'b1 : ex_err_set;
  wire  [3:0] do_err_sk   = (data_err_ev || fetch_err_ev) ? SK_ILLEGAL : ex_sk;
  wire [15:0] do_err_asc  = (data_err_ev || fetch_err_ev) ? ASC_LBA_OUT_OF_RANGE : ex_asc;
  wire        do_sendabrt = exec_go && ex_abrt;
  wire        do_build    = (exec_go && ex_build) || prep_build_ev;
  wire  [3:0] bld_kind    = prep_build_ev ? K_SUBCH   : ex_bk;
  wire  [9:0] bld_full    = prep_build_ev ? 10'd16    : ex_full;
  wire [15:0] bld_alloc   = prep_build_ev ? cdb_len78 : ex_alloc;
  wire  [9:0] bld_xfer10  = clamp_xfer(bld_full, bld_alloc);

  // atapicmd.c senddata, cmddone, senderror, sendabort; ideio.c cmdabort.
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

  always @(posedge clk) begin
    if (!rst_n) begin
      bank1 <= 1'b0; dev1 <= 1'b0;
      // The IDE ROM accepts a CD only if 0x0642 reads 0x01 before its reset (BANK3@0x0D39-0x0DA6); NP2kai clears it.
      status <= 8'h00; error <= ERR_AMNF;
      sc <= 8'h01; sn <= 8'h01; cy <= 16'hEB14; drhd <= 8'h00;
      nien <= 1'b0; srst <= 1'b0; skc <= SKC_NONE; ascc <= ASCC_NONE;
      irq_pend <= 1'b0;
      st <= S_IDLE; cmd_is_pkt <= 1'b0; pkt_words <= 3'd0; data_lo <= 8'h00;
      ptr <= 10'd0; dp_words <= 11'd0; dp_read <= 1'b0; rd_lba <= 20'd0; rd_left <= 16'd0;
      bk <= K_IDENT; bi_a <= 9'd0; bi_b <= 9'd0; bv_b <= 1'b0; bxfer10 <= 10'd0;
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
            // Setting SRST clears both drives; releasing it restores the signature (ideio_o74c).
            if (io_din[2] && !srst) begin
              status <= 8'h00; error <= 8'h00; st <= S_IDLE; irq_pend <= 1'b0;
            end else if (!io_din[2] && srst) begin
              t_signature; drhd <= 8'h00; dev1 <= 1'b0;
              status <= ST_DRDY | ST_DSC | ST_ERR; error <= ERR_AMNF; st <= S_IDLE;
            end
          end
          default: ;
        endcase
        if (sel) case (io_addr)
          // A write leaves the interrupt reason (docs/probes/KIT13-XE10-IDE6402.TXT:23 `tf=00 03` after 0x0644 <- 3C).
          16'h0644: ;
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
        // 0x90 reaches both drives (ideio_o64e).
        if (io_addr == 16'h064E && bank1 && (mine || io_din == 8'h90)) begin
          case (io_din)
            // EXECUTE DEVICE DIAGNOSTIC interrupts; a reset and the diagnostic leave drive/head 00
            // (docs/probes/KIT15-XE10-IDEDG2.TXT:36 `p1=02 err=01 sc=01 sn=01 sig=EB14 dh=00 st=00`).
            8'h90: begin
              t_signature; drhd <= 8'h00; dev1 <= 1'b0; status <= 8'h00; error <= ERR_AMNF; st <= S_IDLE;
              if (!nien) irq_pend <= 1'b1;
            end
            8'h08: begin   // DEVICE RESET
              t_signature; drhd <= 8'h00; dev1 <= 1'b0; status <= 8'h00; error <= ERR_AMNF; st <= S_IDLE;
              if (!nien) irq_pend <= 1'b1;
            end
            default: if (st == S_IDLE || st == S_PKT || st == S_DATA) case (io_din)
              8'hA0: begin   // PACKET: no interrupt
                sc <= (sc & ~8'h06) | INTR_CD;
                status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_ERR)) |
                          ST_DRDY | ST_DRQ | ST_DSC;
                error <= 8'h00; pkt_words <= 3'd0; cmd_is_pkt <= 1'b1; st <= S_PKT;
              end
              8'hA1: begin   // IDENTIFY PACKET DEVICE
                status <= ST_DRDY | ST_DSC | ST_BSY; error <= 8'h00; cmd_is_pkt <= 1'b0;
                st <= S_EXEC;
              end
              8'hEC: begin t_signature; t_ata_abort; end   // IDENTIFY DEVICE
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
              default: ;   // NOP, and the opcodes ideio.c ignores
            endcase
          endcase
        end
      end

      if (io_rd && sel) begin
        if (io_addr == 16'h064E && !nien) irq_pend <= 1'b0;
        // A read of ERROR does not clear STATUS.ERR, as NP2kai does: the IDE ROM tells a CD from a disk by it
        // (BANK3@0x1A1C-0x1A27, 0x1514/0x1533).
      end
      if (io_rd && sel && io_addr == 16'h0641 && data_in) begin
        if ({1'b0, ptr} + 11'd1 < dp_words) ptr <= ptr + 10'd1;
        else begin
          ptr <= 10'd0;
          if (!cmd_is_pkt) begin
            status <= status & ~ST_DRQ; st <= S_IDLE;
          end else if (!data_done_ev && !data_err_ev) begin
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
          if (cmd_is_pkt) begin
            sc <= INTR_IO; cy <= bxfer; skc <= SKC_NONE; ascc <= ASCC_NONE;
          end
          status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_ERR)) | ST_DRQ | ST_DSC;
          error <= 8'h00;
          ptr <= 10'd0; dp_words <= {2'd0, bn}; dp_read <= 1'b0;
          st <= S_DATA;
          if (!nien) irq_pend <= 1'b1;
        end
      end

      if (exec_go && cmd_is_pkt) begin
        case (cdb[0])
          8'h28: begin
            rd_lba <= cdb_lba[19:0]; rd_left <= cdb_len78;
            if (ex_fetch) st <= S_FETCH;
          end
          8'h5A: if (ex_build) begin
            ms_page <= pcode;
            ms_chg <= cdb[2][6];
            // NEC page 0x0F selects BCD MSF (atapicmd.c damsfbcd).
            if (pcode == 6'h0F && cdb_len78 >= 16'd24) damsfbcd <= 1'b1;
          end
          8'h42: begin
            sub_full <= cdb[2][6];
            if (ex_prep) begin
              pp <= 3'd0; sc_e <= 7'd0; sc_r <= 7'd0; sc_rel <= 20'd0; st <= S_PREP;
              sc_pos <= daplaypos + {19'd0, da_lead_now} +
                        ((daflag == DA_PAUSE || daflag == DA_DONE) ? {17'd0, sc_rnd[2:0]} : 20'd0);
              sc_rnd <= {sc_rnd[6:0], 1'b0} ^ (sc_rnd[7] ? 8'h1D : 8'h00);
            end
          end
          8'h43: begin
            toc_base <= !cdb[1][1] ? 10'd256 : damsfbcd ? 10'd768 : 10'd512;
            if (ex_build && cdb[9][7:6] == 2'd0) toc_e0 <= 7'(toc_st - 8'd1);
          end
          default: ;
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
          end
          default: ;
        endcase
      end

      if (st == S_FETCH && e_done && e_kind == EK_DATA && !abort_now && !fetch_err_ev) begin
        rd_lba <= rd_lba + 20'd1; rd_left <= rd_left - 16'd1;
        sc <= INTR_IO; cy <= 16'd2048;
        status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_ERR)) | ST_DRQ;
        error <= 8'h00; skc <= SKC_NONE; ascc <= ASCC_NONE;
        ptr <= 10'd0; dp_words <= 11'd1024; dp_read <= 1'b1;
        st <= S_DATA;
        if (!nien) irq_pend <= 1'b1;
      end

      if (do_cmddone) begin
        sc <= INTR_IO | INTR_CD;
        status <= (status & ~(ST_BSY | ST_DRQ | ST_DSC | ST_ERR)) | ST_DRDY | ST_DSC;
        error <= 8'h00; skc <= SKC_NONE; ascc <= ASCC_NONE;
        st <= S_IDLE;
        if (!nien) irq_pend <= 1'b1;
      end else if (do_senderr) begin
        sc <= INTR_IO | INTR_CD;
        status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_DRQ)) | ST_ERR | ST_DSC;
        if (do_err_set) begin
          error <= {do_err_sk, error[3:0]};
          skc   <= sk_enc(do_err_sk);
          ascc  <= asc_enc(do_err_asc);
        end
        st <= S_IDLE;
        if (!nien) irq_pend <= 1'b1;
      end else if (do_sendabrt) begin
        skc <= SKC_ABORTED; error <= ERR_ABRT;
        sc <= INTR_IO | INTR_CD;
        status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_DRQ)) | ST_ERR | ST_DSC;
        st <= S_IDLE;
        if (!nien) irq_pend <= 1'b1;
      end else if (do_build) begin
        bk <= bld_kind; bxfer10 <= bld_xfer10;
        bi_a <= 9'd0; bv_b <= 1'b0;
        st <= S_BUILD;
      end

    end

    if (e_word && e_kind != EK_AUDIO) begin
      buf_we <= 1'b1;
      buf_waddr <= {(e_kind == EK_HDR), e_rel[9:0]};
      buf_wdata <= hs_dout;
    end
  end

  wire read_first = exec_go && cmd_is_pkt && cdb[0] == 8'h28 && cdb_len78 != 16'd0 &&
                    cdb_in_range;
  wire read_next  = io_rd && sel && io_addr == 16'h0641 && data_in && cmd_is_pkt &&
                    !({1'b0, ptr} + 11'd1 < dp_words) && dp_read && rd_left != 16'd0 &&
                    !rd_fail && rng_lt;
  wire fetch_req = (read_first || read_next) && rst_n && !abort_now;
  wire e_take_data = (e_st == E_IDLE) && data_pend && !hdr_pend && !data_cancel;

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
    end else if (hdr_done && !hdr_pend && mounting) begin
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
    end else if (exec_go && cmd_is_pkt &&
                 ((cdb[0] == 8'h00 && loaded) || (cdb[0] == 8'h43 && toc_success))) begin
      changed <= 1'b0;
    end

    if (AUDIO_EN) begin
      if (reset_stop) begin
        // NP2kai ideio_reset.
        daflag <= DA_NONE; da_ahead <= 6'sd0; dalength <= 20'd0; daplaypos <= 20'd0;
        da_lead <= 1'b0;
      end else if (player_pos_cmd && !mount_stop) begin
        da_ahead <= 6'sd0; da_lead <= 1'b0;
        if (tur_change || cdb[0] == 8'h1B) begin
          daflag <= DA_DONE; dalength <= 20'd0; daplaypos <= 20'd0;
        end else if (cdb[0] == 8'h2B) begin
          daflag <= DA_DONE; dalength <= 20'd0;
          daplaypos <= cdb_in_range ? cdb_lba[19:0] : 20'd0;
        end else if (cdb[0] == 8'h45) begin
          // MMC's length field; NP2kai shifts cdb[7] by 16, a typo.
          daflag <= DA_PLAY; dalength <= {4'd0, cdb_len78}; daplaypos <= cdb_lba[19:0];
        end else begin
          daflag <= DA_PLAY; daplaypos <= msf_pos_q; dalength <= msf_len_q;
        end
      end else if (!mount_stop || (daflag == DA_PLAY)) begin
        daplaypos <= play_next;
        dalength  <= len_n;
        da_ahead  <= (mount_stop || pause_now) ? 6'sd0 : ahead_next;
        if (mount_stop) begin
          daflag  <= DA_ERR;
          da_lead <= stop_lead;
        end else if (player_flag_cmd) begin
          if (cdb[8][0]) begin if (daflag == DA_PAUSE) daflag <= DA_PLAY; end
          else if (daflag == DA_PLAY) daflag <= DA_PAUSE;
          if (pause_now) da_lead <= stop_lead;
        end else if (e_st == E_IDLE && daflag == DA_PLAY &&
                     (((dalength == 20'd0 || !cur_in) && (da_ahead <= 6'sd0)) || !is_pcd ||
                      !loaded)) begin
          // No medium is 0x14, not 0x13 (ideio.c playdevaudio).
          daflag <= loaded ? DA_DONE : DA_ERR;
        end
      end
    end

    if (AUDIO_EN)
      da_stale <= (cdda_flush && audio_in_flight && !e_done && !e_abort_pre) ||
                  (da_stale && !(e_done && e_kind == EK_AUDIO));

    case (e_st)
      E_IDLE: begin
        if (hdr_pend && !mount_edge && st != S_EXEC && st != S_BUILD && st != S_PREP) begin
          hdr_pend <= 1'b0; e_kind <= EK_HDR; e_st <= E_CALC; is_pcd <= 1'b0;
        end else if (e_take_data) begin
          e_kind <= EK_DATA; e_pos <= rd_lba; e_st <= E_CALC;
        end else if (AUDIO_EN && daflag == DA_PLAY && !hdr_pend && !data_pend &&
                     !player_flag_cmd && cdda_req && dalength != 20'd0 &&
                     cur_in && is_pcd) begin
          e_kind <= EK_AUDIO; e_pos <= dacurpos; e_st <= E_CALC;
          e_nsec <= fetch4 ? 3'd4 : 3'd1;
        end
      end
      E_CALC: begin
        if (e_abort_pre) e_st <= E_IDLE;
        else begin e_prod_q <= e_pos * 8'd147; e_st <= E_SET; end
      end
      E_SET: begin
        if (e_abort_pre) e_st <= E_IDLE;
        else begin
          e_st <= E_WAIT; sd_rd <= 1'b1; e_odd <= 1'b0;
          if (e_kind == EK_HDR) begin
            sd_lba <= 32'd0; sd_blk_cnt <= 6'd3; e_w0 <= 9'd0;
          end else begin
            sd_lba <= {9'd0, e_off_s[31:9]};
            sd_blk_cnt <= e_blk + {5'd0, e_blk_c[9]};
            e_w0 <= {1'b0, e_off_s[8:1]};
          end
        end
      end
      E_WAIT: if (hs_ack) begin sd_rd <= 1'b0; e_st <= E_STREAM; end
      E_STREAM: if (!hs_ack) e_st <= E_IDLE;
      default: e_st <= E_IDLE;
    endcase
    if (data_cancel) data_pend <= 1'b0;
    else if (fetch_req) data_pend <= 1'b1;
    else if (e_take_data) data_pend <= 1'b0;

    if (e_word) begin
      if (e_kind == EK_HDR) begin
        case (e_rel[9:0])
          10'd0: begin is_pcd <= (hs_dout == 16'h4350); raw_sync <= (hs_dout == 16'hFF00); end
          10'd1: begin is_pcd <= is_pcd && (hs_dout == 16'h3839); raw_sync <= raw_sync && (hs_dout == 16'hFFFF); end
          10'd2: begin is_pcd <= is_pcd && (hs_dout == 16'h4443); raw_sync <= raw_sync && (hs_dout == 16'hFFFF); end
          10'd3: begin is_pcd <= is_pcd && (hs_dout == 16'h3130); raw_sync <= raw_sync && (hs_dout == 16'hFFFF); end
          10'd4: begin
            // NP2kai keeps at most 99 tracks (diskimage/cd/cdd_cue.c).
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
  wire        e_big   = is_pcd || is_raw;
  wire [31:0] e_off_s = (e_big ? {e_prod_q, 4'd0} : (e_l << 11)) + (e_big ? e_off_add : 32'd0);
  /* verilator lint_off UNUSEDSIGNAL */
  wire [31:0] e_off = !(is_pcd || is_raw) ? (e_l << 11) : (e_l * 32'd2352 + e_off_add);
  /* verilator lint_on UNUSEDSIGNAL */

  // (offset in the block + length - 1) / 512, for 2048, 9408 and 2352 bytes.
  wire        e_len4  = (e_nsec == 3'd4);
  wire [5:0]  e_blk   = (e_kind != EK_AUDIO) ? 6'd3 : e_len4 ? 6'd18 : 6'd4;
  /* verilator lint_off UNUSEDSIGNAL */  // only the carry is used
  wire [9:0]  e_blk_c = {1'b0, e_off_s[8:0]} + ((e_kind != EK_AUDIO) ? 10'd511 : e_len4 ? 10'd191 : 10'd303);
  /* verilator lint_on UNUSEDSIGNAL */

  // synthesis translate_off
  // Contract proofs: tools/formal/check_cdpath_contracts.py (sd_lba < 2^23, sd_blk_cnt <= 19).
  always @(posedge clk)
    if (e_st == E_SET && !e_abort_pre && e_kind != EK_HDR) begin
      if (!(e_pos < totals) || (e_kind == EK_AUDIO && ({1'b0, e_pos} + {18'd0, e_nsec}) > {1'b0, totals}))
        $fatal(1, "pc9821_atapi %m: fetch of sector %0d (x%0d, kind %0d) outside the disc (totals %0d)", e_pos, e_nsec, e_kind, totals);
      if (e_kind == EK_AUDIO && e_nsec != 3'd1 && e_nsec != 3'd4)
        $fatal(1, "pc9821_atapi %m: audio fetch of %0d sectors", e_nsec);
    end
  always @(posedge clk)
    if (e_st == E_SET && e_off_s != e_off)
      $fatal(1, "pc9821_atapi: E_SET's offset %08h differs from the live %08h", e_off_s, e_off);
  always @(posedge clk)
    if (AUDIO_EN && ((da_ahead > 6'sd24) || (da_ahead < -6'sd8)))
      $error("pc9821_atapi: da_ahead out of range (%0d)", da_ahead);
  always @(posedge clk)
    if (AUDIO_EN && !da_ahead[5] && (({1'b0, daplaypos} + {15'd0, da_ahead[4:0]}) >= 21'h10_0000))
      $error("pc9821_atapi: dacurpos wrapped 20 bits (daplaypos=%05h da_ahead=%0d)", daplaypos, da_ahead);
  always @(posedge clk)
    if (AUDIO_EN && cdda_played && !cdda_flush && is_pcd &&
        daplaypos >= dacurpos + (audio_in_flight ? {17'd0, e_nsec} : 20'd0))
      $error("pc9821_atapi: CDDA_PLAYED for a sector never fetched (played %0d, fetched %0d)",
             daplaypos, dacurpos);
  // synthesis translate_on

  // The debug log; tools/debug/decode_cdlog.py gives its format.
  generate if (LOG_EN) begin : g_log
    localparam integer MS_DIV = SYS_CLOCK_HZ / 1000;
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
    wire ev_cdb  = exec_go && cmd_is_pkt;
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

// NP2kai atapicmd.c atapi_cmd_playaudiomsf: the length is the end less the start, not below 0, and the start is less
// 150 frames, not below 0. Triples are BCD in NEC mode.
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
  // The last byte's end subtracts the start, every other clock adds a digit's step.
  wire        acc_sub = byte_end;
  wire [20:0] acc_s = {1'b0, acc} + {acc_sub, acc_sub ? ~sf : {3'd0, step}} + {20'd0, acc_sub};

  always @(posedge clk) begin
    if (start) begin
      busy_r <= 1'b1; tri_e <= 1'b0; fld <= 2'd0; acc <= 20'd0;
      nb <= bytes[7:0];
    end else if (busy_r) begin
      if (!byte_end) begin
        acc <= acc_s[19:0];
        if (hi_ph) nb[7:4] <= nb[7:4] - 4'd1;
        else       nb[3:0] <= nb[3:0] - 4'd1;
      end else begin
        nb <= byte_at(bytes, idx_n);
        tri_e <= idx_n[2]; fld <= idx_n[1:0];
        if (idx == 3'd2) begin sf <= acc; acc <= 20'd0; end
        if (idx == 3'd6) begin
          busy_r <= 1'b0;
          sf  <= pos_s[20] ? 20'd0 : pos_s[19:0];
          acc <= acc_s[20] ? 20'd0 : acc_s[19:0];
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
