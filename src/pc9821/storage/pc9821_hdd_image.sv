// Detects HDI and fixed-VHD hard disk images and hides their header or footer from the drive. HDI header, LE32
// (https://www.pc98.org/project/doc/hdi.html; NP2kai fdd/sxsihdd.h): 0x00 zero, 0x04 type, 0x08 header size, 0x0C
// data size (NP2kai never reads it), 0x10 bytes per sector, 0x14 sectors, 0x18 heads, 0x1C cylinders. Fixed VHD
// (Microsoft Virtual Hard Disk Image Format Specification): a 512-byte big-endian footer with cookie "conectix", data
// offset all ones, disk type 2 and checksum = one's complement of the byte sum.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain; no module parameters.
//    - Mixed reset contract:
//      - Active-low synchronous `rst_n` (warm/system reset) clears queued/in-flight guest state (`ata_pend`,
//        `ata_inflight`, `ata_orphan`) and drops `probe_busy` (re-arming `probe_pending` if a probe was
//        interrupted), while **preserving** mounted unit metadata (`live`, `mounted_r`, `size_secs`, `size_hi_r`,
//        `tail_ok`, `hdr_off`, `readonly_r`, `capacity_r`). Mount strobes are accepted even while `!rst_n`.
//      - Active-high synchronous `ata_reset` (controller-only reset) leaves probes and mount state running,
//        drops any queued `ata_pend`, and marks an in-flight downstream guest request as `ata_orphan` so its
//        eventual `a_req_done`/`a_buf_we` is absorbed without pulsing `req_done` or `buf_we`.
// 2. Handshake:
//    - Mount inputs (`img_mounted`, `img_mounted1`, `img_readonly`, `img_size[63:0]`): 1-cycle mount/eject
//      pulses (`img_size < 512` = eject; `>= 512` schedules format probing). `img_readonly` and `img_size` are
//      shared across both mount strobes: if `img_mounted` and `img_mounted1` pulse in the same cycle, both
//      units latch the same `img_size` and `img_readonly`.
//    - Guest request port (`req_read`, `req_write`, `req_lba[31:0]`, `req_unit`, `quiet[1:0]`, `req_done`,
//      `req_error`, `busy`, `buf_we`, `buf_addr[7:0]`, `buf_data[15:0]`): `req_read`/`req_write` are mutually
//      exclusive 1-cycle pulses, never asserted while a request is queued (`ata_pend`), with `req_lba < capacity`
//      and `req_lba + hdr_off` fitting 32 bits (all sim-only `$fatal`). `quiet[1:0]` is active-high per unit
//      (`[0]` = unit 0, `[1]` = unit 1): when `quiet[u] == 1` (e.g. swap quiet window), new requests for unit `u`
//      are refused immediately (`req_done=1, req_error=1`), and no queued request may sit in `ata_pend` while
//      `quiet[u] == 1` (sim-only `$fatal`).
//    - Downstream block port (`a_req_read`, `a_req_write`, `a_req_lba[31:0]`, `a_req_window`, `a_req_unit`,
//      `a_req_done`, `a_req_error`, `a_buf_we`, `a_buf_addr[7:0]`, `a_buf_data[15:0]`): `a_req_read`/
//      `a_req_write` are 1-cycle pulses; `a_req_lba`, `a_req_window`, and `a_req_unit` hold from issue through
//      `a_req_done` (probes drive `a_req_window = 0`; guest transfers drive `a_req_window = 1`). Downstream MUST
//      deliver all 256 words in exact `a_buf_addr = 0..255` order via `a_buf_we` before an error-free probe
//      `a_req_done` (sim-only `$fatal`).
// 3. Latency & Mode Asymmetry:
//    - Format probes have strict priority over guest requests: unit 0 probes before unit 1, first reading LBA 0
//      (HDI header), then last sector (fixed-VHD footer) if HDI fails and `tail_ok == 1`. `mounted`/`mounted1`
//      assert only once the probe completes.
//    - `req_done`/`req_error` are registered 1-cycle pulses; `buf_we`/`buf_addr`/`buf_data` pass through
//      combinationally from `a_buf_*` gated by `!probe_busy && !(ata_orphan || (ata_reset && ata_inflight))`.
//    - Remounting a unit aborts a queued guest request immediately (`req_done=1, req_error=1`) and marks an
//      in-flight guest request `ata_stale = 1` so completion reports `req_error = 1`.
// 4. Packing & Valid Ranges:
//    - `req_unit` / `a_req_unit`: `0` = unit 0 (`mounted`/`readonly`/`capacity`), `1` = unit 1 (`mounted1`/
//      `readonly1`/`capacity1`).
//    - `quiet[1:0]`: active-high per-unit block mask (`quiet[0]` = unit 0, `quiet[1]` = unit 1).
//    - HDI `hdr_off[u]`: `1..2048` sectors (`512 B..1 MiB`), added to `req_lba`; fixed-VHD footer probing
//      requires a whole-sector image >= 2 sectors and `< 2^41` bytes (`tail_ok`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_hdd_image (
    input wire clk,
    input wire rst_n,
    // Controller-only active-high reset; leaves mount state and probes running.
    input wire ata_reset,
    input wire [1:0] quiet,

    input  wire        img_mounted,
    input  wire        img_mounted1,
    input  wire        img_readonly,
    input  wire [63:0] img_size,

    output wire        mounted,
    output wire        readonly,
    output wire [31:0] capacity,
    output wire        mounted1,
    output wire        readonly1,
    output wire [31:0] capacity1,
    input  wire        req_read,
    input  wire        req_write,
    input  wire [31:0] req_lba,
    input  wire        req_unit,
    output reg         req_done,
    output reg         req_error,
    output wire        busy,
    output wire        buf_we,
    output wire [ 7:0] buf_addr,
    output wire [15:0] buf_data,

    output wire        a_req_read,
    output wire        a_req_write,
    output wire [31:0] a_req_lba,
    output wire        a_req_window,
    output wire        a_req_unit,
    input  wire        a_req_done,
    input  wire        a_req_error,
    input  wire        a_buf_we,
    input  wire [ 7:0] a_buf_addr,
    input  wire [15:0] a_buf_data
);

  // live: an image is mounted or being probed. mounted_r: its probe has finished.
  reg  [1:0] live;
  reg  [1:0] mounted_r;
  reg [31:0] size_secs [0:1];
  reg  [1:0] size_hi_r;
  // Two or more whole sectors, below 2^41 bytes: a footer is looked for.
  reg  [1:0] tail_ok;
  reg [11:0] hdr_off [0:1];
  reg  [1:0] probe_pending;
  reg        probe_busy;
  reg        probe_unit;
  reg  [1:0] probe_kind;
  reg        ata_pend;
  reg        ata_pend_write;
  reg [31:0] ata_pend_lba;
  reg        ata_pend_unit;
  reg        ata_inflight;
  reg        ata_stale;
  reg        ata_orphan;
  reg        out_unit;
  reg        out_window;
  reg        out_read;
  reg        out_write;
  reg [31:0] out_lba;
  // The header and the footer are never held together. Field: header word / footer word.
  reg [15:0] f_a;   // cylinders / current size bytes 4-5
  reg  [7:0] f_b;   // sectors / current size byte 6
  reg  [7:0] f_c;   // header size bits 15:8 / current size byte 3
  reg  [4:0] f_d;   // header size bits 20:16 / current size byte 2 (bit 0)
  reg  [7:0] h_heads;
  reg        words_ok;
  reg        cur_nz;
  reg [16:0] vhd_sum;

  /* verilator lint_off PROCASSINIT */
  reg [1:0] readonly_r = 2'b11;
  /* verilator lint_on PROCASSINIT */
  reg [31:0] capacity_r [0:1];
  assign readonly  = readonly_r[0];
  assign readonly1 = readonly_r[1];
  assign mounted   = mounted_r[0];
  assign mounted1  = mounted_r[1];
  assign capacity  = capacity_r[0];
  assign capacity1 = capacity_r[1];
  initial begin
    live             = 2'b00;
    size_secs[0]     = 32'd0;
    size_secs[1]     = 32'd0;
    size_hi_r        = 2'b00;
    tail_ok          = 2'b00;
    hdr_off[0]       = 12'd0;
    hdr_off[1]       = 12'd0;
    probe_pending    = 2'b00;
    probe_busy       = 1'b0;
    probe_unit       = 1'b0;
    probe_kind       = 2'b00;
    ata_pend         = 1'b0;
    ata_pend_write   = 1'b0;
    ata_pend_lba     = 32'd0;
    ata_pend_unit    = 1'b0;
    ata_inflight     = 1'b0;
    ata_stale        = 1'b0;
    ata_orphan       = 1'b0;
    out_unit         = 1'b0;
    out_window       = 1'b1;
    out_read         = 1'b0;
    out_write        = 1'b0;
    out_lba          = 32'd0;
    mounted_r        = 2'b00;
    capacity_r[0]    = 32'd0;
    capacity_r[1]    = 32'd0;
    req_done         = 1'b0;
    req_error        = 1'b0;
    vhd_sum          = 17'd0;
    f_a = 16'd0; f_b = 8'd0; f_c = 8'd0; f_d = 5'd0; h_heads = 8'd0;
    words_ok = 1'b0; cur_nz = 1'b0;
  end

  wire        start_unit = !probe_pending[0];
  wire        cur_unit   = probe_busy ? probe_unit : start_unit;
  wire        cur_kind   = probe_kind[cur_unit];
  wire [31:0] raw_cap    = size_secs[cur_unit] | {32{size_hi_r[cur_unit]}};

  // The header size is a sector multiple from 512 to 0x100000 bytes.
  wire [11:0] hdr_secs    = {f_d, f_c[7:1]};
  wire        hdr_size_ok = (hdr_secs != 12'd0) && !(hdr_secs[11] && (hdr_secs[10:0] != 11'd0));
  wire [31:0] vhd_secs    = {f_d[0], f_c, f_a[7:0], f_a[15:8], f_b[7:1]};

  wire [15:0] geom_sh      = {8'd0, f_b} * {8'd0, h_heads};
  wire [31:0] geom_sectors = {16'd0, geom_sh} * {16'd0, f_a};
  // Header: the file's sectors behind it. Footer: no borrow when the payload is not larger than the file; one exactly
  // as large has no room for its footer, and gives the raw image's own capacity.
  wire [32:0] room_n = {1'b0, raw_cap} - {1'b0, cur_kind ? vhd_secs : {20'd0, hdr_secs}};
  wire [32:0] room_q;
  wire [31:0] geom_sectors_q;
  // A truncated image is cut to the file's size; NP2kai reports the whole geometry (fdd/sxsihdd.c:218).
  wire [31:0] hdr_cap    = (geom_sectors_q < room_q[31:0]) ? geom_sectors_q : room_q[31:0];

  // The probe's fixed words, each checked as it arrives.
  wire [7:0] d_lo  = a_buf_data[7:0];
  wire [7:0] d_hi  = a_buf_data[15:8];
  wire       lo_z  = (d_lo == 8'd0);
  wire       hi_z  = (d_hi == 8'd0);
  wire       both_z = lo_z && hi_z;
  wire       ones  = (a_buf_data[15:9] == 7'h7F) && (d_lo == 8'hFF);
  wire       is_0200 = lo_z && (d_hi == 8'd2);
  reg        word_ok;
  always @* begin
    word_ok = 1'b1;
    case ({probe_kind[probe_unit], a_buf_addr})
      {1'b0, 8'd0}, {1'b0, 8'd1}, {1'b0, 8'd9}, {1'b0, 8'd11},
      {1'b0, 8'd13}, {1'b0, 8'd15}: word_ok = both_z;
      {1'b0, 8'd4}:  word_ok = lo_z && !d_hi[0];
      {1'b0, 8'd5}:  word_ok = hi_z && (d_lo[7:5] == 3'd0);
      {1'b0, 8'd8}:  word_ok = is_0200;
      {1'b0, 8'd10}, {1'b0, 8'd12}: word_ok = hi_z && !lo_z;
      {1'b0, 8'd14}: word_ok = !both_z;
      {1'b1, 8'd0}:  word_ok = (a_buf_data == 16'h6F63);
      {1'b1, 8'd1}:  word_ok = (a_buf_data == 16'h656E);
      {1'b1, 8'd2}:  word_ok = (a_buf_data == 16'h7463);
      {1'b1, 8'd3}:  word_ok = (a_buf_data == 16'h7869);
      {1'b1, 8'd8}, {1'b1, 8'd9}, {1'b1, 8'd10}, {1'b1, 8'd11}: word_ok = ones && d_hi[0];
      {1'b1, 8'd24}, {1'b1, 8'd30}: word_ok = both_z;
      {1'b1, 8'd25}: word_ok = (d_lo[7:1] == 7'd0);
      {1'b1, 8'd27}: word_ok = hi_z && !d_lo[0];
      {1'b1, 8'd31}: word_ok = is_0200;
      // 508 bytes sum to less than 2^17, so the checksum's bits 31:17 are ones.
      {1'b1, 8'd32}: word_ok = ones;
      default: ;
    endcase
  end

  // The footer's bytes plus its checksum field come to all ones.
  wire        sum_w32 = (a_buf_addr == 8'd32);
  wire        sum_w33 = (a_buf_addr == 8'd33);
  wire [16:0] sum_lo  = {sum_w32 && d_hi[0], sum_w33 ? d_lo : 8'd0, (sum_w32 || sum_w33) ? 8'd0 : d_lo};
  wire [16:0] sum_hi  = {9'd0, sum_w32 ? 8'd0 : d_hi};

  wire hdr_valid = words_ok && hdr_size_ok;
  wire vhd_ok    = words_ok && cur_nz && !room_q[32] && (&vhd_sum);

  // Absorbs the answer to a request the ATA made before its own reset (including the reset cycle itself).
  wire   ata_done_now = a_req_done && !probe_busy && ata_inflight;
  assign buf_we   = a_buf_we && !probe_busy && !(ata_orphan || (ata_reset && ata_inflight));
  assign buf_addr = a_buf_addr;
  assign buf_data = a_buf_data;

  assign a_req_read   = out_read;
  assign a_req_write  = out_write;
  assign a_req_lba    = out_lba;
  assign a_req_window = out_window;
  assign a_req_unit   = out_unit;

  assign busy = (|probe_pending) || probe_busy || ata_pend || ata_inflight;
  wire [1:0] mnt = {img_mounted1, img_mounted};
  wire req_no_image = !live[req_unit] || mnt[req_unit];
  wire req_refused  = req_no_image || quiet[req_unit];

  wire probing    = live[probe_unit] && !mounted_r[probe_unit];
  wire verdict_go = a_req_done && probe_busy && !mnt[probe_unit] && probing && !probe_pending[probe_unit];
  wire fits_take  = verdict_go && probe_kind[probe_unit] && !a_req_error;
  wire hdi_take   = verdict_go && !probe_kind[probe_unit] && hdr_valid && !a_req_error;
  pc9821_static_stage #(.W(33), .DEPTH(1)) u_room (
      .clk(clk), .d(room_n), .q(room_q), .chk_en(hdi_take || fits_take));
  pc9821_static_stage #(.W(32), .DEPTH(1)) u_geom (
      .clk(clk), .d(geom_sectors), .q(geom_sectors_q), .chk_en(hdi_take));

  wire probe_go = (|probe_pending) && !probe_busy && !ata_inflight && !mnt[start_unit] &&
                  live[start_unit] && !mounted_r[start_unit];
  // The last sector for a footer probe, else the guest's sector behind the header.
  wire [31:0] lba_sum = ((|probe_pending) ? raw_cap : ata_pend_lba) +
                        ((|probe_pending) ? 32'hFFFF_FFFF : {20'd0, hdr_off[ata_pend_unit]});

  wire mnt_abort = rst_n && !ata_reset && ata_pend && mnt[ata_pend_unit];
  wire ref_now   = rst_n && !ata_reset && (req_read || req_write) && !ata_pend && req_refused;
  wire ata_fin   = rst_n && !ata_reset && ata_done_now && !ata_orphan;

  always @(posedge clk) begin
    out_read  <= 1'b0;
    out_write <= 1'b0;
    // R2/R4: fold all completion sources into one update so an orphaned a_req_done cannot cancel a mount-abort or refusal.
    req_done  <= mnt_abort || ref_now || ata_fin;
    req_error <= mnt_abort || ref_now || (ata_fin && (a_req_error || ata_stale));

    if (!rst_n) begin
      if (probe_busy && !mnt[probe_unit] && probing) begin
        probe_pending[probe_unit] <= 1'b1;
        probe_kind[probe_unit]    <= 1'b0;
      end
      probe_busy   <= 1'b0;
      ata_pend     <= 1'b0;
      ata_inflight <= 1'b0;
      ata_orphan   <= 1'b0;
    end

    // Taken in reset too so warm reset preserves media mounts.
    for (int u = 0; u < 2; u = u + 1) begin
      if (mnt[u]) begin
        if (ata_inflight && (out_unit == (u != 0))) ata_stale <= 1'b1;
        size_secs[u]  <= img_size[40:9];
        size_hi_r[u]  <= |img_size[63:41];
        tail_ok[u]    <= !(|img_size[63:41]) && (|img_size[40:10]) && (img_size[8:0] == 9'd0);
        readonly_r[u] <= img_readonly;
        live[u]          <= (img_size >= 64'd512);
        mounted_r[u]     <= 1'b0;
        capacity_r[u]    <= 32'd0;
        hdr_off[u]       <= 12'd0;
        probe_pending[u] <= (img_size >= 64'd512);
        if (img_size >= 64'd512) probe_kind[u] <= 1'b0;
        if (rst_n && ata_pend && (ata_pend_unit == (u != 0))) begin
          ata_pend  <= 1'b0;
        end
      end
    end

    if (rst_n) begin
      if (a_buf_we && probe_busy) begin
        words_ok <= word_ok && (words_ok || (a_buf_addr == 8'd0));
        if (!probe_kind[probe_unit]) begin
          case (a_buf_addr)
            8'd4:  f_c     <= d_hi;
            8'd5:  f_d     <= d_lo[4:0];
            8'd10: f_b     <= d_lo;
            8'd12: h_heads <= d_lo;
            8'd14: f_a     <= a_buf_data;
            default: ;
          endcase
        end else begin
          case (a_buf_addr)
            8'd0:  cur_nz <= 1'b0;
            8'd25: begin f_c <= d_hi; f_d <= d_lo[4:0]; end
            8'd26: f_a <= a_buf_data;
            8'd27: f_b <= d_lo;
            default: ;
          endcase
          if (((a_buf_addr == 8'd25) || (a_buf_addr == 8'd26) || (a_buf_addr == 8'd27)) && !both_z)
            cur_nz <= 1'b1;
          vhd_sum <= vhd_sum + sum_lo + sum_hi;
        end
      end

      if (probe_go) begin
        out_read      <= 1'b1;
        out_write     <= 1'b0;
        out_lba       <= probe_kind[start_unit] ? lba_sum : 32'd0;
        out_window    <= 1'b0;
        out_unit      <= start_unit;
        probe_busy    <= 1'b1;
        probe_unit    <= start_unit;
        probe_pending[start_unit] <= 1'b0;
        vhd_sum       <= 17'd0;
      end

      ata_orphan <= (ata_orphan || (ata_reset && ata_inflight)) && !ata_done_now;
      if (ata_reset) begin
        ata_pend <= 1'b0;
      end else if ((req_read || req_write) && !ata_pend && !req_refused) begin
        ata_pend       <= 1'b1;
        ata_pend_write <= req_write;
        ata_pend_lba   <= req_lba;
        ata_pend_unit  <= req_unit;
      end

      if (ata_pend && !ata_reset && !ata_inflight && !probe_busy && !(|probe_pending) &&
          !mnt[ata_pend_unit] &&
          mounted_r[ata_pend_unit]) begin
        out_write         <= ata_pend_write;
        out_read          <= !ata_pend_write;
        out_lba           <= lba_sum;
        out_window        <= 1'b1;
        out_unit          <= ata_pend_unit;
        ata_inflight      <= 1'b1;
        ata_stale         <= 1'b0;
        ata_pend          <= 1'b0;
      end

      if (a_req_done) begin
        if (probe_busy) begin
          probe_busy <= 1'b0;
          if (verdict_go) begin
            if (!hdi_take && !probe_kind[probe_unit] && tail_ok[probe_unit]) begin
              probe_kind[probe_unit]    <= 1'b1;
              probe_pending[probe_unit] <= 1'b1;
            end else begin
              hdr_off[probe_unit]    <= hdi_take ? hdr_secs : 12'd0;
              if (hdi_take && room_q[32]) capacity_r[probe_unit] <= 32'd0;
              else capacity_r[probe_unit] <= hdi_take ? hdr_cap :
                                             (fits_take && vhd_ok) ? vhd_secs : raw_cap;
              mounted_r[probe_unit]  <= 1'b1;
            end
          end
        end else if (ata_inflight) begin
          ata_inflight <= 1'b0;
        end
      end
    end
  end

  // synthesis translate_off
  // Downstream answers a probe read without an error only after the sector's 256 words, each once and in order.
  reg [8:0] chk_words;
  always @(posedge clk) begin
    if (!probe_busy) chk_words <= 9'd0;
    else if (a_buf_we) chk_words <= (chk_words == {1'b0, a_buf_addr}) ? chk_words + 9'd1 : 9'h1FF;
    if (rst_n && verdict_go && !a_req_error && (chk_words != 9'd256))
      $fatal(1, "pc9821_hdd_image %m: a probe answered without the sector's 256 words (%0d)", chk_words);
  end
  // Guest requests: one pulse at a time, none while one is queued, inside the unit's capacity when issued.
  wire chk_issue = ata_pend && !ata_reset && !ata_inflight && !probe_busy && !(|probe_pending) &&
                   !mnt[ata_pend_unit] && mounted_r[ata_pend_unit];
  always @(posedge clk)
    if (rst_n && !ata_reset) begin
      if (req_read && req_write)
        $fatal(1, "pc9821_hdd_image %m: req_read and req_write together");
      if ((req_read || req_write) && ata_pend)
        $fatal(1, "pc9821_hdd_image %m: a request while one is queued: it would be dropped without a done");
      if (chk_issue && !(ata_pend_lba < capacity_r[ata_pend_unit]))
        $fatal(1, "pc9821_hdd_image %m: lba %0d issued past the unit's capacity %0d", ata_pend_lba, capacity_r[ata_pend_unit]);
      if (chk_issue && ({1'b0, ata_pend_lba} + {21'd0, hdr_off[ata_pend_unit]}) > 33'h0_FFFF_FFFF)
        $fatal(1, "pc9821_hdd_image %m: lba %0d + header offset %0d carries out of 32 bits", ata_pend_lba, hdr_off[ata_pend_unit]);
    end
  always @(posedge clk)
    if (rst_n && ata_pend && quiet[ata_pend_unit])
      $fatal(1, "pc9821_hdd_image %m: a guest request is queued for a drive inside its swap window");
  // synthesis translate_on

endmodule

`default_nettype wire
