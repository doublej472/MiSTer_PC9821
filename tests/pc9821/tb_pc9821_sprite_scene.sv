`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SPRITE_SCENE: models a busy Touhou-frame graphics scene - many EGC 0x3100 sprite put units per frame plus the plain plane-window restores - against the REAL src/memory/sdram.v controller and the REAL pc9821_gvram, and profiles the write path end to end: the EGC units per clk_sys, the GVRAM plane-byte rate in MB/s, and the scanout line fetch's worst latency against the 2014 clk_sys raster budget while the scene saturates the client. It ASSERTS the scene's writes land by value (the EGC 0x3100 read-then-write copies the source plane bytes to the destination, a plain restore reads back), that the EGC put reads its source dword ONCE (no more than 320 GVRAM reads accepted from the EGC for 64 puts: four column reads each, where the old re-read doubled them), and that the scanout still meets its deadline under the load.
`default_nettype none

module tb_pc9821_sprite_scene;
  localparam integer FREQ     = 50_000_000;
  localparam integer CYCLE_NS = 20;
  localparam [31:0]  GVRAM_BASE = 32'h0300_0000;

  localparam integer LINE_BUDGET = 2014;
  localparam integer LINE_COLS   = 80;

  localparam integer FRAMES             = 64;
  localparam integer PUTS_PER_FRAME     = 16;
  localparam integer RESTORES_PER_FRAME = 64;
  localparam integer HEAVY_PUTS         = 128;
  localparam integer HEAVY_RESTORES     = 512;
  localparam integer PUT_SPAN           = FRAMES * PUTS_PER_FRAME;

  function automatic [7:0] src_byte(input integer plane, input [14:0] col);
    src_byte = 8'((col >> 2) * 8'h1D + plane * 8'h47 + (col & 1) * 8'h80);
  endfunction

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
  reg [15:0] egc_access = 16'hFFF0, egc_fgbg = 16'h00FF, egc_ope = 16'h3100,
             egc_fg = 16'h0000, egc_mask = 16'hFFFF, egc_bg = 16'h0000,
             egc_sft = 16'h0000, egc_leng = 16'h000F;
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

  // ==== THE PROFILE COUNTERS ====
  function automatic [3:0] popcount4(input [3:0] v);
    begin
      popcount4 = {3'd0, v[0]} + {3'd0, v[1]} + {3'd0, v[2]} + {3'd0, v[3]};
    end
  endfunction

  integer client_accesses = 0;
  integer plane_bytes     = 0;
  integer egc_read_units  = 0;
  integer egc_write_units = 0;
  integer egc_arb_reads   = 0;

  always @(posedge clk) begin
    if (dut.u_arb.cc_valid && dut.u_arb.cc_ready) client_accesses <= client_accesses + 1;
    if (dut.u_arb.cc_plain_ready && dut.u_arb.c_write_q) plane_bytes <= plane_bytes + popcount4(dut.u_arb.cc_lane_be);
    if (dut.u_arb.cc_egc_ready && dut.u_egc.cl_write)
      plane_bytes <= plane_bytes + (dut.u_egc.cl_burst ? 2 : 1) * popcount4(dut.u_egc.cl_wbe);
    if (dut.u_arb.cc_egc_ready && !dut.u_egc.cl_write) egc_arb_reads <= egc_arb_reads + 1;
    if (dut.u_egc.cpu_ready) begin
      if (dut.u_egc.unit_write) egc_write_units <= egc_write_units + 1;
      else                    egc_read_units  <= egc_read_units + 1;
    end
  end

  integer scan_t0 = 0, scan_beats = 0, scan_lines = 0, scan_misses = 0, scan_worst = 0;
  integer scan_pace = LINE_BUDGET;
  reg     scan_inflight = 0;
  integer flush_t0 = 0, flush_cycles = 0, flush_max = 0;
  integer scan_start_lat = 0, scan_start_worst = 0;
  reg     was_flushing = 0;

  always @(posedge clk) begin
    if (scan_enable) begin
      if (scan_pace == 0) begin
        scan_line_tick <= 1'b1;
        scan_pace      <= LINE_BUDGET;
      end else begin
        scan_line_tick <= 1'b0;
        scan_pace      <= scan_pace - 1;
      end
    end else begin
      scan_line_tick <= 1'b0;
      scan_pace      <= LINE_BUDGET;
    end
  end

  always @(posedge clk) begin
    if (scan_line_tick) begin
      scan_t0       <= cyc;
      scan_beats    <= 0;
      scan_inflight <= 1;
      scan_start_lat <= 0;
    end else if (scan_inflight && dut.u_scan.fetch_req_d) begin
      if (scan_start_lat == 0) scan_start_lat <= cyc - scan_t0;
      if (scan_beats + 1 >= LINE_COLS) begin
        if ((cyc - scan_t0) > scan_worst) scan_worst <= cyc - scan_t0;
        scan_lines    <= scan_lines + 1;
        scan_inflight <= 0;
        if (scan_start_lat > scan_start_worst) scan_start_worst <= scan_start_lat;
      end
      scan_beats <= scan_beats + 1;
    end
    if (scan_inflight && ((cyc - scan_t0) > LINE_BUDGET)) begin
      scan_misses   <= scan_misses + 1;
      scan_inflight <= 0;
    end
    if (!was_flushing && 1'b0) begin
      flush_t0 <= cyc;
    end else if (was_flushing && !1'b0) begin
      if ((cyc - flush_t0) > flush_max) flush_max <= cyc - flush_t0;
      flush_cycles <= flush_cycles + (cyc - flush_t0);
    end
    was_flushing <= 1'b0;
  end

  // ==== STIMULUS ====
  integer errors = 0;
  task automatic fail(input [8*160-1:0] what);
    begin
      $display("FAIL %0s", what);
      errors = errors + 1;
    end
  endtask

  task automatic plain_store_pg(input pg, input [1:0] plane, input [14:0] off,
                                input [3:0] be, input [31:0] din);
    begin
      @(negedge clk);
      egc_gate    = 1'b0;
      access_page = pg;
      win_plane   = plane;
      win_offset  = off;
      cpu_be      = be;
      cpu_din     = din;
      cpu_write   = 1'b1;
      cpu_valid   = 1'b1;
      @(posedge clk); #1;
      while (!cpu_ready) begin @(posedge clk); #1; end
      @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'hF;
      while (dut.u_arb.cs != 3'd0) @(posedge clk);
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic plain_store(input [1:0] plane, input [14:0] off,
                             input [3:0] be, input [31:0] din);
    begin
      plain_store_pg(1'b0, plane, off, be, din);
    end
  endtask

  task automatic plain_load_pg(input pg, input [1:0] plane, input [14:0] off, output [31:0] d);
    begin
      @(negedge clk);
      egc_gate    = 1'b0;
      access_page = pg;
      win_plane   = plane;
      win_offset  = off;
      cpu_be      = 4'hF;
      cpu_write   = 1'b0;
      cpu_valid   = 1'b1;
      @(posedge clk); #1;
      while (!cpu_ready) begin @(posedge clk); #1; end
      while (!cpu_resp_valid) begin @(posedge clk); #1; end
      d = cpu_dout;
      @(negedge clk);
      cpu_valid = 1'b0;
      while (dut.u_arb.cs != 3'd0) @(posedge clk);
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic plain_load(input [1:0] plane, input [14:0] off, output [31:0] d);
    begin
      plain_load_pg(1'b0, plane, off, d);
    end
  endtask

  // PLOAD_R latches the selected PAT plane only (PC98_EGC_CONFORMANCE v1.3 README, RD02_PAT_S0..S3); NP2kai latches all four.
  task automatic egc_read_unit(input [14:0] off);
    begin
      for (integer k = 0; k < 4; k = k + 1) begin
        @(negedge clk);
        egc_gate    = 1'b1;
        access_page = 1'b1;
        win_plane   = 2'd0;
        win_offset  = off;
        egc_fgbg    = {6'h00, k[1:0], 6'h00, k[1:0]};
        cpu_be      = 4'hF;
        cpu_write   = 1'b0;
        cpu_valid   = 1'b1;
        @(posedge clk); #1;
        while (!cpu_ready) begin @(posedge clk); #1; end
        @(negedge clk);
        cpu_valid = 1'b0;
        while (dut.u_egc.state != 4'd0) @(posedge clk);
        repeat (2) @(posedge clk);
      end
      egc_fgbg = 16'h00FF;
    end
  endtask

  task automatic egc_write_unit(input [14:0] off);
    begin
      @(negedge clk);
      egc_gate    = 1'b1;
      access_page = 1'b0;
      win_plane   = 2'd0;
      win_offset  = off;
      cpu_be      = 4'hF;
      cpu_din     = 32'h0;
      cpu_write   = 1'b1;
      cpu_valid   = 1'b1;
      @(posedge clk); #1;
      while (!cpu_ready) begin @(posedge clk); #1; end
      @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0;
      while (dut.u_egc.state != 4'd0) @(posedge clk);
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic sprite_put(input [14:0] off);
    begin
      egc_read_unit(off);
      egc_write_unit(off);
    end
  endtask

  integer i, f, s, c0, c1, mism, vo;
  reg [31:0] rd, d0;
  reg [14:0] off;

  initial begin
    reset  = 1'b1;
    repeat (8) @(posedge clk);
    i = 0;
    repeat (20) @(posedge clk);
    reset = 1'b0;
    repeat (20) @(posedge clk);

    for (i = 0; i < PUT_SPAN; i = i + 1) begin
      off = 15'h1000 + i[14:0];
      for (s = 0; s < 4; s = s + 1) begin
        plain_store_pg(1'b0, s[1:0], off, 4'h1 << off[1:0], {4{~src_byte(s, off)}});
        plain_store_pg(1'b1, s[1:0], off, 4'h1 << off[1:0], {4{src_byte(s, off)}});
      end
    end

    begin : check_copy
      sprite_put(15'h1000);
      mism = 0;
      for (s = 0; s < 4; s = s + 1) begin
        plain_load_pg(1'b0, s[1:0], 15'h1000, d0);
        if (d0[7:0]   !== src_byte(s, 15'h1000)) mism = mism + 1;
        if (d0[15:8]  !== src_byte(s, 15'h1001)) mism = mism + 1;
        if (d0[23:16] !== src_byte(s, 15'h1002)) mism = mism + 1;
        if (d0[31:24] !== src_byte(s, 15'h1003)) mism = mism + 1;
      end
      if (mism != 0)
        fail("the EGC 0x3100 put did not put the source plane bytes at the destination");
      else
        $display("NOTE sprite_scene: EGC 0x3100 put copies the source dword to the destination (all four planes/columns)");
    end

    repeat (200) @(posedge clk);
    client_accesses = 0;
    plane_bytes = 0; egc_read_units = 0; egc_write_units = 0;
    egc_arb_reads = 0;
    c0 = cyc;
    for (i = 0; i < 64; i = i + 1) sprite_put(15'h1000 + i[14:0]);
    c1 = cyc;
    $display("NOTE sprite_scene: A EGC 0x3100 puts alone: %0d read units + %0d write units in %0d clk_sys",
             egc_read_units, egc_write_units, c1 - c0);
    $display("NOTE sprite_scene:   EGC GVRAM read requests accepted: %0d", egc_arb_reads);
    $display("NOTE sprite_scene:   EGC units/cycle = %0.4f (%0d units), plane bytes %0d, %0.1f MB/s",
             (egc_read_units + egc_write_units) * 1.0 / (c1 - c0),
             egc_read_units + egc_write_units, plane_bytes,
             plane_bytes * 1.0 * (FREQ/1_000_000.0) / (c1 - c0));
    $display("NOTE sprite_scene:   client accesses %0d", client_accesses);
    if (egc_arb_reads > 320)
      fail("the EGC put re-read its source dword (GVRAM reads from the EGC > 320 for 64 puts)");

    repeat (200) @(posedge clk);
    client_accesses = 0;
    plane_bytes = 0;
    c0 = cyc;
    for (i = 0; i < 256; i = i + 1) begin
      off = 15'h2000 + i[14:0];
      for (s = 0; s < 4; s = s + 1)
        plain_store(s[1:0], off, 4'b0011, {4{8'h5A}});
    end
    c1 = cyc;
    $display("NOTE sprite_scene: B plain 16-bit restores alone: %0d plane bytes in %0d clk_sys = %0.1f MB/s",
             plane_bytes, c1 - c0, plane_bytes * 1.0 * (FREQ/1_000_000.0) / (c1 - c0));
    $display("NOTE sprite_scene:   client accesses %0d", client_accesses);

    repeat (200) @(posedge clk);
    scan_enable    = 1'b1;
    scan_page      = 1'b0;
    scan_line_base = 15'h1000;
    client_accesses = 0;
    plane_bytes = 0; egc_read_units = 0; egc_write_units = 0;
    scan_lines = 0; scan_misses = 0; scan_worst = 0; scan_inflight = 0;
    c0 = cyc;
    for (f = 0; f < FRAMES; f = f + 1) begin
      for (s = 0; s < PUTS_PER_FRAME; s = s + 1) begin
        vo = f * PUTS_PER_FRAME + s;
        sprite_put(15'h1000 + vo[14:0]);
      end
      for (s = 0; s < RESTORES_PER_FRAME; s = s + 1) begin
        vo = f * RESTORES_PER_FRAME + s;
        plain_store(s[1:0], 15'h2000 + vo[14:0], 4'b0011, {4{8'hA5}});
      end
    end
    repeat (4000) @(posedge clk);
    c1 = cyc;
    scan_enable = 1'b0;
    $display("NOTE sprite_scene: C busy scene: %0d frames, %0d EGC units + %0d plane bytes in %0d clk_sys",
             FRAMES, egc_read_units + egc_write_units, plane_bytes, c1 - c0);
    $display("NOTE sprite_scene:   GVRAM plane-write rate = %0.1f MB/s, EGC units/cycle = %0.4f",
             plane_bytes * 1.0 * (FREQ/1_000_000.0) / (c1 - c0),
             (egc_read_units + egc_write_units) * 1.0 / (c1 - c0));
    $display("NOTE sprite_scene:   client accesses %0d", client_accesses);
    $display("NOTE sprite_scene:   scanout: %0d line(s) completed, worst %0d clk_sys of the %0d budget, %0d missed",
             scan_lines, scan_worst, LINE_BUDGET, scan_misses);
    $display("NOTE sprite_scene:   flush: max %0d clk_sys, total %0d clk_sys; scanout fetch-start worst %0d clk_sys",
             flush_max, flush_cycles, scan_start_worst);

    vo = FRAMES * RESTORES_PER_FRAME - 1;
    plain_load(2'd0, 15'h2000 + vo[14:0], rd);
    if ((rd & 32'h0000_00FF) !== 8'hA5)
      fail("a busy-scene plain restore did not read back the byte it stored");
    mism = 0;
    for (i = 0; i < PUT_SPAN; i = i + 4) begin
      off = 15'h1000 + i[14:0];
      for (s = 0; s < 4; s = s + 1) begin
        plain_load_pg(1'b0, s[1:0], off, d0);
        for (integer bk = 0; bk < 4; bk = bk + 1)
          if (d0[8*bk +: 8] !== src_byte(s, off + 15'(bk))) begin
            if (mism < 6)
              $display("FAIL sprite_scene: put destination plane %0d col %04x = %02x, want %02x",
                       s, off + 15'(bk), d0[8*bk +: 8], src_byte(s, off + 15'(bk)));
            mism = mism + 1;
          end
      end
    end
    if (mism != 0)
      fail("a busy-scene EGC put did not land its source bytes at the destination");
    else
      $display("NOTE sprite_scene: all %0d put destination columns x 4 planes carry the source", PUT_SPAN);

    repeat (200) @(posedge clk);
    scan_enable    = 1'b1;
    scan_page      = 1'b0;
    scan_line_base = 15'h1000;
    client_accesses = 0;
    plane_bytes = 0; egc_read_units = 0; egc_write_units = 0;
    scan_lines = 0; scan_misses = 0; scan_worst = 0; scan_inflight = 0;
    flush_t0 = 0; flush_cycles = 0; flush_max = 0; scan_start_lat = 0; scan_start_worst = 0;
    c0 = cyc;
    for (f = 0; f < FRAMES; f = f + 1) begin
      for (s = 0; s < HEAVY_PUTS; s = s + 1) begin
        vo = (f * HEAVY_PUTS + s) & 15'h7FFF;
        sprite_put(15'h1000 + vo[14:0]);
      end
      for (s = 0; s < HEAVY_RESTORES; s = s + 1) begin
        vo = (f * HEAVY_RESTORES + s) & 15'h7FFF;
        plain_store(s[1:0], 15'h2000 + vo[14:0], 4'b0011, {4{8'hA5}});
      end
    end
    repeat (4000) @(posedge clk);
    c1 = cyc;
    scan_enable = 1'b0;
    $display("NOTE sprite_scene: D HEAVY scene: %0d puts + %0d restores per frame, %0d frames, %0d plane bytes in %0d clk_sys",
             HEAVY_PUTS, HEAVY_RESTORES, FRAMES, plane_bytes, c1 - c0);
    $display("NOTE sprite_scene:   GVRAM plane-write rate = %0.1f MB/s, EGC units/cycle = %0.4f",
             plane_bytes * 1.0 * (FREQ/1_000_000.0) / (c1 - c0),
             (egc_read_units + egc_write_units) * 1.0 / (c1 - c0));
    $display("NOTE sprite_scene:   scanout: %0d line(s), worst %0d clk_sys of %0d, %0d missed; flush max %0d clk_sys; fetch-start worst %0d clk_sys",
             scan_lines, scan_worst, LINE_BUDGET, scan_misses, flush_max, scan_start_worst);

    // ==== CHECKS ====
    if ((egc_read_units == 0) || (egc_write_units == 0))
      fail("the busy scene completed no EGC unit: the EGC path is wedged");
    if (plane_bytes == 0)
      fail("the busy scene committed no plane byte");
    if (client_accesses == 0)
      fail("the busy scene accepted no client access");

    if (scan_lines == 0)
      fail("the scanout completed no line while the scene ran");
    if (scan_misses != 0)
      fail("a scanout line missed its deadline under the busy scene");

    $display("NOTE sprite_scene: scanout lines %0d, worst %0d, misses %0d",
             scan_lines, scan_worst, scan_misses);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SPRITE_SCENE: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_SPRITE_SCENE: FAIL (%0d errors)", errors);
      $fatal(1, "TB_PC9821_SPRITE_SCENE: FAIL");
    end
  end

  initial begin
    #60_000_000;
    $fatal(1, "TB_PC9821_SPRITE_SCENE: FAIL (timed out)");
  end

endmodule

`default_nettype wire
