`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_VIDEO_MIXER:
// The graphics side of the scanout: the four planes fold to the 4-bit index {E,G,R,B} -- one bit per lane per dot, B bit 0, R bit 1, G bit 2, E bit 3, MSB first -- the palette reads that index out of the 16-entry analogue table or, in 8-colour digital mode, out of the pack the machine's own power-on bytes imply (0xA8/AA/AC/AE = 37/15/26/04 -> black, blue, red, magenta, green, cyan, yellow, white), a 256-colour index bypasses the fold into the 256-entry FULL-byte table (NP2kai pal_make9821 renders the bytes verbatim) whose registered read delays BOTH arms by one clk_sys in 256-colour mode only - the uniform one-dot delay, with the boundary capture still showing the old TEXT dot - while the 16-colour path moves not one dot (a 24-vector sweep against the closed-form old path), the 256-colour index is the full 8-bit byte (0x16 is not 0x06), and the 200-line odd-line gate is dropped in packed mode and kept in 16-colour mode, and the D4 compositor puts an opaque text dot over the graphics pixel, shows graphics under a transparent one, and changes its answer when the rule select is flipped. The 4-bit level n renders as {n,n}, which lands within one code of the Xe10's analog output at every step (docs/probes/LNX-XE10-RGBDAC.TXT), through the text colour and through the path the capture measured, graphics dots through the 16-colour analog palette (FAIL-FIRST, checked by a mutant: a graphics expansion of {n,0} fails it).


`default_nettype none

