`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MEMORY_MAP:
// The memory map's decode: every region routes where it should, including the 32 MiB open-bus boundary and the absent ROM area at 0xC0000-0xD7FFF minus the 0xCC000-0xCFFFF PC-9801-86 SOUND.ROM window (served from the pack; its 0x461 = 0x0C alias included), which this block decodes and leaves unclaimed rather than serving. The local open-bus path answers in one cycle and these assertions record that shape: it is a z486 hazard, unreachable in the built design, and tb_pc9821_open_bus.sv is the bench that pins the correct phases. It also transforms the 0x043F 0x2-nibble EMS window at 0xB0000-0xBFFFF: the identity state leaves the GVRAM planes there alone, the 0x22 state reads and writes a 64 KiB page in the backend, and the unmapped state reaches neither the planes nor the backend -- and the window is a first-MiB aperture, so a guest address above 1 MiB with the same low 20 bits stays ordinary RAM. And it pins the ROM windows' read-only contract: a store into the 0xE8000-0xF7FFF main BIOS, the 0xD8000-0xD9FFF option-ROM window or the 0xCC000-0xCFFFF SOUND.ROM window is rejected in BOTH 0x053D bit-1 gate states (their only backing is the pack, and NP2kai discards those stores: cpumem.c:135 memnc_wr8), while the 0xF8000-0xFFFFF window's store is gated by 0x053D bit 1 and falls into the BIOS shadow. The intensity window 0xE0000-0xE7FFF, and its window-0 0x0E alias at 0x80000, is a plane only in the 16-colour mode (0x6A FF2 num 0): in the digital mode it decodes no plane and is the open-bus slot e_plane_nc, as the machine answers FF there and keeps no store (docs/probes/DMAROUTE-XE10.TXT case P4 view V1, docs/probes/VRAM2.TXT `E000wrote= 00 FF 55 AA` / `got= FF FF FF FF`, docs/probes/WIN.TXT `0461=0E rb=0F b=FFFF a=FFFF`) - FAIL-FIRST, the core decoded the plane in every mode. With 0x053D bit 4 clear, 0xD8000-0xD9FFF is the open-bus slot for reads and stores (docs/probes/LNX-XE10-D8RAM.TXT GATE_OFF: FF before and after a fill) - FAIL-FIRST, the core fell through to RAM.

module tb_pc9821_memory_map;
  reg [3:0] top_bank = 4'd8;
  reg ide_rom_enable = 0;
  reg ide_ram_gate = 1'b1;
  reg bios_ram_gate = 0;
  reg        top_shadow_en = 0;
  reg        fw_shadow_dirty = 0;
  reg [31:0] fw_shadow_base = 32'h0209_0000;
  wire       fw_shadow_store;
  reg [7:0] win0_sel = 8'h08;
  wire       win0_sel_moved = (win0_sel != 8'h08);
  reg [31:0] pack_base = 32'h0200_0000;
  reg [31:0] guest_ram_bytes = 32'h0200_0000;
  reg [31:0] gvram_base = 32'h0300_0000;
  reg gvram_access_page = 0;
  wire gvram_window;
  wire [1:0] gvram_win_plane;
  wire [14:0] gvram_win_offset;
  reg [31:0] cpu_addr = 0;
  reg [31:0] cpu_din = 0;
  reg [3:0] cpu_be = 0;
  reg [7:0] cpu_burstcount = 0;
  reg cpu_line_read = 0, cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout, mem_addr, mem_din;
  wire [31:0] cpu_line_word;
  wire [3:0] mem_be;
  wire [7:0] mem_burstcount;
  wire mem_line_read, mem_valid, mem_write;
  reg [31:0] mem_dout = 32'h89ABCDEF;
  reg [127:0] mem_line_dout = 128'h00112233445566778899AABBCCDDEEFF;
  reg mem_ready = 0, mem_resp_valid = 0, mem_line_resp_valid = 0;
  wire cpu_ready, cpu_resp_valid, cpu_line_word_valid;
  wire absent_area;

  // ==== DUT ====
  reg  [1:0]  ems_state = 2'd0;
  reg  [31:0] ems_page_base = 32'd0;
  wire        ems_open_bus;
  reg         peg_window = 1'b0;
  reg  [31:0] peg_base = 32'd0;
  wire        pegc_256 = 1'b0;
  wire        pegc_plane = 1'b0;
  wire  [3:0] pegc_bank_a = 4'd0, pegc_bank_b = 4'd0;
  wire        pegc_packed, pegc_reg_win, pegc_nc;

  reg  [1:0] d8_bank = 2'b00;

  wire addr_ge_ram;
  wire [31:0] d_addr;
  wire        win0_moved;
  wire [31:0] cpu_addr_raw = cpu_addr;
  wire        xl_low20 = 1'b0;
  wire        xl_peg = 1'b0;
  reg        mode2_16color = 1'b0;
  wire       e_plane_nc;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_memory_map dut (.*);

  integer errors = 0;
  // ==== STIMULUS ====
  task automatic check_gvram(input [31:0] addr, input [31:0] identity,
                             input [1:0] plane, input [14:0] off);
    begin
      cpu_addr = addr;
      #1;
      if (!gvram_window || gvram_win_plane !== plane ||
          gvram_win_offset !== off || mem_addr !== identity) begin
        $display("FAIL gvram %08x -> win=%b plane=%0d off=%04x mem=%08x, want plane=%0d off=%04x mem=%08x",
                 addr, gvram_window, gvram_win_plane, gvram_win_offset,
                 mem_addr, plane, off, identity);
        errors = errors + 1;
      end
    end
  endtask

  task automatic check_e_nc(input [31:0] addr, input bit want_nc);
    begin
      cpu_addr = addr;
      #1;
      if ((want_nc && gvram_window) || e_plane_nc !== want_nc) begin
        $display("FAIL e-slot %08x (16-colour=%b) -> win=%b e_plane_nc=%b, want no plane window and e_plane_nc=%b",
                 addr, mode2_16color, gvram_window, e_plane_nc, want_nc);
        errors = errors + 1;
      end
    end
  endtask

  task automatic check_ram_page(input [31:0] addr, input [31:0] expected);
    begin
      cpu_addr = addr;
      #1;
      if (gvram_window || mem_addr !== expected) begin
        $display("FAIL ram %08x -> win=%b mem=%08x, want no plane window and mem=%08x",
                 addr, gvram_window, mem_addr, expected);
        errors = errors + 1;
      end
    end
  endtask

  task automatic check_addr(input [31:0] addr, input [31:0] expected);
    begin
      cpu_addr = addr;
      #1;
      if (mem_addr !== expected) begin
        $display("FAIL addr %08x -> %08x, want %08x", addr, mem_addr, expected);
        errors = errors + 1;
      end
    end
  endtask
  task automatic check_bias(input [31:0] addr, input [7:0] sel);
    reg        moved_ref;
    reg [8:0]  hi_ref;
    reg [31:0] d_ref;
    begin
      win0_sel = sel;
      cpu_addr = addr;
      #1;
      moved_ref = !(|addr[31:20]) && (addr[19:17] == 3'b100) && (sel != 8'h08);
      hi_ref = {1'b0, sel} + {8'd0, addr[16]};
      d_ref = moved_ref ? {7'd0, hi_ref, addr[15:0]} : addr;
      if (win0_moved !== moved_ref || d_addr !== d_ref) begin
        $display("FAIL bias addr=%08x sel=%02x -> moved=%b d=%08x, want moved=%b d=%08x",
                 addr, sel, win0_moved, d_addr, moved_ref, d_ref);
        errors = errors + 1;
      end
    end
  endtask
  // ==== CHECKS ====

  initial begin
    check_addr(32'h0000_0000, 32'h0000_0000);
    check_addr(32'h0001_FC00, 32'h0001_FC00);
    check_addr(32'h0010_0000, 32'h0010_0000);
    check_addr(32'h01FF_FFFF, 32'h01FF_FFFF);

    peg_window = 1'b1;
    peg_base = 32'h0218_0000;
    check_addr(32'h00F0_0000, 32'h0218_0000);
    check_addr(32'h00F7_FFFF, 32'h021F_FFFF);
    peg_window = 1'b0;

    cpu_addr = 32'h0200_0000;
    cpu_valid = 1;
    cpu_write = 0;
    cpu_line_read = 0;
    mem_ready = 0;
    #1;
    if (!cpu_ready || !cpu_resp_valid || cpu_dout !== 32'hFFFF_FFFF ||
        mem_valid) begin
      $display("FAIL 32 MiB open-bus boundary");
      errors = errors + 1;
    end
    cpu_valid = 0;

    // 0x053D bit 4 clear: 0xD8000-0xD9FFF reads FF and keeps no store (docs/probes/LNX-XE10-D8RAM.TXT GATE_OFF and
    // GATE_OFF_STORED: 0xD8000 and 0xD9FF0 read FF before and after a pattern fill).
    begin : d8_gate_off
      reg [31:0] a8 [0:2];
      integer k, w;
      a8[0] = 32'h000D_8000; a8[1] = 32'h000D_9FF0; a8[2] = 32'h000D_9FFF;
      cpu_valid = 1;
      cpu_line_read = 0;
      for (w = 0; w < 2; w = w + 1)
        for (k = 0; k < 3; k = k + 1) begin
          cpu_write = w[0];
          cpu_addr = a8[k];
          #1;
          if (!absent_area || mem_valid) begin
            $display("FAIL gate-off %05x (%s) not absent: absent_area=%b mem_valid=%b", a8[k][19:0],
                     w ? "store" : "read", absent_area, mem_valid);
            errors = errors + 1;
          end
        end
      cpu_write = 0;
      cpu_valid = 0;
    end
    ide_rom_enable = 1;
    check_addr(32'h000D_8000, 32'h0207_0000);
    check_addr(32'h000D_9FFF, 32'h0207_1FFF);
    // docs/probes/SHADOWW.TXT:226-231 (marker FFFF under 0x80, 5AA5 under 0x81); SHADOW.TXT:201-213 `ffblocks=000C` (FF over DA000..DFFFF, gate clear);
    // docs/probes/XE10CFG-XE10-CFGWR.TXT:9-13 `DC000 gate81 FF FF FF FF` (FF x16 under 0x1E8E=0x81); QEMU hw/i386/pc98-mem.c d8000_rom 0xFF fill.
    check_addr(32'h000D_A000, 32'h000D_A000);
    check_addr(32'h000D_BFFF, 32'h000D_BFFF);
    // SHADOW.TXT:201-213: 0xDC000-0xDFFFF stays absent under both gate states.
    cpu_valid = 1;
    cpu_write = 0;
    cpu_line_read = 0;
    ide_ram_gate = 0;
    cpu_addr = 32'h000D_A000;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL gate-off 0xDA000 not decoded absent: absent_area=%b mem_valid=%b",
               absent_area, mem_valid);
      errors = errors + 1;
    end
    cpu_addr = 32'h000D_BFFF;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL gate-off 0xDBFFF (work RAM end) not decoded absent: absent_area=%b mem_valid=%b",
               absent_area, mem_valid);
      errors = errors + 1;
    end
    cpu_addr = 32'h000D_9FFF;
    #1;
    if (absent_area) begin
      $display("FAIL gate-off swallowed 0xD9FFF, the option-ROM window's end");
      errors = errors + 1;
    end
    cpu_addr = 32'h000D_C000;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL gate-off 0xDC000 (the FF-always tail) not decoded absent: absent_area=%b mem_valid=%b",
               absent_area, mem_valid);
      errors = errors + 1;
    end
    cpu_addr = 32'h000D_FFFF;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL gate-off 0xDFFFF (tail end) not decoded absent: absent_area=%b mem_valid=%b",
               absent_area, mem_valid);
      errors = errors + 1;
    end
    ide_ram_gate = 1;
    cpu_addr = 32'h000D_A000;
    #1;
    if (absent_area || !mem_valid || mem_addr !== 32'h000D_A000) begin
      $display("FAIL gate-on 0xDA000 is not the work RAM again: absent_area=%b mem_valid=%b addr=%08x",
               absent_area, mem_valid, mem_addr);
      errors = errors + 1;
    end
    cpu_addr = 32'h000D_C000;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL gate-on 0xDC000 (tail) stopped being absent: absent_area=%b mem_valid=%b",
               absent_area, mem_valid);
      errors = errors + 1;
    end
    cpu_valid = 0;

    top_bank = 4'd8;
    bios_ram_gate = 0;
    cpu_addr = 32'h000F_8000;
    cpu_valid = 1;
    cpu_write = 1;
    #1;
    if (!cpu_ready || mem_valid) begin
      $display("FAIL ROM-window store not blocked with bios_ram_gate=0");
      errors = errors + 1;
    end
    bios_ram_gate = 1;
    #1;
    if (!mem_valid) begin
      $display("FAIL ROM-window store blocked with bios_ram_gate=1");
      errors = errors + 1;
    end
    cpu_valid = 0;
    cpu_write = 0;

    check_addr(32'h001A_8000, 32'h001A_8000);
    check_addr(32'h001E_0000, 32'h001E_0000);
    check_addr(32'h001A_FFFF, 32'h001A_FFFF);

    check_addr(32'h000E_8000, 32'h0201_0000);
    check_addr(32'h000F_7FFF, 32'h0201_FFFF);

    top_bank = 4'd8;
    check_addr(32'h000F_8000, 32'h0200_0000);
    check_addr(32'h000F_FFFF, 32'h0200_7FFF);
    check_addr(32'hFFFF_8000, 32'h0200_0000);
    check_addr(32'hFFFF_FFFF, 32'h0200_7FFF);

    top_bank = 4'd9;
    check_addr(32'h000F_8000, 32'h0202_0000);
    check_addr(32'h000F_FFFF, 32'h0202_7FFF);
    check_addr(32'hFFFF_8000, 32'h0202_0000);
    check_addr(32'hFFFF_FFFF, 32'h0202_7FFF);

    // Port 0x043F banks follow qemu-pc98's enum.
    top_bank = 4'd0;
    check_addr(32'h000F_8000, 32'h0203_1000);
    check_addr(32'h000F_FFFF, 32'h0203_8FFF);
    check_addr(32'hFFFF_8000, 32'h0203_1000);
    top_bank = 4'd3;
    check_addr(32'h000F_8000, 32'h0207_0000);
    check_addr(32'h000F_FFFF, 32'h0207_7FFF);
    top_bank = 4'd7;
    check_addr(32'h000F_8000, 32'h0202_0000);
    check_addr(32'h000F_FFFF, 32'h0202_7FFF);
    top_bank = 4'd5;
    check_addr(32'h000F_8000, 32'h0201_0000);
    top_bank = 4'd6;
    check_addr(32'h000F_8000, 32'h0201_8000);
    top_bank = 4'd4;
    check_addr(32'h000F_8000, 32'h0200_0000);
    check_addr(32'h000F_FFFF, 32'h0200_7FFF);

    top_bank = 4'd8;
    pack_base = 32'h0100_0000;
    guest_ram_bytes = 32'h0100_0000;
    check_addr(32'h0000_FFFF, 32'h0000_FFFF);
    check_addr(32'h000F_8000, 32'h0100_0000);
    check_addr(32'hFFFF_FFFF, 32'h0100_7FFF);
    check_addr(32'h000D_8000, 32'h0107_0000);
    cpu_addr = 32'h0100_0000;
    cpu_valid = 1;
    cpu_write = 0;
    cpu_line_read = 0;
    mem_ready = 0;
    #1;
    if (!cpu_ready || !cpu_resp_valid || cpu_dout !== 32'hFFFF_FFFF ||
        mem_valid) begin
      $display("FAIL 16 MiB open-bus boundary");
      errors = errors + 1;
    end
    cpu_valid = 0;

    pack_base = 32'h0600_0000;
    guest_ram_bytes = 32'h0600_0000;
    check_addr(32'h05FF_FFFF, 32'h05FF_FFFF);
    check_addr(32'h000F_8000, 32'h0600_0000);
    check_addr(32'hFFFF_8000, 32'h0600_0000);
    check_addr(32'h000D_9FFF, 32'h0607_1FFF);
    cpu_addr = 32'h0600_0000;
    cpu_valid = 1;
    #1;
    if (!cpu_ready || !cpu_resp_valid || cpu_dout !== 32'hFFFF_FFFF ||
        mem_valid) begin
      $display("FAIL 96 MiB open-bus boundary");
      errors = errors + 1;
    end
    cpu_valid = 0;
    cpu_addr = 32'h0010_0000;

    cpu_din = 32'h13579BDF;
    cpu_be = 4'b0101;
    cpu_burstcount = 8'd4;
    cpu_line_read = 0;
    cpu_valid = 1;
    cpu_write = 1;
    mem_ready = 1;
    mem_resp_valid = 1;
    #1;
    if (mem_din !== cpu_din || mem_be !== cpu_be ||
        mem_burstcount !== cpu_burstcount ||
        !mem_valid || !mem_write || !cpu_ready ||
        cpu_dout !== mem_dout ||
        !cpu_resp_valid) begin
      $display("FAIL native bus pass-through");
      errors = errors + 1;
    end
    cpu_write = 0;

    // ReC98 page_access (port 0xA6).
    check_gvram(32'h000A_8000, 32'h000A_8000, 2'd0, 15'h0000);
    check_gvram(32'h000A_FFFF, 32'h000A_FFFF, 2'd0, 15'h7FFF);
    check_gvram(32'h000B_0000, 32'h000B_0000, 2'd1, 15'h0000);
    check_gvram(32'h000B_7FFF, 32'h000B_7FFF, 2'd1, 15'h7FFF);
    check_gvram(32'h000B_8000, 32'h000B_8000, 2'd2, 15'h0000);
    // docs/probes/DMAROUTE-XE10.TXT case P4 view V1 `ORIG=FFFFFFFF PRE=FFFFFFFF POST=FFFFFFFF`; docs/probes/VRAM2.TXT `got= FF FF FF FF`; NP2kai i386c/cpumem.c installs memnc.
    check_e_nc(32'h000E_0000, 1'b1);
    check_e_nc(32'h000E_0004, 1'b1);
    check_e_nc(32'h000E_7FFF, 1'b1);
    check_e_nc(32'h000B_8000, 1'b0);
    check_gvram(32'h000B_8000, 32'h000B_8000, 2'd2, 15'h0000);
    check_e_nc(32'h000E_8000, 1'b0);
    mode2_16color = 1'b1;
    check_e_nc(32'h000E_0000, 1'b0);
    check_gvram(32'h000E_0000, 32'h000E_0000, 2'd3, 15'h0000);
    check_gvram(32'h000E_7FFF, 32'h000E_7FFF, 2'd3, 15'h7FFF);

    gvram_access_page = 1;
    check_gvram(32'h000A_8000, 32'h000A_8000, 2'd0, 15'h0000);
    gvram_access_page = 0;

    check_addr(32'h000A_4000, 32'h000A_4000);

    // docs/probes/SHADOW.TXT "REGION C0000..D7FFF"; docs/probes/WIN.TXT `0461=0C rb=0D b=FFFF a=FFFF`.
    cpu_valid = 1;
    cpu_write = 0;
    cpu_addr = 32'h000B_FFFF;
    #1;
    if (absent_area || !mem_valid) begin
      $display("FAIL 0xBFFFF captured or dropped: absent_area=%b mem_valid=%b",
               absent_area, mem_valid);
      errors = errors + 1;
    end
    // SOUND.ROM window 0xCC000-0xCFFFF: SHADOW.TXT:150-199 = bios/xe10/SOUND.ROM.
    for (integer off = 0; off < 48; off = off + 1) begin
      cpu_addr = 32'h000C_0000 + (off * 32'h800);
      #1;
      if (off >= 24 && off < 32) begin
        if (absent_area || !mem_valid ||
            mem_addr !== (pack_base + 32'h000C_6800 + (cpu_addr - 32'h000C_C000))) begin
          $display("FAIL SOUND.ROM window %05x: absent_area=%b mem_valid=%b mem_addr=%08x, want %08x",
                   cpu_addr[19:0], absent_area, mem_valid, mem_addr,
                   pack_base + 32'h000C_6800 + (cpu_addr - 32'h000C_C000));
          errors = errors + 1;
        end
      end else if (!absent_area || mem_valid) begin
        $display("FAIL absent area %05x: absent_area=%b mem_valid=%b mem_addr=%08x",
                 cpu_addr[19:0], absent_area, mem_valid, mem_addr);
        errors = errors + 1;
      end
    end
    cpu_addr = 32'h000D_7FFF;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL absent area end 0xD7FFF: absent_area=%b mem_valid=%b",
               absent_area, mem_valid);
      errors = errors + 1;
    end
    cpu_write = 1;
    cpu_addr = 32'h000C_0000;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL absent-area store reached the backend: mem_valid=%b mem_addr=%08x",
               mem_valid, mem_addr);
      errors = errors + 1;
    end
    cpu_addr = 32'h000C_C000;
    #1;
    if (absent_area || mem_valid) begin
      $display("FAIL SOUND.ROM store reached the backend: absent_area=%b mem_valid=%b mem_addr=%08x",
               absent_area, mem_valid, mem_addr);
      errors = errors + 1;
    end
    cpu_write = 0;
    cpu_addr = 32'h000D_8000;
    #1;
    if (absent_area || !mem_valid || mem_addr !== (pack_base + 32'h0007_0000)) begin
      $display("FAIL 0xD8000 is not the option-ROM window: absent_area=%b mem_valid=%b mem_addr=%08x",
               absent_area, mem_valid, mem_addr);
      errors = errors + 1;
    end
    cpu_addr = 32'h000D_A000;
    #1;
    if (absent_area || !mem_valid) begin
      $display("FAIL 0xDA000 (IDE work RAM) captured by the absent area");
      errors = errors + 1;
    end
    // docs/probes/D8BANK-XE10.TXT: selects 0 and 2 show the IDE option ROM (BANK3.BIN, pack +0x70000); 1 shows BANK0.BIN 0x0000-0x3FFF, 3 shows 0x4000-0x7FFF (pack +0x31000); 0xDC000-0xDFFFF reads 0xFF for every select.
    d8_bank = 2'd1;
    check_addr(32'h000D_8000, pack_base + 32'h0003_1000);
    check_addr(32'h000D_8018, pack_base + 32'h0003_1018);
    check_addr(32'h000D_A000, pack_base + 32'h0003_3000);
    check_addr(32'h000D_BFFF, pack_base + 32'h0003_4FFF);
    d8_bank = 2'd3;
    check_addr(32'h000D_8000, pack_base + 32'h0003_5000);
    check_addr(32'h000D_BFFF, pack_base + 32'h0003_8FFF);
    cpu_addr = 32'h000D_C000;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL 0xDC000 under 0x063C select 3 is not the FF tail");
      errors = errors + 1;
    end
    d8_bank = 2'd2;
    check_addr(32'h000D_8018, pack_base + 32'h0007_0018);
    d8_bank = 2'd0;
    cpu_addr = 32'h000D_FFFF;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL 0xDFFFF (the FF-always tail's end) not captured by the absent area");
      errors = errors + 1;
    end
    cpu_addr = 32'h000E_8000;
    #1;
    if (absent_area || !mem_valid) begin
      $display("FAIL 0xE8000 (lower BIOS) captured by the absent area");
      errors = errors + 1;
    end
    cpu_addr = 32'h000F_8000;
    #1;
    if (absent_area || !mem_valid) begin
      $display("FAIL 0xF8000 (ROM window) captured by the absent area");
      errors = errors + 1;
    end

    // BANK4@0x01D9-0x01FE: with the window at 0x0E the ITF copies DS=0xF800 to ES=0x9800 and DS=0xE800 to ES=0x8800.
    pack_base = 32'h0200_0000;
    guest_ram_bytes = 32'h0200_0000;
    win0_sel = 8'h08;
    check_addr(32'h0008_0000, 32'h0008_0000);
    check_addr(32'h0009_8000, 32'h0009_8000);
    check_addr(32'h0009_FFFF, 32'h0009_FFFF);

    check_bias(32'h0008_0000, 8'h0A);
    check_bias(32'h0009_FFFF, 8'h0E);
    check_bias(32'h0009_0000, 8'h0C);
    check_bias(32'h0008_FFFF, 8'h10);
    check_bias(32'h0009_8000, 8'h7E);
    check_bias(32'h0009_8000, 8'hFE);
    check_bias(32'h0008_0000, 8'h0B);
    check_bias(32'h0008_0000, 8'h08);
    check_bias(32'h0018_8000, 8'h0A);
    check_bias(32'hFFF8_0000, 8'h0A);
    win0_sel = 8'h08;

    win0_sel = 8'h0E;
    check_addr(32'h0009_8000, 32'h0200_0000);
    check_addr(32'h0009_FFFF, 32'h0200_7FFF);
    check_addr(32'h0008_8000, 32'h0201_0000);
    check_addr(32'h0008_FFFF, 32'h0201_7FFF);
    // docs/probes/WIN.TXT `0461=0E rb=0F b=FFFF a=FFFF`: the intensity plane is not served in digital mode.
    check_gvram(32'h0008_0000, 32'h000E_0000, 2'd3, 15'h0000);
    mode2_16color = 1'b0;
    check_e_nc(32'h0008_0000, 1'b1);
    check_e_nc(32'h0008_7FFF, 1'b1);
    check_e_nc(32'h0008_8000, 1'b0);
    mode2_16color = 1'b1;
    check_addr(32'h0018_8000, 32'h0018_8000);
    check_addr(32'h0019_8000, 32'h0019_8000);

    win0_sel = 8'h0C;
    ide_rom_enable = 0;
    check_addr(32'h0009_8000, 32'h000D_8000);
    ide_rom_enable = 1;
    check_addr(32'h0009_8000, 32'h0207_0000);
    check_addr(32'h0009_9FFF, 32'h0207_1FFF);
    cpu_addr = 32'h0008_0000;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL window-0 0x0C alias of 0xC0000: absent_area=%b mem_valid=%b mem_addr=%08x",
               absent_area, mem_valid, mem_addr);
      errors = errors + 1;
    end
    cpu_addr = 32'h0008_FFFF;
    #1;
    if (absent_area || !mem_valid ||
        mem_addr !== (pack_base + 32'h000C_6800 + 32'h0000_3FFF)) begin
      $display("FAIL window-0 0x0C alias of 0xCFFFF: absent_area=%b mem_valid=%b mem_addr=%08x",
               absent_area, mem_valid, mem_addr);
      errors = errors + 1;
    end
    cpu_addr = 32'h0009_0000;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL window-0 0x0C alias of 0xD0000: absent_area=%b mem_valid=%b",
               absent_area, mem_valid);
      errors = errors + 1;
    end
    cpu_addr = 32'h0009_7FFF;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL window-0 0x0C alias of 0xD7FFF: absent_area=%b mem_valid=%b",
               absent_area, mem_valid);
      errors = errors + 1;
    end
    cpu_addr = 32'h0009_FFFF;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL window-0 0x0C alias of 0xDFFFF: absent_area=%b mem_valid=%b",
               absent_area, mem_valid);
      errors = errors + 1;
    end
    cpu_addr = 32'h0009_A000;
    #1;
    if (absent_area || !mem_valid) begin
      $display("FAIL window-0 0x0C alias of 0xDA000 captured by the absent area");
      errors = errors + 1;
    end
    ide_rom_enable = 0;
    check_addr(32'h0009_8000, 32'h000D_8000);

    // docs/probes/WIN.TXT /WIN `0461=0A rb=0B b=0800 a=5AA5 p=FF q=FF`, `0461=10 rb=11 b=1234 a=5AA5`, `0461=41 rb=41` / `=7F rb=7F`: above 1 MiB, writable; QEMU mem_apply_window pc98-mem.c:295 (page is value & 0xFE).
    win0_sel = 8'h0A;
    // docs/probes/DMAROUTE-XE10.TXT cases W1/W2 (V0 -> D, V1 -> P1, V2 -> P2) `V0 ORIG=00200000...`; WIN.TXT `0461=0A ... b=0800`: window 0 = 0x0A is RAM on the machine.
    check_addr(32'h0008_0000, 32'h000A_0000);
    check_ram_page(32'h0008_8100, 32'h000A_8100);
    check_ram_page(32'h0009_0000, 32'h000B_0000);
    check_ram_page(32'h0009_8000, 32'h000B_8000);
    win0_sel = 8'h10;
    check_addr(32'h0008_0000, 32'h0010_0000);
    check_addr(32'h0009_FFFF, 32'h0011_FFFF);
    win0_sel = 8'h7E;
    check_addr(32'h0008_0000, 32'h007E_0000);
    // WIN.TXT `0461=00 rb=01 b=FFFF a=FFFF`; docs/probes/KIT2-XE10-RISKY-461.TXT:5-15.
    cpu_valid = 1;
    win0_sel = 8'h00;
    cpu_addr = 32'h0008_0000;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL window-0 page 00 not a hole: absent_area=%b mem_valid=%b", absent_area, mem_valid);
      errors = errors + 1;
    end
    win0_sel = 8'h06;
    cpu_addr = 32'h0009_FFFC;
    #1;
    if (!absent_area || mem_valid) begin
      $display("FAIL window-0 page 06 not a hole: absent_area=%b mem_valid=%b", absent_area, mem_valid);
      errors = errors + 1;
    end

    // ITF EMS test BANK4@0xF8296-0xF8317; the BIOS mode-set stub writes 0x20 (BANK7@0xD2A), the ITF writes it back (BANK4@0xF834D).
    win0_sel = 8'h08;
    ems_page_base = 32'h0214_8000;
    ems_state = 2'd0;
    check_gvram(32'h000B_0000, 32'h000B_0000, 2'd1, 15'h0000);
    ems_state = 2'd1;
    check_addr(32'h000B_0000, 32'h0214_8000);
    check_addr(32'h000B_FFFC, 32'h0215_7FFC);
    cpu_valid = 1; cpu_write = 0;
    #1;
    if (!mem_valid) begin
      $display("FAIL the 0x22 EMS page was not routed to the backend (mem_valid=0)");
      errors = errors + 1;
    end
    check_addr(32'h002B_0000, 32'h002B_0000);
    ems_state = 2'd2;
    check_addr(32'h002B_0000, 32'h002B_0000);
    cpu_addr = 32'h000B_0000;
    #1;
    if (mem_valid || gvram_window) begin
      $display("FAIL the unmapped EMS state (0x24) reached the backend or the planes");
      errors = errors + 1;
    end
    cpu_valid = 0;
    ems_state = 2'd0;

    // NP2kai cpumem.c:135 memnc_wr8 discards stores on both ROM windows (cpumem.c:225, :269 mmaptbl bwr8); qemu-pc98 0xd8000 ide_rom is a plain ROM alias.
    win0_sel = 8'h0E;
    bios_ram_gate = 0;
    ide_rom_enable = 1;
    cpu_write = 1;
    cpu_addr = 32'h0009_8000;
    cpu_valid = 1;
    #1;
    if (!cpu_ready || mem_valid) begin
      $display("FAIL 0xF8000 store not blocked with bios_ram_gate=0");
      errors = errors + 1;
    end
    bios_ram_gate = 1;
    #1;
    if (!mem_valid) begin
      $display("FAIL 0xF8000 store blocked with bios_ram_gate=1 (the shadow absorbs it)");
      errors = errors + 1;
    end
    // ITF 8 KiB copy targets the window (BANK4@0x0215) while 0x053D reads 0x10.
    win0_sel = 8'h0C;
    bios_ram_gate = 0;
    cpu_addr = 32'h0009_8000;
    #1;
    if (!cpu_ready || mem_valid) begin
      $display("FAIL option-ROM window store not blocked with bios_ram_gate=0");
      errors = errors + 1;
    end
    bios_ram_gate = 1;
    #1;
    if (!cpu_ready || mem_valid) begin
      $display("FAIL option-ROM window store reached the pack with bios_ram_gate=1");
      errors = errors + 1;
    end
    // ITF 64 KiB copy ES=0x8800 <- DS=0xE800 (BANK4@0x01ED); a stored byte prints ROM SUM ERROR on the next reset.
    ide_rom_enable = 0;
    win0_sel = 8'h0E;
    bios_ram_gate = 0;
    cpu_addr = 32'h000E_8000;
    #1;
    if (!cpu_ready || mem_valid) begin
      $display("FAIL lower-BIOS store not blocked with bios_ram_gate=0");
      errors = errors + 1;
    end
    cpu_addr = 32'h0008_8000;
    #1;
    if (!cpu_ready || mem_valid) begin
      $display("FAIL window-0 lower-BIOS store not blocked with bios_ram_gate=0");
      errors = errors + 1;
    end
    bios_ram_gate = 1;
    cpu_addr = 32'h000E_8000;
    #1;
    if (!cpu_ready || mem_valid) begin
      $display("FAIL lower-BIOS store reached the pack with bios_ram_gate=1");
      errors = errors + 1;
    end
    cpu_addr = 32'h0008_8000;
    #1;
    if (!cpu_ready || mem_valid) begin
      $display("FAIL window-0 lower-BIOS store reached the pack with bios_ram_gate=1");
      errors = errors + 1;
    end
    cpu_valid = 0;
    cpu_write = 0;
    ide_rom_enable = 0;
    win0_sel = 8'h08;
    check_addr(32'h0009_8000, 32'h0009_8000);

    // IDE option ROM reads the byte at 0xF8E90 (BANK3@0x078E); the ITF stores it (BANK4@0x19D4) via ES=0x98E8 with window 0 = 0x0E; the ITF sums the window twice per POST, the second pass after 0x043F=0x80 (BANK4@0x1D0, `jmp 0x18E` at 0x262).
    bios_ram_gate = 1;
    win0_sel      = 8'h0E;
    top_bank      = 4'd8;
    cpu_addr      = 32'h0009_8E90;
    cpu_write     = 1;
    cpu_valid     = 1;
    #1;
    if (mem_addr !== (fw_shadow_base + 32'h0000_0E90)) begin
      $display("FAIL drive-byte store -> %08x, want %08x (the top-window shadow)",
               mem_addr, fw_shadow_base + 32'h0000_0E90);
      errors = errors + 1;
    end
    if (!fw_shadow_store) begin
      $display("FAIL a gated top-window store did not report fw_shadow_store");
      errors = errors + 1;
    end
    cpu_write = 0;
    top_shadow_en   = 1;
    fw_shadow_dirty = 0;
    top_bank        = 4'd9;
    cpu_addr        = 32'h000F_8E90;
    #1;
    if (mem_addr !== (pack_base + 32'h0002_0E90)) begin
      $display("FAIL shadow-enabled pre-store read -> %08x, want the pack's %08x",
               mem_addr, pack_base + 32'h0002_0E90);
      errors = errors + 1;
    end
    fw_shadow_dirty = 1;
    #1;
    if (mem_addr !== (fw_shadow_base + 32'h0000_0E90)) begin
      $display("FAIL option-ROM drive-byte read -> %08x, want the shadow %08x",
               mem_addr, fw_shadow_base + 32'h0000_0E90);
      errors = errors + 1;
    end
    top_shadow_en = 0;
    top_bank      = 4'd8;
    #1;
    if (mem_addr !== (pack_base + 32'h0000_0E90)) begin
      $display("FAIL ITF-bank read -> %08x, want the ITF slot %08x",
               mem_addr, pack_base + 32'h0000_0E90);
      errors = errors + 1;
    end
    top_bank = 4'd9;
    #1;
    if (mem_addr !== (pack_base + 32'h0002_0E90)) begin
      $display("FAIL shadow-disabled BIOS-top read -> %08x, want the pack's %08x",
               mem_addr, pack_base + 32'h0002_0E90);
      errors = errors + 1;
    end

    bios_ram_gate = 0;
    cpu_valid     = 1;
    cpu_write     = 1;
    top_shadow_en = 1;
    cpu_addr      = 32'h000F_8E90;
    #1;
    if (!cpu_ready || mem_valid || fw_shadow_store) begin
      $display("FAIL gate-closed shadow store not blocked (valid=%b store=%b)",
               mem_valid, fw_shadow_store);
      errors = errors + 1;
    end
    cpu_valid     = 0;
    cpu_write     = 0;
    top_shadow_en = 0;
    win0_sel      = 8'h08;
    top_bank      = 4'd8;
    bios_ram_gate = 0;
    ems_state     = 2'd0;
    cpu_write     = 1;
    cpu_valid     = 1;
    cpu_addr = 32'h000C_C000;
    #1;
    if (absent_area || !cpu_ready || mem_valid) begin
      $display("FAIL SOUND.ROM store reached the backend with bios_ram_gate=0: absent_area=%b mem_valid=%b mem_addr=%08x",
               absent_area, mem_valid, mem_addr);
      errors = errors + 1;
    end
    cpu_valid     = 0;
    cpu_write     = 0;

  // ==== VERDICT ====

    if (errors == 0) begin
        $display("TB_PC9821_MEMORY_MAP: PASS");
        $finish;
    end
    else $fatal(1, "TB_PC9821_MEMORY_MAP: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_MEMORY_MAP: TIMEOUT");
  end

endmodule
