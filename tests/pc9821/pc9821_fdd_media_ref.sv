// TEST REFERENCE: pc9821_fdd_media as of ad9ed84c (before the FD-a accept-time raw offset), renamed; tb_pc9821_fdd_media_equiv proves the shipped module against it.
// SYNC (marked below): `writeprotect` outside the reset domain (NP2kai fdd_d88.c:306); the sector-size N >= 8 clamp starts at bit 3 (NP2kai fdd_d88.c, 128 << 8); gate ST_DATA/w_byte/w_last on rdy/bready, assert on adv && !rdy, and clear blk_req_wr on accept (tracking in-flight write in rwrite).
// D88: fd_type major 0/1/2 = DISKTYPE_2D/2DD/2HD (NP2kai fddfile.h:42); track index (C << 1) | H (fdd_d88.c:381 `(fdc.ncn << 1) + fdc.hd`); a read returns min(128 << N, size) file bytes, zero-filled (fdd_read_d88, :400-447).
// RAW: geometry rows of NP2kai fdd_xdf.c supportxdf (:20-74); sector offset ((((C*2+H) * sects) + R-1) << (7 + N)) (fdd_read_xdf :352-355); N mismatch fails 0xC0 (:341-343).
// READ ID: fdd_readid_d88 (fdd_d88.c:494-552), fdd_readid_common (fddfile.c:319-345).

