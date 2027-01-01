`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_RASTER_PALETTE: an analogue palette write reaches the raster lines scanned after it, not the next frame: the raster split a game makes (its VSYNC handler writes palette A in the vertical blank, a PIT one-shot writes palette B in the horizontal blank of raster line 105 and palette C in that of line 346, all sixteen entries each time through 0xA8/0xAA/0xAC/0xAE), run on the REAL pc9821_gdc_text, pc9821_gvram line buffer and pc9821_video_mixer for three frames, shows palette A on raster lines 0-104, B on lines 107-345 and C on lines 348-399 at entry 0 and entry 9 in the last frame, as NP2kai draws it (io/gdc.c gdc_setanalogpal logs each write with its frame clock and vram/scrndraw.c rasterdraw applies it from the next line pair) and as MAME does (src/mame/nec/pc9801.cpp pc9801rs_a0_w: update_partial at the write's vpos); the two lines after each write, where the references' line quantisation differs, are not asserted. An analogue write made INSIDE a line reaches the dots after it in that line, as the real Xe10 shows it (XE10T /RASTER's TOGGLE phase, docs/probes/XE10T-XE10-RASTER.TXT:27 `P RASTER TOGGLE frames=283`, the blue channel toggled mid-line and filmed as dashes): with entry 0 grey (4,4,4), 0xAE written F at dot 100 and 0 at dot 400 of raster line 250 in each of three frames, the last frame's line 250 shows 444444 at dot 60, 4444FF at dot 300 and 444400 at dot 600. And an 8-colour DIGITAL palette write reaches the dots after it inside its own line, as the real Xe10 shows it (XE10T /RASTER's DTOGGLE phase, docs/probes/XE10T-XE10-RASTER.TXT:28 `P RASTER DTOGGLE frames=283`, filmed as staggered blue/black dashes about one `out` long), not at the next frame as both references draw it: with 0x6A = 00 and 0xAE written 0x14 at dot 100 and 0x04 at dot 400 of raster line 200 in each of three frames, the last frame's line 200 shows digital entry 0 black at dot 60, blue at dot 300 and black at dot 600.

`default_nettype none

