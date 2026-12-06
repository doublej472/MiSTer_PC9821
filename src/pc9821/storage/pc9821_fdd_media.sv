// Floppy media for pc9821_fdc: D88, raw (XDF/HDM/FDD/BIN family) and Anex86 FDI images, two drives
// sharing one engine over the shared HPS block adapter (docs/trade-candidates.md T9).
//
// D88 (NP2kai fdd/d88head.h): 0x2B0-byte header (protect at 0x1A, fd_type at 0x1B, trackp[164] LE32 at 0x20),
// then per track [16-byte _D88SEC: c,h,r,n, sectors LE16 @4, mfm_flg @6, rpm_flg @13, size LE16 @14][data].
// Sector search: searchsector_d88, diskimage/fd/fdd_d88.c:220-258; reads return min(128 << N, size) file
// bytes then zeroes, fdd_read_d88 :400-447; track index (C << 1) | H, fdd_seek_d88 :369-373.
// fd_type major 0/1/2 = 2D/2DD/2HD (diskimage/fddfile.h:42-44; switch fdd_d88.c:92-118; MAME d88_dsk.cpp:455-459);
// major 3 is also taken, as 2HD (d88_major_ok).
// Raw: geometry from the file size, NP2kai's supportxdf table (diskimage/fd/fdd_xdf.c:20-74), offset
// fdd_read_xdf :352-355. FDI: fdd_xdf.c fdd_set_fdi, :164-273.
// READ ID walk: fdd_readid_d88 :494-552, fdd_readid_common diskimage/fddfile.c:319-345.
// A write is written back before the result: NP2kai writesector(), io/fdc.c:394-405.
// D88 FORMAT TRACK: fdd_formating_d88 / endoftrack, diskimage/fd/fdd_d88.c:603-736. The track is rebuilt in place
// only when it already exists and its extent (to the next track pointer, nexttrackptr :15-27) holds it; growing the
// file (fileappend) is refused, so the header and every other track stay untouched.

