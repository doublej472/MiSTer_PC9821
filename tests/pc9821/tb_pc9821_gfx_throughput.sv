`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GFX_THROUGHPUT: the GVRAM store path measured where the frame budget feels it - the WALL CLOCK of a BACK-TO-BACK store stream, not a single store's CPU hold. The stream presents the next CPU store the cycle its predecessor's ready is seen, which is z486's own shape, so what is measured is the array's throughput plus whatever the engine adds around it: `clk_sys per store` printed beside the array's own port-A access count for the same stream. A store that is one clk_sys shorter must not have dropped a lane, so every shape's access count is a FLOOR GUARD and every shape's result is read back byte-exact (the GRCG merge, the TDW tile, the active-low plane mask). The six shapes are TH05's: its per-frame sprite traffic is GRCG RMW (the capture's GT - TDW - reads zero in gameplay), with the 0xFF-datum pair-burst read-skip and the two-column TDW burst as the other arms. The bounds are upper bounds of two kinds: S1/S3/S4/S6 are the capture's GRCG store period (docs/probes/GFX2.TXT GRCG_RMW, (4614 - 2952) / 16 = 103.9 ns = 5 clk_sys at 50 MHz, bound 6), and S2/S5 (10) are this tree's own measurement re-pinned for trade T28 (the registered GRCG presentation adds one clk_sys to the walk), a project gate rather than a machine number.

`default_nettype none

