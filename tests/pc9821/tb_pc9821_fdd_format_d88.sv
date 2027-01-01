`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_FDD_FORMAT_D88: FORMAT TRACK on a D88 floppy image rebuilds the track in place end to end through the real pc9821_fdc, pc9821_fdd_media, pc9821_block_share and pc9821_block_io: the controller takes each sector's four ID bytes (C, H, R, N) over DMA with the MSR reading CB alone through the data phase (no busy bit: the Xe10's FMT74H0 msr=10, docs/probes/XAUTO2-XE10-FDW.TXT; FAIL-FIRST against 0x12), the image's track becomes SC records of NP2kai's 16-byte _D88SEC (the ID's C/H/R/N, sectors = the count written, MFM, not deleted, status 0, rpm 0 on a 2HD image with no minor type, size = 128 << the command's N) each followed by 128 << N bytes of the fill byte D, the old track's bytes past the new track and every byte of the D88 header and of every other track are unchanged, the track then reads back through READ DATA and READ ID, the result is the Xe10's (ST0 hd<<2|us, ST1 and ST2 0, C = the cylinder, H = 1 << N, R = SC, N = the command's N: docs/probes/XE10FD-XE10-FDW.TXT FMT9, BCFMT74H1, FMFMT74H1), and a FORMAT the image cannot hold in place (a track whose extent, up to the lowest track pointer above it, is too short, a track with no pointer, or a track whose data another track pointer shares) or with SC = 0 (which NP2kai would leave a one-sector track) answers IC0|NW with nothing written to the host. A track with room after its sectors (the 10560-byte extent tools/images/fdconv.py gives every track) changes layout in place, 8 x 1024 to 26 x 256 and back, and takes the largest track a FORMAT writes (20 x 512, 10560 bytes), while a track without room refuses the larger layout. A FORMAT in a mode other than the D88's density (2DD on a 2HD image, the 1.44 MB rate on type 0x20, 360 rpm on type 0x21) answers IC0|NW with nothing written (FAIL-FIRST: written before the check); on type 0x21 a 300 rpm FORMAT writes rpm_flg 1.
// THE EXPECTED VALUES:
//   the rebuilt track:  NP2kai fdd_formating_d88 (diskimage/fd/fdd_d88.c:693-736: ZeroMemory of the _D88SEC,
//                       c/h/r/n = ID[0..3], size = 128 << fdc.N, FillMemory(fdc.d)) and endoftrack (:603-675:
//                       sectors = formatwrt in every header, the track written at its own track pointer, the
//                       header rewritten unchanged when the track does not grow); _D88SEC layout fdd/d88head.h.
//   the ID transfer:    NP2kai FDC_WriteID FDCEVENT_BUFRECV (io/fdc.c:781-800, four bytes per sector); the Xe10
//                       takes the whole 32-byte list for SC 8 (docs/probes/XAUTO2-XE10-FDW.TXT FMT74H0 dmacnt=FFFF).
//   the result bytes:   docs/probes/XAUTO2-XE10-FDW.TXT FMT74H0 `st0=00 st1=00 st2=00 c=4A h=08 r=08 n=03`,
//                       FMT74H1 `st0=04 ... c=4A h=08 r=08 n=03`, XFMT72 `c=48 h=08 r=08 n=03`; H is 1 << N, R is SC:
//                       docs/probes/XE10FD-XE10-FDW.TXT `FMT9 ... h=08 r=09 n=03`, `FMFMT74H1 ... h=01 r=1A n=00`.
//   the refusal:        NP2kai grows the file instead (fileappend); here a format that does not fit its track's
//                       extent is refused before any byte is written, so no other track can be overwritten.
//                       SC = 0 (Windows 95's full format, tb_pc9821_fdd_write W15c) is refused too: NP2kai
//                       ends the track after its first ID (fdd_d88.c:726-731).
//   the room:           the largest track NP2kai's format writes, records added while `(formatpos +
//                       sizeof(_D88SEC) + size) < D88TRACKMAX` (fdd_d88.c:709, D88TRACKMAX 10600): 20 x (16 + 512).
//   the density:        the owner's rule (docs/dev/floppy-formats.md): a saved disk's density does not change.
//                       NP2kai formats in any mode (FDC_WriteID checks only ready and protect, io/fdc.c:175-190)
//                       and then refuses the disk in the other mode (fdd_d88.c fdd_diskaccess_d88 :352-366).
// ==== DUT ====
module tb_pc9821_fdd_format_d88;
  // the controller-medium seam: READ DIAGNOSTIC order, the written mark, the ID's C/H, ST2 WC/BC
  wire        fx_ord, fx_del;
  wire [7:0]  fx_hc, fx_hh;
  wire [1:0]  fx_swc;
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;

  // ==== the image ====
  // D88 2HD (fd_type 0x20). Tracks in file order T0, T3, T2, T6, T7, T1, so T2's extent ends at T6's pointer, not
  // T3's. T5's pointer is T3's: the two tracks share their data. T6 (C3 H0) holds 8 x 1024 in a 10560-byte extent,
  // the room fdconv.py gives a track; T7 (C3 H1) holds 26 x 256 with no room.
  localparam integer D_T0  = 688;
  localparam integer D_T3  = D_T0 + 2 * 272;
  localparam integer D_T2  = D_T3 + 2 * 272;
  localparam integer D_T6  = D_T2 + 8 * 1040;
  localparam integer D_T7  = D_T6 + 10560;
  localparam integer D_T1  = D_T7 + 26 * 272;
  localparam integer D_END = D_T1 + 2 * 272;
  localparam integer D_SPAN = 28672;

  reg [7:0] imgD [0:D_SPAN-1];
  reg [7:0] expD [0:D_SPAN-1];

  function automatic [7:0] pd88(input integer off);
    pd88 = (off * 11 + 1) & 8'hFF;
  endfunction

  integer i, j, n;

  task automatic put_hdr(input integer off, input [7:0] c, h, r, nn,
                         input integer nsec, input integer size);
    begin
      imgD[off+0] = c; imgD[off+1] = h; imgD[off+2] = r; imgD[off+3] = nn;
      imgD[off+4] = nsec[7:0]; imgD[off+5] = nsec[15:8];
      for (j = 6; j < 14; j = j + 1) imgD[off+j] = 8'h00;
      imgD[off+14] = size[7:0]; imgD[off+15] = size[15:8];
    end
  endtask
  task automatic put_ptr(input integer t, input integer p);
    begin
      imgD[32 + 4*t] = p[7:0]; imgD[33 + 4*t] = p[15:8];
      imgD[34 + 4*t] = p[23:16]; imgD[35 + 4*t] = p[31:24];
    end
  endtask

  task automatic build_d88;
    begin
      for (i = 0; i < D_SPAN; i = i + 1) imgD[i] = pd88(i);
      for (i = 0; i < 688; i = i + 1) imgD[i] = 8'h00;
      imgD[8'h1B] = 8'h20;
      imgD[8'h1C] = D_END[7:0];   imgD[8'h1D] = D_END[15:8];
      put_ptr(0, D_T0); put_ptr(1, D_T1); put_ptr(2, D_T2); put_ptr(3, D_T3);
      put_ptr(5, D_T3);
      put_ptr(6, D_T6); put_ptr(7, D_T7);
      for (i = 0; i < 8; i = i + 1)
        put_hdr(D_T6 + i * 1040, 8'h03, 8'h00, i + 1, 8'h03, 8, 1024);
      for (i = 0; i < 26; i = i + 1)
        put_hdr(D_T7 + i * 272, 8'h03, 8'h01, i + 1, 8'h01, 26, 256);
      put_hdr(D_T0,       8'h00, 8'h00, 8'h01, 8'h01, 2, 256);
      put_hdr(D_T0 + 272, 8'h00, 8'h00, 8'h02, 8'h01, 2, 256);
      put_hdr(D_T3,       8'h01, 8'h01, 8'h01, 8'h01, 2, 256);
      put_hdr(D_T3 + 272, 8'h01, 8'h01, 8'h02, 8'h01, 2, 256);
      for (i = 0; i < 8; i = i + 1)
        put_hdr(D_T2 + i * 1040, 8'h01, 8'h00, i + 1, 8'h03, 8, 1024);
      put_hdr(D_T1,       8'h00, 8'h01, 8'h01, 8'h01, 2, 256);
      put_hdr(D_T1 + 272, 8'h00, 8'h01, 8'h02, 8'h01, 2, 256);
      for (i = 0; i < D_SPAN; i = i + 1) expD[i] = imgD[i];
    end
  endtask

  // the expected record k of a rebuilt track: NP2kai fdd_formating_d88
  task automatic exp_rec(input integer base, input integer k, input [7:0] c, h, r, nn,
                         input integer nsec, input integer size, input [7:0] d);
    integer o;
    begin
      o = base + k * (16 + size);
      expD[o+0] = c; expD[o+1] = h; expD[o+2] = r; expD[o+3] = nn;
      expD[o+4] = nsec[7:0]; expD[o+5] = nsec[15:8];
      for (j = 6; j < 14; j = j + 1) expD[o+j] = 8'h00;
      expD[o+14] = size[7:0]; expD[o+15] = size[15:8];
      for (j = 0; j < size; j = j + 1) expD[o+16+j] = d;
    end
  endtask

  // ==== DUT: the real controller, the real medium, the real shared adapter ====
  reg        cs = 0, wr = 0, rd = 0;
  reg  [2:0] addr = 0;
  reg  [7:0] din = 0;
  wire [7:0] dout;
  wire       irq;

  wire [1:0]  fdd_present, fdd_wp;
  wire        fdd_req, fdd_req_hdr, fdd_adv, fdd_req_wr, fdd_abort;
  wire [1:0]  fdd_unit;
  wire [7:0]  fdd_c, fdd_h, fdd_r, fdd_n, fdd_idx, fdd_din;
  wire [7:0] fdd_tc;
  wire       fdd_hd;
  wire       fdd_mf;
  wire       fdd_2hd;
  wire       fdd_rpm;
  wire        fdd_ready, fdd_rdy, fdd_hdrv, fdd_err;
  wire [7:0]  fdd_dout, fdd_hr, fdd_hn, fdd_hs;

  wire        blk_rd, blk_wr, blk_busy, blk_done, blk_error, blk_slot;
  wire [15:0] blk_lba;
  wire        blk_fill_we;
  wire [ 7:0] blk_fill_addr, blk_rd_addr;
  wire [15:0] blk_fill_data, blk_rd_data;
  wire [31:0] dbg_hps_cycles;

  wire        dma_drq;
  reg         dma_dack = 0, dma_stb = 0, dma_tc = 0, dma_we = 0;
  reg  [7:0]  dma_din = 0;
  wire [7:0]  dma_dout;

  pc9821_fdc #(.SYS_CLOCK_HZ(50_000_000)) fdc (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr),
      .win_2dd(1'b0), .strap_2hd(),
      .wr(wr), .rd(rd), .din(din), .dout(dout), .irq(irq),
      .media_present({2'b00, fdd_present}), .writeprotect({2'b00, fdd_wp}),
      .media_chg(4'd0), .frame_tick(1'b0),
      .media_req(fdd_req), .media_req_hdr(fdd_req_hdr), .media_unit(fdd_unit),
      .media_c(fdd_c), .media_h(fdd_h), .media_tc(fdd_tc), .media_hd(fdd_hd), .media_mf(fdd_mf), .media_2hd(fdd_2hd), .media_rpm(fdd_rpm), .media_r(fdd_r), .media_n(fdd_n),
      .media_idx(fdd_idx), .media_wr(fdd_req_wr), .media_din(fdd_din), .media_abort(fdd_abort),
      .media_ready(fdd_ready), .media_rdy(fdd_rdy), .media_hdrv(fdd_hdrv),
      .media_err(fdd_err), .media_dout(fdd_dout),
      .media_hr(fdd_hr), .media_hn(fdd_hn), .media_hs(fdd_hs),
      .media_ord(fx_ord), .media_del(fx_del), .media_hc(fx_hc), .media_hh(fx_hh), .media_swc(fx_swc),
      .media_adv(fdd_adv),
      .dma_drq(dma_drq), .dma_dack(dma_dack), .dma_stb(dma_stb), .dma_tc(dma_tc),
      .dma_dout(dma_dout), .dma_we(dma_we), .dma_din(dma_din),
      .dbg_state(), .dbg_cmd(), .dbg_result(), .dbg_chrn()
  );

  reg        mnt0 = 0, mnt1 = 0, mntA = 0;
  reg [63:0] img_size = 0;
  reg        img_ro = 0;

  pc9821_fdd_media media (
      .clk(clk), .reset(reset),
      .img_mounted(mnt0), .img_size(img_size), .img_readonly(img_ro),
      .img1_mounted(mnt1), .img1_size(img_size),
      .blk_req_rd(blk_rd), .blk_req_lba(blk_lba), .blk_slot(blk_slot),
      .blk_done(blk_done), .blk_err(blk_error), .blk_busy(blk_busy),
      .blk_fill_we(blk_fill_we), .blk_fill_addr(blk_fill_addr),
      .blk_fill_data(blk_fill_data),
      .blk_req_wr(blk_wr), .blk_rd_addr(blk_rd_addr), .blk_rd_data(blk_rd_data),
      .present(fdd_present), .writeprotect(fdd_wp), .chg(),
      .req(fdd_req), .req_hdr(fdd_req_hdr), .req_wr(fdd_req_wr), .unit(fdd_unit),
      .req_c(fdd_c), .req_h(fdd_h), .req_tc(fdd_tc), .req_hd(fdd_hd), .req_mf(fdd_mf), .req_2hd(fdd_2hd), .req_rpm(fdd_rpm), .req_r(fdd_r), .req_n(fdd_n), .req_idx(fdd_idx),
      .ready(fdd_ready), .rdy(fdd_rdy), .hdrv(fdd_hdrv), .err(fdd_err),
      .dout(fdd_dout), .req_ord(fx_ord), .req_del(fx_del), .hdr_c(fx_hc), .hdr_h(fx_hh), .sec_wc(fx_swc),
      .adv(fdd_adv), .din(fdd_din), .abort(fdd_abort),
      .hdr_r(fdd_hr), .hdr_n(fdd_hn), .hdr_sects(fdd_hs)
  );

  // ==== the host channel ====
  reg        sd_ack_a = 0, sd_ack_b = 0, sd_ack_c = 0, sd_buff_wr = 0;
  reg [12:0] sd_buff_addr = 0;
  reg [15:0] sd_buff_dout = 0;
  wire [31:0] sd_lba_a, sd_lba_b, sd_lba_c;
  wire [ 5:0] sd_blk_cnt_a, sd_blk_cnt_b, sd_blk_cnt_c;
  wire        sd_rd_a, sd_wr_a, sd_rd_b, sd_wr_b, sd_rd_c, sd_wr_c;
  wire [15:0] sd_buff_din_a, sd_buff_din_b, sd_buff_din_c;

  reg         a_req_read = 0;
  wire        a_req_done, a_req_error;

  pc9821_block_share share (
      .clk(clk), .rst_n(!reset),
      .a_img_mounted(mntA), .a_img_readonly(1'b0), .a_img_size(img_size),
      .a_mounted(), .a_readonly(), .a_capacity(),
      .a_req_read(a_req_read), .a_req_write(1'b0), .a_req_lba(32'd0),
      .a_req_done(a_req_done), .a_req_error(a_req_error), .a_busy(),
      .a_buf_we(), .a_buf_addr(), .a_buf_data(),
      .a_buf_rd_addr(), .a_buf_rd_data(16'd0),
      .a_sd_lba(sd_lba_a), .a_sd_blk_cnt(sd_blk_cnt_a), .a_sd_rd(sd_rd_a), .a_sd_wr(sd_wr_a),
      .a_sd_ack(sd_ack_a), .a_sd_buff_din(sd_buff_din_a),
      .b_img_mounted(mnt0), .b_img_readonly(img_ro), .b_img_size(img_size),
      .b_req_read(blk_rd), .b_req_write(blk_wr), .b_req_lba(blk_lba), .b_req_slot(blk_slot),
      .b_req_done(blk_done), .b_req_error(blk_error), .b_busy(blk_busy),
      .b_buf_we(blk_fill_we), .b_buf_addr(blk_fill_addr), .b_buf_data(blk_fill_data),
      .b_buf_rd_addr(blk_rd_addr), .b_buf_rd_data(blk_rd_data),
      .b_sd_lba(sd_lba_b), .b_sd_blk_cnt(sd_blk_cnt_b),
      .b_sd_rd(sd_rd_b), .b_sd_wr(sd_wr_b),
      .b_sd_ack(sd_ack_b), .b_sd_buff_din(sd_buff_din_b),
      .c_img_mounted(mnt1), .c_img_readonly(img_ro), .c_img_size(img_size),
      .c_sd_lba(sd_lba_c), .c_sd_blk_cnt(sd_blk_cnt_c),
      .c_sd_rd(sd_rd_c), .c_sd_wr(sd_wr_c),
      .c_sd_ack(sd_ack_c), .c_sd_buff_din(sd_buff_din_c),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
      .dbg_hps_cycles(dbg_hps_cycles)
  );

  reg        host_hold = 0;
  integer    hw_a = 0, hw_d = 0, hw_out = 0;
  integer    hr_disk = 0;

  reg [12:0] widx, wtotal;
  reg [15:0] hword_q;
  reg [31:0] hlba;
  reg        hbusy, hlast, hwrite;
  reg  [1:0] hslot;
  reg  [1:0] hph;

  task automatic word_for(input [1:0] slot, input [31:0] lba, input [7:0] w,
                          output [15:0] v);
    integer base;
    begin
      base = lba * 512 + w * 2;
      if (slot != 2'd2)      v = {8'hD5, 8'h5D};
      else                   v = (base + 1 < D_SPAN) ? {imgD[base + 1], imgD[base]} : 16'h0000;
    end
  endtask

  task automatic store_word(input [1:0] slot, input [31:0] lba, input [7:0] w,
                            input [15:0] v);
    integer base;
    begin
      base = lba * 512 + w * 2;
      if (slot == 2'd2) begin
        if (base + 1 < D_SPAN) begin imgD[base] = v[7:0]; imgD[base + 1] = v[15:8]; end
        else hw_out = hw_out + 1;
      end
    end
  endtask

  wire [15:0] cur_din = (hslot == 2'd1) ? sd_buff_din_b :
                        (hslot == 2'd2) ? sd_buff_din_c : sd_buff_din_a;

  always @(posedge clk) begin
    if (reset) begin
      sd_ack_a <= 1'b0; sd_ack_b <= 1'b0; sd_ack_c <= 1'b0; sd_buff_wr <= 1'b0;
      hbusy <= 1'b0; hlast <= 1'b0; widx <= 13'd0; hwrite <= 1'b0; hslot <= 2'd0; hph <= 2'd0;
    end else if (!hbusy) begin
      sd_buff_wr <= 1'b0;
      if (!host_hold) begin
        if (sd_rd_a || sd_wr_a) begin
          hbusy <= 1'b1; sd_ack_a <= 1'b1; hslot <= 2'd0; hwrite <= sd_wr_a; hlba <= sd_lba_a;
          wtotal <= ({7'd0, sd_blk_cnt_a} + 13'd1) * 13'd256 - 13'd1;
          widx <= 13'd0; hph <= 2'd0; sd_buff_addr <= 13'd0;
          if (sd_rd_a) hr_disk = hr_disk + 1;
        end else if (sd_rd_b || sd_wr_b) begin
          hbusy <= 1'b1; sd_ack_b <= 1'b1; hslot <= 2'd1; hwrite <= sd_wr_b; hlba <= sd_lba_b;
          wtotal <= ({7'd0, sd_blk_cnt_b} + 13'd1) * 13'd256 - 13'd1;
          widx <= 13'd0; hph <= 2'd0; sd_buff_addr <= 13'd0;
          if (sd_wr_b) hw_a = hw_a + 1;
        end else if (sd_rd_c || sd_wr_c) begin
          hbusy <= 1'b1; sd_ack_c <= 1'b1; hslot <= 2'd2; hwrite <= sd_wr_c; hlba <= sd_lba_c;
          wtotal <= ({7'd0, sd_blk_cnt_c} + 13'd1) * 13'd256 - 13'd1;
          widx <= 13'd0; hph <= 2'd0; sd_buff_addr <= 13'd0;
          if (sd_wr_c) hw_d = hw_d + 1;
        end
      end
    end else if (hwrite) begin
      sd_buff_wr <= 1'b0;
      if (hlast) begin
        hbusy <= 1'b0; sd_ack_a <= 1'b0; sd_ack_b <= 1'b0; sd_ack_c <= 1'b0; hlast <= 1'b0;
      end else if (hph == 2'd0) begin
        sd_buff_addr <= widx; hph <= 2'd1;
      end else if (hph == 2'd1) begin
        hph <= 2'd2;
      end else begin
        store_word(hslot, hlba, widx[7:0], cur_din);
        hph <= 2'd0;
        if (widx == 13'd255) hlast <= 1'b1;
        else widx <= widx + 13'd1;
      end
    end else begin
      sd_buff_wr   <= 1'b1;
      sd_buff_addr <= widx;
      word_for(hslot, hlba + {19'd0, widx[12:8]}, widx[7:0], hword_q);
      sd_buff_dout <= hword_q;
      if (hlast) begin
        hbusy <= 1'b0; sd_ack_a <= 1'b0; sd_ack_b <= 1'b0; sd_ack_c <= 1'b0;
        sd_buff_wr <= 1'b0; hlast <= 1'b0;
      end else if (widx == wtotal) begin
        hlast <= 1'b1;
      end else begin
        widx <= widx + 13'd1;
      end
    end
  end

  // ==== the DMA model: one strobe per DRQ, TC coincident with the final one ====
  reg [15:0] dm_left;
  reg        dm_run, dm_out;
  integer    dm_n;
  reg  [7:0] dm_bytes [0:16383];
  reg  [7:0] dm_src   [0:16383];
  reg        armed;
  always @(posedge clk) begin
    dma_dack <= 1'b0;
    dma_stb  <= 1'b0;
    dma_tc   <= 1'b0;
    dma_we   <= 1'b0;
    if (reset) begin
      dm_left <= 16'd0; dm_run <= 1'b0; dm_n = 0; armed <= 1'b0;
    end else if (armed) begin
      if (dm_n < 16384) dm_bytes[dm_n] = dma_dout;
      dm_n     = dm_n + 1;
      dm_left <= dm_left - 16'd1;
      if (dm_left == 16'd1) dm_run <= 1'b0;
      armed <= 1'b0;
    end else if (dm_run && dma_drq && (dm_left != 16'd0)) begin
      dma_dack <= 1'b1;
      dma_stb  <= 1'b1;
      dma_we   <= dm_out;
      dma_din  <= dm_src[dm_n];
      dma_tc   <= (dm_left == 16'd1);
      armed    <= 1'b1;
    end
  end


  // ==== CHECKS ====
  integer fails = 0;
  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_FDD_FORMAT_D88: watchdog timeout (no verdict reached)");
  end

  task automatic expect8(input [7:0] got, input [7:0] want, input [8*100-1:0] what);
    begin
      if (got !== want) begin
        $display("  FAIL: %0s: got %02x, expected %02x", what, got, want);
        fails = fails + 1;
      end
    end
  endtask
  task automatic expecti(input integer got, input integer want, input [8*100-1:0] what);
    begin
      if (got !== want) begin
        $display("  FAIL: %0s: got %0d, expected %0d", what, got, want);
        fails = fails + 1;
      end
    end
  endtask

  // ==== the controller's port helpers (the iobus S_BYTE contract) ====
  task automatic wr8(input [2:0] a, input [7:0] d);
    begin
      @(negedge clk); cs = 1; addr = a; wr = 1; rd = 0; din = d;
      @(posedge clk);
      @(negedge clk); cs = 0; wr = 0;
    end
  endtask
  reg [7:0] rd_val;
  task automatic rd8(input [2:0] a);
    begin
      @(negedge clk); cs = 1; addr = a; wr = 0; rd = 1;
      #1 rd_val = dout;
      @(posedge clk);
      @(negedge clk); cs = 0; rd = 0;
    end
  endtask
  reg [7:0] g_rs [0:7];
  integer   g_rlen;
  task automatic get_result;
    begin
      g_rlen = 0;
      for (i = 0; i < 8; i = i + 1) g_rs[i] = 8'hFF;
      rd8(3'd0);
      while (((rd_val & 8'h40) != 0) && (g_rlen < 8)) begin
        rd8(3'd1);
        g_rs[g_rlen] = rd_val;
        g_rlen = g_rlen + 1;
        rd8(3'd0);
      end
    end
  endtask
  task automatic wait_irq(input integer maxc, input [8*60-1:0] what);
    begin
      n = 0;
      while (!irq && n < maxc) begin @(negedge clk); n = n + 1; end
      if (!irq) begin
        $display("  FAIL: %0s: the interrupt never came (the controller hung)", what);
        fails = fails + 1;
      end
    end
  endtask

  reg [7:0] cur_cyl [0:3];
  task automatic seek_to(input [1:0] u, input [7:0] c);
  // NP2kai reads on physical track (treg << 1) + hd and matches only C against the header (fdd_d88.c searchsector_d88), and a data command does not move the head (docs/probes/XE10FD-XE10-F2A.TXT RCCSEL_A), so a data command for another cylinder follows a SEEK, as the BIOS does.
    begin
      if (fdd_present[u[0]] && (u[1] == 1'b0) && (cur_cyl[u] != c)) begin
        wr8(3'd1, 8'h0F); wr8(3'd1, {6'd0, u}); wr8(3'd1, c);
        wait_irq(200000, "seek before a data command");
        wr8(3'd1, 8'h08);
        get_result;
        cur_cyl[u] = c;
      end
    end
  endtask

  // a data command: opcode, then us|hd<<2, C, H, R, N, EOT, GPL, DTL (io/fdc.c:201-220)
  task automatic data_cmd(input [7:0] op, input [7:0] ushd, input [7:0] c, input [7:0] h,
                          input [7:0] r, input [7:0] nn, input [7:0] eot);
    begin
      seek_to(ushd[1:0], c);
      wr8(3'd1, op);
      wr8(3'd1, ushd); wr8(3'd1, c); wr8(3'd1, h); wr8(3'd1, r);
      wr8(3'd1, nn); wr8(3'd1, eot); wr8(3'd1, 8'h1B); wr8(3'd1, 8'hFF);
    end
  endtask

  task automatic arm_dma_in(input integer bytes);
    begin
      dm_left = bytes[15:0]; dm_n = 0; dm_out = 0; dm_run = 1;
    end
  endtask

  task automatic expect_result(input [7:0] st0, st1, c, h, r, nn, input [8*60-1:0] what);
    begin
      get_result;
      expecti(g_rlen, 7, {what, ": result length"});
      expect8(g_rs[0], st0, {what, ": ST0"});
      expect8(g_rs[1], st1, {what, ": ST1"});
      expect8(g_rs[2], 8'h00, {what, ": ST2"});
      expect8(g_rs[3], c, {what, ": C"});
      expect8(g_rs[4], h, {what, ": H"});
      expect8(g_rs[5], r, {what, ": R"});
      expect8(g_rs[6], nn, {what, ": N"});
    end
  endtask

  task automatic mount1(input [63:0] size, input ro);
    begin
      img_size = size; img_ro = ro;
      @(negedge clk); mnt1 = 1;
      @(posedge clk);
      @(negedge clk); mnt1 = 0;
      repeat (6000) @(negedge clk);
    end
  endtask


  task automatic cmp_d88(input [8*60-1:0] what);
    integer bad;
    begin
      bad = 0;
      for (i = 0; i < D_SPAN; i = i + 1)
        if (imgD[i] !== expD[i]) begin
          if (bad < 4) $display("  FAIL: %0s: D88 byte %0d is %02x, expected %02x",
                                what, i, imgD[i], expD[i]);
          bad = bad + 1;
        end
      if (bad != 0) fails = fails + 1;
    end
  endtask

  // FORMAT: 4D, us|hd<<2, N, SC, GPL, D (io/fdc.c FDC_WriteID cmds[1..4])
  task automatic format_cmd(input [7:0] ushd, input [7:0] nn, input [7:0] sc, input [7:0] d);
    begin
      wr8(3'd1, 8'h4D); wr8(3'd1, ushd); wr8(3'd1, nn); wr8(3'd1, sc);
      wr8(3'd1, 8'h74); wr8(3'd1, d);
    end
  endtask
  task automatic arm_ids(input integer cnt);
    begin
      dm_left = cnt[15:0]; dm_n = 0; dm_out = 1; dm_run = 1;
    end
  endtask

  integer hwd0;

  // FORMAT T6 (C3 H0) with IDs C3 H0 R1..SC N and fill D; the expected track, rpm_flg RPMF in every header
  task automatic fmt_t6(input [7:0] nn, input integer sc, input [7:0] d, input [7:0] rpmf,
                        input [7:0] st0, input [8*60-1:0] what);
    integer k;
    begin
      for (k = 0; k < sc; k = k + 1) begin
        dm_src[4*k] = 8'h03; dm_src[4*k+1] = 8'h00; dm_src[4*k+2] = k + 1; dm_src[4*k+3] = nn;
      end
      arm_ids(4 * sc);
      format_cmd(8'h01, nn, sc[7:0], d);
      wait_irq(4_000_000, what);
      expect_result(8'h01, 8'h00, 8'h03, 8'd1 << nn[2:0], sc[7:0], nn, what);
      for (k = 0; k < sc; k = k + 1) begin
        exp_rec(D_T6, k, 8'h03, 8'h00, k + 1, nn, sc, 128 << nn, d);
        expD[D_T6 + k * (16 + (128 << nn)) + 13] = rpmf;
      end
      cmp_d88(what);
      expecti(hw_out, 0, {what, ": no host write past the image"});
    end
  endtask
  task automatic fmt_refused(input [7:0] ushd, input [7:0] nn, input integer sc, input [7:0] st0,
                             input [8*60-1:0] what);
    begin
      hwd0 = hw_d;
      arm_ids(4 * sc);
      format_cmd(ushd, nn, sc[7:0], 8'hE5);
      wait_irq(4_000_000, what);
      get_result;
      expect8(g_rs[0], st0, {what, ": ST0 = IC0"});
      expect8(g_rs[1], 8'h02, {what, ": ST1 = NW"});
      expecti(hw_d - hwd0, 0, {what, ": nothing written to the host"});
      dm_run = 0;
      cmp_d88(what);
    end
  endtask
  // READ DATA C3 H0 R N on drive 1: every byte is D
  task automatic read_fill(input [7:0] r, input [7:0] nn, input integer len, input [7:0] d,
                           input [8*60-1:0] what);
    integer k;
    begin
      arm_dma_in(len);
      data_cmd(8'h46, 8'h01, 8'h03, 8'h00, r, nn, r);
      wait_irq(800000, what);
      get_result;
      expect8(g_rs[0], 8'h01, {what, ": ST0"});
      n = 0;
      for (k = 0; k < len; k = k + 1) if (dm_bytes[k] !== d) n = n + 1;
      expecti(n, 0, {what, ": the fill byte"});
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    for (i = 0; i < 4; i = i + 1) cur_cyl[i] = 8'h00;
    build_d88;
    reset = 1; repeat (6) @(negedge clk);
    reset = 0; repeat (4) @(negedge clk);
    mount1(D_END, 1'b0);
    expecti(fdd_present, 2'b10, "setup: drive 1 present");
    expecti(fdd_wp, 2'b00, "setup: writable");

    // ---------------- F1: N3 SC8 on C1 H0 (T2), IDs C1 H0 R1..8 N3, D = E5 ----------------
    seek_to(2'd1, 8'h01);
    for (i = 0; i < 8; i = i + 1) begin
      dm_src[4*i] = 8'h01; dm_src[4*i+1] = 8'h00; dm_src[4*i+2] = i + 1; dm_src[4*i+3] = 8'h03;
    end
    hwd0 = hw_d;
    arm_ids(32);
    format_cmd(8'h01, 8'h03, 8'h08, 8'hE5);
    // DMA FORMAT reads CB alone, no busy bit: docs/probes/XAUTO2-XE10-FDW.TXT:78 `X FDW FMT74H0 ... msr=10:25209:5`.
    i = 0;
    while (dm_n < 4 && i < 2_000_000) begin @(negedge clk); i = i + 1; end
    rd8(3'd0);
    expect8(rd_val, 8'h10, "F1 DMA FORMAT data phase MSR = CB alone (FMT74H0 msr=10)");
    wait_irq(4_000_000, "F1 FORMAT");
    expect_result(8'h01, 8'h00, 8'h01, 8'h08, 8'h08, 8'h03, "F1 FORMAT N3 SC8 C1 H0");
    expecti(dm_n, 32, "F1 the 32-byte ID list was taken");
    for (i = 0; i < 8; i = i + 1) exp_rec(D_T2, i, 8'h01, 8'h00, i + 1, 8'h03, 8, 1024, 8'hE5);
    cmp_d88("F1 the track rebuilt, header and T0/T1/T3 unchanged");
    expecti(hw_out, 0, "F1 no host write past the image");
    arm_dma_in(1024);
    data_cmd(8'h46, 8'h01, 8'h01, 8'h00, 8'h05, 8'h03, 8'h05);
    wait_irq(800000, "F1 READ R5");
    get_result;
    expect8(g_rs[0], 8'h01, "F1 READ R5 ST0");
    n = 0;
    for (j = 0; j < 1024; j = j + 1) if (dm_bytes[j] !== 8'hE5) n = n + 1;
    expecti(n, 0, "F1 READ R5 returns the fill byte");

    // ---------------- F2: N2 SC15, IDs C1 H1 R = 2k+1 N2, D = 4E: a shorter track in place ----------
    for (i = 0; i < 15; i = i + 1) begin
      dm_src[4*i] = 8'h01; dm_src[4*i+1] = 8'h01; dm_src[4*i+2] = 2 * i + 1; dm_src[4*i+3] = 8'h02;
    end
    arm_ids(60);
    format_cmd(8'h01, 8'h02, 8'h0F, 8'h4E);
    wait_irq(4_000_000, "F2 FORMAT");
    expect_result(8'h01, 8'h00, 8'h01, 8'h04, 8'h0F, 8'h02, "F2 FORMAT N2 SC15 C1 H0");
    expecti(dm_n, 60, "F2 the 60-byte ID list was taken");
    for (i = 0; i < 15; i = i + 1) exp_rec(D_T2, i, 8'h01, 8'h01, 2 * i + 1, 8'h02, 15, 512, 8'h4E);
    cmp_d88("F2 the track rebuilt from the list, its old tail and every other track unchanged");
    // the ID list's H (1) is matched by READ DATA, the head is 0: fdd_d88.c searchsector_d88
    arm_dma_in(512);
    data_cmd(8'h46, 8'h01, 8'h01, 8'h01, 8'h07, 8'h02, 8'h07);
    wait_irq(800000, "F2 READ C1 H1 R7");
    get_result;
    expect8(g_rs[0], 8'h01, "F2 READ of the list's ID C1 H1 R7 N2 ST0");
    n = 0;
    for (j = 0; j < 512; j = j + 1) if (dm_bytes[j] !== 8'h4E) n = n + 1;
    expecti(n, 0, "F2 READ C1 H1 R7 returns the fill byte");
    wr8(3'd1, 8'h4A); wr8(3'd1, 8'h01);
    wait_irq(50_000_000 / 5 + 100_000, "F2 READ ID");
    get_result;
    expect8(g_rs[0], 8'h01, "F2 READ ID ST0");
    expect8(g_rs[6], 8'h02, "F2 READ ID N = the list's N");
    expect8({7'd0, g_rs[5][0]}, 8'h01, "F2 READ ID R is one of the list's (odd) R");

    // ---------------- F3: N3 SC8 on C0 H0 (T0, extent 544 bytes): refused ----------------
    seek_to(2'd1, 8'h00);
    for (i = 0; i < 32; i = i + 1) dm_src[i] = 8'h00;
    hwd0 = hw_d;
    arm_ids(32);
    format_cmd(8'h01, 8'h03, 8'h08, 8'hE5);
    wait_irq(4_000_000, "F3 FORMAT");
    get_result;
    expect8(g_rs[0], 8'h41, "F3 a track too short for the format: ST0 = IC0|us");
    expect8(g_rs[1], 8'h02, "F3 ST1 = NW");
    expecti(hw_d - hwd0, 0, "F3 nothing written to the host");
    dm_run = 0;
    cmp_d88("F3 the image is unchanged");

    // ---------------- F4: C0 H1 (T1, the last track: its extent ends at fd_size) N1 SC2: fits ----
    for (i = 0; i < 2; i = i + 1) begin
      dm_src[4*i] = 8'h00; dm_src[4*i+1] = 8'h01; dm_src[4*i+2] = 8'h11 + i; dm_src[4*i+3] = 8'h01;
    end
    arm_ids(8);
    format_cmd(8'h05, 8'h01, 8'h02, 8'hA5);
    wait_irq(4_000_000, "F4 FORMAT");
    expect_result(8'h05, 8'h00, 8'h00, 8'h02, 8'h02, 8'h01, "F4 FORMAT N1 SC2 C0 H1");
    for (i = 0; i < 2; i = i + 1) exp_rec(D_T1, i, 8'h00, 8'h01, 8'h11 + i, 8'h01, 2, 256, 8'hA5);
    cmp_d88("F4 the last track rebuilt up to fd_size");
    expecti(hw_out, 0, "F4 no host write past the image");

    // ---------------- F5: N1 SC3 on C0 H1: one record past fd_size: refused ----------------
    hwd0 = hw_d;
    arm_ids(12);
    format_cmd(8'h05, 8'h01, 8'h03, 8'hA5);
    wait_irq(4_000_000, "F5 FORMAT");
    get_result;
    expect8(g_rs[0], 8'h45, "F5 a format past the image's end: ST0 = IC0|hd|us");
    expect8(g_rs[1], 8'h02, "F5 ST1 = NW");
    expecti(hw_d - hwd0, 0, "F5 nothing written to the host");
    dm_run = 0;
    cmp_d88("F5 the image is unchanged");

    // ---------------- F6: C2 H0 has no track pointer: refused ----------------
    seek_to(2'd1, 8'h02);
    hwd0 = hw_d;
    arm_ids(8);
    format_cmd(8'h01, 8'h01, 8'h02, 8'hE5);
    wait_irq(4_000_000, "F6 FORMAT");
    get_result;
    expect8(g_rs[0], 8'h41, "F6 a track with no pointer: ST0 = IC0|us");
    expect8(g_rs[1], 8'h02, "F6 ST1 = NW");
    expecti(hw_d - hwd0, 0, "F6 nothing written to the host");
    dm_run = 0;
    cmp_d88("F6 the image is unchanged");

    // ---------------- F7: SC = 0 on C1 H0 (T2, room for one record): refused ----------------
    // NP2kai endoftrack after the first ID (fdd_d88.c:726-731) would leave a one-sector track.
    seek_to(2'd1, 8'h01);
    for (i = 0; i < 4; i = i + 1) dm_src[i] = 8'h01;
    hwd0 = hw_d;
    arm_ids(4);
    format_cmd(8'h01, 8'h03, 8'h00, 8'hE5);
    wait_irq(4_000_000, "F7 FORMAT");
    get_result;
    expect8(g_rs[0], 8'h41, "F7 SC = 0: ST0 = IC0|us");
    expect8(g_rs[1], 8'h02, "F7 ST1 = NW");
    expecti(hw_d - hwd0, 0, "F7 nothing written to the host");
    dm_run = 0;
    cmp_d88("F7 the image is unchanged");

    // ---------------- F8: N1 SC30 on C1 H0 (T2): record 16's header ends on a 512-byte block's last byte ----
    for (i = 0; i < 30; i = i + 1) begin
      dm_src[4*i] = 8'h01; dm_src[4*i+1] = 8'h00; dm_src[4*i+2] = i + 1; dm_src[4*i+3] = 8'h01;
    end
    arm_ids(120);
    format_cmd(8'h01, 8'h01, 8'h1E, 8'h6D);
    wait_irq(4_000_000, "F8 FORMAT");
    expect_result(8'h01, 8'h00, 8'h01, 8'h02, 8'h1E, 8'h01, "F8 FORMAT N1 SC30 C1 H0");
    expecti(dm_n, 120, "F8 the 120-byte ID list was taken");
    expecti((D_T2 + 16 * 272 + 15) % 512, 511, "F8 setup: record 16's header ends a block");
    for (i = 0; i < 30; i = i + 1) exp_rec(D_T2, i, 8'h01, 8'h00, i + 1, 8'h01, 30, 256, 8'h6D);
    cmp_d88("F8 the track rebuilt across the block ends, every other track unchanged");
    arm_dma_in(256);
    data_cmd(8'h46, 8'h01, 8'h01, 8'h00, 8'h11, 8'h01, 8'h11);
    wait_irq(800000, "F8 READ R17");
    get_result;
    expect8(g_rs[0], 8'h01, "F8 READ R17 ST0");
    n = 0;
    for (j = 0; j < 256; j = j + 1) if (dm_bytes[j] !== 8'h6D) n = n + 1;
    expecti(n, 0, "F8 READ R17 returns the fill byte");

    // ---------------- F9: C1 H1 (T3, whose data T5 shares) N1 SC2, room enough: refused ----------------
    for (i = 0; i < 2; i = i + 1) begin
      dm_src[4*i] = 8'h01; dm_src[4*i+1] = 8'h01; dm_src[4*i+2] = i + 1; dm_src[4*i+3] = 8'h01;
    end
    hwd0 = hw_d;
    arm_ids(8);
    format_cmd(8'h05, 8'h01, 8'h02, 8'hE5);
    wait_irq(4_000_000, "F9 FORMAT");
    get_result;
    expect8(g_rs[0], 8'h45, "F9 a track whose data another track pointer shares: ST0 = IC0|hd|us");
    expect8(g_rs[1], 8'h02, "F9 ST1 = NW");
    expecti(hw_d - hwd0, 0, "F9 nothing written to the host");
    dm_run = 0;
    cmp_d88("F9 the image is unchanged");

    // ---------------- F10: T6 (8 x 1024 with room) formatted N1 SC26: fits its extent ----------------
    seek_to(2'd1, 8'h03);
    fmt_t6(8'h01, 26, 8'h26, 8'h00, 8'h41, "F10 T6 8x1024 -> 26x256");
    read_fill(8'h1A, 8'h01, 256, 8'h26, "F10 READ R26");
    // ---------------- F11: back to N3 SC8, larger than the track's sectors, within its extent ----------------
    fmt_t6(8'h03, 8, 8'h83, 8'h00, 8'h41, "F11 T6 26x256 -> 8x1024");
    read_fill(8'h08, 8'h03, 1024, 8'h83, "F11 READ R8");
    // ---------------- F12: N2 SC20, the largest track a FORMAT writes (10560 bytes), fills the extent ---------
    fmt_t6(8'h02, 20, 8'h20, 8'h00, 8'h41, "F12 T6 -> 20x512");
    read_fill(8'h14, 8'h02, 512, 8'h20, "F12 READ R20");

    // ---------------- F13: T7 (26 x 256, no room) formatted N3 SC8: refused ----------------
    for (i = 0; i < 8; i = i + 1) begin
      dm_src[4*i] = 8'h03; dm_src[4*i+1] = 8'h01; dm_src[4*i+2] = i + 1; dm_src[4*i+3] = 8'h03;
    end
    fmt_refused(8'h05, 8'h03, 8, 8'h45, "F13 T7 without room, 26x256 -> 8x1024");

    // ---------------- F14: 2DD mode (port 0xBE bit 1 clear) on the 2HD image: refused ----------------
    wr8(3'd4, 8'h01);
    fmt_refused(8'h01, 8'h02, 8, 8'h41, "F14 a 2DD format on a 2HD D88");
    wr8(3'd4, 8'h03);
    // ---------------- F15: the 1.44 MB rate (port 0x4BE unit 1 = 1) on a type 0x20 image: refused -----------
    wr8(3'd3, 8'h31);
    fmt_refused(8'h01, 8'h02, 18, 8'h41, "F15 a 1.44 MB format on a 1.2 MB D88");
    wr8(3'd3, 8'h30);

    // ---------------- F16: type 0x21 (1.44 MB): 360 rpm refused, 300 rpm formats with rpm_flg 1 ----------------
    imgD[8'h1B] = 8'h21; expD[8'h1B] = 8'h21;
    mount1(D_END, 1'b0);
    seek_to(2'd1, 8'h03);
    fmt_refused(8'h01, 8'h03, 8, 8'h41, "F16 a 1.2 MB format on a 1.44 MB D88");
    wr8(3'd3, 8'h31);
    fmt_t6(8'h02, 18, 8'h18, 8'h01, 8'h41, "F16 T6 -> 18x512 at 300 rpm");
    read_fill(8'h12, 8'h02, 512, 8'h18, "F16 READ R18");
    wr8(3'd3, 8'h30);

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_FDD_FORMAT_D88: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_FDD_FORMAT_D88: FAIL (%0d errors)", fails);
  end

endmodule