`default_nettype none

module pc9821_fdd_media (
    input wire clk,
    input wire reset,

    input  wire        img_mounted,
    input  wire [63:0] img_size,
    input  wire        img1_mounted,
    input  wire [63:0] img1_size,
    // Read-only mount flag, one register for both slots: sys/hps_io.sv:158 `output reg        img_readonly,`. Feeds NP2kai's protect condition,
    // `(attr & 1) || (fdd->inf.d88.head.protect & 0x10) || (ro)`, diskimage/fd/fdd_d88.c:306.
    input  wire        img_readonly,

    output reg         blk_req_rd,
    output reg  [15:0] blk_req_lba,
    output reg         blk_slot,
    input  wire        blk_done,
    input  wire        blk_err,
    input  wire        blk_busy,
    input  wire        blk_fill_we,
    input  wire [ 7:0] blk_fill_addr,
    input  wire [15:0] blk_fill_data,
    output reg         blk_req_wr,
    input  wire [ 7:0] blk_rd_addr,
    output reg  [15:0] blk_rd_data,

    // FDC_DriveCheck: NP2kai io/fdc.c:175-193.
    output reg  [1:0]  present,
    output reg  [1:0]  writeprotect,
    // NP2kai ready-change interrupt: fdd/diskdrv.c:256-284.
    output reg  [1:0]  chg,

    input  wire        req,
    input  wire        req_hdr,
    input  wire        req_wr,
    // NP2kai fdcstatusreset drops a half-received write buffer: io/fdc.c:851-855.
    input  wire        abort,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [1:0]  unit,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [7:0]  req_c,
    input  wire [7:0]  req_h,
    input  wire [7:0]  req_tc,
    input  wire        req_hd,
    // RAW images are all MFM: NP2kai fdd_seeksector_common `(fdc.mf != 0xff) && (fdc.mf != 0x40)` -> 0xc0,
    // fdd_readid_common `!fdc.mf` -> 0xe0 (diskimage/fddfile.c); D88 header match: searchsector_d88 mfm_flg test.
    // An FM READ ID never sees an MFM ID field: MAME upd765.cpp read_id_start (0x4489 vs 0xf57e), SCAN_ID_FAILED ST1_ND|ST1_MA.
    // Divergence: NP2kai's D88 READ ID does not test MF, only rpmcheck (fdd_readid_d88, fdd_d88.c:507); its raw path does.
    input  wire        req_mf,
    // Media mode: NP2kai CTRL_FDMEDIA, io/fdc.c fdc_obe; d88trk_read switch (fdd_d88.c) and
    // fdd_seeksector_common (diskimage/fddfile.c). The 2D track fold (fdd_d88.c:93-99) is not modelled.
    input  wire        req_2hd,
    input  wire        req_rpm,
    input  wire [7:0]  req_r,
    input  wire [7:0]  req_n,
    input  wire [7:0]  req_idx,
    output wire        ready,
    output wire        rdy,
    output wire        hdrv,
    output wire        err,
    output wire [7:0]  dout,
    input  wire        adv,
    input  wire [7:0]  din,
    // NP2kai answers READ ID with the track register and head, not the header's C/H: fdd_readid_d88, fdd_d88.c:522-526.
    output reg  [7:0]  hdr_r,
    output reg  [7:0]  hdr_n,
    output reg  [7:0]  hdr_sects
);

  initial present = 2'b00;
  initial writeprotect = 2'b00;
  initial chg = 2'b00;

  // trackp[164][4]: d88head.h:20-29; NP2kai holds one ptr[164] per image, diskimage/fddfile.h:64-72.
  localparam [31:0] D88_MAX_EXTENT = 32'd2_000_000;
  generate
    if ((D88_MAX_EXTENT >> 9) > 32'd65535) begin : gen_blk_index_width_check
      initial
        $error("pc9821_fdd_media: the D88 extent bound %0d bytes needs a block index wider than the 16 bits blk_lba/blk_req_lba are declared at",
               D88_MAX_EXTENT);
    end
  endgenerate

  (* ramstyle = "M10K, no_rw_check" *) reg [15:0] blk [0:255];

  (* ramstyle = "M10K, no_rw_check" *) reg [21:0] trackp [0:511];
  /* verilator lint_off UNUSEDSIGNAL */
  reg  [7:0]  fd_type;
  reg  [7:0]  fd_protect;
  /* verilator lint_on UNUSEDSIGNAL */

  reg  [21:0] fd_size [0:1];
  reg  [ 1:0] is_d88;
  reg  [ 7:0] raw_tracks [0:1];
  reg  [ 7:0] raw_sects  [0:1];
  reg  [ 1:0] cls_2dd;
  reg  [ 1:0] cls_rpm1;
  reg  [ 1:0] cls_minor;
  reg  [ 7:0] raw_n      [0:1];
  reg  [11:0] raw_hblk   [0:1];
  reg  [ 1:0] mnt_req;
  reg  [21:0] mnt_size [0:1];
  reg  [ 1:0] mnt_ro;
  reg         req_u;
  reg         mnt_u;

  reg  [ 1:0] mnt_lvl_q;
  initial mnt_lvl_q = 2'b00;
  always @(posedge clk) mnt_lvl_q <= {img1_mounted, img_mounted};
  wire [ 1:0] mnt_ev = {img1_mounted, img_mounted} & ~mnt_lvl_q;
  always @(posedge clk) chg <= chg ^ mnt_ev;
  reg         bstale;

  localparam [7:0] RAW_T154 = 8'd154, RAW_T156 = 8'd156,
                   RAW_T158 = 8'd158, RAW_T160 = 8'd160;
  localparam [7:0] RAW_S8  = 8'd8,  RAW_S9  = 8'd9,  RAW_S15 = 8'd15,
                   RAW_S18 = 8'd18, RAW_S21 = 8'd21, RAW_S26 = 8'd26;
  localparam [7:0] RAW_N1 = 8'd1, RAW_N2 = 8'd2, RAW_N3 = 8'd3;

  localparam [31:0] RAW_SZ_HD5 = {24'd0, RAW_T160} * {24'd0, RAW_S15} * (32'd128 << RAW_N2);
  localparam [31:0] RAW_SZ_XDF = {24'd0, RAW_T154} * {24'd0, RAW_S8}  * (32'd128 << RAW_N3);
  localparam [31:0] RAW_SZ_HD4 = {24'd0, RAW_T160} * {24'd0, RAW_S18} * (32'd128 << RAW_N2);
  localparam [31:0] RAW_SZ_DMF = {24'd0, RAW_T160} * {24'd0, RAW_S21} * (32'd128 << RAW_N2);
  localparam [31:0] RAW_SZ_H01 = {24'd0, RAW_T154} * {24'd0, RAW_S26} * (32'd128 << RAW_N1);
  localparam [31:0] RAW_SZ_HD9 = {24'd0, RAW_T154} * {24'd0, RAW_S9}  * (32'd128 << RAW_N3);
  localparam [31:0] RAW_SZ_DD6 = {24'd0, RAW_T160} * {24'd0, RAW_S8}  * (32'd128 << RAW_N2);
  localparam [31:0] RAW_SZ_DD9 = {24'd0, RAW_T160} * {24'd0, RAW_S9}  * (32'd128 << RAW_N2);
  localparam [31:0] RAW_SZ_T156 = {24'd0, RAW_T156} * {24'd0, RAW_S8} * (32'd128 << RAW_N3);
  localparam [31:0] RAW_SZ_T158 = {24'd0, RAW_T158} * {24'd0, RAW_S8} * (32'd128 << RAW_N3);
  localparam [31:0] RAW_SZ_T160 = {24'd0, RAW_T160} * {24'd0, RAW_S8} * (32'd128 << RAW_N3);

  localparam [31:0] RAW_TMAX =
      (RAW_T154 >= RAW_T156 && RAW_T154 >= RAW_T158 && RAW_T154 >= RAW_T160) ? {24'd0, RAW_T154} :
      (RAW_T156 >= RAW_T158 && RAW_T156 >= RAW_T160)                         ? {24'd0, RAW_T156} :
      (RAW_T158 >= RAW_T160)                                                 ? {24'd0, RAW_T158} :
                                                                               {24'd0, RAW_T160};
  localparam [63:0] RAW_MAX_EXTENT = {32'd0, RAW_SZ_DMF};
  generate
    if ((RAW_SZ_HD5  > RAW_MAX_EXTENT[31:0]) || (RAW_SZ_XDF  > RAW_MAX_EXTENT[31:0]) ||
        (RAW_SZ_HD4  > RAW_MAX_EXTENT[31:0]) || (RAW_SZ_DMF  > RAW_MAX_EXTENT[31:0]) ||
        (RAW_SZ_H01  > RAW_MAX_EXTENT[31:0]) || (RAW_SZ_HD9  > RAW_MAX_EXTENT[31:0]) ||
        (RAW_SZ_DD6  > RAW_MAX_EXTENT[31:0]) || (RAW_SZ_DD9  > RAW_MAX_EXTENT[31:0]) ||
        (RAW_SZ_T156 > RAW_MAX_EXTENT[31:0]) || (RAW_SZ_T158 > RAW_MAX_EXTENT[31:0]) ||
        (RAW_SZ_T160 > RAW_MAX_EXTENT[31:0])) begin : gen_raw_extent_bound_check
      initial
        $error("pc9821_fdd_media: a raw row exceeds RAW_MAX_EXTENT (%0d bytes) - the bound NAMES the widest row and must be repointed when a row grows past it",
               RAW_MAX_EXTENT);
    end
    if ((RAW_MAX_EXTENT >> 9) > 64'd65535) begin : gen_raw_blk_index_width_check
      initial
        $error("pc9821_fdd_media: the widest raw geometry (%0d half-tracks, %0d bytes) needs a block index wider than the 16 bits blk_lba/blk_req_lba are declared at",
               RAW_TMAX, RAW_MAX_EXTENT);
    end
  endgenerate

  reg         bready;
  reg         bwant;
  reg         rbusy;
  reg  [ 9:0] foff;
  reg  [15:0] blk_lba;
  reg  [20:0] img_left;

  wire [15:0] cur_word = blk[foff[8:1]];
  wire [7:0]  cur_byte = foff[0] ? cur_word[15:8] : cur_word[7:0];

  reg         bdirty;
  reg         wbwant;
  reg  [15:0] wb_lba;
  reg  [ 7:0] wlo;
  reg         wlo_v;

  localparam [3:0] ST_NONE  = 4'd0,
                   ST_MNT   = 4'd1,
                   ST_PARSE = 4'd2,
                   ST_READY = 4'd3,
                   ST_SEEK  = 4'd4,
                   ST_WAIT  = 4'd5,
                   ST_SCAN  = 4'd6,
                   ST_SKIP  = 4'd7,
                   ST_DATA  = 4'd8,
                   ST_WB    = 4'd9,
                   ST_FSCAN = 4'd10,
                   ST_FCHK  = 4'd11,
                   ST_FHDR  = 4'd12;
  reg [3:0] st;

  wire        fsm_idle = !reset && ((st == ST_NONE) || (st == ST_READY)) && !req;
  wire [ 1:0] mnt_want = mnt_req & {2{fsm_idle}};
  wire        walk_u   = (st == ST_PARSE && mnt_req[mnt_u]) ? mnt_u
                                                           : ~mnt_want[0];
  wire        walk_en  = !reset && (((st == ST_PARSE) && mnt_req[mnt_u]) || (|mnt_want));
  wire        walking  = (st == ST_MNT) || (st == ST_PARSE);

  wire        in_request = (st == ST_SEEK) || (st == ST_WAIT) || (st == ST_SCAN) ||
                           (st == ST_SKIP) || (st == ST_DATA) || (st == ST_WB) ||
                           (st == ST_FSCAN) || (st == ST_FCHK) || (st == ST_FHDR);
  wire        abort_req  = !reset && in_request && mnt_ev[req_u];
  wire        req_accept = !reset && (st == ST_READY) && req && present[unit[0]] && !mnt_ev[unit[0]];
  wire        blk_fail   = blk_done && blk_err && !bstale &&
                           (blk_req_wr || (blk_req_lba == blk_lba)) && !req_accept;
  wire        fail_ctx   = blk_fail && (in_request || (st == ST_MNT));
  wire        abort_fdc  = !reset && abort && in_request && (st != ST_WB);
  wire        abort_now  = abort_req || fail_ctx || abort_fdc;

  always @(posedge clk) begin
    if (mnt_ev[0])
      begin mnt_size[0] <= {(|img_size[63:21]),  img_size[20:0]};
            mnt_ro[0] <= img_readonly;                            mnt_req[0] <= 1'b1; end
    if (mnt_ev[1])
      begin mnt_size[1] <= {(|img1_size[63:21]), img1_size[20:0]};
            mnt_ro[1] <= img_readonly;                            mnt_req[1] <= 1'b1; end
    if (walk_en)      mnt_req[walk_u] <= 1'b0;
    if (reset && walking) mnt_req[mnt_u] <= 1'b1;
  end

  reg [10:0] mcnt;

  // FDIHDR is eight LE32 fields (dummy, fddtype, headersize, fddsize, sectorsize, sectors, surfaces, cylinders);
  // NP2kai accepts sectorsize a power of two, sectors 1..255, surfaces 2, cylinders 1..127, file size
  // exactly headersize + size*sectors*surfaces*cylinders, fddtype&0xf0 in the listed classes: fdd_xdf.c:76-86, :212-251.
  reg         fdi_ok;
  reg  [ 1:0] fdi_ty;
  reg  [ 6:0] fdi_cnt;
  reg  [12:0] fdi_acc;
  wire [ 7:0] fdi_s    = raw_sects[mnt_u];
  wire [ 9:0] fdi_step = (raw_n[mnt_u] == RAW_N1) ? {2'd0, fdi_s} :
                         (raw_n[mnt_u] == RAW_N3) ? {fdi_s, 2'd0} : {1'b0, fdi_s, 1'b0};
  reg         fdi_byte_ok;
  always @(*) begin
    fdi_byte_ok = 1'b1;
    if (mcnt[10:5] == 6'd0)
      case (mcnt[4:0])
        5'd4:  fdi_byte_ok = (cur_byte[7:4] == 4'h1) || (cur_byte[7:4] == 4'h7) ||
                             (cur_byte[7:4] == 4'hF) || (cur_byte[7:4] == 4'h3) ||
                             (cur_byte[7:4] == 4'hB) || (cur_byte[7:4] == 4'h9);
        5'd10: fdi_byte_ok = (cur_byte[7:5] == 3'd0);
        5'd16: fdi_byte_ok = (cur_byte == 8'h00);
        5'd17: fdi_byte_ok = (cur_byte == 8'h01) || (cur_byte == 8'h02) || (cur_byte == 8'h04);
        5'd20: fdi_byte_ok = (cur_byte != 8'h00);
        5'd24: fdi_byte_ok = (cur_byte == 8'h02);
        5'd28: fdi_byte_ok = (cur_byte != 8'h00) && !cur_byte[7];
        5'd0, 5'd1, 5'd2, 5'd3, 5'd5, 5'd6, 5'd7,
        5'd8, 5'd9,
        5'd12, 5'd13, 5'd14, 5'd15:
               fdi_byte_ok = 1'b1;
        default: fdi_byte_ok = (cur_byte == 8'h00);
      endcase
  end
  wire        fdi_valid = fdi_ok && !fdi_acc[12] &&
                          !mnt_size[mnt_u][21] && (mnt_size[mnt_u][8:0] == 9'd0) &&
                          (fdi_acc[11:0] == mnt_size[mnt_u][20:9]);
  reg [20:0] tp_w;
  reg        tp_big;
  reg [21:0] tp0;

  reg        rq_hdr;
  reg        rq_wr;
  reg        rq_fmt;
  reg [7:0]  rq_c, rq_h, rq_r, rq_n, rq_idx;
  reg [7:0]  rq_tc;
  reg        rq_hd;
  reg        rq_mf;
  reg        rq_2hd, rq_rpm;
  wire       mode_ok = is_d88[req_u]
                       ? (cls_2dd[req_u] ? (!rq_2hd && !rq_rpm) : (rq_2hd && !(!cls_minor[req_u] && rq_rpm)))
                       : ((cls_2dd[req_u] == !rq_2hd) && (cls_rpm1[req_u] == rq_rpm));

  reg [4:0]  hi;
  reg [7:0]  hb [0:15];
  // _D88SEC u16 fields are little-endian: fdd/d88head.h:33-49.
  wire [15:0] hdr_sectors = {hb[5], hb[4]};
  wire [15:0] hdr_size    = {hb[15], hb[14]};
  wire        hdr_rpm_ok  = !cls_minor[req_u] || (hb[13] == {7'd0, rq_rpm});
  wire [15:0] scan_file_want = (hdr_size > rq_sec_bytes) ? rq_sec_bytes : hdr_size;
  // fdd_read_d88 returns min(128<<N, size) file bytes then zeroes: diskimage/fd/fdd_d88.c:400-447.
  wire [15:0] scan_file_ok   = ({5'd0, scan_file_want} > img_left) ? img_left[15:0]
                                                                  : scan_file_want;
  reg [7:0]  seen;
  reg [15:0] skip_left;
  reg [15:0] emit_left;
  reg [15:0] file_left;
  reg        aerr;
  reg        ahdrv;

  // 128 << N clamped at N >= 8: NP2kai fdd_read_d88 `if (fdc.N < 8) ... else 128<<8`.
  wire [15:0] rq_sec_bytes = (rq_n[7:3] != 5'd0) ? 16'd32768 : (16'd128 << rq_n[2:0]);

  // D88 FORMAT: per sector the ID's C, H, R, N come from the controller, the rest of the 16-byte _D88SEC is built
  // here (fdd_formating_d88: ZeroMemory, sectors = formatwrt, rpm_flg = fdc.rpm[us] on a 2HD image with a minor
  // type, size = 128 << N), then 128 << N bytes of D from the controller.
  reg  [7:0]  fw;
  reg  [4:0]  fhi;
  reg  [7:0]  fhdr_byte;
  always @(*) begin
    case (fhi)
      5'd4:    fhdr_byte = fw;
      5'd13:   fhdr_byte = {7'd0, rq_rpm && !cls_2dd[req_u] && cls_minor[req_u]};
      5'd14:   fhdr_byte = rq_sec_bytes[7:0];
      5'd15:   fhdr_byte = rq_sec_bytes[15:8];
      default: fhdr_byte = 8'h00;
    endcase
  end
  wire        f_gen     = (st == ST_FHDR) && bready && !reset && !abort_now;
  wire [7:0]  w_d       = (st == ST_FHDR) ? fhdr_byte : din;
  wire        w_byte    = rq_wr && ((adv && (st == ST_DATA)) || f_gen) && (file_left != 16'd0) &&
                          !reset && !abort_now;
  wire        w_wrap    = w_byte && (foff == 10'd511);
  wire        w_word_we = w_byte && (foff[0] || (file_left == 16'd1));
  wire [15:0] w_word    = foff[0] ? {w_d, (wlo_v ? wlo : cur_word[7:0])}
                                  : {cur_word[15:8], w_d};
  wire        w_dirty   = w_wrap ? 1'b0 : (bdirty || w_byte);
  wire        w_last    = rq_wr && adv && (st == ST_DATA) && (emit_left == 16'd1) &&
                          !reset && !abort_now;
  wire        w_sched   = w_wrap || (w_last && w_dirty);

  always @(posedge clk) begin
    if (blk_fill_we)    blk[blk_fill_addr] <= blk_fill_data;
    else if (w_word_we) blk[foff[8:1]]     <= w_word;
  end
  always @(posedge clk) blk_rd_data <= blk[blk_rd_addr];

  wire [31:0] rq_track = ({24'd0, rq_tc} << 1) | {31'd0, rq_hd};
  wire [ 8:0] a_track9   = {req_tc, 1'b0} | {8'd0, req_hd};
  wire [16:0] a_t9e      = {8'd0, a_track9};
  wire [ 7:0] a_sects    = raw_sects[unit[0]];
  wire [ 7:0] a_n        = raw_n[unit[0]];
  wire [16:0] raw_ts     = (a_sects[0] ? a_t9e        : 17'd0)
                         + (a_sects[1] ? (a_t9e << 1) : 17'd0)
                         + (a_sects[2] ? (a_t9e << 2) : 17'd0)
                         + (a_sects[3] ? (a_t9e << 3) : 17'd0)
                         + (a_sects[4] ? (a_t9e << 4) : 17'd0)
                         + (a_sects[5] ? (a_t9e << 5) : 17'd0)
                         + (a_sects[6] ? (a_t9e << 6) : 17'd0)
                         + (a_sects[7] ? (a_t9e << 7) : 17'd0);
  wire [24:0] raw_secno  = {8'd0, raw_ts} + {17'd0, req_r} - 25'd1;
  wire [24:0] raw_off_a  = (a_n == RAW_N1) ? (raw_secno <<  8) :
                           (a_n == RAW_N3) ? (raw_secno << 10) :
                                             (raw_secno <<  9);
  reg  [24:0] raw_off;

  wire [7:0] tp_track = {req_tc[6:0], 1'b0} | {7'd0, req_hd};
  wire       tp_unit  = ((st == ST_READY) && req) ? unit[0] : req_u;
  reg  [7:0] fs_i;
  wire [8:0] tp_raddr = {tp_unit, (((st == ST_READY) && req) ? tp_track :
                                   (st == ST_FSCAN) ? fs_i : rq_track[7:0])};
  reg  [21:0] track_q;
  always @(posedge clk) track_q <= trackp[tp_raddr];

  wire [24:0] seek_off = is_d88[req_u] ? {track_q[21], 3'd0, track_q[20:0]} : raw_off;
  // fdd_formating_d88 writes a sector only while formatpos + 16 + size < D88TRACKMAX (10600, fdd_d88.c:10, :709);
  // SC = 0 is refused: the uPD765A formats until the index (data sheet, FORMAT A TRACK) and Windows 95's full format
  // sends it (tb_pc9821_fdd_write W15c), but NP2kai writes a one-sector track (formatsec >= fdc.sc after the first
  // ID, :726-731), which leaves the disk unusable.
  wire [3:0]  f_nn   = (rq_n[7:3] != 5'd0) ? 4'd8 : {1'b0, rq_n[2:0]};
  reg  [7:0]  f_cap;
  always @(*) begin
    case (f_nn)
      4'd0: f_cap = 8'd73;  4'd1: f_cap = 8'd38;  4'd2: f_cap = 8'd20;  4'd3: f_cap = 8'd10;
      4'd4: f_cap = 8'd5;   4'd5: f_cap = 8'd2;   4'd6: f_cap = 8'd1;   default: f_cap = 8'd0;
    endcase
  end
  wire [7:0]  f_w    = (rq_idx < f_cap) ? rq_idx : f_cap;
  wire [7:0]  f_k    = rq_r - 8'd1;
  wire [15:0] f_fsz  = rq_sec_bytes + 16'd16;
  wire [24:0] f_need = ({17'd0, f_w} << 4) + ({17'd0, f_w} << (4'd7 + f_nn));
  wire [24:0] f_koff = ({17'd0, f_k} << 4) + ({17'd0, f_k} << (4'd7 + f_nn));
  reg  [20:0] fptr;
  reg  [20:0] flast;
  reg         fs_v;
  reg         fs_dup;
  wire [24:0] f_off  = {4'd0, fptr} + f_koff;

  assign ready = (st == ST_READY);
  assign rdy   = (st == ST_DATA) && (emit_left != 16'd0) &&
                 ((file_left == 16'd0) || bready);
  assign dout  = (file_left != 16'd0) ? cur_byte : 8'h00;
  assign hdrv  = ahdrv;
  assign err   = aerr;

  task automatic consume();
    begin
      if (img_left != 21'd0) img_left <= img_left - 21'd1;
      if (foff == 10'd511) begin
        foff    <= 10'd0;
        blk_lba <= blk_lba + 16'd1;
        bready  <= 1'b0;
        bwant   <= 1'b1;
      end else begin
        foff <= foff + 10'd1;
      end
    end
  endtask

  integer i;

  wire [21:0] walk_size = mnt_size[mnt_u];
  wire [21:0] walk_fdsz = fd_size[mnt_u];
  // Divergence: major 3 (0x30) is taken as 2HD. NP2kai rejects it (fdd_d88.c:116 `default:` -> dtrd_err1) and MAME maps
  // 0x30 to single-sided SSDD (d88_dsk.cpp:462-466); some PC-98 tools write 0x30 for a 1.44 MB image.
  wire        d88_major_ok = (fd_type[7:4] == 4'd0) || (fd_type[7:4] == 4'd1) ||
                             (fd_type[7:4] == 4'd2) || (fd_type[7:4] == 4'd3);
  wire d88_looks_valid = d88_major_ok &&
                         !walk_fdsz[21] && (walk_fdsz[20:0] >= 21'd688) &&
                         (walk_fdsz[20:0] <= D88_MAX_EXTENT[20:0]) &&
                         (walk_size[21] || (walk_fdsz[20:0] <= walk_size[20:0])) &&
                         (tp0 != 22'd0) && !tp0[21] && (tp0[20:0] < walk_fdsz[20:0]);
  wire d88_looks_valid_q;
  pc9821_static_stage #(.W(1), .DEPTH(1)) u_d88_valid (
      .clk(clk), .d(d88_looks_valid), .q(d88_looks_valid_q),
      .chk_en(!reset && (st == ST_PARSE) && !walk_en && !abort_now));

  always @(posedge clk) begin
    if (reset) begin
      st           <= (|present) ? ST_READY : ST_NONE;
      bready       <= 1'b0;
      bwant        <= 1'b0;
      rbusy        <= 1'b0;
      bstale       <= 1'b0;
      blk_req_rd   <= 1'b0;
      blk_req_wr   <= 1'b0;
      blk_req_lba  <= 16'd0;
      blk_slot     <= 1'b0;
      bdirty       <= 1'b0;
      wbwant       <= 1'b0;
      wb_lba       <= 16'd0;
      wlo          <= 8'h00;
      wlo_v        <= 1'b0;
      rq_wr        <= 1'b0;
      rq_fmt       <= 1'b0;
      foff         <= 10'd0;
      blk_lba      <= 16'd0;
      img_left     <= 21'd0;
      mcnt         <= 11'd0;
      tp_w         <= 21'd0;
      tp_big       <= 1'b0;
      tp0          <= 22'd0;
      fd_type      <= 8'h00;
      fd_protect   <= 8'h00;
      req_u        <= 1'b0;
      mnt_u        <= 1'b0;
      hi           <= 5'd0;
      seen         <= 8'd0;
      skip_left    <= 16'd0;
      emit_left    <= 16'd0;
      file_left    <= 16'd0;
      aerr         <= 1'b0;
      ahdrv        <= 1'b0;
      hdr_r        <= 8'h00;
      hdr_n        <= 8'h00;
      hdr_sects    <= 8'd0;
      rq_hdr       <= 1'b0;
      rq_c         <= 8'h00;
      rq_h         <= 8'h00;
      rq_tc        <= 8'h00;
      rq_hd        <= 1'b0;
      rq_mf        <= 1'b1;
      rq_2hd       <= 1'b1;
      rq_rpm       <= 1'b0;
      rq_r         <= 8'h00;
      rq_n         <= 8'h00;
      rq_idx       <= 8'h00;
      fw           <= 8'd0;
      fhi          <= 5'd0;
      fs_i         <= 8'd0;
      fs_v         <= 1'b0;
      fs_dup       <= 1'b0;
      fptr         <= 21'd0;
      flast        <= 21'd0;
      for (i = 0; i < 16;  i = i + 1) hb[i] <= 8'h00;
    end else begin
      if (wbwant && !rbusy && !blk_req_rd) begin
        blk_req_lba <= wb_lba;
        blk_req_wr  <= 1'b1;
        blk_slot    <= req_u;
        blk_req_rd  <= 1'b1;
        rbusy       <= 1'b1;
        wbwant      <= 1'b0;
      end else if (bwant && !rbusy && !blk_req_rd) begin
        blk_req_lba <= blk_lba;
        blk_req_wr  <= 1'b0;
        blk_slot    <= (st == ST_MNT) ? mnt_u : req_u;
        blk_req_rd  <= 1'b1;
        rbusy       <= 1'b1;
        bwant       <= 1'b0;
      end
      if (blk_done || (blk_req_rd && blk_busy)) blk_req_rd <= 1'b0;
      if (blk_done) begin
        rbusy  <= 1'b0;
        bstale <= 1'b0;
        if (!bstale && !blk_err && !walk_en && !abort_now && !req_accept && !blk_req_wr &&
            (blk_req_lba == blk_lba))
          bready <= 1'b1;
      end else if ((walk_en || abort_now || req_accept) && rbusy) begin
        bstale <= 1'b1;
      end

      if (walk_en) begin
        st                <= ST_MNT;
        mnt_u             <= walk_u;
        present[walk_u]   <= 1'b0;
        is_d88[walk_u]    <= 1'b0;
        writeprotect[walk_u] <= 1'b0;
        mcnt              <= 11'd0;
        blk_lba           <= 16'd0;
        foff              <= 10'd0;
        bready            <= 1'b0;
        bwant             <= 1'b1;
        aerr              <= 1'b0;
        ahdrv             <= 1'b0;
        bdirty            <= 1'b0;
        wbwant            <= 1'b0;
      end else if (abort_now) begin
        if (st != ST_MNT) aerr <= 1'b1;
        st     <= ST_READY;
        bwant  <= 1'b0;
        bready <= 1'b0;
        bdirty <= 1'b0;
        wbwant <= 1'b0;
      end else begin
        case (st)
          ST_NONE: ;

          ST_MNT: if (bready) begin
            consume();
            if (mcnt == 11'h01A) fd_protect <= cur_byte;
            if (mcnt == 11'h01B) fd_type <= cur_byte;
            if (mcnt == 11'h01C) begin fd_size[mnt_u][7:0]  <= cur_byte; fd_size[mnt_u][21] <= 1'b0; end
            if (mcnt == 11'h01D) fd_size[mnt_u][15:8] <= cur_byte;
            if (mcnt == 11'h01E) begin
              fd_size[mnt_u][20:16] <= cur_byte[4:0];
              if (|cur_byte[7:5]) fd_size[mnt_u][21] <= 1'b1;
            end
            if (mcnt == 11'h01F && (|cur_byte)) fd_size[mnt_u][21] <= 1'b1;
            if ((mcnt >= 11'h020) && (mcnt < 11'h2B0)) begin
              if (mcnt[1:0] == 2'd0) tp_w[7:0]   <= cur_byte;
              if (mcnt[1:0] == 2'd1) tp_w[15:8]  <= cur_byte;
              if (mcnt[1:0] == 2'd2) begin
                tp_w[20:16] <= cur_byte[4:0];
                tp_big      <= |cur_byte[7:5];
              end
              if (mcnt[1:0] == 2'd3) begin
                trackp[{mnt_u, mcnt[9:2] - 8'd8}] <= {tp_big | (|cur_byte), tp_w};
                if (mcnt[9:2] == 8'd8) tp0 <= {tp_big | (|cur_byte), tp_w};
              end
            end
            fdi_ok <= ((mcnt == 11'd0) || fdi_ok) && fdi_byte_ok;
            if (mcnt == 11'd4)
              fdi_ty <= {(cur_byte[7:4] == 4'h1) || (cur_byte[7:4] == 4'h7) || (cur_byte[7:4] == 4'hF),
                         (cur_byte[7:4] == 4'h3) || (cur_byte[7:4] == 4'hB)};
            if (mcnt == 11'd9) begin
              raw_hblk[mnt_u][6:0] <= cur_byte[7:1];
              fdi_acc[6:0]         <= cur_byte[7:1];
            end
            if (mcnt == 11'd10) begin
              raw_hblk[mnt_u][11:7] <= cur_byte[4:0];
              fdi_acc[12:7]         <= {1'b0, cur_byte[4:0]};
            end
            if (mcnt == 11'd17)
              raw_n[mnt_u] <= cur_byte[2] ? RAW_N3 : (cur_byte[1] ? RAW_N2 : RAW_N1);
            if (mcnt == 11'd20) raw_sects[mnt_u] <= cur_byte;
            if (mcnt == 11'd28) fdi_cnt <= cur_byte[6:0];
            if ((mcnt[10:5] != 6'd0) && (fdi_cnt != 7'd0)) begin
              fdi_cnt <= fdi_cnt - 7'd1;
              if (!fdi_acc[12]) fdi_acc <= fdi_acc + {3'd0, fdi_step};
            end
            if (mcnt == 11'h2AF) st <= ST_PARSE;
            mcnt <= mcnt + 11'd1;
          end

          ST_PARSE: begin
            if (d88_looks_valid_q) begin
              is_d88[mnt_u]  <= 1'b1;
              cls_2dd[mnt_u]   <= (fd_type[7:4] == 4'd0) || (fd_type[7:4] == 4'd1);
              cls_rpm1[mnt_u]  <= 1'b0;
              cls_minor[mnt_u] <= (fd_type[3:0] != 4'd0);
              present[mnt_u] <= 1'b1;
              writeprotect[mnt_u] <= fd_protect[4] | mnt_ro[mnt_u];
              raw_hblk[mnt_u] <= 12'd0;
              st             <= ST_READY;
            end else if (fdi_valid) begin
              is_d88[mnt_u]       <= 1'b0;
              writeprotect[mnt_u] <= mnt_ro[mnt_u];
              cls_2dd[mnt_u]      <= fdi_ty[1];
              cls_rpm1[mnt_u]     <= fdi_ty[0];
              cls_minor[mnt_u]    <= 1'b0;
              raw_tracks[mnt_u]   <= {walk_fdsz[6:0], 1'b0};
              present[mnt_u]      <= 1'b1;
              st                  <= ST_READY;
            end else begin
              is_d88[mnt_u]  <= 1'b0;
              raw_hblk[mnt_u] <= 12'd0;
              writeprotect[mnt_u] <= mnt_ro[mnt_u];
              cls_2dd[mnt_u]   <= 1'b0;
              cls_rpm1[mnt_u]  <= 1'b0;
              cls_minor[mnt_u] <= 1'b0;
              if (!walk_size[21]) begin
                case ({11'd0, walk_size[20:0]})
                  RAW_SZ_HD5: begin                       // fdd_xdf.c:26-27 {0,160,15,2,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S15;
                    raw_n[mnt_u] <= RAW_N2; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_XDF: begin                       // fdd_xdf.c:30-31 {0,154,8,3,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T154; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N3; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_HD4: begin                       // fdd_xdf.c:33-34 {0,160,18,2,2HD,1}
                    cls_rpm1[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S18;
                    raw_n[mnt_u] <= RAW_N2; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_DMF: begin                       // fdd_xdf.c:35    {0,160,21,2,2HD,1}
                    cls_rpm1[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S21;
                    raw_n[mnt_u] <= RAW_N2; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_H01: begin                       // fdd_xdf.c:38-39 {0,154,26,1,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T154; raw_sects[mnt_u] <= RAW_S26;
                    raw_n[mnt_u] <= RAW_N1; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_HD9: begin                       // fdd_xdf.c:40    {0,154,9,3,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T154; raw_sects[mnt_u] <= RAW_S9;
                    raw_n[mnt_u] <= RAW_N3; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_DD6: begin                       // fdd_xdf.c:41    {0,160,8,2,2DD,0}
                    cls_2dd[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N2; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_DD9: begin                       // fdd_xdf.c:42    {0,160,9,2,2DD,0}
                    cls_2dd[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S9;
                    raw_n[mnt_u] <= RAW_N2; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_T156: begin                      // fdd_xdf.c:70    {0,156,8,3,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T156; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N3; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_T158: begin                      // fdd_xdf.c:71    {0,158,8,3,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T158; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N3; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_T160: begin                      // fdd_xdf.c:72    {0,160,8,3,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N3; present[mnt_u] <= 1'b1;
                  end
                  default:     present[mnt_u] <= 1'b0;
                endcase
              end else present[mnt_u] <= 1'b0;
              st <= ST_READY;
            end
          end

          ST_READY: begin
            if (req && (!present[unit[0]] || mnt_ev[unit[0]])) begin
              aerr  <= 1'b1;
              ahdrv <= 1'b0;
            end else if (req) begin
              aerr  <= 1'b0;
              ahdrv <= 1'b0;
              req_u <= unit[0];
              rq_hdr <= req_hdr && !req_wr;
              rq_wr  <= req_wr;
              rq_fmt <= req_wr && req_hdr;
              rq_c   <= req_c;
              rq_h   <= req_h;
              rq_tc  <= req_tc;
              rq_hd  <= req_hd;
              rq_mf  <= req_mf;
              rq_2hd <= req_2hd;
              rq_rpm <= req_rpm;
              rq_r   <= req_r;
              rq_n   <= req_n;
              rq_idx <= req_idx;
              raw_off <= raw_off_a;
              st <= ST_SEEK;
            end
          end

          ST_SEEK: begin
            if (is_d88[req_u] && rq_fmt) begin
              // fdd_formatinit_d88 refuses treg >= 82 (fdd_d88.c:678-689); a missing track or one past fd_size would
              // need endoftrack's fileappend.
              if ((rq_track > 32'd163) || (track_q == 22'd0) || track_q[21] ||
                  (track_q[20:0] >= fd_size[req_u][20:0]) || (rq_r == 8'd0) || (f_k >= f_w)) begin
                aerr <= 1'b1;
                st   <= ST_READY;
              end else begin
                fptr  <= track_q[20:0];
                flast <= fd_size[req_u][20:0];
                fs_i  <= 8'd0;
                fs_v  <= 1'b0;
                fs_dup <= 1'b0;
                st    <= ST_FSCAN;
              end
            end
            else if (!is_d88[req_u] && rq_hdr) begin
              if ((rq_track < {24'd0, raw_tracks[req_u]}) && (rq_idx < raw_sects[req_u]) && rq_mf && mode_ok) begin
                hdr_r     <= rq_idx + 8'd1;
                hdr_n     <= raw_n[req_u];
                hdr_sects <= raw_sects[req_u];
                ahdrv     <= 1'b1;
              end else begin
                aerr <= 1'b1;
              end
              st <= ST_READY;
            end
            // NP2kai fdd_seeksector_common failure, diskimage/fddfile.c:294-310; fdd_read_xdf 0xC0 on N mismatch,
            // fdd_xdf.c:341-343; fdd_write_xdf `fdc.eot > sectors` -> 0xc0, fdd_xdf.c:399-404.
            else if (!mode_ok || (is_d88[req_u]
                  ? ((seek_off == 25'd0) || (seek_off >= {4'd0, fd_size[req_u][20:0]}) ||
                     (rq_track > 32'd163) || rq_fmt)
                  : ((rq_track >= {24'd0, raw_tracks[req_u]}) || (rq_r == 8'd0) ||
                     (!rq_mf && !rq_fmt) ||
                     (rq_r > raw_sects[req_u]) || (rq_n != raw_n[req_u]) ||
                     (rq_wr && !rq_fmt && (rq_idx > raw_sects[req_u])) ||
                     (seek_off >= {4'd0, mnt_size[req_u][20:0]})))) begin
              aerr <= 1'b1;
              st   <= ST_READY;
            end else begin
              blk_lba  <= seek_off[24:9] + {4'd0, raw_hblk[req_u]};
              foff     <= {1'b0, seek_off[8:0]};
              img_left <= (is_d88[req_u] ? fd_size[req_u][20:0] : mnt_size[req_u][20:0]) - seek_off[20:0];
              bready   <= 1'b0;
              bwant    <= 1'b1;
              bdirty   <= 1'b0;
              wlo_v    <= 1'b0;
              seen     <= 8'd0;
              hi       <= 5'd0;
              skip_left<= 16'd0;
              st       <= ST_WAIT;
            end
          end

          ST_WAIT: if (bready) begin
            if (is_d88[req_u]) begin
              st <= rq_fmt ? ST_DATA : ST_SCAN;
            end else begin
              emit_left <= rq_sec_bytes;
              file_left <= rq_sec_bytes;
              st        <= ST_DATA;
            end
          end

          ST_SCAN: begin
            if (hi[4]) begin
              if (((!rq_hdr && (hb[0] == rq_c) && (hb[1] == rq_h) &&
                    (hb[2] == rq_r) && (hb[3] == rq_n)) ||
                   (rq_hdr && (seen == rq_idx))) && hdr_rpm_ok) begin
                if (!rq_wr && (rq_mf == hb[6][6])) begin
                  aerr <= 1'b1;
                  st   <= ST_READY;
                end else if (rq_hdr) begin
                  hdr_r     <= hb[2];
                  hdr_n     <= hb[3];
                  hdr_sects <= hdr_sectors[7:0];
                  ahdrv     <= 1'b1;
                  st        <= ST_READY;
                end else begin
                  emit_left <= rq_sec_bytes;
                  file_left <= scan_file_ok;
                  st <= ST_DATA;
                end
              end else begin
                seen <= seen + 8'd1;
                if (({8'd0, seen} + 16'd1 >= hdr_sectors) || (seen >= 8'd39) ||
                    (img_left < 21'd16)) begin
                  aerr <= 1'b1;
                  st   <= ST_READY;
                end else begin
                  skip_left <= hdr_size;
                  hi        <= 5'd0;
                  st        <= ST_SKIP;
                end
              end
            end else if (bready && (img_left != 21'd0)) begin
              hb[hi[3:0]] <= cur_byte;
              hi  <= hi + 5'd1;
              consume();
            end else if (bready) begin
              aerr <= 1'b1;
              st   <= ST_READY;
            end
          end

          ST_SKIP: if (skip_left == 16'd0) begin
            st <= ST_SCAN;
          end else if (bready && (img_left != 21'd0)) begin
            skip_left <= skip_left - 16'd1;
            consume();
          end else if (bready) begin
            aerr <= 1'b1;
            st   <= ST_READY;
          end

          ST_DATA: if (adv) begin
            emit_left <= emit_left - 16'd1;
            if (file_left != 16'd0) begin
              file_left <= file_left - 16'd1;
              consume();
            end
            if (w_byte) begin
              wlo   <= w_d;
              wlo_v <= !foff[0];
            end
            if (w_sched) begin
              wbwant <= 1'b1;
              wb_lba <= blk_lba;
            end
            if (w_byte || w_last) bdirty <= w_last ? 1'b0 : w_dirty;
            if (fhi != 5'd16) fhi <= fhi + 5'd1;
            if (emit_left == 16'd1) st <= rq_wr ? ST_WB : ST_READY;
            else if (rq_fmt && is_d88[req_u] && (fhi == 5'd3)) st <= ST_FHDR;
          end

          ST_WB: if (!wbwant && !(rbusy && blk_req_wr)) st <= ST_READY;

          // nexttrackptr: the extent ends at the lowest track pointer above this one, or at the image's end.
          // A pointer another track shares is refused: NP2kai endoftrack writes at it (fdd_d88.c:668 `file_seek(hdl, fpointer, 0)`),
          // which would change that track too.
          ST_FSCAN: begin
            if (fs_v && !track_q[21] && (track_q[20:0] > fptr) && (track_q[20:0] < flast))
              flast <= track_q[20:0];
            if (fs_v && (track_q == {1'b0, fptr}) && (fptr != 21'd0) && ((fs_i - 8'd1) != rq_track[7:0]))
              fs_dup <= 1'b1;
            fs_v <= 1'b1;
            if (fs_i == 8'd164) st <= ST_FCHK;
            else                fs_i <= fs_i + 8'd1;
          end

          ST_FCHK: begin
            if (fs_dup || (({4'd0, flast} - {4'd0, fptr}) < f_need)) begin
              aerr <= 1'b1;
              st   <= ST_READY;
            end else begin
              blk_lba   <= f_off[24:9];
              foff      <= {1'b0, f_off[8:0]};
              img_left  <= fd_size[req_u][20:0] - f_off[20:0];
              emit_left <= f_fsz;
              file_left <= f_fsz;
              fw        <= f_w;
              fhi       <= 5'd0;
              bready    <= 1'b0;
              bwant     <= 1'b1;
              bdirty    <= 1'b0;
              wlo_v     <= 1'b0;
              ahdrv     <= 1'b1;
              st        <= ST_WAIT;
            end
          end

          ST_FHDR: if (f_gen) begin
            emit_left <= emit_left - 16'd1;
            file_left <= file_left - 16'd1;
            consume();
            wlo   <= w_d;
            wlo_v <= !foff[0];
            if (w_sched) begin
              wbwant <= 1'b1;
              wb_lba <= blk_lba;
            end
            bdirty <= w_dirty;
            fhi    <= fhi + 5'd1;
            if (fhi == 5'd15) st <= ST_DATA;
          end

          default: st <= ST_READY;
        endcase
      end
    end
    for (i = 0; i < 2; i = i + 1)
      if (mnt_ev[i]) begin
        present[i]      <= 1'b0;
        writeprotect[i] <= 1'b0;
      end
  end

  // synthesis translate_off
  always @(posedge clk)
    if (!reset && w_sched && wbwant)
      $error("pc9821_fdd_media: a write-back scheduled while one is still owed (a block would be lost)");
  always @(posedge clk)
    if (!reset && rdy && !present[req_u])
      $error("pc9821_fdd_media: rdy for drive %0d with no medium (a media change leaked a byte)",
             req_u);
  // synthesis translate_on

endmodule

`default_nettype wire
