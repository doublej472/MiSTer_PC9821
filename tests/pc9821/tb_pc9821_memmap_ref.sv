`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// Every window the PC-9821 memory map decodes is driven against the reference decode and the RTL's answer is recorded: the first-megabyte RAM, window 0's 0x0461 alias (the identity, the 0x0C absent area, the 0x0E ROM window, page 0x00 as the hole the machine measures (docs/probes/KIT2-XE10-RISKY-461.TXT) and a 0x10 page past a 1 MiB guest's RAM as open bus), the A0000-BFFFF text/CG/plane windows, the 0xD8000 option-ROM window and its 8 KiB byte routing, the 0xC0000-D7FFF absent area and the 0xCC000-0xCFFFF PC-9801-86 SOUND.ROM window carved out of it, the E8000-F7FFF lower BIOS, the F8000-FFFFF banked ROM window (every bank selection plus the 0xFFFF8000 top-of-4G alias), the 0x043F EMS page window, the 0xF00000 PEGC window, the 0x043B system-space split (PEGC VRAM, the F80000-F9FFFF hole, and the FA0000-FFFFFF mirror onto the low routes), the open-bus responder's phases, and window 0's own 0x0A page (RAM of its own on the machine, docs/probes/DMAROUTE-XE10.TXT W1/W2, not QEMU's VRAM overlay), the E plane at 0xE0000 only in the 16-colour mode (the digital-mode slot is open bus, docs/probes/DMAROUTE-XE10.TXT P4 view V1 and WIN.TXT 0461=0E); the references are qemu-pc98 hw/i386/pc98-mem.c (the memory map) and NP2kai i386c/cpumem.c + mem/memvram.c + mem/memems.c, with the machine's own probes (docs/probes/WIN.TXT, EMS.TXT) where they disagree. Every decode row also asserts gvram_window, set or clear, so a non-plane address that raises it fails; three rows are reported divergences between the references: the one the RTL's route decides (the 0xFFFA0000 top mirror) is pinned at exactly one, the other two (0x0463 and the 0xC0000-0xDFFFF content) are printed notes. The PEGC 256-colour window arms are driven the same way: the packed windows 0xA8000/0xB0000 splice to peg_base + {bank, offset[14:0]} and shadow the EMS overlay entirely, 0xB8000-0xBFFFF is not connected, 0xE0000-0xE7FFF is the register file's byte port under the view, plane mode (0xE0100 bit 0) reads open bus because the engine is ladder rung L3 and is not built, the flat aperture is gated by the register file's [0xE0102] bit 0 (open bus with it clear - the FAIL-FIRST row for that gate), and with the view down the planar arms are unchanged.

// ==== DUT ====

module tb_pc9821_memmap_ref;
  wire hps_apply_reset = 1'b0;
  wire pack_load_hold;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  reg [3:0]  top_bank = 4'd8;
  reg        ide_rom_enable = 0;
  reg        ide_ram_gate = 1;
  reg        bios_ram_gate = 0;
  reg        top_shadow_en = 0;
  reg  soft_reboot = 1'b0;
  reg        fw_shadow_dirty = 0;
  reg [31:0] fw_shadow_base = 32'h0215_8000;
  reg  [1:0] ems_state = 2'd0;
  reg [31:0] ems_page_base = 32'h0214_8000;
  reg [7:0]  win0_sel = 8'h08;
  wire       win0_sel_moved = (win0_sel != 8'h08);
  reg [31:0] pack_base = 32'h0200_0000;
  reg [31:0] guest_ram_bytes = 32'h0200_0000;
  reg        peg_window = 1'b0;
  reg [31:0] peg_base = 32'h0218_0000;

  reg [31:0] cpu_addr = 0;
  reg [31:0] cpu_din = 0;
  reg [3:0]  cpu_be = 4'hF;
  reg [7:0]  cpu_burstcount = 8'd1;
  reg        cpu_line_read = 0, cpu_valid = 0, cpu_write = 0;

  reg        pegc_256 = 1'b0;
  wire pegc_256e = 1'b0;
  wire [2:0] scan_dot = 3'b0;
  wire [7:0] peg_packed_idx;
  wire peg_line_sel, peg_line_ready;
  wire [31:0] pmem_addr, pmem_din;
  wire pmem_valid, pmem_write;
  wire  [3:0] pmem_be;
  wire  [7:0] pmem_burstcount;
  wire pmem_ready = 1'b1;
  wire [31:0] pmem_dout = 32'b0;
  wire pmem_resp_valid = 1'b0;
  reg        pegc_plane = 1'b0;
  reg [3:0]  pegc_bank_a = 4'd0, pegc_bank_b = 4'd0;

  wire        gvram_window;
  wire [1:0]  gvram_win_plane;
  wire [14:0] gvram_win_offset;
  wire        pegc_packed, pegc_reg_win, pegc_nc;
  wire        map_absent_area;
  wire        map_ems_open_bus;
  wire        map_fw_shadow_store;
  wire [31:0] map_cpu_dout, map_mem_addr, map_mem_din;
  wire [3:0]  map_mem_be;
  wire [7:0]  map_mem_burstcount;
  wire        map_mem_line_read, map_mem_valid, map_mem_write;
  wire        map_cpu_ready, map_cpu_resp_valid;

  reg        sys16m_en = 1'b1;
  reg        gvram_access_page = 0;
  reg        grcg_we = 0;
  reg [7:0]  grcg_addr = 0, grcg_din = 0;
  wire       grcg_expand;
  wire       grcg_expand_nx;

  reg        egc_enable = 0;
  reg [15:0] egc_access = 16'hFFF0, egc_fgbg = 16'h00FF, egc_ope = 16'h0000,
             egc_fg = 16'h0000, egc_mask = 16'hFFFF, egc_bg = 16'h0000,
             egc_sft = 16'h0000, egc_leng = 16'h000F;
  reg        egc_shift_we = 0;
  reg        ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire       ioctl_wait, rom_ready, load_error, cpu_run;
  reg        scan_enable = 0, scan_line_tick = 0, scan_page = 0;
  reg        gvram_timing_xe10 = 0, gvram_gfx_scan_on = 0, gvram_crt31k = 0;
  reg        scan_walk_page = 0;
  reg [14:0] scan_line_base = 0;
  reg  [6:0] line_rd_addr = 0;
  reg        line_rd_sel = 0;
  wire [31:0] line_data;
  wire        line_sel, line_ready;
  wire [17:0] font_addr;
  wire [15:0] font_data;
  wire        font_we;
  reg [18:0] font_req_addr = 0;
  reg        font_req = 0;
  wire       font_word_valid;
  wire [31:0] font_word_data;
  wire [31:0] fmem_addr, fmem_din;
  wire        fmem_valid, fmem_write;
  wire  [3:0] fmem_be;
  wire  [7:0] fmem_burstcount;
  reg         fmem_ready = 0, fmem_resp_valid = 0;
  reg  [31:0] fmem_dout = 0;
  wire [31:0] mem_addr, mem_din, mem_din_hi;
  wire [3:0]  mem_be;
  wire [7:0]  mem_burstcount;
  wire        mem_line_read, mem_valid, mem_write;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid;
  wire [31:0] mem_dout;
  wire [127:0] mem_line_dout;
  wire        mem_ready, mem_resp_valid, mem_line_resp_valid;
  wire [13:0] tram_addr;
  wire  [7:0] tram_din;
  wire        tram_we;
  reg   [7:0] tram_dout = 8'h00;
  wire  [5:0] cg_win_byte_sel;
  wire        cg_win_rd;
  wire  [7:0] cg_win_din;
  wire        cg_win_we;
  reg   [7:0] cg_win_dout = 8'h00;
  wire [31:0] mem3_addr, mem3_din;
  wire  [3:0] mem3_be;
  wire  [7:0] mem3_burstcount;
  wire        mem3_valid, mem3_write;
  reg  [31:0] mem3_dout = 32'h0;
  reg         mem3_ready = 1'b1, mem3_resp_valid = 0;

  reg        mode2_16color = 1'b0;
  wire       e_plane_nc;
  pc9821_memory_map map_dut (
      .mode2_16color(mode2_16color),
      .e_plane_nc(e_plane_nc),
      .top_bank(top_bank), .ide_rom_enable(ide_rom_enable), .d8_bank(2'b00),
      .ide_ram_gate(ide_ram_gate),
      .bios_ram_gate(bios_ram_gate), .top_shadow_en(top_shadow_en),
      .fw_shadow_dirty(fw_shadow_dirty), .fw_shadow_base(fw_shadow_base),
      .ems_state(ems_state), .ems_page_base(ems_page_base), .win0_sel(win0_sel), .win0_sel_moved(win0_sel != 8'h08),
      .pack_base(pack_base), .guest_ram_bytes(guest_ram_bytes),
      .peg_window(peg_window), .peg_base(peg_base),
      .pegc_256(pegc_256), .pegc_plane(pegc_plane),
      .pegc_bank_a(pegc_bank_a), .pegc_bank_b(pegc_bank_b),
      .pegc_packed(pegc_packed), .pegc_reg_win(pegc_reg_win),
      .pegc_nc(pegc_nc),
      .gvram_window(gvram_window), .gvram_win_plane(gvram_win_plane),
      .gvram_win_offset(gvram_win_offset),
      .cpu_addr(cpu_addr), .cpu_addr_raw(cpu_addr), .xl_low20(1'b0), .xl_peg(1'b0), .cpu_din(cpu_din), .cpu_dout(map_cpu_dout),
      .cpu_be(cpu_be),
      .cpu_burstcount(cpu_burstcount), .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid), .cpu_write(cpu_write),
      .cpu_ready(map_cpu_ready), .cpu_resp_valid(map_cpu_resp_valid),
      .absent_area(map_absent_area), .ems_open_bus(map_ems_open_bus),
      .fw_shadow_store(map_fw_shadow_store),
      .mem_addr(map_mem_addr), .mem_din(map_mem_din), .mem_dout(mem_dout),
      .mem_be(map_mem_be),
      .mem_burstcount(map_mem_burstcount),
      .mem_valid(map_mem_valid), .mem_write(map_mem_write), .mem_ready(mem_ready),
      .mem_resp_valid(mem_resp_valid)
  );

  wire [127:0] dbg_gfx_stats;
  wire dbg_walk_start, dbg_walk_cycle;
  wire dbg_egc_txn, dbg_egc_unit, dbg_grcg_store;
  wire dbg_gr_owned, dbg_eg_owned;
  wire dbg_access_page, dbg_scan_page_q;
  wire cg_win_byte_hold = 1'b0;
  wire gfx_odd_line = 1'b0;
  wire gfx_line_double = 1'b0;
/* verilator lint_off UNUSEDSIGNAL */
  wire        dma_addr_unused = 1'b0;
  wire [31:0] dma_addr = 32'd0;
  wire [31:0] dma_snoop_addr;
  wire [31:0] dma_addr_nx = 32'd0;
  wire        dma_load    = 1'b0;
  wire        dma_load_write = 1'b0;
  wire [31:0] dma_din  = 32'd0;
  wire [3:0]  dma_be   = 4'd0;
  wire        dma_valid = 1'b0;
  wire        dma_write = 1'b0;
  wire        dma_ready, dma_resp_valid;
  wire [31:0] dma_dout;
/* verilator lint_on UNUSEDSIGNAL */
  wire        gdc_mem_valid = 1'b0;
  wire        gdc_mem_write = 1'b0;
  wire        gdc_mem_route_egc = 1'b0;
  wire        gdc_mem_route_grcg = 1'b0;
  wire        gdc_mem_page = 1'b0;
  wire  [1:0] gdc_mem_plane = 2'd0;
  wire [14:0] gdc_mem_offset = 15'd0;
  wire [31:0] gdc_mem_din = 32'd0;
  wire  [3:0] gdc_mem_be = 4'd0;
  wire        gdc_mem_ready;
  wire        gdc_mem_resp;
  wire [31:0] gdc_mem_rdata;
  wire scan_dot_ce = 1'b0;
  wire scan_dot_act = 1'b1;

  wire        mem_gath;
  wire [440:0] mem_gath_extra;
  wire  [1:0] sdram_size = 2'd2;
  wire dbg_pw_owned;

  reg  [1:0] d8_bank = 2'b00;

  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(100_000_000)) sys_dut (.*);

  wire backend_busy;
  wire [31:0] backend_accepts, backend_beats;
  sdram_backend_model #(
      .ACCEPT_TO_RESP(0), .WRITE_BUSY(0), .LINE_RESP(0), .WORDS_LOG2(24)
  ) backend (
      .clk(clk), .reset(reset),
      .valid(mem_valid), .ready(mem_ready), .write(mem_write), .addr(mem_addr),
      .din(mem_din), .din_hi(mem_din_hi), .be(mem_be), .burstcount(mem_burstcount), .gath(mem_gath), .gath_extra(mem_gath_extra),
      .dout(mem_dout), .resp_valid(mem_resp_valid), .line_dout(mem_line_dout),
      .line_resp_valid(mem_line_resp_valid),
      .busy(backend_busy), .accepts(backend_accepts), .beats(backend_beats));

  // ==== STIMULUS ====
  localparam [2:0] R_BACKEND   = 3'd0,
                   R_TRAM      = 3'd2,
                   R_CG        = 3'd3,
                   R_OPEN      = 3'd4,
                   R_NONE      = 3'd5;

  localparam [31:0] PACK_BYTES = 32'h0010_0000;

  integer cases = 0;
  integer errors = 0;
  integer diverge = 0;
  integer noted = 0;
  reg [2:0]  probe_route;
  reg [31:0] probe_target;

  task automatic send_word(input [26:0] addr, input [15:0] data);
    begin
      while (ioctl_wait) @(negedge clk);
      @(negedge clk);
      ioctl_addr = addr; ioctl_dout = data; ioctl_wr = 1;
      @(negedge clk); ioctl_wr = 0;
    end
  endtask

  task automatic route_probe(input [31:0] a, input wr, output [2:0] route,
                             output [31:0] target);
    integer i;
    reg seen_mem, seen_tram, seen_cg, seen_ready;
    begin
      seen_mem = 0; seen_tram = 0; seen_cg = 0; seen_ready = 0;
      target = 32'hDEAD_BEEF;
      cpu_addr = a; cpu_write = wr; cpu_be = 4'hF; cpu_line_read = 1'b0;
      cpu_valid = 1'b1;
      #1;
      if (mem_valid) begin seen_mem = 1; target = mem_addr; end
      for (i = 0; i < 200; i = i + 1) begin
        @(negedge clk);
        #1;
        if (mem_valid) begin seen_mem = 1; target = mem_addr; end
        if (tram_we) seen_tram = 1;
        if (cg_win_we) seen_cg = 1;
        if (cpu_ready) seen_ready = 1;
      end
      route = seen_tram ? R_TRAM : seen_cg ? R_CG :
              seen_mem ? R_BACKEND : seen_ready ? R_OPEN : R_NONE;
      cpu_valid = 1'b0;
      cpu_write = 1'b0;
      repeat (200) @(negedge clk);
    end
  endtask

  task automatic route_case(input wr, input [31:0] a, input [2:0] want,
                            input [31:0] want_target,
                            input [8*40-1:0] name, input [8*110-1:0] cited);
    reg [2:0] got;
    reg [31:0] tgt;
    begin
      cases = cases + 1;
      route_probe(a, wr, got, tgt);
      if (got != want || (want == R_BACKEND && tgt !== want_target)) begin
        $display("FAIL     %0s: route=%0d target=%08x, want route=%0d target=%08x   [%0s]",
                 name, got, tgt, want, want_target, cited);
        errors = errors + 1;
      end else
        $display("ok       %0s: route=%0d target=%08x   [%0s]", name, got, tgt, cited);
    end
  endtask

  task automatic route_note(input wr, input [31:0] a, input [2:0] want,
                            input [8*40-1:0] name, input [8*110-1:0] cited);
    reg [2:0] got;
    reg [31:0] tgt;
    begin
      cases = cases + 1;
      route_probe(a, wr, got, tgt);
      if (got != want) begin
        $display("DIVERGE  %0s: rtl route=%0d target=%08x, reference route=%0d   [%0s]",
                 name, got, tgt, want, cited);
        diverge = diverge + 1;
      end else
        $display("ok       %0s: route=%0d target=%08x   [%0s]", name, got, tgt, cited);
    end
  endtask

  task automatic map_case(input [31:0] a, input [31:0] want_mem, input want_valid,
                          input want_gv, input [1:0] want_plane, input [14:0] want_off,
                          input want_absent,
                          input [8*40-1:0] name, input [8*110-1:0] cited);
    begin
      cases = cases + 1;
      cpu_addr = a; cpu_write = 1'b0; cpu_line_read = 1'b0; cpu_valid = 1'b1;
      #1;
      if (map_mem_addr !== want_mem || map_mem_valid !== want_valid ||
          map_absent_area !== want_absent || gvram_window !== want_gv ||
          (want_gv && (gvram_win_plane !== want_plane || gvram_win_offset !== want_off))) begin
        $display("FAIL     %0s: mem_addr=%08x valid=%b gvram=%b plane=%0d off=%04x absent=%b, want mem_addr=%08x valid=%b gvram=%b plane=%0d off=%04x absent=%b   [%0s]",
                 name, map_mem_addr, map_mem_valid, gvram_window, gvram_win_plane,
                 gvram_win_offset, map_absent_area, want_mem, want_valid, want_gv,
                 want_plane, want_off, want_absent, cited);
        errors = errors + 1;
      end else
        $display("ok       %0s: mem_addr=%08x   [%0s]", name, map_mem_addr, cited);
      cpu_valid = 1'b0;
    end
  endtask

  task automatic bus_store(input [31:0] a, input [31:0] d, input [3:0] be);
    integer g;
    begin
      @(negedge clk);
      cpu_addr = a; cpu_din = d; cpu_be = be; cpu_write = 1; cpu_line_read = 0;
      cpu_burstcount = 8'd1; cpu_valid = 1;
      g = 0; while (!cpu_ready && g < 200) begin @(negedge clk); g = g + 1; end
      if (!cpu_ready) $fatal(1, "TB_PC9821_MEMMAP_REF: no accept for write %08x", a);
      @(negedge clk); cpu_valid = 0; cpu_write = 0;
      repeat (4) @(negedge clk);
    end
  endtask

  task automatic bus_read(input [31:0] a, output [31:0] d);
    integer g;
    begin
      @(negedge clk);
      cpu_addr = a; cpu_din = 32'd0; cpu_be = 4'hF; cpu_write = 0; cpu_line_read = 0;
      cpu_burstcount = 8'd1; cpu_valid = 1;
      g = 0; while (!cpu_ready && g < 200) begin @(negedge clk); g = g + 1; end
      if (!cpu_ready) $fatal(1, "TB_PC9821_MEMMAP_REF: no accept for read %08x", a);
      g = 0; while (!cpu_resp_valid && g < 200) begin @(negedge clk); g = g + 1; end
      if (!cpu_resp_valid) $fatal(1, "TB_PC9821_MEMMAP_REF: no response for read %08x", a);
      d = cpu_dout;
      @(negedge clk); cpu_valid = 0;
      repeat (4) @(negedge clk);
    end
  endtask

  // ==== CHECKS ====

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    ioctl_download = 1;
    send_word(27'd0, 16'hBEEF);
    send_word(27'h00F_FFFE, 16'hFFFF);
    repeat (2) @(posedge clk);
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (!cpu_run) begin
      $display("FAIL setup: cpu_run never asserted after the pack download");
      errors = errors + 1;
    end

    // QEMU ram_base; NP2 memmain.
    map_case(32'h0000_0000, 32'h0000_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "RAM 0x000000", "QEMU ram_base / NP2 memfn0 memmain");
    map_case(32'h0007_FFFF, 32'h0007_FFFF, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "RAM 0x07FFFF", "QEMU ram_base / NP2 memfn0 memmain");
    map_case(32'h000A_0000, 32'h000A_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "0xA0000 not a plane", "the plane aperture starts at 0xA8000 (NP2 vacctbl index)");
    map_case(32'h000A_4000, 32'h000A_4000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "0xA4000 not a plane", "the plane aperture starts at 0xA8000 (NP2 vacctbl index)");

    win0_sel = 8'h08;
    map_case(32'h0008_0000, 32'h0008_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "win0 0x08 0x80000", "QEMU window-0 ram alias at page 0x08");
    map_case(32'h0009_FFFF, 32'h0009_FFFF, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "win0 0x08 0x9FFFF", "QEMU window-0 ram alias at page 0x08");
    // BANK4@0x01D9-0x01FE copies DS=F800->ES=9800 and DS=E800->ES=8800: window 0 = 0x0E has bias 0x60000.
    win0_sel = 8'h0E;
    map_case(32'h0009_8000, pack_base + 32'h0000_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "win0 0x0E 0x98000 -> F8000", "FW BANK4@0x01D9 (the ROM window)");
    map_case(32'h0008_8000, pack_base + 32'h0001_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "win0 0x0E 0x88000 -> E8000", "FW BANK4@0x01ED (the lower BIOS)");
    win0_sel = 8'h0C;
    map_case(32'h0008_0000, 32'h000C_0000, 1'b0, 0, 2'd0, 15'd0, 1'b1,
             "win0 0x0C 0x80000 -> C0000", "MEAS WIN.TXT 0461=0C b=FFFF (absent area)");
    // docs/probes/WIN.TXT `0461=00 b=FFFF a=FFFF` (same as 0x0C/0x0E/0x0F); pages 00-06 are a hole: docs/probes/KIT2-XE10-RISKY-461.TXT:5-15.
    win0_sel = 8'h00;
    cases = cases + 1;
    cpu_addr = 32'h0008_0000; cpu_write = 1'b0; cpu_valid = 1'b1;
    #1;
    if (!map_absent_area || map_mem_valid || gvram_window) begin
      $display("FAIL     win0 0x00 0x80000: absent=%b valid=%b gvram=%b, want absent=1 valid=0 gvram=0   [MEAS WIN.TXT 0461=00 b=FFFF / KIT2-XE10-RISKY-461]",
               map_absent_area, map_mem_valid, gvram_window);
      errors = errors + 1;
    end else
      $display("ok       win0 0x00 0x80000: absent area   [MEAS WIN.TXT 0461=00 b=FFFF / KIT2-XE10-RISKY-461]");
    cpu_valid = 1'b0;
    win0_sel = 8'h08;

    // NP2 memvram.c; QEMU vram_*.
    win0_sel = 8'h08;
    map_case(32'h000A_8000, 32'h000A_8000, 1'b1, 1, 2'd0, 15'h0000, 1'b0,
             "A8000 plane B start", "NP2 memvram0 / QEMU vram_a8000");
    map_case(32'h000A_FFFF, 32'h000A_FFFF, 1'b1, 1, 2'd0, 15'h7FFF, 1'b0,
             "AFFFF plane B end", "NP2 memvram0 / QEMU vram_a8000");
    map_case(32'h000B_0000, 32'h000B_0000, 1'b1, 1, 2'd1, 15'h0000, 1'b0,
             "B0000 plane R start", "NP2 memvram0 / QEMU vram_b0000");
    map_case(32'h000B_7FFF, 32'h000B_7FFF, 1'b1, 1, 2'd1, 15'h7FFF, 1'b0,
             "B7FFF plane R end", "NP2 memvram0 / QEMU vram_b0000");
    map_case(32'h000B_8000, 32'h000B_8000, 1'b1, 1, 2'd2, 15'h0000, 1'b0,
             "B8000 plane G start", "NP2 memvram0 / QEMU vram_b0000");
    map_case(32'h000B_FFFF, 32'h000B_FFFF, 1'b1, 1, 2'd2, 15'h7FFF, 1'b0,
             "BFFFF plane G end", "NP2 memvram0 / QEMU vram_b0000");
    mode2_16color = 1'b1;
    map_case(32'h000E_0000, 32'h000E_0000, 1'b1, 1, 2'd3, 15'h0000, 1'b0,
             "E0000 plane I start", "NP2 memvram0 plane 3 / QEMU vram_e0000");
    map_case(32'h000E_7FFF, 32'h000E_7FFF, 1'b1, 1, 2'd3, 15'h7FFF, 1'b0,
             "E7FFF plane I end", "NP2 memvram0 plane 3 / QEMU vram_e0000");
    // docs/probes/DMAROUTE-XE10.TXT case P4 view V1 `ORIG=FFFFFFFF PRE=FFFFFFFF POST=FFFFFFFF`; docs/probes/VRAM2.TXT `got= FF FF FF FF`;
    // NP2kai i386c/cpumem.c installs memnc while VOPBIT_ANALOG is clear.
    mode2_16color = 1'b0;
    cpu_addr = 32'h000E_0004; cpu_write = 1'b0; cpu_valid = 1'b1; #1;
    cases = cases + 1;
    if (!(e_plane_nc === 1'b1 && gvram_window === 1'b0)) begin
      $display("FAIL     E0004 digital mode: e_plane_nc=%b gvram=%b, want 1/0   [MEAS DMAROUTE-XE10.TXT P4 V1; NP2 memnc]",
               e_plane_nc, gvram_window);
      errors = errors + 1;
    end else
      $display("ok       E0004 digital mode: the open-bus slot, no plane   [MEAS DMAROUTE-XE10.TXT P4 V1; NP2 memnc]");
    cpu_valid = 1'b0;
    bus_store(32'h000E_0004, 32'h0000_09EB, 4'hF);
    bus_read(32'h000E_0004, probe_target);
    cases = cases + 1;
    if (probe_target !== 32'hFFFF_FFFF) begin
      $display("FAIL     E0004 digital mode: read %08x after a store, want ffffffff   [MEAS DMAROUTE-XE10.TXT P4 V1 POST=FFFFFFFF]",
               probe_target);
      errors = errors + 1;
    end else
      $display("ok       E0004 digital mode: reads ffffffff after a store   [MEAS DMAROUTE-XE10.TXT P4 V1 POST=FFFFFFFF]");
    mode2_16color = 1'b1;

    // QEMU bios/f8000_rom.
    map_case(32'h000E_8000, pack_base + 32'h0001_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "E8000 lower BIOS", "QEMU bios alias rom[OFF_BIOS] = BANK5*0x8000");
    map_case(32'h000F_7FFF, pack_base + 32'h0001_FFFF, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "F7FFF lower BIOS end", "QEMU bios alias 0x18000 at 0xE8000");
    top_bank = 4'd8;
    map_case(32'h000F_8000, pack_base + 32'h0000_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "bank 8 (ITF) start", "QEMU BANK_ITF=4 -> OFF_ITF; reset selection");
    map_case(32'h000F_FFFF, pack_base + 32'h0000_7FFF, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "bank 8 (ITF) end", "QEMU BANK_ITF=4");
    top_bank = 4'd4;
    map_case(32'h000F_8000, pack_base + 32'h0000_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "bank 4 = ITF image", "QEMU BANK_ITF=4");
    top_bank = 4'd9;
    map_case(32'h000F_8000, pack_base + 32'h0002_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "bank 9 = BIOS top", "QEMU BANK_BIOS_TOP=7 (0x043D flips to it)");
    top_bank = 4'd7;
    map_case(32'h000F_8000, pack_base + 32'h0002_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "bank 7 = BIOS top", "QEMU BANK_BIOS_TOP=7 -> OFF_BIOS+0x18000");
    top_bank = 4'd5;
    map_case(32'h000F_8000, pack_base + 32'h0001_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "bank 5 = BIOS first half", "QEMU BANK_BIOS=5");
    top_bank = 4'd6;
    map_case(32'h000F_8000, pack_base + 32'h0001_8000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "bank 6 = BIOS second half", "QEMU bank 6");
    top_bank = 4'd0;
    map_case(32'h000F_8000, pack_base + 32'h0003_1000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "bank 0 = extended ROM 0", "QEMU BANK_PCI=0 -> OFF_PCI; pack 0x31000");
    top_bank = 4'd1;
    map_case(32'h000F_8000, pack_base + 32'h0003_9000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "bank 1 = extended ROM 1", "QEMU BANK_APIC=1; pack 0x39000");
    top_bank = 4'd2;
    map_case(32'h000F_8000, pack_base + 32'h0004_1000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "bank 2 = extended ROM 2", "QEMU BANK_BASIC=2; pack 0x41000");
    top_bank = 4'd3;
    map_case(32'h000F_8000, pack_base + 32'h0007_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "bank 3 = option-ROM slot", "QEMU BANK_IDE=3 -> OFF_IDE=0x18000; pack slot 0x70000");
    // qemu top_mirror covers 0xFFFA0000-0xFFFFFFFF.
    top_bank = 4'd8;
    map_case(32'hFFFF_8000, pack_base + 32'h0000_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "0xFFFF8000 top-of-4G alias", "QEMU top_mirror over lowmem[0xA0000..0x100000]");
    map_case(32'hFFFF_FFFF, pack_base + 32'h0000_7FFF, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "0xFFFFFFFF alias top", "QEMU top_mirror");

    ide_rom_enable = 1;
    map_case(32'h000D_8000, pack_base + 32'h0007_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "D8000 IDE ROM start", "QEMU ide_rom alias OFF_IDE, 0x2000");
    map_case(32'h000D_9FFF, pack_base + 32'h0007_1FFF, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "D9FFF IDE ROM end (8 KiB)", "QEMU ide_rom 0x2000, not 0x8000");
    ide_rom_enable = 0;
    // docs/probes/SHADOW.TXT:201-213 `ffblocks=000C`: FF over DA000..DFFFF with the gate clear; NP2 cbus/ideio.c:1485-1490 ignores the 0x80 write; QEMU models the rest as rom_empty.
    map_case(32'h000D_A000, 32'h000D_A000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "DA000 IDE work RAM", "NP2 memfn0 memmain / QEMU Xa7 cbus-ram");
    map_case(32'h000D_FFFF, 32'h000D_FFFF, 1'b0, 0, 2'd0, 15'd0, 1'b1,
             "DFFFF work area tail", "MEAS SHADOW.TXT REGION DA000..DFFFF ffblocks=000C / QEMU rom_empty");

    map_case(32'h000C_0000, 32'h000C_0000, 1'b0, 0, 2'd0, 15'd0, 1'b1,
             "C0000 absent area", "MEAS KIT13-XE10-SHADOW.TXT REGION C0000..D7FFF reads 0xFF");
    map_case(32'h000C_BFFF, 32'h000C_BFFF, 1'b0, 0, 2'd0, 15'd0, 1'b1,
             "CBFFF absent before SOUND.ROM", "MEAS KIT13-XE10-SHADOW.TXT ffblocks=0028 of blocks=0030");
    // docs/probes/KIT13-XE10-SHADOW.TXT:176-183 CC000..CF800 rows match bios/xe10/SOUND.ROM; :184-200 D0000..D7800 read FF, `ffblocks=0028`.
    map_case(32'h000C_C000, pack_base + 32'h000C_6800, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "CC000 SOUND.ROM window start", "MEAS KIT13-XE10-SHADOW.TXT:176 CC000 / SOUND.ROM");
    map_case(32'h000C_FFFF, pack_base + 32'h000C_A7FF, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "CFFFF SOUND.ROM window end (16 KiB)", "SOUND.ROM[0x3FFF]; the 16 KiB window");
    map_case(32'h000D_0000, 32'h000D_0000, 1'b0, 0, 2'd0, 15'd0, 1'b1,
             "D0000 absent after SOUND.ROM", "MEAS KIT13-XE10-SHADOW.TXT D0000..D7800 FF, ffblocks=0028 of blocks=0030");
    map_case(32'h000D_7FFF, 32'h000D_7FFF, 1'b0, 0, 2'd0, 15'd0, 1'b1,
             "D7FFF absent area end", "MEAS KIT13-XE10-SHADOW.TXT REGION C0000..D7FFF");
    map_case(32'h000D_8000, 32'h000D_8000, 1'b0, 0, 2'd0, 15'd0, 1'b1,
             "D8000 absent with 0x053D bit 4 clear", "MEAS LNX-XE10-D8RAM.TXT GATE_OFF: FF, no store");

    // docs/probes/EMS.TXT; BANK4@0xF82C7.
    ems_state = 2'd1;
    map_case(32'h000B_0000, ems_page_base + 32'h0000_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "EMS 0x22 page start", "MEAS EMS.TXT 0x22 = 64 KiB of RAM at 0xB0000");
    map_case(32'h000B_FFFF, ems_page_base + 32'h0000_FFFF, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "EMS 0x22 page end (64 KiB)", "MEAS EMS.TXT 0x22; FW BANK4@0xF8317");
    map_case(32'h001B_0000, 32'h001B_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "EMS is a first-MiB aperture", "the window is 0xB0000, not every 1 MiB alias");
    ems_state = 2'd2;
    map_case(32'h000B_0000, 32'h000B_0000, 1'b0, 0, 2'd0, 15'd0, 1'b0,
             "EMS 0x24 unmapped", "MEAS EMS.TXT 0x24 reads 0xFFFF, stores discarded");
    ems_state = 2'd0;

    // QEMU pegc_post; NP2 memvgaf.
    peg_window = 1'b1;
    map_case(32'h00F0_0000, peg_base + 32'h0000_0000, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "PEGC window base", "QEMU PEGC_POST_SIZE 0x80000 decoded at 0xF00000");
    map_case(32'h00F7_FFFF, peg_base + 32'h0007_FFFF, 1'b1, 0, 2'd0, 15'd0, 1'b0,
             "PEGC window top", "QEMU pegc_post / NP2 memvgaf over vramex[0x80000]");
    peg_window = 1'b0;

    win0_sel = 8'h08;
    route_case(1'b1, 32'h000A_0000, R_TRAM, 32'h0, "0xA0000 direct",
               "NP2 memtram / QEMU tvram overlay");
    route_case(1'b1, 32'h000A_4000, R_CG, 32'h0, "0xA4000 direct",
               "MEAS PORTS.TXT VRAM / QEMU cgwindow at 0xA4000");
    // docs/probes/DMAROUTE-XE10.TXT cases W1/W2 (V0 -> D, V1 -> P1) and docs/probes/WIN.TXT `0461=0A ... b=0800`: window 0 = 0x0A is RAM on the machine, outranking QEMU's vram overlays.
    win0_sel = 8'h0A;
    route_case(1'b1, 32'h0008_0000, R_BACKEND, 32'h000A_0000, "win0 0x0A 0x80000 = RAM 0xA0000",
               "MEAS DMAROUTE-XE10.TXT W2 (text RAM untouched) outranks QEMU's val-0x0a vram overlays");
    route_case(1'b1, 32'h0008_4000, R_BACKEND, 32'h000A_4000, "win0 0x0A 0x84000 = RAM 0xA4000",
               "MEAS DMAROUTE-XE10.TXT W1/W2: the window page is RAM of its own, no CG window");
    win0_sel = 8'h08;
    win0_sel = 8'h0E;
    mode2_16color = 1'b0;
    cpu_addr = 32'h0008_0000; cpu_write = 1'b0; cpu_valid = 1'b1; #1;
    cases = cases + 1;
    if (!(e_plane_nc === 1'b1 && gvram_window === 1'b0)) begin
      $display("FAIL     win0 0x0E 0x80000 digital mode: e_plane_nc=%b gvram=%b, want 1/0   [MEAS WIN.TXT 0461=0E b=FFFF a=FFFF]",
               e_plane_nc, gvram_window);
      errors = errors + 1;
    end else
      $display("ok       win0 0x0E 0x80000 digital mode: the open-bus slot   [MEAS WIN.TXT 0461=0E b=FFFF a=FFFF]");
    cpu_valid = 1'b0;
    mode2_16color = 1'b1;
    map_case(32'h0008_0000, 32'h000E_0000, 1'b1, 1, 2'd3, 15'h0000, 1'b0,
             "win0 0x0E 0x80000 16-colour = plane I", "NP2 memvram0 plane 3 through the window");
    win0_sel = 8'h08;
    // docs/probes/VRAM.TXT:141-142 `A600wrote= 00 FF 55 AA` / `got= FF FF FF FF`, VRAM2.TXT:153-154: reads 0xFF, stores discarded; QEMU's window-1 tvram overlay disagrees.
    route_case(1'b1, 32'h000A_5000, R_OPEN, 32'h0, "0xA5000 (text VRAM tail)",
               "MEAS VRAM.TXT:141-142 nothing decodes there (outranks QEMU window-1 tvram 0x8000)");
    // 0x0463: QEMU maps it; NP2kai has no such register; docs/probes/WIN.TXT `0463=.. b=0020` throughout: no effect.
    $display("NOTE     0x0463 window 1 is latched with no mapping effect   [QEMU mem_apply_window(1) vs MEAS WIN.TXT (no change) vs NP2 (no port)]");
    noted = noted + 1;

    // NP2kai memvgaf; MAME pegc_vram_view gate the aperture on [0xE0102] bit 0.
    pegc_256 = 1'b1;
    bus_store(32'h000E_0100, 32'h0001_0000, 4'hF);
    bus_store(32'h000E_0004, 32'h0003_0005, 4'hF);
    pegc_256 = 1'b0;
    sys16m_en = 1'b1;
    route_case(1'b1, 32'h00F0_0000, R_BACKEND, peg_base + 32'h0000_0000,
               "0xF00000 PEGC window", "QEMU pegc_post at 0xf00000 / NP2 memvgaf");
    route_case(1'b1, 32'h00FA_0000, R_TRAM, 32'h0, "0xFA0000 mirror = 0xA0000",
               "QEMU sys16m_mirror / NP2 memsys -> memfn0 memtram");
    route_case(1'b1, 32'h00FA_4000, R_CG, 32'h0, "0xFA4000 mirror = 0xA4000",
               "QEMU sys16m_mirror / NP2 memsys -> the CG window");
    route_case(1'b0, 32'h00FF_8000, R_BACKEND, pack_base + 32'h0000_0000,
               "0xFF8000 mirror = 0xF8000", "QEMU sys16m_mirror -> the banked ROM window");
    route_case(1'b0, 32'h00F8_0000, R_OPEN, 32'h0, "0xF80000 hole",
               "QEMU has no owner at 0xF80000-0xF9FFFF / NP2 memnc");
    // QEMU pegc_high and pc98_mem_init ("decodes the same 512 KiB linear PEGC VRAM at both 0x00f00000 and 0xfff00000"); NP2kai memp_read8 (address >= 0xfff00000 && < 0xfff80000 -> memvgaf).
    route_case(1'b0, 32'hFFF0_0000, R_BACKEND, peg_base + 32'h0000_0000,
               "0xFFF00000 PEGC high alias",
               "QEMU pegc_high at 0xfff00000 / NP2 memp_read8 memvgaf branch");
    route_case(1'b0, 32'hFFF7_FFFF, R_BACKEND, peg_base + 32'h0007_FFFF,
               "0xFFF7FFFF PEGC high alias top",
               "QEMU pegc_high 0x80000 / NP2 memvgaf");
    route_note(1'b0, 32'hFFFA_0000, R_TRAM, "0xFFFA0000 top mirror",
               "QEMU top_mirror at 0xFFFA0000 / NP2 has no such decode (returns 0xFF)");
    route_case(1'b0, 32'h00FC_0000, R_OPEN, 32'h0, "0xFC0000 mirror = 0xC0000 (absent area)",
               "NP2 memsys / QEMU sys16m_mirror -> 0xC0000; MEAS KIT13-XE10-SHADOW.TXT REGION C0000..D7FFF reads 0xFF");
    sys16m_en = 1'b0;
    route_case(1'b1, 32'h00F0_0000, R_BACKEND, 32'h00F0_0000, "0xF00000 with 0x043B off",
               "QEMU ram_f00000 is enabled when sys16m is clear");
    sys16m_en = 1'b1;

    guest_ram_bytes = 32'h0100_0000;
    begin
      reg seen_ready, seen_resp;
      integer i;
      seen_ready = 0; seen_resp = 0;
      cases = cases + 1;
      cpu_addr = 32'h0100_0000; cpu_write = 1'b0; cpu_line_read = 1'b0; cpu_be = 4'hF;
      cpu_valid = 1'b1;
      #1;
      if (mem_valid) begin
        $display("FAIL     0x1000000 above guest RAM reached the backend: mem_valid=1");
        errors = errors + 1;
      end
      for (i = 0; i < 8; i = i + 1) begin
        @(negedge clk);
        if (cpu_ready && cpu_resp_valid) begin
          $display("FAIL     open bus accepted and answered in one cycle (z486 hazard)");
          errors = errors + 1;
        end
        if (cpu_ready) seen_ready = 1;
        if (cpu_resp_valid) begin
          seen_resp = 1;
          if (cpu_dout !== 32'hFFFF_FFFF) begin
            $display("FAIL     open-bus data %08x, want FFFFFFFF", cpu_dout);
            errors = errors + 1;
          end
        end
        if (i == 0) cpu_valid = 1'b0;
      end
      if (!seen_ready || !seen_resp) begin
        $display("FAIL     open bus delivered accept=%b response=%b", seen_ready, seen_resp);
        errors = errors + 1;
      end else
        $display("ok       open bus 0x1000000 (16 MiB guest): accept and all-ones response in separate cycles   [QEMU unassigned reads 0xFF]");
    end
    guest_ram_bytes = 32'h0200_0000;

    // docs/probes/KIT2-XE10-RISKY-43B.TXT:3 `ASFOUND 043B=FB` (at the DOS prompt); SHADOWW.TXT:226-231, SHADOW.TXT:201-213.
    // QEMU rom_empty carries a 0xCB RETF at each 2 KiB boundary and reads the gate back as 0x80/0x81, reset ON; the machine reads FE/FF.
    $display("NOTE     0xC0000-0xDFFFF content: RTL all-ones absent area + the 0x1E8E-gated 8 KiB at 0xDA000 + FF-always tail at 0xDC000; QEMU non-PCI = rom_empty (0xFF/0xCB RETF fill) with the same gate but read-back 0x80/0x81 and reset ON   [QEMU non-PCI vs RTL]");
    noted = noted + 1;
    begin
      guest_ram_bytes = 32'h0010_0000;
      win0_sel = 8'h10;
      cases = cases + 1;
      route_probe(32'h0008_0000, 1'b1, probe_route, probe_target);
      if (probe_route != R_OPEN) begin
        $display("FAIL     win0 0x10 0x80000 with a 1 MiB guest: route=%0d target=%08x, want open bus (above guest RAM)",
                 probe_route, probe_target);
        errors = errors + 1;
      end else
        $display("ok       win0 0x10 0x80000 above guest RAM: open bus");
      guest_ram_bytes = 32'h0200_0000;
      win0_sel = 8'h08;
    end

    // NP2kai mem/memvga.c memvgaf_rd8 answers 0xFF and memvgaf_wr8 drops the store; MAME disables pegc_vram_view the same way.
    pegc_256 = 1'b1;
    bus_store(32'h000E_0100, 32'h0000_0000, 4'hF);
    peg_window = 1'b1;
    route_case(1'b1, 32'h00F0_0000, R_OPEN, 32'h0,
               "0xF00000 with [0xE0102] clear",
               "NP2 memvgaf gated on mio2[2] bit 0 / MAME pegc_vram_view");
    route_case(1'b0, 32'hFFF0_0000, R_OPEN, 32'h0,
               "0xFFF00000 with [0xE0102] clear",
               "NP2 memp_read8 -> memvgaf, same gate");
    peg_window = 1'b0;

    pegc_256 = 1'b1;
    bus_store(32'h000E_0100, 32'h0001_0000, 4'hF);
    bus_store(32'h000E_0004, 32'h0003_0005, 4'hF);
    // NP2kai memvgaio_rd8 default 0x00; mio1 round-trips; MAME masks the write.
    bus_read(32'h000E_0000, probe_target);
    cases = cases + 1;
    if (probe_target !== 32'h0000_0000) begin
      $display("FAIL     0xE0000 register route: read %08x, want 00000000 (NP2 memvgaio_rd8)",
               probe_target);
      errors = errors + 1;
    end else
      $display("ok       0xE0000 register route answers 0x00   [NP2 memvgaio_rd8 default]");
    bus_read(32'h000E_0004, probe_target);
    cases = cases + 1;
    if (probe_target !== 32'h0003_0005) begin
      $display("FAIL     0xE0004 banks round-trip: read %08x, want 00030005   [NP2 mio1]",
               probe_target);
      errors = errors + 1;
    end else
      $display("ok       0xE0004 banks round-trip 00030005   [NP2 mio1; MEAS PEGC.TXT PPM rows]");

    // NP2kai memvga.c VGARD8 `(mio1[p*2] & 15) << 15`; qemu pc98-vga.c `(bank & 0x0f) * 0x8000`.
    route_case(1'b1, 32'h000A_9234, R_BACKEND, peg_base + 32'h0002_9234,
               "0xA9234 packed window A (bank 5)",
               "NP2 memvga.c VGAWR8 (mio1[0]&15)<<15 / QEMU (bank&0xf)*0x8000");
    route_case(1'b1, 32'h000B_0040, R_BACKEND, peg_base + 32'h0001_8040,
               "0xB0040 packed window B (bank 3)",
               "NP2 memvga.c VGAWR8 (mio1[2]&15)<<15 / MAME bank*0x4000 words");
    // NP2kai memvga handlers shadow the plane windows.
    pegc_bank_a = 4'd5; pegc_bank_b = 4'd3;
    cpu_addr = 32'h000A_9234; cpu_write = 1'b0; cpu_valid = 1'b1; #1;
    cases = cases + 1;
    if (!(pegc_packed === 1'b1 && gvram_window === 1'b0 && pegc_reg_win === 1'b0 &&
          pegc_nc === 1'b0 && map_mem_addr === peg_base + 32'h0002_9234)) begin
      $display("FAIL     map decode 0xA9234 in view: packed=%b gv=%b reg=%b nc=%b addr=%08x",
               pegc_packed, gvram_window, pegc_reg_win, pegc_nc, map_mem_addr);
      errors = errors + 1;
    end else
      $display("ok       map decode 0xA9234 in view: packed arm claims, plane arm silent");
    cpu_valid = 1'b0;
    // NP2kai cpumem.c memnc_* on the 0xB8000 slot.
    ems_state = 2'd1;
    route_case(1'b1, 32'h000B_8000, R_OPEN, 32'h0,
               "0xB8000 not connected in the view (EMS 0x22 up)",
               "NP2 cpumem.c memnc on 0xB8000 under VOPBIT_VGA");
    route_case(1'b1, 32'h000B_0040, R_BACKEND, peg_base + 32'h0001_8040,
               "0xB0040 packed shadows the EMS 0x22 page",
               "NP2 cpumem.c installs memvga1 over the EMS slot when VOPBIT_VGA");
    ems_state = 2'd2;
    route_case(1'b1, 32'h000B_0040, R_BACKEND, peg_base + 32'h0001_8040,
               "0xB0040 packed shadows the EMS unmapped state",
               "NP2 cpumem.c: the VGA handlers take the slot in this mode");
    ems_state = 2'd0;

    bus_store(32'h000E_0100, 32'h0000_0001, 4'hF);
    route_case(1'b1, 32'h000A_9234, R_OPEN, 32'h0,
               "0xA9234 in plane mode (engine not built)",
               "NP2 pegc_memvgaplane_* is L3; recorded gap, open bus here");
    bus_store(32'h000E_0100, 32'h0000_0000, 4'hF);

    // NP2kai VOPBIT_VGA install/uninstall.
    pegc_256 = 1'b0;
    cpu_addr = 32'h000A_9234; cpu_write = 1'b0; cpu_valid = 1'b1; #1;
    cases = cases + 1;
    if (!(pegc_packed === 1'b0 && gvram_window === 1'b1)) begin
      $display("FAIL     control: 0xA9234 with the view down must be the planar window (packed=%b gv=%b)",
               pegc_packed, gvram_window);
      errors = errors + 1;
    end else
      $display("ok       control: with the view down 0xA9234 is the planar window again");
    cpu_valid = 1'b0;
    cpu_addr = 32'h000E_0000; cpu_write = 1'b0; cpu_valid = 1'b1; #1;
    cases = cases + 1;
    if (!(pegc_reg_win === 1'b0 && gvram_window === 1'b1)) begin
      $display("FAIL     control: 0xE0000 with the view down must be plane 3 (reg=%b gv=%b)",
               pegc_reg_win, gvram_window);
      errors = errors + 1;
    end else
      $display("ok       control: with the view down 0xE0000 is the intensity plane again");
    cpu_valid = 1'b0;

  // ==== VERDICT ====
    $display("TB_PC9821_MEMMAP_REF: %0d reference cases, %0d mismatches, %0d measured divergences, %0d noted",
             cases, errors, diverge, noted);
    if (diverge != 1) begin
      $display("FAIL     the measured divergences changed: %0d, the adjudicated set is 1 (0xFFFA0000)", diverge);
      errors = errors + 1;
    end
    if (errors == 0) begin
      $display("TB_PC9821_MEMMAP_REF: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_MEMMAP_REF: FAIL (%0d reference mismatches)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_MEMMAP_REF: TIMEOUT");
  end

endmodule
