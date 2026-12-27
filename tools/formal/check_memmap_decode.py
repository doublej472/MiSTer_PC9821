#!/usr/bin/env python3
"""check_memmap_decode.py -- prove the PC-9821 memory-address decode complete, by SAT over the REAL
pc9821_memory_subsystem and pc9821_memory_map text (pasted into a copy; every other submodule a
stub with free outputs) and the REAL z486 cache classifier (z486_cache_map_pkg and cache_unit's
map_class, under the parameters pc9821_system passes: Z486_PC98_MAP_PARAMS, RAM_BOUND_ENABLE 1).

Free: the 32-bit CPU address (and the pre-A20 address and A20 gate it comes from), the access
direction, and every mapping input - window 0, EMS, the F8000 bank and its shadow gate and dirty
bit, the D8000 bank and IDE gates, 0x043B's system space, the PEGC mode/plane/banks/VRAM enable,
the 16-colour mode, the sound board, the guest RAM size and the pack base. Register state is free
(no -seq). The reachable-state facts assumed - ems_state != 3, top_bank <= 9, win0_sel even,
win0_sel_moved == (win0_sel != 0x08) - are proven over the real iobus by
tools/formal/check_iobus_decode.py and tools/formal/check_win0_moved_inv.py; guest_ram_bytes and pack_base are
pc9821_system's size_code_bytes() values, pack_base >= guest_ram_bytes.

  ONE    a CPU access has exactly one responder: the text/CG window, GVRAM, the PEGC registers,
         the open bus, the mapper's backend request, or the mapper's local answer
  MAP    the responder (and its backend address, GVRAM plane/offset) is the one the PC-98/Xe10
         map gives (the table in SPEC below, each row cited; offsets from tools/images/pack_layout.py)
  CACHE  an address z486 classes CACHEABLE is served as plain guest RAM (identity backend address,
         below the guest RAM top), and the plain-RAM addresses classed uncached are exactly
         A0000-FFFFF, F00000-FFFFFF and (window 0 moved) 80000-9FFFF
  WRITE  a backend write lands in guest RAM or the hidden device RAM above the pack and the
         sound buffer (EMS page, BIOS-top shadow, PEGC VRAM); never in the firmware pack
  DMA    the DMA decode (dma_map + dma_cls_live) has exactly one route, a backend route is a
         valid mapper request, and below 16 MiB a DMA byte goes where a CPU byte at the same
         address goes (NP2kai mem/dmax86.c through i386c/cpumem.c's handler tables)

--selftest plants realistic decode bugs; each must make the proof FAIL.

  python3 tools/formal/check_memmap_decode.py [--selftest] [--keep DIR]
"""
import os
import re
import resource
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "images"))
import iobus_formal as F  # noqa: E402
import pack_layout as PL  # noqa: E402

REPO = F.REPO
SUBSYS = "src/pc9821/core/pc9821_memory_subsystem.sv"
MAP = "src/pc9821/core/pc9821_memory_map.sv"
SYSTEM = "src/pc9821/core/pc9821_system.sv"
CPKG = "src/z486/z486_cache_map_pkg.sv"
CUNIT = "src/z486/cache_unit.sv"
Z486_INC = "src/z486"

# pc9821_system's wiring the proof's environment rests on (checked textually).
SYSTEM_ANCHORS = [
    "`Z486_PC98_MAP_PARAMS,\n      .RAM_BOUND_ENABLE(1),",
    ".ram_cache_top(guest_ram_bytes), .win0_unmapped(win0_unmapped),",
    "wire win0_unmapped = win0_sel_moved;",
    ".cpu_addr({z_addr, 2'b00}), .cpu_din(z_dout),\n      .cpu_dout(mem_cpu_dout),",
    ".addr(z_addr), .be(z_be),",
    "wire [31:0] guest_ram_bytes = size_code_bytes(ram_size_sel);",
    "wire [31:0] pack_base       = size_code_bytes(pack_size_sel);",
    "localparam [31:0] SND_BUF_OFFSET = 32'h0010_0000;",
]
SIZES = [0x0010_0000, 0x0020_0000, 0x0040_0000, 0x0080_0000,
         0x0100_0000, 0x0200_0000, 0x0400_0000, 0x0600_0000]

MAP_PROBES = (
    "    output wire fv_local_open, output wire fv_wr_blocked,\n")
