#!/usr/bin/env python3
"""check_win0_moved_inv.py -- prove, by induction over the REAL pc9821_iobus (devices stubbed with
free outputs, tools/formal/iobus_formal.py), that the registered `win0_sel_moved` equals
`win0_sel != 8'h08` in every reachable cycle, the reset included (docs/dev/timing.md C7-head).

--selftest plants defects that must each make the proof FAIL.

  python3 tools/formal/check_win0_moved_inv.py [--selftest]
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import iobus_formal  # noqa: E402

PROP = r"""
  // ---- check_win0_moved_inv.py (pasted into a copy; never in the tree) ----
  always @* if (!reset) assert (win0_sel_moved == (win0_sel != 8'h08));
"""

PLANTS = [
    ("win0_sel_moved <= (next_win0 != 8'h08);", "win0_sel_moved <= (win0_sel != 8'h08);"),
    ("win0_sel_moved <= 1'b0;", "win0_sel_moved <= 1'b1;"),
    ("                win0_sel       <= next_win0;\n",
     "                win0_sel       <= next_win0 | 8'h01;\n"),
]


def prove(plant=None):
    return iobus_formal.prove_property(PROP, [plant] if plant else [])


def main():
    ok, log = prove()
    print("iobus win0_sel_moved == (win0_sel != 8'h08): %s" % ("PROVEN" if ok else "FAILED"))
    bad = 0 if ok else 1
    if not ok:
        print(log[-3000:])
    if "--selftest" in sys.argv:
        for p in PLANTS:
            pok, plog = prove(p)
            pok = pok or "proof did fail" not in plog
            print("  plant %s: %s" % ("NOT caught" if pok else "caught", p[1].strip()[:60]))
            bad += pok
        print("check_win0_moved_inv: selftest %s" % ("FAIL" if bad else "PASS"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
