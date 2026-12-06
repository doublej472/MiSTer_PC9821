`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SETUP_RECORD: the CG configuration record and the software-DIP mirror follow the
// The configuration record and the software-DIP mirror in the CG store carry the OSD's SETUP items: record row 2 (code 0x2056), which SETUP stores as the inverted DIP switch 2 and the ITF writes back inverted into port 0x31, is ~port 0x31: 0x0C at the defaults (GDC 2.5 MHz, 25 lines, initialise) with bit 3 cleared for 20 lines (0x04), bit 4 set for keep (0x1C) and both for both (0x14), and bit 7 set at GDC 5 MHz (the factory 0x8C, BANK3@0x09F0), because SETUP's GDC clock getter reads row 2 bit 7 (BANK3@0x37A3 `call 0x20db / shr al,0x7`, value 1 = 2.5 MHz) and the owner's Xe10, photographed in SETUP, shows 2.5 MHz (docs/bios-setup.md, The Xe10 as found), row 3, DIP switch 3 stored inverted, is 0x80 at the default floppy disk mode auto (1M), the factory 0x81 at 1M and 0x82 / 0x83 at auto (640K) / 640K (bits 1:0 the complement of SETUP's value 3/2/1/0), row 4 is 0xCF in every state (the factory 0xCD with bit 1 set: SETUP's Sound item stored 1 = not used, the owner's Xe10 as found, docs/bios-setup.md, The Xe10 as found, whose 0x881E reads 0x7C in docs/probes/XE10CFG-XE10-CFG0.TXT; the ITF's sound POST reads the bit at BANK4@0x2967), and row A is recomputed so the ITF's sum check over rows 1..0xA stays 0 with the AA55 marker in place (BANK4@0x4677-0x46B5) in every state, with 0xE6 at the defaults (row 2 0x0C, row 3 0x80), 0xE5 / 0xE4 / 0xE3 at 1M / auto (640K) / 640K, 0x66 at GDC 5 MHz and 0x65 at GDC 5 MHz with 1M (the factory 0x67 less row 4's bit 1); a program's write to a record row reads back until the CPU-reset echo clear, then the OSD row again; the bank-A mirror cell the ITF copies into port 0x871E at POST (code 0x0156 row 3, BANK4@0x4439-0x4465) is re-written from setup_cfg by every restore pulse, so a program's write there lasts until the next reset (the machine reset or the guest's 0x534 reboot, pc9821_iobus's sdip_seed_pulse) and the OSD's 0x871E byte is what POST copies, the other mirror cells keeping the measured bytes (0x881E = 0x7C, Sound not used, the capture's byte); the mirror's 0x861E cell (code 0x0156 row 2) is the OSD's floppy-mode byte after every restore, the bytes the Xe10 holds after SETUP stored each mode (F7 / 76 / 75 / F4 at auto (1M) / 1M / auto (640K) / 640K, docs/probes/XE10CFG-XE10-CFG0/CFGF3/CFGF1/CFGF0.TXT). The mirror's 0x851E cell (code 0x0156 row 1) is the port-0x31 image the firmware's own writers store there, not the port's read-back 02: the ITF's re-sync (BANK4@0x4839-0x4849) and SETUP's accessor (BANK3@0x220B-0x221D) take port 0x31 with bit 4 made the odd-parity bit, so after every restore it is E3 at the defaults (port 0x31 F3, docs/probes/XE10CFG-XE10-CFG0.TXT), FB at 20 lines, E3 at keep, FB at both and 73 at GDC 5 MHz (the Xa7C9W capture's own cell, qemu-pc98 roms/pc98bios/memsw.inc `.byte 0x01, 0x01, 0x73`), bit 5 (the internal hard disk, use) set in every state, because the ITF's POST copy writes it to 0x851E, port 0x31 follows that write, and the IDE ROM detaches the hard disks when port 0x31 bit 5 reads 0 (BANK3@0x2F5-0x324). After a restore at the defaults every one of the 24 mirror cells is the byte the ITF's re-sync (BANK4@0x4824-0x486F) stores from the ports the core seeds, which its POST copy (BANK4@0x4439-0x4482) writes back: bank A 7C E3 F7 3E 7C 7F FF BF 7F 7F 49 98 (docs/probes/XE10CFG-XE10-CFG0.TXT SDIPA0 with 0x851E's cell port 0x31's image and 0x861E auto (1M)), bank B 8F then eleven 80 (SDIPB). Fail-first by mutation (tests/pc9821/mutations.json): with the record row or the mirror cell constant, or the checksum not recomputed, the non-default steps fail, with row 2 bit 7 the constant factory 1 (the core before it followed the GDC clock) the defaults fail, with row 4 the factory 0xCD (Sound used) the defaults fail, and with the 0x851E cell the port's read-back 02 (the core before this cell was composed) every row-1 step fails. The ITF's saved-table length (code 0x1056 line 0x20 rows 0/1, the length word of the port table the ITF saves from code 0x5610 up, BANK4@0x2136-0x2192, and does not rewrite while it is non-zero, BANK4@0x1D34-0x1D64) reads 0000 after every restore, the length a core load starts from: the next POST's KANJI CG-RAM test (BANK4@0x0076-0x00F4) zeroes the table's part past code 0x5620 (the Xa7C9W capture's length 0x15A crosses it too, qemu-pc98 roms/pc98bios/memsw.inc), so a kept length made the boot after fail the table check (BANK4@0x4741-0x47AD) and install the factory DIP image (BANK4@0x47B2) - FAIL-FIRST, the replayed length 0183 survived the restore.
// BIOS evidence (SETUP accessors, ITF record check and re-sync, probes): docs/bios-setup.md.

module tb_pc9821_setup_record;

  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg rst_n_sys = 0;

  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_addr = 8'hA1, io_din = 8'h00;
  wire [7:0] io_dout;
  reg        cg_record_restore = 0;
  reg        cfg_seed_reload = 0;
  reg [23:0] setup_cfg = 24'hF73EF3;

  // ==== DUT ====
  pc9821_cg dut (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(1'b0),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din), .io_dout(io_dout),
      .cg_win_byte_sel(5'd0), .cg_win_rd(1'b0), .cg_win_dout(), .cg_win_din(8'h00),
      .cg_win_we(1'b0),
      .font_word_valid(1'b0), .font_word_data(32'd0),
      .font_ld_addr(18'd0), .font_ld_data(16'd0), .font_ld_we(1'b0),
      .cg_record_restore(cg_record_restore),
      .setup_cfg(setup_cfg),
      .bios_set(4'd0),
      .cfg_ram_mib(7'd16), .cfg_seed_en(1'b1), .cfg_seed_reload(cfg_seed_reload),
      .ank_rd_addr(11'd0), .jc_rd_bank(2'd0), .jc_rd_cell(7'd0), .jc_rd_word(2'd0),
      .cg_ram_vid_addr(13'd0), .tram_vid_q(8'h20),
      .v_pitch(8'd40), .v_col40(1'b0), .v_sad(16'd0),
      .wk_go(1'b0), .wk_k(10'd0), .wk_bank_in(2'd0), .hdot(10'd0)
  );

  integer errors = 0;
  reg [7:0] value;

  // ==== CHECKS ====
  task automatic fail(input [8*110-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic write_io(input [7:0] portnum, input [7:0] data);
    begin
      @(negedge clk_sys);
      io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk_sys); io_wr = 0;
    end
  endtask

  task automatic read_io(input [7:0] portnum, output [7:0] data);
    begin
      @(negedge clk_sys);
      io_addr = portnum; io_rd = 1;
      #1 data = io_dout;
      @(negedge clk_sys); io_rd = 0;
      @(negedge clk_sys);
    end
  endtask

  task automatic read_cell(input [7:0] hi, input [7:0] lo, input [7:0] a5, output [7:0] data);
    begin
      write_io(8'hA1, hi);
      write_io(8'hA3, lo);
      write_io(8'hA5, a5);
      read_io(8'hA9, data);
    end
  endtask
  task automatic write_cell(input [7:0] hi, input [7:0] lo, input [7:0] a5, input [7:0] data);
    begin
      write_io(8'hA1, hi);
      write_io(8'hA3, lo);
      write_io(8'hA5, a5);
      write_io(8'hA9, data);
    end
  endtask

  task automatic check_row(input [3:0] row, input [7:0] want, input [8*64-1:0] what);
    begin
      read_cell(8'h20, 8'h56, {4'h0, row}, value);
      if (value !== want) begin
        $display("FAIL: %0s: record row %0d = %02x, want %02x", what, row, value, want);
        errors = errors + 1;
      end else
        $display("  %0s: record row %0d = %02x", what, row, value);
    end
  endtask
  task automatic check_record_valid(input [8*64-1:0] what);
    reg [7:0] sum, hi, lo;
    integer r;
    begin
      read_cell(8'h20, 8'h56, 8'h08, hi);
      read_cell(8'h20, 8'h56, 8'h09, lo);
      if ({hi, lo} !== 16'hAA55) begin
        $display("FAIL: %0s: marker %02x%02x, want AA55", what, hi, lo);
        errors = errors + 1;
      end
      sum = 8'd0;
      for (r = 1; r <= 10; r = r + 1) begin
        read_cell(8'h20, 8'h56, r[7:0], value);
        sum = sum + value;
      end
      if (sum !== 8'd0) begin
        $display("FAIL: %0s: rows 1..0xA sum to %02x, the ITF wants 0", what, sum);
        errors = errors + 1;
      end
    end
  endtask

  task automatic check_mirror(input [3:0] row, input [7:0] want, input [8*64-1:0] what);
    begin
      read_cell(8'h01, 8'h56, {4'h0, row}, value);
      if (value !== want) begin
        $display("FAIL: %0s: mirror bank A row %0d = %02x, want %02x", what, row, value, want);
        errors = errors + 1;
      end else
        $display("  %0s: mirror bank A row %0d = %02x", what, row, value);
    end
  endtask

  task automatic restore;
    begin
      @(negedge clk_sys); cg_record_restore = 1'b1;
      @(negedge clk_sys); cg_record_restore = 1'b0;
      repeat (60) @(negedge clk_sys);
    end
  endtask
  task automatic echo_clear;
    begin
      @(negedge clk_sys); cfg_seed_reload = 1'b1;
      @(negedge clk_sys); cfg_seed_reload = 1'b0;
      @(negedge clk_sys);
    end
  endtask

  initial begin
    repeat (3) @(negedge clk_sys);
    restore;
    @(negedge clk_sys); rst_n_sys = 1'b1;
    repeat (4) @(negedge clk_sys);

    check_row(4'd2, 8'h0C, "(a) defaults: GDC 2.5 MHz, 25 lines, initialise");
    check_row(4'd3, 8'h80, "(a) defaults: auto (1M)");
    check_row(4'd4, 8'hCF, "(a) defaults, row 4: Sound not used (as found)");
    check_row(4'd10, 8'hE6, "(a) defaults, the sum byte (row 2 0x0C, row 3 0x80)");
    check_record_valid("(a) defaults");
    check_mirror(4'd2, 8'hF7, "(a) defaults, 0x861E: auto (1M)");
    check_mirror(4'd3, 8'h3E, "(a) defaults, 0x871E");
    check_mirror(4'd4, 8'h7C, "(a) defaults, 0x881E: Sound not used (as found)");
    check_mirror(4'd1, 8'hE3, "(a) defaults, 0x851E: port 0x31 F3's image");

    setup_cfg = 24'hF73EFB;
    #1;
    check_row(4'd2, 8'h04, "(b) Text lines 20");
    check_record_valid("(b) Text lines 20");

    setup_cfg = 24'hF79EE3;
    #1;
    check_row(4'd2, 8'h1C, "(c) keep");
    check_record_valid("(c) keep");

    setup_cfg = 24'hF79EEB;
    #1;
    check_row(4'd2, 8'h14, "(d) 20 lines + keep");
    check_row(4'd4, 8'hCF, "(d) 20 lines + keep, row 4 unmoved");
    check_record_valid("(d) 20 lines + keep");

    setup_cfg = 24'hF73EF3;
    #1;
    write_cell(8'h20, 8'h56, 8'h02, 8'h04);
    check_row(4'd2, 8'h04, "(e) a program's record write reads back");
    echo_clear;
    check_row(4'd2, 8'h0C, "(e) after the CPU reset, the OSD row");

    write_cell(8'h01, 8'h56, 8'h03, 8'h1E);
    check_mirror(4'd3, 8'h1E, "(f) a program's mirror write reads back");
    echo_clear;
    check_mirror(4'd3, 8'h1E, "(f) the mirror is store, not seed: it survives the echo clear");
    setup_cfg = 24'hF79EE3;
    restore;
    check_mirror(4'd2, 8'hF7, "(f) after the restore, 0x861E from the OSD");
    check_mirror(4'd3, 8'h9E, "(f) after the restore, 0x871E from the OSD");
    check_mirror(4'd0, 8'h7C, "(f) after the restore, 0x841E the measured byte");
    setup_cfg = 24'hF73EF3;
    restore;
    check_mirror(4'd2, 8'hF7, "(f) defaults restored, 0x861E");
    check_mirror(4'd3, 8'h3E, "(f) defaults restored, 0x871E");

    setup_cfg = 24'h763EF3;
    #1;
    check_row(4'd3, 8'h81, "(g) 1M, the factory row");
    check_row(4'd10, 8'hE5, "(g) 1M, the sum byte");
    check_row(4'd4, 8'hCF, "(g) 1M, row 4 unmoved");
    check_record_valid("(g) 1M");
    restore;
    check_mirror(4'd2, 8'h76, "(g) 1M, 0x861E the measured byte");
    setup_cfg = 24'h753EF3;
    #1;
    check_row(4'd3, 8'h82, "(g) auto (640K)");
    check_row(4'd10, 8'hE4, "(g) auto (640K), the sum byte");
    check_row(4'd4, 8'hCF, "(g) auto (640K), row 4 unmoved");
    check_record_valid("(g) auto (640K)");
    restore;
    check_mirror(4'd2, 8'h75, "(g) auto (640K), 0x861E");
    setup_cfg = 24'hF43EF3;
    #1;
    check_row(4'd3, 8'h83, "(g) 640K");
    check_row(4'd10, 8'hE3, "(g) 640K, the sum byte");
    check_row(4'd4, 8'hCF, "(g) 640K, row 4 unmoved");
    check_record_valid("(g) 640K");
    restore;
    check_mirror(4'd2, 8'hF4, "(g) 640K, 0x861E");
    check_mirror(4'd3, 8'h3E, "(g) 640K, 0x871E unchanged");
    setup_cfg = 24'hF73EF3;
    #1;
    restore;
    check_row(4'd3, 8'h80, "(g) back to the default auto (1M)");
    check_mirror(4'd2, 8'hF7, "(g) back to auto (1M), 0x861E");

    // 0x851E cell: ITF re-sync BANK4@0x4841-0x4849.
    setup_cfg = 24'hF73EFB;
    restore;
    check_mirror(4'd1, 8'hFB, "(h) 20 lines, 0x851E");
    setup_cfg = 24'hF79EE3;
    restore;
    check_mirror(4'd1, 8'hE3, "(h) keep, 0x851E");
    setup_cfg = 24'hF79EEB;
    restore;
    check_mirror(4'd1, 8'hFB, "(h) 20 lines + keep, 0x851E");
    setup_cfg = 24'hF73E73;
    restore;
    check_mirror(4'd1, 8'h73, "(h) GDC 5 MHz, 0x851E: the Xa7C9W capture's cell");
    write_cell(8'h01, 8'h56, 8'h01, 8'h02);
    check_mirror(4'd1, 8'h02, "(h) a program's write to the 0x851E cell reads back");
    setup_cfg = 24'hF73EF3;
    restore;
    check_mirror(4'd1, 8'hE3, "(h) defaults restored, 0x851E");

    // Row 2 bit 7: SETUP GDC clock getter BANK3@0x37A3; 5 MHz table BANK4@0x4924.
    setup_cfg = 24'hF73E73;
    #1;
    check_row(4'd2, 8'h8C, "(i) GDC 5 MHz, the factory row");
    check_row(4'd10, 8'h66, "(i) GDC 5 MHz, the sum byte (row 3 0x80)");
    check_record_valid("(i) GDC 5 MHz");
    setup_cfg = 24'h763E73;
    #1;
    check_row(4'd2, 8'h8C, "(i) GDC 5 MHz + 1M, row 2");
    check_row(4'd3, 8'h81, "(i) GDC 5 MHz + 1M, row 3");
    check_row(4'd10, 8'h65, "(i) GDC 5 MHz + 1M, the sum byte (0x67 less bit 1)");
    check_record_valid("(i) GDC 5 MHz + 1M");
    setup_cfg = 24'h763EF3;
    #1;
    check_row(4'd2, 8'h0C, "(i) GDC 2.5 MHz + 1M (the Xe10 as found), row 2");
    check_row(4'd10, 8'hE5, "(i) GDC 2.5 MHz + 1M, the sum byte");
    check_record_valid("(i) GDC 2.5 MHz + 1M");
    setup_cfg = 24'hF73EF3;
    #1;
    check_row(4'd2, 8'h0C, "(i) back to the defaults, row 2");

    // Mirror cells: docs/probes/XE10CFG-XE10-CFG0.TXT SDIPA0/SDIPB; ITF re-sync BANK4@0x4824-0x486F, POST copy BANK4@0x4439-0x4482.
    begin : all_cells
      reg [7:0] want_a [0:11];
      reg [7:0] want_b;
      integer c;
      want_a[0] = 8'h7C; want_a[1] = 8'hE3; want_a[2] = 8'hF7;  want_a[3] = 8'h3E;
      want_a[4] = 8'h7C; want_a[5] = 8'h7F; want_a[6] = 8'hFF;  want_a[7] = 8'hBF;
      want_a[8] = 8'h7F; want_a[9] = 8'h7F; want_a[10] = 8'h49; want_a[11] = 8'h98;
      setup_cfg = 24'hF73EF3;
      restore;
      for (c = 0; c < 12; c = c + 1) check_mirror(c[3:0], want_a[c], "(j) defaults, bank A");
      for (c = 0; c < 12; c = c + 1) begin
        want_b = (c == 0) ? 8'h8F : 8'h80;
        read_cell(8'h01, 8'h56, 8'h20 | c[7:0], value);
        if (value !== want_b) begin
          $display("FAIL: (j) defaults: mirror bank B row %0d = %02x, want %02x", c, value, want_b);
          errors = errors + 1;
        end else
          $display("  (j) defaults: mirror bank B row %0d = %02x", c, value);
      end
    end

    // Saved-table length: BANK4@0x2136-0x2192, check BANK4@0x1D34-0x1D64 and 0x4741-0x47AD, KANJI CG-RAM test BANK4@0x0076-0x00F4.
    begin : table_len
      reg [7:0] lo, hi, tail;
      write_cell(8'h10, 8'h56, 8'h20, 8'h83);   // length low  (BANK4@0x2151-0x2156, si = 0)
      write_cell(8'h10, 8'h56, 8'h21, 8'h01);
      write_cell(8'h20, 8'h56, 8'h20, 8'hBF);
      read_cell(8'h10, 8'h56, 8'h20, lo);
      read_cell(8'h10, 8'h56, 8'h21, hi);
      if ({hi, lo} !== 16'h0183) begin
        $display("FAIL: (k) vacuous: the replayed table length reads %02x%02x, want 0183", hi, lo);
        errors = errors + 1;
      end
      write_cell(8'h20, 8'h56, 8'h20, 8'h00);
      restore;
      read_cell(8'h10, 8'h56, 8'h20, lo);
      read_cell(8'h10, 8'h56, 8'h21, hi);
      read_cell(8'h20, 8'h56, 8'h20, tail);
      if ({hi, lo} !== 16'h0000) begin
        $display("FAIL: (k) after a restore the ITF's saved-table length is %02x%02x, want 0000 (BANK4@0x4741 would sum a wiped table)", hi, lo);
        errors = errors + 1;
      end else
        $display("  (k) after a restore: table length 0000 (tail cell %02x, the KANJI test's)", tail);
    end

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SETUP_RECORD: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SETUP_RECORD: FAIL (%0d errors)", errors);
  end

  initial begin
    #5_000_000;
    $fatal(1, "TB_PC9821_SETUP_RECORD: TIMEOUT");
  end

endmodule
