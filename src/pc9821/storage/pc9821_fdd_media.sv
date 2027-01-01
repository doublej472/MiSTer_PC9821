// Finds, reads, writes and formats sectors in D88, raw and FDI floppy images for two drives.
// NP2kai files are under diskimage/fd/ unless a path is given. D88
// (fdd/d88head.h): a 0x2B0-byte header with protect at 0x1A, fd_type at 0x1B and 164 track pointers at 0x20, then per
// sector a 16-byte _D88SEC (C, H, R, N, sectors @4, mfm_flg @6, rpm_flg @13, size @14) and its data. Raw: geometry
// from the file size (fdd_xdf.c:20-74). FDI: fdd_xdf.c:164-273. A D88 track is formatted in place, and only if it
// exists, the new one fits and the mode is the disk's density: the file never grows.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain; active-high synchronous `reset` aborts in-flight requests/block fetches
//      and re-arms an interrupted header walk (`ST_MNT`/`ST_PARSE`), while **preserving** `present[1:0]`,
//      `writeprotect[1:0]`, `chg[1:0]`, and parsed drive geometry/track tables (`st <= (|present) ? ST_READY :
//      ST_NONE`).
//    - `ASSERT_ADV_RDY` (default `1`): enables sim-only `$fatal` if `adv` pulses in `ST_DATA` while `!rdy`
//      (hardware still gates `ST_DATA` on `rdy`). Set `0` only in benches testing the hardware ignore path.
// 2. Handshake:
//    - Mount inputs (`img_mounted`, `img_size[63:0]`, `img1_mounted`, `img1_size[63:0]`, `img_readonly`):
//      rising-edge detected (`mnt_ev[1:0]`) even during `reset`; each rising edge latches `img_size`/
//      `img1_size` and `img_readonly` for that slot, toggles `chg[u]`, clears `present[u]`/`writeprotect[u]`,
//      and schedules a header walk once idle. `img_readonly` is shared across both slots and ORed with D88's
//      header protect bit (`0x1A` bit 4).
//    - Block backend (`blk_req_rd`, `blk_req_wr`, `blk_req_lba[15:0]`, `blk_slot`, `blk_done`, `blk_err`,
//      `blk_busy`, `blk_fill_we`, `blk_fill_addr[7:0]`, `blk_fill_data[15:0]`, `blk_rd_addr[7:0]`,
//      `blk_rd_data[15:0]`): held write-qualifier handshake — reads hold `blk_req_rd = 1, blk_req_wr = 0`,
//      writes hold `blk_req_rd = 1, blk_req_wr = 1`, and both clear once `blk_busy` or `blk_done` is sampled.
//      `blk_fill_we` populates the 256-word sector buffer `blk[0:255]`. `blk_done && blk_err` for the active
//      slot/LBA aborts an in-flight request (setting `err = 1` and returning to `ST_READY`) or header walk.
//    - Controller seam (`req`, `req_hdr`, `req_wr`, `abort`, `unit[1:0]`, `req_c/h/tc/r/n/idx[7:0]`, `req_hd`,
//      `req_mf`, `req_2hd`, `req_rpm`, `req_ord`, `req_del`, `adv`, `din[7:0]`, `ready`, `rdy`, `hdrv`, `err`,
//      `dout[7:0]`, `hdr_c/h/r/n/sects[7:0]`, `sec_del`, `sec_crc`, `sec_ierr[1:0]`, `sec_wc[1:0]`): `req` is
//      accepted only when `ready == 1 && present[unit[0]] && !mnt_ev[unit[0]]` (`req_accept` in `ST_READY`).
//      Asserting `req` in `ST_READY` for an absent medium (`!present[unit[0]]`) or on a same-cycle mount edge
//      (`mnt_ev[unit[0]]`) is rejected immediately: `ready` stays `1`, `err` (`aerr`) latches `1`, and `hdrv`
//      (`ahdrv`) latches `0` on the next `clk` edge. `rdy == 1` in `ST_DATA` qualifies a byte transfer on a
//      1-cycle `adv` pulse (reads sample `dout`, writes supply `din`; `adv` with `emit_left == 0` or `!rdy`
//      under `ASSERT_ADV_RDY` is sim-only `$fatal`). `abort` aborts `in_request` states **except** `ST_WB`
//      (in-flight dirty block write-back runs to completion).
// 3. Latency & Mode Asymmetry:
//    - Rejected `req` (absent medium or same-cycle `mnt_ev` in `ST_READY`): 1-`clk` response (`err <= 1`,
//      `hdrv <= 0`, `ready` remains `1`).
//    - `blk_rd_addr` -> `blk_rd_data` has 1-cycle registered M10K read latency.
//    - `dout` is 0-cycle combinational from `blk[foff[8:1]]` (`8'h00` once `file_left == 0` on short D88
//      sectors padded to `128 << N`). `hdr_c`/`hdr_h`/`hdr_r`/`hdr_n`/`hdr_sects` are valid when `hdrv == 1`
//      (READ ID) or during a READ DIAGNOSTIC (`req_ord`) transfer.
//    - Formats: D88 (in-place format bounded by `D88TRACKMAX` and next track pointer, never growing file),
//      FDI (32-byte header), and 11 raw size geometries.
//    - D88 FORMAT (`req_wr && req_hdr`) takes 4 ID bytes (`C, H, R, N`) via `adv`/`din`, synthesizes the other
//      12 `_D88SEC` bytes in `ST_FHDR` (writing FM `mfm_flg=0x40` when `req_mf == 0`;
//      `docs/probes/XE10FD-XE10-FDW.TXT`), then writes `128 << N` fill bytes (`hdrv = 1`); raw FORMAT takes only
//      data bytes (`hdrv = 0`).
//    - Xe10 sector-header & error-flag rules:
//      - `READ ID` returns the physical sector header's own `C`/`H` (`docs/probes/XAUTO2-XE10-FDW.TXT`).
//      - A search passing no header of the requested density (unformatted track) reports `MA` (`sec_ierr = 2'd2`;
//        `docs/probes/XE10FD-XE10-FDW.TXT`).
//      - Passing a same-density header whose `C != req_c` sets `BC` alone (`sec_wc[1] = 1`, `sec_wc = 2'b10`) when
//        `hdr_c == 8'hFF` on both reads and writes (`docs/probes/XE10FD-XE10-FDW.TXT`), and sets `WC`
//        (`sec_wc[0] = 1`) for any other cylinder mismatch (`docs/probes/XAUTO2-XE10-FDW.TXT`).
//      - A data write updates the matched sector's deleted-data flag (`del_flg = 0x10` for `req_del=1`, `0x00`
//        otherwise) and clears recorded deleted/CRC/missing-data status; reads report deleted marks on `sec_del`
//        (`docs/probes/XAUTO2-XE10-FDW.TXT`).
// 4. Packing & Valid Ranges:
//    - `unit[1:0]`: valid range `0..1` (`req && unit[1]` is sim-only `$fatal`).
//    - `img_size[63:0]` / `img1_size[63:0]`: byte length sampled only on `mnt_ev[u]` rising edge and stored
//      as 22-bit `{(|size[63:21]), size[20:0]}` (sizes `>= 2^21` set bit `[21]` as a large-file sentinel).
//    - `req_idx[7:0]` overload: sector ordinal `0..39` for READ ID (`req_hdr && !req_wr`) and READ DIAGNOSTIC
//      (`req_ord`); sector count `SC` for D88 FORMAT (`req_wr && req_hdr`); `EOT` for raw WRITE (`req_wr &&
//      !req_hdr`).
//    - `chg[1:0]`: per-drive toggle bit flipped on each rising edge of `img_mounted` / `img1_mounted`.
//    - `sec_ierr[1:0]`: `0` none, `1` ID CRC (`0xA0`), `2` missing ID mark (`0xE0` or unformatted track),
//      `3` missing data mark (`0xF0`). `sec_wc[1:0]`: `[0]` wrong cylinder, `[1]` bad cylinder `0xFF`.
//    - Elaboration guards enforce `D88_MAX_EXTENT` and `RAW_MAX_EXTENT` fit 16-bit `blk_req_lba` and
//      `RAW_MAX_EXTENT` bounds every raw geometry row.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_fdd_media #(
    // In simulation, pulsing adv in ST_DATA while !rdy is fatal by default; hardware still
    // gates ST_DATA on rdy. Set 0 only in benches exercising the hardware ignore path.
    parameter ASSERT_ADV_RDY = 1
) (
    input wire clk,
    input wire reset,

    input  wire        img_mounted,
    input  wire [63:0] img_size,
    input  wire        img1_mounted,
    input  wire [63:0] img1_size,
    // One register for both slots (sys/hps_io.sv:158 `output reg        img_readonly,`). It joins the image's own
    // protect flag (fdd_d88.c:306).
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
    // Writes assert blk_req_rd and blk_req_wr together; both clear once blk_busy or blk_done arrives.
    output reg         blk_req_wr,
    input  wire [ 7:0] blk_rd_addr,
    output reg  [15:0] blk_rd_data,

    // NP2kai io/fdc.c:175-193.
    output reg  [1:0]  present,
    output reg  [1:0]  writeprotect,
    // NP2kai fdd/diskdrv.c:256-284.
    output reg  [1:0]  chg,

    input  wire        req,
    input  wire        req_hdr,
    input  wire        req_wr,
    // NP2kai io/fdc.c:936-943.
    input  wire        abort,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [1:0]  unit,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [7:0]  req_c,
    input  wire [7:0]  req_h,
    input  wire [7:0]  req_tc,
    input  wire        req_hd,
    // Raw images are all MFM (diskimage/fddfile.c fdd_seeksector_common); a D88 header has its own flag. READ ID
    // fails on a header of the other mode, where NP2kai walks on to one that matches (fdd_d88.c:531-532).
    input  wire        req_mf,
    // The image's type must match the interface (NP2kai io/fdc.c fdc_obe, fdd_d88.c:92-118). The 2D track fold
    // (fdd_d88.c:93-99) is not modelled.
    input  wire        req_2hd,
    input  wire        req_rpm,
    input  wire [7:0]  req_r,
    input  wire [7:0]  req_n,
    input  wire [7:0]  req_idx,
    // READ DIAGNOSTIC takes the track's sectors in their order: req_idx is the ordinal, as for READ ID, and the
    // sector's own C, H, R, N come back on hdr_c, hdr_h, hdr_r, hdr_n.
    input  wire        req_ord,
    // WRITE DELETED DATA (fdc command 0x09).
    input  wire        req_del,
    output wire        ready,
    output wire        rdy,
    output wire        hdrv,
    output wire        err,
    output wire [7:0]  dout,
    input  wire        adv,
    input  wire [7:0]  din,
    // READ ID answers the header's own C and H (docs/probes/XAUTO2-XE10-FDW.TXT:134 `XRIDS ... 00/500104` on
    // cylinder 72 head 0; MAME upd765.cpp read_id_continue `result[3] = cur_live.idbuf[0];`), where NP2kai answers
    // the drive's track and head (fdd_d88.c:522-526).
    output reg  [7:0]  hdr_c,
    output reg  [7:0]  hdr_h,
    output reg  [7:0]  hdr_r,
    output reg  [7:0]  hdr_n,
    output reg  [7:0]  hdr_sects,
    // A D88 data read's del_flg and stat (fdd/d88head.h:27-28 `del_flg; // DELETED DATA`, `stat; // STATUS (FDC
    // ret)`). stat holds the BIOS's INT 1Bh answer to the dumper's read (NP2kai bios/bios1b.c:521 `ret_ah =
    // fddlasterror`). 0xB0 (data CRC), 0xA0 (ID CRC, sec_ierr 1) and a deleted mark (del_flg, or stat 0x10) read
    // the data. 0xE0 (no ID mark) and 0xF0 (no data mark) fail the request, and sec_ierr says which: 2, 3. 0xC0 (no
    // data) fails it as a missing sector.
    output wire        sec_del,
    output wire        sec_crc,
    output wire [1:0]  sec_ierr,
    // A failed search passed a header of the same density whose C differs ([0], ST2 WC) or is 0xFF ([1], ST2 BC):
    // docs/probes/XAUTO2-XE10-FDW.TXT:116 `XR_C72R4 ... st0=40 st1=04 st2=10`.
    output wire [1:0]  sec_wc
);

  initial present = 2'b00;
  initial writeprotect = 2'b00;
  initial chg = 2'b00;

  localparam [31:0] D88_MAX_EXTENT = 32'd2_000_000;
  generate
    if ((D88_MAX_EXTENT >> 9) > 32'd65535) begin : g_bad_d88_blk_index_width
      pc9821_fdd_media_requires_d88_extent_fit_16bit_lba u_err ();
    end
  endgenerate

  (* ramstyle = "M10K, no_rw_check" *) reg [15:0] blk [0:255];

  (* ramstyle = "M10K, no_rw_check" *) reg [21:0] trackp [0:511];
  /* verilator lint_off UNUSEDSIGNAL */
  reg         ft_major_ok, ft_2dd, ft_minor;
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
  /* verilator lint_off PROCASSINIT */
  reg  [ 1:0] mnt_req = 2'b00;
  /* verilator lint_on PROCASSINIT */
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

  localparam [63:0] RAW_MAX_EXTENT = {32'd0, RAW_SZ_DMF};
  generate
    if ((RAW_SZ_HD5  > RAW_MAX_EXTENT[31:0]) || (RAW_SZ_XDF  > RAW_MAX_EXTENT[31:0]) ||
        (RAW_SZ_HD4  > RAW_MAX_EXTENT[31:0]) || (RAW_SZ_DMF  > RAW_MAX_EXTENT[31:0]) ||
        (RAW_SZ_H01  > RAW_MAX_EXTENT[31:0]) || (RAW_SZ_HD9  > RAW_MAX_EXTENT[31:0]) ||
        (RAW_SZ_DD6  > RAW_MAX_EXTENT[31:0]) || (RAW_SZ_DD9  > RAW_MAX_EXTENT[31:0]) ||
        (RAW_SZ_T156 > RAW_MAX_EXTENT[31:0]) || (RAW_SZ_T158 > RAW_MAX_EXTENT[31:0]) ||
        (RAW_SZ_T160 > RAW_MAX_EXTENT[31:0])) begin : g_bad_raw_extent_bound
      pc9821_fdd_media_requires_raw_max_extent_ge_all_rows u_err ();
    end
    if ((RAW_MAX_EXTENT >> 9) > 64'd65535) begin : g_bad_raw_blk_index_width
      pc9821_fdd_media_requires_raw_extent_fit_16bit_lba u_err ();
    end
  endgenerate

  reg         bready;
  reg         bwant;
  reg         rbusy;
  reg         rwrite;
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
  wire        exp_slot   = (st == ST_MNT) ? mnt_u : req_u;
  wire        abort_req  = !reset && in_request && mnt_ev[req_u];
  wire        req_accept = !reset && (st == ST_READY) && req && present[unit[0]] && !mnt_ev[unit[0]];
  wire        blk_fail   = blk_done && blk_err && !bstale && (blk_slot == exp_slot) &&
                           (rwrite || (blk_req_lba == blk_lba)) && !req_accept;
  wire        fail_ctx   = blk_fail && (in_request || (st == ST_MNT));
  wire        abort_fdc  = !reset && abort && in_request && (st != ST_WB);
  wire        abort_now  = abort_req || fail_ctx || abort_fdc;

  // Single next-state update for mnt_req[1:0] (R2/R3): clear wins on walk_en because ST_MNT begins
  // walking walk_u from block 0 with the newly latched mnt_size/mnt_ro (walk_en is gated by !reset).
  wire [1:0] mnt_req_set = mnt_ev | ((reset && walking) ? (2'b01 << mnt_u) : 2'b00);
  wire [1:0] mnt_req_clr = walk_en ? (2'b01 << walk_u) : 2'b00;

  always @(posedge clk) begin
    if (mnt_ev[0]) begin
      mnt_size[0] <= {(|img_size[63:21]), img_size[20:0]};
      mnt_ro[0]   <= img_readonly;
    end
    if (mnt_ev[1]) begin
      mnt_size[1] <= {(|img1_size[63:21]), img1_size[20:0]};
      mnt_ro[1]   <= img_readonly;
    end
    mnt_req <= (mnt_req | mnt_req_set) & ~mnt_req_clr;
  end

  // The walk's byte index: it starts at block 0, byte 0.
  wire [10:0] mcnt = {blk_lba[1:0], foff[8:0]};

  // FDI header: eight LE32 fields (dummy, fddtype, headersize, fddsize, sectorsize, sectors, surfaces, cylinders),
  // accepted as NP2kai does (fdd_xdf.c:76-86, :212-251).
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
        5'd8:  fdi_byte_ok = (cur_byte == 8'h00);
        5'd9:  fdi_byte_ok = !cur_byte[0];
        5'd10: fdi_byte_ok = (cur_byte[7:5] == 3'd0);
        5'd16: fdi_byte_ok = (cur_byte == 8'h00);
        5'd17: fdi_byte_ok = (cur_byte == 8'h01) || (cur_byte == 8'h02) || (cur_byte == 8'h04);
        5'd20: fdi_byte_ok = (cur_byte != 8'h00);
        5'd24: fdi_byte_ok = (cur_byte == 8'h02);
        5'd28: fdi_byte_ok = (cur_byte != 8'h00) && !cur_byte[7];
        5'd0, 5'd1, 5'd2, 5'd3, 5'd5, 5'd6, 5'd7,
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
  reg        tp0_ok;

  reg        rq_hdr;
  reg        rq_ord;
  reg        rq_del;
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
  // A D88 FORMAT keeps the disk's density: 2DD on type 0x00/0x10, 2HD at 360 rpm on a type with minor 0, 2HD at
  // 300 rpm (1.44 MB) on one with a minor type (FORMAT TRACK keeps the D88's density).
  wire       fmt_mode_ok = cls_2dd[req_u] ? (!rq_2hd && !rq_rpm) : (rq_2hd && (rq_rpm == cls_minor[req_u]));

  reg [4:0]  hi;   // the header byte's index, read or written
  reg [15:0] emit_left;   // ST_SKIP: the bytes to the next header
  reg        hb6;         // mfm_flg bit 6 (fdd/d88head.h)
  reg        hb7_nz, hb8_10, hb8_b0, hb8_a0, hb8_bad;
  reg [1:0]  hb8_ie;
  // Header bytes used for one test alone are checked as they arrive.
  reg        hb_ch_ok;    // C and H are the request's
  reg        hb_many;     // the sector count's high byte is not 0
  reg        hb_rpm_ok;   // byte 13 is the request's rate
  // Little-endian (fdd/d88head.h:33-49).
  wire [15:0] hdr_size    = emit_left;
  wire        hdr_rpm_ok  = !cls_minor[req_u] || hb_rpm_ok;
  wire [15:0] scan_file_want = (hdr_size > rq_sec_bytes) ? rq_sec_bytes : hdr_size;
  // A read returns min(128 << N, size) bytes of the file, then zeroes (fdd_d88.c:400-447).
  wire [15:0] scan_file_ok   = ({5'd0, scan_file_want} > img_left) ? img_left[15:0]
                                                                  : scan_file_want;
  reg [15:0] file_left;
  reg        aerr;
  reg        ahdrv;
  reg        s_del;
  reg        s_crc;
  reg  [1:0] s_ierr;
  reg        s_wc, s_bc;
  // A header of the request's density was passed: a search that met none answers sec_ierr 2, ST1 MA
  // (docs/probes/XE10FD-XE10-FDW.TXT `NOIDRD78 ... st0=40 st1=01`, READ DATA on a cylinder with no format).
  reg        s_any;
  assign sec_wc   = {s_bc, s_wc};
  assign sec_del  = s_del;
  assign sec_crc  = s_crc;
  assign sec_ierr = s_ierr;

  // N >= 8 reads as 8 (fdd_read_d88).
  wire [15:0] rq_sec_bytes = (rq_n[7:3] != 5'd0) ? 16'd32768 : (16'd128 << rq_n[2:0]);

  // D88 FORMAT: C, H, R, N come from the controller; the rest of the header is built as fdd_formating_d88 does, then
  // 128 << N bytes of D.
  reg  [7:0]  fw;
  reg  [7:0]  fhdr_byte;
  always @(*) begin
    case (hi)
      5'd4:    fhdr_byte = fw;
      // An FM FORMAT writes FM sectors (docs/probes/XE10FD-XE10-FDW.TXT `FMFMT74H1`, then `FMR_R5 ... st0=04 ...
      // cls=128/0/0/0`, read in FM); NP2kai's fdd_formating_d88 leaves mfm_flg 0.
      5'd6:    fhdr_byte = rq_mf ? 8'h00 : 8'h40;
      5'd13:   fhdr_byte = {7'd0, rq_rpm && !cls_2dd[req_u] && cls_minor[req_u]};
      5'd14:   fhdr_byte = rq_sec_bytes[7:0];
      5'd15:   fhdr_byte = rq_sec_bytes[15:8];
      default: fhdr_byte = 8'h00;
    endcase
  end
  wire        f_gen     = (st == ST_FHDR) && bready && !reset && !abort_now;
  wire [7:0]  w_d       = (st == ST_FHDR) ? fhdr_byte : din;
  wire        w_byte    = rq_wr && ((adv && bready && (st == ST_DATA)) || f_gen) && (file_left != 16'd0) &&
                          !reset && !abort_now;
  wire        w_wrap    = w_byte && (foff == 10'd511);
  wire        w_word_we = w_byte && (foff[0] || (file_left == 16'd1));
  wire [15:0] w_word    = foff[0] ? {w_d, (wlo_v ? wlo : cur_word[7:0])}
                                  : {cur_word[15:8], w_d};
  wire        w_dirty   = w_wrap ? 1'b0 : (bdirty || w_byte);
  wire        w_last    = rq_wr && adv && rdy && (st == ST_DATA) && (emit_left == 16'd1) &&
                          !reset && !abort_now;
  wire        w_sched   = w_wrap || (w_last && w_dirty);

  // A write rewrites the data mark and the data's CRC (MAME upd765.cpp WRITE_SECTOR_DATA `live_write_mfm(command[0] &
  // 0x08 ? 0xf8 : 0xfb);`): the first header whose C, H, R, N match takes del_flg 0x10 for WRITE DELETED DATA, 0x00
  // for WRITE DATA, and drops a recorded deleted (0x10), data CRC (0xB0) or missing data mark (0xF0) status.
  // docs/probes/XAUTO2-XE10-FDW.TXT:106 `XWDEL_R6`, then :120 `XR_R6 ... st2=40`. The rate byte
  // (13) comes later, so on a type 0x21 image a twin header of the other rate can take the mark instead.
  wire        m_hit  = (st == ST_SCAN) && !hi[4] && bready && (img_left != 21'd0) && rq_wr && !rq_fmt &&
                       hb_ch_ok && (hdr_r == rq_r) && (hdr_n == rq_n) && (rq_mf != hb6) &&
                       ((hi[3:0] == 4'd7) || (hi[3:0] == 4'd8)) && !reset && !abort_now && !walk_en;
  wire [7:0]  m_d    = (hi[3:0] == 4'd7) ? {3'd0, rq_del, 4'd0} :
                       ((cur_byte == 8'h10) || (cur_byte == 8'hB0) || (cur_byte == 8'hF0)) ? 8'h00 : cur_byte;
  wire        m_we   = m_hit && (m_d != cur_byte);
  wire [15:0] m_word = foff[0] ? {m_d, cur_word[7:0]} : {cur_word[15:8], m_d};

  always @(posedge clk) begin
    if (blk_fill_we)    blk[blk_fill_addr] <= blk_fill_data;
    else if (w_word_we) blk[foff[8:1]]     <= w_word;
    else if (m_we)      blk[foff[8:1]]     <= m_word;
  end
  always @(posedge clk) blk_rd_data <= blk[blk_rd_addr];

  wire [31:0] rq_track = ({24'd0, rq_tc} << 1) | {31'd0, rq_hd};
  wire [ 8:0] a_track9   = {req_tc, 1'b0} | {8'd0, req_hd};
  wire [16:0] a_t9e      = {8'd0, a_track9};
  wire [ 7:0] a_sects    = raw_sects[unit[0]];
  wire [ 7:0] a_n        = raw_n[unit[0]];
  wire [16:0] raw_ts     = a_t9e * {9'd0, a_sects};
  wire [ 7:0] a_r        = req_ord ? (req_idx + 8'd1) : req_r;
  wire [24:0] raw_secno  = {8'd0, raw_ts} + {17'd0, a_r} - 25'd1;
  wire [24:0] raw_off_a  = (a_n == RAW_N1) ? (raw_secno <<  8) :
                           (a_n == RAW_N3) ? (raw_secno << 10) :
                                             (raw_secno <<  9);
  reg  [24:0] raw_off;

  wire [7:0] tp_track = {req_tc[6:0], 1'b0} | {7'd0, req_hd};
  wire       tp_unit  = ((st == ST_READY) && req) ? unit[0] : req_u;
  reg  [7:0] fs_i;
  wire [5:0] seen = fs_i[5:0];
  wire [8:0] tp_raddr = {tp_unit, (((st == ST_READY) && req) ? tp_track :
                                   (st == ST_FSCAN) ? fs_i : rq_track[7:0])};
  reg  [21:0] track_q;
  always @(posedge clk) track_q <= trackp[tp_raddr];

  wire [24:0] seek_off = is_d88[req_u] ? {track_q[21], 3'd0, track_q[20:0]} : raw_off;
  // One subtracter for the seek's range check and for the bytes left; a borrow is an offset past the image.
  wire        seek_d88  = is_d88[req_u];
  wire [20:0] req_size  = seek_d88 ? fd_size[req_u][20:0] : mnt_size[req_u][20:0];
  /* verilator lint_off UNUSEDSIGNAL */  // without a borrow the rest is at most req_size
  wire [25:0] seek_left = {5'd0, req_size} - {1'b0, seek_off};
  /* verilator lint_on UNUSEDSIGNAL */
  wire        seek_out  = seek_left[25] || (seek_left[20:0] == 21'd0);
  // The track holds no ID of the request's mode: no D88 track, a raw track past the image, or FM on a raw image.
  wire        seek_noid = !mode_ok || seek_out ||
                          (is_d88[req_u] ? ((seek_off == 25'd0) || (rq_track > 32'd163))
                                         : ((rq_track >= {24'd0, raw_tracks[req_u]}) || !rq_mf));
  // A sector is written only while the track stays under D88TRACKMAX, 10600 bytes (fdd_d88.c:10, :709). SC = 0 is
  // refused, though Windows 95's full format sends it: NP2kai's one-sector track makes the disk unusable
  // (tb_pc9821_fdd_write W15c).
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
  /* verilator lint_off UNUSEDSIGNAL */  // the products used fit 14 bits
  wire [23:0] f_need_d = {16'd0, f_w} * {8'd0, f_fsz};
  wire [23:0] f_koff_d = {16'd0, f_k} * {8'd0, f_fsz};
  /* verilator lint_on UNUSEDSIGNAL */
  // In ST_FCHK both lie under D88TRACKMAX.
  wire [13:0] f_need_q, f_koff_q;
  pc9821_static_stage #(.W(14), .DEPTH(1)) u_f_need (
      .clk(clk), .d(f_need_d[13:0]), .q(f_need_q), .chk_en(!reset && (st == ST_FCHK)));
  pc9821_static_stage #(.W(14), .DEPTH(1)) u_f_koff (
      .clk(clk), .d(f_koff_d[13:0]), .q(f_koff_q), .chk_en(!reset && (st == ST_FCHK)));
  wire [24:0] f_need = {11'd0, f_need_q};
  wire [24:0] f_koff = {11'd0, f_koff_q};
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

  wire [21:0] walk_size = mnt_size[mnt_u];
  wire [21:0] walk_fdsz = fd_size[mnt_u];
  // Major type 3 is taken as 2HD: some PC-98 tools write 0x30 for a 1.44 MB image. NP2kai rejects it (fdd_d88.c:116)
  // and MAME reads it as single-sided (d88_dsk.cpp:462-466).
  wire        d88_major_ok = ft_major_ok;
  wire d88_looks_valid = d88_major_ok &&
                         !walk_fdsz[21] && (walk_fdsz[20:0] >= 21'd688) &&
                         (walk_fdsz[20:0] <= D88_MAX_EXTENT[20:0]) &&
                         (walk_size[21] || (walk_fdsz[20:0] <= walk_size[20:0])) &&
                         tp0_ok;
  wire d88_looks_valid_q;
  pc9821_static_stage #(.W(1), .DEPTH(1)) u_d88_valid (
      .clk(clk), .d(d88_looks_valid), .q(d88_looks_valid_q),
      .chk_en(!reset && (st == ST_PARSE) && !walk_en && !abort_now));

  // Single next-state decode for present/writeprotect (R2: mnt_ev/walk_en clear > ST_PARSE set).
  reg parse_raw_ok;
  always @* begin
    parse_raw_ok = 1'b0;
    if (!walk_size[21]) begin
      case ({11'd0, walk_size[20:0]})
        RAW_SZ_HD5, RAW_SZ_XDF, RAW_SZ_HD4, RAW_SZ_DMF, RAW_SZ_H01, RAW_SZ_HD9,
        RAW_SZ_DD6, RAW_SZ_DD9, RAW_SZ_T156, RAW_SZ_T158, RAW_SZ_T160:
          parse_raw_ok = 1'b1;
        default: parse_raw_ok = 1'b0;
      endcase
    end
  end
  wire parse_now     = !reset && !walk_en && !abort_now && (st == ST_PARSE);
  wire parse_present = d88_looks_valid_q || fdi_valid || parse_raw_ok;
  wire parse_wp      = d88_looks_valid_q ? (fd_protect[4] | mnt_ro[mnt_u]) : mnt_ro[mnt_u];

  always @(posedge clk) begin
    if (reset) begin
      st           <= (|present) ? ST_READY : ST_NONE;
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
      tp_w         <= 21'd0;
      tp_big       <= 1'b0;
      tp0_ok       <= 1'b0;
      ft_major_ok  <= 1'b1;
      ft_2dd       <= 1'b1;
      ft_minor     <= 1'b0;
      fd_protect   <= 8'h00;
      req_u        <= 1'b0;
      mnt_u        <= 1'b0;
      hi           <= 5'd0;
      hb_ch_ok     <= 1'b0;
      hb_many      <= 1'b0;
      hb_rpm_ok    <= 1'b0;
      emit_left    <= 16'd0;
      file_left    <= 16'd0;
      aerr         <= 1'b0;
      ahdrv        <= 1'b0;
      s_del        <= 1'b0;
      s_crc        <= 1'b0;
      s_ierr       <= 2'd0;
      hdr_c        <= 8'h00;
      hdr_h        <= 8'h00;
      hdr_r        <= 8'h00;
      hdr_n        <= 8'h00;
      s_wc         <= 1'b0;
      s_bc         <= 1'b0;
      s_any        <= 1'b0;
      rq_ord       <= 1'b0;
      rq_del       <= 1'b0;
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
      fs_i         <= 8'd0;
      fs_v         <= 1'b0;
      fs_dup       <= 1'b0;
      fptr         <= 21'd0;
      flast        <= 21'd0;
      hb6          <= 1'b0;
      hb7_nz       <= 1'b0;
      hb8_10       <= 1'b0;
      hb8_b0       <= 1'b0;
      hb8_a0       <= 1'b0;
      hb8_bad      <= 1'b0;
      hb8_ie       <= 2'd0;
    end else begin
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
        blk_slot    <= exp_slot;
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
            (blk_slot == exp_slot) && (blk_req_lba == blk_lba))
          bready <= 1'b1;
      end else if ((walk_en || abort_now || req_accept) && rbusy) begin
        bstale <= 1'b1;
      end

      if (walk_en) begin
        st                <= ST_MNT;
        mnt_u             <= walk_u;
        is_d88[walk_u]    <= 1'b0;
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
            if (mcnt == 11'h01B) begin
              ft_major_ok <= (cur_byte[7:6] == 2'd0);
              ft_2dd      <= (cur_byte[7:5] == 3'd0);
              ft_minor    <= (cur_byte[3:0] != 4'd0);
            end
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
                if (mcnt[9:2] == 8'd8)
                  tp0_ok <= !tp_big && !(|cur_byte) && (tp_w != 21'd0) && (tp_w < walk_fdsz[20:0]);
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
          end

          ST_PARSE: begin
            if (d88_looks_valid_q) begin
              is_d88[mnt_u]    <= 1'b1;
              cls_2dd[mnt_u]   <= ft_2dd;
              cls_rpm1[mnt_u]  <= 1'b0;
              cls_minor[mnt_u] <= ft_minor;
              raw_hblk[mnt_u]  <= 12'd0;
              st               <= ST_READY;
            end else if (fdi_valid) begin
              is_d88[mnt_u]     <= 1'b0;
              cls_2dd[mnt_u]    <= fdi_ty[1];
              cls_rpm1[mnt_u]   <= fdi_ty[0];
              cls_minor[mnt_u]  <= 1'b0;
              raw_tracks[mnt_u] <= {walk_fdsz[6:0], 1'b0};
              st                <= ST_READY;
            end else begin
              is_d88[mnt_u]    <= 1'b0;
              raw_hblk[mnt_u]  <= 12'd0;
              cls_2dd[mnt_u]   <= 1'b0;
              cls_rpm1[mnt_u]  <= 1'b0;
              cls_minor[mnt_u] <= 1'b0;
              if (!walk_size[21]) begin
                case ({11'd0, walk_size[20:0]})
                  RAW_SZ_HD5: begin                       // fdd_xdf.c:26-27 {0,160,15,2,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S15;
                    raw_n[mnt_u] <= RAW_N2;
                  end
                  RAW_SZ_XDF: begin                       // fdd_xdf.c:30-31 {0,154,8,3,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T154; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N3;
                  end
                  RAW_SZ_HD4: begin                       // fdd_xdf.c:33-34 {0,160,18,2,2HD,1}
                    cls_rpm1[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S18;
                    raw_n[mnt_u] <= RAW_N2;
                  end
                  RAW_SZ_DMF: begin                       // fdd_xdf.c:35    {0,160,21,2,2HD,1}
                    cls_rpm1[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S21;
                    raw_n[mnt_u] <= RAW_N2;
                  end
                  RAW_SZ_H01: begin                       // fdd_xdf.c:38-39 {0,154,26,1,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T154; raw_sects[mnt_u] <= RAW_S26;
                    raw_n[mnt_u] <= RAW_N1;
                  end
                  RAW_SZ_HD9: begin                       // fdd_xdf.c:40    {0,154,9,3,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T154; raw_sects[mnt_u] <= RAW_S9;
                    raw_n[mnt_u] <= RAW_N3;
                  end
                  RAW_SZ_DD6: begin                       // fdd_xdf.c:41    {0,160,8,2,2DD,0}
                    cls_2dd[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N2;
                  end
                  RAW_SZ_DD9: begin                       // fdd_xdf.c:42    {0,160,9,2,2DD,0}
                    cls_2dd[mnt_u] <= 1'b1;
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S9;
                    raw_n[mnt_u] <= RAW_N2;
                  end
                  RAW_SZ_T156: begin                      // fdd_xdf.c:70    {0,156,8,3,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T156; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N3;
                  end
                  RAW_SZ_T158: begin                      // fdd_xdf.c:71    {0,158,8,3,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T158; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N3;
                  end
                  RAW_SZ_T160: begin                      // fdd_xdf.c:72    {0,160,8,3,2HD,0}
                    raw_tracks[mnt_u] <= RAW_T160; raw_sects[mnt_u] <= RAW_S8;
                    raw_n[mnt_u] <= RAW_N3;
                  end
                  default: ;
                endcase
              end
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
              s_del <= 1'b0;
              s_crc <= 1'b0;
              s_ierr <= 2'd0;
              s_wc  <= 1'b0;
              s_bc  <= 1'b0;
              s_any <= 1'b0;
              req_u <= unit[0];
              rq_hdr <= req_hdr && !req_wr;
              rq_ord <= req_ord && !req_hdr && !req_wr;
              rq_del <= req_del;
              rq_wr  <= req_wr;
              rq_fmt <= req_wr && req_hdr;
              rq_c   <= req_c;
              rq_h   <= req_h;
              rq_tc  <= req_tc;
              rq_hd  <= req_hd;
              rq_mf  <= req_mf;
              rq_2hd <= req_2hd;
              rq_rpm <= req_rpm;
              rq_r   <= a_r;
              rq_n   <= req_n;
              rq_idx <= req_idx;
              raw_off <= raw_off_a;
              st <= ST_SEEK;
            end
          end

          ST_SEEK: begin
            if (is_d88[req_u] && rq_fmt) begin
              // Track 82 and up is refused (fdd_d88.c:678-689), as is a track the file does not hold.
              if ((rq_track > 32'd163) || (seek_off == 25'd0) || seek_out ||
                  (rq_r == 8'd0) || (f_k >= f_w) || !fmt_mode_ok) begin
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
                hdr_c     <= rq_tc;
                hdr_h     <= {7'd0, rq_hd};
                hdr_r     <= rq_idx + 8'd1;
                hdr_n     <= raw_n[req_u];
                hdr_sects <= raw_sects[req_u];
                ahdrv     <= 1'b1;
              end else begin
                aerr <= 1'b1;
              end
              st <= ST_READY;
            end
            // A type or N mismatch, or a raw write with EOT past the track, fails (fddfile.c:294-310;
            // fdd_xdf.c:341-343, :399-404).
            else if (!mode_ok || (is_d88[req_u]
                  ? ((seek_off == 25'd0) ||
                     (rq_track > 32'd163) || rq_fmt)
                  : ((rq_track >= {24'd0, raw_tracks[req_u]}) || (rq_r == 8'd0) ||
                     (!rq_mf && !rq_fmt) ||
                     (rq_r > raw_sects[req_u]) || (rq_n != raw_n[req_u]) ||
                     (rq_wr && !rq_fmt && (rq_idx > raw_sects[req_u])))) || seek_out) begin
              aerr <= 1'b1;
              s_ierr <= {seek_noid, 1'b0};
              st   <= ST_READY;
            end else begin
              if (rq_ord) begin
                hdr_c <= rq_tc;
                hdr_h <= {7'd0, rq_hd};
                hdr_r <= rq_r;
                hdr_n <= raw_n[req_u];
                hdr_sects <= raw_sects[req_u];
              end
              blk_lba  <= seek_off[24:9] + {4'd0, raw_hblk[req_u]};
              foff     <= {1'b0, seek_off[8:0]};
              img_left <= seek_left[20:0];
              bready   <= 1'b0;
              bwant    <= 1'b1;
              bdirty   <= 1'b0;
              wlo_v    <= 1'b0;
              fs_i     <= 8'd0;
              hi       <= 5'd0;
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
              if (((!rq_hdr && !rq_ord && hb_ch_ok &&
                    (hdr_r == rq_r) && (hdr_n == rq_n) && (rq_mf != hb6)) ||
                   ((rq_hdr || rq_ord) && ({2'd0, seen} == rq_idx))) && hdr_rpm_ok) begin
                if (rq_mf == hb6) begin
                  aerr <= 1'b1;
                  if (!rq_hdr && !s_any) s_ierr <= 2'd2;
                  st   <= ST_READY;
                end else if (rq_hdr) begin
                  ahdrv     <= 1'b1;
                  st        <= ST_READY;
                end else if (!rq_wr && hb8_bad) begin
                  s_ierr <= hb8_ie;
                  aerr   <= 1'b1;
                  st     <= ST_READY;
                end else begin
                  s_del <= !rq_wr && (hb7_nz || hb8_10);
                  s_crc <= !rq_wr && hb8_b0;
                  s_ierr <= {1'b0, !rq_wr && hb8_a0};
                  emit_left <= rq_sec_bytes;
                  file_left <= scan_file_ok;
                  st <= ST_DATA;
                end
              end else begin
                // A header C of 0xFF unlike the command's sets BC alone, for a write too (docs/probes/
                // XE10FD-XE10-FDW.TXT `BCRD_R9 ... st2=02`, `BCWR_R9 ... st2=02`; MAME upd765.cpp
                // `if(cur_live.idbuf[0] != command[2])`).
                if (!rq_hdr && !rq_ord && (rq_mf != hb6) && (hdr_c != rq_c)) begin
                  if (hdr_c != 8'hFF) s_wc <= 1'b1;
                  else                s_bc <= 1'b1;
                end
                if (rq_mf != hb6) s_any <= 1'b1;
                fs_i <= fs_i + 8'd1;
                if ((!hb_many && ({2'd0, seen} + 8'd1 >= hdr_sects)) || (seen >= 6'd39) ||
                    (img_left < 21'd16)) begin
                  aerr  <= 1'b1;
                  if (!rq_hdr && !s_any && (rq_mf == hb6)) s_ierr <= 2'd2;
                  bwant <= 1'b0;
                  st    <= ST_READY;
                end else begin
                  hi        <= 5'd0;
                  st        <= ST_SKIP;
                end
              end
            end else if (bready && (img_left != 21'd0)) begin
              case (hi[3:0])
                4'd0:  hdr_c           <= cur_byte;
                4'd1:  hdr_h           <= cur_byte;
                4'd2:  hdr_r           <= cur_byte;
                4'd3:  hdr_n           <= cur_byte;
                4'd4:  hdr_sects       <= cur_byte;
                4'd6:  hb6             <= cur_byte[6];
                4'd7:  hb7_nz          <= (cur_byte != 8'h00);
                4'd8: begin
                  hb8_10  <= (cur_byte == 8'h10);
                  hb8_b0  <= (cur_byte == 8'hB0);
                  hb8_a0  <= (cur_byte == 8'hA0);
                  hb8_bad <= (cur_byte == 8'hC0) || (cur_byte == 8'hE0) || (cur_byte == 8'hF0);
                  hb8_ie  <= (cur_byte == 8'hE0) ? 2'd2 : (cur_byte == 8'hF0) ? 2'd3 : 2'd0;
                end
                4'd14: emit_left[7:0]  <= cur_byte;
                4'd15: emit_left[15:8] <= cur_byte;
                default: ;
              endcase
              if (hi[3:1] == 3'd0)  hb_ch_ok  <= (cur_byte == (hi[0] ? rq_h : rq_c)) && (hb_ch_ok || !hi[0]);
              if (hi[3:0] == 4'd5)  hb_many   <= (cur_byte != 8'd0);
              if (hi[3:0] == 4'd13) hb_rpm_ok <= (cur_byte == {7'd0, rq_rpm});
              hi  <= hi + 5'd1;
              if (m_we) bdirty <= 1'b1;
              if ((foff == 10'd511) && (bdirty || m_we)) begin
                wbwant <= 1'b1;
                wb_lba <= blk_lba;
                bdirty <= 1'b0;
              end
              consume(1'b1);
            end else if (bready) begin
              aerr  <= 1'b1;
              bwant <= 1'b0;
              st    <= ST_READY;
            end
          end

          ST_SKIP: if (emit_left == 16'd0) begin
            st <= ST_SCAN;
          end else if (bready && (img_left != 21'd0)) begin
            emit_left <= emit_left - 16'd1;
            if ((foff == 10'd511) && bdirty) begin
              wbwant <= 1'b1;
              wb_lba <= blk_lba;
              bdirty <= 1'b0;
            end
            consume(img_left > 21'd1);
          end else if (bready) begin
            aerr  <= 1'b1;
            bwant <= 1'b0;
            st    <= ST_READY;
          end

          ST_DATA: if (adv && rdy) begin
            emit_left <= emit_left - 16'd1;
            if (file_left != 16'd0) begin
              file_left <= file_left - 16'd1;
              consume((emit_left != 16'd1) && (file_left != 16'd1) && (img_left > 21'd1));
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
            if (hi != 5'd16) hi <= hi + 5'd1;
            if (emit_left == 16'd1) begin
              bwant <= 1'b0;
              st    <= rq_wr ? ST_WB : ST_READY;
            end else if (rq_fmt && is_d88[req_u] && (hi == 5'd3)) st <= ST_FHDR;
          end

          ST_WB: if (!wbwant && !(rbusy && rwrite)) st <= ST_READY;

          // The track's space ends at the next higher track pointer or the image's end (nexttrackptr,
          // fdd_d88.c:15-27). A pointer two tracks share is refused, because formatting one would change the other.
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
              hi        <= 5'd0;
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
            consume(1'b1);
            wlo   <= w_d;
            wlo_v <= !foff[0];
            if (w_sched) begin
              wbwant <= 1'b1;
              wb_lba <= blk_lba;
            end
            bdirty <= w_dirty;
            hi    <= hi + 5'd1;
            if (hi == 5'd15) st <= ST_DATA;
          end

          default: st <= ST_READY;
        endcase
      end
    end
    for (i = 0; i < 2; i = i + 1) begin
      if (mnt_ev[i] || (walk_en && (walk_u == i[0]))) begin
        present[i]      <= 1'b0;
        writeprotect[i] <= 1'b0;
      end else if (parse_now && (mnt_u == i[0])) begin
        present[i]      <= parse_present;
        writeprotect[i] <= parse_wp;
      end
    end
  end

  // synthesis translate_off
  always @(posedge clk)
    if (!reset && req && unit[1])
      $fatal(1, "pc9821_fdd_media: unit %0d outside its declared range (0..1)", unit);
  always @(posedge clk)
    if (!reset && adv && (st == ST_DATA) && !abort_now && (emit_left == 16'd0))
      $fatal(1, "pc9821_fdd_media: adv with no byte left in the sector");
  always @(posedge clk)
    if (ASSERT_ADV_RDY && !reset && adv && (st == ST_DATA) && !abort_now && !rdy && (emit_left != 16'd0))
      $fatal(1, "pc9821_fdd_media: adv asserted in ST_DATA while !rdy");
  always @(posedge clk)
    if (!reset && w_sched && wbwant)
      $fatal(1, "pc9821_fdd_media %m: a write-back scheduled while one is still owed (a block would be lost)");
  always @(posedge clk)
    if (!reset && rdy && !present[req_u])
      $fatal(1, "pc9821_fdd_media %m: rdy for drive %0d with no medium (a media change leaked a byte)",
             req_u);
  // synthesis translate_on

endmodule

`default_nettype wire
