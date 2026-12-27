`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MMIO_FUZZ: a seeded randomized-access bench over every CPU-visible memory-mapped device of the real pc9821_memory_subsystem (with the real pc9821_text_mem behind its text port), each access shaped as z486 presents it (a dword-aligned address, the operand's lanes only in cpu_be, an operand that crosses a dword split into two ascending beats: z486_mmu_arb.sv:774 `cur_chunk_len = (rem_b < max_in_dw) ? rem_b : max_in_dw;`), at byte, word and dword width and every alignment, as loads, stores, load-then-store pairs (`or [mem],al`, `xchg`) and 16-byte line fills, held until ready and one at a time as z486's direct port issues them, with the GRCG mode and tile ports and the access page written in the cycle after the previous access completes and MODE FF1 bit 6 once a posted text store's byte walk has ended (an OUT 0x68 is held 823 ns first: pc9821_iobus.sv:227 `IO_NS_SLOW_W  = 16'((SYS_CLOCK_HZ * 64'd823`), a GDC visitor reading and writing the planes at random, the plane scanout running and a backend that accepts and answers at random. Every load is checked byte by byte against a reference model applied in issue order: guest RAM; text code bytes; attribute bytes, the odd ones reading 0xFF and storing nothing (NP2kai mem/memtram.c memtram_wr8 `if (!(address & 1))`; docs/probes/VRAM2.TXT `A200wrote= 00 FF 55 AA`) and the memory-switch cells 0xA3FE2+4n storing only with MODE FF1 bit 6 set (memtram_wr8 `if ((!(address & 2)) || (gdcs.msw_accessable))`, io/gdc.c `gdcs.msw_accessable = gdc.mode1 & 0x40;`); the CG window's byte at offset a as the glyph's left (even a) or right (odd a) half of row (a >> 1) & 15 (memtram_rd8 `return(fontrom[cgwindow.high + ((address >> 1) & 0x0f)]);`) storing only on odd offsets (memtram_wr8 `if ((address & 1) && (cgwindow.writable & 1))`); the four plane windows at the access page with the GRCG off, TDW (every enabled plane takes its tile byte), RMW (`vram[VRAM_B] &= mask; vram[VRAM_B] |= ((v) & grcg.tile[0].b[0]);`) and the compare read with 0x7C bit 7 set (docs/probes/KIT13-XE10-GDCMH.TXT:49; `ret |= vram[VRAM_B] ^ grcg.tile[0].b[0]; ... return(ret ^ 0xff);`, all mem/memvram.c, the mode table i386c/cpumem.c vacctbl, the tile counter io/crtc.c `grcg.counter = (cnt + 1) & 3;` reset by the 0x7C write); open bus reading 0xFF and dropping stores at 0xA6000 (docs/probes/VRAM.TXT:141-142 `A600wrote= 00 FF 55 AA`) and 0xA5000, which no capture reads and which follows the 0xA6000 row (todo/capture-pending/tram-gap-a5000.md), 0xC0000-0xCBFFF and 0xD0000 (docs/probes/KIT13-XE10-SHADOW.TXT:151-200 `ffblocks=0028`) and 0xE0000 in the 8-colour mode (docs/probes/VRAM2.TXT); the ROM windows (0xCC000, 0xE8000, 0xF0000, 0xF8000) reading the same bytes before and after a store (NP2kai i386c/cpumem.c memnc_wr8); and, in 256-colour mode, the packed banks at 0xA8000/0xB0000 as VRAM[(bank & 15) << 15 | offset] (mem/memvga.c VGARD8 `(mio1[p*2] & 15) << 15`), the banks reading back bits 5-0 and the odd bytes 0x00 (docs/probes/DMAROUTE-XE10.TXT case P4), 0xE0102 bit 0 opening the 0xF00000 aperture onto VRAM[a & 0x7FFFF] and the only 0xE0100-0xE019F bit that reads back (docs/probes/XAUTO2-XE10-PEGCR.TXT:43-50, :58-82; memvgaf_rd8 `return 0xff;` when shut), and 0xB8000 open (docs/probes/README.md CELLS finding). Each run also checks one response per load and none for a store, the GDC visitor's loads against the same model, and the final plane contents through the plain window. Line fills are left out of the GRCG compare modes, and the 0xE0000 registers' line fill (pc9821_pegc answers one dword four times; tb_pc9821_pegc_equiv pins it) is not drawn.

module tb_pc9821_mmio_fuzz;
  wire hps_apply_reset = 1'b0;
  wire pack_load_hold;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  reg [3:0] top_bank = 4'd8;
  reg [1:0] ems_state = 2'd0;
  reg ide_rom_enable = 0;
  reg        ide_ram_gate = 1;
  reg bios_ram_gate = 0;
  reg top_shadow_en = 0;
  reg  soft_reboot = 1'b0;
  reg [7:0] win0_sel = 8'h08;
  wire       win0_sel_moved = (win0_sel != 8'h08);
  reg  sys16m_en = 1'b1;
  reg [31:0] pack_base = 32'h0200_0000;
  reg [31:0] guest_ram_bytes = 32'h0200_0000;
  reg gvram_access_page = 0;
  wire       egc_enable = 1'b0;
  wire [15:0] egc_access = 16'hFFF0;
  wire [15:0] egc_fgbg = 16'h00FF;
  wire [15:0] egc_ope = 16'h0000;
  wire [15:0] egc_fg = 16'h0000;
  wire [15:0] egc_mask = 16'hFFFF;
  wire [15:0] egc_bg = 16'h0000;
  wire [15:0] egc_sft = 16'h0000;
  wire [15:0] egc_leng = 16'h000F;
  wire        egc_shift_we = 1'b0;
  reg ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire ioctl_wait, rom_ready, load_error, cpu_run;
  wire [17:0] font_addr;
  wire [15:0] font_data;
  wire font_we;

  reg [31:0] cpu_addr = 0, cpu_din = 0;
  wire [31:0] cpu_dout;
  reg [3:0] cpu_be = 4'hF;
  reg [7:0] cpu_burstcount = 1;
  reg cpu_line_read = 0, cpu_valid = 0, cpu_write = 0;
  wire cpu_ready, cpu_resp_valid;

  wire [13:0] tram_addr;
  wire [7:0] tram_din;
  wire tram_we;
  wire [7:0] tram_dout;
  wire [5:0] cg_win_byte_sel;
  wire cg_win_rd;
  reg [7:0] cg_win_dout = 0;
  wire [7:0] cg_win_din;
  wire cg_win_we;
  reg cg_win_byte_hold = 0;
  wire [18:0] font_req_addr = 19'd0;
  wire font_req = 1'b0;
  wire font_word_valid;
  wire [31:0] font_word_data;
  wire [31:0] fmem_addr, fmem_din;
  wire fmem_valid, fmem_write;
  wire [3:0] fmem_be;
  wire [7:0] fmem_burstcount;
  wire fmem_ready = 1'b1;
  wire fmem_resp_valid = 1'b0;
  wire [31:0] fmem_dout = 32'd0;

  wire [31:0] mem_addr, mem_din, mem_din_hi;
  wire [3:0] mem_be;
  wire [7:0] mem_burstcount;
  wire mem_valid, mem_write;
  reg  mem_ready = 1'b1;
  reg  [31:0] mem_dout = 32'd0;
  reg         mem_resp_valid = 1'b0;
  wire        mem_gath;
  wire [440:0] mem_gath_extra;
  wire  [1:0] sdram_size = 2'd2;

  reg        grcg_we = 0;
  reg  [7:0] grcg_addr = 0;
  reg  [7:0] grcg_din = 0;
  wire       grcg_expand;
  wire       grcg_expand_nx;

  reg        scan_enable = 1'b1;
  reg        gvram_timing_xe10 = 0, gvram_gfx_scan_on = 0, gvram_crt31k = 0;
  reg        scan_line_tick = 0;
  reg        scan_page = 0;
  reg        scan_walk_page = 0;
  reg [14:0] scan_line_base = 0;
  reg  [6:0] line_rd_addr = 0;
  reg        line_rd_sel = 0;
  wire [31:0] line_data;
  wire        line_sel;
  wire        line_ready;
  wire [127:0] dbg_gfx_stats;
  wire dbg_walk_start, dbg_walk_cycle;
  wire dbg_egc_txn, dbg_egc_unit, dbg_grcg_store;
  wire dbg_gr_owned, dbg_eg_owned, dbg_pw_owned;
  wire dbg_access_page, dbg_scan_page_q;
  wire gfx_odd_line = 1'b0;
  wire gfx_line_double = 1'b0;

  /* verilator lint_off UNUSEDSIGNAL */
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

  reg         gdc_mem_valid = 1'b0;
  reg         gdc_mem_write = 1'b0;
  wire        gdc_mem_route_egc = 1'b0;
  wire        gdc_mem_route_grcg = 1'b0;
  reg         gdc_mem_page = 1'b0;
  reg   [1:0] gdc_mem_plane = 2'd0;
  reg  [14:0] gdc_mem_offset = 15'd0;
  reg  [31:0] gdc_mem_din = 32'd0;
  reg   [3:0] gdc_mem_be = 4'd0;
  wire        gdc_mem_ready;
  wire        gdc_mem_resp;
  wire [31:0] gdc_mem_rdata;

  reg  pegc_256 = 1'b0;
  wire pegc_256e = 1'b0;
  reg  [2:0] scan_dot = 3'b0;
  wire [7:0] peg_packed_idx;
  wire peg_line_sel, peg_line_ready;
  wire [31:0] pmem_addr, pmem_din;
  wire pmem_valid, pmem_write;
  wire  [3:0] pmem_be;
  wire  [7:0] pmem_burstcount;
  wire pmem_ready = 1'b1;
  reg  [31:0] pmem_dout = 32'b0;
  reg  pmem_resp_valid = 1'b0;
  reg  scan_dot_ce = 1'b0;
  wire scan_dot_act = 1'b1;

  reg  [1:0] d8_bank = 2'b00;
  reg        mode2_16color = 1'b1;
  wire sound_spb = 1'b0;

  reg  mode1_bit6 = 1'b1;

  // ==== DUT ====
  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(100_000_000)) dut (.*);

  pc9821_text_mem u_text (
      .clk(clk), .rst_n(!reset),
      .cpu_addr(tram_addr), .cpu_din(tram_din), .cpu_we(tram_we), .cpu_dout(tram_dout),
      .pixel_ce(1'b0), .vid_addr(14'd0),
      /* verilator lint_off PINCONNECTEMPTY */
      .vid_q(),
      /* verilator lint_on PINCONNECTEMPTY */
      .mode1_bit6(mode1_bit6), .cfg_fdd_mode(3'd0)
  );

  // ==== RANDOM SOURCE ====
  reg [31:0] rng = 32'h1F2E_3D4C;
  function automatic [31:0] xs(input [31:0] s);
    reg [31:0] x;
    begin
      x = s;
      x = x ^ (x << 13);
      x = x ^ (x >> 17);
      x = x ^ (x << 5);
      xs = x;
    end
  endfunction
  function automatic integer rnd(input integer n);
    begin
      rng = xs(rng);
      rnd = (n <= 1) ? 0 : integer'(rng % 32'(n));
    end
  endfunction
  // The environment's own stream, so the access sequence does not depend on it.
  reg [31:0] env_rng = 32'h0BAD_5EED;
  always @(posedge clk) env_rng <= xs(env_rng);

  // ==== THE CG PORT: a 32-byte glyph (16 rows, two halves) ====
  reg [7:0] cg_arr [0:31];
  integer ci;
  initial for (ci = 0; ci < 32; ci = ci + 1) cg_arr[ci] = 8'(8'h40 + ci);
  always @(posedge clk) begin
    cg_win_dout <= cg_arr[cg_win_byte_sel];
    if (cg_win_we && cg_win_byte_sel[4]) cg_arr[cg_win_byte_sel] <= cg_win_din;
    cg_win_byte_hold <= (env_rng[3:0] < 4'd3);
  end

  // ==== THE BACKEND: byte store over a hashed default, in-order answers ====
  reg [7:0] bmem [int unsigned];
  function automatic [7:0] bhash(input [31:0] a);
    reg [31:0] h;
    begin
      h = a * 32'h9E37_79B1;
      bhash = h[31:24] ^ h[15:8];
    end
  endfunction
  function automatic [7:0] bget(input [31:0] a);
    bget = bmem.exists(a) ? bmem[a] : bhash(a);
  endfunction
  task automatic bput(input [31:0] a, input [31:0] d, input [3:0] be);
    integer k;
    begin
      for (k = 0; k < 4; k = k + 1)
        if (be[k]) bmem[{a[31:2], 2'b00} + 32'(k)] = d[8*k +: 8];
    end
  endtask
  function automatic [31:0] bword(input [31:0] a);
    bword = {bget({a[31:2], 2'b11}), bget({a[31:2], 2'b10}), bget({a[31:2], 2'b01}), bget({a[31:2], 2'b00})};
  endfunction

  localparam integer RQ = 64;
  reg [31:0] rq_data [0:RQ-1];
  integer    rq_due  [0:RQ-1];
  integer rq_wr = 0, rq_rd = 0;
  integer tb_cycle = 0;
  always @(posedge clk) begin : backend
    integer k, n;
    reg [62:0] ent;
    tb_cycle = tb_cycle + 1;
    mem_resp_valid <= 1'b0;
    if (rq_rd != rq_wr && rq_due[rq_rd % RQ] <= tb_cycle) begin
      mem_resp_valid <= 1'b1;
      mem_dout       <= rq_data[rq_rd % RQ];
      rq_rd = rq_rd + 1;
    end
    if (mem_valid && mem_ready) begin
      if (mem_write) begin
        if (mem_gath) begin
          bput(mem_addr, mem_din, mem_be);
          for (k = 1; k < 32'(mem_burstcount); k = k + 1) begin
            ent = mem_gath_extra[(k-1)*63 +: 63];
            bput({5'd0, ent[62:36]}, ent[35:4], ent[3:0]);
          end
        end else if (mem_burstcount == 8'd2) begin
          bput(mem_addr, mem_din, mem_be);
          bput(mem_addr + 32'd4, mem_din_hi, 4'hF);
        end else begin
          bput(mem_addr, mem_din, mem_be);
        end
      end else begin
        n = (mem_burstcount == 8'd0) ? 1 : 32'(mem_burstcount);
        for (k = 0; k < n; k = k + 1) begin
          rq_data[rq_wr % RQ] = bword(mem_addr + 32'(4 * k));
          rq_due[rq_wr % RQ]  = tb_cycle + 2 + 32'(env_rng[4:0]) + k;
          rq_wr = rq_wr + 1;
        end
      end
    end
    mem_ready <= (env_rng[7:5] != 3'd0);
  end

  // The packed scanout's port: answered with zeros in order.
  integer pq_left = 0;
  always @(posedge clk) begin
    pmem_resp_valid <= 1'b0;
    if (pq_left != 0) begin
      pmem_resp_valid <= 1'b1;
      pmem_dout <= 32'd0;
      pq_left = pq_left - 1;
    end
    if (pmem_valid && pmem_ready && !pmem_write)
      pq_left = pq_left + ((pmem_burstcount == 8'd0) ? 1 : 32'(pmem_burstcount));
  end

  // The raster: a line tick every 400 clk_sys, the dot clock every other one.
  integer ln = 0;
  always @(posedge clk) begin
    ln = (ln == 399) ? 0 : ln + 1;
    scan_line_tick <= (ln < 4);
    scan_dot_ce <= !scan_dot_ce;
    if (scan_dot_ce) scan_dot <= scan_dot + 3'd1;
    if (ln == 0) begin
      scan_line_base <= scan_line_base + 15'd80;
      scan_page <= env_rng[9];
    end
    line_rd_addr <= (line_rd_addr >= 7'd79) ? 7'd0 : line_rd_addr + 7'd1;
  end


  // ==== REFERENCE MODEL ====
  localparam integer R_RAM = 0, R_TCODE = 1, R_TATTR = 2, R_CG = 3, R_OPEN = 4, R_GV = 5,
                     R_ROM = 6, R_PACK = 7, R_PREG = 8, R_APER = 9;
  reg [7:0] m_ram  [int unsigned];
  reg [7:0] m_tram [int unsigned];
  reg [7:0] m_cg   [int unsigned];
  reg [7:0] m_gv   [int unsigned];
  reg [7:0] m_rom  [int unsigned];
  reg [7:0] m_pv   [int unsigned];
  reg [7:0] m_grcg_mode = 8'h00;
  reg [7:0] m_tile [0:3];
  integer   m_tile_cnt = 0;
  reg [5:0] m_bank_a = 6'd0, m_bank_b = 6'd0;
  reg       m_vram_en = 1'b0;

  function automatic integer cls(input [31:0] a);
    begin
      if (a < 32'h000A_0000)                                cls = R_RAM;
      else if (a < 32'h000A_2000)                           cls = R_TCODE;
      else if (a < 32'h000A_4000)                           cls = R_TATTR;
      else if (a < 32'h000A_5000)                           cls = R_CG;
      else if (a < 32'h000A_8000)                           cls = R_OPEN;
      else if (a < 32'h000B_8000)                           cls = pegc_256 ? R_PACK : R_GV;
      else if (a < 32'h000C_0000)                           cls = pegc_256 ? R_OPEN : R_GV;
      else if (a < 32'h000C_C000)                           cls = R_OPEN;
      else if (a < 32'h000D_0000)                           cls = R_ROM;
      else if (a < 32'h000D_8000)                           cls = R_OPEN;
      else if (a < 32'h000E_0000)                           cls = R_RAM;   // not drawn
      else if (a < 32'h000E_8000)                           cls = pegc_256 ? R_PREG :
                                                                  (mode2_16color ? R_GV : R_OPEN);
      else if (a < 32'h0010_0000)                           cls = R_ROM;
      else if (a >= 32'h00F0_0000 && a < 32'h00F8_0000)     cls = R_APER;
      else                                                  cls = R_RAM;
    end
  endfunction

  function automatic [1:0] gv_plane(input [31:0] a);
    if (a >= 32'h000E_0000)      gv_plane = 2'd3;
    else if (a >= 32'h000B_8000) gv_plane = 2'd2;
    else if (a >= 32'h000B_0000) gv_plane = 2'd1;
    else                         gv_plane = 2'd0;
  endfunction
  function automatic integer gv_key(input bit page, input [1:0] plane, input [14:0] off);
    gv_key = integer'({14'd0, page, plane, off});
  endfunction
  function automatic integer pv_key(input [31:0] a);
    if (cls(a) == R_APER)        pv_key = integer'(a & 32'h0007_FFFF);
    else if (a < 32'h000B_0000)  pv_key = integer'({13'd0, m_bank_a[3:0], a[14:0]});
    else                         pv_key = integer'({13'd0, m_bank_b[3:0], a[14:0]});
  endfunction

  // Expected byte of a load. known = 0: no reference value yet (the first load learns it).
  task automatic m_read(input [31:0] a, output [7:0] v, output bit known, output bit learn);
    integer c, p, kk;
    reg [7:0] r;
    bit all;
    begin
      c = cls(a);
      known = 1'b1;
      learn = 1'b0;
      v = 8'hFF;
      case (c)
        R_RAM:  if (m_ram.exists(a)) v = m_ram[a]; else begin known = 0; learn = 1; end
        R_TCODE: if (m_tram.exists(a)) v = m_tram[a]; else begin known = 0; learn = 1; end
        R_TATTR: if (a[0]) v = 8'hFF;
                 else if (m_tram.exists(a)) v = m_tram[a]; else begin known = 0; learn = 1; end
        R_CG: begin
          kk = integer'({a[0], a[4:1]});
          if (m_cg.exists(kk)) v = m_cg[kk]; else begin known = 0; learn = 1; end
        end
        R_OPEN: v = 8'hFF;
        R_ROM: if (m_rom.exists(a)) v = m_rom[a]; else begin known = 0; learn = 1; end
        R_GV: begin
          // A read with 0x7C bit 7 set compares (docs/probes/KIT13-XE10-GDCMH.TXT:49 `X GDCM TCR m=C0 b=60`).
          if (m_grcg_mode[7]) begin
            r = 8'h00;
            all = 1'b1;
            for (p = 0; p < 4; p = p + 1)
              if (!m_grcg_mode[p]) begin
                kk = gv_key(gvram_access_page, 2'(p), a[14:0]);
                if (m_gv.exists(kk)) r = r | (m_gv[kk] ^ m_tile[p]);
                else all = 1'b0;
              end
            v = ~r;
            known = all;
          end else begin
            kk = gv_key(gvram_access_page, gv_plane(a), a[14:0]);
            if (m_gv.exists(kk)) v = m_gv[kk]; else begin known = 0; learn = 1; end
          end
        end
        R_PACK: begin
          kk = pv_key(a);
          if (m_pv.exists(kk)) v = m_pv[kk]; else begin known = 0; learn = 1; end
        end
        R_APER: begin
          if (!m_vram_en) v = 8'hFF;
          else begin
            kk = pv_key(a);
            if (m_pv.exists(kk)) v = m_pv[kk]; else begin known = 0; learn = 1; end
          end
        end
        R_PREG: begin
          case (a[14:0])
            15'h0004: v = {2'b00, m_bank_a};
            15'h0006: v = {2'b00, m_bank_b};
            15'h0102: v = {7'd0, m_vram_en};
            default:  v = 8'h00;
          endcase
        end
        default: begin known = 0; learn = 0; end
      endcase
    end
  endtask

  task automatic m_learn(input [31:0] a, input [7:0] v);
    integer c, kk;
    reg [7:0] e;
    bit known, learn;
    begin
      // A store accepted after the load made the byte known: keep the store's value.
      m_read(a, e, known, learn);
      if (!learn) return;
      c = cls(a);
      case (c)
        R_RAM:   m_ram[a] = v;
        R_TCODE: m_tram[a] = v;
        R_TATTR: m_tram[a] = v;
        R_CG:    begin kk = integer'({a[0], a[4:1]}); m_cg[kk] = v; end
        R_ROM:   m_rom[a] = v;
        R_GV:    begin kk = gv_key(gvram_access_page, gv_plane(a), a[14:0]); m_gv[kk] = v; end
        R_PACK, R_APER: begin kk = pv_key(a); m_pv[kk] = v; end
        default: ;
      endcase
    end
  endtask

  task automatic m_write(input [31:0] a, input [7:0] v);
    integer c, p, kk;
    begin
      c = cls(a);
      case (c)
        R_RAM:   m_ram[a] = v;
        R_TCODE: m_tram[a] = v;
        R_TATTR: if (!a[0] && !((a >= 32'h000A_3FE0) && a[1] && !mode1_bit6)) m_tram[a] = v;
        R_CG:    if (a[0]) begin kk = integer'({a[0], a[4:1]}); m_cg[kk] = v; end
        R_GV: begin
          if (m_grcg_mode[7]) begin
            for (p = 0; p < 4; p = p + 1)
              if (!m_grcg_mode[p]) begin
                kk = gv_key(gvram_access_page, 2'(p), a[14:0]);
                if (m_grcg_mode[6]) begin
                  if (m_gv.exists(kk)) m_gv[kk] = (m_gv[kk] & ~v) | (m_tile[p] & v);
                  else if (v == 8'hFF) m_gv[kk] = m_tile[p];
                end else begin
                  m_gv[kk] = m_tile[p];
                end
              end
          end else begin
            kk = gv_key(gvram_access_page, gv_plane(a), a[14:0]);
            m_gv[kk] = v;
          end
        end
        R_PACK: begin kk = pv_key(a); m_pv[kk] = v; end
        R_APER: if (m_vram_en) begin kk = pv_key(a); m_pv[kk] = v; end
        R_PREG: begin
          case (a[14:0])
            15'h0004: m_bank_a = v[5:0];
            15'h0006: m_bank_b = v[5:0];
            15'h0102: m_vram_en = v[0];
            default: ;
          endcase
        end
        default: ;
      endcase
    end
  endtask

  // ==== CHECKS ====
  integer errors = 0;
  integer n_loads = 0, n_stores = 0, n_bytes_checked = 0, n_learned = 0, n_lines = 0;
  integer n_gdc_rd = 0, n_gdc_wr = 0, n_gdc_chk = 0, n_mode = 0;
  integer n_tcr = 0, n_rmw = 0, n_rmwmode = 0, n_split = 0;

  // Every response strobe the DUT gives, in order.
  integer resp_total = 0;
  reg [31:0] resp_ring [0:15];
  always @(posedge clk) begin
    if (cpu_resp_valid) begin
      resp_ring[resp_total % 16] = cpu_dout;
      resp_total = resp_total + 1;
    end
  end
  integer resp_expected = 0;

  task automatic fail(input string what);
    begin
      if (errors < 40) $display("FAIL %s", what);
      errors = errors + 1;
    end
  endtask

  // One bus beat, held until ready; a load's reference bytes are taken on its accept edge (the GVRAM, the text RAM
  // and the backend serve in accept order), then its words are waited for and checked.
  reg [31:0] beat_data [0:3];
  reg [7:0]  exp_b [0:15];
  bit        exp_known [0:15];
  bit        exp_learn [0:15];
  task automatic beat(input [31:0] a, input bit wr, input [31:0] d, input [3:0] be, input bit line,
                      input string kind);
    integer g, nwords, k, j;
    reg [31:0] dw;
    begin
      if (resp_total != resp_expected) begin
        $display("FAIL response count: %0d strobes where %0d were owed, before the access at %08x",
                 resp_total, resp_expected, a);
        errors = errors + 1;
        resp_expected = resp_total;
      end
      @(negedge clk);
      cpu_addr       = {a[31:2], 2'b00};
      cpu_din        = d;
      cpu_be         = line ? 4'hF : be;
      cpu_write      = wr;
      cpu_line_read  = line;
      cpu_burstcount = line ? 8'd4 : 8'd1;
      cpu_valid      = 1'b1;
      #1;
      g = 0;
      while (!cpu_ready && g < 4000) begin
        @(negedge clk);
        #1;
        g = g + 1;
      end
      if (!cpu_ready) begin
        $display("FAIL access %08x wr=%0d be=%b line=%0d never accepted", a, wr, be, line);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_write = 1'b0;
      cpu_line_read = 1'b0;
      cpu_burstcount = 8'd1;
      if (!wr) begin
        nwords = line ? 4 : 1;
        for (j = 0; j < nwords; j = j + 1)
          for (k = 0; k < 4; k = k + 1)
            if (line || be[k]) begin
              dw = (line ? {a[31:4], 4'h0} : {a[31:2], 2'b00}) + 32'(4 * j);
              m_read(dw + 32'(k), exp_b[4*j + k], exp_known[4*j + k], exp_learn[4*j + k]);
            end else begin
              exp_known[4*j + k] = 1'b0;
              exp_learn[4*j + k] = 1'b0;
            end
        g = 0;
        while ((resp_total < resp_expected + nwords) && g < 4000) begin
          @(negedge clk);
          g = g + 1;
        end
        if (resp_total < resp_expected + nwords) begin
          $display("FAIL load %08x line=%0d: %0d of %0d words answered", a, line,
                   resp_total - resp_expected, nwords);
          errors = errors + 1;
        end
        for (j = 0; j < nwords; j = j + 1) begin
          beat_data[j] = resp_ring[(resp_expected + j) % 16];
          dw = (line ? {a[31:4], 4'h0} : {a[31:2], 2'b00}) + 32'(4 * j);
          for (k = 0; k < 4; k = k + 1)
            if (exp_known[4*j + k]) begin
              n_bytes_checked = n_bytes_checked + 1;
              if (beat_data[j][8*k +: 8] !== exp_b[4*j + k])
                fail($sformatf("%s byte %08x: got %02x, reference %02x (region %0d grcg %02x page %0d bank %02x/%02x en %0d)",
                               kind, dw + 32'(k), beat_data[j][8*k +: 8], exp_b[4*j + k], cls(dw + 32'(k)),
                               m_grcg_mode, gvram_access_page, m_bank_a, m_bank_b, m_vram_en));
            end else if (exp_learn[4*j + k]) begin
              m_learn(dw + 32'(k), beat_data[j][8*k +: 8]);
              n_learned = n_learned + 1;
            end
        end
        resp_expected = resp_expected + nwords;
      end
    end
  endtask

  // An operand: size bytes at a, split at the dword boundary as z486 does.
  task automatic operand(input [31:0] a, input integer size, input bit wr, input [31:0] wval,
                         output [31:0] rval);
    integer k, nb, lane;
    reg [31:0] dw, d;
    reg [3:0]  be;
    integer done;
    begin
      rval = 32'd0;
      done = 0;
      if (((a & 32'd3) + 32'(size)) > 32'd4) n_split = n_split + 1;
      while (done < size) begin
        dw = {a[31:2] + 30'(((a & 32'd3) + 32'(done)) >> 2), 2'b00};
        lane = integer'((a + 32'(done)) & 32'd3);
        nb = (4 - lane < size - done) ? (4 - lane) : (size - done);
        be = 4'd0;
        d  = 32'd0;
        for (k = 0; k < nb; k = k + 1) begin
          be[lane + k] = 1'b1;
          d[8*(lane + k) +: 8] = wval[8*(done + k) +: 8];
        end
        beat(dw, wr, d, be, 1'b0, "load");
        if (wr) begin
          for (k = 0; k < nb; k = k + 1) m_write(dw + 32'(lane + k), d[8*(lane + k) +: 8]);
          n_stores = n_stores + 1;
        end else begin
          for (k = 0; k < nb; k = k + 1) rval[8*(done + k) +: 8] = beat_data[0][8*(lane + k) +: 8];
          n_loads = n_loads + 1;
        end
        done = done + nb;
      end
    end
  endtask

  task automatic line_fill(input [31:0] a);
    begin
      beat({a[31:4], 4'h0}, 1'b0, 32'd0, 4'hF, 1'b1, "line");
      n_lines = n_lines + 1;
    end
  endtask

  // Port writes, in the cycle after the previous access completed.
  task automatic grcg_port(input [7:0] port, input [7:0] v);
    begin
      grcg_addr = port;
      grcg_din  = v;
      grcg_we   = 1'b1;
      @(negedge clk);
      grcg_we   = 1'b0;
      if (port == 8'h7C) begin
        m_grcg_mode = v;
        m_tile_cnt  = 0;
      end else begin
        m_tile[m_tile_cnt] = v;
        m_tile_cnt = (m_tile_cnt + 1) & 3;
      end
      n_mode = n_mode + 1;
    end
  endtask

  // ==== THE GDC VISITOR ====
  reg gdc_on = 1'b0;
  initial begin : gdc_visitor
    integer g, k, kk;
    reg [31:0] exp_w;
    reg [3:0] exp_k;
    forever begin
      @(negedge clk);
      if (gdc_on && (rnd_env(64) == 0)) begin
        gdc_mem_write  = rnd_env(3) == 0;
        gdc_mem_page   = rnd_env(2) == 1;
        gdc_mem_plane  = 2'(rnd_env(4));
        gdc_mem_offset = {gv_off_pick(), 2'b00};
        gdc_mem_din    = env_rng;
        gdc_mem_be     = 4'(rnd_env(15) + 1);
        gdc_mem_valid  = 1'b1;
        g = 0;
        #2;
        while (!gdc_mem_ready && g < 4000) begin @(negedge clk); #2; g = g + 1; end
        if (!gdc_mem_ready) fail("GDC visit never accepted");
        // Ready in this cycle: the visit is accepted on the next edge, ordered there against the CPU's accesses.
        exp_k = 4'd0;
        for (k = 0; k < 4; k = k + 1)
          if (gdc_mem_be[k]) begin
            kk = gv_key(gdc_mem_page, gdc_mem_plane, gdc_mem_offset + 15'(k));
            if (gdc_mem_write) m_gv[kk] = gdc_mem_din[8*k +: 8];
            else if (m_gv.exists(kk)) begin exp_w[8*k +: 8] = m_gv[kk]; exp_k[k] = 1'b1; end
          end
        @(negedge clk);
        gdc_mem_valid = 1'b0;
        if (gdc_mem_write) n_gdc_wr = n_gdc_wr + 1;
        else begin
          g = 0;
          while (!gdc_mem_resp && g < 4000) begin @(negedge clk); g = g + 1; end
          if (!gdc_mem_resp) fail("GDC load never answered");
          for (k = 0; k < 4; k = k + 1)
            if (exp_k[k]) begin
              n_gdc_chk = n_gdc_chk + 1;
              if (gdc_mem_rdata[8*k +: 8] !== exp_w[8*k +: 8])
                fail($sformatf("GDC load page %0d plane %0d off %04x lane %0d: got %02x, reference %02x",
                               gdc_mem_page, gdc_mem_plane, gdc_mem_offset, k,
                               gdc_mem_rdata[8*k +: 8], exp_w[8*k +: 8]));
            end
          n_gdc_rd = n_gdc_rd + 1;
        end
      end
    end
  end
  reg [31:0] env2 = 32'h5151_7171;
  function automatic integer rnd_env(input integer n);
    begin
      env2 = xs(env2);
      rnd_env = (n <= 1) ? 0 : integer'(env2 % 32'(n));
    end
  endfunction

  // ==== STIMULUS ====
  // Dword offsets inside a 32 KiB window that collide often and reach both ends.
  localparam integer NOFF = 10;
  reg [14:0] off_pool [0:NOFF-1];
  initial begin
    off_pool[0] = 15'h0000; off_pool[1] = 15'h0004; off_pool[2] = 15'h0010; off_pool[3] = 15'h0100;
    off_pool[4] = 15'h1234; off_pool[5] = 15'h3FFC; off_pool[6] = 15'h4000; off_pool[7] = 15'h7FF0;
    off_pool[8] = 15'h7FF8; off_pool[9] = 15'h7FFC;
  end
  function automatic [12:0] gv_off_pick();
    gv_off_pick = off_pool[rnd_env(NOFF)][14:2];
  endfunction

  localparam integer NBASE = 24;
  reg [31:0] base_pool [0:NBASE-1];
  integer phase = 0;
  function automatic [31:0] pick_base();
    integer r;
    reg [31:0] b;
    begin
      r = rnd(100);
      if (r < 6)       b = 32'h0001_0000 + 32'(rnd(4) * 16);                       // guest RAM
      else if (r < 14) b = 32'h000A_0000 + 32'(rnd(4) * 16);                       // text code
      else if (r < 18) b = 32'h000A_1FF8 + 32'(rnd(2) * 8);                        // code/attribute edge
      else if (r < 24) b = 32'h000A_2000 + 32'(rnd(4) * 16);                       // attributes
      else if (r < 28) b = 32'h000A_3FE0 + 32'(rnd(4) * 8);                        // memory switches, CG edge
      else if (r < 34) b = 32'h000A_4000 + 32'(rnd(8) * 4);                        // CG window
      else if (r < 36) b = 32'h000A_4FF8;                                          // CG end, open bus
      else if (r < 39) b = 32'h000A_5000 + 32'(rnd(2)) * 32'h1000;                   // open bus
      else if (r < 41) b = 32'h000C_0000 + 32'(rnd(3) * 32'h8000);                 // option-ROM hole
      else if (r < 44) b = (rnd(2) == 0) ? 32'h000C_C000 : 32'h000E_8000 + 32'(rnd(3) * 32'h8000); // ROM
      else if (r < 50 && phase >= 3) b = (rnd(2) == 0) ? 32'h000E_0000 + 32'(rnd(4) * 4)
                                                        : 32'h000E_0100 + 32'(rnd(2) * 4);       // PEGC registers
      else if (r < 54 && phase >= 3) b = 32'h00F0_0000 + 32'(rnd(4) * 32'h8000) + {17'd0, off_pool[rnd(NOFF)]}; // aperture
      else begin                                                                   // the plane / bank windows
        case (rnd(4))
          0: b = 32'h000A_8000;
          1: b = 32'h000B_0000;
          2: b = 32'h000B_8000;
          default: b = 32'h000E_0000;
        endcase
        b = b + {17'd0, off_pool[rnd(NOFF)]};
      end
      pick_base = b;
    end
  endfunction

  function automatic bit line_ok(input [31:0] a);
    integer c;
    begin
      c = cls({a[31:4], 4'h0});
      line_ok = !(c == R_PREG) && !((c == R_GV) && m_grcg_mode[7]);
    end
  endfunction

  task automatic random_op();
    integer r, size;
    reg [31:0] a, v, w;
    begin
      r = rnd(100);
      if (phase != 2 && r < 8) begin
        // GRCG mode: off, TDW/compare, RMW, every plane mask (bits 5-4 stay clear)
        case (rnd(4))
          0: grcg_port(8'h7C, 8'h00);
          1: grcg_port(8'h7C, 8'h80 | 8'(rnd(16)));
          default: grcg_port(8'h7C, 8'hC0 | 8'(rnd(16)));
        endcase
        return;
      end
      if (phase != 2 && r < 16) begin
        grcg_port(8'h7E, 8'(rnd(256)));
        return;
      end
      if (r < 20) begin
        gvram_access_page = !gvram_access_page;
        n_mode = n_mode + 1;
        return;
      end
      if (r < 22) begin
        // An OUT 0x68 reaches the CRTC only after its I/O hold, 823 ns in Xe10 timing
        // (src/pc9821/core/pc9821_iobus.sv:227 `IO_NS_SLOW_W  = 16'((SYS_CLOCK_HZ * 64'd823`), which outlasts a
        // posted text store's byte walk; in Fast timing that store is not posted. So the flip waits for the walk.
        while (dut.u_window.state != 4'd0) @(negedge clk);
        mode1_bit6 = !mode1_bit6;
        n_mode = n_mode + 1;
        return;
      end
      if (phase >= 3 && r < 26) begin
        // A bank or aperture register store, then straight on.
        case (rnd(3))
          0: operand(32'h000E_0004, 1, 1'b1, 32'(rnd(64)), v);
          1: operand(32'h000E_0006, 1, 1'b1, 32'(rnd(64)), v);
          default: operand(32'h000E_0102, 1, 1'b1, 32'(rnd(2)), v);
        endcase
        return;
      end
      a = pick_base() + 32'(rnd(8));
      size = (rnd(3) == 0) ? 1 : ((rnd(2) == 0) ? 2 : 4);
      if (phase == 2 && ((cls(a) == R_GV) || (cls(a + 32'(size) - 1) == R_GV)) && m_grcg_mode[7]) begin
        // The 8-colour leg keeps the GRCG off (its 0xE0000 behaviour is not measured).
        return;
      end
      // 0xE0100 bit 0 is the plane mode, which is not built: never set it.
      if ((a <= 32'h000E_0100) && (a + 32'(size) > 32'h000E_0100) && pegc_256) a = a + 32'd1;
      r = rnd(100);
      w = rng;
      if (r < 40) begin
        operand(a, size, 1'b0, 32'd0, v);
      end else if (r < 75) begin
        operand(a, size, 1'b1, w, v);
      end else if (r < 92) begin
        // load then store the same operand: `or [mem],al` / `xchg`
        operand(a, size, 1'b0, 32'd0, v);
        operand(a, size, 1'b1, v ^ w, v);
        n_rmw = n_rmw + 1;
      end else if (line_ok(a)) begin
        line_fill(a);
      end
      if (m_grcg_mode[7] && !m_grcg_mode[6]) n_tcr = n_tcr + 1;
      if (m_grcg_mode[7] &&  m_grcg_mode[6]) n_rmwmode = n_rmwmode + 1;
      repeat (rnd(3)) @(negedge clk);
    end
  endtask

  // Seed the plane pool through the plain window so the compare read has every plane's byte.
  task automatic seed_planes();
    integer pg, p, o, k;
    reg [31:0] v;
    reg [31:0] wbase [0:3];
    begin
      wbase[0] = 32'h000A_8000; wbase[1] = 32'h000B_0000; wbase[2] = 32'h000B_8000; wbase[3] = 32'h000E_0000;
      grcg_port(8'h7C, 8'h00);
      for (pg = 0; pg < 2; pg = pg + 1) begin
        gvram_access_page = pg[0];
        for (p = 0; p < 4; p = p + 1)
          for (o = 0; o < NOFF; o = o + 1)
            for (k = 0; k < 8; k = k + 4)
              if ({17'd0, off_pool[o]} + 32'(k) < 32'h8000)
                operand(wbase[p] + {17'd0, off_pool[o]} + 32'(k), 4, 1'b1, rng ^ 32'(p * 977 + o), v);
      end
      gvram_access_page = 1'b0;
    end
  endtask

  // Every pool byte of both pages and all four planes, read back plainly at the end.
  task automatic sweep_planes();
    integer pg, p, o;
    reg [31:0] v;
    reg [31:0] wbase [0:3];
    begin
      wbase[0] = 32'h000A_8000; wbase[1] = 32'h000B_0000; wbase[2] = 32'h000B_8000; wbase[3] = 32'h000E_0000;
      repeat (20) @(negedge clk);
      grcg_port(8'h7C, 8'h00);
      for (pg = 0; pg < 2; pg = pg + 1) begin
        gvram_access_page = pg[0];
        for (p = 0; p < 4; p = p + 1)
          for (o = 0; o < NOFF; o = o + 1)
            operand(wbase[p] + {17'd0, off_pool[o]}, 4, 1'b0, 32'd0, v);
      end
    end
  endtask

  task automatic send_word(input [26:0] addr, input [15:0] data);
    begin
      while (ioctl_wait) @(negedge clk);
      @(negedge clk);
      ioctl_addr = addr;
      ioctl_dout = data;
      ioctl_wr = 1;
      @(negedge clk);
      ioctl_wr = 0;
    end
  endtask

  integer i, ops_per_phase;
  reg [31:0] seed_arg;
  initial begin
    if ($value$plusargs("seed=%h", seed_arg)) rng = seed_arg;
    ops_per_phase = 2500;
    if ($value$plusargs("ops=%d", ops_per_phase)) ;
    for (i = 0; i < 4; i = i + 1) m_tile[i] = 8'h00;
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    ioctl_download = 1;
    send_word(27'd0, 16'hBEEF);
    send_word(27'h00F_FFFE, 16'hFFFF);
    repeat (2) @(posedge clk);
    ioctl_download = 0;
    repeat (8) @(posedge clk);
    if (!rom_ready || !cpu_run || load_error) fail("the pack load did not release the CPU");

    // Phases: 16 colours fast, 16 colours Xe10-timed, 8 colours, 256 colours fast, 256 colours Xe10-timed at 31 kHz.
    for (phase = 0; phase < 5; phase = phase + 1) begin
      @(negedge clk);
      case (phase)
        0: begin gvram_timing_xe10 = 0; mode2_16color = 1; pegc_256 = 0; end
        1: begin gvram_timing_xe10 = 1; gvram_gfx_scan_on = 1; mode2_16color = 1; pegc_256 = 0; end
        2: begin gvram_timing_xe10 = 0; gvram_gfx_scan_on = 0; mode2_16color = 0; pegc_256 = 0; end
        3: begin gvram_timing_xe10 = 0; mode2_16color = 1; pegc_256 = 1; end
        default: begin gvram_timing_xe10 = 1; gvram_gfx_scan_on = 1; gvram_crt31k = 1; mode2_16color = 1; pegc_256 = 1; end
      endcase
      repeat (4) @(negedge clk);
      if (phase == 2) grcg_port(8'h7C, 8'h00);
      if (phase == 0) seed_planes();
      gdc_on = 1'b1;
      for (i = 0; i < ops_per_phase; i = i + 1) random_op();
      gdc_on = 1'b0;
      repeat (200) @(negedge clk);
      $display("phase %0d: %0d loads, %0d stores, %0d lines, %0d bytes checked, %0d learned, %0d port/page/mode writes, %0d split operands, GDC %0d loads (%0d bytes checked) %0d stores",
               phase, n_loads, n_stores, n_lines, n_bytes_checked, n_learned, n_mode, n_split,
               n_gdc_rd, n_gdc_chk, n_gdc_wr);
    end
    pegc_256 = 0;
    mode2_16color = 1;
    gvram_timing_xe10 = 0;
    sweep_planes();
    repeat (50) @(negedge clk);
    if (resp_total != resp_expected) fail($sformatf("%0d response strobes where %0d were owed", resp_total, resp_expected));
    if (n_bytes_checked < 20000) fail($sformatf("only %0d bytes checked", n_bytes_checked));
    if (n_tcr < 100 || n_rmw < 100 || n_split < 100 || n_gdc_chk < 100 || n_lines < 50)
      fail($sformatf("coverage short: compare %0d, load-store %0d, split %0d, GDC bytes %0d, lines %0d",
                     n_tcr, n_rmw, n_split, n_gdc_chk, n_lines));

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_MMIO_FUZZ: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_MMIO_FUZZ: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_MMIO_FUZZ: TIMEOUT");
  end

endmodule
