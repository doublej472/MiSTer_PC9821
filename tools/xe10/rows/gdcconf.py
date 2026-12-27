"""The graphics-GDC conformance suite (pc98-gdc-tests-v1.0-rc6) as Linux probe rows, one row file per CSV group.

The suite is distributed as binaries only, so each case's stimulus is rebuilt from its CSV columns
(docs/probes/gdc-conformance/xe10-2.5MHz/): the figure-drawing groups as tools/gen/gen_gdc_draw_vectors.py rebuilds
them, the rest from their own `params`, `input_*`, `rop`/`old`/`src`/`mask` and `detail` columns. Every case keeps
the suite's case name. A case programs everything it depends on, then reads the CSRR and the GVRAM words its row
lists (with a word either side), then clears those words.

`SKIPPED` names each case left out and why. `suite(group)` returns a row file's STEPS.
"""

import csv
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "gen"))
import gen_gdc_draw_vectors as gdv  # noqa: E402

from egc_common import plain  # noqa: E402

CAP = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "docs", "probes",
                   "gdc-conformance", "xe10-2.5MHz")
WIN = {0: 0xE0000, 1: 0xA8000, 2: 0xB0000, 3: 0xB8000}   # GDC plane (EAD bits 15:14): E, B, R, G
SYNC24 = (0x06, 0x26, 0x03, 0x11, 0x83, 0x07, 0x90, 0x65)  # NP2kai io/gdc.c:48 defsyncs24
SYNC31 = (0x06, 0x26, 0x41, 0x0C, 0x83, 0x0D, 0x90, 0x89)  # NP2kai io/gdc.c:52 defsyncs31
IDLE = "0xA0 0x0C 0x04 2000"       # FIFO empty, not drawing
SET, REPLACE = 3, 0
MAXDUMP = 32                       # listed words read back per case


def cmd(c, *par):
    return [f"outb 0xA2 0x{c:02X}"] + [f"outb 0xA0 0x{p & 0xFF:02X}" for p in par]


def csrw(ead, dad=0, wg=0):
    return cmd(0x49, ead & 0xFF, (ead >> 8) & 0xFF, (dad << 4) | (wg << 3) | ((ead >> 16) & 3))


def figs(p1, dc=0, d=8, d2=8, d1=-1, dm=-1, dgd=0):
    w = [v & 0x3FFF for v in (dc, d, d2, d1, dm)]
    b = [p1]
    for i, v in enumerate(w):
        b += [v & 0xFF, (v >> 8) | (dgd << 6 if i == 0 else 0)]
    return cmd(0x4C, *b)


def mask(m):
    return cmd(0x4A, m & 0xFF, m >> 8)


def mode(rop):
    """A WDAT of width 08 takes no data and only selects the drawing mode (tools/xe10/rows/gdcwcmd.py)."""
    return cmd(0x28 | rop)


def textw(ra):
    return cmd(0x78, *ra)


def wait_idle():
    return [f"wait {IDLE}"]


def csrr():
    out = cmd(0xE0)
    for _ in range(5):
        out += ["wait 0xA0 0x01 0x01 2000", "inb 0xA2"]
    return out


def gclear(step="check"):
    """Every word of the four planes of page 0 set to 0: per plane a CSRW, MASK FFFF and a 16384-unit WDAT REPLACE
    0000 along DIR 2 (a full MASK steps one word a unit, GDCADDR.CSV BND_04000_D2)."""
    out = mode(REPLACE)
    for p in range(4):
        out += csrw(p << 14) + mask(0xFFFF) + figs(0x02, 0x3FFF) + cmd(0x20, 0x00, 0x00)
        out += [f"{step} {IDLE.replace('2000', '20000')}"]
    return out