MAP_PROBE_ASSIGNS = (
    "  assign fv_local_open = local_open_bus;\n"
    "  assign fv_wr_blocked = fw_write_blocked;\n")


def size_set(sig):
    return "(" + " || ".join("(%s == 32'h%08X)" % (sig, s) for s in SIZES) + ")"


def bank(i):
    return PL.BANK_OFFSET[i]


SPEC = r"""
  // ---- check_memmap_decode.py (pasted into a copy; never in the tree) ----
  wire [31:0] fv_raw;   // free: the CPU's physical address before the A20 mask
  wire        fv_a20;   // free: the A20 gate
  wire  [1:0] fv_cls;
  wire        fv_cacheable;
  fv_z486_cls #(`Z486_PC98_MAP_PARAMS, .RAM_BOUND_ENABLE(1)) fv_u_cls (
      .raw(fv_raw), .post(cpu_addr), .win0_unmapped(win0_sel_moved),
      .ram_cache_top(guest_ram_bytes), .cls(fv_cls), .cacheable(fv_cacheable));

  always @* begin
    assume (cpu_addr == (fv_raw & (fv_a20 ? 32'hFFFF_FFFF : `Z486_PC98_A20_MASK_OFF)));
    assume (@GUEST_SET@);
    assume (@PACK_SET@);
    assume (pack_base >= guest_ram_bytes);
    assume (ems_state != 2'd3);
    assume (top_bank <= 4'd9);
    assume (!win0_sel[0]);
    assume (win0_sel_moved == (win0_sel != 8'h08));
    assume (cpu_run);
    assume (cpu_valid);
  end

  // The responders.
  wire fv_M    = !tram_select && !open_select && !cg_win_select && !gvram_select && !peg_reg_select;
  wire fv_mem  = fv_M && map_valid;
  wire fv_lob  = fv_M && fv_m_lob;
  wire fv_drop = fv_M && fv_m_wb;
  wire fv_loc  = fv_lob || fv_drop;
  wire fv_open = open_select || fv_lob;
  wire fv_disc = fv_open || fv_drop;       // a write that lands nowhere
  wire [6:0] fv_r = {tram_select, cg_win_select, gvram_select, peg_reg_select, open_select,
                     fv_mem, fv_loc};
  // ONE
  always @* assert ((fv_r != 7'd0) && ((fv_r & (fv_r - 7'd1)) == 7'd0));

  // MAP: the expected target of every address (E_ANY: no reference fixes it; ONE still holds).
  localparam [3:0] E_ANY = 0, E_RAM = 1, E_TRAM = 2, E_CGW = 3, E_GV = 4, E_PREG = 5, E_OPEN = 6,
                   E_ROM = 7, E_FWTOP = 8, E_EMS = 9, E_PACKED = 10, E_APER = 11;
  reg  [3:0] ex;
  reg [31:0] ex_addr;
  reg  [1:0] ex_plane;
  reg [31:0] lv;
  reg        lowv;
  wire       fv_shadow_rd = bios_ram_gate && top_shadow_en && fw_shadow_dirty && (top_bank == 4'd9);
  reg [31:0] fv_bank;
  always @* begin
    case (top_bank)
      4'd0: fv_bank = 32'h@B0@;   4'd1: fv_bank = 32'h@B1@;
      4'd2: fv_bank = 32'h@B2@;   4'd3: fv_bank = 32'h@B3@;
      4'd4: fv_bank = 32'h@B4@;   4'd5: fv_bank = 32'h@B5@;
      4'd6: fv_bank = 32'h@B6@;   4'd7: fv_bank = 32'h@B7@;
      4'd8: fv_bank = 32'h@BITF@;               // 0x043D ITF state: the ITF slot
      default: fv_bank = 32'h@BTOP@;            // 0x043D BIOS-top state: BANK7.BIN, the BIOS top
    endcase
  end
  always @* begin
    ex = E_ANY; ex_addr = 32'd0; ex_plane = 2'd0;
    // The first-MiB view: the first MiB itself; 0xFA0000-0xFFFFFF while 0x043B bit 2 is clear
    // (NP2kai i386c/cpumem.c memsys_rd8; docs/probes/KIT2-XE10-RISKY-43B.TXT); the BIOS alias
    // 0xFFFE8000-0xFFFFFFFF and, A20 masked, 0xFFEE8000-0xFFEFFFFF (MAME pc9821.cpp:686-687,
    // docs/probes/A20MAP-XE10.TXT).
    lowv = 1'b0; lv = cpu_addr;
    if (cpu_addr < 32'h0010_0000) lowv = 1'b1;
    else if (sys16m_en && (cpu_addr >= 32'h00FA_0000) && (cpu_addr <= 32'h00FF_FFFF)) begin
      lowv = 1'b1; lv = cpu_addr - 32'h00F0_0000;
    end else if ((cpu_addr >= 32'hFFFE_8000) ||
                 ((cpu_addr >= 32'hFFEE_8000) && (cpu_addr <= 32'hFFEF_FFFF))) begin
      lowv = 1'b1; lv = cpu_addr & 32'h000F_FFFF;
    end
    if (lowv) begin
      if (lv < 32'h0008_0000) begin ex = E_RAM; ex_addr = lv; end
      else if (lv < 32'h000A_0000) begin
        // Window 0 (0x0461): 0x08 identity; 0x0A plain RAM at 0xA0000 (docs/probes/DMAROUTE-XE10.TXT
        // W1/W2, docs/probes/WIN.TXT); pages below 8 read FF and drop stores
        // (docs/probes/KIT2-XE10-RISKY-461.TXT); other pages are unmeasured.
        if (!win0_sel_moved) begin ex = E_RAM; ex_addr = lv; end
        else if (win0_sel == 8'h0A) begin ex = E_RAM; ex_addr = lv + 32'h0002_0000; end
        else if (win0_sel < 8'h08) ex = E_OPEN;
      end
      else if (lv < 32'h000A_4000) ex = E_TRAM;
      else if (lv < 32'h000A_5000) ex = E_CGW;
      // 0xA5000-0xA7FFF: docs/probes/VRAM.TXT, VRAM2.TXT; NP2kai mem/memtram.c.
      else if (lv < 32'h000A_8000) ex = E_OPEN;
      else if (lv < 32'h000C_0000) begin
        if (pegc_256) begin
          // NP2kai i386c/cpumem.c memvga handlers: packed banks A/B at 0xA8000/0xB0000
          // (mem/memvga.c `(mio1[p*2] & 15) << 15`), memnc at 0xB8000 and in plane mode.
          if ((lv < 32'h000B_8000) && !pegc_plane_mode) begin
            ex = E_PACKED;
            ex_addr = peg_base + {13'd0, (lv < 32'h000B_0000) ? pegc_bank_a : pegc_bank_b, lv[14:0]};
          end else ex = E_OPEN;
        end else if (lv < 32'h000B_0000) begin ex = E_GV; ex_plane = 2'd0; end
        else if (ems_state == 2'd0) begin ex = E_GV; ex_plane = (lv < 32'h000B_8000) ? 2'd1 : 2'd2; end
        // EMS page (0x043F 0x22, docs/probes/EMS.TXT) and unmapped (other 0x2x from the page).
        else if (ems_state == 2'd1) begin ex = E_EMS; ex_addr = ems_page_base + (lv - 32'h000B_0000); end
        else ex = E_OPEN;
      end
      // 0xC0000-0xD7FFF absent but for the sound board's ROM at 0xCC000 (docs/probes/SHADOW.TXT).
      else if (lv < 32'h000C_C000) ex = E_OPEN;
      else if (lv < 32'h000D_0000) begin
        ex = E_ROM;
        ex_addr = pack_base + (sound_spb ? 32'h@SPEAK@ : 32'h@SOUND@) + (lv - 32'h000C_C000);
      end
      else if (lv < 32'h000D_8000) ex = E_OPEN;
      else if (lv < 32'h000D_C000) begin
        // 0x063C bit 0 set: BANK0 16 KiB halves at 0xD8000-0xDBFFF (docs/probes/D8BANK-XE10.TXT).
        if (ide_rom_enable && d8_bank[0]) begin
          ex = E_ROM;
          ex_addr = pack_base + 32'h@B0@ + (d8_bank[1] ? 32'h4000 : 32'h0) + (lv - 32'h000D_8000);
        end
        // 0xDA000-0xDBFFF: IDE work RAM behind 0x1E8E (docs/probes/SHADOWW.TXT).
        else if (lv >= 32'h000D_A000) begin
          if (ide_ram_gate) begin ex = E_RAM; ex_addr = lv; end
          else ex = E_OPEN;
        end
        else if (ide_rom_enable) begin ex = E_ROM; ex_addr = pack_base + 32'h@B3@ + (lv - 32'h000D_8000); end
        // 0x053D bit 4 clear: FF, no store (docs/probes/LNX-XE10-D8RAM.TXT).
        else ex = E_OPEN;
      end
      // 0xDC000-0xDFFFF: docs/probes/SHADOW.TXT, XE10CFG-XE10-CFGWR.TXT.
      else if (lv < 32'h000E_0000) ex = E_OPEN;
      else if (lv < 32'h000E_8000) begin
        // 256 colours: the PEGC register file (NP2kai memvgaio); 16 colours: plane E;
        // digital: FF (docs/probes/DMAROUTE-XE10.TXT P4, VRAM2.TXT).
        if (pegc_256) ex = E_PREG;
        else if (mode2_16color) begin ex = E_GV; ex_plane = 2'd3; end
        else ex = E_OPEN;
      end
      else if (lv < 32'h000F_8000) begin ex = E_ROM; ex_addr = pack_base + 32'h@BIOS@ + (lv - 32'h000E_8000); end
      else begin ex = E_FWTOP; ex_addr = lv - 32'h000F_8000; end
    end else begin
      // PEGC extended VRAM: 0xF00000 under 0x043B, 0xFFF00000 always (qemu pegc_post/pegc_high,
      // NP2kai memvgaf/memp_read8); gated by 0xE0102 (NP2kai mem/memvga.c memvgaf_rd8).
      if (((cpu_addr >= 32'hFFF0_0000) && (cpu_addr <= 32'hFFF7_FFFF)) ||
          (sys16m_en && (cpu_addr >= 32'h00F0_0000) && (cpu_addr <= 32'h00F7_FFFF))) begin
        ex = E_APER; ex_addr = peg_base + {13'd0, cpu_addr[18:0]};
      end
      else if (sys16m_en && (cpu_addr >= 32'h00F8_0000) && (cpu_addr <= 32'h00F9_FFFF)) ex = E_OPEN;
      else if (cpu_addr < guest_ram_bytes) begin ex = E_RAM; ex_addr = cpu_addr; end
      else ex = E_OPEN;
    end
  end

  always @* begin
    case (ex)
      E_RAM:    assert (fv_mem && (map_addr == ex_addr));
      E_TRAM:   assert (tram_select);
      E_CGW:    assert (cg_win_select);
      E_GV:     assert (gvram_select && (map_gvram_plane == ex_plane) &&
                        (map_gvram_offset == cpu_addr[14:0]));
      E_PREG:   assert (peg_reg_select);
      E_OPEN:   assert (cpu_write ? fv_disc : fv_open);
      E_ROM:    assert (cpu_write ? fv_disc : (fv_mem && (map_addr == ex_addr)));
      E_FWTOP:  assert (cpu_write ? (bios_ram_gate ? (fv_mem && (map_addr == fw_shadow_base + ex_addr))
                                                   : fv_disc)
                                  : (fv_mem && (map_addr == (fv_shadow_rd ? fw_shadow_base + ex_addr
                                                                          : pack_base + fv_bank + ex_addr))));
      E_EMS:    assert (fv_mem && (map_addr == ex_addr));
      E_PACKED: assert (fv_mem && (map_addr == ex_addr));
      E_APER:   assert (pegc_vram_en ? (fv_mem && (map_addr == ex_addr))
                                     : (cpu_write ? fv_disc : fv_open));
      default: ;
    endcase
  end

  // CACHE
  wire fv_plain = fv_mem && (map_addr == cpu_addr) && (cpu_addr < guest_ram_bytes);
  wire fv_dev_span = ((cpu_addr >= 32'h000A_0000) && (cpu_addr <= 32'h000F_FFFF)) ||
                     ((cpu_addr >= 32'h00F0_0000) && (cpu_addr <= 32'h00FF_FFFF)) ||
                     (win0_sel_moved && (cpu_addr >= 32'h0008_0000) && (cpu_addr <= 32'h0009_FFFF));
  always @* if (fv_cacheable) assert (fv_plain);
  always @* if (fv_plain) assert (!fv_cacheable == fv_dev_span);

  // WRITE: guest RAM, or the device RAM above the pack (PACK_BYTES) and the sound buffer
  // (pc9821_system SND_BUF_OFFSET, 256 KiB) inside the 2 MiB reserve.
  wire [31:0] fv_dev_lo = pack_base + 32'h0014_0000;
  wire [31:0] fv_dev_hi = pack_base + 32'h0020_0000;
  always @* if (fv_mem && cpu_write)
    assert ((map_addr < guest_ram_bytes) || ((map_addr >= fv_dev_lo) && (map_addr < fv_dev_hi)));

  // DMA
  wire [4:0] fv_dr = {dma_cls_live[0], dma_cls_live[5], dma_cls_live[1], dma_cls_live[2], dma_cls_live[3]};
  wire       fv_dbe = (fv_dr == 5'd0);
  always @* assert ((fv_dr & (fv_dr - 5'd1)) == 5'd0);
  always @* if (fv_dbe) assert (dma_map_mv);
  always @* if (fv_dbe && dma_load_write)
    assert ((dma_map_addr < guest_ram_bytes) || ((dma_map_addr >= fv_dev_lo) && (dma_map_addr < fv_dev_hi)));
  always @* if ((dma_addr_nx == cpu_addr) && (dma_addr_nx[31:24] == 8'd0) &&
                (dma_load_write == cpu_write)) begin
    assert (dma_cls_live[0] == tram_select);
    assert (dma_cls_live[5] == cg_win_select);
    assert (dma_cls_live[1] == gvram_select);
    assert (!gvram_select || (dma_map_plane == map_gvram_plane));
    assert ((dma_cls_live[2] && !dma_cls_live[3]) == peg_reg_select);
    assert (dma_cls_live[3] == (cpu_write ? fv_disc : fv_open));
    assert (fv_dbe == fv_mem);
    assert (!fv_dbe || (dma_map_addr == map_addr));
  end
"""


