#!/usr/bin/env python3
"""cdc_formal.py -- the shared front end of the clock-domain-crossing proofs
(tools/formal/check_cdc_*.py): a COPY of the real RTL with the proof's text pasted in, every clock a free
input, and yosys-smtbmc (z3) asked for a bounded base case and a k-induction step.

The clock model. `clk2fflogic` turns every flip-flop into one clocked by the formal global step,
and each harness drives every design clock from an `anyseq` register, so any edge sequence of any
ratio is a trace, two clocks' edges falling in the same step included. A flop that rises at step t
loads the D its inputs held at step t-1. Metastability is modelled at a synchroniser's first stage
(and at any raw multi-bit capture a proof wants to judge): when the sampled signal changed between
steps t-2 and t-1 the sample is within the setup/hold window of the source edge, and each bit
independently resolves to the old or the new value (a free `anyseq` choice). A sample of a signal
that did not change in that step is clean. Since a step has no fixed length, every real ordering
of a source and a destination edge (before, within the window, after) is one of these cases, so
the model covers every timing of the two clocks.

  python3 tools/formal/cdc_formal.py --selftest
"""
import os
import re
import resource
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from iobus_formal import port_stub  # noqa: E402,F401  (re-exported for the proofs)

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

YOSYS = ("read_verilog -sv -formal {files}; hierarchy -top {top}{chparam}; proc; flatten; "
         "memory; opt_clean; clk2fflogic; setundef -undriven -anyseq; opt -fast; dffunmap; "
         "write_smt2 -wires design.smt2")


def meta(expr, width, name):
    """A metastable sample of `expr` (a signal of another clock domain) for a destination flop's D:
    (declarations, the expression). Each bit is the value `expr` had at the previous step or at
    the step before that, a free choice wherever the two differ."""
    rng = ("[%d:0]" % (width - 1)) if isinstance(width, int) else ("[%s-1:0]" % width)
    decl = ("(* anyseq *) logic %s fv_m_%s;\nlogic %s fv_p_%s = '0;\n"
            "always @($global_clock) fv_p_%s <= %s;\n" % (rng, name, rng, name, name, expr))
    return decl, "(%s ^ (fv_m_%s & (%s ^ fv_p_%s)))" % (expr, name, expr, name)


def read(rel):
    return open(os.path.join(REPO, rel)).read()


def edit(text, a, b, what=""):
    """Replace the one occurrence of anchor a; a missing or repeated anchor stops the proof."""
    n = text.count(a)
    if n != 1:
        sys.exit("cdc_formal: anchor occurs %d times (want 1)%s: %r" % (n, " in " + what if what else "", a))
    return text.replace(a, b)


def before_endmodule(text, block, module=None):
    """Paste block before the endmodule of `module` (default: the last module in text)."""
    if module is None:
        k = text.rindex("endmodule")
    else:
        m = re.search(r"^\s*module\s+%s\b" % re.escape(module), text, re.M)
        k = text.index("endmodule", m.end())
    return text[:k] + block + text[k:]


def plant(texts, p):
    """p = (key, anchor, replacement): one realistic defect planted in texts[key]."""
    key, a, b = p
    out = dict(texts)
    out[key] = edit(out[key], a, b, "plant " + key)
    return out


def prove(texts, top, depth, base=None, chparam="", keep=None):
    """Prove every assert of the design `texts` ({name: verilog}) from its initial state: a BMC
    base case of `base` (default depth) steps and a k-induction step of `depth`. Returns
    (ok, log, vcd text or ""); a failing step's trace is written as a VCD."""
    base = depth if base is None else base
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    keepdir = os.environ.get("CDC_FORMAL_DIR")   # keep the copy, the model and the trace there
    if keepdir:
        os.makedirs(keepdir, exist_ok=True)
    with (tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) if not keepdir
          else _Keep(keepdir)) as tmp:
        names = []
        for i, (k, t) in enumerate(texts.items()):
            fn = "f%d_%s.sv" % (i, re.sub(r"\W", "_", k))
            open(os.path.join(tmp, fn), "w").write(t)
            names.append(fn)
        script = YOSYS.format(files=" ".join(names), top=top, chparam=chparam)
        r = subprocess.run(["yosys", "-q", "-p", script], cwd=tmp, capture_output=True, text=True)
        log = r.stdout + r.stderr
        if r.returncode != 0:
            return False, "yosys failed:\n" + log, ""
        vcd = ""
        for mode, k in (("base", base), ("induction", depth)):
            args = ["yosys-smtbmc", "-s", "z3", "--presat", "-t", str(k), "--dump-vcd", "trace.vcd"]
            if mode == "induction":
                args.insert(1, "-i")
            r = subprocess.run(args + ["design.smt2"], cwd=tmp, capture_output=True, text=True)
            log += "== %s (%d steps)\n" % (mode, k) + r.stdout[-6000:] + r.stderr[-2000:]
            if r.returncode != 0 or "Status: PASSED" not in r.stdout:
                if os.path.exists(os.path.join(tmp, "trace.vcd")):
                    vcd = open(os.path.join(tmp, "trace.vcd")).read()
                    if keep:
                        os.makedirs(os.path.dirname(keep), exist_ok=True)
                        open(keep, "w").write(vcd)
                return False, log, vcd
    return True, log, ""


