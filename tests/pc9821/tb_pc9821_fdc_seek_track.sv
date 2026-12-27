`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_FDC_SEEK_TRACK: a READ DATA reads the sector on the track the head is on - the drive's track register as the last SEEK or RECALIBRATE left it, with the command's HD bit for the side - and matches the command's C and H against the sector header, so a D88 whose sector IDs do not name their own cylinder or side (a copy-protected layout: side 1 holding H=0 IDs, cylinder N holding C=N-1 IDs) is read where the head is, READ ID reports the header's own cylinder and side, and a READ DATA never moves the head to its C, also after a RECALIBRATE that follows a SEEK elsewhere (the Xe10, docs/probes/XE10FD-XE10-F2A.TXT RCCSEL_A/B/C).
// WHERE THE EXPECTATIONS COME FROM (NP2kai, the primary reference, and the Xe10 where they differ):
//   * fdd_read_d88: `trkseek(fdd, (fdc.treg[fdc.us] << 1) + fdc.hd)` - the track is the track
//     register and the command's HD bit (get_hdus: `fdc.hd = (fdc.cmds[0] >> 2) & 1`);
//   * searchsector_d88: `->c == fdc.C`, `->h == fdc.H`, `->r == fdc.R`, `->n == fdc.N` - the
//     header is matched against the command's C/H/R/N;
//   * the head stays where SEEK or RECALIBRATE left it (docs/probes/XE10FD-XE10-F2A.TXT:54
//     `RCCSEL_A ... st0=40 st1=04 st2=10 c=03 h=00 r=01 n=03 ... rid=00/00000103` for SEEK 3,
//     RECALIBRATE, READ C=3; :52 RCCSEL_B the same after SEEK 0; :56 RCCSEL_C `st0=00` and
//     cylinder 3's data for SEEK 3, READ C=3). NP2kai's FDC_ReadData adopts C after such a
//     RECALIBRATE (`if(fdc_lasttreg[fdc.us] != fdc.treg[fdc.us]) fdc.treg[fdc.us] = fdc.C;`);
//   * READ ID answers the header's own C and H, as the Xe10 does (docs/probes/XAUTO2-XE10-FDW.TXT:134
//     `XRIDS ... 00/500104` on cylinder 72 head 0); NP2kai answers the track register (fdd_readid_d88);
//   * the seven-byte result {ST0,ST1,ST2,C,H,R,N}; a one-sector read (EOT = R) ended by the
//     terminal count answers C+1 and R = 1, the real Xe10's answer
//     (docs/probes/XE10T-XE10-FDC.TXT READ1; NP2kai keeps C there), and
//     a missing sector ST0 = IC0|hd<<2|us with ST1 ND (fdcsend_success7/readsector).

`define IMGMAX 65536

