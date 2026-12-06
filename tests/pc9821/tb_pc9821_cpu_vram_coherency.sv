`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CPU_VRAM_COHERENCY:
// The z486 L1 data cache holds no line for the PC-98 device aperture, so a CPU store to a VRAM-window address reads back byte-exact and a second read still reaches the backend; every aperture address from 0xC0000 to 0xFFFFF, the 0xE0000 intensity window included, is served directly while the RAM addresses below 0xC0000 and the A0000-BFFFF internal VGA aperture are classified the way the machine classifies them; an external writer (the EGC/GRCG, played by a direct write to the backend storage) changing VRAM behind the CPU's back is visible on the CPU's next read, and the platform's whole-L1 cache_flush clears the cached line so the flushed value is what the CPU sees on an address where the L1 really does hold one, with the self-modifying store/scanout-read/re-read round trip byte-exact at every step. The RAM above 32 MiB stays CACHEABLE and NOT device-classified (the platform's device-MMIO window is OFF, its old 32-64 MiB base having been the pack base for a 64 MB module while a 128 MB module lets the OSD's guest size reach 96 MiB, so 32 MiB of real guest RAM sat inside it L1-bypassed, and the runtime no-allocate bound above the guest RAM top already gives the memory-size probe the behaviour the window existed for), pinned by cacheability at 32, 48, just-below-64 and just-past-64 MiB with the dcache_req_is_device_mmio classifier asserted at both ends of the retired range.

`default_nettype none

