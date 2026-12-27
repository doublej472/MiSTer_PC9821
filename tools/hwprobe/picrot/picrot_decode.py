#!/usr/bin/env python3
"""picrot_decode.py - decode a PICROT capture (tools/hwprobe/picrot/picrot.s): which of IR0 (INT 08h)
and IR2 (INT 0Ah) the master 8259 delivers first after each OCW2 sequence, against each reference.

    picrot_decode.py CAPTURE [CAPTURE2]   one capture, or two (core first, then the machine)
    picrot_decode.py --v2 CAPTURE [...]   PICROT2 captures (PICP.TXT, PICR.TXT: picrot2.inc)
    picrot_decode.py --selftest

THE PREDICTIONS (the first vector; 08 = pry 0, 0A = pry 1 or 2):
  row   8259A data sheet  QEMU i8259.c  NP2kai io/pic.c  MAME pic8259.cpp  this RTL (pc9821_pic.sv)
  R0    08                08            08               08                08          (the control)
  RA    08                08            08               0A                08          (80h, ISR empty)
  RB    08                08            0A               0A                08          (80h, IR0 in service)
  RC0   0A                0A            0A               0A                0A          (C1h: the control)
  RC    0A                0A            0A               08                0A          (C1h then 00h)
The data sheet: 80h sets the rotate-in-AEOI mode and does not move the pointer, 00h clears it.
QEMU: `s->rotate_on_auto_eoi = cmd >> 2;` (i8259.c:258-261). NP2kai: 80h rotates past the
first in-service level only when the ISR is non-empty (pic.c:291-310). MAME: 80h steps the
pointer by one (pic8259.cpp:305-306) and 00h resets it to 0 (:285). The RTL: NP2kai's rotate for
the EOI forms, but 80h leaves the pointer even with a level in service (the Xe10's RB rows,
docs/probes/XAUTO-XE10-PICROT.TXT), so it predicts the data sheet's column. RA and RB together
separate the data sheet/QEMU/RTL, NP2kai and MAME. docs/probes/core/XAUTO-CORE-PICROT-fbd1d1a7-s10.TXT
is a core older than that RTL (its RB reads 0A).
"""
from __future__ import annotations

import re
import sys

REFS = ("datasheet", "QEMU", "NP2kai", "MAME", "RTL")
PRED = {"R0": ("08", "08", "08", "08", "08"), "RA": ("08", "08", "08", "0A", "08"),
        "RB": ("08", "08", "0A", "0A", "08"), "RC0": ("0A", "0A", "0A", "0A", "0A"),
        "RC": ("0A", "0A", "0A", "08", "0A")}
ROW = re.compile(r"^ROW (\w+)\s+tr=(\w+) irr=(\w+) order= (.*?)n=(\w+) pre=(\w+) tmo=(\w+)")


def parse(text: str) -> dict:
    cap = {"rows": [], "state": None, "restore": None, "done": False}
    for raw in text.splitlines():
        line = raw.strip()
        m = ROW.match(line)
        if m:
            name, tr, irr, order, n, pre, tmo = m.groups()
            cap["rows"].append({"name": name, "tr": tr, "irr": irr, "order": order.split(),
                                "n": int(n, 16), "pre": pre, "tmo": int(tmo, 16)})
        elif line.startswith("STATE "):
            cap["state"] = line
        elif line.startswith("RESTORE "):
            cap["restore"] = line
        elif line == "PICROT DONE":
            cap["done"] = True
    return cap