module tb_pc9821_fdc_seek_track;
  // the controller-medium seam: READ DIAGNOSTIC order, the written mark, the ID's C/H, ST2 WC/BC
  wire        fx_ord, fx_del;
  wire [7:0]  fx_hc, fx_hh;
  wire [1:0]  fx_swc;

  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;

  localparam integer A_T0 = 688;
  localparam integer A_T1 = A_T0 + 16 + 1024;
  localparam integer A_T2 = A_T1 + 16 + 1024;
  localparam integer A_T4 = A_T2 + 16 + 1024;
  localparam integer A_T6 = A_T4 + 16 + 1024;
  localparam integer A_BYTES = A_T6 + 16 + 1024;
  localparam integer B_BYTES = 0;

  reg [7:0] imgA [0:`IMGMAX-1];
  reg [7:0] imgB [0:`IMGMAX-1];
  reg [7:0] imgC [0:`IMGMAX-1];

  function automatic [7:0] pt(input integer trk, input integer j);
    pt = (j * 7 + trk * 37 + 5) & 8'hFF;
  endfunction

  task automatic put_track(input integer trk, input integer off, input [7:0] c, input [7:0] h);
    integer j;
    begin
      imgA[8'h20 + 4*trk + 0] = off[7:0];  imgA[8'h20 + 4*trk + 1] = off[15:8];
      imgA[8'h20 + 4*trk + 2] = 8'h00;     imgA[8'h20 + 4*trk + 3] = 8'h00;
      for (j = 0; j < 16; j = j + 1) imgA[off + j] = 8'h00;
      imgA[off+0] = c; imgA[off+1] = h; imgA[off+2] = 8'h01; imgA[off+3] = 8'h03;
      imgA[off+4] = 8'h01; imgA[off+5] = 8'h00;
      imgA[off+14] = 8'h00; imgA[off+15] = 8'h04;
      for (j = 0; j < 1024; j = j + 1) imgA[off + 16 + j] = pt(trk, j);
    end
  endtask

  task automatic build_image;
    integer j;
    begin
      for (j = 0; j < `IMGMAX; j = j + 1) begin imgA[j] = 8'h00; imgB[j] = 8'h00; imgC[j] = 8'h00; end
      imgA[8'h1B] = 8'h20;
      imgA[8'h1C] = A_BYTES[7:0];   imgA[8'h1D] = A_BYTES[15:8];
      imgA[8'h1E] = A_BYTES[23:16]; imgA[8'h1F] = A_BYTES[31:24];
      put_track(0, A_T0, 8'h00, 8'h00);
      put_track(1, A_T1, 8'h00, 8'h00);
      put_track(2, A_T2, 8'h00, 8'h01);
      put_track(4, A_T4, 8'h01, 8'h00);
      put_track(6, A_T6, 8'h03, 8'h00);
    end
  endtask

  function automatic [7:0] praw(input integer off);
    praw = 8'h00;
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
      .media_ord(fx_ord), .media_del(fx_del), .media_hc(fx_hc), .media_hh(fx_hh), .media_swc(fx_swc),
      .media_adv(fdd_adv),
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
      .adv(fdd_adv),
      .hdr_r(fdd_hr), .hdr_n(fdd_hn), .hdr_sects(fdd_hs)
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
      else                    v = {imgC[base + 1], imgC[base]};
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
    $fatal(1, "TB_PC9821_FDC_SEEK_TRACK: watchdog timeout (no verdict reached)");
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

  // READ DATA: opcode, then us|hd<<2, C, H, R, N, EOT, GPL, DTL (io/fdc.c:201-215).
  task automatic read_cmd(input [7:0] op, input [7:0] ushd,
                          input [7:0] c, input [7:0] h, input [7:0] r,
                          input [7:0] nn, input [7:0] eot);
    begin
      wr8(3'd1, op);
      wr8(3'd1, ushd); wr8(3'd1, c); wr8(3'd1, h); wr8(3'd1, r);
      wr8(3'd1, nn); wr8(3'd1, eot); wr8(3'd1, 8'h1B); wr8(3'd1, 8'hFF);
    end
  endtask

  task automatic arm_dma(input integer bytes);
    begin
      dm_left = bytes[15:0]; dm_n = 0; dm_run = 1;
    end
  endtask

  task automatic read_one(input [1:0] us, input hd, input [7:0] c, input [7:0] h,
                          input [7:0] r, input [8*48-1:0] what);
    begin
      arm_dma(1024);
      read_cmd(8'h46, {5'd0, hd, us}, c, h, r, 8'h03, r);
      wait_irq(ND_WAIT);
      get_result;
      expecti(g_rlen, 7, {what, ": result length"});
      expect8(g_rs[0], {5'd0, hd, us}, {what, ": ST0 = hd<<2|us"});
      expect8(g_rs[1], 8'h00, {what, ": ST1"});
      expect8(g_rs[2], 8'h00, {what, ": ST2"});
      // The count ends on R = EOT: C+1, R = 1, H unchanged, the machine's answer
      // (docs/probes/XE10T-XE10-FDC.TXT `X READ1 ... c=01 h=00 r=01` for C0 R1 EOT=1).
      expect8(g_rs[3], c + 8'd1, {what, ": C+1 at EOT"});
      expect8(g_rs[4], h, {what, ": H"});
      expect8(g_rs[5], 8'h01, {what, ": R = 1 at EOT"});
      expect8(g_rs[6], 8'h03, {what, ": N"});
      expecti(dm_n, 1024, {what, ": (N+1) bytes moved"});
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

  task automatic mount1(input [63:0] size);
    begin
      img_size = size;
      @(negedge clk); mnt1 = 1;
      @(posedge clk);
      @(negedge clk); mnt1 = 0;
      repeat (4000) @(negedge clk);
    end
  endtask

  // ==== STIMULUS ====
  task automatic seek(input [1:0] us, input [7:0] ncn);
    begin
      wr8(3'd1, 8'h0F); wr8(3'd1, {6'd0, us}); wr8(3'd1, ncn);
      wait_irq(ND_WAIT);
      wr8(3'd1, 8'h08);
      get_result;
      expect8(g_rs[0], {6'd0, us} | 8'h20, "SEEK's SENSE INTERRUPT STATUS ST0 = SE|us");
      expect8(g_rs[1], ncn, "SEEK's PCN");
    end
  endtask
  task automatic recalibrate(input [1:0] us);
    begin
      wr8(3'd1, 8'h07); wr8(3'd1, {6'd0, us});
      wait_irq(ND_WAIT);
      wr8(3'd1, 8'h08);
      get_result;
    end
  endtask
  task automatic check_track(input integer trk, input [8*48-1:0] what);
    integer k, bad;
    begin
      bad = 0;
      for (k = 0; k < 1024; k = k + 1)
        if (dm_bytes[k] !== pt(trk, k)) bad = bad + 1;
      if (bad != 0) begin
        $display("  FAIL: %0s: %0d of 1024 bytes are not physical track %0d's (byte 0 = %02x, that track holds %02x)",
                 what, bad, trk, dm_bytes[0], pt(trk, 0));
        fails = fails + 1;
      end
    end
  endtask
  task automatic read_nd(input hd, input [7:0] c, input [7:0] h, input [8*48-1:0] what);
    begin
      arm_dma(1024);
      read_cmd(8'h46, {5'd0, hd, 2'd0}, c, h, 8'h01, 8'h03, 8'h01);
      wait_irq(ND_WAIT);
      get_result;
      expecti(g_rlen, 7, {what, ": result length"});
      expect8(g_rs[0], 8'h40 | {5'd0, hd, 2'd0}, {what, ": ST0 = IC0|hd<<2|us"});
      expect8(g_rs[1], 8'h04, {what, ": ST1 = ND"});
      expecti(dm_n, 0, {what, ": no byte moved"});
    end
  endtask

  // A READ DATA on unit 0 side 0 whose C is not the cylinder's: ST0 IC0, ST1 ND, ST2 WC, the command's
  // C/H/R/N, no byte (XE10FD-XE10-F2A.TXT:54 `st0=40 st1=04 st2=10 c=03 h=00 r=01 n=03 dmacnt=03FF`).
  task automatic read_wc(input [7:0] c, input [8*48-1:0] what);
    begin
      arm_dma(1024);
      read_cmd(8'h46, 8'h00, c, 8'h00, 8'h01, 8'h03, 8'h01);
      wait_irq(ND_WAIT);
      get_result;
      expecti(g_rlen, 7, {what, ": result length"});
      expect8(g_rs[0], 8'h40, {what, ": ST0 = IC0"});
      expect8(g_rs[1], 8'h04, {what, ": ST1 = ND"});
      expect8(g_rs[2], 8'h10, {what, ": ST2 = WC"});
      expect8(g_rs[3], c,     {what, ": C"});
      expect8(g_rs[4], 8'h00, {what, ": H"});
      expect8(g_rs[5], 8'h01, {what, ": R"});
      expect8(g_rs[6], 8'h03, {what, ": N"});
      expecti(dm_n, 0, {what, ": no byte moved"});
    end
  endtask
  // READ ID on unit 0 side 0: ST0 0 and the header of the cylinder the head is on (`rid=00/CC000103`).
  task automatic read_id0(input [7:0] c, input [8*48-1:0] what);
    begin
      wr8(3'd1, 8'h4A); wr8(3'd1, 8'h00);
      wait_irq(ND_WAIT);
      get_result;
      expect8(g_rs[0], 8'h00, {what, ": ST0"});
      expect8(g_rs[3], c,     {what, ": C"});
      expect8(g_rs[4], 8'h00, {what, ": H"});
      expect8(g_rs[5], 8'h01, {what, ": R"});
      expect8(g_rs[6], 8'h03, {what, ": N"});
    end
  endtask

  initial begin
    build_image;
    reset = 1; repeat (6) @(negedge clk);
    reset = 0; repeat (4) @(negedge clk);
    mount0(A_BYTES);
    expecti(fdd_present, 2'b01, "drive 0 present");

    read_one(2'd0, 1'b0, 8'h00, 8'h00, 8'h01, "S0 cyl 0 side 0 R1");
    check_track(0, "S0 cyl 0 side 0");

    seek(2'd0, 8'h01);
    read_one(2'd0, 1'b0, 8'h00, 8'h01, 8'h01, "S1 seek 1, C=0 H=1 hd=0");
    check_track(2, "S1 seek 1, C=0 H=1 hd=0");
    wr8(3'd1, 8'h4A); wr8(3'd1, 8'h00);
    wait_irq(ND_WAIT);
    get_result;
    expect8(g_rs[3], 8'h00, "S1 READ ID C = the header's own C (Xe10 XRIDS), not the track register");
    expect8(g_rs[4], 8'h01, "S1 READ ID H = the header's own H");
    expect8(g_rs[5], 8'h01, "S1 READ ID R = track 2's header");
    read_one(2'd0, 1'b0, 8'h00, 8'h01, 8'h01, "S1b the head stayed on cylinder 1");
    check_track(2, "S1b the head stayed on cylinder 1");

    seek(2'd0, 8'h00);
    read_one(2'd0, 1'b1, 8'h00, 8'h00, 8'h01, "S2 seek 0, hd=1 C=0 H=0");
    check_track(1, "S2 seek 0, hd=1 C=0 H=0");
    read_nd(1'b1, 8'h00, 8'h01, "S2n hd=1 C=0 H=1 (no such ID on side 1)");

    seek(2'd0, 8'h02);
    read_one(2'd0, 1'b0, 8'h01, 8'h00, 8'h01, "S3 seek 2, C=1 H=0");
    check_track(4, "S3 seek 2, C=1 H=0");

    // RCCSEL_A (XE10FD-XE10-F2A.TXT:54): SEEK elsewhere, RECALIBRATE, READ C=3.
    seek(2'd0, 8'h03);
    recalibrate(2'd0);
    read_wc(8'h03, "S4 RCCSEL_A seek 3, recalibrate, C=3");
    read_id0(8'h00, "S4 RCCSEL_A READ ID: the head is on cylinder 0");
    read_one(2'd0, 1'b0, 8'h00, 8'h00, 8'h01, "S4b RCCSEL_A then C=0 reads cylinder 0");
    check_track(0, "S4b RCCSEL_A then C=0 reads cylinder 0");

    // RCCSEL_B (:52): SEEK 0, RECALIBRATE, READ C=3.
    seek(2'd0, 8'h00);
    recalibrate(2'd0);
    read_wc(8'h03, "S5 RCCSEL_B seek 0, recalibrate, C=3");
    read_id0(8'h00, "S5 RCCSEL_B READ ID: the head is on cylinder 0");

    // RCCSEL_C (:56): SEEK 3, READ C=3.
    seek(2'd0, 8'h03);
    read_one(2'd0, 1'b0, 8'h03, 8'h00, 8'h01, "S6 RCCSEL_C seek 3, C=3");
    check_track(6, "S6 RCCSEL_C seek 3, C=3");
    read_id0(8'h03, "S6 RCCSEL_C READ ID: the head is on cylinder 3");

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_FDC_SEEK_TRACK: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_FDC_SEEK_TRACK: FAIL (%0d errors)", fails);
  end

endmodule
