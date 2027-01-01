`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The 200-line graphics/text interleave on an ODD VTOTAL (441: defsyncm24 with one added back-porch line, y = lf + vs + vfp + vbp per NP2kai io/gdc.c:370-444). NP2kai keys both the fetch skip and the odd-line draw on the DISPLAY LINE parity (vram/makegrph.c:155, vram/sdraw.mcr:199-243 p_2i), but our scanout's tick at the end of raster line L feeds display line (L+2) mod VTOTAL (the +2 pipeline) and the wrap SUBTRACTS the odd VTOTAL, flipping parity at the two end-of-frame ticks: the fetch gate must key on the FEED line's parity or display line 0 loses its fetch and shows the stale ping-pong buffer at the top of every frame. Byte-exact frame over a scene where the loss is unmistakable (all-transparent bench-loaded space text; GVRAM row 0 = ITF blue itf_entry(1), every other row = ITF red itf_entry(2), itf.rom 0x042F = NP2kai defanapal; SCROLL start 0 / lines 0 never expires - makegrex.c:35-51 - with CSRFORM lr-1 = 0 so display line L shows GDC row L (deliberate: the lr = 2 pairing MASKS the loss behind its pair partner's identical row - observed on the pre-fix tree): line 0 must be blue, even lines 2..398 red, odd lines black, the port-B beat count 80 or 0 per tick by the FEED line's parity, and pc9821_crtc's gfx_odd_line must carry the feed parity AT THE TICK. FAIL-FIRST on the pre-fix tree (this file builds and runs unchanged there): the pixel check at vline 0, the wrap-tick beat counts at vline 439/440 and the seam value at those ticks all fire. Expected values from NP2kai and the ITF ROM only; the SYNC arithmetic is tb_pc9821_gdc_sync_raster's np2_sync_geometry, the +2 pipeline tb_pc9821_video_frame's, the even-VTOTAL interleave tb_pc9821_interleave_200's.

`default_nettype none

