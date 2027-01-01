`timescale 1ns/1ps
`include "sdram_sync_bench.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_PEGC_SCAN_WRAP: a packed (256-colour) scanout line that starts within 640 bytes of the end of the 512 KiB PEGC store wraps to offset 0 of the store, as NP2kai's packed walk does (vram/makegrex.c grphput_all: the 8-byte column counter wraps at 16 bits, `vc = LOW16(vc + 1);`, over `vramex + (vc * 8)`), so the line's byte n is store byte (line base + n) mod 0x80000 - at line starts 32, 8, 16, 400 (a burst that ends exactly at the end), 328 (the cut in the middle of the line) and 624 (the cut in the last burst) bytes before the end, through the REAL pc9821_pegc_scan, sdram_sync_bridge and src/memory/sdram.v on port 3 - and no port-3 request ever runs past the end of the store: the burst that would cross it is cut at the end and its remainder fetched from offset 0, and the line that ends exactly at the end is fetched with no cut. FAIL-FIRST: before the wrap the fetch read the SDRAM past peg_base + 0x80000 (the bench fills it with the complement of the wrapped bytes), so every wrapped byte mismatched and the straddling bursts ran past the end.

// ==== DUT ====
module tb_pc9821_pegc_scan_wrap;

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
  integer cut_reqs;
  integer bound_errs;

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_PEGC_SCAN_WRAP: FAIL watchdog (the run did not finish)");
  end

  // ==== STIMULUS ====
  task automatic port0_store(input [31:0] a, input [31:0] d);
    integer g;
    begin
      @(negedge clk_sys);
      p0_addr = a; p0_din = d; p0_be = 4'hF; p0_write = 1; p0_valid = 1;
      g = 0; while (!p0_ready && g < 2000) begin @(negedge clk_sys); g = g + 1; end
      if (!p0_ready) $fatal(1, "TB_PC9821_PEGC_SCAN_WRAP: no accept for preload %08x", a);
      @(negedge clk_sys); p0_valid = 0;
      repeat (2) @(negedge clk_sys);
    end
  endtask

  function automatic [7:0] store_byte(input [18:0] o);
    begin
      store_byte = 8'h5A ^ o[7:0] ^ o[15:8] ^ {o[18:16], 5'b0};
    end
  endfunction
  function automatic [31:0] store_dword(input [18:0] o);
    begin
      store_dword = {store_byte(o + 19'd3), store_byte(o + 19'd2),
                     store_byte(o + 19'd1), store_byte(o)};
    end
  endfunction

  always @(posedge clk_sys) begin
    if (!reset && p3_valid && p3_ready) begin
      if (p3_addr < PEG_BASE ||
          (p3_addr - PEG_BASE) + 32'(p3_burst) * 32'd4 > 32'h0008_0000) begin
        $display("FAIL port-3 request %08x x%0d runs past the 512 KiB store (end %08x)",
                 p3_addr, p3_burst, PEG_BASE + 32'h0008_0000);
        bound_errs = bound_errs + 1;
      end
      if (p3_burst != 8'd10) begin
        cut_reqs = cut_reqs + 1;
        if (!((p3_addr - PEG_BASE) + 32'(p3_burst) * 32'd4 == 32'h0008_0000 ||
              p3_addr == PEG_BASE)) begin
          $display("FAIL port-3 request %08x x%0d is short but neither ends at the end nor starts at 0",
                   p3_addr, p3_burst);
          bound_errs = bound_errs + 1;
        end
      end
    end
  end

  task automatic fetch_line(input page, input [14:0] base);
    integer g;
    begin
      @(negedge clk_sys);
      scan_enable = 1'b0;
      @(negedge clk_sys);
      scan_page = page; scan_line_base = base; page_force_zero = 1'b0; scan_walk_page = 1'b0;
      scan_enable = 1'b1;
      @(negedge clk_sys);
      scan_line_tick = 1'b1;
      @(negedge clk_sys);
      scan_line_tick = 1'b0;
      g = 0;
      while (!line_ready && g < 4000) begin @(negedge clk_sys); g = g + 1; end
      if (!line_ready) $fatal(1, "TB_PC9821_PEGC_SCAN_WRAP: a line never became ready");
    end
  endtask

  // The line the mixer shows, byte for byte: NP2kai's walk from L, modulo the store.
  task automatic walk_wrap(input [18:0] L, input [8*24-1:0] what);
    integer n;
    integer bad;
    reg [18:0] o;
    begin
      bad = 0;
      line_rd_sel = line_sel;
      for (n = 0; n < 640; n = n + 1) begin
        @(negedge clk_sys);
        line_rd_addr = 7'(n / 8);
        dot_in_col = 3'(n % 8);
        @(posedge clk_sys);
        #1;
        o = L + 19'(n);
        if (packed_idx !== store_byte(o)) begin
          if (bad < 4)
            $display("FAIL %0s: byte %0d (store %05x) packed_idx=%02x want %02x",
                     what, n, o, packed_idx, store_byte(o));
          bad = bad + 1;
        end
      end
      if (bad != 0) begin
        $display("FAIL %0s: %0d of 640 bytes differ from NP2kai's wrapped walk", what, bad);
        errors = errors + 1;
      end else
        $display("  %0s: line at store %05x matches the wrapped walk", what, L);
    end
  endtask

  task automatic leg(input [18:0] L, input [8*24-1:0] what);
    begin
      fetch_line(L[18], L[17:3]);
      fetch_line(L[18], L[17:3]);
      walk_wrap(L, what);
    end
  endtask

  // ==== CHECKS ====
  initial begin
    cut_reqs = 0;
    bound_errs = 0;
    @(negedge clk_sys);
    reset = 0; resetn = 1;
    repeat (4) @(posedge clk_sys);
    repeat (30000) @(posedge clk_sys);

    for (k = 0; k < 256; k = k + 1) begin
      port0_store(PEG_BASE + 32'h0007_FC00 + 32'(k * 4), store_dword(19'h7FC00 + 19'(k * 4)));
      port0_store(PEG_BASE + 32'(k * 4), store_dword(19'(k * 4)));
      port0_store(PEG_BASE + 32'h0008_0000 + 32'(k * 4), ~store_dword(19'(k * 4)));
    end

    leg(19'h7FD80, "ends at the end (no cut)");
    leg(19'h7FFE0, "32 bytes before the end");
    leg(19'h7FFF8, "8 bytes before the end");
    leg(19'h7FFF0, "16 bytes before the end");
    leg(19'h7FE70, "400 bytes: exact fit");
    leg(19'h7FEB8, "328 bytes: mid-line cut");
    leg(19'h7FD90, "624 bytes: last burst");
    if (cut_reqs < 20) begin
      $display("FAIL %0d port-3 requests were wrap cuts, want at least 20 (5 legs x 2 fetches x cut + remainder)", cut_reqs);
      errors = errors + 1;
    end

    if (bound_errs != 0) begin
      $display("FAIL %0d port-3 requests ran past the end of the store", bound_errs);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PEGC_SCAN_WRAP: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_PEGC_SCAN_WRAP: FAIL (%0d errors)", errors);
  end

endmodule
