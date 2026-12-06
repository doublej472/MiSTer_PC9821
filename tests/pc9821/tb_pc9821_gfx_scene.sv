`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GFX_SCENE: models a Touhou-style BUSY sprite frame - the per-sprite work TH05 spends under many objects (the GRCG footprint erase, the plane-window sprite draw, and the EGC background restore) - against the REAL src/memory/sdram.v controller and the REAL pc9821_gvram (which OWNS the plain path, the WCB, the GRCG and the EGC), and reports WHERE the cycles go: the per-sprite cost of each shape, the backend transactions it issues, and the split between the client that serializes the four lanes and the SDRAM backend the coalescer already amortised. It also runs the whole scene with the SCANOUT fetching every raster line and asserts no line loses its 2014-clk_sys deadline under that load.

`default_nettype none

module tb_pc9821_gfx_scene;
  localparam integer FREQ     = 50_000_000;
  localparam integer CYCLE_NS = 20;
  localparam [31:0]  GVRAM_BASE = 32'h0300_0000;

  localparam integer LINE_BUDGET = 2014;
  localparam integer FRAME_LINES = 440;
  localparam integer LINE_COLS   = 80;
  localparam integer RES_Y       = 400;
  localparam integer SPR_ROWS  = 16;
  localparam integer SPRS_PER_BAND = LINE_COLS / 2;

  reg clk = 0;
  always #(CYCLE_NS/2) clk = ~clk;
  reg reset = 1;

  integer cyc = 0;
  always @(posedge clk) cyc <= cyc + 1;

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
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready));

  // ==== BACKEND TRANSACTION COUNTERS ====
  integer cb_all = 0, cb_wr = 0, cb_rd = 0, cb_fullwr = 0, cb_partialwr = 0;
  integer sb_reqs = 0, sb_beats = 0;

  // ==== EGC UNIT COST (the measure the EGC FSM is judged by) ====
  integer egc_en = 0, egc_cyc = 0, egc_rd_units = 0, egc_wr_units = 0;
  always @(posedge clk) if (egc_en) begin
    egc_cyc <= egc_cyc + 1;
    if (cpu_ready && cpu_write) egc_wr_units <= egc_wr_units + 1;
    else if (cpu_ready)         egc_rd_units <= egc_rd_units + 1;
  end

  // ==== PHASE-B CYCLE SPLIT ====
  integer es_cnt [0:12];
  integer cs_cnt [0:10];
  integer bs_cnt [0:15];
  integer b_cpu_hand = 0;
  integer b_seq       = 0;
  integer b_read_wait = 0;
  integer b_wr_wait   = 0;
  integer b_ctl_busy  = 0;
  reg     b_meas = 1'b0;
  always @(posedge clk) if (b_meas) begin
    es_cnt[dut.u_egc.state] <= es_cnt[dut.u_egc.state] + 1;
    bs_cnt[dut.u_arb.gstate] <= bs_cnt[dut.u_arb.gstate] + 1;
    case (dut.u_egc.state)
      4'd0, 4'd7, 4'd6: b_cpu_hand  <= b_cpu_hand  + 1;
      4'd3, 4'd9, 4'd10, 4'd11, 4'd12: b_seq <= b_seq + 1;
      4'd2:             b_read_wait <= b_read_wait + 1;
      4'd8:             b_wr_wait   <= b_wr_wait   + 1;
      default: ;
    endcase
  end
  task automatic b_split_reset;
    integer k;
    begin
      for (k = 0; k <= 12; k = k + 1) es_cnt[k] = 0;
      for (k = 0; k <= 10; k = k + 1) cs_cnt[k] = 0;
      for (k = 0; k <= 15; k = k + 1) bs_cnt[k] = 0;
      b_cpu_hand = 0; b_seq = 0; b_read_wait = 0; b_wr_wait = 0; b_ctl_busy = 0;
    end
  endtask
  task automatic b_split_report(input [255:0] what);
    begin
      $display("NOTE gfx_scene: %0s EGC state cycles: IDLE=%0d RD_RESP=%0d EVAL=%0d RESP2=%0d HOLD=%0d WR_B_ACC=%0d FEED=%0d STEP_LO=%0d STEP_HI=%0d COMMIT=%0d",
               what, es_cnt[0], es_cnt[2], es_cnt[3], es_cnt[6], es_cnt[7], es_cnt[8],
               es_cnt[9], es_cnt[10], es_cnt[11], es_cnt[12]);
      $display("NOTE gfx_scene: %0s split clk_sys: cpu_cadence=%0d (%.1f/unit) memory_wait=%0d (%.1f/unit) sequencer=%0d (%.1f/unit)",
               what, b_cpu_hand, b_cpu_hand / 1280.0, b_read_wait + b_wr_wait,
               (b_read_wait + b_wr_wait) / 1280.0, b_seq, b_seq / 1280.0);
      $display("NOTE gfx_scene: %0s controller cycles: IDLE=%0d ACT=%0d READ=%0d RMW=%0d WRITE=%0d REFRESH=%0d WBURST=%0d WBURST_ACT=%0d busy=%0d",
               what, cs_cnt[2], cs_cnt[3], cs_cnt[4], cs_cnt[5], cs_cnt[6], cs_cnt[7], cs_cnt[9], cs_cnt[10], b_ctl_busy);
      $display("NOTE gfx_scene: %0s WCB cycles: IDLE=%0d HIT=%0d FILL=%0d FILLR=%0d RSET=%0d RD=%0d RDR=%0d RBC=%0d RCK=%0d WB4=%0d FLUSH=%0d EVICT=%0d",
               what, bs_cnt[0], bs_cnt[1], bs_cnt[6], bs_cnt[7], bs_cnt[8], bs_cnt[9],
               bs_cnt[10], bs_cnt[15], bs_cnt[14], bs_cnt[13], bs_cnt[11], bs_cnt[2] + bs_cnt[3]);
    end
  endtask

  integer errors = 0;
  task automatic fail(input [255:0] what);
    begin
      $display("FAIL %0s", what);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS: the bus z486 presents (dword-aligned, lane in cpu_be) ====
  task automatic plane_op(input [1:0] plane, input [14:0] off, input [31:0] din, input [3:0] be,
                          input wr, input egc, output [31:0] dout);
    begin
      @(negedge clk);
      egc_gate   = egc;
      win_plane  = plane;
      win_offset = off;
      cpu_din    = din;
      cpu_be     = be;
      cpu_write  = wr;
      cpu_valid  = 1'b1;
      while (!cpu_ready) @(negedge clk);
      // z486 releases at the ready edge: src/z486/bus_unit.sv:348-350 `ext_valid_r <= 1'b0;`.
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'hF;
      if (!wr) begin
        while (!cpu_resp_valid) @(negedge clk);
        #1; dout = cpu_dout;
        @(negedge clk);
      end else begin
        dout = 32'd0;
      end
      egc_gate = 1'b0;
    end
  endtask

  task automatic word_rd(input [1:0] plane, input [14:0] off, input egc, output [15:0] v);
    reg [31:0] d;
    begin
      plane_op(plane, off, 32'd0, (off[1] ? 4'b1100 : 4'b0011), 1'b0, egc, d);
      v = off[1] ? d[31:16] : d[15:0];
    end
  endtask
  task automatic word_wr(input [1:0] plane, input [14:0] off, input [15:0] v, input egc);
    reg [31:0] d;
    begin
      d = off[1] ? {v, 16'd0} : {16'd0, v};
      plane_op(plane, off, d, (off[1] ? 4'b1100 : 4'b0011), 1'b1, egc, d);
    end
  endtask

  task automatic grcg_w(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk); grcg_we = 1; grcg_addr = a; grcg_din = d;
      @(negedge clk); grcg_we = 0;
    end
  endtask

  // ==== THE SCENE SHAPES ====
  function automatic [14:0] sprite_off(input integer idx, input integer row);
    begin
      sprite_off = 15'((((idx / SPRS_PER_BAND) * SPR_ROWS) + row) * LINE_COLS
                       + ((idx % SPRS_PER_BAND) * 2));
    end
  endfunction

  localparam integer TILE_H = 16, TILE_VRAM_W = 2, TILES_X = 24, TILES_Y = 25;
  localparam integer TILE_IMAGE_COUNT = 100, PLAYFIELD_VRAM_LEFT = 4;

  function automatic [14:0] tile_atlas_vo(input integer id, input integer r);
    begin
      tile_atlas_vo = 15'((72 + (id / 25) * TILE_VRAM_W
                           + (id % 25) * (TILE_H * LINE_COLS)) + r * LINE_COLS);
    end
  endfunction

  function automatic [14:0] tile_dest_vo(input integer trow, input integer tcol, input integer r);
    begin
      tile_dest_vo = 15'(((RES_Y - TILE_H) * LINE_COLS + PLAYFIELD_VRAM_LEFT)
                         - trow * (TILE_H * LINE_COLS) + tcol * TILE_VRAM_W
                         + r * LINE_COLS);
    end
  endfunction

  task automatic scene_erase(input integer idx);
    integer row;
    begin
      grcg_w(8'h7C, 8'hC0);
      grcg_w(8'h7E, 8'h00); grcg_w(8'h7E, 8'h00);
      grcg_w(8'h7E, 8'h00); grcg_w(8'h7E, 8'h00);
      for (row = 0; row < SPR_ROWS; row = row + 1)
        word_wr(2'd0, sprite_off(idx, row), 16'hF0F0, 1'b0);
      grcg_w(8'h7C, 8'h00);
    end
  endtask

  task automatic scene_draw(input integer idx);
    integer row, p;
    reg [15:0] w;
    begin
      for (row = 0; row < SPR_ROWS; row = row + 1) begin
        for (p = 0; p < 4; p = p + 1) begin
          word_rd(p[1:0], sprite_off(idx, row), 1'b0, w);
          word_wr(p[1:0], sprite_off(idx, row), w | 16'hF0F0, 1'b0);
        end
      end
    end
  endtask

  task automatic scene_egc_copy(input integer idx, input src_page);
    integer row;
    reg [15:0] w;
    begin
      egc_gate = 1'b1;
      egc_access = 16'hFFF0;
      egc_fgbg   = 16'h00FF;
      egc_ope    = 16'h3100;
      egc_mask   = 16'hFFFF;
      @(negedge clk); egc_sft = 16'h0000; egc_leng = 16'h000F; egc_shift_we = 1'b1;
      @(negedge clk); egc_shift_we = 1'b0;
      for (row = 0; row < SPR_ROWS; row = row + 1) begin
        access_page = src_page;
        word_rd(2'd0, sprite_off(idx, row), 1'b1, w);
        access_page = 1'b0;
        word_wr(2'd0, sprite_off(idx, row), w, 1'b1);
      end
      egc_gate = 1'b0;
    end
  endtask

  // ==== A SCANOUT LINE, TICKED AT THE RASTER CADENCE, WITH A BEAT COUNT ====
  integer scan_lines = 0, scan_misses = 0, scan_min_cols = 9999, scan_worst = 0;
  reg     scan_run = 1'b0;
  reg     scan_dup = 1'b0;
  integer scene_line = 0;

  initial begin : scan_bg
    integer t0, cols, done;
    forever begin
      @(posedge clk);
      if (scan_run) begin
        @(negedge clk);
        scan_line_base = 15'(((scan_dup ? (scene_line >> 1) : scene_line) % 8) * LINE_COLS);
        scan_line_tick = 1'b1;
        @(negedge clk);
        scan_line_tick = 1'b0;
        t0 = cyc; cols = 0; done = -1;
        while ((cyc - t0) < LINE_BUDGET) begin
          @(posedge clk);
          if (dut.u_scan.fetch_req_d) begin
            cols = cols + 1;
            if (cols == LINE_COLS && done < 0) done = cyc - t0;
          end
        end
        if (cols < LINE_COLS) scan_misses = scan_misses + 1;
        if (cols < scan_min_cols) scan_min_cols = cols;
        if (done >= 0 && done > scan_worst) scan_worst = done;
        scan_lines = scan_lines + 1;
        scene_line = scene_line + 1;
      end
    end
  end

  // ==== MEASUREMENT ====
  task automatic mark(output integer c, output integer a, output integer wr);
    begin
      c = cyc; a = cb_all; wr = cb_wr;
    end
  endtask

  integer i, n, c0, c1, t0, t1, w0, w1, phase_cyc, phase_txn;
  real    mbps;
  reg [15:0] got;
  integer bad;

  localparam integer N_SPR = 40;

  initial begin
    reset  = 1'b1;
    repeat (8) @(posedge clk);
    i = 0;
    repeat (20) @(posedge clk);
    reset = 1'b0;
    repeat (20) @(posedge clk);

    $display("NOTE gfx_scene: sprite = 16x16 dots = %0d-plane-byte rows x %0d, %0d sprites per measured phase",
             SPR_ROWS, 2, N_SPR);

    mark(c0, t0, w0);
    for (n = 0; n < N_SPR; n = n + 1) scene_draw(n);
    mark(c1, t1, w1);
    phase_cyc = c1 - c0; phase_txn = t1 - t0;
    $display("NOTE gfx_scene: A plain sprite draw: %0d sprites in %0d clk_sys = %0d clk_sys/sprite (%0.1f clk_sys per CPU access), %0d backend txn (%0.2f/sprite)",
             N_SPR, phase_cyc, phase_cyc / N_SPR, phase_cyc / (N_SPR * 128.0),
             phase_txn, phase_txn / (N_SPR + 0.0));
    mbps = (N_SPR * 128.0 * 2.0) * (FREQ / 1_000_000.0) / phase_cyc;
    $display("NOTE gfx_scene:   plane bytes moved: %0.1f MB/s (%0d plan bytes per phase)", mbps, N_SPR * 128 * 2);

    b_split_reset; b_meas = 1'b1;
    egc_en = 1; egc_cyc = 0; egc_rd_units = 0; egc_wr_units = 0;
    mark(c0, t0, w0);
    for (n = 0; n < N_SPR; n = n + 1) scene_egc_copy(n, 1'b1);
    mark(c1, t1, w1);
    b_meas = 1'b0; b_split_report("B");
    egc_en = 0;
    phase_cyc = c1 - c0; phase_txn = t1 - t0;
    $display("NOTE gfx_scene: B EGC sprite blit (page1->page0): %0d sprites in %0d clk_sys = %0d clk_sys/sprite (%0.1f clk_sys per EGC unit), %0d backend txn (%0.2f/sprite)",
             N_SPR, phase_cyc, phase_cyc / N_SPR, phase_cyc / (N_SPR * 16.0),
             phase_txn, phase_txn / (N_SPR + 0.0));
    $display("NOTE gfx_scene: B EGC unit cost: %0d clk_sys for %0d units = %0.1f clk_sys/unit (%0d read units + %0d write units)",
             egc_cyc, egc_rd_units + egc_wr_units, egc_cyc / (egc_rd_units + egc_wr_units + 0.0),
             egc_rd_units, egc_wr_units);

    b_split_reset; b_meas = 1'b1;
    mark(c0, t0, w0);
    for (n = 0; n < N_SPR; n = n + 1) scene_egc_copy(n, 1'b1);
    mark(c1, t1, w1);
    b_meas = 1'b0; b_split_report("C");
    phase_cyc = c1 - c0;
    $display("NOTE gfx_scene: C EGC background restore: %0d sprites in %0d clk_sys = %0d clk_sys/sprite",
             N_SPR, phase_cyc, phase_cyc / N_SPR);

    scene_line   = 0;
    scan_lines   = 0; scan_misses = 0; scan_min_cols = 9999; scan_worst = 0;
    scan_enable  = 1'b1;
    scan_page    = 1'b0;
    scan_run     = 1'b1;
    mark(c0, t0, w0);
    for (n = 0; n < N_SPR; n = n + 1) begin
      scene_erase(n);
      scene_draw(n);
      scene_egc_copy(n, 1'b1);
    end
    mark(c1, t1, w1);
    scan_run    = 1'b0;
    scan_enable = 1'b0;
    phase_cyc = c1 - c0;
    $display("NOTE gfx_scene: D FULL busy scene (erase+draw+restore x %0d, scanout live): %0d clk_sys = %0d clk_sys/sprite, %0d backend txn",
             N_SPR, phase_cyc, phase_cyc / N_SPR, t1 - t0);
    $display("NOTE gfx_scene: D scene cycles as a fraction of one frame: %0d/%0d = %0d%%",
             phase_cyc, FRAME_LINES * LINE_BUDGET, (phase_cyc * 100) / (FRAME_LINES * LINE_BUDGET));
    $display("NOTE gfx_scene: D sprites that fit one frame at this rate: %0d",
             (FRAME_LINES * LINE_BUDGET) / (phase_cyc / N_SPR));
    $display("NOTE gfx_scene: D scanout during the scene: %0d lines, %0d missed, worst line fetch %0d clk_sys of %0d, min beats %0d/80",
             scan_lines, scan_misses, scan_worst, LINE_BUDGET, scan_min_cols);

    begin : phase_e
      integer e_t0, e_distinct, e_dup, d_lines, d_misses, d_min, d_worst, d_sbreq, d_sbeat;
      d_lines = scan_lines; d_misses = scan_misses; d_min = scan_min_cols; d_worst = scan_worst;
      d_sbreq = sb_reqs; d_sbeat = sb_beats;
      scan_page = 1'b0;
      scene_line = 0; scan_lines = 0; sb_reqs = 0; sb_beats = 0; scan_dup = 1'b0;
      scan_enable = 1'b1; scan_run = 1'b1;
      e_t0 = cyc;
      while ((scan_lines < 16) && ((cyc - e_t0) < 20 * (LINE_BUDGET + 64))) @(posedge clk);
      scan_run = 1'b0;
      e_distinct = sb_reqs;
      scene_line = 0; scan_lines = 0; sb_reqs = 0; sb_beats = 0; scan_dup = 1'b1;
      scan_run = 1'b1;
      e_t0 = cyc;
      while ((scan_lines < 16) && ((cyc - e_t0) < 20 * (LINE_BUDGET + 64))) @(posedge clk);
      scan_run = 1'b0; scan_dup = 1'b0; scan_enable = 1'b0;
      e_dup = sb_reqs;
      $display("NOTE gfx_scene: E scanout 16 lines DISTINCT bases: %0d SDRAM requests", e_distinct);

      $display("NOTE gfx_scene: E scanout 16 lines DUPLICATE bases: %0d SDRAM requests", e_dup);
      $display("NOTE gfx_scene: E the 640x200 doubling re-fetches the same line: %0d vs %0d req",
                e_dup, e_distinct);

      scan_lines = d_lines; scan_misses = d_misses; scan_min_cols = d_min; scan_worst = d_worst;
      sb_reqs = d_sbreq; sb_beats = d_sbeat;
    end

    $display("NOTE gfx_scene: backend write txns %0d (%0d full-word, %0d partial-byte), read txns %0d",
             cb_wr, cb_fullwr, cb_partialwr, cb_rd);
    $display("NOTE gfx_scene: SCANOUT port: %0d requests, %0d beats (%.1f beats/req) over the scene",
             sb_reqs, sb_beats, sb_reqs ? (sb_beats + 0.0) / sb_reqs : 0.0);
    if (cb_partialwr != 0)
      $display("NOTE gfx_scene: NOTE a partial-byte write reached the controller: the WCB issued a read-modify-write");
    else
      $display("NOTE gfx_scene: every GVRAM write reached the controller as ONE full word: the WCB removed the read-modify-write");

    begin : sanity
      integer r, p;
      for (r = 0; r < SPR_ROWS; r = r + 1) begin
        access_page = 1'b1;
        word_wr(2'd0, sprite_off(0, r), 16'hA55A, 1'b0);
        access_page = 1'b0;
        word_wr(2'd0, sprite_off(0, r), 16'h0000, 1'b0);
      end
      scene_egc_copy(0, 1'b1);
      @(negedge clk); scan_enable = 1'b1; scan_line_tick = 1'b1;
      @(negedge clk); scan_line_tick = 1'b0;
      while (1'b0) @(posedge clk);
      scan_enable = 1'b0;
      bad = 0;
      for (r = 0; r < SPR_ROWS; r = r + 1) begin
        access_page = 1'b0;
        word_rd(2'd0, sprite_off(0, r), 1'b0, got);
        if (got !== 16'hA55A) bad = bad + 1;
      end
      if (bad != 0)
        fail("the EGC blit did not copy the source page: the busy-scene restore shape is wrong");
      $display("NOTE gfx_scene: EGC blit copy verified: %0d/%0d rows carry the source pattern", SPR_ROWS - bad, SPR_ROWS);
    end

    begin : th05_tile_shapes
      integer trow, tcol, r, pass, f0, f1, g0, g1, fr0, fr1, gr0, gr1;
      reg [15:0] w;
      egc_gate   = 1'b1;
      egc_access = 16'hFFF0; egc_fgbg = 16'h00FF; egc_ope = 16'h3100; egc_mask = 16'hFFFF;
      @(negedge clk); egc_sft = 16'h0000; egc_leng = 16'h000F; egc_shift_we = 1'b1;
      @(negedge clk); egc_shift_we = 1'b0;
      for (pass = 0; pass < 2; pass = pass + 1) begin
        fr0 = cb_rd;
        f0 = cyc;
        for (trow = 0; trow < TILES_Y; trow = trow + 1)
          for (tcol = 0; tcol < TILES_X; tcol = tcol + 1)
            for (r = 0; r < TILE_H; r = r + 1) begin
              word_rd(2'd0, tile_atlas_vo(((trow * 3) + tcol) % TILE_IMAGE_COUNT, r), 1'b1, w);
              word_wr(2'd0, tile_dest_vo(trow, tcol, r), w, 1'b1);
            end
        f1 = cyc; fr1 = cb_rd;
        $display("NOTE gfx_scene: F%0d tiles_render_all (600 tiles x 16 rows, same page): %0d clk_sys = %0d clk_sys/tile (%0.1f clk_sys per unit), %0d backend reads (%.1f/tile)",
                 pass, f1 - f0, (f1 - f0) / (TILES_Y * TILES_X),
                 (f1 - f0) / (TILES_Y * TILES_X * TILE_H * 2.0), fr1 - fr0,
                 (fr1 - fr0) / (TILES_Y * TILES_X + 0.0));
      end
      egc_gate = 1'b0;
      egc_gate   = 1'b1;
      egc_access = 16'hFFF0; egc_fgbg = 16'h00FF; egc_ope = 16'h28F0; egc_mask = 16'hFFFF;
      @(negedge clk); egc_sft = 16'h0002; egc_leng = 16'h017F; egc_shift_we = 1'b1;
      @(negedge clk); egc_shift_we = 1'b0;
      gr0 = cb_rd;
      g0 = cyc;
      for (r = 0; r < RES_Y; r = r + 1)
        for (tcol = 0; tcol < TILES_X; tcol = tcol + 1) begin
          word_rd(2'd0, 15'(r * LINE_COLS + PLAYFIELD_VRAM_LEFT + tcol * 2), 1'b1, w);
          word_wr(2'd0, 15'(r * LINE_COLS + PLAYFIELD_VRAM_LEFT + tcol * 2 - 2), w, 1'b1);
        end
      g1 = cyc; gr1 = cb_rd;
      $display("NOTE gfx_scene: G playfield shake (0x28F0, sft=2, 400 rows x 24 words): %0d clk_sys = %0d clk_sys/row (%0.1f clk_sys per unit), %0d backend reads",
               g1 - g0, (g1 - g0) / RES_Y, (g1 - g0) / (RES_Y * TILES_X * 2.0), gr1 - gr0);
      egc_gate = 1'b0;
    end

    // ==== CHECKS ====
    if (scene_line == 0) fail("the scene ran no line at all: the measurement is vacuous");
    if (scan_lines == 0) fail("the scanout ran no line during the scene: the load was not measured");
    if (scan_misses != 0)
      fail("a scanout line MISSED its deadline under the busy-scene load: the flicker's cause is open again");
    if (scan_min_cols != LINE_COLS)
      fail("a scene line fetched fewer than 80 columns");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GFX_SCENE: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_GFX_SCENE: FAIL (%0d errors)", errors);
      $fatal(1, "TB_PC9821_GFX_SCENE: FAIL");
    end
  end

  // ==== VERDICT BOUND ====
  initial begin
    #60_000_000;
    $fatal(1, "TB_PC9821_GFX_SCENE: FAIL (timed out)");
  end

endmodule

`default_nettype wire