module tb_pc9821_interleave_odd_vtotal;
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

  pc9821_gvram_dut u_gvram (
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
      .gfx_odd_line(gfx_odd_line),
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
      .gfx_odd_line(gfx_odd_line),
      .r_out(r_out), .g_out(g_out), .b_out(b_out)
  );

  // ==== THE GUEST GEOMETRY THIS CASE PROGRAMS (NP2kai's names) ====
  localparam integer B_HTOTAL  = 848;
  localparam integer B_VTOTAL  = 441;
  localparam integer B_VACTIVE = 400;

  function automatic parity_feed(input [9:0] L);
    begin
      parity_feed = (((L + 2) % B_VTOTAL) & 1);
    end
  endfunction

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
  // against NP2kai bios/bios18.c:172-205 and vram/makegrex.c:32-35). lines = 0 is the
  // never-expiring partition 1: our gdc2's g_no_switch_w (g_lines1_w == 0) and NP2kai's
  // `remain = 0` -> 0xffffffff countdown both run the start to the screen end.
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

  // The guest's SYNC transaction: the command byte on 0x62, then the block's eight bytes
  // on 0x60 in arrival order (NP2kai gdc_work stores each into para[ptr++],
  // io/gdc.c:341-345). 0x0F is the SYNC_ON form (tb_pc9821_gdc_sync_raster's encoder).
  task automatic write_sync;
    begin
      write_io(8'h62, 8'h0F);
      write_io(8'h60, 8'h10);
      write_io(8'h60, 8'h4e);
      write_io(8'h60, 8'h07);
      write_io(8'h60, 8'h25);
      write_io(8'h60, 8'h07);
      write_io(8'h60, 8'h07);
      write_io(8'h60, 8'h90);
      write_io(8'h60, 8'h69);
    end
  endtask

  task automatic spin_frame;
    begin
      while (o_frame_end) @(negedge clk_sys);
      while (!o_frame_end) @(negedge clk_sys);
    end
  endtask

  // ---- the expected colours (NP2kai / ITF ROM, never our RTL) ----
  // The power-on analogue table the ITF ROM writes (itf.rom 0x042F = NP2kai defanapal,
  // io/gdc.c:57-59), as {R,G,B} nibbles - tb_pc9821_scanout_pipeline's transcription.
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

  function automatic [23:0] want_rgb(input [9:0] L);
    begin
      if (L[0])       want_rgb = 24'h000000;
      else if (L == 10'd0) want_rgb = expand8(itf_entry(4'd1));
      else                 want_rgb = expand8(itf_entry(4'd2));
    end
  endfunction

  integer pix_checked = 0;
  integer pix_errors = 0;
  reg     check_pixels = 1'b0;
  reg     exp_200 = 1'b0;
  reg [23:0] want;
  always @(posedge clk) begin
    if (check_pixels && pixel_ce && pix_h_active && pix_v_active) begin
      pix_checked = pix_checked + 1;
      want = want_rgb(o_vline);
      if ({r_out, g_out, b_out} !== want) begin
        pix_errors = pix_errors + 1;
        if (pix_errors <= 12)
          $display("FAIL pixel vline=%0d hdot=%0d got %02x%02x%02x want %06x (%0s mode, %0s line, row %0d)",
                   o_vline, o_hdot, r_out, g_out, b_out, want,
                   exp_200 ? "200" : "400", o_vline[0] ? "odd" : "even",
                   o_vline);
      end
    end
  end

  integer fetch_checked = 0;
  integer fetch_errors = 0;
  reg     check_fetches = 1'b0;
  reg [9:0] armed_vline = 10'd0;
  reg       armed_in_window = 1'b0;
  reg       sel_before_tick = 1'b0;
  reg       check_sel_next = 1'b0;
  reg [9:0] sel_vline = 10'd0;
  always @(posedge clk) begin
    if (check_sel_next) begin
      check_sel_next <= 1'b0;
      if (line_sel === sel_before_tick) begin
        fetch_errors = fetch_errors + 1;
        if (fetch_errors <= 8)
          $display("FAIL line_sel did not swap after tick vline=%0d (fetch stalled)",
                   sel_vline);
      end
    end
    if (scan_line_tick) begin
      if (armed_in_window) begin
        fetch_checked = fetch_checked + 1;
        sel_before_tick <= line_sel;
        sel_vline       <= armed_vline;
        check_sel_next  <= 1'b1;
      end
      if (check_fetches &&
          (gfx_odd_line !== (exp_200 && parity_feed(o_vline)))) begin
        fetch_errors = fetch_errors + 1;
        $display("FAIL gfx_odd_line=%b at tick vline=%0d (feeds display line %0d), expected %b (MODE FF1 bit 4 = %b)",
                 gfx_odd_line, o_vline,
                 (o_vline + 2) % B_VTOTAL,
                 exp_200 && parity_feed(o_vline), exp_200);
      end
      armed_vline = o_vline;
      armed_in_window = check_fetches;
    end
  end

  task automatic check_frame;
    begin
      wait (o_vline == 10'd439 && o_hdot == 10'd800);
      pix_checked = 0; pix_errors = 0;
      fetch_checked = 0; fetch_errors = 0;
      check_pixels = 1'b1;
      check_fetches = 1'b1;
      wait (o_vline == 10'd400);
      check_pixels = 1'b0;
      wait (o_vline == 10'd439 && o_hdot == 10'd800);
      check_fetches = 1'b0;
      wait (o_vline == 10'd0);
      if (pix_checked !== 256000)
        fail("pixel checker did not see exactly 400 x 640 active dots");
      if (fetch_checked !== 441)
        fail("fetch checker did not see exactly 441 line-tick intervals");
      errors = errors + pix_errors + fetch_errors;
      if (pix_errors == 0 && fetch_errors == 0)
        $display("  ok: %0d dots and %0d line fetches as expected (200-line mode, VTOTAL %0d)",
                 pix_checked, fetch_checked, B_VTOTAL);
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    reset <= 1'b0;
    repeat (4) @(posedge clk);

    gvram_tdw_fill(15'd0, 80, 8'hFF, 8'h00, 8'h00, 8'h00);
    gvram_tdw_fill(15'd80, 32688, 8'h00, 8'hFF, 8'h00, 8'h00);

    for (i = 0; i < 8; i = i + 1)
      write_font(18'h100 + i[17:0], 16'h0000);
    for (i = 0; i < 4096; i = i + 1) begin
      write_tram(i[13:0] * 2,           8'h20);
      write_tram(14'h2000 + i[13:0] * 2, 8'hE1);
    end

    write_sync;
    write_io(8'h62, 8'h0D);
    write_io(8'h6A, 8'h01);
    write_io(8'hA2, 8'h0D);
    write_io(8'h68, 8'h09);
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h00);
    wait (o_vline == 10'd410);
    write_scroll(15'd0, 14'd0);
    exp_200 = 1'b1;

    repeat (3) spin_frame;

    check_frame;

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_INTERLEAVE_ODD_VTOTAL: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_INTERLEAVE_ODD_VTOTAL: FAIL (%0d errors)", errors);
  end

  initial begin
    #250_000_000;
    $fatal(1, "TB_PC9821_INTERLEAVE_ODD_VTOTAL: TIMEOUT");
  end

endmodule

`default_nettype wire
