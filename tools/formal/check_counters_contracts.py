#!/usr/bin/env python3
"""check_counters_contracts.py -- prove the PIT, DMA and FDC counter contracts on both sides.

Every proof is a yosys SAT run over the REAL source text of the module (its own file, with the
property block injected before its endmodule, every input free), so a change to either side of an
interface is caught. The declared ranges are read from the RTL text, never restated here.

 pc9821_fdc (induction, depth 1, mutual strengthening):
   F1 media_unit < FDD_DRIVES, given media_present >> FDD_DRIVES == 0 (the declared range);
   F2 in the result phase res_idx < res_len, so the 3-bit read pointer never wraps (also while the
      execution phase holds a result);
   F3 in the data phase x_left != 0, so the byte count never underflows;
   F4 in the parameter phase param_left != 0 and p_idx + param_left <= 8, so cmds[p_idx] stays inside
      the eight parameter bytes;
   F5 crcn != 255, so the READ ID ordinal increment never wraps.
 The producer side of F1: pc9821_system ties the unequipped media_present bits to 0 and pc9821_iobus
 wires them straight to pc9821_fdc; pc9821_fdd_media's declared unit range covers FDD_DRIVES.
 pc9821_fdd_media (induction): foff[9] == 0 (the sector offset needs 9 bits), st is a defined state,
   and a_track9 * a_sects fits the 17 bits raw_ts is declared at.
 pc9821_pit: mode3_half <= 0x8000 for every reload and phase (combinational); in mode 3 a loaded
   channel's count <= 0x8000 (induction), which keeps the doubled read-back exact; the input clock
   phase accumulator stays below MOD_VAL (induction) at the core clock and at the default clock.
   Producer of the declared "never rd and wr together": pc9821_iobus's device_io_wr / device_io_rd.
 pc9821_dmac (combinational over every register value): the bound modes keep the address inside the
   64 KiB (mode 0, 2) or 1 MiB (mode 1) bank; mem_be is one-hot; mem_addr_nx[31] is 0; dev_stb is
   exactly "a dack is up" and dev_tc implies dev_stb.

--selftest plants a violation on each side of every proof; each must make a proof FAIL.

  python3 tools/formal/check_counters_contracts.py [--selftest]   (exit 0 = proven, 1 = a proof failed)
"""
import os
import re
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FDC = "src/pc9821/storage/pc9821_fdc.sv"
MEDIA = "src/pc9821/storage/pc9821_fdd_media.sv"
PIT = "src/pc9821/timers/pc9821_pit.sv"
DMAC = "src/pc9821/core/pc9821_dmac.sv"
IOBUS = "src/pc9821/core/pc9821_iobus.sv"
SYSTEM = "src/pc9821/core/pc9821_system.sv"
INTR = "src/pc9821/interrupts/pc9821_interrupts.sv"
TOP = "z486_mister.sv"
FILES = [FDC, MEDIA, PIT, DMAC, IOBUS, SYSTEM, INTR, TOP]

STEP = "sat -tempinduct -prove-asserts -set-assumes -set-init-zero -seq 1 -maxsteps 6 -verify"
COMB = "sat -prove-asserts -set-assumes -seq 1 -verify"


def load():
    return {f: open(os.path.join(REPO, f)).read() for f in FILES}


def inject(text, props):
    i = text.rindex("endmodule")
    return text[:i] + "\n" + props + "\n" + text[i:]


def yosys(files, top, script, chparams=()):
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        names = []
        for n, (name, text) in enumerate(files):
            p = os.path.join(tmp, "%d_%s" % (n, os.path.basename(name)))
            open(p, "w").write(text)
            names.append(p)
        cp = "".join("chparam -set %s %s %s; " % (k, v, top) for k, v in chparams)
        cmd = ("read_verilog -sv -formal %s; %shierarchy -top %s; proc; flatten; opt; memory_map; opt; "
               "chformal -lower; %s") % (" ".join(names), cp, top, script)
        r = subprocess.run(["yosys", "-p", cmd], capture_output=True, text=True)
    out = r.stdout
    ok = r.returncode == 0 and ("SUCCESS!" in out)
    if r.returncode == 0 and not ok and "Induction step proven" in out:
        ok = True
    if r.returncode == 0 and "proof" in out.lower() and "FAIL" in out and "SUCCESS!" not in out:
        ok = False
    return ok, (out[-1800:] + r.stderr[-800:])