def spec_text():
    s = SPEC
    subs = {"@GUEST_SET@": size_set("guest_ram_bytes"), "@PACK_SET@": size_set("pack_base"),
            "@SOUND@": "%08X" % PL.SOUND_OFFSET, "@SPEAK@": "%08X" % PL.SPEAK_OFFSET,
            "@BITF@": "%08X" % PL.BANK_OFFSET[PL.ITF_BANK], "@BTOP@": "%08X" % 0x20000,
            "@BIOS@": "%08X" % 0x10000}
    for i in range(8):
        subs["@B%d@" % i] = "%08X" % PL.BANK_OFFSET[i]
    for k, v in subs.items():
        s = s.replace(k, v)
    # pack_layout: the F8000 BIOS-top bank and E8000 BIOS lower are the BIOS.ROM extracts.
    bios = dict(PL.EXTRACTS)["BIOS.ROM"]
    if bios != ((0x10000, 0x10000), (0x20000, 0x8000)):
        sys.exit("pack_layout BIOS.ROM extract moved: %r" % (bios,))
    return s


def cache_pkg_text():
    """z486_cache_map_pkg with its enum type erased to logic [1:0] (yosys 0.66 resolves neither
    an enum-typed function result nor an enum constant inside a package function): the constants
    are substituted by their values outside the typedef, which is value-identical."""
    s = open(os.path.join(REPO, CPKG)).read()
    s = (s.replace("function automatic z486_cache_class_t", "function automatic logic [1:0]")
          .replace("z486_cache_class_t cls;", "logic [1:0] cls;")
          .replace("z486_cache_class_t'(", "("))
    enums = re.findall(r"(Z486_\w+)\s*=\s*(2'd\d)", s)
    parts = re.split(r"(typedef enum[^{]*\{.*?\}\s*\w+;)", s, flags=re.S)
    out = []
    for i, p in enumerate(parts):
        if i % 2 == 0:
            for n, v in enums:
                p = re.sub(r"\b%s\b" % n, v, p)
        out.append(p)
    s = "".join(out)
    return s


