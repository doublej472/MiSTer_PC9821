`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// A slave-GDC SCROLL that waits in the command FIFO behind a running draw reaches the display once the draw ends and the FIFO runs it, even when a frame-end configuration snapshot fell between the guest's port writes and that deferred parse: the uPD7220 executes FIFO entries in order after the drawing command (NP2kai gdc_work runs each command to completion, io/gdc.c:347-349) and the display is rendered from the parameter RAM as it stands at each frame (NP2kai makegrph reads para[GDC_SCROLL] per frame, vram/makegrph.c:143-148). A 64-unit WRITE is held mid-draw while TH01's eight-byte SCROLL (start 0x28 words, 399 lines) is queued behind it, two frame ends pass (the CRTC's configuration-dirty flag is acked and clear, and the block is still unparsed - asserted, so the case is not vacuous), then the draw completes with no further port write: within two frames partition 1's snapshot start is 0x0050 and decode line 0 reads address 0x0050, line 1 0x00A0. FAIL-FIRST: with the partition snapshot gated by the CRTC's dirty flag alone (set only by a bus write), the deferred SCROLL is never snapshotted and line 0 keeps address 0x0000.

module tb_pc9821_gdc2_scroll_fifo;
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
  reg [12:0] cg_win_store_addr = 0;
  reg [7:0] cg_win_store_din = 0;
  reg cg_win_store_we = 0;
  reg cg_win_store_en = 0;
  wire [7:0] cg_win_store_dout;
  reg [10:0] font_ld_addr = 0;
  reg [15:0] font_ld_data = 0;
  reg font_ld_we = 0;
  wire vsync_active, disp_on;
  wire vsync_irq_arm, vsync_irq;
  wire        vsync_edge;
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
  reg cg_record_restore = 0;

  assign vsync_irq_arm = io_wr && (io_addr == 8'h64);
  reg vsync_seen = 0;
  always @(posedge clk_sys) if (vsync_irq) vsync_seen <= 1;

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

  // ==== DUT ====
  wire [9:0]  o_hdot, o_vline, o_htotal, o_vtotal;
  wire [5:0]  o_vbp;
  wire        o_frame_end, o_cfg_pending;
  wire [10:0] gdc_ff2_state;
  wire        gfx_pegc_256;
  wire        crtc_o_display_page, crtc_o_stat_blank, crtc_o_stat_vsync;
  wire        gfx_win_off, gfx_grph_on;
  wire [7:0]  crtc_io_dout, gdc2_io_dout;
  reg         gdc2_mem_ack_en = 1'b0;
  wire        gdc2_mem_valid;

  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_crtc u_crtc (
      .crt31k(1'b0), .gfx_win_on(gfx_grph_on), .boot_order_sel(3'd0),
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .rst_n_vid(rst_n_vid), .pixel_ce(pixel_ce),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din), .io_dout(crtc_io_dout),
      .tram_cpu_addr(tram_cpu_addr), .tram_cpu_din(tram_cpu_din),
      .tram_cpu_we(tram_cpu_we), .tram_cpu_dout(tram_cpu_dout),
      .wk_tr_read(1'b0), .wk_tr_addr(14'd0), .o_tram_vid_q(),
      .ank_rd_addr(), .ank_word(16'd0),
      .jc_rd_bank(), .jc_rd_cell(), .jc_rd_word(), .jc_rd_q(32'd0),
      .cg_ram_vid_addr(), .cg_ram_vid_q(8'd0),
      .o_v_pitch(), .o_v_col40(), .o_v_font8(), .o_font8(),
      .o_v_sad(), .o_v_row0_stale(), .o_wk_go(), .o_wk_k(), .o_wk_bank(),
      .o_vline(o_vline), .o_hdot(o_hdot), .o_htotal(o_htotal), .o_htot_m1(),
      .o_vtotal(o_vtotal), .o_vbp(o_vbp),
      .o_frame_end(o_frame_end), .o_cfg_snap(), .o_cfg_pending(o_cfg_pending),
      .o_display_page(crtc_o_display_page), .o_stat_blank(crtc_o_stat_blank),
      .o_stat_vsync(crtc_o_stat_vsync),
      .vsync_active(vsync_active), .vsync_edge(vsync_edge),
      .vsync_irq_arm(vsync_irq_arm), .vsync_irq(vsync_irq),
      .disp_on(disp_on), .gfx_access_page(gfx_access_page),
      .gfx_egc_gate(gfx_egc_gate), .gfx_egc_gate_nx(),
      .dbg_sad(dbg_sad), .dbg_pitch(dbg_pitch), .dbg_col40(dbg_col40), .dbg_disp(dbg_disp),
      .text_opaque(text_opaque), .text_cell(text_cell), .text_colour(text_colour),
      .pix_dot(pix_dot), .pix_h_active(pix_h_active), .pix_v_active(pix_v_active),
      .gfx_odd_line(), .gfx_200(),
      .gfx_mode16(gfx_mode16), .gfx_dig(gfx_dig),
      .pal_wr_en(pal_wr_en), .pal_wr_idx(pal_wr_idx),
      .pal_wr_chan(pal_wr_chan), .pal_wr_data(pal_wr_data),
      .pal256_wr_en(), .pal256_wr_idx(), .pal256_wr_chan(), .pal256_wr_data(),
      .pal256_rd_q(24'd0),
      .gfx_pegc_256(gfx_pegc_256), .gfx_pegc_256e(), .gdc_ff2_state(gdc_ff2_state),
      .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out)
  );

  pc9821_gdc2 #(.SYS_CLOCK_HZ(100_000_000)) u_gdc2 (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(pixel_ce),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din), .io_dout(gdc2_io_dout),
      .vline(o_vline), .vtotal(o_vtotal), .m_vbp(o_vbp),
      .display_page(crtc_o_display_page), .pegc_256(gfx_pegc_256),
      .gdc_5m(gdc_ff2_state[7] && gdc_ff2_state[8]),
      .stat_blank(crtc_o_stat_blank), .stat_vsync(crtc_o_stat_vsync),
      .gfx_line_addr(gfx_line_addr), .gfx_walk_page(gfx_walk_page),
      .gfx_disp(gfx_disp), .gfx_win_off(gfx_win_off), .gfx_grph_on(gfx_grph_on),
      .egc_mem_gate(1'b0), .grcg_cg_gate(1'b0), .access_page(1'b0),
      .mem_valid(gdc2_mem_valid), .mem_ready(gdc2_mem_valid && gdc2_mem_ack_en),
      .mem_write(), .mem_route_egc(), .mem_route_grcg(),
      .mem_page(), .mem_plane(), .mem_offset(), .mem_din(), .mem_be(),
      .mem_resp(1'b0), .mem_rdata(32'd0)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  assign io_dout = ((io_addr == 8'hA0) || (io_addr == 8'hA2)) ? gdc2_io_dout : crtc_io_dout;

  integer i, errors = 0;
  reg [7:0] value;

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
      io_addr = portnum;
      io_din = data;
      io_wr = 1;
      @(negedge clk_sys);
      io_wr = 0;
    end
  endtask

  task automatic read_io(input [7:0] portnum, output [7:0] data);
    begin
      @(negedge clk_sys);
      io_addr = portnum;
      #1 data = io_dout;
      @(negedge clk_sys);
    end
  endtask

  task automatic write_param_aligned(input integer offs, input [7:0] data);
    begin
      @(posedge clk_sys);
      case (offs)
        -1:      wait (o_vline == 9'd439 && o_hdot == 10'd846);
        0:       wait (o_vline == 9'd439 && o_hdot == 10'd847);
        1:       wait (o_vline == 9'd0   && o_hdot == 10'd0);
        default: wait (o_vline == 9'd0   && o_hdot == 10'd1);
      endcase
      @(negedge clk_sys);
      io_addr = 8'h60; io_din = data; io_wr = 1'b1;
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

  task automatic check_at_line(input [8:0] ln, input [15:0] exp,
                               input [8*100-1:0] what);
    reg [9:0] r;
    begin
      r = (ln >= 9'd2) ? ({1'b0, ln} - 10'd2) : ({1'b0, ln} + 10'd438);
      wait (o_vline == r[8:0]);
      @(negedge clk_sys);
      if (gfx_line_addr !== exp) begin
        $display("FAIL: %0s: decode line %0d address %04x, expected %04x",
                 what, ln, gfx_line_addr, exp);
        errors = errors + 1;
      end
    end
  endtask

  task automatic wait_parsed();
    integer n;
    reg [7:0] st;
    begin
      n = 0;
      read_io(8'hA0, st);
      while (((st[3] !== 1'b0) || (st[2] !== 1'b1)) && (n < 100000)) begin
        read_io(8'hA0, st);
        n = n + 1;
      end
      if (n >= 100000) fail("the held draw and its queued SCROLL never drained");
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk_sys);
    @(negedge clk_sys);
    rst_n_sys = 1;
    rst_n_vid = 1;

    // The BIOS writes the same byte on INT 18h AH=42h CH=0xC0 (NP2kai bios/bios18.c:627-638).
    write_io(8'h62, 8'h0D);
    write_io(8'h6A, 8'h01);
    write_io(8'h68, 8'h08);

    next_frame();
    check_at_line(9'd0, 16'h0000, "no SCROLL yet: first line");

    // A 64-unit WRITE (CSRW 0, MASK FFFF, VECTW dir 2 DC 63, REPLACE) whose visits are held.
    write_io(8'hA2, 8'h49); write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA2, 8'h4A); write_io(8'hA0, 8'hFF); write_io(8'hA0, 8'hFF);
    write_io(8'hA2, 8'h4C); write_io(8'hA0, 8'h02); write_io(8'hA0, 8'd63); write_io(8'hA0, 8'h00);
    for (i = 0; i < 8; i = i + 1) write_io(8'hA0, 8'h00);
    write_io(8'hA2, 8'h20); write_io(8'hA0, 8'hFF); write_io(8'hA0, 8'hFF);
    // TH01's transaction (rec98 scrollup.cpp:14-47), queued behind the draw.
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h28); write_io(8'hA0, 8'h00); write_io(8'hA0, 8'hF0); write_io(8'hA0, 8'h18);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h10); write_io(8'hA0, 8'h00);
    read_io(8'hA0, value);
    if (!gdc2_mem_valid || !value[3] || value[2])
      fail("the SCROLL block is not queued behind the held draw");

    next_frame();
    next_frame();
    if (o_cfg_pending !== 1'b0) fail("the CRTC's configuration-dirty flag was not acked (vacuous case)");
    read_io(8'hA0, value);
    if (!value[3] || value[2]) fail("the draw/FIFO drained before ack was enabled (vacuous case)");
    check_at_line(9'd0, 16'h0000, "before draw ends: SCROLL must not have taken effect (vacuous case)");

    gdc2_mem_ack_en = 1'b1;
    wait_parsed();

    next_frame();
    next_frame();
    // 1*40 words is byte 0x50, and (400-1)<<4 is 399 lines (makegrph.c:145-148).
    check_at_line(9'd0,   16'h0050, "deferred SCROLL: line 0");
    check_at_line(9'd1,   16'h00A0, "deferred SCROLL: line 1");
    check_at_line(9'd398, 16'h7CB0, "deferred SCROLL: last line of 399-line partition 1");
    check_at_line(9'd399, 16'h0000, "deferred SCROLL: partition 2 wraps at line 399");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GDC2_SCROLL_FIFO: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_GDC2_SCROLL_FIFO: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_GDC2_SCROLL_FIFO: TIMEOUT");
  end

endmodule