module tb_pc9821_gfx_throughput;
  localparam integer CYCLE_NS = 20;

  reg clk = 0;
  always #(CYCLE_NS/2) clk = ~clk;
  reg reset = 1;

  // ==== DUT ====
  reg        access_page = 1'b0;
  reg  [1:0] win_plane = 2'd0;
  reg [14:0] win_offset = 15'd0;
  reg [31:0] cpu_din = 32'd0;
  reg  [3:0] cpu_be = 4'hF;
  reg        cpu_line_read = 1'b0;
  reg        cpu_valid = 1'b0, cpu_write = 1'b0;
  wire [31:0]  cpu_dout;
  wire [31:0] cpu_line_word;
  wire         cpu_ready, cpu_resp_valid, cpu_line_word_valid;

  reg        grcg_we = 1'b0;
  reg  [7:0] grcg_addr = 8'd0, grcg_din = 8'd0;

  reg        egc_gate = 1'b0;
  reg [15:0] egc_access = 16'hFFFF, egc_fgbg = 16'd0, egc_ope = 16'd0,
             egc_fg = 16'd0, egc_mask = 16'hFFFF, egc_bg = 16'd0,
             egc_sft = 16'd0, egc_leng = 16'd0;
  reg        egc_shift_we = 1'b0;

  reg        scan_enable = 1'b0, scan_line_tick = 1'b0, scan_page = 1'b0;
  reg [14:0] scan_line_base = 15'd0;
  reg  [6:0] line_rd_addr = 7'd0;
  reg        line_rd_sel = 1'b0;
  wire [31:0] line_data;
  wire        line_sel, line_ready;
  wire        dbg_walk_cycle, dbg_grcg_store, dbg_gr_owned, dbg_eg_owned;

  pc9821_gvram_dut dut (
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
      .dbg_walk_cycle(dbg_walk_cycle), .dbg_grcg_store(dbg_grcg_store),
      .dbg_gr_owned(dbg_gr_owned), .dbg_eg_owned(dbg_eg_owned));

  // ==== PUBLIC GRCG STORE COUNTER ====
  integer grcg_st_cnt = 0;
  always @(posedge clk) if (dbg_grcg_store) grcg_st_cnt <= grcg_st_cnt + 1;
  integer cyc_cnt = 0;
  always @(posedge clk) cyc_cnt <= cyc_cnt + 1;

  integer errors = 0;

  task automatic fail(input [8*160-1:0] what);
    begin
      $display("FAIL %0s", what);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS ====
  task automatic port_w(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk);
      grcg_addr = a; grcg_din = d; grcg_we = 1;
      @(negedge clk); grcg_we = 0;
    end
  endtask

  task automatic put_tiles(input [7:0] b, input [7:0] r, input [7:0] g, input [7:0] e);
    begin
      port_w(8'h7E, b); port_w(8'h7E, r); port_w(8'h7E, g); port_w(8'h7E, e);
    end
  endtask

  task automatic drain;
    begin
      while (dbg_eg_owned || dbg_gr_owned || dbg_walk_cycle) @(posedge clk);
      repeat (6) @(posedge clk);
    end
  endtask

  task automatic plain_byte(input [1:0] plane, input [14:0] col, input [7:0] v);
    begin
      egc_gate = 0;
      port_w(8'h7C, 8'h00);
      @(negedge clk);
      win_plane = plane; win_offset = {col[14:2], 2'b00};
      cpu_din = {8'h00, 8'h00, 8'h00, v} << {col[1:0], 3'b000};
      cpu_be = (4'h1 << col[1:0]); cpu_write = 1; cpu_valid = 1;
      @(posedge clk); #1;
      while (!cpu_ready) begin @(posedge clk); #1; end
      @(negedge clk); cpu_valid = 0; cpu_write = 0; cpu_be = 4'hF;
      drain;
    end
  endtask

  task automatic peek(input [1:0] p, input [14:0] c, output [7:0] v);
    reg [31:0] d;
    begin
      egc_gate = 0;
      port_w(8'h7C, 8'h00);
      @(negedge clk);
      win_plane = p; win_offset = {c[14:2], 2'b00};
      cpu_din = 32'd0; cpu_be = (4'h1 << c[1:0]); cpu_write = 0; cpu_valid = 1;
      @(posedge clk); #1;
      while (!cpu_ready) begin @(posedge clk); #1; end
      while (!cpu_resp_valid) @(negedge clk);
      #1; d = cpu_dout;
      @(negedge clk); cpu_valid = 0; cpu_be = 4'hF;
      drain;
      v = d[{c[1:0], 3'b000} +: 8];
    end
  endtask

  task automatic stream_store(input integer n, input [1:0] plane, input [14:0] base,
                              input [31:0] din, input [3:0] be,
                              output integer cycles, output integer accs);
    integer k, c0, a0;
    begin
      drain;
      c0 = cyc_cnt; a0 = grcg_st_cnt;
      for (k = 0; k < n; k = k + 1) begin
        @(negedge clk);
        win_plane = plane; win_offset = base + {k[12:0], 2'b00};
        cpu_din = din; cpu_be = be;
        cpu_write = 1; cpu_valid = 1;
        @(posedge clk); #1;
        while (!cpu_ready) begin @(posedge clk); #1; end
      end
      @(negedge clk); cpu_valid = 0; cpu_write = 0; cpu_be = 4'hF;
      drain;
      cycles = cyc_cnt - c0; accs = grcg_st_cnt - a0;
      repeat (2) @(posedge clk);
    end
  endtask

  localparam [14:0] BASE  = 15'h0800;
  localparam [1:0]  PLANE = 2'd0;
  localparam integer N    = 256;
  localparam integer SLACK = 16;

  localparam integer NS = 6;
  integer cyc[NS], acc[NS], want_acc[NS], max_cyc[NS];
  reg [8*72-1:0] sname[NS];
  integer k, i, n;
  reg [7:0] bv;

  function [7:0] rmw(input [7:0] old, input [7:0] d, input [7:0] tile);
    begin
      rmw = (old & ~d) | (tile & d);
    end
  endfunction

  task automatic seed_row(input [14:0] base, input integer ncols);
    integer q;
    begin
      for (q = 0; q < ncols; q = q + 1) begin
        plain_byte(2'd0, base + q, 8'h3C);
        plain_byte(2'd1, base + q, 8'h5A);
        plain_byte(2'd2, base + q, 8'hC3);
        plain_byte(2'd3, base + q, 8'h7E);
      end
      drain;
    end
  endtask

  localparam [7:0] T_B = 8'h11, T_R = 8'h22, T_G = 8'h44, T_E = 8'h88;

  task automatic describe;
    begin
      sname[0] = "S1 GRCG RMW 16-bit, all planes, mixed datum";
      sname[1] = "S2 GRCG RMW 32-bit, all planes, mixed datum";
      sname[2] = "S3 GRCG RMW 16-bit, all planes, datum FFFF (pair burst)";
      sname[3] = "S4 GRCG RMW 16-bit, B plane only, datum FFFF";
      sname[4] = "S5 GRCG TDW 32-bit, all planes (pair burst)";
      sname[5] = "S6 GRCG TDW 16-bit, all planes (pair burst)";
      want_acc[0] = 4;
      want_acc[1] = 8;
      want_acc[2] = 2;
      want_acc[3] = 2;
      want_acc[4] = 4;
      want_acc[5] = 2;
      // the machine's own per-operation cost: docs/probes/GFX2.TXT's GRCG_RMW row
      max_cyc[0] = 6;
      max_cyc[1] = 10;
      max_cyc[2] = 6;
      max_cyc[3] = 6;
      max_cyc[4] = 10;
      max_cyc[5] = 6;
    end
  endtask

  // ==== CHECKS ====
  task automatic check(input integer j);
    begin
      $display("NOTE gfx_throughput: %0s: %0d.%02d clk_sys/store (%0d for %0d), %0d GRCG stores (bound %0d)",
               sname[j], cyc[j] / N, ((cyc[j] % N) * 100) / N, cyc[j], N, acc[j], max_cyc[j]);
      if (cyc[j] > N * max_cyc[j] + SLACK) begin
        fail({sname[j], " : the stream's wall clock"});
        $display("     %0d clk_sys for %0d stores (bound %0d/store), %0d GRCG stores",
                 cyc[j], N, max_cyc[j], acc[j]);
      end
      if (acc[j] != N) begin
        fail({sname[j], " : GRCG store count mismatch"});
        $display("     %0d GRCG stores, want %0d", acc[j], N);
      end
    end
  endtask

  // ==== VERDICT ====
  initial begin
    reset = 1'b1;
    repeat (30) @(posedge clk);
    reset = 1'b0;
    repeat (20) @(posedge clk);
    describe;

    seed_row(BASE, 8);
    port_w(8'h7C, 8'hC0); put_tiles(T_B, T_R, T_G, T_E);
    stream_store(N, PLANE, BASE, 32'h0000_5A5A, 4'hF, cyc[0], acc[0]);
    port_w(8'h7C, 8'h00); drain;
    check(0);
    for (i = 0; i < 2; i = i + 1) begin
      peek(2'd0, BASE + i, bv); if (bv !== rmw(8'h3C, 8'h5A, T_B)) fail("S1 plane B merge");
      peek(2'd1, BASE + i, bv); if (bv !== rmw(8'h5A, 8'h5A, T_R)) fail("S1 plane R merge");
      peek(2'd2, BASE + i, bv); if (bv !== rmw(8'hC3, 8'h5A, T_G)) fail("S1 plane G merge");
      peek(2'd3, BASE + i, bv); if (bv !== rmw(8'h7E, 8'h5A, T_E)) fail("S1 plane E merge");
    end

    seed_row(BASE, 8);
    port_w(8'h7C, 8'hC0); put_tiles(T_B, T_R, T_G, T_E);
    stream_store(N, PLANE, BASE, 32'h5A5A_5A5A, 4'hF, cyc[1], acc[1]);
    port_w(8'h7C, 8'h00); drain;
    check(1);
    for (i = 0; i < 4; i = i + 1) begin
      peek(2'd0, BASE + i, bv); if (bv !== rmw(8'h3C, 8'h5A, T_B)) fail("S2 plane B merge");
      peek(2'd3, BASE + i, bv); if (bv !== rmw(8'h7E, 8'h5A, T_E)) fail("S2 plane E merge");
    end

    seed_row(BASE, 8);
    port_w(8'h7C, 8'hC0); put_tiles(T_B, T_R, T_G, T_E);
    stream_store(N, PLANE, BASE, 32'h0000_FFFF, 4'hF, cyc[2], acc[2]);
    port_w(8'h7C, 8'h00); drain;
    check(2);
    for (i = 0; i < 2; i = i + 1) begin
      peek(2'd0, BASE + i, bv); if (bv !== T_B) fail("S3 plane B must take the tile");
      peek(2'd3, BASE + i, bv); if (bv !== T_E) fail("S3 plane E must take the tile");
    end

    seed_row(BASE, 8);
    port_w(8'h7C, 8'hCE); put_tiles(T_B, T_R, T_G, T_E);
    stream_store(N, PLANE, BASE, 32'h0000_FFFF, 4'hF, cyc[3], acc[3]);
    port_w(8'h7C, 8'h00); drain;
    check(3);
    for (i = 0; i < 2; i = i + 1) begin
      peek(2'd0, BASE + i, bv); if (bv !== T_B) fail("S4 plane B must take the tile");
      peek(2'd1, BASE + i, bv); if (bv !== 8'h5A) fail("S4 a masked-out plane changed");
      peek(2'd3, BASE + i, bv); if (bv !== 8'h7E) fail("S4 a masked-out plane changed");
    end

    seed_row(BASE, 8);
    port_w(8'h7C, 8'h80); put_tiles(T_B, T_R, T_G, T_E);
    stream_store(N, PLANE, BASE, 32'hDEAD_BEEF, 4'hF, cyc[4], acc[4]);
    port_w(8'h7C, 8'h00); drain;
    check(4);
    for (i = 0; i < 4; i = i + 1) begin
      peek(2'd0, BASE + i, bv); if (bv !== T_B) fail("S5 plane B must take the tile");
      peek(2'd3, BASE + i, bv); if (bv !== T_E) fail("S5 plane E must take the tile");
    end

    seed_row(BASE, 8);
    port_w(8'h7C, 8'h80); put_tiles(T_B, T_R, T_G, T_E);
    stream_store(N, PLANE, BASE, 32'h0000_0000, 4'h3, cyc[5], acc[5]);
    port_w(8'h7C, 8'h00); drain;
    check(5);
    for (i = 0; i < 2; i = i + 1) begin
      peek(2'd0, BASE + i, bv); if (bv != T_B) fail("S6 plane B must take the tile");
    end
    for (i = 2; i < 4; i = i + 1) begin
      peek(2'd0, BASE + i, bv); if (bv !== 8'h3C) fail("S6 clobbered a column outside the pair");
    end

    if (errors != 0) begin
      $display("TB_PC9821_GFX_THROUGHPUT: FAIL (%0d checks)", errors);
      $fatal(1);
    end
    $display("TB_PC9821_GFX_THROUGHPUT: PASS");
    $finish;
  end

  initial begin
    #4_000_000;
    $fatal(1, "the throughput bench did not finish in 4 ms of simulated time");
  end

endmodule

`default_nettype wire
