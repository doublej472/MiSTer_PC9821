`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CG_WIN_PEND_COLLIDE: pure black-box contract bench for pc9821_cg's `win_pend` store-collision queue and reset-guarded bank-index assertion over public ports only: out-of-range bank indices during `!rst_n_sys` do not trip `$fatal`, single-cycle collision (`cg_ram_we` + `win_st` on T, idle on T+1) and legal single-pend follow-ups land every byte across 0xA9, window, and `cg_ram_vid_q` readback, and `+NEG` 2-cycle collision (`cg_ram_we` + `win_st` on T and T+1) triggers `$fatal` catching the silent write-#1 drop.

`default_nettype none

module tb_pc9821_cg_win_pend_collide;

  reg clk_sys = 1'b0;
  always #5 clk_sys = ~clk_sys;
  reg rst_n_sys = 1'b0;

  reg        io_wr = 1'b0;
  reg        io_rd = 1'b0;
  reg  [7:0] io_addr = 8'h00;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;

  reg  [5:0] cg_win_byte_sel = 6'd0;
  reg        cg_win_rd = 1'b0;
  wire [7:0] cg_win_dout;
  reg  [7:0] cg_win_din = 8'h00;
  reg        cg_win_we = 1'b0;
  wire       cg_win_byte_hold;

  wire [18:0] font_req_addr;
  wire        font_req;
  wire        cg_rd_hold;

  reg  [1:0]  jc_rd_bank = 2'd0;
  reg  [1:0]  wk_bank_in = 2'd0;
  reg  [12:0] cg_ram_vid_addr = 13'd0;
  wire [15:0] ank_word;
  wire [31:0] jc_rd_q;
  wire [7:0]  cg_ram_vid_q;
  wire        wk_tr_read;
  wire [13:0] wk_tr_addr;
  wire [15:0] dbg_wk_skips;

  // ==== DUT ====
  pc9821_cg dut (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(1'b1),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din), .io_dout(io_dout),
      .cg_win_byte_sel(cg_win_byte_sel), .cg_win_rd(cg_win_rd),
      .cg_win_dout(cg_win_dout), .cg_win_din(cg_win_din), .cg_win_we(cg_win_we),
      .cg_win_byte_hold(cg_win_byte_hold),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(1'b0), .font_word_data(32'd0), .cg_rd_hold(cg_rd_hold),
      .font_ld_addr(18'd0), .font_ld_data(16'd0), .font_ld_we(1'b0),
      .cg_record_restore(1'b0), .setup_cfg(24'h763EF3),
      .cfg_ram_mib(7'd0), .cfg_seed_en(1'b0), .cfg_seed_reload(1'b0),
      .ank_rd_addr(11'd0), .v_font8(1'b0), .font8(1'b0),
      .jc_rd_bank(jc_rd_bank), .jc_rd_cell(7'd0), .jc_rd_word(2'd0),
      .cg_ram_vid_addr(cg_ram_vid_addr), .tram_vid_q(8'h00),
      .v_pitch(8'd80), .v_col40(1'b0), .v_sad(16'd0),
      .wk_go(1'b0), .wk_k(10'd0), .wk_bank_in(wk_bank_in), .hdot(10'd0),
      .ank_word(ank_word), .jc_rd_q(jc_rd_q), .cg_ram_vid_q(cg_ram_vid_q),
      .wk_tr_read(wk_tr_read), .wk_tr_addr(wk_tr_addr), .dbg_wk_skips(dbg_wk_skips)
  );

  integer errors = 0;

  task automatic fail(input string msg);
    begin
      $display("FAIL: %s @ %0t", msg, $time);
      errors = errors + 1;
    end
  endtask

  task automatic write_io(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk_sys);
      io_addr = a; io_din = d; io_wr = 1'b1;
      @(negedge clk_sys);
      io_wr = 1'b0;
      repeat (2) @(negedge clk_sys);
    end
  endtask

  task automatic read_port_row(input [3:0] row, output [7:0] d);
    begin
      write_io(8'hA5, {4'h0, row}); // right half (cg_lr=1), matches window high page
      @(negedge clk_sys);
      io_addr = 8'hA9; io_rd = 1'b1;
      while (cg_rd_hold) @(negedge clk_sys);
      #1;
      d = io_dout;
      @(negedge clk_sys);
      io_rd = 1'b0;
      repeat (2) @(negedge clk_sys);
    end
  endtask

  task automatic read_win_row(input [3:0] row, output [7:0] d);
    begin
      write_io(8'hA5, 8'h00); // cg_lr=1
      @(negedge clk_sys);
      cg_win_byte_sel = {1'b0, 1'b1, row};
      cg_win_rd = 1'b1;
      @(negedge clk_sys);
      #1;
      d = cg_win_dout;
      @(negedge clk_sys);
      cg_win_rd = 1'b0;
      repeat (2) @(negedge clk_sys);
    end
  endtask

  task automatic read_vid_row(input [3:0] row, output [7:0] d);
    begin
      // Code 0x2056 right half: {cg_code[14:8]=7'h20, cg_code[0]=1'b0, cg_lr=1'b1, row} = 13'h810 + row
      @(negedge clk_sys);
      cg_ram_vid_addr = {7'h20, 1'b0, 1'b1, row};
      @(negedge clk_sys);
      #1;
      d = cg_ram_vid_q;
    end
  endtask

  task automatic check_row(input string ctx, input [3:0] row, input [7:0] want);
    reg [7:0] vp, vw, vv;
    begin
      read_port_row(row, vp);
      read_win_row(row, vw);
      read_vid_row(row, vv);
      if (vp !== want) fail($sformatf("%s row %0d via 0xA9: got %02x, want %02x", ctx, row, vp, want));
      if (vw !== want) fail($sformatf("%s row %0d via window: got %02x, want %02x", ctx, row, vw, want));
      if (vv !== want) fail($sformatf("%s row %0d via vid_q: got %02x, want %02x", ctx, row, vv, want));
    end
  endtask

  integer r;

  // ==== CHECKS ====
  initial begin
    if (!$test$plusargs("NEG")) begin
      // 1. Out-of-range bank indices during reset must NOT trip $fatal (if (rst_n_sys) guard).
      @(negedge clk_sys);
      wk_bank_in = 2'd3;
      jc_rd_bank = 2'd3;
      repeat (3) @(negedge clk_sys);
      wk_bank_in = 2'd0;
      jc_rd_bank = 2'd0;
    end
    repeat (2) @(negedge clk_sys);
    rst_n_sys = 1'b1;
    repeat (3) @(negedge clk_sys);

    // Select writable gaiji code 0x2056 and clear rows 0..7.
    write_io(8'hA1, 8'h20);
    write_io(8'hA3, 8'h56);
    for (r = 0; r < 8; r = r + 1) begin
      write_io(8'hA5, {4'h0, r[3:0]});
      write_io(8'hA9, 8'h00);
    end

    if ($test$plusargs("NEG")) begin
      // 2-cycle collision: cycle T (0xA9 + window write #1 -> pends), cycle T+1 (0xA9 + window write #2 -> drop!)
      write_io(8'hA5, 8'h00);
      @(negedge clk_sys);
      io_addr = 8'hA9; io_din = 8'hAA; io_wr = 1'b1;
      cg_win_byte_sel = {1'b0, 1'b1, 4'd3}; cg_win_din = 8'h11; cg_win_we = 1'b1;
      @(negedge clk_sys);
      io_addr = 8'hA9; io_din = 8'hBB; io_wr = 1'b1;
      cg_win_byte_sel = {1'b0, 1'b1, 4'd4}; cg_win_din = 8'h22; cg_win_we = 1'b1;
      @(negedge clk_sys);
      io_wr = 1'b0; cg_win_we = 1'b0;
      repeat (4) @(negedge clk_sys);
      $display("FAIL: 2-cycle win_pend collision silently dropped write #1 without $fatal");
      $fatal(1, "TB_PC9821_CG_WIN_PEND_COLLIDE: NEG_UNCAUGHT");
    end

    // 2. Single-cycle collision: cycle T (0xA9 row 0 = 0xD4, win row 4 = 0x6B), cycle T+1 idle.
    write_io(8'hA5, 8'h00);
    @(negedge clk_sys);
    io_addr = 8'hA9; io_din = 8'hD4; io_wr = 1'b1;
    cg_win_byte_sel = {1'b0, 1'b1, 4'd4}; cg_win_din = 8'h6B; cg_win_we = 1'b1;
    @(negedge clk_sys);
    io_wr = 1'b0; cg_win_we = 1'b0;
    cg_win_byte_sel = {1'b0, 1'b1, 4'd7}; // address advances while win_pend drains row 4
    repeat (4) @(negedge clk_sys);
    check_row("single collision", 4'd0, 8'hD4);
    check_row("single collision", 4'd4, 8'h6B);
    check_row("single collision untouched", 4'd7, 8'h00);

    // 3. Collision at T followed by a second window write at T+1 (no 0xA9 at T+1): write #1 drains while #2 pends.
    write_io(8'hA5, 8'h01);
    @(negedge clk_sys);
    io_addr = 8'hA9; io_din = 8'h1A; io_wr = 1'b1;
    cg_win_byte_sel = {1'b0, 1'b1, 4'd5}; cg_win_din = 8'h5E; cg_win_we = 1'b1;
    @(negedge clk_sys);
    io_wr = 1'b0;
    cg_win_byte_sel = {1'b0, 1'b1, 4'd6}; cg_win_din = 8'h6F; cg_win_we = 1'b1;
    @(negedge clk_sys);
    cg_win_we = 1'b0;
    repeat (4) @(negedge clk_sys);
    check_row("collide then win_st", 4'd1, 8'h1A);
    check_row("collide then win_st", 4'd5, 8'h5E);
    check_row("collide then win_st", 4'd6, 8'h6F);

    // 4. Collision at T followed by a second 0xA9 write at T+1 (no win_st at T+1): win_pend holds across T+1 and drains at T+2.
    write_io(8'hA5, 8'h02);
    @(negedge clk_sys);
    io_addr = 8'hA9; io_din = 8'h2B; io_wr = 1'b1;
    cg_win_byte_sel = {1'b0, 1'b1, 4'd7}; cg_win_din = 8'h7C; cg_win_we = 1'b1;
    @(negedge clk_sys);
    io_addr = 8'hA9; io_din = 8'h2D; io_wr = 1'b1;
    cg_win_we = 1'b0;
    @(negedge clk_sys);
    io_wr = 1'b0;
    repeat (4) @(negedge clk_sys);
    check_row("collide then 0xA9", 4'd2, 8'h2D);
    check_row("collide then 0xA9", 4'd7, 8'h7C);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CG_WIN_PEND_COLLIDE: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_CG_WIN_PEND_COLLIDE: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #100_000;
    $fatal(1, "TB_PC9821_CG_WIN_PEND_COLLIDE: TIMEOUT");
  end

endmodule

`default_nettype wire
