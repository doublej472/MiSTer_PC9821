`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_WINDOW_COVERAGE:
// Every address in window 0 is claimed by at least one owner (the absent area, the plane window or a mapped access: no hole that waits forever) and never by both the absent area and the plane window, for EVERY window base the 0x0461 register can select (all 256 of them, not the three or four the firmware is known to write, and not the 252 that no bench has ever driven), at one configuration (32 MiB of guest RAM, the IDE ROM window closed); which owner each base names is tb_pc9821_memory_map's.

module tb_pc9821_window_coverage;
  reg clk = 0;
  always #5 clk = ~clk;

  reg        reset = 1;
  reg  [3:0] top_bank = 4'd7;
  reg        ide_rom_enable = 0;
  reg        ide_ram_gate = 1;
  reg        bios_ram_gate = 0;
  reg  [7:0] win0_sel = 8'h08;
  wire       win0_sel_moved = (win0_sel != 8'h08);
  reg  [31:0] pack_base = 32'h0200_0000;
  reg  [31:0] guest_ram_bytes = 32'h0200_0000;
  reg  [31:0] gvram_base = 32'h0300_0000;
  reg        gvram_access_page = 0;
  reg  [31:0] cpu_addr = 0;
  reg  [31:0] cpu_din = 0;
  reg  [3:0]  cpu_be = 4'hF;
  reg  [7:0]  cpu_burstcount = 8'd1;
  reg         cpu_line_read = 0, cpu_valid = 0, cpu_write = 0;
  reg  [31:0] mem_dout = 32'h89AB_CDEF;
  reg  [127:0] mem_line_dout = 128'h0;
  reg         mem_ready = 1'b0, mem_resp_valid = 0, mem_line_resp_valid = 0;

  wire        gvram_window;
  wire [1:0]  gvram_win_plane;
  wire [14:0] gvram_win_offset;
  wire [31:0] d_addr;
  wire        win0_moved;
  wire [31:0] cpu_dout, mem_addr, mem_din;
  wire [31:0] cpu_line_word;
  wire [3:0]  mem_be;
  wire [7:0]  mem_burstcount;
  wire        mem_line_read, mem_valid, mem_write;
  wire        cpu_ready, cpu_resp_valid, cpu_line_word_valid;
  wire        absent_area;

  // ==== DUT ====
  reg  [1:0]  ems_state = 2'd0;
  reg  [31:0] ems_page_base = 32'h0204_8000;
  wire        ems_open_bus;
  reg         peg_window = 1'b0;
  reg  [31:0] peg_base = 32'd0;
  reg         top_shadow_en = 1'b0;
  reg         soft_reboot = 1'b0;
  wire        fw_shadow_dirty;
  reg  [31:0] fw_shadow_base = 32'h0208_0000;
  wire        fw_shadow_store;
  wire        pegc_256 = 1'b0;
  wire        pegc_plane = 1'b0;
  wire  [3:0] pegc_bank_a = 4'd0, pegc_bank_b = 4'd0;
  wire        pegc_packed, pegc_reg_win, pegc_nc;

  reg  [1:0] d8_bank = 2'b00;

  wire addr_ge_ram;
  wire [31:0] cpu_addr_raw = cpu_addr;
  wire        xl_low20 = 1'b0;
  wire        xl_peg = 1'b0;
  reg        mode2_16color = 1'b0;
  wire       e_plane_nc;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_memory_map dut (.*);

  integer errors = 0;
  integer sel, page;

  // ==== CHECKS ====
  task automatic check_claims;
    reg hole, double;
    begin
      hole   = !(absent_area || gvram_window || mem_valid || e_plane_nc || (cpu_ready && !mem_ready));
      double = absent_area && gvram_window;
      if (hole) begin
        $display("FAIL window0=%02x addr=%08x claimed by NOBODY (absent=0 gvram=0 mem_valid=0): the CPU waits forever",
                 win0_sel, cpu_addr);
        errors = errors + 1;
      end
      if (double) begin
        $display("FAIL window0=%02x addr=%08x claimed TWICE (absent=%b gvram=%b): two routes answer one access",
                 win0_sel, cpu_addr, absent_area, gvram_window);
        errors = errors + 1;
      end
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    reset = 0;
    @(negedge clk);

    cpu_valid   = 1'b1;
    cpu_write   = 1'b0;
    cpu_line_read = 1'b0;

    for (sel = 0; sel < 256; sel = sel + 1) begin
      win0_sel = sel[7:0];
      #1;
      for (page = 0; page < 32; page = page + 1) begin
        cpu_addr = 32'h0008_0000 + (page * 32'h1000);
        cpu_write = 1'b0; #1; check_claims;
        cpu_write = 1'b1; #1; check_claims;
      end
      cpu_write = 1'b0;
      cpu_addr = 32'h0008_0000; #1; check_claims;
      cpu_addr = 32'h0009_FFFF; #1; check_claims;
    end

    cpu_valid = 1'b0;
    @(negedge clk);

  // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_WINDOW_COVERAGE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_WINDOW_COVERAGE: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_WINDOW_COVERAGE: TIMEOUT");
  end

endmodule
