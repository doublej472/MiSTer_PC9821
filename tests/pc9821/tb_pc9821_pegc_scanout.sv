`timescale 1ns/1ps
`include "sdram_sync_bench.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_PEGC_SCANOUT: the packed scanout fetches one 640-byte display line per raster line as SDRAM bursts on the fourth requester - 160 dwords from {display page, GDC line base[14:0], 3'b000} at peg_base (MAME pc9821.cpp:104-113's `(...) << 3` line addressing over the GDC's area partition, qemu pc98-vga.c:4426-4437's 640-byte pitch) - and serves the mixer's column walk byte-for-byte in dot order (one dword for its four dots, the byte picked by dot[1:0]), with the display page forced to 0 while the FF2 dat-0x68 VRAM-boundary f/f is set (MAME pc9821.cpp:98) and reachable at +0x40000 without it, ping-pong buffers so the displayed line survives while the next is fetched, and NO 200-line interleave (the references copy packed rows directly: qemu 4422-4438, MAME 100-123). The walk is repeated at TEN line-base alignments that put the line start at every position around a 512-dword row end - including the start where the 10-dword burst exactly fits the row - so the controller's mid-line row SPLIT and the packed page/base arithmetic are walked, not just one aligned case: a second segment read from the wrong row, an off-by-one column or a wrong-page read is a byte the walk cannot match. The packed page is TWO terms (pc9821_pegc_scan's line_base_new): the SCROLL walk's own page bit - the GDC2 start word's bit 14, gfx_walk_page - XOR the 0xA4 term MAME adds (pc9821.cpp:98,112), with the FF2 dat-0x68 f/f zeroing the 0xA4 TERM only (NP2kai's packed arm drops the 0xA4 term and its non-packed arm drops the walk bit - the recorded divergence); the page-flip legs pin that composition in all four term combinations. FAIL-FIRST: with the walk bit dropped (the pre-fix page term) the walk-1 fetch reads page 0 and every flip leg mismatches its tag. FAIL-FIRST: before pc9821_pegc_scan existed the mixer seam had no packed_idx at all. The run goes through the REAL sdram_sync_bridge (the controller on clk_sys) and the REAL src/memory/sdram.v on PORT 3, so the row-6 fourth-requester wiring is in the path. A line tick that lands while a port-3 request is presented and not yet taken defers the restart until that request is taken and its burst drains (the sdram_sync_bridge contract: valid and payload held to ready), and the next line is then fetched whole - FAIL-FIRST: the restart moved the address under the held request and the seam showed the wrong line.

// ==== DUT ====