def vcd_table(vcd, wanted):
    """The values of the signals whose hierarchical name ends in one of `wanted`, one row per step
    of a smtbmc trace (vcd text), as printable text."""
    ids, width, order = {}, {}, []
    scope = []
    for ln in vcd.splitlines():
        t = ln.split()
        if not t:
            continue
        if t[0] == "$scope":
            scope.append(t[2])
        elif t[0] == "$upscope":
            scope.pop()
        elif t[0] == "$var":
            name = ".".join(scope[1:] + [t[4]])
            for w in wanted:
                if (name == w or name.endswith("." + w)) and w not in order:
                    ids.setdefault(t[3], []).append(w)
                    width[w] = int(t[2])
                    order.append(w)
    rows, cur, step = [], {}, None
    for ln in vcd.splitlines():
        if ln.startswith("#"):
            if step is not None:
                rows.append((step, dict(cur)))
            step = int(ln[1:])
        elif ln and ln[0] in "01xz" and ln[1:] in ids:
            for w in ids[ln[1:]]:
                cur[w] = ln[0]
        elif ln.startswith("b"):
            v, i = ln[1:].split()
            for w in ids.get(i, []):
                cur[w] = v
    if step is not None:
        rows.append((step, dict(cur)))

    def fmt(w, v):
        if v is None:
            return "-"
        if width[w] == 1 or any(c in v for c in "xz"):
            return v
        return "%d" % int(v, 2)
    cols = [w for w in wanted if w in width]
    out = ["step " + " ".join("%10s" % c[-10:] for c in cols)]
    for st, cur in rows:   # smtbmc writes step k at time 10k (and the clock event at 10k+5)
        if st % 10 == 0:
            out.append("%4d " % (st // 10) + " ".join("%10s" % fmt(c, cur.get(c)) for c in cols))
    return "\n".join(out)


class _Keep:
    def __init__(self, path):
        self.path = os.path.abspath(path)

    def __enter__(self):
        return self.path

    def __exit__(self, *exc):
        return False


class Meter:
    """Wall time and the peak resident set of the yosys/smtbmc children since construction."""

    def __init__(self):
        self.t0 = time.time()

    def report(self):
        rss = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
        return "%.0f s, peak child RSS %.0f MiB" % (time.time() - self.t0, rss / 1024.0)


def run_main(name, proofs, plants, argv, xfail=(), show=None):
    """proofs: [(label, fn() -> (ok, log, vcd))]; plants: [(label, fn)] that must each FAIL.
    xfail: [(label, fn, why)] -- a property with a recorded counterexample in the RTL: it must
    FAIL (its trace is printed, the signals `show` names), and a PROOF of it is an error, so the
    tool is updated when the RTL is fixed. Prints PROVEN/FAILED per proof, caught/NOT caught per
    plant."""
    meter = Meter()
    bad = 0
    for label, fn in proofs:
        ok, log, _ = fn()
        print("%s: %s" % (label, "PROVEN" if ok else "FAILED"))
        if not ok:
            bad += 1
            print(log[-4000:])
    for label, fn, why in xfail:
        ok, log, vcd = fn()
        if ok:
            print("%s: PROVEN, but recorded as a counterexample (%s): update the tool" % (label, why))
            bad += 1
        elif not vcd:
            print("%s: FAILED without a trace" % label)
            print(log[-3000:])
            bad += 1
        else:
            print("%s: COUNTEREXAMPLE (expected: %s)" % (label, why))
            failed = [ln.split("Assert failed in ")[-1] for ln in log.splitlines() if "Assert failed" in ln]
            print("  " + "\n  ".join(failed[-2:]))
            if show:
                print(vcd_table(vcd, show))
    if "--selftest" in argv:
        for label, fn in plants:
            ok, log, vcd = fn()
            caught = not ok and bool(vcd) and "Assert failed" in log
            print("  plant %s: %s" % ("caught" if caught else "NOT caught", label))
            if not caught and not ok:
                print(log[-2000:])
            bad += not caught
        print("%s: selftest %s" % (name, "FAIL" if bad else "PASS"))
    print("%s: %s (%s)" % (name, "FAIL" if bad else "PASS", meter.report()))
    return 1 if bad else 0


SELFTEST = r"""
module st(input wire clk_a, input wire clk_b);
  reg [3:0] a = 0, b = 0;
  always @(posedge clk_a) a <= a + 1'd1;
  always @(posedge clk_b) if (a[0]) b <= a;
  always @* assert (b[0] == (b != 0));
endmodule
module st_top;
  (* anyseq *) reg ca, cb;
  st u(.clk_a(ca), .clk_b(cb));
endmodule
"""


def main():
    # A true property proves, and a planted wrong one fails, through the same flow.
    ok, log, _ = prove({"st": SELFTEST}, "st_top", 4)
    bad = not ok
    print("cdc_formal true property: %s" % ("PROVEN" if ok else "FAILED"))
    if not ok:
        print(log[-3000:])
    nok, _, vcd = prove({"st": SELFTEST.replace("if (a[0]) b <= a", "b <= a")}, "st_top", 4)
    print("cdc_formal planted property: %s" % ("caught" if not nok and vcd else "NOT caught"))
    bad += nok or not vcd
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
