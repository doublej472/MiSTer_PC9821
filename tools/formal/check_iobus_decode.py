#!/usr/bin/env python3
"""check_iobus_decode.py -- prove the PC-9821 I/O decode, over the REAL pc9821_iobus text (pasted
into a copy) with the REAL pc9821_device_select and pc9821_dmac and every other submodule a stub
with free outputs (tools/formal/iobus_formal.py's front end).

An I/O access of any width walks its byte lanes one port at a time (port_addr = {base_addr[15:2],
lane}; a lane the word-read termination answers is not presented at all), so the decode of one
16-bit port is the whole question; the proofs take port_addr free over all 65536 values.

Part S, induction from a reset (sat -tempinduct), the iobus state the decodes rest on:
  S1 ems_state != 3          S2 top_bank <= 9            S3 win0_sel[0] == 0
  S4 in S_BYTE and S_DEVWAIT the registered device selects (sel_q) are pc9821_device_select's
     answer for the presented port_addr (with sound_spb held, as pc9821_system latches it only
     while the CPU is held: `if (rst_glue || !cpu_run) board_spb <= sound_board_spb;`)
  (S1-S3 are the facts tools/formal/check_memmap_decode.py assumes.)

Part D, every port, all register state free (sat -seq 1, no reset), at every build parameter
combination (MPU_EN, SDRAM_PHASE_DYN, GAMEPORT_118, DBG_STATUS_PORT) and both sound boards:
  D1 at most one fabric responder: the device bus (dev_bus_cs), the 8237 (dma_port), a system
     register (a hit[] line some arm uses), the software-DIP pair (0x841E-0x8F1E, 0x8F1F)
  D2 a hit[] line no arm uses either marks an 8237 port (the 8237 answers it) or accepts a port
     with no state (0x0567, 0x0611): its read is 0xFF and its write lands nowhere
  D3 on the device bus at most one chip select, and gdc_cs is exactly "no other select"
  D4 the Xe10 port sweep (docs/probes/PORTS.TXT, BEGIN:PORTS, the shipped build: MPU_EN 1, the
     -86 board): every port the machine read as 0xFF reads 0xFF from every register state (bar
     STATEFUL, whose byte is stored state), and every port it read as another byte has a responder
  D5 documented absent ports have no responder and read 0xFF: 0x1480-0x1487 without the -118
     (docs/probes/XE10T-XE10-AUDIT.TXT B1480-B1487, JOY.TXT), 0xA462-0xA46E with the Speak Board
     (NP2kai cbus/boardspb.c binds no pcm86io port) and 0xA460 then reads 0xFF, 0xE0D0/0xE0D2
     without MPU_EN, 0x5FF0/0x5FF2 without SDRAM_PHASE_DYN, and 0x0EE0 reads 0xFF without
     DBG_STATUS_PORT (docs/probes/ATA.TXT `0EE0 FF`)

--selftest plants decode bugs; each must make a proof FAIL.

  python3 tools/formal/check_iobus_decode.py [--selftest]
"""
import itertools
import os
import re
import resource
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import iobus_formal as F  # noqa: E402

REPO = F.REPO
DEVSEL = "src/pc9821/core/pc9821_device_select.sv"
DMAC = "src/pc9821/core/pc9821_dmac.sv"
PORTS = "docs/probes/PORTS.TXT"
REAL = ("pc9821_device_select", "pc9821_dmac")
# PORTS.TXT FF ports whose byte is stored state, not a decode constant.
STATEFUL = {0x8A1E: "a software-DIP bank-A byte (the store's power-up image is 0xFF there)"}

DS_PORTS = ("pic_master_cs", "pic_slave_cs", "pit_cs", "interrupt_cs", "cal_cs", "kbd_cs",
            "ata_cs", "opna_cs", "pcm_cs", "gameport_cs", "mpu_cs", "sdph_cs", "dev_bus_cs",
            "gdc_cs")


def ds_inst(name, addr):
    conns = ", ".join(".%s(%s_%s)" % (p, name, p) for p in DS_PORTS)
    decl = "  wire " + ", ".join("%s_%s" % (name, p) for p in DS_PORTS) + ";\n"
    return decl + ("  pc9821_device_select #(.MPU_EN(MPU_EN), .SDRAM_PHASE_DYN(SDRAM_PHASE_DYN),\n"
                   "      .GAMEPORT_118(GAMEPORT_118)) %s (.addr(%s), .spb(sound_spb), %s);\n"
                   % (name, addr, conns))


