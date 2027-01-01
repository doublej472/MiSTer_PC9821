`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GDC_TEXT:
// The text GDC's character-generator paths: user CG RAM and the ANK fetch through the CG window including the row bit, the code register packing, and the tile/colour registers as readback. It also renders JIS kanji from the pack's FONT.ROM copy as a two-cell pair (left half then right half) at the dump's own address 0x1800 + (ku-0x21)*0xC00 + (ten-0x20)*0x20, with a spread of glyphs from the symbol, kana, level-1 and level-2 rows checked byte for byte against the dump, the pair's second cell drawing its half with no code of its own, and a pair never crossing a line. The GRCG's own mode/tile registers are no longer latched here (pc9821_grcg owns them and their four-plane write path, asserted by tb_pc9821_grcg.sv); what this bench still pins is the port-level fact that 0x7C/0x7E read 0xFF. No assertion here can see a colour swap in the pixel path. It also pins the port 0xA9 read answering the glyph byte of the code the guest just wrote rather than the previous code's asynchronous SDRAM block (the stale-glyph bug a driver's glyph loop hit). It also pins the CODE plane's 12-bit word index: with a display start (PRAM screen 0) of 0x1000 words - further than any word the boot configuration's 80x25 screen reaches - a plane holding one 2-byte code in every word and 0xE1 in every attribute byte must still fetch the code and draw the glyph, where a 13-bit code index reads the ATTRIBUTE plane as the code and the whole screen draws blank. It also pins the port-0xA4 display-page flip as an IMMEDIATE page-select: a write reaches the scan page on the next clk_sys wherever in the frame it lands - early on the last line, in the last dots before frame_end, and mid active region - because 0xA4 is a page-select mux outside the GDC (MAME/NP2kai/QEMU all apply it at the write, and the real-machine probe shows the tear), reversing an earlier frame-boundary latch. The machine-reset seed is pinned on this same record: pc9821_system re-seeds it from the iobus's reset-seed one-shot (one event for both configuration stores), and because pc9821_cg's own reset is clamped for the whole machine-reset window the walk must NOT be reset-held - a strobe landing INSIDE that window restores all 38 configuration bytes (the 14-byte record first, then the mirror's 24) within 40 clk_sys, so the record is whole before the CPU can leave its own reset and read the ITF's 0xFC681 marker, and then clears the ITF's saved-table length (store 0x400/0x401), quiet within 42 (FAIL-FIRST: with the walk under `!rst_n_sys` the strobe is swallowed and the corrupt record survives the reset). It also pins the DIP PORT MIRROR at CG store 0x40..0x5B (code 0x0156), the 24 bytes BANK4@0xFC42D copies into the software-DIP ports during POST: bank A must sit at 0x50..0x5B and bank B at 0x40..0x4B - the swap the BANK3@0x2322 accessor helper encodes - each byte the machine DIP image of its row (bank A docs/probes/PORTS.TXT:258 (841E 7C 851E 02 861E 76 871E 3E) except the 0x851E cell, which holds port 0x31's image E3 as the firmware's own writers compose it (BANK4@0x4839-0x4849), bank B the BANK4@0x4818 factory table), and every byte the ITF's odd-parity verify examines must satisfy it (FAIL-FIRST: the unseeded mirror is 24 even-parity zeroes, which that verify rejects at once); the same one restore walk re-seeds the mirror too, record first and whole within 40 clk_sys. With MODE FF1 bit 0 set, an ANK cell whose attribute has bit 4 draws its code as NP2kai's simple-graphics 2x4 block pattern (maketext.c's TXTATR_BG arm, font.c font_setchargraph, the NEC 0xF2 patch included) instead of the ANK glyph, and with bit 0 clear the same attribute bit is the vertical line again. A two-byte code outside FONT.ROM's grid draws BLANK, as both references' zero slot does (NP2kai font/fontv98.c and QEMU pc98-vga.c kanji_copy load only columns ten 0x20-0x7F of rows ku 0x21-0x7C): every cell 0x0120 (ten 0x01, the code three Zain Soft floppy games clear the text plane with under attribute 0xE1) and every cell 0x0421 draws nothing on all 16 rasters where the dump-offset arithmetic wrapped them onto the glyphs of ku 0x42 ten 0x41 and ku 0x43 ten 0x44, and such a code still consumes its right cell as a blank pair (NP2kai maketext.c kanji2nd), so an 'A' there is not drawn and a kanji after two blank pairs still draws both halves (FAIL-FIRST: the pre-fix scanout drew the wrapped glyph in every cell). It also renders the ver0.78 half-width rows (ku 0x29-0x2B): NP2kai draws those as a SINGLE cell, the grid slot's left half with no pair consumption (vram/maketext.c:280-296 leaves kanji2nd clear for kc 0x09-0x0B), checked raster for raster against FONT.ROM[0x7C20]'s own 'A' and against a tagged asymmetric glyph so a pair-consuming fix cannot pass (FAIL-FIRST: the pre-fix scanout drew nothing there).

module tb_pc9821_gdc_text;
  reg clk_sys = 0;
  always #5 clk_sys = ~clk_sys;
  wire clk_vid = clk_sys;
  reg pixel_ce = 1;
  reg rst_n_sys = 0, rst_n_vid = 0;
  reg io_wr = 0;
  reg io_rd = 0;
  reg [7:0] io_addr = 0, io_din = 0;
  wire gfx_access_page;
  wire [15:0] gfx_line_addr;
  wire gfx_walk_page;
  wire [7:0] io_dout;
  reg [13:0] tram_cpu_addr = 0;
  reg [7:0] tram_cpu_din = 0;
  reg tram_cpu_we = 0;
  wire [7:0] tram_cpu_dout;
  reg  [5:0] cg_win_byte_sel = 0;
  reg  cg_win_rd = 0;
  wire [7:0] cg_win_dout;
  reg  [7:0] cg_win_din = 0;
  reg  cg_win_we = 0;
  wire [18:0] font_req_addr;
  wire font_req;
  reg  font_word_valid = 0;
  reg  [31:0] font_word_data = 0;
  reg [17:0] font_ld_addr = 0;
  reg [15:0] font_ld_data = 0;
  reg font_ld_we = 0;
  wire vsync_active, disp_on;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire       cfg_seed_reload = 1'b0;
  wire gfx_disp;
  wire vsync_irq_arm, vsync_irq;
  wire vsync_edge;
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
  wire [7:0]  r_out = text_opaque ? {text_colour[11:8], text_colour[11:8]} : 8'h00;
  wire [7:0]  g_out = text_opaque ? {text_colour[7:4],  text_colour[7:4]}  : 8'h00;
  wire [7:0]  b_out = text_opaque ? {text_colour[3:0],  text_colour[3:0]}  : 8'h00;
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
  wire gfx_egc_gate;

  integer irq_pulses = 0;
  reg [23:0] rgb_rd = 24'h0;
  reg [9:0] pulse_vline = 10'd0, irq_vline = 10'd0;
  reg       in_vsync_d = 1'b0;
  reg       vsync_irq_q = 1'b0;
  wire      vsync_irq_rise = vsync_irq & ~vsync_irq_q;
  always @(posedge clk_sys) begin
    in_vsync_d <= vsync_active;
    vsync_irq_q <= vsync_irq;
    if (vsync_active && !in_vsync_d) pulse_vline <= o_vline;
    if (vsync_irq_rise) irq_vline <= o_vline;
  end
  always @(posedge clk_sys) begin
    if (vsync_irq_rise) irq_pulses = irq_pulses + 1;
  end

  assign vsync_irq_arm = io_wr && (io_addr == 8'h64);

  wire [15:0] dbg_sad;
  wire  [7:0] dbg_pitch;
  wire        dbg_col40, dbg_disp;
  wire [15:0] dbg_wk_skips;

  // ==== DUT ====
  wire cg_rd_hold, cg_win_byte_hold;
  wire gfx_odd_line;
  reg [2:0] boot_order_sel = 3'd0;

  pc9821_gdc_text_dut dut (.*);

  integer i, errors = 0;
  reg [7:0] value;

  localparam integer NSPREAD = 8;
  reg [7:0]    sp_ku    [0:NSPREAD-1];
  reg [7:0]    sp_ten   [0:NSPREAD-1];
  reg [255:0]  sp_glyph [0:NSPREAD-1];
  initial begin : sp_init
    sp_ku[0] = 8'h22; sp_ten[0] = 8'h21;
    sp_glyph[0] = 256'h000080c0e0f0f8fcfefcf8f0e0c080000000000103070f1f3f1f0f0703010000;
    sp_ku[1] = 8'h24; sp_ten[1] = 8'h22;
    sp_glyph[1] = 256'h00e01804828242424cf0008070080000000018262111120a0702020f11010200;
    sp_ku[2] = 8'h26; sp_ten[2] = 8'h21;
    sp_glyph[2] = 256'h00000e040408f81010202040408080000000381010080f040402020101000000;
    sp_ku[3] = 8'h30; sp_ten[3] = 8'h21;
    sp_glyph[3] = 256'hff202020fe2222222222fe202020fe007f0202023f22222222223f0202023f00;
    sp_ku[4] = 8'h4f; sp_ten[4] = 8'h21;
    sp_glyph[4] = 256'hff2020ff20fe22fe22fe20ff2020ff20432c1017107302132243102740027f02;
    sp_ku[5] = 8'h50; sp_ten[5] = 8'h26;
    sp_glyph[5] = 256'h0000000000202040408000000000000000000000000000000000010200000000;
    sp_ku[6] = 8'h70; sp_ten[6] = 8'h21;
    sp_glyph[6] = 256'h018244442869555592929610ff10101043404058464545454850494845447c00;
    sp_ku[7] = 8'h7c; sp_ten[7] = 8'h22;
    sp_glyph[7] = 256'h0182824444442828281010101010103001780e082a49087f08083e0041221408;
  end
  // ==== STIMULUS ====

  task automatic fail(input [8*80-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask
  integer active_dots, sync_dots, lit_dots;
  integer lit_l, lit_r;
  reg [9:0] held_hdot;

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
    integer guard;
    begin
      @(negedge clk_sys);
      io_addr = portnum;
      guard = 0;
      while ((portnum == 8'hA9) && cg_rd_hold && guard < 64) begin
        @(negedge clk_sys);
        guard = guard + 1;
      end
      #1 data = io_dout;
      @(negedge clk_sys);
    end
  endtask

  // Read any byte of CG user RAM (0x000..0x1FFF) purely via public 0xA1/0xA3/0xA5/0xA9 ports.
  task automatic read_cg_ram(input [12:0] addr, output [7:0] data);
    begin
      write_io(8'hA1, {1'b0, addr[12:6]});
      write_io(8'hA3, {7'h2B, addr[5]});
      write_io(8'hA5, {2'b00, ~addr[4], 1'b0, addr[3:0]});
      read_io(8'hA9, data);
    end
  endtask

  task automatic write_tram(input [13:0] addr, input [7:0] data);
    begin
      @(negedge clk_sys);
      tram_cpu_addr = addr;
      tram_cpu_din = data;
      tram_cpu_we = 1;
      @(negedge clk_sys);
      tram_cpu_we = 0;
    end
  endtask

  task automatic write_font(input [17:0] addr, input [15:0] data);
    begin
      @(negedge clk_sys);
      font_ld_addr = addr;
      font_ld_data = data;
      font_ld_we = 1;
      @(negedge clk_sys);
      font_ld_we = 0;
    end
  endtask

  reg [31:0] fmem [0:131071];
  reg        fmem_busy = 0;
  reg  [2:0] fmem_idx  = 0;
  reg [18:0] fmem_base = 0;
  reg        fmem_go   = 0;
  always @(posedge clk_sys) begin
    font_word_valid <= 1'b0;
    if (!fmem_busy) begin
      if (font_req && !fmem_go) begin
        fmem_go   <= 1'b1;
        fmem_base <= font_req_addr;
        fmem_idx  <= 3'd0;
      end else if (fmem_go) begin
        fmem_go   <= 1'b0;
        fmem_busy <= 1'b1;
      end
    end else begin
      font_word_valid <= 1'b1;
      font_word_data  <= fmem[{fmem_base[18:2]} + fmem_idx];
      fmem_idx        <= fmem_idx + 3'd1;
      if (fmem_idx == 3'd7) fmem_busy <= 1'b0;
    end
  end

  task automatic load_jis_glyph(input [7:0] ku, input [7:0] ten, input [255:0] g);
    integer k;
    reg [18:0] base;
    begin
      base = 19'h1800 + (ku - 8'h21) * 19'hC00 + (ten - 8'h20) * 19'h20;
      for (k = 0; k < 8; k = k + 1)
        fmem[base[18:2] + k[18:0]] =
          {g[(k*4+3)*8 +: 8], g[(k*4+2)*8 +: 8], g[(k*4+1)*8 +: 8], g[(k*4+0)*8 +: 8]};
    end
  endtask

  task automatic fill_jis_plane(input [7:0] ku, input [7:0] ten,
                                input [7:0] second_lo, input [7:0] second_hi);
    integer k;
    begin
      for (k = 0; k < 16'h1000; k = k + 1) begin
        if (!k[0]) begin
          write_tram(k[13:0]*14'd2,           ku - 8'h20);
          write_tram(k[13:0]*14'd2 + 14'd1,   ten);
        end else begin
          write_tram(k[13:0]*14'd2,           second_lo);
          write_tram(k[13:0]*14'd2 + 14'd1,   second_hi);
        end
        write_tram(14'h2000 + k[13:0]*14'd2, 8'hE1);
      end
    end
  endtask

  task automatic sample_pair(input [3:0] raster, output [7:0] obs_a, output [7:0] obs_b);
    integer k;
    begin
      while (o_vline != {6'd0, raster}) @(negedge clk_sys);
      obs_a = 8'h00;
      obs_b = 8'h00;
      for (k = 0; k < 16; k = k + 1) begin
        while (o_hdot != k[9:0]) @(negedge clk_sys);
        if (k < 8) obs_a[7-k]   = (r_out != 0 || g_out != 0 || b_out != 0);
        else       obs_b[7-(k-8)] = (r_out != 0 || g_out != 0 || b_out != 0);
      end
    end
  endtask

  task automatic sample_pair_row(input [4:0] row, input [3:0] raster,
                                 output [7:0] obs_a, output [7:0] obs_b);
    integer k;
    begin
      while (o_vline != {row, raster}) @(negedge clk_sys);
      obs_a = 8'h00;
      obs_b = 8'h00;
      for (k = 0; k < 16; k = k + 1) begin
        while (o_hdot != k[9:0]) @(negedge clk_sys);
        if (k < 8) obs_a[7-k]   = (r_out != 0 || g_out != 0 || b_out != 0);
        else       obs_b[7-(k-8)] = (r_out != 0 || g_out != 0 || b_out != 0);
      end
    end
  endtask

  task automatic sample_col40_row(input [4:0] row, input [3:0] raster, output [7:0] obs);
    integer k;
    begin
      while (o_vline != {row, raster}) @(negedge clk_sys);
      obs = 8'h00;
      for (k = 0; k < 8; k = k + 1) begin
        while (o_hdot != (2*k)) @(negedge clk_sys);
        obs[7-k] = (r_out != 0 || g_out != 0 || b_out != 0);
      end
    end
  endtask

  task automatic next_frame;
    begin
      while (o_frame_end) @(negedge clk_sys);
      while (!o_frame_end) @(negedge clk_sys);
    end
  endtask

  // NP2kai font/font.c:39 font_setchargraph, the 8x16 bank at fontrom 0x81000 (glyph byte MSB =
  // leftmost dot): row r of code c.
  function automatic [7:0] sg_ref(input [7:0] c, input [3:0] r);
    begin
      sg_ref = (c[r[3:2]] ? 8'hF0 : 8'h00) | (c[{1'b1, r[3:2]}] ? 8'h0F : 8'h00);
      if (c == 8'hF2 && r < 4'd2) sg_ref = 8'h00;
    end
  endfunction

  task automatic spin_one_frame;
    begin
      next_frame();
    end
  endtask

  integer frame_ends = 0;
  always @(posedge clk_sys) if (rst_n_sys && o_frame_end) frame_ends <= frame_ends + 1;
  reg [7:0] cg_rec_powerup [0:13];
  // Capture-rows, not this RTL's own image: bank A is docs/probes/PORTS.TXT:258 (841E 7C 851E 02
  // 861E 76 871E 3E ...), bank B the firmware's factory table (BANK4@0x4818:
  reg [7:0] mir_a [0:11];
  reg [7:0] mir_b [0:11];
  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk_sys);
    @(negedge clk_sys);
    rst_n_sys = 1;
    rst_n_vid = 1;
    for (i = 0; i < 14; i = i + 1) read_cg_ram(13'h810 + i[12:0], cg_rec_powerup[i]);

    // ---- the DIP PORT MIRROR at CG store 0x40..0x5B: the POWER-UP image BANK4@0xFC42D copies these
    // 24 bytes INTO the software-DIP ports during POST (bank A from 0x50..0x5B, bank B from
    // 0x40..0x4B, through the CG window at code 0x0156), and BANK4@0xFC824 re-syncs them from the
    // ports on the repair path. SETUP's accessors BANK3@0x21ED-0x2321, helper BANK3@0x2322: bank A at
    // 0x50+index, bank B at 0x40+index. The ITF's repair is BANK4@0xFC7B2, its SET THE SOFTWARE
    // DIP-SWITCH screen BANK4@0xFC8DE.
    mir_a[0]  = 8'h7C; mir_a[1]  = 8'hE3; mir_a[2]  = 8'h76; mir_a[3]  = 8'h3E;
    mir_a[4]  = 8'h7C; mir_a[5]  = 8'h7F; mir_a[6]  = 8'hFF; mir_a[7]  = 8'hBF;
    mir_a[8]  = 8'h7F; mir_a[9]  = 8'h7F; mir_a[10] = 8'h49; mir_a[11] = 8'h98;
    mir_b[0] = 8'h8F;
    for (i = 1; i < 12; i = i + 1) mir_b[i] = 8'h80;
    begin : mir_powerup_checks
      integer b, wrong, bad;
      reg [7:0] ma [0:11];
      reg [7:0] mb [0:11];
      wrong = 0;
      for (b = 0; b < 12; b = b + 1) begin
        read_cg_ram(13'h050 + b[12:0], ma[b]);
        read_cg_ram(13'h040 + b[12:0], mb[b]);
        if (ma[b] !== mir_a[b]) wrong = wrong + 1;
        if (mb[b] !== mir_b[b]) wrong = wrong + 1;
      end
      if (wrong != 0) begin
        $display("FAIL the DIP mirror is not the machine DIP image (%0d of 24 bytes differ; bank A belongs at 0x50..0x5B, bank B at 0x40..0x4B)", wrong);
        errors = errors + 1;
      end
      // (2) The verifier's own predicate over the bytes the FC42D copy would hand the ports: odd
      // parity on bank A 0,2,3,4,7..11 and bank B 0..9, and the 0x89^0x8A XOR pair odd
      // (BANK4@0xFC6C3-0xFC726).
      bad = 0;
      for (b = 0; b < 12; b = b + 1) begin
        if (b != 1 && b != 5 && b != 6)
          if ((^ma[b]) !== 1'b1) bad = bad + 1;
        if (b < 10)
          if ((^mb[b]) !== 1'b1) bad = bad + 1;
      end
      if ((^(ma[5] ^ ma[6])) !== 1'b1)
        bad = bad + 1;
      if (bad != 0) begin
        $display("FAIL %0d DIP-mirror byte(s) fail the ITF's own odd-parity verify", bad);
        errors = errors + 1;
      end else
        $display("  DIP mirror: 24 image bytes, 0 of 20 examined fail the ITF's odd-parity verify");
    end

    for (i = 0; i < 8; i = i + 1)
      write_font(11'h208 + i[10:0], 16'hFFFF);

    write_tram(14'h0000, 8'h41);
    write_tram(14'h0001, 8'h00);
    write_tram(14'h2000, 8'hE1);

    write_io(8'h62, 8'h0D);
    io_addr = 8'h68;
    #1;
    // The Xe10 reads 0x18 here (bit 7 clear) with the display on: docs/probes/XE10CFG-XE10-CFGWR.TXT
    // `MODE68 before/after-0C 18 18`.
    if (io_dout !== 8'h18) begin
      $display("FAIL GDC mode read %02x", io_dout);
      errors = errors + 1;
    end
    // KAC (0x68 <- 0B) reads at bit 7, bit 5 stays clear: docs/probes/KIT14-XE10-FF1C.TXT:33 `W0B p68=98`, :35
    // `W0A p68=18`.
    write_io(8'h68, 8'h0B);
    io_addr = 8'h68;
    #1;
    if (io_dout !== 8'h98) begin
      $display("FAIL GDC mode read after 0B %02x, want 98", io_dout);
      errors = errors + 1;
    end
    write_io(8'h68, 8'h0A);
    io_addr = 8'h68;
    #1;
    if (io_dout !== 8'h18) begin
      $display("FAIL GDC mode read after 0A %02x, want 18", io_dout);
      errors = errors + 1;
    end

    // ReC98/master.lib palette_show():
    write_io(8'h6A, 8'h01);
    write_io(8'hA8, 8'h03);
    write_io(8'hAA, 8'h02);
    write_io(8'hAC, 8'h04);
    write_io(8'hAE, 8'h06);
    io_addr = 8'hAA;
    #1;
    if (io_dout !== 8'h02) begin
      $display("FAIL analogue green read %02x", io_dout);
      errors = errors + 1;
    end
    io_addr = 8'hAC;
    #1;
    if (io_dout !== 8'h04) begin
      $display("FAIL analogue red read %02x", io_dout);
      errors = errors + 1;
    end
    @(negedge clk_sys);
    io_addr = 8'hAA;
    #1;
    rgb_rd[7:0] = io_dout;
    io_addr = 8'hAC;
    #1;
    rgb_rd[15:8] = io_dout;
    io_addr = 8'hAE;
    #1;
    rgb_rd[23:16] = io_dout;
    if (rgb_rd !== 24'h060402) begin
      $display("FAIL analogue RGB order {B,R,G}=%06x, expected 060402", rgb_rd);
      errors = errors + 1;
    end

    @(negedge clk_sys);
    pixel_ce = 0;
    held_hdot = o_hdot;
    repeat (8) @(posedge clk_sys);
    if (o_hdot !== held_hdot) begin
      $display("FAIL pixel CE hold %0d -> %0d", held_hdot, o_hdot);
      errors = errors + 1;
    end
    @(negedge clk_sys);
    pixel_ce = 1;

    io_addr = 8'hA0;
    wait (vsync_active);
    #1;
    if (!io_dout[5] || !io_dout[2]) begin
      $display("FAIL GDC2 active status %02x", io_dout);
      errors = errors + 1;
    end
    wait (!vsync_active);
    #1;
    if (io_dout[5] || !io_dout[2]) begin
      $display("FAIL GDC2 inactive status %02x", io_dout);
      errors = errors + 1;
    end

    // Port 0x64 arms the one-shot VSYNC IRQ latch (NP2kai gdc_o64; ReC98's INT 0Ah handler rearms it
    // after the PIC EOI).
    wait (vsync_active);
    wait (!vsync_active);
    wait (vsync_active);
    wait (!vsync_active);
    if (irq_pulses != 0) begin
      $display("FAIL unarmed VSYNC IRQ count %0d", irq_pulses);
      errors = errors + 1;
    end
    write_io(8'h64, 8'h00);
    wait (vsync_active);
    wait (!vsync_active);
    if (irq_pulses != 1) begin
      $display("FAIL armed VSYNC IRQ count %0d", irq_pulses);
      errors = errors + 1;
    end
    write_io(8'h64, 8'hFF);
    wait (vsync_active);
    wait (!vsync_active);
    if (irq_pulses != 2) begin
      $display("FAIL rearmed VSYNC IRQ count %0d", irq_pulses);
      errors = errors + 1;
    end

    // MAME upd7220.cpp:347-358 raises VSYNC at y = vbp + al + vfp; the pulse is `vs` = 8 lines of 440
    // (docs/probes/GDC.TXT 2M-sample histogram, 1.735 %). That refutes NP2kai's 40-line blank-wide status. IRQ2
    // rises at the pulse's end, about 100 ARTIC ticks (8 lines) after it starts:
    // docs/probes/KIT14-XE10-VSYNC3.TXT:33 `X VSYNC3 VH d=0 pre=000000 n=010101 del=5443,5443,5443 r1=5342,5343,5344`
    if (pulse_vline !== 10'd407 || irq_vline < 10'd415 || irq_vline > 10'd416) begin
      $display("FAIL VSYNC phase: pulse rose on vline %0d (want 407), IRQ on vline %0d (want 415-416)",
               pulse_vline, irq_vline);
      errors = errors + 1;
    end else
      $display("  vsync phase: pulse vline=%0d, armed IRQ vline=%0d (the sync pulse's end)",
               pulse_vline, irq_vline);

    // NP2kai drives one display flag per chip from one command space: io/gdc.c:268 picks
    // gdcs.textdisp for the master and gdcs.grphdisp for the slave, and io/gdc.c:298-310 sets or
    // clears whichever it picked from the same command bytes (io/gdc_cmd.h:
    if (gfx_disp !== 1'b0) fail("graphics display was ON at reset");
    write_io(8'hA2, 8'h0D);
    if (gfx_disp !== 1'b1) fail("GDC2 0x0D (START) did not enable graphics display");
    write_io(8'hA2, 8'h0C);
    if (gfx_disp !== 1'b0) fail("GDC2 0x0C (STOP) did not disable graphics display");
    write_io(8'hA2, 8'h6B);
    if (gfx_disp !== 1'b1) fail("GDC2 0x6B (BCTRL on) did not enable graphics display");
    write_io(8'hA2, 8'h05);
    if (gfx_disp !== 1'b0) fail("GDC2 0x05 (BCTRL off) did not disable graphics display");
    write_io(8'hA2, 8'h0F);
    if (gfx_disp !== 1'b1) fail("GDC2 0x0F (SYNC on) did not enable graphics display");
    write_io(8'hA2, 8'h0E);
    if (gfx_disp !== 1'b0) fail("GDC2 0x0E (SYNC off) did not disable graphics display");
    write_io(8'hA2, 8'h70);
    if (gfx_disp !== 1'b0) fail("GDC2 SCROLL 0x70 changed the display enable");
    write_io(8'hA2, 8'h0D);
    if (gfx_disp !== 1'b1) fail("GDC2 START did not stay enabled across a SCROLL");
    write_io(8'hA2, 8'h70);
    if (gfx_disp !== 1'b1) fail("GDC2 SCROLL 0x70 cleared an enabled display");
    write_io(8'hA2, 8'h0C);
    if (gfx_disp !== 1'b0) fail("GDC2 STOP did not clear the display again");

    wait (frame_ends >= 1);
    wait (o_hdot == 0 && o_vline == 0);

    active_dots = 0;
    sync_dots = 0;
    for (i = 0; i < 848; i = i + 1) begin
      @(negedge clk_sys);
      if (de_out) active_dots = active_dots + 1;
      if (!hs_out) sync_dots = sync_dots + 1;
    end
    // hsync = 8 x (hs + 1) dots, the uPD7220's field map (MAME upd7220.cpp:1243 `m_hs = (m_pr[3] &
    // 0x1f) + 1`)
    if (active_dots != 640 || sync_dots != 64) begin
      $display("FAIL line geometry active=%0d hsync=%0d", active_dots, sync_dots);
      errors = errors + 1;
    end

    wait (frame_ends >= 2);
    wait (o_hdot == 0 && o_vline == 0);
    lit_dots = 0;
    for (i = 0; i < 8; i = i + 1) begin
      @(negedge clk_sys);
      if (r_out != 0 || g_out != 0 || b_out != 0) lit_dots = lit_dots + 1;
    end
    if (!disp_on || lit_dots != 8) begin
      $display("FAIL text pixel display=%b lit=%0d rgb=%02x%02x%02x",
               disp_on, lit_dots, r_out, g_out, b_out);
      errors = errors + 1;
    end

    write_io(8'hA1, 8'h00);
    write_io(8'hA3, 8'h41);
    write_io(8'hA5, 8'h00);
    read_io(8'hA9, value);
    if (value !== 8'hFF) fail("CG window ANK read, glyph 'A' row 0");
    write_io(8'hA5, 8'h0F);
    read_io(8'hA9, value);
    if (value !== 8'hFF) fail("CG window ANK read, row 15");

    write_io(8'hA5, 8'h10);
    read_io(8'hA9, value);
    if (value !== 8'h00) fail("CG window ANK read with row bit 4 set");

    // The writable user CG area is selected by the code's LOW byte being 0x56 or 0x57 (NP2kai
    // cgrom_oa9 gates the write with 0x007E).
    write_io(8'hA1, 8'h10);
    write_io(8'hA3, 8'h56);
    write_io(8'hA5, 8'h03);
    write_io(8'hA9, 8'h5A);
    read_io(8'hA9, value);
    if (value !== 8'h5A) fail("user CG RAM write/read");
    begin : cg_code_rb
      reg [7:0] chi, clo;
      read_io(8'hA1, chi);
      read_io(8'hA3, clo);
      if ({chi, clo} !== 16'h1056) fail("CG code register packing (A1 high, A3 low)");
    end

    write_io(8'hA5, 8'h23);
    read_io(8'hA9, value);
    if (value === 8'h5A) fail("CG RAM left/right half aliased");
    write_io(8'hA5, 8'h03);
    read_io(8'hA9, value);
    if (value !== 8'h5A) fail("CG RAM lost the written byte after a half switch");

    write_io(8'hA1, 8'h11);
    write_io(8'hA3, 8'h56);
    write_io(8'hA5, 8'h03);
    read_io(8'hA9, value);
    if (value === 8'h5A) fail("user CG pages alias (page 0x11 sees page 0x10's byte)");
    write_io(8'hA9, 8'h3C);
    read_io(8'hA9, value);
    if (value !== 8'h3C) fail("user CG page 0x11 write/read");
    write_io(8'hA1, 8'h10);
    write_io(8'hA3, 8'h56);
    write_io(8'hA5, 8'h03);
    read_io(8'hA9, value);
    if (value !== 8'h5A) fail("page 0x10 lost its byte after writing page 0x11");

    write_io(8'hA1, 8'h00);
    write_io(8'hA3, 8'h56);
    write_io(8'hA5, 8'h00);
    read_io(8'hA9, value);
    if (value === 8'h5A) fail("a one-byte code 0x0056 read back user CG data");

    write_io(8'hA1, 8'h29);
    write_io(8'hA3, 8'h56);
    write_io(8'hA5, 8'h03);
    write_io(8'hA9, 8'hA5);
    write_io(8'hA3, 8'h41);
    write_io(8'hA5, 8'h03);
    read_io(8'hA9, value);
    if (value === 8'hA5) fail("0xA9 read applied the user-CG gate to a non-gaiji code");

    begin : cg_rec_restore_chk
      reg [7:0] rec_expected [0:13];
      reg [7:0] v;
      integer r, wrong;
      for (r = 0; r < 14; r = r + 1)
        read_cg_ram(13'h810 + r[12:0], rec_expected[r]);
      if (rec_expected[8] !== 8'hAA || rec_expected[9] !== 8'h55)
        fail("the power-up CG record is not the dump image (rows 8/9 != AA/55)");
      write_io(8'hA1, 8'h20);
      write_io(8'hA3, 8'h56);
      write_io(8'hA5, 8'h08);
      write_io(8'hA9, 8'h3C);
      write_io(8'hA5, 8'h00);
      write_io(8'hA9, 8'h77);
      read_cg_ram(13'h818, v);
      if (v === rec_expected[8])
        fail("the CG record never moved: the restore test is vacuous");

      cg_record_restore = 1'b1;
      repeat (2) @(posedge clk_sys);
      cg_record_restore = 1'b0;
      repeat (40) @(posedge clk_sys);
      wrong = 0;
      for (r = 0; r < 14; r = r + 1) begin
        read_cg_ram(13'h810 + r[12:0], v);
        if (v !== rec_expected[r]) wrong = wrong + 1;
      end
      if (wrong != 0) begin
        $display("FAIL the reset seed did not restore the CG record (%0d of 14 bytes differ)", wrong);
        errors = errors + 1;
      end
      write_io(8'hA1, 8'h20);
      write_io(8'hA3, 8'h56);
      write_io(8'hA5, 8'h08);
      read_io(8'hA9, value);
      if (value !== 8'hAA)
        fail("the reset seed: the CG record's 0xA9 read lost the marker high byte");
    end

    begin : mir_restore_chk
      integer b, wrong;
      reg [7:0] v, v0, v1;
      // Also corrupt record byte 8 and ITF saved-table length 0x400..0x401 so restore order & clearing are non-vacuous.
      write_io(8'hA1, 8'h20); write_io(8'hA3, 8'h56); write_io(8'hA5, 8'h08); write_io(8'hA9, 8'h3C);
      write_io(8'hA1, 8'h10); write_io(8'hA3, 8'h56);
      write_io(8'hA5, 8'h20); write_io(8'hA9, 8'h55);
      write_io(8'hA5, 8'h21); write_io(8'hA9, 8'hAA);
      write_io(8'hA1, 8'h01);
      write_io(8'hA3, 8'h56);
      write_io(8'hA5, 8'h01);
      write_io(8'hA9, 8'h00);
      write_io(8'hA5, 8'h20);
      write_io(8'hA9, 8'h00);
      read_cg_ram(13'h051, v0);
      read_cg_ram(13'h040, v1);
      if (v0 === mir_a[1] && v1 === mir_b[0])
        fail("the DIP-mirror restore check is vacuous: the guest write never moved the mirror");
      // Point CG code to record 0x810..0x81D before pulsing restore so the CG window reads freeze the walk at cycle 16.
      write_io(8'hA1, 8'h20); write_io(8'hA3, 8'h56); write_io(8'hA5, 8'h00);
      @(negedge clk_sys);
      io_addr = 8'hA9;
      cg_record_restore = 1'b1;
      repeat (2) @(posedge clk_sys);
      cg_record_restore = 1'b0;
      repeat (14) @(posedge clk_sys);
      // Hold cg_win_rd=1 across all 14 reads (pauses restore_can_step while inspecting record at cycle 16).
      wrong = 0;
      for (b = 0; b < 14; b = b + 1) begin
        @(negedge clk_sys);
        cg_win_byte_sel = {2'b01, b[3:0]};
        cg_win_rd       = 1'b1;
        @(posedge clk_sys);
        #1;
        if (cg_win_dout !== cg_rec_powerup[b]) wrong = wrong + 1;
      end
      @(negedge clk_sys);
      cg_win_rd = 1'b0;
      if (wrong != 0) begin
        $display("FAIL the restore walk wrote the mirror before the record (%0d of 14 record bytes differ 16 clk_sys in)", wrong);
        errors = errors + 1;
      end
      // After 1 cycle for win_rd_d to fall, allow the remaining 26 clocks for the 24 mirror + 2 length bytes.
      repeat (28) @(posedge clk_sys);
      #1;
      if (cg_rd_hold)
        fail("the restore walk was still running 42 clk_sys after the strobe (cg_rd_hold still high)");
      read_cg_ram(13'h400, v0);
      read_cg_ram(13'h401, v1);
      if (v0 !== 8'h00 || v1 !== 8'h00)
        fail("the restore walk did not clear the ITF's saved-table length");
      wrong = 0;
      for (b = 0; b < 12; b = b + 1) begin
        read_cg_ram(13'h050 + b[12:0], v);
        if (v !== mir_a[b]) wrong = wrong + 1;
        read_cg_ram(13'h040 + b[12:0], v);
        if (v !== mir_b[b]) wrong = wrong + 1;
      end
      if (wrong != 0) begin
        $display("FAIL the restore walk did not restore the DIP mirror (%0d of 24 bytes differ)", wrong);
        errors = errors + 1;
      end
    end

    write_io(8'h62, 8'h70);
    write_io(8'h60, 8'h11);
    write_io(8'h60, 8'h22);
    write_io(8'h60, 8'h33);
    write_io(8'h60, 8'h44);
    spin_one_frame;
    spin_one_frame;
    if (dbg_sad !== 16'h2211) begin
      $display("FAIL: dbg_sad = %04x, expected 2211", dbg_sad);
      errors = errors + 1;
    end

    write_io(8'h62, 8'h74);
    write_io(8'h60, 8'h55);
    write_io(8'h60, 8'h66);
    write_io(8'h60, 8'h77);
    write_io(8'h60, 8'h88);

    write_io(8'h62, 8'h78);
    write_io(8'h60, 8'h99);
    write_io(8'h60, 8'hAA);
    write_io(8'h60, 8'hBB);
    write_io(8'h60, 8'hCC);

    write_io(8'h62, 8'h7C);
    write_io(8'h60, 8'hDD);
    write_io(8'h60, 8'hEE);
    write_io(8'h60, 8'hFF);
    write_io(8'h60, 8'h12);

    spin_one_frame;
    spin_one_frame;
    if (dbg_sad !== 16'h2211)
      fail("a screen-1/2/3 PRAM command disturbed screen 0");

    // 0x7C is WRITE-ONLY on the machine - probe2 /RDBACK wrote 0x5A there and read 0xFF anyway
    // (`port=007C before=FF wrote=5A after=FF back=FF`, docs/probes/RDBACK.TXT:152), so the port
    // reads 0xFF rather than the live GRCG mode register (NP2kai crtc_i7c; the capture outranks it).
    write_io(8'h7C, 8'hC0);
    write_io(8'h7E, 8'hB1);
    write_io(8'h7E, 8'hB2);
    write_io(8'h7E, 8'hB3);
    write_io(8'h7E, 8'hB4);
    io_addr = 8'h7C;
    #1;
    if (io_dout !== 8'hFF) fail("0x7C is write-only on the machine and must read open bus 0xFF");
    io_addr = 8'h7E;
    #1;
    if (io_dout !== 8'hFF) fail("0x7E is write-only and must read 0xFF");

    // Graphics page registers (ReC98 page_show/page_access).
    write_io(8'hA6, 8'h01);
    read_io(8'hA6, value);
    if (value !== 8'h01 || !gfx_access_page) fail("graphics access page register");
    write_io(8'hA4, 8'h01);
    read_io(8'hA4, value);
    if (value !== 8'h01) fail("graphics display page register");
    write_io(8'hA6, 8'h00);
    read_io(8'hA6, value);
    if (value !== 8'h00 || gfx_access_page) fail("graphics access page did not clear");

    write_io(8'hA1, 8'h00);
    write_io(8'hA3, 8'h41);
    write_io(8'hA5, 8'h00);
    write_io(8'hA9, 8'h5A);
    read_io(8'hA9, value);
    if (value !== 8'hFF) fail("CG window write outside the user area was not ignored");

    // The PRAM test above left the master SAD at 0x2211; the gaiji cells sit at text-RAM word 0, so the
    // screen start goes back to 0 a frame before the check (NP2kai draws every cell, the top-left one
    // included, from the SAD of that frame: vram/maketext.c).
    write_io(8'h62, 8'h70);
    write_io(8'h60, 8'h00);
    write_io(8'h60, 8'h00);
    begin : sad0_wait
      integer fe0;
      fe0 = frame_ends;
      wait (frame_ends > fe0 + 1);
    end
    for (i = 0; i < 2000; i = i + 1) begin
      write_tram(i[13:0]*14'd2, 8'h20);
      write_tram(i[13:0]*14'd2 + 14'd1, 8'h00);
      write_tram(14'h2000 + i[13:0]*14'd2, 8'h00);
    end
    write_tram(14'h0000, 8'h56);
    write_tram(14'h0001, 8'h10);
    write_tram(14'h2000, 8'hE1);
    write_tram(14'h0002, 8'h56);
    write_tram(14'h0003, 8'h10);
    write_tram(14'h2002, 8'hE1);
    write_io(8'hA1, 8'h10);
    write_io(8'hA3, 8'h56);
    for (i = 0; i < 16; i = i + 1) begin
      write_io(8'hA5, i[4:0]);
      write_io(8'hA9, 8'h00);
    end
    for (i = 0; i < 16; i = i + 1) begin
      write_io(8'hA5, 8'h20 | i[4:0]);
      write_io(8'hA9, 8'hFF);
    end
    write_io(8'hA5, 8'h00);

    wait (frame_ends >= 3);
    wait (o_hdot == 0 && o_vline == 0);
    lit_l = 0;
    lit_r = 0;
    for (i = 0; i < 16; i = i + 1) begin
      @(negedge clk_sys);
      if (r_out != 0 || g_out != 0 || b_out != 0) begin
        if (i < 8) lit_l = lit_l + 1;
        else lit_r = lit_r + 1;
      end
    end
    if (lit_l != 8) fail("gaiji left half did not render from cg_ram");
    if (lit_r != 0) fail("gaiji second cell used the wrong positional half");

    // Cell 1 carries 0x0000 in TRAM on purpose: it is the pair's right half and its own code must be
    // ignored, exactly as NP2kai's kanji2nd arm does.
    for (i = 0; i < 16'h1000; i = i + 1) begin
      write_tram(i[13:0] * 2 + 14'd0, 8'h10);
      write_tram(i[13:0] * 2 + 14'd1, 8'h21);
      write_tram(14'h2000 + i[13:0] * 2, 8'hE1);
    end
    load_jis_glyph(8'h30, 8'h21, sp_glyph[3]);

    wait (frame_ends >= 4);
    while (o_vline != 9'd15) @(negedge clk_sys);
    lit_l = 0;
    lit_r = 0;
    for (i = 0; i < 16; i = i + 1) begin
      while (o_hdot != i[9:0]) @(negedge clk_sys);
      if (r_out != 0 || g_out != 0 || b_out != 0) begin
        if (i < 8) lit_l = lit_l + 1;
        else       lit_r = lit_r + 1;
      end
    end
    $display("  kanji scan (level-1 ku 0x30): cell0=%0d cell1=%0d (want 7 and 8, either order)", lit_l, lit_r);
    if (!((lit_l == 7 && lit_r == 8) || (lit_l == 8 && lit_r == 7)))
      fail("JIS kanji halves did not render from the font store as bytes 0x7F and 0xFF");

    for (i = 0; i < 16'h1000; i = i + 1) begin
      write_tram(i[13:0] * 2 + 14'd0, 8'h30);
      write_tram(i[13:0] * 2 + 14'd1, 8'h2C);
      write_tram(14'h2000 + i[13:0] * 2, 8'hE1);
    end
    load_jis_glyph(8'h50, 8'h2C,
        256'hDE51_5151_5150_5050_D010_1010_5090_1090_5A44_4A5F_405F_5148_7F0A_013F_4224_3E01);

    next_frame();
    while (o_vline != 9'd15) @(negedge clk_sys);
    lit_l = 0;
    lit_r = 0;
    for (i = 0; i < 16; i = i + 1) begin
      while (o_hdot != i[9:0]) @(negedge clk_sys);
      if (r_out != 0 || g_out != 0 || b_out != 0) begin
        if (i < 8) lit_l = lit_l + 1;
        else       lit_r = lit_r + 1;
      end
    end
    $display("  kanji scan (level-2 ku 0x50): cell0=%0d cell1=%0d (want 4 and 6, either order)", lit_l, lit_r);
    if (!((lit_l == 4 && lit_r == 6) || (lit_l == 6 && lit_r == 4)))
      fail("JIS level-2 halves did not render (full FONT.ROM not in the store?)");

    write_io(8'h62, 8'h70);
    write_io(8'h60, 8'h00);
    write_io(8'h60, 8'h00);
    write_io(8'h60, 8'h00);
    write_io(8'h60, 8'h00);
    spin_one_frame;
    spin_one_frame;
    if (dbg_sad !== 16'h0000)
      fail("the display start word did not return to 0");

    begin : check_spread
      reg [7:0] obs_a, obs_b;
      integer s, r, wrong;
      wrong = 0;
      for (s = 0; s < NSPREAD; s = s + 1) begin
        fill_jis_plane(sp_ku[s], sp_ten[s], sp_ku[s] - 8'h20, sp_ten[s]);
        load_jis_glyph(sp_ku[s], sp_ten[s], sp_glyph[s]);
        spin_one_frame;
        for (r = 0; r < 16; r = r + 1) begin
          sample_pair(r[3:0], obs_a, obs_b);
          if (obs_a !== sp_glyph[s][r*8 +: 8] || obs_b !== sp_glyph[s][(16+r)*8 +: 8]) begin
            $display("FAIL: JIS ku %02x ten %02x raster %0d: cell0=%02x cell1=%02x, dump halves %02x/%02x",
                     sp_ku[s], sp_ten[s], r, obs_a, obs_b,
                     sp_glyph[s][r*8 +: 8], sp_glyph[s][(16+r)*8 +: 8]);
            wrong = wrong + 1;
          end
        end
      end
      errors = errors + wrong;
      if (wrong != 0)
        fail("the JIS spread did not match FONT.ROM glyph for glyph");
      else
        $display("  JIS spread: %0d glyphs x 16 rasters matched the dump", NSPREAD);
    end

    // NP2kai's maketext.c (`if (kanji2nd) bitmap[x] = lastbitp + 0x800`) and QEMU's pc98-vga.c (`if
    // (kanji2nd) offset = last + 0x800`) draw the right half without looking at that cell's code.
    begin : check_right_cell
      reg [7:0] obs_a, obs_b;
      reg [255:0] g;
      integer s, wrong;
      g = sp_glyph[3];
      fill_jis_plane(8'h30, 8'h21, 8'h20, 8'h00);
      load_jis_glyph(8'h30, 8'h21, g);
      spin_one_frame;
      wrong = 0;
      for (s = 0; s < 16; s = s + 1) begin
        sample_pair(s[3:0], obs_a, obs_b);
        if (!((obs_a === g[s*8 +: 8] && obs_b === g[(16+s)*8 +: 8]) ||
              (obs_a === g[(16+s)*8 +: 8] && obs_b === g[s*8 +: 8]))) begin
          $display("FAIL: second cell 0x0020, ku 0x30 raster %0d: cell0=%02x cell1=%02x, dump halves %02x/%02x",
                   s, obs_a, obs_b, g[s*8 +: 8], g[(16+s)*8 +: 8]);
          wrong = wrong + 1;
        end
      end
      if (wrong != 0)
        fail("a JIS pair's right half did not come from the pair's glyph");
    end

    begin : check_ver078_halfwidth
      reg [7:0] obs_a, obs_b;
      reg [255:0] g;
      integer s, wrong;
      g = 256'h00000000000000000000000000000000_000042424242423c2424242424181800;
      fill_jis_plane(8'h29, 8'h41, 8'h20, 8'h00);
      load_jis_glyph(8'h29, 8'h41, g);
      spin_one_frame;
      wrong = 0;
      for (s = 0; s < 16; s = s + 1) begin
        sample_pair(s[3:0], obs_a, obs_b);
        if (obs_a !== g[s*8 +: 8]) begin
          $display("FAIL: ver0.78 code 0x4109 raster %0d: cell0=%02x, the slot's left byte is %02x",
                   s, obs_a, g[s*8 +: 8]);
          wrong = wrong + 1;
        end
        // The cell is a SINGLE: the next cell draws its own code (the blank 0x0020), never the
        // slot's right 16 bytes (maketext.c:292-294 leaves kanji2nd clear).
        if (obs_b !== 8'h00) begin
          $display("FAIL: ver0.78 code 0x4109 raster %0d: cell1=%02x, the half-width cell must not consume its neighbour",
                   s, obs_b);
          wrong = wrong + 1;
        end
      end
      g = 256'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF_F0F0F0F0F0F0F0F0F0F0F0F0F0F0F0F0;
      load_jis_glyph(8'h29, 8'h22, g);
      fill_jis_plane(8'h29, 8'h22, 8'h20, 8'h00);
      spin_one_frame;
      for (s = 0; s < 16; s = s + 1) begin
        sample_pair(s[3:0], obs_a, obs_b);
        if (obs_a !== 8'hF0) begin
          $display("FAIL: ver0.78 code 0x2209 raster %0d: cell0=%02x, the slot's left half is 0xF0",
                   s, obs_a);
          wrong = wrong + 1;
        end
        if (obs_b !== 8'h00) begin
          $display("FAIL: ver0.78 code 0x2209 raster %0d: cell1=%02x, the neighbour draws its own blank space, not the slot's right half 0xFF",
                   s, obs_b);
          wrong = wrong + 1;
        end
      end
      errors = errors + wrong;
      if (wrong == 0)
        $display("  ver0.78 half-width rows: 2 glyphs x 16 rasters matched NP2kai's single-cell draw");
    end

    // NP2kai font/fontv98.c v98knjcpy (`for (j=0x20; j<0x80; j++)`) after font/font.c:146-151 zeroes
    // the grid, and QEMU hw/display/pc98-vga.c kanji_copy (`for (j = 0x20; j < 0x80; j++)`) the same
    // - so the scanout's `(kc & 0x7f7f) << 4` lands on an all-zero glyph and the cell is blank.
    begin : check_ten_below_grid
      reg [7:0] obs_a, obs_b;
      integer s, wrong;
      wrong = 0;
      load_jis_glyph(8'h42, 8'h41, {256{1'b1}});
      load_jis_glyph(8'h43, 8'h44, {256{1'b1}});
      fill_jis_plane(8'h40, 8'h01, 8'h20, 8'h01);
      spin_one_frame;
      for (s = 0; s < 16; s = s + 1) begin
        sample_pair(s[3:0], obs_a, obs_b);
        if (obs_a !== 8'h00 || obs_b !== 8'h00) begin
          $display("FAIL: code 0x0120 (ten 0x01) raster %0d: cell0=%02x cell1=%02x, want 00/00 (no FONT.ROM slot below ten 0x20)",
                   s, obs_a, obs_b);
          wrong = wrong + 1;
        end
      end
      fill_jis_plane(8'h41, 8'h04, 8'h21, 8'h04);
      spin_one_frame;
      for (s = 0; s < 16; s = s + 1) begin
        sample_pair(s[3:0], obs_a, obs_b);
        if (obs_a !== 8'h00 || obs_b !== 8'h00) begin
          $display("FAIL: code 0x0421 (ten 0x04) raster %0d: cell0=%02x cell1=%02x, want 00/00 (no FONT.ROM slot below ten 0x20)",
                   s, obs_a, obs_b);
          wrong = wrong + 1;
        end
      end
      // NP2kai sets kanji2nd for every non-gaiji two-byte code outside the ver0.78 rows
      // (vram/maketext.c:291-294) and draws that cell from the left cell's slot + 0x800 (:254-256),
      // here the zero slot, whatever code the cell holds; QEMU pc98-vga.c's text loop does the same.
      begin : blank_pair
        reg [255:0] g;
        reg [7:0] obs [0:7];
        reg [7:0] want;
        reg [15:0] lc;
        integer k, c, v;
        g = sp_glyph[3];
        load_jis_glyph(8'h30, 8'h21, g);
        for (v = 0; v < 2; v = v + 1) begin
        lc = (v == 0) ? 16'h0120 : 16'h2160;
        for (k = 0; k < 16'h1000; k = k + 1) begin
          case (k[2:0])
            3'd0, 3'd4: begin write_tram(k[13:0]*14'd2, lc[7:0]); write_tram(k[13:0]*14'd2 + 14'd1, lc[15:8]); end
            3'd1: begin write_tram(k[13:0]*14'd2, 8'h41); write_tram(k[13:0]*14'd2 + 14'd1, 8'h00); end
            3'd2, 3'd5, 3'd6: begin write_tram(k[13:0]*14'd2, 8'h10); write_tram(k[13:0]*14'd2 + 14'd1, 8'h21); end
            default: begin write_tram(k[13:0]*14'd2, 8'h20); write_tram(k[13:0]*14'd2 + 14'd1, 8'h00); end
          endcase
          write_tram(14'h2000 + k[13:0]*14'd2, 8'hE1);
        end
        spin_one_frame;
        for (s = 0; s < 16; s = s + 1) begin
          while (o_vline != s[8:0]) @(negedge clk_sys);
          for (c = 0; c < 8; c = c + 1) obs[c] = 8'h00;
          for (k = 0; k < 64; k = k + 1) begin
            while (o_hdot != k[9:0]) @(negedge clk_sys);
            obs[k / 8][7 - (k % 8)] = (r_out != 0 || g_out != 0 || b_out != 0);
          end
          for (c = 0; c < 8; c = c + 1) begin
            want = (c == 2 || c == 6) ? g[s*8 +: 8] : (c == 3 || c == 7) ? g[(16+s)*8 +: 8] : 8'h00;
            if (obs[c] !== want) begin
              $display("FAIL: blank pairs [%04x 0041] [%04x 2110] then kanji 2110, raster %0d cell %0d: %02x, want %02x",
                       lc, lc, s, c, obs[c], want);
              wrong = wrong + 1;
            end
          end
        end
        end
      end
      errors = errors + wrong;
      if (wrong == 0)
        $display("  columns below ten 0x20 (0x0120, 0x0421): blank on all 16 rasters; a blank pair (0x0120, 0x2160) consumes its right cell and the kanji after it draws whole");
    end

    begin : check_stale_block
      reg [255:0] g;
      reg [7:0] v;
      integer r, wrong;
      g = sp_glyph[3];
      load_jis_glyph(8'h30, 8'h21, g);
      write_io(8'hA1, 8'h21);
      write_io(8'hA3, 8'h10);
      wrong = 0;
      for (r = 0; r < 16; r = r + 1) begin
        write_io(8'hA5, 8'h20 | r[7:0]);
        read_io(8'hA9, v);
        if (v !== g[r*8 +: 8]) begin
          $display("FAIL: 0xA9 after a code change read %02x, the store holds %02x (row %0d): the stale block answered",
                   v, g[r*8 +: 8], r);
          wrong = wrong + 1;
        end
      end
      errors = errors + wrong;
      if (wrong == 0)
        $display("  port 0xA9: the changed code's own glyph answered all 16 rows");
    end

    begin : check_code_index12
      reg [7:0] obs_a, obs_b;
      reg [255:0] g;
      integer k, wrong;
      g = sp_glyph[3];
      for (k = 0; k < 16'h1000; k = k + 1) begin
        write_tram(k[13:0] * 14'd2,          8'h10);
        write_tram(k[13:0] * 14'd2 + 14'd1,  8'h21);
        write_tram(14'h2000 + k[13:0] * 14'd2,         8'hE1);
        write_tram(14'h2000 + k[13:0] * 14'd2 + 14'd1, 8'hE1);
      end
      load_jis_glyph(8'h30, 8'h21, g);
      write_io(8'h62, 8'h70);
      write_io(8'h60, 8'h00);
      write_io(8'h60, 8'h10);
      write_io(8'h60, 8'h00);
      write_io(8'h60, 8'h00);
      spin_one_frame;
      spin_one_frame;
      if (dbg_sad !== 16'h1000)
        fail("the 0x1000-word display start did not latch");

      wait (frame_ends >= 4);
      while (o_vline != 10'd15) @(negedge clk_sys);
      lit_l = 0;
      lit_r = 0;
      wrong = 0;
      for (i = 0; i < 16; i = i + 1) begin
        while (o_hdot != i[9:0]) @(negedge clk_sys);
        if (r_out != 0 || g_out != 0 || b_out != 0) begin
          if (i < 8) lit_l = lit_l + 1;
          else       lit_r = lit_r + 1;
        end
      end
      if (!((lit_l == 7 && lit_r == 8) || (lit_l == 8 && lit_r == 7))) begin
        $display("FAIL: code fetch over the 12-bit boundary: scan cells %0d/%0d, want the glyph's 7 and 8 dots",
                 lit_l, lit_r);
        wrong = wrong + 1;
      end
      errors = errors + wrong;
      if (wrong == 0)
        $display("  display start 0x1000 words: code bytes read from the code plane, %0d/%0d dots",
                 lit_l, lit_r);
    end

    begin : check_wrap_bank
      reg [7:0] obs_a, obs_b;
      reg [255:0] glyph_a, glyph_b;
      integer r, wrong;
      wrong = 0;
      glyph_a = {32{8'hF0}};
      glyph_b = {32{8'h0F}};
      fill_jis_plane(8'h30, 8'h21, 8'h20, 8'h00);
      load_jis_glyph(8'h30, 8'h21, glyph_a);
      load_jis_glyph(8'h30, 8'h22, glyph_b);
      write_tram(14'd3840, 8'h10);
      write_tram(14'd3841, 8'h22);
      repeat (3) spin_one_frame;
      for (r = 0; r < 16; r = r + 1) begin
        sample_pair_row(5'd24, r[3:0], obs_a, obs_b);
        if (obs_a !== glyph_b[r*8 +: 8]) begin
          $display("MISMATCH wrap: row 24 raster %0d cell0=%02x, row 24's own glyph=%02x, row 0's glyph=%02x (the walker's wrap fill overwrote the row being displayed)",
                   r, obs_a, glyph_b[r*8 +: 8], glyph_a[r*8 +: 8]);
          wrong = wrong + 1;
        end
      end
      errors = errors + wrong;
      if (wrong == 0)
        $display("  wrap: row 24 kept its own glyph across all 16 rasters");
    end

    begin : check_row_banks
      reg [7:0] obs_a, obs_b;
      reg [255:0] glyph_p, glyph_q;
      integer r, wrong;
      wrong = 0;
      glyph_p = {32{8'hC3}};
      glyph_q = {32{8'h3C}};
      fill_jis_plane(8'h30, 8'h21, 8'h20, 8'h00);
      load_jis_glyph(8'h30, 8'h23, glyph_p);
      load_jis_glyph(8'h30, 8'h24, glyph_q);
      write_tram(14'd960,  8'h10);
      write_tram(14'd961,  8'h23);
      write_tram(14'd1120, 8'h10);
      write_tram(14'd1121, 8'h24);
      repeat (3) spin_one_frame;
      for (r = 0; r < 16; r = r + 1) begin
        sample_pair_row(5'd6, r[3:0], obs_a, obs_b);
        if (obs_a !== glyph_p[r*8 +: 8]) begin
          $display("MISMATCH row 6: raster %0d cell0=%02x, row 6's own glyph=%02x (row 6 shared a bank with another row)",
                   r, obs_a, glyph_p[r*8 +: 8]);
          wrong = wrong + 1;
        end
      end
      for (r = 0; r < 16; r = r + 1) begin
        sample_pair_row(5'd7, r[3:0], obs_a, obs_b);
        if (obs_a !== glyph_q[r*8 +: 8]) begin
          $display("MISMATCH row 7: raster %0d cell0=%02x, row 7's own glyph=%02x (row 7 shared a bank with another row)",
                   r, obs_a, glyph_q[r*8 +: 8]);
          wrong = wrong + 1;
        end
      end
      errors = errors + wrong;
      if (wrong == 0)
        $display("  row banks: rows 6 and 7 each kept their own glyph across all 16 rasters");
    end

    begin : check_row0_scroll
      reg [7:0] obs_a, obs_b;
      reg [255:0] glyph_a, glyph_b;
      integer r, wrong;
      reg [5:0] f0;
      wrong = 0;
      glyph_a = {32{8'hF0}};
      glyph_b = {32{8'h0F}};
      write_tram(14'd0, 8'h10);
      write_tram(14'd1, 8'h21);
      write_tram(14'd2, 8'h10);
      write_tram(14'd3, 8'h22);
      write_tram(14'h2000, 8'hE1);
      write_tram(14'h2002, 8'hE1);
      load_jis_glyph(8'h30, 8'h21, glyph_a);
      load_jis_glyph(8'h30, 8'h22, glyph_b);
      repeat (2) spin_one_frame;
      sample_pair_row(5'd0, 4'd8, obs_a, obs_b);
      if (obs_a !== glyph_a[8*8 +: 8]) begin
        $display("FAIL row0-scroll: with display start 0, row 0 raster 8 cell0=%02x, want %02x",
                 obs_a, glyph_a[8*8 +: 8]);
        wrong = wrong + 1;
      end
      while (o_vline != 9'd5) @(negedge clk_sys);
      write_io(8'h62, 8'h70);
      write_io(8'h60, 8'h01);
      write_io(8'h60, 8'h00);
      write_io(8'h60, 8'h00);
      write_io(8'h60, 8'h00);
      next_frame();
      for (r = 1; r < 16; r = r + 1) begin
        sample_pair_row(5'd0, r[3:0], obs_a, obs_b);
        if (obs_a !== glyph_b[r*8 +: 8]) begin
          $display("MISMATCH row0-scroll: raster %0d cell0=%02x, the frame's own glyph=%02x, the previous frame's=%02x",
                   r, obs_a, glyph_b[r*8 +: 8], glyph_a[r*8 +: 8]);
          wrong = wrong + 1;
        end
      end
      errors = errors + wrong;
      if (wrong == 0)
        $display("  row0 scroll: row 0 drew the frame's own display start on rasters 1-15");
      write_io(8'h62, 8'h70);
      write_io(8'h60, 8'h00);
      write_io(8'h60, 8'h00);
      write_io(8'h60, 8'h00);
      write_io(8'h60, 8'h00);
      repeat (2) spin_one_frame;
    end

    begin : check_wrap_col40
      reg [7:0] obs_a;
      reg [255:0] glyph_a, glyph_b;
      integer r, wrong;
      wrong = 0;
      glyph_a = {32{8'hF0}};
      glyph_b = {32{8'h0F}};
      write_io(8'h68, 8'h05);
      fill_jis_plane(8'h30, 8'h21, 8'h20, 8'h00);
      load_jis_glyph(8'h30, 8'h21, glyph_a);
      load_jis_glyph(8'h30, 8'h22, glyph_b);
      write_tram(14'd3840, 8'h10);
      write_tram(14'd3841, 8'h22);
      repeat (3) spin_one_frame;
      if (!dbg_col40) fail("the 40-column bit did not reach the scanout snapshot");
      for (r = 0; r < 16; r = r + 1) begin
        sample_col40_row(5'd24, r[3:0], obs_a);
        if (obs_a !== glyph_b[r*8 +: 8]) begin
          $display("MISMATCH wrap 40-col: row 24 raster %0d cell0=%02x, row 24's own glyph=%02x, row 0's glyph=%02x",
                   r, obs_a, glyph_b[r*8 +: 8], glyph_a[r*8 +: 8]);
          wrong = wrong + 1;
        end
      end
      errors = errors + wrong;
      if (wrong == 0)
        $display("  wrap 40-col: row 24 kept its own glyph across all 16 rasters");
      write_io(8'h68, 8'h04);
      repeat (2) spin_one_frame;
    end

    // ---- the 0xA4 display-page flip applies IMMEDIATELY at the write ---- ReC98's page_show(0xA4)
    // selects the page the scanout reads (page.hpp). MAME (pc9801_v.cpp:441 `m_vram_disp`, used live
    // at :64-68), NP2kai (io/gdc.c:733 `gdcs.disp`) and qemu-pc98 (pc98-vga.c:3424 `vram16_disp_*`)
    // all apply it combinationally, and the real 33 MHz Xe capture (docs/probes/FLIP.TXT) shows the
    // SPLIT that only apply-at-the-write can produce.
    begin : check_display_flip
      integer arm, hd;
      reg [8:0] vl;
      reg [8*90-1:0] msg;
      for (arm = 0; arm < 3; arm = arm + 1) begin
        vl = (arm == 2) ? 9'd200 : 9'd439;
        hd = (arm == 0) ? 0 : ((arm == 1) ? 844 : 400);
        write_io(8'hA4, 8'h00);
        if (gfx_line_addr[15] !== 1'b0) fail("the 0xA4 clear did not reach the scanout page");
        while (o_vline != vl || o_hdot != hd[9:0]) @(negedge clk_sys);
        write_io(8'hA4, 8'h01);
        #1;
        msg = (arm == 2)
            ? "a 0xA4 write in the active region was not applied immediately"
            : "a 0xA4 write near vline 439 was not applied immediately";
        if (gfx_line_addr[15] !== 1'b1) fail(msg);
        else $display("  display flip: 0xA4 write at vline %0d hdot %0d reached the scan page the next cycle", vl, hd);      end
    end

    if (dbg_wk_skips !== 16'h0000) begin
      $display("FAIL: the walker skipped %0d walk slot(s)", dbg_wk_skips);
      errors = errors + 1;
    end else
      $display("  walk skips: 0 (the walker never overran its row)");

    begin : rst_window_restore_chk
      integer r, wrong;
      reg [7:0] v, v8, v9;
      write_io(8'hA1, 8'h20);
      write_io(8'hA3, 8'h56);
      write_io(8'hA5, 8'h08);
      write_io(8'hA9, 8'h3C);
      read_cg_ram(13'h818, v);
      if (v !== 8'h3C)
        fail("the machine-reset record check is vacuous: the guest write never moved the record");
      write_io(8'hA1, 8'h01);
      write_io(8'hA3, 8'h56);
      write_io(8'hA5, 8'h01);
      write_io(8'hA9, 8'h3C);
      read_cg_ram(13'h051, v);
      if (v !== 8'h3C)
        fail("the machine-reset mirror check is vacuous: the write did not move the mirror");
      rst_n_sys = 1'b0;
      repeat (2) @(posedge clk_sys);
      cg_record_restore = 1'b1;
      repeat (2) @(posedge clk_sys);
      cg_record_restore = 1'b0;
      repeat (40) @(posedge clk_sys);
      // Release reset without pulsing cg_record_restore again; verify the walk finished during reset
      // and all 14 record bytes + DIP mirror were restored inside the reset window.
      rst_n_sys = 1'b1;
      repeat (2) @(posedge clk_sys);
      write_io(8'hA1, 8'h20); write_io(8'hA3, 8'h56); write_io(8'hA5, 8'h08);
      @(negedge clk_sys); io_addr = 8'hA9;
      repeat (2) @(posedge clk_sys);
      #1;
      if (cg_rd_hold)
        fail("the CG restore walk was still running after the reset-window strobe (cg_rd_hold high)");
      wrong = 0;
      for (r = 0; r < 14; r = r + 1) begin
        read_cg_ram(13'h810 + r[12:0], v);
        if (v !== cg_rec_powerup[r]) wrong = wrong + 1;
      end
      if (wrong != 0) begin
        $display("FAIL the machine-reset seed did not restore the CG record inside the reset window (%0d of 14 bytes differ)", wrong);
        errors = errors + 1;
      end
      read_cg_ram(13'h818, v8);
      read_cg_ram(13'h819, v9);
      if (v8 !== 8'hAA || v9 !== 8'h55)
        fail("the restored CG record lost the ITF's AA55 marker");
      read_cg_ram(13'h051, v);
      if (v !== 8'hE3)
        fail("the machine-reset seed did not restore the DIP mirror inside the reset window");
      repeat (4) @(posedge clk_sys);
    end

    begin : sg_check
      integer r, bad;
      reg [7:0] oa, ob, ea, eb;
      bad = 0;
      write_io(8'h62, 8'h0D);
      write_tram(14'h0000, 8'h5A); write_tram(14'h0001, 8'h00); write_tram(14'h2000, 8'hF1);
      write_tram(14'h0002, 8'hF2); write_tram(14'h0003, 8'h00); write_tram(14'h2002, 8'hF1);
      write_io(8'h68, 8'h01);
      next_frame(); next_frame();
      for (r = 0; r < 16; r = r + 1) begin
        ea = sg_ref(8'h5A, r[3:0]); eb = sg_ref(8'hF2, r[3:0]);
        sample_pair(r[3:0], oa, ob);
        if (oa !== ea || ob !== eb) begin
          $display("FAIL simple graphics row %0d: cells %02x %02x, NP2kai %02x %02x", r, oa, ob, ea, eb);
          bad = bad + 1;
        end
      end
      write_io(8'h68, 8'h00);
      next_frame(); next_frame();
      sample_pair(4'd5, oa, ob);
      if (oa !== 8'h08 || ob !== 8'h08) begin
        $display("FAIL simple graphics off: row 5 cells %02x %02x, expected the vertical line only (08 08)", oa, ob);
        bad = bad + 1;
      end
      errors = errors + bad;
      write_tram(14'h2000, 8'h00); write_tram(14'h2002, 8'h00);
    end

  // ==== VERDICT ====
    if (errors == 0) begin
        $display("TB_PC9821_GDC_TEXT: PASS");
        $finish;
    end
    else $fatal(1, "TB_PC9821_GDC_TEXT: FAIL (%0d errors)", errors);
  end

  initial begin
    #300_000_000;
    $fatal(1, "TB_PC9821_GDC_TEXT: TIMEOUT");
  end

endmodule