def fdc_props(text):
    m = re.search(r"localparam \[1:0\] FDD_DRIVES = 2'd(\d);", text)
    assert m, "FDD_DRIVES moved"
    return """
  always @* assume(media_present >> FDD_DRIVES == 4'd0);
  always @* assert(media_unit < FDD_DRIVES);
  always @* assert(!(st == ST_RESULT) || (res_idx < res_len && res_len != 3'd0));
  always @* assert(!(st == ST_EXEC && exec_res) || (res_idx < res_len && res_len != 3'd0));
  always @* assert(!(x_st == X_XFER) || x_left != 16'd0);
  always @* assert(!(st == ST_PARAM) || (param_left != 4'd0 && {1'b0, p_idx} + param_left <= 5'd8));
  always @* assert(crcn != 8'hFF);
"""


def prove_fdc(t):
    # Whole-module proofs: the strengthening lines are asserts too, so they hold each other up.
    return yosys([(FDC, inject(t[FDC], fdc_props(t[FDC])))], "pc9821_fdc", STEP)


MEDIA_PROPS = """
  always @* assert(foff[9] == 1'b0);
  always @* assert(st <= ST_FHDR);
"""


def prove_media(t):
    a_t9e = next(ln.strip() for ln in t[MEDIA].splitlines() if "wire [16:0] a_t9e" in ln)
    raw_ts = next(ln.strip() for ln in t[MEDIA].splitlines() if "wire [16:0] raw_ts" in ln)
    h = ("module h(input [8:0] a_track9, input [7:0] a_sects, output ok);\n"
         "  %s\n  %s\n"
         "  assign ok = ({17'd0, raw_ts} == ({17'd0, a_t9e} * {26'd0, a_sects}));\n"
         "endmodule\n" % (a_t9e, raw_ts))
    ok, log = yosys([("h.sv", h)], "h", "sat -prove ok 1 -verify")
    if not ok:
        return False, log
    return yosys([(MEDIA, inject(t[MEDIA], MEDIA_PROPS)), ("pc9821_static_stage.sv", find_stage())],
                 "pc9821_fdd_media", STEP.replace("-maxsteps 6", "-maxsteps 2"))


def find_stage():
    for d, _, fs in os.walk(os.path.join(REPO, "src")):
        if "pc9821_static_stage.sv" in fs:
            return open(os.path.join(d, "pc9821_static_stage.sv")).read()
    sys.exit("check_counters_contracts: pc9821_static_stage.sv not found")


def span(text, start, end):
    lines = text.splitlines()
    a = next(i for i, ln in enumerate(lines) if start in ln)
    b = next(i for i in range(a, len(lines)) if end in lines[i])
    return "\n".join(lines[a:b + 1])


def prove_pit(t):
    res = []
    fn = "\n".join([
        span(t[PIT], "function automatic [15:0] bcd_inc", "endfunction"),
        span(t[PIT], "function automatic [15:0] bcd_half", "endfunction"),
        span(t[PIT], "function automatic [15:0] mode3_hlo", "endfunction"),
    ])
    h = ("module h(input [15:0] v, input hp, input is_bcd, output ok);\n%s\n"
         "wire [15:0] h_lo = mode3_hlo(v, is_bcd);\n"
         "wire odd = v[0] && (v[15:1] != 15'd0);\n"
         "wire [15:0] h_hi = odd ? (is_bcd ? bcd_inc(h_lo) : (h_lo + 16'd1)) : h_lo;\n"
         "assign ok = (hp ? h_hi : h_lo) <= 16'h8000;\nendmodule\n" % fn)
    res.append(yosys([("h.sv", h)], "h", "sat -prove ok 1 -verify"))
    props = """
  genvar g;
  generate for (g = 0; g < 3; g = g + 1) begin : g_inv
    always @* assert(!(mode[g] == 3'd3 && loaded[g]) ||
                     (count[g] <= 16'h8000 &&
                      reload[g] <= (m3_odd[g] ? 16'h7FFF : 16'h8000) &&
                      (!m3_odd[g] || !bcd[g] || bcd_inc(reload[g]) <= 16'h8000)));
  end endgenerate
  always @* assert(pit_phase < MOD_VAL);
"""
    clk = int(re.search(r"localparam CLOCK_RATE_HZ = ([0-9_]+);", t[TOP]).group(1).replace("_", ""))
    for hz in (clk, 25000000):
        res.append(yosys([(PIT, inject(t[PIT], props))], "pc9821_pit", STEP,
                         chparams=[("SYS_CLOCK_HZ", hz)]))
    return res


