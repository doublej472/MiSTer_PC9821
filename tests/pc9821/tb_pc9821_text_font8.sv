`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_TEXT_FONT8: With MODE FF1 bit 3 set every text cell draws its 16-line glyph; with it clear, from the next frame on, each glyph line covers two raster lines: a one-byte code draws the 8x8 font's eight lines, and a kanji, a user glyph and both halves of a pair draw the upper half of their 16 lines, while simple graphics is the same in both (UNDOC98 port 0x68 FONT SEL; NP2kai vram/maketext.c:162, :262-303, :354-356), over the 25-line default and the 20-line row; and the CG window and port 0xA9 read a one-byte code in the font selected by 0x68 writes 0x06/0x07 or CG-only 0x16/0x17 at once (the 8x8 font giving its glyph in rows 0-7 and simple-graphics blocks in rows 8-15, docs/probes/KIT14-XE10-FF1C.TXT W06; 0x16/0x17 update only the CG font without changing port 0x68 readback or text display scanout, while other 0x10..0x1F and >=0x20 writes are ignored, docs/probes/LNX-XE10-P68EXT.TXT, LNX-XE10-P68EXT2.TXT). FAIL-FIRST: port 0x68 dropped writes with bits 7:4 nonzero (NP2kai io/gdc.c:485), breaking real Xe10 BIOS INT 18h AH=14h 8x8 font reads (BANK7@0xFEB1A OUT 0x68,0x16). 'A' is FONT.ROM's own in both sizes.

module tb_pc9821_text_font8;
  reg clk_sys = 0;
  always #5 clk_sys = ~clk_sys;
  reg pixel_ce = 1;
  reg rst_n_sys = 0;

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
  wire vsync_active, vsync_irq, vsync_edge;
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
  wire cg_rd_hold, cg_win_byte_hold;
  wire gfx_odd_line;
  reg [2:0] boot_order_sel = 3'd0;

  // ==== DUT ====
  pc9821_gdc_text_dut dut (.*);

  integer errors = 0, checks = 0;

  // ==== STIMULUS ====
  task automatic write_io(input [7:0] portnum, input [7:0] data);
    begin
      @(negedge clk_sys); io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk_sys); io_wr = 0;
    end
  endtask
  task automatic write_tram(input [13:0] addr, input [7:0] data);
    begin
      @(negedge clk_sys); tram_cpu_addr = addr; tram_cpu_din = data; tram_cpu_we = 1;
      @(negedge clk_sys); tram_cpu_we = 0;
    end
  endtask
  task automatic fill_plane(input [7:0] clo, input [7:0] chi, input [7:0] attr);
    integer k;
    begin
      for (k = 0; k < 16'h1000; k = k + 1) begin
        write_tram({1'b0, k[11:0], 1'b0}, clo);
        write_tram({1'b0, k[11:0], 1'b1}, chi);
        write_tram({1'b1, k[11:0], 1'b0}, attr);
      end
    end
  endtask
  task automatic gcmd(input [7:0] c); begin write_io(8'h62, c); end endtask
  task automatic gpar(input [7:0] p); begin write_io(8'h60, p); end endtask


  // ==== THE FONTS ====
  function automatic [7:0] ank16(input integer code, input integer row);
    reg [127:0] a;
    begin
      a = 128'h00000008142241414141_7F4141410000;
      ank16 = (code == 'h41) ? a[(15 - row) * 8 +: 8] : 8'((code * 5) ^ (row * 37) ^ 8'h80);
    end
  endfunction
  function automatic [7:0] ank8(input integer code, input integer row);
    reg [63:0] a;
    begin
      a = 64'h1824427E42424200;
      ank8 = (code == 'h41) ? a[(7 - row) * 8 +: 8] : 8'((code * 3) ^ (row * 73) ^ 8'h11);
    end
  endfunction
  function automatic [7:0] jis(input integer half, input integer row);
    jis = 8'(8'hC3 ^ (row * 29) ^ (half * 8'h5C));
  endfunction
  function automatic [7:0] user(input integer half, input integer row);
    user = 8'(8'h2D ^ (row * 53) ^ (half * 8'h71));
  endfunction
  function automatic [7:0] sg(input [7:0] code, input integer row);
    sg = (code == 8'hF2 && row < 2) ? 8'h00 : {{4{code[row / 4]}}, {4{code[4 + row / 4]}}};
  endfunction

  // The glyph fetch: eight words, left half then right, from the clock after the request.
  integer beat = 0;
  reg     req_q = 0;
  always @(negedge clk_sys) begin
    req_q <= font_req;
    if (!font_req || !req_q) begin
      beat = 0;
      font_word_valid = 0;
    end else begin
      font_word_valid = 1;
      font_word_data = {jis(beat / 4, (beat % 4) * 4 + 3), jis(beat / 4, (beat % 4) * 4 + 2),
                        jis(beat / 4, (beat % 4) * 4 + 1), jis(beat / 4, (beat % 4) * 4)};
      beat = (beat + 1) % 8;
    end
  end

  task automatic load_fonts;
    integer w;
    begin
      for (w = 0; w < 'hC00; w = w + 1) begin
        @(negedge clk_sys);
        font_ld_we = 1;
        font_ld_addr = w[17:0];
        font_ld_data = (w < 'h800) ? {ank16(w / 8, (w % 8) * 2 + 1), ank16(w / 8, (w % 8) * 2)}
                                   : {ank8((w - 'h800) / 4, (w % 4) * 2 + 1), ank8((w - 'h800) / 4, (w % 4) * 2)};
      end
      @(negedge clk_sys); font_ld_we = 0;
    end
  endtask
  task automatic load_user;
    integer h, r;
    begin
      write_io(8'hA1, 8'h01); write_io(8'hA3, 8'h56);
      for (h = 0; h < 2; h = h + 1)
        for (r = 0; r < 16; r = r + 1) begin
          write_io(8'hA5, {2'b00, (h == 0), 1'b0, r[3:0]});
          write_io(8'hA9, user(h, r));
        end
    end
  endtask

  // Columns 0-7: 'A', code 0x5B, a kanji pair, a user-glyph pair, simple graphics 0x9C and 0xF2 (or the same codes
  // as characters).
  task automatic put(input integer col, input [7:0] lo, input [7:0] hi, input [7:0] attr);
    begin
      write_tram({1'b0, col[11:0], 1'b0}, lo);
      write_tram({1'b0, col[11:0], 1'b1}, hi);
      write_tram({1'b1, col[11:0], 1'b0}, attr);
    end
  endtask

  function automatic [7:0] want(input integer col, input integer row, input integer half_h, input integer sgon);
    integer r;
    begin
      r = half_h ? row / 2 : row;
      case (col)
        0: want = half_h ? ank8('h41, r) : ank16('h41, r);
        1: want = half_h ? ank8('h5B, r) : ank16('h5B, r);
        2, 3: want = jis(col - 2, r);
        4, 5: want = user(col - 4, r);
        6: want = sgon ? sg(8'h9C, row) : half_h ? ank8('h9C, r) : ank16('h9C, r);
        default: want = sgon ? sg(8'hF2, row) : half_h ? ank8('hF2, r) : ank16('hF2, r);
      endcase
    end
  endfunction

  // ==== CHECKS ====
  task automatic at_dot(input integer y, input integer d);
    begin
      while (!((o_vline == y[9:0]) && (o_hdot == d[9:0]))) @(negedge clk_sys);
    end
  endtask
  task automatic next_frame;
    begin
      @(negedge clk_sys);
      while (!o_frame_end) @(negedge clk_sys);
      @(negedge clk_sys);
    end
  endtask

  // Two rows of `lines` raster lines, the glyph starting `top` lines down.
  task automatic check_rows(input [8*32-1:0] name, input integer lines, input integer top, input integer half_h,
                            input integer sgon);
    integer y, c, b, row, err0;
    reg [7:0] got, exp;
    begin
      err0 = errors;
      for (y = 0; y < lines; y = y + 1) begin
        row = y - top;
        for (c = 0; c < 8; c = c + 1) begin
          for (b = 0; b < 8; b = b + 1) begin
            at_dot(y, c * 8 + b);
            got[7 - b] = text_opaque;
          end
          exp = (row < 0 || row > 15) ? 8'h00 : want(c, row, half_h, sgon);
          checks = checks + 1;
          if (got !== exp) begin
            errors = errors + 1;
            if (errors <= 40) $display("MISMATCH %0s line %0d column %0d: got %02x, want %02x", name, y, c, got, exp);
          end
        end
      end
      $display("%0s %0s", (errors == err0) ? "ok      " : "FAILED  ", name);
    end
  endtask

  // Under the 8x8 font both paths read the 8x8 glyph in rows 0-7 and the code's simple-graphics blocks in rows 8-15:
  // docs/probes/KIT14-XE10-FF1C.TXT:29 `W06 p68=10 a9=9BEAD535 a9lo=75B0F92E a9hi=AD08A691 a9rep=0 win=9BEAD535`,
  // a9lo the CRC-32 of FONT.ROM's 8x8 'A', a9hi that of F0 F0 00 00 0F 0F 00 00 (bits 0-3 the left blocks top
  // down, bits 4-7 the right ones).
  function automatic [7:0] cg8(input integer code, input integer row);
    reg [7:0] c;
    begin
      c = code[7:0];
      cg8 = (row < 8) ? ank8(code, row) : {{4{c[(row - 8) / 2]}}, {4{c[4 + (row - 8) / 2]}}};
    end
  endfunction

  task automatic check_window(input integer half_h);
    integer code, r;
    reg [7:0] exp;
    begin
      for (code = 'h41; code <= 'h5B; code = code + 'h1A) begin
        write_io(8'hA1, 8'h00); write_io(8'hA3, code[7:0]);
        for (r = 0; r < 16; r = r + 1) begin
          exp = half_h ? cg8(code, r) : ank16(code, r);
          @(negedge clk_sys); cg_win_byte_sel = {1'b0, 1'b1, r[3:0]}; cg_win_rd = 1;
          repeat (3) @(negedge clk_sys);
          checks = checks + 1;
          if (cg_win_dout !== exp) begin
            errors = errors + 1;
            $display("MISMATCH window code %02x row %0d 8x8 %0d: got %02x, want %02x", code, r, half_h, cg_win_dout, exp);
          end
          cg_win_rd = 0;
          write_io(8'hA5, r[7:0]);
          @(negedge clk_sys); io_addr = 8'hA9; io_rd = 1;
          repeat (3) @(negedge clk_sys);
          checks = checks + 1;
          if (io_dout !== exp) begin
            errors = errors + 1;
            $display("MISMATCH port A9 code %02x row %0d 8x8 %0d: got %02x, want %02x", code, r, half_h, io_dout, exp);
          end
          io_rd = 0;
        end
      end
    end
  endtask

  task automatic check_p68_read(input [7:0] want_val, input [8*24-1:0] ctx);
    reg [7:0] got;
    begin
      @(negedge clk_sys); io_addr = 8'h68; io_rd = 1;
      #1 got = io_dout;
      @(negedge clk_sys); io_rd = 0;
      checks = checks + 1;
      if (got !== want_val) begin
        errors = errors + 1;
        $display("MISMATCH %0s port 0x68 read: got %02x, want %02x", ctx, got, want_val);
      end
    end
  endtask

  initial begin
    repeat (8) @(negedge clk_sys);
    rst_n_sys = 1;
    load_fonts;
    load_user;
    for (integer k = 0; k < 2048; k = k + 1) put(k, 8'h00, 8'h00, 8'hE0);
    put(0, 8'h41, 8'h00, 8'hE1);
    put(1, 8'h5B, 8'h00, 8'hE1);
    put(2, 8'h10, 8'h21, 8'hE1);
    put(3, 8'h90, 8'h21, 8'hE1);
    put(4, 8'h56, 8'h01, 8'hE1);
    put(5, 8'hD6, 8'h01, 8'hE1);
    put(6, 8'h9C, 8'h00, 8'hE1);
    put(7, 8'hF2, 8'h00, 8'hE1);
    write_io(8'h68, 8'h07);
    // NP2kai io/gdc.c:42 defsyncm24, :1084.
    gcmd(8'h0F);
    gpar(8'h10); gpar(8'h4E); gpar(8'h07); gpar(8'h25); gpar(8'h07); gpar(8'h07); gpar(8'h90); gpar(8'h65);
    gcmd(8'h47); gpar(8'd80);
    gcmd(8'h4B); gpar(8'h0F); gpar(8'h20); gpar(8'h7B);
    gcmd(8'h70); repeat (16) gpar(8'h00);
    write_io(8'h70, 8'h00); write_io(8'h72, 8'h0F); write_io(8'h74, 8'h10);
    write_io(8'h76, 8'h00); write_io(8'h78, 8'h00); write_io(8'h7A, 8'h00);
    gcmd(8'h0D);
    next_frame; next_frame;

    check_rows("8x16", 16, 0, 0, 0);
    check_window(0);
    // The change is drawn from the next frame; the window sees it at once.
    write_io(8'h68, 8'h06);
    check_window(1);
    next_frame; next_frame;
    check_rows("8x8", 16, 0, 1, 0);

    // Simple graphics: attribute bit 4 with MODE FF1 bit 0.
    put(6, 8'h9C, 8'h00, 8'hF1);
    put(7, 8'hF2, 8'h00, 8'hF1);
    write_io(8'h68, 8'h01);
    next_frame; next_frame;
    check_rows("8x8, simple graphics", 16, 0, 1, 1);
    write_io(8'h68, 8'h07);
    next_frame; next_frame;
    check_rows("8x16, simple graphics", 16, 0, 0, 1);

    // NP2kai bios18.c crtdata[2], "400-20": two blank lines above and below the glyph.
    gcmd(8'h4B); gpar(8'h13); gpar(8'h20); gpar(8'h9B);
    write_io(8'h70, 8'h1E); write_io(8'h72, 8'h11); write_io(8'h74, 8'h10);
    write_io(8'h68, 8'h06);
    next_frame; next_frame;
    check_rows("8x8, 20-line rows", 20, 2, 1, 1);

    // Real Xe10 port 0x68 extended writes 0x16/0x17 (docs/probes/LNX-XE10-P68EXT.TXT,
    // LNX-XE10-P68EXT2.TXT; Xe10 BIOS INT 18h AH=14h BANK7@0xFEB1A..0xFEB9C):
    // 0x16 selects 8x8 and 0x17 selects 8x16 for CG window + port 0xA9 ONLY, without
    // changing port 0x68 readback or live text scanout; other 0x10..0x1F and >=0x20 writes
    // are ignored; 0x06/0x07 update both display mode1[3] and CG font.
    gcmd(8'h4B); gpar(8'h0F); gpar(8'h20); gpar(8'h7B);
    write_io(8'h70, 8'h00); write_io(8'h72, 8'h0F); write_io(8'h74, 8'h10);
    put(6, 8'h9C, 8'h00, 8'hE1);
    put(7, 8'hF2, 8'h00, 8'hE1);
    write_io(8'h68, 8'h00); // SG off
    write_io(8'h68, 8'h07); // 8x16 display + CG
    next_frame; next_frame;
    check_p68_read(8'h18, "before W16");
    check_window(0);

    // W16: CG switches to 8x8 immediately, port 0x68 readback stays 0x18, display stays 8x16.
    write_io(8'h68, 8'h16);
    check_p68_read(8'h18, "after W16");
    check_window(1);
    next_frame; next_frame;
    check_rows("8x16 display under W16", 16, 0, 0, 0);

    // W10..W15, W18..W1D after W16: no-op on both mode1 and CG (CG stays 8x8).
    write_io(8'h68, 8'h10);
    check_p68_read(8'h18, "after W10");
    check_window(1);
    write_io(8'h68, 8'h11);
    write_io(8'h68, 8'h13);
    write_io(8'h68, 8'h15);
    write_io(8'h68, 8'h18);
    write_io(8'h68, 8'h1B);
    write_io(8'h68, 8'h1D);
    check_p68_read(8'h18, "after W11..W1D");
    check_window(1);

    // Unrelated 0x0x writes (KAC 0x0B/0x0A) do not disturb the 0x16 CG latch.
    write_io(8'h68, 8'h0B);
    check_p68_read(8'h98, "W0B under W16");
    check_window(1);
    write_io(8'h68, 8'h0A);
    check_p68_read(8'h18, "W0A under W16");
    check_window(1);

    // W17 restores CG to 8x16; W16 -> W07 also restores CG to 8x16.
    write_io(8'h68, 8'h17);
    check_p68_read(8'h18, "after W17");
    check_window(0);
    write_io(8'h68, 8'h16);
    check_window(1);
    write_io(8'h68, 8'h07);
    check_p68_read(8'h18, "after W07");
    check_window(0);

    // W06 -> W17: display stays 8x8 (p68=0x10), CG switches to 8x16; W10 keeps 8x16; W06 back to 8x8.
    write_io(8'h68, 8'h06);
    write_io(8'h68, 8'h17);
    check_p68_read(8'h10, "W06 then W17");
    check_window(0);
    next_frame; next_frame;
    check_rows("8x8 display under W06+W17", 16, 0, 1, 0);
    write_io(8'h68, 8'h10);
    check_p68_read(8'h10, "W10 after W06+W17");
    check_window(0);
    write_io(8'h68, 8'h06);
    check_window(1);
    write_io(8'h68, 8'h07);

    // Upper bits >=0x20 (0x26, 0x36, 0x46, 0x86, 0xF6) are ignored.
    write_io(8'h68, 8'h26);
    write_io(8'h68, 8'h36);
    write_io(8'h68, 8'h46);
    write_io(8'h68, 8'h86);
    write_io(8'h68, 8'hF6);
    check_p68_read(8'h18, "after W26..WF6");
    check_window(0);

    // Real Xe10 port 0x6A (MODE FF2) wren gating and extended commands
    // (docs/probes/LNX-XE10-P6AEXT.TXT, LNX-XE10-P6AQ20.TXT):
    // - 0x68/0x69 (mode2_256e, gdc_ff2_state[10]) IS gated by mode2_wren (0x06/0x07).
    // - 0x40/0x41 (mode2_textshift, gdc_ff2_state[6]) is NOT gated by mode2_wren.
    // - 0x80/0x81 does NOT alias mode2_textshift (gdc_ff2_state[6] unchanged).
    // - 0x44/0x45 (gated by mode2_wren): 0x45 makes 0x6A read 0xFF, 0x44 restores 0x00.
    // - 0x86/0x87 (gated by mode2_wren): 0x6A still reads 0x00.
    begin : chk_p6a_xe10
      reg [7:0] got6a;
      // 1) mode2_256e (0x68/0x69) gated by mode2_wren
      write_io(8'h6A, 8'h06);
      write_io(8'h6A, 8'h69);
      checks = checks + 1;
      if (gdc_ff2_state[10] !== 1'b0) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A 0x69 with wren=0 set mode2_256e");
      end
      write_io(8'h6A, 8'h07);
      write_io(8'h6A, 8'h69);
      checks = checks + 1;
      if (gdc_ff2_state[10] !== 1'b1) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A 0x69 with wren=1 did not set mode2_256e");
      end
      write_io(8'h6A, 8'h06);
      write_io(8'h6A, 8'h68);
      checks = checks + 1;
      if (gdc_ff2_state[10] !== 1'b1) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A 0x68 with wren=0 cleared mode2_256e");
      end
      write_io(8'h6A, 8'h07);
      write_io(8'h6A, 8'h68);
      checks = checks + 1;
      if (gdc_ff2_state[10] !== 1'b0) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A 0x68 with wren=1 did not clear mode2_256e");
      end
      write_io(8'h6A, 8'h06);

      // 2) 0x40/0x41 ungated; 0x80/0x81 does NOT alias mode2_textshift (gdc_ff2_state[6])
      write_io(8'h6A, 8'h41);
      checks = checks + 1;
      if (gdc_ff2_state[6] !== 1'b1) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A 0x41 with wren=0 did not set mode2_textshift");
      end
      write_io(8'h6A, 8'h80);
      checks = checks + 1;
      if (gdc_ff2_state[6] !== 1'b1) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A 0x80 with wren=0 cleared mode2_textshift");
      end
      write_io(8'h6A, 8'h07);
      write_io(8'h6A, 8'h80);
      checks = checks + 1;
      if (gdc_ff2_state[6] !== 1'b1) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A 0x80 with wren=1 cleared mode2_textshift");
      end
      write_io(8'h6A, 8'h06);
      write_io(8'h6A, 8'h40);
      checks = checks + 1;
      if (gdc_ff2_state[6] !== 1'b0) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A 0x40 with wren=0 did not clear mode2_textshift");
      end
      write_io(8'h6A, 8'h81);
      checks = checks + 1;
      if (gdc_ff2_state[6] !== 1'b0) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A 0x81 with wren=0 set mode2_textshift");
      end
      write_io(8'h6A, 8'h07);
      write_io(8'h6A, 8'h81);
      checks = checks + 1;
      if (gdc_ff2_state[6] !== 1'b0) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A 0x81 with wren=1 set mode2_textshift");
      end
      write_io(8'h6A, 8'h80);
      write_io(8'h6A, 8'h06);

      // 3) 0x44/0x45 gated by mode2_wren: 0x45 makes 0x6A read 0xFF, 0x44 restores 0x00;
      //    0x86/0x87 keeps 0x6A reading 0x00.
      write_io(8'h6A, 8'h45);
      @(negedge clk_sys); io_addr = 8'h6A; io_rd = 1; #1 got6a = io_dout; @(negedge clk_sys); io_rd = 0;
      checks = checks + 1;
      if (got6a !== 8'h00) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A read after 0x45 (wren=0): got %02x, want 00", got6a);
      end
      write_io(8'h6A, 8'h07);
      write_io(8'h6A, 8'h45);
      @(negedge clk_sys); io_addr = 8'h6A; io_rd = 1; #1 got6a = io_dout; @(negedge clk_sys); io_rd = 0;
      checks = checks + 1;
      if (got6a !== 8'hFF) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A read after 0x45 (wren=1): got %02x, want FF", got6a);
      end
      write_io(8'h6A, 8'h06);
      write_io(8'h6A, 8'h44);
      @(negedge clk_sys); io_addr = 8'h6A; io_rd = 1; #1 got6a = io_dout; @(negedge clk_sys); io_rd = 0;
      checks = checks + 1;
      if (got6a !== 8'hFF) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A read after 0x44 (wren=0): got %02x, want FF", got6a);
      end
      write_io(8'h6A, 8'h07);
      write_io(8'h6A, 8'h44);
      @(negedge clk_sys); io_addr = 8'h6A; io_rd = 1; #1 got6a = io_dout; @(negedge clk_sys); io_rd = 0;
      checks = checks + 1;
      if (got6a !== 8'h00) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A read after 0x44 (wren=1): got %02x, want 00", got6a);
      end
      write_io(8'h6A, 8'h87);
      @(negedge clk_sys); io_addr = 8'h6A; io_rd = 1; #1 got6a = io_dout; @(negedge clk_sys); io_rd = 0;
      checks = checks + 1;
      if (got6a !== 8'h00) begin
        errors = errors + 1;
        $display("MISMATCH 0x6A read after 0x87 (wren=1): got %02x, want 00", got6a);
      end
      write_io(8'h6A, 8'h86);
      write_io(8'h6A, 8'h06);
    end

    // ==== VERDICT ====
    $display("NOTE text_font8: %0d checks, %0d mismatch(es)", checks, errors);
    if (errors == 0) begin
      $display("TB_PC9821_TEXT_FONT8: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_TEXT_FONT8: FAIL (%0d mismatches)", errors);
  end

  initial begin
    #500_000_000;
    $fatal(1, "TB_PC9821_TEXT_FONT8: TIMEOUT");
  end

endmodule
