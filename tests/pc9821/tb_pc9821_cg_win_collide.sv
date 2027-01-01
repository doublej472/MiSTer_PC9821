`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// A user-CG window store (the window responder's one-cycle byte_we, as a DMA write into 0xA4000-0xA4FFF raises it) that lands in the same clk_sys as an OUT 0xA9 store to the same writable gaiji code is not lost: both bytes reach the user-CG RAM, because the window and port 0xA9 write the same pattern store as separate bus cycles (NP2kai cgwindow writes and cgrom_oa9, io/cgrom.c, both store into the one font[] the other reads; qemu-pc98 pc98-vga.c cgwindow_pattern_write and the 0xA9 handler likewise). Code 0x2056 (writable), the window byte at row 3 of the high page gets 0x5A while OUT 0xA9 writes 0xC3 to row 0 in the same clock; reading the code back through 0xA9 at rows 0 and 3 returns 0xC3 and 0x5A (and row 7, where the window address moves next, keeps 0x00), and a window store on its own and a port store on its own still land. FAIL-FIRST: with the window store gated off whenever 0xA9 is written in its cycle (the pre-fix pc9821_cg), row 3 keeps its old byte. An IN 0xA9 of row 0 that meets a window read of row 3, in every phase, gets its own byte, and so does the window (FAIL-FIRST: the port got the window's).

module tb_pc9821_cg_win_collide;
  reg clk_sys = 0;
  always #5 clk_sys = ~clk_sys;
  reg rst_n_sys = 0;
  reg io_wr = 0, io_rd = 0;
  reg [7:0] io_addr = 0, io_din = 0;
  wire [7:0] io_dout;
  reg  [5:0] cg_win_byte_sel = 0;
  reg        cg_win_rd = 0, cg_win_we = 0;
  reg  [7:0] cg_win_din = 0;
  wire [7:0] cg_win_dout;
  wire       cg_win_byte_hold, font_req, cg_rd_hold, wk_tr_read;
  wire [18:0] font_req_addr;
  wire [15:0] ank_word, dbg_wk_skips;
  wire [31:0] jc_rd_q;
  wire [7:0]  cg_ram_vid_q;
  wire [13:0] wk_tr_addr;
  reg        font_word_valid = 1'b0;
  reg [31:0] font_word_data = 32'd0;
  reg [17:0] font_ld_addr = 18'd0;
  reg [15:0] font_ld_data = 16'd0;
  reg        font_ld_we = 1'b0;
  reg        font8 = 1'b0;
  integer errors = 0;
  logic rd_held = 0;

  // ==== DUT ====
  pc9821_cg dut (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(1'b1),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din), .io_dout(io_dout),
      .cg_win_byte_sel(cg_win_byte_sel), .cg_win_rd(cg_win_rd),
      .cg_win_dout(cg_win_dout), .cg_win_din(cg_win_din), .cg_win_we(cg_win_we),
      .cg_win_byte_hold(cg_win_byte_hold),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(font_word_valid), .font_word_data(font_word_data), .cg_rd_hold(cg_rd_hold),
      .font_ld_addr(font_ld_addr), .font_ld_data(font_ld_data), .font_ld_we(font_ld_we),
      .cg_record_restore(1'b0), .setup_cfg(24'h763EF3),
      .cfg_ram_mib(7'd0), .cfg_seed_en(1'b0), .cfg_seed_reload(1'b0),
      .ank_rd_addr(11'd0), .v_font8(1'b0), .font8(font8),
      .jc_rd_bank(2'd0), .jc_rd_cell(7'd0), .jc_rd_word(2'd0),
      .cg_ram_vid_addr(13'd0), .tram_vid_q(8'h00), .v_pitch(8'd80), .v_col40(1'b0),
      .v_sad(16'd0), .wk_go(1'b0), .wk_k(10'd0), .wk_bank_in(2'd0), .hdot(10'd0),
      .ank_word(ank_word), .jc_rd_q(jc_rd_q), .cg_ram_vid_q(cg_ram_vid_q),
      .wk_tr_read(wk_tr_read), .wk_tr_addr(wk_tr_addr), .dbg_wk_skips(dbg_wk_skips)
  );

  // ==== STIMULUS ====
  task automatic fail(input string m);
    begin $display("FAIL: %0s @ %0t", m, $time); errors = errors + 1; end
  endtask
  task automatic write_io(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk_sys); io_addr = a; io_din = d; io_wr = 1;
      @(negedge clk_sys); io_wr = 0;
      repeat (3) @(negedge clk_sys);
    end
  endtask
  // 0xA5 bit 5 clear selects the right (high) half of the pair, as the window's high page (io/cgrom.c).
  task automatic read_row(input [3:0] row, output [7:0] d);
    begin
      write_io(8'hA5, {4'h0, row});
      @(negedge clk_sys); io_addr = 8'hA9; io_rd = 1;
      repeat (2) @(negedge clk_sys);
      d = io_dout; io_rd = 0;
      repeat (2) @(negedge clk_sys);
    end
  endtask
  task automatic win_store(input [3:0] row, input [7:0] d);
    begin
      @(negedge clk_sys); cg_win_byte_sel = {1'b0, 1'b1, row}; cg_win_din = d; cg_win_we = 1;
      @(negedge clk_sys); cg_win_we = 0;
      repeat (3) @(negedge clk_sys);
    end
  endtask

  // ==== CHECKS ====
  initial begin
    reg [7:0] v;
    repeat (4) @(negedge clk_sys);
    rst_n_sys = 1;
    repeat (4) @(negedge clk_sys);
    write_io(8'hA1, 8'h20);
    write_io(8'hA3, 8'h56);

    // The two stores apart: each lands.
    write_io(8'hA5, 8'h01);
    write_io(8'hA9, 8'h11);
    win_store(4'd2, 8'h22);
    read_row(4'd1, v); if (v !== 8'h11) fail($sformatf("lone 0xA9 store: row 1 reads %02x, want 11", v));
    read_row(4'd2, v); if (v !== 8'h22) fail($sformatf("lone window store: row 2 reads %02x, want 22", v));

    // Same clk_sys: 0xA9 to row 0 and the window to row 3.
    write_io(8'hA5, 8'h00);
    write_io(8'hA9, 8'h00);
    win_store(4'd3, 8'h00);
    win_store(4'd7, 8'h00);
    @(negedge clk_sys);
    io_addr = 8'hA9; io_din = 8'hC3; io_wr = 1;
    cg_win_byte_sel = {1'b0, 1'b1, 4'd3}; cg_win_din = 8'h5A; cg_win_we = 1;
    @(negedge clk_sys);
    io_wr = 0; cg_win_we = 0;
    cg_win_byte_sel = {1'b0, 1'b1, 4'd7};   // the window address moves on once the store is answered
    repeat (4) @(negedge clk_sys);
    read_row(4'd0, v); if (v !== 8'hC3) fail($sformatf("collision: the 0xA9 byte, row 0 reads %02x, want C3", v));
    read_row(4'd3, v); if (v !== 8'h5A) fail($sformatf("collision: the window byte, row 3 reads %02x, want 5A", v));
    read_row(4'd7, v); if (v !== 8'h00) fail($sformatf("collision: row 7 (the window's next address) reads %02x, want 00", v));

    // IN 0xA9 of row 0 with a window read of row 3 in every phase around it: each gets its own byte.
    write_io(8'hA5, 8'h00);
    for (int ph = 0; ph < 5; ph++) begin
      logic [7:0] got_p, got_w;
      got_p = 8'hXX; got_w = 8'hXX;
      repeat (6) @(negedge clk_sys);
      for (int t = 0; t < 8; t++) begin
        io_addr = 8'hA9;
        io_rd = (t == 3) || (t == 4 && io_rd && rd_held);
        cg_win_rd = (t == ph + 1);
        if (t == ph + 1) cg_win_byte_sel = {1'b0, 1'b1, 4'd3};
        #1;
        if (t == ph + 2) got_w = cg_win_dout;
        rd_held = io_rd && cg_rd_hold;
        if (io_rd && !cg_rd_hold) got_p = io_dout;
        @(negedge clk_sys);
      end
      io_rd = 0; cg_win_rd = 0; rd_held = 0;
      if (got_p !== 8'hC3) fail($sformatf("window read phase %0d: IN 0xA9 of row 0 reads %02x, want C3", ph, got_p));
      if (got_w !== 8'h5A) fail($sformatf("window read phase %0d: the window's row 3 reads %02x, want 5A", ph, got_w));
    end

    // ---- V-RTL-15: JIS post-OUT 0xA5 + cg_win_rd collision and post-fetch + cg_win_rd collision ----
    // Select JIS code 0x2121 (row 0x21, col 0x21) and feed 8 distinct dwords (bytes 0x10..0x2F).
    write_io(8'hA5, 8'h00);
    write_io(8'hA1, 8'h21);
    write_io(8'hA3, 8'h21);
    begin : jis_load_and_collide
      integer b, t;
      logic [7:0] got_p, got_w;
      bit got_p_ok;
      while (!font_req) @(negedge clk_sys);
      for (b = 0; b < 8; b = b + 1) begin
        @(negedge clk_sys);
        font_word_data  = {8'(8'h10 + b*4 + 3), 8'(8'h10 + b*4 + 2), 8'(8'h10 + b*4 + 1), 8'(8'h10 + b*4)};
        font_word_valid = 1'b1;
      end
      @(negedge clk_sys);
      font_word_valid = 1'b0;
      repeat (6) @(negedge clk_sys);

      // Case A: OUT 0xA5 to select row 1 (byte 0x11) immediately followed on the next cycle by
      // cg_win_rd of row 5 (byte 0x15) and IN 0xA9. Must NOT latch stale row 0 (0x10).
      @(negedge clk_sys);
      io_addr = 8'hA5; io_din = 8'h21; io_wr = 1'b1; // left half (cg_lr=0 -> bytes 0x10..0x1F), row 1
      @(negedge clk_sys);
      io_wr = 1'b0;
      io_addr = 8'hA9; io_rd = 1'b1;
      cg_win_rd = 1'b1; cg_win_byte_sel = {1'b0, 1'b0, 4'd5};
      got_p = 8'h00; got_w = 8'h00; got_p_ok = 1'b0;
      for (t = 0; t < 8; t = t + 1) begin
        #1;
        if (t == 1) got_w = cg_win_dout;
        if (io_rd && !cg_rd_hold && !got_p_ok) begin
          got_p = io_dout;
          got_p_ok = 1'b1;
          io_rd = 1'b0;
        end
        @(negedge clk_sys);
        cg_win_rd = 1'b0;
      end
      io_rd = 1'b0; cg_win_rd = 1'b0;
      if (!got_p_ok || got_p !== 8'h11) fail($sformatf("JIS post-OUT 0xA5 + win_rd: IN 0xA9 read %02x (ok=%0b), want 11 (stale row 0 is 10)", got_p, got_p_ok));
      if (got_w !== 8'h15) fail($sformatf("JIS post-OUT 0xA5 + win_rd: window row 5 read %02x, want 15", got_w));

      // Case B: fresh JIS fetch (code 0x2221, bytes 0x40..0x5F) with cg_win_rd on the cycle after beat 7.
      write_io(8'hA5, 8'h20); // left half, row 0 -> want 0x40 (old block had 0x10)
      write_io(8'hA1, 8'h22);
      while (!font_req) @(negedge clk_sys);
      for (b = 0; b < 8; b = b + 1) begin
        @(negedge clk_sys);
        font_word_data  = {8'(8'h40 + b*4 + 3), 8'(8'h40 + b*4 + 2), 8'(8'h40 + b*4 + 1), 8'(8'h40 + b*4)};
        font_word_valid = 1'b1;
      end
      @(negedge clk_sys);
      font_word_valid = 1'b0;
      // Immediately collide cg_win_rd (row 6 -> 0x46) and IN 0xA9 (row 0 -> 0x40).
      io_addr = 8'hA9; io_rd = 1'b1;
      cg_win_rd = 1'b1; cg_win_byte_sel = {1'b0, 1'b0, 4'd6};
      got_p = 8'h00; got_w = 8'h00; got_p_ok = 1'b0;
      for (t = 0; t < 8; t = t + 1) begin
        #1;
        if (t == 1) got_w = cg_win_dout;
        if (io_rd && !cg_rd_hold && !got_p_ok) begin
          got_p = io_dout;
          got_p_ok = 1'b1;
          io_rd = 1'b0;
        end
        @(negedge clk_sys);
        cg_win_rd = 1'b0;
      end
      io_rd = 1'b0; cg_win_rd = 1'b0;
      if (!got_p_ok || got_p !== 8'h40) fail($sformatf("JIS post-fetch + win_rd: IN 0xA9 read %02x (ok=%0b), want 40 (stale old block is 10)", got_p, got_p_ok));
      if (got_w !== 8'h46) fail($sformatf("JIS post-fetch + win_rd: window row 6 read %02x, want 46", got_w));
    end

    // ---- V-RTL-15: ANK (8x16 and 8x8) cg_win_rd colliding with IN 0xA9 ----
    // Load ANK code 0x41 into u_ank (word base 0x41 * 8 = 0x208, rows 0..15 = 0xA0..0xAF)
    // and u_ank8 (word base 0x800 + 0x41 * 4 = 0x904, rows 0..7 = 0xB0..0xB7).
    begin : ank_collide
      integer w, ph, t;
      logic [7:0] got_p, got_w;
      bit got_p_ok;
      for (w = 0; w < 8; w = w + 1) begin
        @(negedge clk_sys);
        font_ld_addr = 18'h00208 + w[17:0];
        font_ld_data = {8'(8'hA0 + w*2 + 1), 8'(8'hA0 + w*2)};
        font_ld_we   = 1'b1;
      end
      for (w = 0; w < 4; w = w + 1) begin
        @(negedge clk_sys);
        font_ld_addr = 18'h00904 + w[17:0];
        font_ld_data = {8'(8'hB0 + w*2 + 1), 8'(8'hB0 + w*2)};
        font_ld_we   = 1'b1;
      end
      @(negedge clk_sys);
      font_ld_we = 1'b0;

      write_io(8'hA1, 8'h00);
      write_io(8'hA3, 8'h41);
      write_io(8'hA5, 8'h00); // row 0 -> 0xA0 (font8=0) / 0xB0 (font8=1)

      for (int f8 = 0; f8 < 2; f8++) begin
        font8 = f8[0];
        repeat (4) @(negedge clk_sys);
        for (ph = 0; ph < 5; ph = ph + 1) begin
          got_p = 8'h00; got_w = 8'h00; got_p_ok = 1'b0;
          repeat (6) @(negedge clk_sys);
          for (t = 0; t < 8; t = t + 1) begin
            io_addr = 8'hA9;
            io_rd = (t == 3) || (t > 3 && io_rd && rd_held);
            cg_win_rd = (t == ph + 1);
            if (t == ph + 1) cg_win_byte_sel = {1'b0, 1'b1, 4'd3};
            #1;
            if (t == ph + 2) got_w = cg_win_dout;
            rd_held = io_rd && cg_rd_hold;
            if (io_rd && !cg_rd_hold && !got_p_ok) begin got_p = io_dout; got_p_ok = 1'b1; end
            @(negedge clk_sys);
          end
          io_rd = 0; cg_win_rd = 0; rd_held = 0;
          if (!got_p_ok || got_p !== (f8 ? 8'hB0 : 8'hA0))
            fail($sformatf("ANK font8=%0d phase %0d: IN 0xA9 row 0 read %02x, want %02x", f8, ph, got_p, f8 ? 8'hB0 : 8'hA0));
          if (got_w !== (f8 ? 8'hB3 : 8'hA3))
            fail($sformatf("ANK font8=%0d phase %0d: window row 3 read %02x, want %02x", f8, ph, got_w, f8 ? 8'hB3 : 8'hA3));
        end
      end
      font8 = 1'b0;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CG_WIN_COLLIDE: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_CG_WIN_COLLIDE: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_CG_WIN_COLLIDE: TIMEOUT");
  end
endmodule