def gdc_reset():
    """RESET 00 with the SYNC set for the scan rate 0x9A8 bit 0 reads, then START 0D, as kit 15's k15_gsafe
    (tools/hwprobe/xe10t/sec_k15g.inc), which ended a stuck draw on the Xe10 (docs/probes/KIT14-XE10-GRST.TXT
    R00_FIGD). SYNC also loads the pitch (MAME upd7220.cpp:1253 m_pitch = m_aw), so PITCH follows."""
    out = ["outb 0xA2 0x00"]
    for a, b in zip(SYNC24, SYNC31):
        out += [f"ifbit 0x9A8 0x01 0x00 outb 0xA0 0x{a:02X}", f"ifbit 0x9A8 0x01 0x01 outb 0xA0 0x{b:02X}"]
    return out + cmd(0x0D) + cmd(0x47, 0x28) + cmd(0x46, 0x00) + mask(0xFFFF) + textw([0xFF] * 8)


def recovery(extra=()):
    """What runs after a case times out: read out any RDAT data, reset the GDC, clear GVRAM."""
    seq = ["drain 0xA0 0x01 0xA2 64"] + gdc_reset() + [f"check {IDLE}"] + gclear() + list(extra)
    return [f"recover {s}" for s in seq]


def clock25():
    return ["outb 0x6A 0x07", "outb 0x6A 0x82", "outb 0x6A 0x84", "outb 0x6A 0x06"]


def save_state():
    """The display state the suite changes and can read back: 0x9A0 index 4 (16 colours), 7 (EGC), 9 (GDC clock,
    bits 0 and 1; NP2kai io/gdc.c gdc_i9a0), and 0x9A8 (31 kHz). The slave GDC's SYNC and display enable are
    write-only: the suite sets them itself (gdc_reset)."""
    out = []
    for name, idx in (("c16", 4), ("egc", 7), ("clk", 9)):
        out += [f"outb 0x9A0 0x{idx:02X}", f"save {name} 0x9A0"]
    return out + ["save k31 0x9A8", "inb 0xA0"]


def restore_state():
    out = plain() + gclear("poll") + mode(REPLACE) + csrw(0) + cmd(0x47, 0x28) + cmd(0x46, 0x00) + mask(0xFFFF)
    out += ["outb 0x6A 0x07"]
    out += ["ifsave clk 0x01 0x01 outb 0x6A 0x83", "ifsave clk 0x02 0x02 outb 0x6A 0x85"]
    out += ["ifsave egc 0x01 0x01 outb 0x6A 0x05", "outb 0x6A 0x06", "ifsave c16 0x01 0x00 outb 0x6A 0x00"]
    return out + ["outb 0x9A0 0x09", "inb 0x9A0"]


# ---- reading the captures ----

def rows(name):
    with open(os.path.join(CAP, name)) as f:
        lines = [l for l in f.read().splitlines() if l and not l.startswith("#")]
    rd = list(csv.reader(lines))
    return [dict(zip(rd[0], r)) for r in rd[1:] if r]


def kv(text):
    return dict(m.groups() for m in re.finditer(r"([a-z_0-9-]+)=([^ ;]+)", text))


def word_of(ead):
    return (ead >> 14) & 3, ead & 0x3FFF


def readback(words, extra=()):
    """dump steps for the listed (plane, word) pairs and a word either side, merged into ranges; clear steps."""
    want = set()
    for p, w in list(words)[:MAXDUMP] + list(extra):
        for k in (w - 1, w, w + 1):
            if 0 <= k < 0x4000:
                want.add((p, k))
    dump, clear = [], []
    for p in range(4):
        ws = sorted(k for q, k in want if q == p)
        i = 0
        while i < len(ws):
            j = i
            while j + 1 < len(ws) and ws[j + 1] == ws[j] + 1:
                j += 1
            a, n = WIN[p] + 2 * ws[i], 2 * (ws[j] - ws[i] + 1)
            dump.append(f"dump 0x{a:X} {n}")
            clear.append(f"fill 0x{a:X} {n} 0x00")
            i = j + 1
    return dump, clear


def seed(words):
    """Plain CPU byte stores of the CPU-order words (plane, word, value)."""
    return [f"poke 0x{WIN[p] + 2 * w:X} 0x{v & 0xFF:02X} 0x{v >> 8:02X}" for p, w, v in words]


