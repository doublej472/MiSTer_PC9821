`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MEM_ROUTE_DECODE: the combinational CPU route decoder (pc9821_mem_route_decode.sv) classifies every address window and translation alias with zero latency against documented NEC PC-9821 Xe10 rules: 0xA0000-0xA3FFF selects text RAM and 0xA4000-0xA4FFF selects the CG window when window 0 is unmoved, 0xA5000-0xA7FFF is open bus (tram_gap) directly but RAM when reached via window 0 page 0x0A (TRAMGAP-XE10.TXT / WIN.TXT), 0xFA0000-0xFFFFFF mirrors 0xA0000-0xFFFFF and 0xF80000-0xF9FFFF is an open-bus hole under sys16m_en, 0xF00000-0xF7FFFF and 0xFFF00000-0xFFF7FFFF open the 512 KiB PEGC VRAM window (open bus when pegc_vram_en=0, packed/paced when pegc_vram_en=1), 0xFFFE8000-0xFFFFFFFF and 0xFFEE8000-0xFFEFFFFF alias the top BIOS window into low 20-bit addresses, pack-derived bases (ems_page_base, fw_shadow_base, peg_base) match sdram_pkg offsets above pack_base + PACK_BYTES, xe10_mode maps all four 24/31 kHz x 16/256-colour states, ANK 8x16 (pack+0x30000) and 8x8 (pack+0x80000) loader writes emit exact 16-bit font addresses/data, and map_local_line_accept fires only on mapper-local line reads with map_valid low.

`default_nettype none

