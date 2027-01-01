`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The 200-line graphics/text interleave as NP2kai renders it, driven as one scene through the REAL pc9821_gdc_text_dut (raster, MODE FF1, text render, GDC2 line origin) + the REAL pc9821_gvram line fetch + the REAL pc9821_video_mixer, wired exactly as pc9821_system wires them: with MODE FF1 bit 4 set, graphics appear on EVEN display lines only and ODD lines carry text only over BLACK - NP2kai fetches a display line only `if ((!(mg.liney & 1)) || (!(gdc.mode1 & 0x10)))` (vram/makegrph.c:155) and its p_2i draw paints the odd line of each pair as `(q[x] >> 4) + NP2PAL_TEXT` with the graphics plane absent (vram/sdraw.mcr:199-243, the interleave row selected on `gdc.mode1 & 0x10`, vram/scrndraw.c:227). The scene is line-uniform so every active dot has one expected colour: a bench-loaded full-block glyph (attr 0xE1 = colour 7 = white, pal_makeskiptable degpal1) on the even text rows, a bench-loaded space on the odd ones, and GVRAM filled so every dot folds to palette index 2 = the power-on table's red (itf.rom 0x042F / defanapal) - expected values from those references, never from our RTL. It also pins the FETCH side (makegrph.c:155): the gvram port-B beat count between line ticks is 0 for the interleave odd line and 80 otherwise (the tick at the end of raster line L feeds display line L+2 - tb_pc9821_video_frame's +2 pipeline - and +2 preserves parity), and pc9821_crtc's gfx_odd_line must equal MODE-FF1-bit-4 && vline[0] at every tick. Case 1 is the 400-line control (bit 4 clear): every line composite, so a fix that hid graphics unconditionally cannot pass. FAIL-FIRST: the space rows' odd lines must read black and the odd ticks must count zero fetches; the pre-fix scanout composites and fetches both raster lines of a doubled GDC line. The file drives the fix's new seam (crtc gfx_odd_line -> gvram/mixer), so it cannot BUILD on the pre-change tree; the fail-first run is this exact file against the fix's interface with the two behaviour terms at their pre-fix form (bit-identical behaviour to the pre-change tree). Not covered: the text plane's own 200-line programming (glyphs are bench-loaded) and the one-frame-pair residual when MODE FF1 bit 4 flips in the ticks that arm rows 0/1. Doubled (the OSD's `200-line graphics`, NP2kai's skipline with skiplight 255: p_2ie draws the odd line as `c = q[x] >> 4; if (!c) c = p[x] + NP2PALS_TXT;`, vram/sdraw.mcr:330-337): on GDC rows of three colours, one raster a row (CSRFORM LR parameter 0), the odd line shows the even line above it under the text, not the next row and not a stale buffer, still with no fetch; with MODE FF1 bit 4 clear Doubled changes nothing. FAIL-FIRST for Doubled: with pc9821_gvram_scan swapping buffers on the odd line, the odd lines show the line two above. The Xe10 agrees (docs/probes/LINE200-XE10.TXT:9-12 `NOTE STATE A black blue black green`, `B green green blue blue`, `C blue black blue black`, `D blue green blue green`): 68h <- 09h blanks the odd raster and 08h shows it, under CSRFORM LR 2 and LR 1 alike, and the graphics GDC's ZOOM 10h repeats no line (states E and F read as C and D), so the core ignoring ZOOM's display factor is right.

`default_nettype none

