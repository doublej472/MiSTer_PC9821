`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The text GDC's raster is the machine's 24 kHz mode, measured in dots off the module's own sync outputs: 848 dots per line of which 640 are active, 440 lines per frame of which 400 are active, which at the machine's 21.0526 MHz dot clock is a 24.83 kHz horizontal rate and a 56.42 Hz vertical rate, so a raster of the wrong size fails while a different but still correct blanking arrangement does not.
// Expected values: NP2kai's 24 kHz default sync, io/gdc.c:47 `defsyncm24[8] = {0x10,0x4e,0x07,0x25,0x07,0x07,0x90,0x65}`.

module tb_pc9821_gdc_raster;
  reg clk_vid = 0;
  always #10 clk_vid = ~clk_vid;

  reg rst_n = 0;

  wire [7:0]  io_dout;
  wire [7:0]  cg_win_dout;
  wire [18:0] font_req_addr; wire font_req;
  wire vsync_active, vsync_irq, disp_on, gfx_access_page, gfx_disp, gfx_egc_gate;
  wire [15:0] dbg_sad; wire [7:0] dbg_pitch; wire dbg_col40, dbg_disp;
  wire text_opaque, text_cell, pix_h_active, pix_v_active, gfx_mode16;
  wire [31:0] gfx_dig;
  wire        pal_wr_en;
  wire [3:0]  pal_wr_idx;
  wire [1:0]  pal_wr_chan;
  wire [3:0]  pal_wr_data;
  wire [15:0] gfx_line_addr;
  wire [7:0]  tram_cpu_dout;
  wire hs_out, vs_out, de_out;

  // ==== DUT ====
  pc9821_gdc_text_dut dut (
      .clk_sys(clk_vid), .rst_n_sys(rst_n),
      .boot_order_sel(3'd0),
      .pixel_ce(1'b1),
      .io_wr(1'b0), .io_rd(1'b0), .io_addr(8'h00), .io_din(8'h00), .io_dout(io_dout),
      .tram_cpu_addr(14'd0), .tram_cpu_din(8'h00), .tram_cpu_we(1'b0),
      .tram_cpu_dout(tram_cpu_dout),
      .font_ld_addr(11'd0), .font_ld_data(16'd0), .font_ld_we(1'b0),
      .cg_win_byte_sel(6'd0), .cg_win_rd(1'b0),
      .cg_win_dout(cg_win_dout), .cg_win_din(8'h00), .cg_win_we(1'b0),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(1'b0), .font_word_data(32'hFFFF_FFFF),
      .cg_record_restore(1'b0),
      .cfg_seed_reload(1'b0),
      .vsync_active(vsync_active), .vsync_irq_arm(1'b0),
      .vsync_irq(vsync_irq), .disp_on(disp_on), .gfx_access_page(gfx_access_page),
      .gfx_disp(gfx_disp), .gfx_line_addr(gfx_line_addr), .gfx_egc_gate(gfx_egc_gate),
      .dbg_sad(dbg_sad), .dbg_pitch(dbg_pitch), .dbg_col40(dbg_col40), .dbg_disp(dbg_disp),
      .text_opaque(text_opaque), .text_cell(text_cell),
      .pix_h_active(pix_h_active), .pix_v_active(pix_v_active), .gfx_mode16(gfx_mode16),
      .gfx_dig(gfx_dig),
      .pal_wr_en(pal_wr_en), .pal_wr_idx(pal_wr_idx),
      .pal_wr_chan(pal_wr_chan), .pal_wr_data(pal_wr_data),
      .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out)
  );

  // ==== CHECKS ====

  integer errors = 0;
  task automatic fail(input [8*112-1:0] message); begin
    $display("FAIL: %0s @ %0t", message, $time); errors = errors + 1;
  end endtask

  localparam integer H_ACTIVE_WANT  = 640;
  localparam integer V_ACTIVE_WANT  = 400;
  localparam integer LINE_WANT      = 848;
  localparam integer LINES_WANT     = 440;
  localparam real    DOT_HZ         = 21.0526e6;
  localparam real    H_WANT_HZ      = DOT_HZ / 848.0;
  localparam real    V_WANT_HZ      = H_WANT_HZ / 440.0;


  localparam integer WINDOW_CYCLES = 4 * 848 * 440;

  // Every period is measured on its own, between consecutive sync falls: the dots of each line, the
  // DE dots of each active line, the lines and active lines of each frame; min and max over the window.
  reg [31:0] cyc, last_hs_cyc, line_de, frame_lines, frame_alines;
  reg [31:0] dots_min, dots_max, de_min, de_max, flines_min, flines_max, falines_min, falines_max;
  reg [31:0] n_hsf, n_vsf, n_frames;
  reg        hs_q, vs_q, measuring, seen_hs, seen_vs;
  reg [31:0] fl_now, fal_now;
  always @(posedge clk_vid) begin
    if (measuring) begin
      cyc <= cyc + 1;
      fl_now  = frame_lines;
      fal_now = frame_alines;
      if (hs_q && !hs_out) begin
        n_hsf <= n_hsf + 1;
        if (seen_hs) begin
          if (cyc - last_hs_cyc < dots_min) dots_min <= cyc - last_hs_cyc;
          if (cyc - last_hs_cyc > dots_max) dots_max <= cyc - last_hs_cyc;
        end
        last_hs_cyc <= cyc;
        seen_hs <= 1'b1;
        if (line_de != 0) begin
          if (seen_hs && line_de < de_min) de_min <= line_de;
          if (seen_hs && line_de > de_max) de_max <= line_de;
          fal_now = fal_now + 1;
        end
        fl_now = fl_now + 1;
      end
      if (vs_q && !vs_out) begin
        n_vsf <= n_vsf + 1;
        if (seen_vs) begin
          n_frames <= n_frames + 1;
          if (fl_now < flines_min)   flines_min  <= fl_now;
          if (fl_now > flines_max)   flines_max  <= fl_now;
          if (fal_now < falines_min) falines_min <= fal_now;
          if (fal_now > falines_max) falines_max <= fal_now;
        end
        seen_vs <= 1'b1;
        fl_now = 0;
        fal_now = 0;
      end
      frame_lines  <= fl_now;
      frame_alines <= fal_now;
      if (hs_q && !hs_out) line_de <= de_out ? 32'd1 : 32'd0;
      else if (de_out)     line_de <= line_de + 1;
    end
    hs_q <= hs_out;
    vs_q <= vs_out;
  end

  initial begin
    measuring = 0;
    cyc = 0; last_hs_cyc = 0; line_de = 0; frame_lines = 0; frame_alines = 0;
    dots_min = 32'hFFFF_FFFF; dots_max = 0; de_min = 32'hFFFF_FFFF; de_max = 0;
    flines_min = 32'hFFFF_FFFF; flines_max = 0; falines_min = 32'hFFFF_FFFF; falines_max = 0;
    n_hsf = 0; n_vsf = 0; n_frames = 0; seen_hs = 1'b0; seen_vs = 1'b0;
    repeat (8) @(negedge clk_vid);
    rst_n = 1;
    repeat (4000) @(negedge clk_vid);
    measuring = 1;
    repeat (WINDOW_CYCLES) @(negedge clk_vid);
    measuring = 0;
    @(posedge clk_vid);

    $display("RASTER hsync=%0d vsync=%0d whole frames=%0d", n_hsf, n_vsf, n_frames);
    $display("RASTER line_dots=%0d..%0d active_line=%0d..%0d lines_per_frame=%0d..%0d active_lines=%0d..%0d",
             dots_min, dots_max, de_min, de_max, flines_min, flines_max, falines_min, falines_max);
    $display("RASTER hrate=%.0f Hz (want %.0f)  vrate=%.2f Hz (want %.2f)",
             DOT_HZ / dots_max, H_WANT_HZ, DOT_HZ / dots_max / flines_max, V_WANT_HZ);

    if (n_frames < 2) fail("fewer than two whole frames between vertical syncs in four frames' worth of dots");
    if (de_min !== H_ACTIVE_WANT || de_max !== H_ACTIVE_WANT)
      fail("an active line is not the machine's 640 dots");
    if (dots_min !== LINE_WANT || dots_max !== LINE_WANT)
      fail("a line is not the machine's 848 dots");
    if (flines_min !== LINES_WANT || flines_max !== LINES_WANT)
      fail("a frame is not the machine's 440 lines");
    if (falines_min !== V_ACTIVE_WANT || falines_max !== V_ACTIVE_WANT)
      fail("an active field is not the machine's 400 lines");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GDC_RASTER: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_GDC_RASTER: FAIL (%0d errors)", errors);
  end

  initial begin
    repeat (1_600_000) @(posedge clk_vid);
    $fatal(1, "TB_PC9821_GDC_RASTER: TIMEOUT (the raster produced no frame)");
  end
endmodule