module tb_pc9821_cpu_vram_coherency;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  // ==== DUT ====
  reg  [31:0] cpu_addr = 32'h0;
  reg  [31:0] cpu_wdata = 32'h0;
  reg   [3:0] cpu_be = 4'hF;
  reg         cpu_write = 1'b0;
  reg         cpu_is_vga = 1'b0;
  reg         cpu_valid = 1'b0;
  wire        req_accepted, req_complete, read_complete;
  wire [31:0] dcache_rdata;

  wire [31:2] m_addr;
  wire  [3:0] m_be;
  wire  [7:0] m_burst;
  wire [31:0] m_dout;
  wire [31:0] m_din;
  wire [127:0] m_line_din;
  wire        m_valid, m_write, m_io, m_inta, m_ready;
  wire        m_resp_valid, m_line_resp_valid, m_line_read;

  wire [31:0] mem_accepts, mem_beats;

  reg         flush_start = 1'b0;
  wire        flush_busy, flush_done;
  /* verilator lint_off UNUSED */
  wire        flush_busy_unused = flush_busy;
  /* verilator lint_on UNUSED */

  memory #(
      .PROTECT_UMA_ROM(0),
      .DCACHE_SET_BITS(6),
      .ICACHE_SET_BITS(6),
      .ENABLE_X87(1'b0),
      .ENABLE_DEVICE_MMIO(1'b0),
      .APERTURE_ENABLE(1'b1),
      .ALIAS_ENABLE(1'b1),
      .WIN0_ENABLE(1'b1),
      .VGA_ENABLE(1'b1), .VGA_PRE_WRAP(1'b0),
      .A20_MASK_OFF(32'h000F_FFFF)
  ) dut (
      .clk(clk), .reset_n(~reset), .a20_enable(1'b1),
      .cache_enable(1'b1), .x87_off(1'b0),
      .device_mmio_enable(1'b0), .device_mmio_base(32'h0),
      .ram_cache_top(32'hFFFF_FFFF), .win0_unmapped(1'b0),
      .dcache_req_valid(cpu_valid),
      .dcache_req_phys_addr_raw(cpu_addr),
      .dcache_req_preread_offset(cpu_addr[11:0]),
      .dcache_req_preread_priority(cpu_valid),
      .dcache_req_write(cpu_write),
      .dcache_req_be(cpu_be),
      .dcache_req_wdata(cpu_wdata),
      .dcache_direct_wdata(cpu_wdata),
      .dcache_req_is_io(1'b0),
      .dcache_req_is_inta(1'b0),
      .dcache_req_is_x87(1'b0),
      .dcache_req_is_vga_mem(cpu_is_vga),
      .dcache_req_accepted(req_accepted),
      .dcache_req_complete(req_complete),
      .dcache_read_complete(read_complete),
      .dcache_rdata(dcache_rdata),
      .fast_store_valid(1'b0), .fast_store_phys_addr_raw(32'h0),
      .fast_store_be(4'h0), .fast_store_wdata(32'h0), .fast_store_accepted(),
      .dcache_vipt_probe_valid(1'b0), .dcache_vipt_probe_offset(12'h0),
      .dcache_vipt_probe_ready(), .dcache_vipt_probe_accepted(),
      .dcache_vipt_probe_direct_accepted(),
      .dcache_vipt_resolve_valid(1'b0), .dcache_vipt_resolve_phys_addr_raw(32'h0), .dcache_vipt_resolve_tlb_phys_raw(32'h0), .dcache_vipt_resolve_alt_phys_raw(32'h0), .dcache_vipt_resolve_use_tlb(1'b0),
      .dcache_vipt_resolve_hit(), .dcache_vipt_resolve_data(),
      .x87_req_selected(), .x87_req_accepted(1'b0), .x87_req_complete(1'b0),
      .x87_read_complete(1'b0), .x87_rdata(32'h0),
      .icache_req_valid(1'b0), .icache_req_phys_addr_raw(32'h0),
      .icache_req_accepted(), .icache_req_complete(), .icache_rdata(),
      .snoop_addr(32'd0), .snoop_valid(1'b0),
      .cache_flush(flush_start), .cache_flush_busy(flush_busy),
      .cache_flush_done(flush_done),
      .addr(m_addr), .be(m_be), .burstcount(m_burst), .line_read(m_line_read),
      .din(m_din), .line_din(m_line_din), .dout(m_dout),
      .valid(m_valid), .ready(m_ready), .write(m_write), .io(m_io),
      .resp_valid(m_resp_valid), .line_resp_valid(m_line_resp_valid), .inta(m_inta)
  );

  sdram_backend_model #(
      .ACCEPT_TO_RESP(2), .WRITE_BUSY(2), .LINE_RESP(0), .WORDS_LOG2(21)
  ) backend (
      .clk(clk), .reset(reset), .valid(m_valid), .ready(m_ready), .write(m_write),
      .addr({m_addr, 2'b00}), .din(m_dout), .din_hi(32'd0), .be(m_be), .burstcount(m_burst),
      .dout(m_din), .resp_valid(m_resp_valid),
      .line_dout(m_line_din), .line_resp_valid(m_line_resp_valid),
      .busy(), .accepts(mem_accepts), .beats(mem_beats)
  );

  integer errors = 0;
  integer checks = 0;
  reg [31:0] rd;

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_CPU_VRAM_COHERENCY: FAIL (watchdog, the run did not finish)");
  end

  task automatic fail(input [8*200-1:0] what);
    begin
      $display("FAIL %0s", what);
      errors = errors + 1;
    end
  endtask

  task automatic chk_dword(input [31:0] got, input [31:0] want, input [8*140-1:0] tag);
    begin
      checks = checks + 1;
      if (got !== want) begin
        $display("FAIL %0s: got %08x, want %08x", tag, got, want);
        errors = errors + 1;
      end
    end
  endtask

  // ==== STIMULUS ====
  task automatic req(input [31:0] a, input wr, input [3:0] be, input [31:0] wd,
                     output [31:0] rdata);
    integer g;
    begin
      @(negedge clk);
      cpu_addr = a; cpu_wdata = wd; cpu_be = be; cpu_write = wr;
      cpu_is_vga = (a[31:17] == 15'h5);
      cpu_valid = 1'b1;
      g = 0;
      while (!req_accepted && g < 20000) begin @(negedge clk); g = g + 1; end
      if (!req_accepted) $fatal(1, "TB_PC9821_CPU_VRAM_COHERENCY: no accept for %08x", a);
      rdata = 32'h0;
      if (!wr) begin
        g = 0;
        while (!read_complete && g < 20000) begin @(negedge clk); g = g + 1; end
        if (!read_complete) $fatal(1, "TB_PC9821_CPU_VRAM_COHERENCY: no response for %08x", a);
        rdata = dcache_rdata;
      end
      @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0;
      repeat (4) @(posedge clk);
    end
  endtask

  task automatic wr_dword(input [31:0] a, input [31:0] d);
    reg [31:0] sink;
    begin req(a, 1'b1, 4'hF, d, sink); end
  endtask

  task automatic rd_dword(input [31:0] a, output [31:0] d);
    begin req(a, 1'b0, 4'hF, 32'h0, d); end
  endtask

  task automatic hw_write(input [31:0] a, input [31:0] v);
    begin
      backend.mem[a[22:2]] = v;
      @(posedge clk);
    end
  endtask

  task automatic probes_cached(input [31:0] a, output cached);
    reg [31:0] sink;
    reg [31:0] acc_before;
    begin
      rd_dword(a, sink);
      repeat (16) @(posedge clk);
      acc_before = mem_accepts;
      rd_dword(a, sink);
      repeat (8) @(posedge clk);
      cached = (mem_accepts == acc_before) ? 1'b1 : 1'b0;
    end
  endtask

  task automatic flush_all();
    integer g;
    begin
      @(negedge clk);
      flush_start = 1'b1;
      @(negedge clk);
      flush_start = 1'b0;
      g = 0;
      while (!flush_done && g < 200000) begin @(posedge clk); g = g + 1; end
      if (!flush_done) $fatal(1, "TB_PC9821_CPU_VRAM_COHERENCY: cache flush never finished");
      repeat (4) @(posedge clk);
    end
  endtask

  task automatic expect_uncached(input [31:0] a, input [8*140-1:0] tag);
    reg cached;
    begin
      probes_cached(a, cached);
      checks = checks + 1;
      if (cached) begin
        $display("FAIL %0s: %08x was served from an L1 line", tag, a);
        errors = errors + 1;
      end
    end
  endtask

  task automatic expect_cached(input [31:0] a, input [8*140-1:0] tag);
    reg cached;
    begin
      probes_cached(a, cached);
      checks = checks + 1;
      if (!cached) begin
        $display("FAIL %0s: %08x was NOT cached", tag, a);
        errors = errors + 1;
      end
    end
  endtask

  task automatic decode_is(input [31:0] a, input want, input [8*140-1:0] tag);
    begin
      @(negedge clk);
      cpu_addr = a; cpu_wdata = 32'h0; cpu_be = 4'hF; cpu_write = 1'b0;
      cpu_is_vga = (a[31:17] == 15'h5); cpu_valid = 1'b1;
      #1;
      checks = checks + 1;
      if (dut.dcache_req_is_uncached !== (want | (a[31:17] == 15'h5))) begin
        $display("FAIL %0s: 0x%08x uncached=%b want %b", tag, a,
                 dut.dcache_req_is_uncached, want | (a[31:17] == 15'h5));
        errors = errors + 1;
      end
      cpu_valid = 1'b0;
      @(negedge clk);
    end
  endtask

  task automatic devmmio_is(input [31:0] a, input want, input [8*140-1:0] tag);
    begin
      cpu_addr = a;
      #1;
      checks = checks + 1;
      if (dut.dcache_req_is_device_mmio !== want) begin
        $display("FAIL %0s: 0x%08x device_mmio=%b want %b", tag, a,
                 dut.dcache_req_is_device_mmio, want);
        errors = errors + 1;
      end
      @(negedge clk);
    end
  endtask

  task automatic flush_round_trip(input [31:0] a, input [31:0] v0, input [31:0] v1,
                                  input [8*140-1:0] tag);
    begin
      wr_dword(a, v0);
      rd_dword(a, rd);
      repeat (8) @(posedge clk);
      hw_write(a, v1);
      rd_dword(a, rd);
      checks = checks + 1;
      if (rd !== v0) begin
        $display("FAIL %0s: the L1 did not retain the line (read %08x, want stale %08x)",
                 tag, rd, v0);
        errors = errors + 1;
      end
      flush_all();
      rd_dword(a, rd);
      chk_dword(rd, v1, tag);
    end
  endtask

  integer    i;

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (400) @(posedge clk);

    $display("NOTE cpu_vram_coherency: --- (a) aperture store then load ---");
    wr_dword(32'h000E_0000, 32'hA5C3_5A3C);
    rd_dword(32'h000E_0000, rd);
    chk_dword(rd, 32'hA5C3_5A3C, "(a) 0xE0000 dword read-back");
    wr_dword(32'h000C_0000, 32'h0000_0000);
    req(32'h000C_0000, 1'b1, 4'b0001, 32'h0000_0042, rd);
    req(32'h000C_0001, 1'b1, 4'b0010, 32'h0000_5A00, rd);
    req(32'h000C_0002, 1'b1, 4'b0100, 32'h00A50000, rd);
    req(32'h000C_0003, 1'b1, 4'b1000, 32'hC3000000, rd);
    rd_dword(32'h000C_0000, rd);
    chk_dword(rd, 32'hC3A5_5A42, "(a) 0xC0000 four byte-lane stores");
    expect_uncached(32'h000E_0000, "(a) 0xE0000 after a store");

    $display("NOTE cpu_vram_coherency: --- (b) aperture coverage ---");
    begin
      reg [31:0] ap [0:10];
      ap[0] = 32'h000C_0000;  ap[1] = 32'h000C_0004;  ap[2] = 32'h000C_C000;
      ap[3] = 32'h000D_FFFC;  ap[4] = 32'h000E_0000;  ap[5] = 32'h000E_4000;
      ap[6] = 32'h000E_7FFC;  ap[7] = 32'h000E_8000;  ap[8] = 32'h000F_FFFC;
      ap[9] = 32'h000F_FFFF;  ap[10] = 32'h000A_8000;
      for (i = 0; i < 11; i = i + 1)
        expect_uncached(ap[i], "(b) aperture");
    end
    begin
      reg [31:0] ram [0:4];
      ram[0] = 32'h0000_0000; ram[1] = 32'h0000_0100; ram[2] = 32'h0008_0000;
      ram[3] = 32'h0009_FFFC; ram[4] = 32'h0010_0000;
      for (i = 0; i < 5; i = i + 1)
        expect_cached(ram[i], "(b) RAM control");
    end
    begin
      reg [31:0] vga [0:2];
      vga[0] = 32'h000A_0000; vga[1] = 32'h000A_8000; vga[2] = 32'h000B_FFFC;
      for (i = 0; i < 3; i = i + 1)
        expect_uncached(vga[i], "(b) VGA aperture");
    end
    decode_is(32'h000B_FFFF, 1'b0, "(b) decode 0xBFFFF (VGA top)");
    decode_is(32'h000C_0000, 1'b1, "(b) decode 0xC0000 (aperture base)");
    decode_is(32'h000C_0003, 1'b1, "(b) decode aperture base+3");
    decode_is(32'h000E_0000, 1'b1, "(b) decode 0xE0000 (intensity)");
    decode_is(32'h000E_7FFF, 1'b1, "(b) decode intensity top");
    decode_is(32'h000F_FFFF, 1'b1, "(b) decode 0xFFFFF (aperture top)");
    decode_is(32'h0010_0000, 1'b0, "(b) decode 0x100000 (just past the aperture)");
    decode_is(32'h001C_0000, 1'b0, "(b) decode 0x1C0000");
    decode_is(32'h0100_0000, 1'b0, "(b) decode 0x1000000");
    $display("NOTE cpu_vram_coherency: --- (b2) RAM above 32 MiB is cacheable ---");
    begin
      reg [31:0] hi [0:3];
      hi[0] = 32'h0200_0000;
      hi[1] = 32'h0300_0000;
      hi[2] = 32'h03FF_F000;
      hi[3] = 32'h0400_0000;
      for (i = 0; i < 4; i = i + 1)
        expect_cached(hi[i], "(b2) RAM above 32 MiB");
    end
    devmmio_is(32'h0200_0000, 1'b0, "(b2) device_mmio at 32 MiB");
    devmmio_is(32'h03FF_FFFF, 1'b0, "(b2) device_mmio below 64 MiB");
    devmmio_is(32'h0400_0000, 1'b0, "(b2) device_mmio past 64 MiB");
    begin
      reg cached;
      probes_cached(32'h00F0_0000, cached);
      $display("NOTE cpu_vram_coherency: PEGC 0xF00000 cached=%b (asserted in cpu_alias_coherency)", cached);
    end

    $display("NOTE cpu_vram_coherency: --- (c) flush mechanism ---");
    wr_dword(32'h000E_1000, 32'h1111_1111);
    rd_dword(32'h000E_1000, rd);
    chk_dword(rd, 32'h1111_1111, "(c1) 0xE01000 seeded");
    hw_write(32'h000E_1000, 32'h2222_2222);
    rd_dword(32'h000E_1000, rd);
    chk_dword(rd, 32'h2222_2222, "(c1) aperture read after an external write");
    flush_all();
    rd_dword(32'h000E_1000, rd);
    chk_dword(rd, 32'h2222_2222, "(c1) aperture read after the flush");
    flush_round_trip(32'h0000_3000, 32'h3333_3333, 32'h4444_4444, "(c2) set 0 after the flush");
    flush_round_trip(32'h0000_0FF0, 32'h5555_5555, 32'h6666_6666, "(c2) set 63 after the flush");
    flush_round_trip(32'h0010_4000, 32'h7777_7777, 32'h8888_8888, "(c2) high tag after the flush");

    $display("NOTE cpu_vram_coherency: --- (d) self-modifying round trip ---");
    wr_dword(32'h000E_2000, 32'hDEAD_BEEF);
    checks = checks + 1;
    if (backend.mem[32'h000E_2000 >> 2] !== 32'hDEAD_BEEF) begin
      $display("FAIL (d): the scanout's view at 0xE2000 is %08x, want deadbeef",
               backend.mem[32'h000E_2000 >> 2]);
      errors = errors + 1;
    end
    rd_dword(32'h000E_2000, rd);
    chk_dword(rd, 32'hDEAD_BEEF, "(d) CPU re-read after the store");
    hw_write(32'h000E_2004, 32'hFEED_FACE);
    rd_dword(32'h000E_2004, rd);
    chk_dword(rd, 32'hFEED_FACE, "(d) CPU read of the EGC-expanded neighbour");
    rd_dword(32'h000E_2000, rd);
    chk_dword(rd, 32'hDEAD_BEEF, "(d) CPU re-read of the original word");
    for (i = 0; i < 4; i = i + 1) begin
      req(32'h000E_3000 + i[31:0], 1'b1, (4'b0001 << i), (32'h5A + i) << (8*i), rd);
      checks = checks + 1;
      if (backend.mem[(32'h000E_3000 + i) >> 2][8*i +: 8] !== (8'h5A + i)) begin
        $display("FAIL (d) lane %0d: backend byte %02x, want %02x", i,
                 backend.mem[(32'h000E_3000 + i) >> 2][8*i +: 8], 8'h5A + i);
        errors = errors + 1;
      end
    end
    rd_dword(32'h000E_3000, rd);
    chk_dword(rd, 32'h5D5C_5B5A, "(d) CPU dword of the four byte stores");

    $display("NOTE cpu_vram_coherency: backend saw %0d accept(s), %0d read beat(s)",
             mem_accepts, mem_beats);

    // ==== VERDICT ====
    $display("TB_PC9821_CPU_VRAM_COHERENCY: %0d coherence check(s), %0d mismatch(es)",
             checks, errors);
    if (errors == 0) begin
      $display("TB_PC9821_CPU_VRAM_COHERENCY: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_CPU_VRAM_COHERENCY: FAIL (%0d errors)", errors);
  end

endmodule

`default_nettype wire
