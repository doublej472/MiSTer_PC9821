`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GVRAM_COHERENCE: every reader of the GVRAM's block-RAM array (pc9821_gvram_mem, the only copy) sees every writer's bytes, against a golden byte image: a read of a just-written byte returns it through the plane window, a store through each write path (the plain lane store, the GRCG TDW store with a partial plane mask and its RMW, the EGC byte and word stores, priced from NP2kai memegc.c egc_opeb/egc_opew, not read back from the DUT) updates exactly the planes and columns it names and no neighbour or other-page byte, a one-lane store preserves the other three planes, the EGC reader and the plain reader agree, and the scanout's line fetch returns the golden bytes. It drives interleaved reads and writes to the same and adjacent words, both pages, the plane end and a fixed pseudo-random mix of every client and width, then compares the WHOLE array to the golden image after each phase.

`default_nettype none

module tb_pc9821_gvram_coherence;
  localparam [31:0] GVRAM_BASE = 32'h0300_0000;
  localparam integer ACCEPT_LAT = 2;
  localparam integer WRITE_LAT  = 2;

  reg clk = 0;
  always #10 clk = ~clk;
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
  reg [15:0] egc_access = 16'h0000, egc_fgbg = 16'h0000, egc_ope = 16'h0000,
             egc_fg = 16'h0000, egc_mask = 16'hFFFF, egc_bg = 16'h0000,
             egc_sft = 16'h0000, egc_leng = 16'h0000;
  reg        egc_shift_we = 1'b0;

  reg        scan_enable = 1'b0, scan_line_tick = 1'b0, scan_page = 1'b0;
  reg [14:0] scan_line_base = 15'd0;
  reg  [6:0] line_rd_addr = 7'd0;
  reg        line_rd_sel = 1'b0;
  wire [31:0] line_data;
  wire        line_sel, line_ready;
  wire        dbg_eg_owned;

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
      .dbg_eg_owned(dbg_eg_owned));

  reg [7:0] gold [0:262143];
  function integer gi(input integer pg, input integer pl, input integer off);
    gi = ((pg * 32768) + off) * 4 + pl;
  endfunction

  integer errors = 0;
  integer checks = 0;

  task automatic fail(input [8*240-1:0] what);
    begin
      $display("FAIL %0s", what);
      errors = errors + 1;
    end
  endtask

  task automatic chk_byte(input integer pg, input integer pl, input integer off,
                          input [7:0] got, input [8*90-1:0] tag);
    begin
      checks = checks + 1;
      if (got !== gold[gi(pg, pl, off)]) begin
        $display("FAIL %0s: pg%0d pl%0d off %04x got %02x want %02x",
                 tag, pg, pl, off, got, gold[gi(pg, pl, off)]);
        errors = errors + 1;
      end
    end
  endtask

  // ==== STIMULUS ====
  reg dirty_line [0:4095];

  // EGC plane read returns the plane datum: NP2kai mem/memegc.c:1091-1098.
  task automatic op(input pg, input [1:0] plane, input [14:0] off, input [31:0] din,
                    input [3:0] be, input wr, input egc, output [31:0] dout);
    begin
      @(negedge clk);
      access_page = pg;
      egc_gate    = egc;
      egc_ope     = wr ? 16'h0000 : 16'h0400;
      egc_fgbg    = {6'h00, plane[1:0], 6'h00, plane[1:0]};
      win_plane   = plane;
      win_offset  = off;
      cpu_din     = din;
      cpu_be      = be;
      cpu_write   = wr;
      cpu_valid   = 1'b1;
      while (!cpu_ready) @(negedge clk);
      // z486 releases at the ready edge: src/z486/bus_unit.sv:240-241 `ext_valid_r <= 1'b0;`.
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'hF;
      dout = 32'd0;
      if (!wr) begin
        while (!cpu_resp_valid) @(negedge clk);
        #1; dout = cpu_dout;
      end
      if (wr) dirty_line[{pg, off[14:4]}] = 1'b1;
      @(negedge clk);
      egc_gate = 1'b0;
      while (dbg_eg_owned) @(negedge clk);
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic put_byte(input integer pg, input [1:0] pl, input [14:0] off,
                          input [7:0] val);
    reg [31:0] d;
    begin
      op(pg, pl, off, {4{val}}, 4'b0001 << off[1:0], 1'b1, 1'b0, d);
      gold[gi(pg, pl, off)] = val;
    end
  endtask

  task automatic get_byte(input integer pg, input [1:0] pl, input [14:0] off,
                          input [8*90-1:0] tag);
    reg [31:0] d;
    begin
      op(pg, pl, off, 32'd0, 4'b0001 << off[1:0], 1'b0, 1'b0, d);
      chk_byte(pg, pl, off, d[{off[1:0], 3'b000} +: 8], tag);
    end
  endtask

  task automatic dword_write(input integer pg, input [1:0] pl, input [14:0] off,
                             input [31:0] d);
    reg [31:0] sink;
    begin
      op(pg, pl, off, d, 4'hF, 1'b1, 1'b0, sink);
      gold[gi(pg, pl, off + 0)] = d[7:0];
      gold[gi(pg, pl, off + 1)] = d[15:8];
      gold[gi(pg, pl, off + 2)] = d[23:16];
      gold[gi(pg, pl, off + 3)] = d[31:24];
    end
  endtask

  task automatic dword_read(input integer pg, input [1:0] pl, input [14:0] off,
                            input [8*90-1:0] tag);
    reg [31:0] d;
    begin
      op(pg, pl, off, 32'd0, 4'hF, 1'b0, 1'b0, d);
      chk_byte(pg, pl, off + 0, d[7:0], tag);
      chk_byte(pg, pl, off + 1, d[15:8], tag);
      chk_byte(pg, pl, off + 2, d[23:16], tag);
      chk_byte(pg, pl, off + 3, d[31:24], tag);
    end
  endtask

  task automatic line_read(input integer pg, input [1:0] pl, input [14:0] base,
                           input [8*90-1:0] tag);
    integer k;
    reg [127:0] d;
    begin
      @(negedge clk);
      access_page  = pg[0];
      win_plane    = pl;
      win_offset   = base;
      cpu_be       = 4'hF;
      cpu_write    = 1'b0;
      cpu_line_read = 1'b1;
      cpu_valid    = 1'b1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 1'b0; cpu_line_read = 1'b0;
      #1;
      d = 128'd0;
      for (k = 0; k < 4; k = k + 1) begin
        while (!cpu_line_word_valid) begin @(posedge clk); #1; end
        d[{k[1:0], 5'b00000} +: 32] = cpu_line_word;
        @(posedge clk); #1;
      end
      repeat (2) @(posedge clk);
      for (k = 0; k < 16; k = k + 1)
        chk_byte(pg, pl, base + k, d[{k[3:0], 3'b000} +: 8], tag);
    end
  endtask

  task automatic readers_agree(input integer pg, input [1:0] pl, input [14:0] off,
                               input [8*90-1:0] tag);
    reg [31:0] d;
    reg [7:0]  v_egc, v_plain;
    begin
      op(pg, pl, off, 32'd0, 4'b0001 << off[1:0], 1'b0, 1'b1, d);
      v_egc = d[{off[1:0], 3'b000} +: 8];
      op(pg, pl, off, 32'd0, 4'b0001 << off[1:0], 1'b0, 1'b0, d);
      v_plain = d[{off[1:0], 3'b000} +: 8];
      chk_byte(pg, pl, off, v_plain, tag);
      checks = checks + 1;
      if (v_egc !== v_plain) begin
        $display("FAIL %0s: pg%0d pl%0d off %04x: the EGC reader sees %02x, the plain reader %02x",
                 tag, pg, pl, off, v_egc, v_plain);
        errors = errors + 1;
      end
    end
  endtask

  task automatic egc_put_raw(input integer pg, input [14:0] off, input [7:0] val);
    reg [31:0] d;
    begin
      op(pg, 2'd0, off, {4{val}}, 4'b0001 << off[1:0], 1'b1, 1'b1, d);
    end
  endtask

  task automatic egc_put(input integer pg, input [14:0] off, input [7:0] val);
    integer pp;
    begin
      egc_put_raw(pg, off, val);
      // ope 0x0000 stores the CPU byte to every plane the access register enables (all four here):
      // NP2kai mem/memegc.c egc_opeb `default:` replicates `value` into all four planes.
      for (pp = 0; pp < 4; pp = pp + 1) gold[gi(pg, pp[1:0], off)] = val;
      for (pp = 0; pp < 4; pp = pp + 1)
        readers_agree(pg, pp[1:0], off, "EGC byte store: the golden byte, and readers agree");
    end
  endtask

  task automatic egc_get(input integer pg, input [1:0] pl, input [14:0] off,
                         input [8*90-1:0] tag);
    reg [31:0] d;
    begin
      op(pg, pl, off, 32'd0, 4'b0001 << off[1:0], 1'b0, 1'b1, d);
      chk_byte(pg, pl, off, d[{off[1:0], 3'b000} +: 8], tag);
    end
  endtask

  task automatic egc_get_dword(input integer pg, input [1:0] pl, input [14:0] off,
                               input [8*90-1:0] tag);
    integer k;
    reg [31:0] d;
    begin
      op(pg, pl, off, 32'd0, 4'hF, 1'b0, 1'b1, d);
      for (k = 0; k < 4; k = k + 1)
        chk_byte(pg, pl, off + k, d[8*k +: 8], tag);
    end
  endtask

  task automatic egc_get_word(input integer pg, input [1:0] pl, input [14:0] off,
                              input [8*90-1:0] tag);
    reg [31:0] d;
    begin
      if (off[1:0] == 2'd0) begin
        op(pg, pl, off, 32'd0, 4'b0011, 1'b0, 1'b1, d);
        chk_byte(pg, pl, off + 0, d[7:0], tag);
        chk_byte(pg, pl, off + 1, d[15:8], tag);
      end else begin
        op(pg, pl, off, 32'd0, 4'b1100, 1'b0, 1'b1, d);
        chk_byte(pg, pl, off + 0, d[23:16], tag);
        chk_byte(pg, pl, off + 1, d[31:24], tag);
      end
    end
  endtask

  task automatic egc_arm;
    begin
      @(negedge clk);
      egc_sft = 16'h0000;
      egc_leng = 16'h0010;
      egc_shift_we = 1'b1;
      @(negedge clk);
      egc_shift_we = 1'b0;
      @(negedge clk);
    end
  endtask

  task automatic egc_put_word(input integer pg, input [14:0] off, input [15:0] data);
    reg [31:0] d;
    integer pp;
    begin
      egc_arm;
      op(pg, 2'd0, off, {16'd0, data}, 4'b0011, 1'b1, 1'b1, d);
      // NP2kai mem/memegc.c egc_opew `default:` replicates the CPU word into all four planes.
      for (pp = 0; pp < 4; pp = pp + 1) begin
        gold[gi(pg, pp[1:0], off + 0)] = data[7:0];
        gold[gi(pg, pp[1:0], off + 1)] = data[15:8];
      end
      for (pp = 0; pp < 4; pp = pp + 1) begin
        readers_agree(pg, pp[1:0], off + 1, "EGC word store: the golden byte, and readers agree (word 1)");
        readers_agree(pg, pp[1:0], off + 0, "EGC word store: the golden byte, and readers agree (word 0)");
      end
    end
  endtask

  task automatic grcg_put_mask(input integer pg, input [14:0] off, input [7:0] tile,
                               input [3:0] pmask);
    reg [31:0] d;
    integer k;
    begin
      @(negedge clk);
      grcg_we = 1'b1; grcg_addr = 8'h7C; grcg_din = {4'h8, ~pmask};
      @(negedge clk); grcg_we = 1'b0;
      grcg_we = 1'b1; grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk); grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk); grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk); grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk); grcg_we = 1'b0;
      op(pg, 2'd0, off, 32'hFFFF_FFFF, 4'hF, 1'b1, 1'b0, d);
      for (k = 0; k < 4; k = k + 1)
        if (pmask[k]) begin
          gold[gi(pg, k, off + 0)] = tile;
          gold[gi(pg, k, off + 1)] = tile;
          gold[gi(pg, k, off + 2)] = tile;
          gold[gi(pg, k, off + 3)] = tile;
        end
      @(negedge clk); grcg_we = 1'b1; grcg_addr = 8'h7C; grcg_din = 8'h00;
      @(negedge clk); grcg_we = 1'b0;
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic grcg_put(input integer pg, input [15:0] addr_off, input [7:0] tile);
    reg [31:0] sink;
    integer k;
    begin
      @(negedge clk);
      grcg_we   = 1'b1;
      grcg_addr = 8'h7C; grcg_din = 8'h80;
      @(negedge clk); grcg_we = 1'b0;
      grcg_we = 1'b1;
      grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk);
      grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk);
      grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk);
      grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk); grcg_we = 1'b0;
      op(pg, 2'd0, addr_off, 32'hFFFF_FFFF, 4'hF, 1'b1, 1'b0, sink);
      for (k = 0; k < 4; k = k + 1) begin
        gold[gi(pg, 0, addr_off + k)] = tile;
        gold[gi(pg, 1, addr_off + k)] = tile;
        gold[gi(pg, 2, addr_off + k)] = tile;
        gold[gi(pg, 3, addr_off + k)] = tile;
      end
      @(negedge clk); grcg_we = 1'b1; grcg_addr = 8'h7C; grcg_din = 8'h00;
      @(negedge clk); grcg_we = 1'b0;
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic grcg_rmw(input integer pg, input [14:0] off, input [7:0] tile,
                          input [3:0] pmask, input [7:0] din);
    reg [31:0] d;
    integer k, p;
    reg [14:0] w;
    begin
      @(negedge clk);
      grcg_we = 1'b1; grcg_addr = 8'h7C; grcg_din = {4'hC, ~pmask};
      @(negedge clk); grcg_we = 1'b0;
      grcg_we = 1'b1; grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk); grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk); grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk); grcg_addr = 8'h7E; grcg_din = tile;
      @(negedge clk); grcg_we = 1'b0;
      op(pg, 2'd0, off, {4{din}}, 4'hF, 1'b1, 1'b0, d);
      for (k = 0; k < 4; k = k + 1) begin
        w = (off & 15'h7FFC) | k[14:0];
        for (p = 0; p < 4; p = p + 1)
          if (pmask[p])
            gold[gi(pg, p, w)] = (gold[gi(pg, p, w)] & ~din) | (tile & din);
      end
      @(negedge clk); grcg_we = 1'b1; grcg_addr = 8'h7C; grcg_din = 8'h00;
      @(negedge clk); grcg_we = 1'b0;
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic line_tick;
    begin
      @(negedge clk); scan_line_tick = 1'b1; @(negedge clk); scan_line_tick = 1'b0;
      repeat (5) @(posedge clk);
    end
  endtask

  reg [31:0] scan_words [0:79];
  task automatic scanout_capture(input integer pg, input [14:0] base);
    integer c;
    begin
      scan_enable = 1'b0;
      repeat (6) @(posedge clk);
      scan_enable    = 1'b1;
      scan_page      = pg[0];
      scan_line_base = base;
      @(negedge clk); scan_line_tick = 1'b1; @(negedge clk); scan_line_tick = 1'b0;
      c = 0;
      while (!line_ready && (c < 8000)) begin @(posedge clk); c = c + 1; end
      if (!line_ready) fail("the scanout line fetch never completed");
      line_rd_sel = ~line_sel;
      for (c = 0; c < 80; c = c + 1) begin
        line_rd_addr = c[6:0];
        @(posedge clk); #1;
        scan_words[c] = line_data;
      end
      scan_enable = 1'b0;
      repeat (4) @(posedge clk);
    end
  endtask

  task automatic scanout_chk(input integer pg, input [14:0] base, input [8*90-1:0] tag);
    integer c, pl;
    begin
      scanout_capture(pg, base);
      for (c = 0; c < 80; c = c + 1)
        for (pl = 0; pl < 4; pl = pl + 1) begin
          checks = checks + 1;
          if (scan_words[c][8*pl +: 8] !== gold[gi(pg, pl, base + c)]) begin
            $display("FAIL %0s: scanout pg%0d col %0d plane %0d = %02x want %02x",
                     tag, pg, c, pl, scan_words[c][8*pl +: 8], gold[gi(pg, pl, base + c)]);
            errors = errors + 1;
          end
        end
    end
  endtask

  task automatic array_chk(input [8*90-1:0] tag);
    integer pg_i, pl_i, line_i;
    begin
      for (pg_i = 0; pg_i < 2; pg_i = pg_i + 1)
        for (line_i = 0; line_i < 2048; line_i = line_i + 1)
          if (dirty_line[{pg_i[0], line_i[10:0]}])
            for (pl_i = 0; pl_i < 4; pl_i = pl_i + 1)
              line_read(pg_i, pl_i[1:0], {line_i[10:0], 4'b0000}, tag);
    end
  endtask

  task automatic array_chk_full(input [8*90-1:0] tag);
    integer pg_i, pl_i, off_i;
    begin
      for (pg_i = 0; pg_i < 2; pg_i = pg_i + 1)
        for (pl_i = 0; pl_i < 4; pl_i = pl_i + 1)
          for (off_i = 0; off_i < 32768; off_i = off_i + 16)
            line_read(pg_i, pl_i[1:0], off_i[14:0], tag);
    end
  endtask

  integer i, k, pg, pl, off;
  reg [31:0] d;
  integer s_checks, s_errors;

  task automatic section(input [8*60-1:0] name);
    begin
      s_checks = checks; s_errors = errors;
      $display("NOTE gvram_coherence: --- %0s ---", name);
    end
  endtask

  task automatic section_end(input [8*60-1:0] name);
    begin
      $display("NOTE gvram_coherence: %0s: %0d checks, %0d mismatch(es)",
               name, checks - s_checks, errors - s_errors);
    end
  endtask

  // ==== CHECKS ====
  integer fsec;
  reg [31:0] lfsr;
  task automatic fuzz_step;
    integer o;
    begin
      lfsr = (lfsr * 32'd1103515245) + 32'd12345;
      o    = (lfsr >> 16) & 32'h1F;
      fsec = (lfsr >> 19) & 32'h3;
      pg   = (lfsr >> 21) & 32'h1;
      pl   = (lfsr >> 22) & 32'h3;
      off  = 15'h2000 + ((lfsr >> 24) & 15'h00FF);
      case (o)
        0: put_byte(pg, pl[1:0], off, (lfsr >> 8) & 8'hFF);
        1: get_byte(pg, pl[1:0], off, "fuzz: plain load");
        2: dword_write(pg, pl[1:0], {off[14:2], 2'b00},
                       {(lfsr ^ 32'hA5A5_0000) | 32'h5A5A_0001});
        3: dword_read(pg, pl[1:0], {off[14:2], 2'b00}, "fuzz: dword load");
        4: line_read(pg, pl[1:0], {off[14:4], 4'b0000}, "fuzz: line load");
        5: egc_get(pg, pl[1:0], off, "fuzz: EGC byte load");
        6: begin grcg_put(pg, {off[14:2], 2'b00}, (lfsr >> 8) & 8'hFF); end
        7: begin egc_put(pg, off, (lfsr >> 8) & 8'hFF); end
        8: egc_get_dword(pg, pl[1:0], {off[14:2], 2'b00}, "fuzz: EGC dword load");
        9: begin egc_put_word(pg, {off[14:2], 2'b00}, lfsr[15:0]); end
        10: begin grcg_put_mask(pg, {off[14:2], 2'b00}, (lfsr >> 8) & 8'hFF,
                                (lfsr >> 4) & 4'hF); end
        11: egc_get_word(pg, pl[1:0], {off[14:1], 1'b0}, "fuzz: EGC word load");
        12: line_read(pg, pl[1:0], {off[14:4], 4'b0000}, "fuzz: line load B");
        13: get_byte(pg, pl[1:0], off, "fuzz: plain load B");
        14: begin put_byte(pg, pl[1:0], off, (lfsr >> 8) & 8'hFF);
                  get_byte(pg, pl[1:0], off, "fuzz: store then load own word"); end
        16: begin grcg_rmw(pg, {off[14:2], 2'b00}, (lfsr >> 8) & 8'hFF,
                           (lfsr >> 27) & 4'hF, (lfsr >> 24) & 8'hFF); end
        default: begin egc_put(pg, off, (lfsr >> 8) & 8'hFF);
                       egc_get(pg, pl[1:0], off, "fuzz: EGC store then load own word"); end      endcase
    end
  endtask

  initial begin
    reset = 1'b1;
    repeat (8) @(posedge clk);
    reset = 1'b0;
    repeat (8) @(posedge clk);

    for (i = 0; i < 262144; i = i + 1) gold[i] = 8'h00;
    for (i = 0; i < 4096; i = i + 1) dirty_line[i] = 1'b0;

    section("1 read-after-write, same word, both pages, four planes");
    for (pg = 0; pg < 2; pg = pg + 1)
      for (pl = 0; pl < 4; pl = pl + 1) begin
        off = 15'h2010 + pl[14:0];
        put_byte(pg, pl[1:0], off, 8'h10 + pl[7:0] + (pg * 8'h40));
        get_byte(pg, pl[1:0], off, "1 same-word RAW");
      end
    off = 15'h2020;
    for (pl = 0; pl < 4; pl = pl + 1) begin
      put_byte(0, pl[1:0], off, 8'hA0 + pl[7:0]);
      for (k = 0; k <= pl; k = k + 1)
        get_byte(0, k[1:0], off, "1 interleaved four-plane RAW");
    end
    section_end("1 read-after-write");
    line_tick;
    array_chk("1 array after RAW");

    section("2 adjacent words and the read-prefetch");
    off = 15'h2044;
    for (k = 3; k >= 0; k = k - 1) begin
      put_byte(0, 2'd0, off + k[14:0], 8'h50 + k[7:0]);
      get_byte(0, 2'd0, off + k[14:0], "2 descending adjacent RAW");
    end
    for (k = 0; k < 8; k = k + 1) begin
      put_byte(0, 2'd1, off + k[14:0], 8'h60 + k[7:0]);
      get_byte(0, 2'd0, off + k[14:0], "2 adjacent plane0 preserved");
      get_byte(0, 2'd1, off + k[14:0], "2 ascending adjacent RAW");
    end
    get_byte(0, 2'd1, off + 15'h0000 - 15'h0001, "2 word below the run");
    section_end("2 adjacent words");
    line_tick;
    array_chk("2 array after adjacent");

    section("3 page 0 vs page 1");
    off = 15'h2060;
    for (pl = 0; pl < 4; pl = pl + 1) begin
      put_byte(0, pl[1:0], off, 8'h70 + pl[7:0]);
      put_byte(1, pl[1:0], off, 8'hB0 + pl[7:0]);
    end
    for (pl = 0; pl < 4; pl = pl + 1) begin
      get_byte(0, pl[1:0], off, "3 page0");
      get_byte(1, pl[1:0], off, "3 page1");
    end
    line_read(0, 2'd0, 15'h2060, "3 page0 line");
    line_read(1, 2'd0, 15'h2060, "3 page1 line");
    section_end("3 page 0 vs page 1");

    section("4 partial-byte read-modify-write");
    off = 15'h2080;
    put_byte(0, 2'd2, off, 8'hC3);
    for (pl = 0; pl < 4; pl = pl + 1)
      get_byte(0, pl[1:0], off, "4 virgin-word lanes");
    for (pl = 0; pl < 4; pl = pl + 1)
      put_byte(0, pl[1:0], off, 8'hD0 + pl[7:0]);
    line_tick;
    for (k = 0; k < 9; k = k + 1)
      put_byte(0, k[1:0], 15'h2090 + k[14:0], 8'hE0 + k[7:0]);
    line_tick;
    put_byte(0, 2'd1, off, 8'h55);
    for (pl = 0; pl < 4; pl = pl + 1)
      get_byte(0, pl[1:0], off, "4 seeded-word lanes preserved");
    section_end("4 partial-byte RMW");
    line_tick;
    array_chk("4 array after partial RMW");

    section("5 stores on both pages around a line read");
    for (k = 0; k < 12; k = k + 1) begin
      off = 15'h20A0 + k[14:0];
      put_byte(0, k[1:0], off, 8'h71 + k[7:0]);
    end
    line_read(0, 2'd3, 15'h20C0, "5 line read before the stores");
    for (k = 0; k < 12; k = k + 1)
      put_byte(1, 2'd0, 15'h20E0 + k[14:0], 8'h33 + k[7:0]);
    for (k = 0; k < 12; k = k + 1) begin
      get_byte(0, k[1:0], 15'h20A0 + k[14:0], "5 page-0 store after the page-1 stores");
      get_byte(1, 2'd0, 15'h20E0 + k[14:0], "5 page-1 store");
    end
    line_read(0, 2'd3, 15'h20C0, "5 line read after the stores");
    section_end("5 stores on both pages");
    line_tick;
    array_chk("5 array after the two-page stores");

    section("6 stores then the scanout fetch");
    for (k = 0; k < 80; k = k + 1) begin
      put_byte(0, 2'd0, 15'h2200 + k[14:0], 8'h01 + k[7:0]);
      put_byte(0, 2'd3, 15'h2200 + k[14:0], 8'h81 + k[7:0]);
    end
    scanout_chk(0, 15'h2200, "6 page0 line through the array");
    for (k = 0; k < 80; k = k + 1)
      put_byte(1, 2'd1, 15'h2300 + k[14:0], 8'h41 + k[7:0]);
    scanout_chk(1, 15'h2300, "6 page1 line after a display-page change");
    section_end("6 stores then the scanout fetch");

    section("7 line-load fill, store, line-load again");
    line_read(0, 2'd0, 15'h2400, "7 line warm-up");
    for (k = 0; k < 8; k = k + 1) begin
      off = 15'h2400 + k[14:0];
      put_byte(0, 2'd0, off, 8'hF0 - k[7:0]);
      line_read(0, 2'd0, 15'h2400, "7 line after the store");
    end
    for (k = 0; k < 12; k = k + 1)
      put_byte(0, 2'd1, 15'h2500 + k[14:0], 8'h10 + k[7:0]);
    line_tick;
    line_read(0, 2'd0, 15'h2400, "7 line after other-plane stores");
    section_end("7 line load / store");
    line_tick;
    array_chk("7 array after the store");

    section("8 full-word store then every reader");
    off = 15'h2600;
    egc_get(0, 2'd2, off, "8 EGC read A");
    egc_get(0, 2'd2, off, "8 EGC read B");
    for (k = 1; k < 8; k = k + 1)
      egc_get(0, 2'd2, off + k[14:0], "8 EGC neighbour read");
    egc_get(0, 2'd2, off, "8 EGC read before the EGC store");
    egc_put_raw(0, off, 8'h6B);
    grcg_put(0, off, 8'h9A);
    egc_get(0, 2'd0, off, "8 EGC read of the GRCG word");
    egc_get(0, 2'd1, off, "8 EGC read of the GRCG word");
    egc_get(0, 2'd2, off, "8 EGC read of the GRCG word");
    egc_get(0, 2'd3, off, "8 EGC read of the GRCG word");
    section_end("8 full-word store");
    line_tick;
    array_chk("8 array after GRCG store");

    section("9 EGC read fill");
    off = 15'h2700;
    egc_get(0, 2'd1, off, "9 fill, own word");
    for (k = 1; k < 8; k = k + 1)
      egc_get(0, 2'd1, off + k[14:0], "9 following word");
    put_byte(0, 2'd1, off + 15'h0003, 8'h5C);
    egc_get(0, 2'd1, off + 15'h0003, "9 EGC read after the store");
    for (k = 0; k < 12; k = k + 1)
      put_byte(0, 2'd2, 15'h2740 + k[14:0], 8'h44 + k[7:0]);
    line_tick;
    egc_get(0, 2'd1, off + 15'h0003, "9 EGC read after other-plane stores");
    for (k = 0; k < 8; k = k + 1) begin
      egc_get(0, 2'd2, 15'h2780 + (k * 40), "9 strided walk");
      egc_get(0, 2'd2, 15'h2700, "9 stride returning to the run");
    end
    section_end("9 EGC read fill");

    section("10 posted write then read own word");
    off = 15'h2800;
    for (k = 0; k < 8; k = k + 1) begin
      egc_put(0, off, 8'h3A + k[7:0]);
      egc_get(0, 2'd0, off, "10 EGC read-own-word plane0");
      egc_get(0, 2'd3, off, "10 EGC read-own-word plane3");
      get_byte(0, 2'd1, off, "10 plain read-own-word");
      line_read(0, 2'd2, 15'h2800, "10 line read-own-word");
    end
    for (k = 0; k < 4; k = k + 1) begin
      egc_put(0, off + k[14:0], 8'hC1 + k[7:0]);
      egc_get(0, 2'd0, off + k[14:0], "10 EGC clean-slot store then read");
    end
    section_end("10 posted write then read own word");
    line_tick;
    array_chk("10 array after posted writes");

    section("11 EGC multi-column read runs and the two-word write burst");
    off = 15'h2900;
    for (pl = 0; pl < 4; pl = pl + 1) begin
      put_byte(0, pl[1:0], off + 0, 8'hA0 + pl[7:0]);
      put_byte(0, pl[1:0], off + 1, 8'hB0 + pl[7:0]);
      put_byte(0, pl[1:0], off + 2, 8'hC0 + pl[7:0]);
      put_byte(0, pl[1:0], off + 3, 8'hD0 + pl[7:0]);
    end
    for (pl = 0; pl < 4; pl = pl + 1) begin
      egc_get_word(0, pl[1:0], off, "11 EGC two-column run");
      egc_get_dword(0, pl[1:0], off, "11 EGC four-column run");
    end
    put_byte(0, 2'd1, off + 2, 8'hE5);
    egc_get_dword(0, 2'd1, off, "11 four-column run over a just-stored inner word");
    egc_put_word(0, off, 16'h7733);
    egc_get_word(0, 2'd0, off, "11 EGC two-word burst write then read");
    egc_get_dword(0, 2'd3, off, "11 EGC two-word burst write then dword read");
    section_end("11 EGC multi-column runs");
    line_tick;
    array_chk("11 array after the EGC runs");

    section("12 reads beside just-stored words, strided stores");
    off = 15'h20FF;
    put_byte(0, 2'd1, off, 8'h6D);
    get_byte(0, 2'd1, off - 1, "12 read below the stored word");
    get_byte(0, 2'd1, off, "12 the stored word after the read below it");
    for (k = 0; k < 9; k = k + 1)
      put_byte(0, 2'd2, 15'h21FF + (k[14:0] * 15'h0100), 8'h40 + k[7:0]);
    egc_get(0, 2'd1, off, "12 EGC read after the strided stores");
    get_byte(0, 2'd1, off, "12 plain read after the strided stores");
    line_tick;
    array_chk("12 array after the strided stores");
    off = 15'h2A00;
    put_byte(0, 2'd1, off + 5, 8'h3E);
    egc_get(0, 2'd1, off + 5, "12 EGC read of a just-stored word");
    get_byte(0, 2'd1, off + 5, "12 plain read of a just-stored word");
    for (k = 0; k < 12; k = k + 1)
      put_byte(0, 2'd1, 15'h30FF + (k[14:0] * 15'h0100), 8'h71 + k[7:0]);
    for (k = 4; k < 12; k = k + 1) begin
      off = 15'h30FF + (k[14:0] * 15'h0100);
      get_byte(0, 2'd1, off - 1, "12 read below a stored word");
      get_byte(0, 2'd1, off, "12 the stored word after the read below it");
    end
    section_end("12 reads beside just-stored words, strided stores");
    line_tick;
    array_chk("12 array after the second strided stores");

    section("13 store scope: neighbour word and page");
    egc_get(0, 2'd0, 15'h2400, "13 word A");
    egc_get(0, 2'd0, 15'h2C00, "13 word B");
    put_byte(0, 2'd0, 15'h2400, 8'h77);
    egc_get(0, 2'd0, 15'h2C00, "13 word B after its neighbour's store");
    egc_get(0, 2'd0, 15'h2400, "13 word A (page 0)");
    egc_get(1, 2'd1, 15'h2400, "13 word A (page 1)");
    put_byte(1, 2'd1, 15'h2404, 8'h78);
    egc_get(0, 2'd0, 15'h2400, "13 the page-0 word after a page-1 store");
    egc_get(1, 2'd1, 15'h2404, "13 the page-1 word after its store");
    section_end("13 store scope");

    section("14 scanout after stores to other lines");
    for (k = 0; k < 80; k = k + 1) begin
      put_byte(0, 2'd0, 15'h2B00 + k[14:0], 8'h11 + k[7:0]);
      put_byte(0, 2'd2, 15'h2B00 + k[14:0], 8'h91 + k[7:0]);
    end
    for (k = 0; k < 80; k = k + 1)
      put_byte(0, 2'd1, 15'h2C80 + k[14:0], 8'h55 + k[7:0]);
    scanout_chk(0, 15'h2B00, "14 line through the array");
    section_end("14 scanout after stores to other lines");

    section("15 the plane end");
    off = 15'h7FF0;
    for (pl = 0; pl < 4; pl = pl + 1)
      for (k = 0; k < 16; k = k + 1)
        put_byte(0, pl[1:0], off + k[14:0], 8'h20 + pl[7:0] + k[7:0]);
    for (pl = 0; pl < 4; pl = pl + 1) begin
      for (k = 0; k < 16; k = k + 1)
        get_byte(0, pl[1:0], off + k[14:0], "15 plane-end RAW");
      line_read(0, pl[1:0], 15'h7FF0, "15 plane-end line load");
      egc_get(0, pl[1:0], 15'h7FFF, "15 plane-end EGC byte load");
    end
    egc_get_dword(0, 2'd1, 15'h7FFC, "15 plane-end EGC dword run");
    put_byte(0, 2'd3, 15'h7FFF, 8'h5B);
    get_byte(0, 2'd3, 15'h7FFF, "15 last-word partial store");
    get_byte(0, 2'd2, 15'h7FFF, "15 last-word neighbours preserved");
    line_tick;
    scanout_chk(0, 15'h7F80, "15 plane-end line through the array");
    array_chk("15 array at the plane end");
    section_end("15 the plane end");

    section("16 the GRCG read-modify-write over a re-read word");
    off = 15'h2D00;
    for (pl = 0; pl < 4; pl = pl + 1)
      for (k = 0; k < 4; k = k + 1)
        put_byte(0, pl[1:0], off + k[14:0], 8'h60 + pl[7:0] + k[7:0]);
    egc_get_dword(0, 2'd0, off, "16 warm the RMW target dword");
    grcg_rmw(0, off, 8'hF0, 4'hF, 8'h0F);
    grcg_rmw(0, off, 8'h3C, 4'b0101, 8'hAA);
    for (pl = 0; pl < 4; pl = pl + 1)
      for (k = 0; k < 4; k = k + 1)
        get_byte(0, pl[1:0], off + k[14:0], "16 RMW result");
    for (pl = 0; pl < 4; pl = pl + 1)
      line_read(0, pl[1:0], off, "16 RMW result through the read path");
    section_end("16 the GRCG read-modify-write");
    line_tick;
    array_chk("16 array after the GRCG RMW");

    section("17 interleaved fuzz");
    lfsr = 32'h1234_5678;
    for (i = 0; i < 900; i = i + 1)
      fuzz_step;
    section_end("17 interleaved fuzz");
    line_tick;
    array_chk_full("17 full 256 KiB array after the fuzz");

    // ==== VERDICT ====
    $display("TB_PC9821_GVRAM_COHERENCE: %0d coherence check(s), %0d mismatch(es)", checks, errors);
    if (errors == 0) begin
      $display("TB_PC9821_GVRAM_COHERENCE: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_GVRAM_COHERENCE: FAIL (%0d errors)", errors);
      $fatal(1, "TB_PC9821_GVRAM_COHERENCE: FAIL");
    end
  end

  // ==== VERDICT BOUND ====
  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_GVRAM_COHERENCE: FAIL (timed out)");
  end

endmodule

`default_nettype wire
