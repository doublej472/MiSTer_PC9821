`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GVRAM:
// The one four-plane GVRAM datapath: a CPU plane-window store becomes one D1 column access per enabled byte and lands in that plane's byte lane of the byte-interleaved word at gvram_base + page*0x20000 + 4*column, the per-plane byte enables gate writes, a page-1 store lands on page 1 and leaves page 0 alone, the GRCG and the EGC BOTH reach all four planes through the same port (a TDW fill, an RMW merge with and without the old value, the active-low plane mask including the all-disabled no-op, the fold of a GRCG store through the R, G and E windows to all four planes, and an EGC 0x1400 WS_PATREG fill), and the scanout fetches 80 columns of a line into a ping-pong buffer one line ahead (its request rate is not measured) and advances that buffer EXACTLY ONCE per line tick, however wide the producer's pulse is -- a multi-clk_sys LEVEL (which pc9821_system used to send, and which is why games bounced) must not advance it twice. It does NOT cover the pixel pipeline, the palette or the compositor, which are a later lane's.
module tb_pc9821_gvram;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  localparam [31:0] GVRAM_BASE = 32'h0300_0000;

  // ==== DUT ====
  reg        access_page = 0;
  reg  [1:0] win_plane = 0;
  reg [14:0] win_offset = 0;
  reg [31:0] cpu_din = 0;
  reg  [3:0] cpu_be = 4'hF;
  reg        cpu_line_read = 0;
  reg        cpu_valid = 0, cpu_write = 0;
  wire [31:0]  cpu_dout;
  wire [31:0] cpu_line_word;
  wire         cpu_ready, cpu_resp_valid, cpu_line_word_valid;

  reg        grcg_we = 0;
  reg  [7:0] grcg_addr = 0, grcg_din = 0;

  reg        egc_gate = 0;
  reg [15:0] egc_access = 16'hFFFF, egc_fgbg = 0, egc_ope = 0,
             egc_fg = 0, egc_mask = 16'hFFFF, egc_bg = 0,
             egc_sft = 0, egc_leng = 0;
  reg        egc_shift_we = 0;

  reg        scan_enable = 0, scan_line_tick = 0, scan_page = 0;
  reg [14:0] scan_line_base = 0;
  reg  [6:0] line_rd_addr = 0;
  reg        line_rd_sel = 0;
  wire [31:0] line_data;
  wire        line_sel, line_ready;

  wire        dut_walk_start, dut_walk_cycle;

  pc9821_gvram_dut #(.SYS_CLOCK_HZ(100_000_000)) dut (
      .clk(clk), .reset(reset),
      .access_page(access_page),
      .win_plane(win_plane), .win_offset(win_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be), .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid), .cpu_write(cpu_write),
      .cpu_dout(cpu_dout), .cpu_line_word(cpu_line_word),
      .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid),
      .cpu_line_word_valid(cpu_line_word_valid),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .egc_gate(egc_gate), .egc_access(egc_access), .egc_fgbg(egc_fgbg),
      .egc_ope(egc_ope), .egc_fg(egc_fg), .egc_mask(egc_mask),
      .egc_bg(egc_bg), .egc_sft(egc_sft), .egc_leng(egc_leng),
      .egc_shift_we(egc_shift_we),
      .scan_enable(scan_enable), .scan_line_tick(scan_line_tick),
      .scan_page(scan_page), .scan_line_base(scan_line_base),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready),
      .dbg_walk_start(dut_walk_start), .dbg_walk_cycle(dut_walk_cycle)
  );

  integer gw_cnt = 0, gc_cnt = 0;
  always @(posedge clk) begin
    if (dut_walk_start) gw_cnt <= gw_cnt + 1;
    if (dut_walk_cycle) gc_cnt <= gc_cnt + 1;
  end

  // ==== STIMULUS ====
  integer errors = 0;

  task automatic fail(input [8*160-1:0] what);
    begin
      $display("FAIL %0s", what);
      errors = errors + 1;
    end
  endtask

  task automatic port_w(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk);
      grcg_addr = a;
      grcg_din  = d;
      grcg_we   = 1;
      @(negedge clk);
      grcg_we   = 0;
    end
  endtask

  task automatic put_tiles(input [7:0] b, input [7:0] r, input [7:0] g, input [7:0] e);
    begin
      port_w(8'h7E, b);
      port_w(8'h7E, r);
      port_w(8'h7E, g);
      port_w(8'h7E, e);
    end
  endtask

  task automatic cpu_store(input [1:0] plane, input [14:0] off,
                           input [31:0] data, input [3:0] be);
    begin
      @(negedge clk);
      win_plane = plane;
      win_offset = off;
      cpu_din   = data;
      cpu_be    = be;
      cpu_write = 1;
      cpu_valid = 1;
      @(posedge clk);
      #1;
      while (!cpu_ready) begin
        @(posedge clk);
        #1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be    = 4'hF;
      while ((dut.u_arb.gstate != 3'd0) || dut.u_arb.m_mode || (dut.u_arb.cs != 4'd0) ||
             (dut.u_grcg.gstate != 4'd0) || (dut.u_egc.state != 4'd0)) @(posedge clk);
      repeat (4) @(posedge clk);
    end
  endtask

  task automatic cpu_load(input [1:0] plane, input [14:0] off, input [3:0] be,
                          output [31:0] data);
    begin
      // 0x7C = 0 before every plane read-back: with the GRCG armed at 0x80 the SAME
      // plane-window read is NP2kai's memtcr tile-compare, not the plane byte.
      port_w(8'h7C, 8'h00);
      @(negedge clk);
      win_plane = plane;
      win_offset = off;
      cpu_write = 0;
      cpu_be    = be;
      cpu_valid = 1;
      @(posedge clk);
      #1;
      while (!cpu_ready) begin
        @(posedge clk);
        #1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_be    = 4'hF;
      #1;
      while (!cpu_resp_valid) begin
        @(posedge clk);
        #1;
      end
      data = cpu_dout;
      @(negedge clk);
      repeat (4) @(posedge clk);
    end
  endtask

  task automatic expect_planes(input [14:0] off,
                               input [31:0] b, input [31:0] r,
                               input [31:0] g, input [31:0] e);
    reg [31:0] rb, rr, rg, re;
    reg [31:0] d;
    begin
      cpu_load(2'd0, off, 4'hF, d); rb = d;
      cpu_load(2'd1, off, 4'hF, d); rr = d;
      cpu_load(2'd2, off, 4'hF, d); rg = d;
      cpu_load(2'd3, off, 4'hF, d); re = d;
      if (rb !== b || rr !== r || rg !== g || re !== e) begin
        $display("FAIL planes at off %04x: got B=%08x R=%08x G=%08x E=%08x want B=%08x R=%08x G=%08x E=%08x",
                 off, rb, rr, rg, re, b, r, g, e);
        errors = errors + 1;
      end
    end
  endtask

  task automatic read_line_col(input sel, input [6:0] a, output [31:0] v);
    begin
      line_rd_sel = sel;
      line_rd_addr = a;
      @(posedge clk);
      #1;
      v = line_data;
    end
  endtask

  task automatic put_byte(input [1:0] plane, input [14:0] off, input [7:0] val);
    begin
      cpu_store(plane, off, {24'd0, val} << (off[1:0] * 8), 4'b0001 << off[1:0]);
    end
  endtask

  task automatic fill_all(input [31:0] v);
    integer pl;
    begin
      egc_gate = 0;
      port_w(8'h7C, 8'h00);
      begin
        for (pl = 0; pl < 4; pl = pl + 1) begin
          access_page = 0;
          for (mi = 0; mi < 9216; mi = mi + 1)
            cpu_store(pl[1:0], mi[14:0], v, 4'hF);
          access_page = 1;
          for (mi = 0; mi < 9216; mi = mi + 1)
            cpu_store(pl[1:0], mi[14:0], v, 4'hF);
          access_page = 0;
        end
      end
    end
  endtask

  integer mi;
  integer c, n;
  integer w;
  integer gw0, gc0;
  reg [31:0] d, rd;
  reg [31:0] exp_word;
  reg        prev_tick_sel;
  reg        sel_before;

  initial begin
    repeat (4) @(posedge clk);
    reset = 0;
    repeat (4) @(posedge clk);
    fill_all(32'h0000_0000);

    cpu_store(2'd0, 15'h0100, 32'h1122_3344, 4'hF);
    expect_planes(15'h0100, 32'h1122_3344, 32'h0, 32'h0, 32'h0);

    cpu_store(2'd2, 15'h0100, 32'h5566_7788, 4'hF);
    expect_planes(15'h0100, 32'h1122_3344, 32'h0, 32'h5566_7788, 32'h0);

    cpu_store(2'd1, 15'h0200, 32'hAABB_CCDD, 4'b0011);
    expect_planes(15'h0200, 32'h0, 32'h0000_CCDD, 32'h0, 32'h0);

    access_page = 1;
    cpu_store(2'd0, 15'h0100, 32'hDEAD_BEEF, 4'hF);
    expect_planes(15'h0100, 32'hDEAD_BEEF, 32'h0, 32'h0, 32'h0);
    access_page = 0;
    expect_planes(15'h0100, 32'h1122_3344, 32'h0, 32'h5566_7788, 32'h0);

    fill_all(32'hDEAD_BEEF);
    port_w(8'h7C, 8'h80);
    put_tiles(8'h00, 8'h00, 8'h00, 8'h00);
    cpu_store(2'd0, 15'h0300, 32'hFFFF_FFFF, 4'hF);
    expect_planes(15'h0300, 32'h0, 32'h0, 32'h0, 32'h0);

    port_w(8'h7C, 8'h80);
    put_tiles(8'h11, 8'h22, 8'h33, 8'h44);
    cpu_store(2'd0, 15'h0400, 32'h0000_0000, 4'hF);
    expect_planes(15'h0400, 32'h1111_1111, 32'h2222_2222,
                  32'h3333_3333, 32'h4444_4444);

    // A store through ANY window aliases to all four planes (NP2kai mem/memvram.c:42,107,143). The intensity window included.
    port_w(8'h7C, 8'h80);
    put_tiles(8'h55, 8'h55, 8'h55, 8'h55);
    cpu_store(2'd3, 15'h0500, 32'hFFFF_FFFF, 4'hF);
    expect_planes(15'h0500, 32'h5555_5555, 32'h5555_5555,
                  32'h5555_5555, 32'h5555_5555);
    port_w(8'h7C, 8'h80);
    put_tiles(8'h66, 8'h67, 8'h68, 8'h69);
    cpu_store(2'd1, 15'h0510, 32'h0000_0000, 4'hF);
    expect_planes(15'h0510, 32'h6666_6666, 32'h6767_6767,
                  32'h6868_6868, 32'h6969_6969);
    port_w(8'h7C, 8'h80);
    put_tiles(8'h9A, 8'h9B, 8'h9C, 8'h9D);
    cpu_store(2'd2, 15'h0520, 32'h0000_0000, 4'hF);
    expect_planes(15'h0520, 32'h9A9A_9A9A, 32'h9B9B_9B9B,
                  32'h9C9C_9C9C, 32'h9D9D_9D9D);

    // RMW with data 0xFF is the tile whatever the old value was, so it needs no
    // read: TH01's own clear (th01/hardware/graph.cpp:257-264).
    fill_all(32'hA5A5_A5A5);
    port_w(8'h7C, 8'hC0);
    put_tiles(8'h00, 32'h00, 8'h00, 8'h00);
    cpu_store(2'd0, 15'h0600, 32'hFFFF_FFFF, 4'hF);
    expect_planes(15'h0600, 32'h0, 32'h0, 32'h0, 32'h0);

    fill_all(32'hF0F0_F0F0);
    port_w(8'h7C, 8'hC0);
    put_tiles(8'hAA, 8'hBB, 8'hCC, 8'hDD);

    cpu_store(2'd0, 15'h0700, 32'h0F0F_0F0F, 4'hF);
    expect_planes(15'h0700, 32'hFAFA_FAFA, 32'hFBFB_FBFB,
                  32'hFCFC_FCFC, 32'hFDFD_FDFD);

    fill_all(32'h0000_0000);
    port_w(8'h7C, 8'h8E);
    put_tiles(8'h3C, 8'h3C, 8'h3C, 8'h3C);
    cpu_store(2'd0, 15'h0800, 32'hFFFF_FFFF, 4'hF);
    expect_planes(15'h0800, 32'h3C3C_3C3C, 32'h0, 32'h0, 32'h0);

    fill_all(32'h0000_0000);
    port_w(8'h7C, 8'h80 | 8'h8F);
    put_tiles(8'h77, 8'h77, 8'h77, 8'h77);

    cpu_store(2'd0, 15'h0900, 32'hFFFF_FFFF, 4'hF);
    // Mode bits 0-3 all SET disable all four planes (NP2kai grcg: a plane is written only while
    // its bit is clear), so nothing at 0x0900 changes - neither the tiles nor the CPU's 0xFF.
    expect_planes(15'h0900, 32'h0, 32'h0, 32'h0, 32'h0);

    port_w(8'h7C, 8'h00);
    fill_all(32'h0000_0000);
    cpu_store(2'd0, 15'h0A00, 32'h0BAD_F00D, 4'hF);
    expect_planes(15'h0A00, 32'h0BAD_F00D, 32'h0, 32'h0, 32'h0);

    fill_all(32'h0000_0000);
    port_w(8'h7C, 8'h00);
    egc_access    = 16'h0000;
    egc_ope       = 16'h1400;
    egc_fgbg      = 16'h4000;
    egc_fg        = 16'h000F;
    egc_mask      = 16'hFFFF;
    egc_leng      = 16'h0FFF;
    egc_sft       = 16'h0000;
    egc_shift_we  = 1; @(negedge clk); egc_shift_we = 0;
    egc_gate      = 1;
    cpu_store(2'd0, 15'h0B00, 32'h0000_0000, 4'hF);
    egc_gate      = 0;
    expect_planes(15'h0B00, 32'hFFFF_FFFF, 32'hFFFF_FFFF,
                  32'hFFFF_FFFF, 32'hFFFF_FFFF);

    cpu_load(2'd1, 15'h0B00, 4'hF, rd);
    if (rd !== 32'hFFFF_FFFF)
      fail("an EGC-gated read did not return the plane's bytes");

    cpu_load(2'd0, 15'h0B00, 4'hF, rd);

    fill_all(32'h0000_0000);
    for (c = 0; c < 80; c = c + 1) begin
      put_byte(2'd0, 15'h2000 + c[14:0], c[7:0] ^ 8'h03);
      put_byte(2'd1, 15'h2000 + c[14:0], c[7:0] ^ 8'h0C);
      put_byte(2'd2, 15'h2000 + c[14:0], c[7:0] ^ 8'h30);
      put_byte(2'd3, 15'h2000 + c[14:0], c[7:0] ^ 8'hC0);
    end

    cpu_store(2'd0, 15'h2200, 32'h1234_5678, 4'hF);

    scan_enable    = 1;
    scan_page      = 0;
    scan_line_base = 15'h2000;

    @(negedge clk);
    scan_line_tick = 1;
    @(negedge clk);
    scan_line_tick = 0;
    for (n = 0; n < 2000 && !line_ready; n = n + 1) @(posedge clk);
    if (!line_ready)
      fail("the line fetch never signalled a complete line");

    line_rd_sel = ~line_sel;
    for (c = 0; c < 80; c = c + 1) begin
      line_rd_addr = c[6:0];
      @(posedge clk);
      #1;
      exp_word = {c[7:0] ^ 8'hC0, c[7:0] ^ 8'h30, c[7:0] ^ 8'h0C, c[7:0] ^ 8'h03};
      if (line_data !== exp_word) begin
        $display("FAIL line column %0d: got %08x want %08x", c, line_data, exp_word);
        errors = errors + 1;
      end
    end

    for (c = 0; c < 80; c = c + 1) begin
      put_byte(2'd0, 15'h2100 + c[14:0], c[7:0] ^ 8'h10);
      put_byte(2'd1, 15'h2100 + c[14:0], c[7:0] ^ 8'h20);
      put_byte(2'd2, 15'h2100 + c[14:0], c[7:0] ^ 8'h40);
      put_byte(2'd3, 15'h2100 + c[14:0], c[7:0] ^ 8'h80);
    end
    prev_tick_sel = line_sel;
    scan_line_base = 15'h2100;
    @(negedge clk);
    scan_line_tick = 1;
    @(negedge clk);
    scan_line_tick = 0;
    if (line_sel === prev_tick_sel)
      fail("the line tick did not swap the displayed buffer");
    for (n = 0; n < 2000; n = n + 1) @(posedge clk);
    for (c = 0; c < 80; c = c + 1) begin
      read_line_col(line_sel, c[6:0], d);
      exp_word = {c[7:0] ^ 8'hC0, c[7:0] ^ 8'h30, c[7:0] ^ 8'h0C, c[7:0] ^ 8'h03};
      if (d !== exp_word) begin
        $display("FAIL displayed buffer column %0d: got %08x want %08x",
                 c, d, exp_word);
        errors = errors + 1;
      end
      read_line_col(~line_sel, c[6:0], d);
      exp_word = {c[7:0] ^ 8'h80, c[7:0] ^ 8'h40, c[7:0] ^ 8'h20, c[7:0] ^ 8'h10};
      if (d !== exp_word) begin
        $display("FAIL prefetched buffer column %0d: got %08x want %08x",
                 c, d, exp_word);
        errors = errors + 1;
      end
    end

    //    pitch == 80 (NP2kai's pitch rule).
    scan_line_base = 15'h2200;
    @(negedge clk);
    scan_line_tick = 1;
    @(negedge clk);
    scan_line_tick = 0;
    for (n = 0; n < 2000; n = n + 1) @(posedge clk);
    for (c = 0; c < 80; c = c + 1) begin
      read_line_col(line_sel, c[6:0], d);
      exp_word = {c[7:0] ^ 8'h80, c[7:0] ^ 8'h40, c[7:0] ^ 8'h20, c[7:0] ^ 8'h10};
      if (d !== exp_word) begin
        $display("FAIL re-based display column %0d: got %08x want %08x",
                 c, d, exp_word);
        errors = errors + 1;
      end
    end
    read_line_col(~line_sel, 7'd0, d);
    if (d !== 32'h0000_0078) begin
      $display("FAIL the re-based line read %08x, want the blue byte 0x78", d);
      errors = errors + 1;
    end

    fill_all(32'h0000_0000);
    put_byte(2'd0, 15'h3000, 8'hA5);
    put_byte(2'd0, 15'h3100, 8'h5A);

    for (w = 1; w <= 4; w = w + 1) begin
      sel_before = line_sel;
      scan_line_base = 15'h3000;
      @(negedge clk);
      scan_line_tick = 1;
      repeat (w) @(negedge clk);
      scan_line_tick = 0;
      if (line_sel === sel_before) begin
        $display("FAIL tick width %0d advanced the displayed buffer 0 times, want 1", w);
        errors = errors + 1;
      end
      repeat (900) @(posedge clk);
    end

    scan_line_base = 15'h3100;
    @(negedge clk);
    scan_line_tick = 1;
    @(negedge clk);
    scan_line_tick = 0;
    repeat (900) @(posedge clk);
    read_line_col(line_sel, 7'd0, d);
    if ((d & 32'h0000_00FF) !== 32'h0000_00A5) begin
      $display("FAIL the tick's line did not reach the display: col0 = %08x, want blue A5", d);
      errors = errors + 1;
    end

    port_w(8'h7C, 8'h00);
    gw0 = gw_cnt; gc0 = gc_cnt;
    cpu_store(2'd0, 15'h4000, 32'h1122_3344, 4'hF);
    if (gw_cnt - gw0 != 1 || gc_cnt - gc0 != 4) begin
      $display("FAIL a plain dword store reported GW/GC %0d/%0d, want 1/4",
               gw_cnt - gw0, gc_cnt - gc0);
      errors = errors + 1;
    end
    gw0 = gw_cnt; gc0 = gc_cnt;
    cpu_store(2'd0, 15'h4000, 32'h0000_0044, 4'h1);
    if (gw_cnt - gw0 != 1 || gc_cnt - gc0 != 1) begin
      $display("FAIL a plain byte store reported GW/GC %0d/%0d, want 1/1",
               gw_cnt - gw0, gc_cnt - gc0);
      errors = errors + 1;
    end
    port_w(8'h7C, 8'hC0);
    put_tiles(8'h11, 8'h22, 8'h44, 8'h88);
    gw0 = gw_cnt; gc0 = gc_cnt;
    cpu_store(2'd0, 15'h4000, 32'h0000_0000, 4'hF);
    if (gw_cnt != gw0 || gc_cnt != gc0) begin
      $display("FAIL a no-op GRCG RMW store reported GW/GC %0d/%0d, want none",
               gw_cnt - gw0, gc_cnt - gc0);
      errors = errors + 1;
    end
    port_w(8'h7C, 8'h00);
    repeat (8) @(posedge clk);

    put_byte(2'd0, 15'h1000, 8'h3C);
    scan_line_base = 15'h1000;
    scan_enable    = 0;
    repeat (4) @(posedge clk);
    if (line_ready) begin
      $display("FAIL line_ready stayed high with the scanout disabled");
      errors = errors + 1;
    end
    scan_enable = 1;
    for (n = 0; n < 400 && !line_ready; n = n + 1) @(posedge clk);
    if (!line_ready) begin
      $display("FAIL the re-enabled scanout did not fetch a line without a line tick");
      errors = errors + 1;
    end else begin
      read_line_col(~line_sel, 7'd0, d);
      if ((d & 32'h0000_00FF) !== 32'h0000_003C) begin
        $display("FAIL the re-armed fetch did not take the current line's base: col0 = %08x, want blue 3C",
                 d);
        errors = errors + 1;
      end else
        $display("  re-arm: line_ready %0d clk_sys after DISP rose with no line tick", n);
    end

    // ==== CHECKS ====
    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GVRAM: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_GVRAM: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_GVRAM: TIMEOUT");
  end

endmodule