module tb_pc9821_pegc_scanout;

  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg reset = 1;
  reg resetn = 0;

  reg        scan_enable = 0, scan_line_tick = 0;
  reg        scan_page = 0, page_force_zero = 0, scan_walk_page = 0;
  reg [14:0] scan_line_base = 0;
  reg  [6:0] line_rd_addr = 0;
  reg        line_rd_sel = 0;
  reg  [2:0] dot_in_col = 0;
  wire [7:0] packed_idx;
  wire       line_sel, line_ready;
  localparam [31:0] PEG_BASE = 32'h0200_0000;

  wire [16:0] p3_word_addr;
  wire [31:0] p3_addr = {PEG_BASE[31:19], p3_word_addr, 2'b00};
  wire [31:0] p3_din = 32'd0;
  wire  [3:0] p3_be = 4'hF;
  wire  [3:0] p3_burst4;
  wire  [7:0] p3_burst = {4'd0, p3_burst4};
  wire        p3_valid;
  wire        p3_write = 1'b0;
  wire        p3_ready, p3_resp_valid;
  wire [31:0] p3_dout;

  reg  [31:0] p0_addr = 0, p0_din = 0;
  reg   [3:0] p0_be = 4'hF;
  reg   [7:0] p0_burst = 8'd1;
  reg         p0_valid = 0, p0_write = 1;
  wire        p0_ready;
  wire [31:0] p0_dout;
  wire        p0_resp_valid;

  pc9821_pegc_scan dut (
      .clk(clk_sys), .reset(reset),
      .scan_enable(scan_enable), .scan_line_tick(scan_line_tick),
      .scan_page(scan_page), .page_force_zero(page_force_zero),
      .scan_walk_page(scan_walk_page),
      .scan_line_base(scan_line_base),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .dot_in_col(dot_in_col), .dot_ce(1'b0), .line_rd_act(1'b1),
      .packed_idx(packed_idx), .line_sel(line_sel), .line_ready(line_ready),
      .mem_word_addr(p3_word_addr), .mem_valid(p3_valid), .mem_burst(p3_burst4),
      .mem_ready(p3_ready), .mem_dout(p3_dout), .mem_resp_valid(p3_resp_valid)
  );

  wire busy;
  wire [15:0] DQ;
  wire [12:0] SDRAM_A;
  wire  [1:0] SDRAM_BA, SDRAM_DQM;
  wire        nWE, nRAS, nCAS, nCS, CKE;
  sdram_backend #(.SYS_CLOCK_HZ(`TB_SDRAM_FREQ), .FAST_GRADE(1'b0)) backend (
      .clk(clk_sys), .reset(~resetn), .warm_reset(1'b0),
      .refresh_allowed(1'b1), .busy(busy), .sdram_size(2'd2),
      .mem0_valid(p0_valid), .mem0_ready(p0_ready), .mem0_write(p0_write), .mem0_addr(p0_addr[26:0]),
      .mem0_din(p0_din), .mem0_din_hi(32'd0), .mem0_gath(1'b0), .mem0_gath_extra(441'd0),
      .mem0_dout(p0_dout), .mem0_resp_valid(p0_resp_valid),
      .mem0_be(p0_be), .mem0_burst(p0_burst[3:0]),
      .mem1_valid(1'b0), .mem1_ready(), .mem1_addr(27'd0),
      .mem1_dout(), .mem1_resp_valid(), .mem1_burst(4'd1),
      .mem2_valid(1'b0), .mem2_ready(), .mem2_write(1'b0), .mem2_addr(27'd0), .mem2_din(32'd0),
      .mem2_dout(), .mem2_resp_valid(), .mem2_be(4'hF),
      .mem3_valid(p3_valid), .mem3_ready(p3_ready), .mem3_addr(p3_addr[26:0]),
      .mem3_dout(p3_dout), .mem3_resp_valid(p3_resp_valid), .mem3_burst(p3_burst4),
      .sdram_dq(DQ), .sdram_a(SDRAM_A), .sdram_dqm(SDRAM_DQM), .sdram_ba(SDRAM_BA),
      .sdram_nwe(nWE), .sdram_nras(nRAS), .sdram_ncas(nCAS), .sdram_ncs(nCS),
      .sdram_cke(CKE)
  );

  sdram_chip_model #(.T_RP(`TB_CHIP_TRP), .T_WR(`TB_CHIP_TWR)) chip (
      .clk(clk_sys), .DQ(DQ), .A(SDRAM_A), .BA(SDRAM_BA),
      .nWE(nWE), .nRAS(nRAS), .nCAS(nCAS), .nCS(nCS)
  );

  integer errors = 0;
  integer k;
  reg [14:0] sw_base;
  reg  [7:0] sw_tag;

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_PEGC_SCANOUT: FAIL watchdog (the run did not finish)");
  end

  // ==== STIMULUS ====
  function automatic [7:0] line_byte(input tag, input [8:0] d, input [1:0] lane);
    begin
      line_byte = 8'h40 ^ d[7:0] ^ {lane, 6'b0} ^ (tag ? 8'hA5 : 8'h00);
    end
  endfunction
  function automatic [31:0] line_dword(input tag, input [8:0] d);
    begin
      line_dword = {line_byte(tag, d, 2'd3), line_byte(tag, d, 2'd2),
                    line_byte(tag, d, 2'd1), line_byte(tag, d, 2'd0)};
    end
  endfunction

  task automatic port0_store(input [31:0] a, input [31:0] d);
    integer g;
    begin
      @(negedge clk_sys);
      p0_addr = a; p0_din = d; p0_be = 4'hF; p0_write = 1; p0_valid = 1;
      g = 0; while (!p0_ready && g < 2000) begin @(negedge clk_sys); g = g + 1; end
      if (!p0_ready) $fatal(1, "TB_PC9821_PEGC_SCANOUT: no accept for preload %08x", a);
      @(negedge clk_sys); p0_valid = 0;
      repeat (2) @(negedge clk_sys);
    end
  endtask

  task automatic preload_line(input tag, input page, input [14:0] base);
    integer k;
    reg [18:0] off;
    begin
      off = {page, base, 3'b000};
      for (k = 0; k < 160; k = k + 1)
        port0_store(PEG_BASE + {13'd0, off} + 32'(k * 4), line_dword(tag, 9'(k)));
    end
  endtask

  task automatic fetch_line(input page, input [14:0] base, input force_zero,
                            input walk_page);
    integer g;
    begin
      scan_enable = 1'b0;
      @(negedge clk_sys);
      scan_page = page; scan_line_base = base; page_force_zero = force_zero;
      scan_walk_page = walk_page;
      scan_enable = 1'b1;
      @(negedge clk_sys);
      scan_line_tick = 1'b1;
      @(negedge clk_sys);
      scan_line_tick = 1'b0;
      g = 0;
      while (!line_ready && g < 4000) begin @(negedge clk_sys); g = g + 1; end
      if (!line_ready) $fatal(1, "TB_PC9821_PEGC_SCANOUT: a line never became ready");
    end
  endtask

  task automatic walk_line(input tag);
    integer n;
    begin
      line_rd_sel = line_sel;
      for (n = 0; n < 640; n = n + 1) begin
        @(negedge clk_sys);
        line_rd_addr = 7'(n / 8);
        dot_in_col = 3'(n % 8);
        @(posedge clk_sys);
        #1;
        if (packed_idx !== line_byte(tag, 9'(n / 4), n[1:0])) begin
          $display("FAIL byte %0d: packed_idx=%02x want %02x", n, packed_idx,
                   line_byte(tag, 9'(n / 4), n[1:0]));
          errors = errors + 1;
        end
      end
    end
  endtask

  reg sel0, sel1, sel2, sel3;

  function automatic [7:0] sweep_byte(input [7:0] tag, input [8:0] d, input [1:0] lane);
    begin
      sweep_byte = 8'h20 ^ tag ^ d[7:0] ^ {lane, 6'b0};
    end
  endfunction
  function automatic [31:0] sweep_dword(input [7:0] tag, input [8:0] d);
    begin
      sweep_dword = {sweep_byte(tag, d, 2'd3), sweep_byte(tag, d, 2'd2),
                     sweep_byte(tag, d, 2'd1), sweep_byte(tag, d, 2'd0)};
    end
  endfunction
  task automatic preload_sweep(input [7:0] tag, input [14:0] base);
    integer k;
    begin
      for (k = 0; k < 160; k = k + 1)
        port0_store(PEG_BASE + ({13'd0, base, 3'b000}) + 32'(k * 4), sweep_dword(tag, 9'(k)));
    end
  endtask
  task automatic walk_sweep(input [7:0] tag);
    integer n;
    begin
      line_rd_sel = line_sel;
      for (n = 0; n < 640; n = n + 1) begin
        @(negedge clk_sys);
        line_rd_addr = 7'(n / 8);
        dot_in_col = 3'(n % 8);
        @(posedge clk_sys);
        #1;
        if (packed_idx !== sweep_byte(tag, 9'(n / 4), n[1:0])) begin
          $display("FAIL sweep byte %0d (tag %02x): packed_idx=%02x want %02x",
                   n, tag, packed_idx, sweep_byte(tag, 9'(n / 4), n[1:0]));
          errors = errors + 1;
        end
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    @(negedge clk_sys);
    reset = 0; resetn = 1;
    repeat (4) @(posedge clk_sys);
    repeat (30000) @(posedge clk_sys);

    preload_line(1'b0, 1'b0, 15'h0123);
    preload_line(1'b1, 1'b1, 15'h0123);

    fetch_line(1'b0, 15'h0123, 1'b0, 1'b0);
    sel0 = line_sel;
    fetch_line(1'b1, 15'h0123, 1'b0, 1'b0);
    sel1 = line_sel;
    walk_line(1'b0);
    fetch_line(1'b1, 15'h0123, 1'b1, 1'b0);
    sel2 = line_sel;
    walk_line(1'b1);
    fetch_line(1'b1, 15'h0123, 1'b0, 1'b0);
    sel3 = line_sel;
    walk_line(1'b0);

    for (k = 0; k < 10; k = k + 1) begin
      case (k)
        0: sw_base = 15'h0000;
        1: sw_base = 15'h00FA;
        2: sw_base = 15'h00FB;
        3: sw_base = 15'h00FC;
        4: sw_base = 15'h00FF;
        5: sw_base = 15'h01FA;
        6: sw_base = 15'h01FC;
        7: sw_base = 15'h0123;
        8: sw_base = 15'h7000;
        default: sw_base = 15'h7FFF;
      endcase
      sw_tag = 8'h80 + 8'(k * 11);
      preload_sweep(sw_tag, sw_base);
      fetch_line(1'b0, sw_base, 1'b0, 1'b0);
      fetch_line(1'b0, sw_base, 1'b0, 1'b0);
      walk_sweep(sw_tag);
    end

    // Packed page flip: NP2kai vram/makegrex.c:199 walks `LOW16(vad << 1)` with the page in bit 15; MAME pc9821.cpp:98-113 (SAD $38fc/$fffc double buffering, `m_vram_disp * 0x40000` zeroed at the FF2 dat-0x68 f/f); the uPD7220 reads SAD at the start of the display scanning process.
    preload_line(1'b0, 1'b0, 15'h0200);
    preload_line(1'b1, 1'b1, 15'h0200);
    fetch_line(1'b0, 15'h0200, 1'b0, 1'b0);
    fetch_line(1'b0, 15'h0200, 1'b0, 1'b1);
    walk_line(1'b0);
    fetch_line(1'b0, 15'h0200, 1'b0, 1'b1);
    walk_line(1'b1);
    fetch_line(1'b1, 15'h0200, 1'b0, 1'b1);
    walk_line(1'b1);
    fetch_line(1'b1, 15'h0200, 1'b0, 1'b1);
    walk_line(1'b0);
    fetch_line(1'b1, 15'h0200, 1'b1, 1'b1);
    walk_line(1'b0);
    fetch_line(1'b0, 15'h0200, 1'b0, 1'b0);
    walk_line(1'b1);

    if (!((sel0 !== sel1) && (sel1 !== sel2) && (sel2 !== sel3))) begin
      $display("FAIL ping-pong: line_sel did not flip every fetch (%b %b %b %b)",
               sel0, sel1, sel2, sel3);
      errors = errors + 1;
    end

    preload_line(1'b0, 1'b0, 15'h0300);
    preload_line(1'b1, 1'b1, 15'h0300);
    scan_enable = 1'b0;
    @(negedge clk_sys);
    scan_page = 1'b0; scan_line_base = 15'h0300; page_force_zero = 1'b0; scan_walk_page = 1'b0;
    scan_enable = 1'b1;
    @(negedge clk_sys);
    scan_line_tick = 1'b1;
    @(negedge clk_sys);
    scan_line_tick = 1'b0;
    begin : held_tick
      integer g;
      g = 0;
      while (!(p3_valid && !p3_ready && p3_word_addr != {1'b0, 15'h0300, 1'b0}) && g < 4000) begin
        @(negedge clk_sys); g = g + 1;
      end
      if (!(p3_valid && !p3_ready))
        $fatal(1, "TB_PC9821_PEGC_SCANOUT: never saw a held port-3 request to tick under");
      scan_page = 1'b1;
      scan_line_tick = 1'b1;
      @(negedge clk_sys);
      scan_line_tick = 1'b0;
      g = 0;
      while (!line_ready && g < 8000) begin @(negedge clk_sys); g = g + 1; end
      if (!line_ready) $fatal(1, "TB_PC9821_PEGC_SCANOUT: the deferred restart never filled its line");
    end
    fetch_line(1'b0, 15'h0300, 1'b0, 1'b0);
    walk_line(1'b1);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PEGC_SCANOUT: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_PEGC_SCANOUT: FAIL (%0d errors)", errors);
  end

endmodule