def changes(s):
    n, ch, _ = gdv.parse_changes(s)
    return [(p, w) for p, w, _, _ in ch], [(p, w, o) for p, w, o, _ in ch if o]


# ---- one case ----

def case(name, body, start=None, listed=(), seeds=(), pitch=None, zoom=0, ra=None, rop=None, read=True, wipe=False):
    """One case. `wipe`: the row changes more words than are read back, so all of GVRAM is cleared after it."""
    out = [f"case {name}"] + cmd(0x46, zoom)
    if pitch is not None:
        out += cmd(0x47, pitch)
    out += seed(seeds)
    if ra is not None:
        out += textw(ra)
    if rop is not None:
        out += mode(rop)
    out += body + wait_idle() + csrr()
    if read:
        extra = [word_of(start)] if start is not None else []
        dump, clear = readback(listed, extra + [(p, w) for p, w, _ in seeds])
        out += dump + (gclear("wait") + mode(SET if rop is None else rop) if wipe else clear)
    if pitch is not None:
        out += cmd(0x47, 0x28)
    return out


def figure_case(r):
    """A gen_gdc_draw_vectors Row: FIGD, GCHRD or WDAT SET FFFF."""
    body = csrw(r.ead, r.dad)
    if r.fullmask:
        body += mask(0xFFFF)
    body += figs(r.p1, r.dc, r.d, r.d2, r.d1, r.dm, r.dgd)
    body += cmd(0x23, 0xFF, 0xFF) if r.cmd == gdv.WDAT_SET else cmd(r.cmd)
    seeds = [(p, w, o) for p, w, o in r.seeds]
    return case(r.rid, body, r.ead, [(p, w) for p, w, _, _ in r.ch], seeds,
                pitch=r.pitch if r.pitch != 40 else None, zoom=r.zoom, ra=r.ra, rop=r.rop, wipe=r.n > MAXDUMP)


# ---- the groups ----

SKIPPED = {}


def skip(group, name, why):
    SKIPPED.setdefault(group, []).append((name, why))


def g_draw():
    out = []
    for r in rows("GDCDRAW.CSV"):
        if r["kind"] == "chain":
            skip("GDCDRAW", r["case"], "a chain of figures whose parameters the CSV does not record")
            continue
        pat = 0xA53C if r["kind"] == "line-pattern" else 0xFFFF
        row = gdv.Row(r["case"], gdv.FIGD, int(r["p1"], 16), int(r["dc"]), int(r["d"]), int(r["d2"]),
                      int(r["d1"]), int(r["dm"]), int(r["start_ead"], 16), int(r["start_dad"]), gdv.ra_line(pat),
                      0, SET, gdv.parse_changes(r["changes"]), (0, 0, 0), dgd=int(r["dgd"]))
        row.seeds = [(p, w, o) for (p, w, o, _) in row.ch if o != 0]
        out += figure_case(row)
    return out


def gen_rows(files):
    want = set()
    for f in files:
        want |= {r["case"] for r in rows(f)}
    got = [r for r in gdv.collect() if r.rid in want]
    seen = {r.rid for r in got}
    return got, sorted(want - seen)


def g_gen(group, files):
    got, missing = gen_rows(files)
    for name in missing:
        skip(group, name, "its stimulus is not recorded (tools/gen/gen_gdc_draw_vectors.py leaves it out)")
    out = []
    for r in got:
        out += figure_case(r)
    return out