def ports_capture():
    t = open(os.path.join(REPO, PORTS), "rb").read().decode("latin1")
    sec = t[t.index("BEGIN:PORTS") + len("BEGIN:PORTS"):t.index("END:PORTS")]
    rows = re.findall(r"(?<![0-9A-F])([0-9A-F]{4})[\x00-\xff]([0-9A-F]{2})(?=[ \r\n])", sec)
    d = {}
    for p, v in rows:
        d.setdefault(int(p, 16), set()).add(v)
    bad = [p for p, v in d.items() if len(v) != 1]
    if bad:
        sys.exit("PORTS.TXT: a port read two values: %s" % bad)
    return {p: int(v.pop(), 16) for p, v in d.items()}


def hit_names(io):
    code = F.code_mask(io)
    defined = re.findall(r"assign hit\[(HX_[0-9A-F]{4})\] =", code)
    used = set()
    for m in re.finditer(r"hit\[(HX_[0-9A-F]{4})\]", code):
        line = code[code.rfind("\n", 0, m.start()) + 1:code.find("\n", m.start())]
        if not re.match(r"\s*assign hit\[", line):
            used.add(m.group(1))
    return defined, sorted(set(defined) & used), sorted(set(defined) - used)


def port_or(ports):
    return " || ".join("(port_addr == 16'h%04X)" % p for p in sorted(ports)) or "1'b0"


def mem_use_expr():
    """Combinational membership of port_addr in pc9821_iobus's unified iobus_mem M10K."""
    mem_ports = (
        0x0531, 0x18F2, 0x18F3,
        0x0040, 0x0044, 0x006C, 0x0149, 0x0436, 0x0439, 0x0463, 0x063F,
        0x9892, 0x9894, 0x00F4, 0x063C, 0x18F0, 0x18F1,
        0x0032, 0x0042, 0x00F6, 0x0134, 0x0434, 0x043F, 0x045F, 0x0534,
        0x053E, 0x063D, 0x063E, 0x98D7,
        0x0413, 0x0B02,
    )
    return "sdip_data_port || " + " || ".join("(port_addr == 16'h%04X)" % p for p in mem_ports)


def props_s():
    return ("\n  // ---- check_iobus_decode.py part S (pasted into a copy; never in the tree) ----\n" +
            ds_inst("fv_ds", "port_addr") +
            "  wire fv_mem_use = " + mem_use_expr() + ";\n" + r"""
  reg fv_spb_q;
  always @(posedge clk) fv_spb_q <= sound_spb;
  always @* if (!reset) assume (sound_spb == fv_spb_q);
  wire [13:0] fv_sel = {fv_ds_pic_master_cs, fv_ds_pic_slave_cs, fv_ds_pit_cs, fv_ds_interrupt_cs,
                        fv_ds_cal_cs, fv_ds_kbd_cs, fv_ds_ata_cs, fv_ds_opna_cs, fv_ds_pcm_cs,
                        fv_ds_gameport_cs, fv_ds_mpu_cs, fv_ds_sdph_cs, fv_ds_dev_bus_cs, fv_ds_gdc_cs};
  always @* if (!reset) begin
    assert (ems_state != 2'd3);
    assert (top_bank <= 4'd9);
    assert (!win0_sel[0]);
    if ((state == S_BYTE) || (state == S_DEVWAIT)) begin
      assert (sel_q == fv_sel);
      assert (mem_rd_use_q == fv_mem_use);
    end
  end
""")


