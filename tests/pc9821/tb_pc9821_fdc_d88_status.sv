`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_FDC_D88_STATUS: A D88 sector's recorded status reaches the controller's answer as MAME's uPD765 gives it for such a sector: a data CRC (stat 0xB0) moves the sector and ends the read with ST0 IC=01, ST1 DE and ST2 DD, R not stepped, also at a terminal count; an ID CRC (0xA0) ends at once with ST1 DE and moves nothing; no data (0xC0) answers ST1 ND and no ID mark (0xE0) ST1 MA, both after the two-index search; no data mark (0xF0) answers ST1 MA and ST2 MD; a deleted mark (del_flg, or stat 0x10) met by READ DATA, or a normal one met by READ DELETED DATA, sets ST2 CM and ends after that sector with SK clear, and is skipped unread with SK set, the command going on to the next sector or ending at EOT with EN; READ DELETED DATA ends at an ID CRC with no CM; READ DIAGNOSTIC reads the track's sectors in their order from the first whatever R says, with ST1 ND once an ID differs from the expected one, and reads on past a data CRC (DE, DD), an ID CRC (DE) and a deleted mark (CM) with SK clear, which SK set skips unread and counts (docs/probes/XE10FD-XE10-FDW.TXT `XRTK_SK`); and the next command's answer carries none of it.
// EXPECTED VALUES. MAME src/devices/machine/upd765.cpp read_data_continue: SCAN_ID `if(cur_live.crc) { fi.st0 |=
// ST0_FAIL; st1 |= ST1_DE;` (no data); SECTOR_READ `st1 |= ST1_DE; st2 |= ST2_DD;` then COMMAND_DONE before the
// R step, and `if ((st2 & ST2_CM) && !(command[0] & 0x20))` ends there; SEARCH_ADDRESS_MARK_DATA sets ST2_CM for
// 0xF8 under READ DATA or 0xFB under READ DELETED DATA, SEARCH_ADDRESS_MARK_DATA_FAILED `st1 |= ST1_MA; st2 |=
// ST2_MD;`; read_track_continue SCAN_ID `if(cur_live.crc) { st1 |= ST1_DE; }` then SEARCH_ADDRESS_MARK_DATA, and
// SECTOR_READ sets DE/DD and goes on, with no CM stop; READ_DATA_BLOCK_HEADER `((command[0] & 0x08) == 0 &&
// cur_live.data_reg == 0xf8)` gives READ DIAGNOSTIC (02) ST2_CM on a deleted mark. Where the Xe10 differs from MAME it
// wins: SK set skips the sector unread (docs/probes/XAUTO2-XE10-FDW.TXT:122 `XRSK_R6 ... st0=40 st1=80 st2=40 ... r=06
// dmacnt=03FF`), and READ DIAGNOSTIC steps R and keeps ND (:132 `XRTRACK ... st1=04 st2=40 c=49 h=00 r=01`). Bits: upd765.h ST0_FAIL 0x40, ST1_MA 0x01,
// ST1_ND 0x04, ST1_DE 0x20, ST2_MD 0x01, ST2_DD 0x20, ST2_CM 0x40. The D88 fields: NP2kai fdd/d88head.h:27-28;
// stat is the BIOS answer to the dumper's read (bios/bios1b.c:521 `ret_ah = fddlasterror`): 0x10 deleted, 0xA0 ID
// CRC, 0xB0 data CRC, 0xC0 no data, 0xE0 no address mark, 0xF0 no data mark.

`define IMGMAX 65536

module tb_pc9821_fdc_d88_status;
  // the controller-medium seam: READ DIAGNOSTIC order, the written mark, the ID's C/H, ST2 WC/BC
  wire        fx_ord, fx_del;
  wire [7:0]  fx_hc, fx_hh;
  wire [1:0]  fx_swc;

  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;

  // One 2HD track, C0 H0, eight 256-byte MFM sectors whose header says del_flg / stat.
  localparam integer A_T0 = 688;
  localparam integer A_BYTES = A_T0 + 8 * (16 + 256);
  localparam integer B_BYTES = 0;
  localparam integer REV = 50_000_000 / 6;

  reg [7:0] imgA [0:`IMGMAX-1];
  reg [7:0] imgB [0:`IMGMAX-1];
  reg [7:0] imgC [0:`IMGMAX-1];

  function automatic [7:0] ps(input integer r, input integer j);
    ps = (r * 29 + j * 5 + 3) & 8'hFF;
  endfunction

  reg [7:0] s_del [1:8];
  reg [7:0] s_st  [1:8];
  task automatic build_image;
    integer j, r, off;
    begin
      for (j = 0; j < `IMGMAX; j = j + 1) begin imgA[j] = 8'h00; imgB[j] = 8'h00; imgC[j] = 8'h00; end
      imgA[8'h1B] = 8'h20;
      imgA[8'h1C] = A_BYTES[7:0];   imgA[8'h1D] = A_BYTES[15:8];
      imgA[8'h1E] = A_BYTES[23:16]; imgA[8'h1F] = A_BYTES[31:24];
      imgA[8'h20] = A_T0[7:0]; imgA[8'h21] = A_T0[15:8];
      s_del[1] = 8'h00; s_st[1] = 8'h00;
      s_del[2] = 8'h00; s_st[2] = 8'hB0;
      s_del[3] = 8'h10; s_st[3] = 8'h00;
      s_del[4] = 8'h00; s_st[4] = 8'hA0;
      s_del[5] = 8'h00; s_st[5] = 8'hC0;
      s_del[6] = 8'h00; s_st[6] = 8'hE0;
      s_del[7] = 8'h00; s_st[7] = 8'hF0;
      s_del[8] = 8'h00; s_st[8] = 8'h10;
      for (r = 1; r <= 8; r = r + 1) begin
        off = A_T0 + (r - 1) * (16 + 256);
        imgA[off+0] = 8'h00; imgA[off+1] = 8'h00; imgA[off+2] = r[7:0]; imgA[off+3] = 8'h01;
        imgA[off+4] = 8'h08; imgA[off+5] = 8'h00; imgA[off+6] = 8'h00;
        imgA[off+7] = s_del[r]; imgA[off+8] = s_st[r];
        imgA[off+14] = 8'h00; imgA[off+15] = 8'h01;
        for (j = 0; j < 256; j = j + 1) imgA[off + 16 + j] = ps(r, j);
      end
    end
  endtask

  localparam integer C_BYTES = 1261568;
  function automatic [7:0] praw(input integer off);
    praw = (off * 3 + 7) & 8'hFF;
  endfunction
  // ==== DUT ====
  reg        cs = 0, wr = 0, rd = 0;
  reg  [2:0] addr = 0;
  reg  [7:0] din = 0;
  wire [7:0] dout;
  wire       irq;

  wire [1:0]  fdd_present;
  wire [1:0]  fdd_wp;
  wire        fdd_req, fdd_req_hdr, fdd_adv;
  wire [1:0]  fdd_unit;
  wire [7:0]  fdd_c, fdd_h, fdd_r, fdd_n, fdd_idx;
  wire [7:0] fdd_tc;
  wire       fdd_hd;
  wire       fdd_mf;
  wire       fdd_2hd;
  wire       fdd_rpm;
  wire        fdd_ready, fdd_rdy, fdd_hdrv, fdd_err;
  wire [7:0]  fdd_dout, fdd_hr, fdd_hn, fdd_hs;
  wire        fdd_sdel, fdd_scrc, fdd_abort;
  wire [1:0]  fdd_sierr;

  wire        blk_rd, blk_busy, blk_done, blk_error, blk_slot;
  wire [15:0] blk_lba;
  wire        blk_fill_we;
  wire [ 7:0] blk_fill_addr;
  wire [15:0] blk_fill_data;
  wire [31:0] dbg_hps_cycles;

  wire        dma_drq;
  reg         dma_dack = 0, dma_stb = 0, dma_tc = 0;
  wire [7:0]  dma_dout;

  pc9821_fdc #(.SYS_CLOCK_HZ(50_000_000)) fdc (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr),
      .wr(wr), .rd(rd), .din(din), .dout(dout), .irq(irq),
      .media_present({2'b00, fdd_present}), .writeprotect({2'b00, fdd_wp}),
      .media_chg(4'd0), .frame_tick(1'b0),
      .media_req(fdd_req), .media_req_hdr(fdd_req_hdr), .media_unit(fdd_unit),
      .media_c(fdd_c), .media_h(fdd_h), .media_tc(fdd_tc), .media_hd(fdd_hd), .media_mf(fdd_mf), .media_2hd(fdd_2hd), .media_rpm(fdd_rpm), .media_r(fdd_r), .media_n(fdd_n),
      .media_idx(fdd_idx),
      .media_ready(fdd_ready), .media_rdy(fdd_rdy), .media_hdrv(fdd_hdrv),
      .media_err(fdd_err), .media_dout(fdd_dout),
      .media_hr(fdd_hr), .media_hn(fdd_hn), .media_hs(fdd_hs),
      .media_sdel(fdd_sdel), .media_scrc(fdd_scrc), .media_sierr(fdd_sierr),
      .media_ord(fx_ord), .media_del(fx_del), .media_hc(fx_hc), .media_hh(fx_hh), .media_swc(fx_swc),
      .media_adv(fdd_adv), .media_abort(fdd_abort),
      .dma_drq(dma_drq), .dma_dack(dma_dack), .dma_stb(dma_stb), .dma_tc(dma_tc),
      .dma_dout(dma_dout)
  );

  reg        mnt0 = 0, mnt1 = 0;
  reg [63:0] img_size = 0;

  pc9821_fdd_media media (
      .clk(clk), .reset(reset),
      .img_mounted(mnt0), .img_size(img_size), .img_readonly(1'b1),
      .img1_mounted(mnt1), .img1_size(img_size),
      .blk_req_rd(blk_rd), .blk_req_lba(blk_lba), .blk_slot(blk_slot),
      .blk_done(blk_done), .blk_err(blk_error), .blk_busy(blk_busy),
      .blk_fill_we(blk_fill_we), .blk_fill_addr(blk_fill_addr),
      .blk_fill_data(blk_fill_data),
      .present(fdd_present), .writeprotect(fdd_wp),
      .req(fdd_req), .req_hdr(fdd_req_hdr), .unit(fdd_unit),
      .req_c(fdd_c), .req_h(fdd_h), .req_tc(fdd_tc), .req_hd(fdd_hd), .req_mf(fdd_mf), .req_2hd(fdd_2hd), .req_rpm(fdd_rpm), .req_r(fdd_r), .req_n(fdd_n), .req_idx(fdd_idx),
      .ready(fdd_ready), .rdy(fdd_rdy), .hdrv(fdd_hdrv), .err(fdd_err),
      .dout(fdd_dout), .req_ord(fx_ord), .req_del(fx_del), .hdr_c(fx_hc), .hdr_h(fx_hh), .sec_wc(fx_swc),
      .adv(fdd_adv), .abort(fdd_abort),
      .hdr_r(fdd_hr), .hdr_n(fdd_hn), .hdr_sects(fdd_hs),
      .sec_del(fdd_sdel), .sec_crc(fdd_scrc), .sec_ierr(fdd_sierr)
  );

  reg        sd_ack_b = 0, sd_ack_c = 0, sd_buff_wr = 0;
  reg [12:0] sd_buff_addr = 0;
  reg [15:0] sd_buff_dout = 0;
  wire [31:0] sd_lba_b, sd_lba_c;
  wire [ 5:0] sd_blk_cnt_b, sd_blk_cnt_c;
  wire        sd_rd_b, sd_wr_b, sd_rd_c, sd_wr_c;
  wire [15:0] sd_buff_din_b, sd_buff_din_c;

  pc9821_block_share share (

      .clk(clk), .rst_n(!reset),
      .a_img_mounted(1'b0), .a_img_readonly(1'b1), .a_img_size(64'd0),
      .a_mounted(), .a_readonly(), .a_capacity(),
      .a_req_read(1'b0), .a_req_write(1'b0), .a_req_lba(32'd0),
      .a_req_done(), .a_req_error(), .a_busy(),
      .a_buf_we(), .a_buf_addr(), .a_buf_data(),
      .a_buf_rd_addr(), .a_buf_rd_data(16'd0),
      .a_sd_lba(), .a_sd_blk_cnt(), .a_sd_rd(), .a_sd_wr(), .a_sd_ack(1'b0),
      .a_sd_buff_din(),
      .b_img_mounted(mnt0), .b_img_readonly(1'b1), .b_img_size(img_size),
      .b_req_read(blk_rd), .b_req_lba(blk_lba), .b_req_slot(blk_slot),
      .b_req_done(blk_done), .b_req_error(blk_error), .b_busy(blk_busy),
      .b_buf_we(blk_fill_we), .b_buf_addr(blk_fill_addr), .b_buf_data(blk_fill_data),
      .b_sd_lba(sd_lba_b), .b_sd_blk_cnt(sd_blk_cnt_b),
      .b_sd_rd(sd_rd_b), .b_sd_wr(sd_wr_b),
      .b_sd_ack(sd_ack_b), .b_sd_buff_din(sd_buff_din_b),
      .c_img_mounted(mnt1), .c_img_readonly(1'b1), .c_img_size(img_size),
      .c_sd_lba(sd_lba_c), .c_sd_blk_cnt(sd_blk_cnt_c),
      .c_sd_rd(sd_rd_c), .c_sd_wr(sd_wr_c),
      .c_sd_ack(sd_ack_c), .c_sd_buff_din(sd_buff_din_c),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
      .dbg_hps_cycles(dbg_hps_cycles)
  );

  reg c_is_raw = 0;

  reg [12:0] widx, wtotal;
  reg [15:0] hword_q;
  reg [31:0] hlba;
  reg        hbusy, hlast;
  reg  [1:0] hwhich;

  task automatic word_for(input [1:0] which, input [31:0] lba, input [7:0] w,
                          output [15:0] v);
    integer base;
    begin
      base = lba * 512 + w * 2;
      if (which == 2'd0)      v = {imgA[base + 1], imgA[base]};
      else if (which == 2'd1) v = {imgB[base + 1], imgB[base]};
      else                    v = {praw(base + 1), praw(base)};
    end
  endtask

  always @(posedge clk) begin
    if (reset) begin
      sd_ack_b <= 1'b0; sd_ack_c <= 1'b0; sd_buff_wr <= 1'b0;
      hbusy <= 1'b0; hlast <= 1'b0; widx <= 13'd0; hwhich <= 2'd0;
    end else if (!hbusy) begin
      sd_buff_wr <= 1'b0;
      if (sd_rd_b) begin
        hbusy    <= 1'b1;
        sd_ack_b <= 1'b1;
        widx     <= 13'd0;
        hlba     <= sd_lba_b;
        hwhich   <= 2'd0;
        wtotal   <= ({7'd0, sd_blk_cnt_b} + 13'd1) * 13'd256 - 13'd1;
      end else if (sd_rd_c) begin
        hbusy    <= 1'b1;
        sd_ack_c <= 1'b1;
        widx     <= 13'd0;
        hlba     <= sd_lba_c;
        hwhich   <= c_is_raw ? 2'd2 : 2'd1;
        wtotal   <= ({7'd0, sd_blk_cnt_c} + 13'd1) * 13'd256 - 13'd1;
      end
    end else begin
      sd_buff_wr   <= 1'b1;
      sd_buff_addr <= widx;
      word_for(hwhich, hlba + {19'd0, widx[12:8]}, widx[7:0], hword_q);
      sd_buff_dout <= hword_q;
      if (hlast) begin
        hbusy      <= 1'b0;
        sd_ack_b   <= 1'b0;
        sd_ack_c   <= 1'b0;
        sd_buff_wr <= 1'b0;
        hlast      <= 1'b0;
      end else if (widx == wtotal) begin
        hlast <= 1'b1;
      end else begin
        widx <= widx + 13'd1;
      end
    end
  end

  reg [15:0] dm_left;
  reg        dm_run;
  integer    dm_n;
  reg  [7:0] dm_bytes [0:8191];

  reg armed;
  always @(posedge clk) begin
    dma_dack <= 1'b0;
    dma_stb  <= 1'b0;
    dma_tc   <= 1'b0;
    if (reset) begin
      dm_left <= 16'd0; dm_run <= 1'b0; dm_n = 0; armed <= 1'b0;
    end else if (armed) begin
      if (dm_n < 8192) dm_bytes[dm_n] = dma_dout;
      dm_n     = dm_n + 1;
      dm_left <= dm_left - 16'd1;
      if (dm_left == 16'd1) dm_run <= 1'b0;
      armed <= 1'b0;
    end else if (dm_run && dma_drq && (dm_left != 16'd0)) begin
      dma_dack <= 1'b1;
      dma_stb  <= 1'b1;
      dma_tc   <= (dm_left == 16'd1);
      armed    <= 1'b1;
    end
  end


  // ==== CHECKS ====
  integer fails = 0;
  integer i, n;
  initial begin
    #20_000_000_000;
    $fatal(1, "TB_PC9821_FDC_D88_STATUS: watchdog timeout (no verdict reached)");
  end

  task automatic expect8(input [7:0] got, input [7:0] want, input [8*96-1:0] what);
    begin
      if (got !== want) begin
        $display("  FAIL: %0s: got %02x, expected %02x", what, got, want);
        fails = fails + 1;
      end
    end
  endtask

  task automatic expecti(input integer got, input integer want, input [8*96-1:0] what);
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

  reg [7:0] g_rs [0:6];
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

  localparam integer ND_WAIT = 2 * (50_000_000 / 5) + 100_000;
  task automatic wait_irq(input integer maxc);
    begin
      n = 0;
      while (!irq && n < maxc) begin @(negedge clk); n = n + 1; end
      if (!irq) begin
        $display("  FAIL: interrupt never came");
        fails = fails + 1;
      end
    end
  endtask

  task automatic arm_dma(input integer bytes);
    begin
      dm_left = bytes[15:0]; dm_n = 0; dm_run = 1;
    end
  endtask

  task automatic mount0(input [63:0] size);
    begin
      img_size = size;
      @(negedge clk); mnt0 = 1;
      @(posedge clk);
      @(negedge clk); mnt0 = 0;
      repeat (4000) @(negedge clk);
    end
  endtask



  // op, then us|hd<<2, C, H, R, N, EOT, GPL, DTL.
  task automatic rdc(input [7:0] op, input [7:0] r, input [7:0] eot, input integer dma,
                    input [7:0] st0, input [7:0] st1, input [7:0] st2, input [7:0] r_end,
                    input integer moved, input [7:0] r_data, input [8*64-1:0] what);
    integer k, bad;
    begin
      arm_dma(dma);
      wr8(3'd1, op);
      wr8(3'd1, 8'h00); wr8(3'd1, 8'h00); wr8(3'd1, 8'h00); wr8(3'd1, r);
      wr8(3'd1, 8'h01); wr8(3'd1, eot); wr8(3'd1, 8'h1B); wr8(3'd1, 8'hFF);
      wait_irq(ND_WAIT);
      get_result;
      expecti(g_rlen, 7, {what, ": result length"});
      expect8(g_rs[0], st0, {what, ": ST0"});
      expect8(g_rs[1], st1, {what, ": ST1"});
      expect8(g_rs[2], st2, {what, ": ST2"});
      expect8(g_rs[5], r_end, {what, ": R"});
      expecti(dm_n, moved, {what, ": bytes moved"});
      bad = 0;
      for (k = 0; k < moved && k < 8192; k = k + 1)
        if (dm_bytes[k] !== ps(r_data + k / 256 + ((op == 8'h62) && (k >= 512) ? 1 : 0), k % 256)) bad = bad + 1;
      if (bad != 0) begin
        $display("  FAIL: %0s: %0d bytes are not the sectors' own", what, bad);
        fails = fails + 1;
      end
    end
  endtask

  integer t_irq;
  initial begin
    build_image;
    reset = 1; repeat (6) @(negedge clk);
    reset = 0; repeat (4) @(negedge clk);
    mount0(A_BYTES);
    expecti(fdd_present[0], 1, "the D88 is mounted");

    //  op     R      EOT    DMA   ST0    ST1    ST2    R end  moved first R
    rdc(8'h46, 8'h01, 8'h01, 256,  8'h00, 8'h00, 8'h00, 8'h01, 256, 8'h01, "S1 a clean sector");
    rdc(8'h46, 8'h02, 8'h08, 256,  8'h40, 8'h20, 8'h20, 8'h02, 256, 8'h02, "S2 data CRC, terminal count on its last byte");
    rdc(8'h46, 8'h02, 8'h08, 1024, 8'h40, 8'h20, 8'h20, 8'h02, 256, 8'h02, "S3 data CRC ends a multi-sector read");
    rdc(8'h46, 8'h01, 8'h08, 1024, 8'h40, 8'h20, 8'h20, 8'h02, 512, 8'h01, "S4 a clean sector, then the data CRC");
    rdc(8'h46, 8'h02, 8'h08, 100,  8'h40, 8'h20, 8'h20, 8'h02, 100, 8'h02, "S5 data CRC, terminal count inside it");
    rdc(8'h46, 8'h03, 8'h08, 1024, 8'h00, 8'h00, 8'h40, 8'h03, 256, 8'h03, "S6 READ DATA meets a deleted mark, SK clear");
    rdc(8'h66, 8'h03, 8'h03, 256,  8'h40, 8'h80, 8'h40, 8'h03, 0,   8'h03, "S7 READ DATA with SK set skips a deleted mark, then EN");
    rdc(8'h6C, 8'h01, 8'h03, 256,  8'h00, 8'h00, 8'h40, 8'h01, 256, 8'h03, "S7b READ DELETED DATA with SK set skips two normal marks");
    rdc(8'h46, 8'h08, 8'h08, 1024, 8'h00, 8'h00, 8'h40, 8'h08, 256, 8'h08, "S8 stat 0x10 is a deleted mark");
    rdc(8'h4C, 8'h03, 8'h03, 256,  8'h00, 8'h00, 8'h00, 8'h01, 256, 8'h03, "S9 READ DELETED DATA of a deleted sector");
    rdc(8'h4C, 8'h01, 8'h08, 1024, 8'h00, 8'h00, 8'h40, 8'h01, 256, 8'h01, "S10 READ DELETED DATA meets a normal mark");
    rdc(8'h46, 8'h04, 8'h08, 1024, 8'h40, 8'h20, 8'h00, 8'h04, 0,   8'h04, "S11 ID CRC");
    t_irq = n;
    if (t_irq > REV / 4) begin
      $display("  FAIL: S11 ID CRC: the answer took %0d clocks, a search of two index pulses", t_irq);
      fails = fails + 1;
    end
    rdc(8'h46, 8'h05, 8'h08, 1024, 8'h40, 8'h04, 8'h00, 8'h05, 0,   8'h05, "S12 no data");
    if (n < REV) begin
      $display("  FAIL: S12 no data: the answer came after %0d clocks, inside one revolution", n);
      fails = fails + 1;
    end
    rdc(8'h46, 8'h06, 8'h08, 1024, 8'h40, 8'h01, 8'h00, 8'h06, 0,   8'h06, "S13 no ID address mark");
    rdc(8'h46, 8'h07, 8'h08, 1024, 8'h40, 8'h01, 8'h01, 8'h07, 0,   8'h07, "S14 no data address mark");
    rdc(8'h42, 8'h01, 8'h08, 768,  8'h00, 8'h20, 8'h60, 8'h04, 768, 8'h01, "S15 READ DIAGNOSTIC reads past the data CRC and deleted mark");
    rdc(8'h42, 8'h01, 8'h08, 1024, 8'h00, 8'h20, 8'h60, 8'h05, 1024, 8'h01, "S15b READ DIAGNOSTIC reads a sector with an ID CRC");
    // SK set skips the deleted R3 unread and counts it (docs/probes/XE10FD-XE10-FDW.TXT `XRTK_SK ... st0=40 st1=84
    // st2=40 ... r=08 dmacnt=03FF`): R1, R2 and R4 are moved and R stands at 5 after the count's last byte.
    rdc(8'h62, 8'h01, 8'h08, 768,  8'h00, 8'h20, 8'h60, 8'h05, 768, 8'h01, "S15c READ DIAGNOSTIC skips a deleted mark with SK set");
    rdc(8'h42, 8'h01, 8'h08, 256,  8'h00, 8'h00, 8'h00, 8'h02, 256, 8'h01, "S15d READ DIAGNOSTIC of a normal mark");
    rdc(8'h42, 8'h02, 8'h08, 256,  8'h00, 8'h04, 8'h00, 8'h03, 256, 8'h01, "S15e READ DIAGNOSTIC starts at the first sector, ND for R2");
    rdc(8'h4C, 8'h04, 8'h08, 1024, 8'h40, 8'h20, 8'h00, 8'h04, 0,   8'h04, "S15g READ DELETED DATA of an ID CRC");
    rdc(8'h46, 8'h01, 8'h01, 256,  8'h00, 8'h00, 8'h00, 8'h01, 256, 8'h01, "S16 a clean sector after the errors");

    // SENSE INTERRUPT STATUS with nothing pending: one byte, 80.
    wr8(3'd1, 8'h08);
    get_result;
    expecti(g_rlen, 1, "S17 SENSE INTERRUPT STATUS: one byte");
    expect8(g_rs[0], 8'h80, "S17 SENSE INTERRUPT STATUS: 80");

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_FDC_D88_STATUS: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_FDC_D88_STATUS: FAIL (%0d errors)", fails);
  end

endmodule