def report(cap) -> list:
    out = [cap["state"] or "STATE missing"]
    out.append("row  tr  irr  order        | " + " ".join("%-9s" % r for r in REFS) + " -> agrees with")
    by = {}
    for r in cap["rows"]:
        first = r["order"][0] if r["order"] else None
        p = PRED.get(r["name"])
        if r["tmo"] or first is None or p is None:
            v = "VOID (tmo=%X: 2 = IRR never showed both, 4 = fewer than two vectors; pre=%s)" % (r["tmo"], r["pre"])
        else:
            v = ", ".join(ref for ref, x in zip(REFS, p) if x == first) or "NONE"
        by.setdefault(r["name"], []).append(first)
        out.append("%-4s %-3s %-4s %-12s | %s -> %s" % (
            r["name"], r["tr"], r["irr"], " ".join(r["order"]) or "-",
            " ".join("%-9s" % x for x in (p or ("?",) * 5)), v))
    for name, firsts in by.items():
        if len(set(firsts)) > 1:
            out.append("  %s: the trials DISAGREE (%s)" % (name, " ".join(str(f) for f in firsts)))
    ra = by.get("RA", [None])[0]
    rb = by.get("RB", [None])[0]
    if ra and rb:
        model = {("08", "08"): "the data sheet / QEMU / this RTL (the pointer never moves on 80h)",
                 ("08", "0A"): "NP2kai (80h rotates only with a level in service)",
                 ("0A", "0A"): "MAME (80h always steps the pointer)"}.get((ra, rb), "none of the references")
        out.append("verdict (RA, RB) = (%s, %s): %s" % (ra, rb, model))
    out.append(cap["restore"] or "RESTORE missing")
    if not cap["done"]:
        out.append("NOT DONE")
    return out


def plant(ref: str) -> str:
    i = REFS.index(ref)
    L = ["PICROT v1", "STATE imr=7D isr=00 irr=00 pit0st=B0 periodic=00"]
    for name in ("R0", "RA", "RB", "RC0", "RC"):
        f = PRED[name][i]
        s = "0A" if f == "08" else "08"
        for tr in (1, 2, 3):
            L.append("ROW %-3s tr=%02X irr=05 order= %s %s n=02 pre=%s tmo=00" % (
                name, tr, f, s, "01" if name == "RB" else "FF"))
    L += ["RESTORE IMR was=7D now=7D vectors OK", "PICROT DONE"]
    return "\r\n".join(L) + "\r\n"


def selftest() -> int:
    bad = 0
    for ref in REFS:
        rep = report(parse(plant(ref)))
        rows = [ln for ln in rep if " -> " in ln and not ln.startswith("row")]
        if len(rows) != 15 or not all(ref in ln.split(" -> ")[1] for ln in rows):
            print("selftest %s: %s" % (ref, rows))
            bad += 1
    want = {"datasheet": "this RTL", "RTL": "this RTL", "NP2kai": "NP2kai", "MAME": "MAME"}
    for ref, w in want.items():
        if not any(ln.startswith("verdict") and w in ln for ln in report(parse(plant(ref)))):
            bad += 1
    print("selftest: %s" % ("PASS" if not bad else "FAIL"))
    return 1 if bad else 0


ROW2 = re.compile(r"^ROW (\w+)\s+(tr=.*)$")
# MAME's poll bytes for PL1 and PL2 (picrot2.inc's header: pic8259.cpp:190-212).
MAME_B = {"PL1": "0000", "PL2": "800401010082"}


def parse2(text: str) -> dict:
    cap = {"rows": [], "state": None, "mode": None, "restore": None, "done": False, "skip": None}
    for raw in text.splitlines():
        line = raw.strip()
        m = ROW2.match(line)
        if m:
            row = {"name": m.group(1)}
            row.update(kv.split("=", 1) for kv in m.group(2).split() if "=" in kv)
            cap["rows"].append(row)
        elif line.startswith("STATE "):
            cap["state"] = line
        elif line.startswith("MODE "):
            cap["mode"] = line
        elif line.startswith("RESTORE "):
            cap["restore"] = line
        elif line.startswith("PICROT2 SKIP"):
            cap["skip"] = line
        elif line == "PICROT2 DONE":
            cap["done"] = True
    return cap


