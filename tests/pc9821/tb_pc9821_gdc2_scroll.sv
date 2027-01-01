`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The GDC2 command path at 0xA2/0xA0 for SCROLL: TH01's and master.lib's eight-parameter transaction lands in the graphics GDC's two display partitions, the firmware's own four-parameter transaction (BANK6@0x788F-0x78C5) leaves partition 2 alone as the machine does, the resulting display start address is the games' own (line*40 words, with partition 2 wrapping the top line in at address 0), the firmware's own CSRFORM write (0xA2 <- 0x4B then one 0xA0 byte, BANK6@0x787e-0x788c) is captured and the address counter advances one 640-dot line per raster line when its line repeat is 1 (640x400) and holds each GDC line for two raster lines when it is 2 (640x200) - the step that fills a 400-line raster from a 200-GDC-line program, keyed on the slave CSRFORM and not on mode1[4] (port 0x68 bit 4), which master.lib's own 200-line routine clears after the mode set so the two registers disagree in both directions (Thexder and Touhou shapes benched) - with the armed VSYNC IRQ still firing once per frame in the 200-line mode and the address wrapping inside the 32 KiB plane, the 0xA4 display page is bit 15 of it, and the status protocol the games and the ITF wait on (bit 2 empty, bit 1 full) reads true before, during and after the transaction, with a status read in mid-stream disturbing nothing; and the partition ARITHMETIC: the partition lengths count RASTER lines with the repeat phase restarting per partition (NP2kai makegrph.c:143-167, MAME upd7220.cpp:1857-1903 - fail-first against the old GDC-line boundary at raster 2*lines1), a zero-length SECOND partition takes over at the boundary and runs to the screen end (MAME's len==0 -> 0x400, real-HW-verified), and the CSRFORM line repeat covers lr = 1..32 rather than just {1,2}; and the SCROLL length word's im bit - bit 14 of EACH partition's LENGTH word - selects that partition's address step (NP2kai vram/makegrph.c:146-148 reads it per partition from para[GDC_SCROLL + gpos + 2] and doubles the pitch at 0, MAME upd7220.cpp:611/624 takes BIT(m_ra[index * 4 + 3], 6) and pc9821.cpp:103-106 shifts by im ^ 1), which is 2 x PITCH in the machine's own im = 0 state and PITCH at the 5 MHz im = 1 a game builds from BIOS work-area 0000:054D bit 2 (rec98/th01/hardware/scrollup.cpp:22-27) - pinned in both directions, one partition's bit each way, so a hard-wired step or a swap of the two partitions' bits cannot pass. It does NOT cover the graphics scanout that consumes the address, the START/STOP/SYNC/CSRW/TEXTW/VECTW commands the firmware issues on 0xA2, or a real FIFO depth. Section 8 pins a same-cycle race (docs/dev/single-cycle-event-discipline.md R7): a configuration write whose strobe covers the frame_end snapshot edge is DEFERRED to the next frame end and never dropped, swept across the four clk around the snapshot edge with the bus idle in between. Section 13 pins the PACKED page flip: the SCROLL start word's bit 14 is the walk's bit 15 (gfx_walk_page - NP2kai's packed arm walks LOW16(vad << 1) over the full 512 KiB with the page in that bit, vram/makegrex.c:199; MAME's flashb note names the flip register - double buffering at SAD $38fc and $fffc - pc9821.cpp:108-113) and it takes effect at the frame boundary with the rest of the SCROLL block - the uPD7220 reads the SAD at the start of the display scanning process, the machine's full-frames swap - while the planar view ({display page, walk[14:0]}) stays bit-identical across the flip. FAIL-FIRST: the old LOW15 start decode dropped the bit, so two SADs differing only in it decoded to the same walk and gfx_walk_page never set. Sections F3/10b pin the four-partition planar walk (partitions 3 and 4 are the TEXTW parameter-RAM bytes 8..15, and planar mode walks 1-2-3-4-1 until the screen is full as NP2kai's default makegrph does, keeping 3-partition games such as Quarth working; FAIL-FIRST against the 2-partition Xe10 walk), and section 14 pins the slave SYNC's vertical graphics window (NP2kai vram/dispsync.c dispsync_renewalvertical: the walk starts at grph_vbp = slave VBP - master VBP and the graphics end at grphymax = AL + grph_vbp). Section 16 pins the PLANAR walk's step: it is the guest's slave PITCH command (0x47) byte, doubled when the partition's im bit is clear and masked to an even byte (NP2kai vram/makegrph.c:147-151) - PITCH 80 with im = 1, the 5 MHz state NP2kai's BIOS mode set writes (bios/bios18.c:483-487), steps 80 bytes, PITCH 80 with im = 0 steps 160, and PITCH 40 is the reset 40/80 again - FAIL-FIRST against the constant 40-word pitch, which stepped 40 bytes at im = 1 whatever PITCH said and showed each line's two halves side by side.

module tb_pc9821_gdc2_scroll;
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
      .mem_valid(gdc2_mem_valid), .mem_ready(1'b0),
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
    check_at_line(9'd0,   16'h0000, "no SCROLL yet: first line");
    check_at_line(9'd1,   16'h0050, "no SCROLL yet: second line");
    check_at_line(9'd398, 16'h7C60, "no SCROLL yet: line 398");
    check_at_line(9'd399, 16'h7CB0, "no SCROLL yet: last line");

    // ---- 2. the status protocol ------------------------------------------ TH01/master.lib wait
    // for 0xA0 bit 2 (FIFO empty) before issuing SCROLL (scrollup.cpp:31, graph_scrollup.asm:67-71),
    // and the ITF waits for the same bit at BANK4@0x27EF while BANK4@0x27E4 waits for bit 1 (FIFO
    // full) to be clear.
    read_io(8'hA0, value);
    if (!value[2]) fail("GDC2 status bit 2 (FIFO empty) clear before any command");
    if (value[1])  fail("GDC2 status bit 1 (FIFO full) set with nothing in flight");

    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h28);
    write_io(8'hA0, 8'h00);
    // NP2kai drains its FIFO on a status read, which is an emulator artefact rather than hardware,
    // and real code does poll here.
    read_io(8'hA0, value);
    if (!value[2]) fail("FIFO-empty bit cleared while parameters were arriving");
    write_io(8'hA0, 8'hF0);
    write_io(8'hA0, 8'h18);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h10);
    write_io(8'hA0, 8'h00);

    // And the FIFO is empty again the moment the last byte is in, so the next frame's pre-command
    // wait terminates (this is what the ITF's helper at BANK4@0x5746 waits on before every
    // subsequent write).
    read_io(8'hA0, value);
    if (!value[2]) fail("FIFO-empty bit clear after the transaction completed");

    next_frame();
    // 1*40 words is byte 0x50, and (400-1)<<4 is 399 lines (makegrph.c:145-148).
    check_at_line(9'd0,   16'h0050, "scrolled: line 0");
    check_at_line(9'd1,   16'h00A0, "scrolled: line 1");
    check_at_line(9'd398, 16'h7CB0, "scrolled: last line of partition 1");
    check_at_line(9'd399, 16'h0000, "scrolled: wrapped line at the bottom");

    // ---- 4. the firmware's own SCROLL: 0x70 then only FOUR bytes (BANK6@0x788F command, 0x7894-0x78A3 start pair,
    // 0x78A6/0x78B2 length pair, 0x78BB-0x78C5 im bit). Its other 0xA2 writes are no SCROLL: BANK4@0x5665/0x5693,
    // BANK4@0x5746, BANK6@0x631A/0x7912, BANK7@0x45DA TEXTW.
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h19);
    next_frame();
    check_at_line(9'd0,   16'h0000, "firmware SCROLL, 400 lines: first line");
    check_at_line(9'd399, 16'h7CB0, "firmware SCROLL, 400 lines: last line");

    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h40);
    write_io(8'hA0, 8'h1F);
    write_io(8'hA0, 8'h80);
    write_io(8'hA0, 8'h0C);
    next_frame();
    check_at_line(9'd0,   16'h3E80, "firmware SCROLL, 200 lines: first line");
    check_at_line(9'd199, 16'h7CB0, "firmware SCROLL, 200 lines: last of its lines");
    check_at_line(9'd200, 16'h0000, "firmware SCROLL, 200 lines: untouched partition 2 takes over at 0x0000");

    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'hFF);
    write_io(8'hA0, 8'h3F);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h19);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    next_frame();
    check_at_line(9'd0, 16'h7FFE, "plane wrap: first line");
    check_at_line(9'd1, 16'h004E, "plane wrap: the line after the top of the plane");
    check_at_line(9'd2, 16'h009E, "plane wrap: and the one after that");

    // ---- 6. the display page is bit 15 of the address --------------------- 0xA4 selects which 32
    // KiB page is scanned out (ReC98 page_show); the GDC's own counter still wraps inside that page.
    write_io(8'hA4, 8'h01);
    next_frame();
    check_at_line(9'd0, 16'hFFFE, "display page 1: first line");
    check_at_line(9'd1, 16'h804E, "display page 1: line after the plane wrap");
    write_io(8'hA4, 8'h00);
    next_frame();
    check_at_line(9'd0, 16'h7FFE, "display page 0 again: first line");

    // ---- 7. the firmware's own 0xA2 traffic must not disturb SCROLL ------- BANK7@0x45DA writes
    // TEXTW 0x78 to 0xA2. TEXTW's eight parameters are parameter-RAM bytes 8..15 (NP2kai gdc_cmd.h
    // GDC_TEXTW = GDC_SCROLL+8, gdc_cmd.tbl row 0x78), which are partitions 3 and 4 - so they must
    // land THERE and not in the first eight SCROLL bytes, and a command byte must discard an
    // unfulfilled parameter count (NP2kai gdc_work takes the command branch before the parameter
    // branch).
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h10); write_io(8'hA0, 8'h00); // part 1 start = 0x0020
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06); // part 1 len = 100
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h01); // part 2 start = 0x0200
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06); // part 2 len = 100
    write_io(8'hA2, 8'h78);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h02); // part 3 start = 0x0400
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06); // part 3 len = 100
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h03); // part 4 start = 0x0600
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06); // part 4 len = 100
    // Stray parameter bytes outside any command must not disturb the SCROLL block.
    write_io(8'hA0, 8'hFF);
    write_io(8'hA0, 8'hFF);
    next_frame();
    next_frame();
    check_at_line(9'd0,   16'h0020, "TEXTW/stray: partition 1 untouched");
    check_at_line(9'd100, 16'h0200, "TEXTW/stray: partition 2 untouched");
    check_at_line(9'd200, 16'h0400, "TEXTW: partition 3 landed at bytes 8..11");
    check_at_line(9'd300, 16'h0600, "TEXTW: partition 4 landed at bytes 12..15");

    // Partial SCROLL cut short by TEXTW: byte 0 lands in part 1, remaining count discarded.
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h20);
    write_io(8'hA2, 8'h78);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h04); // part 3 start = 0x0800
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h05); // part 4 start = 0x0A00
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06);
    next_frame();
    next_frame();
    check_at_line(9'd0,   16'h0040, "aborted SCROLL: accepted byte 0 landed in partition 1");
    check_at_line(9'd100, 16'h0200, "aborted SCROLL: partition 1 length & partition 2 undisturbed");
    check_at_line(9'd200, 16'h0800, "aborted SCROLL: following TEXTW landed in partition 3");
    check_at_line(9'd300, 16'h0A00, "aborted SCROLL: following TEXTW landed in partition 4");

    // CSRFORM is the ONE byte after 0xA2 <- 0x4B (the firmware's own transaction,
    // BANK6@0x787e-0x788c): NP2kai vram/makegrph.c:362 and QEMU pc98-vga.c:4474 read the step from
    // CSRFORM; the display latches the captured byte at the frame boundary, so a frame passes after
    // a change.

    write_io(8'h68, 8'h08);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h19);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);

    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h01);
    // Allow Frame N+1's w_start to latch CSRFORM=1.
    next_frame();
    next_frame();
    check_at_line(9'd0,   16'h0000, "CSRFORM=1: line 0 is GDC line 0");
    check_at_line(9'd1,   16'h0000, "CSRFORM=1: line 1 is GDC line 0, the line held twice");
    check_at_line(9'd2,   16'h0050, "CSRFORM=1: line 2 is GDC line 1");
    check_at_line(9'd399, 16'h3E30, "CSRFORM=1: the last raster line is GDC line 199");

    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h00);
    next_frame();
    check_at_line(9'd1, 16'h0050, "CSRFORM=0: line 1 is GDC line 1");
    check_at_line(9'd399, 16'h7CB0, "CSRFORM=0: line 399 is GDC line 399");

    write_io(8'h68, 8'h08);
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h01);
    next_frame();
    check_at_line(9'd2, 16'h0050, "Thexder shape (mode1[4]=0, CSRFORM=1): line 2 is GDC line 1");
    check_at_line(9'd399, 16'h3E30, "Thexder shape: the last raster line is GDC line 199");

    write_io(8'h68, 8'h09);
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h00);
    next_frame();
    check_at_line(9'd1, 16'h0050, "Touhou shape (mode1[4]=1, CSRFORM=0): line 1 is GDC line 1");
    check_at_line(9'd399, 16'h7CB0, "Touhou shape: line 399 is GDC line 399");

    // (5) the firmware's whole setter shape (BANK6@0x7847): the 0x68 mode write, CSRFORM = 1, then
    // the four-byte SCROLL {start 0, 400 lines}.
    write_io(8'h68, 8'h08);
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h01);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h19);
    next_frame();
    check_at_line(9'd0,   16'h0000, "setter shape: line 0 is start 0");
    check_at_line(9'd2,   16'h0050, "setter shape: line 2 is GDC line 1");
    check_at_line(9'd399, 16'h3E30, "setter shape: the last raster line is GDC line 199");

    vsync_seen = 0;
    write_io(8'h64, 8'h00);
    next_frame();
    if (!vsync_seen) fail("the armed VSYNC IRQ did not fire in the 200-line mode");

    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h00);
    next_frame();
    check_at_line(9'd1, 16'h0050, "back to CSRFORM=0: line 1 is GDC line 1 again");

    // NP2kai's grphput walk (makegrph.c:143-167) decrements the length per RASTER line and re-seeds
    // the lr phase at each partition, so: rasters 0..99 cover partition 1's 50 GDC lines doubled,
    // rasters 100..199 cover partition 2's 50 from ITS OWN phase start.
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h01);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h10);
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06);
    write_io(8'hA2, 8'h78);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h20);
    write_io(8'hA0, 8'h20); write_io(8'hA0, 8'h03);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h30);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    next_frame();
    check_at_line(9'd0,   16'h0000, "F3 raster 0: partition 1, GDC line 0");
    check_at_line(9'd1,   16'h0000, "F3 raster 1: partition 1, GDC line 0 held twice");
    check_at_line(9'd2,   16'h0050, "F3 raster 2: partition 1, GDC line 1");
    check_at_line(9'd98,  16'h0F50, "F3 raster 98: partition 1's GDC line 49");
    check_at_line(9'd99,  16'h0F50, "F3 raster 99: partition 1's last raster line");
    check_at_line(9'd100, 16'h2000, "F3 raster 100: partition 2 takes over AT the raster boundary");
    check_at_line(9'd101, 16'h2000, "F3 raster 101: partition 2's GDC line 0 held twice");
    check_at_line(9'd102, 16'h2050, "F3 raster 102: partition 2's phase restarts at its own start");
    check_at_line(9'd198, 16'h2F50, "F3 raster 198: partition 2's GDC line 49");
    check_at_line(9'd199, 16'h2F50, "F3 raster 199: partition 2's last raster line");
    check_at_line(9'd200, 16'h4000, "F3 raster 200: partition 3 takes over after partition 2's length");
    check_at_line(9'd201, 16'h4000, "F3 raster 201: partition 3's GDC line 0 held twice");
    check_at_line(9'd202, 16'h4050, "F3 raster 202: partition 3 advances from its own phase");
    check_at_line(9'd249, 16'h4780, "F3 raster 249: partition 3's last raster line");
    check_at_line(9'd250, 16'h6000, "F3 raster 250: partition 4 takes over");
    check_at_line(9'd252, 16'h6050, "F3 raster 252: partition 4 advances");
    check_at_line(9'd399, 16'h7720, "F3 raster 399: the never-expiring partition 4 runs to the screen end");
    // Past the two lengths planar mode walks partition 3 and then 4 (NP2kai makegrph.c:364-381 `while(1)`
    // over gpos 0/4/8/12) - programmed here through TEXTW 0x78, i.e. parameter-RAM bytes 8..15:
    // partition 3 = {start word 0x2000 (byte 0x4000), 50 lines}, partition 4 = {start word 0x3000 (byte
    // 0x6000), 0 = never expires}. See docs/dev/known-differences.md (Xe10 uPD72020 quirk; Quarth).

    // With {200 lines} + {0} the switch happens at raster 200 and the zero-length partition 2 runs
    // to the screen end with start2 (MAME upd7220.cpp:1866-1868 len==0 -> 0x400, "proven to be
    // correct via real HW verification" (madoum1); NP2kai's remain-- on 0 wraps and the partition
    // never expires).
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h00);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h80); write_io(8'hA0, 8'h0C);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h10);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    next_frame();
    check_at_line(9'd0,   16'h0000, "F4 raster 0: partition 1");
    check_at_line(9'd199, 16'h3E30, "F4 raster 199: partition 1's last line");
    check_at_line(9'd200, 16'h2000, "F4 raster 200: the zero-length partition 2 takes over");
    check_at_line(9'd201, 16'h2050, "F4 raster 201: partition 2 advances from its start");
    check_at_line(9'd399, 16'h5E30, "F4 raster 399: partition 2 runs to the screen end");

    // ---- 10b. four partitions that end before the screen does: the walk returns to 1 ---- NP2kai's
    // makegrph loops `while(1)` over partitions 1, 2, 3, 4 until the display is full, so four
    // 100/100/50/50-line partitions summing to 300 lines show partition 1 again from raster 300 (expected
    // values: NP2kai vram/makegrph.c, lr = 1; FAIL-FIRST against the 2-partition Xe10 walk that broke Quarth).
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h00);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h10);
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h20);
    write_io(8'hA0, 8'h20); write_io(8'hA0, 8'h03);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h30);
    write_io(8'hA0, 8'h20); write_io(8'hA0, 8'h03);
    next_frame();
    check_at_line(9'd99,  16'h1EF0, "wrap: partition 1's last line");
    check_at_line(9'd100, 16'h2000, "wrap: partition 2");
    check_at_line(9'd199, 16'h3EF0, "wrap: partition 2's last line");
    check_at_line(9'd200, 16'h4000, "wrap: partition 3");
    check_at_line(9'd250, 16'h6000, "wrap: partition 4");
    check_at_line(9'd299, 16'h6F50, "wrap: partition 4's last line");
    check_at_line(9'd300, 16'h0000, "wrap: partition 1 again after partition 4 (makegrph's while(1))");
    check_at_line(9'd301, 16'h0050, "wrap: partition 1 advances again");
    check_at_line(9'd399, 16'h1EF0, "wrap: partition 1's second pass at the screen end");
    write_io(8'hA2, 8'h78);
    for (i = 0; i < 8; i = i + 1) write_io(8'hA0, 8'h00);

    // F5: the CSRFORM line repeat covers lr = 1..32 (CSRFORM[4:0]+1) ---- NP2kai vram/makegrph.c:362
    // (mg.lr = (para & 0x1f) + 1, mul countdown) and MAME upd7220.cpp:1874 (y / m_lr): the GDC line
    // is floor(raster_within_ partition / lr).
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h02);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h19);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    next_frame();
    check_at_line(9'd0,   16'h0000, "F5 lr=3 raster 0: GDC line 0");
    check_at_line(9'd1,   16'h0000, "F5 lr=3 raster 1: GDC line 0");
    check_at_line(9'd2,   16'h0000, "F5 lr=3 raster 2: GDC line 0");
    check_at_line(9'd3,   16'h0050, "F5 lr=3 raster 3: GDC line 1");
    check_at_line(9'd5,   16'h0050, "F5 lr=3 raster 5: GDC line 1 held three times");
    check_at_line(9'd396, 16'h2940, "F5 lr=3 raster 396: GDC line 132");
    check_at_line(9'd399, 16'h2990, "F5 lr=3 raster 399: GDC line 133");
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h1F);
    next_frame();
    check_at_line(9'd0,   16'h0000, "F5 lr=32 raster 0: GDC line 0");
    check_at_line(9'd31,  16'h0000, "F5 lr=32 raster 31: GDC line 0 held 32 times");
    check_at_line(9'd32,  16'h0050, "F5 lr=32 raster 32: GDC line 1");
    check_at_line(9'd399, 16'h03C0, "F5 lr=32 raster 399: GDC line 12");
    // ---- 12. the SCROLL length word's im bit (bit 14) selects the address step ---- NP2kai
    // vram/makegrph.c:146-148 (`if (!(remain & (1 << 14))) pitch <<= 1;`) and MAME
    // pc9821.cpp:103-106 (`pitch << (im ^ 1)`, im = upd7220.cpp:611/624 BIT(m_ra[index * 4 + 3], 6))
    // both make bit 14 of EACH partition's LENGTH word the display-address increment select: im = 0
    // doubles the pitch, im = 1 leaves it.
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h00);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h80); write_io(8'hA0, 8'h4C);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h10);
    write_io(8'hA0, 8'h80); write_io(8'hA0, 8'h0C);
    next_frame();
    check_at_line(9'd0,   16'h0000, "im = 1: raster 0");
    check_at_line(9'd1,   16'h0028, "im = 1: one PITCH (40 bytes) per line, not 2 x PITCH");
    check_at_line(9'd199, 16'h1F18, "im = 1: partition 1's 199th line (199 x 40)");
    check_at_line(9'd200, 16'h2000, "im = 0 partition 2 takes over at its own start");
    check_at_line(9'd201, 16'h2050, "im = 0 partition 2 steps 2 x PITCH from its start");
    check_at_line(9'd399, 16'h5E30, "im = 0 partition 2 runs to the screen end at 2 x PITCH");

    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h80); write_io(8'hA0, 8'h0C);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h10);
    write_io(8'hA0, 8'h80); write_io(8'hA0, 8'h4C);
    next_frame();
    check_at_line(9'd1,   16'h0050, "im = 0 partition 1 still steps 2 x PITCH");
    check_at_line(9'd199, 16'h3E30, "im = 0 partition 1's 199th line (199 x 80)");
    check_at_line(9'd200, 16'h2000, "im = 1 partition 2 takes over at its own start");
    check_at_line(9'd201, 16'h2028, "im = 1 partition 2 steps one PITCH per line");
    check_at_line(9'd399, 16'h3F18, "im = 1 partition 2 runs to the screen end at one PITCH");

    begin : f1
      integer k;
      reg [7:0] v;
      for (k = -1; k <= 2; k = k + 1) begin
        v = 8'h2E + (k + 1) * 2;
        write_io(8'h62, 8'h47);
        write_param_aligned(k, v);
        next_frame();
        next_frame();
        @(negedge clk_sys);
        if (dbg_pitch !== v)
          fail($sformatf("F1 align %0d: v_pitch is %02h two frame ends later, want %02h - the snapshot dropped the write",
                         k, dbg_pitch, v));
      end
    end

    // MAME's flashb note names the register ("does double buffering at SAD $38fc and $fffc",
    // pc9821.cpp:108-113) and its walk keeps word bit 14 as the 512 KiB page bit (`((base_address <<
    // 1) ... & 0xffff) << 3`, pc9821.cpp:112); NP2kai's packed arm walks `LOW16(vad << 1)` over the
    // same 512 KiB (vram/makegrex.c:199).
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h00);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h28); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h19);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    next_frame();
    if (gfx_walk_page !== 1'b0) fail("walk page set with start word bit 14 clear");
    check_at_line(9'd0,   16'h0050, "walk page 0: line 0 (start word 0x0028 -> 0x0050)");
    check_at_line(9'd1,   16'h00A0, "walk page 0: line 1 (0x50 + 1 x 0x50)");
    check_at_line(9'd399, 16'h7D00, "walk page 0: line 399 (0x50 + 399 x 0x50)");
    wait (o_vline == 9'd200);
    @(negedge clk_sys);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h28); write_io(8'hA0, 8'h40);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h19);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    if (gfx_walk_page !== 1'b0) fail("walk page flipped at the write instead of the frame boundary");
    wait (o_vline == 9'd250);
    @(negedge clk_sys);
    if (gfx_walk_page !== 1'b0) fail("walk page moved mid-frame: the current frame must keep the old page");
    wait (o_vline == 9'd437);
    @(negedge clk_sys);
    if (gfx_walk_page !== 1'b0) fail("walk page moved before the frame boundary (decode line 439)");
    next_frame();
    if (gfx_walk_page !== 1'b1) fail("walk page did not reach the scanout at the frame boundary");
    check_at_line(9'd0,   16'h0050, "walk page 1: planar line 0 unchanged (walk_page=1)");
    check_at_line(9'd1,   16'h00A0, "walk page 1: the planar view is unchanged");
    check_at_line(9'd399, 16'h7D00, "walk page 1: and so at line 399");

    // ---- 14. the slave SYNC's vertical window (NP2kai dispsync_renewalvertical) ---- NP2kai places
    // the graphics walk at screen line grph_vbp = slave VBP - master VBP (0 if the master's is
    // larger) and ends it at grphymax = ((AL - 1) & 0x3ff) + 1 + grph_vbp, the lines outside black
    // (vram/dispsync.c; makegrph.c:363 `mg.liney = dsync.grph_vbp`, :169 `if (mg.liney >=
    // dsync.grphymax)`).
    if (o_vbp !== 6'd25) fail("window: the master's displayed VBP is not the power-on 25");
    write_io(8'hA2, 8'h4B); write_io(8'hA0, 8'h00);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h19);
    write_io(8'hA2, 8'h0F);
    write_io(8'hA0, 8'h06); write_io(8'hA0, 8'h26);
    write_io(8'hA0, 8'h03); write_io(8'hA0, 8'h11);
    write_io(8'hA0, 8'h83); write_io(8'hA0, 8'h07);
    write_io(8'hA0, 8'h18); write_io(8'hA0, 8'hE5);
    next_frame();
    next_frame();
    check_at_line(9'd32,  16'h0000, "window: the walk's line 0 at raster grph_vbp = 32");
    check_at_line(9'd33,  16'h0050, "window: line 1 at raster 33");
    check_at_line(9'd100, 16'h1540, "window: raster 100 is walk line 68");
    check_at_line(9'd311, 16'h5730, "window: the window's last line, walk line 279");
    begin : winchk
      integer rr;
      for (rr = 0; rr < 400; rr = rr + 1) begin
        wait (o_vline == rr[9:0]);
        @(negedge clk_sys);
        if (gfx_win_off !== ((rr < 32) || (rr >= 312)))
          fail($sformatf("window: raster %0d graphics %s, expected %s", rr,
                         gfx_win_off ? "off" : "on",
                         ((rr < 32) || (rr >= 312)) ? "off" : "on"));
      end
    end
    write_io(8'hA2, 8'h0F);
    write_io(8'hA0, 8'h06); write_io(8'hA0, 8'h26);
    write_io(8'hA0, 8'h03); write_io(8'hA0, 8'h11);
    write_io(8'hA0, 8'h83); write_io(8'hA0, 8'h07);
    write_io(8'hA0, 8'h90); write_io(8'hA0, 8'h65);
    next_frame();
    next_frame();
    check_at_line(9'd0, 16'h0000, "window restored: the walk's line 0 at raster 0");
    check_at_line(9'd1, 16'h0050, "window restored: line 1 at raster 1");
    begin : winchk2
      wait (o_vline == 10'd5); @(negedge clk_sys);
      if (gfx_win_off !== 1'b0) fail("window restored: raster 5 still off");
      wait (o_vline == 10'd399); @(negedge clk_sys);
      if (gfx_win_off !== 1'b0) fail("window restored: raster 399 still off");
    end

    write_io(8'h6A, 8'h07); write_io(8'h6A, 8'h21); write_io(8'h6A, 8'h06);
    write_io(8'hA2, 8'h4B); write_io(8'hA0, 8'h01);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h10);
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h30);
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h38);
    write_io(8'hA0, 8'h40); write_io(8'hA0, 8'h06);
    next_frame();
    next_frame();
    check_at_line(9'd0,   16'h0000, "packed: line 0 is partition 1's start");
    check_at_line(9'd1,   16'h0050, "packed: line 1 steps one pitch (no CSRFORM repeat)");
    check_at_line(9'd99,  16'h1EF0, "packed: line 99 is partition 1's last");
    check_at_line(9'd100, 16'h2000, "packed: line 100 is partition 2's start");
    check_at_line(9'd200, 16'h0000, "packed: line 200 returns to partition 1, not 3");
    check_at_line(9'd201, 16'h0050, "packed: line 201 is partition 1's second line");
    write_io(8'hA2, 8'h0F);
    write_io(8'hA0, 8'h06); write_io(8'hA0, 8'h26);
    write_io(8'hA0, 8'h03); write_io(8'hA0, 8'h11);
    write_io(8'hA0, 8'h83); write_io(8'hA0, 8'h07);
    write_io(8'hA0, 8'hC8); write_io(8'hA0, 8'h64);
    next_frame();
    next_frame();
    begin : pkwin
      wait (o_vline == 10'd10);  @(negedge clk_sys);
      if (gfx_grph_on !== 1'b1) fail("packed window: raster 10 graphics off");
      wait (o_vline == 10'd199); @(negedge clk_sys);
      if (gfx_grph_on !== 1'b1) fail("packed window: raster 199 graphics off");
      wait (o_vline == 10'd200); @(negedge clk_sys);
      if (gfx_grph_on !== 1'b0) fail("packed window: raster 200 shows graphics past grphymax");
      wait (o_vline == 10'd399); @(negedge clk_sys);
      if (gfx_grph_on !== 1'b0) fail("packed window: raster 399 shows graphics past grphymax");
    end
    write_io(8'hA2, 8'h0F);
    write_io(8'hA0, 8'h06); write_io(8'hA0, 8'h26);
    write_io(8'hA0, 8'h03); write_io(8'hA0, 8'h11);
    write_io(8'hA0, 8'h83); write_io(8'hA0, 8'h07);
    write_io(8'hA0, 8'h90); write_io(8'hA0, 8'h65);
    write_io(8'hA2, 8'h4B); write_io(8'hA0, 8'h00);
    write_io(8'h6A, 8'h07); write_io(8'h6A, 8'h20); write_io(8'h6A, 8'h06);

    // ---- 16. planar step = guest PITCH selected by im: NP2kai vram/makegrph.c:147-151; its BIOS 5 MHz mode set
    // writes PITCH 80 and the im bit (bios/bios18.c:483-487).
    write_io(8'hA2, 8'h47); write_io(8'hA0, 8'h50);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h80); write_io(8'hA0, 8'h4C);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h80); write_io(8'hA0, 8'h0C);
    next_frame();
    next_frame();
    check_at_line(9'd0,   16'h0000, "PITCH 80 im = 1: raster 0");
    check_at_line(9'd1,   16'h0050, "PITCH 80 im = 1: one PITCH (80 bytes) per line, not the reset 40");
    check_at_line(9'd199, 16'h3E30, "PITCH 80 im = 1: partition 1's 199th line (199 x 80)");
    check_at_line(9'd200, 16'h0000, "PITCH 80 im = 0: partition 2 at its start");
    check_at_line(9'd201, 16'h00A0, "PITCH 80 im = 0: 2 x PITCH (160 bytes) per line");
    check_at_line(9'd399, 16'h7C60, "PITCH 80 im = 0: partition 2's 199th line (199 x 160)");
    write_io(8'hA2, 8'h47); write_io(8'hA0, 8'h51);
    next_frame();
    next_frame();
    check_at_line(9'd1,   16'h0050, "PITCH 81 im = 1: masked to 80 bytes");
    check_at_line(9'd201, 16'h00A2, "PITCH 81 im = 0: 2 x 81 = 162 bytes");
    write_io(8'hA2, 8'h47); write_io(8'hA0, 8'h28);
    next_frame();
    next_frame();
    check_at_line(9'd1,   16'h0028, "PITCH 40 im = 1: 40 bytes again");
    check_at_line(9'd201, 16'h0050, "PITCH 40 im = 0: 80 bytes again");

    // ---- 17. V-RTL-17: late-vblank SCROLL/PITCH write between w_start (vtotal-2) and frame_end (vtotal-1) ----
    // Must NOT tear Frame N (lines 0-1 already walked at w_start with old geometry); must defer atomically
    // to Frame N+1's w_start.
    write_io(8'hA2, 8'h4B); write_io(8'hA0, 8'h00);
    write_io(8'hA2, 8'h47); write_io(8'hA0, 8'h28); // PITCH 40 -> 80 bytes/line at im=0
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h00); // part 1 start = 0x0000
    write_io(8'hA0, 8'h80); write_io(8'hA0, 8'h0C); // part 1 len = 200, im=0
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h10); // part 2 start = 0x2000
    write_io(8'hA0, 8'h80); write_io(8'hA0, 8'h0C); // part 2 len = 200, im=0
    next_frame();
    next_frame();
    // Wait until vline == 439 (vtotal - 1, AFTER w_start at 438, BEFORE frame_end at 439/847).
    wait (o_vline == 10'd439 && o_hdot == 10'd10);
    write_io(8'hA2, 8'h47); write_io(8'hA0, 8'h50); // NEW PITCH 80 -> 160 bytes/line at im=0
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h28); write_io(8'hA0, 8'h00); // NEW part 1 start = 0x0050
    write_io(8'hA0, 8'h80); write_io(8'hA0, 8'h0C); // part 1 len = 200, im=0
    write_io(8'hA0, 8'h00); write_io(8'hA0, 8'h20); // NEW part 2 start = 0x4000
    write_io(8'hA0, 8'h80); write_io(8'hA0, 8'h0C);
    // Frame N (starting right after this vline 439) must keep OLD PITCH=40 and OLD part 2=0x2000 all frame!
    wait (o_vline == 10'd0);
    check_at_line(9'd2,   16'h00A0, "late-vblank Frame N: line 2 keeps old PITCH 40 (0x00A0, not torn 0x00F0)");
    check_at_line(9'd10,  16'h0320, "late-vblank Frame N: line 10 keeps old PITCH 40");
    check_at_line(9'd200, 16'h2000, "late-vblank Frame N: part 2 keeps old start 0x2000 (not torn 0x4000)");
    check_at_line(9'd201, 16'h2050, "late-vblank Frame N: part 2 line 1 keeps old PITCH 40");
    // Frame N+1 must take NEW PITCH=80 and NEW SCROLL atomically from line 0!
    check_at_line(9'd0,   16'h0050, "late-vblank Frame N+1: line 0 has new start 0x0050");
    check_at_line(9'd1,   16'h00F0, "late-vblank Frame N+1: line 1 has new PITCH 80 (+0xA0)");
    check_at_line(9'd2,   16'h0190, "late-vblank Frame N+1: line 2 has new PITCH 80 (+0xA0)");
    check_at_line(9'd200, 16'h4000, "late-vblank Frame N+1: part 2 has new start 0x4000");
    check_at_line(9'd201, 16'h40A0, "late-vblank Frame N+1: part 2 line 1 has new PITCH 80");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GDC2_SCROLL: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_GDC2_SCROLL: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_GDC2_SCROLL: TIMEOUT");
  end

endmodule
