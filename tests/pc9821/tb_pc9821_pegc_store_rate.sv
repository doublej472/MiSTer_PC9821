`timescale 1ns/1ps
`include "sdram_sync_bench.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_PEGC_STORE_RATE: the PEGC posted store buffer sustains the packed-store rates the DOOM path needs (trade-candidates T21 / T23): a back-to-back byte store stream (rep movsb's shape: one byte lane per dword address, walking the lanes) and a dword store stream, driven through the real pc9821_pegc_storebuf onto the REAL sdram_sync_bridge (the controller on clk_sys at the shipping 90 MHz) at the deployed settings (ADQM=1, FAST_GRADE=0) and the REAL src/memory/sdram.v against sdram_chip_model on port 0 while the packed scanout line fetch runs on port 3 the whole time, sustain at least 25 MB/s of byte stores and at least the 14.44 MB/s frame need in dword stores into SDRAM (the 55 MB/s dword budget, set for the 50/100 split-clock build, is REPORTED since the SDRAM moved onto clk_sys - trade T36), the byte stream's four neighbouring bytes of a dword collapse into ONE backend write (write transactions <= bytes/4 + 4), the dword stream drains through port 0's TWO-WORD write (din0_hi real data, read back byte-exact), a read issued right behind a store sees the buffered bytes (drain-before-read), and dirty dwords never linger: the buffer reports empty within 2 us of the last store's accept and a scanout line fetched 4 us after stores that fill its first 64 bytes shows the new bytes (P2-6, the horizontal-stripe class). THE COLUMN STREAM IS ASSERTED NOW, not raised: one byte lane per step at stride 640 (the shape a packed-mode game draws its frame with) must sustain at least the RATE MODEL's own floor for the shape - the GD gather-session cost 7+s clk_sdram per session of s byte stores (the G3 7+2s less one per store for the read the mask eliminates) over the stream's run distribution 4,3,3,3,3 stores per 2 KiB SDRAM row, its effective band minus the model allowance, at the CONTROLLER's clock (21.30 MB/s at this bench's 90 MHz same-clock controller and GATHER_K=4, measured 29.92; 11.83 at the 50 MHz clock this bench ran before, 23.66 at the old 100 MHz clk_sdram) and never below the 14.44 MB/s a 640x400 frame at 56.42 Hz needs, because same-row stores now drain as GATHER sessions (up to GATHER_K entries per request: one ACT, NO half reads, one masked half write per touched half with the byte mask on A[12:11], one precharge) instead of one controller read-modify-write per byte; FAIL-FIRST: this leg measured 5.8-6.7 MB/s before G3 and 5.87 MB/s on HEAD's un-posted path. Every column-stream byte reads back in lane 0 of its dword with the dword's other three (seeded) lanes intact, and a lone byte store over a dword, or into zeros, leaves the other three lanes as they were (a byte store writes one byte: NP2kai's vramex is a byte array). THE SCANOUT'S OWN CAPACITY IS MEASURED THROUGHOUT: with either stream running the packed line fetch still completes inside its raster line (worst 594-604 of the 3627-clk_sys line) and the fourth requester keeps feeding the line buffer at 149-173 response beats per line against 160 owed (at least 128 asserted), so the store stream does NOT starve the packed scanout (an earlier form that gated each burst on the buffer being empty measured 2 beats per line - a held line on the display - and is NOT shipped). RESIDENCY BOUND (FAIL-FIRST): a SKIPPED-TO-SAME-DWORD byte stream driven at one store per clk_sys holds one PARTIAL entry for the whole stream under a window that ages only on idle cycles, so the backend received 0 writes in six hold windows and the fetched line read the replaced dword; every entry's window now ages from its OWN allocation (the 1aacf864 fix generalised) and the same run measures 5 writes in 540 clk_sys, six windows (>= 4 = the bound at HOLD_CYCLES 90, 1 us). FROZEN PRESENTATION (the pair-drain payload freeze): with the backend's accept held off while a pair drain is presented, a store to the pair's SECOND dword posts as its own entry - the presented payload mem_din_hi included does not move, and the store's bytes reach the backend in a later request (pre-fix the merge landed in the presented word and vanished at the drain's pop). FULL-BUFFER COMBINE (FAIL-FIRST): in_ready is count < DEPTH alone, so a store that could only combine into a FULL buffer waits for one drain and then merges (8 backend writes, not 9); the pre-change buffer accepted it at once.

// ==== DUT ====