`default_nettype none

module pc9821_fdd_media_ref #(
    // SYNC: mirror ASSERT_ADV_RDY contract check parameter.
    parameter ASSERT_ADV_RDY = 1
) (
    input wire clk,
    input wire reset,

    input  wire        img_mounted,
    input  wire [63:0] img_size,
    input  wire        img1_mounted,
    input  wire [63:0] img1_size,
    // The mount's read-only flag is the first term of NP2kai's protect condition `(attr & 1) || (head.protect & 0x10) || ro` (fdd_d88.c:306).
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

    output reg  [1:0]  present,
    // D88 header byte 0x1A bit 4 (fdd_head_d88.h:15) ORed with the mount's read-only flag (fdd_d88.c:306).
    output reg  [1:0]  writeprotect,
    // Each toggle becomes NP2kai's ready-change interrupt (fdd/diskdrv.c:256-284).
    output reg  [1:0]  chg,

    input  wire        req,
    input  wire        req_hdr,
    input  wire        req_wr,
    // An abandoned write drops its owed write-back, as NP2kai fdcstatusreset drops a half-received buffer (io/fdc.c:851-855).
    input  wire        abort,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [1:0]  unit,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [7:0]  req_c,
    input  wire [7:0]  req_h,
    input  wire [7:0]  req_tc,
    input  wire        req_hd,
    input  wire        req_mf,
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
    // READ ID answers the track register and head, not the header's C/H (fdd_readid_d88, fdd_d88.c:522-526).
    output reg  [7:0]  hdr_r,
    output reg  [7:0]  hdr_n,
    output reg  [7:0]  hdr_sects
);

  initial present = 2'b00;
  initial writeprotect = 2'b00;   // SYNC
  initial chg = 2'b00;

  localparam [31:0] D88_MAX_EXTENT = 32'd2_000_000;
  generate
    if ((D88_MAX_EXTENT >> 9) > 32'd65535) begin : gen_blk_index_width_check
      initial
        $error("pc9821_fdd_media: the D88 extent bound %0d bytes needs a block index wider than the 16 bits blk_lba/blk_req_lba are declared at",
               D88_MAX_EXTENT);
    end
  endgenerate

  (* ramstyle = "M10K, no_rw_check" *) reg [15:0] blk [0:255];

  // trackp[164][4]: little-endian 32-bit file offsets (d88head.h:20-29; fddfile.h:64-72).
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

  // Rows transcribed from NP2kai fdd_xdf.c supportxdf (:20-74); size = tracks * sectors << (7 + n) + headersize (fdd_set_xdf :122-126); headersize-0 rows only.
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
  // fdd_xdf.c:41 and :47 (DDB) are both 655,360 bytes; fdd_set_xdf (:129-133) tells them apart by a .ddb extension that is absent here, so DD6 wins.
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
  reg         rwrite; // SYNC: track in-flight write direction while blk_req_wr clears on accept.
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
                   ST_WB    = 4'd9;
  reg [3:0] st;

  wire        fsm_idle = !reset && ((st == ST_NONE) || (st == ST_READY)) && !req;
  wire [ 1:0] mnt_want = mnt_req & {2{fsm_idle}};
  wire        walk_u   = (st == ST_PARSE && mnt_req[mnt_u]) ? mnt_u
                                                           : ~mnt_want[0];
  wire        walk_en  = !reset && (((st == ST_PARSE) && mnt_req[mnt_u]) || (|mnt_want));
  wire        walking  = (st == ST_MNT) || (st == ST_PARSE);

  wire        in_request = (st == ST_SEEK) || (st == ST_WAIT) || (st == ST_SCAN) ||
                           (st == ST_SKIP) || (st == ST_DATA) || (st == ST_WB);
  wire        abort_req  = !reset && in_request && mnt_ev[req_u];
  wire        req_accept = !reset && (st == ST_READY) && req && present[unit[0]] && !mnt_ev[unit[0]];
  wire        blk_fail   = blk_done && blk_err && !bstale &&
                           (rwrite || (blk_req_lba == blk_lba)) && !req_accept;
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
  // _D88SEC u16 fields are little-endian: sectors at bytes 4-5, size at 14-15 (d88head.h:33-49).
  wire [15:0] hdr_sectors = {hb[5], hb[4]};
  wire [15:0] hdr_size    = {hb[15], hb[14]};
  // Bytes past the header's size are zero-filled (fdd_read_d88, fdd_d88.c:400-447).
  wire [15:0] scan_file_want = (hdr_size > rq_sec_bytes) ? rq_sec_bytes : hdr_size;
  wire [15:0] scan_file_ok   = ({5'd0, scan_file_want} > img_left) ? img_left[15:0]
                                                                  : scan_file_want;
  reg [7:0]  seen;
  reg [15:0] skip_left;
  reg [15:0] emit_left;
  reg [15:0] file_left;
  reg        aerr;
  reg        ahdrv;

  // 128 << N clamped at N >= 8 (NP2kai fdd_d88.c); SYNC: the clamp starts at bit 3, as in the shipped module.
  wire [15:0] rq_sec_bytes = (rq_n[7:3] != 5'd0) ? 16'd32768 : (16'd128 << rq_n[2:0]);

  // SYNC: gate w_byte on bready and w_last on rdy in ST_DATA.
  wire        w_byte    = rq_wr && adv && bready && (st == ST_DATA) && (file_left != 16'd0) &&
                          !reset && !abort_now;
  wire        w_wrap    = w_byte && (foff == 10'd511);
  wire        w_word_we = w_byte && (foff[0] || (file_left == 16'd1));
  wire [15:0] w_word    = foff[0] ? {din, (wlo_v ? wlo : cur_word[7:0])}
                                  : {cur_word[15:8], din};
  wire        w_dirty   = w_wrap ? 1'b0 : (bdirty || w_byte);
  wire        w_last    = rq_wr && adv && rdy && (st == ST_DATA) && (emit_left == 16'd1) &&
                          !reset && !abort_now;
  wire        w_sched   = w_wrap || (w_last && w_dirty);

  always @(posedge clk) begin
    if (blk_fill_we)    blk[blk_fill_addr] <= blk_fill_data;
    else if (w_word_we) blk[foff[8:1]]     <= w_word;
  end
  always @(posedge clk) blk_rd_data <= blk[blk_rd_addr];

  wire [31:0] rq_track = ({24'd0, rq_tc} << 1) | {31'd0, rq_hd};
  wire [ 8:0] rq_track9  = rq_track[8:0];
  wire [16:0] rq_t9e     = {8'd0, rq_track9};
  wire [16:0] raw_ts     = (raw_sects[req_u][0] ? rq_t9e        : 17'd0)
                         + (raw_sects[req_u][1] ? (rq_t9e << 1) : 17'd0)
                         + (raw_sects[req_u][2] ? (rq_t9e << 2) : 17'd0)
                         + (raw_sects[req_u][3] ? (rq_t9e << 3) : 17'd0)
                         + (raw_sects[req_u][4] ? (rq_t9e << 4) : 17'd0)
                         + (raw_sects[req_u][5] ? (rq_t9e << 5) : 17'd0)
                         + (raw_sects[req_u][6] ? (rq_t9e << 6) : 17'd0)
                         + (raw_sects[req_u][7] ? (rq_t9e << 7) : 17'd0);
  wire [24:0] raw_secno  = {8'd0, raw_ts} + {17'd0, rq_r} - 25'd1;
  wire [24:0] raw_off    = (raw_n[req_u] == RAW_N1) ? (raw_secno <<  8) :
                           (raw_n[req_u] == RAW_N3) ? (raw_secno << 10) :
                                                      (raw_secno <<  9);

  wire [7:0] tp_track = {req_tc[6:0], 1'b0} | {7'd0, req_hd};
  wire       tp_unit  = ((st == ST_READY) && req) ? unit[0] : req_u;
  wire [8:0] tp_raddr = {tp_unit, (((st == ST_READY) && req) ? tp_track : rq_track[7:0])};
  reg  [21:0] track_q;
  always @(posedge clk) track_q <= trackp[tp_raddr];

  wire [24:0] seek_off = is_d88[req_u] ? {track_q[21], 3'd0, track_q[20:0]} : raw_off;
  assign ready = (st == ST_READY);
  assign rdy   = (st == ST_DATA) && (emit_left != 16'd0) &&
                 ((file_left == 16'd0) || bready);
  assign dout  = (file_left != 16'd0) ? cur_byte : 8'h00;
  assign hdrv  = ahdrv;
  assign err   = aerr;

  // SYNC: P0-01 do not schedule a wasted post-sector prefetch block read.
  task automatic consume(input want_next);
    begin
      if (img_left != 21'd0) img_left <= img_left - 21'd1;
      if (foff == 10'd511) begin
        foff    <= 10'd0;
        blk_lba <= blk_lba + 16'd1;
        bready  <= 1'b0;
        if (want_next) bwant <= 1'b1;
      end else begin
        foff <= foff + 10'd1;
      end
    end
  endtask

  integer i;

  // fd_type major 0/1/2 accepted, others not found (NP2kai fdd_d88.c:92-118; fddfile.h:42-44); MAME maps 0x20 to DSHD (d88_dsk.cpp:455-459); major 3 is a flagged tolerance.
  wire [21:0] walk_size = mnt_size[mnt_u];
  wire [21:0] walk_fdsz = fd_size[mnt_u];
  wire        d88_major_ok = (fd_type[7:4] == 4'd0) || (fd_type[7:4] == 4'd1) ||
                             (fd_type[7:4] == 4'd2) || (fd_type[7:4] == 4'd3);
  wire d88_looks_valid = d88_major_ok &&
                         !walk_fdsz[21] && (walk_fdsz[20:0] >= 21'd688) &&
                         (walk_fdsz[20:0] <= D88_MAX_EXTENT[20:0]) &&
                         (walk_size[21] || (walk_fdsz[20:0] <= walk_size[20:0])) &&
                         (tp0 != 22'd0) && !tp0[21] && (tp0[20:0] < walk_fdsz[20:0]);

  always @(posedge clk) begin
    if (reset) begin
      st           <= (|present) ? ST_READY : ST_NONE;
      // SYNC: writeprotect is not reset here, as in the shipped module (NP2kai fdd_d88.c:306).
      bready       <= 1'b0;
      bwant        <= 1'b0;
      rbusy        <= 1'b0;
      rwrite       <= 1'b0;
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
      for (i = 0; i < 16;  i = i + 1) hb[i] <= 8'h00;
    end else begin
      // SYNC: do not launch a pending writeback or read on an abort_now / walk_en cycle;
      // clear blk_req_wr alongside blk_req_rd on accept/done and track in-flight write in rwrite.
      if (!abort_now && !walk_en && wbwant && !rbusy && !blk_req_rd) begin
        blk_req_lba <= wb_lba;
        blk_req_wr  <= 1'b1;
        blk_slot    <= req_u;
        blk_req_rd  <= 1'b1;
        rbusy       <= 1'b1;
        rwrite      <= 1'b1;
        wbwant      <= 1'b0;
      end else if (!abort_now && !walk_en && !req_accept && bwant && !rbusy && !blk_req_rd &&
                   (st != ST_NONE) && (st != ST_READY) && (st != ST_PARSE) && (st != ST_WB)) begin
        blk_req_lba <= blk_lba;
        blk_req_wr  <= 1'b0;
        blk_slot    <= (st == ST_MNT) ? mnt_u : req_u;
        blk_req_rd  <= 1'b1;
        rbusy       <= 1'b1;
        rwrite      <= 1'b0;
        bwant       <= 1'b0;
      end
      if (blk_done || (blk_req_rd && blk_busy)) begin
        blk_req_rd <= 1'b0;
        blk_req_wr <= 1'b0;
      end
      if (blk_done) begin
        rbusy  <= 1'b0;
        bstale <= 1'b0;
        if (!bstale && !blk_err && !walk_en && !abort_now && !req_accept && !rwrite &&
            (blk_slot == ((st == ST_MNT) ? mnt_u : req_u)) && (blk_req_lba == blk_lba))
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
            consume(1'b1);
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
            if (mcnt == 11'h2AF) st <= ST_PARSE;
            mcnt <= mcnt + 11'd1;
          end

          ST_PARSE: begin
            if (d88_looks_valid) begin
              is_d88[mnt_u]  <= 1'b1;
              cls_2dd[mnt_u]   <= (fd_type[7:4] == 4'd0) || (fd_type[7:4] == 4'd1);
              cls_rpm1[mnt_u]  <= 1'b0;
              cls_minor[mnt_u] <= (fd_type[3:0] != 4'd0);
              present[mnt_u] <= 1'b1;
              // Protect: NP2kai fdd_d88.c:306.
              writeprotect[mnt_u] <= fd_protect[4] | mnt_ro[mnt_u];
              st             <= ST_READY;
            end else begin
              is_d88[mnt_u]  <= 1'b0;
              writeprotect[mnt_u] <= mnt_ro[mnt_u];
              cls_2dd[mnt_u]   <= 1'b0;
              cls_rpm1[mnt_u]  <= 1'b0;
              cls_minor[mnt_u] <= 1'b0;
              if (!walk_size[21]) begin
                case ({11'd0, walk_size[20:0]})
                  RAW_SZ_HD5: begin
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S15;
                    raw_n[mnt_u] <= RAW_N2; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_XDF: begin
                    raw_tracks[mnt_u] <= RAW_T154; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N3; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_HD4: begin
                    cls_rpm1[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S18;
                    raw_n[mnt_u] <= RAW_N2; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_DMF: begin
                    cls_rpm1[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S21;
                    raw_n[mnt_u] <= RAW_N2; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_H01: begin
                    raw_tracks[mnt_u] <= RAW_T154; raw_sects[mnt_u] <= RAW_S26;
                    raw_n[mnt_u] <= RAW_N1; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_HD9: begin
                    raw_tracks[mnt_u] <= RAW_T154; raw_sects[mnt_u] <= RAW_S9;
                    raw_n[mnt_u] <= RAW_N3; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_DD6: begin
                    cls_2dd[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N2; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_DD9: begin
                    cls_2dd[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S9;
                    raw_n[mnt_u] <= RAW_N2; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_T156: begin
                    raw_tracks[mnt_u] <= RAW_T156; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N3; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_T158: begin
                    raw_tracks[mnt_u] <= RAW_T158; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N3; present[mnt_u] <= 1'b1;
                  end
                  RAW_SZ_T160: begin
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
              st <= ST_SEEK;
            end
          end

          ST_SEEK: begin
            // Raw READ ID is answered from the geometry (fdd_readid_common, fddfile.c:319-345).
            if (!is_d88[req_u] && rq_hdr) begin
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
            // Raw bounds: fdd_seeksector_common (fddfile.c:294-310); N mismatch fdd_read_xdf 0xC0 (fdd_xdf.c:341-343); a raw write with EOT past the sector count fails 0xC0 (fdd_write_xdf :399-404); a D88 FORMAT is not modelled (fdd_formating_d88).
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
              blk_lba  <= seek_off[24:9];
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
              st <= ST_SCAN;
            end else begin
              emit_left <= rq_sec_bytes;
              file_left <= rq_sec_bytes;
              st        <= ST_DATA;
            end
          end

          ST_SCAN: begin
            if (hi[4]) begin
              // D88 match: searchsector_d88 (fdd_d88.c:240-244 `((D88SEC)p)->c == fdc.C`); READ ID takes the req_idx-th header (fdd_readid_d88 :513-518).
              if ((!rq_hdr && (hb[0] == rq_c) && (hb[1] == rq_h) &&
                   (hb[2] == rq_r) && (hb[3] == rq_n)) ||
                  (rq_hdr && (seen == rq_idx))) begin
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
                // Walk bounded by the track's count (fdd_d88.c:250-252), hard bound 40.
                if (({8'd0, seen} + 16'd1 >= hdr_sectors) || (seen >= 8'd39) ||
                    (img_left < 21'd16)) begin
                  aerr  <= 1'b1;
                  bwant <= 1'b0;
                  st    <= ST_READY;
                end else begin
                  skip_left <= hdr_size;
                  hi        <= 5'd0;
                  st        <= ST_SKIP;
                end
              end
            end else if (bready && (img_left != 21'd0)) begin
              hb[hi[3:0]] <= cur_byte;
              hi  <= hi + 5'd1;
              consume(1'b1);
            end else if (bready) begin
              aerr  <= 1'b1;
              bwant <= 1'b0;
              st    <= ST_READY;
            end
          end

          ST_SKIP: if (skip_left == 16'd0) begin
            st <= ST_SCAN;
          end else if (bready && (img_left != 21'd0)) begin
            skip_left <= skip_left - 16'd1;
            consume(img_left > 21'd1);
          end else if (bready) begin
            aerr  <= 1'b1;
            bwant <= 1'b0;
            st    <= ST_READY;
          end

          // SYNC: ignore adv while !rdy in ST_DATA.
          ST_DATA: if (adv && rdy) begin
            emit_left <= emit_left - 16'd1;
            if (file_left != 16'd0) begin
              file_left <= file_left - 16'd1;
              consume((emit_left != 16'd1) && (file_left != 16'd1) && (img_left > 21'd1));
            end
            if (w_byte) begin
              wlo   <= din;
              wlo_v <= !foff[0];
            end
            if (w_sched) begin
              wbwant <= 1'b1;
              wb_lba <= blk_lba;
            end
            if (w_byte || w_last) bdirty <= w_last ? 1'b0 : w_dirty;
            if (emit_left == 16'd1) begin
              bwant <= 1'b0;
              st    <= rq_wr ? ST_WB : ST_READY;
            end
          end

          ST_WB: if (!wbwant && !(rbusy && rwrite)) st <= ST_READY;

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
  // SYNC: mirror ST_DATA adv && !rdy contract check.
  always @(posedge clk)
    if (ASSERT_ADV_RDY && !reset && adv && (st == ST_DATA) && !abort_now && !rdy && (emit_left != 16'd0))
      $fatal(1, "pc9821_fdd_media_ref: adv asserted in ST_DATA while !rdy");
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