module tb_pc9821_video_mixer;

  integer errors = 0;
  integer p, d, k;
  reg [11:0] c;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  // ==== DUT ====
  reg  [31:0] column = 32'h0;
  reg  [2:0]  dot = 3'd0;
  wire [3:0]  fold_idx;
  pc9821_plane_fold u_fold (
      .column(column), .dot(dot), .idx(fold_idx)
  );

  reg  [7:0]  pal_idx = 8'h0;
  reg         pal_mode16 = 1'b1;
  reg  [31:0] pal_dig = 32'h0;
  reg         pwe = 1'b0;
  reg  [3:0]  pwid = 4'd0;
  reg  [1:0]  pwch = 2'd0;
  reg  [3:0]  pwdat = 4'd0;
  reg         p256_we = 1'b0;
  reg  [7:0]  p256_widx = 8'd0, p256_wdata = 8'd0;
  reg  [1:0]  p256_wchan = 2'd0;
  reg  [7:0]  pal_idx256 = 8'd0;
  wire [23:0] pal_colour256;
  wire [11:0] pal_colour;
  pc9821_gfx_palette u_pal (
      .clk(clk),
      .idx(pal_idx), .mode16(pal_mode16), .dig(pal_dig),
      .we(pwe), .widx(pwid), .wchan(pwch), .wdata(pwdat),
      .colour(pal_colour),
      .p256_we(p256_we), .p256_widx(p256_widx),
      .p256_wchan(p256_wchan), .p256_wdata(p256_wdata),
      .idx256(pal_idx256), .colour256(pal_colour256)
  );

  reg  [9:0]  dot_x = 10'd0;
  reg         h_active = 1'b0, v_active = 1'b0;
  reg         text_opaque = 1'b0, text_cell = 1'b0;
  reg  [11:0] text_colour = 12'h0;
  reg  [31:0] line_data = 32'h0;
  reg         line_ready = 1'b0;
  reg         line_sel = 1'b0;
  wire [6:0]  line_rd_addr;
  wire        line_rd_sel;
  reg         fold_bypass = 1'b0;
  reg  [7:0]  packed_idx = 8'h0;
  reg  [1:0]  comp_rule = 2'b00;
  reg         grph_disp = 1'b0;
  reg         mwe = 1'b0;
  reg  [3:0]  mwid = 4'd0;
  reg  [1:0]  mwch = 2'd0;
  reg  [3:0]  mwdat = 4'd0;
  reg         mix_pegc_256 = 1'b0;
  reg         gfx_odd_line = 1'b0;
  reg         m256we = 1'b0;
  reg  [7:0]  m256wid = 8'd0, m256wdat = 8'd0;
  reg  [1:0]  m256wch = 2'd0;
  wire [7:0]  r_out, g_out, b_out;
  pc9821_video_mixer u_mix (
      .clk(clk),
      .dot_x(dot_x), .h_active(h_active), .v_active(v_active),
      .text_opaque(text_opaque), .text_cell(text_cell), .text_colour(text_colour),
      .line_data(line_data), .line_ready(line_ready), .line_sel(line_sel),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .pal_mode16(pal_mode16), .pal_dig(pal_dig),
      .pal_wr_en(mwe), .pal_wr_idx(mwid), .pal_wr_chan(mwch),
      .pal_wr_data(mwdat),
      .pegc_256(mix_pegc_256),
      .fold_bypass(fold_bypass), .packed_idx(packed_idx),
      .pal256_wr_en(m256we), .pal256_wr_idx(m256wid),
      .pal256_wr_chan(m256wch), .pal256_wr_data(m256wdat),
      .comp_rule(comp_rule), .grph_disp(grph_disp), .gfx_odd_line(gfx_odd_line),
      .r_out(r_out), .g_out(g_out), .b_out(b_out)
  );

  initial begin
    #1_000_000;
    $display("FAIL watchdog: the video mixer bench did not finish");
    $fatal(1, "timeout");
  end

  // ==== STIMULUS ====
  task automatic fail(input [8*96-1:0] message);
    begin
      $display("FAIL: %0s", message);
      errors = errors + 1;
    end
  endtask

  // Nibble replication {n,n} (NP2kai anapal1[i] = i * 0x11).
  function automatic [23:0] expand(input [11:0] v);
    begin
      expand = { {v[11:8], v[11:8]}, {v[7:4], v[7:4]}, {v[3:0], v[3:0]} };
    end
  endfunction

  function automatic [11:0] want_analogue(input [3:0] i);
    begin
      want_analogue = { i, 4'hF - i, i ^ 4'h5 };
    end
  endfunction

  // The machine's power-on digital bytes (docs/probes/R10.TXT: 0xA8/AA/AC/AE = 37/15/26/04) and the 8 colours NP2kai's pack expansion implies.
  function automatic [11:0] want_digital(input [2:0] i);
    begin
      case (i)
        3'd0: want_digital = 12'h000;
        3'd1: want_digital = 12'h00F;
        3'd2: want_digital = 12'hF00;
        3'd3: want_digital = 12'hF0F;
        3'd4: want_digital = 12'h0F0;
        3'd5: want_digital = 12'h0FF;
        3'd6: want_digital = 12'hFF0;
        default: want_digital = 12'hFFF;
      endcase
    end
  endfunction

  // NP2kai `defanapal`; the ITF seeds the same table at itf.rom 0x042F.
  // NP2kai passes `pal>>8` to green, `pal>>4` to red and `pal` to blue.
  function automatic [11:0] defanapal(input [3:0] i);
    begin
      case (i)
        4'h0: defanapal = 12'h000;
        4'h1: defanapal = 12'h007;
        4'h2: defanapal = 12'h700;
        4'h3: defanapal = 12'h707;
        4'h4: defanapal = 12'h070;
        4'h5: defanapal = 12'h077;
        4'h6: defanapal = 12'h770;
        4'h7: defanapal = 12'h777;
        4'h8: defanapal = 12'h444;
        4'h9: defanapal = 12'h00F;
        4'hA: defanapal = 12'hF00;
        4'hB: defanapal = 12'hF0F;
        4'hC: defanapal = 12'h0F0;
        4'hD: defanapal = 12'h0FF;
        4'hE: defanapal = 12'hFF0;
        default: defanapal = 12'hFFF;
      endcase
    end
  endfunction

  task automatic check_pixel(input [8*96-1:0] what, input [23:0] want);
    begin
      @(posedge clk);
      #1;
      if ({r_out, g_out, b_out} !== want) begin
        $display("FAIL: %0s -> %02x%02x%02x, expected %06x",
                 what, r_out, g_out, b_out, want);
        errors = errors + 1;
      end
    end
  endtask

  task automatic load_table(input [11:0] v [0:15]);
    integer j;
    begin
      for (j = 0; j < 16; j = j + 1) begin
        @(negedge clk);
        pwe = 1'b1; pwch = 2'd1; pwid = j[3:0]; pwdat = v[j][11:8];
        @(negedge clk);
        pwch = 2'd0; pwdat = v[j][7:4];
        @(negedge clk);
        pwch = 2'd2; pwdat = v[j][3:0];
        @(negedge clk);
        pwe = 1'b0;
      end
      @(negedge clk);
    end
  endtask

  task automatic load_mixer_table(input [11:0] v [0:15]);
    integer j;
    begin
      for (j = 0; j < 16; j = j + 1) begin
        @(negedge clk);
        mwe = 1'b1; mwch = 2'd1; mwid = j[3:0]; mwdat = v[j][11:8];
        @(negedge clk);
        mwch = 2'd0; mwdat = v[j][7:4];
        @(negedge clk);
        mwch = 2'd2; mwdat = v[j][3:0];
        @(negedge clk);
        mwe = 1'b0;
      end
      @(negedge clk);
    end
  endtask

  task automatic set256(input [7:0] e, input [7:0] r, input [7:0] g, input [7:0] b);
    begin
      @(negedge clk); m256we = 1'b1; m256wid = e; m256wch = 2'd1; m256wdat = r;
      @(negedge clk); m256wch = 2'd0; m256wdat = g;
      @(negedge clk); m256wch = 2'd2; m256wdat = b;
      @(negedge clk); m256we = 1'b0;
    end
  endtask

  task automatic sample_pixel(input [8*96-1:0] what, input [23:0] want);
    begin
      #1;
      if ({r_out, g_out, b_out} !== want) begin
        $display("FAIL: %0s -> %02x%02x%02x, expected %06x",
                 what, r_out, g_out, b_out, want);
        errors = errors + 1;
      end
    end
  endtask

  function automatic [23:0] want_old_path(input [31:0] ld, input [2:0] dx,
                                          input to, input tc, input [11:0] tcol,
                                          input [1:0] rule, input gd);
    reg [3:0]  fidx;
    reg [11:0] gcol, p12;
    begin
      fidx = {ld[8*3 + 7 - dx], ld[8*2 + 7 - dx],
              ld[8*1 + 7 - dx], ld[8*0 + 7 - dx]};
      gcol = defanapal(fidx);
      p12 = (rule[0] ? tc : to) ? tcol :
            ((gd && !rule[1]) ? gcol : 12'h000);
      want_old_path = { {p12[11:8], p12[11:8]},
                        {p12[7:4],  p12[7:4]},
                        {p12[3:0],  p12[3:0]} };
    end
  endfunction

  reg [11:0] tbl [0:15];

  // ==== CHECKS ====
  initial begin
    integer j;
    repeat (4) @(negedge clk);
    rst_n = 1;

    for (p = 0; p < 4; p = p + 1)
      for (d = 0; d < 8; d = d + 1) begin
        column = 32'h0;
        column[8*p +: 8] = 8'h80 >> d;
        dot = d[2:0];
        #1;
        if (fold_idx !== (4'b0001 << p)) begin
          $display("FAIL: plane %0d dot %0d folded to %x, expected %x",
                   p, d, fold_idx, 4'b0001 << p);
          errors = errors + 1;
        end
      end

    column = 32'hFFFF_FFFF;
    dot = 3'd0;
    #1;
    if (fold_idx !== 4'hF) begin
      $display("FAIL: all planes lit folded to %x, expected f", fold_idx);
      errors = errors + 1;
    end
    column = 32'h0;
    column[8*3 +: 8] = 8'h10;
    column[8*1 +: 8] = 8'h10;
    dot = 3'd3;
    #1;
    if (fold_idx !== 4'hA) begin
      $display("FAIL: E|R at dot 3 folded to %x, expected a", fold_idx);
      errors = errors + 1;
    end

    for (k = 0; k < 16; k = k + 1) tbl[k] = want_analogue(k[3:0]);
    load_table(tbl);
    pal_mode16 = 1'b1;
    for (k = 0; k < 16; k = k + 1) begin
      pal_idx = k[7:0];
      @(negedge clk);
      @(negedge clk);
      if (pal_colour !== want_analogue(k[3:0])) begin
        $display("FAIL: analogue entry %0d read %03x, expected %03x",
                 k, pal_colour, want_analogue(k[3:0]));
        errors = errors + 1;
      end
    end

    if (want_analogue(4'h8) == want_analogue(4'h0)) begin
      fail("the bench's own table does not distinguish entry 8 from entry 0");
    end

    pal_dig = {8'h37, 8'h15, 8'h26, 8'h04};
    pal_mode16 = 1'b0;
    for (k = 0; k < 8; k = k + 1) begin
      pal_idx = k[7:0];
      @(negedge clk);
      @(negedge clk);
      if (pal_colour !== want_digital(k[2:0])) begin
        $display("FAIL: digital colour %0d read %03x, expected %03x",
                 k, pal_colour, want_digital(k[2:0]));
        errors = errors + 1;
      end
    end
    pal_mode16 = 1'b1;
    pal_idx = 8'h01;
    @(negedge clk);
    @(negedge clk);
    if (pal_colour === want_digital(3'd1)) begin
      fail("the analogue and digital reads returned the same colour");
    end

    line_data = 32'h0;
    fold_bypass = 1'b0;
    packed_idx = 8'h06;
    text_opaque = 1'b0; text_cell = 1'b0; text_colour = 12'h000;
    dot_x = 10'd0;
    h_active = 1'b1; v_active = 1'b1;
    line_ready = 1'b1; grph_disp = 1'b1;
    comp_rule = 2'b00;
    check_pixel("an unbypassed packed pixel must not reach the palette",
                expand(defanapal(4'h0)));
    fold_bypass = 1'b1;
    check_pixel("a 256-colour packed pixel must reach the palette in place of the fold",
                expand(defanapal(4'h6)));
    packed_idx = 8'h16;
    check_pixel("the deferred PEGC bank bits must not change the 16-entry read",
                expand(defanapal(4'h6)));
    fold_bypass = 1'b0;

    // NP2kai's power-on table: index 1 is blue, 2 red, 4 green, 8 the intensity bank.
    pal_mode16 = 1'b1;
    fold_bypass = 1'b0;
    text_opaque = 1'b0; text_cell = 1'b0;
    grph_disp = 1'b1; line_ready = 1'b1;
    h_active = 1'b1; v_active = 1'b1;
    comp_rule = 2'b00;
    dot_x = 10'd0;
    for (p = 0; p < 4; p = p + 1) begin
      line_data = 32'h0;
      line_data[8*p +: 8] = 8'h80;
      @(posedge clk);
      #1;
      if ({r_out, g_out, b_out} !== expand(defanapal(4'b0001 << p))) begin
        $display("FAIL: plane %0d alone gave %02x%02x%02x, the table says %06x",
                 p, r_out, g_out, b_out, expand(defanapal(4'b0001 << p)));
        errors = errors + 1;
      end
    end
    line_data = 32'h0;
    line_data[8*0 +: 8] = 8'h80;
    line_data[8*3 +: 8] = 8'h80;
    @(posedge clk);
    #1;
    if ({r_out, g_out, b_out} !== expand(defanapal(4'h9))) begin
      $display("FAIL: B|E gave %02x%02x%02x, the table says %06x",
               r_out, g_out, b_out, expand(defanapal(4'h9)));
      errors = errors + 1;
    end

    line_data = 32'hFFFF_FFFF;
    text_colour = 12'hABC;
    grph_disp = 1'b1;
    line_ready = 1'b1;
    h_active = 1'b1; v_active = 1'b1;

    // Default rule (NP2kai p_2): an opaque text dot wins.
    comp_rule = 2'b00;
    text_opaque = 1'b1; text_cell = 1'b1;
    check_pixel("an opaque text dot must win over the graphics pixel",
                expand(12'hABC));
    text_opaque = 1'b0; text_cell = 1'b1;
    check_pixel("under the NP2kai rule a transparent dot shows graphics",
                expand(defanapal(4'hF)));

    comp_rule = 2'b01;
    check_pixel("flipping the rule select must make a visible cell opaque",
                expand(12'hABC));
    text_opaque = 1'b1; text_cell = 1'b1;
    check_pixel("under the cell rule a visible cell with a glyph is still opaque",
                expand(12'hABC));
    text_opaque = 1'b0; text_cell = 1'b0;
    check_pixel("under the cell rule an invisible cell shows graphics",
                expand(defanapal(4'hF)));

    // The third arm (text-only, NP2kai's p_1): graphics are not composited at
    // all, so a transparent dot is background rather than a graphics pixel.
    comp_rule = 2'b10;
    text_opaque = 1'b0; text_cell = 1'b0;
    check_pixel("the text-only arm must not show the graphics plane",
                24'h000000);
    text_opaque = 1'b1;
    check_pixel("the text-only arm still shows the text plane", expand(12'hABC));

    // Graphics display off: this core paints black under the text rather than
    // NP2kai's palette entry 0.
    comp_rule = 2'b00;
    text_opaque = 1'b0;
    grph_disp = 1'b0;
    check_pixel("graphics display off must blank the graphics plane",
                24'h000000);
    grph_disp = 1'b1;

    h_active = 1'b0;
    check_pixel("outside the active dots the output must be blanked",
                24'h000000);
    h_active = 1'b1;
    v_active = 1'b0;
    check_pixel("outside the active lines the output must be blanked",
                24'h000000);
    v_active = 1'b1;

    h_active = 1'b1;
    line_sel = 1'b0;
    dot_x = 10'd299;
    #1;
    if (line_rd_addr !== 7'd37) begin
      $display("FAIL: mid-column read address %0d, expected 37", line_rd_addr);
      errors = errors + 1;
    end
    if (line_rd_sel !== 1'b0) begin
      fail("the read buffer select did not follow the line buffer's own select");
    end
    line_sel = 1'b1;
    #1;
    if (line_rd_sel !== 1'b1) begin
      fail("the read buffer select did not follow the line buffer's own select");
    end
    dot_x = 10'd303;
    #1;
    if (line_rd_addr !== 7'd37) begin
      $display("FAIL: the last dot of a column must still read ITS column (got %0d)",
               line_rd_addr);
      errors = errors + 1;
    end
    dot_x = 10'd639;
    #1;
    if (line_rd_addr !== 7'd79) begin
      $display("FAIL: the last dot of the last column read address %0d, expected 79",
               line_rd_addr);
      errors = errors + 1;
    end
    h_active = 1'b0;
    dot_x = 10'd700;
    #1;
    if (line_rd_addr !== 7'd0) begin
      fail("the read address must be parked at column 0 outside the active dots");
    end

    // The 256-colour table stores full bytes per channel and the dot path renders them
    // verbatim (NP2kai pal_make9821 `p[i].p.g = pal[i*4+0]`, vram/palettes.c;
    // MAME sets_pen_color with the full bytes). The index is the FULL 8-bit packed byte.
    set256(8'h06, 8'h34, 8'h12, 8'h56);
    set256(8'h16, 8'hAA, 8'hBB, 8'hCC);
    mix_pegc_256 = 1'b1;
    fold_bypass = 1'b1;
    packed_idx = 8'h06;
    grph_disp = 1'b1; line_ready = 1'b1;
    h_active = 1'b1; v_active = 1'b1;
    text_opaque = 1'b0; text_cell = 1'b0; text_colour = 12'h000;
    comp_rule = 2'b00;
    @(negedge clk);
    check_pixel("the 256-colour arm renders FULL bytes (NP2kai pal_make9821)",
                24'h341256);
    packed_idx = 8'h16;
    @(negedge clk);
    check_pixel("the 256-colour index is the FULL byte (0x16 is not 0x06)",
                24'hAABBCC);
    packed_idx = 8'h06;

    text_opaque = 1'b1; text_colour = 12'h777;
    @(negedge clk); @(negedge clk);
    check_pixel("uniform delay: the text arm settles", 24'h777777);
    @(negedge clk);
    text_opaque = 1'b0; text_colour = 12'h123;
    packed_idx = 8'h16;
    sample_pixel("uniform delay: the boundary capture still shows the old TEXT dot",
                 24'h777777);
    @(negedge clk);
    sample_pixel("uniform delay: the next dot shows the new GRAPHICS dot",
                 24'hAABBCC);

    // The 200-line interleave is OFF in packed mode (qemu pc98-vga.c:4422-4438
    // copies rows directly; MAME walks them), so gfx_odd_line must not hide the
    // graphics arm here.
    gfx_odd_line = 1'b1;
    check_pixel("packed mode ignores the 200-line odd-line gate",
                24'hAABBCC);
    mix_pegc_256 = 1'b0;
    fold_bypass = 1'b0;
    check_pixel("16-colour mode keeps the odd-line gate (text over black)",
                24'h000000);
    gfx_odd_line = 1'b0;
    mix_pegc_256 = 1'b0;

    begin : equiv
      integer k;
      reg [31:0] eld;
      reg [11:0] etc;
      reg [23:0] want;
      for (k = 0; k < 24; k = k + 1) begin
        eld = 32'h1357_9BDF ^ (32'h1020_4081 * k[15:0]);
        etc = 12'h0F0 ^ {4'(k), 4'(k + 3), 4'(k + 5)};
        @(negedge clk);
        dot_x = 10'(8 * (k % 80) + (k % 8));
        line_data = eld;
        text_opaque = k[0]; text_cell = k[1]; text_colour = etc;
        comp_rule = {1'b0, k[2]};
        grph_disp = k[3];
        h_active = 1'b1; v_active = 1'b1;
        mix_pegc_256 = 1'b0; fold_bypass = 1'b0; gfx_odd_line = 1'b0;
        want = want_old_path(eld, 3'(k % 8), k[0], k[1], etc, {1'b0, k[2]},
                             k[3]);
        sample_pixel("16-colour equivalence sweep: the new vector's dot before any clock edge", want);
        check_pixel("16-colour equivalence sweep", want);
      end
    end

    // The Xe10's analog level per 4-bit step n, grey bars (docs/probes/LNX-XE10-RGBDAC.TXT, grabs decoded by
    // tools/xe10/rows/rgbdac_decode.py, GREY_A red gun). The capture path's full scale is 251, so the core's
    // 8-bit level times 251/255 must land within one code of each.
    begin : xe10_levels
      integer n, got;
      integer cap [0:15];
      cap = '{0, 16, 33, 50, 66, 83, 100, 117, 133, 150, 167, 184, 201, 217, 234, 251};
      for (n = 0; n < 16; n = n + 1) begin
        @(negedge clk);
        h_active = 1'b1; v_active = 1'b1; comp_rule = 2'b00; grph_disp = 1'b0;
        text_opaque = 1'b1; text_cell = 1'b1; text_colour = {3{4'(n)}};
        @(posedge clk); #1;
        got = (r_out * 251 + 127) / 255;
        if (got - cap[n] > 1 || cap[n] - got > 1 || r_out !== g_out || r_out !== b_out) begin
          $display("FAIL: analog step %0d -> %02x (%0d at the capture's scale), the Xe10 reads %0d",
                   n, r_out, got, cap[n]);
          errors = errors + 1;
        end
      end
    end

    // The same levels through the path the capture measured: graphics bars, the 16-colour analog palette holding
    // grey n at entry n (tools/xe10/rows/rgbdac.py), each dot's four plane bits selecting the entry.
    begin : xe10_levels_graphics
      integer n, got, q;
      integer cap [0:15];
      reg [11:0] grey [0:15];
      cap = '{0, 16, 33, 50, 66, 83, 100, 117, 133, 150, 167, 184, 201, 217, 234, 251};
      for (n = 0; n < 16; n = n + 1) grey[n] = {3{4'(n)}};
      load_mixer_table(grey);
      @(negedge clk);
      pal_mode16 = 1'b1; mix_pegc_256 = 1'b0; fold_bypass = 1'b0; gfx_odd_line = 1'b0;
      text_opaque = 1'b0; text_cell = 1'b0; grph_disp = 1'b1; line_ready = 1'b1;
      h_active = 1'b1; v_active = 1'b1; comp_rule = 2'b00; dot_x = 10'd0;
      for (n = 0; n < 16; n = n + 1) begin
        @(negedge clk);
        line_data = 32'h0;
        for (q = 0; q < 4; q = q + 1) line_data[8*q + 7] = n[q];
        @(posedge clk); #1;
        got = (r_out * 251 + 127) / 255;
        if (got - cap[n] > 1 || cap[n] - got > 1 || r_out !== g_out || r_out !== b_out) begin
          $display("FAIL: graphics analog step %0d -> %02x%02x%02x (%0d at the capture's scale), the Xe10 reads %0d",
                   n, r_out, g_out, b_out, got, cap[n]);
          errors = errors + 1;
        end
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_VIDEO_MIXER: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_VIDEO_MIXER: FAIL (%0d errors)", errors);
      $fatal(1, "video mixer bench failed");
    end
  end

endmodule

`default_nettype wire
