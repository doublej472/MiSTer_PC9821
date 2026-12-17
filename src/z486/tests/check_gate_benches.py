#!/usr/bin/env python3
"""Fail when a tests/tb_*.sv bench is built by no `make test-release` target.

Reads the command lines a forced dry run of test-release prints
(`make -n -B test-release`, sub-makes included) and looks for each bench's
file name in them.  A bench that needs an input the tree does not carry is
listed in EXTERNAL with that input; it is reported, never silently skipped.
"""
import subprocess
import sys
from pathlib import Path

TESTS = Path(__file__).resolve().parent

# Benches whose run needs a file from outside this tree.
EXTERNAL = {
    "tb_test386.sv": "test386.asm/test386.bin (test386 build output, not in the tree)",
    "tb_x87_testfloat.sv": "Berkeley TestFloat's testfloat_gen (TESTFLOAT_GEN)",
}


def main():
    dry = subprocess.run(["make", "-n", "-B", "--no-print-directory", "test-release"],
                         cwd=TESTS, capture_output=True, text=True)
    if dry.returncode != 0:
        print(dry.stdout[-2000:], dry.stderr[-2000:])
        print("check_gate_benches: FAIL (make -n test-release failed)")
        return 1
    text = dry.stdout
    benches = sorted(p.name for p in TESTS.glob("tb_*.sv"))
    missing = [b for b in benches if b not in text and b not in EXTERNAL]
    for b in sorted(EXTERNAL):
        if b in benches:
            gated = "built by test-release" if b in text else "NOT in test-release"
            print(f"check_gate_benches: {b}: needs {EXTERNAL[b]}; {gated}")
    for b in missing:
        print(f"check_gate_benches: {b} is built by no test-release target")
    if missing:
        print("check_gate_benches: FAIL")
        return 1
    print(f"check_gate_benches: PASS ({len(benches) - len(EXTERNAL)} benches gated)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
