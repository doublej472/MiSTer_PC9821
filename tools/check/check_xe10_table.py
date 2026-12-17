#!/usr/bin/env python3
"""Re-derive every value of the Xe10 class table (tools/gen/xe10_classes.csv) from its cited capture row.

Each row's capture line is parsed with tools/hwprobe/xe10t/xe10t_decode.py; the check fails when the
line is not a timed row of an allowed capture family, its phase or display mode is not the row's,
the decoder's value for the quantity (pit/pito/art/net/pair/rwipe) is not the row's `ns`, a latency
class cites anything but `net` (or a rate class cites `net`), or the RDLAT shape verdict differs
from the class's.

pito is the decoder's pit_o_ns: the row's PIT time less the window's fixed part O (the latch
reads, pushad/call/popad, setup and post: xe10t_decode.py window_overhead), over n. The gross pit
keeps O / n, so the same store reads higher at n = 512 than at n = 8192; pito compares rows of
any n. A capture with no window O (no `R CAL WINDOW`, no single-instruction case) has no pito.
rwipe's S..F interval also holds the step's call, prologue and pre-fill code and the stamps
(tools/hwprobe/rwipe/rwipe.s), which no control removes; the in-blank floor of the same fill
(314 ticks, 255.5 ns a word) against XE10T's loop-timed RMWSTOSW bounds that share on the Xe10
to about one tick per step.

Usage:
  tools/check/check_xe10_table.py              check the table (exit 1 on any failure)
  tools/check/check_xe10_table.py --selftest   the rules on planted rows
"""
from __future__ import annotations

import copy
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "gen"))
sys.path.insert(0, str(ROOT / "tools/hwprobe/xe10t"))
import gen_xe10_table as gen  # noqa: E402
import xe10t_decode as dec  # noqa: E402

ARTIC_HZ = 307200
RWIPE_WORDS = 4000

FAMILIES = {
    ("gvram", "rd_plain_1w"): {"RDLAT": ("GRW",), "MISAL2": ("GRW_0",), "CELLS": ("BRW",)},
    ("gvram", "rd_plain_2w"): {"RDLAT": ("GRD",), "MISAL2": ("GRD_0", "GRW_1"), "CELLS": ("BRD",)},
    ("gvram", "rd_tcr_1w"):   {"RDLAT": ("TCRW",), "MISAL2": ("TCRW_0",)},
    ("gvram", "rd_tcr_2w"):   {"MISAL2": ("TCRW_1",), "CELLS": ("TCRWM", "TCRD")},
    ("gvram", "wr_plain_1w"): {"RDLAT": ("GW",), "MISAL": ("PLN_W0",), "GVRAM": ("W16",), "CELLS": ("BW",)},
    ("gvram", "wr_plain_2w"): {"MISAL": ("PLN_D0", "PLN_W1"), "GVRAM": ("W32",), "CELLS": ("GWM", "GD", "BD")},
    ("gvram", "wr_tdw_1w"):   {"RDLAT": ("TDW",), "MISAL": ("TDW_W0", "TDW_W3"), "GRCG": ("TDW16",)},
    ("gvram", "wr_tdw_2w"):   {"MISAL": ("TDW_D0", "TDW_W1"), "GRCG": ("TDW32",), "CELLS": ("TDWM", "TDD")},
    ("gvram", "wr_rmw_1w"):   {"RDLAT": ("RMW",), "MISAL": ("RMW_W0",), "GRCG": ("RMWSTOSW",),
                               "RWIPE": ("FILL",)},
    ("gvram", "wr_rmw_2w"):   {"MISAL": ("RMW_D0", "RMW_W1"), "GRCG": ("RMW32",), "CELLS": ("RMWM", "RMD")},
    ("tram", "rd_1w"):        {"RDLAT": ("XCR", "XCRS", "XARS"), "MISAL2": ("XCR_0", "XAR_0"),
                               "CELLS": ("XCR", "XCRS", "XARS")},
    ("tram", "rd_2w"):        {"MISAL2": ("XCR_1", "XAR_1"), "CELLS": ("XCRM",)},
    ("tram", "wr_1w"):        {"RDLAT": ("XCW", "XCWS", "XAWS"), "MISAL2": ("XCW_0", "XAW_0", "XCB_0"),
                               "CELLS": ("XCW", "XCWS", "XAWS")},
    ("tram", "wr_2w"):        {"MISAL2": ("XCW_1", "XAW_1"), "CELLS": ("XCWM",)},
    ("pegc", "rd"):           {"RDLAT": ("PKR",), "MISAL2": ("PKR_0", "PKR_1"), "CELLS": ("PKR",),
                               "PKAB": ("PKR", "PKRF")},
    ("pegc", "wr"):           {"RDLAT": ("PKW",), "MISAL2": ("PKW_0", "PKD_0"), "CELLS": ("PKW",),
                               "PKAB": ("PKW", "PKW_0", "PKW1ST", "PKWAFT", "PKWLATE", "PKDF")},
}
CELLS_MODE = {"31": "31", "3P": "48", "48": "48", "2P": "24P"}


