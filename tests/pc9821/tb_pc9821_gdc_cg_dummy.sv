`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The CG window's unused low page answers the machine's measured dummy byte 0x8F in the writable user-CG class rather than zero, pinned by the capture that also fixes the class (its odd page holds the zeroed store and its even writes are dropped, so 0x8F cannot be memory) and without disturbing the odd page's write round-trip; and the two GDC status bytes are shown not to be the same byte, since a 2M-sample histogram has 0xA0's bit 0 never moving where 0x60's toggles.

module tb_pc9821_gdc_cg_dummy;

  reg clk = 0;
  always #10 clk = ~clk;

  reg rst_n = 0;

  reg  [7:0] io_addr = 8'h00;
  reg  [7:0] io_din  = 8'h00;
  reg        io_wr   = 1'b0;
  reg        io_rd   = 1'b0;
  wire [7:0] io_dout;

  reg  [5:0] cg_win_byte_sel = 6'd0;
  reg        cg_win_rd       = 1'b0;
  reg        cg_win_we       = 1'b0;
  reg  [7:0] cg_win_din      = 8'h00;
  wire [7:0] cg_win_dout;

  wire [7:0]  tram_cpu_dout;
  wire [18:0] font_req_addr;   wire font_req;
  wire        vsync_active, vsync_irq, disp_on, gfx_access_page, gfx_disp;
  wire [15:0] gfx_line_addr;   wire gfx_egc_gate;
  wire [15:0] dbg_sad;         wire [7:0] dbg_pitch;
  wire        dbg_col40, dbg_disp, text_opaque, text_cell;
  wire [9:0]  pix_dot;         wire pix_h_active, pix_v_active, gfx_mode16;
  wire [31:0] gfx_dig;
  wire        pal_wr_en;
  wire [3:0]  pal_wr_idx;
  wire [1:0]  pal_wr_chan;
  wire [3:0]  pal_wr_data;
  wire        hs_out, vs_out, de_out;

  // ==== DUT ====
  pc9821_gdc_text_dut dut (
      .clk_sys(clk), .rst_n_sys(rst_n),
      .boot_order_sel(3'd0),
      .pixel_ce(1'b1),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din),
      .io_dout(io_dout),
      .tram_cpu_addr(14'd0), .tram_cpu_din(8'h00), .tram_cpu_we(1'b0),
      .tram_cpu_dout(tram_cpu_dout),
      .font_ld_addr(11'd0), .font_ld_data(16'd0), .font_ld_we(1'b0),
      .cg_win_byte_sel(cg_win_byte_sel), .cg_win_rd(cg_win_rd),
      .cg_win_dout(cg_win_dout), .cg_win_din(cg_win_din), .cg_win_we(cg_win_we),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(1'b0), .font_word_data(32'hFFFF_FFFF),
      .cg_record_restore(1'b0),
      .cfg_seed_reload(1'b0),
      .vsync_active(vsync_active), .vsync_irq_arm(1'b0),
      .vsync_irq(vsync_irq), .disp_on(disp_on), .gfx_access_page(gfx_access_page),
      .gfx_disp(gfx_disp), .gfx_line_addr(gfx_line_addr), .gfx_egc_gate(gfx_egc_gate),
      .dbg_sad(dbg_sad), .dbg_pitch(dbg_pitch), .dbg_col40(dbg_col40), .dbg_disp(dbg_disp),
      .text_opaque(text_opaque), .text_cell(text_cell),
      .pix_h_active(pix_h_active), .pix_v_active(pix_v_active), .gfx_mode16(gfx_mode16),
      .gfx_dig(gfx_dig),
      .pal_wr_en(pal_wr_en), .pal_wr_idx(pal_wr_idx),
      .pal_wr_chan(pal_wr_chan), .pal_wr_data(pal_wr_data),
      .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out)
  );

  // ==== CHECKS ====
  integer errors = 0;
  integer i;

  // The machine's measured class and dummy, from docs/probes/VRAM.TXT and VRAM2.TXT (A4000..A400F reads 8F 00 ...; the even page is read-only).
  // NP2kai answers 0x00 there (cgrom.c:18, low = 0x7fff0 past its 0x46800 font image); the machine is the higher evidence class.
  // GDC status histogram (2M samples, docs/probes/GDC.TXT:135-152): bit 0 toggles at 0x60 and never at 0xA0; bits 5/6 are blanking at both.
  localparam [7:0] MACHINE_A1        = 8'h2F;
  localparam [7:0] MACHINE_A3        = 8'h57;
  localparam [7:0] MACHINE_LOW_DUMMY = 8'h8F;

  reg [7:0] b60, bA0;
  reg bit0_60_seen_high = 1'b0;
  reg bit0_60_seen_low  = 1'b0;

  task fail(input [1023:0] msg);
    begin
      errors = errors + 1;
      $display("FAIL: %0s @ %0t", msg, $time);
    end
  endtask

  task write_port(input [7:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr; io_din = data; io_wr = 1'b1;
      @(negedge clk);
      io_wr = 1'b0;
    end
  endtask

  task read_port(input [7:0] addr, output [7:0] val);
    begin
      @(negedge clk);
      io_addr = addr; io_rd = 1'b1;
      #1;
      val = io_dout;
      @(negedge clk);
      io_rd = 1'b0;
    end
  endtask

  task read_window(input page, input [3:0] row, output [7:0] val);
    begin
      @(negedge clk);
      cg_win_byte_sel = {1'b0, page, row};
      cg_win_rd = 1'b1;
      @(negedge clk);
      #1;
      val = cg_win_dout;
      @(negedge clk);
      cg_win_rd = 1'b0;
    end
  endtask

  reg [7:0] rdval, rd_a1, rd_a3;

  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1;
    repeat (4) @(negedge clk);

    write_port(8'hA1, MACHINE_A1);
    write_port(8'hA3, MACHINE_A3);
    repeat (2) @(negedge clk);

    read_port(8'hA1, rd_a1);
    read_port(8'hA3, rd_a3);
    if ({rd_a1, rd_a3} !== 16'h2F57)
      fail("the CG code registers did not pack/read back as A1 high / A3 low to the machine's 0x2F57");

    for (i = 0; i < 8; i = i + 1) begin
      read_window(1'b0, i[3:0], rdval);
      if (rdval !== MACHINE_LOW_DUMMY) begin
        $display("       row %0d read 0x%02X", i, rdval);
        fail("the CG window's unused low page did not answer the machine's 0x8F");
      end
    end

    @(negedge clk);
    cg_win_byte_sel = {1'b0, 1'b1, 4'd3};
    cg_win_din = 8'hA5;
    cg_win_we  = 1'b1;
    @(negedge clk);
    cg_win_we  = 1'b0;
    read_window(1'b1, 4'd3, rdval);
    if (rdval !== 8'hA5) begin
      $display("       read back 0x%02X, expected 0xA5", rdval);
      fail("a write to the odd page did not read back: the change broke the store path");
    end

    @(negedge clk);
    cg_win_byte_sel = {1'b0, 1'b0, 4'd3};
    cg_win_din = 8'h5A;
    cg_win_we  = 1'b1;
    @(negedge clk);
    cg_win_we  = 1'b0;
    read_window(1'b0, 4'd3, rdval);
    if (rdval !== MACHINE_LOW_DUMMY) begin
      $display("       read back 0x%02X, expected the dummy 0x8F", rdval);
      fail("a write to the even page was accepted: the machine drops it and so must we");
    end

    // One-clk read strobes, 0x60 then 0xA0, as an IN sequence presents them.
    for (i = 0; i < 1000; i = i + 1) begin
      @(negedge clk);
      io_addr = 8'h60; io_rd = 1'b1; #1;
      bit0_60_seen_high = bit0_60_seen_high |  io_dout[0];
      bit0_60_seen_low  = bit0_60_seen_low  | ~io_dout[0];
      @(negedge clk);
      io_addr = 8'hA0; #1;
      if (io_dout[0] !== 1'b0)
        fail("0xA0 bit 0 was set: the machine's histogram shows it never moves there");
      @(negedge clk);
      io_rd = 1'b0;
    end

    if (!(bit0_60_seen_high && bit0_60_seen_low))
      fail("0x60 bit 0 never changed, so the 0xA0 comparison proved nothing about a live line");

    io_rd = 1'b1;
    for (i = 0; i < 32; i = i + 1) begin
      @(negedge clk);
      io_addr = 8'h60; #1; b60 = io_dout;
      io_addr = 8'hA0; #1; bA0 = io_dout;
      if ((b60 & 8'hFE) !== (bA0 & 8'hFE))
        fail("0x60 and 0xA0 disagree on a bit other than bit 0");
    end
    io_rd = 1'b0;

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GDC_CG_DUMMY: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_GDC_CG_DUMMY: FAIL (%0d errors)", errors);
  end

  initial begin
    #4000000;
    $fatal(1, "TB_PC9821_GDC_CG_DUMMY: TIMEOUT");
  end

endmodule