def classifier_text(plants=()):
    """cache_unit's own classification lines (TEMPLATE, no_alloc_bound_eff, map_class,
    dcache_req_class, dcache_req_is_uncached), extracted from the vendored text into a module."""
    src = open(os.path.join(REPO, CUNIT)).read()
    for a, b in plants:
        src = F.replace_once(src, a, b, "classifier plant")
    pick = []
    for pat in (r"localparam bit TEMPLATE = .*?;",
                r"wire \[31:0\] no_alloc_bound_eff = .*?;",
                r"function automatic logic \[1:0\] map_class\(.*?endfunction",
                r"wire \[1:0\] dcache_req_class = .*?;",
                r"assign dcache_req_is_uncached = .*?;"):
        m = re.findall(pat, src, re.S)
        if len(m) != 1:
            sys.exit("cache_unit.sv: expected one match of %r, found %d" % (pat, len(m)))
        pick.append(m[0])
    body = "\n".join(pick)
    body = body.replace("= z486_classify_phys(", "= z486_cache_map_pkg::z486_classify_phys(")
    body = body.replace("Z486_CACHE_CACHEABLE", "2'd0")
    body = body.replace("dcache_req_phys_addr_raw", "raw").replace("dcache_req_phys_addr", "post")
    body = body.replace("assign dcache_req_is_uncached", "wire dcache_req_is_uncached")
    return ("module fv_z486_cls #(`Z486_MEMMAP_PARAMS) (input [31:0] raw, input [31:0] post,\n"
            "    input win0_unmapped, input [31:0] ram_cache_top, output [1:0] cls, output cacheable);\n"
            "  wire dcache_req_is_vga_mem = 1'b0;\n" + body + "\n"
            "  assign cls = dcache_req_class;\n  assign cacheable = !dcache_req_is_uncached;\n"
            "endmodule\n")