def note2(r) -> str:
    """What one PICROT2 row says, from its own fields."""
    n, b = r["name"], r.get("b", "--")
    if r.get("tmo", "00") == "08":
        return "SKIP (PIT channel 0 not periodic)"
    if r.get("tmo", "00") != "00":
        return "VOID tmo=%s" % r["tmo"]
    if n in MAME_B:
        if b == MAME_B[n]:
            return "poll as MAME"
        if b[:2] == r.get("irr0"):
            return "poll not implemented: the read returns the IRR"
        return "poll bytes %s (MAME %s)" % (b, MAME_B[n])
    if n == "PL3":
        return ("OCW3 0A after 0C: reads the IRR" if b[:2] == r.get("irr0") else
                "OCW3 0A after 0C: reads %s (IRR %s)" % (b, r.get("irr0")))
    if n in ("SM", "SM0"):
        return "IR2 %s with IR0 in service" % ("delivered" if r.get("n2") not in ("--", "00") else "blocked")
    if n == "IC":
        return "ICW1 %s the ISR (isr=%s, pre=%s)" % ("keeps" if r.get("isr") == r.get("pre") != "00" else "clears",
                                                     r.get("isr"), r.get("pre"))
    if n in ("AE0", "AE"):
        return "ISR at entry %s, after %s" % (r.get("i0"), r.get("isr"))
    if n in ("LT0", "LT"):
        return "%s IR0 entries in 30 ms%s" % (r.get("n0"), ", storm" if r.get("storm") == "01" else "")
    return ""


def report2(cap) -> list:
    out = [cap["mode"] or "MODE missing", cap["state"] or "STATE missing"]
    if cap["skip"]:
        out.append(cap["skip"])
    by = {}
    for r in cap["rows"]:
        keys = ("tr", "irr0", "b", "irr", "isr", "pre", "n0", "n2", "i0", "i2", "storm", "eoi", "tmo")
        out.append("%-4s %s | %s" % (r["name"], " ".join("%s=%s" % (k, r.get(k, "?")) for k in keys), note2(r)))
        by.setdefault(r["name"], []).append(note2(r))
    for name, notes in by.items():
        if len(set(notes)) > 1:
            out.append("  %s: the trials DISAGREE" % name)
    rs = cap["restore"] or "RESTORE missing"
    m = re.search(r"was=(\w+) now=(\w+) isr=(\w+)(?: simr was=(\w+) now=(\w+))? vectors (\w+)", rs)
    ok = (bool(m) and m.group(1) == m.group(2) and m.group(3) == "00" and m.group(4) == m.group(5)
          and m.group(6) == "OK")
    out.append("%s -> %s" % (rs, "restored" if ok else "NOT RESTORED"))
    if not cap["done"]:
        out.append("NOT DONE")
    return out


def selftest2() -> int:
    t = ("PICROT2 v1\r\nMODE rows=PL1\r\nSTATE imr=7D isr=00 irr=00 pit0st=36 periodic=01\r\n"
         "ROW PL1 tr=01 irr0=05 b=0505 irr=05 isr=00 pre=-- n0=-- n2=-- i0=-- i2=-- storm=00 eoi=00 tmo=00\r\n"
         "ROW PL2 tr=01 irr0=05 b=800401010082 irr=00 isr=00 pre=-- n0=-- n2=-- i0=-- i2=-- storm=00 eoi=00 tmo=00\r\n"
         "ROW SM  tr=01 irr0=04 b=-- irr=00 isr=00 pre=01 n0=-- n2=01 i0=01 i2=05 storm=00 eoi=00 tmo=00\r\n"
         "ROW LT  tr=01 irr0=-- b=-- irr=-- isr=-- pre=-- n0=-- n2=-- i0=-- i2=-- storm=00 eoi=00 tmo=08\r\n"
         "RESTORE IMR was=7D now=7D isr=00 simr was=71 now=71 vectors OK\r\nPICROT2 DONE\r\n")
    rep = report2(parse2(t))
    want = ("poll not implemented", "poll as MAME", "IR2 delivered", "SKIP", "-> restored")
    bad = [w for w in want if not any(w in ln for ln in rep)]
    if bad:
        print("selftest v2: missing %s in %s" % (bad, rep))
    return len(bad)


def main(argv) -> int:
    if len(argv) == 2 and argv[1] == "--selftest":
        return selftest() | (1 if selftest2() else 0)
    if len(argv) >= 3 and argv[1] == "--v2":
        for p in argv[2:]:
            print("==== " + p)
            print("\n".join(report2(parse2(open(p, "rb").read().decode("ascii", "replace")))))
        return 0
    if len(argv) not in (2, 3):
        print(__doc__)
        return 2
    for p in argv[1:]:
        print("==== " + p)
        print("\n".join(report(parse(open(p, "rb").read().decode("ascii", "replace")))))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
