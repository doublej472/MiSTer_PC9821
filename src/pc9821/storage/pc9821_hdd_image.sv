// HDI hard-disk image detection and sector offset; fixed-VHD footer detection.
// HDI header, 32 bytes little-endian (https://www.pc98.org/project/doc/hdi.html; NP2kai fdd/sxsihdd.h HDIHDR):
//   0x00 reserved (0), 0x04 FDD type, 0x08 HeaderSize, 0x0C DataSize (NP2kai never reads it),
//   0x10 bytes/sector, 0x14 sectors, 0x18 heads, 0x1C cylinders.
// NP2kai offsets every access by headersize (fdd/sxsihdd.c `pos = pos * sxsi->size + sxsi->headersize;`),
// rejects surfaces >= 256, cylinders >= 65536, sectors >= 256, and takes
// `totals = (FILEPOS)cylinders * sectors * surfaces;` without checking DataSize or the file length.
// Fixed VHD: Microsoft Virtual Hard Disk Image Format Specification (512-byte big-endian footer at the
// file end: cookie "conectix", data offset all-ones, disk type 2, checksum = one's complement of the
// byte sum); NP2kai fdd/hdd_vhd.h supports fixed images only.

`default_nettype none

module pc9821_hdd_image (
    input wire clk,
    input wire rst_n,
    // pc9821_ata's own reset (soft reboot, cpu_run), which leaves this module and the engine running.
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

  localparam [1:0] H_IDLE  = 2'd0,
                   H_PROBE = 2'd1,
                   H_READY = 2'd2;

  reg [1:0]  state [0:1];
  reg [40:0] size_lo_r [0:1];
  reg  [1:0] size_hi_r;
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
  reg        h_res0_z, h_res1_z;
  reg [20:0] h_hsize;
  reg        h_hsize_hi_z;
  reg        h_bps_lo_512, h_bps_hi_z;
  reg [7:0]  h_spt;
  reg        h_spt_hi_z;
  reg        h_spt_w11_z;
  reg [7:0]  h_heads;
  reg        h_heads_hi_z;
  reg        h_heads_w13_z;
  reg [15:0] h_cyls;
  reg        h_cyls_hi_z;
  reg  [3:0] v_cookie_w;
  reg  [3:0] v_dof_w;
  reg        v_cur_w24_z;
  reg  [6:0] v_cur_w25_hi;
  reg [40:0] v_cur_lo;
  reg        v_type_hi_z, v_type_lo_2;
  reg [15:0] v_csum_w32, v_csum_w33;
  reg [31:0] vhd_sum;

  /* verilator lint_off PROCASSINIT */
  reg [1:0] readonly_r = 2'b11;
  /* verilator lint_on PROCASSINIT */
  reg [1:0]  mounted_r;
  reg [31:0] capacity_r [0:1];
  assign readonly  = readonly_r[0];
  assign readonly1 = readonly_r[1];
  assign mounted   = mounted_r[0];
  assign mounted1  = mounted_r[1];
  assign capacity  = capacity_r[0];
  assign capacity1 = capacity_r[1];
  initial begin
    state[0]         = H_IDLE;
    state[1]         = H_IDLE;
    size_lo_r[0]     = 41'd0;
    size_lo_r[1]     = 41'd0;
    size_hi_r        = 2'b00;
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
    vhd_sum          = 32'd0;
    h_res0_z = 1'b1;  h_res1_z = 1'b1;  h_hsize = 21'd0;  h_hsize_hi_z = 1'b1;
    h_bps_lo_512 = 1'b0; h_bps_hi_z = 1'b1;
    h_spt = 8'd0;     h_spt_hi_z = 1'b1;   h_spt_w11_z = 1'b1;
    h_heads = 8'd0;   h_heads_hi_z = 1'b1; h_heads_w13_z = 1'b1;
    h_cyls = 16'd0;   h_cyls_hi_z = 1'b1;
    v_cookie_w = 4'd0; v_dof_w = 4'd0; v_cur_w24_z = 1'b1; v_cur_w25_hi = 7'd0;
    v_cur_lo = 41'd0; v_type_hi_z = 1'b1; v_type_lo_2 = 1'b0;
    v_csum_w32 = 16'd0; v_csum_w33 = 16'd0;
  end

  wire hdr_size_ok = h_hsize_hi_z && (h_hsize >= 21'd32) && (h_hsize <= 21'h10_0000) &&
                     (h_hsize[8:0] == 9'd0);
  wire hdr_sec_ok  = h_bps_lo_512 && h_bps_hi_z;
  wire hdr_geom_ok = (h_spt != 8'd0) && h_spt_hi_z && h_spt_w11_z &&
                     (h_heads != 8'd0) && h_heads_hi_z && h_heads_w13_z &&
                     (h_cyls != 16'd0) && h_cyls_hi_z;

  wire hdr_valid = h_res0_z && h_res1_z && hdr_size_ok && hdr_sec_ok && hdr_geom_ok;

  wire       start_unit = !probe_pending[0];
  wire       cur_unit   = probe_busy ? probe_unit : start_unit;
  wire [40:0] size_lo   = size_lo_r[cur_unit];
  wire        size_hi   = size_hi_r[cur_unit];

  wire [31:0] raw_cap = size_hi ? 32'hFFFFFFFF : size_lo[40:9];
  wire [40:0] size_lo_s;
  wire        size_hi_s;
  wire [31:0] raw_cap_s = size_hi_s ? 32'hFFFFFFFF : size_lo_s[40:9];

  wire [15:0] geom_sh      = {8'd0, h_spt} * {8'd0, h_heads};
  wire [31:0] geom_sectors = {16'd0, geom_sh} * {16'd0, h_cyls};
  wire [31:0] hdr_secs     = {20'd0, h_hsize[20:9]};
  wire [32:0] file_dif     = {1'b0, raw_cap_s} - {1'b0, hdr_secs};
  wire [31:0] file_secs_s  = file_dif[32] ? 32'd0 : file_dif[31:0];
  wire [31:0] geom_sectors_q, file_secs_q, hdr_cap_q;
  // Divergence for a truncated image only: NP2kai reports the whole geometry and fails reads past the file end
  // (the HDI branch, fdd/sxsihdd.c:218 `totals = (FILEPOS)cylinders * sectors * surfaces;`); here the capacity is clamped to the file.
  wire [31:0] hdr_cap_n    = (geom_sectors_q < file_secs_q) ? geom_sectors_q : file_secs_q;

  wire [31:0] tail_lba = raw_cap - 32'd1;

  function automatic [15:0] bswap16(input [15:0] w);
    begin bswap16 = {w[7:0], w[15:8]}; end
  endfunction
  wire [31:0] vhd_csum      = {bswap16(v_csum_w32), bswap16(v_csum_w33)};
  wire [15:0] a_buf_swap    = bswap16(a_buf_data);
  wire        vhd_cookie_ok = &v_cookie_w;
  wire        vhd_cur_hi_z  = v_cur_w24_z && (v_cur_w25_hi == 7'd0);
  wire        tail_ok_s  = !size_hi_s && (size_lo_s >= 41'd1024) && (size_lo_s[8:0] == 9'd0);
  wire        vhd_fits_s = size_hi_s || ({1'b0, v_cur_lo} + 42'd512 <= {1'b0, size_lo_s});

  wire [31:0] raw_cap_q;
  wire        tail_ok_q, vhd_fits_q;
  wire        vhd_ok = vhd_cookie_ok &&
                       (&v_dof_w) &&
                       v_type_hi_z && v_type_lo_2 &&
                       (v_cur_lo[8:0] == 9'd0) && (v_cur_lo != 41'd0) && vhd_cur_hi_z &&
                       vhd_fits_q &&
                       (vhd_csum == ~vhd_sum);

  // R5: the completion and words of a request the ATA issued before its own reset are absorbed, not credited to its next request.
  wire   ata_done_now = a_req_done && !probe_busy && ata_inflight;
  assign buf_we   = a_buf_we && !probe_busy && !ata_orphan;
  assign buf_addr = a_buf_addr;
  assign buf_data = a_buf_data;

  assign a_req_read   = out_read;
  assign a_req_write  = out_write;
  assign a_req_lba    = out_lba;
  assign a_req_window = out_window;
  assign a_req_unit   = out_unit;

  assign busy = (|probe_pending) || probe_busy || ata_pend || ata_inflight;
  wire [1:0] mnt = {img_mounted1, img_mounted};
  wire req_no_image = (state[req_unit] == H_IDLE) || mnt[req_unit];
  wire req_refused  = req_no_image || quiet[req_unit];

  wire verdict_go = a_req_done && probe_busy && !mnt[probe_unit] &&
                    (state[probe_unit] == H_PROBE) && !probe_pending[probe_unit];
  wire hdi_take   = verdict_go && !probe_kind[probe_unit] && hdr_valid && !a_req_error;
  wire tail_take  = verdict_go && !probe_kind[probe_unit] && !(hdr_valid && !a_req_error);
  wire fits_take  = verdict_go &&  probe_kind[probe_unit] && !a_req_error;
  wire raw_take   = (tail_take && !tail_ok_q) ||
                    (verdict_go && probe_kind[probe_unit] && !(vhd_ok && !a_req_error));
  pc9821_static_stage #(.W(42), .DEPTH(1)) u_size_s (
      .clk(clk), .d({size_hi, size_lo}), .q({size_hi_s, size_lo_s}),
      .chk_en(hdi_take || tail_take || fits_take || raw_take));
  pc9821_static_stage #(.W(32), .DEPTH(1)) u_geom (
      .clk(clk), .d(geom_sectors), .q(geom_sectors_q), .chk_en(hdi_take));
  pc9821_static_stage #(.W(32), .DEPTH(1)) u_file_secs (
      .clk(clk), .d(file_secs_s), .q(file_secs_q), .chk_en(hdi_take));
  pc9821_static_stage #(.W(32), .DEPTH(1)) u_hdr_cap (
      .clk(clk), .d(hdr_cap_n), .q(hdr_cap_q), .chk_en(hdi_take));
  pc9821_static_stage #(.W(32), .DEPTH(1)) u_raw_cap (
      .clk(clk), .d(raw_cap_s), .q(raw_cap_q), .chk_en(raw_take));
  pc9821_static_stage #(.W(1), .DEPTH(1)) u_tail_ok (
      .clk(clk), .d(tail_ok_s), .q(tail_ok_q), .chk_en(tail_take));
  pc9821_static_stage #(.W(1), .DEPTH(1)) u_vhd_fits (
      .clk(clk), .d(vhd_fits_s), .q(vhd_fits_q), .chk_en(fits_take));

  always @(posedge clk) begin
    out_read  <= 1'b0;
    out_write <= 1'b0;
    req_done  <= 1'b0;
    req_error <= 1'b0;

    if (!rst_n) begin
      if (probe_busy && !mnt[probe_unit]) begin
        probe_pending[probe_unit] <= 1'b1;
        probe_kind[probe_unit]    <= 1'b0;
      end
      probe_busy   <= 1'b0;
      ata_pend     <= 1'b0;
      ata_inflight <= 1'b0;
      ata_orphan   <= 1'b0;
    end

    // A mount pulse is taken in reset too: pc9821_block_share and pc9821_block_io latch the same pulse unconditionally.
    for (int u = 0; u < 2; u = u + 1) begin
      if (mnt[u]) begin
        if (ata_inflight && (out_unit == (u != 0))) ata_stale <= 1'b1;
        size_lo_r[u]  <= img_size[40:0];
        size_hi_r[u]  <= |img_size[63:41];
        readonly_r[u] <= img_readonly;
        if (img_size < 64'd512) begin
          state[u]         <= H_IDLE;
          mounted_r[u]     <= 1'b0;
          capacity_r[u]    <= 32'd0;
          hdr_off[u]       <= 12'd0;
          probe_pending[u] <= 1'b0;
        end else begin
          state[u]         <= H_PROBE;
          mounted_r[u]     <= 1'b0;
          capacity_r[u]    <= 32'd0;
          hdr_off[u]       <= 12'd0;
          probe_pending[u] <= 1'b1;
          probe_kind[u]    <= 1'b0;
        end
        if (rst_n && ata_pend && (ata_pend_unit == (u != 0))) begin
          ata_pend  <= 1'b0;
          req_done  <= 1'b1;
          req_error <= 1'b1;
        end
      end
    end

    if (rst_n) begin
      if (a_buf_we && probe_busy) begin
        if (!probe_kind[probe_unit]) begin
          case (a_buf_addr)
            8'd0:  h_res0_z      <= (a_buf_data == 16'd0);
            8'd1:  h_res1_z      <= (a_buf_data == 16'd0);
            8'd4:  h_hsize[15:0] <= a_buf_data;
            8'd5:  begin h_hsize[20:16] <= a_buf_data[4:0]; h_hsize_hi_z <= (a_buf_data[15:5] == 11'd0); end
            8'd8:  h_bps_lo_512  <= (a_buf_data == 16'd512);
            8'd9:  h_bps_hi_z    <= (a_buf_data == 16'd0);
            8'd10: begin h_spt <= a_buf_data[7:0]; h_spt_hi_z <= (a_buf_data[15:8] == 8'd0); end
            8'd11: h_spt_w11_z   <= (a_buf_data == 16'd0);
            8'd12: begin h_heads <= a_buf_data[7:0]; h_heads_hi_z <= (a_buf_data[15:8] == 8'd0); end
            8'd13: h_heads_w13_z <= (a_buf_data == 16'd0);
            8'd14: h_cyls        <= a_buf_data;
            8'd15: h_cyls_hi_z   <= (a_buf_data == 16'd0);
            default: ;
          endcase
        end else begin
          case (a_buf_addr)
            8'd0:  v_cookie_w[0] <= (a_buf_data == 16'h6F63);
            8'd1:  v_cookie_w[1] <= (a_buf_data == 16'h656E);
            8'd2:  v_cookie_w[2] <= (a_buf_data == 16'h7463);
            8'd3:  v_cookie_w[3] <= (a_buf_data == 16'h7869);
            8'd8:  v_dof_w[0]    <= (a_buf_data == 16'hFFFF);
            8'd9:  v_dof_w[1]    <= (a_buf_data == 16'hFFFF);
            8'd10: v_dof_w[2]    <= (a_buf_data == 16'hFFFF);
            8'd11: v_dof_w[3]    <= (a_buf_data == 16'hFFFF);
            8'd24: v_cur_w24_z   <= (a_buf_data == 16'd0);
            8'd25: begin
              v_cur_w25_hi    <= a_buf_swap[15:9];
              v_cur_lo[40:32] <= a_buf_swap[8:0];
            end
            8'd26: v_cur_lo[31:16] <= a_buf_swap;
            8'd27: v_cur_lo[15:0]  <= a_buf_swap;
            8'd30: v_type_hi_z   <= (a_buf_data == 16'd0);
            8'd31: v_type_lo_2   <= (a_buf_swap == 16'd2);
            8'd32: v_csum_w32    <= a_buf_data;
            8'd33: v_csum_w33    <= a_buf_data;
            default: ;
          endcase
          if ((a_buf_addr != 8'd32) && (a_buf_addr != 8'd33))
            vhd_sum <= vhd_sum + {24'd0, a_buf_data[7:0]} + {24'd0, a_buf_data[15:8]};
        end
      end

      if ((|probe_pending) && !probe_busy && !ata_inflight && (state[start_unit] == H_PROBE)) begin
        out_read      <= 1'b1;
        out_write     <= 1'b0;
        out_lba       <= probe_kind[start_unit] ? tail_lba : 32'd0;
        out_window    <= 1'b0;
        out_unit      <= start_unit;
        probe_busy    <= 1'b1;
        probe_unit    <= start_unit;
        probe_pending[start_unit] <= 1'b0;
        if (probe_kind[start_unit]) vhd_sum <= 32'd0;
      end

      ata_orphan <= (ata_orphan || (ata_reset && ata_inflight)) && !ata_done_now;
      if (ata_reset) begin
        ata_pend <= 1'b0;
      end else if ((req_read || req_write) && !ata_pend) begin
        if (req_refused) begin
          req_done  <= 1'b1;
          req_error <= 1'b1;
        end else begin
          ata_pend       <= 1'b1;
          ata_pend_write <= req_write;
          ata_pend_lba   <= req_lba;
          ata_pend_unit  <= req_unit;
        end
      end

      if (ata_pend && !ata_reset && !ata_inflight && !probe_busy && !(|probe_pending) &&
          !mnt[ata_pend_unit] &&
          (state[ata_pend_unit] == H_READY)) begin
        out_write         <= ata_pend_write;
        out_read          <= !ata_pend_write;
        out_lba           <= ata_pend_lba + {20'd0, hdr_off[ata_pend_unit]};
        out_window        <= 1'b1;
        out_unit          <= ata_pend_unit;
        ata_inflight      <= 1'b1;
        ata_stale         <= 1'b0;
        ata_pend          <= 1'b0;
      end

      if (a_req_done) begin
        if (probe_busy) begin
          probe_busy <= 1'b0;
          if (!mnt[probe_unit] && (state[probe_unit] == H_PROBE) && !probe_pending[probe_unit]) begin
            if (!probe_kind[probe_unit]) begin
              if (hdr_valid && !a_req_error) begin
                hdr_off[probe_unit]    <= h_hsize[20:9];
                capacity_r[probe_unit] <= hdr_cap_q;
                mounted_r[probe_unit]  <= 1'b1;
                state[probe_unit]      <= H_READY;
              end else if (tail_ok_q) begin
                probe_kind[probe_unit]    <= 1'b1;
                probe_pending[probe_unit] <= 1'b1;
              end else begin
                hdr_off[probe_unit]    <= 12'd0;
                capacity_r[probe_unit] <= raw_cap_q;
                mounted_r[probe_unit]  <= 1'b1;
                state[probe_unit]      <= H_READY;
              end
            end else begin
              if (vhd_ok && !a_req_error) begin
                hdr_off[probe_unit]    <= 12'd0;
                capacity_r[probe_unit] <= v_cur_lo[40:9];
              end else begin
                hdr_off[probe_unit]    <= 12'd0;
                capacity_r[probe_unit] <= raw_cap_q;
              end
              mounted_r[probe_unit] <= 1'b1;
              state[probe_unit]     <= H_READY;
            end
          end
        end else if (ata_inflight) begin
          ata_inflight <= 1'b0;
          req_done     <= !ata_orphan;
          req_error    <= !ata_orphan && (a_req_error || ata_stale);
        end
      end
    end
  end

  // synthesis translate_off
  always @(posedge clk)
    if (rst_n && ata_pend && quiet[ata_pend_unit])
      $error("pc9821_hdd_image: a guest request is queued for a drive inside its swap window");
  // synthesis translate_on

endmodule

`default_nettype wire