module tb_pc9821_interleave_200;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  localparam [23:0] PIXEL_CE_INC = 24'd7063303;
  reg  [23:0] ce_acc = 24'd0;
  wire [24:0] ce_sum = {1'b0, ce_acc} + PIXEL_CE_INC;
  wire        pixel_ce = ce_sum[24];
  always @(posedge clk) begin
    if (reset) ce_acc <= 24'd0;
    else       ce_acc <= ce_sum[23:0];
  end

  // ==== DUT ====
  wire clk_sys    = clk;
  wire clk_vid    = clk;
  wire clk_vid_ce = pixel_ce;
  wire rst_n_sys  = ~reset;
  wire rst_n_vid  = ~reset;
  reg  io_wr = 0, io_rd = 0;
  reg  [7:0] io_addr = 0, io_din = 0;
  wire [7:0] io_dout;
  wire gfx_access_page;
  wire [15:0] gfx_line_addr;
  wire        gfx_walk_page;
  reg  [13:0] tram_cpu_addr = 0;
  reg  [ 7:0] tram_cpu_din = 0;
  reg         tram_cpu_we = 0;
  wire [ 7:0] tram_cpu_dout;
  reg  [17:0] font_ld_addr = 0;
  reg  [15:0] font_ld_data = 0;
  reg         font_ld_we = 0;
  wire  [5:0] cg_win_byte_sel = 6'd0;
  wire        cg_win_rd = 1'b0;
  wire  [7:0] cg_win_dout;
  wire  [7:0] cg_win_din = 8'h00;
  wire        cg_win_we = 1'b0;
  wire [18:0] font_req_addr;
  wire        font_req;
  wire        font_word_valid = 1'b0;
  wire [31:0] font_word_data = 32'h0;
  reg         cg_record_restore = 0;
  wire        vsync_active;
  wire        vsync_irq_arm = 1'b0;
  wire        vsync_irq;
  wire        vsync_edge;
  wire        disp_on;
  wire        gfx_disp;
  wire        gfx_egc_gate;
  wire  [6:0] cfg_ram_mib = 7'd0;
  wire        cfg_seed_en = 1'b0;
  wire        cfg_seed_reload = 1'b0;
  wire [15:0] dbg_sad;
  wire  [7:0] dbg_pitch;
  wire        dbg_col40, dbg_disp;
  wire  [7:0] dbg_wk_skips;
  wire        text_opaque, text_cell;
  wire [11:0] text_colour;
  wire  [9:0] pix_dot;
  wire        pix_h_active, pix_v_active;
  wire        gfx_odd_line;
  wire        gfx_mode16;
  wire [31:0] gfx_dig;
  wire        pal_wr_en;
  wire  [3:0] pal_wr_idx;
  wire  [1:0] pal_wr_chan;
  wire  [3:0] pal_wr_data;
  wire        hs_out, vs_out, de_out;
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
  reg [2:0] boot_order_sel = 3'd0;

  pc9821_gdc_text_dut u_gdc (.*);

  reg  [9:0] gvram_h_count;
  reg        gvram_h_last;
  wire       gvram_at_last = (gvram_h_count == 10'd847);
  always @(posedge clk) begin
    if (reset) begin
      gvram_h_count <= 10'd0;
      gvram_h_last  <= 1'b0;
    end else begin
      gvram_h_last <= gvram_at_last;
      if (pixel_ce) gvram_h_count <= gvram_at_last ? 10'd0 : gvram_h_count + 10'd1;
    end
  end
  wire scan_line_tick = gvram_at_last & ~gvram_h_last;

  // The OSD's "200-line graphics: Doubled".
  reg         line_double = 1'b0;
  reg  [1:0]  win_plane = 2'd0;
  reg  [14:0] win_offset = 15'd0;
  reg  [31:0] cpu_din = 32'd0;
  reg  [3:0]  cpu_be = 4'hF;
  reg         cpu_line_read = 1'b0, cpu_valid = 1'b0, cpu_write = 1'b0;
  wire [31:0]  cpu_dout;
  wire [31:0] cpu_line_word;
  wire         cpu_ready, cpu_resp_valid, cpu_line_word_valid;
  reg          grcg_we = 1'b0;
  reg  [7:0]   grcg_addr = 8'd0, grcg_din = 8'd0;
  wire [31:0] line_data;
  wire        line_sel, line_ready;
  wire [6:0]  line_rd_addr;
  wire        line_rd_sel;
  wire        gv_walk_cycle, gv_gr_owned, gv_eg_owned;

  pc9821_gvram_dut #(.SYS_CLOCK_HZ(100_000_000)) u_gvram (
      .clk(clk), .reset(reset),
      .access_page(gfx_access_page),
      .win_plane(win_plane), .win_offset(win_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be), .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid), .cpu_write(cpu_write),
      .cpu_dout(cpu_dout), .cpu_line_word(cpu_line_word),
      .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid),
      .cpu_line_word_valid(cpu_line_word_valid),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .egc_gate(1'b0), .egc_access(16'hFFFF), .egc_fgbg(16'd0), .egc_ope(16'd0),
      .egc_fg(16'd0), .egc_mask(16'hFFFF), .egc_bg(16'd0),
      .egc_sft(16'd0), .egc_leng(16'd0), .egc_shift_we(1'b0),
      .scan_enable(gfx_disp), .scan_line_tick(scan_line_tick),
      .scan_page(gfx_line_addr[15]), .scan_line_base(gfx_line_addr[14:0]),
      .gfx_odd_line(gfx_odd_line), .line_double(line_double),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready),
      .dbg_walk_cycle(gv_walk_cycle), .dbg_gr_owned(gv_gr_owned), .dbg_eg_owned(gv_eg_owned));

  wire [7:0] r_out, g_out, b_out;
  reg        mix_pegc_256 = 1'b0;
  reg        mix_pal256_wr_en = 1'b0;
  reg  [7:0] mix_pal256_wr_idx = 8'd0, mix_pal256_wr_data = 8'd0;
  reg  [1:0] mix_pal256_wr_chan = 2'd0;
  pc9821_video_mixer u_mixer (
      .clk(clk),
      .dot_x(pix_dot), .h_active(pix_h_active), .v_active(pix_v_active),
      .text_opaque(text_opaque), .text_cell(text_cell), .text_colour(text_colour),
      .line_data(line_data), .line_ready(line_ready), .line_sel(line_sel),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .pal_mode16(gfx_mode16), .pal_dig(gfx_dig),
      .pal_wr_en(pal_wr_en), .pal_wr_idx(pal_wr_idx), .pal_wr_chan(pal_wr_chan),
      .pal_wr_data(pal_wr_data),
      .packed_idx(8'h00),
    .pegc_256(mix_pegc_256),
    .pal256_wr_en(mix_pal256_wr_en), .pal256_wr_idx(mix_pal256_wr_idx),
    .pal256_wr_chan(mix_pal256_wr_chan), .pal256_wr_data(mix_pal256_wr_data),
      .comp_rule(2'b00), .grph_disp(gfx_disp),
      .gfx_odd_line(gfx_odd_line), .line_double(line_double),
      .r_out(r_out), .g_out(g_out), .b_out(b_out)
  );

  // ==== STIMULUS ====
  integer errors = 0;
  integer i;

  task automatic fail(input [8*160-1:0] what);
    begin
      $display("FAIL %0s", what);
      errors = errors + 1;
    end
  endtask

  task automatic write_io(input [7:0] portnum, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = portnum;
      io_din  = data;
      io_wr   = 1'b1;
      @(negedge clk);
      io_wr   = 1'b0;
    end
  endtask

  task automatic gvram_grcg_w(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk);
      grcg_addr = a; grcg_din = d; grcg_we = 1'b1;
      @(negedge clk);
      grcg_we = 1'b0;
    end
  endtask

  task automatic gvram_tdw_fill(input [14:0] start_off, input integer nbytes,
                                input [7:0] tb, input [7:0] tr, input [7:0] tg, input [7:0] te);
    integer k;
    begin
      gvram_grcg_w(8'h7C, 8'h80);
      gvram_grcg_w(8'h7E, tb);
      gvram_grcg_w(8'h7E, tr);
      gvram_grcg_w(8'h7E, tg);
      gvram_grcg_w(8'h7E, te);
      for (k = 0; k < nbytes; k = k + 4) begin
        @(negedge clk);
        win_plane  = 2'd0;
        win_offset = start_off + k[14:0];
        cpu_din    = 32'hFFFF_FFFF;
        cpu_be     = 4'hF;
        cpu_write  = 1'b1;
        cpu_valid  = 1'b1;
        @(posedge clk); #1;
        while (!cpu_ready) begin @(posedge clk); #1; end
        @(negedge clk);
        cpu_valid = 1'b0; cpu_write = 1'b0;
      end
      while (gv_walk_cycle || gv_gr_owned || gv_eg_owned) @(posedge clk);
      gvram_grcg_w(8'h7C, 8'h00);
    end
  endtask

  task automatic write_tram(input [13:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      tram_cpu_addr = addr;
      tram_cpu_din = data;
      tram_cpu_we = 1;
      @(negedge clk);
      tram_cpu_we = 0;
    end
  endtask

  task automatic write_font(input [17:0] addr, input [15:0] data);
    begin
      @(negedge clk);
      font_ld_addr = addr;
      font_ld_data = data;
      font_ld_we = 1;
      @(negedge clk);
      font_ld_we = 0;
    end
  endtask

  // The GDC2 SCROLL transaction (tb_pc9821_scanout_frame_base's encoder, warranted there
  // against NP2kai bios/bios18.c:172-205 and vram/makegrex.c:32-35).
  task automatic write_scroll(input [14:0] start, input [13:0] lines);
    reg [15:0] sw, lw;
    begin
      sw = {1'b0, start} >> 1;
      lw = {2'd0, lines} << 4;
      write_io(8'hA2, 8'h70);
      write_io(8'hA0, sw[7:0]);
      write_io(8'hA0, sw[15:8]);
      write_io(8'hA0, lw[7:0]);
      write_io(8'hA0, lw[15:8]);
      write_io(8'hA0, 8'h00);
      write_io(8'hA0, 8'h00);
      write_io(8'hA0, 8'h00);
      write_io(8'hA0, 8'h00);
    end
  endtask

  task automatic spin_frame;
    begin
      while (o_frame_end) @(negedge clk_sys);
      while (!o_frame_end) @(negedge clk_sys);
    end
  endtask

  // ---- the expected colours (NP2kai / ITF ROM, never our RTL) ----
  // The power-on analogue table the ITF ROM writes (itf.rom 0x042F = NP2kai defanapal),
  // as {R,G,B} nibbles - tb_pc9821_scanout_pipeline's transcription.
  function automatic [11:0] itf_entry(input [3:0] i);
    begin
      case (i)
        4'h0: itf_entry = 12'h000;
        4'h1: itf_entry = 12'h007;
        4'h2: itf_entry = 12'h700;
        4'h3: itf_entry = 12'h707;
        4'h4: itf_entry = 12'h070;
        4'h5: itf_entry = 12'h077;
        4'h6: itf_entry = 12'h770;
        4'h7: itf_entry = 12'h777;
        4'h8: itf_entry = 12'h444;
        4'h9: itf_entry = 12'h00F;
        4'hA: itf_entry = 12'hF00;
        4'hB: itf_entry = 12'hF0F;
        4'hC: itf_entry = 12'h0F0;
        4'hD: itf_entry = 12'h0FF;
        4'hE: itf_entry = 12'hFF0;
        default: itf_entry = 12'hFFF;
      endcase
    end
  endfunction

  // 4-bit to 8-bit: nibble replication, {n,n} (NP2kai anapal1[i] = i * 0x11).
  function automatic [23:0] expand8(input [11:0] c);
    begin
      expand8 = { {c[11:8], c[11:8]}, {c[7:4], c[7:4]}, {c[3:0], c[3:0]} };
    end
  endfunction

  // rows_alt: GDC row r is green (index 4) when r is odd, red (2) when r mod 4 is 0 and blue (1) when it is 2, with
  // CSRFORM LR 0 so display line L is row L. Doubled: the odd line of a 200-line mode shows the graphics of the line above, under the text (NP2kai
  // p_2ie with skiplight 255, vram/sdraw.mcr:330-337 `c = q[x] >> 4; if (!c) c = p[x] + NP2PALS_TXT;`).
  function automatic [23:0] want_rgb(input [8:0] L, input m200, input dbl, input alt);
    reg [8:0] g;
    begin
      g = (m200 && dbl) ? {L[8:1], 1'b0} : L;
      if (!L[4]) want_rgb = 24'hFFFFFF;
      else if (m200 && L[0] && !dbl) want_rgb = 24'h000000;
      else want_rgb = expand8(itf_entry(!alt ? 4'd2 : g[0] ? 4'd4 : g[1] ? 4'd1 : 4'd2));
    end
  endfunction

  integer pix_checked = 0;
  integer pix_errors = 0;
  reg     check_pixels = 1'b0;
  reg     exp_200 = 1'b0;
  reg     rows_alt = 1'b0;
  reg [23:0] want;
  always @(posedge clk) begin
    if (check_pixels && pixel_ce && pix_h_active && pix_v_active) begin
      pix_checked = pix_checked + 1;
      want = want_rgb(o_vline, exp_200, line_double, rows_alt);
      if ({r_out, g_out, b_out} !== want) begin
        pix_errors = pix_errors + 1;
        if (pix_errors <= 12)
          $display("FAIL pixel vline=%0d hdot=%0d got %02x%02x%02x want %06x (%0s mode, %0s line, %0s row)",
                   o_vline, o_hdot, r_out, g_out, b_out, want,
                   exp_200 ? "200" : "400", o_vline[0] ? "odd" : "even",
                   o_vline[4] ? "space" : "block");
      end
    end
  end

  integer fetch_checked = 0;
  integer fetch_errors = 0;
  reg     check_fetches = 1'b0;
  reg [8:0] armed_vline = 9'd0;
  reg       armed_in_window = 1'b0;
  reg       sel_before_tick = 1'b0;
  reg       check_sel_next = 1'b0;
  reg       exp_swap_next = 1'b0;
  reg [8:0] sel_vline = 9'd0;
  always @(posedge clk) begin
    if (check_sel_next) begin
      check_sel_next <= 1'b0;
      if ((line_sel !== sel_before_tick) !== exp_swap_next) begin
        fetch_errors = fetch_errors + 1;
        if (fetch_errors <= 8)
          $display("FAIL line_sel swap after tick vline=%0d: swapped=%b, expected %b (%0s mode%0s)",
                   sel_vline, line_sel !== sel_before_tick, exp_swap_next,
                   exp_200 ? "200" : "400", line_double ? ", Doubled" : "");
      end
    end
    if (scan_line_tick) begin
      if (armed_in_window) begin
        fetch_checked = fetch_checked + 1;
        sel_before_tick <= line_sel;
        exp_swap_next   <= !(line_double && exp_200 && armed_vline[0]);
        sel_vline       <= armed_vline;
        check_sel_next  <= 1'b1;
      end
      if (check_fetches && (gfx_odd_line !== (exp_200 && o_vline[0]))) begin
        fetch_errors = fetch_errors + 1;
        $display("FAIL gfx_odd_line=%b at tick vline=%0d, expected %b (MODE FF1 bit 4 = %b)",
                 gfx_odd_line, o_vline, exp_200 && o_vline[0], exp_200);
      end
      armed_vline = o_vline;
      armed_in_window = check_fetches;
    end
  end

  task automatic check_frame;
    begin
      wait (o_vline == 9'd439 && o_hdot == 10'd800);
      pix_checked = 0; pix_errors = 0;
      fetch_checked = 0; fetch_errors = 0;
      check_pixels = 1'b1;
      check_fetches = 1'b1;
      wait (o_vline == 9'd400);
      check_pixels = 1'b0;
      wait (o_vline == 9'd439 && o_hdot == 10'd800);
      check_fetches = 1'b0;
      wait (o_vline == 9'd0);
      if (pix_checked !== 256000)
        fail("pixel checker did not see exactly 400 x 640 active dots");
      if (fetch_checked !== 440)
        fail("fetch checker did not see exactly 440 line-tick intervals");
      errors = errors + pix_errors + fetch_errors;
      if (pix_errors == 0 && fetch_errors == 0)
        $display("  ok: %0d dots and %0d line fetches as expected (%0s mode%0s)",
                 pix_checked, fetch_checked, exp_200 ? "200-line" : "400-line", line_double ? ", Doubled" : "");
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    reset <= 1'b0;
    repeat (4) @(posedge clk);

    gvram_tdw_fill(15'd0, 32768, 8'h00, 8'hFF, 8'h00, 8'h00);

    for (i = 0; i < 8; i = i + 1) begin
      write_font(18'h208 + i[17:0], 16'hFFFF);
      write_font(18'h100 + i[17:0], 16'h0000);
    end
    for (i = 0; i < 4096; i = i + 1) begin
      write_tram(i[13:0] * 2,           ((i / 80) & 1) ? 8'h20 : 8'h41);
      write_tram(i[13:0] * 2 + 14'd1,   8'h00);
      write_tram(14'h2000 + i[13:0] * 2, 8'hE1);
    end

    write_io(8'h62, 8'h0D);
    write_io(8'h6A, 8'h01);
    write_io(8'hA2, 8'h0D);
    write_io(8'h68, 8'h08);
    wait (o_vline == 9'd410);
    write_scroll(15'd0, 14'd400);

    repeat (3) spin_frame;

    exp_200 = 1'b0;
    check_frame;

    wait (o_vline == 9'd410);
    write_io(8'h68, 8'h09);
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h01);
    write_scroll(15'd0, 14'd200);
    exp_200 = 1'b1;
    repeat (3) spin_frame;
    check_frame;

    // Doubled, on rows of two colours with CSRFORM LR 0: the odd line repeats the even line above it, not the next GDC
    // row; with MODE FF1 bit 4 clear it changes nothing.
    for (i = 0; i < 409; i = i + 1) begin
      gvram_tdw_fill(15'(i * 80), 80,
                     (i % 4 == 2) ? 8'hFF : 8'h00,
                     (i % 4 == 0) ? 8'hFF : 8'h00,
                     (i % 2 == 1) ? 8'hFF : 8'h00,
                     8'h00);
    end
    gvram_tdw_fill(15'(409 * 80), 48, 8'h00, 8'h00, 8'hFF, 8'h00);
    wait (o_vline == 9'd410);
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h00);
    write_scroll(15'd0, 14'd400);
    rows_alt = 1'b1;
    line_double = 1'b1;
    repeat (3) spin_frame;
    check_frame;

    wait (o_vline == 9'd410);
    write_io(8'h68, 8'h08);
    exp_200 = 1'b0;
    repeat (3) spin_frame;
    check_frame;

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_INTERLEAVE_200: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_INTERLEAVE_200: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_INTERLEAVE_200: TIMEOUT");
  end

endmodule

`default_nettype wire
