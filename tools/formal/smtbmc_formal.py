#!/usr/bin/env python3
"""smtbmc_formal.py -- the shared back end of the yosys-smtbmc proofs over REAL module text
(tools/formal/check_line_doubler_inv.py, tools/formal/check_video_fifo_inv.py, tools/formal/check_interlacer_ring.py).

A proof is a module copy with a property block pasted before its `endmodule`: yosys writes it as
SMT-LIB2 (memories stay SMT arrays), yosys-smtbmc runs the base case (BMC from the power-up
values, `depth` steps) and the induction step (`depth` consecutive states satisfying every
assertion imply the next), z3 as the solver. Both must pass for PROVEN.

  python3 tools/formal/smtbmc_formal.py --selftest
"""
import os
import re
import resource
import subprocess
import sys
import tempfile
import time

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def replace_once(text, a, b, what):
    if text.count(a) != 1:
        sys.exit("%s anchor must occur exactly once (found %d): %r" % (what, text.count(a), a))
    return text.replace(a, b)


def module_text(rel, plants=(), drop=()):
    """The module at rel with each (anchor, replacement) plant applied, each `drop` anchor removed,
    and its simulation-only blocks removed."""
    src = open(os.path.join(REPO, rel)).read()
    for a, b in plants:
        src = replace_once(src, a, b, "plant")
    for a in drop:
        src = replace_once(src, a, "", "drop")
    return re.sub(r"// synthesis translate_off.*?// synthesis translate_on", "", src, flags=re.S)


def paste(src, prop, module=None):
    """src with prop pasted before the endmodule of `module` (the last module when None)."""
    if module is None:
        k = src.rindex("endmodule")
    else:
        m = re.search(r"^\s*module\s+%s\b" % re.escape(module), src, re.M)
        if not m:
            sys.exit("module %s not found" % module)
        k = src.index("endmodule", m.end())
    return src[:k] + prop + src[k:]


def _status(log):
    m = re.findall(r"Status: (PASSED|FAILED|PREUNSAT|ERROR)", log)
    return m[-1] if m else "ERROR"


def run(text, top, depth, name="proof", step_depth=None, keep=None, solver="z3", bmc_only=False,
        timeout=None):
    """Prove text's assertions. Returns a dict: ok, base, step (smtbmc status strings), secs,
    peak_mb (the largest child), log, vcd (the failing trace's text, or "")."""
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    t0 = time.time()
    res = {"base": "SKIP", "step": "SKIP", "vcd": "", "log": ""}
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        open(os.path.join(tmp, "m.sv"), "w").write(text)
        y = subprocess.run(["yosys", "-q", "-p",
                            "read_verilog -sv -formal m.sv; prep -top %s; async2sync; dffunmap; "
                            "write_smt2 -wires m.smt2" % top],
                           cwd=tmp, capture_output=True, text=True)
        if y.returncode:
            sys.exit("%s: yosys did not write the model:\n%s" % (name, (y.stdout + y.stderr)[-3000:]))
        logs = []
        kinds = [("base", ["-t", str(depth)])]
        if not bmc_only:
            kinds.append(("step", ["-i", "-t", str(step_depth or depth)]))
        for kind, args in kinds:
            vcd = os.path.join(tmp, kind + ".vcd")
            try:
                r = subprocess.run(["yosys-smtbmc", "-s", solver, "--presat"] + args +
                                   ["--dump-vcd", vcd, "m.smt2"],
                                   cwd=tmp, capture_output=True, text=True, timeout=timeout)
                log = r.stdout + r.stderr
            except subprocess.TimeoutExpired:
                logs.append("== %s ==\nTIMEOUT after %s s" % (kind, timeout))
                res[kind] = "TIMEOUT"
                break
            logs.append("== %s ==\n%s" % (kind, log[-4000:]))
            res[kind] = _status(log)
            if res[kind] == "ERROR":
                sys.exit("%s: yosys-smtbmc %s did not finish:\n%s" % (name, kind, log[-3000:]))
            if res[kind] != "PASSED":
                if os.path.exists(vcd):
                    res["vcd"] = open(vcd).read()
                break
        if keep:
            os.makedirs(keep, exist_ok=True)
            for f in os.listdir(tmp):
                os.replace(os.path.join(tmp, f), os.path.join(keep, f))
    res["log"] = "\n".join(logs)
    src_lines = text.splitlines()
    res["failed"] = sorted({src_lines[int(n) - 1].strip()
                            for n in re.findall(r"Assert failed in \S+: m\.sv:(\d+)\.", res["log"])
                            if int(n) <= len(src_lines)})
    res["ok"] = res["base"] == "PASSED" and res["step"] == "PASSED"
    res["secs"] = time.time() - t0
    res["peak_mb"] = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1024.0
    return res