module tb_pc9821_raster_palette;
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
  wire [15:0] dbg_wk_skips;
  wire        text_opaque, text_cell;
  wire [11:0] text_colour;
  wire  [9:0] pix_dot;
  wire        pix_h_active, pix_v_active;
  wire        gfx_mode16;
  wire [31:0] gfx_dig;
  wire        pal_wr_en;
  wire [3:0]  pal_wr_idx;
  wire [1:0]  pal_wr_chan;
  wire [3:0]  pal_wr_data;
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
  wire gfx_odd_line;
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
  reg         grcg_we = 1'b0;
  reg  [7:0]  grcg_addr = 8'd0, grcg_din = 8'd0;
  wire [31:0] line_data;
  wire        line_sel, line_ready;
  wire [6:0]  line_rd_addr;
  wire        line_rd_sel;

  localparam [31:0] GVRAM_BASE = 32'h0300_0000;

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
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready));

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
      .r_out(r_out), .g_out(g_out), .b_out(b_out)
  );

  // ==== STIMULUS ====
  integer errors = 0;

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

  task automatic cpu_store(input [1:0] plane, input [14:0] off,
                           input [31:0] data, input [3:0] be);
    begin
      @(negedge clk);
      win_plane  = plane;
      win_offset = off;
      cpu_din    = data;
      cpu_be     = be;
      cpu_write  = 1'b1;
      cpu_valid  = 1'b1;
      @(posedge clk);
      #1;
      while (!cpu_ready) begin
        @(posedge clk);
        #1;
      end
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_write = 1'b0;
      cpu_be    = 4'hF;
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic put_byte(input [1:0] plane, input [14:0] off, input [7:0] val);
    begin
      cpu_store(plane, off, {24'd0, val} << (off[1:0] * 8), 4'b0001 << off[1:0]);
    end
  endtask

  function automatic [11:0] pal_a(input [3:0] k);
    pal_a = {k, 4'd3, 4'd15 - k};
  endfunction
  function automatic [11:0] pal_b(input [3:0] k);
    pal_b = {4'd15 - k, 4'd12, k};
  endfunction
  function automatic [11:0] pal_c(input [3:0] k);
    pal_c = {k ^ 4'd5, 4'd7, k};
  endfunction
  function automatic [11:0] pal_of(input [1:0] which, input [3:0] k);
    pal_of = (which == 2'd0) ? pal_a(k) : (which == 2'd1) ? pal_b(k) : pal_c(k);
  endfunction

  // 4-bit to 8-bit: nibble replication, {n,n} (NP2kai anapal1[i] = i * 0x11).
  function automatic [23:0] expand8(input [11:0] c);
    expand8 = { {c[11:8], c[11:8]}, {c[7:4], c[7:4]}, {c[3:0], c[3:0]} };
  endfunction

  task automatic write_table(input [1:0] which);
    integer k;
    reg [11:0] e;
    begin
      for (k = 0; k < 16; k = k + 1) begin
        e = pal_of(which, k[3:0]);
        write_io(8'hA8, k[7:0]);
        write_io(8'hAA, {4'h0, e[7:4]});
        write_io(8'hAC, {4'h0, e[11:8]});
        write_io(8'hAE, {4'h0, e[3:0]});
      end
    end
  endtask

  localparam [9:0] SPLIT_B = 10'd105;
  localparam [9:0] SPLIT_C = 10'd346;
  localparam [9:0] VBL     = 10'd400;
  localparam [9:0] HBL     = 10'd640;

  task automatic wait_at(input [9:0] line, input [9:0] dot);
    begin
      while (!((o_vline == line) && (o_hdot == dot))) @(negedge clk);
    end
  endtask

  reg [23:0] cap0 [0:399];
  reg [23:0] cap9 [0:399];
  reg [7:0]  cap_f [0:399];
  reg [7:0]  frame_no = 8'd0;
  always @(posedge clk) begin
    if (pixel_ce && pix_h_active && pix_v_active && (o_vline < 10'd400)) begin
      if (o_hdot == 10'd4)  cap0[o_vline[8:0]] <= {r_out, g_out, b_out};
      if (o_hdot == 10'd28) begin
        cap9[o_vline[8:0]]  <= {r_out, g_out, b_out};
        cap_f[o_vline[8:0]] <= frame_no;
      end
    end
    if (pixel_ce && o_frame_end) frame_no <= frame_no + 8'd1;
  end

  localparam [9:0] DLINE = 10'd200;
  localparam [9:0] DW_ON = 10'd100;
  localparam [9:0] DW_OFF = 10'd400;
  reg [23:0] dcap [0:2];
  reg [7:0]  dcap_f [0:2];
  always @(posedge clk) begin
    if (pixel_ce && pix_h_active && pix_v_active && (o_vline == DLINE)) begin
      if (o_hdot == 10'd60)  begin dcap[0] <= {r_out, g_out, b_out}; dcap_f[0] <= frame_no; end
      if (o_hdot == 10'd300) begin dcap[1] <= {r_out, g_out, b_out}; dcap_f[1] <= frame_no; end
      if (o_hdot == 10'd600) begin dcap[2] <= {r_out, g_out, b_out}; dcap_f[2] <= frame_no; end
    end
  end

  localparam [9:0] ALINE = 10'd250;
  reg [23:0] acap [0:2];
  reg [7:0]  acap_f [0:2];
  always @(posedge clk) begin
    if (pixel_ce && pix_h_active && pix_v_active && (o_vline == ALINE)) begin
      if (o_hdot == 10'd60)  begin acap[0] <= {r_out, g_out, b_out}; acap_f[0] <= frame_no; end
      if (o_hdot == 10'd300) begin acap[1] <= {r_out, g_out, b_out}; acap_f[1] <= frame_no; end
      if (o_hdot == 10'd600) begin acap[2] <= {r_out, g_out, b_out}; acap_f[2] <= frame_no; end
    end
  end

  integer f, l, bad;
  reg [1:0]  due;
  reg [23:0] want0, want9;
  reg [7:0]  last_frame;

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    reset <= 1'b0;
    repeat (4) @(posedge clk);

    write_io(8'h62, 8'h0D);
    write_io(8'h68, 8'h08);
    write_io(8'h6A, 8'h01);
    write_io(8'hA2, 8'h0D);
    write_io(8'hA2, 8'h70);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h19);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);
    write_io(8'hA0, 8'h00);

    for (l = 0; l < 400; l = l + 1) begin
      put_byte(2'd0, 15'(l * 80 + 3), 8'hFF);
      put_byte(2'd3, 15'(l * 80 + 3), 8'hFF);
    end

    for (f = 0; f < 3; f = f + 1) begin
      wait_at(VBL, 10'd0);
      write_table(2'd0);
      wait_at(SPLIT_B, HBL);
      write_table(2'd1);
      wait_at(SPLIT_C, HBL);
      write_table(2'd2);
    end
    wait_at(VBL, 10'd0);
    last_frame = cap_f[399];

    bad = 0;
    for (l = 0; l < 400; l = l + 1) begin
      if ((l == int'(SPLIT_B)) || (l == int'(SPLIT_B) + 1) || (l == int'(SPLIT_C)) || (l == int'(SPLIT_C) + 1))
        continue;
      due = (l < SPLIT_B) ? 2'd0 : (l < SPLIT_C) ? 2'd1 : 2'd2;
      want0 = expand8(pal_of(due, 4'd0));
      want9 = expand8(pal_of(due, 4'd9));
      if (cap_f[l] !== last_frame) begin
        $display("FAIL raster line %0d was not captured in the last frame (frame %0d, last %0d)",
                 l, cap_f[l], last_frame);
        bad = bad + 1;
      end else if ((cap0[l] !== want0) || (cap9[l] !== want9)) begin
        if (bad < 12)
          $display("FAIL raster line %0d: entry 0 %06x entry 9 %06x, palette %s due (%06x / %06x; NP2kai rasterdraw / MAME update_partial)",
                   l, cap0[l], cap9[l], (due == 2'd0) ? "A" : (due == 2'd1) ? "B" : "C",
                   want0, want9);
        bad = bad + 1;
      end
    end
    if (bad != 0) begin
      $display("  (%0d of 396 checked raster lines show the wrong palette)", bad);
      errors = errors + bad;
    end

    // ---- the 16-colour ANALOGUE palette written mid-line, the machine's TOGGLE shape ----
    // The probe's TOGGLE phase sets entry 0 to grey (4,4,4) and then toggles its blue channel
    // alone (`out 0xAE`) inside a band of lines; the Xe10 shows dashes of (4,4,F) and (4,4,0)
    write_io(8'hA8, 8'h00);
    write_io(8'hAA, 8'h04);
    write_io(8'hAC, 8'h04);
    write_io(8'hAE, 8'h04);
    for (f = 0; f < 3; f = f + 1) begin
      wait_at(ALINE, DW_ON);
      write_io(8'hAE, 8'h0F);
      wait_at(ALINE, DW_OFF);
      write_io(8'hAE, 8'h00);
      wait_at(ALINE, HBL);
      write_io(8'hAE, 8'h04);
    end
    wait_at(VBL, 10'd0);
    last_frame = acap_f[2];
    if ((acap_f[0] !== last_frame) || (acap_f[1] !== last_frame)) begin
      $display("FAIL analogue: line %0d was not captured whole in the last frame (%0d/%0d/%0d)",
               ALINE, acap_f[0], acap_f[1], last_frame);
      errors = errors + 1;
    end
    if (acap[0] !== 24'h444444) begin
      $display("FAIL analogue: line %0d dot 60 (before the B = F write) is %06x, want grey 444444", ALINE, acap[0]);
      errors = errors + 1;
    end
    if (acap[1] !== 24'h4444FF) begin
      $display("FAIL analogue: line %0d dot 300 (after B = F at dot 100) is %06x, want 4444FF - the Xe10 shows an analogue write inside its line (XE10T-XE10-RASTER.TXT TOGGLE)", ALINE, acap[1]);
      errors = errors + 1;
    end
    if (acap[2] !== 24'h444400) begin
      $display("FAIL analogue: line %0d dot 600 (after B = 0 at dot 400) is %06x, want 444400", ALINE, acap[2]);
      errors = errors + 1;
    end

    write_io(8'h6A, 8'h00);
    write_io(8'hAE, 8'h04);
    for (f = 0; f < 3; f = f + 1) begin
      wait_at(DLINE, DW_ON);
      write_io(8'hAE, 8'h14);
      wait_at(DLINE, DW_OFF);
      write_io(8'hAE, 8'h04);
    end
    wait_at(VBL, 10'd0);
    last_frame = dcap_f[2];
    if ((dcap_f[0] !== last_frame) || (dcap_f[1] !== last_frame)) begin
      $display("FAIL digital: line %0d was not captured whole in the last frame (%0d/%0d/%0d)",
               DLINE, dcap_f[0], dcap_f[1], last_frame);
      errors = errors + 1;
    end
    if (dcap[0] !== 24'h000000) begin
      $display("FAIL digital: line %0d dot 60 (before the 0x14 write) is %06x, want black 000000", DLINE, dcap[0]);
      errors = errors + 1;
    end
    if (dcap[1] !== 24'h0000FF) begin
      $display("FAIL digital: line %0d dot 300 (after 0xAE = 0x14 at dot 100) is %06x, want blue 0000FF - the Xe10 shows a digital write inside its line (XE10T-XE10-RASTER.TXT DTOGGLE)", DLINE, dcap[1]);
      errors = errors + 1;
    end
    if (dcap[2] !== 24'h000000) begin
      $display("FAIL digital: line %0d dot 600 (after 0xAE = 0x04 at dot 400) is %06x, want black 000000", DLINE, dcap[2]);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_RASTER_PALETTE: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_RASTER_PALETTE: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_RASTER_PALETTE: TIMEOUT");
  end

endmodule

`default_nettype wire