def prove_pit_producer(t):
    wr = re.search(r"assign device_io_wr\s*=([^;]*);", t[IOBUS])
    rd = re.search(r"assign device_io_rd\s*=([^;]*);", t[IOBUS])
    assert wr and rd, "device_io_wr / device_io_rd moved"
    h = ("module h(input [3:0] state, input request_write, input device_port, input device_wr_wait, output ok);\n"
         "localparam [3:0] S_BYTE = 4'd2;\n"
         "wire device_io_wr = %s;\nwire device_io_rd = %s;\nassign ok = !(device_io_wr && device_io_rd);\nendmodule\n"
         % (wr.group(1), rd.group(1)))
    ok, log = yosys([("h.sv", h)], "h", "sat -prove ok 1 -verify")
    # The interrupt block passes the bus strobes through to the PIT unchanged.
    wired = ".io_wr(device_io_wr), .io_rd(device_io_rd)" in t[SYSTEM] and \
        re.search(r"pc9821_pit[^;]*\.wr\(io_wr\)[^;]*\.rd\(io_rd\)", t[INTR], re.S) is not None
    return ok and wired, log + ("" if wired else "\nthe PIT is not wired to the bus strobes")


DMAC_PROPS = """
  always @* assert(!(bound_cur[0] == 1'b0) || (addr_step[30:16] == cur_addr_q[30:16]));
  always @* assert(!(bound_cur == 2'b01) || (addr_step[30:20] == cur_addr_q[30:20]));
  always @* assert((mem_be == 4'b0001) || (mem_be == 4'b0010) || (mem_be == 4'b0100) || (mem_be == 4'b1000));
  always @* assert(mem_addr_nx[31] == 1'b0);
  always @* assert((dev_stb == (|dev_dack)) && (!dev_tc || dev_stb));
"""


def prove_dmac(t):
    return yosys([(DMAC, inject(t[DMAC], DMAC_PROPS))], "pc9821_dmac", COMB)


def producer_text(t):
    """The FDC's unit range from its producers: the equipped-unit count, the zero tie, the media's range."""
    fdd = int(re.search(r"localparam \[1:0\] FDD_DRIVES = 2'd(\d);", t[FDC]).group(1))
    tie = re.search(r"\.fdd_present\(\{(\d+)'b(\d+), fdd_media_present\}\)", t[SYSTEM])
    wire = re.search(r"\.media_present\(fdd_present\)", t[IOBUS])
    rng = re.search(r"req && unit\[(\d)\]", t[MEDIA])
    bad = []
    if not tie or int(tie.group(1)) != 4 - fdd or int(tie.group(2)) != 0:
        bad.append("pc9821_system does not tie the unequipped media_present bits to 0")
    if not wire:
        bad.append("pc9821_iobus no longer wires fdd_present to pc9821_fdc's media_present")
    if not rng or fdd > 1 << int(rng.group(1)):
        bad.append("pc9821_fdd_media's declared unit range is narrower than FDD_DRIVES")
    return not bad, "; ".join(bad)


def all_proofs(t, only=None):
    """(name, result) for each proof; `only` limits the run to the proofs whose name starts with it."""
    out = []

    def run(name, fn, pick=None):
        if only is None or name == only:
            r = fn()
            out.append((name, r if pick is None else r[pick]))

    run("fdc", lambda: prove_fdc(t))
    run("fdc-producer", lambda: producer_text(t))
    run("media", lambda: prove_media(t))
    pit = []

    def pit_all():
        if not pit:
            pit.extend(prove_pit(t))
        return pit
    run("pit-mode3_half", lambda: pit_all(), 0)
    run("pit-core-clock", lambda: pit_all(), 1)
    run("pit-default-clock", lambda: pit_all(), 2)
    run("pit-producer", lambda: prove_pit_producer(t))
    run("dmac", lambda: prove_dmac(t))
    return out


