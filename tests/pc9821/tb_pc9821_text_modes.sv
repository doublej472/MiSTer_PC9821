`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_TEXT_MODES: the text plane's ROW GEOMETRY follows the master GDC and the CRTC the way NP2kai's maketext() does (vram/maketext.c:162-435, transcribed in this bench as a whole-frame loop over ints): for every active raster line of a frame, the TRAM word the scanout fetches for column 1 is that line's character-row address plus one, the pixel drawn there is the glyph line only while 0 <= nowline < min(CL,16), the underline lights the row's last line (nowline + 1 == lines) and the cursor the lines nowline in [CSRFORM top, bottom], and on each row's first line the kanji row-cache walk asks for exactly the row that is drawn next (its address and a bank that differs from the one on screen and is the one that row is then drawn from) - over the 25-line default, NP2kai's BIOS 400-20 setting (LR 0x13, PL 0x1E, BL 0x11, CL 0x10: 20 rows of 20 lines, two blank lines above and below each 16-line glyph), a 30-row 480-line SYNC block, each CRTC register on its own (PL below 16 starting the row inside the glyph, BL, CL, the GDC LR against a different CRTC row length), smooth scrolling with SUR = 0 (SSL lines eaten at the top, the SDR+1-row region cut) and with an unscrolled SUR band above the region, and 2-, 3- and 4-partition split screens from the full 16-byte PRAM (a partition switch in mid-row, the 0x74 PRAM command's offset, and the wrap from the fourth partition back to the first), rows short enough that the row index passes 63 (LR 5 / BL 5: 67 rows, LR 1 / BL 1: 200 rows on 400 lines, NP2kai's row address accumulating with no row limit, maketext.c:321), and the row-0 re-walk after a mid-frame start-word change reading all 80 cells of row 0 at the new start word although the sequencer's next row has moved to partition 1 by the walk's second line; and the real Xe10's text pitch and row start, from its filmed run of TXTMODE /D (docs/probes/KIT2-XE10-TXTMODE.TXT, the probe's own SYNC blocks): a SYNC block's C/R byte loads the pitch, for 0x0F and the display-off 0x0E alike, and a later PITCH overrides it (P1 C/R 0x4E, P3 0x4C and P4 0x3E with no PITCH run pitch 78, 76 and 62; P5 SYNC 0x0E then START runs 78; P6 PITCH 80 then SYNC runs the SYNC's 78), and every line's column 0 draws its row's own first word at AW 78 and AW 64 too (the cell the render registers latched at the line before's last cell), with or without PITCH 80. FAIL-FIRST: the pre-change scanout decoded every line as a fixed 16-line row of one partition (row = vline >> 4) and ignored the CRTC registers and the PRAM lengths, so every case but the 25-line default and the 30-row block (whose 16-line rows the old decode already drew; its walk request did not follow) mismatches there; and before the kit-2 change a SYNC block left the pitch at 80, so P1-P6 mismatch on every row after the first, and a block narrower than 80 cells drew the cell past the line's end in every column 0, so P3, P4 and AW 64 + PITCH 80 mismatch on every line.

module tb_pc9821_text_modes;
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
  reg [4:0] cg_win_byte_sel = 0;
  reg cg_win_rd = 0;
  wire [7:0] cg_win_dout;
  reg [7:0] cg_win_din = 0;
  reg cg_win_we = 0;
  wire [18:0] font_req_addr;
  wire font_req;
  reg font_word_valid = 0;
  reg [31:0] font_word_data = 0;
  reg cg_record_restore = 0;
  reg [3:0] bios_set = 4'd0;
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
  wire cg_rd_hold, cg_win_byte_hold;
  wire gfx_odd_line;
  reg [2:0] cfg_fdd_mode = 3'd0;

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

  integer c_lr, c_pl, c_bl, c_cl, c_ssl, c_sur, c_sdr;
  integer c_sad[0:3], c_len[0:3];
  integer c_lf;
  integer c_csr_on, c_csr_word, c_csr_top, c_csr_bot;
  integer c_ul;
  integer c_pram_cmd;
  // c_pitch: the real Xe10's TXTMODE /D run (docs/probes/KIT2-XE10-TXTMODE.TXT): a SYNC block's C/R
  // byte loads the pitch and a later PITCH overrides it; NP2kai's SYNC leaves the pitch alone.
  integer c_cr, c_pord, c_sync, c_pitch;

  task automatic defaults;
    integer k;
    begin
      c_lr = 'h0F; c_pl = 0; c_bl = 'h0F; c_cl = 'h10; c_ssl = 0; c_sur = 0; c_sdr = 0;
      for (k = 0; k < 4; k = k + 1) begin c_sad[k] = 0; c_len[k] = 0; end
      c_lf = 400; c_csr_on = 0; c_csr_word = 0; c_csr_top = 0; c_csr_bot = 15; c_ul = 0;
      c_pram_cmd = 'h70;
      c_cr = 'h4E; c_pord = 0; c_sync = 'h0F; c_pitch = 80;
    end
  endtask

  integer cur_attr = -1;
  task automatic program_case;
    integer k, w;
    begin
      if (cur_attr != (c_ul ? 'hF9 : 'hF1)) begin
        cur_attr = c_ul ? 'hF9 : 'hF1;
        fill_plane(8'hFF, 8'h00, cur_attr[7:0]);
      end
      // SYNC (0x0F): NP2kai defsyncm24 {10 4e 07 25 07 07 90 65} (io/gdc.c:42).
      if (c_pord == 2) begin gcmd(8'h47); gpar(8'd80); end
      gcmd(c_sync[7:0]);
      gpar(8'h10); gpar(c_cr[7:0]); gpar(8'h07); gpar(8'h25); gpar(8'h07); gpar(8'h07);
      gpar(c_lf[7:0]); gpar({6'd25, c_lf[9:8]});
      if (c_sync == 'h0E) gcmd(8'h0D);
      if (c_pord == 0) begin gcmd(8'h47); gpar(8'd80); end
      gcmd(8'h4B);
      gpar({c_csr_on[0], 2'b00, c_lr[4:0]});
      gpar({3'b001, c_csr_top[4:0]});
      gpar({c_csr_bot[4:0], 3'b011});
      gcmd(8'h49); gpar(c_csr_word[7:0]); gpar(c_csr_word[15:8]); gpar(8'h00);
      // PRAM partition layout: NP2kai maketext.c:196-198.
      gcmd(c_pram_cmd[7:0]);
      for (k = (c_pram_cmd - 'h70) / 4; k < 4; k = k + 1) begin
        w = c_len[k] << 4;
        gpar(c_sad[k][7:0]); gpar(c_sad[k][15:8]); gpar(w[7:0]); gpar(w[15:8]);
      end
      write_io(8'h70, c_pl[7:0]);  write_io(8'h72, c_bl[7:0]);  write_io(8'h74, c_cl[7:0]);
      write_io(8'h76, c_ssl[7:0]); write_io(8'h78, c_sur[7:0]); write_io(8'h7A, c_sdr[7:0]);
    end
  endtask

  // ==== THE REFERENCE: NP2kai vram/maketext.c maketext(), one frame ====
  integer m_addr [0:575];
  integer m_now  [0:575];
  integer m_new  [0:575];
  integer m_lines, m_cl;
  task automatic np2_maketext(input integer ymax);
    integer TEXT_LR, TEXT_PL, TEXT_BL, TEXT_CL, TEXT_SUR, TEXT_SDR;
    integer topline, lines, nowline, wait2, pitch, esi, scroll, scrp, wait1, LRcnt;
    integer reloadline, linecnt, y, rowaddr, newrow;
    begin
      TEXT_LR  = c_lr;
      TEXT_PL  = c_pl;
      TEXT_BL  = c_bl + 1;
      TEXT_CL  = c_cl;
      TEXT_SUR = c_sur;
      TEXT_SDR = -1;
      if (TEXT_CL > 16) TEXT_CL = 16;
      if (TEXT_PL >= 16) begin
        topline = TEXT_PL - 32;
        lines = TEXT_BL;
      end else begin
        topline = TEXT_PL;
        lines = TEXT_BL - topline;
        if (lines <= 0) lines = lines + 32;
      end
      nowline = topline;
      wait2 = 0;
      if (TEXT_SUR == 0) begin
        wait2 = c_ssl;
        TEXT_SDR = c_sdr + 1;
      end else TEXT_SUR = 32 - TEXT_SUR;
      pitch = c_pitch & 'hFE;
      esi = c_sad[0] & 'hFFF;
      scroll = c_len[0];
      scrp = 0;
      wait1 = 0; LRcnt = 0; reloadline = 0; linecnt = 0;
      rowaddr = 0; newrow = 0;
      y = 0;
      while (y < ymax) begin
        if (wait1 == 0) begin
          if (LRcnt == 0) begin LRcnt = TEXT_LR; reloadline = 1; end
          else LRcnt = LRcnt - 1;
        end else wait1 = wait1 - 1;
        if (reloadline) begin
          reloadline = 0;
          rowaddr = esi;
          newrow = 1;
          esi = (esi + pitch) & 'hFFF;
        end
        if ((TEXT_SDR == 0) && (nowline >= topline + c_ssl)) begin
          nowline = topline;
          TEXT_SDR = TEXT_SDR - 1;
          wait1 = c_ssl;
        end
        if (wait2 == 0) begin
          m_addr[y] = rowaddr; m_now[y] = nowline; m_new[y] = newrow;
          newrow = 0;
          y = y + 1;
          scroll = scroll - 1;
          if (scroll == 0) begin
            scrp = (scrp + 1) & 3;
            esi = c_sad[scrp] & 'hFFF;
            scroll = c_len[scrp];
            reloadline = 1;
          end
        end else wait2 = wait2 - 1;
        nowline = nowline + 1;
        if ((TEXT_SDR != 0) && (nowline >= lines)) begin
          nowline = topline;
          TEXT_SDR = TEXT_SDR - 1;
          linecnt = linecnt + 1;
          if (linecnt == TEXT_SUR) begin
            wait2 = c_ssl;
            TEXT_SDR = c_sdr + 1;
          end
        end
      end
      m_lines = lines;
      m_cl = TEXT_CL;
    end
  endtask

  // ==== CHECKS ====
  task automatic fail(input [8*40-1:0] name, input integer y, input integer got, input integer want);
    begin
      errors = errors + 1;
      if (errors <= 40)
        $display("MISMATCH %0s line %0d: rtl=%0d np2kai=%0d", name, y, got, want);
    end
  endtask

  task automatic at_dot(input integer y, input integer d);
    begin
      while (!((dut.u_crtc.vline == y[9:0]) && (dut.u_crtc.hdot == d[9:0]))) @(negedge clk_sys);
    end
  endtask

  task automatic check_frame(input [8*40-1:0] name);
    integer y, y2, first, nexta, ymax, wkaddr, pend_bank, have_pend, want_pix, glyph, csr, ul;
    integer case_err;
    begin
      case_err = errors;
      ymax = dut.u_crtc.VACTIVE;
      np2_maketext(ymax);
      first = -1;
      for (y = 0; y < ymax; y = y + 1) if (first < 0 && m_new[y]) first = y;
      at_dot(ymax, 0);
      have_pend = 0; pend_bank = 0;
      for (y = 0; y < ymax; y = y + 1) begin
        checks = checks + 1;
        at_dot(y, 0);
        if (m_new[y]) begin
          nexta = -1;
          for (y2 = y + 1; y2 < ymax; y2 = y2 + 1) if (nexta < 0 && m_new[y2]) nexta = m_addr[y2];
          if (nexta < 0) nexta = m_addr[first];
          wkaddr = (dut.u_crtc.o_v_sad + dut.u_crtc.o_wk_k * c_pitch) & 'hFFF;
          if (dut.u_crtc.o_wk_go !== 1'b1) fail({name, " wk_go"}, y, dut.u_crtc.o_wk_go, 1);
          if (wkaddr != nexta) fail({name, " wk_next_row_addr"}, y, wkaddr, nexta);
        end else if (dut.u_crtc.o_wk_go !== 1'b0) fail({name, " wk_go_off_row_start"}, y, 1, 0);
        at_dot(y, 3);
        if (dut.u_crtc.tram_vid_addr !== {1'b0, m_addr[y][11:0] + 12'd1, 1'b0})
          fail({name, " fetch_word"}, y, dut.u_crtc.tram_vid_addr[12:1], (m_addr[y] + 1) & 'hFFF);
        if (m_new[y]) begin
          if (have_pend && (dut.u_crtc.jc_rd_bank != pend_bank))
            fail({name, " bank_filled_vs_drawn"}, y, dut.u_crtc.jc_rd_bank, pend_bank);
          if (dut.u_crtc.o_wk_bank == dut.u_crtc.jc_rd_bank)
            fail({name, " walk_bank_is_drawn_bank"}, y, dut.u_crtc.o_wk_bank, -1);
          pend_bank = dut.u_crtc.o_wk_bank; have_pend = 1;
        end
        at_dot(y, 4);
        if (dut.u_crtc.r_wordidx[11:0] !== m_addr[y][11:0])
          fail({name, " column0_word"}, y, dut.u_crtc.r_wordidx[11:0], m_addr[y] & 'hFFF);
        at_dot(y, 12);
        glyph = (m_now[y] >= 0) && (m_now[y] < m_cl);
        csr = c_csr_on && (((m_addr[y] + 1) & 'hFFF) == c_csr_word) &&
              (m_now[y] >= c_csr_top) && (m_now[y] <= c_csr_bot);
        ul = c_ul && ((m_now[y] + 1) == m_lines);
        want_pix = (glyph ^ csr) | ul;
        if (text_opaque !== want_pix[0]) fail({name, " pixel"}, y, text_opaque, want_pix);
      end
      at_dot(0, 3);
      if (have_pend && (dut.u_crtc.jc_rd_bank != pend_bank))
        fail({name, " bank_frame_wrap"}, 0, dut.u_crtc.jc_rd_bank, pend_bank);
      $display("%0s %0s: %0d lines, lines/row %0d, CL %0d, %0d mismatch(es)",
               (errors == case_err) ? "ok      " : "FAILED  ", name, ymax, m_lines, m_cl,
               errors - case_err);
    end
  endtask

  task automatic run_case(input [8*40-1:0] name);
    integer f;
    begin
      program_case;
      f = 0;
      while (f < 2) begin
        @(negedge clk_sys);
        if (dut.u_crtc.frame_end && pixel_ce) f = f + 1;
      end
      check_frame(name);
    end
  endtask

  // Row 0's address is the start word itself: NP2kai maketext.c:196-198.
  integer sw_base = 0, sw_reads = 0, sw_bad = 0;
  reg     sw_arm = 0, sw_on = 0;
  always @(posedge clk_sys) begin
    if (sw_on && pixel_ce && dut.u_cg.wk_tr_read) begin
      sw_reads = sw_reads + 1;
      if (dut.u_cg.wk_tr_addr[12:1] !== ((sw_base + dut.u_cg.wk_cell) & 'hFFF)) begin
        if (sw_bad < 4)
          $display("MISMATCH stale row-0 re-walk: cell %0d read word %03h, want %03h",
                   dut.u_cg.wk_cell, dut.u_cg.wk_tr_addr[12:1], (sw_base + dut.u_cg.wk_cell) & 'hFFF);
        sw_bad = sw_bad + 1;
      end
    end
    if (sw_on && (dut.u_cg.wk_state == 3'd0) && (sw_reads > 0)) sw_on = 0;
    if (sw_arm && pixel_ce && dut.u_cg.wk_go && (dut.u_cg.hdot == 10'd0) &&
        (dut.u_cg.wk_state == 3'd0) && dut.u_crtc.stale_slot) begin
      sw_on = 1; sw_arm = 0;
    end
  end

  // ==== VERDICT ====
  initial begin
    repeat (8) @(negedge clk_sys);
    rst_n_sys = 1;
    write_io(8'h68, 8'h01);
    gcmd(8'h0D);

    defaults; run_case("25-line default");
    // NP2kai bios18.c crtdata[2] "400-20" and CSRFORM {lr 0x13, cfi 0x9b} (bios18.c:73-75).
    defaults; c_lr = 'h13; c_pl = 'h1E; c_bl = 'h11; c_cl = 'h10;
    c_csr_on = 1; c_csr_word = 81; c_csr_top = 0; c_csr_bot = 'h9B >> 3;
    run_case("20-line BIOS 400-20");
    defaults; c_lf = 480; c_ul = 1; run_case("30-line 480-line SYNC");
    // NP2kai maketext.c:177-181: lines = BL + 1 - PL.
    defaults; c_pl = 2; c_bl = 'h13; c_ul = 1; run_case("PL 2 BL 0x13");
    defaults; c_lr = 'h11; c_bl = 'h11; c_ul = 1; run_case("BL 0x11 LR 0x11");
    defaults; c_cl = 8; run_case("CL 8");
    defaults; c_bl = 'h13; c_ul = 1; run_case("LR 15 against BL 0x13");
    defaults; c_ssl = 5; c_sdr = 3; c_ul = 1;
    c_csr_on = 1; c_csr_word = 81; c_csr_top = 2; c_csr_bot = 13;
    run_case("smooth SSL 5 SDR 3");
    defaults; c_sur = 29; c_ssl = 7; c_sdr = 5; c_ul = 1; run_case("region SUR 29 SDR 5 SSL 7");
    defaults; c_lr = 'h13; c_pl = 'h1E; c_bl = 'h11; c_ssl = 3; c_sdr = 31; c_ul = 1;
    run_case("20-line SSL 3 SDR 31");
    defaults; c_len[0] = 100; c_sad[1] = 'h400; run_case("2 partitions");
    defaults; c_len[0] = 64; c_sad[1] = 'h300; c_len[1] = 96; c_sad[2] = 'h600; c_ul = 1;
    run_case("3 partitions");
    // NP2kai maketext.c:415: `scrp = (scrp + 4) & 0x0c`.
    defaults; c_lf = 480;
    c_sad[0] = 'h000; c_len[0] = 100; c_sad[1] = 'h200; c_len[1] = 100;
    c_sad[2] = 'h400; c_len[2] = 100; c_sad[3] = 'h600; c_len[3] = 100;
    run_case("4 partitions with wrap");
    defaults; c_pram_cmd = 'h74; c_len[0] = 100; c_sad[1] = 'h500;
    run_case("PRAM 0x74 offset");
    // NP2kai maketext.c:321 `esi = LOW12(esi + pitch);` has no row limit; memory-switch cells: bios/biosmem.h MEMB_MSW1..8.
    defaults; c_lr = 5; c_bl = 5; c_cl = 6; c_sad[0] = 1; run_case("LR 5 BL 5: 67 rows");
    defaults; c_lr = 1; c_bl = 1; c_cl = 2; c_ul = 1; c_sad[0] = 1; run_case("LR 1 BL 1: 200 rows");

    defaults; c_len[0] = 16; c_sad[1] = 'h400; run_case("stale re-walk setup");
    at_dot(100, 0);
    gcmd(8'h70); gpar(8'h01); gpar(8'h02);
    sw_base = 'h201; sw_reads = 0; sw_bad = 0; sw_arm = 1;
    at_dot(dut.u_crtc.wk_slot + 3, 0);
    checks = checks + 1;
    if (sw_arm || sw_on) begin
      $display("MISMATCH stale row-0 re-walk: no walk started on the slot, or it did not finish");
      errors = errors + 1;
    end else if (sw_reads != 160) begin
      $display("MISMATCH stale row-0 re-walk: %0d TRAM reads, want 160 (80 cells x 2)", sw_reads);
      errors = errors + 1;
    end
    if (sw_bad != 0) errors = errors + 1;
    $display("%0s stale row-0 re-walk: %0d reads, %0d off the new start word",
             (sw_bad == 0 && sw_reads == 160) ? "ok      " : "FAILED  ", sw_reads, sw_bad);

    // TXTMODE /D blocks as the real Xe10 ran them: docs/probes/KIT2-XE10-TXTMODE.TXT.
    defaults; c_pord = 1; c_cr = 'h4E; c_pitch = 'h4E; run_case("P1 SYNC 4E, no PITCH");
    defaults; c_pord = 1; c_cr = 'h4C; c_pitch = 'h4C; run_case("P3 SYNC 4C (AW 78), no PITCH");
    defaults; c_pord = 1; c_cr = 'h3E; c_pitch = 'h3E; run_case("P4 SYNC 3E (AW 64), no PITCH");
    defaults; c_pord = 1; c_sync = 'h0E; c_pitch = 'h4E; run_case("P5 SYNC 0E 4E + START");
    defaults; c_pord = 2; c_pitch = 'h4E; run_case("P6 PITCH 80 then SYNC 4E");
    defaults; c_cr = 'h3E; run_case("AW 64 + PITCH 80");

    $display("NOTE text_modes: %0d lines checked, %0d mismatch(es)", checks, errors);
    if (errors == 0) begin
      $display("TB_PC9821_TEXT_MODES: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_TEXT_MODES: FAIL (%0d mismatches)", errors);
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_TEXT_MODES: TIMEOUT");
  end

endmodule
