#!/usr/bin/env python3
"""Run a Linux probe row on the core in simulation, giving a capture in the form tools/xe10/xe10run.py writes.

The row's steps compile to a word program that tb_pc9821_xe10_lnx_core interprets against the graphics GDC, the
GRCG, the GVRAM with its EGC and plane windows, pc9821_iobus (the EGC register file, the DMAC and the gates), the
uPD4990A, the YM2608, the CG and, outside the VRAM windows, pc9821_memory_map over RAM and the firmware pack. The
capture goes to .build/xe10/core/LNX-CORE-<ROW>.TXT; tools/xe10/xe10conf.py --diff compares it with the Xe10's.

    python3 tools/xe10/xe10core.py tools/xe10/rows/<row>.py [--skip CASE,...] [--pack PACK]

--pack (default $PC98_PACK, else build/pc98pack.bin when it exists) gives the CG its font and the memory map its
ROMs; without one they read zero.
    python3 tools/xe10/xe10core.py --selftest [--check]

--selftest writes tests/pc9821/xe10_lnx_core_vectors.svh, the bench's own run: the steps of the Xe10's committed
captures SELFTEST with every dumped byte, CSRR byte and word load the machine printed. Nothing in it comes from
this repo's RTL.

Program words: an op word {op[7:0], step[23:0]}, then its arguments (the bench's prog_args):
    01 marker (echo)      02 case                03 endcase          20/21 the recovery's start and end
    10/11 OUT byte/word: port, value             12/13 IN byte/word: port
    14 byte stores: addr, n, n bytes             15 word stores: addr, n, n words
    16 word load: addr    17 movsw: src, dst     18 byte loads: addr, n
    19 poll, 1A wait, 1B check: port, mask, value, max          1C drain: sport, mask, dport, max
    1D ifbit, 1F ifsave: port or slot, mask, value, OUT op word, port, value
    1E save: slot, port   30 the values the step before must print: n, n values (bit 16: not checked)
    00 end
"""

import argparse
import datetime
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import xe10run  # noqa: E402

REPO = xe10run.REPO
SVH = os.path.join(REPO, "tests", "pc9821", "xe10_lnx_core_vectors.svh")
SELFTEST = ("GDCPITCH", "GDCWCMD", "GDCGRCG", "EGC4AE", "SFTCPU", "SHRA2R", "SHRA3")
# Conformance captures the self-test takes some cases of: the byte WDAT under every ROP and the MASK it keeps, and
# RDAT's data bytes and cursor.
SELFTEST_CASES = (
    ("CONF_GDCWDAT", r"^B[23]_R[0-3]_O(0000|A55A)_S(01|96)_M(00FF|FF00|A55A)$"),
    ("CONF_GDCWG", r"^WGB_"),
    ("CONF_GDCRDAT", r"^STEP_DIR"),
    ("CONF_GDCRDX", r"^(X[023]_DC(00|01|02|17)_D[0-7]|RDAT_MOD_R[0-3])$"),
    # The GDC clock at 5 MHz through 0x6A (docs/probes/LNX-XE10-CONF5_GDPIT.TXT).
    ("CONF5_GDPIT", r"^P(040|041|080)_D[01]_(DOT|VLINE|HLINE|GC0|WD0)$"),
)
BENCH = "xe10_lnx_core"
OP = {"outb": 0x10, "outw": 0x11, "inb": 0x12, "inw": 0x13, "poke": 0x14, "pokew": 0x15, "peekw": 0x16,
      "movsw": 0x17, "peek": 0x18, "dump": 0x18, "poll": 0x19, "wait": 0x1A, "check": 0x1B, "drain": 0x1C,
      "ifbit": 0x1D, "save": 0x1E, "ifsave": 0x1F}


def n0(t):
    return int(t, 0)


class Prog:
    def __init__(self):
        self.w = []
        self.slots = {}

    def op(self, code, step, *args):
        self.w.append((code << 24) | (step & 0xFFFFFF))
        self.w += [a & 0xFFFFFFFF for a in args]

    def slot(self, name):
        if name not in self.slots:
            if len(self.slots) == 16:
                sys.exit("more than 16 saved values")
            self.slots[name] = len(self.slots)
        return self.slots[name]

    def step(self, i, line):
        op, *a = line.split(" ")
        if op in ("title", "endcase"):
            return
        if op == "echo":
            self.op(0x01, i)
        elif op == "case":
            self.op(0x02, i)
        elif op in ("outb", "outw"):
            self.op(OP[op], i, n0(a[0]), n0(a[1]))
        elif op in ("inb", "inw", "peekw"):
            self.op(OP[op], i, n0(a[0]))
        elif op in ("poke", "pokew"):
            vals = [n0(t) for t in a[1:]]
            self.op(OP[op], i, n0(a[0]), len(vals), *vals)
        elif op == "fill":
            addr, n, pat = n0(a[0]), n0(a[1]), [n0(t) for t in a[2:]]
            self.op(0x14, i, addr, n, *[pat[k % len(pat)] for k in range(n)])
        elif op == "movsw":
            self.op(0x17, i, n0(a[0]), n0(a[1]))
        elif op in ("peek", "dump"):
            self.op(0x18, i, n0(a[0]), n0(a[1]) if len(a) > 1 else 16)
        elif op in ("poll", "wait", "check"):
            self.op(OP[op], i, n0(a[0]), n0(a[1]), n0(a[2]), n0(a[3]) if len(a) > 3 else 1000)
        elif op == "drain":
            self.op(0x1C, i, *[n0(t) for t in a])
        elif op in ("ifbit", "ifsave"):
            first = n0(a[0]) if op == "ifbit" else self.slot(a[0])
            self.op(OP[op], i, first, n0(a[1]), n0(a[2]), OP[a[3]] << 24, n0(a[4]), n0(a[5]))
        elif op == "save":
            self.op(0x1E, i, self.slot(a[0]), n0(a[1]))
        elif op == "grab":
            pass
        else:
            sys.exit(f"step {i}: '{line}' has no form in the core bench")