class Captures:
    def __init__(self):
        self._c = {}

    def get(self, rel: str):
        if rel not in self._c:
            path = ROOT / rel
            data = path.read_bytes()
            if "RWIPE" in path.name:
                self._c[rel] = ("rwipe", data.decode("latin-1").splitlines())
            else:
                cap = dec.parse(data, path.name)
                dec.analyse(cap)
                self._c[rel] = ("xe10t", cap)
        return self._c[rel]


def tag_cell(sec: str, tag: str):
    """-> (family, mode, phase) of a capture tag, phase O folded into V."""
    if sec == "RDLAT":
        m = re.fullmatch(r"([A-Z]+)_(24|31|48)([OAV])", tag)
        if not m:
            return None
        fam, mode, ph = m.groups()
    elif sec == "CELLS":
        m = re.fullmatch(r"([A-Z]+)_(31|2P|3P|48)([AV])", tag)
        if not m:
            return None
        fam, mode, ph = m.group(1), CELLS_MODE[m.group(2)], m.group(3)
    elif sec == "PKAB":
        m = re.fullmatch(r"(.+)_(M|R|FA|FV|C|N|D)([1-9])", tag)
        if not m:
            return None
        fam, mode, ph = m.group(1), "24", "V" if m.group(2) == "FV" else "A"
    elif sec in ("MISAL", "MISAL2"):
        m = re.fullmatch(r"(.+)_([OAV])", tag)
        if not m:
            return None
        fam, ph = m.groups()
        mode = "24"
    else:
        fam, mode, ph = tag, "24", "O"
    return fam, mode, "V" if ph == "O" else ph


def derive(row: dict, caps: Captures) -> tuple[float | None, str | None]:
    kind, obj = caps.get(row["source"])
    line = int(row["line"])
    q = row["quantity"]
    fams = FAMILIES.get((row["device"], row["cls"]))
    if fams is None:
        return None, f"no capture families for class {row['device']}/{row['cls']}"
    if kind == "rwipe":
        if q != "rwipe" or "RWIPE" not in fams:
            return None, "an RWIPE capture is cited only as the rwipe fill of a GRCG RMW word class"
        if not (1 <= line <= len(obj)):
            return None, f"line {line} is past the capture"
        toks = obj[line - 1].split()
        if toks[:2] != ["RWIPE", "STEP"]:
            return None, f"line {line} is not an RWIPE STEP line"
        kv = dict(t.split("=", 1) for t in toks[2:] if "=" in t)
        cell_mode = row["mode"] if row["basis"] == "measured" else row["basis"][-2:]
        if row["phase"] != "A" or cell_mode != "24":
            return None, "the wipe's fill steps run on graphics lines at 24 kHz (phase A, mode 24)"
        return (int(kv["F"], 16) - int(kv["S"], 16)) * 1e9 / ARTIC_HZ / RWIPE_WORDS, None
    if q == "rwipe":
        return None, "rwipe cites an RWIPE capture"
    rr = [r for r in obj.rows if r["line"] == line]
    if not rr or rr[0]["kind"] != "R":
        return None, f"line {line} is not an R row"
    r = rr[0]
    if r.get("refused") or "CONTROL-MISMATCH" in r["flags"]:
        return None, f"line {line} ({r['tag']}) is refused by the decoder ({','.join(r['flags'])})"
    if r["nop"] != 0:
        return None, f"line {line} ({r['tag']}) is nop={r['nop']}, the table takes nop 0"
    tags = fams.get(r["sec"])
    if tags is None:
        return None, f"line {line} is section {r['sec']}, which class {row['cls']} does not cite"
    cell = tag_cell(r["sec"], r["tag"])
    if cell is None or cell[0] not in tags:
        return None, f"line {line} tag {r['tag']} is not one of {row['cls']}'s families {tags}"
    if (cell[1], cell[2]) != (row["mode"] if row["basis"] == "measured" else row["basis"][-2:],
                              row["phase"]):
        return None, (f"line {line} tag {r['tag']} is mode {cell[1]} phase {cell[2]}, the row is "
                      f"{row['mode']}{row['phase']} ({row['basis']})")
    if q == "pit":
        return r["pit_ns"], None
    if q == "pito":
        if "pit_o_ns" not in r:
            return None, f"line {line} ({r['tag']}): the capture has no window O (no R CAL WINDOW, no single-instruction case)"
        return r["pit_o_ns"], None
    if q == "pair":
        if not cell[0].endswith("_W3"):
            return None, f"pair cites a word-across-a-dword row (a _W3 tag), not {r['tag']}"
        return r["pit_ns"] / 2, None
    if q == "art":
        return r["gross_ns"], None
    if q == "net":
        return r["pit_ns"] - r["ctl_pit_ns"], None
    return None, f"quantity {q!r}"


