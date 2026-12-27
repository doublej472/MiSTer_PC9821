// ==== WHAT THIS PROVES ====
// The CG window read path's one-cycle mux/seed flops come up at 0: win_rd_d, cfg_seed_hit_q and cfg_seed_read_q are seeded, so cg_rd_win and the shared cg_ram/ANK port-A address are real addresses from the first cycle and a window read issued as the very first transaction after reset answers the glyph byte loaded at that code and row, as the settled path does, instead of X (run under iverilog for the fail-first X-lock).
// ==== THE 4-STATE RUN ====

`timescale 1ns / 1ps

module tb_pc9821_cg_win_seed;

  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg rst_n_sys = 0;

  reg  [5:0] cg_win_byte_sel = 6'd0;
  reg        cg_win_rd = 0;
  wire [7:0] cg_win_dout;
  reg [17:0] font_ld_addr = 18'd0;
  reg [15:0] font_ld_data = 16'd0;
  reg        font_ld_we = 0;

  // ==== DUT ====
  pc9821_cg dut (
      .clk_sys(clk_sys),
      .rst_n_sys(rst_n_sys),
      .pixel_ce(1'b0),
      .io_wr(1'b0),
      .io_rd(1'b0),
      .io_addr(8'hA1),
      .io_din(8'h00),
      .io_dout(),
      .cg_win_byte_sel(cg_win_byte_sel),
      .cg_win_rd(cg_win_rd),
      .cg_win_dout(cg_win_dout),
      .cg_win_din(8'h00),
      .cg_win_we(1'b0),
      .font_word_valid(1'b0),
      .font_word_data(32'd0),
      .font_ld_addr(font_ld_addr),
      .font_ld_data(font_ld_data),
      .font_ld_we(font_ld_we),
      .cg_record_restore(1'b0),
      // The OSD configuration at the measured machine's values (pc9821_iobus's setup_cfg: port 0x31 = 0xF3,
      // docs/probes/MEMSW.TXT; 0x871E = 0x3E, docs/probes/PORTS.TXT:258).
      .setup_cfg(24'h763EF3),
      .cfg_ram_mib(7'd5),
      .cfg_seed_en(1'b1),
      .cfg_seed_reload(1'b0),
      .ank_rd_addr(11'd0),
      .jc_rd_bank(2'd0),
      .jc_rd_cell(7'd0),
      .jc_rd_word(2'd0),
      .cg_ram_vid_addr(13'd0),
      .tram_vid_q(8'h20),
      .v_pitch(8'd40),
      .v_col40(1'b0),
      .v_sad(16'd0),
      .wk_go(1'b0), .wk_k(10'd0), .wk_bank_in(2'd0),
      .hdot(10'd0)
  );

  integer errors = 0;
  reg [7:0] first_byte, settled_byte;

  // ==== CHECKS ====
  task fail(input [8*110-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task window_read(input [5:0] byte_sel, output [7:0] data);
    begin
      @(negedge clk_sys);
      cg_win_byte_sel = byte_sel;
      cg_win_rd = 1'b1;
      @(negedge clk_sys);
      #1 data = cg_win_dout;
      @(negedge clk_sys);
      cg_win_rd = 1'b0;
    end
  endtask

  integer i;

  initial begin
    // ==== THE SEED REGISTERS' OWN WINDOW ====
    #1;
    if ($isunknown(dut.win_rd_d) || $isunknown(dut.cfg_seed_hit_q) ||
        $isunknown(dut.cfg_seed_read_q)) begin
      fail("X in the seeded CG window-read flops at power-up (their initialisers are their power-up value)");
    end

    @(negedge clk_sys);
    #1;
    if ($isunknown(dut.win_rd_d) || $isunknown(dut.cg_rd_win) || $isunknown(dut.cg_rd_addr) ||
        $isunknown(dut.cfg_seed_hit_q) || $isunknown(dut.cfg_seed_read_q) || $isunknown(cg_win_dout)) begin
      fail("X in the CG window read mux / seed flops at the first negedge");
    end

    // The ANK glyph of code 0x00, the code the CG registers reset to: rows 1:0, then rows 3:2. The window's
    // high page reads the glyph; its low page is a constant.
    font_ld_we = 1'b1; font_ld_addr = 18'd0; font_ld_data = 16'h2211;
    @(negedge clk_sys);
    font_ld_addr = 18'd1; font_ld_data = 16'hA733;
    @(negedge clk_sys);
    font_ld_we = 1'b0;
    repeat (3) @(negedge clk_sys);

    // ==== THE FIRST TRANSACTION AFTER RESET is a window read ====
    rst_n_sys = 1'b1;
    #1;
    cg_win_byte_sel = 6'h13;
    cg_win_rd = 1'b1;
    for (i = 0; i < 2; i = i + 1) begin
      @(negedge clk_sys);
      #1;
      if ($isunknown(dut.win_rd_d) || $isunknown(dut.cg_rd_win) || $isunknown(dut.cg_rd_addr) ||
          $isunknown(dut.cfg_seed_hit_q) || $isunknown(dut.cfg_seed_read_q) || $isunknown(cg_win_dout)) begin
        fail("X in the CG window read path during the first transaction after reset");
        i = 2;
      end
    end
    first_byte = cg_win_dout;
    @(negedge clk_sys);
    cg_win_rd = 1'b0;

    // ==== the first read answers what the settled path answers ====
    repeat (4) @(negedge clk_sys);
    window_read(5'h13, settled_byte);
    if (first_byte !== settled_byte) begin
      $display("FAIL: the first window read answered %02x, the settled one %02x", first_byte, settled_byte);
      errors = errors + 1;
    end

    if (settled_byte !== 8'hA7) begin
      $display("FAIL: the settled window read answered %02x, the glyph's row 3 is a7", settled_byte);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CG_WIN_SEED: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_CG_WIN_SEED: FAIL (%0d errors)", errors);
  end

  initial begin
    #100_000;
    $fatal(1, "TB_PC9821_CG_WIN_SEED: TIMEOUT");
  end

endmodule