module tb_pc9821_pegc_store_rate;

  parameter integer GK = 4;

  localparam integer SYS_MHZ  = 90;
  localparam integer LINE_CLK = 2015 * SYS_MHZ / 50;
  localparam integer HOLD_CLK = SYS_MHZ;
  localparam integer RES_CLK  = 6 * HOLD_CLK;
  reg clk_sys = 0;
  always #(500.0 / SYS_MHZ) clk_sys = ~clk_sys;
  reg reset = 1;
  reg resetn = 0;

  reg        scan_enable = 0, scan_line_tick = 0;
  reg        scan_page = 0, page_force_zero = 0;
  reg [14:0] scan_line_base = 0;
  reg  [6:0] line_rd_addr = 0;
  reg        line_rd_sel = 0;
  reg  [2:0] dot_in_col = 0;
  wire [7:0] packed_idx;
  wire       line_sel, line_ready;
  localparam [31:0] PEG_BASE = 32'h0200_0000;

  reg  [31:0] s_addr = 0, s_din = 0;
  reg   [3:0] s_be = 0;
  reg         s_write = 0, s_valid = 0;
  wire        s_ready;
  wire [31:0] s_dout;
  wire        s_resp_valid;
  wire        s_busy;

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

  wire [31:0] p0_addr, p0_din, p0_din_hi;
  wire  [3:0] p0_be;
  wire  [7:0] p0_burst;
  wire        p0_valid, p0_write;
  wire        p0_gath;
  wire [440:0] p0_gath_extra;
  wire        p0_ready;
  wire [31:0] p0_dout;
  wire        p0_resp_valid;

  pc9821_pegc_scan dut (
      .clk(clk_sys), .reset(reset),
      .scan_enable(scan_enable), .scan_line_tick(scan_line_tick),
      .scan_page(scan_page), .page_force_zero(page_force_zero),
      .scan_walk_page(1'b0),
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
  sdram_backend #(.SYS_CLOCK_HZ(SYS_MHZ * 1_000_000), .ADQM(1'b1), .FAST_GRADE(1'b0), .GATHER_K(GK)) backend (
      .clk(clk_sys), .reset(~resetn), .warm_reset(1'b0),
      .refresh_allowed(1'b1), .busy(busy), .sdram_size(2'd2),
      .mem0_valid(p0_valid), .mem0_ready(p0_ready), .mem0_write(p0_write), .mem0_addr(p0_addr[26:0]),
      .mem0_din(p0_din), .mem0_din_hi(p0_din_hi), .mem0_gath(p0_gath), .mem0_gath_extra(p0_gath_extra),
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

  sdram_chip_model #(.T_RP(2), .T_WR(2), .FREQ_HZ(SYS_MHZ * 1_000_000), .GRADE(7)) chip (
      .clk(clk_sys), .DQ(DQ), .A(SDRAM_A), .BA(SDRAM_BA),
      .nWE(nWE), .nRAS(nRAS), .nCAS(nCAS), .nCS(nCS)
  );

  pc9821_pegc_storebuf #(.HOLD_CYCLES(HOLD_CLK), .GATHER_K(GK)) storebuf (
      .clk(clk_sys), .reset(reset),
      .in_valid(s_valid), .in_write(s_write), .in_addr(s_addr), .in_din(s_din),
      .in_be(s_be), .in_burstcount(8'd1),
      .in_peg_route(1'b1),
      .in_ready(s_ready),
      .in_rd_block(1'b0),
      .sdram_size(2'd2),
      .mem_addr(p0_addr), .mem_din(p0_din), .mem_din_hi(p0_din_hi),
      .mem_be(p0_be), .mem_burstcount(p0_burst),
      .mem_valid(p0_valid), .mem_write(p0_write),
      .mem_gath(p0_gath), .mem_gath_extra(p0_gath_extra),
      .mem_ready(p0_ready),
      .busy(s_busy)
  );
  assign s_dout       = p0_dout;
  assign s_resp_valid = p0_resp_valid;

  reg         fz_valid = 0, fz_write = 0;
  reg  [31:0] fz_addr = 0, fz_din = 0;
  reg   [3:0] fz_be = 0;
  wire        fz_ready, fz_busy;
  wire [31:0] fz_maddr, fz_mdin, fz_mdin_hi;
  wire  [3:0] fz_mbe;
  wire  [7:0] fz_mburst;
  wire        fz_mvalid, fz_mwrite, fz_mgath;
  wire [440:0] fz_mex;
  reg         fz_mready = 0;
  pc9821_pegc_storebuf #(.HOLD_CYCLES(HOLD_CLK), .GATHER_K(GK)) freezebuf (
      .clk(clk_sys), .reset(reset),
      .in_valid(fz_valid), .in_write(fz_write), .in_addr(fz_addr), .in_din(fz_din),
      .in_be(fz_be), .in_burstcount(8'd1),
      .in_peg_route(1'b1),
      .in_ready(fz_ready),
      .in_rd_block(1'b0),
      .sdram_size(2'd2),
      .mem_addr(fz_maddr), .mem_din(fz_mdin), .mem_din_hi(fz_mdin_hi),
      .mem_be(fz_mbe), .mem_burstcount(fz_mburst),
      .mem_valid(fz_mvalid), .mem_write(fz_mwrite),
      .mem_gath(fz_mgath), .mem_gath_extra(fz_mex),
      .mem_ready(fz_mready),
      .busy(fz_busy)
  );

  task automatic fz_store(input [31:0] a, input [31:0] d, input [3:0] b);
    integer g;
    begin
      @(negedge clk_sys);
      fz_addr = a; fz_din = d; fz_be = b; fz_write = 1'b1; fz_valid = 1'b1;
      #1;
      g = 0;
      while (!fz_ready && g < 2000) begin @(negedge clk_sys); #1; g = g + 1; end
      if (!fz_ready) $fatal(1, "TB_PC9821_PEGC_STORE_RATE: the freeze harness refused a store");
      @(negedge clk_sys);
      fz_valid = 1'b0;
    end
  endtask

  integer errors = 0;

  integer kap_beats = 0;
  integer kap_cycles = 0;
  reg     kap_on = 0;
  always @(posedge clk_sys) begin
    if (reset) kap_on <= 1'b0;
    else if (kap_on) begin
      kap_cycles <= kap_cycles + 1;
      if (p3_resp_valid) kap_beats <= kap_beats + 1;
    end
  end

  integer lat_cycles = 0;
  integer lat_max    = 0;
  integer lat_beats  = 0;
  reg     lat_run    = 0;
  always @(posedge clk_sys) begin
    if (reset) begin
      lat_run <= 1'b0; lat_cycles <= 0; lat_beats <= 0; lat_max <= 0;
    end else begin
      if (scan_line_tick && background_on) begin
        lat_run <= 1'b1; lat_cycles <= 0; lat_beats <= 0;
      end else if (lat_run) begin
        if (p3_resp_valid) lat_beats <= lat_beats + 1;
        if (lat_beats == 159) begin
          lat_run <= 1'b0;
          if (lat_cycles > lat_max) lat_max <= lat_cycles;
        end else lat_cycles <= lat_cycles + 1;
      end
    end
  end

  integer wr_accepts = 0;
  integer wr_pairs   = 0;
  integer wr_gathers = 0;
  always @(posedge clk_sys) begin
    if (p0_valid && p0_ready && p0_write) begin
      wr_accepts = wr_accepts + 1;
      if (p0_gath) wr_gathers = wr_gathers + 1;
      if ((p0_burst == 8'd2) && !p0_gath) wr_pairs = wr_pairs + 1;
    end
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_PEGC_STORE_RATE: FAIL watchdog (the run did not finish)");
  end

  // ==== STIMULUS ====
  function automatic [7:0] pat_byte(input [31:0] a);
    begin
      pat_byte = 8'h5A ^ a[7:0] ^ {a[9:2] & 8'h3F, 2'b00};
    end
  endfunction
  function automatic [31:0] pat_dword(input [31:0] a);
    begin
      pat_dword = {pat_byte(a + 32'd3), pat_byte(a + 32'd2),
                   pat_byte(a + 32'd1), pat_byte(a + 32'd0)};
    end
  endfunction

  function automatic [7:0] line_byte(input [8:0] d, input [1:0] lane);
    begin
      line_byte = 8'h40 ^ d[7:0] ^ {lane, 6'b0};
    end
  endfunction
  function automatic [31:0] line_dword(input [8:0] d);
    begin
      line_dword = {line_byte(d, 2'd3), line_byte(d, 2'd2),
                    line_byte(d, 2'd1), line_byte(d, 2'd0)};
    end
  endfunction

  task automatic cpu_store32(input [31:0] a, input [31:0] d, input [3:0] be);
    integer g;
    begin
      s_addr = a; s_din = d; s_be = be; s_write = 1'b1; s_valid = 1'b1;
      #1;
      g = 0;
      while (!s_ready && g < 200000) begin @(negedge clk_sys); #1; g = g + 1; end
      if (!s_ready) $fatal(1, "TB_PC9821_PEGC_STORE_RATE: no accept for store %08x", a);
      @(negedge clk_sys);
    end
  endtask

  task automatic store_sync(input [31:0] a, input [31:0] d, input [3:0] be);
    begin
      @(negedge clk_sys);
      s_addr <= a; s_din <= d; s_be <= be; s_write <= 1'b1; s_valid <= 1'b1;
      do @(posedge clk_sys); while (!s_ready);
      @(negedge clk_sys);
      s_valid <= 1'b0;
      @(negedge clk_sys);
    end
  endtask

  task automatic cpu_read32(input [31:0] a, output [31:0] d);
    integer g;
    begin
      s_addr = a; s_din = 32'd0; s_be = 4'hF; s_write = 1'b0; s_valid = 1'b1;
      #1;
      g = 0;
      while (!s_ready && g < 200000) begin @(negedge clk_sys); #1; g = g + 1; end
      if (!s_ready) $fatal(1, "TB_PC9821_PEGC_STORE_RATE: no accept for read %08x", a);
      @(negedge clk_sys);
      s_valid = 1'b0;
      g = 0;
      while (!s_resp_valid && g < 200000) begin @(negedge clk_sys); g = g + 1; end
      if (!s_resp_valid) $fatal(1, "TB_PC9821_PEGC_STORE_RATE: no response for read %08x", a);
      d = s_dout;
      @(negedge clk_sys);
    end
  endtask

  localparam [31:0] BYTE_BASE  = PEG_BASE + 32'h0004_0000;
  localparam [31:0] DWORD_BASE = PEG_BASE + 32'h0005_0000;
  localparam [31:0] COL_BASE   = PEG_BASE + 32'h0000_8000;
  localparam [31:0] FZ_X       = PEG_BASE + 32'h0007_3000;
  localparam [31:0] LINE_BASE  = PEG_BASE + 32'h0000_0000;
  localparam [14:0] COHER_BASE = 15'h0500;

  task automatic byte_stream(input integer nbytes, output real mbps);
    integer k;
    real t0, t1;
    begin
      for (k = 0; k < nbytes; k = k + 1) begin
        cpu_store32(BYTE_BASE + 32'(k), {4{pat_byte(BYTE_BASE + 32'(k))}},
                    4'h1 << k[1:0]);
        if (k == 1) t0 = $realtime;
        if (k == nbytes - 1) t1 = $realtime;
      end
      s_valid = 1'b0;
      mbps = (real'(nbytes - 2) * 1000.0) / (t1 - t0);
    end
  endtask

  task automatic dword_stream(input integer ndwords, output real mbps);
    integer k;
    real t0, t1;
    begin
      for (k = 0; k < ndwords; k = k + 1) begin
        cpu_store32(DWORD_BASE + 32'(k * 4), pat_dword(DWORD_BASE + 32'(k * 4)), 4'hF);
        if (k == 1) t0 = $realtime;
        if (k == ndwords - 1) t1 = $realtime;
      end
      s_valid = 1'b0;
      mbps = (real'(ndwords - 2) * 4000.0) / (t1 - t0);
    end
  endtask

  reg background_on = 0;
  integer bg_tick = 0;
  integer bg_line = 0;
  always @(posedge clk_sys) begin
    if (reset) begin
      bg_tick <= 0; bg_line <= 0; scan_line_tick <= 0;
    end else if (background_on) begin
      scan_line_tick <= 1'b0;
      if (bg_tick == LINE_CLK) begin
        bg_tick <= 0;
        bg_line <= bg_line + 1;
        scan_line_tick <= 1'b1;
        scan_line_base <= 15'(((bg_line + 1) & 15) * 80);
        scan_page <= 1'b0;
        page_force_zero <= 1'b0;
      end else bg_tick <= bg_tick + 1;
    end else begin
      bg_tick <= 0;
      scan_line_tick <= 1'b0;
    end
  end

  task automatic walk_line(input use_fill);
    integer n;
    reg [7:0] want;
    begin
      line_rd_sel = line_sel;
      for (n = 0; n < 640; n = n + 1) begin
        @(negedge clk_sys);
        line_rd_addr = 7'(n / 8);
        dot_in_col = 3'(n % 8);
        @(posedge clk_sys);
        #1;
        want = ((n < 64) && use_fill) ? (8'hE0 + 8'(n)) : line_byte(9'(n / 4), n[1:0]);
        if (packed_idx !== want) begin
          $display("FAIL seam byte %0d: packed_idx=%02x want %02x", n, packed_idx, want);
          errors = errors + 1;
        end
      end
    end
  endtask

  task automatic walk_line_count(input integer nfill, output integer bad, output integer first_bad);
    integer n;
    reg [7:0] want;
    begin
      bad = 0;
      first_bad = -1;
      line_rd_sel = line_sel;
      for (n = 0; n < 640; n = n + 1) begin
        @(negedge clk_sys);
        line_rd_addr = 7'(n / 8);
        dot_in_col = 3'(n % 8);
        @(posedge clk_sys);
        #1;
        want = (n < nfill) ? 8'hE0 : line_byte(9'(n / 4), n[1:0]);
        if (packed_idx !== want) begin
          bad = bad + 1;
          if (first_bad < 0) first_bad = n;
          if (bad <= 8)
            $display("  stale byte %0d: got %02x want %02x", n, packed_idx, want);
        end
      end
    end
  endtask

  task automatic fetch_line(input [14:0] base);
    integer g;
    begin
      scan_enable = 1'b0;
      @(negedge clk_sys);
      scan_line_base = base;
      scan_page = 1'b0;
      page_force_zero = 1'b0;
      scan_enable = 1'b1;
      @(negedge clk_sys);
      scan_line_tick = 1'b1;
      @(negedge clk_sys);
      scan_line_tick = 1'b0;
      g = 0;
      while (!line_ready && g < 8000) begin @(negedge clk_sys); g = g + 1; end
      if (!line_ready) $fatal(1, "TB_PC9821_PEGC_STORE_RATE: a line never became ready");
    end
  endtask

  task automatic column_stream(input integer nbytes, output real mbps);
    integer k;
    real t0, t1;
    begin
      for (k = 0; k < nbytes; k = k + 1) begin
        cpu_store32(COL_BASE + 32'(k * 640), {4{pat_byte(COL_BASE + 32'(k * 640))}}, 4'h1);
        if (k == 1) t0 = $realtime;
        if (k == nbytes - 1) t1 = $realtime;
      end
      s_valid = 1'b0;
      mbps = (real'(nbytes - 2) * 1000.0) / (t1 - t0);
    end
  endtask

  localparam real CTRL_MHZ = SYS_MHZ;
  function real model_col_floor(input integer gk);
    real clk;
    integer ri, left, s, n;
    begin
      clk = 0.0;
      n = 0;
      for (ri = 0; ri < 5; ri = ri + 1) begin
        left = (ri == 0) ? 4 : 3;
        while (left > 0) begin
          s = (gk < left) ? gk : left;
          clk = clk + real'(7 + s);
          n = n + s;
          left = left - s;
        end
      end
      model_col_floor = (CTRL_MHZ / (clk / real'(n))) * (1.0 - 0.189) * 0.93;
    end
  endfunction

  // ==== CHECKS ====
  localparam integer BYTE_BUDGET_X10  = 250;
  localparam integer DWORD_BUDGET_X10 = 550;
  localparam real    FRAME_NEED_MBPS  = 14.44;
  localparam integer BYTE_BYTES   = 8192;
  localparam integer DWORD_WORDS  = 4096;
  localparam integer COHER_BYTES  = 64;
  localparam integer COLUMN_BYTES = 256;

  real byte_mbps, dword_mbps, col_mbps;
  real col_floor;
  integer w0, w1, p1;
  integer k, j;
  reg [31:0] rd;
  integer drain_cycles;
  integer coher_bad, coher_first;

  initial begin
    @(negedge clk_sys);
    reset = 0; resetn = 1;
    repeat (4) @(posedge clk_sys);
    repeat (600 * SYS_MHZ) @(posedge clk_sys);

    // A byte store writes one byte: NP2kai's vramex is a byte array.
    for (k = 0; k < 4; k = k + 1) begin
      cpu_store32(PEG_BASE + 32'h0007_0000 + 32'(k * 16), 32'h1122_3344, 4'hF);
      store_sync(PEG_BASE + 32'h0007_0000 + 32'(k * 16), 32'h0000_00E0, 4'h1);
      cpu_read32(PEG_BASE + 32'h0007_0000 + 32'(k * 16), rd);
      $display("MICRO byte-after-dword %0d: read %08x want 112233e0%s", k, rd,
               (rd === 32'h1122_33E0) ? "" : "   <-- CORRUPTED");
      if (rd !== 32'h1122_33E0) begin
        $display("FAIL a lone byte store did not preserve the dword's other three lanes");
        errors = errors + 1;
      end
    end
    store_sync(PEG_BASE + 32'h0007_1000, 32'h0000_00E0, 4'h1);
    cpu_read32(PEG_BASE + 32'h0007_1000, rd);
    $display("MICRO byte into zeros: read %08x want 000000e0%s", rd,
             (rd === 32'h0000_00E0) ? "" : "   <-- CORRUPTED");
    if (rd !== 32'h0000_00E0) begin
      $display("FAIL a lone byte store into zeros did not read back 000000e0");
      errors = errors + 1;
    end

    for (k = 0; k < 17; k = k + 1) begin
      for (j = 0; j < 160; j = j + 1)
        cpu_store32(LINE_BASE + 32'(k * 640 + j * 4), line_dword(9'(j)), 4'hF);
    end
    s_valid = 1'b0;
    scan_enable = 1'b1;
    background_on = 1'b1;

    cpu_store32(BYTE_BASE - 32'd16, 32'h1122_3344, 4'hF);
    cpu_store32(BYTE_BASE - 32'd12, 32'h5566_7788, 4'hF);
    cpu_read32(BYTE_BASE - 32'd16, rd);
    if (rd !== 32'h1122_3344) begin
      $display("FAIL read-after-write: got %08x want 11223344", rd);
      errors = errors + 1;
    end
    cpu_read32(BYTE_BASE - 32'd12, rd);
    if (rd !== 32'h5566_7788) begin
      $display("FAIL read-after-write: got %08x want 55667788", rd);
      errors = errors + 1;
    end

    w0 = wr_accepts;
    lat_max = 0;
    kap_beats = 0; kap_cycles = 0; kap_on = 1'b1;
    byte_stream(BYTE_BYTES, byte_mbps);
    kap_on = 1'b0;
    $display("MEASURED scanout keep-up under the byte stream: %0d beats, %0d lines' worth expected (%0d beats/line)",
             kap_beats, (kap_cycles / (LINE_CLK + 1)), (kap_beats * (LINE_CLK + 1)) / (kap_cycles == 0 ? 1 : kap_cycles));
    if ((kap_beats * (LINE_CLK + 1)) < (kap_cycles * 128)) begin
      $display("FAIL scanout keep-up: %0d beats per line (want >= 128) under the byte stream -- the fetch is starved",
               (kap_beats * (LINE_CLK + 1)) / (kap_cycles == 0 ? 1 : kap_cycles));
      errors = errors + 1;
    end
    w1 = wr_accepts;
    $display("MEASURED worst line fetch under the byte stream: %0d clk_sys (raster line %0d), %s",
             lat_max, LINE_CLK, (lat_max > LINE_CLK) ? "MISSES THE DEADLINE" : "inside the line");
    if ((lat_max == 0) || (lat_max > LINE_CLK)) begin
      $display("FAIL line-fetch deadline: worst fetch %0d clk_sys of the %0d-clk_sys raster line", lat_max, LINE_CLK);
      errors = errors + 1;
    end
    $display("MEASURED byte stream: %.2f MB/s, %0d backend writes for %0d bytes",
             byte_mbps, w1 - w0, BYTE_BYTES);
    if ((byte_mbps * 10.0) < real'(BYTE_BUDGET_X10)) begin
      $display("FAIL byte rate %.2f MB/s under the %0d.%0d MB/s budget",
               byte_mbps, BYTE_BUDGET_X10 / 10, BYTE_BUDGET_X10 % 10);
      errors = errors + 1;
    end
    if ((w1 - w0) > ((BYTE_BYTES / 4) + 4)) begin
      $display("FAIL byte-combining: %0d backend writes for %0d bytes (want <= %0d)",
               w1 - w0, BYTE_BYTES, (BYTE_BYTES / 4) + 4);
      errors = errors + 1;
    end

    w0 = wr_accepts;
    p1 = wr_pairs;
    lat_max = 0;
    kap_beats = 0; kap_cycles = 0; kap_on = 1'b1;
    dword_stream(DWORD_WORDS, dword_mbps);
    kap_on = 1'b0;
    $display("MEASURED scanout keep-up under the dword stream: %0d beats, %0d lines' worth expected (%0d beats/line)",
             kap_beats, (kap_cycles / (LINE_CLK + 1)), (kap_beats * (LINE_CLK + 1)) / (kap_cycles == 0 ? 1 : kap_cycles));
    if ((kap_beats * (LINE_CLK + 1)) < (kap_cycles * 128)) begin
      $display("FAIL scanout keep-up: %0d beats per line (want >= 128) under the dword stream -- the fetch is starved",
               (kap_beats * (LINE_CLK + 1)) / (kap_cycles == 0 ? 1 : kap_cycles));
      errors = errors + 1;
    end
    w1 = wr_accepts;
    $display("MEASURED worst line fetch under the dword stream: %0d clk_sys (raster line %0d), %s",
             lat_max, LINE_CLK, (lat_max > LINE_CLK) ? "MISSES THE DEADLINE" : "inside the line");
    if ((lat_max == 0) || (lat_max > LINE_CLK)) begin
      $display("FAIL line-fetch deadline: worst fetch %0d clk_sys of the %0d-clk_sys raster line", lat_max, LINE_CLK);
      errors = errors + 1;
    end
    $display("MEASURED dword stream: %.2f MB/s, %0d backend writes (%0d pairs) for %0d dwords",
             dword_mbps, w1 - w0, wr_pairs - p1, DWORD_WORDS);
    $display("MEASURED dword stream against the old %0d.%0d MB/s split-clock budget: %s (reported, not asserted - trade T36)",
             DWORD_BUDGET_X10 / 10, DWORD_BUDGET_X10 % 10,
             ((dword_mbps * 10.0) < real'(DWORD_BUDGET_X10)) ? "BELOW" : "at or above");
    if (dword_mbps < FRAME_NEED_MBPS) begin
      $display("FAIL dword rate %.2f MB/s under the packed frame's %.2f MB/s need",
               dword_mbps, FRAME_NEED_MBPS);
      errors = errors + 1;
    end
    if ((wr_pairs - p1) < (DWORD_WORDS / 4)) begin
      $display("FAIL pair-drain: %0d pair writes for %0d dwords (want >= %0d)",
               wr_pairs - p1, DWORD_WORDS, DWORD_WORDS / 4);
      errors = errors + 1;
    end

    for (k = 0; k < COLUMN_BYTES; k = k + 1)
      cpu_store32(COL_BASE + 32'(k * 640), 32'hC3C2_C100 | 32'(k[7:0]), 4'hF);
    s_valid = 1'b0;
    repeat (200 * SYS_MHZ) @(posedge clk_sys);
    w0 = wr_accepts;
    column_stream(COLUMN_BYTES, col_mbps);
    w1 = wr_accepts;
    col_floor = model_col_floor(GK);
    $display("MEASURED column stream (stride 640, lane 0): %.2f MB/s, %0d backend writes for %0d bytes; the packed frame needs 14.44 MB/s, so one 256,000-byte frame takes %.1f ms against a 17.7 ms frame",
             col_mbps, w1 - w0, COLUMN_BYTES, 256000.0 / (col_mbps * 1000.0));
    $display("MEASURED column floor from the rate model at GATHER_K=%0d: %.2f MB/s", GK, col_floor);
    if (col_mbps < col_floor) begin
      $display("FAIL column rate %.2f MB/s under the rate model's %.2f MB/s floor at GATHER_K=%0d",
               col_mbps, col_floor, GK);
      errors = errors + 1;
    end
    if (col_mbps < FRAME_NEED_MBPS) begin
      $display("FAIL column rate %.2f MB/s under the packed frame's %.2f MB/s need",
               col_mbps, FRAME_NEED_MBPS);
      errors = errors + 1;
    end

    for (k = 0; k < COLUMN_BYTES; k = k + 1) begin
      cpu_read32(COL_BASE + 32'(k * 640), rd);
      if (rd !== {24'hC3C2C1, pat_byte(COL_BASE + 32'(k * 640))}) begin
        $display("FAIL column-stream read-back at %08x: got %08x want %08x",
                 COL_BASE + 32'(k * 640), rd, {24'hC3C2C1, pat_byte(COL_BASE + 32'(k * 640))});
        errors = errors + 1;
      end
    end

    for (k = 0; k < 16; k = k + 1) begin
      cpu_read32(BYTE_BASE + 32'(k * 256), rd);
      if (rd !== pat_dword(BYTE_BASE + 32'(k * 256))) begin
        $display("FAIL byte-stream read-back at %08x: got %08x want %08x",
                 BYTE_BASE + 32'(k * 256), rd, pat_dword(BYTE_BASE + 32'(k * 256)));
        errors = errors + 1;
      end
    end
    for (k = 0; k < 16; k = k + 1) begin
      cpu_read32(DWORD_BASE + 32'(k * 257 * 4), rd);
      if (rd !== pat_dword(DWORD_BASE + 32'(k * 257 * 4))) begin
        $display("FAIL dword-stream read-back at %08x: got %08x want %08x",
                 DWORD_BASE + 32'(k * 257 * 4), rd, pat_dword(DWORD_BASE + 32'(k * 257 * 4)));
        errors = errors + 1;
      end
    end

    background_on = 1'b0;
    drain_cycles = 0;
    for (k = 0; k < COHER_BYTES; k = k + 1)
      cpu_store32(LINE_BASE + 32'((14'(COHER_BASE) << 3) + 32'(k)),
                  {4{8'hE0 + 8'(k)}}, 4'h1 << k[1:0]);
    s_valid = 1'b0;
    while (s_busy && (drain_cycles < 2 * SYS_MHZ)) begin
      @(negedge clk_sys);
      drain_cycles = drain_cycles + 1;
    end
    $display("MEASURED store-path drain: %0d clk_sys after the last accept", drain_cycles);
    if (s_busy) begin
      $display("FAIL drain residency: still busy %0d clk_sys (2 us bound) after the last store",
               drain_cycles);
      errors = errors + 1;
    end
    repeat (4 * SYS_MHZ) @(posedge clk_sys);
    fetch_line(COHER_BASE);
    fetch_line(COHER_BASE);
    walk_line(1'b1);

    // The display reads the byte the CPU just wrote with no lag: NP2kai's vramex is plain RAM (vram/makegrex.c).
    background_on = 1'b0;
    for (k = 0; k < 160; k = k + 1)
      store_sync(LINE_BASE + 32'(((14'(COHER_BASE) + 14'd80) << 3) + 32'(k * 4)),
                 line_dword(9'(k)), 4'hF);
    while (s_busy && (drain_cycles < 4 * SYS_MHZ)) begin
      @(negedge clk_sys);
      drain_cycles = drain_cycles + 1;
    end
    cpu_read32(LINE_BASE + 32'(((14'(COHER_BASE) + 14'd80) << 3)), rd);
    if (rd !== line_dword(9'd0)) begin
      $display("FAIL store-to-scanout setup: the line's first dword reads %08x, want %08x",
               rd, line_dword(9'd0));
      errors = errors + 1;
    end
    w0 = wr_accepts;
    for (k = 0; k < RES_CLK; k = k + 1) begin
      @(negedge clk_sys);
      s_addr = LINE_BASE + 32'(((14'(COHER_BASE) + 14'd80) << 3));
      s_din  = 32'hE0E0_E0E0;
      s_be   = (k[0] ? 4'h2 : 4'h1);
      s_write = 1'b1;
      s_valid = 1'b1;
    end
    s_valid = 1'b0;
    w1 = wr_accepts;
    $display("MEASURED saturated same-dword stream: %0d backend writes in %0d clk_sys (bound wants >= %0d)",
             w1 - w0, RES_CLK, (RES_CLK / HOLD_CLK) - 2);
    if ((w1 - w0) < ((RES_CLK / HOLD_CLK) - 2)) begin
      $display("FAIL residency bound: a saturated same-dword stream held its entry for %0d clk_sys (%0d writes, want >= %0d) -- the combining window is not a bound",
               (w1 - w0 == 0) ? RES_CLK : 0, w1 - w0, (RES_CLK / HOLD_CLK) - 2);
      errors = errors + 1;
    end
    fetch_line(14'(COHER_BASE) + 14'd80);
    fetch_line(14'(COHER_BASE) + 14'd80);
    fetch_line(14'(COHER_BASE) + 14'd80);
    fetch_line(14'(COHER_BASE) + 14'd80);
    walk_line_count(2, coher_bad, coher_first);
    $display("MEASURED store-to-scanout visibility: %0d stale byte(s) of the line, first at %0d",
             coher_bad, coher_first);
    if (coher_bad != 0) begin
      $display("FAIL store-to-scanout visibility: the stores were ACCEPTED before the line fetch yet %0d byte(s) are invisible to it (first at %0d) -- the scanout reads behind the posted store buffer",
               coher_bad, coher_first);
      errors = errors + 1;
    end

    fz_store(FZ_X, 32'h1122_3344, 4'hF);
    fz_store(FZ_X + 32'd4, 32'h5566_7788, 4'hF);
    k = 0;
    while (!(fz_mvalid && !fz_mgath && (fz_mburst == 8'd2)) && (k < 2000)) begin
      @(negedge clk_sys); k = k + 1;
    end
    if (!(fz_mvalid && !fz_mgath && (fz_mburst == 8'd2))) begin
      $display("FAIL pair-drain freeze: two adjacent full dwords never presented as the pair drain");
      errors = errors + 1;
    end
    begin : fz_freeze
      reg [31:0] pz_a, pz_d, pz_dhi;
      reg  [3:0] pz_be;
      pz_a = fz_maddr; pz_d = fz_mdin; pz_dhi = fz_mdin_hi; pz_be = fz_mbe;
      fz_store(FZ_X + 32'd4, 32'h0000_00EE, 4'h1);
      if ((fz_maddr !== pz_a) || (fz_mdin !== pz_d) || (fz_mdin_hi !== pz_dhi) ||
          (fz_mbe !== pz_be) || (fz_mburst !== 8'd2)) begin
        $display("FAIL pair-drain freeze: the pair drain's payload moved under a store to its second word (din_hi %08x -> %08x)",
                 pz_dhi, fz_mdin_hi);
        errors = errors + 1;
      end
      @(negedge clk_sys); fz_mready = 1'b1;
      @(negedge clk_sys); fz_mready = 1'b0;
      k = 0;
      while (!(fz_mvalid && fz_mgath && (fz_mburst == 8'd1)) && (k < 2000)) begin
        @(negedge clk_sys); k = k + 1;
      end
      if (!(fz_mvalid && fz_mgath && (fz_mburst == 8'd1) &&
            (fz_maddr === (FZ_X + 32'd4)) && (fz_mdin === 32'h0000_00EE) &&
            (fz_mbe === 4'h1))) begin
        $display("FAIL pair-drain freeze: the store to the pair's second dword never reached the backend on its own (got addr %08x din %08x be %x gath %b burst %0d)",
                 fz_maddr, fz_mdin, fz_mbe, fz_mgath, fz_mburst);
        errors = errors + 1;
      end
      k = 0;
      while (fz_busy && (k < 2000)) begin
        if (fz_mvalid) begin
          @(negedge clk_sys); fz_mready = 1'b1;
          @(negedge clk_sys); fz_mready = 1'b0;
        end else @(negedge clk_sys);
        k = k + 1;
      end
      if (fz_busy) begin
        $display("FAIL pair-drain freeze: the freeze harness never drained");
        errors = errors + 1;
      end
    end
    $display("MEASURED frozen presentation: pair payload unmoved and the store's bytes reached the backend");

    begin : fz_full
      integer fi, nwr, hit5;
      reg [31:0] fb;
      fb = FZ_X + 32'h0000_4000;
      for (fi = 0; fi < 8; fi = fi + 1)
        fz_store(fb + 32'h800 * fi, 32'h0000_00A0 + fi, 4'h1);
      @(negedge clk_sys);
      fz_addr = fb + 32'h800 * 5; fz_din = 32'h0000_5B00; fz_be = 4'h2;
      fz_write = 1'b1; fz_valid = 1'b1;
      repeat (20) begin
        #1;
        if (fz_ready) begin
          $display("FAIL full-buffer combine: a store was accepted into a FULL buffer before any drain (in_ready must be count < DEPTH only)");
          errors = errors + 1;
        end
        @(negedge clk_sys);
      end
      nwr = 0; hit5 = 0;
      fi = 0;
      while (fz_valid && (fi < 2000)) begin
        if (fz_mvalid && !fz_mready) begin
          fz_mready = 1'b1;
          nwr = nwr + 1;
          if ((fz_maddr === fb + 32'h800 * 5) && (fz_mdin[15:0] === 16'h5BA5) &&
              (fz_mbe === 4'h3)) hit5 = hit5 + 1;
        end else fz_mready = 1'b0;
        #1;
        if (fz_ready) begin @(negedge clk_sys); fz_valid = 1'b0; fz_mready = 1'b0; end
        else @(negedge clk_sys);
        fi = fi + 1;
      end
      if (fz_valid) begin
        $display("FAIL full-buffer combine: the waiting store was never accepted after a drain");
        errors = errors + 1;
        fz_valid = 1'b0;
      end
      fi = 0;
      while (fz_busy && (fi < 4000)) begin
        if (fz_mvalid && !fz_mready) begin
          fz_mready = 1'b1;
          nwr = nwr + 1;
          if ((fz_maddr === fb + 32'h800 * 5) && (fz_mdin[15:0] === 16'h5BA5) &&
              (fz_mbe === 4'h3)) hit5 = hit5 + 1;
        end else fz_mready = 1'b0;
        @(negedge clk_sys);
        fi = fi + 1;
      end
      fz_mready = 1'b0;
      if (fz_busy || (nwr != 8) || (hit5 != 1)) begin
        $display("FAIL full-buffer combine: want 8 backend writes with entry 5 merged to 5BA5/be 3, got %0d writes, %0d merged hits%s",
                 nwr, hit5, fz_busy ? " (never drained)" : "");
        errors = errors + 1;
      end else
        $display("MEASURED full-buffer combine: store waited for one drain, then merged (8 writes, entry 5 = 5BA5)");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PEGC_STORE_RATE: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_PEGC_STORE_RATE: FAIL (%0d errors)", errors);
  end

endmodule
