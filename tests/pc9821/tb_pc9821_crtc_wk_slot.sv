`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The row-0 kanji-cache re-walk the CRTC issues in vertical blank after the text start address changes finishes before the next frame's first row prefetch, in the BIOS 31 kHz 640x400 timing (master SYNC 10 4E 47 0C 07 0D 90 89, NP2kai bios/bios18.c, 449 lines a frame, VTOTAL-1 = 0x1C0 on the 16-line grid) as in the 24 kHz 440-line default: every displayed text row is drawn from the text RAM as it stands in that frame (NP2kai vram/maketext.c walks every row every frame), so no row's prefetch walk may be dropped. Over five frames whose master SCROLL start alternates between 0 and 80 words, written in vertical blank at line 420, the re-walk is issued every frame (asserted, so the case is not vacuous), the walker is idle at hdot 0 of every frame's line 0 and the walker's dropped-go counter stays 0; the same holds at 24 kHz. FAIL-FIRST: with the re-walk slot at (VTOTAL-1) rounded down to the 16-line grid, the 449-line frame starts the re-walk on its last line, the walk (16 dots or more a cell, 80 cells) is still running at line 0 and the row-1 prefetch is dropped every frame.

module tb_pc9821_crtc_wk_slot;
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
  reg [10:0] font_ld_addr = 0;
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
  integer k, f, rewalks;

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
  task automatic next_frame();
    begin
      while (o_frame_end) @(negedge clk_sys);
      while (!o_frame_end) @(negedge clk_sys);
      wait (o_vline == 0);
    end
  endtask

  always @(posedge clk_sys)
    if (rst_n_sys && o_wk_go && !pix_v_active && (o_wk_k == 10'd0) && (o_hdot == 10'd0))
      rewalks = rewalks + 1;

  task automatic run_frames(input string name);
    reg [15:0] skips0;
    begin
      skips0 = dbg_wk_skips;
      rewalks = 0;
      for (f = 0; f < 5; f = f + 1) begin
        wait (o_vline == 10'd420);
        write_io(8'h62, 8'h70);
        write_io(8'h60, f[0] ? 8'h50 : 8'h00); write_io(8'h60, 8'h00);
        write_io(8'h60, 8'h00); write_io(8'h60, 8'h19);
        next_frame();
        repeat (2) @(negedge clk_sys);
        if (dbg_wk_skips !== skips0)
          fail($sformatf("%0s frame %0d: the walker was still busy at line 0 (skips=%0d)", name, f, dbg_wk_skips - skips0));
      end
      repeat (2000) @(negedge clk_sys);
      if (rewalks < 4) fail($sformatf("%0s: only %0d row-0 re-walks issued (vacuous case)", name, rewalks));
      if (dbg_wk_skips !== skips0)
        fail($sformatf("%0s: %0d prefetch walks dropped", name, dbg_wk_skips - skips0));
    end
  endtask

  // ==== CHECKS ====
  initial begin
    rewalks = 0;
    repeat (4) @(posedge clk_sys);
    @(negedge clk_sys);
    rst_n_sys = 1; rst_n_vid = 1;
    write_io(8'h68, 8'h08);
    write_io(8'h62, 8'h0D);
    next_frame(); next_frame();
    run_frames("24 kHz 440-line");

    write_io(8'h62, 8'h0F);
    write_io(8'h60, 8'h10); write_io(8'h60, 8'h4E); write_io(8'h60, 8'h47); write_io(8'h60, 8'h0C);
    write_io(8'h60, 8'h07); write_io(8'h60, 8'h0D); write_io(8'h60, 8'h90); write_io(8'h60, 8'h89);
    write_io(8'h62, 8'h0D);
    next_frame(); next_frame(); next_frame();
    if (o_vtotal !== 10'd449) fail($sformatf("the 31 kHz block gives %0d lines, want 449", o_vtotal));
    run_frames("449-line");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CRTC_WK_SLOT: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_CRTC_WK_SLOT: FAIL (%0d errors)", errors);
  end

  initial begin
    repeat (60_000_000) @(posedge clk_sys);
    $fatal(1, "TB_PC9821_CRTC_WK_SLOT: TIMEOUT");
  end

endmodule