def run_sat(text, top, depth, name="proof"):
    """The same proof through yosys' own bit-level SAT (`sat -tempinduct`, MiniSAT): every
    register's power-up value from its initializer, $anyconst held, every assumption applied,
    induction to `depth` steps. For arithmetic-heavy properties over register-only designs (no
    RAM left in the model), where it is much faster than z3 on the SMT-LIB2 model."""
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    t0 = time.time()
    res = {"vcd": "", "failed": []}
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        open(os.path.join(tmp, "m.sv"), "w").write(text)
        script = ("read_verilog -sv -formal m.sv; prep -top %s -flatten; memory; opt_clean; "
                  "async2sync; sat -tempinduct -prove-asserts -set-assumes -set-def-inputs "
                  "-set-def-formal -maxsteps %d -dump_vcd cex.vcd -verify" % (top, depth))
        r = subprocess.run(["yosys", "-q", "-p", script], cwd=tmp, capture_output=True, text=True)
        log = r.stdout + r.stderr
        if r.returncode and "proof did fail" not in log and "failed" not in log.lower():
            sys.exit("%s: yosys sat did not reach the proof:\n%s" % (name, log[-3000:]))
        if r.returncode and os.path.exists(os.path.join(tmp, "cex.vcd")):
            res["vcd"] = open(os.path.join(tmp, "cex.vcd")).read()
    res["ok"] = r.returncode == 0
    res["base"] = res["step"] = "PASSED" if res["ok"] else "FAILED"
    res["log"] = log[-4000:]
    res["secs"] = time.time() - t0
    res["peak_mb"] = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1024.0
    return res


def vcd_values(vcd, names):
    """{name: [value per step]} for the signals named (the last path component matched, at the
    top scope), from a yosys-smtbmc VCD: one value per step, sampled at the step's timestamp
    (#0, #10, ..; the clock's half-step stamps are skipped). x/z read as 0."""
    ids, out, cur, stamp = {}, {}, {}, None
    depth = 0
    lines = vcd.splitlines() + ["#end"]

    def flush():
        if stamp is not None and stamp % 10 == 0:
            for nm in names:
                out.setdefault(nm, []).append(cur.get(nm, 0))
    for line in lines:
        t = line.split()
        if not t:
            continue
        if t[0] == "$scope":
            depth += 1
        elif t[0] == "$upscope":
            depth -= 1
        elif t[0] == "$var":
            if t[4] in names and depth <= 1:
                ids.setdefault(t[3], t[4])
        elif t[0].startswith("#"):
            flush()
            stamp = int(t[0][1:]) if t[0][1:].isdigit() else None
        elif t[0][0] == "b" and len(t) == 2 and t[1] in ids:
            cur[ids[t[1]]] = int(re.sub("[xz]", "0", t[0][1:]), 2)
        elif t[0][0] in "01xz" and t[0][1:] in ids:
            cur[ids[t[0][1:]]] = 1 if t[0][0] == "1" else 0
    return out


def fmt(res):
    return "base %s, step %s, %.0f s, peak %.0f MB" % (res["base"], res["step"], res["secs"],
                                                      res["peak_mb"])


def selftest():
    """A two-bit counter that skips 3: `c != 3` is inductive at depth 1; a planted reachable 3 is
    caught by the base case, an unreachable-but-not-excluded state by the step."""
    good = """module t(input clk, input go);
  reg [2:0] c = 3'd0;
  always @(posedge clk) if (go) c <= (c == 3'd2) ? 3'd0 : c + 3'd1;
  always @* assert (c != 3'd3);
endmodule
"""
    bad = 0
    r = run(good, "t", 3, "selftest")
    bad += not r["ok"]
    r = run(good.replace("(c == 3'd2)", "(c == 3'd3)"), "t", 5, "selftest")
    bad += r["ok"] or r["base"] != "FAILED" or not r["vcd"]
    v = vcd_values(r["vcd"], ["c"])
    bad += v.get("c", [None])[-1] != 3
    r = run(good.replace("if (go) c <=", "c <= (c == 3'd4) ? (go ? 3'd3 : 3'd4) : !go ? c :"),
            "t", 3, "selftest")
    bad += r["ok"] or r["base"] != "PASSED" or r["step"] != "FAILED"
    print("smtbmc_formal: selftest %s" % ("FAIL" if bad else "PASS"))
    return bad


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(1 if selftest() else 0)
    print(__doc__)