def subsystem_text(plants=()):
    s = open(os.path.join(REPO, SUBSYS)).read()
    for a, b in plants:
        s = F.replace_once(s, a, b, "plant")
    raw = s
    while "// synthesis translate_off" in s:
        a = s.index("// synthesis translate_off")
        s = s[:a] + s[s.index("// synthesis translate_on", a) + len("// synthesis translate_on"):]
    s = F.replace_once(s, "  pc9821_memory_map dma_map (",
                       "  wire fv_m_lob, fv_m_wb;\n  pc9821_memory_map dma_map (", "dma_map")
    s = F.replace_once(s, "  pc9821_memory_map mapper (",
                       "  pc9821_memory_map mapper (\n      .fv_local_open(fv_m_lob), .fv_wr_blocked(fv_m_wb),",
                       "mapper")
    k = s.rindex("endmodule")
    s = s[:k] + spec_text() + s[k:]
    return raw, s


def map_text(plants=()):
    s = open(os.path.join(REPO, MAP)).read()
    for a, b in plants:
        s = F.replace_once(s, a, b, "map plant")
    s = F.replace_once(s, "module pc9821_memory_map (\n", "module pc9821_memory_map (\n" + MAP_PROBES,
                       "map header")
    k = s.rindex("endmodule")
    return s[:k] + MAP_PROBE_ASSIGNS + s[k:]