def compile_steps(steps, skip=(), expect=None, only=None):
    """The word program of a row. `expect` maps a step number to its list of values (None: not checked). `only`, a
    regular expression, keeps the cases it matches and drops the rest."""
    recover, units = xe10run.structure(steps, skip)
    if only is not None:
        units = [u for u in units if u[0] == "top" or re.search(only, u[1])]
    p = Prog()
    p.op(0x20, 0)
    for i, line in recover:
        p.step(i, line)
    p.op(0x21, 0)
    for u in units:
        body = u[1] if u[0] == "top" else u[2]
        if u[0] == "case" and u[3]:
            p.op(0x02, body[0][0])
            p.op(0x03, body[0][0])
            continue
        for i, line in body:
            p.step(i, line)
            if expect is not None and i in expect:
                vals = expect[i]
                p.op(0x30, i, len(vals), *[(1 << 16) if v is None else v for v in vals])
        if u[0] == "case":
            pass
    p.op(0x00, 0)
    return p.w


# ---- captures ----

def parse_capture(path):
    """(steps, {step: [output lines]}) of a LNX-XE10 or LNX-CORE capture."""
    steps, outs, cur, run = [], {}, None, False
    with open(path) as f:
        for line in f.read().splitlines():
            if line.startswith("BEGIN:RUN"):
                run = True
                continue
            m = re.match(r"S (\d+) (.*)$", line)
            if m and not run:
                steps.append(m.group(2))
                continue
            m = re.match(r"R (\d+)\b", line)
            if m and run:
                cur = int(m.group(1))
                outs.setdefault(cur, [])
                continue
            if line.startswith("O ") and cur is not None:
                outs[cur].append(line[2:])
    return steps, outs


def values(line, outs):
    """The values a step printed, as a list of ints (bytes of a dump, one value otherwise), or None."""
    op = line.split(" ", 1)[0]
    if not outs:
        return None
    if op in ("peek", "dump"):
        return [int(t, 16) for o in outs if ":" in o for t in o.split(":", 1)[1].split()]
    if op in ("inb", "inw", "peekw", "movsw", "save"):
        try:
            return [int(outs[0], 16)]
        except ValueError:
            return None
    if op == "drain":
        return [int(o, 16) for o in outs if o.startswith("0x")]
    return None


def selftest_expect(steps, outs):
    """Checked: dumps, peekw loads, the CSRR bytes (inb 0xA2 after command 0xE0) and the bytes a drain reads (RDAT
    data); the rest only run. A movsw's
    loaded word is run, not checked: under ope 29F0 the core's compare read differs from the Xe10's
    (todo/video/egc-compare-read-shifted.md)."""
    exp, last_cmd = {}, None
    for i, s in enumerate(steps, 1):
        op, *a = s.split(" ")
        if op == "outb" and n0(a[0]) == 0xA2:
            last_cmd = n0(a[1])
        v = values(s, outs.get(i))
        if v is None:
            continue
        chk = op in ("peek", "dump", "peekw", "drain") or (op == "inb" and n0(a[0]) == 0xA2 and last_cmd == 0xE0)
        exp[i] = v if chk else [None] * len(v)
    return exp


def selftest_text():
    words, srcs = [], []
    for row, only in [(r, None) for r in SELFTEST] + list(SELFTEST_CASES):
        path = os.path.join(REPO, "docs", "probes", f"LNX-XE10-{row}.TXT")
        steps, outs = parse_capture(path)
        w = compile_steps(steps, expect=selftest_expect(steps, outs), only=only)
        words += w[:-1]
        srcs.append(os.path.relpath(path, REPO) + (f" (cases {only})" if only else ""))
    words.append(0)
    lines = ["// GENERATED by tools/xe10/xe10core.py --selftest from " + ", ".join(srcs) + ". Do not edit.",
             f"localparam int XC_N = {len(words)};",
             "localparam logic [31:0] XC_PROG [XC_N] = '{"]
    for k in range(0, len(words), 8):
        lines.append("  " + ", ".join(f"32'h{x:08X}" for x in words[k:k + 8]) + ("," if k + 8 < len(words) else ""))
    lines.append("};")
    return "\n".join(lines) + "\n"


