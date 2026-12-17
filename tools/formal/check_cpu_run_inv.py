#!/usr/bin/env python3
"""check_cpu_run_inv.py -- prove the registered download gate (docs/dev/timing.md, "the download gate").

pc9821_rom_loader's own `cpu_run` register replaced the live `ioctl_download && ioctl_index`
term in pc9821_memory_subsystem. Two proofs over the real loader (properties pasted into a copy):

 1. INDUCTION (yosys `sat -tempinduct`, inputs free): cpu_run == (rom_ready && !load_error) and
    download_d implies !rom_ready in every cycle.
 2. EQUIVALENCE (yosys equiv_*) of the loader against its text at BASE: every other output and
    register is unchanged.

Part 1 is the default run. Part 2 (`--history`) needs BASE and exits 2 (SKIP) without it; it
reports NOT proven on the current loader, whose load_error also sets on `short_end`, a term BASE
does not have. --selftest plants defects that must each make a proof FAIL (equivalence plants
only with --history, and only once the clean equivalence holds).

  python3 tools/formal/check_cpu_run_inv.py [--selftest] [--history]
"""
import os
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LOADER = "src/pc9821/core/pc9821_rom_loader.sv"
BASE = "651a1ad1"

PROP = r"""
  // ---- check_cpu_run_inv.py (pasted into a copy; never in the tree) ----
  always @* begin
    assert (cpu_run == (rom_ready && !load_error));
    assert (!(download_d && rom_ready));
    // the subsystem's old cpu_run / loader_owns differ from the new ones only where
    // selected && !download_d
    assert ((cpu_run == (rom_ready && !load_error && !selected)) || (selected && !download_d));
    assert (((mem_valid || !rom_ready) == (selected || mem_valid || !rom_ready)) ||
            (selected && !download_d));
  end
"""

PORT = """    output reg         cpu_run
);"""

INDUCT_PLANTS = [
    ("cpu_run    <= rom_ready_nx && !load_error_nx;", "cpu_run    <= rom_ready && !load_error;"),
    ("    cpu_run      = 1'b0;", "    cpu_run      = 1'b1;"),
    ("  wire rom_ready_nx  = sel_edge ? 1'b0 :", "  wire rom_ready_nx  = 1'b0 ? 1'b0 :"),
]

EQUIV_PLANTS = [
    ("  wire load_error_nx = (bad_word || short_end) ? 1'b1 : (sel_edge ? 1'b0 : load_error);",
     "  wire load_error_nx = sel_edge ? 1'b0 : ((bad_word || short_end) ? 1'b1 : load_error);"),
    ("(saw_download && !selected && !busy && !load_error) ? 1'b1 :",
     "(saw_download && !selected && !load_error) ? 1'b1 :"),
]


def loader_text(plant=None):
    src = open(os.path.join(REPO, LOADER)).read()
    if plant:
        a, b = plant
        if src.count(a) != 1:
            sys.exit("plant anchor must occur exactly once: %r" % a)
        src = src.replace(a, b)
    return src


def yosys(script, files):
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        for name, text in files.items():
            open(os.path.join(tmp, name), "w").write(text)
        r = subprocess.run(["yosys", "-p", script], cwd=tmp, capture_output=True, text=True)
    return r


def prove_induct(plant=None):
    src = loader_text(plant)
    k = src.rindex("endmodule")
    src = src[:k] + PROP + src[k:]
    script = ("read_verilog -sv -formal l.sv; hierarchy -top pc9821_rom_loader; proc; "
              "chformal -lower; flatten; memory; opt_clean; setundef -undriven -anyseq; "
              "opt -fast; sat -tempinduct -prove-asserts -set-def-inputs -set-def-formal "
              "-seq 1 -set-at 1 reset 1 -maxsteps 4 -verify")
    r = yosys(script, {"l.sv": src})
    return r.returncode == 0, r.stdout[-2000:] + r.stderr[-800:]


def prove_equiv(plant=None):
    old = subprocess.run(["git", "show", "%s:%s" % (BASE, LOADER)], cwd=REPO,
                         capture_output=True, text=True)
    if old.returncode:
        sys.exit("git show failed: " + old.stderr)
    new = loader_text(plant)
    i = new.find("    output wire        saw_download,\n")
    j = new.find(PORT)
    if i < 0 or j < i:
        sys.exit("the cpu_run port declaration moved; re-point PORT")
    new = new[:i] + "    output wire        saw_download\n);\n  reg cpu_run;" + new[j + len(PORT):]
    old_t = old.stdout.replace("module pc9821_rom_loader", "module eqv_old", 1)
    new_t = new.replace("module pc9821_rom_loader", "module eqv_new", 1)
    script = ("read_verilog -sv old.sv new.sv; proc; opt_clean; memory -nomap; flatten; "
              "equiv_make eqv_old eqv_new eq; hierarchy -top eq; "
              "equiv_simple -seq 2; equiv_induct -seq 2; equiv_status -assert")
    r = yosys(script, {"old.sv": old_t, "new.sv": new_t})
    ok = r.returncode == 0 and "Equivalence successfully proven!" in r.stdout
    summary = [ln.strip() for ln in r.stdout.splitlines() if "are proven" in ln]
    return ok, (summary[-1] if summary else r.stdout[-1500:] + r.stderr[-800:]), r.stdout + r.stderr


def equiv_failed(log):
    """equiv_status -assert reports a failed equivalence as unproven $equiv cells."""
    return "unproven $equiv cells" in log


def main():
    bad = 0
    history = "--history" in sys.argv
    if history and subprocess.run(["git", "cat-file", "-e", BASE + "^{commit}"], cwd=REPO,
                                  capture_output=True).returncode:
        print("SKIP: --history needs revision %s (the loader before the cut), which this clone "
              "does not hold" % BASE)
        sys.exit(2)
    ok, log = prove_induct()
    print("rom_loader cpu_run == rom_ready && !load_error, download_d -> !rom_ready, "
          "old/new gate differ only at selected && !download_d: %s" % ("PROVEN" if ok else "FAILED"))
    if not ok:
        print(log)
    bad += not ok
    equiv_ok = False
    if history:
        equiv_ok, msg, _ = prove_equiv()
        print("rom_loader vs %s (every output and register but cpu_run): %s (%s)"
              % (BASE, "PROVEN" if equiv_ok else "NOT proven", msg))
        bad += not equiv_ok
    if "--selftest" in sys.argv:
        for p in INDUCT_PLANTS:
            pok, plog = prove_induct(p)
            pok = pok or "proof did fail" not in plog
            print("  induct plant %s: %s" % ("NOT caught" if pok else "caught", p[1].strip()[:64]))
            bad += pok
        if history and not equiv_ok:
            print("  equiv plants not run: a plant caught by a failing clean proof proves nothing")
        for p in (EQUIV_PLANTS if equiv_ok else []):
            pok, _, plog = prove_equiv(p)
            pok = pok or not equiv_failed(plog)
            print("  equiv plant %s: %s" % ("NOT caught" if pok else "caught", p[1].strip()[:64]))
            bad += pok
        print("check_cpu_run_inv: selftest %s" % ("FAIL" if bad else "PASS"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