def props_d(io, params):
    _, used, unused = hit_names(io)
    cap = ports_capture()
    ff = [p for p, v in cap.items() if v == 0xFF and p not in STATEFUL]
    nff = [p for p, v in cap.items() if v != 0xFF]
    mpu, sdph, gp, dbg = params
    shipped = mpu == 1 and sdph == 0 and gp == 0 and dbg == 0
    s = "\n  // ---- check_iobus_decode.py part D (pasted into a copy; never in the tree) ----\n"
    s += ds_inst("fv_ds", "port_addr")
    s += "  wire fv_mem_use = " + mem_use_expr() + ";\n"
    s += "  wire fv_sys = " + " || ".join("hit[%s]" % n for n in used) + ";\n"
    s += "  wire fv_mark = " + (" || ".join("hit[%s]" % n for n in unused) or "1'b0") + ";\n"
    s += r"""
  wire fv_dev  = fv_ds_dev_bus_cs;
  wire fv_sdip = sdip_data_port || sdip_ctrl_port;
  wire fv_mem_sys = fv_mem_use && !sdip_data_port;
  wire fv_drop = fv_mark && !dma_port && !fv_mem_sys;   // accepted, no state: the read is 0xFF, the write dropped
  wire [3:0] fv_r = {fv_dev, dma_port, fv_sys || fv_mem_sys || fv_drop, fv_sdip};
  wire fv_any = |fv_r;
  wire [10:0] fv_cs = {fv_ds_pic_master_cs, fv_ds_pic_slave_cs, fv_ds_pit_cs, fv_ds_cal_cs,
                       fv_ds_kbd_cs, fv_ds_ata_cs, fv_ds_opna_cs, fv_ds_pcm_cs, fv_ds_gameport_cs,
                       fv_ds_mpu_cs, fv_ds_sdph_cs};
  // device_port and mem_rd_use_q are registered selects; part S proves both equal this port's.
  always @* assume (dev_bus_cs == fv_dev);
  always @* assume (mem_rd_use_q == fv_mem_use);
  always @* begin
    assert ((fv_r & (fv_r - 4'd1)) == 4'd0);                       // D1
    assert (!fv_drop || (lane_rdata == 8'hFF));                    // D2
    assert ((fv_cs & (fv_cs - 11'd1)) == 11'd0);                   // D3
    assert (fv_ds_gdc_cs == !(|fv_cs));
    assert (fv_ds_interrupt_cs == (fv_ds_pic_master_cs || fv_ds_pic_slave_cs || fv_ds_pit_cs));
  end
"""
    if shipped:
        s += "  always @* if (!sound_spb) begin                               // D4\n"
        s += "    if (%s) assert (lane_rdata == 8'hFF);\n" % port_or(ff)
        s += "    if (%s) assert (fv_any);\n" % port_or(nff)
        s += "  end\n"
    s += "  always @* begin                                                // D5\n"
    if not gp:
        s += "    if ((port_addr >= 16'h1480) && (port_addr <= 16'h1487)) assert (!fv_any && lane_rdata == 8'hFF);\n"
    s += ("    if (sound_spb && (port_addr >= 16'hA462) && (port_addr <= 16'hA46E) && !port_addr[0])"
          " assert (!fv_any && lane_rdata == 8'hFF);\n")
    s += "    if (sound_spb && (port_addr == 16'hA460)) assert (lane_rdata == 8'hFF);\n"
    if not mpu:
        s += "    if ((port_addr == 16'hE0D0) || (port_addr == 16'hE0D2)) assert (!fv_any && lane_rdata == 8'hFF);\n"
    if not sdph:
        s += "    if ((port_addr == 16'h5FF0) || (port_addr == 16'h5FF2)) assert (!fv_any && lane_rdata == 8'hFF);\n"
    if not dbg:
        s += "    if (port_addr == 16'h0EE0) assert (lane_rdata == 8'hFF);\n"
    s += "  end\n"
    return s


def text(prop_fn, plants=(), ds_plants=()):
    raw = F.iobus_text(plants)
    io = F.prep(raw)
    k = io.rindex("endmodule")
    io = io[:k] + prop_fn(raw) + io[k:]
    defs = F.module_defs()
    stub = "".join(F.port_stub(defs[n], n) for n in F.instantiated(raw, defs) if n not in REAL)
    ds = open(os.path.join(REPO, DEVSEL)).read()
    for a, b in ds_plants:
        ds = F.replace_once(ds, a, b, "device_select plant")
    return (open(os.path.join(REPO, F.PKG)).read() + "\nimport pc9821_ports_pkg::*;\n" + io + "\n" +
            ds + "\n" + open(os.path.join(REPO, DMAC)).read() + "\n" + stub)


def yosys(txt, script):
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        open(os.path.join(tmp, "iobus.sv"), "w").write(txt)
        r = subprocess.run(["yosys", "-p", script], cwd=tmp, capture_output=True, text=True)
    log = r.stdout + r.stderr
    if r.returncode and "proof did fail" not in log:
        sys.exit("yosys did not reach the proof:\n" + log[-4000:])
    return r.returncode == 0, log


def chparams(params):
    names = ("MPU_EN", "SDRAM_PHASE_DYN", "GAMEPORT_118", "DBG_STATUS_PORT")
    return " ".join("-chparam %s %d" % (n, v) for n, v in zip(names + ("SYS_CLOCK_HZ",), params + (50_000_000,)))


def prove_s(plants=(), ds_plants=(), params=(1, 0, 0, 0)):
    script = ("read_verilog -sv -formal -noblackbox iobus.sv; hierarchy -top pc9821_iobus %s; "
              "proc; chformal -lower; flatten; memory; opt_clean; setundef -undriven -anyseq; "
              "opt -fast; sat -tempinduct -prove-asserts -set-assumes -set-init-undef "
              "-set-def-inputs -set-def-formal -seq 1 -set-at 1 reset 1 -maxsteps 4 -verify"
              % chparams(params))
    return yosys(text(lambda raw: props_s(), plants, ds_plants), script)