def check_system():
    sysv = open(os.path.join(REPO, SYSTEM)).read()
    return [a for a in SYSTEM_ANCHORS if a not in sysv]


SCRIPT = ("read_verilog -sv -formal pkg.sv; read_verilog -sv -formal -I{inc} top.sv; "
          "hierarchy -top pc9821_memory_subsystem -chparam SYS_CLOCK_HZ 50000000; proc -norom; chformal -lower; flatten; memory; "
          "opt_clean; setundef -undriven -expose; opt -fast; async2sync; "
          "sat -seq 1 -prove-asserts -set-assumes -verify -show cpu_addr,cpu_write,fv_raw,fv_a20,"
          "sys16m_en,win0_sel,ems_state,top_bank,d8_bank,ide_rom_enable,ide_ram_gate,"
          "bios_ram_gate,top_shadow_en,pegc_256,mode2_16color,sound_spb,guest_ram_bytes,"
          "pack_base,dma_addr_nx,dma_load_write,map_addr,map_valid")


def prove(subsys_plants=(), map_plants=(), cls_plants=(), keep=None):
    raw, sub = subsystem_text(subsys_plants)
    defs = F.module_defs()
    stub = "".join(F.port_stub(defs[n], n) for n in F.instantiated(raw, defs)
                   if n != "pc9821_memory_map")
    text = ('`include "z486_memmap.svh"\n`include "z486_pc98_preset.svh"\n' +
            classifier_text(cls_plants) + sub + "\n" + map_text(map_plants) + "\n" + stub)
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        d = keep or tmp
        os.makedirs(d, exist_ok=True)
        open(os.path.join(d, "top.sv"), "w").write(text)
        open(os.path.join(d, "pkg.sv"), "w").write(cache_pkg_text())
        r = subprocess.run(["yosys", "-p", SCRIPT.format(inc=os.path.join(REPO, Z486_INC))],
                           cwd=d, capture_output=True, text=True)
    log = r.stdout + r.stderr
    if r.returncode and "proof did fail" not in log:
        sys.exit("yosys did not reach the proof:\n" + log[-4000:])
    return r.returncode == 0, log


