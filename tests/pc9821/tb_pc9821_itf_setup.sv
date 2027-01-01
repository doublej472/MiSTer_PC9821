`timescale 1ns / 1ps
`default_nettype none

// ==== WHAT THIS PROVES ====
// TB_PC9821_ITF_SETUP: standalone pure black-box verification of pc9821_itf_setup.sv (zero extra M10Ks, sharing a 1-cycle-latency backing RAM model): SETUP record AA55 marker and zero checksum over rows 1..10 across multiple setup_cfg encodings (BANK4@0x4924, BANK4@0xFC677-0xFC6B5, BANK3@0x37A3), cell 0x51 odd-parity bit 4 (BANK4@0x4839-0x4849), 40-byte restore sequence running across !rst_n_sys and yielding cleanly on !restore_can_step, 20-byte write-through overlay for 0x0497/0x1CA7/0x1C67/0x1C6D..0x1C6F/0x810..0x81D across cfg_ram_mib = 8, 16, 32, 64 MiB latched during reset, guest write clearing only the written cell's overlay hit, and cfg_seed_reload re-arming the overlay.

module tb_pc9821_itf_setup;

  reg clk_sys = 1'b0;
  always #10 clk_sys = ~clk_sys;

  reg        rst_n_sys         = 1'b0;
  reg        cg_record_restore = 1'b0;
  reg [23:0] setup_cfg         = 24'hF73EF3;
  reg  [6:0] cfg_ram_mib       = 7'd16;
  reg        cfg_seed_en       = 1'b1;
  reg        cfg_seed_reload   = 1'b0;
  reg        restore_can_step  = 1'b1;
  reg [12:0] rd_addr           = 13'd0;
  reg [12:0] wr_addr           = 13'd0;
  reg        wr_en             = 1'b0;

  wire        rec_busy;
  wire        rec_step;
  wire [12:0] rec_addr;
  wire  [7:0] rec_data;
  wire  [7:0] ovl_rd_data;

  // 8 KiB synchronous backing RAM model matching pc9821_cg's u_cg_ram port A (1-cycle read latency).
  reg [7:0] backing_ram [0:8191];
  reg [7:0] ram_rd_data = 8'h00;

  wire        port_we   = wr_en || rec_step;
  wire [12:0] port_addr = wr_en ? wr_addr : (rec_step ? rec_addr : rd_addr);
  reg   [7:0] guest_wdata = 8'h00;
  wire  [7:0] port_din  = wr_en ? guest_wdata : rec_data;

  integer init_i;
  initial begin
    for (init_i = 0; init_i < 8192; init_i = init_i + 1)
      backing_ram[init_i] = 8'h00;
    for (init_i = 0; init_i < 14; init_i = init_i + 1)
      backing_ram[pc9821_itf_setup_pkg::CG_RECORD_ADDR + init_i[12:0]] =
          pc9821_itf_setup_pkg::CG_RECORD_INIT[init_i*8 +: 8];
    for (init_i = 0; init_i < 28; init_i = init_i + 1)
      backing_ram[13'h040 + init_i[12:0]] =
          pc9821_itf_setup_pkg::CG_MIRROR_BYTES[init_i*8 +: 8];
  end

  always @(posedge clk_sys) begin
    if (port_we) backing_ram[port_addr] <= port_din;
    ram_rd_data <= backing_ram[port_addr];
  end

  // ==== DUT ====
  pc9821_itf_setup dut (
      .clk_sys          (clk_sys),
      .rst_n_sys        (rst_n_sys),
      .cg_record_restore(cg_record_restore),
      .setup_cfg        (setup_cfg),
      .cfg_ram_mib      (cfg_ram_mib),
      .cfg_seed_en      (cfg_seed_en),
      .cfg_seed_reload  (cfg_seed_reload),
      .restore_can_step (restore_can_step),
      .rd_addr          (rd_addr),
      .wr_addr          (wr_addr),
      .wr_en            (wr_en),
      .ram_rd_data      (ram_rd_data),
      .rec_busy         (rec_busy),
      .rec_step         (rec_step),
      .rec_addr         (rec_addr),
      .rec_data         (rec_data),
      .ovl_rd_data      (ovl_rd_data)
  );

  // ==== CHECKS ====
  integer errors = 0;

  task automatic fail(input [8*112-1:0] msg);
    begin
      $display("FAIL: %0s @ %0t", msg, $time);
      errors = errors + 1;
    end
  endtask

  task automatic read_ovl(input [12:0] a, output [7:0] val);
    begin
      @(negedge clk_sys);
      rd_addr = a;
      @(posedge clk_sys);
      #1;
      val = ovl_rd_data;
    end
  endtask

  task automatic write_guest(input [12:0] a, input [7:0] d);
    begin
      @(negedge clk_sys);
      wr_addr = a;
      guest_wdata = d;
      wr_en = 1'b1;
      @(posedge clk_sys);
      @(negedge clk_sys);
      wr_en = 1'b0;
    end
  endtask

  task automatic run_restore(input bit with_stalls, output integer steps_seen);
    integer cyc;
    reg [12:0] seen_addrs [0:63];
    begin
      steps_seen = 0;
      @(negedge clk_sys);
      cg_record_restore = 1'b1;
      restore_can_step  = 1'b1;
      @(posedge clk_sys);
      @(negedge clk_sys);
      cg_record_restore = 1'b0;

      if (!rec_busy)
        fail("rec_busy did not assert after cg_record_restore pulse");

      for (cyc = 0; cyc < 80; cyc = cyc + 1) begin
        if (with_stalls && (cyc == 0 || cyc == 1 || cyc == 15 || cyc == 30 || cyc == 44))
          restore_can_step = 1'b0;
        else
          restore_can_step = 1'b1;
        #1;
        if (!restore_can_step && rec_step)
          fail("rec_step asserted while restore_can_step was low");
        if (rec_step) begin
          if (steps_seen < 64) seen_addrs[steps_seen] = rec_addr;
          steps_seen = steps_seen + 1;
        end
        @(posedge clk_sys);
        @(negedge clk_sys);
        if (!rec_busy && cyc > 0) cyc = 80;
      end
      restore_can_step = 1'b1;

      if (rec_busy)
        fail("rec_busy still high after restore budget");
      if (steps_seen != 40) begin
        $display("FAIL: restore emitted %0d writes, expected 40", steps_seen);
        errors = errors + 1;
      end else begin
        // Verify exact 40-byte address ordering: record (0x810..0x81D), bank B (0x40..0x4B),
        // bank A (0x50..0x5B), table length (0x400..0x401).
        integer k;
        for (k = 0; k < 14; k = k + 1)
          if (seen_addrs[k] !== (13'h810 + k[12:0]))
            fail("restore address mismatch in SETUP record range 0x810..0x81D");
        for (k = 0; k < 12; k = k + 1)
          if (seen_addrs[14 + k] !== (13'h040 + k[12:0]))
            fail("restore address mismatch in DIP bank B range 0x040..0x04B");
        for (k = 0; k < 12; k = k + 1)
          if (seen_addrs[26 + k] !== (13'h050 + k[12:0]))
            fail("restore address mismatch in DIP bank A range 0x050..0x05B");
        if (seen_addrs[38] !== 13'h400 || seen_addrs[39] !== 13'h401)
          fail("restore address mismatch in table-length range 0x400..0x401");
      end
    end
  endtask

  task automatic check_setup_cfg_case(
      input [23:0] cfg,
      input  [7:0] exp_row2,
      input  [7:0] exp_row3,
      input  [7:0] exp_cksum,
      input  [7:0] exp_851e
  );
    integer steps, r;
    reg [7:0] sum, b;
    begin
      setup_cfg = cfg;
      // Corrupt target cells first so restore is non-vacuous.
      backing_ram[13'h812] = 8'hAA;
      backing_ram[13'h818] = 8'h00;
      backing_ram[13'h819] = 8'h00;
      backing_ram[13'h051] = 8'h00;
      backing_ram[13'h400] = 8'h83;
      backing_ram[13'h401] = 8'h01;

      run_restore(1'b0, steps);

      if (backing_ram[13'h812] !== exp_row2) begin
        $display("FAIL cfg=%06x: row2=%02x want %02x", cfg, backing_ram[13'h812], exp_row2);
        errors = errors + 1;
      end
      if (backing_ram[13'h813] !== exp_row3) begin
        $display("FAIL cfg=%06x: row3=%02x want %02x", cfg, backing_ram[13'h813], exp_row3);
        errors = errors + 1;
      end
      if (backing_ram[13'h814] !== 8'hCF)
        fail("record row 4 is not 0xCF");
      if (backing_ram[13'h818] !== 8'hAA || backing_ram[13'h819] !== 8'h55)
        fail("record marker at 0x818..0x819 is not 0xAA55");
      if (backing_ram[13'h81A] !== exp_cksum) begin
        $display("FAIL cfg=%06x: row10=%02x want %02x", cfg, backing_ram[13'h81A], exp_cksum);
        errors = errors + 1;
      end

      sum = 8'd0;
      for (r = 1; r <= 10; r = r + 1)
        sum = sum + backing_ram[13'h810 + r[12:0]];
      if (sum !== 8'd0) begin
        $display("FAIL cfg=%06x: rows 1..10 sum=%02x want 00", cfg, sum);
        errors = errors + 1;
      end

      // Cell 0x51 odd parity bit 4 (BANK4@0x4839-0x4849) + cells 0x52/0x53 mirror.
      if (backing_ram[13'h051] !== exp_851e) begin
        $display("FAIL cfg=%06x: cell 0x51=%02x want %02x", cfg, backing_ram[13'h051], exp_851e);
        errors = errors + 1;
      end
      if ((^backing_ram[13'h051]) !== 1'b1) begin
        $display("FAIL cfg=%06x: cell 0x51=%02x fails odd parity", cfg, backing_ram[13'h051]);
        errors = errors + 1;
      end
      if (backing_ram[13'h052] !== cfg[23:16] || backing_ram[13'h053] !== cfg[15:8])
        fail("cells 0x52/0x53 did not mirror setup_cfg[23:16]/[15:8]");
      if (backing_ram[13'h400] !== 8'h00 || backing_ram[13'h401] !== 8'h00)
        fail("saved table length 0x400..0x401 not cleared to 0x0000");

      // Also check live overlay reads of rows 2, 3, 8, 9, 10 match identically.
      if (rst_n_sys) begin
        read_ovl(13'h812, b); if (b !== exp_row2)  fail("overlay row 2 mismatch");
        read_ovl(13'h813, b); if (b !== exp_row3)  fail("overlay row 3 mismatch");
        read_ovl(13'h818, b); if (b !== 8'hAA)     fail("overlay row 8 != 0xAA");
        read_ovl(13'h819, b); if (b !== 8'h55)     fail("overlay row 9 != 0x55");
        read_ovl(13'h81A, b); if (b !== exp_cksum) fail("overlay row 10 checksum mismatch");
      end
    end
  endtask

  task automatic check_ram_size_overlay(
      input [6:0] mib,
      input [7:0] exp_1c67,
      input [7:0] exp_1c6d,
      input [7:0] exp_1c6e,
      input [7:0] exp_1c6f
  );
    reg [7:0] b;
    begin
      // Latch cfg_ram_mib during reset.
      @(negedge clk_sys);
      rst_n_sys   = 1'b0;
      cfg_ram_mib = mib;
      repeat (2) @(posedge clk_sys);
      @(negedge clk_sys);
      rst_n_sys   = 1'b1;
      // Mutate live cfg_ram_mib after reset release: latched cfg_ram_mib_eff must hold.
      cfg_ram_mib = 7'd4;

      read_ovl(13'h0497, b); if (b !== 8'h01)     fail("overlay 0x0497 != 0x01");
      read_ovl(13'h1CA7, b); if (b !== 8'h28)     fail("overlay 0x1CA7 != 0x28");
      read_ovl(13'h1C67, b);
      if (b !== exp_1c67) begin
        $display("FAIL mib=%0d: 0x1C67=%02x want %02x", mib, b, exp_1c67);
        errors = errors + 1;
      end
      read_ovl(13'h1C6D, b);
      if (b !== exp_1c6d) begin
        $display("FAIL mib=%0d: 0x1C6D=%02x want %02x", mib, b, exp_1c6d);
        errors = errors + 1;
      end
      read_ovl(13'h1C6E, b);
      if (b !== exp_1c6e) begin
        $display("FAIL mib=%0d: 0x1C6E=%02x want %02x", mib, b, exp_1c6e);
        errors = errors + 1;
      end
      read_ovl(13'h1C6F, b);
      if (b !== exp_1c6f) begin
        $display("FAIL mib=%0d: 0x1C6F=%02x want %02x", mib, b, exp_1c6f);
        errors = errors + 1;
      end
      cfg_ram_mib = mib;
    end
  endtask

  integer steps;
  reg [7:0] v;

  initial begin
    // 1. Power-up outputs are known (no X on overlay or restore control).
    #1;
    if ($isunknown(ovl_rd_data) || $isunknown(rec_busy) || $isunknown(rec_step))
      fail("X on public pc9821_itf_setup outputs at power-up");

    // 2. Restore works across !rst_n_sys AND yields cleanly on !restore_can_step.
    rst_n_sys = 1'b0;
    setup_cfg = 24'hF73EF3;
    backing_ram[13'h818] = 8'h11;
    backing_ram[13'h051] = 8'h22;
    backing_ram[13'h400] = 8'h99;
    run_restore(1'b1, steps);
    if (backing_ram[13'h818] !== 8'hAA || backing_ram[13'h051] !== 8'hE3 ||
        backing_ram[13'h400] !== 8'h00)
      fail("restore under !rst_n_sys with !restore_can_step stalls did not write expected bytes");

    // Release reset for live overlay & setup_cfg checks.
    @(negedge clk_sys);
    cfg_ram_mib = 7'd16;
    repeat (2) @(posedge clk_sys);
    @(negedge clk_sys);
    rst_n_sys = 1'b1;

    // 3. Multiple setup_cfg cases: checksum == 0, AA55 marker, cell 0x51 odd parity.
    check_setup_cfg_case(24'hF73EF3, 8'h0C, 8'h80, 8'hE6, 8'hE3); // defaults (2.5 MHz, 25 lines, auto 1M)
    check_setup_cfg_case(24'hF73EFB, 8'h04, 8'h80, 8'hEE, 8'hFB); // 20 lines
    check_setup_cfg_case(24'hF79EE3, 8'h1C, 8'h80, 8'hD6, 8'hE3); // memory-switch keep
    check_setup_cfg_case(24'hF79EEB, 8'h14, 8'h80, 8'hDE, 8'hFB); // 20 lines + keep
    check_setup_cfg_case(24'hF73E73, 8'h8C, 8'h80, 8'h66, 8'h73); // GDC 5 MHz
    check_setup_cfg_case(24'h763EF3, 8'h0C, 8'h81, 8'hE5, 8'hE3); // floppy 1M
    check_setup_cfg_case(24'h753EF3, 8'h0C, 8'h82, 8'hE4, 8'hE3); // floppy auto 640K
    check_setup_cfg_case(24'hF43EF3, 8'h0C, 8'h83, 8'hE3, 8'hE3); // floppy 640K
    check_setup_cfg_case(24'h763E73, 8'h8C, 8'h81, 8'h65, 8'h73); // GDC 5 MHz + 1M

    // 4. Write-through overlay for cfg_ram_mib = 8, 16, 32, 64 MiB.
    setup_cfg = 24'hF73EF3;
    check_ram_size_overlay(7'd8,  8'h70, 8'h38, 8'h00, 8'h00);
    check_ram_size_overlay(7'd16, 8'hF0, 8'h78, 8'h00, 8'h00);
    check_ram_size_overlay(7'd32, 8'hF0, 8'h78, 8'h10, 8'h00);
    check_ram_size_overlay(7'd64, 8'hF0, 8'h78, 8'h30, 8'h00);

    // Non-overlay cell passes through backing RAM directly.
    backing_ram[13'h1234] = 8'h5C;
    read_ovl(13'h1234, v);
    if (v !== 8'h5C) fail("non-overlay cell did not pass through backing RAM");

    // 5. Guest write clears only the written cell's overlay hit; untouched cells stay overlaid.
    backing_ram[13'h0497] = 8'hEE;
    backing_ram[13'h1CA7] = 8'hDD;
    backing_ram[13'h818]  = 8'hCC;
    backing_ram[13'h819]  = 8'hBB;
    // Before guest wr_en, overlay masks all four cells.
    read_ovl(13'h0497, v); if (v !== 8'h01) fail("0x0497 was not overlaid before guest write");
    read_ovl(13'h818,  v); if (v !== 8'hAA) fail("0x818 was not overlaid before guest write");

    write_guest(13'h0497, 8'h3A);
    write_guest(13'h1C67, 8'h4B);
    write_guest(13'h818,  8'h5D);

    read_ovl(13'h0497, v); if (v !== 8'h3A) fail("guest write to 0x0497 did not clear overlay hit");
    read_ovl(13'h1C67, v); if (v !== 8'h4B) fail("guest write to 0x1C67 did not clear overlay hit");
    read_ovl(13'h818,  v); if (v !== 8'h5D) fail("guest write to 0x818 did not clear overlay hit");
    read_ovl(13'h1CA7, v); if (v !== 8'h28) fail("untouched 0x1CA7 lost its overlay after sibling write");
    read_ovl(13'h819,  v); if (v !== 8'h55) fail("untouched 0x819 lost its overlay after sibling write");

    // 6. cfg_seed_reload re-arms the overlay for all 20 cells.
    @(negedge clk_sys);
    cfg_seed_reload = 1'b1;
    @(posedge clk_sys);
    @(negedge clk_sys);
    cfg_seed_reload = 1'b0;

    read_ovl(13'h0497, v); if (v !== 8'h01) fail("cfg_seed_reload did not re-arm 0x0497");
    read_ovl(13'h1C67, v); if (v !== 8'hF0) fail("cfg_seed_reload did not re-arm 0x1C67");
    read_ovl(13'h818,  v); if (v !== 8'hAA) fail("cfg_seed_reload did not re-arm 0x818");

    // 7. cfg_seed_en = 0 bypasses the overlay completely and ignores wr_en tracking.
    cfg_seed_en = 1'b0;
    read_ovl(13'h0497, v); if (v !== 8'h3A) fail("cfg_seed_en=0 did not expose backing RAM at 0x0497");
    read_ovl(13'h818,  v); if (v !== 8'h5D) fail("cfg_seed_en=0 did not expose backing RAM at 0x818");
    write_guest(13'h1CA7, 8'h77);
    cfg_seed_en = 1'b1;
    read_ovl(13'h1CA7, v); if (v !== 8'h28) fail("write while cfg_seed_en=0 cleared overlay bit");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ITF_SETUP: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_ITF_SETUP: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_ITF_SETUP: TIMEOUT");
  end

endmodule

`default_nettype wire
