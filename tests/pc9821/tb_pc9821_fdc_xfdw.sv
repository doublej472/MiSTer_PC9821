`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_FDC_XFDW: The Xe10's /FDW K6.6 rows replayed on a D88 through the real pc9821_fdc, pc9821_fdd_media and pc9821_block_share: a FORMAT of cylinder 72 head 0 with the IDs R1 R2 R1 (C80 H1 R4) R5 R6 R7 R8, the writes (WRITE DELETED DATA on R6, a WRITE cut by the terminal count at 300 bytes on R7), then every read row answers the machine's result bytes and data: a READ DATA whose ID is missing sets ST2 WC when a header of another cylinder was passed; WRITE DELETED DATA leaves a deleted mark that READ DATA reports with ST2 CM and stops after, and that READ DATA with SK set skips without moving data and then ends at EOT with EN; READ DELETED DATA reads it and stops after a normal one with CM; READ DIAGNOSTIC reads the track's sectors in their order from the first, steps R, keeps ST1 ND once an ID differs from the expected one and reports the deleted mark; READ ID answers each header's own C and H; and, past the capture, WRITE DATA over a deleted sector or one recorded with a data CRC leaves a normal mark and a clean status (MAME's write of the data mark and a fresh CRC). The XE10FD rows follow on the same image (docs/probes/XE10FD-XE10-FDW.TXT, XE10FD-XE10-F2A.TXT): READ DIAGNOSTIC counts sectors from the index against EOT and reads past the track's last (XRTK_R3, XRTK_EOT12), skips and counts a deleted sector under SK (XRTK_SK) and sets DE and DD for a short N (XRTK_N2); SCAN EQUAL, LOW OR EQUAL and HIGH OR EQUAL answer SH, none or SN with C, H, R unstepped; a CPU read of the data port in a DMA transfer takes no byte (DMA_92); a SEEK or RECALIBRATE reads CB alone after its last parameter (MSRSK40, MSRRCL); an MT write reports the last sector's head in ST0 (WRTCMT0, WRTCMT1); a FORMAT answers H = 1 << N, and an FM FORMAT writes FM sectors that the FM reads find, with the deleted-mark rules of MFM (FMFMT74H1 to FMRID); a header with C = FF sets ST2 BC alone and a WRITE then moves nothing (BCRD_R9, BCWR_R9), but not for a command whose own C is FF, where only the other header's WC is set (MAME read_data_continue); and a cylinder with no format answers MA (NOIDRD78). FAIL-FIRST for each of those rows.
// EXPECTED VALUES: docs/probes/XAUTO2-XE10-FDW.TXT lines 99-134 (rows XFMT72 to XRIDS, unit 0; the probe's source is
// tools/hwprobe/xe10t/sec_fdw.inc, K6.6). `sec=eq.z.e` there counts the bytes equal to what was written, zero and
// E5; this bench writes a pattern with neither, so its rows check equality and the zero pad.

module tb_pc9821_fdc_xfdw;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  // D88 2HD: track 0 (one 256-byte sector, so the header is valid) and tracks 144, 145, 148 and 149 (C72 and C74,
  // both heads), each room for eight 1024-byte records, which the FORMAT rows rebuild in place. Track 156 (C78) is
  // absent.
  localparam integer D_T0   = 688;
  localparam integer D_T144 = D_T0 + 16 + 256;
  localparam integer D_T145 = D_T144 + 8 * 1040;
  localparam integer D_T148 = D_T145 + 8 * 1040;
  localparam integer D_T149 = D_T148 + 8 * 1040;
  localparam integer D_END  = D_T149 + 8 * 1040;
  localparam integer D_SPAN = 36864;
  localparam integer SYS_HZ = 100_000_000;   // the bench clock, #5
  localparam integer REV    = SYS_HZ / 6;

  reg [7:0] imgD [0:D_SPAN-1];
  integer i, j, n;

  task automatic put_hdr(input integer off, input [7:0] c, h, r, nn, input integer nsec, input integer size);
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
      for (i = 0; i < D_SPAN; i = i + 1) imgD[i] = 8'h00;
      imgD[8'h1B] = 8'h20;
      imgD[8'h1C] = D_END[7:0]; imgD[8'h1D] = D_END[15:8];
      put_ptr(0, D_T0); put_ptr(144, D_T144); put_ptr(145, D_T145); put_ptr(148, D_T148); put_ptr(149, D_T149);
      put_hdr(D_T0, 8'h00, 8'h00, 8'h01, 8'h01, 1, 256);
      for (i = 0; i < 8; i = i + 1) begin
        put_hdr(D_T144 + i * 1040, 8'h48, 8'h00, i + 1, 8'h03, 8, 1024);
        put_hdr(D_T145 + i * 1040, 8'h48, 8'h01, i + 1, 8'h03, 8, 1024);
        put_hdr(D_T148 + i * 1040, 8'h4A, 8'h00, i + 1, 8'h03, 8, 1024);
        put_hdr(D_T149 + i * 1040, 8'h4A, 8'h01, i + 1, 8'h03, 8, 1024);
      end
    end
  endtask

  // The written data: never 0x00 or 0xE5.
  function automatic [7:0] pat(input integer seed, input integer k);
    pat = ((k * 7 + seed * 13) % 200) + 1;
  endfunction

  // ==== DUT ====
  // the real controller, the real medium, the real shared adapter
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
  wire        fdd_sdel, fdd_scrc, fdd_ord, fdd_del;
  wire [1:0]  fdd_sierr, fdd_swc;
  wire [7:0]  fdd_hc, fdd_hh;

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

  pc9821_fdc #(.SYS_CLOCK_HZ(SYS_HZ)) fdc (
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
      .media_sdel(fdd_sdel), .media_scrc(fdd_scrc), .media_sierr(fdd_sierr),
      .media_ord(fdd_ord), .media_del(fdd_del), .media_hc(fdd_hc), .media_hh(fdd_hh), .media_swc(fdd_swc),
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
      .dout(fdd_dout), .adv(fdd_adv), .din(fdd_din), .abort(fdd_abort),
      .hdr_r(fdd_hr), .hdr_n(fdd_hn), .hdr_sects(fdd_hs),
      .sec_del(fdd_sdel), .sec_crc(fdd_scrc), .sec_ierr(fdd_sierr), .sec_wc(fdd_swc),
      .req_ord(fdd_ord), .req_del(fdd_del), .hdr_c(fdd_hc), .hdr_h(fdd_hh)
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
      if (slot != 2'd1)      v = {8'hD5, 8'h5D};
      else                   v = (base + 1 < D_SPAN) ? {imgD[base + 1], imgD[base]} : 16'h0000;
    end
  endtask

  task automatic store_word(input [1:0] slot, input [31:0] lba, input [7:0] w,
                            input [15:0] v);
    integer base;
    begin
      base = lba * 512 + w * 2;
      if (slot == 2'd1) begin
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
    #10_000_000_000;
    $fatal(1, "TB_PC9821_FDC_XFDW: watchdog timeout (no verdict reached)");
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
  realtime  t_par, t91, t81;
  reg [7:0] msr_last;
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
  task automatic wait_irq(input [8*60-1:0] what);
    begin
      n = 0;
      while (!irq && n < 2 * (SYS_HZ / 5) + 1_000_000) begin @(negedge clk); n = n + 1; end
      if (!irq) begin
        $display("  FAIL: %0s: the interrupt never came", what);
        fails = fails + 1;
      end
    end
  endtask

  task automatic arm_in(input integer bytes);
    begin
      dm_left = bytes[15:0]; dm_n = 0; dm_out = 0; dm_run = 1;
    end
  endtask
  task automatic arm_out(input integer seed, input integer bytes);
    begin
      for (j = 0; j < bytes; j = j + 1) dm_src[j] = pat(seed, j);
      dm_left = bytes[15:0]; dm_n = 0; dm_out = 1; dm_run = 1;
    end
  endtask

  // op, us|hd<<2, C, H, R, N, EOT, GPL 35, DTL FF (sec_fdw.inc NXROW)
  task automatic cmd9(input [7:0] op, input [7:0] c, input [7:0] h, input [7:0] r, input [7:0] eot);
    begin
      wr8(3'd1, op);
      wr8(3'd1, 8'h00); wr8(3'd1, c); wr8(3'd1, h); wr8(3'd1, r);
      wr8(3'd1, 8'h03); wr8(3'd1, eot); wr8(3'd1, 8'h35); wr8(3'd1, 8'hFF);
    end
  endtask

  task automatic res7(input [7:0] st0, st1, st2, c, h, r, input integer moved, input [8*40-1:0] what);
    begin
      wait_irq(what);
      get_result;
      dm_run = 0;
      expecti(g_rlen, 7, {what, ": result length"});
      expect8(g_rs[0], st0, {what, ": ST0"});
      expect8(g_rs[1], st1, {what, ": ST1"});
      expect8(g_rs[2], st2, {what, ": ST2"});
      expect8(g_rs[3], c, {what, ": C"});
      expect8(g_rs[4], h, {what, ": H"});
      expect8(g_rs[5], r, {what, ": R"});
      expect8(g_rs[6], 8'h03, {what, ": N"});
      expecti(dm_n, moved, {what, ": bytes moved"});
    end
  endtask

  // op, us|hd<<2, C, H, R, N, EOT, GPL, DTL (or STP)
  task automatic cmdx(input [7:0] op, input [7:0] hdus, input [7:0] c, input [7:0] h, input [7:0] r,
                      input [7:0] nn, input [7:0] eot, input [7:0] gpl, input [7:0] dtl);
    begin
      wr8(3'd1, op);
      wr8(3'd1, hdus); wr8(3'd1, c); wr8(3'd1, h); wr8(3'd1, r);
      wr8(3'd1, nn); wr8(3'd1, eot); wr8(3'd1, gpl); wr8(3'd1, dtl);
    end
  endtask

  task automatic resx(input [7:0] st0, st1, st2, c, h, r, nn, input integer moved, input [8*40-1:0] what);
    begin
      wait_irq(what);
      get_result;
      dm_run = 0;
      expecti(g_rlen, 7, {what, ": result length"});
      expect8(g_rs[0], st0, {what, ": ST0"});
      expect8(g_rs[1], st1, {what, ": ST1"});
      expect8(g_rs[2], st2, {what, ": ST2"});
      expect8(g_rs[3], c, {what, ": C"});
      expect8(g_rs[4], h, {what, ": H"});
      expect8(g_rs[5], r, {what, ": R"});
      expect8(g_rs[6], nn, {what, ": N"});
      expecti(dm_n, moved, {what, ": bytes moved"});
    end
  endtask

  task automatic seekc(input [7:0] cyl);
    begin
      wr8(3'd1, 8'h0F); wr8(3'd1, 8'h00); wr8(3'd1, cyl);
      wait_irq("SEEK");
      wr8(3'd1, 8'h08);
      get_result;
    end
  endtask

  // The first two bytes of each chunk of a READ DIAGNOSTIC, against the K6.6 track's physical sectors in order.
  task automatic blocks(input integer chunk, input integer cnt, input integer first, input integer skip6,
                        input [8*40-1:0] what);
    integer k, ph;
    begin
      for (k = 0; k < cnt; k = k + 1) begin
        ph = (first + k) % 8;
        if (skip6 != 0 && ph >= 5) ph = ph + 1;
        expect8(dm_bytes[chunk * k], tb_b[ph % 8], {what, ": a chunk's first byte"});
      end
    end
  endtask

  task automatic eq_count(input integer seed, input integer from, input integer cnt, input [8*40-1:0] what);
    integer bad;
    begin
      bad = 0;
      for (j = 0; j < cnt; j = j + 1) if (dm_bytes[from + j] !== pat(seed, j)) bad = bad + 1;
      expecti(bad, 0, {what, ": bytes that differ from what was written"});
    end
  endtask

  task automatic mount0(input [63:0] size);
    begin
      img_size = size; img_ro = 1'b0;
      @(negedge clk); mnt0 = 1;
      @(posedge clk);
      @(negedge clk); mnt0 = 0;
      repeat (6000) @(negedge clk);
    end
  endtask

  // the physical header order after XFMT72, as XRIDS reads it (C, H, R); tb_b the first byte of each sector's data
  reg [23:0] phys [0:7];
  reg [7:0]  tb_b [0:7];
  reg [23:0] ids [0:9];
  integer s, ok_s;

  initial begin
    build_d88;
    phys[0] = 24'h480001; phys[1] = 24'h480002; phys[2] = 24'h480001; phys[3] = 24'h500104;
    phys[4] = 24'h480005; phys[5] = 24'h480006; phys[6] = 24'h480007; phys[7] = 24'h480008;
    reset = 1; repeat (6) @(negedge clk);
    reset = 0; repeat (4) @(negedge clk);
    mount0(D_END);
    expecti(fdd_present, 2'b01, "setup: drive 0 present");
    expecti(fdd_wp, 2'b00, "setup: writable");

    wr8(3'd1, 8'h0F); wr8(3'd1, 8'h00); wr8(3'd1, 8'h48);
    wait_irq("SEEK 72");
    wr8(3'd1, 8'h08);
    get_result;

    // XFMT72 (line 100): FORMAT N3 SC8 GPL 74 D E5 with the K6.6 IDs.
    for (i = 0; i < 8; i = i + 1) begin
      dm_src[4*i] = phys[i][23:16]; dm_src[4*i+1] = phys[i][15:8];
      dm_src[4*i+2] = phys[i][7:0]; dm_src[4*i+3] = 8'h03;
    end
    dm_left = 16'd32; dm_n = 0; dm_out = 1; dm_run = 1;
    wr8(3'd1, 8'h4D); wr8(3'd1, 8'h00); wr8(3'd1, 8'h03); wr8(3'd1, 8'h08);
    wr8(3'd1, 8'h74); wr8(3'd1, 8'hE5);
    res7(8'h00, 8'h00, 8'h00, 8'h48, 8'h08, 8'h08, 32, "XFMT72");

    // The writes (lines 102-108).
    arm_out(1, 1024); cmd9(8'h45, 8'h48, 8'h00, 8'h01, 8'h01);
    res7(8'h00, 8'h00, 8'h00, 8'h49, 8'h00, 8'h01, 1024, "XW_R1");
    arm_out(2, 1024); cmd9(8'h45, 8'h50, 8'h01, 8'h04, 8'h04);
    res7(8'h00, 8'h00, 8'h00, 8'h51, 8'h01, 8'h01, 1024, "XW_C80H1R4");
    arm_out(3, 1024); cmd9(8'h49, 8'h48, 8'h00, 8'h06, 8'h06);
    res7(8'h00, 8'h00, 8'h00, 8'h49, 8'h00, 8'h01, 1024, "XWDEL_R6");
    expect8(imgD[D_T144 + 5 * 1040 + 7], 8'h10, "XWDEL_R6: the D88 record's del_flg");
    arm_out(4, 300); cmd9(8'h45, 8'h48, 8'h00, 8'h07, 8'h07);
    res7(8'h00, 8'h00, 8'h00, 8'h49, 8'h00, 8'h01, 300, "XWTC300_R7");

    // The reads (lines 110-132).
    arm_in(1024); cmd9(8'h46, 8'h48, 8'h00, 8'h01, 8'h01);
    res7(8'h00, 8'h00, 8'h00, 8'h49, 8'h00, 8'h01, 1024, "XR_R1");
    eq_count(1, 0, 1024, "XR_R1");
    arm_in(1024); cmd9(8'h46, 8'h48, 8'h00, 8'h04, 8'h04);
    res7(8'h40, 8'h04, 8'h10, 8'h48, 8'h00, 8'h04, 0, "XR_C72R4");
    arm_in(1024); cmd9(8'h46, 8'h50, 8'h01, 8'h04, 8'h04);
    res7(8'h00, 8'h00, 8'h00, 8'h51, 8'h01, 8'h01, 1024, "XR_C80H1R4");
    eq_count(2, 0, 1024, "XR_C80H1R4");
    arm_in(1024); cmd9(8'h46, 8'h48, 8'h00, 8'h06, 8'h06);
    res7(8'h00, 8'h00, 8'h40, 8'h48, 8'h00, 8'h06, 1024, "XR_R6");
    eq_count(3, 0, 1024, "XR_R6");
    arm_in(1024); cmd9(8'h66, 8'h48, 8'h00, 8'h06, 8'h06);
    res7(8'h40, 8'h80, 8'h40, 8'h48, 8'h00, 8'h06, 0, "XRSK_R6");
    arm_in(1024); cmd9(8'h4C, 8'h48, 8'h00, 8'h06, 8'h06);
    res7(8'h00, 8'h00, 8'h00, 8'h49, 8'h00, 8'h01, 1024, "XRDEL_R6");
    eq_count(3, 0, 1024, "XRDEL_R6");
    arm_in(1024); cmd9(8'h4C, 8'h48, 8'h00, 8'h05, 8'h05);
    res7(8'h00, 8'h00, 8'h40, 8'h48, 8'h00, 8'h05, 1024, "XRDEL_R5");
    arm_in(1024); cmd9(8'h46, 8'h48, 8'h00, 8'h07, 8'h07);
    res7(8'h00, 8'h00, 8'h00, 8'h49, 8'h00, 8'h01, 1024, "XR_R7");
    eq_count(4, 0, 300, "XR_R7");
    n = 0;
    for (j = 300; j < 1024; j = j + 1) if (dm_bytes[j] !== 8'h00) n = n + 1;
    expecti(n, 0, "XR_R7: bytes after the 300 written that are not 00");
    arm_in(1024); cmd9(8'h46, 8'h48, 8'h00, 8'h09, 8'h09);
    res7(8'h40, 8'h04, 8'h10, 8'h48, 8'h00, 8'h09, 0, "XR_R9");
    arm_in(8192); cmd9(8'h42, 8'h48, 8'h00, 8'h01, 8'h08);
    res7(8'h00, 8'h04, 8'h40, 8'h49, 8'h00, 8'h01, 8192, "XRTRACK");
    eq_count(1, 0, 1024, "XRTRACK first sector");

    // XRIDS (line 134): ten READ IDs walk the headers in their order, each with its own C and H.
    for (s = 0; s < 10; s = s + 1) begin
      wr8(3'd1, 8'h4A); wr8(3'd1, 8'h00);
      wait_irq("XRIDS READ ID");
      get_result;
      expect8(g_rs[0], 8'h00, "XRIDS ST0");
      expect8(g_rs[6], 8'h03, "XRIDS N");
      ids[s] = {g_rs[3], g_rs[4], g_rs[5]};
    end
    ok_s = 0;
    for (s = 0; s < 8; s = s + 1) begin
      n = 0;
      for (j = 0; j < 10; j = j + 1) if (ids[j] !== phys[(s + j) % 8]) n = n + 1;
      if (n == 0) ok_s = 1;
    end
    if (!ok_s) begin
      $display("  FAIL: XRIDS: %06x %06x %06x %06x %06x %06x %06x %06x %06x %06x is not the header order",
               ids[0], ids[1], ids[2], ids[3], ids[4], ids[5], ids[6], ids[7], ids[8], ids[9]);
      fails = fails + 1;
    end

    // ==== XE10FD /FDW and /FDC2 rows (docs/probes/XE10FD-XE10-FDW.TXT, -F2A.TXT) ====
    tb_b[0] = pat(1, 0); tb_b[1] = 8'hE5; tb_b[2] = 8'hE5; tb_b[3] = pat(2, 0);
    tb_b[4] = 8'hE5;     tb_b[5] = pat(3, 0); tb_b[6] = pat(4, 0); tb_b[7] = 8'hE5;

    // XFMT72H1: the K6.6 track's other side, C72 H1 R1-R8.
    for (i = 0; i < 8; i = i + 1) begin
      dm_src[4*i] = 8'h48; dm_src[4*i+1] = 8'h01; dm_src[4*i+2] = i + 1; dm_src[4*i+3] = 8'h03;
    end
    dm_left = 16'd32; dm_n = 0; dm_out = 1; dm_run = 1;
    wr8(3'd1, 8'h4D); wr8(3'd1, 8'h04); wr8(3'd1, 8'h03); wr8(3'd1, 8'h08);
    wr8(3'd1, 8'h74); wr8(3'd1, 8'hE5);
    resx(8'h04, 8'h00, 8'h00, 8'h48, 8'h08, 8'h08, 8'h03, 32, "XFMT72H1");

    // READ DIAGNOSTIC counts the sectors from the index against EOT, reads on past the track's last, skips a deleted
    // one under SK and counts it, and reports DE and DD for an N other than the sectors'. FAIL-FIRST: the core ended
    // at R = EOT (XRTK_R3 st0=40 st1=84 r=08 after six sectors), failed past the eighth (XRTK_EOT12 st1=04 r=09),
    // read R6 under SK, and set no DE/DD for N 2.
    arm_in(8192); cmdx(8'h42, 8'h00, 8'h48, 8'h00, 8'h03, 8'h03, 8'h08, 8'h35, 8'hFF);
    resx(8'h00, 8'h04, 8'h40, 8'h49, 8'h00, 8'h01, 8'h03, 8192, "XRTK_R3");
    blocks(1024, 8, 0, 0, "XRTK_R3");
    arm_in(12288); cmdx(8'h42, 8'h00, 8'h48, 8'h00, 8'h01, 8'h03, 8'h0C, 8'h35, 8'hFF);
    resx(8'h00, 8'h04, 8'h40, 8'h49, 8'h00, 8'h01, 8'h03, 12288, "XRTK_EOT12");
    blocks(1024, 12, 0, 0, "XRTK_EOT12");
    arm_in(8192); cmdx(8'h62, 8'h00, 8'h48, 8'h00, 8'h01, 8'h03, 8'h08, 8'h35, 8'hFF);
    resx(8'h40, 8'h84, 8'h40, 8'h48, 8'h00, 8'h08, 8'h03, 7168, "XRTK_SK");
    blocks(1024, 7, 0, 1, "XRTK_SK");
    arm_in(8192); cmdx(8'h42, 8'h00, 8'h48, 8'h00, 8'h01, 8'h02, 8'h08, 8'h35, 8'hFF);
    resx(8'h40, 8'hA4, 8'h60, 8'h48, 8'h00, 8'h08, 8'h02, 4096, "XRTK_N2");
    blocks(512, 8, 0, 0, "XRTK_N2");
    arm_in(16384); cmdx(8'hC2, 8'h00, 8'h48, 8'h00, 8'h01, 8'h03, 8'h08, 8'h35, 8'hFF);
    resx(8'h04, 8'h04, 8'h40, 8'h49, 8'h00, 8'h01, 8'h03, 16384, "XRTK_MT");
    blocks(1024, 8, 0, 0, "XRTK_MT");
    for (s = 8; s < 16; s = s + 1) expect8(dm_bytes[1024 * s], 8'hE5, "XRTK_MT: a head-1 sector's first byte");
    arm_in(1024); cmdx(8'h6C, 8'h00, 8'h48, 8'h00, 8'h05, 8'h03, 8'h06, 8'h35, 8'hFF);
    resx(8'h00, 8'h00, 8'h40, 8'h49, 8'h00, 8'h01, 8'h03, 1024, "XRDSK_R5");
    eq_count(3, 0, 1024, "XRDSK_R5 (R6's data)");

    // SCAN EQUAL, LOW OR EQUAL, HIGH OR EQUAL on R1 against its own data, then with byte 0x100 one higher (-F2A.TXT
    // SCANEQ, SCANEQ_X, SCANLE_X, SCANHE_X): ST2 SH, SN, none, SN; C, H, R not stepped. FAIL-FIRST: one byte 80.
    for (s = 0; s < 4; s = s + 1) begin
      arm_out(1, 1024);
      if (s != 0) dm_src[256] = dm_src[256] + 8'd1;
      cmdx((s == 2) ? 8'h59 : (s == 3) ? 8'h5D : 8'h51, 8'h00, 8'h48, 8'h00, 8'h01, 8'h03, 8'h01, 8'h35, 8'h01);
      resx(8'h00, 8'h00, (s == 0) ? 8'h08 : (s == 2) ? 8'h00 : 8'h04, 8'h48, 8'h00, 8'h01, 8'h03, 1024,
           (s == 0) ? "SCANEQ" : (s == 1) ? "SCANEQ_X" : (s == 2) ? "SCANLE_X" : "SCANHE_X");
    end

    // DMA_92 (-F2A.TXT): a read of the data port in mid-transfer returns the waiting byte and takes none. FAIL-FIRST:
    // the read took a byte, and the DMA's copy lost it.
    arm_in(1024); cmdx(8'h46, 8'h00, 8'h48, 8'h00, 8'h01, 8'h03, 8'h01, 8'h35, 8'hFF);
    n = 0;
    while (dm_n < 512 && n < 2_000_000) begin @(negedge clk); n = n + 1; end
    ok_s = dm_n;
    rd8(3'd1);
    if ((rd_val !== pat(1, ok_s)) && (rd_val !== pat(1, ok_s + 1)) && (rd_val !== pat(1, ok_s - 1))) begin
      $display("  FAIL: DMA_92: the data port read %02x at byte %0d, not the transfer's byte there", rd_val, ok_s);
      fails = fails + 1;
    end
    resx(8'h00, 8'h00, 8'h00, 8'h49, 8'h00, 8'h01, 8'h03, 1024, "DMA_92");
    eq_count(1, 0, 1024, "DMA_92");

    // MSRSK40, MSRRCL (-F2A.TXT): CB alone after the last parameter, then RQM with CB and the drive's busy bit, the
    // busy bit with the interrupt, idle after SENSE INTERRUPT STATUS. FAIL-FIRST: 11 after the last parameter.
    for (s = 0; s < 2; s = s + 1) begin
      if (s == 0) begin
        wr8(3'd1, 8'h0F); wr8(3'd1, 8'h00); wr8(3'd1, 8'h28);
      end else begin
        wr8(3'd1, 8'h07); wr8(3'd1, 8'h00);
      end
      t_par = $realtime;
      rd8(3'd0);
      expect8(rd_val, 8'h10, (s == 0) ? "MSRSK40: MSR after the last parameter" : "MSRRCL: MSR after the last parameter");
      // The probe's log: 10, then 91 (RQM, CB and the drive's busy bit) for 7 and 5 ARTIC ticks (MSRSK40
      // `log=091@6,081@13`, MSRRCL `log=010@6,091@13,081@18`), then 81. FAIL-FIRST: 10 went straight to 81.
      t91 = 0.0; t81 = 0.0; msr_last = 8'h10;
      n = 0;
      while (t81 == 0.0 && n < SYS_HZ / 1000) begin
        n = n + 1;
        rd8(3'd0);
        if (rd_val !== msr_last) begin
          if (rd_val === 8'h91 && msr_last === 8'h10) t91 = $realtime;
          else if (rd_val === 8'h81 && msr_last === 8'h91) t81 = $realtime;
          else begin
            $display("  FAIL: MSRSK40/MSRRCL: MSR went %02x -> %02x (the Xe10: 10, 91, 81)", msr_last, rd_val);
            fails = fails + 1;
          end
          msr_last = rd_val;
        end
      end
      if (t91 == 0.0 || t81 == 0.0) begin
        $display("  FAIL: MSRSK40/MSRRCL: no 91 phase between 10 and 81");
        fails = fails + 1;
      end else begin
        $display("  MSR 10 for %0.1f us, 91 for %0.1f us (the Xe10: 91 for 5-7 ARTIC ticks, 16-23 us)",
                 (t91 - t_par) / 1000.0, (t81 - t91) / 1000.0);
        if (t81 - t91 < 13_000.0 || t81 - t91 > 26_000.0) begin
          $display("  FAIL: MSRSK40/MSRRCL: the 91 phase is not the Xe10's length");
          fails = fails + 1;
        end
      end
      wait_irq("MSRSK40/MSRRCL");
      rd8(3'd0);
      expect8(rd_val, 8'h81, (s == 0) ? "MSRSK40: MSR with the interrupt" : "MSRRCL: MSR with the interrupt");
      wr8(3'd1, 8'h08);
      get_result;
      expect8(g_rs[0], 8'h20, "MSRSK40/MSRRCL: SENSE INTERRUPT STATUS ST0");
      expect8(g_rs[1], (s == 0) ? 8'h28 : 8'h00, "MSRSK40/MSRRCL: PCN");
      rd8(3'd0);
      expect8(rd_val, 8'h80, "MSRSK40/MSRRCL: MSR after SENSE INTERRUPT STATUS");
    end

    // Cylinder 74 (FDW.TXT WRTCMT0 to NOIDRD78).
    seekc(8'h4A);
    // An MT write reports the head of its last sector in ST0. FAIL-FIRST: WRTCMT0 st0=04, WRTCMT1 st0=00.
    arm_out(8'h41, 2048); cmdx(8'hC5, 8'h00, 8'h4A, 8'h00, 8'h07, 8'h03, 8'h08, 8'h35, 8'hFF);
    resx(8'h00, 8'h00, 8'h00, 8'h4A, 8'h01, 8'h01, 8'h03, 2048, "WRTCMT0");
    arm_out(8'h42, 10240); cmdx(8'hC5, 8'h00, 8'h4A, 8'h00, 8'h07, 8'h03, 8'h08, 8'h35, 8'hFF);
    resx(8'h04, 8'h00, 8'h00, 8'h4B, 8'h00, 8'h01, 8'h03, 10240, "WRTCMT1");
    arm_out(8'h43, 11264); cmdx(8'hC5, 8'h00, 8'h4A, 8'h00, 8'h07, 8'h03, 8'h08, 8'h35, 8'hFF);
    resx(8'h44, 8'h80, 8'h00, 8'h4A, 8'h01, 8'h08, 8'h03, 10240, "WREOTMT");

    // FM: FORMAT C74 H1 N0 SC 26, then deleted and normal writes and the reads. A FORMAT answers H = 1 << N.
    // FAIL-FIRST: H = SC, and the D88 track's sectors were MFM, so every FM read failed (FMR_R5 st0=44 st1=04).
    for (i = 0; i < 26; i = i + 1) begin
      dm_src[4*i] = 8'h4A; dm_src[4*i+1] = 8'h01; dm_src[4*i+2] = i + 1; dm_src[4*i+3] = 8'h00;
    end
    dm_left = 16'd104; dm_n = 0; dm_out = 1; dm_run = 1;
    wr8(3'd1, 8'h0D); wr8(3'd1, 8'h04); wr8(3'd1, 8'h00); wr8(3'd1, 8'h1A);
    wr8(3'd1, 8'h1B); wr8(3'd1, 8'hE5);
    resx(8'h04, 8'h00, 8'h00, 8'h4A, 8'h01, 8'h1A, 8'h00, 104, "FMFMT74H1");
    arm_out(8'h51, 128); cmdx(8'h09, 8'h04, 8'h4A, 8'h01, 8'h05, 8'h00, 8'h05, 8'h07, 8'h80);
    resx(8'h04, 8'h00, 8'h00, 8'h4B, 8'h01, 8'h01, 8'h00, 128, "FMWDEL_R5");
    arm_out(8'h52, 128); cmdx(8'h05, 8'h04, 8'h4A, 8'h01, 8'h06, 8'h00, 8'h06, 8'h07, 8'h80);
    resx(8'h04, 8'h00, 8'h00, 8'h4B, 8'h01, 8'h01, 8'h00, 128, "FMW_R6");
    arm_in(128); cmdx(8'h06, 8'h04, 8'h4A, 8'h01, 8'h05, 8'h00, 8'h05, 8'h07, 8'h80);
    resx(8'h04, 8'h00, 8'h40, 8'h4A, 8'h01, 8'h05, 8'h00, 128, "FMR_R5");
    eq_count(8'h51, 0, 128, "FMR_R5");
    arm_in(128); cmdx(8'h26, 8'h04, 8'h4A, 8'h01, 8'h05, 8'h00, 8'h05, 8'h07, 8'h80);
    resx(8'h44, 8'h80, 8'h40, 8'h4A, 8'h01, 8'h05, 8'h00, 0, "FMRSK_R5");
    arm_in(128); cmdx(8'h0C, 8'h04, 8'h4A, 8'h01, 8'h05, 8'h00, 8'h05, 8'h07, 8'h80);
    resx(8'h04, 8'h00, 8'h00, 8'h4B, 8'h01, 8'h01, 8'h00, 128, "FMRDEL_R5");
    eq_count(8'h51, 0, 128, "FMRDEL_R5");
    arm_in(128); cmdx(8'h0C, 8'h04, 8'h4A, 8'h01, 8'h06, 8'h00, 8'h06, 8'h07, 8'h80);
    resx(8'h04, 8'h00, 8'h40, 8'h4A, 8'h01, 8'h06, 8'h00, 128, "FMRDEL_R6");
    eq_count(8'h52, 0, 128, "FMRDEL_R6");
    wr8(3'd1, 8'h0A); wr8(3'd1, 8'h04);
    wait_irq("FMRID");
    get_result;
    expect8(g_rs[0], 8'h04, "FMRID: ST0");
    expect8(g_rs[1], 8'h00, "FMRID: ST1");
    expect8(g_rs[3], 8'h4A, "FMRID: C");
    expect8(g_rs[6], 8'h00, "FMRID: N");

    // A header with C = FF sets ST2 BC alone, for a WRITE DATA too, which moves nothing. FAIL-FIRST: BCRD_R9
    // st2=12, BCWR_R9 st2=00 with the 1024 bytes taken.
    dm_src[0] = 8'hFF; dm_src[1] = 8'h01; dm_src[2] = 8'h01; dm_src[3] = 8'h03;
    dm_src[4] = 8'h4A; dm_src[5] = 8'h01; dm_src[6] = 8'h02; dm_src[7] = 8'h03;
    dm_left = 16'd8; dm_n = 0; dm_out = 1; dm_run = 1;
    wr8(3'd1, 8'h4D); wr8(3'd1, 8'h04); wr8(3'd1, 8'h03); wr8(3'd1, 8'h02);
    wr8(3'd1, 8'h74); wr8(3'd1, 8'hE5);
    resx(8'h04, 8'h00, 8'h00, 8'h4A, 8'h08, 8'h02, 8'h03, 8, "BCFMT74H1");
    arm_in(1024); cmdx(8'h46, 8'h04, 8'h4A, 8'h01, 8'h09, 8'h03, 8'h09, 8'h35, 8'hFF);
    resx(8'h44, 8'h04, 8'h02, 8'h4A, 8'h01, 8'h09, 8'h03, 0, "BCRD_R9");
    arm_out(8'h61, 1024); cmdx(8'h45, 8'h04, 8'h4A, 8'h01, 8'h09, 8'h03, 8'h09, 8'h35, 8'hFF);
    resx(8'h44, 8'h04, 8'h02, 8'h4A, 8'h01, 8'h09, 8'h03, 0, "BCWR_R9");
    // A command whose own C is FF: the FF header matches it and sets no BC; the 4A header differs and sets WC (MAME
    // upd765.cpp read_data_continue `if(cur_live.idbuf[0] != command[2])`; no capture). FAIL-FIRST: st2=12.
    arm_in(1024); cmdx(8'h46, 8'h04, 8'hFF, 8'h01, 8'h09, 8'h03, 8'h09, 8'h35, 8'hFF);
    resx(8'h44, 8'h04, 8'h10, 8'hFF, 8'h01, 8'h09, 8'h03, 0, "BCRD_CFF");

    // A READ DATA on a cylinder with no format answers ST1 MA. FAIL-FIRST: ND (st1=04).
    seekc(8'h4E);
    arm_in(1024); cmdx(8'h46, 8'h00, 8'h4E, 8'h00, 8'h01, 8'h03, 8'h01, 8'h35, 8'hFF);
    resx(8'h40, 8'h01, 8'h00, 8'h4E, 8'h00, 8'h01, 8'h03, 0, "NOIDRD78");
    seekc(8'h48);

    // Beyond the capture: a write puts a normal mark and a fresh data CRC (MAME upd765.cpp WRITE_SECTOR_DATA
    // `live_write_mfm(command[0] & 0x08 ? 0xf8 : 0xfb);`, then `live_write_mfm(cur_live.crc >> 8);`).
    arm_out(5, 1024); cmd9(8'h45, 8'h48, 8'h00, 8'h06, 8'h06);
    res7(8'h00, 8'h00, 8'h00, 8'h49, 8'h00, 8'h01, 1024, "W1 WRITE DATA over the deleted R6");
    expect8(imgD[D_T144 + 5 * 1040 + 7], 8'h00, "W1: the D88 record's del_flg");
    arm_in(1024); cmd9(8'h46, 8'h48, 8'h00, 8'h06, 8'h06);
    res7(8'h00, 8'h00, 8'h00, 8'h49, 8'h00, 8'h01, 1024, "W1 READ DATA R6, no CM");
    eq_count(5, 0, 1024, "W1 READ DATA R6");
    imgD[D_T144 + 7 * 1040 + 8] = 8'hB0;
    arm_in(1024); cmd9(8'h46, 8'h48, 8'h00, 8'h08, 8'h08);
    res7(8'h40, 8'h20, 8'h20, 8'h48, 8'h00, 8'h08, 1024, "W2 READ DATA R8 recorded with a data CRC");
    arm_out(6, 1024); cmd9(8'h45, 8'h48, 8'h00, 8'h08, 8'h08);
    res7(8'h00, 8'h00, 8'h00, 8'h49, 8'h00, 8'h01, 1024, "W2 WRITE DATA R8");
    expect8(imgD[D_T144 + 7 * 1040 + 8], 8'h00, "W2: the D88 record's status");
    arm_in(1024); cmd9(8'h46, 8'h48, 8'h00, 8'h08, 8'h08);
    res7(8'h00, 8'h00, 8'h00, 8'h49, 8'h00, 8'h01, 1024, "W2 READ DATA R8 after the write");
    eq_count(6, 0, 1024, "W2 READ DATA R8");

    // W3: a D88 write must not patch del_flg/status or match a sector header whose FM/MFM density
    // differs from the command's MF bit (hb6=1 FM vs cmd 0x45 MFM). FAIL-FIRST: m_hit overwrites byte 7/8
    // and ST_SCAN matches the FM sector and writes 1024 bytes instead of answering ST1 ND.
    imgD[D_T144 + 7 * 1040 + 6] = 8'h40;
    imgD[D_T144 + 7 * 1040 + 7] = 8'h10;
    imgD[D_T144 + 7 * 1040 + 8] = 8'hB0;
    arm_out(6, 1024); cmd9(8'h45, 8'h48, 8'h00, 8'h08, 8'h08);
    res7(8'h40, 8'h04, 8'h10, 8'h48, 8'h00, 8'h08, 0, "W3 MFM WRITE DATA against FM R8");
    expect8(imgD[D_T144 + 7 * 1040 + 7], 8'h10, "W3: FM header del_flg untouched by MFM write");
    expect8(imgD[D_T144 + 7 * 1040 + 8], 8'hB0, "W3: FM header status untouched by MFM write");

    // SPECIFY + SEEK ladder from docs/probes/XAUTO-XE10-FDW.TXT:36-56 (s=C1/AF/DF, 0->1->0->10->0->40->0):
    // every SEEK reports MSR=0x10 after its parameter, completes with ST0=0x20 and exact PCN (01/00/0A/00/28/00),
    // and completes strictly faster than the real Xe10's 40-track seek (art=50638 = 164.8 ms at s=C1, :41).
    begin : xauto_fdw_seek_ladder
      reg [7:0] srt_tbl [0:2];
      reg [7:0] cyl_tbl [0:5];
      integer   si, ci;
      realtime  t_seek0, dt_seek;
      srt_tbl[0] = 8'hC1; srt_tbl[1] = 8'hAF; srt_tbl[2] = 8'hDF;
      cyl_tbl[0] = 8'h01; cyl_tbl[1] = 8'h00; cyl_tbl[2] = 8'h0A;
      cyl_tbl[3] = 8'h00; cyl_tbl[4] = 8'h28; cyl_tbl[5] = 8'h00;
      for (si = 0; si < 3; si = si + 1) begin
        wr8(3'd1, 8'h03); wr8(3'd1, srt_tbl[si]); wr8(3'd1, 8'h02); // SPECIFY (DMA)
        wr8(3'd1, 8'h07); wr8(3'd1, 8'h00);                         // RECALIBRATE
        wait_irq("XAUTO-FDW RECAL");
        wr8(3'd1, 8'h08); get_result;
        expect8(g_rs[0], 8'h20, "XAUTO-FDW RECAL ST0");
        expect8(g_rs[1], 8'h00, "XAUTO-FDW RECAL PCN");
        for (ci = 0; ci < 6; ci = ci + 1) begin
          t_seek0 = $realtime;
          wr8(3'd1, 8'h0F); wr8(3'd1, 8'h00); wr8(3'd1, cyl_tbl[ci]);
          rd8(3'd0);
          expect8(rd_val, 8'h10, "XAUTO-FDW SEEK MSR after parameter");
          wait_irq("XAUTO-FDW SEEK");
          dt_seek = $realtime - t_seek0;
          wr8(3'd1, 8'h08); get_result;
          expect8(g_rs[0], 8'h20, "XAUTO-FDW SEEK ST0");
          expect8(g_rs[1], cyl_tbl[ci], "XAUTO-FDW SEEK PCN");
          if (si == 0 && ci == 4 && dt_seek >= 164_800_000.0) begin
            $display("  FAIL: XAUTO-FDW s=C1 0->40 seek took %.1f ms, slower than Xe10's 164.8 ms (art=50638)",
                     dt_seek / 1_000_000.0);
            fails = fails + 1;
          end
        end
      end
    end

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_FDC_XFDW: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_FDC_XFDW: FAIL (%0d errors)", fails);
  end

endmodule
