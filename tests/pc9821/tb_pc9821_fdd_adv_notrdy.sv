// ==== WHAT THIS PROVES ====
// TB_PC9821_FDD_ADV_NOTRDY: pc9821_fdd_media ignores adv pulses arriving in ST_DATA while !rdy (waiting for the next 512-byte HPS block): across a 1024-byte (N=3) raw read and write crossing a 512-byte block boundary and a 1024-byte D88 read and write straddling three blocks so the final byte (emit_left==1) sits alone at offset 0 of block+2, pulsing adv=1 for two cycles during each !rdy block-fetch stall (with poison din on writes) leaves all 1024 read and written bytes byte-exact with no skipped bytes, no blk[] corruption, and no premature w_last write-back; and on the default strict instance (ASSERT_ADV_RDY=1), legal adv respecting rdy completes cleanly while +EXPECT_FATAL proves an illegal adv during !rdy triggers the $fatal contract check. FAIL-FIRST: before the fix, pulsing adv during !rdy decrements emit_left/file_left, shifts/corrupts sector data, and trips the emit_left==0 fatal underflow.

`timescale 1ns / 1ps
`default_nettype none

// ==== DUT ====
module tb_pc9821_fdd_adv_notrdy;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  integer fails = 0;

  localparam integer RAW_BYTES = 1261568; // 154 half-tracks x 8 sectors x 1024 B
  localparam integer RAW_SPAN  = 8192;    // first 16 blocks (16 * 512)
  // D88 track 0 at offset 1009 (0x3F1): 16-byte header at 1009..1024, 1024 B data at 1025..2048.
  // Byte 0..510 (511 B) in block 2, byte 511..1022 (512 B) in block 3, byte 1023 (emit_left==1) in block 4.
  localparam integer D88_T0    = 1009;
  localparam integer D88_DATA  = D88_T0 + 16; // 1025
  localparam integer D88_END   = D88_DATA + 1024 + 512; // 2561
  localparam integer D88_SPAN  = 4096;

  reg [7:0] raw_img [0:RAW_SPAN-1];
  reg [7:0] raw_exp [0:RAW_SPAN-1];
  reg [7:0] d88_img [0:D88_SPAN-1];
  reg [7:0] d88_exp [0:D88_SPAN-1];

  function automatic [7:0] p_raw(input integer off);
    integer v;
    begin
      v = off * 7 + (off >> 9) * 19 + 3;
      p_raw = v[7:0];
    end
  endfunction
  function automatic [7:0] p_d88(input integer off);
    integer v;
    begin
      v = off * 11 + (off >> 8) * 13 + 5;
      p_d88 = v[7:0];
    end
  endfunction
  function automatic [7:0] p_wr(input integer seed, input integer idx);
    integer v;
    begin
      v = idx * 29 + seed * 43 + 17;
      p_wr = v[7:0];
    end
  endfunction

  task automatic init_images;
    integer i;
    begin
      for (i = 0; i < RAW_SPAN; i = i + 1) begin
        raw_img[i] = p_raw(i);
        raw_exp[i] = p_raw(i);
      end
      for (i = 0; i < D88_SPAN; i = i + 1) d88_img[i] = p_d88(i);
      for (i = 0; i < 688; i = i + 1)      d88_img[i] = 8'h00;
      d88_img[12'h01A] = 8'h00; // writable
      d88_img[12'h01B] = 8'h20; // 2HD
      d88_img[12'h01C] = D88_END[7:0];  d88_img[12'h01D] = D88_END[15:8];
      d88_img[12'h01E] = 8'h00;         d88_img[12'h01F] = 8'h00;
      d88_img[12'h020] = D88_T0[7:0];   d88_img[12'h021] = D88_T0[15:8];
      d88_img[12'h022] = 8'h00;         d88_img[12'h023] = 8'h00;
      // _D88SEC header at D88_T0: C=0, H=0, R=1, N=3, sectors=1, MFM, size=1024
      d88_img[D88_T0 + 0]  = 8'h00;
      d88_img[D88_T0 + 1]  = 8'h00;
      d88_img[D88_T0 + 2]  = 8'h01;
      d88_img[D88_T0 + 3]  = 8'h03;
      d88_img[D88_T0 + 4]  = 8'h01;
      d88_img[D88_T0 + 5]  = 8'h00;
      d88_img[D88_T0 + 6]  = 8'h00;
      for (i = 7; i < 14; i = i + 1) d88_img[D88_T0 + i] = 8'h00;
      d88_img[D88_T0 + 14] = 8'h00;
      d88_img[D88_T0 + 15] = 8'h04;
      for (i = 0; i < D88_SPAN; i = i + 1) d88_exp[i] = d88_img[i];
    end
  endtask

  // ---- DUT 1: hardware-gating instance (ASSERT_ADV_RDY=0 exercises RTL ignore path) ----
  reg        g_img_mnt = 0, g_img1_mnt = 0, g_img_ro = 0;
  reg [63:0] g_img_sz = 0, g_img1_sz = 0;
  wire       g_blk_rd, g_blk_wr, g_blk_slot;
  wire [15:0] g_blk_lba, g_blk_rd_data;
  reg        g_blk_done = 0, g_blk_err = 0, g_blk_busy = 0, g_blk_fill_we = 0;
  reg  [7:0] g_blk_fill_addr = 0, g_blk_rd_addr = 0;
  reg [15:0] g_blk_fill_data = 0;
  wire [1:0] g_present, g_wp, g_chg;
  reg        g_req = 0, g_req_hdr = 0, g_req_wr = 0, g_abort = 0, g_adv = 0;
  reg  [1:0] g_unit = 0;
  reg  [7:0] g_c = 0, g_h = 0, g_tc = 0, g_r = 0, g_n = 0, g_idx = 0, g_din = 0;
  reg        g_hd = 0, g_mf = 1, g_2hd = 1, g_rpm = 0, g_ord = 0, g_del = 0;
  wire       g_ready, g_rdy, g_hdrv, g_err;
  wire [7:0] g_dout, g_hdr_c, g_hdr_h, g_hdr_r, g_hdr_n, g_hdr_sects;
  wire       g_sec_del, g_sec_crc;
  wire [1:0] g_sec_ierr, g_sec_wc;

  pc9821_fdd_media #(.ASSERT_ADV_RDY(0)) dut_gate (
      .clk(clk), .reset(reset),
      .img_mounted(g_img_mnt), .img_size(g_img_sz),
      .img1_mounted(g_img1_mnt), .img1_size(g_img1_sz),
      .img_readonly(g_img_ro),
      .blk_req_rd(g_blk_rd), .blk_req_lba(g_blk_lba), .blk_slot(g_blk_slot),
      .blk_done(g_blk_done), .blk_err(g_blk_err), .blk_busy(g_blk_busy),
      .blk_fill_we(g_blk_fill_we), .blk_fill_addr(g_blk_fill_addr),
      .blk_fill_data(g_blk_fill_data),
      .blk_req_wr(g_blk_wr), .blk_rd_addr(g_blk_rd_addr), .blk_rd_data(g_blk_rd_data),
      .present(g_present), .writeprotect(g_wp), .chg(g_chg),
      .req(g_req), .req_hdr(g_req_hdr), .req_wr(g_req_wr), .abort(g_abort),
      .unit(g_unit), .req_c(g_c), .req_h(g_h), .req_tc(g_tc), .req_hd(g_hd),
      .req_mf(g_mf), .req_2hd(g_2hd), .req_rpm(g_rpm), .req_r(g_r), .req_n(g_n),
      .req_idx(g_idx), .req_ord(g_ord), .req_del(g_del),
      .ready(g_ready), .rdy(g_rdy), .hdrv(g_hdrv), .err(g_err),
      .dout(g_dout), .adv(g_adv), .din(g_din),
      .hdr_c(g_hdr_c), .hdr_h(g_hdr_h), .hdr_r(g_hdr_r), .hdr_n(g_hdr_n),
      .hdr_sects(g_hdr_sects), .sec_del(g_sec_del), .sec_crc(g_sec_crc),
      .sec_ierr(g_sec_ierr), .sec_wc(g_sec_wc)
  );

  // ---- DUT 2: default strict instance (ASSERT_ADV_RDY=1) ----
  reg        s_img_mnt = 0, s_img_ro = 0;
  reg [63:0] s_img_sz = 0;
  wire       s_blk_rd, s_blk_wr, s_blk_slot;
  wire [15:0] s_blk_lba, s_blk_rd_data;
  reg        s_blk_done = 0, s_blk_err = 0, s_blk_busy = 0, s_blk_fill_we = 0;
  reg  [7:0] s_blk_fill_addr = 0, s_blk_rd_addr = 0;
  reg [15:0] s_blk_fill_data = 0;
  wire [1:0] s_present, s_wp, s_chg;
  reg        s_req = 0, s_req_wr = 0, s_adv = 0;
  reg  [7:0] s_r = 0, s_n = 0;
  wire       s_ready, s_rdy, s_hdrv, s_err;
  wire [7:0] s_dout, s_hdr_c, s_hdr_h, s_hdr_r, s_hdr_n, s_hdr_sects;
  wire       s_sec_del, s_sec_crc;
  wire [1:0] s_sec_ierr, s_sec_wc;

  pc9821_fdd_media dut_strict (
      .clk(clk), .reset(reset),
      .img_mounted(s_img_mnt), .img_size(s_img_sz),
      .img1_mounted(1'b0), .img1_size(64'd0),
      .img_readonly(s_img_ro),
      .blk_req_rd(s_blk_rd), .blk_req_lba(s_blk_lba), .blk_slot(s_blk_slot),
      .blk_done(s_blk_done), .blk_err(s_blk_err), .blk_busy(s_blk_busy),
      .blk_fill_we(s_blk_fill_we), .blk_fill_addr(s_blk_fill_addr),
      .blk_fill_data(s_blk_fill_data),
      .blk_req_wr(s_blk_wr), .blk_rd_addr(s_blk_rd_addr), .blk_rd_data(s_blk_rd_data),
      .present(s_present), .writeprotect(s_wp), .chg(s_chg),
      .req(s_req), .req_hdr(1'b0), .req_wr(s_req_wr), .abort(1'b0),
      .unit(2'd0), .req_c(8'd0), .req_h(8'd0), .req_tc(8'd0), .req_hd(1'b0),
      .req_mf(1'b1), .req_2hd(1'b1), .req_rpm(1'b0), .req_r(s_r), .req_n(s_n),
      .req_idx(8'd0), .req_ord(1'b0), .req_del(1'b0),
      .ready(s_ready), .rdy(s_rdy), .hdrv(s_hdrv), .err(s_err),
      .dout(s_dout), .adv(s_adv), .din(8'd0),
      .hdr_c(s_hdr_c), .hdr_h(s_hdr_h), .hdr_r(s_hdr_r), .hdr_n(s_hdr_n),
      .hdr_sects(s_hdr_sects), .sec_del(s_sec_del), .sec_crc(s_sec_crc),
      .sec_ierr(s_sec_ierr), .sec_wc(s_sec_wc)
  );

  // ---- Block backend for dut_gate (with hold_rd support to stall blk_done) ----
  reg        hold_rd = 0;
  reg        b_active = 0, b_wr_q = 0, b_slot_q = 0;
  reg [15:0] b_lba_q = 0;
  reg  [8:0] b_cnt = 0;
  reg  [1:0] b_ph = 0;

  function automatic [15:0] img_rd_word(input slot, input [15:0] lba, input [7:0] w);
    integer base;
    begin
      base = {16'd0, lba} * 512 + {24'd0, w} * 2;
      if (!slot)
        img_rd_word = (base + 1 < RAW_SPAN) ? {raw_img[base + 1], raw_img[base]} : 16'h0000;
      else
        img_rd_word = (base + 1 < D88_SPAN) ? {d88_img[base + 1], d88_img[base]} : 16'h0000;
    end
  endfunction

  task automatic img_wr_word(input slot, input [15:0] lba, input [7:0] w, input [15:0] v);
    integer base;
    begin
      base = {16'd0, lba} * 512 + {24'd0, w} * 2;
      if (!slot) begin
        if (base + 1 < RAW_SPAN) begin
          raw_img[base]     = v[7:0];
          raw_img[base + 1] = v[15:8];
        end
      end else begin
        if (base + 1 < D88_SPAN) begin
          d88_img[base]     = v[7:0];
          d88_img[base + 1] = v[15:8];
        end
      end
    end
  endtask

  always @(posedge clk) begin
    g_blk_done    <= 1'b0;
    g_blk_fill_we <= 1'b0;
    if (reset) begin
      b_active <= 1'b0; g_blk_busy <= 1'b0; b_cnt <= 9'd0; b_ph <= 2'd0;
    end else if (!b_active) begin
      g_blk_busy <= 1'b0;
      // pc9821_fdd_media asserts blk_req_rd for both reads (blk_req_wr=0) and writes (blk_req_wr=1)
      if (g_blk_rd) begin
        if (g_blk_wr || !hold_rd) begin
          b_active      <= 1'b1;
          g_blk_busy    <= 1'b1;
          b_wr_q        <= g_blk_wr;
          b_slot_q      <= g_blk_slot;
          b_lba_q       <= g_blk_lba;
          b_cnt         <= 9'd0;
          b_ph          <= 2'd0;
          g_blk_rd_addr <= 8'd0;
        end
      end
    end else if (b_wr_q) begin
      if (b_ph == 2'd0) begin
        g_blk_rd_addr <= b_cnt[7:0];
        b_ph          <= 2'd1;
      end else if (b_ph == 2'd1) begin
        b_ph <= 2'd2;
      end else begin
        img_wr_word(b_slot_q, b_lba_q, b_cnt[7:0], g_blk_rd_data);
        b_ph <= 2'd0;
        if (b_cnt == 9'd255) begin
          b_active   <= 1'b0;
          g_blk_busy <= 1'b0;
          g_blk_done <= 1'b1;
        end else begin
          b_cnt <= b_cnt + 9'd1;
        end
      end
    end else begin
      g_blk_fill_we   <= 1'b1;
      g_blk_fill_addr <= b_cnt[7:0];
      g_blk_fill_data <= img_rd_word(b_slot_q, b_lba_q, b_cnt[7:0]);
      if (b_cnt == 9'd255) begin
        b_active   <= 1'b0;
        g_blk_busy <= 1'b0;
        g_blk_done <= 1'b1;
      end else begin
        b_cnt <= b_cnt + 9'd1;
      end
    end
  end

  // ---- Block backend for dut_strict ----
  reg        s_hold_rd = 0;
  reg        sb_active = 0;
  reg [15:0] sb_lba_q = 0;
  reg  [8:0] sb_cnt = 0;
  always @(posedge clk) begin
    s_blk_done    <= 1'b0;
    s_blk_fill_we <= 1'b0;
    if (reset) begin
      sb_active <= 1'b0; s_blk_busy <= 1'b0; sb_cnt <= 9'd0;
    end else if (!sb_active) begin
      s_blk_busy <= 1'b0;
      if (s_blk_rd && !s_hold_rd) begin
        sb_active  <= 1'b1;
        s_blk_busy <= 1'b1;
        sb_lba_q   <= s_blk_lba;
        sb_cnt     <= 9'd0;
      end
    end else begin
      s_blk_fill_we   <= 1'b1;
      s_blk_fill_addr <= sb_cnt[7:0];
      s_blk_fill_data <= img_rd_word(1'b0, sb_lba_q, sb_cnt[7:0]);
      if (sb_cnt == 9'd255) begin
        sb_active  <= 1'b0;
        s_blk_busy <= 1'b0;
        s_blk_done <= 1'b1;
      end else begin
        sb_cnt <= sb_cnt + 9'd1;
      end
    end
  end

  // ==== CHECKS ====
  reg [7:0] rx_buf [0:1023];

  task automatic wait_ready(input integer limit, input [8*48-1:0] label);
    integer k;
    begin
      k = 0;
      while (!g_ready && (k < limit)) begin @(negedge clk); k = k + 1; end
      if (!g_ready) begin
        $display("  FAIL: %0s: media did not return to ready within %0d cycles", label, limit);
        fails = fails + 1;
      end
    end
  endtask

  task automatic run_read_with_stalls(
      input [1:0] u, input [7:0] c, input [7:0] h, input [7:0] r, input [7:0] n,
      input integer inject_at1, input integer inject_at2,
      input [8*48-1:0] label
  );
    integer got, k, stalls;
    begin
      got = 0; stalls = 0;
      @(negedge clk);
      g_unit = u; g_c = c; g_h = h; g_tc = c; g_hd = h[0];
      g_r = r; g_n = n; g_req_wr = 1'b0; g_req_hdr = 1'b0; g_req = 1'b1;
      @(negedge clk);
      g_req = 1'b0;

      k = 0;
      while (!g_ready && (k < 200000)) begin
        if (g_rdy) begin
          if (got < 1024) rx_buf[got] = g_dout;
          if ((got + 1 == inject_at1) || (got + 1 == inject_at2))
            hold_rd = 1'b1;
          g_adv = 1'b1;
          @(negedge clk);
          g_adv = 1'b0;
          got = got + 1;
          if ((got == inject_at1) || (got == inject_at2)) begin
            if (g_rdy !== 1'b0) begin
              $display("  FAIL: %0s: expected rdy=0 at byte %0d stall", label, got);
              fails = fails + 1;
            end
            // Pulse adv=1 for 2 cycles while !rdy before answering blk_done
            repeat (2) @(negedge clk);
            g_adv = 1'b1; @(negedge clk);
            g_adv = 1'b1; @(negedge clk);
            g_adv = 1'b0;
            repeat (2) @(negedge clk);
            hold_rd = 1'b0;
            stalls = stalls + 1;
          end
        end else begin
          @(negedge clk);
        end
        k = k + 1;
      end
      hold_rd = 1'b0;
      if (!g_ready) begin
        $display("  FAIL: %0s: read did not complete (got=%0d)", label, got);
        fails = fails + 1;
      end
      if (g_err) begin
        $display("  FAIL: %0s: unexpected err=1", label);
        fails = fails + 1;
      end
      if (got != 1024) begin
        $display("  FAIL: %0s: got %0d bytes, expected 1024", label, got);
        fails = fails + 1;
      end
      if (stalls == 0) begin
        $display("  FAIL: %0s: no !rdy stall injection occurred", label);
        fails = fails + 1;
      end
    end
  endtask

  task automatic run_write_with_stalls(
      input [1:0] u, input [7:0] c, input [7:0] h, input [7:0] r, input [7:0] n,
      input integer seed, input integer inject_at1, input integer inject_at2,
      input [8*48-1:0] label
  );
    integer sent, k, stalls;
    begin
      sent = 0; stalls = 0;
      @(negedge clk);
      g_unit = u; g_c = c; g_h = h; g_tc = c; g_hd = h[0];
      g_r = r; g_n = n; g_req_wr = 1'b1; g_req_hdr = 1'b0; g_req = 1'b1;
      @(negedge clk);
      g_req = 1'b0;

      k = 0;
      while (!g_ready && (k < 200000)) begin
        if (g_rdy) begin
          if ((sent + 1 == inject_at1) || (sent + 1 == inject_at2))
            hold_rd = 1'b1;
          g_din = p_wr(seed, sent);
          g_adv = 1'b1;
          @(negedge clk);
          g_adv = 1'b0;
          sent = sent + 1;
          if ((sent == inject_at1) || (sent == inject_at2)) begin
            if (g_rdy !== 1'b0) begin
              $display("  FAIL: %0s: expected rdy=0 at byte %0d stall", label, sent);
              fails = fails + 1;
            end
            // Pulse adv=1 for 2 cycles with poison din while !rdy before answering blk_done
            repeat (4) @(negedge clk);
            g_din = 8'hAA;
            g_adv = 1'b1; @(negedge clk);
            g_din = 8'h55;
            g_adv = 1'b1; @(negedge clk);
            g_adv = 1'b0;
            g_din = 8'h00;
            repeat (2) @(negedge clk);
            hold_rd = 1'b0;
            stalls = stalls + 1;
          end
        end else begin
          @(negedge clk);
        end
        k = k + 1;
      end
      hold_rd = 1'b0;
      if (!g_ready) begin
        $display("  FAIL: %0s: write did not complete (sent=%0d)", label, sent);
        fails = fails + 1;
      end
      if (g_err) begin
        $display("  FAIL: %0s: unexpected err=1", label);
        fails = fails + 1;
      end
      if (sent != 1024) begin
        $display("  FAIL: %0s: sent %0d bytes, expected 1024", label, sent);
        fails = fails + 1;
      end
      if (stalls == 0) begin
        $display("  FAIL: %0s: no !rdy stall injection occurred", label);
        fails = fails + 1;
      end
    end
  endtask

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_FDD_ADV_NOTRDY: watchdog timeout (no verdict reached)");
  end

  integer i, bad, k, got;

  initial begin
    init_images;
    repeat (10) @(negedge clk);
    reset = 0;
    repeat (6) @(negedge clk);

    // Mount raw image on drive 0 and D88 image on drive 1 of dut_gate
    g_img_sz = RAW_BYTES; g_img_ro = 1'b0;
    @(negedge clk); g_img_mnt = 1'b1;
    @(negedge clk); g_img_mnt = 1'b0;
    repeat (4) @(negedge clk);
    wait_ready(100000, "mount raw drive 0");

    g_img1_sz = D88_END; g_img_ro = 1'b0;
    @(negedge clk); g_img1_mnt = 1'b1;
    @(negedge clk); g_img1_mnt = 1'b0;
    repeat (4) @(negedge clk);
    wait_ready(100000, "mount D88 drive 1");

    // Mount raw image on dut_strict
    s_img_sz = RAW_BYTES; s_img_ro = 1'b0;
    @(negedge clk); s_img_mnt = 1'b1;
    @(negedge clk); s_img_mnt = 1'b0;
    repeat (4) @(negedge clk);
    k = 0;
    while (!s_ready && (k < 100000)) begin @(negedge clk); k = k + 1; end

    if (g_present !== 2'b11 || s_present !== 2'b01) begin
      $display("  FAIL: expected present g=11 s=01, got g=%b s=%b", g_present, s_present);
      fails = fails + 1;
    end

    // ---- Optional negative contract test (+EXPECT_FATAL) on default strict instance ----
    if ($test$plusargs("EXPECT_FATAL")) begin
      got = 0;
      @(negedge clk);
      s_r = 8'd1; s_n = 8'd3; s_req_wr = 1'b0; s_req = 1'b1;
      @(negedge clk);
      s_req = 1'b0;
      k = 0;
      while (!s_ready && (k < 200000)) begin
        if (s_rdy) begin
          if (got + 1 == 512) s_hold_rd = 1'b1;
          s_adv = 1'b1; @(negedge clk); s_adv = 1'b0;
          got = got + 1;
          if (got == 512) begin
            repeat (2) @(negedge clk);
            s_adv = 1'b1; @(negedge clk);
            s_adv = 1'b0;
            repeat (4) @(negedge clk);
            $fatal(1, "TB_PC9821_FDD_ADV_NOTRDY: FAIL - illegal adv while !rdy did not trigger $fatal");
          end
        end else begin
          @(negedge clk);
        end
        k = k + 1;
      end
      $fatal(1, "TB_PC9821_FDD_ADV_NOTRDY: FAIL - did not reach byte 512 stall");
    end

    // ---- T1: Raw 1024 B READ (R=1, blocks 0..1), adv pulsed while !rdy at byte 512 ----
    run_read_with_stalls(2'd0, 8'd0, 8'd0, 8'd1, 8'd3, 512, -1, "T1 raw 1024B read");
    bad = 0;
    for (i = 0; i < 1024; i = i + 1) begin
      if (rx_buf[i] !== raw_img[i]) begin
        if (bad < 4)
          $display("  FAIL: T1 raw read byte %0d got %02x, expected %02x", i, rx_buf[i], raw_img[i]);
        bad = bad + 1;
      end
    end
    if (bad != 0) fails = fails + 1;

    // ---- T2: Raw 1024 B WRITE (R=2, blocks 2..3), adv pulsed while !rdy at byte 512 ----
    run_write_with_stalls(2'd0, 8'd0, 8'd0, 8'd2, 8'd3, 1, 512, -1, "T2 raw 1024B write");
    for (i = 0; i < 1024; i = i + 1) raw_exp[1024 + i] = p_wr(1, i);
    bad = 0;
    for (i = 0; i < RAW_SPAN; i = i + 1) begin
      if (raw_img[i] !== raw_exp[i]) begin
        if (bad < 4)
          $display("  FAIL: T2 raw image byte %0d got %02x, expected %02x", i, raw_img[i], raw_exp[i]);
        bad = bad + 1;
      end
    end
    if (bad != 0) fails = fails + 1;

    // ---- T3a: D88 1024 B READ straddling 3 blocks, adv while !rdy at byte 511 and byte 1023 (emit_left==1) ----
    run_read_with_stalls(2'd1, 8'd0, 8'd0, 8'd1, 8'd3, 511, 1023, "T3a D88 1024B read");
    bad = 0;
    for (i = 0; i < 1024; i = i + 1) begin
      if (rx_buf[i] !== d88_img[D88_DATA + i]) begin
        if (bad < 4)
          $display("  FAIL: T3a D88 read byte %0d got %02x, expected %02x",
                   i, rx_buf[i], d88_img[D88_DATA + i]);
        bad = bad + 1;
      end
    end
    if (bad != 0) fails = fails + 1;

    // ---- T3b: D88 1024 B WRITE straddling 3 blocks, adv while !rdy at byte 511 and byte 1023 (emit_left==1) ----
    run_write_with_stalls(2'd1, 8'd0, 8'd0, 8'd1, 8'd3, 2, 511, 1023, "T3b D88 1024B write");
    for (i = 0; i < 1024; i = i + 1) d88_exp[D88_DATA + i] = p_wr(2, i);
    bad = 0;
    for (i = 0; i < D88_SPAN; i = i + 1) begin
      if (d88_img[i] !== d88_exp[i]) begin
        if (bad < 4)
          $display("  FAIL: T3b D88 image byte %0d got %02x, expected %02x",
                   i, d88_img[i], d88_exp[i]);
        bad = bad + 1;
      end
    end
    if (bad != 0) fails = fails + 1;

    // ---- T4: Default strict instance (ASSERT_ADV_RDY=1) clean read respecting rdy ----
    got = 0;
    @(negedge clk);
    s_r = 8'd1; s_n = 8'd3; s_req_wr = 1'b0; s_req = 1'b1;
    @(negedge clk);
    s_req = 1'b0;
    k = 0;
    while (!s_ready && (k < 200000)) begin
      if (s_rdy) begin
        if (got < 1024) rx_buf[got] = s_dout;
        s_adv = 1'b1; @(negedge clk); s_adv = 1'b0;
        got = got + 1;
      end else begin
        @(negedge clk);
      end
      k = k + 1;
    end
    if (!s_ready || s_err || (got != 1024)) begin
      $display("  FAIL: T4 strict clean read failed (ready=%0b err=%0b got=%0d)", s_ready, s_err, got);
      fails = fails + 1;
    end
    bad = 0;
    for (i = 0; i < 1024; i = i + 1) begin
      if (rx_buf[i] !== raw_img[i]) bad = bad + 1;
    end
    if (bad != 0) begin
      $display("  FAIL: T4 strict clean read had %0d mismatched byte(s)", bad);
      fails = fails + 1;
    end

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_FDD_ADV_NOTRDY: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_FDD_ADV_NOTRDY: FAIL (%0d failures)", fails);
    end
  end

endmodule

`default_nettype wire
