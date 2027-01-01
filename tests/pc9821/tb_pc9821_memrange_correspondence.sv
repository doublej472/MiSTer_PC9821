`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MEMRANGE_CORRESPONDENCE:
// THE SAFETY INVARIANT OF THE WHOLE ADDRESS MAP: any address the CPU's cache classifier calls CACHEABLE is an address the memory map serves as PLAIN GUEST RAM - the identity route, below the guest RAM top, with no device, alias, ROM window or side-effectful storage behind it - swept over every 4 KiB block of the first MiB, every 64 KiB block of the first 16 MiB, every MiB of the rest of the module, and the boundary byte of each of the platform's windows, in the identity route state (window 0 at 0x08, EMS, PEGC and IDE gates at their reset values); the map instance has no 15-16 MiB system-space input, so that window's ON state is applied only to the bench's own device-space expectation, at its four boundary bytes; and, in the other direction, the addresses that are plain RAM yet classified UNCACHED (a deliberately conservative loss, never a correctness one) are PINNED (the count of swept addresses, 38, and the first and last: 0x00F00000 .. 0x00FFFFFF), so widening or narrowing that loss is a visible change and not a silent one.

`default_nettype none

`include "z486_pc98_preset.svh"

module tb_pc9821_memrange_correspondence;
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg reset = 1'b0;

  localparam [31:0] GUEST_RAM = 32'h0600_0000;
  localparam [31:0] PACK_BASE = 32'h0600_0000;

  integer errors = 0;
  integer checks = 0;
  reg sys16m_en = 1'b0;

  // ==== DUT ====
  reg  [31:0] addr = 32'h0;
  reg         dreq_valid = 1'b0;
  wire        vga = (addr[31:17] == 15'h5);
  wire        dreq_accepted, dreq_read_complete;
  wire [31:2] m_addr;
  wire  [3:0] m_be;
  wire  [7:0] m_burst;
  wire [31:0] m_din, m_dout;
  wire [127:0] m_line_din;
  wire        m_valid, m_write, m_io, m_inta, m_ready, m_resp_valid, m_line_read, m_line_resp_valid;

  memory #(
      .PROTECT_UMA_ROM(0),
      .DCACHE_SET_BITS(6),
      .ICACHE_SET_BITS(6),
      .ENABLE_X87(1'b0),
      .ENABLE_DEVICE_MMIO(1'b0), .DEVICE_MMIO_MASK(32'hFE00_0000),
      `Z486_PC98_MAP_PARAMS,
      .RAM_BOUND_ENABLE(1'b1)
  ) dut_mem (
      .clk(clk), .reset_n(~reset), .a20_enable(1'b1),
      .cache_enable(1'b1), .x87_off(1'b0),
      .device_mmio_enable(1'b0), .device_mmio_base(32'h0),
      .ram_cache_top(GUEST_RAM), .win0_unmapped(1'b0),
      .dcache_req_valid(dreq_valid), .dcache_req_phys_addr_raw(addr),
      .dcache_req_preread_offset(addr[11:0]),
      .dcache_req_preread_priority(dreq_valid),
      .dcache_req_write(1'b0), .dcache_req_be(4'hF), .dcache_req_wdata(32'h0),
      .dcache_direct_wdata(32'h0),
      .dcache_req_is_io(1'b0), .dcache_req_is_inta(1'b0), .dcache_req_is_x87(1'b0),
      .dcache_req_is_vga_mem(vga),
      .dcache_req_accepted(dreq_accepted), .dcache_req_complete(), .dcache_read_complete(dreq_read_complete),
      .dcache_rdata(),
      .fast_store_valid(1'b0), .fast_store_phys_addr_raw(32'h0),
      .fast_store_be(4'h0), .fast_store_wdata(32'h0), .fast_store_accepted(),
      .dcache_vipt_probe_valid(1'b0), .dcache_vipt_probe_offset(12'h0),
      .dcache_vipt_probe_ready(), .dcache_vipt_probe_accepted(),
      .dcache_vipt_probe_direct_accepted(),
      .dcache_vipt_resolve_valid(1'b0), .dcache_vipt_resolve_phys_addr_raw(32'h0),
      .dcache_vipt_resolve_hit(), .dcache_vipt_resolve_data(),
      .x87_req_selected(), .x87_req_accepted(1'b0), .x87_req_complete(1'b0),
      .x87_read_complete(1'b0), .x87_rdata(32'h0),
      .icache_req_valid(1'b0), .icache_req_phys_addr_raw(32'h0),
      .icache_req_accepted(), .icache_req_complete(), .icache_rdata(),
      .snoop_addr(32'd0), .snoop_valid(1'b0),
      .cache_flush(1'b0), .cache_flush_busy(), .cache_flush_done(),
      .addr(m_addr), .be(m_be), .burstcount(m_burst), .line_read(m_line_read),
      .din(m_din), .line_din(m_line_din), .dout(m_dout),
      .valid(m_valid), .ready(m_ready), .write(m_write), .io(m_io),
      .resp_valid(m_resp_valid), .line_resp_valid(m_line_resp_valid), .inta(m_inta)
  );

  // Zero-wait responder on dut_mem's public memory port: an uncached read issues a 1-dword bypass
  // (m_burst == 1), whereas a cacheable read either hits in L1 (no bus op) or issues a 4-dword fill.
  assign m_ready           = 1'b1;
  assign m_line_resp_valid = 1'b0;
  assign m_din             = 32'h0;
  assign m_line_din        = 128'h0;
  reg [3:0] resp_rem = 4'd0;
  always @(posedge clk) begin
    if (reset) resp_rem <= 4'd0;
    else if (m_valid && m_ready && !m_write) resp_rem <= (m_burst == 8'd0) ? 4'd1 : m_burst[3:0];
    else if (resp_rem != 4'd0) resp_rem <= resp_rem - 4'd1;
  end
  assign m_resp_valid = (resp_rem != 4'd0);

  reg  [3:0]  top_bank = 4'd8;
  reg         ide_rom_enable = 1'b0;
  reg         ide_ram_gate = 1'b0;
  reg         bios_ram_gate = 1'b0;
  reg         top_shadow_en = 1'b0;
  reg  soft_reboot = 1'b0;
  reg         fw_shadow_dirty = 1'b0;
  reg  [31:0] fw_shadow_base = 32'h0;
  reg  [1:0]  ems_state = 2'd0;
  reg  [31:0] ems_page_base = 32'h0;
  reg  [7:0]  win0_sel = 8'h08;
  wire       win0_sel_moved = (win0_sel != 8'h08);
  reg  [31:0] guest_ram_bytes = GUEST_RAM;
  reg         peg_window = 1'b0;
  reg  [31:0] peg_base = 32'h0;
  reg         pegc_256 = 1'b0;
  reg         pegc_plane = 1'b0;
  reg  [3:0]  pegc_bank_a = 4'd0, pegc_bank_b = 4'd0;
  reg  [31:0] cpu_addr = 32'h0;
  reg  [31:0] cpu_din = 32'h0;
  reg   [3:0] cpu_be = 4'h0;
  reg   [7:0] cpu_burstcount = 8'd0;
  reg         cpu_line_read = 1'b0, cpu_valid = 1'b1, cpu_write = 1'b0;
  wire [31:0] cpu_dout, mem_addr, mem_din;
  wire [31:0] cpu_line_word;
  wire  [3:0] mem_be;
  wire  [7:0] mem_burstcount;
  wire        mem_line_read, mem_valid, mem_write;
  reg  [31:0] mem_dout = 32'h0;
  reg [127:0] mem_line_dout = 128'h0;
  reg         mem_ready = 1'b0, mem_resp_valid = 1'b0, mem_line_resp_valid = 1'b0;
  wire        cpu_ready, cpu_resp_valid, cpu_line_word_valid;
  wire        gvram_window;
  wire  [1:0] gvram_win_plane;
  wire [14:0] gvram_win_offset;
  wire [31:0] d_addr;
  wire        win0_moved;
  wire        absent_area, ems_open_bus, fw_shadow_store;
  wire        pegc_packed, pegc_reg_win, pegc_nc;
  wire [31:0] pack_base = PACK_BASE;

  reg  [1:0] d8_bank = 2'b00;

  wire addr_ge_ram;
  wire [31:0] cpu_addr_raw = cpu_addr;
  wire        xl_low20 = 1'b0;
  wire        xl_peg = 1'b0;
  reg        mode2_16color = 1'b0;
  wire       e_plane_nc;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_memory_map dut_map (.*);

  // ==== CHECKS ====
  // ==== THE EXPECTATION IS INDEPENDENT OF THE RTL UNDER TEST ====
  function automatic logic in_device_space(input logic [31:0] a);
    in_device_space =
        ((a >= 32'h000A_0000) && (a <= 32'h000F_FFFF))
     || (sys16m_en && (a >= 32'h00F0_0000) && (a <= 32'h00FF_FFFF))
     || (sys16m_en && (a >= 32'hFFF0_0000) && (a <= 32'hFFF7_FFFF))
     || (a >= 32'hFFFF_8000);
  endfunction

  function automatic logic plain_ram(input logic [31:0] a);
    logic identity;
    identity = mem_valid && (mem_addr == a);
    plain_ram = identity && (a < guest_ram_bytes) && !in_device_space(a);
  endfunction

  integer perf_n = 0;
  reg [31:0] perf_first = 32'h0, perf_last = 32'h0;

  task automatic check(input [31:0] a, input [8*120-1:0] tag);
    logic unc;
    integer g;
    begin
      @(negedge clk);
      addr = a; cpu_addr = a; dreq_valid = 1'b1;
      unc = 1'b0;
      g = 0;
      while (!dreq_accepted && g < 200) begin
        @(posedge clk);
        if (m_valid && m_ready && (m_burst == 8'd1)) unc = 1'b1;
        g = g + 1;
      end
      if (!dreq_accepted) $fatal(1, "TB_PC9821_MEMRANGE_CORRESPONDENCE: no accept for 0x%08x", a);
      g = 0;
      while (!dreq_read_complete && g < 200) begin
        @(posedge clk);
        if (m_valid && m_ready && (m_burst == 8'd1)) unc = 1'b1;
        g = g + 1;
      end
      if (!dreq_read_complete) $fatal(1, "TB_PC9821_MEMRANGE_CORRESPONDENCE: no response for 0x%08x", a);
      @(negedge clk);
      dreq_valid = 1'b0;
      checks = checks + 1;
      if (unc && plain_ram(a)) begin
        if (perf_n == 0) perf_first = a;
        perf_last = a;
        perf_n = perf_n + 1;
      end else if (!unc && !plain_ram(a)) begin
        $display("FAIL %0s: 0x%08x is CACHED but the map does not serve it as plain RAM (mem_valid=%b mem_addr=%08x absent=%b open_bus=%b)",
                 tag, a, mem_valid, mem_addr, absent_area, ems_open_bus);
        errors = errors + 1;
      end
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_MEMRANGE_CORRESPONDENCE: FAIL (watchdog)");
  end

  integer b;
  initial begin
    reset = 1'b1;
    repeat (4) @(posedge clk);
    @(negedge clk); reset = 1'b0;
    repeat (200) @(posedge clk);

    for (b = 0; b < 256; b = b + 1) begin
      check(32'(b * 32'h1000), "1MiB page start");
      check(32'(b * 32'h1000 + 32'hFFF), "1MiB page end");
    end

    for (b = 0; b < 240; b = b + 1) begin
      check(32'h0010_0000 + 32'(b * 32'h1_0000), "1-16MiB page start");
      check(32'h0010_0000 + 32'(b * 32'h1_0000 + 32'hFFFF), "1-16MiB page end");
    end

    for (b = 0; b < 80; b = b + 1) begin
      check(32'h0100_0000 + 32'(b * 32'h10_0000), "16-96MiB MiB start");
      check(32'h0100_0000 + 32'(b * 32'h10_0000 + 32'hF_FFFF), "16-96MiB MiB end");
    end

    check(GUEST_RAM - 32'h1, "guest top - 1");
    check(GUEST_RAM, "guest top (first non-RAM)");
    check(GUEST_RAM + 32'h10_0000, "a MiB above the guest top");
    check(32'h0800_0000, "the L1 tag reach");
    check(32'hFFFF_FFFF, "the very top");

    check(32'h00F0_0000, "0xF00000 (PEGC EVRAM)");
    check(32'h00F7_FFFF, "0xF7FFFF (EVRAM top)");
    check(32'h00F8_0000, "0xF80000 (sys16m hole)");
    check(32'h00F9_FFFF, "0xF9FFFF (hole top)");
    check(32'h00FA_0000, "0xFA0000 (mirror base)");
    check(32'h00FF_FFFF, "0xFFFFFF (mirror top)");
    check(32'hFFF0_0000, "0xFFF00000 (peg_high base)");
    check(32'hFFF7_FFFF, "0xFFF7FFFF (peg_high top)");
    check(32'hFFF8_0000, "0xFFF80000 (past peg_high)");
    check(32'hFFFF_8000, "0xFFFF8000 (fw_high base)");
    check(32'hFFFF_FFFF, "0xFFFFFFFF");

    sys16m_en = 1'b1;
    check(32'h00F0_0000, "sys16m on: 0xF00000");
    check(32'h00F9_FFFF, "sys16m on: 0xF9FFFF");
    check(32'h00FA_0000, "sys16m on: 0xFA0000");
    check(32'h00FF_FFFF, "sys16m on: 0xFFFFFF");
    sys16m_en = 1'b0;

    $display("TB_PC9821_MEMRANGE_CORRESPONDENCE: %0d address(es) swept, %0d cached-but-not-plain-RAM mismatch(es)",
             checks, errors);
    $display("TB_PC9821_MEMRANGE_CORRESPONDENCE: conservative pin: %0d address(es) are plain RAM yet uncached (first %08x, last %08x)",
             perf_n, perf_first, perf_last);
    // ==== VERDICT ====
    checks = checks + 1;
    if (perf_n != 38 || perf_first != 32'h00F0_0000 || perf_last != 32'h00FF_FFFF) begin
      $display("FAIL pin: the conservative loss moved: %0d address(es), first %08x, last %08x (want 38 addresses, 0x00F00000 .. 0x00FFFFFF)",
               perf_n, perf_first, perf_last);
      errors = errors + 1;
    end

    if (errors == 0) begin
      $display("TB_PC9821_MEMRANGE_CORRESPONDENCE: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_MEMRANGE_CORRESPONDENCE: FAIL (%0d errors)", errors);
  end

endmodule

`default_nettype wire