def g_addr():
    out = []
    for r in rows("GDCADDR.CSV"):
        p, cls = kv(r["params"]), r["class"]
        listed, _ = changes(r["changes"])
        if cls in ("ADDR_PLANE", "ADDR_EAD18"):
            ead, dad = int(p["ead"], 16), int(p["dad"])
            body = csrw(ead, dad) + figs(0x00) + cmd(0x6C)
            out += case(r["case"], body, ead & 0xFFFF, listed, rop=SET)
        elif cls == "ADDR_BOUNDARY":
            ead = int(p["ead"], 16)
            body = csrw(ead, int(p["dad"])) + mask(int(p["mask"], 16))
            body += figs(int(p["dir"]), int(p["dc"]), dgd=int(p["dgd"])) + cmd(0x20, 0xFF, 0xFF)
            out += case(r["case"], body, ead, listed, pitch=int(p["pitch"]), rop=REPLACE)
        elif cls == "ADDR_PITCH_CARRY":
            ead = int(p["start"], 16)
            body = csrw(ead) + mask(0xFFFF) + figs(int(p["dir"]), int(p["dc"])) + cmd(0x20, 0xFF, 0xFF)
            out += case(r["case"], body, ead, listed, pitch=int(p["pitch"]), rop=REPLACE)
        elif cls == "ADDR_PIXEL_CARRY":
            ead, n = int(p["start"], 16), abs(int(p["dx"])) + abs(int(p["dy"])) + 1
            k = n - 1
            body = csrw(ead, int(p["dad"])) + figs(0x08 | int(p["dir"]), k, -k, -2 * k, 0, 0) + cmd(0x6C)
            out += case(r["case"], body, ead, listed, ra=[0xFF] * 8, rop=SET)
        else:
            skip("GDCADDR", r["case"], f"class {cls} has no rebuilt stimulus")
    return out


def wdat(xfer, rop, src):
    if xfer == "word":
        return cmd(0x20 | rop, src & 0xFF, src >> 8)
    return cmd((0x30 if xfer == "low" else 0x38) | rop, src & 0xFF)


def g_curs():
    out = []
    for r in rows("GDCCURS.CSV"):
        cls, ead, dad = r["class"], int(r["input_ead"], 16), int(r["input_dad"])
        if cls == "CURD":
            out += [f"case {r['case']}"] + csrw(ead, dad) + wait_idle() + csrr()
            continue
        if cls == "CURS_MASK":
            body = csrw(ead, dad)
        elif cls == "MASK":
            body = csrw(ead, dad) + mask(int(kv(r["detail"])["mask-gdc"], 16))
        else:   # MASK_ORDER: a MASK, then the CURS that sets the one-bit mask again
            body = mask(0xFFFF) + csrw(ead, dad)
        body += figs(0x00) + cmd(0x23, 0xFF, 0xFF)
        out += case(r["case"], body, ead, [word_of(ead)], rop=SET)
    return out


def g_wdat():
    out = []
    for r in rows("GDCWDAT.CSV"):
        cls = r["class"]
        listed, _ = changes(r["changes"]) if "/" in r["changes"] and ":" in r["changes"] else ([], [])
        old = int(r["old"], 16)
        seeds = [(2, 0x0800, old)] if old else []
        if cls in ("WDAT_WORD", "WDAT_BYTE"):
            body = csrw(0x8800) + mask(int(r["mask"], 16)) + figs(0x00)
            body += wdat(r["xfer"], int(r["rop"]), int(r["src"], 16))
            out += case(r["case"], body, 0x8800, listed, seeds)
        elif cls == "WDAT_STEP":
            d, m = kv(r["detail"]), int(r["mask"], 16)
            body = csrw(0x8800, m.bit_length() - 1) + figs(int(d["dir"]), int(d["dc"]))
            body += wdat(r["xfer"], int(r["rop"]), int(r["src"], 16))
            out += case(r["case"], body, 0x8800, listed, seeds)
        elif cls == "WDAT_STREAM":
            body = csrw(0x8800) + mask(0xFFFF) + figs(0x02)
            body += cmd(0x20 | int(r["rop"]), 0xFF, 0xFF, 0x00, 0x00, 0xFF, 0xFF)
            out += case(r["case"], body, 0x8800, [(2, 0x0800 + k) for k in range(4)], seeds)
        else:
            skip("GDCWDAT", r["case"], f"class {cls} has no rebuilt stimulus")
    return out