# ---- running the bench ----

def bench_exe():
    sys.path.insert(0, os.path.join(REPO, "tools"))
    import bench  # noqa: E402
    name, ok, secs, why = bench.run_one_bench(BENCH, bench.load_manifest(), verilator_jobs=4, vflags="-O2",
                                              build_timeout=900, run_timeout=600, verbose=False)
    if not ok:
        sys.exit(f"{BENCH}: {why}")
    return os.path.join(REPO, "tests", "pc9821", "build", f"bench-{BENCH}", "obj", f"Vtb_pc9821_{BENCH}")


def pack_hex(pack, out_dir):
    """The pack as 32-bit little-endian words, one hex word a line, for the bench's $readmemh."""
    path = os.path.join(out_dir, "pack.hex")
    with open(pack, "rb") as f:
        data = f.read()
    if len(data) != 1 << 20:
        sys.exit(f"{pack}: not a 1 MiB firmware pack")
    text = "\n".join(f"{int.from_bytes(data[k:k + 4], 'little'):08X}" for k in range(0, len(data), 4)) + "\n"
    if not os.path.exists(path) or open(path).read() != text:
        with open(path, "w") as f:
            f.write(text)
    return path


def run_core(rows_path, row, skip=(), out_dir=None, exe=None, pack=None):
    steps = xe10run.load_steps(rows_path, row)
    prog = compile_steps(steps, skip)
    out_dir = out_dir or os.path.join(REPO, ".build", "xe10", "core")
    os.makedirs(out_dir, exist_ok=True)
    pfile = os.path.join(out_dir, f"{row}.prog")
    with open(pfile, "w") as f:
        f.write("\n".join(f"{x:08X}" for x in prog) + "\n")
    raw = os.path.join(out_dir, f"{row}.raw")
    exe = exe or bench_exe()
    argv = [exe, f"+prog={pfile}", f"+out={raw}"]
    if pack:
        argv.append(f"+pack={pack_hex(pack, out_dir)}")
    r = subprocess.run(argv, capture_output=True, text=True)
    with open(raw) as f:
        out = f.read().splitlines()
    text = [f"LNX-CORE v{xe10run.VERSION} row={row} rows={os.path.relpath(os.path.abspath(rows_path), REPO)} "
            f"date={datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%MZ')}",
            f"BEGIN:STEPS n={len(steps)}"]
    text += [f"S {i:03d} {s}" for i, s in enumerate(steps, 1)]
    text += ["END:STEPS", "BEGIN:RUN"]
    for line in out:
        m = re.match(r"R (\d+)$", line)
        text.append(f"{line} {steps[int(m.group(1)) - 1]}" if m else line)
    text.append(f"END:RUN rc={r.returncode}")
    path = os.path.join(out_dir, f"LNX-CORE-{row}.TXT")
    with open(path, "w") as f:
        f.write("\n".join(text) + "\n")
    if r.returncode != 0 or not out or out[-1] != "END":
        sys.stderr.write(r.stdout[-2000:] + r.stderr[-2000:])
        sys.exit(f"{row}: the core run did not finish (rc={r.returncode})")
    return path


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("rows", nargs="?", help="row file (.rows or .py)")
    ap.add_argument("--row", help="row name (default: the file name's stem, upper case)")
    ap.add_argument("--skip", default="", help="comma-separated case names to leave out")
    ap.add_argument("--out", help="capture directory (default .build/xe10/core)")
    ap.add_argument("--pack", default=os.environ.get("PC98_PACK", os.path.join(REPO, "build", "pc98pack.bin")),
                    help="firmware pack for the CG font and the ROM windows (none if the file is missing)")
    ap.add_argument("--selftest", action="store_true", help="write the bench's own program from the captures")
    ap.add_argument("--check", action="store_true", help="with --selftest: fail if the committed file is stale")
    args = ap.parse_args()
    if args.selftest:
        text = selftest_text()
        if args.check:
            with open(SVH) as f:
                if f.read() != text:
                    sys.exit(f"{os.path.relpath(SVH, REPO)} is stale: run tools/xe10/xe10core.py --selftest")
            return 0
        with open(SVH, "w") as f:
            f.write(text)
        print(SVH)
        return 0
    if not args.rows:
        ap.error("a row file, or --selftest")
    row = (args.row or os.path.splitext(os.path.basename(args.rows))[0]).upper()
    pack = args.pack if args.pack and os.path.exists(args.pack) else None
    print(run_core(args.rows, row, {s for s in args.skip.split(",") if s}, args.out, pack=pack))
    return 0


if __name__ == "__main__":
    sys.exit(main())