def rdlat_shape(row: dict, caps: Captures) -> tuple[str | None, str | None]:
    kind, obj = caps.get(row["source"])
    if kind != "xe10t":
        return None, None
    rr = [r for r in obj.rows if r["line"] == int(row["line"])]
    if not rr or rr[0]["sec"] not in ("RDLAT", "CELLS"):
        return None, None
    tag = rr[0]["tag"]
    pts = sorted((r["nop"], r["pit_ns"], r["ctl_pit_ns"]) for r in obj.rows
                 if r["sec"] == rr[0]["sec"] and r["kind"] == "R" and r["tag"] == tag and not r.get("refused"))
    if len(pts) < 2 or pts[0][0] != 0:
        return None, None
    return dec.rd_shape(pts)["verdict"], tag


def check(rows: list[dict], caps: Captures, out=print) -> int:
    bad = 0
    for p in gen.problems(rows):
        out("FAIL table shape: " + p)
        bad += 1
    for row in rows:
        want_q = ("net",) if row["shape"] == "latency" else ("pit", "pito", "art", "rwipe", "pair")
        if row["quantity"] not in want_q:
            out(f"FAIL {row['name']}: a {row['shape']} class cites {row['quantity']}, not {'/'.join(want_q)}")
            bad += 1
            continue
        v, why = derive(row, caps)
        if why:
            out(f"FAIL {row['name']}: {row['source']}:{row['line']}: {why}")
            bad += 1
            continue
        if "%.1f" % v != row["ns"]:
            out(f"FAIL {row['name']}: {row['source']}:{row['line']} derives {v:.1f} ns ({row['quantity']}), "
                f"the table says {row['ns']}")
            bad += 1
            continue
        verdict, tag = rdlat_shape(row, caps)
        if verdict is not None and verdict != row["shape"].upper():
            out(f"FAIL {row['name']}: the capture's {tag} sweep is {verdict}, the class is {row['shape']}")
            bad += 1
    return bad


