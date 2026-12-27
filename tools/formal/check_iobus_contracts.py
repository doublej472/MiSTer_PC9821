#!/usr/bin/env python3
"""check_iobus_contracts.py -- the declared input ranges of the I/O bus and memory-map family,
proven against their producers, both sides read from the RTL text.

pc9821_memory_map declares (localparams beside its ports) what it accepts:
  TOP_BANK_MAX, EMS_STATE_MAX   the registers pc9821_iobus drives into top_bank and ems_state
  FW_SHADOW_LO_MAX   the highest low-20-bit value of fw_shadow_base (lo_fw adds 15 bits to it)
and asserts them (translate_off $fatal) with guest_ram_bytes a nonzero MiB multiple and a line
read never a write. win0_sel stays full range at the map (benches sweep every value for decode
exclusivity); the producer's even and moved facts are proven in R1 for tools/formal/check_memmap_decode.py
and asserted in the iobus. The map reads only bits 31:20 of pack_base, ems_page_base
and peg_base, so their low bits are ignored (full range); R3 proves the producers put the hidden
RAM where the map's address splices assume.

  R1  induction from reset over the REAL pc9821_iobus (tools/formal/iobus_formal.py): ems_state <=
      EMS_STATE_MAX, top_bank <= TOP_BANK_MAX, win0_sel even, win0_sel_moved == (win0_sel != 8)
  R2  the size table of pc9821_system (size_code_bytes) holds only nonzero MiB multiples, rising
      with the code, and the top level clamps the guest RAM code to the pack code, so pack_base >=
      guest_ram_bytes; PACK_BYTES is a MiB multiple
  R3  pc9821_memory_subsystem's three base expressions (pack_base + PACK_BYTES + offset) have the
      low 20 bits the map's address splices start at (lo_ems_page, lo_fw within FW_SHADOW_LO_MAX,
      peg_base[19] + d_addr[18:0]), and none carries into bit 20
  R4  every declared range has its assertion in the map, and the iobus asserts its two outputs'
      ranges and the 16-bit port address

pack_base >= guest_ram_bytes (the map's WRITE safety, tools/formal/check_memmap_decode.py) is proven on
the producer in R2; it has no simulation assertion because benches place the pack below the RAM
top (the finding recorded with the contracts).

  R5  pc9821_iobus declares SYS_CLOCK_MIN_HZ/SYS_CLOCK_MAX_HZ: the floor is the lowest clock at which
      the Xe10 hold (fastest IO_NS class, 1 + 2 + IO_XE10_CPU_CYC + 2 cycles) cannot underflow,
      the ceiling is build_profile.py's CLK_SYS_MAX_HZ, and at the ceiling the four-lane hold sum
      fits io_hold's 12 bits, every IO_NS_* constant its 16, IO_POST_5F its 12

--selftest plants violations on either side of each range; each must make a check FAIL.

  python3 tools/formal/check_iobus_contracts.py [--selftest]
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import iobus_formal as F  # noqa: E402

REPO = F.REPO
MAP = "src/pc9821/core/pc9821_memory_map.sv"
SUBSYS = "src/pc9821/core/pc9821_memory_subsystem.sv"
SYSTEM = "src/pc9821/core/pc9821_system.sv"
TOP = "z486_mister.sv"
MIB = 1 << 20


def read(rel):
    return open(os.path.join(REPO, rel)).read()


def localparam(text, name):
    m = re.search(r"localparam\s+(?:\[[^\]]*\]\s+)?%s\s*=\s*(\d+)'[dh]([0-9A-Fa-f_]+)" % name, text)
    if not m:
        sys.exit("pc9821_memory_map: no localparam %s" % name)
    base = 16 if "'h" in m.group(0) else 10
    return int(m.group(2).replace("_", ""), base)


def r1(mm, plants=()):
    top_max = localparam(mm, "TOP_BANK_MAX")
    ems_max = localparam(mm, "EMS_STATE_MAX")
    prop = ("\n  // ---- check_iobus_contracts.py R1 (pasted into a copy; never in the tree) ----\n"
            "  always @* if (!reset) begin\n"
            "    assert (ems_state <= 2'd%d);\n"
            "    assert (top_bank <= 4'd%d);\n"
            "    assert (!win0_sel[0]);\n"
            "    assert (win0_sel_moved == (win0_sel != 8'h08));\n"
            "  end\n" % (ems_max, top_max))
    return F.prove_property(prop, plants)


def size_table(system):
    body = system[system.index("function automatic [31:0] size_code_bytes"):]
    body = body[:body.index("endfunction")]
    rows = re.findall(r"3'd(\d):\s+size_code_bytes = 32'h([0-9A-Fa-f_]+);", body)
    if len(rows) != 8:
        sys.exit("pc9821_system: size_code_bytes has %d rows, expected 8" % len(rows))
    return [int(v.replace("_", ""), 16) for _, v in sorted(rows)]


def r2(system, top, subsys):
    errs = []
    t = size_table(system)
    if any(v == 0 or v % MIB for v in t):
        errs.append("size_code_bytes holds a value that is not a nonzero MiB multiple: %s" % t)
    if t != sorted(t):
        errs.append("size_code_bytes does not rise with the code: %s" % t)
    for a in ("if (!rom_ready) pack_size_sel <= ram_size_max;",
              "if (rst_glue || !rom_ready) ram_size_sel <= ram_size;",
              "wire [31:0] guest_ram_bytes = size_code_bytes(ram_size_sel);",
              "wire [31:0] pack_base       = size_code_bytes(pack_size_sel);"):
        if a not in system:
            errs.append("pc9821_system anchor missing: %r" % a)
    if not re.search(r"\(selected_ram_size > ram_size_max\)\s*\?\s*ram_size_max : selected_ram_size;", top):
        errs.append("z486_mister.sv: the guest RAM code is not clamped to ram_size_max")
    m = re.search(r"parameter \[26:0\] PACK_BYTES = 27'h([0-9A-Fa-f_]+)", subsys)
    if not m or int(m.group(1).replace("_", ""), 16) % MIB:
        errs.append("PACK_BYTES default is not a MiB multiple")
    return errs, t


def r3(mm, subsys, system):
    errs = []
    t = size_table(system)
    pb = int(re.search(r"parameter \[26:0\] PACK_BYTES = 27'h([0-9A-Fa-f_]+)", subsys).group(1)
             .replace("_", ""), 16)
    ems = re.search(r"lo_ems_page\s*=\s*\{3'b(\d+), gvram_low\[15\], ~gvram_low\[15\], "
                    r"gvram_low\[14:0\]\};", mm)
    if not ems:
        return ["pc9821_memory_map: lo_ems_page splice changed"]
    ems_first = (int(ems.group(1), 2) << 17) | (1 << 15)
    ems_last = (int(ems.group(1), 2) << 17) | (1 << 16) | 0x7FFF
    fw_max = localparam(mm, "FW_SHADOW_LO_MAX")
    want = {"ems_page_base": ems_first, "fw_shadow_base": None, "peg_base": 0x80000}
    for name, lo in want.items():
        m = re.search(r"wire \[31:0\] %s = pack_base \+ PACK_BYTES \+ 32'h([0-9A-Fa-f_]+);" % name,
                      subsys)
        if not m:
            errs.append("pc9821_memory_subsystem: no `%s = pack_base + PACK_BYTES + off`" % name)
            continue
        off = int(m.group(1).replace("_", ""), 16)
        if off >= MIB:
            errs.append("%s offset %#x reaches bit 20" % (name, off))
        for pbase in t:
            v = pbase + pb + off
            low = v & (MIB - 1)
            if name == "fw_shadow_base":
                if low > fw_max:
                    errs.append("fw_shadow_base low 20 bits %#x above FW_SHADOW_LO_MAX %#x" % (low, fw_max))
                    break
            elif low != lo:
                errs.append("%s low 20 bits %#x != the splice's %#x" % (name, low, lo))
                break
    if ems_last >= MIB or ems_last - ems_first != 0xFFFF:
        errs.append("lo_ems_page spans %#x..%#x, not a 64 KiB window" % (ems_first, ems_last))
    if "(fw_shadow_access ? fw_shadow_base[19:0] : bank_off) +\n                              {5'd0, fw_offset};" not in mm:
        errs.append("pc9821_memory_map: lo_fw is no longer base[19:0] + a 15-bit offset")
    elif fw_max + 0x7FFF >= MIB:
        errs.append("FW_SHADOW_LO_MAX + 0x7FFF reaches bit 20")
    if "{peg_hi, peg_base[19], d_addr[18:0]}" not in mm:
        errs.append("pc9821_memory_map: the PEGC backend splice changed")
    # bank_offset + the 15-bit window offset fits 20 bits
    bo = re.findall(r"4'd\d+: bank_offset = 20'h([0-9A-Fa-f]+);", mm)
    if not bo or max(int(v, 16) for v in bo) + 0x7FFF >= MIB:
        errs.append("bank_offset + 0x7FFF reaches bit 20")
    return errs


def r5(io, profile):
    errs = []
    lo = localparam_io(io, "SYS_CLOCK_MIN_HZ")
    hi = localparam_io(io, "SYS_CLOCK_MAX_HZ")
    ns = [int(n) for n in re.findall(r"localparam\s*\[15:0\]\s*IO_NS_\w+\s*=\s*16'\(\(SYS_CLOCK_HZ\s*\*\s*64'd(\d+)", io)]
    cpu = int(re.search(r"IO_XE10_CPU_CYC\s*=\s*16'd(\d+)", io).group(1))
    post = int(re.search(r"IO_POST_5F = 12'\(\(SYS_CLOCK_HZ \* 64'd(\d+)", io).group(1))
    if not ns:
        return ["no IO_NS_* class constants found"]
    floor = (1 + 2 + cpu + 2 - 1) * 10**9 // min(ns) + 1
    if lo < floor:
        errs.append("SYS_CLOCK_MIN_HZ %d is below the Xe10 hold floor %d" % (lo, floor))
    mx = int(re.search(r"^CLK_SYS_MAX_HZ = ([\d_]+)", profile, re.M).group(1).replace("_", ""))
    if hi != mx:
        errs.append("SYS_CLOCK_MAX_HZ %d differs from build_profile's CLK_SYS_MAX_HZ %d" % (hi, mx))
    cyc = lambda n: -(-hi * n // 10**9)
    if 4 * (cyc(max(ns)) - 1) + 3 > 4095:
        errs.append("the four-lane hold sum overflows io_hold's 12 bits at %d Hz" % hi)
    if max(cyc(n) for n in ns) > 0xFFFF or cyc(post) > 0xFFF:
        errs.append("an IO_NS_* or IO_POST_5F constant overflows its width at %d Hz" % hi)
    if "initial if (SYS_CLOCK_HZ < SYS_CLOCK_MIN_HZ || SYS_CLOCK_HZ > SYS_CLOCK_MAX_HZ)" not in io:
        errs.append("the SYS_CLOCK_HZ elaboration assertion is missing")
    return errs


def localparam_io(io, name):
    m = re.search(r"localparam\s+\[31:0\]\s+%s\s*=\s*32'd([\d_]+);" % name, io)
    if not m:
        sys.exit("pc9821_iobus: no localparam %s" % name)
    return int(m.group(1).replace("_", ""))


def r4(mm, io):
    errs = []
    code = mm[mm.index("// synthesis translate_off"):mm.index("// synthesis translate_on")]
    for frag in ("if (ems_state > EMS_STATE_MAX)", "if (top_bank > TOP_BANK_MAX)",
                 "fw_shadow_base[19:0] > FW_SHADOW_LO_MAX", "guest_ram_bytes[19:0]",
                 "cpu_valid && cpu_write && cpu_line_read"):
        if frag not in code:
            errs.append("pc9821_memory_map: assertion on %r missing" % frag)
    for frag in ("ems_state == 2'd3", "top_bank > 4'd9", "|cpu_addr[31:16]"):
        if frag not in io:
            errs.append("pc9821_iobus: assertion on %r missing" % frag)
    return errs


def run(mm, subsys, system, top, io, plants=(), profile=None):
    bad = []
    ok, log = r1(mm, plants)
    if not ok:
        bad.append("R1 " + log[-600:])
    e, _ = r2(system, top, subsys)
    bad += ["R2 " + x for x in e]
    bad += ["R3 " + x for x in r3(mm, subsys, system)]
    bad += ["R4 " + x for x in r4(mm, io)]
    bad += ["R5 " + x for x in r5(io, profile or read("build_profile.py"))]
    return bad


def main():
    mm, subsys, system, top, io = (read(p) for p in (MAP, SUBSYS, SYSTEM, TOP, F.IOBUS))
    bad = run(mm, subsys, system, top, io)
    for b in bad:
        print("FAIL " + b)
    print("check_iobus_contracts: %s" % ("FAIL" if bad else "PASS (R1 iobus registers, R2 size table, "
                                           "R3 hidden-RAM bases, R4 assertions present, R5 clock range)"))
    rc = 1 if bad else 0
    if "--selftest" in sys.argv:
        def sub(text, a, b):
            if text.count(a) != 1:
                sys.exit("selftest anchor %r found %d times" % (a, text.count(a)))
            return text.replace(a, b)
        plants = [
            ("an EMS write records state 3 (producer)", {"plants": [(
                "(ems_state == 2'd0)       ? 2'd0 : 2'd2) :", "(ems_state == 2'd0)       ? 2'd0 : 2'd3) :")]}),
            ("window 0 keeps bit 0 (producer)", {"plants": [(
                "wire [7:0] next_win0 = lane_wdata & 8'hFE;", "wire [7:0] next_win0 = lane_wdata;")]}),
            ("the map declares a smaller top bank (consumer)", {"mm": [(
                "TOP_BANK_MAX  = 4'd9;", "TOP_BANK_MAX  = 4'd8;")]}),
            ("the map declares EMS state 1 as the top (consumer)", {"mm": [(
                "EMS_STATE_MAX = 2'd2;", "EMS_STATE_MAX = 2'd1;")]}),
            ("a RAM size that is not a MiB multiple", {"system": [(
                "3'd2:    size_code_bytes = 32'h0040_0000;", "3'd2:    size_code_bytes = 32'h0040_0100;")]}),
            ("the RAM code is no longer clamped to the pack code", {"top": [(
                "? ram_size_max : selected_ram_size;", "? selected_ram_size : selected_ram_size;")]}),
            ("the EMS base offset moves", {"subsys": [(
                "pack_base + PACK_BYTES + 32'h0004_8000;", "pack_base + PACK_BYTES + 32'h0004_9000;")]}),
            ("the shadow base reaches bit 20", {"subsys": [(
                "pack_base + PACK_BYTES + 32'h0005_8000;", "pack_base + PACK_BYTES + 32'h0015_8000;")]}),
            ("the shadow cap rises past the carry limit", {"mm": [(
                "FW_SHADOW_LO_MAX = 20'hF8000;", "FW_SHADOW_LO_MAX = 20'hF8001;")]}),
            ("the PEGC base offset loses its alignment", {"subsys": [(
                "pack_base + PACK_BYTES + 32'h0008_0000;", "pack_base + PACK_BYTES + 32'h0008_0100;")]}),
            ("the clock floor drops below the Xe10 hold", {"io": [(
                "SYS_CLOCK_MIN_HZ = 32'd47_058_824;", "SYS_CLOCK_MIN_HZ = 32'd25_000_000;")]}),
            ("the clock ceiling passes the SDRAM table", {"io": [(
                "SYS_CLOCK_MAX_HZ = 32'd133_000_000;", "SYS_CLOCK_MAX_HZ = 32'd200_000_000;")]}),
            ("the clock ceiling is narrower than the profile's", {"io": [(
                "SYS_CLOCK_MAX_HZ = 32'd133_000_000;", "SYS_CLOCK_MAX_HZ = 32'd40_000_000;")]}),
            ("the top-bank assertion is dropped", {"mm": [(
                "if (top_bank > TOP_BANK_MAX)", "if (1'b0 && top_bank > TOP_BANK_MAX)")]}),
        ]
        for name, p in plants:
            m2, s2, y2, t2 = mm, subsys, system, top
            for a, b in p.get("mm", ()):
                m2 = sub(m2, a, b)
            for a, b in p.get("subsys", ()):
                s2 = sub(s2, a, b)
            for a, b in p.get("system", ()):
                y2 = sub(y2, a, b)
            for a, b in p.get("top", ()):
                t2 = sub(t2, a, b)
            io2 = io
            for a, b in p.get("io", ()):
                io2 = sub(io2, a, b)
            got = run(m2, s2, y2, t2, io2, p.get("plants", ()))
            print("  plant (%s): %s" % (name, "caught" if got else "NOT caught"))
            rc |= 0 if got else 1
        print("check_iobus_contracts: selftest %s" % ("FAIL" if rc else "PASS"))
    sys.exit(rc)


if __name__ == "__main__":
    main()