# Realistic decode bugs (each anchor occurs once in its file).
PLANTS = [
    ("sound ROM window widened to 0xC8000",
     {"map": [("first && (a[19:16] == 4'hC) && a[15] && a[14],",
               "first && (a[19:16] == 4'hC) && a[15],")]}),
    ("text window reached through a moved window 0",
     {"sub": [("wire tram_window = !win0_moved && !(|route_addr[31:20])",
               "wire tram_window = !(|route_addr[31:20])")]}),
    ("open bus not excluded from the PEGC aperture",
     {"sub": [("  wire open_select = !cg_win_select && !peg_window &&",
               "  wire open_select = !cg_win_select &&")]}),
    ("BIOS high alias one 32 KiB block too wide",
     {"sub": [("(cpu_addr[19:15] >= 5'b11101)", "(cpu_addr[19:15] >= 5'b11100)")]}),
    ("sound ROM store reaches the pack",
     {"map": [("(bios_lower || ide_rom_window || d8_alt_window || sound_rom_window) && cpu_write",
               "(bios_lower || ide_rom_window || d8_alt_window) && cpu_write")]}),
    ("EMS page off by its half bit",
     {"map": [("{3'b010, gvram_low[15], ~gvram_low[15], gvram_low[14:0]}",
               "{3'b010, gvram_low[15], gvram_low[15], gvram_low[14:0]}")]}),
    ("z486 no-allocate bound ignores the guest RAM top",
     {"cls": [("wire [31:0] no_alloc_bound_eff = (RAM_BOUND_ENABLE && (ram_cache_top < NO_ALLOC_BOUND))",
               "wire [31:0] no_alloc_bound_eff = (1'b0 && (ram_cache_top < NO_ALLOC_BOUND))")]}),
    ("F8000 shadow read ignores the BIOS-top bank",
     {"map": [("wire   fw_bios_top_visible = (top_bank == 4'd9);",
               "wire   fw_bios_top_visible = 1'b1;")]}),
    ("DMA text window reached through a moved window 0",
     {"sub": [("wire dma_tram_win   = !dma_w0 && ", "wire dma_tram_win   = ")]}),
    ("DMA system-space hole dropped",
     {"sub": [("(dma_map_absent || dma_map_pegc_nc || dma_map_e_nc || dma_map_ems_ob || dma_s16_hole ||",
               "(dma_map_absent || dma_map_pegc_nc || dma_map_e_nc || dma_map_ems_ob ||")]}),
    ("z486 window-0 class ignores its runtime select",
     {"cls": [("WIN0_ENABLE && win0_on, WIN0_CLASS", "WIN0_ENABLE, WIN0_CLASS")]}),
    ("system-space hole dropped",
     {"sub": [("(map_absent_area || map_pegc_nc || map_e_plane_nc || map_ems_open_bus || sys16m_hole ||",
               "(map_absent_area || map_pegc_nc || map_e_plane_nc || map_ems_open_bus ||")]}),
]


def run(plant=None, keep=None):
    p = plant or {}
    return prove(p.get("sub", ()), p.get("map", ()), p.get("cls", ()), keep)


def main():
    keep = None
    if "--keep" in sys.argv:
        keep = os.path.abspath(sys.argv[sys.argv.index("--keep") + 1])
    bad = 0
    miss = check_system()
    for a in miss:
        print("FAIL: pc9821_system no longer carries %r" % a)
    bad += len(miss)
    t0 = time.time()
    ok, log = run(keep=keep)
    print("memory decode (ONE, MAP, CACHE, WRITE, DMA) over every 32-bit address and map state: "
          "%s (%.0f s, peak %.2f GB)" % ("PROVEN" if ok else "FAILED", time.time() - t0,
                                        resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1e6))
    if not ok:
        bad += 1
        i = log.find("Signal Name")
        print(log[max(0, i - 2000):i + 4000] if i >= 0 else log[-4000:])
    if "--selftest" in sys.argv:
        for name, plant in PLANTS:
            pok, plog = run(plant)
            caught = (not pok) and "proof did fail" in plog
            print("  plant (%s): %s" % (name, "caught" if caught else "NOT caught"))
            bad += 0 if caught else 1
        print("check_memmap_decode: selftest %s" % ("FAIL" if bad else "PASS"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