def g_wg():
    out = []
    for r in rows("GDCWG.CSV"):
        cls = r["class"]
        listed, _ = changes(r["changes"]) if ":" in r["changes"] else ([], [])
        old, wg = int(r["old"], 16), int(r["wg"])
        seeds = [(2, 0x0800, old)] if old else []
        if cls in ("WDAT_WG0", "WDAT_WG1"):
            body = csrw(0x8800, 0, wg) + mask(int(r["mask"], 16)) + figs(0x00)
            body += wdat("word", int(r["rop"]), int(r["src"], 16))
            out += case(r["case"], body, 0x8800, listed, seeds)
        elif cls == "WDAT_WG_BYTE":
            xfer = "low" if "low" in r["detail"] else "high"
            body = csrw(0x8800, 0, wg) + mask(int(r["mask"], 16)) + figs(0x00)
            body += wdat(xfer, int(r["rop"]), int(r["src"], 16))
            out += case(r["case"], body, 0x8800, listed, seeds)
        elif r["case"] == "WG_PERSIST_WDAT":
            a, b = (int(v, 16) for v in r["src"].split("/"))
            body = csrw(0x8800, 0, 1) + mask(0xFFFF) + figs(0x00) + wdat("word", 0, a) + wait_idle()
            body += wdat("word", 0, b)
            out += case(r["case"], body, 0x8800, listed + [(2, 0x0828)], seeds)
        else:
            skip("GDCWG", r["case"], "a free-form command sequence the CSV does not record")
    return out


# The RDAT groups read a seeded block around EAD 0x8800 (plane R, word 0x0800): bytes 0x0800-0x17FF of plane R
# hold v(a) = (a & FF) ^ ((a >> 8) * 11) ^ 0x80, kit 14 /RDAT's pattern for plane R (tools/hwprobe/xe10t/sec_k14g.inc).
RD_LO, RD_N = 0x0800, 0x1000


def rdat_seed():
    vals = [((a & 0xFF) ^ (((a >> 8) * 11) & 0xFF) ^ 0x80) & 0xFF for a in range(RD_LO, RD_LO + RD_N)]
    return [f"poke 0x{WIN[2] + RD_LO + i:X} " + " ".join(f"0x{v:02X}" for v in vals[i:i + 512])
            for i in range(0, RD_N, 512)]


RDAT_CMD = {"word": 0xA0, "low": 0xB0, "high": 0xB8}


def rdat_case(name, xfer, dirn, dc, m, mod=0, then_dot=False):
    n = (2 if xfer == "word" else 1) * (dc + 1)
    body = csrw(0x8800) + mask(m) + figs(dirn, dc) + cmd(RDAT_CMD[xfer] | mod)
    body += ["poll 0xA0 0x01 0x01 50", f"drain 0xA0 0x01 0xA2 {n + 4}"] + wait_idle() + csrr()
    if then_dot:
        body += csrw(0x8800, 3) + figs(0x00) + cmd(0x6C) + wait_idle()
        body += [f"dump 0x{WIN[2] + 0x1000:X} 2", f"poke 0x{WIN[2] + 0x1000:X} 0x5A 0xA5"]
    return [f"case {name}"] + body


def g_rdx():
    out = []
    for r in rows("GDCRDX.CSV"):
        if r["class"] == "RDAT_MOD_STATE":
            mod = int(re.search(r"MOD=(\d)", r["detail"]).group(1))
            out += [f"case {r['case']}", f"poke 0x{WIN[2] + 0x1000:X} 0x5A 0xA5"]
            out += rdat_case(r["case"], r["xfer"], int(r["dir"]), int(r["dc"]), int(r["mask"], 16), mod,
                             True)[1:]
            continue
        out += rdat_case(r["case"], r["xfer"], int(r["dir"]), int(r["dc"]), int(r["mask"], 16))
    return out


def g_rdat():
    out = []
    for r in rows("GDCRDAT.CSV"):
        if r["class"] in ("RDAT_SINGLE", "RDAT_STEP"):
            out += rdat_case(r["case"], r["xfer"], int(r["dir"]), int(r["dc"]), 0xFFFF)
        elif r["class"] == "FIFO_TURN":
            skip("GDCRDAT", r["case"], "a command sent while RDAT data is unread: the CSV does not record how many "
                                       "bytes were read before it")
        else:
            skip("GDCRDAT", r["case"], "a status burst sampled back to back: timing, which a Linux user process "
                                       "cannot hold with interrupts on")
    return out


