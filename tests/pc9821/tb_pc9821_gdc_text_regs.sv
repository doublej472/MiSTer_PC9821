`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// Drives the text GDC's I/O registers (0x60/0x62/0x68/0x6A plus the CSRW/CSRFORM/PITCH/SCROLL commands) and reads the SCANOUT's tile, attribute and cursor state back at the dot level, checking each case against NP2kai's io/gdc.c and vram/maketext.c. It is FAIL-FIRST: the register-semantics deviations recorded against NP2kai - the missing 0x68 high-nibble write gate, the PITCH bit-0 mask, the solid-block cursor instead of NP2kai's inverse-video cursor, the cursor not spanning a double-width cell, the cursor's unmasked 16-bit CSRW compare, the ignored attribute bit 4 vertical line, and the underline gated on the visible bit - each make it fail, one named MISMATCH line per case. Further cases pin three more, each of which the earlier cases could NOT see because a single sample is blind to them: the cursor's non-blink bit is cs[1]&0x20 SET (the cursor is sampled at BOTH blink phases, so the inverted polarity shows), the vertical line sits at the references' pattern bit 3 / pixel 4 (the mask, not just lit/not, so dot 7 fails), and the character blink duty is the references' 3:1 (the blink phase is forced, so 1:1 fails). The 255-cursor-fix additions pin the PARAMETER MODEL itself: the authentic BIOS sends only TWO CSRW bytes and ONE CSRFORM byte (BANK6@0x49cf, BANK7@0x6a45) and both references apply each parameter byte as it arrives, so an apply-at-completion model never latches the cursor address or enable and the text cursor never appears. The 303-cursor-blink additions pin the cursor's blink RATE in FRAMES at the dot level: the machine's boot CSRFORM (cs[1] = 0x00, cs[2] = 0x7B) makes the five-bit field {cs[2][2:0], cs[1][7:6]} 12 and so NP2kai's 24-frame toggle, a 48-frame 1.175 Hz blink at the 56.42 Hz raster; a cs[1] = 0x40 / cs[2] = 0x79 split makes it 5, i.e. 10 frames toggle and 20 frames cycle, so the field's high bits cannot be dropped and its two halves cannot be swapped; and a field of zero is NP2kai's 64-frame toggle (measured, not read off the divider's input), not the fastest rate. Case 19 pins the 0x7C read as the machine's OPEN BUS 0xFF (probe2 /RDBACK wrote 0x5A and read FF anyway, docs/probes/RDBACK.TXT:152) - NP2kai's crtc_i7c returns the live grcg.modereg and is the weaker source, and the input is now driven only to prove the read is NOT the register - and the six CRTC render registers store FIVE bits (NP2kai crtc_o70 dat &= 0x1f) so 0xFF written reads back 0x1F (FAIL-FIRST on both: the old row asserted the register). Its wait for the scanout's configuration snapshot is on FRAME_END, not on a frame_cnt change: frame_cnt is now the character blink's COUNT, advanced once per CSRFORM `timing` frames exactly as the cursor's phase is (both consumers share NP2kai's one `tramflag.count`, pccore.c:1498-1507), and the blink's rate in FRAMES is tb_pc9821_gdc_blink's, which waits the real rate out rather than forcing the phase. The 0x68 read is the machine's, not NP2kai's: bits 6:0 read back the flip-flops (a legal set of flip-flop 0 reads 0x19 and its clear 0x18 again, NP2kai gdc_o68) and bit 7 (DISP) reads 0 while it is set (the Xe10's 0x18 at the DOS prompt and 18/58/18 around an FF6 write, docs/probes/XE10CFG-XE10-P6INIT.TXT).
//  Drives the text GDC's I/O registers (0x60/0x62/0x68/0x6A plus the CSRW/CSRFORM/PITCH/SCROLL
// commands) and reads the SCANOUT's tile, attribute and cursor state back at the dot level, checking
// each case against NP2kai's io/gdc.c and vram/maketext.c.

module tb_pc9821_gdc_text_regs;
  reg clk_sys = 0;
  always #5 clk_sys = ~clk_sys;
  wire clk_vid = clk_sys;
  reg pixel_ce = 1;
  reg rst_n_sys = 0, rst_n_vid = 0;

  reg io_wr = 0, io_rd = 0;
  reg [7:0] io_addr = 0, io_din = 0;
  wire [7:0] io_dout;
  reg [13:0] tram_cpu_addr = 0;
  reg [7:0] tram_cpu_din = 0;
  reg tram_cpu_we = 0;
  wire [7:0] tram_cpu_dout;

  reg [17:0] font_ld_addr = 0;
  reg [15:0] font_ld_data = 0;
  reg font_ld_we = 0;

  reg [5:0] cg_win_byte_sel = 0;
  reg cg_win_rd = 0;
  wire [7:0] cg_win_dout;
  reg [7:0] cg_win_din = 0;
  reg cg_win_we = 0;

  wire [18:0] font_req_addr;
  wire font_req;
  reg font_word_valid = 0;
  reg [31:0] font_word_data = 0;

  reg cg_record_restore = 0;
  wire vsync_active, vsync_irq;
  wire        vsync_edge;
  reg vsync_irq_arm = 0;
  wire disp_on, gfx_access_page, gfx_disp, gfx_egc_gate;
  wire [15:0] gfx_line_addr;
  wire gfx_walk_page;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire cfg_seed_en = 1'b0;
  wire cfg_seed_reload = 1'b0;

  wire [15:0] dbg_sad;
  wire [7:0] dbg_pitch;
  wire dbg_col40, dbg_disp;
  wire [15:0] dbg_wk_skips;
  wire text_opaque, text_cell;
  wire [11:0] text_colour;
  wire [9:0] pix_dot;
  wire pix_h_active, pix_v_active;
  wire gfx_mode16;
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

  // ==== DUT ====
  wire cg_rd_hold, cg_win_byte_hold;
  wire gfx_odd_line;
  reg [2:0] boot_order_sel = 3'd0;

  pc9821_gdc_text_dut dut (.*);

  integer errors = 0, cases = 0;
  reg [7:0] value;
  reg [7:0] mask;

  // ==== STIMULUS ====
  task automatic check(input [8*48-1:0] name, input [15:0] got, input [15:0] want);
    begin
      cases = cases + 1;
      if (got !== want) begin
        $display("MISMATCH %0s: rtl=0x%04x want=0x%04x", name, got, want);
        errors = errors + 1;
      end
      else $display("ok       %0s = 0x%04x", name, got);
    end
  endtask

  task automatic write_io(input [7:0] portnum, input [7:0] data);
    begin
      @(negedge clk_sys); io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk_sys); io_wr = 0;
    end
  endtask

  task automatic read_io(input [7:0] portnum, output [7:0] data);
    begin
      @(negedge clk_sys); io_addr = portnum; #1 data = io_dout;
      @(negedge clk_sys);
    end
  endtask

  task automatic write_tram(input [13:0] addr, input [7:0] data);
    begin
      @(negedge clk_sys); tram_cpu_addr = addr; tram_cpu_din = data; tram_cpu_we = 1;
      @(negedge clk_sys); tram_cpu_we = 0;
    end
  endtask

  task automatic write_font(input [17:0] addr, input [15:0] data);
    begin
      @(negedge clk_sys); font_ld_addr = addr; font_ld_data = data; font_ld_we = 1;
      @(negedge clk_sys); font_ld_we = 0;
    end
  endtask

  task automatic set_word(input [11:0] w, input [7:0] clo, input [7:0] chi, input [7:0] attr);
    begin
      write_tram({1'b0, w, 1'b0},     clo);
      write_tram({1'b0, w, 1'b0} + 1, chi);
      write_tram({1'b1, w, 1'b0},     attr);
    end
  endtask

  task automatic fill_plane(input [7:0] clo, input [7:0] chi, input [7:0] attr);
    integer k;
    begin
      for (k = 0; k < 16'h1000; k = k + 1) set_word(k[11:0], clo, chi, attr);
    end
  endtask

  task automatic fill_plane_pair(input [7:0] elo, input [7:0] ehi,
                                 input [7:0] olo, input [7:0] ohi, input [7:0] attr);
    integer k;
    begin
      for (k = 0; k < 16'h1000; k = k + 1) begin
        if (!k[0]) set_word(k[11:0], elo, ehi, attr);
        else       set_word(k[11:0], olo, ohi, attr);
      end
    end
  endtask

  task automatic load_ank(input [7:0] code, input [15:0] val);
    integer k, w;
    begin
      w = code * 8;
      for (k = 0; k < 8; k = k + 1) write_font(w[17:0] + k[17:0], val);
    end
  endtask

  task automatic gcmd(input [7:0] c);   begin write_io(8'h62, c); end endtask
  task automatic gpar(input [7:0] p);   begin write_io(8'h60, p); end endtask

  // 0x70 SCROLL: the first two parameter bytes are the display start word (NP2kai io/gdc_cmd.tbl row
  // 0x70 -> GDC_SCROLL, and maketext's `esi = LOW12(para+SCROLL)`).
  task automatic set_sad(input [15:0] sad);
    begin
      gcmd(8'h70); gpar(sad[7:0]); gpar(sad[15:8]); gpar(8'h00); gpar(8'h00);
    end
  endtask

  task automatic set_pitch(input [7:0] p); begin gcmd(8'h47); gpar(p); end endtask

  task automatic set_csrw(input [15:0] a);
    begin
      gcmd(8'h49); gpar(a[7:0]); gpar(a[15:8]); gpar(8'h00);
    end
  endtask

  // 0x49 CSRW with TWO parameter bytes only, the authentic BIOS's shape (BANK6@0x49cf).
  task automatic set_csrw2(input [15:0] a);
    begin
      gcmd(8'h49); gpar(a[7:0]); gpar(a[15:8]);
    end
  endtask

  // 0x4B CSRFORM: byte0 bit7 enables the cursor, byte1 bit5 is non-blink and byte1[4:0] the top row,
  // byte2[7:3] the bottom row (NP2kai maketext's maketext_curblink).
  task automatic set_cursor(input [7:0] f0, input [7:0] f1, input [7:0] f2);
    begin
      gcmd(8'h4B); gpar(f0); gpar(f1); gpar(f2);
    end
  endtask

  // 0x4B CSRFORM with ONE parameter byte only, the authentic BIOS's shape (BANK7@0x6a33:
  task automatic set_cursor1(input [7:0] f0);
    begin
      gcmd(8'h4B); gpar(f0);
    end
  endtask

  task automatic cursor_on;  begin set_cursor(8'h8F, 8'h20, 8'h7B); end endtask
  task automatic cursor_off; begin set_cursor(8'h0F, 8'h00, 8'h7B); end endtask

  task automatic settle;
    integer f;
    begin
      f = 0;
      while (f < 2) begin
        @(negedge clk_sys);
        if (o_frame_end) f = f + 1;
      end
    end
  endtask

  task automatic sample_cell(input [4:0] row, input [5:0] col, input [3:0] frast,
                             output [7:0] m);
    integer k;
    reg [9:0] tline;
    begin
      tline = {1'b0, row, frast};
      while (o_vline != tline) @(negedge clk_sys);
      m = 8'h00;
      for (k = 0; k < 8; k = k + 1) begin
        while (o_hdot != (col * 8 + k)) @(negedge clk_sys);
        if (text_opaque) m[7-k] = 1'b1;
      end
    end
  endtask

  task automatic sample_cell_frame(input [5:0] col, output [7:0] m);
    integer k;
    begin
      while (o_vline == 10'd15) @(negedge clk_sys);
      while (o_vline != 10'd15) @(negedge clk_sys);
      m = 8'h00;
      for (k = 0; k < 8; k = k + 1) begin
        while (o_hdot != (col * 8 + k)) @(negedge clk_sys);
        if (text_opaque) m[7-k] = 1'b1;
      end
    end
  endtask

  task automatic cursor_blink_period(input [5:0] col, input integer want,
                                     input integer limit, output integer toggle,
                                     output integer cycle, output integer seen,
                                     output [7:0] m0, output [7:0] m1);
    reg [7:0] m, prev;
    integer n, t1, t2, t3;
    begin
      toggle = 0; cycle = 0; seen = 0; t1 = 0; t2 = 0; t3 = 0;
      sample_cell_frame(col, prev);
      m0 = prev;
      n = 0;
      while ((seen < want) && (n < limit)) begin
        sample_cell_frame(col, m);
        n = n + 1;
        if (m !== prev) begin
          seen = seen + 1;
          if (seen == 1) begin t1 = n; m1 = m; end
          else if (seen == 2) t2 = n;
          else t3 = n;
          prev = m;
        end
      end
      if (seen >= 2) toggle = t2 - t1;
      if (seen >= 3) cycle  = t3 - t1;
    end
  endtask

  // ==== CHECKS ====
  initial begin
    integer f;
    integer tgl, cyc, seen;
    reg [7:0] bm0, bm1;
    repeat (4) @(posedge clk_sys);
    @(negedge clk_sys);
    rst_n_sys = 1;
    rst_n_vid = 1;

    load_ank(8'h41, 16'h0000);
    load_ank(8'h42, 16'hFFFF);
    write_io(8'h62, 8'h0D);
    set_sad(16'h0000);
    set_pitch(8'h50);
    cursor_off;

    // ---- 1. port 0x68 (MODE FF1) write gate ---- NP2kai io/gdc.c gdc_o68 ignores a write whose
    // bits 4-7 are non-zero (the mode bits need only 4 bits: dat = (bit_number << 1) | value).
    // NP2kai leaves mode1 at its reset 0x98; a decoder that ignores the gate sets bit 0 and reads
    // back 0x99 (0x19 on the read below).
    read_io(8'h68, value); check("mode1_reset_readback", {8'h00, value}, 16'h0018);
    write_io(8'h68, 8'h11);
    read_io(8'h68, value); check("mode1_high_nibble_write_ignored", {8'h00, value}, 16'h0018);
    // Setting bit 0 reads 0x19 (NP2kai gdc_o68). Bit 7 (DISP) reads 0 although set: the Xe10 reads 0x18
    // at the DOS prompt after BANK4@0x24C0 writes 0x0F (docs/probes/XE10CFG-XE10-CFGWR.TXT, PORTS.TXT).
    write_io(8'h68, 8'h01);
    read_io(8'h68, value); check("mode1_legal_set_readback", {8'h00, value}, 16'h0019);
    write_io(8'h68, 8'h00);
    read_io(8'h68, value); check("mode1_legal_write_readback", {8'h00, value}, 16'h0018);
    write_io(8'h68, 8'h0D);
    read_io(8'h68, value); check("mode1_ff6_on_reads_58", {8'h00, value}, 16'h0058);
    write_io(8'h68, 8'h0C);
    read_io(8'h68, value); check("mode1_ff6_off_reads_18", {8'h00, value}, 16'h0018);
    write_io(8'h68, 8'h0F);
    read_io(8'h68, value); check("mode1_disp_on_reads_bit7_clear", {8'h00, value}, 16'h0018);
    // Real Xe10 captures (docs/probes/BIOSCONF-XE10.TXT I18_GFX AREA_400_C0/E0 & I18_CRT M25_40,
    // docs/probes/LNX-XE10-P68EXT2.TXT T_16_OTHER_0X): inb 0x68 returns
    // {mode1[5], mode1[6], 1'b0, 1'b1, mode1[3], mode1[2], 1'b0, mode1[0]} (bit 4 fixed 1,
    // bit 1 fixed 0; mode1[4] and mode1[1] are queried via 0x09A0 indices 2 and 1).
    write_io(8'h68, 8'h08);
    read_io(8'h68, value); check("mode1_200l_clear_reads_bit4_high", {8'h00, value}, 16'h0018);
    write_io(8'h68, 8'h09);
    read_io(8'h68, value); check("mode1_200l_set_reads_bit4_high", {8'h00, value}, 16'h0018);
    write_io(8'h68, 8'h03);
    read_io(8'h68, value); check("mode1_mono_set_reads_bit1_low", {8'h00, value}, 16'h0018);
    write_io(8'h68, 8'h02);
    read_io(8'h68, value); check("mode1_mono_clear_reads_bit1_low", {8'h00, value}, 16'h0018);
    write_io(8'h68, 8'h05);
    read_io(8'h68, value); check("mode1_col40_set_reads_1c", {8'h00, value}, 16'h001C);
    write_io(8'h68, 8'h04);
    read_io(8'h68, value); check("mode1_col40_clear_reads_18", {8'h00, value}, 16'h0018);

    // ---- 2. port 0x6A (MODE FF2) read-back ---- The machine reads 0x6A as 00 with the 16-colour
    // select ON (docs/probes/KIT1-XE10-PEGCRD.TXT:3 `MODE 6A=00 9A0_04=01`), where NP2kai io/gdc.c
    // gdc_i6a returns gdc.mode2; the capture outranks it.
    write_io(8'h6A, 8'h01);
    read_io(8'h6A, value); check("mode2_reads_00_16color_set", {8'h00, value}, 16'h0000);
    write_io(8'h6A, 8'h00);

    fill_plane(8'h41, 8'h00, 8'h01);
    set_sad(16'h0000); set_pitch(8'h50);
    set_csrw(16'h0000);
    cursor_on;
    settle;
    sample_cell(5'd0, 6'd0, 4'd15, mask);
    check("cursor_blank_cell_block", {8'h00, mask}, 16'h00FF);

    // ---- 4. cursor on an inked cell ---- NP2kai's cursor is INVERSE VIDEO: it sets bit 8 of the
    // colour index, and text_table[256+m] = text_table[m ^ 0x80], so ink pixels become background
    // and vice versa.
    fill_plane(8'h42, 8'h00, 8'h01);
    set_sad(16'h0000); set_pitch(8'h50);
    set_csrw(16'h0000);
    cursor_on;
    settle;
    sample_cell(5'd0, 6'd0, 4'd15, mask);
    check("cursor_inverts_inked_cell", {8'h00, mask}, 16'h0000);

    // ---- 5. cursor spans a double-width (kanji) cell pair: NP2kai vram/maketext.c sets bit 8 on both cells.
    fill_plane_pair(8'h10, 8'h21, 8'h20, 8'h00, 8'h01);
    set_sad(16'h0000); set_pitch(8'h50);
    set_csrw(16'h0000);
    cursor_on;
    settle;
    sample_cell(5'd0, 6'd0, 4'd15, mask);
    check("cursor_pair_left_cell", {8'h00, mask}, 16'h00FF);
    sample_cell(5'd0, 6'd1, 4'd15, mask);
    check("cursor_pair_right_cell", {8'h00, mask}, 16'h00FF);

    // ---- 6. the cursor word is masked to 12 bits ---- NP2kai's maketext compares the cursor
    // against `edi`, which is LOW12 of the display address, so a CSRW at or above 0x1000 can never
    // match any cell.
    fill_plane(8'h41, 8'h00, 8'h01);
    set_sad(16'h1000);
    set_pitch(8'h50);
    set_csrw(16'h1000);
    cursor_on;
    settle;
    sample_cell(5'd0, 6'd0, 4'd15, mask);
    check("cursor_csrw_12bit_mask", {8'h00, mask}, 16'h0000);

    fill_plane(8'h41, 8'h00, 8'h01);
    set_word(12'h410, 8'h42, 8'h00, 8'h01);
    set_sad(16'h0410); set_pitch(8'h50); cursor_off;
    settle;
    sample_cell(5'd0, 6'd0, 4'd15, mask);
    check("scroll_sad_display_start", {8'h00, mask}, 16'h00FF);

    // PITCH bit 0 is masked off (NP2kai vram/maketext.c).
    fill_plane(8'h41, 8'h00, 8'h01);
    set_word(12'h050, 8'h42, 8'h00, 8'h01);
    set_sad(16'h0000); set_pitch(8'h51); cursor_off;
    settle;
    sample_cell(5'd1, 6'd0, 4'd15, mask);
    check("pitch_odd_stride_masked", {8'h00, mask}, 16'h00FF);

    fill_plane(8'h41, 8'h00, 8'h11);
    set_sad(16'h0000); set_pitch(8'h50); cursor_off;
    settle;
    sample_cell(5'd0, 6'd0, 4'd15, mask);
    // Attribute bit 4 lights pattern bit 3 (pixel 4): NP2kai vram/maketext.c:395, QEMU pc98-vga.c:4349.
    check("attr_bit4_vertical_line", {8'h00, mask}, 16'h0008);

    // ---- 11/12. the cursor's non-blink bit is cs[1]&0x20 SET, not clear ---- Both references treat
    // bit 5 SET as steady (NP2kai forces curdisp=1, vram/maketext.c:96-97; QEMU ORs it into the
    // visible condition, pc98-vga.c:1353) and bit 5 CLEAR as blinking. Use blink rate field = 1
    // (2-frame half-period) so both phases are observed cleanly without poking internal dividers.
    fill_plane(8'h41, 8'h00, 8'h01);
    set_sad(16'h0000); set_pitch(8'h50);
    set_csrw(16'h0000);
    set_cursor(8'h8F, 8'h60, 8'h78);
    settle;
    begin : chk_nonblink
      integer nf, seen_on, seen_off;
      seen_on = 0; seen_off = 0;
      for (nf = 0; nf < 6; nf = nf + 1) begin
        sample_cell_frame(6'd0, mask);
        if (mask === 8'hFF) seen_on = seen_on + 1;
        if (mask === 8'h00) seen_off = seen_off + 1;
      end
      check("cursor_nonblink_all_on",  seen_on[15:0],  16'd6);
      check("cursor_nonblink_no_off",  seen_off[15:0], 16'd0);
    end
    set_cursor(8'h8F, 8'h40, 8'h78);
    settle;
    begin : chk_blink_phases
      integer nf, seen_on, seen_off;
      seen_on = 0; seen_off = 0;
      for (nf = 0; nf < 4; nf = nf + 1) begin
        sample_cell_frame(6'd0, mask);
        if (mask === 8'hFF) seen_on = seen_on + 1;
        if (mask === 8'h00) seen_off = seen_off + 1;
      end
      check("cursor_blink_on_frames",  seen_on[15:0],  16'd2);
      check("cursor_blink_off_frames", seen_off[15:0], 16'd2);
    end

    // ---- 13. the character blink duty is 3:1, not 1:1 ---- NP2kai's `blinkdisp = (count & 3) ? 1 :
    // 0` blanks for ONE of every four blink counts (vram/maketext.c:114, used at :309-312), so a
    // blinking cell is visible 3/4 of the cycle (2 dark, 6 lit over an 8-frame field-1 cycle).
    fill_plane(8'h42, 8'h00, 8'h03);
    set_sad(16'h0000); set_pitch(8'h50);
    set_cursor(8'h0F, 8'h40, 8'h78);
    settle;
    begin : chk_blink_duty
      integer nf, dark_n, lit_n;
      dark_n = 0; lit_n = 0;
      for (nf = 0; nf < 8; nf = nf + 1) begin
        sample_cell_frame(6'd0, mask);
        if (mask === 8'h00) dark_n = dark_n + 1;
        if (mask === 8'hFF) lit_n  = lit_n  + 1;
      end
      check("blink_duty_off_quarter", dark_n[15:0], 16'd2);
      check("blink_duty_on_3quarter", lit_n[15:0],  16'd6);
    end

    // ---- 10. the underline overlay and the visible bit ---- NP2kai's underline is driven by
    // line_effect, accumulated over the line's attributes before the TXTATR_ST test clears bitmap,
    // so a cell with underline but no visible bit still gets its underline.
    fill_plane(8'h41, 8'h00, 8'h08);
    set_sad(16'h0000); set_pitch(8'h50); cursor_off;
    settle;
    sample_cell(5'd0, 6'd0, 4'd15, mask);
    check("underline_without_visible_bit", {15'b0, (mask != 8'h00)}, 16'h0001);

    // Each parameter byte applies as it arrives (NP2kai gdc_work para[ptr++]; QEMU gdc_cmd_csrw); the
    // BIOS sends two CSRW bytes (BANK6@0x49cf-0x49e1).
    fill_plane(8'h41, 8'h00, 8'h01);
    set_sad(16'h0000); set_pitch(8'h50);
    set_csrw(16'h0000);
    cursor_on;
    settle;
    sample_cell(5'd0, 6'd0, 4'd15, mask);
    check("csrw_three_param_baseline", {8'h00, mask}, 16'h00FF);
    set_csrw2(16'h0003);
    settle;
    sample_cell(5'd0, 6'd0, 4'd15, mask);
    check("csrw_two_param_old_cell",   {8'h00, mask}, 16'h0000);
    sample_cell(5'd0, 6'd3, 4'd15, mask);
    check("csrw_two_param_new_cell",   {8'h00, mask}, 16'h00FF);

    // CSRFORM with ONE parameter enables the cursor: the BIOS sends one byte, cs[0]
    // with bit 7 set (BANK7@0x6a33-0x6a43), leaving cs[1]/cs[2] intact;
    // so the cursor blinks (bit 5 clear) over the whole cell (bottom 0x78>>3 = 15).
    fill_plane(8'h41, 8'h00, 8'h01);
    set_sad(16'h0000); set_pitch(8'h50);
    set_csrw(16'h0000);
    set_cursor(8'h0F, 8'h40, 8'h78);
    settle;
    begin : chk_csrform1_off
      integer nf, seen_on;
      seen_on = 0;
      for (nf = 0; nf < 4; nf = nf + 1) begin
        sample_cell_frame(6'd0, mask);
        if (mask !== 8'h00) seen_on = seen_on + 1;
      end
      check("csrform_one_param_off", seen_on[15:0], 16'd0);
    end
    set_cursor1(8'h8F);
    settle;
    begin : chk_csrform1_on
      integer nf, seen_on, seen_off;
      seen_on = 0; seen_off = 0;
      for (nf = 0; nf < 4; nf = nf + 1) begin
        sample_cell_frame(6'd0, mask);
        if (mask === 8'hFF) seen_on = seen_on + 1;
        if (mask === 8'h00) seen_off = seen_off + 1;
      end
      check("csrform_one_param_on_p0", seen_on[15:0],  16'd2);
      check("csrform_one_param_on_p1", seen_off[15:0], 16'd2);
    end

    // Rate field {cs[2][2:0], cs[1][7:6]} = 12, doubled by NP2kai to a 24-frame toggle (pccore.c:1499).
    fill_plane(8'h41, 8'h00, 8'h01);
    set_sad(16'h0000); set_pitch(8'h50); set_csrw(16'h0000);
    set_cursor(8'h8F, 8'h00, 8'h7B);
    settle;
    cursor_blink_period(6'd0, 2, 120, tgl, cyc, seen, bm0, bm1);
    check("cursor_blink_boot_cell_pair",     {8'h00, (bm0 ^ bm1)}, 16'h00FF);
    check("cursor_blink_boot_toggle_frames", tgl[15:0], 16'd24);
    $display("NOTE cursor_blink_boot: toggle %0d frames, blink cycle %0d frames", tgl, 2*tgl);

    set_cursor(8'h8F, 8'h40, 8'h79);
    settle;
    cursor_blink_period(6'd0, 3, 80, tgl, cyc, seen, bm0, bm1);
    check("cursor_blink_field_split_toggle_frames", tgl[15:0], 16'd10);
    check("cursor_blink_field_split_cycle_frames",  cyc[15:0], 16'd20);

    // ---- 18. blink field zero: NP2kai `if (!timing) timing = 0x40` (pccore.c:1499-1502).
    set_cursor(8'h8F, 8'h00, 8'h78);
    settle;
    cursor_blink_period(6'd0, 2, 260, tgl, cyc, seen, bm0, bm1);
    check("cursor_blink_field_zero_cell_pair",   {8'h00, (bm0 ^ bm1)}, 16'h00FF);
    check("cursor_blink_field_zero_toggle_64",   tgl[15:0], 16'd64);

    // 0x7C reads 0xFF on the machine (docs/probes/RDBACK.TXT:152 `port=007C before=FF wrote=5A after=FF
    // back=FF`); NP2kai crtc_i7c (io/crtc.c:46-50) returns the live GRCG mode and loses.
    read_io(8'h7C, value);
    check("grcg_mode_readback_open_bus", {8'h00, value}, 16'h00ff);
    // NP2kai crtc_o70 masks render registers to five bits (`dat &= 0x1f`, io/crtc.c:10-17).
    write_io(8'h70, 8'hFF);
    read_io(8'h70, value);
    check("crtc_pl_five_bits", {8'h00, value}, 16'h001f);
    write_io(8'h7A, 8'hFF);
    read_io(8'h7A, value);
    check("crtc_sdr_five_bits", {8'h00, value}, 16'h001f);

    // RESET (MAME upd7220.cpp:1214-1262): 00 and 01 blank, 09 does not; SYNC bytes may follow. EAD is kept, as the
    // graphics GDC's uPD7220 keeps it on the Xe10 (docs/probes/KIT14-XE10-GRST.TXT `R09_IDLE csrr0=2341F00FF0
    // csrr=24 41 F0 1F E0`; no capture resets the text GDC, which is the same part).
    for (f = 0; f < 3; f = f + 1) begin
      write_io(8'h62, 8'h0D);
      set_csrw(16'h0123);
      write_io(8'h62, (f == 0) ? 8'h00 : (f == 1) ? 8'h01 : 8'h09);
      settle;
      check("reset_display", {15'd0, dbg_disp}, (f == 2) ? 16'h0001 : 16'h0000);
      // Send a valid 8-byte SYNC block with distinct VBP = 20 + f, followed by extra byte 0xEE (must be ignored).
      write_io(8'h60, 8'h10); write_io(8'h60, 8'h4E); write_io(8'h60, 8'h07); write_io(8'h60, 8'h25);
      write_io(8'h60, 8'h07); write_io(8'h60, 8'h07); write_io(8'h60, 8'h90);
      write_io(8'h60, {(6'd20 + f[5:0]), 2'b01});
      write_io(8'h60, 8'hEE);
      settle;
      check("reset_sync_vbp", {10'd0, o_vbp}, 16'd20 + 16'(f));
      write_io(8'h62, 8'hE0);
      @(negedge clk_sys); io_addr = 8'h62; io_rd = 1;
      @(negedge clk_sys); io_rd = 0; #1 check("reset_ead_lo", {8'h00, io_dout}, 16'h0023);
      @(negedge clk_sys); io_rd = 1;
      @(negedge clk_sys); io_rd = 0; #1 check("reset_ead_hi", {8'h00, io_dout}, 16'h0001);
    end

    f = 0;

    // ==== VERDICT ====
    $display("NOTE gdc_text_regs: %0d cases, %0d mismatched, sim %0t", cases, errors, $time);
    if (errors == 0) begin
      $display("TB_PC9821_GDC_TEXT_REGS: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_GDC_TEXT_REGS: FAIL (%0d of %0d cases)", errors, cases);
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_GDC_TEXT_REGS: TIMEOUT");
  end

endmodule
