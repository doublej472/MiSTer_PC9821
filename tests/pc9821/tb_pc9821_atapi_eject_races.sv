`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATAPI_EJECT_RACES: pc9821_atapi media-change / end-of-disc races: eject or DEVICE RESET cancels data_pend and E_CALC/E_SET cleanly without issuing an out-of-bounds sd_rd or hanging S_FETCH; eject during EK_HDR leaves the disc unloaded; PLAY AUDIO at 0xFFFFC with totals=0xFFFFF does not over-fetch4 past totals.

module tb_pc9821_atapi_eject_races;
  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  integer errors = 0;
  reg io_rd = 0, io_wr = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] cd_dout;
  wire cd_own, cd_irq, cd_xfer;
  wire [7:0] dout = cd_own ? cd_dout : 8'hFF;

  reg         img_mounted = 0;
  reg  [63:0] img_size = 0;
  wire [31:0] sd_lba;
  wire [5:0]  sd_blk_cnt;
  wire        sd_rd;
  reg         sd_ack = 0, sd_buff_wr = 0;
  reg  [12:0] sd_buff_addr = 0;
  reg  [15:0] sd_buff_dout = 0;
  reg         cdda_req = 0, cdda_req4 = 0;
  wire        cdda_wr, cdda_flush;
  wire [31:0] cdda_data;

  // ==== DUT ====
  reg [9:0] pm_n = 0;
  reg       pm_played = 0;
  always @(posedge clk) begin
    pm_played <= 1'b0;
    if (cdda_flush) pm_n <= 10'd0;
    else if (cdda_wr) begin
      if (pm_n == 10'd587) begin pm_n <= 10'd0; pm_played <= 1'b1; end
      else pm_n <= pm_n + 10'd1;
    end
  end

  `PC9821_ATAPI_ADDR_DECODE(cd_dec, io_addr)
  `PC9821_ATAPI_BANK_LATCH(cd_dec, clk, rst_n, io_wr, io_addr, io_din)
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_atapi #(.SYS_CLOCK_HZ(50_000_000), .AUDIO_EN(1'b1), .LOG_EN(1'b0)) cd (
      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr),
      .tf_sel(cd_dec_tf_sel), .tf_reg(cd_dec_tf_reg),
      .ctl_sel(cd_dec_ctl_sel), .ctl_addr(cd_dec_ctl_addr),
      .bank1_in(cd_dec_bank1), .bank_b2_in(cd_dec_bank_b2),
      .io_din(io_din), .io_dout(cd_dout),
      .io_own(cd_own), .irq(cd_irq), .xfer(cd_xfer),
      .img_mounted(img_mounted), .img_size(img_size),
      .sd_lba(sd_lba), .sd_blk_cnt(sd_blk_cnt), .sd_rd(sd_rd), .sd_ack(sd_ack),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
      .cdda_req(cdda_req), .cdda_req4(cdda_req4), .cdda_played(pm_played),
      .cdda_flush(cdda_flush), .cdda_wr(cdda_wr), .cdda_data(cdda_data),
      .log_byte(), .log_we(), .log_accept(1'b1)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  byte img [];
  integer host_delay = 6;
  integer host_reqs = 0;
  reg [31:0] last_sd_lba = 32'd0;
  reg [ 5:0] last_sd_blk_cnt = 6'd0;
  always @(negedge clk) begin : host
    reg [31:0] lba; integer words;
    if (sd_rd && !sd_ack) begin
      lba = sd_lba; words = (sd_blk_cnt + 1) * 256;
      last_sd_lba = sd_lba; last_sd_blk_cnt = sd_blk_cnt;
      host_reqs = host_reqs + 1;
      repeat (host_delay) @(negedge clk);
      sd_ack = 1;
      repeat (3) @(negedge clk);
      for (int w = 0; w < words; w++) begin
        longint o; o = longint'(lba) * 512 + w * 2;
        sd_buff_addr = 13'(w);
        sd_buff_dout = {(o + 1 < img.size()) ? img[o + 1] : 8'h00,
                        (o < img.size()) ? img[o] : 8'h00};
        sd_buff_wr = 1; @(negedge clk); sd_buff_wr = 0; @(negedge clk);
      end
      repeat (2) @(negedge clk);
      sd_ack = 0;
    end
  end

  task automatic fail(input string msg);
    begin
      errors = errors + 1;
      $display("FAIL: %s @ %0t", msg, $time);
    end
  endtask
  task automatic wr(input [15:0] a, input [7:0] d);
    begin
      @(negedge clk); io_addr = a; io_din = d; io_wr = 1;
      @(negedge clk); io_wr = 0;
    end
  endtask
  task automatic rd(input [15:0] a, output [7:0] d);
    begin
      @(negedge clk); io_addr = a; io_rd = 1; #1 d = dout;
      @(negedge clk); io_rd = 0;
    end
  endtask
  task automatic wait_notbusy(input string what);
    reg [7:0] s; integer n;
    begin
      n = 0;
      do begin rd(16'h074C, s); n = n + 1; end while (s[7] && n < 20000);
      if (s[7]) fail({what, ": BSY never cleared"});
    end
  endtask
  task automatic sel_cd;
    begin wr(16'h0432, 8'h01); wr(16'h064C, 8'hA0); end
  endtask
  task automatic send_pkt(input byte c0, c1, c2, c3, c4, c5, c6, c7, c8, c9);
    byte cdb [0:11];
    begin
      cdb = '{c0, c1, c2, c3, c4, c5, c6, c7, c8, c9, 8'h00, 8'h00};
      wr(16'h064E, 8'hA0);
      for (int k = 0; k < 6; k++) begin wr(16'h0640, cdb[2 * k]); wr(16'h0641, cdb[2 * k + 1]); end
    end
  endtask
  task automatic pkt_read_bytes(
      input byte c0, c1, c2, c3, c4, c5, c6, c7, c8, c9,
      output byte rbuf [0:31], output integer rlen, output [7:0] pstat,
      input string what
  );
    reg [7:0] s, bl, bh, lo, hi;
    integer cnt;
    begin
      rlen = 0;
      for (int k = 0; k < 32; k++) rbuf[k] = 8'h00;
      send_pkt(c0, c1, c2, c3, c4, c5, c6, c7, c8, c9);
      wait_notbusy(what);
      rd(16'h074C, s);
      if (s[3]) begin
        rd(16'h0648, bl); rd(16'h064A, bh);
        cnt = {bh, bl};
        for (int k = 0; k < (cnt + 1) / 2; k++) begin
          rd(16'h0640, lo); rd(16'h0641, hi);
          if (rlen < 32) rbuf[rlen] = lo;
          if (rlen + 1 < 32) rbuf[rlen + 1] = hi;
          rlen = rlen + 2;
        end
        rlen = rlen - (cnt & 1);
        wait_notbusy(what);
      end
      rd(16'h064E, pstat);
    end
  endtask
  task automatic make_pcd_hdr(input [19:0] secs);
    begin
      img = new[2 * 2352];
      foreach (img[k]) img[k] = 0;
      img[0] = "P"; img[1] = "C"; img[2] = "9"; img[3] = "8";
      img[4] = "C"; img[5] = "D"; img[6] = "0"; img[7] = "1";
      img[8] = 8'd1; img[9] = 8'd1;
      img[12] = secs[7:0]; img[13] = secs[15:8]; img[14] = {4'd0, secs[19:16]}; img[15] = 8'd0;
      img[16] = 8'h10; img[17] = 0; img[18] = 0; img[19] = 0;
      img[20] = 8'h10; img[21] = secs[7:0]; img[22] = secs[15:8]; img[23] = {4'd0, secs[19:16]};
    end
  endtask
  task automatic pulse_mount(input [63:0] sz);
    begin
      img_size = sz;
      @(negedge clk); img_mounted = 1; repeat (3) @(negedge clk); img_mounted = 0;
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] st, err;
  byte pbuf [0:31];
  integer plen;
  integer r0, n;
  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1;
    sel_cd;

    // T1a: eject while READ(10) has data_pend / E_CALC before sd_rd asserts.
    img = new[20 * 2048];
    foreach (img[k]) img[k] = 8'h55;
    pulse_mount(64'(20 * 2048));
    repeat (10000) @(negedge clk);
    send_pkt(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0); wait_notbusy("T1a TUR1");
    send_pkt(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0); wait_notbusy("T1a TUR2");
    r0 = host_reqs;
    send_pkt(8'h28, 0, 0, 0, 0, 8'd2, 0, 0, 8'd2, 0);
    // One cycle later exec_go set S_FETCH & data_pend; eject immediately before sd_rd.
    @(negedge clk);
    pulse_mount(64'd0);
    wait_notbusy("T1a eject before sd_rd");
    rd(16'h064E, st); rd(16'h0642, err);
    if (!st[0] || err[7:4] != 4'h5)
      fail($sformatf("T1a expected CHECK 5/21h, got st=%02x err=%02x", st, err));
    repeat (200) @(negedge clk);
    if (host_reqs != r0 || sd_rd || cd_xfer)
      fail($sformatf("T1a ejected READ(10) still launched %0d sd_rd (sd_rd=%0b xfer=%0b)",
                     host_reqs - r0, sd_rd, cd_xfer));

    // T1b: DEVICE RESET while data_pend is queued behind an in-flight audio fetch.
    make_pcd_hdr(20'd100);
    pulse_mount(64'(101 * 2352));
    repeat (10000) @(negedge clk);
    send_pkt(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0); wait_notbusy("T1b TUR1");
    send_pkt(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0); wait_notbusy("T1b TUR2");
    host_delay = 300;
    cdda_req = 1; cdda_req4 = 1;
    send_pkt(8'h45, 0, 0, 0, 0, 8'd10, 0, 0, 8'd4, 0); wait_notbusy("T1b PLAY");
    n = 0; while (!(sd_rd && !cd_xfer) && n < 2000) begin @(negedge clk); n++; end
    if (!(sd_rd && !cd_xfer)) fail("T1b setup: audio fetch did not start");
    send_pkt(8'h28, 0, 0, 0, 0, 8'd2, 0, 0, 8'd2, 0);
    repeat (2) @(negedge clk);
    r0 = host_reqs;
    wr(16'h064E, 8'h08); // DEVICE RESET while data_pend == 1
    cdda_req = 0; cdda_req4 = 0;
    host_delay = 6;
    repeat (12000) @(negedge clk);
    if (host_reqs != r0 || sd_rd || cd_xfer)
      fail($sformatf("T1b DEVICE RESET still launched %0d phantom sd_rd (sd_rd=%0b xfer=%0b)",
                     host_reqs - r0, sd_rd, cd_xfer));

    // T2: eject while EK_HDR is in flight must not mark the ejected disc loaded.
    make_pcd_hdr(20'd100);
    host_delay = 300;
    pulse_mount(64'(101 * 2352));
    n = 0;
    while (!(sd_ack && !cd_xfer && last_sd_lba == 32'd0 && last_sd_blk_cnt == 6'd3) && n < 2000) begin
      @(negedge clk); n++;
    end
    if (!(sd_ack && !cd_xfer && last_sd_lba == 32'd0 && last_sd_blk_cnt == 6'd3))
      fail("T2 setup: EK_HDR did not enter stream phase");
    pulse_mount(64'd0);
    host_delay = 6;
    repeat (8000) @(negedge clk);
    if (sd_rd || cd_xfer)
      fail($sformatf("T2 eject during EK_HDR left bus active (sd_rd=%0b xfer=%0b)", sd_rd, cd_xfer));
    // Two consecutive TURs must both answer CHECK NOT READY / NO MEDIUM (02/3A).
    for (int q = 0; q < 2; q++) begin
      send_pkt(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0); wait_notbusy("T2 TUR after eject");
      rd(16'h064E, st);
      pkt_read_bytes(8'h03, 0, 0, 0, 8'd18, 0, 0, 0, 0, 0, pbuf, plen, err, "T2 REQUEST SENSE");
      if (!st[0] || plen != 18 || pbuf[2][3:0] !== 4'h2 || pbuf[12] !== 8'h3A)
        fail($sformatf("T2 TUR#%0d after eject during EK_HDR: st=%02x sk=%x asc=%02x, want CHECK 2/3Ah",
                       q, st, pbuf[2][3:0], pbuf[12]));
    end

    // T3: PLAY AUDIO(10) at dacurpos=0xFFFFC with totals=0xFFFFF and dalength=4 must not force fetch4.
    make_pcd_hdr(20'hFFFFF);
    pulse_mount(64'(img.size()));
    repeat (10000) @(negedge clk);
    send_pkt(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0); wait_notbusy("T3 TUR1");
    send_pkt(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0); wait_notbusy("T3 TUR2");
    cdda_req = 1; cdda_req4 = 1;
    send_pkt(8'h45, 0, 8'h00, 8'h0F, 8'hFF, 8'hFC, 0, 8'h00, 8'h04, 0); wait_notbusy("T3 PLAY");
    repeat (60000) @(negedge clk);
    pkt_read_bytes(8'h42, 0, 0, 8'h01, 0, 0, 0, 0, 8'd4, 0, pbuf, plen, st, "T3 READ SUB-CHANNEL");
    if (st[0] || plen != 4 || pbuf[1] !== 8'h13)
      fail($sformatf("T3 play at 0xFFFFC did not finish cleanly (st=%02x plen=%0d audio_st=%02x, want 0x13)",
                     st, plen, pbuf[1]));

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATAPI_EJECT_RACES: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_ATAPI_EJECT_RACES: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_ATAPI_EJECT_RACES: TIMEOUT");
  end
endmodule