def g_quirk():
    out = []
    for r in rows("GDCQUIRK.CSV"):
        listed, _ = changes(r["changes"])
        m = re.match(r"dot dAD=(\d+) after MASK=([0-9A-F]{4})", r["probe"])
        if m:
            body = csrw(0x8800, int(m.group(1))) + mask(int(m.group(2), 16)) + figs(0x00) + cmd(0x6C)
            out += case(r["case"], body, 0x8800, listed, rop=SET)
            continue
        m = re.match(r"line (backward )?from EAD=([0-9A-F]+) dad=(\d+)", r["probe"])
        if m:
            ead, dirn = int(m.group(2), 16), 6 if m.group(1) else 2
            body = csrw(ead, int(m.group(3))) + figs(0x08 | dirn, 3, -3, -6, 0, 0) + cmd(0x6C)
            out += case(r["case"], body, ead, listed, ra=[0xFF] * 8, rop=SET)
            continue
        skip("GDCQUIRK", r["case"], "no rebuilt stimulus")
    return out


def g_state():
    out = []
    for r in rows("GDCSTATE.CSV"):
        name = r["case"]
        listed, _ = changes(r["changes"]) if ":" in r["changes"] else ([], [])
        if name == "PITCH_EXTRA_PARAM":
            body = cmd(0x47, 20, 80) + csrw(0x8800, 3) + figs(0x00, 3) + cmd(0x23, 0xFF, 0xFF) + wait_idle()
            body += cmd(0x47, 0x28)
            out += case(name, body, 0x8800, listed)
        elif name in ("PATTERN_RUN1", "PATTERN_RUN2"):
            ead = 0x8800 if name.endswith("1") else 0x8820
            body = csrw(ead) + figs(0x0A, 31, -31, -62, 0, 0) + cmd(0x6C)
            ra = gdv.ra_line(0xA53C) if name.endswith("1") else None
            out += case(name, body, ead, listed, ra=ra, rop=SET)
        else:
            skip("GDCSTATE", name, "a parser or default-state sequence the CSV does not record")
    return out


GROUPS = {
    "GDCDRAW": g_draw,
    "GDCROP": lambda: g_gen("GDCROP", ["GDCROP.CSV"]),
    "GDCGCHR": lambda: g_gen("GDCGCHR", ["GDCGCHR.CSV"]),
    "GDPIT": lambda: g_gen("GDPIT", ["GDPIT0.CSV", "GDPIT1.CSV", "GDPIT2.CSV", "GDPIT3.CSV"]),
    "GDCADDR": g_addr,
    "GDCCURS": g_curs,
    "GDCWDAT": g_wdat,
    "GDCWG": g_wg,
    "GDCRDX": g_rdx,
    "GDCRDAT": g_rdat,
    "GDCQUIRK": g_quirk,
    "GDCSTATE": g_state,
}

# Groups not ported at all, and why.
NOT_PORTED = {
    "GDCFIFO": "tight back-to-back status sampling: timing, which needs interrupts off",
    "GDCRESET": "status bursts around a RESET (timing) and the BIOS's own GDC set-up after it (INT 18h)",
    "GDCTIME": "PIT tick counts of each command: timing, which needs interrupts off",
}


def suite(group):
    """The STEPS of one group's row file."""
    rd = group in ("GDCRDX", "GDCRDAT")
    steps = [f"title graphics GDC conformance suite (pc98-gdc-tests-v1.0-rc6), group {group}, as Linux rows"]
    steps += recovery(rdat_seed() if rd else ())
    steps += save_state() + plain() + clock25()
    steps += ["poll " + IDLE] + gdc_reset() + ["poll " + IDLE] + gclear("poll")
    if rd:
        steps += rdat_seed()
    steps += GROUPS[group]()
    steps += ["endcase"] + restore_state()
    return steps