def prove_d(params, plants=(), ds_plants=()):
    script = ("read_verilog -sv -formal -noblackbox iobus.sv; hierarchy -top pc9821_iobus %s; "
              "proc -norom; chformal -lower; flatten; memory; opt_clean; setundef -undriven -expose; "
              "opt -fast; async2sync; sat -seq 1 -prove-asserts -set-assumes -verify "
              "-show port_addr,sound_spb,lane_rdata,dma_port,sdip_data_port" % chparams(params))
    return yosys(text(lambda raw: props_d(raw, params), plants, ds_plants), script)


ALL_PARAMS = list(itertools.product((0, 1), repeat=4))

PLANTS_S = [
    ("an EMS write records state 3",
     {"plants": [("(ems_state == 2'd0)       ? 2'd0 : 2'd2) :",
                  "(ems_state == 2'd0)       ? 2'd0 : 2'd3) :")]}),
    ("window 0 keeps the written bit 0",
     {"plants": [("wire [7:0] next_win0 = lane_wdata & 8'hFE;", "wire [7:0] next_win0 = lane_wdata;")]}),
    ("the device select decoded from the current port, not the next",
     {"plants": [(".addr(port_addr_nx), .spb(sound_spb),", ".addr(port_addr), .spb(sound_spb),")]}),
]
PLANTS_D = [
    ("the keyboard select spans the printer ports",
     {"ds": [("assign kbd_cs = (addr == 16'h0041) || (addr == 16'h0043);",
              "assign kbd_cs = (addr[15:2] == 14'h0010);")]}),
    ("the Speak Board leaves the 86-PCM decoded",
     {"ds": [("assign pcm_cs = !spb &&", "assign pcm_cs = 1'b1 &&")]}),
    ("the -118 game port decoded on the Xe10",
     {"ds": [("assign gameport_cs = GAMEPORT_118 && (addr[15:3] == 13'h0290);",
              "assign gameport_cs = (addr[15:3] == 13'h0290);")]}),
    ("the 8237 window takes the even ports",
     {"plants": [("wire       dma_port = (port_addr <= 16'h0029) && port_addr[0];",
                  "wire       dma_port = (port_addr <= 16'h0029);")]}),
    ("0x00F1 answers QEMU's 0x2E",
     {"plants": [("      hit[HX_00F1]: lane_rdata = 8'hFF;\n", "      hit[HX_00F1]: lane_rdata = 8'h2E;\n")]}),
    ("the software-DIP window reaches 0x901E",
     {"plants": [("(port_addr[15:8] <= 8'h8F);", "(port_addr[15:8] <= 8'h90);")]}),
]


def main():
    bad = 0
    t0 = time.time()
    ok, log = prove_s()
    print("S1-S4 iobus state (induction, shipped parameters): %s" % ("PROVEN" if ok else "FAILED"))
    if not ok:
        bad += 1
        print(log[-4000:])
    for params in ALL_PARAMS:
        ok, log = prove_d(params)
        print("D1-D5 every port, MPU_EN/SDRAM_PHASE_DYN/GAMEPORT_118/DBG_STATUS_PORT=%s: %s"
              % ("".join(map(str, params)), "PROVEN" if ok else "FAILED"))
        if not ok:
            bad += 1
            i = log.find("Signal Name")
            print(log[max(0, i - 3000):i + 2000] if i >= 0 else log[-4000:])
    print("(%.0f s, peak %.2f GB)" % (time.time() - t0,
                                       resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1e6))
    if "--selftest" in sys.argv:
        for name, p in PLANTS_S:
            pok, plog = prove_s(p.get("plants", ()), p.get("ds", ()))
            caught = not pok and "proof did fail" in plog
            print("  plant S (%s): %s" % (name, "caught" if caught else "NOT caught"))
            bad += 0 if caught else 1
        for name, p in PLANTS_D:
            caught = False
            for params in ((1, 0, 0, 0), (0, 0, 0, 0)):
                pok, plog = prove_d(params, p.get("plants", ()), p.get("ds", ()))
                caught = caught or (not pok and "proof did fail" in plog)
            print("  plant D (%s): %s" % (name, "caught" if caught else "NOT caught"))
            bad += 0 if caught else 1
        print("check_iobus_decode: selftest %s" % ("FAIL" if bad else "PASS"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