def selftest() -> int:
    rows = gen.read_rows()
    caps = Captures()
    fails = 0

    def expect(what: str, rws: list[dict], want_fail: bool):
        nonlocal fails
        msgs = []
        n = check(rws, caps, out=msgs.append)
        ok = (n > 0) == want_fail
        print(("ok   " if ok else "FAIL ") + what + ("" if not msgs else f"  [{msgs[0]}]"))
        if not ok:
            fails += 1

    expect("the table as committed passes", rows, False)
    r = copy.deepcopy(rows)
    r[0]["ns"] = "%.1f" % (float(r[0]["ns"]) + 0.5)
    expect("a drifted value (+0.5 ns) fails", r, True)
    r = copy.deepcopy(rows)
    i = next(k for k, x in enumerate(r) if x["name"] == "GV_RD_PLAIN_1W_24A")
    r[i]["line"] = str(int(r[i]["line"]) + 1)
    expect("a citation moved to a nop>0 row fails", r, True)
    r = copy.deepcopy(rows)
    j = next(k for k, x in enumerate(r) if x["name"] == "GV_RD_PLAIN_1W_24V")
    r[i]["line"], r[i]["ns"] = r[j]["line"], r[j]["ns"]
    expect("an A row citing a V capture row fails", r, True)
    r = copy.deepcopy(rows)
    k = next(k for k, x in enumerate(r) if x["name"] == "TX_RD_1W_24V")
    r[k]["line"], r[k]["ns"] = r[j]["line"], r[j]["ns"]
    expect("a text RAM class citing a GVRAM row fails", r, True)
    r = copy.deepcopy(rows)
    r[i]["quantity"] = "pit"
    r[i]["ns"] = "%.1f" % derive(dict(r[i], quantity="pit"), caps)[0]
    expect("a latency class priced on the gross pit fails", r, True)
    def pito(name, want_ns):
        nonlocal fails
        row = dict(next(x for x in rows if x["name"] == name), quantity="pito")
        v, why = derive(row, caps)
        ok = (why is None and abs(v - want_ns) < 0.05) if want_ns else (v is None and why is not None)
        print(("ok   " if ok else "FAIL ") + f"pito of {name}: {v if why is None else why}")
        fails += 0 if ok else 1
    pito("GV_WR_PLAIN_1W_24V", 142.1)       # XE10T :56 W16, n = 8192: (2872 - 12) / 8192 counts
    pito("GV_WR_PLAIN_1W_31V", 136.7)       # RDLAT1 :446 GW_31V, n = 512: (184 - 12) / 512 counts
    pito(next(x["name"] for x in rows if x["quantity"] == "pit" and "CELLS" in x["source"]
              and x["basis"] == "measured"), None)  # XE10Y CELLS: no window O
    r = copy.deepcopy(rows)
    m = next(k for k, x in enumerate(r) if x["name"] == "TX_WR_1W_31V")
    r[m]["shape"] = "latency"
    expect("a store class marked latency fails (shape rule and the capture's RATE verdict)", r, True)
    r = copy.deepcopy(rows)
    f = next(k for k, x in enumerate(r) if x["name"] == "TX_RD_2W_31V")
    r[f]["ns"] = "%.1f" % (float(r[f]["ns"]) - 1)
    expect("a fallback row that is not its source row's copy fails", r, True)
    r = copy.deepcopy(rows)
    g = next(k for k, x in enumerate(r) if x["name"] == "TX_RD_1W_24PA")
    h = next(k for k, x in enumerate(r) if x["name"] == "TX_RD_1W_24A")
    for fld in ("ns", "source", "line"):
        r[g][fld] = r[h][fld]
    expect("a measured 24P cell citing a 256-colour-off 24 kHz row fails", r, True)
    for sec, tag, want in (("CELLS", "TCRWM_31A", ("TCRWM", "31", "A")), ("CELLS", "XCWM_3PV", ("XCWM", "48", "V")),
                           ("CELLS", "PKW_2PA", ("PKW", "24P", "A")), ("CELLS", "BRW_48A", ("BRW", "48", "A")),
                           ("PKAB", "PKW_0_M2", ("PKW_0", "24", "A")), ("PKAB", "PKW1ST_FV3", ("PKW1ST", "24", "V")),
                           ("CELLS", "TCRWM_24A", None)):
        got = tag_cell(sec, tag)
        ok = got == want
        print(("ok   " if ok else "FAIL ") + f"tag_cell({sec}, {tag}) = {got}")
        fails += 0 if ok else 1
    return 1 if fails else 0


def main(argv: list[str]) -> int:
    if "--selftest" in argv:
        rc = selftest()
        print("check_xe10_table selftest: " + ("PASS" if rc == 0 else "FAIL"))
        return rc
    rows = gen.read_rows()
    bad = check(rows, Captures())
    if bad:
        print(f"check_xe10_table: {bad} failure(s)")
        return 1
    meas = sum(1 for r in rows if r["basis"] == "measured")
    print(f"check_xe10_table: all {len(rows)} classes re-derive from their capture rows "
          f"({meas} measured, {len(rows) - meas} fallbacks)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
