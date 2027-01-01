// The ATAPI CD-ROM at bank 1's master (NP2kai's default IDE layout). The
// references are NP2kai cbus/ideio.c (task file, ATA commands, data port) and cbus/atapicmd.c (packet commands,
// CD-DA). A task-file write reaches the selected drive only; 0x064C and 0x074C reach both (ideio_o64c, ideio_o74c).
// RESUME refetches its sector, so up to 13 ms is heard twice, where NP2kai continues inside it.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain. Parameters: `AUDIO_EN` (enable CD-DA commands and streaming),
//      `LOG_EN` (enable debug ring log), `SYS_CLOCK_HZ` (required >= 1000 when `LOG_EN=1`, enforced at
//      elaboration). PLAY AUDIO MSF conversion uses `pc9821_atapi_msf_seq`.
//    - Active-low synchronous `rst_n` resets task-file registers to the ATAPI signature (`error=0x01`,
//      `sc=1`, `sn=1`, `cy=0xEB14`, `drhd=0`, `status=0`), clears `dev1`, `nien`, `srst`, `irq_pend`,
//      packet/data FSM state, and CD-DA play state (`daflag=DA_NONE`), while preserving mounted medium state.
// 2. Handshake:
//    - Host I/O (`io_rd`, `io_wr`, `tf_sel`, `tf_reg[3:0]`, `ctl_sel`, `ctl_addr`, `bank1_in`, `bank_b2_in`,
//      `io_din[7:0]`, `io_dout[7:0]`, `io_own`, `irq`): 1-cycle strobes (`io_rd`/`io_wr`); `io_dout` and
//      `io_own` are 0-cycle combinational; `irq` is an active-high level (`irq_pend && !nien`). `tf_sel` and
//      `ctl_sel` must be mutually exclusive (sim-only `$fatal`).
//    - Bank/echo select inputs (`bank1_in`, `bank_b2_in`): synchronous level inputs driven by the single
//      `0x0432` owner (`pc9821_ata`: `ide_bank1_sel` gated by CD-ROM bank enable, and `ide_b2_sel`); this
//      module performs no `0x0432` snooping.
//    - Block/HPS stream (`img_mounted`, `img_size[63:0]`, `sd_lba[31:0]`, `sd_blk_cnt[5:0]`, `sd_rd`, `sd_ack`,
//      `sd_buff_wr`, `sd_buff_addr[12:0]`, `sd_buff_dout[15:0]`): rising edge on `img_mounted` starts header
//      probing; `sd_rd` holds until `sd_ack`, then streams 16-bit words while `sd_ack` is high.
//    - CD-DA (`cdda_req`, `cdda_req4`, `cdda_played`, `cdda_flush`, `cdda_wr`, `cdda_data[31:0]`):
//      `cdda_req`/`cdda_req4` are level ring-space requests (>=1 / >=4 sectors free); `cdda_played` is a
//      1-cycle sector-played pulse; 1-cycle `cdda_wr` pulses stream `{R, L}` stereo samples; `cdda_flush` is
//      a 1-cycle pulse on stop/pause/seek/mount and held level-high throughout `!rst_n` when `AUDIO_EN=1`.
//    - Log (`log_byte[7:0]`, `log_we`, `log_accept`): valid/accept byte stream when `LOG_EN=1`; tied 0 else.
// 3. Latency & Mode Asymmetry:
//    - `io_dout` and `io_own` are 0-cycle combinational; `io_own = bank1_in && (tf_sel || ctl_sel) &&
//      (!bank_b2_in || data_port)` so `0x0432` bit 2 (`bank_b2_in=1`) yields non-data task-file reads to
//      `pc9821_ata`'s echo while keeping `0x0640`/`0x0641` data transfers on the CD-ROM
//      (`docs/probes/KIT2-XE10-IDE2.TXT`).
//    - Reading `tf_reg=4'hE` (`0x064E`) acknowledges `irq_pend` on `posedge clk` (when `!nien`), whereas
//      `ctl_sel && !ctl_addr` (`0x074C`) reads `status` without side effects.
//    - Split-word 8-bit PIO data/CDB protocol accesses `tf_reg=4'h0` (`0x0640`) then `tf_reg=4'h1` (`0x0641`).
//    - Xe10 ATAPI task-file & diagnostic quirks:
//      - Writing `0x0644` (Interrupt Reason, `tf_reg=4'h4`) is ignored and preserves `sc`
//        (`docs/probes/KIT13-XE10-IDE6402.TXT`).
//      - `EXECUTE DEVICE DIAGNOSTIC (0x90)` (and `DEVICE RESET 0x08`) loads the ATAPI signature
//        (`error=0x01`, `sc=0x01`, `sn=0x01`, `cy=0xEB14`, `drhd=0x00`, `dev1=0`, `status=0x00`;
//        `docs/probes/KIT15-XE10-IDEDG2.TXT`).
//      - Absent slave (`dev1=1`, or `!bank1_in`) returns `0xFF` on `0x0641`, `0x0E` on all other `tf_sel`
//        ports (`0x0640`, `0x0642..0x064E`), and `0x0F` on `ctl_sel` (`0x074C`/`0x074E`)
//        (`docs/probes/XAUTO2-XE10-IDE640.TXT`, `docs/probes/KIT13-XE10-IDE6402.TXT`).
// 4. Packing & Valid Ranges:
//    - `tf_sel` + `tf_reg[3:0]`: `4'h0` (`0x0640` data low), `4'h1` (`0x0641` data high), `4'h2` (`0x0642`
//      error), `4'h4` (`0x0644` interrupt reason, read-only), `4'h6` (`0x0646` sector number), `4'h8`/`4'hA`
//      (`0x0648`/`0x064A` byte count low/high), `4'hC` (`0x064C` drive/head), `4'hE` (`0x064E` status/command);
//      odd `tf_reg` values other than `4'h1` are invalid (sim-only `$fatal`).
//    - `ctl_sel` + `ctl_addr`: `1'b0` = alternate status / device control (`0x074C`), `1'b1` = drive address
//      (`0x074E`, reads `0x02` when master selected, `0x0F` when slave selected;
//      `docs/probes/KIT13-XE10-IDE6402.TXT`, `docs/probes/KIT1-XE10-IDEPROBE.TXT`).
//    - `sd_lba < 2^23` and `sd_blk_cnt <= 19` (sim-only `$fatal`); `xfer` is active during host data fetches.