module tb_pc9821_mem_route_decode;
  localparam [26:0] PACK_BYTES = 27'h010_0000;
  localparam [31:0] PACK_BASE  = 32'h0200_0000;

  reg [31:0] cpu_addr = 32'd0;
  reg        cpu_valid = 1'b0;
  reg        cpu_line_read = 1'b0;
  reg        cpu_run = 1'b1;
  reg        sys16m_en = 1'b1;
  reg        pegc_256 = 1'b0;
  reg        pegc_vram_en = 1'b0;
  reg        gvram_crt31k = 1'b0;
  reg [31:0] pack_base = PACK_BASE;

  reg [31:0] map_d_addr = 32'd0;
  reg        map_win0_moved = 1'b0;
  reg        map_gvram_window = 1'b0;
  reg        map_pegc_reg_win = 1'b0;
  reg        map_pegc_nc = 1'b0;
  reg        map_pegc_packed = 1'b0;
  reg        map_e_plane_nc = 1'b0;
  reg        map_absent_area = 1'b0;
  reg        map_ems_open_bus = 1'b0;
  reg        map_addr_ge_ram = 1'b0;
  reg        map_cpu_ready = 1'b0;
  reg        map_valid = 1'b0;

  reg        load_valid = 1'b0;
  reg        load_ready = 1'b0;
  reg        load_write = 1'b0;
  reg [31:0] load_addr = 32'd0;
  reg [31:0] load_din = 32'd0;
  reg [3:0]  load_be = 4'd0;

  wire        sys16m_mirror, sys16m_hole, peg_high, bios_top;
  wire [31:0] eff_addr, ems_page_base, fw_shadow_base, peg_base;
  wire [1:0]  xe10_mode;
  wire        peg_window, tram_window, tram_select, cg_win_select, tram_gap;
  wire        gvram_select, peg_reg_select, peg_aperture_open, open_select;
  wire        map_cpu_valid, map_local_line_accept, map_peg_route, map_pace_packed;
  wire [17:0] font_addr;
  wire [15:0] font_data;
  wire        font_we;

  // ==== DUT ====
  pc9821_mem_route_decode #(.PACK_BYTES(PACK_BYTES)) dut (.*);

  integer errors = 0;

  task automatic fail(input string msg);
    begin
      if (errors < 40) $display("FAIL mem_route_decode: %s", msg);
      errors = errors + 1;
    end
  endtask

  task automatic clear_map_flags;
    begin
      map_win0_moved   = 1'b0;
      map_gvram_window = 1'b0;
      map_pegc_reg_win = 1'b0;
      map_pegc_nc      = 1'b0;
      map_pegc_packed  = 1'b0;
      map_e_plane_nc   = 1'b0;
      map_absent_area  = 1'b0;
      map_ems_open_bus = 1'b0;
      map_addr_ge_ram  = 1'b0;
      map_cpu_ready    = 1'b0;
      map_valid        = 1'b0;
    end
  endtask

  // ==== STIMULUS ====
  // ==== CHECKS ====
  initial begin : run_checks
    integer a;
    reg [31:0] exp_eff;
    reg        exp_mirror, exp_hole, exp_pegh, exp_biostop;
    reg        exp_pegw, exp_tram, exp_cg, exp_gap, exp_open;

    // 1. Pack-derived base offsets (independent absolute literals for PACK_BASE=0x0200_0000,
    //    PACK_BYTES=0x010_0000: hidden regions begin at 0x0210_0000 with EMS +0x48000,
    //    shadow +0x58000, PEGC +0x80000).
    #1;
    if (ems_page_base !== 32'h0214_8000)
      fail($sformatf("ems_page_base mismatch: got %08x want 02148000", ems_page_base));
    if (fw_shadow_base !== 32'h0215_8000)
      fail($sformatf("fw_shadow_base mismatch: got %08x want 02158000", fw_shadow_base));
    if (peg_base !== 32'h0218_0000)
      fail($sformatf("peg_base mismatch: got %08x want 02180000", peg_base));

    // 2. xe10_mode truth table.
    gvram_crt31k = 1'b0; pegc_256 = 1'b0; #1; if (xe10_mode !== 2'd0) fail("xe10_mode 24k/16c");
    gvram_crt31k = 1'b1; pegc_256 = 1'b0; #1; if (xe10_mode !== 2'd1) fail("xe10_mode 31k/16c");
    gvram_crt31k = 1'b1; pegc_256 = 1'b1; #1; if (xe10_mode !== 2'd2) fail("xe10_mode 31k/256c");
    gvram_crt31k = 1'b0; pegc_256 = 1'b1; #1; if (xe10_mode !== 2'd3) fail("xe10_mode 24k/256c");
    gvram_crt31k = 1'b0; pegc_256 = 1'b0;

    // 3. Sweep 0xA0000-0xFFFFF (4 KiB steps) with win0_moved=0 and win0_moved=1.
    clear_map_flags();
    cpu_valid = 1'b1;
    cpu_run   = 1'b1;
    sys16m_en = 1'b1;
    pegc_vram_en = 1'b0;
    for (integer mv = 0; mv < 2; mv = mv + 1) begin
      map_win0_moved = mv[0];
      for (a = 32'h000A_0000; a <= 32'h000F_F000; a = a + 32'h1000) begin
        cpu_addr   = a;
        map_d_addr = a;
        #1;
        exp_tram = !mv[0] && (a >= 32'h000A_0000) && (a < 32'h000A_4000);
        exp_cg   = !mv[0] && (a >= 32'h000A_4000) && (a < 32'h000A_5000);
        exp_gap  = !mv[0] && (a >= 32'h000A_5000) && (a < 32'h000A_8000);
        if (tram_select !== exp_tram || cg_win_select !== exp_cg ||
            tram_gap !== exp_gap || open_select !== exp_gap)
          fail($sformatf("low-1M sweep addr=%08x mv=%0d tram=%b cg=%b gap=%b open=%b",
                         a, mv, tram_select, cg_win_select, tram_gap, open_select));
        if (eff_addr !== a)
          fail($sformatf("low-1M eff_addr changed at %08x: %08x", a, eff_addr));
      end
    end

    // 4. Sweep 0xF00000-0xFFFFFF (4 KiB steps) across sys16m_en x pegc_vram_en.
    clear_map_flags();
    for (integer s16 = 0; s16 < 2; s16 = s16 + 1) begin
      for (integer pven = 0; pven < 2; pven = pven + 1) begin
        sys16m_en    = s16[0];
        pegc_vram_en = pven[0];
        for (a = 32'h00F0_0000; a <= 32'h00FF_F000; a = a + 32'h1000) begin
          cpu_addr   = a;
          exp_mirror = s16[0] && (a >= 32'h00FA_0000);
          exp_hole   = s16[0] && (a >= 32'h00F8_0000) && (a < 32'h00FA_0000);
          exp_eff    = exp_mirror ? {12'd0, a[19:0]} : a;
          map_d_addr = exp_eff;
          #1;
          exp_pegw = s16[0] && (a < 32'h00F8_0000);
          exp_tram = exp_mirror && (exp_eff < 32'h000A_4000);
          exp_cg   = exp_mirror && (exp_eff >= 32'h000A_4000) && (exp_eff < 32'h000A_5000);
          exp_gap  = exp_mirror && (exp_eff >= 32'h000A_5000) && (exp_eff < 32'h000A_8000);
          exp_open = exp_hole || exp_gap || (exp_pegw && !pven[0]);
          if (sys16m_mirror !== exp_mirror || sys16m_hole !== exp_hole || eff_addr !== exp_eff ||
              peg_window !== exp_pegw || tram_select !== exp_tram || cg_win_select !== exp_cg ||
              open_select !== exp_open || peg_aperture_open !== (exp_pegw && !pven[0]) ||
              map_pace_packed !== (exp_pegw && pven[0]))
            fail($sformatf("15-16M sweep addr=%08x s16=%0d pven=%0d mirror=%b hole=%b pegw=%b open=%b",
                           a, s16, pven, sys16m_mirror, sys16m_hole, peg_window, open_select));
        end
      end
    end

    // 5. Sweep 0xFFF00000-0xFFFFFFFF (4 KiB steps) + 0xFFEE8000 A20 BIOS alias.
    clear_map_flags();
    for (integer s16 = 0; s16 < 2; s16 = s16 + 1) begin
      for (integer pven = 0; pven < 2; pven = pven + 1) begin
        sys16m_en    = s16[0];
        pegc_vram_en = pven[0];
        for (a = 32'h0000_0000; a <= 32'h000F_F000; a = a + 32'h1000) begin
          reg [31:0] hi_a;
          hi_a        = 32'hFFF0_0000 | a;
          cpu_addr    = hi_a;
          exp_pegh    = (a < 32'h0008_0000);
          exp_biostop = (a >= 32'h000E_8000);
          exp_eff     = exp_pegh ? {8'd0, hi_a[23:0]} :
                        exp_biostop ? {12'd0, hi_a[19:0]} : hi_a;
          map_d_addr  = exp_eff;
          map_addr_ge_ram = !exp_pegh && !exp_biostop;
          #1;
          exp_open = (exp_pegh && !pven[0]) || (!exp_pegh && !exp_biostop);
          if (peg_high !== exp_pegh || bios_top !== exp_biostop || eff_addr !== exp_eff ||
              peg_window !== exp_pegh || open_select !== exp_open)
            fail($sformatf("high-4G sweep addr=%08x s16=%0d pven=%0d pegh=%b biostop=%b pegw=%b open=%b",
                           hi_a, s16, pven, peg_high, bios_top, peg_window, open_select));
        end
      end
    end

    // A20-masked BIOS alias at 0xFFEE8000-0xFFEFFFFF.
    clear_map_flags();
    cpu_addr   = 32'hFFEE_8000;
    map_d_addr = 32'h000E_8000;
    #1;
    if (!bios_top || peg_high || eff_addr !== 32'h000E_8000 || open_select)
      fail("0xFFEE8000 A20 BIOS alias failed");
    cpu_addr   = 32'hFFEE_7FFC;
    map_d_addr = 32'hFFEE_7FFC;
    #1;
    if (bios_top || eff_addr !== 32'hFFEE_7FFC)
      fail("0xFFEE7FFC should not match bios_top");

    // 6. map_local_line_accept and map_cpu_valid gating.
    clear_map_flags();
    cpu_addr      = 32'h0002_0000;
    map_d_addr    = 32'h0002_0000;
    cpu_valid     = 1'b1;
    cpu_run       = 1'b1;
    cpu_line_read = 1'b1;
    map_cpu_ready = 1'b1;
    map_valid     = 1'b0;
    #1;
    if (!map_cpu_valid || !map_local_line_accept)
      fail("map_local_line_accept should assert for local mapper line read");
    map_valid = 1'b1;
    #1;
    if (map_local_line_accept)
      fail("map_local_line_accept must be low when map_valid is high");
    map_valid = 1'b0;
    cpu_run   = 1'b0;
    #1;
    if (map_cpu_valid || map_local_line_accept)
      fail("map_cpu_valid must be low when cpu_run is low");

    // 6b. Mapper-flag-driven routes (map_gvram_window, map_pegc_reg_win, map_pegc_packed,
    //     map_pegc_nc, map_e_plane_nc, map_absent_area, map_ems_open_bus, map_addr_ge_ram),
    //     checking gvram_select, peg_reg_select, map_peg_route, map_pace_packed, map_cpu_valid,
    //     and open_select.
    clear_map_flags();
    cpu_valid    = 1'b1;
    cpu_run      = 1'b1;
    sys16m_en    = 1'b1;
    pegc_vram_en = 1'b0;
    cpu_addr     = 32'h000C_0000;
    map_d_addr   = 32'h000C_0000;
    #1;
    if (gvram_select || peg_reg_select || map_peg_route || map_pace_packed || open_select || !map_cpu_valid)
      fail("mapper-flag baseline mismatch");

    // map_gvram_window -> gvram_select=1, blocks map_cpu_valid, open_select=0.
    clear_map_flags();
    cpu_addr         = 32'h000A_8000;
    map_d_addr       = 32'h000A_8000;
    map_gvram_window = 1'b1;
    #1;
    if (!gvram_select || peg_reg_select || map_peg_route || open_select || map_cpu_valid)
      fail("map_gvram_window routing mismatch");

    // map_pegc_reg_win -> peg_reg_select=1, blocks map_cpu_valid, open_select=0.
    clear_map_flags();
    cpu_addr         = 32'h000E_0000;
    map_d_addr       = 32'h000E_0000;
    map_pegc_reg_win = 1'b1;
    #1;
    if (gvram_select || !peg_reg_select || map_peg_route || open_select || map_cpu_valid)
      fail("map_pegc_reg_win routing mismatch");

    // map_pegc_packed -> map_peg_route=1, map_pace_packed=1, stays routed to mapper (map_cpu_valid=1).
    clear_map_flags();
    cpu_addr        = 32'h000A_8000;
    map_d_addr      = 32'h000A_8000;
    map_pegc_packed = 1'b1;
    #1;
    if (gvram_select || peg_reg_select || !map_peg_route || !map_pace_packed || open_select || !map_cpu_valid)
      fail("map_pegc_packed routing mismatch");

    // peg_window (0xF00000) -> map_peg_route=1 regardless of pegc_vram_en; open_select=!pegc_vram_en.
    clear_map_flags();
    cpu_addr     = 32'h00F0_0000;
    map_d_addr   = 32'h00F0_0000;
    pegc_vram_en = 1'b1;
    #1;
    if (!peg_window || !map_peg_route || !map_pace_packed || open_select || !map_cpu_valid)
      fail("peg_window enabled routing mismatch");
    pegc_vram_en = 1'b0;
    #1;
    if (!peg_window || !map_peg_route || map_pace_packed || !open_select || map_cpu_valid)
      fail("peg_window disabled routing mismatch");

    // map_pegc_nc -> open_select=1, blocks map_cpu_valid.
    clear_map_flags();
    cpu_addr    = 32'h000B_0000;
    map_d_addr  = 32'h000B_0000;
    map_pegc_nc = 1'b1;
    #1;
    if (gvram_select || peg_reg_select || map_peg_route || !open_select || map_cpu_valid)
      fail("map_pegc_nc routing mismatch");

    // map_e_plane_nc -> open_select=1, blocks map_cpu_valid.
    clear_map_flags();
    cpu_addr       = 32'h000E_0000;
    map_d_addr     = 32'h000E_0000;
    map_e_plane_nc = 1'b1;
    #1;
    if (gvram_select || peg_reg_select || map_peg_route || !open_select || map_cpu_valid)
      fail("map_e_plane_nc routing mismatch");

    // map_absent_area -> open_select=1, blocks map_cpu_valid.
    clear_map_flags();
    cpu_addr        = 32'h000C_8000;
    map_d_addr      = 32'h000C_8000;
    map_absent_area = 1'b1;
    #1;
    if (gvram_select || peg_reg_select || map_peg_route || !open_select || map_cpu_valid)
      fail("map_absent_area routing mismatch");

    // map_ems_open_bus -> open_select=1, blocks map_cpu_valid.
    clear_map_flags();
    cpu_addr         = 32'h000D_0000;
    map_d_addr       = 32'h000D_0000;
    map_ems_open_bus = 1'b1;
    #1;
    if (gvram_select || peg_reg_select || map_peg_route || !open_select || map_cpu_valid)
      fail("map_ems_open_bus routing mismatch");

    // cg_win_select masks open_select even when a non-window open flag is high (no overlap).
    clear_map_flags();
    cpu_addr        = 32'h000A_4000;
    map_d_addr      = 32'h000A_4000;
    map_absent_area = 1'b1;
    #1;
    if (!cg_win_select || open_select || map_cpu_valid)
      fail("cg_win_select did not mask open_select");

    // map_addr_ge_ram: open bus below 0xFFFF8000, but masked out for top 32 KiB BIOS alias.
    clear_map_flags();
    cpu_addr        = 32'h0100_0000;
    map_d_addr      = 32'h0100_0000;
    map_addr_ge_ram = 1'b1;
    #1;
    if (!open_select || map_cpu_valid)
      fail("map_addr_ge_ram should assert open_select below 0xFFFF8000");
    cpu_addr        = 32'hFFFF_8000;
    map_d_addr      = 32'h000F_8000;
    map_addr_ge_ram = 1'b0;
    #1;
    if (!bios_top || open_select || !map_cpu_valid)
      fail("top 32 KiB BIOS alias should route to mapper with open_select=0");
    clear_map_flags();

    // 7. ANK font-load snooping: 8x16 window (pack+0x30000..0x30FFF) and 8x8 window (pack+0x80000..0x807FF).
    load_valid = 1'b1; load_ready = 1'b1; load_write = 1'b1;
    load_din   = 32'hDEAD_BEEF;
    load_addr  = PACK_BASE + 32'h0003_0004;
    load_be    = 4'b0011;
    #1;
    if (!font_we || font_addr !== 18'h00002 || font_data !== 16'hBEEF)
      fail($sformatf("ANK16 lower half mismatch we=%b addr=%05x data=%04x", font_we, font_addr, font_data));
    load_be    = 4'b1100;
    #1;
    if (!font_we || font_addr !== 18'h00003 || font_data !== 16'hDEAD)
      fail($sformatf("ANK16 upper half mismatch we=%b addr=%05x data=%04x", font_we, font_addr, font_data));
    load_addr  = PACK_BASE + 32'h0008_0010;
    load_be    = 4'b0011;
    #1;
    if (!font_we || font_addr !== 18'h00808 || font_data !== 16'hBEEF)
      fail($sformatf("ANK8 lower half mismatch we=%b addr=%05x data=%04x", font_we, font_addr, font_data));
    load_addr  = PACK_BASE + 32'h0008_0800;
    #1;
    if (font_we)
      fail("font_we asserted past end of 8x8 ANK window");
    load_addr  = PACK_BASE + 32'h0003_0004;
    load_write = 1'b0;
    #1;
    if (font_we)
      fail("font_we asserted on non-write loader cycle");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_MEM_ROUTE_DECODE: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_MEM_ROUTE_DECODE: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #1_000_000;
    $fatal(1, "TB_PC9821_MEM_ROUTE_DECODE: TIMEOUT");
  end

endmodule

`default_nettype wire
