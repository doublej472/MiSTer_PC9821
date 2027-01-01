`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MSW_SWITCH: the OSD's ONE remaining HARDWARE-SWITCH field (Boot order) is latched
// on the machine-reset strobe and WRITTEN INTO the text-VRAM switch cell then, so the board's
// boot/FDD switch stops being a snapshot of one machine - and the 0xA3FEA BASE-MEMORY cell
// stays HARDCODED at 640 KB, because the real machine has no way to change it.
// The OSD's ONE hardware-switch field of the P1 DIP Switch page (Boot order = the memory-switch cell 0xA3FF2's high nibble) arrives as a LIST POSITION, is latched inside pc9821_crtc on the same machine-reset strobe the machine-ID and GDC-clock straps use, and is WRITTEN into that text-VRAM cell then, while the 0xA3FEA base-memory cell is HARDCODED to the measured 640 KB (code 4) and stays 0x0C at every reset: position 0 is the MEASURED machine - the 0x00 FDD nibble, which the authentic BIOS's boot helper treats as its `jz` class (BANK7@0x598C-0x5999) - and it seeds 0x3FF2 = 0x01 and 0x3FEA = 0x0C, byte for byte the INIT_BYTES literal a config-less card already got, while every legal Boot order encoding round-trips to the nibble the references name: position 1 = the 0x20 the authentic BIOS compares against at BANK7@0x599B, 2 = the 0x40 of BANK7@0x59A0, 3/4/5/6 = NP2kai bios1b.c:883-926's boot-device codes 0x60/0xa0/0xb0/0xc0 (MO / SASI 1 / SASI 2 / SCSI), seeding 0x21/0x41/0x61/0xA1/0xB1/0xC1 with the non-field bits preserved (0x3FF2's low nibble, which the dormant PCI bank's `and byte [es:0x3ff2],0x0F` at BANK0@0x1205 keeps), and 0x3FEA's hardcoded 0x0C keeps its bit 3 (the ITF's own `or byte es:[0x3FEA],8` marker at BANK4@0x1D15); a MID-RUN change to the port moves neither cell - the FDD cell keeps the latched nibble and the base-memory cell keeps 0x0C across any number of cycles, because the field is latched on the strobe and applied at reset, so the board's switch cannot move under the running firmware - and only the next machine reset applies the new selection (position 2 -> 0x41), with a reset back on entry 0 restoring 0x01/0x0C; a position the CONF_STR list does NOT offer (FDD 7) decodes to that measured machine rather than to one nobody captured; and the seed is a reset-time WRITE and not a read-side override, so a guest write still lands when the cells' own write enable (MODE FF1 bit 6, pc9821_text_mem's tram_msw_cell gate) is set. Fail-first: on the fixed-snapshot wiring the cell never leaves the INIT byte and the bench fails at step (b), and on the three-entry decode the round-trip loop at step (f) fails - positions 3-6 seed the measured 0x01 where the boot-device codes belong.

module tb_pc9821_msw_switch;
  reg clk_sys = 0;
  always #5 clk_sys = ~clk_sys;

  reg  rst_n_sys = 1'b0;
  reg [2:0] boot_order_sel = 3'd0;

  reg  [13:0] tram_cpu_addr = 14'd0;
  reg  [ 7:0] tram_cpu_din  = 8'h00;
  reg         tram_cpu_we   = 1'b0;
  wire [ 7:0] tram_cpu_dout;

  reg  [7:0] io_addr = 8'h00;
  reg  [7:0] io_din  = 8'h00;
  reg        io_wr   = 1'b0;
  wire [7:0] io_dout;

  localparam [13:0] MSW_FDD   = 14'h3FF2;
  localparam [13:0] MSW_BASEM = 14'h3FEA;

  // ==== DUT ====
  pc9821_gdc_text_dut u_gdc (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(1'b1),
      .io_wr(io_wr), .io_rd(1'b0), .io_addr(io_addr), .io_din(io_din), .io_dout(io_dout),
      .tram_cpu_addr(tram_cpu_addr), .tram_cpu_din(tram_cpu_din),
      .tram_cpu_we(tram_cpu_we), .tram_cpu_dout(tram_cpu_dout),
      .boot_order_sel(boot_order_sel),
      .cfg_seed_reload(1'b0)
  );

  integer errors = 0;

  task automatic machine_reset;
    begin
      @(negedge clk_sys);
      rst_n_sys = 1'b0;
      repeat (8) @(posedge clk_sys);
      @(negedge clk_sys);
      rst_n_sys = 1'b1;
      repeat (4) @(posedge clk_sys);
    end
  endtask

  task automatic read_cell(input [13:0] addr, output [7:0] data);
    begin
      @(negedge clk_sys);
      tram_cpu_addr = addr;
      tram_cpu_we   = 1'b0;
      @(posedge clk_sys);
      #1;
      data = tram_cpu_dout;
    end
  endtask

  task automatic write_cell(input [13:0] addr, input [7:0] data);
    begin
      @(negedge clk_sys);
      tram_cpu_addr = addr;
      tram_cpu_din  = data;
      tram_cpu_we   = 1'b1;
      @(posedge clk_sys);
      @(negedge clk_sys);
      tram_cpu_we   = 1'b0;
      tram_cpu_din  = 8'h00;
    end
  endtask

  task automatic write_io(input [7:0] portnum, input [7:0] data);
    begin
      @(negedge clk_sys);
      io_addr = portnum;
      io_din  = data;
      io_wr   = 1'b1;
      @(negedge clk_sys);
      io_wr   = 1'b0;
    end
  endtask

  reg [7:0] fdd_byte, base_byte;

  // Nibbles: ITF BANK7@0x5999/0x599B/0x59A0 (0x0/0x2/0x4); NP2kai bios1b.c:883-926 (0x6/0xa/0xb/0xc).
  function automatic [3:0] fdd_ref_nib(input [2:0] pos);
    case (pos)
      3'd0:    fdd_ref_nib = 4'd0;
      3'd1:    fdd_ref_nib = 4'd2;
      3'd2:    fdd_ref_nib = 4'd4;
      3'd3:    fdd_ref_nib = 4'd6;
      3'd4:    fdd_ref_nib = 4'd10;
      3'd5:    fdd_ref_nib = 4'd11;
      default: fdd_ref_nib = 4'd12;
    endcase
  endfunction

  task automatic expect_cells(input [7:0] want_fdd, input [7:0] want_base,
                              input [1023:0] where);
    begin
      read_cell(MSW_FDD, fdd_byte);
      read_cell(MSW_BASEM, base_byte);
      if (fdd_byte !== want_fdd) begin
        $display("FAIL %0s: 0xA3FF2 reads 0x%02x, want 0x%02x", where, fdd_byte, want_fdd);
        errors = errors + 1;
      end
      if (base_byte !== want_base) begin
        $display("FAIL %0s: 0xA3FEA reads 0x%02x, want 0x%02x (640 KB is hardcoded)", where, base_byte, want_base);
        errors = errors + 1;
      end
    end
  endtask

  integer i;

  // ==== CHECKS ====
  initial begin
    machine_reset;
    expect_cells(8'h01, 8'h0C, "(a) entry 0 must seed the measured FDD byte and keep the hardcoded base");
    $display("  (a) entry 0: 0xA3FF2 = 0x%02x (the machine's own switch byte), 0xA3FEA = 0x%02x (bits 2:0 = 4 = 640 KB, hardcoded)",
             fdd_byte, base_byte);

    boot_order_sel = 3'd1;
    machine_reset;
    expect_cells(8'h21, 8'h0C, "(b) the reset must seed the OSD's switch value and keep the hardcoded base");
    $display("  (b) Boot order 1 (0x20): 0xA3FF2 = 0x%02x, 0xA3FEA = 0x%02x (still 640 KB)",
             fdd_byte, base_byte);

    boot_order_sel = 3'd2;
    for (i = 0; i < 64; i = i + 1) @(posedge clk_sys);
    expect_cells(8'h21, 8'h0C, "(c) a mid-run change must not move the cells");
    $display("  (c) mid-run change to Boot order 2: cells unchanged (0x%02x/0x%02x)",
             fdd_byte, base_byte);

    machine_reset;
    expect_cells(8'h41, 8'h0C, "(d) the next reset must apply the new selection and keep the hardcoded base");
    $display("  (d) after the reset: 0xA3FF2 = 0x%02x, 0xA3FEA = 0x%02x (still 640 KB)",
             fdd_byte, base_byte);

    boot_order_sel = 3'd0;
    machine_reset;
    expect_cells(8'h01, 8'h0C, "(e) a reset on entry 0 must restore the measured bytes");
    $display("  (e) back on entry 0: 0x%02x/0x%02x", fdd_byte, base_byte);

    // Nibbles per fdd_ref_nib: ITF BANK7@0x5999/0x599B/0x59A0, NP2kai bios1b.c:883-926.
    for (i = 0; i < 7; i = i + 1) begin
      boot_order_sel = i[2:0];
      machine_reset;
      expect_cells({fdd_ref_nib(i[2:0]), 4'h1}, 8'h0C, "(f) every legal encoding must round-trip");
    end
    $display("  (f) all seven encodings round-trip: 0x01/0x21/0x41/0x61/0xA1/0xB1/0xC1, base always 0x0C");
    boot_order_sel = 3'd7;
    machine_reset;
    expect_cells(8'h01, 8'h0C, "(f) an unoffered position must describe the measured machine");
    $display("  (f) the unoffered FDD position (7) decodes to the measured 0x01/0x0C");

    write_io(8'h68, 8'h0D);
    write_cell(MSW_BASEM, 8'h55);
    read_cell(MSW_BASEM, base_byte);
    if (base_byte !== 8'h55) begin
      $display("FAIL (g): the guest's write to 0xA3FEA read back 0x%02x, want 0x55 - the seed must be a reset-time write, not a read override",
               base_byte);
      errors = errors + 1;
    end else
      $display("  (g) guest write with MODE FF1 bit 6 set: 0xA3FEA = 0x55");

    // Odd-cycle (1-cycle) reset must still seed BOTH MSW_FDD and MSW_BASEM with the new boot_order_sel.
    boot_order_sel = 3'd2;
    @(negedge clk_sys);
    rst_n_sys = 1'b0;
    @(posedge clk_sys);
    @(negedge clk_sys);
    rst_n_sys = 1'b1;
    repeat (4) @(posedge clk_sys);
    expect_cells(8'h41, 8'h0C, "(h) single-cycle reset must seed both MSW_FDD and MSW_BASEM");
    $display("  (h) single-cycle reset seeded 0xA3FF2 = 0x%02x, 0xA3FEA = 0x%02x", fdd_byte, base_byte);

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_MSW_SWITCH: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_MSW_SWITCH: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_MSW_SWITCH: TIMEOUT");
  end

endmodule