def plants():
    return [
        ("fdc", "fdc: x_us takes an unequipped unit", (FDC, "x_us   <= cur_u;", "x_us   <= cur_u | 2'd2;")),
        ("fdc", "fdc: result pointer compare >", (FDC, "if (res_idx + 3'd1 >= res_len) begin\n          st <= ST_IDLE;",
                                              "if (res_idx + 3'd1 > res_len) begin\n          st <= ST_IDLE;")),
        ("fdc", "fdc: byte count compare 2", (FDC, "end else if (x_left == 16'd1) begin", "end else if (x_left == 16'd2) begin")),
        ("fdc", "fdc: nine parameters", (FDC, "param_left <= cmd_params(din[4:0]);", "param_left <= cmd_params(din[4:0]) + 4'd1;")),
        ("fdc", "fdc: crcn without the wrap", (FDC, "crcn <= ((crcn + 8'd1) >= media_hs) ? 8'h00 : (crcn + 8'd1);",
                                           "crcn <= crcn + 8'd1;")),
        ("fdc-producer", "fdc: FDD_DRIVES 3 (media range narrower)", (FDC, "FDD_DRIVES = 2'd2;", "FDD_DRIVES = 2'd3;")),
        ("fdc-producer", "system: unequipped bit not tied", (SYSTEM, ".fdd_present({2'b00, fdd_media_present})",
                                                ".fdd_present({2'b01, fdd_media_present})")),
        ("media", "media: foff bit 9", (MEDIA, "foff     <= {1'b0, seek_off[8:0]};", "foff     <= {1'b1, seek_off[8:0]};")),
        ("media", "media: raw_ts doubled", (MEDIA, "wire [16:0] raw_ts     = a_t9e * {9'd0, a_sects};",
                                      "wire [16:0] raw_ts     = a_t9e * {8'd0, a_sects, 1'b0};")),
        ("pit-mode3_half", "pit: mode3_hlo adds 2", (PIT, "mode3_hlo = (value[15:1] == 15'd0) ? 16'h8000 : {1'b0, value[15:1]};",
                                       "mode3_hlo = (value[15:1] == 15'd0) ? 16'h8002 : {1'b0, value[15:1]};")),
        ("pit-core-clock", "pit: a mode-3 load takes the whole count", (PIT, "count[ch] <= (mode[ch] == 3'd3) ? write_h_hi : write_val;",
                                                          "count[ch] <= write_val;")),
        ("pit-core-clock", "pit: phase never wraps", (PIT, "wire pit_tick = (pit_phase >= PHASE_LAST);", "wire pit_tick = 1'b1;")),
        ("pit-producer", "iobus: wr and rd overlap", (IOBUS, "(state == S_BYTE) && !request_write && device_port;",
                                         "(state == S_BYTE) && device_port;")),
        ("dmac", "dmac: bound 0 carries past 64 KiB", (DMAC, "{cur_addr_q[30:16], addr_lin[15:0]}", "{cur_addr_q[30:17], addr_lin[16:0]}")),
        ("dmac", "dmac: byte lane 1 two lanes", (DMAC, "(mem_addr[1:0] == 2'd1) ? 4'b0010", "(mem_addr[1:0] == 2'd1) ? 4'b0011")),
        ("dmac", "dmac: dev_stb without the dack", (DMAC, "assign dev_stb  = (state == S_DEV);",
                                               "assign dev_stb  = (state == S_DEV) && !cur_read;")),
    ]


def main():
    t = load()
    bad = False
    for name, (ok, log) in all_proofs(t):
        print("%s: %s" % (name, "PROVEN" if ok else "FAILED"))
        if not ok:
            print(log)
            bad = True
    if "--selftest" in sys.argv:
        for key, name, (f, a, b) in plants():
            assert t[f].count(a) == 1, "plant text moved: %s" % name
            t2 = dict(t)
            t2[f] = t[f].replace(a, b)
            caught = any(not ok for _, (ok, _) in all_proofs(t2, key))
            print("  plant %s: %s" % ("caught" if caught else "NOT caught", name))
            bad |= not caught
        print("check_counters_contracts: selftest %s" % ("FAIL" if bad else "PASS"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
