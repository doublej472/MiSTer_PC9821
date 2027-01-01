`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The top-left text cell's first raster line shows the text RAM as it stands when the frame starts: a guest write to cell 0 (or its attribute) in vertical blank is drawn over the whole of that cell in the next frame, its first raster line included, as NP2kai renders every text row of a frame from the text RAM at that frame (vram/maketext.c). With cell 0 'A' (an all-set ANK glyph, attribute E1), writing a blank code into cell 0 at line 420 leaves the next frame's line 0 and line 1 dots 0-7 transparent, and writing 'A' back at line 420 makes both lines' dots 0-7 opaque in the frame after; a write landing during the last active line still reaches line 0 only as NP2kai would (not asserted). FAIL-FIRST: with cell 0 of line 0 fetched only during the last active line (about 40 lines before the frame ends), line 0 keeps the previous frame's cell for its first raster line while line 1 already shows the new one. Likewise a master SCROLL that reaches the CRTC after the row-0 snapshot (WK_SNAP) and before the frame end moves line 0's cell 0 with the rest of the frame, as NP2kai reads the start address once per frame it draws (vram/maketext.c:196): with start address 0 holding 'A' and 0x50 a blank cell, a SCROLL to 0x50 written at WK_SNAP+3 leaves the next frame's line 0 and line 1 dots 0-7 transparent and a SCROLL back to 0 makes both opaque (the case asserts the SCROLL lands in that window) - FAIL-FIRST: cell 0 was re-fetched from the previous start address, so line 0 showed the old cell while line 1 showed the new one.

module tb_pc9821_crtc_cell0_fetch;
  reg clk_sys = 0;
  always #5 clk_sys = ~clk_sys;
  wire clk_vid = clk_sys;
  reg pixel_ce = 1;
  reg rst_n_sys = 0, rst_n_vid = 0;
  reg io_wr = 0;
  reg io_rd = 0;
  reg [7:0] io_addr = 0, io_din = 0;
  wire [7:0] io_dout;
  wire gfx_access_page;
  wire [15:0] gfx_line_addr;
  wire gfx_walk_page;
  reg [13:0] tram_cpu_addr = 0;
  reg [7:0] tram_cpu_din = 0;
  reg tram_cpu_we = 0;
  wire [7:0] tram_cpu_dout;
  reg [17:0] font_ld_addr = 0;
  reg [15:0] font_ld_data = 0;
  reg font_ld_we = 0;
  wire vsync_active, disp_on;
  wire vsync_irq_arm = 1'b0, vsync_irq;
  wire vsync_edge;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire       cfg_seed_reload = 1'b0;
  wire        text_opaque, text_cell;
  wire [11:0] text_colour;
  wire [9:0]  pix_dot;
  wire        pix_h_active, pix_v_active;
  wire        gfx_mode16;
  wire [31:0] gfx_dig;
  wire        pal_wr_en;
  wire [3:0]  pal_wr_idx;
  wire [1:0]  pal_wr_chan;
  wire [3:0]  pal_wr_data;
  wire hs_out, vs_out, de_out;
  wire [9:0]  o_hdot, o_vline, o_htotal, o_vtotal;
  wire [5:0]  o_vbp;
  wire        o_frame_end, o_cfg_pending;
  wire [15:0] o_v_sad;
  wire        o_wk_go;
  wire [9:0]  o_wk_k;
  wire [1:0]  o_wk_bank, jc_rd_bank;
  wire [10:0] gdc_ff2_state;
  wire        gfx_pegc_256;
  reg cg_record_restore = 0;
  wire [15:0] dbg_sad;
  wire  [7:0] dbg_pitch;
  wire        dbg_col40, dbg_disp;
  wire [15:0] dbg_wk_skips;
  wire  [5:0]  cg_win_byte_sel = 6'd0;
  wire         cg_win_rd       = 1'b0;
  wire         cg_win_we       = 1'b0;
  wire  [7:0]  cg_win_din      = 8'h00;
  wire  [7:0]  cg_win_dout;
  wire  [18:0] font_req_addr;
  wire         font_req;
  wire         font_word_valid = 1'b0;
  wire  [31:0] font_word_data  = 32'h0;
  wire         gfx_egc_gate;
  wire         gfx_disp;
  wire cg_rd_hold, cg_win_byte_hold;
  wire gfx_odd_line;
  reg [2:0] boot_order_sel = 3'd0;

  // ==== DUT ====
  pc9821_gdc_text_dut dut (.*);

  integer errors = 0;
  integer i;

  // ==== STIMULUS ====
  task automatic fail(input string message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask
  task automatic write_io(input [7:0] portnum, input [7:0] data);
    begin
      @(negedge clk_sys);
      io_addr = portnum; io_din = data; io_wr = 1'b1;
      @(negedge clk_sys);
      io_wr = 1'b0;
    end
  endtask
  task automatic write_tram(input [13:0] addr, input [7:0] data);
    begin
      @(negedge clk_sys);
      tram_cpu_addr = addr; tram_cpu_din = data; tram_cpu_we = 1;
      @(negedge clk_sys);
      tram_cpu_we = 0;
    end
  endtask
  task automatic write_font(input [17:0] addr, input [15:0] data);
    begin
      @(negedge clk_sys);
      font_ld_addr = addr; font_ld_data = data; font_ld_we = 1;
      @(negedge clk_sys);
      font_ld_we = 0;
    end
  endtask
  task automatic next_frame();
    begin
      while (o_frame_end) @(negedge clk_sys);
      while (!o_frame_end) @(negedge clk_sys);
      wait (o_vline == 0);
    end
  endtask

  // Per frame: OR of text_opaque over dots 0-7 of the first and second displayed lines.
  reg        armed = 1'b0, act_d = 1'b0;
  integer    line_n = 0;
  reg        op0 = 1'b0, op1 = 1'b0;
  wire       act = pix_h_active && pix_v_active;
  always @(negedge clk_sys) begin
    if (o_frame_end) begin armed = 1'b1; line_n = -1; end
    if (armed && act && !act_d) begin
      line_n = line_n + 1;
      if (line_n == 0) begin op0 = 1'b0; op1 = 1'b0; end
      if (line_n == 2) armed = 1'b0;
    end
    if (armed && act && (pix_dot < 10'd8)) begin
      if (line_n == 0) op0 = op0 | text_opaque;
      if (line_n == 1) op1 = op1 | text_opaque;
    end
    act_d = act;
  end

  task automatic case_vblank(input [7:0] code, input exp, input string name);
    begin
      wait (o_vline == 10'd420);
      write_tram(14'h0000, code);
      next_frame();
      wait (o_vline == 10'd4);
      if (op1 !== exp) fail($sformatf("%0s: line 1 dots 0-7 opaque=%0d, want %0d", name, op1, exp));
      if (op0 !== exp) fail($sformatf("%0s: line 0 dots 0-7 opaque=%0d, want %0d (the first raster line shows the previous frame)", name, op0, exp));
    end
  endtask

  // A master SCROLL written after the frame's row-0 snapshot (WK_SNAP = vtotal - 9) and before its end.
  wire [9:0] wk_snap_line = o_vtotal - 10'd9;
  wire [9:0] vtot_m1_line = o_vtotal - 10'd1;
  integer snap_line = 0;
  task automatic case_scroll(input [7:0] sad_lo, input exp, input string name);
    begin
      wait (o_vline == wk_snap_line + 10'd3);
      write_io(8'h62, 8'h70);
      write_io(8'h60, sad_lo); write_io(8'h60, 8'h00);
      write_io(8'h60, 8'h00); write_io(8'h60, 8'h19);
      snap_line = -1;
      while (!o_frame_end) begin
        @(negedge clk_sys);
        if (snap_line < 0 && o_cfg_pending) snap_line = o_vline;
      end
      if (snap_line <= wk_snap_line || snap_line > vtot_m1_line)
        fail($sformatf("%0s: the SCROLL reached the CRTC at line %0d, not between the row-0 snapshot and the frame end (vacuous case)", name, snap_line));
      wait (o_vline == 10'd4);
      if (op1 !== exp) fail($sformatf("%0s: line 1 dots 0-7 opaque=%0d, want %0d", name, op1, exp));
      if (op0 !== exp) fail($sformatf("%0s: line 0 dots 0-7 opaque=%0d, want %0d (cell 0 drawn from the previous start address)", name, op0, exp));
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk_sys);
    @(negedge clk_sys);
    rst_n_sys = 1; rst_n_vid = 1;
    // ANK 'A' (0x41) all rows set; every other glyph left blank.
    for (i = 0; i < 8; i = i + 1) write_font(18'h208 + i[17:0], 16'hFFFF);
    write_tram(14'h0000, 8'h41);
    write_tram(14'h0001, 8'h00);
    write_tram(14'h2000, 8'hE1);
    write_io(8'h62, 8'h0D);
    next_frame(); next_frame();
    wait (o_vline == 10'd4);
    if (op0 !== 1'b1 || op1 !== 1'b1) fail("the 'A' in cell 0 is not drawn on lines 0 and 1 (vacuous case)");

    case_vblank(8'h20, 1'b0, "blank written in vblank");
    case_vblank(8'h41, 1'b1, "'A' written back in vblank");
    case_vblank(8'h20, 1'b0, "blank again");

    // Start address 0x50 holds a blank cell, 0 holds 'A': a late SCROLL moves line 0's cell 0 too.
    write_tram(14'h0000, 8'h41);
    write_tram(14'h00A0, 8'h20);
    write_tram(14'h00A1, 8'h00);
    write_tram(14'h2050, 8'hE1);
    next_frame(); next_frame();
    wait (o_vline == 10'd4);
    if (op0 !== 1'b1 || op1 !== 1'b1) fail("the 'A' at start address 0 is not drawn (vacuous case)");
    case_scroll(8'h50, 1'b0, "late SCROLL to the blank cell");
    case_scroll(8'h00, 1'b1, "late SCROLL back to 'A'");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CRTC_CELL0_FETCH: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_CRTC_CELL0_FETCH: FAIL (%0d errors)", errors);
  end

  initial begin
    repeat (20_000_000) @(posedge clk_sys);
    $fatal(1, "TB_PC9821_CRTC_CELL0_FETCH: TIMEOUT");
  end

endmodule