`timescale 1ns / 1ps
`default_nettype none

// Power-up initializers on warm-reset-preserving registers keep cycle-0 state deterministic.
/* verilator lint_off PROCASSINIT */
module pc9821_atapi #(
    // 0: the audio commands abort as unknown (atapicmd_a0 default).
    parameter AUDIO_EN = 1'b1,
    parameter LOG_EN = 1'b0,
    parameter integer SYS_CLOCK_HZ = 0
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        io_rd,
    input  wire        io_wr,
    input  wire        tf_sel,
    input  wire [ 3:0] tf_reg,
    input  wire        ctl_sel,
    input  wire        ctl_addr,
    input  wire        bank1_in,
    input  wire        bank_b2_in,
    input  wire [ 7:0] io_din,
    output reg  [ 7:0] io_dout,
    output wire        io_own,
    output wire        irq,
    output wire        xfer,

    input  wire        img_mounted,
    input  wire [63:0] img_size,
    output wire [31:0] sd_lba,
    output wire [ 5:0] sd_blk_cnt,
    output wire        sd_rd,
    input  wire        sd_ack,
    input  wire        sd_buff_wr,
    input  wire [12:0] sd_buff_addr,
    input  wire [15:0] sd_buff_dout,

    input  wire        cdda_req,
    input  wire        cdda_req4,
    input  wire        cdda_played,
    output wire        cdda_flush,
    output wire        cdda_wr,
    output wire [31:0] cdda_data,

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
  localparam [2:0] DA_PAUSE = 3'd2, DA_DONE = 3'd3, DA_NONE = 3'd5;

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

  wire bank1 = bank1_in;
  reg  dev1;
  // Device 1 is absent: STATUS reads 0x00 and only EXECUTE DEVICE DIAGNOSTIC runs (ATA-3 r6 s.9.5.1). NECCDD.SYS
  // selects 0xE0, NECCD.SYS keeps the BIOS's choice.
  wire mine = !dev1;
  wire sel = bank1 && mine;
  wire tf_port = tf_sel || ctl_sel;
  // 0x0432 bit 2 set: pc9821_ata answers the task file (docs/probes/KIT2-XE10-IDE2.TXT:8).
  // The data port is unmeasured in that state (todo/storage/ide-bank-select.md).
  wire data_port = tf_sel && (tf_reg[3:1] == 3'd0);
  assign io_own = bank1 && tf_port && (!bank_b2_in || data_port);

  // FEATURES is not stored: no CD command reads it but SET FEATURES, which aborts.
  reg [7:0]  status, error, sc, sn, drhd;
  reg [15:0] cy;
  reg        nien, srst;
  // INTRQ is high impedance with nIEN set (ATA-3 s.7.2.9).
  reg        irq_pend;
  assign     irq = irq_pend && !nien;
  reg [1:0]  skc;
  reg [2:0]  ascc;
  reg        damsfbcd;         // NEC mode (BCD MSF), set by MODE SENSE page 0x0F

  // Submodule wires: HPS reader / mount geometry, CD-DA player, and ROM.
  wire        mount_edge, loaded, changed, is_pcd, iso_msf_pend;
  wire [19:0] iso_cap, totals;
  wire [ 7:0] tracks, first_trk, ctrl0;
  wire [ 7:0] lo_m, lo_mb, lo_sb, lo_fb;
  wire [ 5:0] lo_s;
  wire [ 6:0] lo_f;
  wire        e_idle, e_non_audio_busy, audio_in_flight, data_pend;
  wire        fetch_abort_mnt, e_abort_pre, e_done, e_data_done, e_audio_done;
  wire [ 2:0] e_nsec;
  wire        buf_stream_we;
  wire [10:0] buf_stream_addr;
  wire [15:0] buf_stream_data;
  wire        audio_stream_start, audio_word_valid;
  wire [15:0] audio_word_data;

  wire [ 2:0] daflag;
  wire [19:0] daplaypos, dacurpos;
  // Consumed only when LOG_EN=1 (u_log).
  /* verilator lint_off UNUSEDSIGNAL */
  wire [19:0] dalength;
  /* verilator lint_on UNUSEDSIGNAL */
  wire        da_lead_now, audio_want, audio_fetch4;

  reg [7:0] cdb [0:11];
  reg [2:0] pkt_words;
  reg [7:0] data_lo;

  (* ramstyle = "M10K" *) reg [15:0] buf_mem [0:2047];
  reg [10:0] buf_raddr;
  reg [15:0] buf_q;
  reg        buf_we    = 1'b0;
  reg [10:0] buf_waddr = 11'd0;
  reg [15:0] buf_wdata = 16'd0;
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

  // Shared LBA-to-MSF converter (used by ISO/raw mount lead-out and READ SUB-CHANNEL).
  reg        cv_busy = 1'b0, cv_ph = 1'b0, cv_owner_mount = 1'b0;
  reg [20:0] cv_x = 21'd0;
  reg [ 7:0] cv_m = 8'd0;
  reg [ 5:0] cv_s = 6'd0;
  wire [20:0] cv_step    = cv_ph ? 21'd75 : 21'd4500;
  wire [21:0] cv_dif     = {1'b0, cv_x} - {1'b0, cv_step};
  wire        cv_step_ge = !cv_dif[21];
  wire        cv_done    = cv_busy && cv_ph && !cv_step_ge;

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
  wire [7:0] cv_mb  = cv_m99 ? 8'hFF : bcd(cv_m[6:0]);
  wire [7:0] cv_sb  = cv_m99 ? 8'h59 : bcd_s(cv_s);
  wire [7:0] cv_fb  = cv_m99 ? 8'h74 : bcd_f(cv_x[6:0]);
  wire [7:0] cv_mf  = damsfbcd ? cv_mb : cv_m;
  wire [7:0] cv_sf  = damsfbcd ? cv_sb : {2'b00, cv_s};
  wire [7:0] cv_ff  = damsfbcd ? cv_fb : {1'b0, cv_x[6:0]};

  localparam [9:0] ROM_INQ = 10'd256;

  function automatic [15:0] iso_word(input [9:0] a, input [19:0] cap, input [7:0] m,
                                     input [5:0] sec, input [6:0] fr,
                                     input [7:0] mb, input [7:0] sb, input [7:0] fb);
    case (a)
      10'd4:            iso_word = 16'h0101;
      10'd8:            iso_word = 16'h0014;
      10'd10:           iso_word = {cap[7:0], 8'h14};
      10'd11:           iso_word = {4'd0, cap[19:8]};
      10'd258:          iso_word = {4'd0, cap[19:16], 8'h00};
      10'd259:          iso_word = {cap[7:0], cap[15:8]};
      10'd513, 10'd769: iso_word = 16'h0002;
      10'd514:          iso_word = {m, 8'h00};
      10'd515:          iso_word = {1'b0, fr, 2'b00, sec};
      10'd770:          iso_word = {mb, 8'h00};
      10'd771:          iso_word = {fb, sb};
      default:          iso_word = 16'h0000;
    endcase
  endfunction

  reg [ 9:0] hdr_addr;
  reg [15:0] vh_q;
  wire [15:0] hq = is_pcd ? buf_q : vh_q;
  always @(posedge clk) vh_q <= iso_word(hdr_addr, iso_cap, lo_m, lo_s, lo_f, lo_mb, lo_sb, lo_fb);

  reg [ 2:0] pp;
  reg [ 6:0] sc_e, sc_r;
  reg [19:0] sc_rel;
  // A paused or finished drive's position wanders by up to 7 frames (atapicmd.c readsubch `pos += (rand() & 7);`).
  // Policenauts' ITP.EXE leaves its end-of-clip wait only when the relative position goes backwards.
  reg [19:0] sc_pos;
  reg [ 7:0] sc_rnd = 8'h5A;
  reg [ 3:0] sc_hi;

  wire [20:0] sc_diff = {1'b0, sc_pos} - {1'b0, sc_hi, hq[7:0], hq[15:8]};

  wire [8:0] bt   = bi_a - 9'd2;
  wire [6:0] te_a = toc_e0 + 7'(bt[8:2]);
  always @* begin
    hdr_addr = 10'd0;
    if (st == S_BUILD) begin
      case (bt[1:0])
        2'd0:    hdr_addr = 10'd8 + {2'd0, te_a, 1'b0};
        2'd2:    hdr_addr = toc_base + {2'd0, te_a, 1'b0};
        2'd3:    hdr_addr = toc_base + {2'd0, te_a, 1'b1};
        default: ;
      endcase
    end else if (st == S_PREP) begin
      case (pp)
        3'd0:    hdr_addr = 10'd256 + {2'd0, sc_e, 1'b0};
        3'd1:    hdr_addr = 10'd257 + {2'd0, sc_e, 1'b0};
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
  reg [9:0] rom_addr;
  always @* begin
    case (bk)
      K_IDENT: rom_addr = {1'b0, bi_a};
      K_INQ:   rom_addr = ROM_INQ + {1'b0, bi_a};
      default: rom_addr = {1'b1, ms_pidx, ms_chg, mq};
    endcase
  end
  wire [15:0] rom_q;
  pc9821_atapi_rom u_rom (
      .clk (clk),
      .addr(rom_addr),
      .q   (rom_q)
  );

  wire [ 8:0] bt_b = bi_b - 9'd2;
  wire [ 6:0] te_b = toc_e0 + 7'(bt_b[8:2]);
  reg  [15:0] bword;
  always @* begin
    bword = 16'h0000;
    case (bk)
      K_IDENT, K_INQ: bword = rom_q;
      // REQUEST SENSE
      K_SENSE: case (bi_b[3:0])
        4'd0:    bword = 16'h0070;
        4'd1:    bword = {12'd0, sk_val(skc)};
        4'd3:    bword = 16'h0B00;
        4'd6:    bword = asc_val(ascc);
        default: ;
      endcase
      // READ CAPACITY: NP2kai returns the sector count, where MMC defines the last LBA.
      K_CAP: case (bi_b[1:0])
        2'd0:    bword = {4'd0, totals[19:16], 8'h00};
        2'd1:    bword = {totals[7:0], totals[15:8]};
        2'd3:    bword = 16'h0008;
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
        3'd0:    bword = {5'h02, daflag, 8'h00};
        3'd1:    bword = sub_full ? 16'h1200 : 16'h0000;
        3'd2:    bword = (daflag == DA_NONE) ? 16'h0001 : {sub_ctrl, 8'h01};
        3'd3:    bword = (daflag == DA_NONE) ? 16'h0000 : {8'h01, sub_point};
        3'd4:    bword = (daflag == DA_NONE) ? 16'h0000 : {ab_m, 8'h00};
        3'd5:    bword = (daflag == DA_NONE) ? 16'h0000 : {ab_f, ab_s};
        3'd6:    bword = (daflag == DA_NONE) ? 16'h0000 : {rl_m, 8'h00};
        default: bword = (daflag == DA_NONE) ? 16'h0000 : {rl_f, rl_s};
      endcase
      // READ TOC format 0
      K_TOC0: begin
        if (bi_b == 9'd0)      bword = {toc_ds[7:0], toc_ds[15:8]};
        else if (bi_b == 9'd1) bword = {first_trk + tracks - 8'd1, first_trk};
        else case (bt_b[1:0])
          2'd0:    bword = {hq[7:0], 8'h00};
          2'd1:    bword = {8'h00, (te_b == tracks[6:0]) ? 8'hAA : (first_trk + 8'(te_b))};
          default: bword = hq;
        endcase
      end
      K_TOC1: case (bi_b[2:0])
        3'd0:    bword = 16'h0A00;
        3'd1:    bword = 16'h0101;
        3'd2:    bword = 16'h1400;
        3'd3:    bword = 16'h0001;
        3'd5:    bword = cdb[1][1] ? 16'h0002 : 16'h0000;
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
    // Absent device 1 (docs/probes/XAUTO2-XE10-IDE640.TXT:7, docs/probes/KIT13-XE10-IDE6402.TXT:22).
    if (!sel) begin
      if (tf_sel && (tf_reg == 4'h1)) io_dout = 8'hFF;
      else if (ctl_sel) io_dout = 8'h0F;
      else if (tf_sel) io_dout = 8'h0E;
    end else if (tf_sel) begin
      case (tf_reg)
        4'h0: io_dout = data_in ? buf_q[7:0]  : 8'h00;
        4'h1: io_dout = data_in ? buf_q[15:8] : (!status[7] && !status[3]) ? 8'hFF : 8'h00;
        4'h2: io_dout = error;
        4'h4: io_dout = sc;
        4'h6: io_dout = sn;
        4'h8: io_dout = cy[7:0];
        4'hA: io_dout = cy[15:8];
        4'hC: io_dout = drhd;
        4'hE: io_dout = status;
        default: ;
      endcase
    end else if (ctl_sel) begin
      // Measured at head 0 (docs/probes/KIT13-XE10-IDE6402.TXT:23 `a74E=02`; KIT1-XE10-IDEPROBE.TXT:23 `074E=02`).
      io_dout = ctl_addr ? 8'h02 : status;
    end
  end

  wire [31:0] cdb_lba   = {cdb[2], cdb[3], cdb[4], cdb[5]};
  wire [15:0] cdb_len78 = {cdb[7], cdb[8]};
  wire [19:0] msf_pos_q, msf_len_q;
  wire        msf_hold;
  wire [ 7:0] toc_top = tracks + 8'd1;
  // 0 = track 1, 0xAA = the lead-out
  wire [ 7:0] toc_st  = (cdb[6] == 8'h00) ? 8'd1 : (cdb[6] == 8'hAA) ? toc_top : cdb[6];
  wire [ 8:0] toc_rem = {1'b0, toc_top} - {1'b0, toc_st};
  wire        toc_ok  = (toc_st != 8'd0) && !toc_rem[8];
  // tracks <= 99 => toc_ent <= 100 fits in 7 bits.
  /* verilator lint_off UNUSEDSIGNAL */
  wire [ 7:0] toc_ent = toc_rem[7:0] + 8'd1;
  /* verilator lint_on UNUSEDSIGNAL */
  wire [ 5:0] pcode    = cdb[2][5:0];
  wire [ 9:0] ms_cnt   = (pcode == 6'h0F) ? 10'd24 : (pcode == 6'h01) ? 10'd16 :
                         (pcode == 6'h0D) ? 10'd16 : (pcode == 6'h0E) ? 10'd24 :
                         (pcode == 6'h2A) ? 10'd28 : 10'd60;
  wire        ms_known = (pcode == 6'h0F) || (pcode == 6'h01) || (pcode == 6'h0D) ||
                         (pcode == 6'h0E) || (pcode == 6'h2A) || (pcode == 6'h3F);

  function automatic [9:0] clamp_xfer(input [9:0] full, input [15:0] alloc);
    clamp_xfer = ((|alloc[15:10]) || (alloc[9:0] > full)) ? full : alloc[9:0];
  endfunction
  wire [15:0] bxfer  = {6'd0, bxfer10};
  wire [ 8:0] bn     = 9'((bxfer10 + 10'd1) >> 1);
  wire [15:0] ms_len = bxfer - 16'd2;
  wire [15:0] toc_ds = {6'd0, (tracks[6:0] + 7'd1) - toc_e0, 3'd2};

  wire abort_now = io_wr && bank1 &&
                   ((tf_sel && (tf_reg == 4'hE) && (io_din == 8'h90 || (mine && io_din == 8'h08))) ||
                    (ctl_sel && !ctl_addr && (io_din[2] != srst)));

  wire exec_go = (st == S_EXEC) && !abort_now && rst_n && !mount_edge &&
                 !e_non_audio_busy && !data_pend && !msf_hold;

  wire pkt_w4 = rst_n && io_wr && sel && tf_sel && (tf_reg == 4'h1) && (st == S_PKT) && status[3] &&
                (pkt_words == 3'd4);
  reg  msf_is47 = 1'b0;
  always @(posedge clk) begin
    if (!rst_n) msf_is47 <= 1'b0;
    else if (pkt_w4) msf_is47 <= (cdb[0] == 8'h47);
  end
  wire msf_busy;
  pc9821_atapi_msf_seq u_msf (
      .clk   (clk),
      .rst_n (rst_n),
      .start (pkt_w4),
      .bcd   (damsfbcd),
      .bytes ({cdb[8], cdb[7], cdb[6], cdb[5], cdb[4], cdb[3]}),
      .busy  (msf_busy),
      .pos   (msf_pos_q),
      .len   (msf_len_q),
      .chk_en(exec_go && cmd_is_pkt && (cdb[0] == 8'h47))
  );
  assign msf_hold = msf_busy && msf_is47 && cmd_is_pkt;

  // One comparator: the CDB's LBA in S_EXEC, the running READ's else.
  wire [19:0] rng_lba      = (st == S_EXEC) ? cdb_lba[19:0] : rd_lba;
  wire        rng_lt       = rng_lba < totals;
  wire        cdb_in_range = (cdb_lba[31:20] == 12'd0) && rng_lt;
  wire        tur_change   = (cdb[0] == 8'h00) && loaded && changed;
  // A disc change fails the READ(10) in flight with ASC 0x21 (atapicmd.c atapi_dataread; fdd/sxsi.c sxsi_devopen).
  wire        read_active  = cmd_is_pkt && ((st == S_FETCH) || (st == S_DATA && dp_read));
  reg         rd_medchg    = 1'b0;
  wire        rd_fail      = rd_medchg || mount_edge;
  wire        cv_start_abs = (st == S_PREP) && (pp == 3'd4) && !cv_busy;
  wire        cv_start_rel = (st == S_PREP) && (pp == 3'd5) && cv_done && !cv_owner_mount;
  wire        cv_start_iso = iso_msf_pend && !cv_busy && !cv_start_abs;
  wire        toc_success  = loaded && ((cdb[9][7:6] == 2'd0 && toc_ok) || (cdb[9][7:6] == 2'd1));
  wire        clr_changed  = exec_go && cmd_is_pkt &&
                             ((cdb[0] == 8'h00 && loaded) || (cdb[0] == 8'h43 && toc_success));

  // Factored S_EXEC / S_DATA / S_PREP / S_FETCH response decode.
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
        ex_alloc = (cdb_len78 == 16'd0) ? 16'd12 : cdb_len78;
      end
      8'h45, 8'h47, 8'h4B: if (AUDIO_EN) ex_done = 1'b1; else ex_abrt = 1'b1;
      default: ex_abrt = 1'b1;
    endcase
  end

  wire data_rd_hi    = io_rd && sel && tf_sel && (tf_reg == 4'h1) && data_in;
  wire data_rd_end   = data_rd_hi && !({1'b0, ptr} + 11'd1 < dp_words);
  wire data_done_ev  = data_rd_end && cmd_is_pkt && (!dp_read || rd_left == 16'd0);
  wire data_err_ev   = data_rd_end && cmd_is_pkt && dp_read && (rd_left != 16'd0) &&
                       (rd_fail || !rng_lt);
  wire prep_build_ev = (st == S_PREP) && !abort_now && (pp == 3'd6) && cv_done && !cv_owner_mount;
  wire fetch_err_ev  = (st == S_FETCH) && !abort_now &&
                       (fetch_abort_mnt || (e_data_done && rd_fail));

  wire        do_build_raw = (exec_go && ex_build) || prep_build_ev;
  wire  [3:0] bld_kind     = prep_build_ev ? K_SUBCH   : ex_bk;
  wire  [9:0] bld_full     = prep_build_ev ? 10'd16    : ex_full;
  wire [15:0] bld_alloc    = prep_build_ev ? cdb_len78 : ex_alloc;
  wire  [9:0] bld_xfer10   = clamp_xfer(bld_full, bld_alloc);
  wire        build_zero   = do_build_raw && cmd_is_pkt && (bld_xfer10 == 10'd0);
  wire        do_cmddone   = (exec_go && ex_done) || data_done_ev || build_zero;
  wire        do_senderr   = (exec_go && ex_err)  || data_err_ev || fetch_err_ev;
  wire        do_err_set   = (data_err_ev || fetch_err_ev) ? 1'b1 : ex_err_set;
  wire  [3:0] do_err_sk    = (data_err_ev || fetch_err_ev) ? SK_ILLEGAL : ex_sk;
  wire [15:0] do_err_asc   = (data_err_ev || fetch_err_ev) ? ASC_LBA_OUT_OF_RANGE : ex_asc;
  wire        do_sendabrt  = exec_go && ex_abrt;
  wire        do_build     = do_build_raw && !build_zero;

  wire read_first = exec_go && cmd_is_pkt && (cdb[0] == 8'h28) && (cdb_len78 != 16'd0) &&
                    cdb_in_range;
  wire read_next  = data_rd_end && cmd_is_pkt && dp_read && (rd_left != 16'd0) &&
                    !rd_fail && rng_lt;
  wire fetch_req  = (read_first || read_next) && rst_n && !abort_now;

  // Unified single-cycle irq_pend set/clear decode (R2/R3: set wins over 0x064E read clear; SRST set
  // edge is disjoint from all set sources because ctl_sel excludes tf_sel and abort_now gates FSM sets).
  function automatic bit ata_cmd_sets_irq(input [7:0] op, input ready);
    case (op)
      8'h90, 8'h08: ata_cmd_sets_irq = 1'b1;
      8'hEC, 8'h40, 8'h41, 8'hE0, 8'hE1, 8'hE5, 8'hE7, 8'hDE, 8'hDF, 8'hF8,
      8'h10, 8'h11, 8'h12, 8'h13, 8'h14, 8'h15, 8'h16, 8'h17,
      8'h18, 8'h19, 8'h1A, 8'h1B, 8'h1C, 8'h1D, 8'h1E, 8'h1F,
      8'h20, 8'h21, 8'h30, 8'h31, 8'h91, 8'hB0, 8'hC4, 8'hC5, 8'hC6, 8'hDA,
      8'hEF:        ata_cmd_sets_irq = ready;
      default:      ata_cmd_sets_irq = 1'b0;
    endcase
  endfunction
  wire irq_srst_clr = io_wr && bank1 && ctl_sel && !ctl_addr && io_din[2] && !srst;
  wire irq_rd_clr   = io_rd && sel && tf_sel && (tf_reg == 4'hE) && !nien;
  wire irq_clr      = irq_srst_clr || irq_rd_clr;
  wire irq_set      = !nien && (
                      (io_wr && bank1 && tf_sel && (tf_reg == 4'hE) && (mine || io_din == 8'h90) &&
                       ata_cmd_sets_irq(io_din, (st == S_IDLE) || (st == S_PKT) || (st == S_DATA))) ||
                      ((st == S_BUILD) && !abort_now && (bi_a == bn)) ||
                      ((st == S_FETCH) && e_data_done && !abort_now && !fetch_err_ev) ||
                      do_cmddone || do_senderr || do_sendabrt);

  // atapicmd.c senddata, cmddone, senderror, sendabort; ideio.c cmdabort.
  task automatic t_ata_abort;
    begin
      status <= ST_DRDY | ST_ERR; error <= ERR_ABRT;
      st <= S_IDLE;
    end
  endtask
  task automatic t_signature;
    begin
      drhd[3:0] <= 4'd0; sc <= 8'h01; sn <= 8'h01; cy <= 16'hEB14;
    end
  endtask

  // Buffer write port: HPS stream writes (including EK_HDR during reset) take priority; mutually
  // exclusive with S_BUILD by protocol.
  wire build_we = rst_n && (st == S_BUILD) && !abort_now && bv_b;
  always @(posedge clk) begin
    if (buf_stream_we) begin
      buf_we    <= 1'b1;
      buf_waddr <= buf_stream_addr;
      buf_wdata <= buf_stream_data;
    end else if (build_we) begin
      buf_we    <= 1'b1;
      buf_waddr <= {2'b00, bi_b};
      buf_wdata <= bword;
    end else begin
      buf_we    <= 1'b0;
      if (!rst_n) begin
        buf_waddr <= 11'd0;
        buf_wdata <= 16'd0;
      end
    end
  end

  always @(posedge clk) begin
    if (!rst_n) begin
      dev1 <= 1'b0;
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
      pp <= 3'd0; sc_e <= 7'd0; sc_r <= 7'd0; sc_rel <= 20'd0; sc_pos <= 20'd0; sc_hi <= 4'h0;
      rd_medchg <= 1'b0;
      for (int i = 0; i < 12; i++) cdb[i] <= 8'h00;
    end else begin
      rd_medchg <= (rd_medchg && !exec_go) || (mount_edge && read_active);
      irq_pend  <= (irq_pend && !irq_clr) || irq_set;

      if (io_wr && bank1) begin
        if (tf_sel && (tf_reg == 4'hC)) begin
          dev1 <= io_din[4];
          drhd <= io_din;
        end else if (ctl_sel && !ctl_addr) begin
          nien <= io_din[1];
          srst <= io_din[2];
          // Setting SRST clears both drives; releasing it restores the signature (ideio_o74c).
          if (io_din[2] && !srst) begin
            status <= 8'h00; error <= 8'h00; st <= S_IDLE;
          end else if (!io_din[2] && srst) begin
            t_signature; drhd <= 8'h00; dev1 <= 1'b0;
            status <= ST_DRDY | ST_DSC | ST_ERR; error <= ERR_AMNF; st <= S_IDLE;
          end
        end
        if (mine && tf_sel) case (tf_reg)
          // A write leaves the interrupt reason (docs/probes/KIT13-XE10-IDE6402.TXT:23 `tf=00 03` after 0x0644 <- 3C).
          4'h4: ;
          4'h6: sn <= io_din;
          4'h8: cy[7:0] <= io_din;
          4'hA: cy[15:8] <= io_din;
          4'h0: data_lo <= io_din;
          4'h1: if (st == S_PKT && status[3]) begin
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
        if (tf_sel && (tf_reg == 4'hE) && (mine || io_din == 8'h90)) begin
          case (io_din)
            // EXECUTE DEVICE DIAGNOSTIC interrupts; a reset and the diagnostic leave drive/head 00
            // (docs/probes/KIT15-XE10-IDEDG2.TXT:36 `p1=02 err=01 sc=01 sn=01 sig=EB14 dh=00 st=00`).
            8'h90: begin
              t_signature; drhd <= 8'h00; dev1 <= 1'b0; status <= 8'h00; error <= ERR_AMNF; st <= S_IDLE;
            end
            8'h08: begin   // DEVICE RESET
              t_signature; drhd <= 8'h00; dev1 <= 1'b0; status <= 8'h00; error <= ERR_AMNF; st <= S_IDLE;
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
              8'h40, 8'h41: status <= status & ~ST_BSY;
              8'hE0: ;
              8'hE1: if (status[6]) begin
                status <= ST_DRDY | ST_DSC; error <= 8'h00;
              end else t_ata_abort;
              8'hE5: begin sc <= 8'hFF; status <= status & ~ST_BSY; end
              8'hE7: begin status <= ST_DRDY; error <= 8'h00; end
              8'hDE, 8'hDF: status <= (status | ST_DRDY) & ~(ST_BSY | ST_DMRD | ST_DRQ | ST_ERR);
              8'hF8: begin
                sn <= totals[7:0]; cy <= {4'd0, totals[19:8]}; drhd[3:0] <= 4'd0;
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

      if (data_rd_hi) begin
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
        if (bi_a == bn) begin
          if (cmd_is_pkt) begin
            sc <= INTR_IO; cy <= bxfer; skc <= SKC_NONE; ascc <= ASCC_NONE;
          end
          status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_ERR)) | ST_DRQ | ST_DSC;
          error <= 8'h00;
          ptr <= 10'd0; dp_words <= {2'd0, bn}; dp_read <= 1'b0;
          st <= S_DATA;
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

      if (st == S_FETCH && e_data_done && !abort_now && !fetch_err_ev) begin
        rd_lba <= rd_lba + 20'd1; rd_left <= rd_left - 16'd1;
        sc <= INTR_IO; cy <= 16'd2048;
        status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_ERR)) | ST_DRQ;
        error <= 8'h00; skc <= SKC_NONE; ascc <= ASCC_NONE;
        ptr <= 10'd0; dp_words <= 11'd1024; dp_read <= 1'b1;
        st <= S_DATA;
      end

      if (do_cmddone) begin
        sc <= INTR_IO | INTR_CD;
        status <= (status & ~(ST_BSY | ST_DRQ | ST_DSC | ST_ERR)) | ST_DRDY | ST_DSC;
        error <= 8'h00; skc <= SKC_NONE; ascc <= ASCC_NONE;
        st <= S_IDLE;
      end else if (do_senderr) begin
        sc <= INTR_IO | INTR_CD;
        status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_DRQ)) | ST_ERR | ST_DSC;
        if (do_err_set) begin
          error <= {do_err_sk, error[3:0]};
          skc   <= sk_enc(do_err_sk);
          ascc  <= asc_enc(do_err_asc);
        end
        st <= S_IDLE;
      end else if (do_sendabrt) begin
        skc <= SKC_ABORTED; error <= ERR_ABRT;
        sc <= INTR_IO | INTR_CD;
        status <= (status & ~(ST_BSY | ST_DMRD | ST_DSC | ST_DRQ)) | ST_ERR | ST_DSC;
        st <= S_IDLE;
      end else if (do_build) begin
        bk <= bld_kind; bxfer10 <= bld_xfer10;
        bi_a <= 9'd0; bv_b <= 1'b0;
        st <= S_BUILD;
      end
    end
  end

  // Shared LBA-to-MSF converter: runs during reset for ISO mount lead-out (cv_owner_mount=1).
  always @(posedge clk) begin
    if (cv_start_abs || cv_start_rel || cv_start_iso) begin
      cv_busy        <= 1'b1;
      cv_ph          <= 1'b0;
      cv_m           <= 8'd0;
      cv_s           <= 6'd0;
      cv_owner_mount <= cv_start_iso;
      cv_x           <= cv_start_rel ? {1'b0, sc_rel} : {1'b0, cv_start_iso ? iso_cap : sc_pos} + 21'd150;
    end else if (cv_done || (!rst_n && !cv_owner_mount)) begin
      cv_busy        <= 1'b0;
      cv_owner_mount <= 1'b0;
    end else if (cv_busy) begin
      if (!cv_ph && !cv_step_ge) cv_ph <= 1'b1;
      else begin
        cv_x <= cv_dif[20:0];
        if (cv_ph) cv_s <= cv_s + 6'd1;
        else       cv_m <= cv_m + 8'd1;
      end
    end
  end

  pc9821_atapi_hps #(
      .AUDIO_EN(AUDIO_EN)
  ) u_hps (
      .clk               (clk),
      .rst_n             (rst_n),
      .img_mounted       (img_mounted),
      .img_size          (img_size),
      .sd_lba            (sd_lba),
      .sd_blk_cnt        (sd_blk_cnt),
      .sd_rd             (sd_rd),
      .sd_ack            (sd_ack),
      .sd_buff_wr        (sd_buff_wr),
      .sd_buff_addr      (sd_buff_addr),
      .sd_buff_dout      (sd_buff_dout),
      .hdr_hold          ((st == S_EXEC) || (st == S_BUILD) || (st == S_PREP)),
      .fetch_req         (fetch_req),
      .abort_now         (abort_now),
      .rd_lba            (rd_lba),
      .clr_changed       (clr_changed),
      .audio_req         (audio_want),
      .audio_fetch4      (audio_fetch4),
      .audio_pos         (dacurpos),
      .cdda_flush        (cdda_flush),
      .cv_start_iso      (cv_start_iso),
      .cv_done_mount     (cv_done && cv_owner_mount),
      .cv_m              (cv_m),
      .cv_s              (cv_s),
      .cv_f              (cv_x[6:0]),
      .cv_mb             (cv_mb),
      .cv_sb             (cv_sb),
      .cv_fb             (cv_fb),
      .mount_edge        (mount_edge),
      .loaded            (loaded),
      .changed           (changed),
      .is_pcd            (is_pcd),
      .iso_msf_pend      (iso_msf_pend),
      .iso_cap           (iso_cap),
      .totals            (totals),
      .tracks            (tracks),
      .first_trk         (first_trk),
      .ctrl0             (ctrl0),
      .lo_m              (lo_m),
      .lo_s              (lo_s),
      .lo_f              (lo_f),
      .lo_mb             (lo_mb),
      .lo_sb             (lo_sb),
      .lo_fb             (lo_fb),
      .e_idle            (e_idle),
      .e_non_audio_busy  (e_non_audio_busy),
      .audio_in_flight   (audio_in_flight),
      .xfer              (xfer),
      .data_pend         (data_pend),
      .fetch_abort_mnt   (fetch_abort_mnt),
      .e_abort_pre       (e_abort_pre),
      .e_done            (e_done),
      .e_data_done       (e_data_done),
      .e_audio_done      (e_audio_done),
      .e_nsec            (e_nsec),
      .buf_stream_we     (buf_stream_we),
      .buf_stream_addr   (buf_stream_addr),
      .buf_stream_data   (buf_stream_data),
      .audio_stream_start(audio_stream_start),
      .audio_word_valid  (audio_word_valid),
      .audio_word_data   (audio_word_data)
  );

  pc9821_atapi_cdda #(
      .AUDIO_EN(AUDIO_EN)
  ) u_cdda (
      .clk               (clk),
      .rst_n             (rst_n),
      .exec_pkt          (exec_go && cmd_is_pkt),
      .cdb0              (cdb[0]),
      .cdb8_0            (cdb[8][0]),
      .tur_change        (tur_change),
      .cdb_in_range      (cdb_in_range),
      .cdb_lba_lo        (cdb_lba[19:0]),
      .cdb_len78         (cdb_len78),
      .msf_pos_q         (msf_pos_q),
      .msf_len_q         (msf_len_q),
      .mount_edge        (mount_edge),
      .loaded            (loaded),
      .is_pcd            (is_pcd),
      .totals            (totals),
      .e_idle            (e_idle),
      .audio_in_flight   (audio_in_flight),
      .e_done            (e_done),
      .e_audio_done      (e_audio_done),
      .e_abort_pre       (e_abort_pre),
      .e_nsec            (e_nsec),
      .audio_stream_start(audio_stream_start),
      .audio_word_valid  (audio_word_valid),
      .audio_word_data   (audio_word_data),
      .cdda_req          (cdda_req),
      .cdda_req4         (cdda_req4),
      .cdda_played       (cdda_played),
      .cdda_flush        (cdda_flush),
      .cdda_wr           (cdda_wr),
      .cdda_data         (cdda_data),
      .daflag            (daflag),
      .daplaypos         (daplaypos),
      .dacurpos          (dacurpos),
      .dalength          (dalength),
      .da_lead_now       (da_lead_now),
      .audio_want        (audio_want),
      .audio_fetch4      (audio_fetch4)
  );

  // synthesis translate_off
  // Simulation contract checks: mutually exclusive selects and valid tf_reg.
  always @(posedge clk)
    if (rst_n && tf_sel && ctl_sel)
      $fatal(1, "pc9821_atapi %m: tf_sel and ctl_sel asserted together");
  always @(posedge clk)
    if (rst_n && tf_sel && tf_reg[0] && (tf_reg != 4'h1))
      $fatal(1, "pc9821_atapi %m: invalid odd tf_reg=%0h with tf_sel=1", tf_reg);
  // synthesis translate_on

  // The debug log; tools/debug/decode_cdlog.py gives its format.
  generate if (LOG_EN) begin : g_log
    pc9821_atapi_log #(
        .SYS_CLOCK_HZ(SYS_CLOCK_HZ),
        .AUDIO_EN    (AUDIO_EN)
    ) u_log (
        .clk         (clk),
        .rst_n       (rst_n),
        .ev_cmd      (io_wr && bank1 && tf_sel && (tf_reg == 4'hE)),
        .ev_cdb      (exec_go && cmd_is_pkt),
        .ev_ctl      (io_wr && bank1 && ctl_sel && !ctl_addr),
        .ev_mnt      (mount_edge),
        .data_rd_hi  (data_rd_hi),
        .buf_q       (buf_q),
        .io_din      (io_din),
        .st          (st),
        .loaded      (loaded),
        .is_pcd      (is_pcd),
        .tracks      (tracks),
        .totals      (totals),
        .img_size_lo (img_size[39:0]),
        .status      (status),
        .error       (error),
        .sc          (sc),
        .cy          (cy),
        .drhd        (drhd),
        .dev1        (dev1),
        .sk          (sk_val(skc)),
        .asc         (asc_val(ascc)),
        .cdb_flat    ({cdb[11], cdb[10], cdb[9], cdb[8], cdb[7], cdb[6],
                       cdb[5],  cdb[4],  cdb[3], cdb[2], cdb[1], cdb[0]}),
        .daflag      (daflag),
        .dacurpos    (dacurpos),
        .dalength    (dalength),
        .e_idle      (e_idle),
        .e_audio_done(e_audio_done),
        .e_nsec      (e_nsec),
        .cdda_req    (cdda_req),
        .log_byte    (log_byte),
        .log_we      (log_we),
        .log_accept  (log_accept)
    );
  end else begin : g_no_log
    assign log_byte = 8'h00;
    assign log_we   = 1'b0;
    // Unused when LOG_EN=0.
    /* verilator lint_off UNUSEDSIGNAL */
    wire log_unused = log_accept;
    /* verilator lint_on UNUSEDSIGNAL */
  end endgenerate

endmodule
/* verilator lint_on PROCASSINIT */

`default_nettype wire
