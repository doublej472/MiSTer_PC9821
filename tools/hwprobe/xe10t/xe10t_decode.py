#!/usr/bin/env python3
"""xe10t_decode.py - decode, check and compare XE10T captures (tools/hwprobe/xe10t/xe10t.s).

Usage:
    python3 tools/hwprobe/xe10t/xe10t_decode.py XE10T.TXT                 # check + tables
    python3 tools/hwprobe/xe10t/xe10t_decode.py MACHINE.TXT CORE.TXT      # side by side
            [--band PCT] [--force]
    python3 tools/hwprobe/xe10t/xe10t_decode.py XE10T.TXT --emit-expect OUT.expect
    python3 tools/hwprobe/xe10t/xe10t_decode.py XE10T.TXT --binary XE10T.COM
    python3 tools/hwprobe/xe10t/xe10t_decode.py --stamp XE10T.COM         # build step
    python3 tools/hwprobe/xe10t/xe10t_decode.py --check-source xe10t.s    # build step
    python3 tools/hwprobe/xe10t/xe10t_decode.py --selftest

The capture grammar (header, BEGIN/END sections with a CRC-16 per section, R/P/T/X rows, the
CRC-32 DONE line, the stamp block) is written out in tools/hwprobe/xe10t/README.md; this file
implements it. The decoder never parses RTL: its machine-side output is the `.expect` file
(`--emit-expect`), one derived quantity per line with the capture line it comes from.

What it does with a capture:
  * integrity: grammar, BEGIN/END pairing, each section's rows= and sum= (CRC-16/CCITT-FALSE),
    the DONE line's CRC-32, truncation by section (naming the section's last `ROW` line, which
    the probe commits before each device row, so a hang's culprit is the last one written),
    IMAGE-CORRUPT (header crc != imgcrc);
    every TIMEOUT / WATCHDOG / RESTORE FAIL / SKIP / FAULT is listed;
  * CAL: PIT counts per ARTIC tick (sum of the PITWIN windows), the PIT modulus, VSYNC ticks
    per frame (flagging an edge window that is not a whole number of frames - the probe2 W5
    fencepost), TSC MHz and the probe's own verdict; a CAL FAIL marks every timed row untrusted;
  * CAL VSYNC pit=: checked against art x the PITWIN ratio (VSYNC-PIT-INVALID: binaries
    without the v2 harness, XE10N's v2 header included, overwrite the sum's low word);
  * R rows: gross ns/unit from the ARTIC median, the PIT cross-check after unwrapping, net
    (body - control medians) for nop=0 rows, spread and plausibility flags, CONTROL-MISMATCH
    (shell != bshell: the control is not the body minus its access, R3) refuses the row;
  * the window's fixed part O (PIT counts outside the n units: the latch reads, pushad/call/
    popad, the case's setup and post): from `R CAL WINDOW` (an empty case, v2 binaries) or,
    in an older capture, the median control of its single-instruction cases (iters 1, unroll
    1: `rep` string rows, whose control is setup, one loop pass and post); every R row then
    carries pit_o_ns = (pit - O) / n, the per-unit time with O taken out, which a store row
    of any n can be compared on (the gross pit_ns keeps O / n);
  * spacing sweeps (one TAG at several nop values): the device period (gross plateau while
    gross exceeds control + the access's issue cost), the shell, the issue cost, the knee
    and the fit residual;
  * T rows: min/med/max with ns conversions.

Exit status: 0 clean, 1 an integrity/trust flag was raised, 2 usage or a refused comparison.
A `--legacy` parser for the superseded timing probes' captures is future work.
"""
import functools
import hashlib
import re
import statistics
import sys
import zlib

ARTIC_HZ = 307_200
TICK_NS = 1e9 / ARTIC_HZ
NOM_RATIO = 8.0
NOM_FRAMES = (5445.0, 4384.7)        # ARTIC ticks per frame: 24 kHz (CRT31K.TXT), 31 kHz
STAMP_MARK = b"XE10T-STAMP-V1:#"
STAMP_LEN = 24

SECTIONS = ("SELFTEST DRY ID CAL CPU GVRAM GRCG EGC PEGC TEXT IO PAL IRQ OPNA PCM86 IDE FDC FDC2 "
            "CD OPNA2 BIOS RASTER OPNA3 AUDIT OPNA4 AUDIT2 MISAL MISAL2 RDLAT PKAB CELLS K3M K1I K1S K1C GDCM PEGCR RAST2 GVST GDCRUN RSTV MARKB MARKE PCMFMT ADPB ENVF ENVS BEEP IDEK IDEKI FDPORT DMAK FDW OPNK PCMK IRQS IOK KBDK MPU2 CALSET OPNIRQ FRESH LEAVE SSGLAW A460 HF HEADRM PRESC XP45F XP63E XPIDE XPMB XPCB XPMBS XPCBS "
            "XPBANK XPMBPH BOOTRD KBDR M640 ONSET PSTOP VSTEP HF1 LF IRACE EGCF P43B PITX PECHO KLAMP VCODE RESTORE "
            "MOUSEI KBDI CALH LATEK LATEI LATEA LATEO LATEX LATEY LATEP").split()
# /RASTER's raster geometry: the 24 kHz SYNC block is 400 active lines + 7 front porch + 8
# VSYNC + 25 back porch = 440 lines, VSYNC rising after line 406 (NP2kai io/gdc.c defsyncm24
# {0x10,0x4e,0x07,0x25,0x07,0x07,0x90,0x65}: VS 8, VFP 7, AL 400, VBP 25), and an 848-dot
# line of the 21.0526 MHz dot clock (CRT31K.TXT calibrates it against 5445 ticks/frame).
RASTER_LINES = 440
RASTER_VSYNC_LINE = 407
DOT_NS = 1e9 / 21_052_600
MEAS = ("R", "P", "T", "X")
OTHER = ("I", "STATE", "SKIP", "TIMEOUT", "WATCHDOG", "RESTORE", "FAULT", "SELF", "PLAN", "ROW")


def last_row(sec):
    """The last `ROW <SEC> <tag> [port=..]` line of a section: the probe writes and commits
    it before the row runs, so in a section cut off by a hang it names the culprit."""
    rows = [l for l in sec["lines"] if l.text.startswith("ROW ")]
    return (" (last %s, line %d)" % (rows[-1].text, rows[-1].no)) if rows else ""
ERRORS = {"TRUNCATED", "SUM-BAD", "ROWS-MISMATCH", "DONE-MISSING", "DONE-BAD", "IMAGE-CORRUPT",
          "GRAMMAR", "NESTING", "CONTROL-MISMATCH", "RESTORE-FAIL", "WATCHDOG", "CAL-FAIL",
          "GARBAGE", "PHASE-MISALIGNED", "HEADER-MISSING", "SELF-FAIL"}

HEADER_RE = re.compile(r"^XE10T v(\S+) sha=([0-9a-fA-F]{16}) crc=([0-9a-fA-F]{8}) "
                       r"imgcrc=([0-9a-fA-F]{8}) size=(\d+) build=(.*?) args=(.*) tag=(.*)$")
DONE_RE = re.compile(r"^XE10T DONE sections=(\d+) sum=([0-9a-fA-F]{8})$")
END_RE = re.compile(r"^END:(\S+) rows=(\d+) sum=([0-9a-fA-F]{4})$")


def crc16(data, crc=0xFFFF):
    """CRC-16/CCITT-FALSE: poly 0x1021, init 0xFFFF, no reflection, no xorout."""
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
    return crc


def crc32(data):
    return zlib.crc32(data) & 0xFFFFFFFF


def to_crlf(b):
    return b.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")


def crc_ok(raw, want, fn):
    """Check a CRC over raw bytes; a capture converted to LF is re-tried as CRLF."""
    if fn(raw) == want:
        return True
    return b"\r" not in raw and fn(to_crlf(raw)) == want


def stamp_fields(img):
    i = img.find(STAMP_MARK)
    if i < 0 or img.find(STAMP_MARK, i + 1) >= 0:
        raise ValueError("stamp marker %r missing or not unique" % STAMP_MARK)
    j = i + len(STAMP_MARK)
    zeroed = img[:j] + b"0" * STAMP_LEN + img[j + STAMP_LEN:]
    sha = hashlib.sha256(zeroed).hexdigest()[:16]
    n = int.from_bytes(img[j + STAMP_LEN:j + STAMP_LEN + 2], "little")
    if not 0 < n <= len(img):
        n = len(img)
    crc = "%08X" % crc32(zeroed[:n])
    return j, sha, crc


def stamp_bytes(img):
    j, sha, crc = stamp_fields(img)
    return img[:j] + (sha + crc).encode() + img[j + STAMP_LEN:], sha, crc


def do_stamp(path):
    img = open(path, "rb").read()
    out, sha, crc = stamp_bytes(img)
    if out != img:
        open(path, "wb").write(out)
    print("stamped %s sha=%s crc=%s size=%d" % (path, sha, crc, len(out)))
    return 0


def num(v):
    """An int field; '-' (unmeasured) or a missing/garbled value -> None."""
    try:
        return int(v)
    except (TypeError, ValueError):
        return None


def triple(s):
    a = s.split("/")
    if len(a) != 3:
        raise ValueError(s)
    return tuple(int(x) for x in a)


def kv(tokens):
    d = {}
    for t in tokens:
        if "=" in t:
            k, v = t.split("=", 1)
            d[k] = v
    return d


class Line:
    __slots__ = ("no", "text", "start", "end")

    def __init__(self, no, text, start, end):
        self.no, self.text, self.start, self.end = no, text, start, end


class Capture:
    def __init__(self, name):
        self.name = name
        self.header = None
        self.flags = []
        self.sections = []
        self.rows = []
        self.done = None
        self.cal = {}
        self.untrusted = False
        self.analysed = {}

    def flag(self, no, code, detail=""):
        self.flags.append((no, code, detail))

    def errors(self):
        return [f for f in self.flags if f[1] in ERRORS]


ANALYSER_ERRORS = (KeyError, TypeError, ValueError, IndexError, ZeroDivisionError)


def analyser(fn):
    """A section analyser runs ONCE per capture: report(), expect_lines() and compare() each ask
    for its result, and the flags it raises (PAST-BLANK, SYNC-TIMEOUT, REP-SPREAD, ...) must land
    once, not once per caller. A malformed row it cannot read (a field missing or not a number,
    in a hung or noisy capture) costs that section only: GRAMMAR is flagged at the section's
    BEGIN and the analyser yields no text and no expect tuples, instead of aborting the whole
    report."""
    name = fn.__name__

    @functools.wraps(fn)
    def run(cap):
        memo = cap.analysed
        if name not in memo:
            try:
                memo[name] = fn(cap)
            except ANALYSER_ERRORS as e:
                sec = next((x for x in cap.sections if x["name"].lower() == name), None)
                cap.flag(sec["begin"].no if sec else 0, "GRAMMAR",
                         "%s analyser: %s: %s (section not decoded)" % (name, type(e).__name__, e))
                memo[name] = ([], [])
        return memo[name]
    return run


def split_lines(data):
    """-> list of Line; trailing ^Z/NULs stripped; a final unterminated line is kept."""
    end = len(data)
    while end and data[end - 1] in (0x1A, 0x00):
        end -= 1
    lines, pos, no = [], 0, 0
    while pos < end:
        nl = data.find(b"\n", pos, end)
        no += 1
        if nl < 0:
            lines.append((no, data[pos:end], pos, end, False))
            break
        stop = nl - 1 if nl > pos and data[nl - 1] == 0x0D else nl
        lines.append((no, data[pos:stop], pos, nl + 1, True))
        pos = nl + 1
    return lines


def parse_row(cap, ln, sec):
    t = ln.text.split()
    kind = t[0]
    row = {"kind": kind, "line": ln.no, "sec": t[1] if len(t) > 1 else "?", "flags": []}
    if kind in ("R", "P", "T", "X"):
        if len(t) < 3:
            cap.flag(ln.no, "GRAMMAR", ln.text)
            return None
        row["tag"] = t[2]
        row["kv"] = kv(t[3:])
        row["text"] = ln.text
    else:
        row["tag"] = t[2] if len(t) > 2 and "=" not in t[2] else ""
        row["kv"] = kv(t[2:])
        row["text"] = ln.text
    if kind == "SELF":
        row["sec"], row["tag"] = sec, t[1] if len(t) > 1 else ""
    if row["sec"] != sec and kind != "PLAN":
        cap.flag(ln.no, "GRAMMAR", "row section %s inside %s" % (row["sec"], sec))
    if kind == "R":
        d = row["kv"]
        try:
            row["n"] = int(d["n"])
            row["nop"] = int(d["nop"])
            row["rep"] = int(d["rep"])
            for f in ("art", "pit", "ctl_art", "ctl_pit"):
                row[f] = triple(d[f])
            row["shell"], row["bshell"] = d["shell"].upper(), d["bshell"].upper()
            row["to"] = int(d.get("to", "0"))
            row["if1"] = int(d["if1"]) if d.get("if1", "-").isdigit() else None
            row["unit"] = d["unit"]
        except (KeyError, ValueError) as e:
            cap.flag(ln.no, "GRAMMAR", "R row: %s" % e)
            return None
        if row["n"] <= 0:
            cap.flag(ln.no, "GRAMMAR", "n=0")
            return None
    elif kind == "T":
        row["fields"] = {}
        for k, v in row["kv"].items():
            if "/" in v:
                try:
                    row["fields"][k] = triple(v)
                except ValueError:
                    cap.flag(ln.no, "GRAMMAR", "T field %s=%s" % (k, v))
    return row


def parse(data, name="capture"):
    cap = Capture(name)
    raw = split_lines(data)
    if not raw:
        cap.flag(0, "TRUNCATED", "empty capture")
        return cap
    cur = None
    for no, b, start, end, term in raw:
        try:
            text = b.decode("ascii")
        except UnicodeDecodeError:
            cap.flag(no, "GARBAGE", "non-ASCII bytes")
            continue
        if not term:
            cap.flag(no, "TRUNCATED", "unterminated last line %r" % text[:40])
            continue
        ln = Line(no, text, start, end)
        if text.startswith("XE10T DONE"):
            m = DONE_RE.match(text)
            if not m:
                cap.flag(no, "GRAMMAR", text)
                continue
            if cur:
                cap.flag(cur["begin"].no, "TRUNCATED", "BEGIN:%s has no END%s" % (cur["name"], last_row(cur)))
                cur = None
            cap.done = (ln, int(m.group(1)), int(m.group(2), 16))
            continue
        if text.startswith("XE10T "):
            m = HEADER_RE.match(text)
            if not m or cap.header:
                cap.flag(no, "GRAMMAR", "header: " + text)
                continue
            cap.header = dict(zip(("ver", "sha", "crc", "imgcrc", "size", "build", "args", "tag"),
                                  m.groups()), line=no)
            continue
        if text.startswith("BEGIN:"):
            if cur:
                cap.flag(cur["begin"].no, "TRUNCATED", "BEGIN:%s has no END%s" % (cur["name"], last_row(cur)))
            nm = text[6:]
            if nm not in SECTIONS:
                cap.flag(no, "GRAMMAR", "unknown section " + nm)
            cur = {"name": nm, "begin": ln, "lines": [], "closed": False, "fault": False,
                   "pass": sum(1 for x in cap.sections if x["name"] == nm)}
            cap.sections.append(cur)
            continue
        if text.startswith("END:"):
            m = END_RE.match(text)
            if not m or not cur or m.group(1) != cur["name"]:
                cap.flag(no, "NESTING", text)
                cur = None
                continue
            cur["closed"] = True
            cur["end"] = ln
            if "wd_test" in cur:
                cap.flag(cur["wd_test"], "WATCHDOG", "SELFTEST watchdog without SELF OK")
            body = data[cur["begin"].end:start]
            if not crc_ok(body, int(m.group(3), 16), crc16):
                cap.flag(no, "SUM-BAD", "section %s sum=%s computed %04X" %
                         (cur["name"], m.group(3), crc16(body)))
            nrows = sum(1 for l in cur["lines"] if l.text.split(" ", 1)[0] in MEAS)
            if nrows != int(m.group(2)):
                cap.flag(no, "ROWS-MISMATCH", "%s rows=%s counted %d" %
                         (cur["name"], m.group(2), nrows))
            cur = None
            continue
        if cur is None:
            if text.strip():
                cap.flag(no, "GRAMMAR", "outside a section: " + text[:60])
            continue
        cur["lines"].append(ln)
        kind = text.split(" ", 1)[0]
        if kind not in MEAS + OTHER:
            cap.flag(no, "GRAMMAR", text[:60])
            continue
        row = parse_row(cap, ln, cur["name"])
        if row is None:
            continue
        row["section"] = cur
        row["pass"] = cur["pass"]
        cap.rows.append(row)
        if kind == "FAULT":
            cur["fault"] = True
            cap.flag(no, "FAULT", text)
        elif kind == "WATCHDOG":
            if cur["name"] == "SELFTEST":
                cur["wd_test"] = no
            else:
                cap.flag(no, "WATCHDOG", text)
        elif kind == "TIMEOUT":
            cap.flag(no, "TIMEOUT", text)
        elif kind == "SKIP":
            cap.flag(no, "SKIP", text)
        elif kind == "RESTORE" and text.rstrip().endswith("FAIL"):
            cap.flag(no, "RESTORE-FAIL", text)
        elif kind == "SELF" and " FAIL" in text:
            cap.flag(no, "SELF-FAIL", text)
        elif kind == "SELF" and text.startswith("SELF WATCHDOG OK"):
            cur.pop("wd_test", None)
    if cur:
        cap.flag(cur["begin"].no, "TRUNCATED", "BEGIN:%s has no END%s" % (cur["name"], last_row(cur)))
    if cap.header is None:
        cap.flag(0, "HEADER-MISSING", "no XE10T header line")
    elif cap.header["crc"].upper() != cap.header["imgcrc"].upper():
        cap.flag(cap.header["line"], "IMAGE-CORRUPT",
                 "crc=%s imgcrc=%s" % (cap.header["crc"], cap.header["imgcrc"]))
    cap.all_rows = cap.rows
    cap.rows = [r for r in cap.all_rows if r["pass"] == 0]
    if cap.done is None:
        cap.flag(0, "DONE-MISSING", "no XE10T DONE line: the run was truncated")
    else:
        ln, nsec, want = cap.done
        if not crc_ok(data[:ln.start], want, crc32):
            cap.flag(ln.no, "DONE-BAD", "sum=%08X computed %08X" % (want, crc32(data[:ln.start])))
        closed = sum(1 for s in cap.sections if s["closed"])
        if nsec != closed:
            cap.flag(ln.no, "DONE-BAD", "sections=%d, %d closed" % (nsec, closed))
    analyse(cap)
    return cap


def analyse(cap):
    cal_calibrate(cap)
    for r in getattr(cap, "all_rows", cap.rows):
        if r["kind"] == "R":
            r_row(cap, r)
        if r["kind"] in ("R", "T"):
            if r["section"]["fault"]:
                r["flags"].append("AFTER-FAULT")
            if cap.untrusted:
                r["flags"].append("UNTRUSTED")
    window_overhead(cap)
    cap.sweeps = sweeps(cap)


@functools.lru_cache(maxsize=1)
def single_case_re():
    """The tags of the probe's single-instruction cases (`CASE tag, unit, n, 1, 1, ...`: one
    `rep` string instruction per window), with the suffixes a section adds (_24O, _M1, a port).
    A macro's `\\p\\()` prefix matches any name."""
    import glob
    import os
    pats = set()
    for f in glob.glob(os.path.join(os.path.dirname(os.path.abspath(__file__)), "*.inc")):
        text = open(f, encoding="ascii", errors="replace").read()
        for m in re.finditer(r'^\s*CASE\s+"([^"]+)",\s*"[^"]*",\s*\w+,\s*1,\s*1,', text, re.M):
            stem = "[A-Z0-9]+".join(re.escape(x) for x in m.group(1).split("\\p\\()"))
            pats.add(stem + ("[A-Z0-9]*" if stem.endswith("_") else "(?:_[A-Z0-9_]*)?"))
    return re.compile("^(?:%s)$" % "|".join(sorted(pats))) if pats else None


def window_overhead(cap):
    """O, the PIT counts of a window outside its n units. `R CAL WINDOW` times an empty case
    (v2 binaries); without it, the median control of the single-instruction cases stands in
    (each is O plus setup, one loop pass and post: a few clocks over O). Sets cap.window and
    every R row's pit_o_ns = (pit - O) / n in ns; a capture with neither keeps no pit_o_ns."""
    rs = [r for r in cap.rows if r["kind"] == "R" and not r.get("refused")]
    cw = [r for r in rs if r["sec"] == "CAL" and r["tag"] == "WINDOW"]
    if cw:
        vals = [v for r in cw for v in (r["pit"][1], r["ctl_pit"][1])]
        how = "CAL WINDOW (an empty case)"
    else:
        rx = single_case_re()
        cw = [r for r in rs if rx and r["nop"] == 0 and rx.match(r["tag"])]
        vals = [r["ctl_pit"][1] for r in cw]
        how = "the median control of %d single-instruction case(s)" % len(cw)
    if not vals:
        cap.window = None
        return
    o = statistics.median(vals)
    cap.window = {"pit": o, "line": cw[0]["line"], "how": how}
    ratio = ratio_of(cap)
    for r in getattr(cap, "all_rows", cap.rows):
        if r["kind"] == "R" and "PIT-CH0-WRITTEN" not in r["flags"]:
            pu = unwrap(cap, r["art"][1], r["pit"][1])
            r["pit_o_ns"] = (pu - o) * 1e9 / (ratio * ARTIC_HZ) / r["n"]


def cal_calibrate(cap):
    c = cap.cal
    info = [r for r in cap.rows if r["kind"] == "I" and r["sec"] == "CAL"]
    for r in info:
        c.update(r["kv"])
        c["info_line"] = r["line"]
    pw = [r for r in cap.rows if r["kind"] == "P" and r["sec"] == "CAL" and r["tag"] == "PITWIN"]
    pw = [r for r in pw if num(r["kv"].get("art")) and num(r["kv"].get("pit")) is not None]
    sa = sum(num(r["kv"]["art"]) for r in pw)
    sp = sum(num(r["kv"]["pit"]) for r in pw)
    if sa > 0:
        c["ratio"] = sp / sa
        c["ratio_line"] = pw[0]["line"]
    elif "ratio_x1000" in c and c["ratio_x1000"].isdigit():
        c["ratio"] = int(c["ratio_x1000"]) / 1000.0
    c["mod"] = num(c.get("pit_mod")) or 65536
    vs = []
    for r in cap.rows:
        if r["kind"] != "P" or r["sec"] != "CAL":
            continue
        d = r["kv"]
        art, edges = num(d.get("art")), num(d.get("edges"))
        if r["tag"] == "PITEDGE" and edges and art:
            per = art / edges
            c["pitedge_ticks"] = per
            c["pitedge_mod"] = per * c.get("ratio", NOM_RATIO)
        elif r["tag"] == "VSYNC" and edges and art:
            tpf = art / edges
            vp = num(d.get("pit"))
            want = art * c.get("ratio", NOM_RATIO)
            if vp is not None and abs(vp - want) > 0.001 * want:
                cap.flag(r["line"], "VSYNC-PIT-INVALID",
                         "pit=%d against art x ratio = %.0f: the field is not the frame's PIT count"
                         % (vp, want))
            vs.append((r, art, edges, tpf))
            c.setdefault("vsync_ticks", tpf)
            c.setdefault("vsync_line", r["line"])
            c.setdefault("vsync_hz", ARTIC_HZ / tpf)
            ts = num(d.get("tsc"))
            if ts:
                c["vsync_tsc_mhz"] = ts / (art / ARTIC_HZ) / 1e6
        elif r["tag"] == "TSC" and art and num(d.get("tsc")):
            c["tsc_mhz"] = num(d["tsc"]) / (art / ARTIC_HZ) / 1e6
    for r, art, edges, tpf in vs:
        nom = min(NOM_FRAMES, key=lambda f: abs(f - tpf))
        others = [t for q, _, _, t in vs if q is not r]
        if abs(tpf - nom) / nom > 0.005 or any(abs(tpf - t) / t > 0.005 for t in others):
            cap.flag(r["line"], "PHASE-MISALIGNED",
                     "VSYNC art=%d edges=%d -> %.2f ticks/period (%.2f periods of %.1f)" %
                     (art, edges, tpf, art / nom, nom))
        elif abs(tpf - nom) > 2:
            cap.flag(r["line"], "VSYNC-OFF-NOMINAL", "%.2f ticks/frame against %.1f" % (tpf, nom))
    if c.get("verdict", "OK") != "OK" and info:
        cap.untrusted = True
        cap.flag(c["info_line"], "CAL-FAIL", "verdict=%s why=%s" % (c["verdict"], c.get("why", "?")))


def ratio_of(cap):
    return cap.cal.get("ratio", NOM_RATIO)


def unwrap(cap, art, pit):
    mod, ratio = cap.cal.get("mod", 65536), ratio_of(cap)
    if mod <= 0:
        return pit
    k = round((art * ratio - pit) / mod)
    return pit + max(k, 0) * mod


def r_row(cap, r):
    n, f = r["n"], r["flags"]
    a, c = r["art"], r["ctl_art"]
    r["gross_ns"] = a[1] * TICK_NS / n
    r["ctl_ns"] = c[1] * TICK_NS / n
    ratio = ratio_of(cap)
    pu = unwrap(cap, a[1], r["pit"][1])
    r["pit_ns"] = pu * 1e9 / (ratio * ARTIC_HZ) / n
    pc = unwrap(cap, c[1], r["ctl_pit"][1])
    r["ctl_pit_ns"] = pc * 1e9 / (ratio * ARTIC_HZ) / n
    d_art, d_pit = a[1] - c[1], pu - pc
    exp = d_art * ratio
    tol = max(0.001 * abs(exp), 2 * ratio)
    if r["sec"] == "IOK" and r["tag"] == "W8_0071":
        f.append("PIT-CH0-WRITTEN")     # the body reloads channel 0, the harness's PIT timebase
    elif abs(d_pit - exp) > tol:
        f.append("PIT-DISAGREE")
    if r["sec"] == "CPU" and r["tag"] == "CHASE64" and (cap.header or {}).get("ver") == "1":
        f.append("CHAIN-OVERWRITTEN")   # v1: earlier rows zero the chain, every load reads fs:[0]
    if (a[2] - a[0]) > max(0.02 * a[1], 1) or (c[2] - c[0]) > max(0.02 * c[1], 1):
        f.append("SPREAD")
    if r["shell"] != r["bshell"]:
        f.append("CONTROL-MISMATCH")
        r["refused"] = True
        cap.flag(r["line"], "CONTROL-MISMATCH", "%s %s shell=%s bshell=%s" %
                 (r["sec"], r["tag"], r["shell"], r["bshell"]))
    if r["to"]:
        f.append("POLL-TIMEOUT")
    i1 = r.get("if1")
    if i1 is not None and abs(i1 - a[1]) > max(0.02 * a[1], 1):
        f.append("IF1-NOISE")
    if r["nop"] == 0:
        r["net_ns"] = (a[1] - c[1]) * TICK_NS / n
        if a[1] - c[1] < -1:
            f.append("NET-NEGATIVE")
        if r["net_ns"] > 50_000 and "KiB" not in r["unit"]:
            f.append("NET-HUGE")


def fit_sweep(points):
    """points: [(k, gross_ns, ctl_ns, tick_ns_per_unit)] sorted by k.
    -> dict(period, shell, issue, knee, residual, flag).

    The excess d = gross - control is the device wait plus the access's own issue cost: the
    control leaves the access instruction out, so once the CPU side (shell + k nops + the
    access) is longer than the device period, gross follows control + issue, not control.
    The issue cost is the excess at the largest k, trusted only when the two largest k agree
    (within 2 % of gross or one tick per unit) or it is nil (gross = control); then the plateau is every point whose excess
    is above it, the period its median gross, and the knee the first k past the plateau. A
    sweep whose last two excesses disagree never left the plateau (KNEE-NOT-FOUND: the period
    is the median gross of the whole sweep); points above the line whose gross climbs with k
    are an issue-cost wobble, not a device wait (PLATEAU-NOT-FLAT); one with no point above the issue line has no
    visible device period (NO-PLATEAU: the period is at most the k=0 gross)."""
    tol = [max(0.02 * g, q) for _, g, _, q in points]
    d = [g - c for _, g, c, _ in points]
    res = {"shell": points[0][2], "knee": None, "flag": "", "issue": None, "bound": ""}
    if len(points) >= 2 and (abs(d[-1] - d[-2]) <= max(tol[-1], tol[-2]) or d[-1] <= tol[-1]):
        e = d[-1]
        res["issue"] = e
        over = [i for i in range(len(points)) if d[i] > e + tol[i]]
        if not over:
            res.update(period=points[0][1], flag="NO-PLATEAU", bound="<=")
        else:
            res["period"] = statistics.median(points[i][1] for i in over)
            res["knee"] = points[over[-1] + 1][0]
            pg = [points[i][1] for i in over]
            if max(pg) - min(pg) > 2 * max(0.02 * res["period"], max(tol[i] for i in over)):
                res["flag"] = "PLATEAU-NOT-FLAT"
        model = [max(res["period"], c + e) for _, _, c, _ in points]
    else:
        res.update(period=statistics.median(g for _, g, _, _ in points), flag="KNEE-NOT-FOUND")
        model = [res["period"]] * len(points)
    errs = [(m - g) / g for m, (_, g, _, _) in zip(model, points) if g > 0]
    res["residual"] = (sum(e * e for e in errs) / len(errs)) ** 0.5 if errs else 0.0
    return res


def sweeps(cap):
    groups = {}
    for r in cap.rows:
        if r["kind"] == "R" and not r.get("refused"):
            groups.setdefault((r["sec"], r["tag"]), []).append(r)
    out = {}
    for key, rows in groups.items():
        if len({r["nop"] for r in rows}) < 2:
            continue
        rows.sort(key=lambda r: r["nop"])
        pts = [(r["nop"], r["gross_ns"], r["ctl_ns"], TICK_NS / r["n"]) for r in rows]
        res = fit_sweep(pts)
        res["line"] = rows[0]["line"]
        res["rows"] = rows
        out[key] = res
        if res["flag"]:
            cap.flag(rows[0]["line"], res["flag"], "%s %s" % key)
    return out


def raster_rows(cap):
    """/RASTER's P rows -> derived dicts: where the phase's writes landed (in raster lines
    after the VSYNC rising edge, and as the display line that is), how long a write burst
    took, and for the toggle phases the length of one `out` in dots - the dash a
    dot-immediate palette paints. The picture itself is the evidence; these say where to
    look and what size the features should be."""
    out = []
    tpf = cap.cal.get("vsync_ticks", NOM_FRAMES[0])
    line_ticks = tpf / RASTER_LINES
    for r in cap.rows:
        if r["kind"] != "P" or r["sec"] != "RASTER":
            continue
        d = r["kv"]
        n = num(d.get("frames")) or 0
        res = {"tag": r["tag"], "line": r["line"], "frames": n, "to": num(d.get("to")) or 0}
        if n:
            at = num(d["at_sum"]) / n
            dur = num(d["dur_sum"]) / n
            res["at_lines"] = at / line_ticks
            res["display_line"] = (RASTER_VSYNC_LINE + res["at_lines"]) % RASTER_LINES
            res["jitter_lines"] = (num(d["at_max"]) - num(d["at_min"])) / line_ticks
            res["burst_us"] = dur * TICK_NS / 1000
            res["band_lines"] = dur / line_ticks
            outs = num(d.get("outs")) or 0
            if r["tag"] != "SPLIT" and outs:
                res["ns_per_out"] = dur * TICK_NS / outs
                res["dots_per_out"] = res["ns_per_out"] / DOT_NS
        out.append(res)
    return out


RASTER_LOOK = {
    "SPLIT": "red above the split line, green below; a single colour for the whole screen = "
             "the palette is latched per frame; a short yellow dash ON the split line = the "
             "DAC takes each write at once (G=F lands one `out` before R=0); a clean edge = "
             "it takes writes at a line boundary",
    "TOGGLE": "a band of the given height in grey; inside it dashes of light blue and olive, "
              "each ~dots_per_out long, staggered line to line = dot-immediate; whole lines "
              "of one colour = latched at each line; no band (plain grey) = latched per frame",
    "DTOGGLE": "the same three pictures for the 8-colour DIGITAL palette (blue/black dashes, "
               "whole blue/black lines, or plain black)",
}


# Reference facts the /OPNA2 verdicts use (the probe records raw values only):
#  * register 0xFF: YM2608 answers 01, YMF288 02, YM2203 has no ID register and answers 0
#    above 0x0F (ymfm src/ymfm_opn.cpp ym2608::read_data `// FF: ID code` result = 1,
#    ymf288::read_data result = 2, ym2203::read_data `if (m_address < 0x10)` else 0); NP2kai's
#    -86 glue answers 1 (cbus/board86.c opna_i18a `else if (nAddress == 0xff) return 1;`),
#    its 26K glue the last byte written (cbus/board26k.c opn_i18a `return g_opna[0].s.data;`);
#  * status 0 of both chips carries only BUSY (bit 7) and the two timer flags (ymfm
#    ym2608::read_status masks to STATUS_TIMERA | STATUS_TIMERB, ymfm_opn.h STATUS_BUSY 0x80);
#  * status 1 (+4, YM2608 only): EOS 0x04, BRDY 0x08, ZERO 0x10, PCM busy 0x20 (ymfm_opn.h
#    STATUS_ADPCM_B_*);
#  * timer A counts 72 master clocks of 3.9936 MHz per step = 18.029 us (NP2kai
#    sound/opntimer.c `l = 18 * (1024 - ...)` in us units), timer B 16 times that = 288.46 us
#    (`l = 288 * (256 - opna->s.reg[0x26])`).
O2_TA_US = 72e6 / 3_993_600
O2_TB_US = 16 * O2_TA_US
AU_SAMP_TICKS = 30720
O2_POLL_BINS = ("1", "2", "3", "4", "5-8", "9-16", "17-32", "33-64", "65+")


def hx(v):
    try:
        return int(v, 16)
    except (TypeError, ValueError):
        return None


def o2_timer_fit(T, us, kind, base):
    """-> (slope us/count, intercept us, per-read us, points) from the TMRx_ T rows, or None.

    The points are (counts, start-to-flag median us, line). The per-read time is the
    least-squares slope of the start-to-flag medians on the flag-poll read medians: the
    o2_tmr loop polls the status from the 0x27 start write to the flag, so reads x that
    time is the start-to-flag time of a trial whose own clock started earlier."""
    pts, rds = [], []
    for tag, r in T.items():
        if tag.startswith(kind) and "_288" not in tag and "_088" not in tag:
            t = r["fields"]["start_pit"][1] * us
            pts.append((base - int(tag[len(kind):], 16), t, r["line"]))
            if "reads" in r["fields"]:
                rds.append((r["fields"]["reads"][1], t))
    if len(pts) < 2:
        return None

    def ls(xy):
        n = len(xy)
        mx, my = sum(p[0] for p in xy) / n, sum(p[1] for p in xy) / n
        sxx = sum((p[0] - mx) ** 2 for p in xy)
        k = sum((p[0] - mx) * (p[1] - my) for p in xy) / sxx if sxx else 0.0
        return k, my - k * mx

    pts.sort()
    slope, icpt = ls([(c, t) for c, t, _ in pts])
    per_read = ls(rds)[0] if len(rds) >= 2 else None
    return slope, icpt, per_read, pts


def busy_class(sec, tag, r, xs, us, txt, exp, hsel=None):
    """One BUSY class (a T row with busy_pit/polls and its i=H histogram row, /OPNA2's and
    /OPNA3's format): a text line into txt, the first-poll-clear share into exp. hsel picks
    the histogram row among several (a kv dict subset); default the first i=H row."""
    h = [x for x in xs if x["kv"].get("i") == "H" and
         all(x["kv"].get(k) == v for k, v in (hsel or {}).items())]
    line = "%s: busy med %.2f us max %.2f us, polls %s" % (
        tag, r["fields"]["busy_pit"][1] * us, r["fields"]["busy_pit"][2] * us,
        "/".join(map(str, r["fields"]["polls"])))
    if h:
        ph = [int(v) for v in h[0]["kv"].get("polls_h", "").split(",") if v.isdigit()]
        th = h[0]["kv"].get("pit_h", "")
        n = sum(ph) or 1
        line += "; polls hist %s; pit hist(8) %s; first poll clear %.1f%%" % (
            " ".join("%s:%d" % (O2_POLL_BINS[i], c) for i, c in enumerate(ph) if c), th,
            100.0 * ph[0] / n if ph else 0)
        if ph:
            exp.append(("%s.%s.first_clear_pct" % (sec, tag), "%.1f" % (100.0 * ph[0] / n), "pct",
                        h[0]["line"], "histogram"))
    txt.append(line)


@analyser
def opna2(cap):
    """-> (text lines, expect tuples (name, value, unit, line, method)) for the OPNA2 rows."""
    rows = [r for r in cap.rows if r["sec"] == "OPNA2" and r["kind"] in ("X", "T")]
    if not rows:
        return [], []
    us = 1.0 / (ratio_of(cap) * ARTIC_HZ / 1e6)
    txt, exp = [], []
    T = {r["tag"]: r for r in rows if r["kind"] == "T"}

    def X(tag):
        return [r for r in rows if r["kind"] == "X" and r["tag"] == tag]

    for idr in X("ID"):
        d = idr["kv"]
        b = d.get("b", "?")
        st = hx(d.get("st"))
        idc = {r["kv"].get("ext"): r["kv"] for r in X("IDC") if r["kv"].get("b") == b}
        notes = []
        if st == 0xFF:
            verdict = "absent (status reads FF; +2/+4/+6 %s/%s/%s)" % (d.get("d"), d.get("e"), d.get("f"))
        else:
            ids = sorted({v.get("id") for v in idc.values()})
            idv = hx(ids[0]) if len(ids) == 1 else None
            if len(ids) > 1:
                notes.append("ID differs with the extension: %s" % "/".join(ids))
            chip = {0x01: "YM2608", 0x02: "YMF288", 0x00: "YM2203 (no ID register)",
                    0xFF: "echoes the select (26K-glue-like)"}.get(idv, "unknown ID %s" % ids)
            ssg = all(v.get("w5a") == "5A" and v.get("wa5") == "A5" for v in idc.values()) and idc
            notes.append("SSG read-back %s" % ("yes" if ssg else "NO"))
            if st is not None and st & 0x7C:
                notes.append("status bits 6-2 set (%02X): not a lone YM2608/YM2203" % st)
            e0, e1 = idc.get("0", {}), idc.get("1", {})
            s40, s41 = e0.get("s4"), e1.get("s4")
            if s40 == "FF" and s41 not in (None, "FF"):
                notes.append("0xA460 bit 0 opens +4/+6 (86-board extension gate)")
            elif s40 == "FF" and s41 == "FF":
                notes.append("+4/+6 never answer")
            elif s40 is not None:
                notes.append("+4/+6 answer with the extension closed (s4=%s/%s)" % (s40, s41))
            if e0.get("st") and e1.get("st") and e0["st"] != e1["st"]:
                notes.append("status at +0 moves with the extension (%s/%s)" % (e0["st"], e1["st"]))
            verdict = chip
            exp.append(("OPNA2.BASE%s.id" % b, ids[0] if ids else "-", "hex", idr["line"], "raw"))
        exp.append(("OPNA2.BASE%s.status" % b, d.get("st", "-"), "hex", idr["line"], "raw"))
        txt.append("base %s: %s%s" % (b, verdict, "; " + "; ".join(notes) if notes else ""))
    for tag in sorted(T):
        if "_288" in tag or "_088" in tag:
            r = T[tag]
            f = r["fields"].get("busy_pit") or r["fields"].get("start_pit")
            if f:
                txt.append("  %s: %s med %.2f us" % (tag, "busy" if "busy_pit" in r["fields"] else
                                                    "start-to-flag", f[1] * us))
    w = X("ADB_W")
    if w:
        brdy = [r for r in w if num(r["kv"].get("reads")) is not None and num(r["kv"]["reads"]) < 4096
                and (hx(r["kv"].get("st")) or 0) & 0x08]
        eos = [r for r in w + X("ADB_END") if (hx(r["kv"].get("st")) or 0) & 0x04]
        txt.append("ADPCM-B: BRDY after %d of %d data writes (%s)%s" % (
            len(brdy), len(w), "present: a YM2608" if brdy else "never: no ADPCM-B",
            "; EOS first at %s line %d" % (eos[0]["tag"] + " i=" + eos[0]["kv"].get("i", "-"),
                                           eos[0]["line"]) if eos else "; EOS never set"))
        exp.append(("OPNA2.ADB_W.brdy_writes", len(brdy), "count", w[0]["line"], "count"))
        setup = X("ADB_SETUP")
        if setup:
            k = setup[0]["kv"]
            txt.append("  ADPCM-B status: entered %s, after reset %s, after memory-write setup %s" %
                       (k.get("st0"), k.get("s_rst"), k.get("s_set")))
    fr = X("FR_ADB")
    if fr:
        first = sum(1 for r in fr if not (hx(r["kv"].get("st1")) or 0) & 0x0C)
        pits = sorted(num(r["kv"].get("pit")) or 0 for r in fr)
        txt.append("ADPCM-B 0x110<-80: flags clear at the first read in %d/%d; med %.2f us" %
                   (first, len(fr), pits[len(pits) // 2] * us))
        exp.append(("OPNA2.FR_ADB.first_read_clear", "%d/%d" % (first, len(fr)), "trials",
                    fr[0]["line"], "count"))
    for tag in [t for t in T if t.startswith("BUSY_")]:
        busy_class("OPNA2", tag, T[tag], X(tag), us, txt, exp)
    b2 = X("B2B_SSG")
    if b2:
        ok = sum(1 for r in b2 if r["kv"].get("r0b") == r["kv"].get("v1") and
                 r["kv"].get("r0c") == r["kv"].get("v2"))
        txt.append("B2B SSG pair: both writes landed in %d/%d" % (ok, len(b2)))
        exp.append(("OPNA2.B2B_SSG.both_landed", "%d/%d" % (ok, len(b2)), "trials", b2[0]["line"],
                    "count"))
    fa = o2_timer_fit(T, us, "TMRA_", 1024)
    for tag in ("B2B_TMR", "B2B_TMR3"):
        b = X(tag)
        if not b:
            continue
        cls = {}
        for r in b:
            t_us = (num(r["kv"].get("art")) or 0) * TICK_NS / 1000
            if not (hx(r["kv"].get("st")) or 0) & 0x01:
                n = 0
            elif t_us < 2000:
                # The row's clock starts BEFORE the two load writes, and on B2B_TMR the
                # 0x27 start is BUSY-polled, so a write delayed by BUSY (about 29 us on the
                # machine for a quarter of its data writes) adds its wait to pit= and reads
                # as 8 counts. The flag-poll reads count only from the start write: at the
                # TMRA rows' per-read time they give the start-to-flag time, which the TMRA
                # fit turns into counts.
                if fa and fa[2] and fa[0] > 0:
                    t_st = (num(r["kv"].get("reads")) or 0) * fa[2]
                    n_est = (t_st - fa[1]) / fa[0]
                else:
                    n_est = (num(r["kv"].get("pit")) or 0) * us / O2_TA_US
                n = min((6, 8), key=lambda c: abs(c - n_est))
            else:
                # Nominal counts: the fit's slope comes from 1-64 counts and its poll-phase
                # spread does not extrapolate to 1024 (the machine's 1024-count trials read
                # 18.05 us/count against the fit's 17.94).
                n_est = t_us / O2_TA_US
                n = min((1022, 1024), key=lambda c: abs(c - n_est))
                if abs(n - n_est) > 8:
                    n = -int(round(n_est))
            cls[n] = cls.get(n, 0) + 1
        names = {6: "both landed", 8: "0x25 lost", 1022: "0x24 lost", 1024: "both lost",
                 0: "no flag (start lost)"}
        txt.append("%s: %s" % (tag, ", ".join(
            "%s %d" % (names.get(k, "other (%d counts)" % -k), v)
            for k, v in sorted(cls.items(), key=lambda kv: abs(kv[0])))))
        exp.append(("OPNA2.%s.both_landed" % tag, "%d/%d" % (cls.get(6, 0), len(b)), "trials",
                    b[0]["line"], "count"))
    for tag, mask in (("FR_TMRA", 1), ("FR_TMRB", 2)):
        f = X(tag)
        if not f:
            continue
        first = sum(1 for r in f if not (hx(r["kv"].get("st1")) or 0) & mask)
        irq_up = sum(1 for r in f if (hx(r["kv"].get("irr0")) or 0) & 0x10)
        irq_after = sum(1 for r in f if (hx(r["kv"].get("irr1")) or 0) & 0x10)
        tr = T.get(tag, {"fields": {}})["fields"]
        msg = "%s: flag clear at the first read in %d/%d" % (tag, first, len(f))
        if "busy_pit" in tr:
            msg += ", reset med %.2f us" % (tr["busy_pit"][1] * us)
        msg += "; IRQ12 (slave IRR bit 4) up before %d/%d, still up at the first IRR read after %d/%d" % (
            irq_up, len(f), irq_after, len(f))
        if "irr_pit" in tr:
            msg += ", drop med %.2f us (%s IRR reads)" % (tr["irr_pit"][1] * us,
                                                         "/".join(map(str, tr["irr_reads"])))
        txt.append(msg)
        exp.append(("OPNA2.%s.first_read_clear" % tag, "%d/%d" % (first, len(f)), "trials",
                    f[0]["line"], "count"))
        exp.append(("OPNA2.%s.irq_up_after_reset" % tag, "%d/%d" % (irq_after, len(f)), "trials",
                    f[0]["line"], "count"))
        if "irr_pit" in tr:
            exp.append(("OPNA2.%s.irq_drop_us" % tag, "%.2f" % (tr["irr_pit"][1] * us), "us",
                        T[tag]["line"], "median"))
    for kind, per, base in (("TMRA_", O2_TA_US, 1024), ("TMRB_", O2_TB_US, 256)):
        f = o2_timer_fit(T, us, kind, base)
        if not f:
            continue
        slope, icpt, _, pts = f
        txt.append("%s start-to-flag: %s; fit %.3f us/count (nominal %.3f), intercept %.2f us "
                   "(start latency + poll)" % (kind.rstrip("_"), ", ".join(
                       "%d:%.1f" % (c, t) for c, t, _ in pts), slope, per, icpt))
        exp.append(("OPNA2.%s.period_us" % kind.rstrip("_"), "%.3f" % slope, "us", pts[0][2], "fit"))
        exp.append(("OPNA2.%s.start_us" % kind.rstrip("_"), "%.2f" % icpt, "us", pts[0][2], "fit"))
    return txt, exp


# /OPNA3 writes the rhythm instrument levels 0x18-0x1D the way MDRV2 3.4F does (one BUSY poll,
# select, data, next). The rows are raw; what decides the question the section was written for
# (does the chip keep every one of six back-to-back level writes?) is the /LISTEN phases, by
# ear: the rhythm registers have no read-back. The references disagree on the mechanism:
# NP2kai sound/rhythmc.c rhythm_setreg applies every 0x18-0x1D write at once, ymfm
# adpcm_a_engine::write stores every register, the vendored jt12 keeps ONE pending level word
# (jt12_mmr `lracl`/`up_lracl`) that the rhythm gain ring takes when it reaches the drum.
O3_LISTEN_LOOK = {
    "LISTEN_SLOW": "the reference: the bass drum at level 1F, 8 hits",
    "LISTEN_B2B": "as loud as PHASE 1 = every back-to-back level write kept; quiet (about 23 dB "
                  "down, level 0) = the first write (0x18) lost",
    "LISTEN_B2B_REV": "the bass-drum write last: loud in any model; if PHASE 2 was quiet and "
                      "this is loud, the chip holds one pending level word (jt12-like)",
}


def _ints(v):
    try:
        return [int(x) for x in (v or "").split(",")]
    except ValueError:
        return []


@analyser
def opna3(cap):
    """-> (text lines, expect tuples (name, value, unit, line, method)) for the OPNA3 rows."""
    rows = [r for r in cap.rows if r["sec"] == "OPNA3" and r["kind"] in ("X", "T")]
    if not rows:
        return [], []
    us = 1.0 / (ratio_of(cap) * ARTIC_HZ / 1e6)
    txt, exp = [], []
    T = {r["tag"]: r for r in rows if r["kind"] == "T"}

    def X(tag):
        return [r for r in rows if r["kind"] == "X" and r["tag"] == tag]

    if "BUSY_RHY18" in T:
        busy_class("OPNA3", "BUSY_RHY18", T["BUSY_RHY18"], X("BUSY_RHY18"), us, txt, exp)
    o3_spacing(cap, rows, txt)
    for tag in ("B2B_RHYLVL", "B2B_RHYKEY"):
        raw = [r for r in X(tag) if (r["kv"].get("i") or "").isdigit()]
        if not raw:
            continue
        regs = {}
        for r in X(tag):
            if r["kv"].get("i") == "H" and (r["kv"].get("w") or "").isdigit():
                regs[int(r["kv"]["w"])] = r["kv"].get("reg", "?")
        polls = [_ints(r["kv"].get("polls")) for r in raw]
        pits = [_ints(r["kv"].get("pit")) for r in raw]
        dds = [_ints(r["kv"].get("dd")) for r in raw]
        nw = max(len(p) for p in polls)
        allp = [v for p in polls for v in p]
        allt = [v for p in pits for v in p]
        busy = sum(1 for v in allp if v > 1)
        n = len(allp) or 1
        spacing = sorted(v for d in dds for v in d[1:])
        msg = ("%s: %d trials x %d writes; BUSY seen after %d/%d data writes (first poll clear "
               "%.1f%%), wait med %.2f us max %.2f us" % (
                   tag, len(raw), nw, busy, len(allp), 100.0 * (len(allp) - busy) / n,
                   sorted(allt)[len(allt) // 2] * us if allt else 0, max(allt or [0]) * us))
        if spacing:
            msg += "; data-to-data spacing med %.2f us (min %.2f)" % (
                spacing[len(spacing) // 2] * us, spacing[0] * us)
        txt.append(msg)
        per = []
        for k in range(nw):
            pk = [p[k] for p in polls if len(p) > k]
            tk = sorted(t[k] for t in pits if len(t) > k)
            per.append("%s busy %d/%d max %.2f us" % (
                regs.get(k, "w%d" % k), sum(1 for v in pk if v > 1), len(pk),
                (tk[-1] if tk else 0) * us))
        txt.append("  per write: " + "; ".join(per))
        exp.append(("OPNA3.%s.busy_writes" % tag, "%d/%d" % (busy, len(allp)), "writes",
                    raw[0]["line"], "count"))
        exp.append(("OPNA3.%s.first_clear_pct" % tag, "%.1f" % (100.0 * (len(allp) - busy) / n),
                    "pct", raw[0]["line"], "count"))
        exp.append(("OPNA3.%s.busy_max_us" % tag, "%.2f" % (max(allt or [0]) * us), "us",
                    raw[0]["line"], "max"))
        if spacing:
            exp.append(("OPNA3.%s.spacing_us" % tag, "%.2f" % (spacing[len(spacing) // 2] * us),
                        "us", raw[0]["line"], "median"))
    for tag in ("LISTEN_SLOW", "LISTEN_B2B", "LISTEN_B2B_REV"):
        for r in X(tag):
            p = _ints(r["kv"].get("polls"))
            t = _ints(r["kv"].get("pit"))
            pre = r["kv"].get("pre_polls")
            txt.append("%s: regs %s, %s, polls %s (busy %d/%d, max %.2f us)%s, keys %s" % (
                tag, r["kv"].get("regs", "?"),
                "200 us apart" if r["kv"].get("slow") == "1" else "back to back",
                ",".join(map(str, p)), sum(1 for v in p if v > 1), len(p),
                max(t or [0]) * us, "; the slow C0 preset polls %s" % pre if pre else "",
                r["kv"].get("keys", "?")))
            txt.append("  listen: %s" % O3_LISTEN_LOOK[tag])
    o3_sweep(cap, us, X("SWEEP"), txt, exp)
    o3_sweepn(cap, us, X("SWEEPN"), txt, exp)
    return txt, exp


def o3_spacing(cap, rows, txt):
    """The select-to-data spacing the binary used. A STATE OPNA3 `sd5f=N` names the `out 5Fh`
    written between every select and its data (O3_SD5F in sec_opna3.inc). A capture without it
    comes from an earlier binary: its SWEEP pair wrote each data one I/O access after its select
    (about 0.85 us on the Xe10), inside the YM2608's select synchronizer (YM2608-LLE
    fmopna_impl.c `write0_en`, 1-2 clocks of 0.75 us), so on the chip the data byte could become
    the address and the 0x18 level write go nowhere whatever the gap; its B2B and LISTEN writes
    had a PIT read (about 2.5 us on the Xe10) between select and data."""
    st = [r for r in cap.rows if r["sec"] == "OPNA3" and r["kind"] == "STATE"]
    sd = st[0]["kv"].get("sd5f") if st else None
    if sd is not None:
        txt.append("select-to-data: %s `out 5Fh` between every select and its data (sd5f=%s)"
                   % (sd, sd))
    elif any(r["tag"] == "SWEEP" for r in rows):
        txt.append("select-to-data: PRE-FIX binary (no sd5f=): the SWEEP pair's data followed "
                   "its select by one I/O access, short of the YM2608's select synchronizer; "
                   "on the chip a step can be quiet whatever its gap")
    else:
        txt.append("select-to-data: pre-sd5f binary: a PIT read between select and data")


def o3_sweep(cap, us, rows, txt, exp):
    """/OPNA3 /SWEEP: one row per step, 0x18 <- DF, the gap, 0x19 <- C0, 4 bass-drum hits.
    `pit` is the measured gap (PIT counts from the latch after the 0x18 data write to the
    latch after the 0x19 data write; the same two instructions follow each data write, so
    it is the data-to-data gap), `tgt` the target it had to reach, `fit` 1 = the fewest
    `out 5Fh` reaching the target, 2 = kept after four attempts BUSY lengthened, 0 = out of
    attempts. The answer is the ear's: the first step whose hits were loud."""
    if not rows:
        return
    plan = [r for r in cap.rows if r["sec"] == "OPNA3" and r["kind"] == "I"
            and r["tag"] == "SWEEP_PLAN"]
    pk = plan[0]["kv"] if plan else {}
    txt.append("SWEEP: %d steps (plan from=%s to=%s, ratio_x1000=%s); gap = 0x18 data write to "
               "0x19 data write" % (len(rows), pk.get("from", "?"), pk.get("to", "?"),
                                    pk.get("ratio_x1000", "?")))
    txt.append("  step target_us actual_us  pit  tgt  n5f tries busy fit  p18  p19   pa pa_us")
    bad = []
    for r in rows:
        d = r["kv"]
        step, gap, pit, tgt = num(d.get("step")), num(d.get("gap_us")), num(d.get("pit")), \
            num(d.get("tgt"))
        fit, papit = num(d.get("fit")), num(d.get("pa_pit"))
        if None in (step, gap, pit, tgt):
            cap.flag(r["line"], "GRAMMAR", "SWEEP row without step/gap_us/pit/tgt")
            continue
        note = ""
        if fit == 2:
            note = "  BUSY lengthened the gap"
        elif fit != 1:
            note = "  no fit: the last attempt stands"
        if pit < tgt:
            note += "  SHORT of the target"
            bad.append(step)
        txt.append("  %4d %9s %9.2f %4d %4d %4s %5s %4s %3s %4s %4s %4s %5s%s" % (
            step, "MIN" if gap == 0 else str(gap), pit * us, pit, tgt, d.get("n5f", "?"),
            d.get("tries", "?"), d.get("busy_tries", "?"), d.get("fit", "?"),
            d.get("p18", "?"), d.get("p19", "?"), d.get("pa", "?"),
            "%.2f" % (papit * us) if papit is not None else "?", note))
        exp.append(("OPNA3.SWEEP.step%02d.gap_us" % step, "%.2f" % (pit * us), "us",
                    r["line"], "single"))
    txt.append("  listen: at the first step whose 4 hits were LOUD the chip kept the 0x18 write; "
               "the gap that loses it lies between the previous step's actual gap and this "
               "one's. Loud, then quiet again at a longer gap, means the outcome depends on the "
               "write's phase: repeat around it with /STEP n /TO m.")
    if bad:
        txt.append("  steps short of their target: %s" % ",".join(map(str, bad)))


def o3_sweepn(cap, us, rows, txt, exp):
    """/OPNA3 /SWEEP /NOBUSY: per trial the preset 0x18 <- 80 (L only, level 0), 0x19 <- 00
    (off), the pair 0x18 <- DF, the gap with no BUSY wait, 0x19 <- 5F (R only, level 1F), then
    a bass-drum hit (t, ARTIC ticks from the sweep's start) and a snare hit (sd ticks later).
    `b19` is the one status read before the 0x19 select: bit 7 set = the select went in while
    the chip held BUSY. Step 0 is the references: ref=1 the pair 200 us apart (both kept),
    ref=2 the preset alone (both lost). The text log holds the timing; which write the chip
    kept is in the recording (xauto_audio.py --sweepn)."""
    if not rows:
        return
    plan = [r for r in cap.rows if r["sec"] == "OPNA3" and r["kind"] == "I"
            and r["tag"] == "SWEEPN_PLAN"]
    pk = plan[0]["kv"] if plan else {}
    refs = [r for r in rows if r["kv"].get("step") == "0"]
    steps = [r for r in rows if r["kv"].get("step") not in (None, "0")]
    txt.append("SWEEPN: %d reference and %d gap trials (plan from=%s to=%s, %s trials a gap, "
               "ratio_x1000=%s); the 0x19 select with no BUSY wait; gap = 0x18 data to 0x19 "
               "data = select to select" % (len(refs), len(steps), pk.get("from", "?"),
                                            pk.get("to", "?"), pk.get("trials", "?"),
                                            pk.get("ratio_x1000", "?")))
    for r in refs:
        d = r["kv"]
        txt.append("  ref=%s trial %s: %s; t=%s sd=%s" % (
            d.get("ref", "?"), d.get("trial", "?"),
            "pair 200 us apart (expect both kept)" if d.get("ref") == "1"
            else "preset alone (expect bass drum L only, quiet; snare silent)",
            d.get("t", "?"), d.get("sd", "?")))
    txt.append("  step trial target_us actual_us  pit  tgt  n5f tries fit  p18  b19 busy19   pa pa_us")
    per = {}
    for r in steps:
        d = r["kv"]
        step, trial, gap, pit, tgt = (num(d.get(k)) for k in ("step", "trial", "gap_us", "pit", "tgt"))
        if None in (step, trial, gap, pit, tgt) or d.get("b19") is None or d.get("t") is None:
            cap.flag(r["line"], "GRAMMAR", "SWEEPN row without step/trial/gap_us/pit/tgt/b19/t")
            continue
        try:
            b19 = int(d["b19"], 16)
        except ValueError:
            cap.flag(r["line"], "GRAMMAR", "SWEEPN b19 not hex")
            continue
        papit = num(d.get("pa_pit"))
        txt.append("  %4d %5d %9s %9.2f %4d %4d %4s %5s %3s %4s   %02X %6s %4s %5s%s" % (
            step, trial, "MIN" if gap == 0 else str(gap), pit * us, pit, tgt, d.get("n5f", "?"),
            d.get("tries", "?"), d.get("fit", "?"), d.get("p18", "?"), b19,
            "yes" if b19 & 0x80 else "no", d.get("pa", "?"),
            "%.2f" % (papit * us) if papit is not None else "?",
            "  SHORT of the target" if pit < tgt else ""))
        per.setdefault(step, []).append((pit, b19))
    for step in sorted(per):
        v = per[step]
        exp.append(("OPNA3.SWEEPN.step%02d.gap_us" % step,
                    "%.2f" % (sorted(p for p, _ in v)[len(v) // 2] * us), "us",
                    rows[0]["line"], "median"))
        exp.append(("OPNA3.SWEEPN.step%02d.busy19" % step,
                    "%d/%d" % (sum(1 for _, b in v if b & 0x80), len(v)), "trials",
                    rows[0]["line"], "count"))
    if per:
        floor = min(p for v in per.values() for p, _ in v)
        txt.append("  the smallest gap made: %.2f us (%d PIT counts)" % (floor * us, floor))
    txt.append("  listen (or xauto_audio.py --sweepn): bass drum L+R loud = 0x18 kept; L only "
               "and quiet = 0x18 lost; snare R = 0x19 kept, silent = 0x19 lost; bass drum R "
               "only = the 0x19 data went to 0x18; snare L+R = the 0x18 data went to 0x19")


# NP2kai's word-read table (io/iocore16.tbl; applied by io/iocore.c iocore_inp16 only when
# `!(port & 0x0c00)`, to `port & 0xff`; `(port & 0xfffc) == 0x005c` is the ARTIC's own word
# read). The probe records raw bytes; this is the reference prediction printed beside them.
AU_NP2_TERM = {}
for _c, _ps in (("2588", (0x01, 0x03, 0x05, 0x07, 0x09, 0x0B, 0x0D, 0x0F, 0x15, 0x19, 0x1F,
                          0x21, 0x23, 0x25, 0x27, 0x29, 0xF2, 0xF6)),
                ("AH=old", (0xD0, 0xD2, 0xD4, 0xD6, 0xD8, 0xDC, 0xDE)),
                ("AH=FF", (0x30, 0x32, 0x34, 0x36, 0x40, 0x42, 0x44, 0x46, 0x71, 0x75, 0x79,
                           0xAD, 0xAF)),
                ("AH=00", (0x60, 0x62, 0x64, 0x68, 0x6A, 0x6C, 0x70, 0x72, 0x74, 0x76, 0x7A,
                           0x7C, 0xA0, 0xA2, 0xA4, 0xA6, 0xA8, 0xAC)),
                ("AH=08", (0x20, 0x22, 0x24, 0x26))):
    for _p in _ps:
        AU_NP2_TERM[_p] = _c
AU_PIT_SPAN = 0x100
AU_MAGIC_AH = 0xC3


def au_np2(port):
    if (port & 0xFFFC) == 0x005C:
        return "artic"
    if port & 0x0C00:
        return "split"
    return AU_NP2_TERM.get(port & 0xFF, "split")


def au_wclass(b0, b1, w):
    """the shapes of NP2kai's table one `in ax,P` is consistent with, against the byte reads
    of P and P+1 (several when the bytes cannot tell them apart, e.g. FF FF)"""
    hi, lo = w >> 8, w & 0xFF
    shapes = []
    if w == 0x2588:
        shapes.append("2588")
    if lo == b0:
        if hi == AU_MAGIC_AH:
            shapes.append("AH=old")
        if hi == b1:
            shapes.append("split")
        for c in (0xFF, 0x00, 0x08):
            if hi == c:
                shapes.append("AH=%02X" % c)
    return shapes or ["other"]


def au_down(a, b):
    """counts a down-counter moved from a to b (mod 65536)"""
    return (a - b) & 0xFFFF


@analyser
def audit(cap):
    """-> (text lines, expect tuples (name, value, unit, line, method)) for the AUDIT rows."""
    rows = [r for r in cap.rows if r["sec"] == "AUDIT" and r["kind"] == "X"]
    if not rows:
        return [], []
    txt, exp = [], []
    st = next((r for r in cap.rows if r["sec"] == "AUDIT" and r["kind"] == "STATE"), None)
    swap = st and st["kv"].get("pit_order") == "1"
    ratio = ratio_of(cap)

    def pair(first, second):
        return (first << 8 | second) if swap else (second << 8 | first)

    for r in rows:
        tag, d, ln = r["tag"], r["kv"], r["line"]
        h = {k: hx(v) for k, v in d.items()}
        if tag.startswith("W") and len(tag) == 5:
            p = int(tag[1:], 16)
            shapes = au_wclass(h["b0"], h["b1"], h["w1"])
            cls = "|".join(shapes)
            np2 = au_np2(p)
            txt.append("%s in ax=%04X (bytes %02X %02X) -> %s; NP2kai %s%s%s" % (
                tag, h["w1"], h["b0"], h["b1"], cls, np2,
                "" if np2 == "artic" else "  ** differs" if np2 not in shapes else
                "  (bytes cannot tell)" if len(shapes) > 1 else "",
                "" if d.get("d", "-") == "-" else "; in eax=%s" % d["d"]))
            exp.append(("AUDIT.%s.w" % tag, "%04X" % h["w1"], "hex", ln, "raw"))
            exp.append(("AUDIT.%s.class" % tag, cls, "shape", ln, "raw"))
            if d.get("d", "-") != "-":
                exp.append(("AUDIT.%s.d" % tag, d["d"].upper(), "hex", ln, "raw"))
        elif tag.startswith("B") and len(tag) == 5:
            txt.append("%s reads %s (again %s)" % (tag, d["v"], d["v2"]))
            exp.append(("AUDIT.%s.v" % tag, d["v"].upper(), "hex", ln, "raw"))
        elif tag in ("P0070", "P0071"):
            v0, v1 = pair(h["a0"], h["a1"]), h["v1"]
            lo = h["w"] & 0xFF if tag == "P0071" else h["w"] >> 8
            cand = {"untouched": pair(h["x1"], h["x2"]), "consumed": pair(lo, h["x1"])}
            fit = [k for k, x in cand.items() if au_down(v0, x) <= AU_PIT_SPAN]
            v = fit[0] if len(fit) == 1 else ("inconclusive" if not fit else "both-fit")
            txt.append("%s in ax=%04X with ch0 latched: the latch was %s by the word read "
                       "(v0=%04X, next 0x71 bytes %02X %02X, v1=%04X after the reload)" % (
                           tag, h["w"], v, v0, h["x1"], h["x2"], v1))
            exp.append(("AUDIT.%s.latch" % tag, v, "verdict", ln, "raw"))
            exp.append(("AUDIT.%s.w" % tag, "%04X" % h["w"], "hex", ln, "raw"))
        elif tag in ("D0001", "D0000"):
            if h["r0"] == h["r1"]:
                v = "ambiguous"
            elif (h["x1"], h["x2"]) == (h["r0"], h["r1"]):
                v = "untouched"
            elif (h["x1"], h["x2"]) == (h["r1"], h["r0"]):
                v = "toggled"
            else:
                v = "other"
            txt.append("%s in ax=%04X: DMA byte flip-flop %s (probe register %s: %s %s -> %s %s)"
                       % (tag, h["w"], v, d["q"], d["r0"], d["r1"], d["x1"], d["x2"]))
            exp.append(("AUDIT.%s.ff" % tag, v, "verdict", ln, "raw"))
            exp.append(("AUDIT.%s.w" % tag, "%04X" % h["w"], "hex", ln, "raw"))
        elif tag in ("IRQ0WD_M", "IRQ0WD_U"):
            n = {k: int(d[k]) for k in ("samples", "ones", "rises", "falls")}
            per = AU_SAMP_TICKS * ratio / int(d["cnt"])
            if n["ones"] == 0:
                v = "never-set"
            elif n["falls"] == 0:
                v = "held"
            elif n["falls"] >= per / 2:
                v = "withdrawn"
            else:
                v = "falls-%d" % n["falls"]
            txt.append("%s (IRQ0 %s, IF=0): IRR bit 0 rose %d, fell %d times over ~%.0f OUT0 "
                       "periods, set in %.1f%% of %d samples -> %s" % (
                           tag, "masked" if tag.endswith("M") else "UNMASKED", n["rises"],
                           n["falls"], per, 100.0 * n["ones"] / max(n["samples"], 1),
                           n["samples"], v))
            exp.append(("AUDIT.%s.falls" % tag, n["falls"], "count", ln, "count"))
            exp.append(("AUDIT.%s.verdict" % tag, v, "verdict", ln, "count"))
        elif tag == "IRQ0OUT":
            txt.append("IRQ0OUT (control): OUT0 status %s rose %s, fell %s times (resync %s)" % (
                d["status"], d["rises"], d["falls"], d.get("sync")))
            exp.append(("AUDIT.IRQ0OUT.rises", d["rises"], "count", ln, "count"))
        elif tag == "IRQ0SLOW":
            dly, n, win, cnt = int(d["dly"]), int(d["n"]), int(d["win"]), int(d["cnt"])
            p = cnt / ratio
            periods = win / p
            held = periods if dly < p else periods * p / dly
            wdr = held if dly <= 1.5 * p else periods / 2
            if abs(held - wdr) < 0.05 * periods:
                v = "control"
            elif n < 0.4 * periods:
                v = "too-few"
            else:
                v = "held" if abs(n - held) < abs(n - wdr) else "withdrawn"
            txt.append("IRQ0SLOW handler IF=0 for %.2f periods: %d deliveries of %.1f periods "
                       "(held predicts %.1f, withdrawn %.1f) -> %s; INT 0Fh %s" % (
                           dly / p, n, periods, held, wdr, v, d["n0f"]))
            exp.append(("AUDIT.IRQ0SLOW.d%d.n" % dly, n, "count", ln, "count"))
            if v != "control":
                exp.append(("AUDIT.IRQ0SLOW.d%d.verdict" % dly, v, "verdict", ln, "count"))
        elif tag == "CALBDA":
            txt.append("CALBDA the BIOS 1/32 s counter moved %s in 0.25 s as found (%.0f Hz; "
                       "IMR_S %s)" % (d["d"], int(d["d"]) * 4, d["imr_s"]))
            exp.append(("AUDIT.CALBDA.d", d["d"], "count", ln, "count"))
        elif tag == "CAL128":
            txt.append("CAL128 0x128 reads %s as found" % d["v"])
            exp.append(("AUDIT.CAL128.v", d["v"].upper(), "hex", ln, "raw"))
        elif tag == "CAL":
            txt.append("CAL cfg=%s mode=%s (%s 0x128 in the handler): %s INT 17h in %.2f s, "
                       "0x128 after=%s isr_s=%s" % (
                           d["cfg"], d["mode"], "reads" if d["mode"] == "R" else "never reads",
                           d["n"], int(d["win"]) / ARTIC_HZ, d["v"], d["isr_s"]))
            exp.append(("AUDIT.CAL.%s.%s.n" % (d["cfg"], d["mode"]), d["n"], "count", ln,
                        "count"))
        elif tag in ("CASC_CTL", "CASC", "CASC_DEV"):
            on, off, off2 = h["m_on"], h["m_off"], h["m_off2"]
            txt.append("%s slave IRR %s, master IRR %s with IRQ12 open, %s / %s after (100 us), "
                       "slave IRR %s; then STI: INT 14h %s, INT 17h %s (isr_s %s isr_m %s), "
                       "INT 0Fh %s" % (tag, d["s_irr"], d["m_on"], d["m_off"], d["m_off2"],
                                       d["s_irr1"], d["n14"], d["n17"], d["isr_s"], d["isr_m"],
                                       d["n0f"]))
            if tag != "CASC_CTL" and on & 0x80:
                v = "IR7 withdrawn" if not off2 & 0x80 else "IR7 held"
                if int(d["n17"]) and not h["isr_s"] & 0x80:
                    v += ", spurious INT 17h"
                txt.append("   -> %s: master %s when the slave's request went away" % (tag, v))
                exp.append(("AUDIT.%s.m_ir7" % tag, "held" if off2 & 0x80 else "withdrawn",
                            "verdict", ln, "raw"))
            exp.append(("AUDIT.%s.n17" % tag, d["n17"], "count", ln, "count"))
            exp.append(("AUDIT.%s.n14" % tag, d["n14"], "count", ln, "count"))
    cal = {}
    for r in rows:
        if r["tag"] == "CAL":
            cal.setdefault(r["kv"]["cfg"], {})[r["kv"]["mode"]] = int(r["kv"]["n"])
    for cfg, m in cal.items():
        if m.get("R") == 0 and m.get("N") == 0:
            txt.append("CAL cfg=%s: no tick in either mode -> stopped" % cfg)
            exp.append(("AUDIT.CAL.%s.verdict" % cfg, "stopped", "verdict", 0, "count"))
        elif "R" in m and "N" in m and m["R"] > 2:
            v = ("one-request-per-tick" if m["N"] >= 0.8 * m["R"] else
                 "held-until-0x128-read" if m["N"] <= 1 else "partial")
            txt.append("CAL cfg=%s: %d ticks reading 0x128, %d not reading -> %s" % (
                cfg, m["R"], m["N"], v))
            exp.append(("AUDIT.CAL.%s.verdict" % cfg, v, "verdict", 0, "count"))
    return txt, exp


# Each X FDC2 row's fields against three expectations: NP2kai io/fdc.c (the primary software
# reference, for a raw HDM/XDF image), the core's RTL (src/pc9821/storage/pc9821_fdc.sv, read and
# confirmed by the core capture of the same binary) and the uPD765A datasheet / MAME upd765.cpp
# with undoc98 io_fdd.txt's "on the 1MB I/F the FDC RDY input is pulled up permanently". An entry is
# (label, test): test is the exact text or a predicate on the text. Values are hex as printed
# (st0=C1), times ARTIC ticks (3.255 us). u = the row's unit (da & 3).
def _rng(lo, hi):
    def f(v):
        n = num(v)
        return n is not None and lo <= n <= hi
    return f


def _sis(*codes):
    return ",".join(codes)


def fdc2_expect(tag, d):
    u = (hx(d.get("da", "90")) or 0x90) & 3
    hd = lambda b: "%02X" % (b | u)
    E = {}
    if tag == "UNIT":
        if d.get("cls") == "D":
            E["recal_st0"] = ((hd(0x20), hd(0x20)), (hd(0x20), hd(0x20)), (hd(0x20), hd(0x20)))
            E["st3_spun"] = ((hd(0x38), hd(0x38)), (hd(0x38), hd(0x38)), (hd(0x38), hd(0x38)))
        else:
            E["recal_st0"] = ((hd(0x28) + " SE|NR", hd(0x28)), (hd(0x28), hd(0x28)),
                              (hd(0x20) + " RDY pulled up", hd(0x20)))
            E["st3_spun"] = ((hd(0x18), hd(0x18)), (hd(0x18), hd(0x18)),
                             (hd(0x38) + " RDY pulled up", hd(0x38)))
    elif tag in ("TC_R3", "TC_MT0", "TC_MT1"):
        chr_ = {"TC_R3": ("00", "00", "01", "04"), "TC_MT0": ("00", "01", "01", "01"),
                "TC_MT1": ("01", "00", "01", "01")}[tag]
        st0 = hd(0x04) if tag == "TC_MT1" else hd(0)
        E["st0"] = ((st0, st0), (st0, st0), (st0, st0))
        E["c"] = ((chr_[0], chr_[0]), (chr_[0], chr_[0]), (chr_[0], chr_[0]))
        E["h"] = ((chr_[1], chr_[1]), (chr_[1], chr_[1]), (chr_[1], chr_[1]))
        E["r"] = ((chr_[2] + " (R forced to 1)" if tag == "TC_R3" else chr_[2], chr_[2]),
                  (chr_[3], chr_[3]), (chr_[3], chr_[3]))
    elif tag in ("EOT_NT", "EOT_MT"):
        E["st0"] = ((hd(0), hd(0)), (hd(0), hd(0)), (hd(0x40) + " IC=01", hd(0x40)))
        E["st1"] = (("00", "00"), ("00", "00"), ("80 EN", "80"))
        E["c"] = (("01", "01"), ("01", "01"), ("-", lambda v: True))
        E["r"] = (("01", "01"), ("01", "01"), ("-", lambda v: True))
        E["dmacnt"] = (("03FF", "03FF"), ("03FF", "03FF"), ("03FF", "03FF"))
    elif tag == "IRQHOLD":
        E["irq_unmask"] = (("1 (IRR latched, never withdrawn)", "1"), ("0 (withdrawn)", "0"),
                           ("0 (INT falls at the result read)", "0"))
        E["r"] = (("01", "01"), ("02", "02"), ("02", "02"))
    elif tag == "VFO":
        E["rises"] = (("0", "0"), ("0", "0"), ("1 (undoc98: IRQ 100 ms after TTRG)", "1"))
        E["t_irq_art"] = (("-", "-"), ("-", "-"), ("~30720", _rng(25000, 37000)))
    elif tag == "DMA_MSR":
        E["msr"] = (("D%X only" % (1 << u), lambda v: v.split(":")[0] == "D%X" % (1 << u)),
                    ("D%X only" % (1 << u), lambda v: v.split(":")[0] == "D%X" % (1 << u)),
                    ("1%X (RQM low in DMA mode)" % (1 << u),
                     lambda v: "1%X" % (1 << u) in [x.split(":")[0] for x in v.split(",")]))
        E["diff"] = (("0", "0"), ("0", "0"), ("0", "0"))
    elif tag == "DMA_92":
        E["diff"] = ((">0 (each read takes a byte)", lambda v: (num(v) or 0) > 0),
                     ("0 (measured: the read peeks)", "0"), ("0", "0"))
        E["dmacnt"] = (("0003 (4 bytes taken, EOT end)", "0003"), ("FFFF", "FFFF"),
                       ("FFFF", "FFFF"))
    elif tag in ("NRID", "NRRD", "NRID_U2"):
        cls = 0x48 if tag == "NRRD" else 0x40
        E["end"] = (("D (7-byte result)", "D"), ("I (no result phase)", "I"),
                    ("T? (RDY pulled up: no NR; no index)", lambda v: True))
        E["nres"] = (("7", "7"), ("0", "0"), ("-", lambda v: True))
        E["st0"] = ((hd(cls), hd(cls)), ("FF (none)", "FF"), ("-", lambda v: True))
        E["sis"] = (("80", "80"), (_sis(hd(cls) + "00", "80"), _sis(hd(cls) + "00", "80")),
                    ("-", lambda v: True))
    elif tag in ("RST_M", "RST_NM", "RST640", "NRREC"):
        if tag == "RST_NM":
            np2 = (("none", "-"), ("none", "-"), ("0", "0"))
            rtl = (("none", "-"), ("none", "-"), ("0", "0"))
        else:
            np2 = (("~107 ms (6 frames from the 0x98)", _rng(28000, 40000)), ("80", "80"),
                   ("1", "1"))
            rtl = (("~315 if a drive holds a medium", lambda v: v == "-" or 300 <= (num(v) or 0) <= 640),
                   ("C0|unit per medium, 80", lambda v: v == "-" or v.endswith("80")),
                   ("0-1", lambda v: v in ("0", "1")))
        if tag == "RST640":     # the 640 KB interface carries each drive's own RDY
            sheet = (("<= 315 (1.024 ms poll)", _rng(0, 640)),
                     ("C0|unit per ready drive, 80", lambda v: v.endswith("80")), ("1", "1"))
        else:                   # the 1 MB interface: RDY pulled up, every unit polls ready
            sheet = (("<= 315 (1.024 ms poll)", _rng(0, 640)),
                     ("C000,C100,C200,C300,80", "C000,C100,C200,C300,80"), ("1", "1"))
        E["t_irq_art"] = (np2[0], rtl[0], sheet[0])
        E["sis"] = (np2[1], rtl[1], sheet[1])
        E["rises"] = (np2[2], rtl[2], sheet[2])
    elif tag == "M640":
        on = "74"
        E["cc"] = (("74 always (fdc_i94 0x74)", lambda v: all(x.split(":")[0] == on for x in v.split(","))),
                   ("74 for ~315 after SDS if a medium, then 64; 64 if empty",
                    lambda v: v.split(",")[0].split(":")[0] in ("74", "64")),
                   ("RDY follows the drive", lambda v: True))
    return E


@analyser
def fdc2(cap):
    """-> (text lines, expect tuples) for the /FDC2 rows."""
    rows = [r for r in cap.rows if r["sec"] == "FDC2" and r["kind"] in ("X", "STATE", "I", "SKIP")]
    if not rows:
        return [], []
    txt, exp = [], []
    for r in rows:
        if r["kind"] != "X":
            txt.append(r["text"])
            continue
        tag, d, ln = r["tag"], r["kv"], r["line"]
        txt.append("%s %s" % (tag, " ".join("%s=%s" % i for i in d.items())))
        key = "FDC2.%s.%s" % (tag, d.get("da", "-"))
        if tag == "M640":
            key += ".m%s" % d.get("motor", "-")
        for f, (np2, rtl, sheet) in fdc2_expect(tag, d).items():
            v = d.get(f, "-")
            marks = []
            for nm, (lab, t) in (("NP2kai", np2), ("RTL", rtl), ("datasheet", sheet)):
                ok = t(v) if callable(t) else v.upper() == t.upper()
                marks.append("%s %s%s" % (nm, lab, " =" if ok else " x"))
            txt.append("    %-10s %-26s | %s" % (f, v, " | ".join(marks)))
            exp.append(("%s.%s" % (key, f), v, "raw", ln, "raw"))
        if tag in ("RST_M", "RST_NM", "RST640", "NRREC") and num(d.get("t_irq_art")) is not None:
            txt.append("    t_irq = %.3f ms after the release" % (num(d["t_irq_art"]) * TICK_NS / 1e6))
        if tag == "M640":
            ch = [x.split(":") for x in d.get("cc", "").split(",") if ":" in x]
            if len(ch) > 1:
                txt.append("    0xCC bit 4 window = %.3f ms after the ST3 byte" %
                           (int(ch[1][1]) * TICK_NS / 1e6))
    return txt, exp


# One count of each timer at the YM2608's 7.9872 MHz master clock: timer A 72 x 2 clocks, timer B
# 16 times that (YM2608 Application Manual, TIMER-A/TIMER-B: TA = 72 x (1024 - NA) / phiM,
# TB = 1152 x (256 - NB) / phiM, phiM = 7.9872 MHz / 2). A 1-count start-to-flag lands anywhere
# in one count after the start latency, so a row is held against its own run's n=0 control
# widened by one count; a write queue that delays the start shifts a row past that.
O4_COUNT_US = {"A": 72 * 2 / 7.9872, "B": 1152 * 2 / 7.9872}


def pit_us(cap, counts):
    return counts / (ratio_of(cap) * ARTIC_HZ) * 1e6


def o4_latch(X, txt, exp):
    """0x188 bits 6:2 against the bits 6:2 of the read before it at another port of the chip
    (0x18A, 0x18C or 0x18E): on the Xe10's -86 board every S3A row's 0x188 byte carries them
    (docs/probes/XAUTO2-XE10-OPNA4.TXT RD29_O post=29 then S3A_A0 st188=29). The rows in
    order: RD29_O's last post (a 0x18A read), then each S3A row's st188 then st18C."""
    prev, n, ok, miss = None, 0, 0, []
    for r in X:
        d = r["kv"]
        if r["tag"] == "RD29_O":
            prev = hx(d.get("post"))
        elif r["tag"].startswith("S3A_"):
            st = hx(d.get("st188"))
            if prev is not None and st is not None:
                n += 1
                if st & 0x7C == prev & 0x7C:
                    ok += 1
                else:
                    miss.append("%s %02X vs %02X" % (r["tag"], st & 0x7C, prev & 0x7C))
            prev = hx(d.get("st18C"))
    if n:
        txt.append("0x188 bits 6:2 = bits 6:2 of the chip's previous 0x18A/0x18C read: %d/%d%s" % (
            ok, n, "" if not miss else " (differs: %s)" % ", ".join(miss)))
        exp.append(("OPNA4.S3A.st188_latch", "%d/%d" % (ok, n), "rows",
                    next(r["line"] for r in X if r["tag"].startswith("S3A_")), "count"))


@analyser
def opna4(cap):
    """-> (text lines, expect tuples) for the /OPNA4 T rows (todo/audio/opna-busy-write-loss.md)."""
    T = {r["tag"]: r for r in cap.rows if r["sec"] == "OPNA4" and r["kind"] == "T"}
    X = [r for r in cap.rows if r["sec"] == "OPNA4" and r["kind"] == "X"]
    if not T and not X:
        return [], []
    txt, exp = [], []
    maps = {}
    for r in X:
        if r["tag"] in ("RMAP_C", "RMAP_O"):
            for k, v in r["kv"].items():
                if k.startswith("r") and len(v) == 32:
                    base = int(k[1:], 16)
                    for i in range(16):
                        maps.setdefault(r["tag"][-1], {})[base + i] = int(v[2 * i:2 * i + 2], 16)
    for side in ("C", "O"):
        m = maps.get(side)
        if not m:
            continue
        cls = {}
        for reg, v in sorted(m.items()):
            c = "%02X" % v if v in (0x00, 0xFF) else "sel" if v == reg else "val"
            cls.setdefault(c, []).append(reg)
        def rng(regs):
            out, st = [], None
            for i, x in enumerate(regs):
                if st is None:
                    st = x
                if i + 1 == len(regs) or regs[i + 1] != x + 1:
                    out.append("%02X" % st if st == x else "%02X-%02X" % (st, x))
                    st = None
            return " ".join(out)
        txt.append("RMAP_%s (extension %s): %s" % (side, "closed" if side == "C" else "open",
                   "; ".join("%s: %s" % (c, rng(v)) for c, v in sorted(cls.items()))))
        for reg in (0x10, 0x11, 0x1F, 0x22, 0x29, 0x30, 0xB4, 0xFF):
            if reg in m:
                ln = next(r["line"] for r in X if r["tag"] == "RMAP_" + side)
                exp.append(("OPNA4.RMAP_%s.r%02X" % (side, reg), "%02X" % m[reg], "hex", ln, "read"))
    for r in X:
        d = r["kv"]
        if r["tag"] == "RD29_O":
            txt.append("RD29_O (extension open) write %s: 0x29 read %s before, %s after" % (
                d.get("v29"), d.get("pre"), d.get("post")))
            exp.append(("OPNA4.RD29_O.%s.post" % d.get("v29"), d.get("post"), "hex", r["line"], "read"))
        elif r["tag"].startswith("S3A_"):
            st, sth = hx(d.get("st188")), hx(d.get("st18C"))
            txt.append("%s seen=%s 0x188=%s 0x18C=%s: timer A flag %s/%s" % (
                r["tag"], d.get("seen"), d.get("st188"), d.get("st18C"),
                "-" if st is None else st & 1, "-" if sth is None else sth & 1))
            exp.append(("OPNA4.%s.st188" % r["tag"], d.get("st188"), "hex", r["line"], "read"))
            exp.append(("OPNA4.%s.st18C" % r["tag"], d.get("st18C"), "hex", r["line"], "read"))
    o4_latch(X, txt, exp)
    for tag in sorted(T, key=lambda t: (t[1], int(t[3:]) if t[3:].isdigit() else 0)):
        r = T[tag]
        f = r["fields"]
        if "start_pit" not in f:
            continue
        k, n = tag[1], int(tag[3:]) if tag[3:].isdigit() else 0
        smin, smed, smax = f["start_pit"]
        ctl = T.get("B%s_000" % k)
        b = f.get("burst_pit", (0, 0, 0))
        per = pit_us(cap, b[1]) / n if n else 0.0
        cnt = O4_COUNT_US.get(k, 0.0)
        if ctl and "start_pit" in ctl["fields"]:
            cmin, cmed, cmax = ctl["fields"]["start_pit"]
            dmin, dmax = pit_us(cap, smin - cmin), pit_us(cap, smax - cmax)
            if not n:
                v = "control"
            elif dmin <= cnt and dmax <= cnt:
                v = "as-control"
            else:
                v = "later"
            add = "; vs the n=0 control %.1f/%.1f/%.1f us: min %+.1f med %+.1f max %+.1f us -> %s" % (
                pit_us(cap, cmin), pit_us(cap, cmed), pit_us(cap, cmax), dmin,
                pit_us(cap, smed - cmed), dmax, v)
        else:
            v, add = "no-control", "; no n=0 control row"
        txt.append("%s timer %s after %3d BUSY-polled writes (burst %.1f us/write): start->flag "
                   "%.1f/%.1f/%.1f us (one count %.1f us)%s" % (
                       tag, k, n, per, pit_us(cap, smin), pit_us(cap, smed), pit_us(cap, smax),
                       cnt, add))
        exp.append(("OPNA4.%s.start_us_max" % tag, "%.1f" % pit_us(cap, smax), "us", r["line"], "max"))
        exp.append(("OPNA4.%s.vs_control" % tag, v, "class", r["line"],
                    "min and max vs B%s_000, one count of slack" % k))
        if n:
            exp.append(("OPNA4.%s.us_per_write" % tag, "%.2f" % per, "us", r["line"], "median/n"))
    return txt, exp


def a2_cal_rows(cap):
    out = {}
    for r in cap.rows:
        if r["sec"] == "AUDIT2" and r["kind"] == "X" and r["tag"] == "CALIRR":
            d = r["kv"]
            edges = []
            for e in d.get("e", "").split(","):
                if e[:1] in "+-" and e[1:].isdigit():
                    edges.append((e[0], int(e[1:])))
            highs = []
            for i, (s_, t) in enumerate(edges):
                if s_ == "+" and i + 1 < len(edges) and edges[i + 1][0] == "-":
                    highs.append(edges[i + 1][1] - t)
            out[(d.get("cfg"), d.get("mode"))] = dict(
                line=r["line"], samples=int(d.get("samples", 0)), ones=int(d.get("ones", 0)),
                rises=int(d.get("rises", 0)), falls=int(d.get("falls", 0)),
                first=d.get("first"), r128=d.get("r128"), highs=highs)
    return out


@analyser
def audit2(cap):
    """-> (text lines, expect tuples) for the /AUDIT2 X rows
    (closed items irq15-line-masked and word-io-byte-ports)."""
    rows = [r for r in cap.rows if r["sec"] == "AUDIT2" and r["kind"] == "X"]
    if not rows:
        return [], []
    txt, exp = [], []
    ms = TICK_NS / 1e6
    cal = a2_cal_rows(cap)
    for cfg in sorted({k[0] for k in cal}):
        res = {}
        for mode in ("N", "R"):
            c = cal.get((cfg, mode))
            if not c:
                continue
            duty = c["ones"] / c["samples"] if c["samples"] else 0.0
            hm = statistics.median(c["highs"]) * ms if c["highs"] else None
            res[mode] = (duty, hm, c)
            txt.append("CALIRR cfg=%s mode=%s: duty %.3f, rises %d falls %d, high %s ms (%d measured)%s" % (
                cfg, mode, duty, c["rises"], c["falls"], "-" if hm is None else "%.2f" % hm,
                len(c["highs"]), "" if mode == "N" else ", 0x128 read at the rise = %s" % c["r128"]))
            exp.append(("AUDIT2.CALIRR.%s.%s.duty" % (cfg, mode), "%.3f" % duty, "ratio", c["line"], "ones/samples"))
            if hm is not None:
                exp.append(("AUDIT2.CALIRR.%s.%s.high_ms" % (cfg, mode), "%.2f" % hm, "ms", c["line"], "median"))
        if "N" in res and "R" in res:
            (dn, hn, cn), (dr, hr, cr) = res["N"], res["R"]
            if cn["rises"] == 0 and cr["rises"] == 0 and dn < 0.5:
                v = "no-request"
            elif dn > 0.95 and cn["falls"] == 0:
                v = "held-until-read" if dr < 0.5 else "held"
            elif hn is not None and hr is not None and hr < 0.5 * hn:
                v = "read-lowers"
            else:
                v = "falls-by-itself"
            txt.append("CALIRR cfg=%s -> %s (NP2kai/undoc98: the 0x128 read lowers it; core: drops "
                       "half a period after the tick)" % (cfg, v))
            exp.append(("AUDIT2.CALIRR.%s.verdict" % cfg, v, "class", cn["line"], "N vs R"))
    for r in rows:
        tag, d, ln = r["tag"], r["kv"], r["line"]
        h = {k: hx(v) for k, v in d.items()}
        if tag in ("WO0009", "WO000A"):
            i0, i1, x1, x2 = h.get("i0"), h.get("i1"), h.get("x1"), h.get("x2")
            if tag == "WO0009":
                low = x1 == 0x5A
                both_p = low and x2 == 0xFF
                high = i1 == 0xFF and i0 != 0xFF
                np2 = "dropped"
            else:
                low = i1 == 0xFF and i0 != 0xFF
                high = x1 == 0x5A
                both_p = False
                np2 = "split"
            shape = ("both-at-P" if both_p else "split" if low and high else
                     "low-only" if low else "high-only" if high else "dropped")
            txt.append("%s out %s,ax -> %s (NP2kai %s)%s" % (
                tag, "09h" if tag == "WO0009" else "0Ah", shape, np2, "" if shape == np2 else "  ** differs"))
            exp.append(("AUDIT2.%s.shape" % tag, shape, "class", ln, "read-back of P and P+1"))
        elif tag == "WO006C":
            b0, a0 = h.get("b0"), h.get("a0")
            shape = ("low-landed" if a0 == 0x70 else "cannot-tell" if a0 == b0 else "other")
            txt.append("WO006C out 6Ch,ax (AL=70): 0x6C %02X -> %02X: %s (NP2kai low byte only)" % (
                b0 or 0, a0 or 0, shape))
            exp.append(("AUDIT2.WO006C.low", shape, "class", ln, "0x6C read-back"))
        elif tag.startswith("W") and len(tag) == 5:
            p = int(tag[1:], 16)
            shapes = au_wclass(h["b0"], h["b1"], h["w1"])
            np2 = au_np2(p)
            txt.append("%s in ax=%04X (bytes %02X %02X) -> %s; NP2kai %s%s" % (
                tag, h["w1"], h["b0"], h["b1"], "|".join(shapes), np2,
                "  ** differs" if np2 not in shapes else
                "  (bytes cannot tell)" if len(shapes) > 1 else ""))
            exp.append(("AUDIT2.%s.class" % tag, "|".join(shapes), "class", ln, "bytes vs word"))
        elif tag.startswith("T") and len(tag) == 5:
            b, w = int(d.get("b", "0")), int(d.get("w", "0"))
            ctl = {x["tag"]: int(x["kv"].get("w", "0")) - int(x["kv"].get("b", "0")) for x in rows
                   if x["tag"] in ("T0060", "T000A")}
            dd = w - b
            if len(ctl) < 2 or ctl["T000A"] - ctl["T0060"] < 0.1 * max(b, 1):
                v = "cannot-tell"
            else:
                v = ("two-cycles" if abs(dd - ctl["T000A"]) < abs(dd - ctl["T0060"]) else "one-cycle")
            txt.append("%s 1024 in ax vs in al: w-b = %d PIT (controls: 0x60 one cycle %s, 0x0A two "
                       "%s) -> %s" % (tag, dd, ctl.get("T0060", "-"), ctl.get("T000A", "-"), v))
            exp.append(("AUDIT2.%s.w_minus_b" % tag, dd, "pit", ln, "best of 3"))
            exp.append(("AUDIT2.%s.cycles" % tag, v, "class", ln, "nearer control"))
    return txt, exp


MS_ADELAY = 614
MS_VBLANK_LINES = 8 + 25
MS_ACTIVE_END_LINES = 25 + 400
MS_MODES = ("RMW", "TDW", "PLN")
MS_PHASES = (("O", "graphics display stopped"), ("A", "graphics on, active lines"),
             ("V", "graphics on, vertical blank"))
MS_TABLE = {"W1": 1.0, "W3": 2.0}


def ms_ns(cap, r):
    """Per unit ns of a /MISAL R row from the PIT median (0.41 us per count, unwrapped with the
    ARTIC): a 1024-store window is about 100-1000 PIT counts, the ARTIC only 30-200 ticks."""
    return r["pit_ns"]


@analyser
def misal(cap):
    """-> (text lines, expect tuples) for /MISAL (the misaligned-word charge, graphics on/off)."""
    R = [r for r in cap.rows if r["sec"] == "MISAL" and r["kind"] == "R" and not r.get("refused")]
    P = {r["tag"]: r for r in cap.rows if r["sec"] == "MISAL" and r["kind"] == "P"}
    if not R and not P:
        return [], []
    txt, exp = [], []
    by = {}
    for r in R:
        by.setdefault(r["tag"], {})[r["nop"]] = r
    tpf, lt = cap.cal.get("vsync_ticks", NOM_FRAMES[0]), None
    for t in ("RASTER_O", "RASTER_G"):
        r = P.get(t)
        if not r:
            continue
        d = r["kv"]
        fr, art, hi, to = (num(d.get(k)) or 0 for k in ("frames", "art", "hi", "to"))
        if fr and art:
            lt = art / fr / RASTER_LINES
            txt.append("%s: %.1f ARTIC ticks/frame, VSYNC high %.1f ticks = %.1f lines%s" % (
                t, art / fr, hi / fr, hi / fr / lt, "" if not to else "  ** %d poll timeouts" % to))
            exp.append(("MISAL.%s.frame_ticks" % t, "%.1f" % (art / fr), "ticks", r["line"], "mean"))
            exp.append(("MISAL.%s.vsync_lines" % t, "%.2f" % (hi / fr / lt), "lines", r["line"], "mean"))
            if to:
                cap.flag(r["line"], "SYNC-TIMEOUT", "%s to=%d" % (t, to))
    if lt is None:
        lt = tpf / RASTER_LINES
    for r in cap.rows:
        if r["sec"] == "MISAL" and r["kind"] == "I" and "sync_to" in r["kv"]:
            if (num(r["kv"]["sync_to"]) or 0) > 0:
                cap.flag(r["line"], "SYNC-TIMEOUT", "sync_to=%s: some windows started unsynced" %
                         r["kv"]["sync_to"])
    for r in R:
        ph = r["tag"].rsplit("_", 1)[-1]
        longest = max(r["art"][2], r["ctl_art"][2])
        if ph == "V" and longest > MS_VBLANK_LINES * lt:
            r["flags"].append("PAST-BLANK")
            cap.flag(r["line"], "PAST-BLANK", "%s: a %d-tick window from the VSYNC rise outlasts "
                     "the %d-line blank (%.0f ticks)" % (r["tag"], longest, MS_VBLANK_LINES,
                                                          MS_VBLANK_LINES * lt))
        if ph == "A" and MS_ADELAY + longest > MS_ACTIVE_END_LINES * lt:
            r["flags"].append("PAST-ACTIVE")
            cap.flag(r["line"], "PAST-ACTIVE", "%s: window ends past the active lines" % r["tag"])

    def val(tag):
        x = by.get(tag, {}).get(0)
        return None if x is None else (ms_ns(cap, x), x["line"])

    for mode in MS_MODES:
        for ph, what in MS_PHASES:
            sfx = "_" + ph
            w = {k: val("%s_%s%s" % (mode, k, sfx)) for k in
                 ("W0", "W1", "W2", "W3", "WA", "B0", "D0", "SW0", "SW1", "SW3", "MW0", "MW1",
                  "MW3", "BL0", "BL1")}
            if w["W0"] is None:
                continue
            c0, ln = w["W0"]
            base = "MISAL.%s.%s" % (mode, ph)
            parts = []
            for k in ("W0", "W1", "W2", "W3", "WA", "B0", "D0"):
                if w[k]:
                    parts.append("%s %.1f" % (k, w[k][0]))
                    exp.append(("%s.%s_ns" % (base, k.lower()), "%.1f" % w[k][0], "ns", w[k][1],
                                "pit nop=0"))
            txt.append("%s %s (%s): mov per store, ns: %s" % (mode, ph, what, ", ".join(parts)))
            if w["W1"] and w["W3"] and c0 > 0:
                r1, r3 = w["W1"][0] / c0, w["W3"][0] / c0
                txt.append("%s %s: W1/W0 = %.3f (inside a dword; the core table %.0f), W3/W0 = %.3f "
                           "(across a dword; the table %.0f); excess %+.1f / %+.1f ns" % (
                               mode, ph, r1, MS_TABLE["W1"], r3, MS_TABLE["W3"],
                               w["W1"][0] - c0, w["W3"][0] - c0))
                exp.append(("%s.w1_over_w0" % base, "%.3f" % r1, "ratio", w["W1"][1], "pit nop=0"))
                exp.append(("%s.w3_over_w0" % base, "%.3f" % r3, "ratio", w["W3"][1], "pit nop=0"))
                mix = (w["W1"][0] + w["W3"][0]) / 2
                for k in ("WA", "SW1", "SW3", "MW1", "MW3"):
                    if w[k]:
                        txt.append("%s %s: %s %.1f ns/word against the W1/W3 mean %.1f (%+.1f%%)" % (
                            mode, ph, k, w[k][0], mix, 100 * (w[k][0] / mix - 1)))
            for k in ("SW0", "SW1", "SW3", "MW0", "MW1", "MW3"):
                if w[k]:
                    exp.append(("%s.%s_ns" % (base, k.lower()), "%.1f" % w[k][0], "ns", w[k][1],
                                "pit gross"))
            if w["BL0"] and w["BL1"]:
                b0, b1 = w["BL0"][0] / 20, w["BL1"][0] / 20
                txt.append("%s %s: Rusty's row (20 words): %.1f ns/word aligned, %.1f odd (x%.3f)" % (
                    mode, ph, b0, b1, b1 / b0))
                exp.append(("%s.bl0_ns_per_word" % base, "%.1f" % b0, "ns", w["BL0"][1], "pit/20"))
                exp.append(("%s.bl1_ns_per_word" % base, "%.1f" % b1, "ns", w["BL1"][1], "pit/20"))
    for mode in MS_MODES:
        for k in ("W0", "W1", "W3", "B0", "D0", "SW1", "MW1"):
            o, a, v = (val("%s_%s_%s" % (mode, k, ph)) for ph in ("O", "A", "V"))
            if o and a and v:
                txt.append("%s %s: off %.1f, active %.1f (x%.3f), blank %.1f (x%.3f) ns" % (
                    mode, k, o[0], a[0], a[0] / o[0], v[0], v[0] / o[0]))
    return txt, exp


M2_TAG = re.compile(r"^([A-Z]+)_(\d+)(?:_([OAV]))?$")
M2_BASE = {"IOOW": 4, "IOOB": None, "IOIB": None, "BLSS": None}
M2_WHAT = {
    "RLWH": "RAM word load, warm", "RLWM": "RAM word load, missing", "RLDH": "RAM dword load, warm",
    "RLDM": "RAM dword load, missing", "RSWH": "RAM word store, warm", "RSWM": "RAM word store, missing",
    "RSDH": "RAM dword store, warm", "RSDM": "RAM dword store, missing", "RLBH": "RAM byte load",
    "RSBH": "RAM byte store", "RMSW": "RAM rep movsw, dst +K", "RMSS": "RAM rep movsw, src +K",
    "RMSD": "RAM rep movsd, dst +K", "GRW": "GVRAM word load", "GRD": "GVRAM dword load",
    "GRB": "GVRAM byte load", "GLSW": "GVRAM rep lodsw", "GLSD": "GVRAM rep lodsd",
    "GMVR": "rep movsw GVRAM->RAM", "GMVV": "rep movsw GVRAM->GVRAM", "TCRW": "GRCG TCR word",
    "TCRB": "GRCG TCR byte", "BLSS": "wipe row RAM src+1 -> GVRAM (K: dst; 9 = src 0 dst 1)",
    "XCW": "text code word store", "XCB": "text code byte store", "XCR": "text code word load",
    "XAW": "text attr word store", "XAR": "text attr word load", "PKW": "PEGC word store",
    "PKD": "PEGC dword store", "PKR": "PEGC word load", "IOIW": "in ax at 0x30+K",
    "IOIB": "in al 0x33 + in al 0x34", "IOOW": "out ax at 0xA0+K (K=3: 0xA3)",
    "IOOB": "out al 0xA3 + out al 0xA4"}


def misal2_values(cap):
    """{(family, phase): {K: (ns per unit from the PIT at nop=0, line)}}"""
    out = {}
    for r in cap.rows:
        if r["sec"] != "MISAL2" or r["kind"] != "R" or r.get("refused") or r["nop"] != 0:
            continue
        m = M2_TAG.match(r["tag"])
        if not m:
            continue
        out.setdefault((m.group(1), m.group(3) or "-"), {})[int(m.group(2))] = (r["pit_ns"], r["line"])
    return out


@analyser
def misal2(cap):
    """-> (text lines, expect tuples): per family and phase the ns per unit at each offset and
    the ratio to the family's base offset."""
    v = misal2_values(cap)
    if not v:
        return [], []
    txt, exp = [], []
    ras = [r for r in cap.rows if r["sec"] == "MISAL2" and r["kind"] == "P" and r["tag"] == "RASTER_G"]
    lt = cap.cal.get("vsync_ticks", NOM_FRAMES[0]) / RASTER_LINES
    if ras and num(ras[0]["kv"].get("frames")) and num(ras[0]["kv"].get("art")):
        lt = num(ras[0]["kv"]["art"]) / num(ras[0]["kv"]["frames"]) / RASTER_LINES
    for r in cap.rows:
        if r["sec"] != "MISAL2" or r["kind"] != "R" or "PAST-" in ",".join(r["flags"]):
            continue
        ph = r["tag"].rsplit("_", 1)[-1]
        longest = max(r["art"][2], r["ctl_art"][2])
        if ph == "V" and longest > MS_VBLANK_LINES * lt:
            r["flags"].append("PAST-BLANK")
            cap.flag(r["line"], "PAST-BLANK", "%s: %d ticks from the VSYNC rise" % (r["tag"], longest))
        if ph == "A" and MS_ADELAY + longest > MS_ACTIVE_END_LINES * lt:
            r["flags"].append("PAST-ACTIVE")
            cap.flag(r["line"], "PAST-ACTIVE", "%s: window ends past the active lines" % r["tag"])
    for r in cap.rows:
        if (r["sec"] == "MISAL2" and r["kind"] == "I" and (num(r["kv"].get("sync_to")) or 0) > 0
                and not r.get("m2_flagged")):
            r["m2_flagged"] = True
            cap.flag(r["line"], "SYNC-TIMEOUT", "sync_to=%s" % r["kv"]["sync_to"])
    for (fam, ph) in sorted(v):
        ks = v[(fam, ph)]
        bk = M2_BASE.get(fam, 0)
        base = ks.get(bk) if bk is not None else None
        parts = []
        for k in sorted(ks):
            ns, ln = ks[k]
            rat = "" if not base or k == bk else " (x%.3f)" % (ns / base[0])
            parts.append("K%d %.1f%s" % (k, ns, rat))
            exp.append(("MISAL2.%s.%s.k%d_ns" % (fam, ph, k), "%.1f" % ns, "ns", ln, "pit nop=0"))
            if base and k != bk:
                exp.append(("MISAL2.%s.%s.k%d_over_k%d" % (fam, ph, k, bk), "%.3f" % (ns / base[0]),
                            "ratio", ln, "pit nop=0"))
        txt.append("%-5s %s %-46s %s" % (fam, ph, M2_WHAT.get(fam, ""), ", ".join(parts)))
    return txt, exp


RD_TAG = re.compile(r"^([A-Z]+)_(24|31|48)([OAV])$")
# Raster geometry per mode: (lines per frame, blank lines from the VSYNC rise = VS + VBP, lines
# from the VSYNC fall to the last active line = VBP + AL), from the BIOS's GDC SYNC blocks as
# NP2kai bios/bios18.c carries them (P3/P4 VS, P6 VFP, P7/P8 AL and VBP):
#   24  gdcmastersync "24" {0x10,0x4e,0x07,0x25,0x07,0x07,0x90,0x65}: VS 8, VFP 7, AL 400, VBP 25
#   31  gdcmastersync "31" {0x10,0x4e,0x47,0x0c,0x07,0x0d,0x90,0x89}: VS 2, VFP 13, AL 400, VBP 34
#   48  gdcslavesync "31-H" {0x02,0x4e,0x4b,0x0c,0x83,0x06,0xe0,0x95}: VS 2, VFP 6, AL 480, VBP 37
#       (the master's "31-480:25" block, AL 475 VFP 11 VBP 37, ends its VSYNC on the same line)
RD_GEOM = {"24": (440, 33, 425), "31": (449, 36, 434), "48": (525, 39, 517)}
RD_FRAME = {"24": NOM_FRAMES[0], "31": NOM_FRAMES[1], "48": NOM_FRAMES[1] * 525 / 449}
RD_WHAT = {
    "GRW": "GVRAM word load", "GRD": "GVRAM dword load", "GW": "GVRAM word store",
    "GLSW": "GVRAM rep lodsw", "GMVR": "rep movsw GVRAM->RAM", "TCRW": "GRCG TCR word read",
    "TDW": "GRCG TDW word store", "RMW": "GRCG RMW word store", "XCR": "text code load, off-screen",
    "XCW": "text code store, off-screen", "XCRS": "text code load, on screen",
    "XCWS": "text code store, on screen", "XARS": "text attr load, on screen",
    "XAWS": "text attr store, on screen", "PKR": "PEGC packed word load", "PKW": "PEGC packed word store"}
RD_LAT, RD_RATE = 0.2, 0.5


def rd_shape(pts):
    """pts: [(k, g, c)] sorted by k -> dict(g0, a0, kmax, gmax, h, hk, frac, verdict)."""
    k0, g0, c0 = pts[0]
    a0 = g0 - c0
    hs = [((c - c0) - (g - g0), k) for k, g, c in pts[1:]]
    h, hk = max(hs) if hs else (0.0, 0)
    frac = h / a0 if a0 > 0 else 0.0
    verdict = "LATENCY" if frac <= RD_LAT else "RATE" if frac >= RD_RATE else "MIXED"
    return {"g0": g0, "a0": a0, "kmax": pts[-1][0], "gmax": pts[-1][1], "cmax": pts[-1][2] - c0,
            "h": h, "hk": hk, "frac": frac, "verdict": verdict}


@analyser
def rdlat(cap):
    """-> (text lines, expect tuples) for /RDLAT."""
    R = [r for r in cap.rows if r["sec"] == "RDLAT" and r["kind"] == "R" and not r.get("refused")]
    P = {r["tag"]: r for r in cap.rows if r["sec"] == "RDLAT" and r["kind"] == "P"}
    if not R and not P:
        return [], []
    txt, exp = [], []
    lt = {}
    for t, r in sorted(P.items()):
        d = r["kv"]
        fr, art, hi, to = (num(d.get(k)) or 0 for k in ("frames", "art", "hi", "to"))
        m = t[len("RASTER_"):len("RASTER_") + 2]
        if not (fr and art) or m not in RD_GEOM:
            continue
        tpf = art / fr
        lines = RD_GEOM[m][0]
        if not t.endswith("O"):
            lt[m] = tpf / lines
        txt.append("%s: %.1f ARTIC ticks/frame (mode %s nominal %.1f), VSYNC high %.2f lines%s" % (
            t, tpf, m, RD_FRAME[m], hi / fr / (tpf / lines), "" if not to else "  ** %d poll timeouts" % to))
        exp.append(("RDLAT.%s.frame_ticks" % t, "%.1f" % tpf, "ticks", r["line"], "mean"))
        exp.append(("RDLAT.%s.vsync_lines" % t, "%.2f" % (hi / fr / (tpf / lines)), "lines", r["line"], "mean"))
        if abs(tpf / RD_FRAME[m] - 1) > 0.03:
            cap.flag(r["line"], "MODE-NOT-SET", "%s: %.1f ticks/frame, mode %s is %.1f" % (t, tpf, m, RD_FRAME[m]))
        if to:
            cap.flag(r["line"], "SYNC-TIMEOUT", "%s to=%d" % (t, to))
    for r in cap.rows:
        if r["sec"] == "RDLAT" and r["kind"] == "I" and (num(r["kv"].get("sync_to")) or 0) > 0:
            cap.flag(r["line"], "SYNC-TIMEOUT", "sync_to=%s: some windows started unsynced" % r["kv"]["sync_to"])
        if r["sec"] == "RDLAT" and r["kind"] == "SKIP":
            txt.append("skipped: %s" % r["text"])
    groups = {}
    for r in R:
        m = RD_TAG.match(r["tag"])
        if not m:
            continue
        fam, mode, ph = m.groups()
        g = RD_GEOM[mode]
        l_t = lt.get(mode, RD_FRAME[mode] / g[0])
        longest = max(r["art"][2], r["ctl_art"][2])
        if ph == "V" and longest > g[1] * l_t:
            r["flags"].append("PAST-BLANK")
            cap.flag(r["line"], "PAST-BLANK", "%s nop=%d: %d ticks from the VSYNC rise, the blank is "
                     "%.0f" % (r["tag"], r["nop"], longest, g[1] * l_t))
        if ph == "A" and MS_ADELAY + longest > g[2] * l_t:
            r["flags"].append("PAST-ACTIVE")
            cap.flag(r["line"], "PAST-ACTIVE", "%s nop=%d: window ends past the active lines" % (r["tag"], r["nop"]))
        groups.setdefault((fam, mode, ph), []).append(r)
    g0s = {}
    for key in sorted(groups, key=lambda x: (list(RD_WHAT).index(x[0]) if x[0] in RD_WHAT else 99, x[1], "OAV".index(x[2]))):
        fam, mode, ph = key
        rows = sorted(groups[key], key=lambda r: r["nop"])
        base = "RDLAT.%s.%s%s" % (fam, mode, ph)
        if rows[0]["nop"] != 0:
            continue
        ln = rows[0]["line"]
        g0s[key] = rows[0]["pit_ns"]
        exp.append((base + ".k0_ns", "%.1f" % rows[0]["pit_ns"], "ns", ln, "pit nop=0"))
        if len(rows) < 2:
            txt.append("%-5s %s%s %-28s %7.1f ns (one point)" % (fam, mode, ph, RD_WHAT.get(fam, ""),
                                                              rows[0]["pit_ns"]))
            continue
        sh = rd_shape([(r["nop"], r["pit_ns"], r["ctl_pit_ns"]) for r in rows])
        for r in rows[1:]:
            if r["nop"] in (32, 64):
                exp.append((base + ".k%d_ns" % r["nop"], "%.1f" % r["pit_ns"], "ns", r["line"], "pit"))
        exp.append((base + ".hidden_ns", "%.1f" % sh["h"], "ns", ln, "sweep"))
        exp.append((base + ".hidden_frac", "%.3f" % sh["frac"], "ratio", ln, "sweep"))
        exp.append((base + ".shape", sh["verdict"], "class", ln, "sweep"))
        txt.append("%-5s %s%s %-28s k0 %7.1f ns (access %6.1f); k%d %7.1f (+%6.1f ns of work): "
                   "hid %6.1f ns at k%d, %.2f of the access -> %s" % (
                       fam, mode, ph, RD_WHAT.get(fam, ""), sh["g0"], sh["a0"], sh["kmax"], sh["gmax"],
                       sh["cmax"], sh["h"], sh["hk"], sh["frac"], sh["verdict"]))
    for fam in RD_WHAT:
        parts = []
        for mode in ("24", "31", "48"):
            a, v = g0s.get((fam, mode, "A")), g0s.get((fam, mode, "V"))
            if a and v:
                parts.append("%s: A %.1f V %.1f (x%.3f)" % (mode, a, v, a / v))
                ln = groups[(fam, mode, "A")][0]["line"]
                exp.append(("RDLAT.%s.%s.a_over_v" % (fam, mode), "%.3f" % (a / v), "ratio", ln, "pit nop=0"))
        if parts:
            txt.append("%-5s raster at nop 0: %s" % (fam, "; ".join(parts)))
    return txt, exp


REP_BAND = 0.03


@analyser
def rep_spread(cap):
    """/REP n: per (section, tag, nop) R row the pit ns of every pass, the spread (max - min)
    over the median; REP-SPREAD past REP_BAND. -> (text lines, expect tuples)."""
    rows = getattr(cap, "all_rows", cap.rows)
    if not any(r.get("pass") for r in rows):
        return [], []
    g = {}
    for r in rows:
        if r["kind"] == "R" and not r.get("refused") and "pit_ns" in r:
            g.setdefault((r["sec"], r["tag"], r["nop"]), {})[r["pass"]] = r
    txt, exp, nflag = [], [], 0
    for (sec, tag, nop), by in g.items():
        if len(by) < 2:
            continue
        v = [by[p]["pit_ns"] for p in sorted(by)]
        med = statistics.median(v)
        spr = (max(v) - min(v)) / med if med > 0 else 0.0
        mark = ""
        if spr > REP_BAND:
            nflag += 1
            mark = "  ** REP-SPREAD"
            cap.flag(by[min(by)]["line"], "REP-SPREAD", "%s %s nop=%d %.1f%% over %d passes" % (
                sec, tag, nop, 100 * spr, len(v)))
        if nop == 0 or mark:
            txt.append("%-7s %-14s nop=%-3d %s  spread %5.2f%%%s" % (
                sec, tag, nop, " ".join("%7.1f" % x for x in v), 100 * spr, mark))
        exp.append(("REP.%s.%s.k%d.spread" % (sec, tag, nop), "%.4f" % spr, "ratio", by[min(by)]["line"], "pit"))
    txt.insert(0, "%d rows over %d passes; %d past %.0f %%" % (
        len(exp), 1 + max(r.get("pass", 0) for r in rows), nflag, 100 * REP_BAND))
    return txt, exp


def _state_rows(cap, sec):
    """STATE row=<tag> lines of a section (every pass) -> {tag: [kv dict per occurrence]}"""
    out = {}
    for r in getattr(cap, "all_rows", cap.rows):
        if r["sec"] == sec and r["kind"] == "STATE" and r["kv"].get("row"):
            out.setdefault(r["kv"]["row"], []).append(r["kv"])
    return out


PK_FACTOR_BAND = 0.05


def _k0(cap, sec, tag):
    """the nop-0 pit ns of every R row tagged tag in sec (every pass)"""
    return [r["pit_ns"] for r in getattr(cap, "all_rows", cap.rows)
            if r["sec"] == sec and r["kind"] == "R" and r["tag"] == tag and r["nop"] == 0
            and not r.get("refused")]


def _mean(v):
    return sum(v) / len(v) if v else None


def _differ(a, b):
    return a is not None and b is not None and abs(a - b) / min(a, b) > PK_FACTOR_BAND


@analyser
def pkab(cap):
    """/PKAB: the PEGC store A/B. Every PKW figure by sequence (M = /MISAL2's, R = /RDLAT's),
    factor row and cache/drain pass, round by round, and the factor that moves the figure.
    The M and R rows each follow a STATE line's register reads (0x9A0, 0x9A8, E0004-E0102)
    unless the run is /NOSTATE (no `STATE row=` lines), so with them the sequences are not
    /MISAL2's and /RDLAT's own; the D pass's drain read comes before time_call's ARTIC and PIT
    I/O reads, which already empty the write buffer, so C against D cannot test it."""
    R = [r for r in getattr(cap, "all_rows", cap.rows) if r["sec"] == "PKAB" and r["kind"] == "R"]
    if not R:
        return [], []
    rounds = sorted({int(m.group(1)) for r in R for m in [re.search(r"_[A-Z]+(\d)$", r["tag"])] if m})
    fam = [("M  PKW_0 (MISAL2's row)", "PKW_0_M%d"), ("M  PKW_1 (DI=1)", "PKW_1_M%d"),
           ("M  PKD_0 (dword)", "PKD_0_M%d"), ("R  PKW (RDLAT's row)", "PKW_R%d"),
           ("F  PKW1ST after pegc on", "PKW1ST_FA%d"), ("F  PKWAFT after PKR", "PKWAFT_FA%d"),
           ("F  PKWLATE 60 frames on", "PKWLATE_FA%d"), ("F  PKWODD DI=1", "PKWODD_FA%d"),
           ("F  PKWHI DI=4000", "PKWHI_FA%d"), ("F  PKDF dword", "PKDF_FA%d"),
           ("FV PKW1ST (blank)", "PKW1ST_FV%d"), ("FV PKWLATE (blank)", "PKWLATE_FV%d"),
           ("C  PKW cache as found", "PKW_C%d"), ("N  PKW cache off", "PKW_N%d"),
           ("D  PKW drain read", "PKW_D%d"), ("C  GW plane B", "GW_C%d"), ("N  GW cache off", "GW_N%d"),
           ("C  GRW (read, DI+=4)", "GRW_C%d"), ("C  GRS (one address)", "GRS_C%d"),
           ("N  GRS cache off", "GRS_N%d"), ("C  RLWH main memory", "RLWH_C%d"),
           ("N  RLWH cache off", "RLWH_N%d"), ("C  PKR", "PKR_C%d"), ("C  PKRS (one address)", "PKRS_C%d"),
           ("N  PKRS cache off", "PKRS_N%d")]
    txt, exp, m = [], [], {}
    txt.append("ns per access at nop 0, round %s" % " ".join(str(x) for x in rounds))
    for name, pat in fam:
        per = [_mean(_k0(cap, "PKAB", pat % rd)) for rd in rounds]
        if not any(per):
            continue
        key = pat.replace("%d", "")
        m[key] = _mean([x for x in per if x])
        txt.append("%-28s %s  mean %7.1f" % (name, " ".join("%7.1f" % x if x else "      -" for x in per), m[key]))
        exp.append(("PKAB.%s.k0_ns" % key, "%.1f" % m[key], "ns", R[0]["line"], "pit nop=0 mean of rounds"))
    st = _state_rows(cap, "PKAB")

    def sfield(tag, f):
        return [d.get(f) for d in st.get(tag, [])]
    for tag in ("PKW_0_M1", "PKW_R1", "PKW1ST_FA1", "PKWLATE_FA1"):
        if tag in st:
            d = st[tag][0]
            txt.append("state before %-12s %s" % (tag, " ".join("%s=%s" % (k, d[k]) for k in (
                "q04", "q07", "q0A", "bda054C", "bda054D", "e0100", "e0102", "since_pegc", "dst", "al4",
                "drain", "cr0") if k in d)))
    if "PKW_0_M1" in st and "PKW_R1" in st:
        a, b = st["PKW_0_M1"][0], st["PKW_R1"][0]
        dif = [k for k in a if k not in ("row", "since_pegc") and a.get(k) != b.get(k)]
        txt.append("M and R state before their PKW rows differs in: %s" % (", ".join(dif) or "nothing"))
    v = []
    pm, pr = m.get("PKW_0_M"), m.get("PKW_R")
    rowst = " (each row after a STATE line's register reads)" if st else " (/NOSTATE)"
    if pm and pr:
        if _differ(pm, pr):
            v.append("SEQUENCE: in one binary the MISAL2 sequence reads %.1f and the RDLAT one %.1f%s"
                     % (pm, pr, rowst))
        else:
            v.append("NOT THE SEQUENCE: in one binary both sequences read %.1f / %.1f%s" % (pm, pr, rowst))
    f1, fa, fl = m.get("PKW1ST_FA"), m.get("PKWAFT_FA"), m.get("PKWLATE_FA")
    if f1 and fl:
        if _differ(f1, fl):
            v.append("TIME SINCE THE 256-COLOUR MODE TURNED ON: %.1f straight after, %.1f 60 frames later" % (f1, fl))
        else:
            v.append("not the time since the 256-colour mode turned on (%.1f / %.1f)" % (f1, fl))
    if f1 and fa and fl and _differ(fa, f1) and not _differ(f1, fl):
        v.append("A PRECEDING PKR row: %.1f after it, %.1f without" % (fa, f1))
    fo, fh = m.get("PKWODD_FA"), m.get("PKWHI_FA")
    if fl and fh and _differ(fl, fh):
        v.append("THE DESTINATION: DI=0 %.1f, DI=4000 %.1f" % (fl, fh))
    c, n, d = m.get("PKW_C"), m.get("PKW_N"), m.get("PKW_D")
    def k0net(tag):
        return _mean([r["pit_ns"] - r["ctl_pit_ns"] for r in getattr(cap, "all_rows", cap.rows)
                      if r["sec"] == "PKAB" and r["kind"] == "R" and re.fullmatch(tag + r"\d", r["tag"])
                      and r["nop"] == 0 and not r.get("refused")])
    cn, nn = k0net("PKW_C"), k0net("PKW_N")
    if c and n and cn and nn:
        if _differ(cn, nn):
            v.append("THE L1 CACHE: %.1f on, %.1f off (net of the loop %.1f / %.1f)" % (c, n, cn, nn))
        else:
            v.append("not the L1 cache: %.1f on, %.1f off, but net of the loop %.1f / %.1f (the "
                     "uncached loop's own fetches)" % (c, n, cn, nn))
    if c and d:
        v.append("the write buffer UNTESTED: %.1f, %.1f with a drain read (time_call's I/O reads "
                 "drain it before every window)" % (c, d))
    rc, rn = m.get("RLWH_C"), m.get("RLWH_N")
    if rc and rn:
        v.append("cache off %s: main memory %.1f ns on, %.1f off" % (
            "TOOK EFFECT" if rn > 1.5 * rc else "DID NOT TAKE EFFECT", rc, rn))
    gs, gw = m.get("GRS_C"), m.get("GRW_C")
    if gs and gw:
        cached = gs < 0.5 * gw
        v.append("GVRAM reads are %s: one address %.1f ns, DI+=4 %.1f" % (
            "CACHED" if cached else "NOT CACHED", gs, gw))
        exp.append(("PKAB.gvram_read_cached", "yes" if cached else "no", "class", R[0]["line"], "GRS vs GRW"))
    ps, pr_ = m.get("PKRS_C"), m.get("PKR_C")
    if ps and pr_:
        v.append("PEGC reads are %s: one address %.1f ns, DI+=4 %.1f" % (
            "CACHED" if ps < 0.5 * pr_ else "NOT CACHED", ps, pr_))
    for x in v:
        txt.append("VERDICT " + x)
    return txt, exp


CELLS_TAG = re.compile(r"^([A-Z]+)_(31|2P|3P|48)([AV])$")
CELLS_MODE = {"31": "31", "2P": "24", "3P": "31", "48": "48"}


@analyser
def cells(cap):
    """/CELLS (todo/video/gvram-store-period.md): per row FAM_<MODE><PH> the nop-0 ns, the net and
    the sweep's shape (rd_shape, as /RDLAT), the X B8 and X APER rows."""
    R = [r for r in cap.rows if r["sec"] == "CELLS" and r["kind"] == "R" and not r.get("refused")]
    X = [r for r in cap.rows if r["sec"] == "CELLS" and r["kind"] in ("X", "P")]
    if not R and not X:
        return [], []
    txt, exp = [], []
    for r in X:
        d = r["kv"]
        if r["tag"] == "B8":
            txt.append("B8 (0xB8000 with the 256-colour mode on): written A55A off, read %s on; "
                       "written 3CC3 on, read %s on and %s off -> %s" % (
                           d.get("on_rb"), d.get("on_rb2"), d.get("off_rb2"),
                           "- (row incomplete: no on_rb2)" if d.get("on_rb2") is None else
                           "the plane is reachable" if d.get("on_rb2") == "3CC3" else
                           "no plane store lands"))
        elif r["tag"] == "APER":
            ok = d.get("f0_rb") == "1357" and d.get("a8_rb") == "2468"
            okw = d.get("f0_rbw", d.get("f0_rb")) == "1357" and d.get("a8_rbw", d.get("a8_rb")) == "2468"
            txt.append("APER: 0x043B %s -> %s, A20 masked %s, E0102 was %s: 0xF00000 reads %s (%s after WBINVD; "
                       "A8000 wrote 1357), 0xA8002 reads %s (%s after WBINVD; F00002 wrote 2468, which reads %s "
                       "back there) -> %s" % (
                           d.get("43b"), d.get("43b_now"), d.get("a20_masked"), d.get("e0102_was"),
                           d.get("f0_rb"), d.get("f0_rbw", "-"), d.get("a8_rb"), d.get("a8_rbw", "-"),
                           d.get("f0_rb2", "-"), "the aperture is the packed VRAM" if ok else
                           "the aperture is the packed VRAM once the L1 is emptied (the aperture is cached)"
                           if okw else "** the aperture does NOT map the packed VRAM: the PA rows time something else"))
            exp.append(("CELLS.aperture_maps", "yes" if ok else "no", "class", r["line"], "X APER"))
        elif r["kind"] == "P" and r["tag"].startswith("RASTER_"):
            fr, art = num(d.get("frames")) or 0, num(d.get("art")) or 0
            if fr:
                txt.append("%s: %.1f ARTIC ticks/frame" % (r["tag"], art / fr))
    groups = {}
    for r in R:
        mt = CELLS_TAG.match(r["tag"])
        if mt:
            groups.setdefault(mt.groups(), []).append(r)
    for key in sorted(groups):
        fam, mode, ph = key
        rows = sorted(groups[key], key=lambda r: r["nop"])
        if rows[0]["nop"] != 0:
            continue
        r0 = rows[0]
        base = "CELLS.%s.%s%s" % (fam, mode, ph)
        net = r0["pit_ns"] - r0["ctl_pit_ns"]
        exp.append((base + ".k0_ns", "%.1f" % r0["pit_ns"], "ns", r0["line"], "pit nop=0"))
        exp.append((base + ".net_ns", "%.1f" % net, "ns", r0["line"], "pit - ctl_pit nop=0"))
        if len(rows) >= 2:
            sh = rd_shape([(r["nop"], r["pit_ns"], r["ctl_pit_ns"]) for r in rows])
            exp.append((base + ".shape", sh["verdict"], "class", r0["line"], "sweep"))
            txt.append("%-6s %s%s k0 %7.1f ns net %7.1f: hid %6.1f ns at k%d, %.2f -> %-7s (line %d)" % (
                fam, mode, ph, r0["pit_ns"], net, sh["h"], sh["hk"], sh["frac"], sh["verdict"], r0["line"]))
        else:
            txt.append("%-6s %s%s k0 %7.1f ns net %7.1f (one point, line %d)" % (fam, mode, ph, r0["pit_ns"], net, r0["line"]))
    return txt, exp


def hbl_decode(runs, polls, art):
    """runs: [(state, len)], state bit 0 = VSYNC (status bit 5), bit 1 = HBLANK (bit 6), from the
    VSYNC rise. -> dict(period polls, high fraction, phase of the first H rise after the start
    in lines, the VSYNC fall's position and the H phase relative to it, poll_ns)."""
    pos, rises, falls, vfall, hruns = 0, [], [], None, []
    prev = None
    for st, n in runs:
        if prev is not None:
            if (st & 2) and not (prev & 2):
                rises.append(pos)
            if not (st & 2) and (prev & 2):
                falls.append(pos)
            if (prev & 1) and not (st & 1) and vfall is None:
                vfall = pos
        if st & 2:
            hruns.append(n)
        prev, pos = st, pos + n
    res = {"poll_ns": art * TICK_NS / polls if polls else 0.0, "rises": len(rises)}
    if len(rises) >= 3:
        d = [b - a for a, b in zip(rises, rises[1:])]
        per = statistics.median(d)
        res["period"] = per
        hi = [b - a for a in rises for b in falls if b > a][:1]
        full = [n for n in hruns[1:-1]]
        res["high_frac"] = (statistics.median(full) / per) if full else None
        res["phase0"] = (rises[0] % per) / per
        if vfall is not None:
            after = [x for x in rises if x >= vfall]
            if after:
                res["vfall"] = vfall
                res["phase_vfall"] = ((after[0] - vfall) % per) / per
        res["line_us"] = per * res["poll_ns"] / 1000
    return res


@analyser
def k3m(cap):
    """/K3M: IDIV, E0000, PIT one-byte writes, the GDC blank in the line, IDENTIFY read-back."""
    X = [r for r in cap.rows if r["sec"] == "K3M" and r["kind"] == "X"]
    if not X:
        return [], []
    txt, exp = [], []
    pit = {}
    for r in X:
        d = r["kv"]
        if r["tag"] == "IDIV":
            ax = d.get("ax", "")
            txt.append("IDIV B0F8h/1Eh: de=%s AX=%s -> %s" % (d.get("de"), ax,
                       "#DE" if d.get("de") == "1" else "AL=%s AH=%s (z486 / the silicon rule: AL=80 AH=F8; "
                       "the patent's printed AH=36)" % (ax[2:], ax[:2])))
            exp.append(("K3M.IDIV.ax", ax if d.get("de") == "0" else "DE", "hex", r["line"], "X IDIV"))
        elif r["tag"] == "E0000":
            plane = d.get("m16_rb") == "AA55FF00"
            txt.append("E0000: as found (q04=%s) %s; 16-colour mode read %s, wrote AA55FF00 read %s -> %s; put back %s" % (
                d.get("q04"), d.get("asfound"), d.get("m16"), d.get("m16_rb"),
                "the E plane answers" if plane else "NOT a plane", d.get("m16_put")))
            exp.append(("K3M.E0000.m16_plane", "yes" if plane else "no", "class", r["line"], "X E0000"))
        elif r["tag"] == "PIT":
            c = d.get("case")
            pit[c] = num(d.get("out_art")), num(d.get("irr_art")), d.get("st0"), r["line"]
            txt.append("PIT %-9s st0=%s irr0=%s to OUT %s ticks, to IRR %s ticks" % (
                c, d.get("st0"), d.get("irr0"), d.get("out_art"), d.get("irr_art")))
        elif r["tag"] == "HBL":
            runs = []
            for t in d.get("runs", "").strip(",").split(","):
                if len(t) >= 2 and t[0].isdigit():
                    runs.append((int(t[0]), int(t[1:])))
            h = hbl_decode(runs, num(d.get("polls")) or 0, num(d.get("art")) or 0)
            if "period" in h:
                txt.append("HBL port %s: poll %.0f ns, line %.1f polls (%.2f us), blank high %.3f of a line, "
                           "first blank rise %.3f of a line after the VSYNC rise%s" % (
                               d.get("port"), h["poll_ns"], h["period"], h["line_us"],
                               h["high_frac"] or 0, h["phase0"],
                               ", %.3f after the VSYNC fall (poll %d)" % (h["phase_vfall"], h["vfall"])
                               if "phase_vfall" in h else ""))
                pfx = "K3M.HBL.%s" % d.get("port")
                exp.append((pfx + ".high_frac", "%.3f" % (h["high_frac"] or 0), "ratio", r["line"], "runs"))
                exp.append((pfx + ".phase_vrise", "%.3f" % h["phase0"], "line", r["line"], "runs"))
                if "phase_vfall" in h:
                    exp.append((pfx + ".phase_vfall", "%.3f" % h["phase_vfall"], "line", r["line"], "runs"))
            else:
                txt.append("HBL port %s: fewer than three blank rises in %s polls" % (d.get("port"), d.get("polls")))
        elif r["tag"] == "IDEINIT":
            txt.append("IDEINIT (INITIALIZE DEVICE PARAMETERS, the BIOS geometry back): %s" %
                       " ".join("%s=%s" % i for i in d.items()))
        elif r["tag"] == "IDENT":
            nid = sum(1 for x in X if x["tag"] == "IDENT" and x["line"] < r["line"] and x["kv"].get("cmd") == d.get("cmd"))
            f = {}
            for k in ("tf0", "tf1", "tf2"):
                b = d.get(k, "").split(".")
                f[k] = dict(zip("er sc sn cl ch dh alt r433 st".split(), b)) if len(b) == 9 else {}
            t2 = f["tf2"]
            txt.append("IDENT cmd=%s bank=%s: loaded sc=%s sn=%s cl=%s ch=%s; at DRQ/BSY-clear st=%s er=%s "
                       "sc=%s; after the block st=%s er=%s sc=%s sn=%s cl=%s ch=%s dh=%s (words=%s crc=%s)" % (
                           d.get("cmd"), d.get("bank"), f["tf0"].get("sc"), f["tf0"].get("sn"),
                           f["tf0"].get("cl"), f["tf0"].get("ch"), f["tf1"].get("st"), f["tf1"].get("er"),
                           f["tf1"].get("sc"), t2.get("st"), t2.get("er"), t2.get("sc"), t2.get("sn"),
                           t2.get("cl"), t2.get("ch"), t2.get("dh"), d.get("words"), d.get("crc")))
            for k in ("er", "sc", "sn", "cl", "ch", "dh", "st"):
                if k in t2:
                    exp.append(("K3M.IDENT_%s%s.after.%s" % (d.get("cmd"), "" if not nid else "_%d" % (nid + 1), k),
                                t2[k], "hex", r["line"], "X IDENT tf2"))
            if d.get("w54"):
                txt.append("IDENT cmd=%s: current geometry (words 53-56) %s cyl %d heads %d sectors %d" % (
                    d.get("cmd"), d.get("w53"), int(d["w54"], 16), int(d["w55"], 16), int(d["w56"], 16)))
    for case, keep, zero, what in (("L1234_56", "C1256", "C0056", "an LSB-only write"),
                                   ("M12F0_01", "C01F0", "C0100", "an MSB-only write")):
        if case in pit and keep in pit and zero in pit:
            src = 0 if all(pit[c][0] not in (None, 0xFFFF) for c in (case, keep, zero)) else 1
            t, k, z = pit[case][src], pit[keep][src], pit[zero][src]
            if None in (t, k, z) or 0xFFFF in (t, k, z):
                verdict = "UNDECIDED (OUT and IRR not seen)"
            else:
                verdict = "KEEPS the other byte" if abs(t - k) < abs(t - z) else "ZEROES the other byte"
            txt.append("PIT %s: %s ticks (%s) against %s (kept) and %s (zeroed) -> %s" % (
                what, t, "OUT" if src == 0 else "IRR", k, z, verdict))
            exp.append(("K3M.PIT.%s" % case, verdict.split()[0], "class", pit[case][3], "X PIT"))
    return txt, exp


def oq_samples(v):
    """/OPNIRQ s= -> [{ext, w29, w27, w110, st, xs, irr, isr}] (a shadow never written: None)."""
    out = []
    for tok in (v or "").split(","):
        if ":" not in tok:
            continue
        sh, rd = tok.split(":", 1)
        a, b = sh.split("."), rd.split(".")
        if len(a) != 4 or len(b) != 4:
            raise ValueError("OPNIRQ sample %r" % tok)
        d = {"ext": int(a[0])}
        for k, x in zip(("w29", "w27", "w110"), a[1:]):
            d[k] = None if x == "--" else int(x, 16)
        for k, x in zip(("st", "xs", "irr", "isr"), b):
            d[k] = int(x, 16)
        out.append(d)
    return out


def oq_rows(cap):
    rows = {}
    for r in cap.rows:
        if r["sec"] == "OPNIRQ" and r["kind"] == "X":
            d = dict(r["kv"])
            d["S"] = oq_samples(d.get("s"))
            d["line"] = r["line"]
            rows.setdefault(r["tag"], []).append(d)
    return rows


def oq_ir(smp, i):
    """IRQ12's level in sample i (the slave IRR bit 4); None when the row has no such sample."""
    return None if i >= len(smp) else bool(smp[i]["irr"] & 0x10)


def oq_verdicts(rows):
    """(key, verdict, why) for each question /OPNIRQ separates; see sec_opnirq.inc."""
    out = []

    def ns(tag):
        return [num(d.get("n")) for d in rows.get(tag, [])]

    def got(tag):                       # every trial entered (n >= 1)
        v = ns(tag)
        return bool(v) and all(x is not None and x >= 1 for x in v)

    def none(tag):
        v = ns(tag)
        return bool(v) and all(x == 0 for x in v)

    def st(tag):
        return "/".join("-" if x is None else str(x) for x in ns(tag))

    tv = ("00", "01", "02", "03", "08", "1C", "1F")
    if all("T" + v in rows for v in tv):
        on, off = ("01", "03", "1F"), ("00", "02", "08", "1C")
        why = " ".join("29=%s:n=%s" % (v, st("T" + v)) for v in tv)
        if all(got("T" + v) for v in on) and all(none("T" + v) for v in off):
            out.append(("tagate", "GATE", "0x29 bit 0 gates timer A's request (YM2608-LLE, ymfm, qemu-pc98); " + why))
        elif all(got("T" + v) for v in tv):
            out.append(("tagate", "NO-GATE", "timer A interrupts whatever 0x29 (NP2kai); " + why))
        else:
            out.append(("tagate", "MIXED", why))
    if all(t in rows for t in ("CA", "CB", "CC", "CO")):
        why = "CA=%s CB=%s CC=%s CD=%s CO=%s" % (st("CA"), st("CB"), st("CC"), st("CD"), st("CO"))
        if none("CO"):
            v = "CLOSED-BLOCKS"
        elif got("CA") and none("CB") and none("CC"):
            v = "DROPPED"
        elif none("CA") and got("CB") and none("CC"):
            v = "TAKEN"
        elif all(got(t) for t in ("CA", "CB", "CC")):
            v = "NO-GATE"
        else:
            v = "MIXED"
        out.append(("closed29", v, "0x29 written closed: " + why))
        if "CD" in rows:
            out.append(("reopen29", "NOT-REPLAYED" if got("CD") else "REPLAYED" if none("CD") else "MIXED",
                        "a closed 0x29 <- 00 after 1F, then reopened: n=%s" % st("CD")))
    if "TM1D" in rows and "T1F" in rows:
        sts = [d["S"][1]["st"] if len(d["S"]) > 1 else None for d in rows["TM1D"]]
        v = ("MASKS" if none("TM1D") and all(x is not None and not x & 1 for x in sts) else
             "NO-MASK" if got("TM1D") else "MIXED")
        out.append(("tm110", v, "0x110 = 1D (timer A's mask bit) with 0x29 = 1F: n=%s st=%s (1C: n=%s)" % (
            st("TM1D"), "/".join("-" if x is None else "%02X" % x for x in sts), st("T1F"))))
    if "SE0" in rows:
        lv = [oq_ir(d["S"], 2) for d in rows["SE0"]]
        v = ("FLAG-HOLDS" if all(lv) and got("SE0") else
             "ENABLE-GATES" if not any(lv) and none("SE0") else "MIXED")
        out.append(("enable27", v, "timer A's flag up, then 0x27 <- 00: line %s n=%s (0x27 <- 04: n=%s)" % (
            "/".join(str(int(bool(x))) for x in lv), st("SE0"), st("SE4"))))
    if "SG" in rows:
        a = [oq_ir(d["S"], 1) for d in rows["SG"]]
        b = [oq_ir(d["S"], 2) for d in rows["SG"]]
        if all(a):
            v = "NO-GATE"
        elif not any(a) and all(b):
            v = "LEVEL"
        elif not any(a) and not any(b):
            v = "NO-RISE"
        else:
            v = "MIXED"
        out.append(("gatelate", v, "flag up with 0x29 = 00 (line %s), then 0x29 <- 01 (line %s), n=%s" % (
            "/".join(str(int(bool(x))) for x in a), "/".join(str(int(bool(x))) for x in b), st("SG"))))
    if "SR" in rows:
        sts = [d["S"][2]["st"] if len(d["S"]) > 2 else None for d in rows["SR"]]
        v = ("RESETS-TA" if all(x is not None and not x & 1 for x in sts) else
             "KEEPS-TA" if all(x is not None and x & 1 for x in sts) else "MIXED")
        out.append(("reset110", v, "0x110 <- 80 with timer A's flag up: st=%s n=%s" % (
            "/".join("-" if x is None else "%02X" % x for x in sts), st("SR"))))
    ta_gated = any(k == "tagate" and v == "GATE" for k, v, _ in out)
    for tag in ("RN29", "R29", "R08", "R1F", "R03", "RM08", "RM1C", "RE29", "RE1F"):
        if tag not in rows:
            continue
        cls = []
        for d in rows[tag]:
            S = d["S"]
            if len(S) < 3:
                cls.append("SHORT")
                continue
            xs, op, cl = S[1]["xs"], oq_ir(S, 1), oq_ir(S, 2)
            rise, n0, n = d.get("rise") not in (None, "-"), num(d.get("n0")), num(d.get("n"))
            if tag == "R08" and ta_gated:
                cls.append("HOLD" if op and cl else "H1" if op else
                           "NOT-ON-LINE" if xs & 0x08 else "H2")
            elif tag in ("R03", "RM08", "RM1C"):        # controls: BRDY not enabled or masked
                cls.append("LOW" if not op and not cl and rise else "HELD")
            elif op and cl and not rise and n == 0:
                cls.append("HOLD")
            elif op and not cl and rise:
                cls.append("H1")
            elif not op and not xs & 0x08 and rise:
                cls.append("H2")
            elif not op and xs & 0x08 and rise:
                cls.append("NOT-ON-LINE")
            elif op and cl and rise:
                cls.append("H4")
            else:
                cls.append("OTHER")
        v = cls[0] if len(set(cls)) == 1 else "MIXED"
        d0 = rows[tag][0]["S"]
        out.append(("brdy." + tag, v, "%s: xs_open=%s line open/closed=%s/%s n0=%s rise=%s n=%s (%s)" % (
            tag, "%02X" % d0[1]["xs"] if len(d0) > 1 else "-",
            int(bool(oq_ir(d0, 1))), int(bool(oq_ir(d0, 2))), rows[tag][0].get("n0"),
            rows[tag][0].get("rise"), rows[tag][0].get("n"), "/".join(cls))))
    if "RO29" in rows:
        d = rows["RO29"]
        v = ("HOLD" if all(x.get("rise") == "-" for x in d) and none("RO29") else
             "EDGE" if all(x.get("rise") != "-" for x in d) and got("RO29") else "MIXED")
        out.append(("brdy.RO29", v, "extension open throughout: line open=%s rise=%s n=%s" % (
            "/".join(str(int(bool(oq_ir(x["S"], 1)))) for x in d), "/".join(x.get("rise", "-") for x in d), st("RO29"))))
    if "HRE" in rows:
        d = rows["HRE"]
        re_ = [oq_ir(x["S"], 4) for x in d]
        v = "CLOSE-DROPS" if all(re_) else "CLOSE-KEEPS" if not any(re_) else "MIXED"
        out.append(("closedrop", v, "after an EOI-only entry, closed then reopened: line at reopen %s" % (
            "/".join(str(int(bool(x))) for x in re_))))
    if "RV08" in rows:
        v = ("CLEARED" if all(x == 1 for x in ns("RV08")) else
             "RETURNS" if all(x is not None and x >= 32 for x in ns("RV08")) else "MIXED")
        out.append(("brdyidle", v, "idle BRDY on the line, the handler's 0x110 <- 80 each entry: n=%s" % st("RV08")))
    return out


GV_SEED = ("A55A", "C33C", "6996")      # /PSEED, planes 0-2 in byte order (sec_gvst.inc gs_seed)


def gv_dump(d):
    """X GVST PAT/EGC row -> (planes 0-3 as bytes, the dump at 0x0F04-05 of planes 0-2 in byte order)."""
    pl = [bytes.fromhex(d["p%d" % p]) for p in range(4)]
    if any(len(x) != 16 for x in pl):
        raise ValueError("a plane is not 16 bytes")
    return pl, tuple(pl[p][4:6].hex().upper() for p in range(3))


def gv_site(p, off):
    """The fill's two bytes at 0x0F00+off of plane p (sec_gvst.inc gs_fill: p*40h+i)."""
    return bytes((p * 0x40 + off, p * 0x40 + off + 1)).hex().upper()


def gv_name(dump):
    """Name a dump: the fill offset all three planes were loaded from, the seed, or per plane."""
    for off in range(15):
        if all(dump[p] == gv_site(p, off) for p in range(3)):
            return "site+%X" % off
    if dump == GV_SEED:
        return "seed"
    out = []
    for p in range(3):
        w = dump[p]
        nm = next(("+%X" % o for o in range(15) if w == gv_site(p, o)), None)
        out.append(nm or ("zero" if w == "0000" else "ones" if w == "FFFF" else w))
    return "/".join(out)


GV_ASK = {
    "PW8": ("site+8", "a write with ope[9:8]=10 loads the destination", "does NOT load the destination"),
    "PWC": ("site+C", "the load follows the latest store's address", "does not follow the store's address"),
    "PRC": ("site+A", "a compare read (ope 3100) loads all planes", "a compare read does NOT load all planes"),
    "PR00": ("site+8", "a read with ope[9:8]=00 does not load", "a read with ope[9:8]=00 LOADS"),
    "PW11": ("site+8", "ope[9:8]=11 does not load on a write", "ope[9:8]=11 LOADS on a write"),
    "PR11": ("site+8", "ope[9:8]=11 does not load on a read", "ope[9:8]=11 LOADS on a read"),
    "PEM": ("site+8", "the EGC off and on keeps the register", "the EGC off and on CHANGES the register"),
    "P6A": ("site+8", "0x6A 04/05 keeps the register", "0x6A 04/05 CHANGES the register"),
    "P7C": ("site+8", "0x7C 00/80 keeps the register", "0x7C 00/80 CHANGES the register"),
    "PFG0": ("site+8", "FG written while fgbg 14:13=00 leaves the register", "FG written while 00 CHANGES the register"),
    "PBG0": ("site+8", "BG written while 00 leaves the register", "BG written while 00 CHANGES the register"),
    "PFG2": ("site+8", "the old G00 FG/BG setup leaves the register", "the old G00 FG/BG setup CHANGES the register"),
    "PMK": ("site+8", "MASK written while 11 leaves the register", "MASK written while 11 CHANGES the register"),
    "PAC": ("site+8", "0x4A0/0x4AC/0x4AE writes leave the register", "0x4A0/0x4AC/0x4AE writes CHANGE the register"),
    "PPRS": ("site+8", "NP2kai's reset values written leave the register", "the reset values written CHANGE the register"),
    "PPRS_FB": ("site+8", "4A2/4A8/4A2 leave the register", "4A2=0000, 4A8=FFFF, 4A2=00FF CHANGE the register"),
    "PPRS_OPE": ("site+8", "ope 0000 leaves the register", "ope 0000 CHANGES the register"),
    "PPRS_FG0": ("site+8", "FG 0 under ope 1200 leaves the register", "FG 0 under ope 1200 CHANGES the register"),
    "PPRS_BG0": ("site+8", "BG 0 under ope 1200 leaves the register", "BG 0 under ope 1200 CHANGES the register"),
    "PPRS_OFG0": ("site+8", "ope 0000 then FG 0 leave the register", "ope 0000 then FG 0 CHANGE the register"),
    "PPRS_OBG0": ("site+8", "ope 0000 then BG 0 leave the register", "ope 0000 then BG 0 CHANGE the register"),
    "PPRS_SFT": ("site+8", "4AC/4AE leave the register", "4AC/4AE CHANGE the register"),
}


@analyser
def gvst(cap):
    """/GVST pattern register rows (X GVST PAT) and the preloaded EGC G00 row."""
    X = [r for r in cap.rows if r["sec"] == "GVST" and r["kind"] == "X"]
    pat = [r for r in X if r["tag"] == "PAT"]
    txt, exp = [], []
    dumps = {}
    for r in pat:
        cfg = r["kv"]["cfg"]
        pl, dump = gv_dump(r["kv"])
        dumps.setdefault(cfg, (dump, pl, r["line"]))
        nm = gv_name(dump)
        exp.append(("GVST.PAT.%s" % cfg, "/".join(dump), "bytes", r["line"], "X PAT p0-p2 0x0F04"))
        note = ""
        if cfg in GV_ASK:
            want, yes, no = GV_ASK[cfg]
            note = yes if nm == want else no
        elif cfg == "PWB":
            ok = all(dump[p] == gv_site(p, 8)[:2] + gv_site(p, 10)[2:] for p in range(3))
            note = ("a byte write at an odd address loads the high lane only" if ok else
                    "a byte write at 0x0F0B does not load its lane alone")
        elif cfg == "PRB":
            ok = all(dump[p] == gv_site(p, 8)[:2] + gv_site(p, 10)[2:] for p in range(3))
            note = ("a byte compare read loads its lane only" if ok else
                    "a byte compare read at 0x0F0B does not load its lane alone")
        elif cfg == "PWM":
            before = nm == "site+C"
            after = all(dump[p] in (gv_site(p, 8)[:2] + gv_site(p, 0xC)[2:],
                                    gv_site(p, 0xC)[:2] + gv_site(p, 8)[2:]) for p in range(3))
            note = ("a write loads before the operation (MASK 00FF left the fill)" if before else
                    "a write loads AFTER the operation (one lane holds the earlier register)" if after else
                    "a write under MASK 00FF does NOT load" if nm == "site+8" else
                    "a write under MASK 00FF: neither before, after nor no load")
        elif cfg in ("PFG1", "PBG1"):
            col = ("FFFF", "0000", "0000") if cfg == "PFG1" else ("0000", "FFFF", "FFFF")
            note = ("%s written while selected leaves the register" % cfg[1:3] if nm == "site+8" else
                    "%s written while selected LOADS the register with its colour" % cfg[1:3] if dump == col else
                    "%s written while selected CHANGES the register" % cfg[1:3])
        elif cfg == "PRN1":
            sel = (dump[0] == gv_site(0, 8) and dump[1] == gv_site(1, 0xC) and dump[2] == gv_site(2, 8))
            note = ("a normal read loads only the selected plane (1), as EGCREAD.CSV RD02_PAT_S1" if sel else
                    "a normal read loads ALL planes (NP2kai egc_readword)" if nm == "site+C" else
                    "a normal read: neither the selected plane nor all planes")
        if cfg in ("PW8", "PWC"):
            off = 8 if cfg == "PW8" else 0xC
            after = tuple(pl[p][off:off + 2].hex().upper() for p in range(3))
            fill = tuple(gv_site(p, off) for p in range(3))
            note += "; the store left %s (%s)" % ("/".join(after), "load before the operation, NP2kai "
                                                  "egc_writeword" if after == fill else "NOT the fill: the "
                                                  "store wrote the earlier register")
            exp.append(("GVST.PAT.%s.store_left" % cfg, "/".join(after), "bytes", r["line"], "X PAT"))
        txt.append("PAT %-5s dump %s -> %s%s" % (cfg, "/".join(dump), nm, ("  " + note) if note else ""))
    if "AF1" in dumps:
        af = dumps["AF1"][0]
        v = ("SEED (the /PSEED value: nothing since that run cleared the register)" if af == GV_SEED else
             "ZERO" if af == ("0000",) * 3 else gv_name(af))
        txt.append("VERDICT as found: %s" % v)
        exp.append(("GVST.PAT.asfound", v.split()[0], "class", dumps["AF1"][2], "X PAT AF1"))
        if "G00A" in dumps:
            same = dumps["G00A"][0] == af
            txt.append("VERDICT the old G00 shape (FG/BG first) %s the as-found register" %
                       ("reads" if same else "does NOT read"))
    if "AF2" in dumps and "PPRS" in dumps:
        txt.append("VERDICT a dump %s the register (AF2 %s PPRS)" % (
            "keeps" if dumps["AF2"][0] == dumps["PPRS"][0] else "CHANGES",
            "=" if dumps["AF2"][0] == dumps["PPRS"][0] else "!="))
    for r in X if pat else []:
        if r["tag"] == "EGC" and "G00" in r["text"].split()[3:4]:
            _, dump = gv_dump(r["kv"])
            nm = gv_name(dump)
            txt.append("EGC G00 after the 0x0F08 load: %s -> %s (%s)" % (
                "/".join(dump), nm, "the pattern feed writes the register" if nm == "site+8" else
                "NOT the loaded register"))
            exp.append(("GVST.EGC.G00", "/".join(dump), "bytes", r["line"], "X EGC G00"))
    for r in X:
        if r["tag"] == "EGC" and "G11B" in r["text"].split()[3:4]:
            _, dump = gv_dump(r["kv"])
            v = ("TAKEN" if dump == ("FFFF", "FFFF", "0000") else
                 "DROPPED" if dump == ("0000", "FFFF", "FFFF") else "OTHER")
            txt.append("EGC G11B: %s -> BG 3 written under 14:13 = 11 %s" % (
                "/".join(dump), {"TAKEN": "was taken (BG 3)", "DROPPED": "was dropped (BG 6 kept)",
                                 "OTHER": "gives neither BG 3 nor BG 6"}[v]))
            exp.append(("GVST.EGC.G11B", v, "class", r["line"], "X EGC G11B planes 0-2"))
    return txt, exp


def drs_hist(v):
    """`len:count,...` or `-` -> {len: count}"""
    if v in ("", "-"):
        return {}
    out = {}
    for t in v.split(","):
        a, b = t.split(":")
        out[int(a)] = int(b)
    return out


@analyser
def opnirq(cap):
    """/OPNIRQ: the -86 board's interrupt line (sec_opnirq.inc); the IRQS LAT_IRQ12 timeout and OPNAXG."""
    rows = oq_rows(cap)
    if not rows:
        return [], []
    txt, exp = [], []
    if "COLD" in rows:
        d = rows["COLD"][0]
        S = d["S"]
        txt.append("COLD: closed st=%s line=%s; open xs=%s; after 0x110 <- 80 st=%s xs=%s; timer flags back "
                   "after wa=%s wb=%s ticks; LAT_IRQ12 closed: rise=%s n0=%s" % (
                       "%02X" % S[0]["st"] if S else "-", int(bool(oq_ir(S, 0))),
                       "%02X" % S[1]["xs"] if len(S) > 1 else "-", "%02X" % S[2]["st"] if len(S) > 2 else "-",
                       "%02X" % S[2]["xs"] if len(S) > 2 else "-", d.get("wa"), d.get("wb"),
                       d.get("rise"), d.get("n0")))
        if len(S) > 1:
            exp.append(("OPNIRQ.COLD.xs_open", "%02X" % S[1]["xs"], "hex", d["line"], "X COLD s[1]"))
        exp.append(("OPNIRQ.COLD.lat_rise", "no" if d.get("rise") == "-" else "yes", "class", d["line"], "X COLD rise"))
    for key, v, why in oq_verdicts(rows):
        txt.append("%-14s %-12s %s" % (key, v, why))
        tag = key.split(".", 1)[1] if "." in key else None
        line = rows[tag][0]["line"] if tag in rows else min(r[0]["line"] for r in rows.values())
        exp.append(("OPNIRQ.verdict." + key, v, "class", line, "oq_verdicts"))
    for tag, ds in rows.items():
        exp.append(("OPNIRQ.%s.n" % tag, "/".join(d.get("n", "-") for d in ds), "count", ds[0]["line"], "X n"))
        exp.append(("OPNIRQ.%s.line" % tag, "".join(str(int(bool(s["irr"] & 0x10))) for s in ds[0]["S"]),
                    "bits", ds[0]["line"], "X s irr bit 4, trial 1"))
    return txt, exp


@analyser
def rast2(cap):
    """/RAST2: the H60/HA0 run totals and the DRS spacing sweep of status bit 0."""
    X = [r for r in cap.rows if r["sec"] == "RAST2" and r["kind"] == "X"]
    txt, exp = [], []
    for r in X:
        if r["tag"] in ("H60_1", "H60_0", "HA0_1", "HA0_0"):
            h = drs_hist(",".join(t for t in r["text"].split()[3:]))
            n = sum(h.values())
            txt.append("%s: %d runs, %s of length 1" % (r["tag"], n, "%.3f" % (h.get(1, 0) / n) if n else "-"))
    groups = {}
    for r in X:
        if r["tag"] != "DRS":
            continue
        d = r["kv"]
        key = (d["cfg"], d["port"], d["ph"])
        reads, art, pit, tr = int(d["reads"]), int(d["art"]), int(d["pit"]), int(d["tr"])
        h1, h0 = drs_hist(d["h1"]), drs_hist(d["h0"])
        groups.setdefault(key, []).append(dict(reads=reads, art=art, pit=pit, tr=tr, h1=h1, h0=h0,
                                               raw=d.get("raw", ""), line=r["line"]))
    res = {}
    for key, ws in groups.items():
        cfg, port, ph = key
        reads = sum(w["reads"] for w in ws)
        ns = sum(w["art"] for w in ws) * TICK_NS / reads
        pit_ns = sum(w["pit"] for w in ws) * 1e9 / (ratio_of(cap) * ARTIC_HZ) / reads
        runs = {}
        for w in ws:
            for h in (w["h1"], w["h0"]):
                for k, c in h.items():
                    runs[k] = runs.get(k, 0) + c
        n = sum(runs.values())
        tr = [w["tr"] for w in ws]
        if all(t == 0 for t in tr):
            cls, mean = "CONSTANT", None
        elif n and set(runs) == {1} and all(t == w["reads"] - 1 for t, w in zip(tr, ws)):
            cls, mean = "PER-READ", 1.0
        else:
            mean = sum(k * c for k, c in runs.items()) / n if n else None
            cls = "RUNS"
        res[key] = (cls, mean, ns)
        tag = "RAST2.DRS.%s.p%s.ph%s" % (cfg, port, ph)
        line = ws[0]["line"]
        exp.append((tag + ".class", cls, "class", line, "X DRS tr/h1/h0"))
        exp.append((tag + ".ns_per_read", "%.1f" % ns, "ns", line, "art/reads"))
        if mean is not None:
            exp.append((tag + ".mean_run", "%.3f" % mean, "reads", line, "h1+h0"))
        txt.append("DRS %s port=%s ph=%s: %.1f ns a read (PIT %.1f), tr=%s, %s%s" % (
            cfg, port, ph, ns, pit_ns, "/".join(str(t) for t in tr), cls,
            "" if mean is None or cls != "RUNS" else " mean run %.2f reads = %.0f ns half period" % (mean, mean * ns)))
    nop = [res[k] for k in sorted(res) if k[0].startswith("N") and k[1] == "0060" and k[2] == "0"]
    if nop:
        d = res.get(("D00", "0060", "0"))
        if all(c == "PER-READ" for c, _, _ in nop) and d and d[0] == "CONSTANT":
            v = "READ-TRIGGERED"
            why = ("bit 0 flips on every read of 0x60 at every spacing, and an unrecorded read between "
                   "two recorded ones leaves it constant")
        elif all(c == "PER-READ" for c, _, _ in nop):
            v = "PER-READ-UNEXPLAINED"
            why = "runs of 1 at every spacing, but the double read is %s" % (d[0] if d else "absent")
        elif any(c == "RUNS" for c, _, _ in nop):
            hp = sorted(m * ns for c, m, ns in nop if c == "RUNS" and m and m >= 1.5)
            if len(hp) == len(nop) and hp[-1] <= 1.5 * hp[0]:
                v = "TIMED"
                why = ("the run length follows the spacing: half period %.0f ns (median over %d spacings, "
                       "%.0f-%.0f)" % (hp[len(hp) // 2], len(hp), hp[0], hp[-1]))
                exp.append(("RAST2.DRS.half_period_ns", "%.0f" % hp[len(hp) // 2], "ns", 0, "median mean_run*ns"))
            else:
                v = "ALIASED"
                why = ("bit 0 changes, but mean run x read interval is not one half period across the "
                       "spacings (%s): it toggles faster than or near the read rate; fit the per-spacing "
                       "histograms" % ("%.0f-%.0f ns over %d of %d spacings" % (hp[0], hp[-1], len(hp), len(nop))
                                        if hp else "no spacing gave runs of 1.5 or more"))
        else:
            v, why = "CONSTANT", "bit 0 did not change at any spacing"
        between = "".join("; %s between: %s" % (w, res[(c, "0060", "0")][0])
                          for c, w in (("S00", "a read of 0xA0"), ("F00", "an out to 0x5F"),
                                       ("I00", "a read of 0x02"))
                          if (c, "0060", "0") in res)
        txt.append("VERDICT status bit 0: %s (%s)%s" % (v, why, between))
        exp.append(("RAST2.DRS.verdict", v, "class", 0, "N00-N16 D00"))
    return txt, exp


IDEKI_WIN = 3072                        # sec_idekirq.inc NKI_WIN
IDEKI_TAG = re.compile(r"^(EC|RD|RNX|EF|U1)_([01])([MIS])$")


def ideki_sample(v):
    """'350' -> (IRR bit 1, 0x0433 bits 0-1, status) or None for '-'."""
    if not v or v == "-" or len(v) != 3:
        return None
    n = int(v[0], 16)
    return n & 1, (n >> 1) & 3, int(v[1:], 16)


def ideki_trial(d):
    """One X IDEKI trial's kv -> the derived facts (times in ARTIC ticks from the command write)."""
    pre = d.get("pre", "").split(".")
    seq = []
    for t in d.get("seq", "").split(","):
        if "@" in t:
            sv, at = t.split("@", 1)
            smp = ideki_sample(sv)
            if smp and at.isdigit():
                seq.append((smp, int(at)))
    pts = [ideki_sample(v) for v in d.get("pts", "").split(",")]
    win = [x for x, _ in seq] + [x for x in pts if x]
    stale = bool(int(d.get("irr1", "0"), 16) & 2)
    p433_0 = len(pre) == 5 and bool(int(pre[3], 16) & 3)

    def rise(k, low0):
        # a 0 -> 1 edge inside the window; the first sample counts when the value was low before
        prev = 0 if low0 else 1
        for x, t in seq:
            if x[k] and not prev:
                return t
            prev = x[k]
        return None

    def first(f):
        return next((t for x, t in seq if f(x)), None)
    s1, n1, n2 = ideki_sample(d.get("s1")), ideki_sample(d.get("n1")), ideki_sample(d.get("n2"))
    t_irr, t_433 = rise(0, not stale), rise(1, not p433_0)
    end = pts[-1] if pts else None
    return {
        "pre_irr": len(pre) == 5 and bool(int(pre[0], 16) & 2),
        "stale": stale,
        "irr": t_irr is not None or (not stale and any(x[0] for x in win)),
        "p433": t_433 is not None or (not p433_0 and any(x[1] for x in win)),
        "high": any(x[0] for x in win) or any(x[1] for x in win),
        "irr_end": end[0] if end else None,
        "t_irr": t_irr, "t_433": t_433,
        "t_nb": first(lambda x: not x[2] & 0x80),
        "ent": int(d.get("ent", "0")), "tent": num(d.get("tent")),
        "s1_irr": s1[0] if s1 else None,
        "n_irr": (n1[0] | (n2[0] if n2 else 0)) if n1 else None,
        "n_433": (n1[1] | (n2[1] if n2 else 0)) if n1 else None,
        "st": d.get("st"), "err": d.get("err"),
    }


def _med(v):
    v = sorted(x for x in v if x is not None)
    return v[len(v) // 2] if v else None


@analyser
def ideki(cap):
    """/IDEKI: per command, nIEN and mode, whether INTRQ reached 0x0433 and the slave IRR in the
    window (no status read in M and I), when against BSY's fall, the INT entry (I), what the
    status read leaves (s1), what clearing nIEN leaves (n1); the S rows poll 0x064E as the old
    /IDEK rows did, and VERDICT <cmd> status-poll compares S with M."""
    rows = {}
    for r in cap.rows:
        if r["sec"] == "IDEKI" and r["kind"] == "X" and (IDEKI_TAG.match(r["tag"]) or r["tag"] == "FIN"):
            rows.setdefault(r["tag"], []).append((r["line"], ideki_trial(r["kv"])))
    if not rows:
        return [], []
    txt, exp, res = [], [], {}
    for tag, trs in rows.items():
        line, tr = trs[0][0], [t for _, t in trs]
        seen = [t["irr"] or t["p433"] for t in tr]
        m = IDEKI_TAG.match(tag)
        if all(seen):
            v = "yes"
        elif not any(seen):
            if m and m.group(2) == "1" and all(t["stale"] and t["high"] for t in tr):
                v = "line-high"
            elif any(t["stale"] for t in tr):
                v = "undecided"
            else:
                v = "no"
        else:
            v = "mixed"
        irr_n, p433_n = sum(t["irr"] for t in tr), sum(t["p433"] for t in tr)
        held_n = sum(1 for t in tr if t["irr_end"] and not t["stale"])
        t_irr, t_433, t_nb = (_med(t[k] for t in tr) for k in ("t_irr", "t_433", "t_nb"))
        res[tag] = {"intrq": v, "irr_n": irr_n, "held_n": held_n, "n": len(tr)}
        parts = ["%-6s intrq=%s (IRR %d/%d, 0x0433 %d/%d)" % (tag, v, irr_n, len(tr), p433_n, len(tr))]
        if t_irr is not None or t_433 is not None:
            parts.append("t_irr=%s t_433=%s t_notbusy=%s" % (t_irr, t_433, t_nb))
            if t_irr is not None and t_nb is not None:
                parts.append("(IRR %s BSY's fall by %d)" % ("after" if t_irr > t_nb else "at/before",
                                                         abs(t_irr - t_nb)))
        nst = sum(t["stale"] for t in tr)
        if nst:
            parts.append("IRR STILL HIGH before the command in %d/%d" % (nst, len(tr)))
        if m and m.group(3) == "I":
            # in the window (tent < IDEKI_WIN) or after it (the nIEN clear, the hold)
            ents = [bool(t["ent"]) and t["tent"] is not None and t["tent"] < IDEKI_WIN for t in tr]
            late = [bool(t["ent"]) and not w for t, w in zip(tr, ents)]
            ev = "yes" if all(ents) else "no" if not any(ents) else "mixed"
            lv = "yes" if all(late) else "no" if not any(late) else "mixed"
            parts.append("INT entry in the window %s, after it %s, tent=%s" % (ev, lv, _med(t["tent"] for t in tr)))
            exp.append(("IDEKI.%s.entry" % tag, ev, "class", line, "X ent tent"))
            exp.append(("IDEKI.%s.entry_after" % tag, lv, "class", line, "X ent tent"))
        s1 = sorted(set(t["s1_irr"] for t in tr if (t["irr"] or t["p433"]) and t["s1_irr"] is not None))
        if s1:
            parts.append("IRR after the status read=%s" % "/".join(map(str, s1)))
            exp.append(("IDEKI.%s.irr_after_status" % tag, "/".join(map(str, s1)), "bit", line, "X s1"))
        if m and m.group(2) == "1":
            pend = [bool(t["n_irr"] or t["n_433"]) for t in tr if t["n_irr"] is not None]
            pv = "yes" if pend and all(pend) else "no" if not any(pend) else "mixed"
            parts.append("INTRQ when nIEN cleared before the status read: %s" % pv)
            exp.append(("IDEKI.%s.pend_at_nien_clear" % tag, pv, "class", line, "X n1"))
        parts.append("st=%s err=%s" % (tr[0]["st"], tr[0]["err"]))
        txt.append(" ".join(parts))
        exp.append(("IDEKI.%s.intrq" % tag, v, "class", line, "X pts/seq"))
        for k, val in (("t_irr_med", t_irr), ("t_433_med", t_433), ("t_notbusy_med", t_nb)):
            if val is not None:
                exp.append(("IDEKI.%s.%s" % (tag, k), val, "ticks", line, "X seq"))
        exp.append(("IDEKI.%s.st" % tag, tr[0]["st"], "hex", line, "X st"))
    for c in ("EC", "RD", "RNX", "EF", "U1"):
        m, s = res.get(c + "_0M"), res.get(c + "_0S")
        if not m or not s:
            continue
        if m["intrq"] == "yes" and s["held_n"] == s["n"]:
            vv, why = "SEES", ("the IRR stays high to the window's end through the 0x064E reads in %d/%d: "
                               "the IRR holds the request" % (s["held_n"], s["n"]))
        elif m["intrq"] == "yes" and s["irr_n"] == 0:
            vv, why = "HIDES", ("INTRQ reaches the IRR with only the alternate status polled (%s_0M); "
                                "polling 0x064E shows no IRR rise in %d trials" % (c, s["n"]))
        elif m["intrq"] == "yes" and s["held_n"] == 0:
            vv, why = "WITHDRAWN", ("polling 0x064E shows the IRR rise in %d/%d, never held to the window's "
                                    "end: the status read withdraws INTRQ and the IRR follows it, so a poll "
                                    "sees it only when its IRR read falls between the rise and the next "
                                    "status read" % (s["irr_n"], s["n"]))
        elif m["intrq"] == "yes":
            vv, why = "UNDECIDED", ("the IRR is held to the window's end in %d/%d trials under polling"
                                    % (s["held_n"], s["n"]))
        elif m["intrq"] == "no":
            vv, why = "NO-INTRQ", "no INTRQ at 0x0433 or the IRR, no status read, the whole window"
        else:
            vv, why = "UNDECIDED", "the M row is %s" % m["intrq"]
        txt.append("VERDICT %s status-poll: %s (%s)" % (c, vv, why))
        exp.append(("IDEKI.%s.status_poll" % c, vv, "class", rows[c + "_0M"][0][0], "M vs S"))
    return txt, exp


def x_compare(a, b, sec, out):
    """Machine (a) vs core (b): every X row of section sec, field by field."""
    def keyed(cap):
        k, seen = {}, {}
        for r in cap.rows:
            if r["sec"] == sec and r["kind"] == "X":
                key = (r["tag"], r["kv"].get("cfg", ""), r["kv"].get("mode", ""))
                seen[key] = seen.get(key, 0) + 1
                k[key + (seen[key],)] = r
        return k
    ka, kb = keyed(a), keyed(b)
    if not ka and not kb:
        return
    out.write("%s %-30s %-22s %-22s\n" % (sec, "row.field", a.name[-22:], b.name[-22:]))
    for k in list(ka) + [k for k in kb if k not in ka]:
        x, y = ka.get(k), kb.get(k)
        r = x or y
        for f in r["kv"]:
            va = x["kv"].get(f, "-") if x else "(absent)"
            vb = y["kv"].get(f, "-") if y else "(absent)"
            out.write("%s %-30s %-22s %-22s%s\n" % (sec, "%s%s.%s" % (k[0], "." + k[1] + k[2] if k[1] else "", f),
                                                   va[:22], vb[:22], "" if va == vb else "  *"))


def fdc2_compare(a, b, out):
    """Machine (a) vs core (b) for the FDC2 X rows, with NP2kai's expectation beside them."""
    ra = [r for r in a.rows if r["sec"] == "FDC2" and r["kind"] == "X"]
    rb = [r for r in b.rows if r["sec"] == "FDC2" and r["kind"] == "X"]
    if not ra and not rb:
        return

    def keyed(rows):
        out_, seen = {}, {}
        for r in rows:
            k = (r["tag"], r["kv"].get("da", "-"), r["kv"].get("motor", ""))
            seen[k] = seen.get(k, 0) + 1
            out_[k + (seen[k],)] = r
        return out_

    ka, kb = keyed(ra), keyed(rb)
    out.write("FDC2 %-28s %-22s %-22s %s\n" % ("row.field", a.name[-22:], b.name[-22:], "NP2kai"))
    for k in list(ka) + [k for k in kb if k not in ka]:
        x, y = ka.get(k), kb.get(k)
        r = x or y
        fields = list(fdc2_expect(r["tag"], r["kv"])) or [f for f in r["kv"] if f != "da"]
        for f in fields:
            va = x["kv"].get(f, "-") if x else "(absent)"
            vb = y["kv"].get(f, "-") if y else "(absent)"
            e = fdc2_expect(r["tag"], r["kv"]).get(f)
            out.write("FDC2 %-28s %-22s %-22s %s%s\n" % (
                "%s.%s.%s" % (k[0], k[1], f), va, vb, e[0][0] if e else "-",
                "" if va == vb else "  *"))


def gc_dots(words):
    """`off:WORD` tokens (CPU byte order, bit 7 = left dot) -> {(x, y)} on an 80-byte line."""
    out = set()
    for t in words:
        if ":" not in t:
            continue
        off, w = (int(v, 16) for v in t.split(":"))
        for k, b in ((0, w & 0xFF), (1, w >> 8)):
            for bit in range(8):
                if b & (0x80 >> bit):
                    o = off + k
                    out.add(((o % 80) * 8 + bit, o // 80))
    return out


def gc_arc_s(r, i):
    """NP2kai gdcsub_vectc's arc offset round(r - sqrt(r^2 - i^2))."""
    return int((r - (r * r - i * i) ** 0.5 + 0.5) // 1)


GC_CX, GC_CY = 320, 200     # gdcfig_gen.py build_xe10l: the arcs' centre


@analyser
def gdcrun(cap):
    """/GDCRUN (sec_gdcrun.inc): the arcs against the arc_s model, the masked WDAT/line words, the
    EAD carry in CSRR byte 2, and the plane counts of the GCH rows."""
    X = [r for r in cap.rows if r["sec"] == "GDCRUN" and r["kind"] == "X"]
    rows = {}
    for r in X:
        tok = r["text"].split()
        d = rows.setdefault(tok[2], {"line": r["line"], "regions": {}})
        if len(tok) > 3 and tok[3].startswith("st="):
            d["csrr"] = r["text"].split("csrr=")[1].split()
            d["st"] = tok[3][3:]
        elif len(tok) > 3 and tok[3][0] == "D" and tok[3][1:].isdigit():
            d["regions"].setdefault(int(tok[3][1:]), []).extend(t for t in tok[4:] if ":" in t)
    txt, exp, bad = [], [], []
    for tag, d in sorted(rows.items()):
        if not tag.startswith("ARC"):
            continue
        r = int(tag[3:].split("_")[0]) + 1
        dots = gc_dots(d["regions"].get(0, []))
        miss = [(x, y) for x, y in dots
                if r - max(abs(x - GC_CX), abs(y - GC_CY)) !=
                gc_arc_s(r, min(abs(x - GC_CX), abs(y - GC_CY)))]
        if miss or len(dots) != int(r / 2 ** 0.5) + 1:
            bad.append(tag)
        exp.append(("GDCRUN.%s.dots" % tag, "%d" % len(dots), "count", d["line"], "X D0 words"))
    arcs = [t for t in rows if t.startswith("ARC")]
    if arcs:
        txt.append("ARC: %d arcs, %s" % (len(arcs), "every dot on NP2kai's arc_s, DC + 1 dots each"
                                          if not bad else "OFF the arc_s model: " + " ".join(bad)))
        exp.append(("GDCRUN.ARC.model", "arc_s" if not bad else "differs", "class",
                    min(rows[t]["line"] for t in arcs), "gc_arc_s"))
    for tag in ("WDAT_M00FF", "WDAT_M0F0F", "WDAT_M5555", "LINE_M00FF", "LINE_M0F0F", "LINE_M5555"):
        if tag in rows:
            d = rows[tag]
            words = " ".join(d["regions"].get(0, []))
            cs = d.get("csrr", [])
            txt.append("%-11s words %s  CSRR %s" % (tag, words, " ".join(cs)))
            exp.append(("GDCRUN.%s.words" % tag, words.replace(" ", ","), "words", d["line"], "X D0"))
            if len(cs) == 5:
                exp.append(("GDCRUN.%s.csrr" % tag, "-".join(cs), "bytes", d["line"], "X csrr"))
    for tag, d in sorted(rows.items()):
        if tag.startswith("EAD") and len(d.get("csrr", [])) >= 3:
            b = [int(v, 16) for v in d["csrr"][:3]]
            ead = ((b[2] & 0x0F) << 16) | (b[1] << 8) | b[0]
            txt.append("%-12s CSRR %s -> EAD %05X (byte 2 bit 3 %s)" % (
                tag, "-".join(d["csrr"][:3]), ead, "set" if b[2] & 8 else "clear"))
            exp.append(("GDCRUN.%s.csrr2" % tag, "%02X" % b[2], "hex", d["line"], "X csrr byte 2"))
    if "EAD00001_D6" in rows and "EAD7FFFE_D2" in rows:
        a = rows["EAD00001_D6"]["csrr"][2].upper()
        z = rows["EAD7FFFE_D2"]["csrr"][2].upper()
        v = ("20-bit: bit 19 visible as byte 2 bit 3 (00001-4 = FFFFD, 7FFFE+4 = 80002)" if (a, z) == ("FF", "F8") else
             "19-bit: bit 19 not shown" if (a, z) == ("F7", "F0") else
             "18-bit wrap" if a == "F3" else "neither model (%s, %s)" % (a, z))
        txt.append("VERDICT EAD width: %s" % v)
        exp.append(("GDCRUN.EAD.width", v.split(":")[0].split(" ")[0], "class",
                    rows["EAD00001_D6"]["line"], "EAD00001_D6/EAD7FFFE_D2 csrr byte 2"))
    for tag in ("GCH_D0", "GCH_D104US", "GCH_D1MS", "GCH_IDLE"):
        if tag in rows:
            reg = rows[tag]["regions"]
            n = [len(reg.get(k, [])) for k in range(3)]
            txt.append("%-11s words B=%d R=%d G=%d st=%s" % (tag, n[0], n[1], n[2], rows[tag].get("st")))
            exp.append(("GDCRUN.%s.words_BRG" % tag, "%d/%d/%d" % tuple(n), "count", rows[tag]["line"],
                        "X D0-D2 nonzero words"))
    return txt, exp


@analyser
def pegcr(cap):
    """/PEGCR (sec_pegcr.inc): what 0xE0100/0xE0102 and the block read back, and the aperture gate."""
    X = [r for r in cap.rows if r["sec"] == "PEGCR" and r["kind"] == "X"]
    txt, exp, dumps = [], [], {}
    for r in X:
        tok = r["text"].split()
        if tok[2] == "DUMP":
            dumps.setdefault(tok[3], (set(), r["line"]))[0].update(tok[5:])
        elif tok[2] == "WR":
            d = r["kv"]
            exp.append(("PEGCR.WR.%s.%s" % (tok[3], d["v"]), d["b"], "hex", r["line"], "X WR b="))
            txt.append("WR E%s <- %s reads b=%s w=%s d=%s" % (tok[3], d["v"], d["b"], d["w"], d["d"]))
        elif tok[2] == "APER":
            d = r["kv"]
            op = d["f0_rb"] == d["a8_wr"]
            txt.append("APER E0102=%s -> 0xF00000 %s" % (d["e0102"], "open" if op else "closed (%s)" % d["f0_rb"]))
            exp.append(("PEGCR.APER.%s" % d["e0102"], "open" if op else "closed", "class", r["line"], "X APER"))
        elif tok[2] == "PWR":
            txt.append("PWR %s" % " ".join(tok[3:]))
    for tag, (vals, line) in dumps.items():
        v = "/".join(sorted(vals))
        if tag in ("AF", "A16"):
            # the 256-colour mode is off: E0100-E019F is plane E's GVRAM in the 16-colour mode
            # and not mapped in the digital one (NP2kai io/gdc.c gdc_o6a: VOPBIT_ANALOG), not the block
            txt.append("DUMP %-4s E0100-E019F bytes %s (256 colours off: %s, not the PEGC block)" % (
                tag, v, "plane E GVRAM" if tag == "A16" else "plane E or unmapped, by the as-found mode"))
            continue
        txt.append("DUMP %-4s E0100-E019F bytes %s" % (tag, v))
        exp.append(("PEGCR.DUMP.%s" % tag, v, "bytes", line, "X DUMP"))
    return txt, exp


def _hexbytes(v):
    return [v[i:i + 2] for i in range(0, len(v), 2)] if v not in ("", "-") else []


@analyser
def kbdk(cap):
    """/KBDK (sec_kbdk.inc): each command's answer bytes, the status at once (st0), TxRDY's return
    (tx), the first byte's latency and the gaps between answer bytes; SER and PRN as read."""
    X = [r for r in cap.rows if r["sec"] == "KBDK" and r["kind"] == "X"]
    us = 1e6 / (ratio_of(cap) * ARTIC_HZ)
    txt, exp, seen, firsts, gaps, txs = [], [], {}, [], [], []
    for r in X:
        d, tag = r["kv"], r["tag"]
        if tag.startswith("CMD") or tag == "P60":
            t = [int(x) for x in d.get("t", "").split(",") if x.isdigit()]
            if d.get("tx", "").isdigit() and int(d["tx"]) != 0xFFFF:
                txs.append(int(d["tx"]))
            if t:
                firsts.append(t[0])
            gaps += [b - a for a, b in zip(t, t[1:])]
            seen.setdefault(tag, []).append((" ".join(_hexbytes(d.get("b", ""))), d.get("st0", "-"), r["line"]))
        elif tag in ("SER", "PRN"):
            txt.append("%s v=%s" % (tag, d.get("v", "-")))
            exp.append(("KBDK.%s" % tag, d.get("v", "-"), "bytes", r["line"], "X %s v" % tag))
    for key, vals in seen.items():
        answers = sorted({v[0] for v in vals})
        st0 = sorted({v[1] for v in vals})
        txt.append("%-6s answer %s (%d trials)  st0 %s" % (key, " | ".join(answers) or "-", len(vals), "/".join(st0)))
        exp.append(("KBDK.%s.answer" % key, "|".join(a.replace(" ", "") for a in answers), "bytes", vals[0][2], "X b"))
        exp.append(("KBDK.%s.st0" % key, "/".join(st0), "hex", vals[0][2], "X st0"))
    for name, v, what in (("tx_pit", txs, "TxRDY back after the 0x41 write (one poll included)"),
                          ("first_pit", firsts, "first answer byte after the write"),
                          ("gap_pit", gaps, "gap between answer bytes")):
        if v:
            txt.append("%s: %d-%d PIT (%.1f-%.1f us)" % (what, min(v), max(v), min(v) * us, max(v) * us))
            exp.append(("KBDK.%s" % name, "%d/%d" % (min(v), max(v)), "pit", X[0]["line"], "X min/max"))
    return txt, exp


@analyser
def dmak(cap):
    """/DMAK (sec_dmak.inc): the port reads, the bank read-back, the 0x29 mode's 64 KiB wrap or
    carry, E0004, and the CPU loop's rate while the channel moves. The DMA row's loop is dk_work
    run as nx_fdrun's hook (its own OCW3 write, IRR read and checks each pass, sec_ncom.inc), the
    idle row's is dk_work alone, so the slowdown is taken against the DMA row's own stationary
    part (the same loop with the count still: the seek, the rotational wait and the sector gaps);
    the idle row against it gives the hook loop's own cost."""
    X = [r for r in cap.rows if r["sec"] == "DMAK" and r["kind"] == "X"]
    txt, exp, stall = [], [], {}
    for r in X:
        d, tag = r["kv"], r["tag"]
        if tag == "PORTS":
            txt.append("PORTS " + " ".join("%s=%s" % (k[1:], v) for k, v in d.items()))
            exp += [("DMAK.PORTS.%s" % k, v, "hex", r["line"], "X PORTS") for k, v in d.items()]
        elif tag == "BANK23":
            txt.append("BANK23 0x23<-5A reads %s, <-FF reads %s" % (d["w5A"], d["wFF"]))
            exp.append(("DMAK.BANK23", "%s/%s" % (d["w5A"], d["wFF"]), "hex", r["line"], "X BANK23"))
        elif tag == "WRAP":
            a, c, w = int(d["a_ok"]), int(d["carry_ok"]), int(d["wrap_ok"])
            v = ("CARRY" if a == 512 and c == 512 and w < 512 else
                 "WRAP" if a == 512 and w == 512 and c < 512 else "NEITHER")
            txt.append("WRAP m=%s k=%s: %-7s (bank %s -> 0x23 reads %s, adr=%s)" % (
                d["m"], d["k"], v, d["bank"], d["p23"], d["adr"]))
            exp.append(("DMAK.WRAP.m%s.k%s" % (d["m"], d["k"]), v, "class", r["line"], "X WRAP a/carry/wrap_ok"))
        elif tag == "E0004":
            same = d["pre"] == d["post"]
            txt.append("E0004 q04=%s: CPU view %s by the DMA" % (d["q04"], "unchanged" if same else "CHANGED"))
            exp.append(("DMAK.E0004", "same" if same else "changed", "class", r["line"], "X E0004 pre/post"))
        elif tag.startswith("STALL_"):
            stall[tag] = (r, int(d["it_mv"]), int(d["tk_mv"]), int(d["it_st"]), int(d["tk_st"]))
    for loop in ("L0", "L1"):
        idle, dma = stall.get("STALL_IDLE_" + loop), stall.get("STALL_DMA_" + loop)
        if dma and dma[2] and dma[3] and dma[4]:
            slow = 100.0 * (1 - (dma[1] / dma[2]) / (dma[3] / dma[4]))
            txt.append("STALL %s: the CPU loop %.1f %% slower while the count moves than while it "
                       "stands" % (loop, slow))
            exp.append(("DMAK.STALL.%s.move_slow_pct" % loop, "%.1f" % slow, "%", dma[0]["line"],
                        "X STALL_DMA it_mv/tk_mv against its it_st/tk_st"))
            if idle and idle[4]:
                hook = 100.0 * (1 - (dma[3] / dma[4]) / (idle[3] / idle[4]))
                txt.append("STALL %s: the hook loop with the count still %.1f %% slower than the idle "
                           "loop (the nx_fdrun pass, no DMA)" % (loop, hook))
                exp.append(("DMAK.STALL.%s.hook_pct" % loop, "%.1f" % hook, "%", dma[0]["line"],
                            "X STALL_DMA it_st/tk_st against STALL_IDLE it_st/tk_st"))
    return txt, exp


def _xp_rows(cap, sec):
    return [r for r in cap.rows if r["sec"] == sec and r["kind"] == "X"]


def _xp_bytes(v):
    return [int(x, 16) for x in v.split(",")] if v else []


def _xp_same(vals):
    """'HH' when every read agrees, else the reads joined with '/'."""
    s = ["%02X" % x for x in vals]
    return s[0] if len(set(s)) == 1 else "/".join(s)


def _xp_plain(cap, sec, port, meaning):
    txt, exp = [], []
    for r in _xp_rows(cap, sec):
        v = _xp_bytes(r["kv"].get("v", ""))
        if r["tag"] != "RD" or not v:
            continue
        if all(x == 0xFF for x in v):
            what = "FF every read: open bus, or a register that reads FF"
        elif len(set(v)) > 1:
            what = "the reads differ: a live or read-sensitive bit, not a latch"
        else:
            what = meaning(v[0])
        txt.append("0x%s as found %s: %s" % (port, " ".join("%02X" % x for x in v), what))
        exp.append(("%s.%s" % (sec, port), _xp_same(v), "hex", r["line"], "X RD v"))
    return txt, exp


@analyser
def xp45f(cap):
    """/XP45F (sec_xport.inc): 0x045F as found; undoc98 io_tstmp.txt: bits 7-1 the OUT 5Fh wait
    in CPU clocks, bit 0 = 1 inserts it."""
    return _xp_plain(cap, "XP45F", "045F", lambda b: "wait %d CPU clocks, insertion %s" % (
        b >> 1, "on" if b & 1 else "off"))


@analyser
def xp63e(cap):
    """/XP63E (sec_xport.inc): 0x063E as found (the core answers FE)."""
    return _xp_plain(cap, "XP63E", "063E", lambda b: "a stable value (the core reads FE)")


def _xp_present(b):
    return "absent" if b & 0x20 else "present"


@analyser
def xpide(cap):
    """/XPIDE (sec_xport.inc): 0x00F1 then two 0x00F0 reads; undoc98 io_cpu.txt: the first read's
    bit 5 is the primary IDE port, the second's the secondary (0 = a device), io_ide.txt 0x0435
    bit 1 (1 = no IDE HDD)."""
    txt, exp, ff, f4 = [], [], [], None
    for r in _xp_rows(cap, "XPIDE"):
        d, tag = r["kv"], r["tag"]
        if tag in ("AUX", "AUX2"):
            p30, p35 = _xp_bytes(d.get("p430", "")), _xp_bytes(d.get("p435", ""))
            txt.append("%-5s 0x0430 %s  0x0435 %s (bit 1 = %d: %s)" % (
                tag, _xp_same(p30), _xp_same(p35), (p35[0] >> 1) & 1,
                "no IDE HDD" if p35[0] & 2 else "an IDE HDD"))
            exp.append(("XPIDE.%s.p430" % tag, _xp_same(p30), "hex", r["line"], "X p430"))
            exp.append(("XPIDE.%s.p435" % tag, _xp_same(p35), "hex", r["line"], "X p435"))
        elif tag == "COLD":
            f0 = _xp_bytes(d.get("f0", ""))
            txt.append("COLD  0x00F0 %s before any 0x00F1 write" % " ".join("%02X" % x for x in f0))
            exp.append(("XPIDE.COLD.f0", ",".join("%02X" % x for x in f0), "hex", r["line"], "X COLD f0"))
        elif tag in ("FF", "FFEND"):
            ff.append((r, _xp_bytes(d.get("f0", ""))))
        elif tag == "FF4":
            f4 = (r, _xp_bytes(d.get("f0", "")))
    if ff:
        pairs = {tuple(f0) for _, f0 in ff}
        for r, f0 in ff:
            txt.append("%-5s t=%s 0x00F0 %s: primary %s, secondary %s" % (
                r["tag"], r["kv"].get("t", "-"), " ".join("%02X" % x for x in f0),
                _xp_present(f0[0]), _xp_present(f0[1])))
        r0, f0 = ff[0]
        if len(pairs) > 1:
            verdict = "UNSTABLE"
        elif (f0[0] ^ f0[1]) & 0x20:
            verdict = "FLIPFLOP"
        else:
            verdict = "SAME"
        txt.append("verdict %s (FLIPFLOP: bit 5 differs between the pair, the same in every "
                   "trial; SAME: the pair agrees, so the two ports read alike or there is no "
                   "flip-flop; UNSTABLE: the trials differ)" % verdict)
        exp.append(("XPIDE.ff.verdict", verdict, "class", r0["line"], "X FF/FFEND"))
        exp.append(("XPIDE.ff.f0", "|".join(",".join("%02X" % x for x in p) for p in sorted(pairs)),
                    "hex", r0["line"], "X FF f0"))
        exp.append(("XPIDE.primary", _xp_present(f0[0]), "class", r0["line"], "X FF f0[0] bit 5"))
        exp.append(("XPIDE.secondary", _xp_present(f0[1]), "class", r0["line"], "X FF f0[1] bit 5"))
    if f4:
        r, v = f4
        b5 = "".join(str((x >> 5) & 1) for x in v)
        txt.append("FF4   0x00F0 %s: bit 5 per read %s" % (" ".join("%02X" % x for x in v), b5))
        exp.append(("XPIDE.FF4.bit5", b5, "bits", r["line"], "X FF4 f0 bit 5"))
    return txt, exp


XP_MB_SEQ = (0x10, 0x50, 0x90, 0xD0)    # io_mbcfg.txt register 00h bits 7-3 on reads 1-4
XP_MB_DOC = {0x21: "FDD interface", 0x31: "IDE controller", 0x81: "primary serial",
             0x91: "second serial", 0xA1: "parallel port", 0xB1: "hi-res timer"}
XP_MB_ADDR = {0x82: ("primary serial", {1: "0130", 2: "0230", 3: "0330", 4: "1030", 5: "1130",
                                        6: "1230", 7: "1330", 0: "1330"}),
              0x92: ("second serial", {0: "02E8", 1: "0138", 2: "0238", 3: "0338", 4: "1038",
                                       5: "1138", 6: "1238", 7: "1338"}),
              0xA2: ("parallel", {1: "0140", 2: "0240", 3: "0340", 4: "1040", 5: "1140",
                                  6: "1240", 7: "1340", 0: "1340"}),
              0xB2: ("hi-res timer", {1: "0128", 2: "0228", 3: "0328", 4: "1028", 5: "1128",
                                      6: "1228", 7: "1328", 0: "1328"})}


def xp_mb_seq(v):
    """Register 00h's reads -> the phase of the documented 4-read sequence (bits 7-3), or None."""
    hi = [x & 0xF8 for x in v]
    for ph in range(4):
        if all(h == XP_MB_SEQ[(ph + i) % 4] for i, h in enumerate(hi)):
            return ph
    return None


def _xp_index(cap, sec, width):
    """(index rows by index, AF row, sweep {index: byte}, POST row)."""
    idx, af, sweep, post = {}, None, {}, None
    for r in _xp_rows(cap, sec):
        t = r["tag"]
        if t == "AF":
            af = r
        elif t == "POST":
            post = r
        elif t[0] == "I" and len(t) == 1 + width:
            idx[int(t[1:], 16)] = r
        elif t[0] == "S" and len(t) == 3:
            for i, b in enumerate(_xp_bytes(r["kv"].get("v", ""))):
                sweep[int(t[1:], 16) + i] = b
    return idx, af, sweep, post


def _xp_sweep_txt(sweep, w):
    live = ["%0*X=%02X" % (w, i, b) for i, b in sorted(sweep.items()) if b != 0xFF]
    return "%d indexes read, %d not FF: %s" % (len(sweep), len(live), " ".join(live) or "-")


@analyser
def xpmb(cap):
    """/XPMB (sec_xport.inc): the motherboard configurator 0x0411/0x0413, undoc98 io_mbcfg.txt."""
    idx, af, _, _ = _xp_index(cap, "XPMB", 2)
    txt, exp = [], []
    if af:
        a = _xp_bytes(af["kv"].get("i411", ""))
        txt.append("AF  0x0411 as found %s" % " ".join("%02X" % x for x in a))
        exp.append(("XPMB.AF.i411", _xp_same(a), "hex", af["line"], "X AF i411"))
    rb = [i for i, r in idx.items() if int(r["kv"].get("ix", "100"), 16) == i]
    if idx:
        k = "yes" if len(rb) == len(idx) else "no" if not rb else "partly"
        txt.append("0x0411 reads back the index written: %s (%d of %d)" % (k, len(rb), len(idx)))
        exp.append(("XPMB.index_readback", k, "class", min(r["line"] for r in idx.values()), "X ix"))
    if 0 in idx:
        v = _xp_bytes(idx[0]["kv"].get("v", ""))
        ph = xp_mb_seq(v)
        seq = "DOC-SEQUENCE phase %d" % ph if ph is not None else (
            "OPEN" if all(x == 0xFF for x in v) else "OTHER")
        txt.append("I00 %s: %s (io_mbcfg.txt: bits 7-3 = 02 0A 12 1A on reads 1-4)" % (
            " ".join("%02X" % x for x in v), seq))
        exp.append(("XPMB.I00.v", ",".join("%02X" % x for x in v), "hex", idx[0]["line"], "X I00 v"))
        exp.append(("XPMB.I00.seq", seq.split()[0], "class", idx[0]["line"], "xp_mb_seq"))
    for i in sorted(idx):
        if i == 0:
            continue
        r = idx[i]
        v = _xp_bytes(r["kv"].get("v", ""))
        b = v[0]
        note = ""
        if b == 0xFF and len(set(v)) == 1:
            note = "FF"
        elif i in XP_MB_DOC:
            note = "%s %s" % (XP_MB_DOC[i], "enabled" if b & 1 else "disabled")
        elif i in XP_MB_ADDR:
            nm, tab = XP_MB_ADDR[i]
            note = "%s at I/O %sh" % (nm, tab[b & 7])
        txt.append("I%02X v=%s ix=%s %s" % (i, " ".join("%02X" % x for x in v), r["kv"].get("ix", "-"), note))
        exp.append(("XPMB.I%02X" % i, _xp_same(v), "hex", r["line"], "X I%02X v" % i))
    return txt, exp


@analyser
def xpmbs(cap):
    """/XPMBS (sec_xport.inc): every 0x0413 index 01-FF, one read each, and XPMB's list again."""
    _, af, sweep, post = _xp_index(cap, "XPMBS", 2)
    txt, exp = [], []
    if sweep:
        txt.append(_xp_sweep_txt(sweep, 2))
        ln = min(r["line"] for r in _xp_rows(cap, "XPMBS") if r["tag"].startswith("S"))
        exp.append(("XPMBS.live", ",".join("%02X=%02X" % (i, b) for i, b in sorted(sweep.items())
                                           if b != 0xFF) or "-", "hex", ln, "X S* v != FF"))
    if post:
        v = _xp_bytes(post["kv"].get("v", ""))
        lst = (0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x21, 0x31, 0x32, 0x61, 0x63, 0x71, 0x81, 0x82,
               0x83, 0x91, 0x92, 0x93, 0xA1, 0xA2, 0xB1, 0xB2)
        diff = ["%02X sweep %02X post %02X" % (i, sweep[i], b) for i, b in zip(lst, v)
                if i in sweep and sweep[i] != b]
        txt.append("POST after the sweep: %s" % ("; ".join(diff) if diff else "every index as in the sweep"))
        exp.append(("XPMBS.post_changed", "yes" if diff else "no", "class", post["line"], "X POST v vs S*"))
    return txt, exp


XP_CB_INT = {3: "INT5", 2: "INT41", 1: "INT2", 0: "INT0"}


@analyser
def xpcb(cap):
    """/XPCB (sec_xport.inc): 0x0B00 (index word)/0x0B02, undoc98 io_mbcfg.txt."""
    idx, af, _, _ = _xp_index(cap, "XPCB", 4)
    txt, exp = [], []
    if af:
        a = af["kv"].get("i0b00", "")
        txt.append("AF  0x0B00 word as found %s" % a.replace(",", " "))
        exp.append(("XPCB.AF.i0b00", a, "hex", af["line"], "X AF i0b00"))
    rb = [i for i, r in idx.items() if int(r["kv"].get("ix", "10000"), 16) == i]
    if idx:
        k = "yes" if len(rb) == len(idx) else "no" if not rb else "partly"
        txt.append("0x0B00 reads back the index word written: %s (%d of %d)" % (k, len(rb), len(idx)))
        exp.append(("XPCB.index_readback", k, "class", min(r["line"] for r in idx.values()), "X ix"))
    for i in sorted(idx):
        r = idx[i]
        v = _xp_bytes(r["kv"].get("v", ""))
        note = ""
        if i == 0x69 and not (v[0] == 0xFF and len(set(v)) == 1):
            note = "sound interrupt %s, XE-E02 board %s" % (XP_CB_INT[(v[0] >> 4) & 3],
                                                            "present" if v[0] & 8 else "absent")
        txt.append("I%04X v=%s ix=%s %s" % (i, " ".join("%02X" % x for x in v), r["kv"].get("ix", "-"), note))
        exp.append(("XPCB.I%04X" % i, _xp_same(v), "hex", r["line"], "X I%04X v" % i))
    return txt, exp


@analyser
def xpcbs(cap):
    """/XPCBS (sec_xport.inc): every 0x0B02 index 0000-00FF, one read each, and XPCB's list again."""
    _, af, sweep, post = _xp_index(cap, "XPCBS", 4)
    txt, exp = [], []
    if sweep:
        txt.append(_xp_sweep_txt(sweep, 4))
        ln = min(r["line"] for r in _xp_rows(cap, "XPCBS") if r["tag"].startswith("S"))
        exp.append(("XPCBS.live", ",".join("%04X=%02X" % (i, b) for i, b in sorted(sweep.items())
                                           if b != 0xFF) or "-", "hex", ln, "X S* v != FF"))
    if post:
        v = _xp_bytes(post["kv"].get("v", ""))
        lst = (0x00, 0x50, 0x55, 0x59, 0x5C, 0x68, 0x69, 0xA0, 0xF0)
        diff = ["%04X sweep %02X post %02X" % (i, sweep[i], b) for i, b in zip(lst, v)
                if i in sweep and sweep[i] != b]
        txt.append("POST after the sweep: %s" % ("; ".join(diff) if diff else "every index as in the sweep"))
        exp.append(("XPCBS.post_changed", "yes" if diff else "no", "class", post["line"], "X POST v vs S*"))
    return txt, exp


@analyser
def mpu2(cap):
    """/MPU2 (sec_mpu2.inc): the clock-to-host interval per tempo/timebase row, the DRR wait per
    byte, and each DITH row's long-interval phase against row 0."""
    secrows = [r for r in cap.rows if r["sec"] == "MPU2"]
    skip = [r for r in secrows if r["kind"] == "SKIP"]
    if skip:
        return (["SKIP " + skip[0]["text"].split("reason=")[-1]],
                [("MPU2.skip", "yes", "class", skip[0]["line"], "SKIP")])
    txt, exp, ref = [], [], None
    for r in secrows:
        if r["kind"] not in ("X", "T"):
            continue
        d, tag = r["kv"], r["tag"]
        if tag == "RATE":
            name = r["text"].split()[3]
            n, span = int(d["n"]), int(d["span"])
            per = span / (n - 1) * TICK_NS / 1e6 if n > 1 else 0.0
            txt.append("RATE %-6s n=%3d interval %.3f ms" % (name, n, per))
            exp.append(("MPU2.RATE.%s.ms" % name, "%.3f" % per, "ms", r["line"], "X RATE span/(n-1)"))
        elif tag == "FIFO":
            ub = int(d["art"]) * TICK_NS / 1e3 / int(d["n"])
            txt.append("FIFO n=%s fb=%s art=%s (%.1f us/byte)" % (d["n"], d["fb"], d["art"], ub))
            exp.append(("MPU2.FIFO.us_per_byte", "%.1f" % ub, "us", r["line"], "X FIFO art/n"))
        elif r["kind"] == "T" and tag == "WAIT":
            txt.append("WAIT bytes 32-95: %s PIT (min/med/max)" % "/".join(map(str, r["fields"]["wait_pit"])))
        elif tag == "DITH":
            dd = [int(x) for x in d["d"].split(",")]
            lo = min(dd)
            cls = "".join("L" if x > 1.6 * lo else "M" if x > 1.025 * lo else "S" for x in dd)
            lpos = cls.index("L") % 4 if "L" in cls else None
            ref = lpos if ref is None else ref
            rot = None if lpos is None or ref is None else (ref - lpos) % 4
            txt.append("DITH i=%s idle=%5s pattern %s rotation %s" % (d["i"], d["idle"], cls, "-" if rot is None else rot))
            exp.append(("MPU2.DITH.i%s.rot" % d["i"], "-" if rot is None else str(rot), "phase", r["line"],
                        "X DITH the long interval's phase against row 0"))
    return txt, exp


def fmt_t(cap, name, v):
    if name.endswith("_pit"):
        s = 1e9 / (ratio_of(cap) * ARTIC_HZ)
        return "%s=%d/%d/%d (%.2f us med)" % (name, v[0], v[1], v[2], v[1] * s / 1000)
    if name.endswith("_art"):
        return "%s=%d/%d/%d (%.2f us med)" % (name, v[0], v[1], v[2], v[1] * TICK_NS / 1000)
    return "%s=%d/%d/%d" % (name, v[0], v[1], v[2])


@analyser
def xpbank(cap):
    """/XPBANK (sec_xuni.inc): 0x0430/0x0435 as found and after each 0x0432 bank write."""
    txt, exp, p30 = [], [], []
    rows = _xp_rows(cap, "XPBANK")
    for r in rows:
        d = r["kv"]
        a, b = _xp_bytes(d.get("p430", "")), _xp_bytes(d.get("p435", ""))
        p30.append((d.get("w432"), a))
        txt.append("%-4s w432=%s  0x0430 %s  0x0435 %s" % (r["tag"], d.get("w432", "--"), _xp_same(a),
                                                           _xp_same(b)))
    if rows:
        allv = [x for _, a in p30 for x in a]
        wr = [(int(w, 16), a) for w, a in p30 if w is not None]
        if len(set(allv)) == 1:
            k = "CONSTANT"
        elif wr and all(len(set(x & 1 for x in a)) == 1 and (a[0] & 1) == (w & 1) for w, a in wr):
            k = "FOLLOWS"
        else:
            k = "OTHER"
        txt.append("0x0430 against the 0x0432 writes: %s (reads %s)" % (k, _xp_same(allv)))
        exp.append(("XPBANK.p430", _xp_same(allv), "hex", rows[0]["line"], "X p430"))
        exp.append(("XPBANK.p430_vs_0432", k, "class", rows[0]["line"], "X B* w432 p430 bit 0"))
    return txt, exp


XP_MB_PH = (0x13, 0x53, 0x93, 0xD3)


def _mbph_kind(pre, post):
    if post[:4] == list(XP_MB_PH):
        if pre and pre[-1] in XP_MB_PH and XP_MB_PH[(XP_MB_PH.index(pre[-1]) + 1) % 4] == 0x13:
            return "EITHER"
        return "RESTART"
    if pre and pre[-1] in XP_MB_PH and post and post[0] == XP_MB_PH[(XP_MB_PH.index(pre[-1]) + 1) % 4]:
        return "CONTINUE"
    return "OTHER"


@analyser
def xpmbph(cap):
    """/XPMBPH (sec_mbph.inc): after k reads of 0x0413 index 00, does a 0x0411 write restart its
    13,53,93,D3 sequence (RESTART: post starts at 13) or not (CONTINUE: post goes on from pre)."""
    txt, exp, kinds = [], [], {"A": [], "S": []}
    first = {}
    for r in _xp_rows(cap, "XPMBPH"):
        d, tag = r["kv"], r["tag"]
        if tag == "AF":
            a = _xp_bytes(d.get("i411", ""))
            txt.append("AF  0x0411 as found %s" % _xp_same(a))
            exp.append(("XPMBPH.AF.i411", _xp_same(a), "hex", r["line"], "X AF i411"))
            continue
        m = re.match(r"K(\d)([AS])(\d)$", tag)
        if not m:
            continue
        k = _mbph_kind(_xp_bytes(d.get("pre", "")), _xp_bytes(d.get("post", "")))
        kinds[m.group(2)].append(k)
        first.setdefault(m.group(2), r["line"])
    for mode, what in (("A", "0x0411 <- 63, 00"), ("S", "0x0411 <- 00, 00 (the control)")):
        ks = [k for k in kinds[mode] if k != "EITHER"]
        if not kinds[mode]:
            continue
        v = ks[0] if ks and len(set(ks)) == 1 else "MIXED" if ks else "EITHER"
        txt.append("%s: %s (%s)" % (what, v, " ".join(kinds[mode])))
        exp.append(("XPMBPH.%s" % mode, v, "class", first[mode], "X K*%s* pre/post" % mode))
    return txt, exp


@analyser
def bootrd(cap):
    """/BOOTRD (sec_xuni.inc): the boot-sector probe's stash (bootprb.s): the -86 board's and the
    IDE's ports as the boot sector found them, R1-R3 the first passes, R4 the latest."""
    txt, exp = [], []
    for r in _xp_rows(cap, "BOOTRD"):
        d, tag = r["kv"], r["tag"]
        if tag in ("STASH", "NONE"):
            txt.append("%s n=%s" % (tag, d.get("n", "-")))
            exp.append(("BOOTRD.n", d.get("n", "NONE"), "hex", r["line"], "X STASH n"))
            continue
        vals = []
        for k in ("a460", "a466", "a468", "a46a", "p430", "p435", "p432", "f0", "a46a_w", "a46a_rb",
                  "a468_rb"):
            if k in d:
                v = _xp_same(_xp_bytes(d[k]))
                vals.append("%s=%s" % (k, v))
                exp.append(("BOOTRD.%s.%s" % (tag, k), v, "hex", r["line"], "X %s %s" % (tag, k)))
        txt.append("%s %s" % (tag, " ".join(vals)))
    return txt, exp


KBD_ANS = {0xFA: "ACK", 0xFC: "NAK", 0xFF: "none"}


@analyser
def kbdr(cap):
    """/KBDR (sec_kbdr.inc): the 0x9C typematic parameter's answers, and the held key's repeat:
    delay = the first break after the make, interval = the median spacing of later breaks (the
    PC-98 keyboard repeats a key as break + make pairs)."""
    txt, exp = [], []
    for r in _xp_rows(cap, "KBDR"):
        d, tag = r["kv"], r["tag"]
        base = "KBDR.%s" % tag
        ans = []
        for k in ("a9c", "ap"):
            b = int(d.get(k, "FF"), 16)
            ans.append("%s=%02X %s" % (k, b, KBD_ANS.get(b, "other")))
            exp.append(("%s.%s" % (base, k), "%02X" % b, "hex", r["line"], "X %s" % k))
        if "try" in d:
            ans.append("try=%s" % d["try"])
            exp.append(("%s.try" % base, d["try"], "count", r["line"], "X try"))
        n = int(d.get("n", "0"))
        b = _xp_bytes(d.get("b", ""))
        t = [int(x) for x in d.get("t", "").split(",")] if d.get("t") else []
        if len(b) != n or len(t) != n:
            raise ValueError("%s n=%d with %d bytes and %d times" % (tag, n, len(b), len(t)))
        rep = ""
        if n:
            mk = [i for i, x in enumerate(b) if x < 0x80]
            brk = [t[i] for i, x in enumerate(b) if x >= 0x80 and mk and i > mk[0]]
            if mk and brk:
                dl = (brk[0] - t[mk[0]]) * 1000.0 / ARTIC_HZ
                rep = " delay %.1f ms" % dl
                exp.append(("%s.delay_ms" % base, "%.1f" % dl, "ms", r["line"], "X t, first break"))
                if len(brk) >= 3:
                    iv = statistics.median(y - x for x, y in zip(brk, brk[1:])) * 1000.0 / ARTIC_HZ
                    rep += " interval %.1f ms (%d breaks)" % (iv, len(brk))
                    exp.append(("%s.interval_ms" % base, "%.1f" % iv, "ms", r["line"], "X t, break spacing"))
            else:
                rep = " no repeat"
        txt.append("%-4s %s n=%d%s" % (tag, " ".join(ans), n, rep or " no key"))
    return txt, exp


@analyser
def m640(cap):
    """/M640 (sec_m640.inc, XE10G): SENSE DRIVE STATUS through 0xC8/0xCA in the 640K mode after
    the 0xCC reset, and port 0xCC around it; uPD765A ST3: bit 5 RDY, bit 4 T0, bit 3 TS."""
    txt, exp = [], []
    stg = {"0": "done", "1": "opcode not taken", "2": "unit byte not taken", "3": "no result byte"}
    for r in _xp_rows(cap, "M640"):
        d, tag = r["kv"], r["tag"]
        base = "M640.%s" % tag
        line = "%-6s w=%s sis=%s" % (tag, d.get("w", "-"), d.get("sis", "-"))
        if "st3" in d:
            st3 = int(d["st3"], 16)
            line += " st3=%02X (%s) %s msr=%s cc=%s" % (
                st3, "-" if d.get("stage") != "0" else "RDY=%d T0=%d TS=%d" % (
                    (st3 >> 5) & 1, (st3 >> 4) & 1, (st3 >> 3) & 1),
                stg.get(d.get("stage"), d.get("stage")), d.get("msr", "-"), d.get("cc", "-"))
            exp.append((base + ".st3", "%02X" % st3, "hex", r["line"], "X st3"))
            exp.append((base + ".stage", d.get("stage", "-"), "class", r["line"], "X stage"))
            cc = d.get("cc", "-")
            exp.append((base + ".cc", cc.split(":")[0] if cc != "-" else "-", "hex", r["line"], "X cc first"))
        else:
            line += " msr=%s" % d.get("msr", "-")
        exp.append((base + ".sis", d.get("sis", "-"), "hex", r["line"], "X sis"))
        txt.append(line)
    return txt, exp


def _sched(cap, sec):
    """The XE10E recorded-audio schedules (sec_aude.inc): each X row is one tone or step in the
    line-out recording; the audio itself is judged from the WAV (tools/hwprobe/xe10t/xuni_audio.py).
    Here: the ARTIC schedule and the register read-backs a row takes (rb=)."""
    txt, exp = [], []
    for r in _xp_rows(cap, sec):
        d, tag = r["kv"], r["tag"]
        on, off = int(d["on"]), int(d["off"])
        line = "%-6s at %.3f s for %.1f ms (start %.1f us)" % (
            tag, int(d["t"]) / ARTIC_HZ, (off - on) * 1000.0 / ARTIC_HZ, on * 1e6 / ARTIC_HZ)
        if "rb" in d:
            line += " rb=%s" % d["rb"]
            exp.append(("%s.%s.rb" % (sec, tag), d["rb"], "hex", r["line"], "X rb"))
        if "empty" in d:
            line += " fifo wr=%s full=%s empty=%s" % (d.get("wr"), d.get("full"), d["empty"])
        txt.append(line)
    return txt, exp


@analyser
def onset(cap):
    """/ONSET (sec_aude.inc): the schedule; the onset delays are the WAV's."""
    return _sched(cap, "ONSET")


@analyser
def pstop(cap):
    """/PSTOP (sec_aude.inc): the schedule; rb = the written port read back (PDCST
    0xA468 after <- 00, PDCMU 0xA46A after <- 31)."""
    return _sched(cap, "PSTOP")


@analyser
def vstep(cap):
    """/VSTEP (sec_aude.inc): the schedule; rb = 0xA466 read back after each volume step."""
    return _sched(cap, "VSTEP")


@analyser
def hf1(cap):
    """/HF1 (sec_aude.inc): the schedule; the responses are the WAV's."""
    return _sched(cap, "HF1")


@analyser
def lf(cap):
    """/LF (sec_aude.inc): the schedule; the responses and the DC decay are the WAV's."""
    return _sched(cap, "LF")


def ir_verdict(late, spur, n):
    """The decision a set of race rows reads: the line's own vector after the poll took the request
    (late), the 8259A's spurious IR7 (spur), both, or neither."""
    if n == 0:
        return "NO-DATA"
    if late and spur:
        return "MIXED"
    if late:
        return "OWN-VECTOR"
    if spur:
        return "SPURIOUS"
    return "NO-RACE"


@analyser
def irace(cap):
    """/IRACE (sec_irace.inc): per family and K the events and how each ended - the poll alone, the
    own vector with the request still there (own) or already gone (late), a spurious 0x0F / 0x17 -
    the loop period, and the window that the race rate implies; then the verdict per line."""
    X = [r for r in cap.rows if r["sec"] == "IRACE" and r["kind"] == "X"]
    us = 1e6 / (ratio_of(cap) * ARTIC_HZ)
    txt, exp, fam = [], [], {}

    def n(d, k):
        v = d.get(k, "0")
        return int(v) if v.isdigit() else 0
    txt.append("%-9s %5s %5s %5s %5s %4s %4s %4s %4s %4s %7s %8s" % (
        "row", "ev", "poll", "own", "late", "s0f", "s17", "oth", "to", "left", "us/it", "window"))
    for r in X:
        d, tag = r["kv"], r["tag"]
        ev, own, late, s0f, s17 = (n(d, k) for k in ("ev", "own", "late", "s0f", "s17"))
        poll = ev - own - late - s0f - s17
        tp, ti = n(d, "tp"), n(d, "ti")
        per = tp * us / ti if ti else None
        race = late + s0f + s17
        win = "%.3f" % (race / ev * per) if (ev and per is not None and tag.startswith("WD")) else "-"
        txt.append("%-9s %5d %5d %5d %5d %4d %4d %4d %4d %4d %7s %8s%s" % (
            tag, ev, poll, own, late, s0f, s17, n(d, "oth") + n(d, "f0f") + n(d, "f17"), n(d, "to"),
            n(d, "left"), "%.3f" % per if per is not None else "-", win,
            "  bad=%d" % n(d, "bad") if n(d, "bad") else ""))
        exp.append(("IRACE.%s.ends" % tag, "%d/%d/%d/%d/%d" % (poll, own, late, s0f, s17), "count", r["line"],
                    "X ev-own-late-s0f-s17/own/late/s0f/s17"))
        f = tag.split("_")[0]
        a = fam.setdefault(f, {"ev": 0, "own": 0, "late": 0, "spur": 0, "oth": 0, "to": 0, "line": r["line"]})
        a["ev"] += ev
        a["own"] += own
        a["late"] += late
        a["spur"] += s0f + s17
        a["oth"] += n(d, "oth") + n(d, "f0f") + n(d, "f17") + n(d, "storm") + n(d, "multi")
        a["to"] += n(d, "to")
    ctl = {}
    for f, want in (("CTS", "own"), ("CTM", "own"), ("NIL", "none")):
        a = fam.get(f)
        if not a:
            continue
        ok = (a["late"] == 0 and a["spur"] == 0 and a["oth"] == 0 and
              (a["own"] == a["ev"] and a["to"] == 0 if want == "own" else a["own"] == 0 and a["ev"] == 0))
        ctl[f] = ok
        txt.append("%s control: %s" % (f, "OK" if ok else "HARNESS-SUSPECT"))
        exp.append(("IRACE.control.%s" % f, "OK" if ok else "HARNESS-SUSPECT", "class", a["line"], "control rows"))
    for f, what, c in (("WDS", "slave IRQ9 withdrawn by the 0x064E poll", "CTS"),
                       ("WDM", "master IR1 withdrawn by the 0x41 poll", "CTM"),
                       ("MKS", "slave IRQ9 masked by OUT 0Ah", "CTS"),
                       ("MKM", "master IR1 masked by OUT 02h", "CTM")):
        a = fam.get(f)
        if not a:
            continue
        v = ir_verdict(a["late"], a["spur"], a["ev"] if a["ev"] > a["to"] else 0)
        if v != "NO-DATA" and not (ctl.get(c, False) and ctl.get("NIL", False)):
            v = "CONTROL-FAILED"
        txt.append("%s (%s): %s - %d events, %d late own vector, %d spurious, %d timeouts" % (
            f, what, v, a["ev"], a["late"], a["spur"], a["to"]))
        exp.append(("IRACE.verdict.%s" % f, v, "class", a["line"], "ir_verdict"))
    return txt, exp


# ---------------------------------------------------------------- XE10S, kit 13 (sec_k13.inc)
EGCF_STATES = "ABCDEFG"


@analyser
def egcf(cap):
    """/EGCF (sec_k13.inc, todo/capture-pending/xe10-io-timing-egc.md): the even EGC file read's
    net time per state, which state moves it, the byte-write pairs and the dword writes."""
    R = [r for r in cap.rows if r["sec"] == "EGCF" and r["kind"] == "R" and "net_ns" in r]
    txt, exp, by = [], [], {}
    for r in R:
        m = re.match(r"R8_04A([02468ACE])([A-G])$", r["tag"])
        if m:
            by.setdefault(m.group(2), []).append((m.group(1), r["net_ns"], r["line"]))
        elif r["tag"] in ("KOOB_3", "KCGSEL") or r["tag"].startswith("W32_") or r["tag"].startswith("W8_005F"):
            exp.append(("EGCF.%s.ns" % r["tag"], "%.1f" % r["pit_ns"], "ns", r["line"], "R pit_ns per unit"))
            txt.append("%-10s %8.1f ns per unit (pit), net %8.1f" % (r["tag"], r["pit_ns"], r["net_ns"]))
    mean = {}
    for st in EGCF_STATES:
        v = by.get(st)
        if not v:
            continue
        mean[st] = sum(x[1] for x in v) / len(v)
        txt.append("state %s: even reads %s  mean %.1f ns" % (
            st, " ".join("4A%s=%.0f" % (p, ns) for p, ns, _ in v), mean[st]))
        exp.append(("EGCF.%s.even_ns" % st, "%.1f" % mean[st], "ns", v[0][2], "mean net of R8_04A0..AE"))
    if len(mean) >= 3:
        slow = {st for st, m in mean.items() if m > 7500.0}
        if not slow:
            v = "ALL-FAST"
        elif slow == set(mean):
            v = "ALL-SLOW"
        else:
            v = "SLOW-IN-" + "".join(sorted(slow))
        txt.append("verdict: %s (slow = above 7.5 us; the item reads A and B near 9 us, C at 6 as the 0x6A "
                   "bits deciding it, all 6 as the old session differing)" % v)
        exp.append(("EGCF.verdict", v, "class", R[0]["line"] if R else 0, "states above 7.5 us"))
    return txt, exp


@analyser
def p43b(cap):
    """/P43B (sec_k13.inc, todo/capture-pending/port-043b-bit3.md): how often 0x043B bit 3 reads
    clear with no write, and whether the rate follows the VSYNC bit or the PIT phase."""
    X = {r["tag"]: r for r in cap.rows if r["sec"] == "P43B" and r["kind"] == "X"}
    txt, exp = [], []
    raw = X.get("RAW")
    if raw:
        d = raw["kv"]
        n, clr = int(d.get("n", "0")), int(d.get("clr", "0"))
        txt.append("RAW: %d of %d reads with bit 3 clear (%.3f %%), %s changes, longest runs clear %s / set %s, "
                   "values %s" % (clr, n, 100.0 * clr / n if n else 0, d.get("chg"), d.get("run0"), d.get("run1"),
                                  d.get("v")))
        v = "NEVER-CLEAR" if clr == 0 else ("ALWAYS-CLEAR" if clr == n else "MOVES")
        exp.append(("P43B.RAW.class", v, "class", raw["line"], "clr against n"))
        exp.append(("P43B.RAW.clr", str(clr), "count", raw["line"], "reads with bit 3 clear of 65536"))
    vs = X.get("VS")
    if vs:
        d = vs["kv"]
        c0, n0, c1, n1 = (int(d.get(k, "0")) for k in ("c0", "n0", "c1", "n1"))
        r0 = c0 / n0 if n0 else 0.0
        r1 = c1 / n1 if n1 else 0.0
        octs = []
        for e in d.get("oct", "").split(","):
            if "/" in e:
                a, b = e.split("/")
                octs.append(int(a) / int(b) if int(b) else 0.0)
        txt.append("VS: clear rate %.4f outside VSYNC, %.4f in VSYNC; per PIT eighth %s" % (
            r0, r1, " ".join("%.3f" % x for x in octs)))
        hi, lo = max([r0, r1] + octs), min([r0, r1] + octs)
        ph = "PHASE" if hi > 0 and (lo == 0 or hi / max(lo, 1e-9) > 3.0) and (c0 + c1) >= 16 else "FLAT"
        exp.append(("P43B.VS.class", ph if (c0 + c1) else "NEVER-CLEAR", "class", vs["line"],
                    "max/min rate over sync state and PIT eighth > 3"))
    return txt, exp


def _k5_ints(v):
    return [int(x) for x in v.split(",") if x.strip().isdigit()] if v and v != "-" else []


@analyser
def pitx(cap):
    """/PITX (sec_k13.inc): PIT channel 0 at count 1 and 2, in BCD, a count rewritten while running,
    a double latch, and a control word written with IRQ0 pending."""
    X = [r for r in cap.rows if r["sec"] == "PITX" and r["kind"] == "X"]
    ratio = ratio_of(cap)
    txt, exp = [], []
    for r in X:
        d, tag = r["kv"], r["tag"]
        oc, wr = _k5_ints(d.get("oc")), _k5_ints(d.get("wr"))
        if tag in ("PM3C1", "PM3L1", "PM2C1", "PM3C2", "PBCD", "PRL3L", "PRL3H"):
            half = [(b - a) * ratio for a, b in zip(oc, oc[1:])]
            per = [(b - a) * ratio for a, b in zip(wr, wr[1:])]
            txt.append("%-6s st=%s OUT intervals %s PIT counts; reload intervals %s" % (
                tag, d.get("st", "-"), ",".join("%.0f" % x for x in half) or "-",
                ",".join("%.0f" % x for x in per) or "-"))
            if half:
                exp.append(("PITX.%s.out_counts" % tag, "%.0f" % (sum(half) / len(half)), "counts", r["line"],
                            "mean OUT interval, ARTIC ticks x ratio"))
            if per:
                exp.append(("PITX.%s.reload_counts" % tag, "%.0f" % (sum(per) / len(per)), "counts", r["line"],
                            "mean count-reload interval"))
            if tag == "PBCD" and per:
                m = sum(per) / len(per)
                v = "BCD" if abs(m - 1000) < 150 else ("BINARY" if abs(m - 4096) < 400 else "OTHER")
                exp.append(("PITX.PBCD.class", v, "class", r["line"], "1000 counts BCD, 4096 binary"))
                txt.append("PBCD: %s" % v)
        elif tag == "PRL0":
            v = "STOPPED" if d.get("c1") == d.get("c2") else "COUNTING"
            txt.append("PRL0: c1=%s c2=%s st=%s c3=%s st2=%s: the low byte alone %s the count" % (
                d.get("c1"), d.get("c2"), d.get("st"), d.get("c3"), d.get("st2"),
                "stops" if v == "STOPPED" else "does not stop"))
            exp.append(("PITX.PRL0.class", v, "class", r["line"], "c1 == c2"))
        elif tag == "PLAT":
            v1 = d.get("v1", "")
            txt.append("PLAT: after two latches v1=%s (read order), a fresh latch v2=%s; status s1=%s s2=%s" % (
                v1, d.get("v2"), d.get("s1"), d.get("s2")))
            exp.append(("PITX.PLAT.raw", "%s/%s/%s/%s" % (v1, d.get("v2"), d.get("s1"), d.get("s2")), "hex",
                        r["line"], "v1/v2/s1/s2"))
        elif tag == "IRQ0CW":
            ks = ("pre", "a", "b", "c", "dpre", "d")
            txt.append("IRQ0CW: " + " ".join("%s=%s" % (k, d.get(k)) for k in ks) +
                       " (a = IRR bit 0 after 0x77 <- 30, d after 0x77 <- 36 with OUT high)")
            exp.append(("PITX.IRQ0CW", "/".join(d.get(k, "-") for k in ks), "hex", r["line"], "pre/a/b/c/dpre/d"))
    return txt, exp


@analyser
def pecho(cap):
    """/PECHO (sec_k13.inc): what each port reads back after a write, and the 8255 mode word."""
    X = [r for r in cap.rows if r["sec"] == "PECHO" and r["kind"] == "X"]
    txt, exp = [], []
    for r in X:
        d, tag = r["kv"], r["tag"]
        if tag == "M37":
            v = "PORTC-RESET" if d.get("c1") != d.get("c0") else "PORTC-KEPT"
            txt.append("M37: port C %s before, %s after 0x37 <- 92, %s after the bits were put back: %s" % (
                d.get("c0"), d.get("c1"), d.get("c2"), v))
            exp.append(("PECHO.M37", "%s/%s/%s" % (d.get("c0"), d.get("c1"), d.get("c2")), "hex", r["line"],
                        "c0/c1/c2"))
            continue
        pairs = [(k[1:], v) for k, v in d.items() if k.startswith("w") and len(k) == 3]
        keep = 0
        for w, got in pairs:
            keep |= int(w, 16) ^ int(got, 16) if got != "-" else 0
        cls = "ECHO" if keep == 0 else "DIFFERS-%02X" % keep
        txt.append("%s: as found %s, %s, back %s: %s" % (
            tag, d.get("af"), " ".join("%s->%s" % p for p in pairs), d.get("back"), cls))
        exp.append(("PECHO.%s" % tag, ",".join(g for _, g in pairs), "hex", r["line"], "read after each write"))
    return txt, exp


@analyser
def klamp(cap):
    """/KLAMP (sec_k13.inc): the 0x9D 60 query's answer
    after each lamp setting."""
    X = [r for r in cap.rows if r["sec"] == "KLAMP" and r["kind"] == "X" and r["tag"].startswith("L")]
    txt, exp, last = [], [], None
    for r in X:
        tag, b = r["tag"], r["kv"].get("b", "")
        if tag == "L60":
            if last is not None:
                txt.append("9D %s -> query %s" % (last, b))
                exp.append(("KLAMP.%s.query" % last, b, "hex", r["line"], "0x9D 60 answer after 0x9D %s" % last))
            else:
                txt.append("as found: query %s" % b)
                exp.append(("KLAMP.asfound.query", b, "hex", r["line"], "0x9D 60 answer"))
            last = None
        else:
            last = tag[1:]
    return txt, exp


# /VCODE's code legs (sec_vcode.inc): the first call's value, the new bytes' value.
VCODE_LEGS = {"SMC": ("11", "22"), "PAGE": ("11", "22"), "GDC": ("33", "44"), "FANR": ("55", "66"),
              "FANE": ("99", "AA"), "PEGC": ("77", "88")}


def vcode_tcr():
    """/VCODE TCR: planes B = i*11, R = i^5A, G = F0-i, tiles 33 5A E0, E disabled (0x7C = 88).
    A compare bit is 1 where every enabled plane equals its tile; the RMW store then makes all
    planes equal the tiles, so the re-read is FF."""
    c = []
    for i in range(16):
        b, r, g = (i * 0x11) & 0xFF, i ^ 0x5A, (0xF0 - i) & 0xFF
        c.append(~((b ^ 0x33) | (r ^ 0x5A) | (g ^ 0xE0)) & 0xFF)
    return "".join("%02X" % x for x in c), "FF" * 16


@analyser
def vcode(cap):
    """/VCODE (sec_vcode.inc, closed item vram-code): whether code in a graphics
    window runs the bytes changed behind the CPU, the TCR loop's results, and the cost of code and
    string operations in the windows (PIT counts net of the control, in us)."""
    rows = [r for r in cap.rows if r["sec"] == "VCODE"]
    X = {r["tag"]: r for r in rows if r["kind"] == "X"}
    T = {r["tag"]: r for r in rows if r["kind"] == "T"}
    pit_mhz = ARTIC_HZ * NOM_RATIO / 1e6
    txt, exp = [], []
    gdcw = X["GDCW"]["kv"].get("w", "").upper() if "GDCW" in X else ""
    for tag, (a0, b1) in VCODE_LEGS.items():
        if tag not in X:
            continue
        d, ln = X[tag]["kv"], X[tag]["line"]
        a, b = d.get("a", "").upper(), d.get("b", "").upper()
        if tag == "GDC" and gdcw == "33B0":
            v = "NOT-PAINTED"
        elif a != a0:
            v = "FIRST-CALL-%s" % a
        else:
            v = "NEW" if b == b1 else ("STALE" if b == a else "OTHER-%s" % b)
        txt.append("%s: first call %s, second %s (new bytes give %s): %s" % (tag, a, b, b1, v))
        exp.append(("VCODE.%s" % tag, v, "class", ln, "NEW: the second call ran the changed bytes"))
    if gdcw:
        exp.append(("VCODE.GDCW", gdcw, "hex", X["GDCW"]["line"], "plane B word 0 after the GDC WRITE"))
    if "TCR" in X:
        c_want, r_want = vcode_tcr()
        d = X["TCR"]["kv"]
        c, r = d.get("c", "").upper(), d.get("r", "").upper()
        v = "MATCH" if (c, r) == (c_want, r_want) else "DIFFERS"
        txt.append("TCR: compares %s, re-read %s: %s" % (c, r, v))
        exp.append(("VCODE.TCR", v, "class", X["TCR"]["line"], "compare bytes and re-read against the GRCG rule"))
        exp.append(("VCODE.TCR.c", c, "hex", X["TCR"]["line"], "compare bytes"))
    if "STR" in X:
        d = X["STR"]["kv"]
        exp.append(("VCODE.STR", "%s/%s" % (d.get("cx"), d.get("fl")), "hex", X["STR"]["line"],
                    "CX/flags after CMPSW_A8"))
    us = {}
    for tag, r in T.items():
        f = r["fields"]
        if "pit" not in f or "ctl_pit" not in f:
            continue
        us[tag] = (f["pit"][0] - f["ctl_pit"][2]) / pit_mhz
        exp.append(("VCODE.%s.us" % tag, "%.1f" % us[tag], "us", r["line"],
                    "fastest trial net of the slowest control, PIT 2.4576 MHz"))
    for kind in ("K7", "L0", "L16", "L48"):
        ram = us.get("%s_RAM" % kind)
        cells = []
        for w in ("A8", "B0", "B8", "E0", "P256"):
            t = us.get("%s_%s" % (kind, w))
            if t is None:
                continue
            cells.append("%s %.1f" % (w, t))
            if ram:
                exp.append(("VCODE.%s_%s.x_ram" % (kind, w), "%.1f" % (t / ram), "ratio",
                            T["%s_%s" % (kind, w)]["line"], "against %s_RAM" % kind))
        if ram is not None or cells:
            txt.append("%s us: RAM %s, %s" % (kind, "%.1f" % ram if ram is not None else "-", ", ".join(cells)))
    for tag in ("TCRL", "MOVSW_A8", "MOVSW_RAM", "CMPSW_A8", "CMPSW_RAM"):
        if tag in us:
            txt.append("%s: %.1f us" % (tag, us[tag]))
    return txt, exp


SECTION_ANALYSERS = (
    ("OPNA2", opna2), ("OPNA3", opna3), ("AUDIT", audit), ("FDC2", fdc2), ("OPNA4", opna4),
    ("AUDIT2", audit2), ("MISAL", misal), ("MISAL2", misal2), ("RDLAT", rdlat), ("PKAB", pkab),
    ("CELLS", cells), ("K3M", k3m), ("OPNIRQ", opnirq), ("GVST", gvst), ("RAST2", rast2),
    ("IDEKI", ideki), ("GDCRUN", gdcrun), ("PEGCR", pegcr), ("KBDK", kbdk), ("DMAK", dmak),
    ("MPU2", mpu2), ("XP45F", xp45f), ("XP63E", xp63e), ("XPIDE", xpide), ("XPMB", xpmb),
    ("XPMBS", xpmbs), ("XPCB", xpcb), ("XPCBS", xpcbs), ("XPBANK", xpbank), ("XPMBPH", xpmbph),
    ("BOOTRD", bootrd), ("KBDR", kbdr), ("M640", m640), ("ONSET", onset), ("PSTOP", pstop),
    ("VSTEP", vstep), ("HF1", hf1), ("LF", lf), ("IRACE", irace), ("EGCF", egcf), ("P43B", p43b),
    ("PITX", pitx), ("PECHO", pecho), ("KLAMP", klamp), ("VCODE", vcode),
)


def report(cap, out=None):
    out = out or sys.stdout
    w = out.write
    h = cap.header or {}
    w("== %s: XE10T v%s sha=%s args=%s tag=%s\n" % (cap.name, h.get("ver", "?"), h.get("sha", "?"),
                                                   h.get("args", "?"), h.get("tag", "?")))
    c = cap.cal
    if c:
        w("-- CAL: ratio=%s pit/artic (nominal 8.000)  pit_mod=%s  pitedge_mod=%s  "
          "vsync=%s ticks/frame (%s Hz)  tsc=%s MHz  verdict=%s why=%s strap0501=%s\n" % (
              "%.4f" % c["ratio"] if "ratio" in c else "-", c.get("pit_mod", "-"),
              "%.1f" % c["pitedge_mod"] if "pitedge_mod" in c else "-",
              "%.2f" % c["vsync_ticks"] if "vsync_ticks" in c else "-",
              "%.3f" % c["vsync_hz"] if "vsync_hz" in c else "-",
              "%.2f" % c["tsc_mhz"] if "tsc_mhz" in c else "-",
              c.get("verdict", "-"), c.get("why", "-"), c.get("strap0501", "-")))
    win = getattr(cap, "window", None)
    w("-- WINDOW: O = %s PIT counts outside the n units (%s)\n" % (
        ("%.1f" % win["pit"], win["how"]) if win else ("-", "no empty or single-instruction case")))
    for s in cap.sections:
        w("-- %s%s%s\n" % (s["name"], " (pass %d)" % (s["pass"] + 1) if s.get("pass") else "",
                           "" if s["closed"] else "  ** TRUNCATED (no END) **"))
        if s.get("pass"):
            continue
        rs = [r for r in cap.rows if r["section"] is s]
        if any(r["kind"] == "R" for r in rs):
            w("   %-14s %4s %6s %10s %10s %10s %10s %10s  %s\n" %
              ("tag", "nop", "n", "gross_ns", "ctl_ns", "net_ns", "pit_ns", "pit_o_ns", "flags"))
        for r in rs:
            k = r["kind"]
            if k == "R":
                w("   %-14s %4d %6d %10.1f %10.1f %10s %10.1f %10s  %s\n" % (
                    r["tag"], r["nop"], r["n"], r["gross_ns"], r["ctl_ns"],
                    "%.1f" % r["net_ns"] if "net_ns" in r else "-", r["pit_ns"],
                    "%.1f" % r["pit_o_ns"] if "pit_o_ns" in r else "-",
                    ",".join(r["flags"])))
            elif k == "T":
                w("   T %-12s %s %s\n" % (r["tag"], " ".join(fmt_t(cap, n, v) for n, v in
                                                            r["fields"].items()),
                                         ",".join(r["flags"])))
            elif k in ("P", "X"):
                w("   %s %-12s %s\n" % (k, r["tag"], " ".join("%s=%s" % i for i in r["kv"].items())))
            else:
                w("   %s\n" % r["text"])
        for nm, fn in SECTION_ANALYSERS:
            if s["name"] == nm:
                for t in fn(cap)[0]:
                    w("   %s %s\n" % (nm, t))
        for (sec, tag), res in cap.sweeps.items():
            if sec == s["name"]:
                w("   SWEEP %-10s period %s%.1f ns  shell %.1f ns  issue %s ns  knee nop=%s  "
                  "resid %.3f %s\n" % (
                    tag, res["bound"], res["period"], res["shell"],
                    "-" if res["issue"] is None else "%.1f" % res["issue"], res["knee"],
                    res["residual"], res["flag"]))
    sp = rep_spread(cap)[0]
    if sp:
        w("-- REP: the spread of every row across the /REP passes\n")
        for t in sp:
            w("   %s\n" % t)
    ras = raster_rows(cap)
    if ras:
        w("-- RASTER (visual: compare these with the photograph / capture of each phase)\n")
        for x in ras:
            if not x["frames"]:
                w("   %-8s no frames (VSYNC timeouts=%d)\n" % (x["tag"], x["to"]))
                continue
            w("   %-8s frames=%d at %.1f lines after VSYNC (display line ~%.0f, jitter %.1f "
              "lines) burst %.1f us = %.1f lines%s\n" % (
                  x["tag"], x["frames"], x["at_lines"], x["display_line"], x["jitter_lines"],
                  x["burst_us"], x["band_lines"],
                  "  one out = %.0f ns = %.1f dots" % (x["ns_per_out"], x["dots_per_out"])
                  if "ns_per_out" in x else ""))
            w("            look for: %s\n" % RASTER_LOOK.get(x["tag"], "-"))
    w("-- flags (%d):\n" % len(cap.flags))
    for no, code, det in cap.flags:
        w("   line %d %s %s\n" % (no, code, det))


def expect_lines(cap):
    src = cap.name.replace("\\", "/").rsplit("/", 1)[-1]
    out, seen = [], set()

    def add(name, val, unit, line, method):
        if name in seen:
            return
        seen.add(name)
        trust = " trust=untrusted" if cap.untrusted else ""
        out.append("%s %s %s source=%s:%d method=%s%s" % (name, val, unit, src, line, method, trust))

    c = cap.cal
    if "ratio" in c:
        add("CAL.pit_per_artic", "%.5f" % c["ratio"], "ratio", c.get("ratio_line", 0), "median")
    if num(c.get("pit_mod")):
        add("CAL.pit_mod", c["pit_mod"], "counts", c.get("info_line", 0), "median")
    if "vsync_ticks" in c:
        add("CAL.vsync_ticks", "%.2f" % c["vsync_ticks"], "ticks", c["vsync_line"], "period")
        add("CAL.vsync_hz", "%.4f" % c["vsync_hz"], "Hz", c["vsync_line"], "period")
    if "tsc_mhz" in c:
        add("CAL.tsc_mhz", "%.3f" % c["tsc_mhz"], "MHz", c.get("info_line", 0), "median")
    win = getattr(cap, "window", None)
    if win:
        add("CAL.window_pit", "%.1f" % win["pit"], "counts", win["line"], "median")
    for x in raster_rows(cap):
        if not x["frames"]:
            continue
        base = "RASTER.%s" % x["tag"]
        add(base + ".display_line", "%.1f" % x["display_line"], "line", x["line"], "mean")
        add(base + ".burst_us", "%.2f" % x["burst_us"], "us", x["line"], "mean")
        if "ns_per_out" in x:
            add(base + ".ns_per_out", "%.1f" % x["ns_per_out"], "ns", x["line"], "mean")
            add(base + ".dots_per_out", "%.2f" % x["dots_per_out"], "dots", x["line"], "mean")
    for r in cap.rows:
        base = "%s.%s" % (r["sec"], r["tag"])
        if r["kind"] == "R" and not r.get("refused"):
            sw = cap.sweeps.get((r["sec"], r["tag"]))
            if r["nop"] == 0:
                add(base + ".gross_ns", "%.1f" % r["gross_ns"], "ns", r["line"], "gross")
                if "pit_o_ns" in r:
                    add(base + ".pit_o_ns", "%.1f" % r["pit_o_ns"], "ns", r["line"], "pit less window O")
                if not sw:
                    add(base + ".net_ns", "%.1f" % r["net_ns"], "ns", r["line"], "net")
            if sw and r["line"] == sw["line"]:
                if sw["flag"] not in ("NO-PLATEAU", "PLATEAU-NOT-FLAT"):
                    add(base + ".period_ns", "%.1f" % sw["period"], "ns", r["line"], "period")
                elif sw["flag"] == "NO-PLATEAU":
                    add(base + ".period_max_ns", "%.1f" % sw["period"], "ns", r["line"], "period")
                add(base + ".shell_ns", "%.1f" % sw["shell"], "ns", r["line"], "knee")
                if sw["issue"] is not None:
                    add(base + ".issue_ns", "%.1f" % sw["issue"], "ns", r["line"], "knee")
                if sw["knee"] is not None:
                    add(base + ".knee_nop", sw["knee"], "nops", r["line"], "knee")
        elif r["kind"] == "T":
            for fname, v in r["fields"].items():
                add("%s.%s_med" % (base, fname), v[1], fname.rsplit("_", 1)[-1] if "_" in fname
                    else "count", r["line"], "median")
    for _, fn in SECTION_ANALYSERS:
        for e in fn(cap)[1]:
            add(*e)
    for e in rep_spread(cap)[1]:
        add(*e)
    return out


def row_values(cap):
    """(key) -> (value, label) for side-by-side."""
    vals = {}
    for r in cap.rows:
        if r["kind"] == "R" and not r.get("refused"):
            key = "%s.%s.nop%d" % (r["sec"], r["tag"], r["nop"])
            vals[key + ".gross_ns"] = r["gross_ns"]
            if "net_ns" in r and (r["sec"], r["tag"]) not in cap.sweeps:
                vals[key + ".net_ns"] = r["net_ns"]
        elif r["kind"] == "T":
            for f, v in r["fields"].items():
                vals["%s.%s.%s_med" % (r["sec"], r["tag"], f)] = v[1]
    for (sec, tag), sw in cap.sweeps.items():
        vals["%s.%s.period_ns" % (sec, tag)] = sw["period"]
    for k in ("ratio", "vsync_ticks", "tsc_mhz"):
        if k in cap.cal:
            vals["CAL." + k] = cap.cal[k]
    return vals


def compare(a, b, band, force, out=None):
    out = out or sys.stdout
    ha, hb = a.header or {}, b.header or {}
    for f in ("sha", "args"):
        if ha.get(f) != hb.get(f) and not force:
            out.write("REFUSED: %s differs (%r vs %r); the two captures are not the same binary "
                      "and run (--force to override)\n" % (f, ha.get(f), hb.get(f)))
            return 2
    va, vb = row_values(a), row_values(b)
    out.write("%-44s %12s %12s %8s\n" % ("quantity", a.name[-12:], b.name[-12:], "B/A"))
    marked = 0
    for k in list(va) + [k for k in vb if k not in va]:
        x, y = va.get(k), vb.get(k)
        if x is None or y is None:
            out.write("%-44s %12s %12s %8s\n" % (k, "-" if x is None else "%.1f" % x,
                                                 "-" if y is None else "%.1f" % y, "-"))
            continue
        r = y / x if x else float("inf")
        m = "*" if abs(r - 1) * 100 > band else ""
        marked += bool(m)
        out.write("%-44s %12.1f %12.1f %8.3f %s\n" % (k, x, y, r, m))
    out.write("%d quantities outside +-%g%%\n" % (marked, band))
    fdc2_compare(a, b, out)
    x_compare(a, b, "AUDIT2", out)
    x_compare(a, b, "OPNIRQ", out)
    x_compare(a, b, "GVST", out)
    x_compare(a, b, "RAST2", out)
    for nm, fn in (("GVST", gvst), ("RAST2", rast2)):
        ta, tb = fn(a)[0], fn(b)[0]
        for x, y in zip(ta, tb):
            out.write("%s A %s\n%s B %s%s\n" % (nm, x, nm, y, "" if x == y else "  *"))
    for t in opna4(a)[0] + opna4(b)[0]:
        out.write("OPNA4 %s\n" % t)
    ia, ib = dict((e[0], e[1]) for e in ideki(a)[1]), dict((e[0], e[1]) for e in ideki(b)[1])
    for k in list(ia) + [k for k in ib if k not in ia]:
        x, y = ia.get(k, "-"), ib.get(k, "-")
        out.write("IDEKI %-40s %10s %10s%s\n" % (k, x, y, "" if str(x) == str(y) else "  *"))
    ma, mb = misal(a), misal(b)
    m2a, m2b = misal2(a), misal2(b)
    rda, rdb = rdlat(a), rdlat(b)
    ma, mb = (ma[0], ma[1] + m2a[1] + rda[1]), (mb[0], mb[1] + m2b[1] + rdb[1])
    if ma[1] or mb[1]:
        ea, eb = dict((e[0], e[1]) for e in ma[1]), dict((e[0], e[1]) for e in mb[1])
        out.write("MISAL %-40s %10s %10s\n" % ("quantity", "A", "B"))
        for k in list(ea) + [k for k in eb if k not in ea]:
            out.write("MISAL %-40s %10s %10s\n" % (k, ea.get(k, "-"), eb.get(k, "-")))
    return 0


def synth(sections, sha="0123456789abcdef", crc="DEADBEEF", imgcrc=None, args="/ALL",
          bad_sum=None, bad_done=False, done=True):
    """Build a capture with correct CRCs. sections: [(name, [body lines])]."""
    out = b"XE10T v1 sha=%s crc=%s imgcrc=%s size=30000 build=selftest args=%s tag=-\r\n" % (
        sha.encode(), crc.encode(), (imgcrc or crc).encode(), args.encode())
    for name, body in sections:
        b = "".join(l + "\r\n" for l in body).encode()
        rows = sum(1 for l in body if l.split(" ", 1)[0] in MEAS)
        s = crc16(b) ^ (1 if bad_sum == name else 0)
        out += b"BEGIN:%s\r\n" % name.encode() + b + b"END:%s rows=%d sum=%04X\r\n" % (
            name.encode(), rows, s)
    if done:
        out += b"XE10T DONE sections=%d sum=%08X\r\n" % (
            len(sections), crc32(out) ^ (1 if bad_done else 0))
    return out


def rrow(sec, tag, n, nop, gross_ns, ctl_ns, shell="1A2B", bshell=None, cal_ratio=8.0, mod=24576):
    a = round(gross_ns * n / TICK_NS)
    c = round(ctl_ns * n / TICK_NS)
    p, cp = round(a * cal_ratio) % mod, round(c * cal_ratio) % mod
    return ("R %s %s unit=w n=%d nop=%d rep=5 art=%d/%d/%d pit=%d/%d/%d ctl_art=%d/%d/%d "
            "ctl_pit=%d/%d/%d shell=%s bshell=%s" % (sec, tag, n, nop, a, a, a, p, p, p, c, c, c,
                                                    cp, cp, cp, shell, bshell or shell))


CAL_OK = ["I CAL pit_order=0 strap0501=48 pit_mod=24576 ratio_x1000=8000 vsync_x10=54450 "
          "tsc_khz=- verdict=OK why=-",
          "P CAL PITWIN i=0 art=2500 pit=20000", "P CAL PITWIN i=1 art=2600 pit=20800",
          "P CAL PITEDGE edges=40 art=122880 vmax=24575 vmin=0",
          "P CAL VSYNC edges=60 art=326700 pit=2613600 tsc=-"]


def sweep_rows(tag, period, shell0, per_nop, n=8192, issue=0.0):
    return [rrow("GVRAM", tag, n, k, max(period, shell0 + per_nop * k + issue), shell0 + per_nop * k)
            for k in (0, 2, 4, 8, 16, 32)]


def codes(cap):
    return {f[1] for f in cap.flags}


def selftest():
    fails = []

    def check(name, cond):
        print("  %-48s %s" % (name, "ok" if cond else "FAIL"))
        if not cond:
            fails.append(name)

    gv = sweep_rows("W16SEQ", 290.0, 100.0, 10.0)
    io = [rrow("IO", "R0060", 1024, 0, 900.0, 80.0)]
    tl = ["T OPNA BUSY_FM trials=32 busy_pit=50/60/70 polls=5/6/7", "I OPNA vec60=0000:0000",
          "RESTORE OPNA reg30 was=- now=- kind=default OK"]
    base = [("ID", ["I ID cpuid=no"]), ("CAL", CAL_OK), ("GVRAM", gv), ("IO", io), ("OPNA", tl)]
    clean = synth(base)
    cap = parse(clean, "CLEAN.TXT")
    check("clean capture: no flags", cap.flags == [])
    sw = cap.sweeps.get(("GVRAM", "W16SEQ"))
    check("sweep period 290 ns within 1%", sw is not None and abs(sw["period"] - 290) / 290 < 0.01)
    check("sweep shell 100 ns within 1%", sw is not None and abs(sw["shell"] - 100) / 100 < 0.01)
    check("sweep knee at nop=32", sw is not None and sw["knee"] == 32)
    io_r = [r for r in cap.rows if r["kind"] == "R" and r["sec"] == "IO"][0]
    check("net = gross - control (820 ns)", abs(io_r["net_ns"] - 820) < 5)
    check("CAL ratio 8.000 from PITWIN", abs(cap.cal["ratio"] - 8.0) < 1e-9)
    check("CAL vsync 5445 ticks", abs(cap.cal["vsync_ticks"] - 5445) < 0.01)
    exp = expect_lines(cap)
    check("expect: GVRAM.W16SEQ.period_ns emitted",
          any(l.startswith("GVRAM.W16SEQ.period_ns 2") for l in exp))
    check("expect: OPNA.BUSY_FM.busy_pit_med 60",
          any(l.startswith("OPNA.BUSY_FM.busy_pit_med 60 ") for l in exp))
    check("expect: no net for a swept (posted) row",
          not any(l.startswith("GVRAM.W16SEQ.net_ns") for l in exp) and
          any(l.startswith("IO.R0060.net_ns 82") for l in exp))
    check("expect: source line cited", all(":%d " % 0 not in l for l in exp if "GVRAM" in l))

    rw = synth([("CAL", CAL_OK), ("IO", ["ROW IO R8_0060 port=0060"] + io +
                                  ["ROW IO R8_04A1 port=04A1"])])
    check("ROW lines: no flags, not counted", parse(rw).flags == [])
    cutr = rw.index(b"ROW IO R8_04A1") + len(b"ROW IO R8_04A1 port=04A1\r\n")
    tr = parse(rw[:cutr], "HANG.TXT")
    check("truncation names the last ROW (R8_04A1)",
          any(f[1] == "TRUNCATED" and "R8_04A1" in f[2] for f in tr.flags))
    cut = clean.index(b"BEGIN:IO") + 40
    t = parse(clean[:cut] + b"\x1a\x00\x00", "TRUNC.TXT")
    check("truncation reported at IO", any(f[1] == "TRUNCATED" and "IO" in f[2] for f in t.flags)
          and "DONE-MISSING" in codes(t))
    check("truncated capture keeps earlier sections", any(s["name"] == "GVRAM" and s["closed"]
                                                           for s in t.sections))
    check("bad section sum flagged", "SUM-BAD" in codes(parse(synth(base, bad_sum="GVRAM"))))
    check("bad DONE crc flagged", "DONE-BAD" in codes(parse(synth(base, bad_done=True))))
    check("LF-converted capture still verifies",
          parse(clean.replace(b"\r\n", b"\n")).flags == [])
    cm = parse(synth([("IO", [rrow("IO", "R0062", 1024, 0, 900, 80, shell="1111",
                                    bshell="2222")])]))
    check("CONTROL-MISMATCH refused", "CONTROL-MISMATCH" in codes(cm) and
          all(r.get("refused") for r in cm.rows if r["kind"] == "R"))
    np_ = parse(synth([("CAL", CAL_OK), ("GVRAM", sweep_rows("HIDDEN", 50.0, 100.0, 10.0))]))
    check("NO-PLATEAU flagged", "NO-PLATEAU" in codes(np_))
    kn = parse(synth([("CAL", CAL_OK), ("GVRAM", sweep_rows("SLOW", 1000.0, 100.0, 10.0))]))
    check("KNEE-NOT-FOUND flagged", "KNEE-NOT-FOUND" in codes(kn))
    ic = parse(synth([("CAL", CAL_OK), ("GVRAM", sweep_rows("ISSUE", 145.8, 20.7, 11.1, issue=33.4))]))
    isw = ic.sweeps.get(("GVRAM", "ISSUE"))
    check("issue cost: period 145.8 ns, knee nop=8, no flag",
          isw is not None and abs(isw["period"] - 145.8) < 0.5 and isw["knee"] == 8
          and abs(isw["issue"] - 33.4) < 0.5 and not codes(ic))
    bl = parse(synth([("CAL", CAL_OK), ("GVRAM", sweep_rows("BLOCK", 0.0, 20.0, 11.0, issue=130.0))]))
    check("blocking access (constant excess): NO-PLATEAU", "NO-PLATEAU" in codes(bl))
    sl = parse(synth([("CAL", CAL_OK), ("GVRAM", [rrow("GVRAM", "SLOPE", 4096, k, c + e, c)
                       for k, c, e in ((0, 22.3, 39.7), (2, 44.5, 40.5), (4, 66.8, 40.5),
                                       (8, 110.5, 38.1), (16, 199.5, 33.4), (32, 377.5, 33.4))])]))
    check("excess wobble above the issue line: PLATEAU-NOT-FLAT", "PLATEAU-NOT-FLAT" in codes(sl))
    other = parse(synth(base, sha="fedcba9876543210"))
    import io as _io
    sink = _io.StringIO()
    check("side by side refuses different sha", compare(cap, other, 10, False, sink) == 2)
    check("side by side runs on same sha", compare(cap, parse(synth(base)), 10, False, sink) == 0)
    cf = [l.replace("verdict=OK why=-", "verdict=FAIL why=ratio") for l in CAL_OK]
    cfc = parse(synth([("CAL", cf), ("GVRAM", gv)]))
    check("CAL FAIL marks rows untrusted", "CAL-FAIL" in codes(cfc) and
          all("UNTRUSTED" in r["flags"] for r in cfc.rows if r["kind"] == "R"))
    pm = [l if not l.startswith("P CAL VSYNC") else
          "P CAL VSYNC edges=64 art=%d pit=0 tsc=-" % round(63.2 * 5445) for l in CAL_OK]
    check("phase-misaligned VSYNC flagged", "PHASE-MISALIGNED" in codes(parse(synth([("CAL", pm)]))))
    two = CAL_OK + ["P CAL VSYNC edges=60 art=%d pit=0 tsc=-" % round(60 * 5445 * 1.01)]
    check("VSYNC row 1% off its sibling flagged", "PHASE-MISALIGNED" in codes(parse(synth([("CAL", two)]))))
    vb = [l if not l.startswith("P CAL VSYNC") else l.replace("pit=2613600", "pit=%d" % (
        (2613600 & 0xFFFF0000) | 0x8627)) for l in CAL_OK]
    vbc = parse(synth([("CAL", vb)]))
    check("VSYNC pit= with an address in its low word: VSYNC-PIT-INVALID, not an error",
          "VSYNC-PIT-INVALID" in codes(vbc) and not vbc.errors() and
          "VSYNC-PIT-INVALID" not in codes(parse(synth([("CAL", CAL_OK)]))))
    sf = parse(synth([("CAL", CAL_OK), ("SELFTEST", ["SELF CRC16 OK", "SELF GEN FAIL"])]))
    check("a SELF ... FAIL line is an error (exit 1)", any(f[1] == "SELF-FAIL" for f in sf.errors()))
    wo = ["R GVRAM W16 unit=w n=8192 nop=0 rep=5 art=359/359/359 pit=2871/2871/2871 ctl_art=60/60/60 "
          "ctl_pit=480/480/480 shell=1A2B bshell=1A2B",
          "R GVRAM LODSW unit=w n=8192 nop=0 rep=5 art=755/755/755 pit=6040/6040/6040 ctl_art=2/2/2 "
          "ctl_pit=12/12/12 shell=1A2B bshell=1A2B"]
    woc = parse(synth([("CAL", CAL_OK), ("GVRAM", wo)]))
    w16 = next(r for r in woc.rows if r["tag"] == "W16")
    check("window O from the single-instruction case's control (12 counts); W16 pit_o_ns 4847 ns / 8192",
          woc.window and woc.window["pit"] == 12 and abs(w16["pit_o_ns"] - 2859 * 1e9 / 2457600 / 8192) < 0.01)
    ww = ["R CAL WINDOW unit=- n=1 nop=0 rep=5 art=1/1/2 pit=11/11/12 ctl_art=1/1/2 ctl_pit=11/11/12 "
          "shell=1A2B bshell=1A2B"]
    wwc = parse(synth([("CAL", CAL_OK + ww), ("GVRAM", wo)]))
    check("R CAL WINDOW (v2) is O when present",
          wwc.window and wwc.window["how"].startswith("CAL WINDOW") and wwc.window["pit"] == 11)
    ik = parse(synth([("CAL", CAL_OK), ("IOK", [rrow("IOK", "W8_0071", 1024, 0, 839.0, 19.0)
                                                  .replace("pit=", "pit=36795/65410/65413 x=")])]))
    ikr = next(r for r in ik.rows if r["kind"] == "R")
    check("IOK W8_0071 (writes channel 0): PIT-CH0-WRITTEN, no PIT-DISAGREE, no pit_o_ns",
          "PIT-CH0-WRITTEN" in ikr["flags"] and "PIT-DISAGREE" not in ikr["flags"] and
          "pit_o_ns" not in ikr)
    ch = synth([("CAL", CAL_OK), ("CPU", [rrow("CPU", "CHASE64", 16384, 0, 35.8, 8.3)])])
    check("v1 CHASE64: CHAIN-OVERWRITTEN; v2: not",
          "CHAIN-OVERWRITTEN" in parse(ch).rows[-1]["flags"] and
          "CHAIN-OVERWRITTEN" not in parse(ch.replace(b"XE10T v1 ", b"XE10T v2 ", 1)).rows[-1]["flags"])
    dash = [l.replace("pit_mod=24576", "pit_mod=-") for l in CAL_OK]
    dc = parse(synth([("CAL", dash), ("GVRAM", gv)]))
    check("'-' for an unmeasured CAL value tolerated", dc.flags == [] and dc.cal["mod"] == 65536)
    sfx = parse(synth([("EGC", [rrow("EGC", "EGCWP1", 4096, 0, 300, 100).replace("unit=w", "unit=grp")])]))
    check("suffixed tag and free unit word parsed", sfx.flags == [] and sfx.rows[0]["tag"] == "EGCWP1")
    check("IMAGE-CORRUPT flagged", "IMAGE-CORRUPT" in codes(parse(synth(base, imgcrc="00000000"))))
    wd = parse(synth([("EGC", ["WATCHDOG EGC elapsed=3072000",
                               "RESTORE EGC 006A was=00 now=04 kind=readback FAIL"]),
                      ("PEGC", ["FAULT PEGC after=EGC", rrow("PEGC", "W8", 4096, 0, 300, 100)])]))
    check("WATCHDOG / RESTORE FAIL / FAULT reported",
          {"WATCHDOG", "RESTORE-FAIL", "FAULT"} <= codes(wd) and
          all("AFTER-FAULT" in r["flags"] for r in wd.rows if r["kind"] == "R"))
    long_ = parse(synth([("CAL", CAL_OK), ("EGC", [rrow("EGC", "RD", 16384, 0, 900, 100)])]))
    lr = [r for r in long_.rows if r["kind"] == "R"][0]
    check("PIT unwrapped past the modulus", "PIT-DISAGREE" not in lr["flags"] and
          abs(lr["pit_ns"] - lr["gross_ns"]) / lr["gross_ns"] < 0.001)
    img = b"\x90" * 100 + STAMP_MARK + b"0" * STAMP_LEN + (190).to_bytes(2, "little") + b"\xc3" * 50
    s1, sha, crc = stamp_bytes(img)
    s2, sha2, crc2 = stamp_bytes(s1)
    check("stamp idempotent", s1 == s2 and sha == sha2 and crc == crc2 and s1 != img)
    j = s1.find(STAMP_MARK) + len(STAMP_MARK)
    zeroed = s1[:j] + b"0" * STAMP_LEN + s1[j + STAMP_LEN:]
    check("stamp = sha256/crc32 of the zeroed image",
          sha == hashlib.sha256(zeroed).hexdigest()[:16] and crc == "%08X" % crc32(zeroed[:190])
          and s1[j:j + 24] == (sha + crc).encode())
    rs = ["STATE RASTER visual q04=00 lines_per_frame=440 vsync_line=407",
          "P RASTER SPLIT frames=300 to=0 target=2722 at_min=2722 at_max=2724 at_sum=%d "
          "dur_min=1 dur_max=2 dur_sum=450 outs=1024" % (300 * 2722 + 300),
          "P RASTER TOGGLE frames=300 to=0 target=1800 at_min=1800 at_max=1801 at_sum=540000 "
          "dur_min=330 dur_max=330 dur_sum=99000 outs=1024",
          "P RASTER DTOGGLE frames=0 to=300 target=1800 at_min=4294967295 at_max=0 at_sum=0 "
          "dur_min=4294967295 dur_max=0 dur_sum=0 outs=1024",
          "RESTORE RASTER q04_colour_mode was=00 now=00 kind=readback OK"]
    rc = parse(synth([("CAL", CAL_OK), ("RASTER", rs)]), "RASTER.TXT")
    rr = {x["tag"]: x for x in raster_rows(rc)}
    check("RASTER section parses clean", rc.flags == [])
    check("RASTER SPLIT at display line 187",
          abs(rr["SPLIT"]["at_lines"] - 220.0) < 0.1 and round(rr["SPLIT"]["display_line"]) == 187)
    check("RASTER TOGGLE: 1049 ns = 22.1 dots per out",
          abs(rr["TOGGLE"]["ns_per_out"] - 330 * TICK_NS / 1024) < 0.01 and
          abs(rr["TOGGLE"]["dots_per_out"] - 22.08) < 0.05 and
          abs(rr["TOGGLE"]["band_lines"] - 26.67) < 0.05)
    check("RASTER phase with no frames reported, not derived", rr["DTOGGLE"]["frames"] == 0
          and "at_lines" not in rr["DTOGGLE"])
    rx = expect_lines(rc)
    check("expect: RASTER.TOGGLE.dots_per_out 22.09",
          any(l.startswith("RASTER.TOGGLE.dots_per_out 22.09 dots") for l in rx))
    check("trailing ^Z/NUL tolerated", parse(clean + b"\x1a\x00", "Z").flags == [])
    pc = lambda t_us: round(t_us * 2.4576)
    o2 = ["STATE OPNA2 a460=40 imr_s=75 imr_m=00 vec60=00603673 builtin=see-run-notes",
          "X OPNA2 ID b=0188 st=00 st2=00 d=00 e=FF f=FF"]
    for e, s4 in (("0", "FF"), ("1", "00")):
        o2.append("X OPNA2 IDC b=0188 ext=%s a460=4%s id=01 id2=01 r0e=FF r0f=FF r10=00 r20=00 "
                  "w5a=5A wa5=A5 st=00 s4=%s s6=%s x00=00 xff=00" % (e, e, s4, s4))
    o2 += ["X OPNA2 ID b=0288 st=FF st2=FF d=FF e=FF f=FF",
           "X OPNA2 ID b=0088 st=00 st2=00 d=00 e=FF f=FF"]
    for e in ("0", "1"):
        o2.append("X OPNA2 IDC b=0088 ext=%s a460=4%s id=00 id2=00 r0e=FF r0f=FF r10=00 r20=00 "
                  "w5a=5A wa5=A5 st=00 s4=FF s6=FF x00=FF xff=FF" % (e, e))
    o2 += ["X OPNA2 BUSY_FM30_088 i=H polls_h=16,0,0,0,0,0,0,0,0 pit_h=0,16,0,0,0,0,0,0,0,0,0,0,0,0,0,0",
           "T OPNA2 BUSY_FM30_088 trials=16 busy_pit=11/12/14 polls=1/1/1",
           "T OPNA2 TMRA_3F0_088 trials=4 start_pit=%d/%d/%d reads=100/100/100" % ((pc(16 * 18.029 + 5),) * 3)]
    o2 += ["X OPNA2 BUSY_FM30 i=%d dly=%d polls=1 pit=13" % (i, i * 37 & 127) for i in range(32)]
    o2 += ["X OPNA2 BUSY_FM30 i=H polls_h=124,0,0,0,0,0,0,4,0 pit_h=0,124,0,0,0,0,0,0,4,0,0,0,0,0,0,0",
           "T OPNA2 BUSY_FM30 trials=128 busy_pit=11/13/73 polls=1/1/29"]
    o2 += ["X OPNA2 B2B_SSG i=%d v1=%02X v2=%02X st=00 r0b=%02X r0c=%02X" % (
        i, 0x11 + i, 0x22 + i, 0x11 + i, 0x22 + i if i else 0x00) for i in range(8)]
    o2 += ["X OPNA2 B2B_TMR i=%d reads=%d pit=%d art=%d st=01" % (
        i, round((6 * 18.029 + 5) / 0.25), pc(6 * 18.029 + 5 + 29 + 4),
        round((6 * 18.029 + 38) / 3.2552)) for i in range(6)]
    o2 += ["X OPNA2 B2B_TMR i=6 reads=%d pit=%d art=%d st=01" % (
        round((8 * 18.029 + 5) / 0.25), pc(8 * 18.029 + 9), round((8 * 18.029 + 9) / 3.2552))]
    o2 += ["X OPNA2 B2B_TMR i=7 reads=9000 pit=0 art=%d st=01" % round(1022 * 18.029 / 3.2552)]
    o2 += ["X OPNA2 B2B_TMR3 i=0 reads=33536 pit=8688 art=9279 st=00"]
    o2 += ["X OPNA2 FR_TMRA i=%d st0=01 st1=00 stl=00 reads=1 pit=5 irr0=10 irr1=%s irrn=%d irrpit=%d"
           % (i, "10" if i < 4 else "00", 3 if i < 4 else 1, 9) for i in range(32)]
    o2 += ["T OPNA2 FR_TMRA trials=32 reads=1/1/1 busy_pit=5/5/5 irr_reads=1/1/3 irr_pit=9/9/9"]
    o2 += ["X OPNA2 FR_TMRB i=%d st0=02 st1=02 stl=00 reads=2 pit=7 irr0=10 irr1=10 irrn=2 irrpit=12"
           % i for i in range(32)]
    o2 += ["T OPNA2 FR_TMRB trials=32 reads=2/2/2 busy_pit=7/7/7 irr_reads=2/2/2 irr_pit=12/12/12"]
    for na in (0x3FF, 0x3FC, 0x3F0, 0x3C0):
        v = pc((1024 - na) * 18.029 + 5)
        rd = round(((1024 - na) * 18.029 + 5) / 0.25)
        o2.append("T OPNA2 TMRA_%03X trials=8 start_pit=%d/%d/%d reads=%d/%d/%d" % (
            na, v, v, v, rd, rd, rd))
    for nb in (0xFF, 0xFC):
        v = pc((256 - nb) * 288.46 + 5)
        o2.append("T OPNA2 TMRB_%02X trials=8 start_pit=%d/%d/%d reads=9/9/9" % (nb, v, v, v))
    o2 += ["X OPNA2 ADB_SETUP st0=00 s_rst=08 sb=08 st1=00 stl=00 reads=1 pit=5 s_set=08"]
    o2 += ["X OPNA2 ADB_W i=%d reads=3 pit=9 st=%s" % (i, "0C" if i >= 32 else "08") for i in range(40)]
    o2 += ["X OPNA2 ADB_END st=0C s6=00",
           "X OPNA2 FR_ADB i=0 sb=0C st1=00 stl=00 reads=1 pit=5"]
    o2c = parse(synth([("CAL", CAL_OK), ("OPNA2", o2)]), "OPNA2.TXT")
    txt, oexp = opna2(o2c)
    joined = "\n".join(txt)
    check("OPNA2: grammar clean", o2c.flags == [])
    check("OPNA2: 0x188 is a YM2608 with the 0xA460 gate",
          any(t.startswith("base 0188: YM2608") and "86-board extension gate" in t for t in txt))
    check("OPNA2: 0x288 absent, 0x088 YM2203-like",
          any(t.startswith("base 0288: absent") for t in txt) and
          any(t.startswith("base 0088: YM2203") and "never answer" in t for t in txt))
    check("OPNA2: ADPCM-B present, EOS first at byte 32",
          "BRDY after 40 of 40" in joined and "ADB_W i=32" in joined)
    check("OPNA2: BUSY_FM30 first poll clear 96.9%",
          ("OPNA2.BUSY_FM30.first_clear_pct", "96.9") in [e[:2] for e in oexp])
    check("OPNA2: B2B SSG 7/8; B2B timer: a BUSY-delayed start still 'both landed' (6), "
          "one 0x25 lost, one 0x24 lost; an unflagged trial is 'no flag'",
          "both writes landed in 7/8" in joined and
          "B2B_TMR: both landed 6, 0x25 lost 1, 0x24 lost 1" in joined and
          "B2B_TMR3: no flag (start lost) 1" in joined)
    check("OPNA2: FR_TMRA 32/32 at the first read, IRQ12 still up in 4/32",
          "FR_TMRA: flag clear at the first read in 32/32" in joined and "after 4/32" in joined)
    check("OPNA2: FR_TMRB 0/32 at the first read", "FR_TMRB: flag clear at the first read in 0/32" in joined)
    pa = dict((e[0], float(e[1])) for e in oexp if e[0].endswith(("period_us", "start_us")))
    check("OPNA2: timer A fit 18.03 us/count, start 5 us",
          abs(pa.get("OPNA2.TMRA.period_us", 0) - 18.029) < 0.05 and
          abs(pa.get("OPNA2.TMRA.start_us", 0) - 5) < 0.5)
    check("OPNA2: timer B fit 288.5 us/count", abs(pa.get("OPNA2.TMRB.period_us", 0) - 288.46) < 0.5)
    oe = expect_lines(o2c)
    check("OPNA2: expect lines carry the identity and the latencies",
          any(l.startswith("OPNA2.BASE0188.id 01 hex") for l in oe) and
          any(l.startswith("OPNA2.FR_TMRA.irq_drop_us ") for l in oe) and
          any(l.startswith("OPNA2.BUSY_FM30.busy_pit_med 13 ") for l in oe))
    o3 = ["STATE OPNA3 a460=40 st=00 listen=1 vec60=00603673"]
    o3 += ["X OPNA3 BUSY_RHY18 i=%d dly=%d polls=1 pit=12" % (i, i * 37 & 127) for i in range(32)]
    o3 += ["X OPNA3 BUSY_RHY18 i=H polls_h=96,0,0,0,0,0,32,0,0 pit_h=0,96,0,0,0,0,0,0,32,0,0,0,0,0,0,0",
           "T OPNA3 BUSY_RHY18 trials=128 busy_pit=10/12/73 polls=1/1/29"]
    lv = ("18", "19", "1A", "1B", "1C", "1D")
    for i in range(32):
        b = i < 8
        o3.append("X OPNA3 B2B_RHYLVL i=%d dly=%d polls=%d,1,1,1,1,1 pit=%d,12,12,12,12,12 "
                  "dd=0,40,40,40,40,40" % (i, i * 37 & 127, 29 if b else 1, 72 if b else 12))
    for w_ in range(6):
        o3.append("X OPNA3 B2B_RHYLVL i=H w=%d reg=%s polls_h=%s pit_h=x" % (
            w_, lv[w_], "24,0,0,0,0,0,8,0,0" if w_ == 0 else "32,0,0,0,0,0,0,0,0"))
    o3 += ["X OPNA3 B2B_RHYLVL i=H w=all polls_h=184,0,0,0,0,0,8,0,0 pit_h=x",
           "T OPNA3 B2B_RHYLVL trials=32 writes=192 busy_pit=12/12/72 polls=1/1/29"]
    o3 += ["X OPNA3 B2B_RHYKEY i=%d dly=%d polls=1,1,1,1,1,1 pit=12,12,12,12,12,12 "
           "dd=0,40,40,40,40,40" % (i, i * 37 & 127) for i in range(32)]
    o3 += ["T OPNA3 B2B_RHYKEY trials=32 writes=192 busy_pit=12/12/12 polls=1/1/1"]
    o3 += ["X OPNA3 LISTEN_SLOW regs=18,19,1A,1B,1C,1D slow=1 polls=1,1,1,1,1,1 pit=12,12,12,12,12,12 "
           "dd=0,600,600,600,600,600 keys=8",
           "X OPNA3 LISTEN_B2B regs=18,19,1A,1B,1C,1D slow=0 polls=29,1,1,1,1,1 pit=72,12,12,12,12,12 "
           "dd=0,90,40,40,40,40 pre_polls=1,1,1,1,1,1 keys=8",
           "X OPNA3 LISTEN_B2B_REV regs=1D,1C,1B,1A,19,18 slow=0 polls=1,1,1,1,1,1 pit=12,12,12,12,12,12 "
           "dd=0,40,40,40,40,40 pre_polls=1,1,1,1,1,1 keys=8",
           "RESTORE OPNA3 PA460 was=40 now=40 kind=readback OK",
           "RESTORE OPNA3 OPNA3_REGS was=- now=- kind=default OK"]
    o3c = parse(synth([("CAL", CAL_OK), ("OPNA3", o3)], args="/OPNA3"), "OPNA3.TXT")
    t3, e3 = opna3(o3c)
    j3 = "\n".join(t3)
    e3d = dict((e[0], e[1]) for e in e3)
    check("OPNA3: grammar clean", o3c.flags == [])
    check("OPNA3: BUSY_RHY18 first poll clear 75.0%",
          e3d.get("OPNA3.BUSY_RHY18.first_clear_pct") == "75.0")
    check("OPNA3: B2B levels busy 8/192, all at 0x18",
          e3d.get("OPNA3.B2B_RHYLVL.busy_writes") == "8/192" and "18 busy 8/32" in j3 and
          "19 busy 0/32" in j3)
    check("OPNA3: B2B busy max 29.30 us, spacing 16.28 us",
          e3d.get("OPNA3.B2B_RHYLVL.busy_max_us") == "29.30" and
          e3d.get("OPNA3.B2B_RHYLVL.spacing_us") == "16.28")
    check("OPNA3: B2B keys never busy", e3d.get("OPNA3.B2B_RHYKEY.busy_writes") == "0/192")
    check("OPNA3: LISTEN phases reported with the ear guide",
          "LISTEN_B2B: regs 18,19,1A,1B,1C,1D, back to back, polls 29,1,1,1,1,1 (busy 1/6" in j3
          and "LISTEN_SLOW: regs 18,19,1A,1B,1C,1D, 200 us apart" in j3 and
          "one pending level word" in j3)
    l3 = expect_lines(o3c)
    check("OPNA3: expect lines carry the B2B counts and the T medians",
          any(l.startswith("OPNA3.B2B_RHYLVL.busy_writes 8/192 writes") for l in l3) and
          any(l.startswith("OPNA3.B2B_RHYLVL.busy_pit_med 12 ") for l in l3))
    sw = ["STATE OPNA3 a460=40 st=00 listen=0 sweep=1 vec60=00603673",
          "I OPNA3 SWEEP_PLAN ratio_x1000=8000 from=1 to=3 gaps_us=0,4,6",
          "ROW OPNA3 SWEEP port=0188",
          "X OPNA3 SWEEP step=1 gap_us=0 tgt=0 pit=72 n5f=0 tries=4 busy_tries=4 fit=2 p18=1 "
          "p19=28 pa=1 pa_pit=10 keys=4",
          "ROW OPNA3 SWEEP port=0188",
          "X OPNA3 SWEEP step=2 gap_us=4 tgt=10 pit=15 n5f=0 tries=1 busy_tries=0 fit=1 p18=1 "
          "p19=1 pa=18 pa_pit=46 keys=4",
          "ROW OPNA3 SWEEP port=0188",
          "X OPNA3 SWEEP step=3 gap_us=6 tgt=15 pit=14 n5f=2 tries=32 busy_tries=0 fit=0 p18=1 "
          "p19=1 pa=1 pa_pit=10 keys=4",
          "RESTORE OPNA3 PA460 was=40 now=40 kind=readback OK",
          "RESTORE OPNA3 OPNA3_REGS was=- now=00 kind=default OK"]
    swc = parse(synth([("CAL", CAL_OK), ("OPNA3", sw)], args="/OPNA3 /SWEEP"), "SWEEP.TXT")
    ts, es = opna3(swc)
    js = "\n".join(ts)
    esd = dict((e[0], e[1]) for e in es)
    check("OPNA3 SWEEP: grammar clean", swc.flags == [])
    check("OPNA3 SWEEP: header with the plan",
          "SWEEP: 3 steps (plan from=1 to=3, ratio_x1000=8000)" in js)
    check("OPNA3 SWEEP: the per-step table (MIN, us, BUSY note)",
          "     1       MIN     29.30   72    0" in js and "BUSY lengthened the gap" in js and
          "     2         4      6.10   15   10" in js and "18.72" in js)
    check("OPNA3 SWEEP: a step short of its target is named",
          "no fit: the last attempt stands  SHORT of the target" in js and
          "steps short of their target: 3" in js)
    check("OPNA3 SWEEP: an expect line per step",
          esd.get("OPNA3.SWEEP.step02.gap_us") == "6.10" and
          esd.get("OPNA3.SWEEP.step03.gap_us") == "5.70")
    check("OPNA3 SWEEP: the ear guide", "first step whose 4 hits were LOUD" in js)
    check("OPNA3 SWEEP: a capture without sd5f= is named pre-fix",
          "select-to-data: PRE-FIX binary (no sd5f=)" in js)
    sw1 = [sw[0].replace("sweep=1", "sweep=1 sd5f=1")] + sw[1:]
    sw1c = parse(synth([("CAL", CAL_OK), ("OPNA3", sw1)], args="/OPNA3 /SWEEP"), "SWEEP1.TXT")
    js1 = "\n".join(opna3(sw1c)[0])
    swn = ["STATE OPNA3 a460=40 st=00 listen=0 sweep=1 sd5f=1 nobusy=1 vec60=00603673",
           "I OPNA3 SWEEPN_PLAN ratio_x1000=8000 from=1 to=2 trials=3 gaps_us=0,7",
           "X OPNA3 SWEEPN step=0 trial=1 ref=1 t=100 sd=76800 keys=2",
           "X OPNA3 SWEEPN step=0 trial=1 ref=2 t=200000 sd=76800 keys=2",
           "X OPNA3 SWEEPN step=1 trial=1 gap_us=0 tgt=0 pit=15 n5f=0 tries=1 fit=1 p18=1 b19=83 "
           "pa=26 pa_pit=64 t=400000 sd=76801 keys=2",
           "X OPNA3 SWEEPN step=1 trial=2 gap_us=0 tgt=0 pit=16 n5f=0 tries=1 fit=1 p18=1 b19=03 "
           "pa=26 pa_pit=64 t=600000 sd=76801 keys=2",
           "X OPNA3 SWEEPN step=1 trial=3 gap_us=0 tgt=0 pit=15 n5f=0 tries=1 fit=1 p18=1 b19=83 "
           "pa=26 pa_pit=64 t=800000 sd=76801 keys=2",
           "X OPNA3 SWEEPN step=2 trial=1 gap_us=7 tgt=18 pit=17 n5f=2 tries=3 fit=0 p18=1 b19=83 "
           "pa=26 pa_pit=64 t=1000000 sd=76801 keys=2",
           "X OPNA3 SWEEPN step=2 trial=2 gap_us=7 tgt=18 pit=19 t=1200000 keys=2",
           "RESTORE OPNA3 PA460 was=40 now=40 kind=readback OK",
           "RESTORE OPNA3 OPNA3_REGS was=- now=00 kind=default OK"]
    swnc = parse(synth([("CAL", CAL_OK), ("OPNA3", swn)], args="/OPNA3 /SWEEP /NOBUSY"), "SWEEPN.TXT")
    tn, en = opna3(swnc)
    jn = "\n".join(tn)
    end = dict((e[0], e[1]) for e in en)
    check("OPNA3 SWEEPN: header, references and the trial table",
          "SWEEPN: 2 reference and 5 gap trials (plan from=1 to=2, 3 trials a gap" in jn and
          "ref=1 trial 1: pair 200 us apart" in jn and "ref=2 trial 1: preset alone" in jn and
          "     1     2       MIN      6.51   16    0    0     1   1    1   03     no" in jn and
          "     2     1         7      6.92   17   18" in jn and "SHORT of the target" in jn)
    check("OPNA3 SWEEPN: a row without b19 is a grammar flag",
          any("SWEEPN row without" in f[2] for f in swnc.flags))
    check("OPNA3 SWEEPN: expect lines (median gap, BUSY at the 0x19 select)",
          end.get("OPNA3.SWEEPN.step01.gap_us") == "6.10" and
          end.get("OPNA3.SWEEPN.step01.busy19") == "2/3" and
          end.get("OPNA3.SWEEPN.step02.busy19") == "1/1")
    check("OPNA3 SWEEPN: the smallest gap and the listening guide",
          "the smallest gap made: 6.10 us (15 PIT counts)" in jn and "0x19 data went to 0x18" in jn)
    check("OPNA3 SWEEP: sd5f=1 decodes, the rows as before",
          sw1c.flags == [] and "select-to-data: 1 `out 5Fh`" in js1 and "PRE-FIX" not in js1 and
          "     2         4      6.10   15   10" in js1)
    au = ["STATE AUDIT imr_m=7D imr_s=75 pit_order=0 magic=A55AC33C",
          "ROW AUDIT B1480 port=1480", "X AUDIT B1480 v=FF v2=FF",
          "X AUDIT W0060 b0=04 b1=FF w1=0004 w2=0004 d=FFFFFF04 b2=04",
          "X AUDIT W0188 b0=00 b1=01 w1=0100 w2=0100 d=FFFF0100 b2=00",
          "X AUDIT W00D0 b0=FF b1=FF w1=C3FF w2=C3FF d=- b2=FF",
          "X AUDIT P0070 a0=E0 a1=80 w=D800 x1=80 x2=D0 v1=80EE sync=0",
          "X AUDIT P0071 a0=E0 a1=80 w=FFD8 x1=80 x2=D0 v1=80EE sync=0",
          "X AUDIT P0070 a0=E0 a1=80 w=0500 x1=D8 x2=80 v1=80EE sync=0",
          "X AUDIT D0000 q=09 r0=3C r1=C3 w=7D00 x1=C3 x2=3C was=0000",
          "X AUDIT D0001 q=09 r0=3C r1=C3 w=2588 x1=3C x2=C3 was=0000",
          "X AUDIT IRQ0WD_M first=1 samples=40960 ones=20480 rises=30 falls=30 cnt=8192",
          "X AUDIT IRQ0WD_U first=0 samples=40960 ones=20000 rises=30 falls=30 cnt=8192",
          "X AUDIT IRQ0OUT status=B6 samples=20480 ones=10240 rises=30 falls=30 v1=1000 sync=0",
          "X AUDIT IRQ0SLOW dly=0 n=150 n0f=0 win=153600 cnt=8192",
          "X AUDIT IRQ0SLOW dly=1638 n=75 n0f=0 win=153600 cnt=8192",
          "X AUDIT CALBDA d=8 art=76800 imr_s=75 imr_m=7D",
          "X AUDIT CAL128 v=81",
          "X AUDIT CAL cfg=AF mode=R n=16 win=153600 v=81 isr_s=80",
          "X AUDIT CAL cfg=AF mode=N n=16 win=153600 v=81 isr_s=80",
          "X AUDIT CAL cfg=81 mode=R n=16 win=153600 v=81 isr_s=80",
          "X AUDIT CAL cfg=81 mode=N n=1 win=153600 v=81 isr_s=80",
          "X AUDIT CAL cfg=82 mode=R n=0 win=153600 v=82 isr_s=00",
          "X AUDIT CAL cfg=82 mode=N n=0 win=153600 v=82 isr_s=00",
          "X AUDIT CASC_CTL s_irr=10 m_on=80 m_off=00 m_off2=00 s_irr1=00 n14=1 n17=0 n0f=0 "
          "isr_s=00 isr_m=00",
          "X AUDIT CASC s_irr=10 m_on=80 m_off=00 m_off2=00 s_irr1=10 n14=0 n17=0 n0f=0 "
          "isr_s=00 isr_m=00",
          "X AUDIT CASC_DEV s_irr=10 m_on=80 m_off=80 m_off2=80 s_irr1=10 n14=0 n17=1 n0f=0 "
          "isr_s=00 isr_m=80",
          "RESTORE AUDIT IMR_M was=7D now=7D kind=readback OK"]
    ac = parse(synth([("CAL", CAL_OK), ("AUDIT", au)]), "AUDIT.TXT")
    atxt, aexp = audit(ac)
    ajoin = "\n".join(atxt)
    ae = dict((e[0], str(e[1])) for e in aexp)
    check("AUDIT: grammar clean", ac.flags == [])
    check("AUDIT: 0x60 word read is AH=00 as NP2kai, 0x188 splits",
          ae.get("AUDIT.W0060.class") == "AH=00" and ae.get("AUDIT.W0188.class") == "split")
    check("AUDIT: 0xD0 keeps the old AH", ae.get("AUDIT.W00D0.class") == "AH=old")
    check("AUDIT: FF FF bytes and FFFF cannot tell split from AH=FF",
          au_wclass(0xFF, 0xFF, 0xFFFF) == ["split", "AH=FF"])
    check("AUDIT: in ax,71h consumed the latch's first byte; a second in ax,70h row left it",
          ae.get("AUDIT.P0071.latch") == "consumed" and "P0070 in ax=D800 with ch0 latched: "
          "the latch was consumed" in ajoin and "the latch was untouched" in ajoin)
    check("AUDIT: calendar 82 with no tick in either mode is stopped",
          ae.get("AUDIT.CAL.82.verdict") == "stopped")
    check("AUDIT: DMA flip-flop toggled by in ax,00h, untouched by in ax,01h",
          ae.get("AUDIT.D0000.ff") == "toggled" and ae.get("AUDIT.D0001.ff") == "untouched")
    check("AUDIT: IRQ0 withdrawn unmasked", ae.get("AUDIT.IRQ0WD_U.verdict") == "withdrawn")
    check("AUDIT: slow handler at 1.6 periods loses the request",
          ae.get("AUDIT.IRQ0SLOW.d1638.verdict") == "withdrawn" and
          "AUDIT.IRQ0SLOW.d0.verdict" not in ae)
    check("AUDIT: calendar as found one request per tick, at 81 held until read",
          "cfg=AF: 16 ticks reading 0x128, 16 not reading -> one-request-per-tick" in ajoin and
          "cfg=81: 16 ticks reading 0x128, 1 not reading -> held-until-0x128-read" in ajoin)
    check("AUDIT: master IR7 withdrawn by the slave mask, held after a device reset",
          ae.get("AUDIT.CASC.m_ir7") == "withdrawn" and ae.get("AUDIT.CASC_DEV.m_ir7") == "held")
    check("AUDIT: expect lines carry the raw bytes",
          any(l.startswith("AUDIT.B1480.v FF hex") for l in expect_lines(ac)))
    f2 = ["STATE FDC2 imr_s=75 bda055C=03 p00BE=FB",
          "X FDC2 UNIT da=91 cls=E st3=19 st3_spun=19 recal_st0=29 pcn=00",
          "X FDC2 TC_R3 da=90 r0=03 mt=00 eot=08 sectors=1 end=I irr_pre=10 t_irq_art=313 "
          "t_tc_art=312 dmacnt=FFFF nres=7 st0=00 st1=00 st2=00 c=00 h=00 r=04 n=03",
          "X FDC2 NRRD da=91 end=I t_end_art=4 irr_pre=10 msr0=12 msr_end=82 msr=82:1:2 "
          "sis=4900,80 dmacnt=03FF nres=0 st0=FF st1=FF st2=FF c=FF h=FF r=FF n=FF",
          "X FDC2 RST_M da=90 w=98/18 irr_pre=10 t_irq_art=316 rises=1 t_irq2_art=- sis=C000,80 "
          "sis2=- irr_end=10 msr=80:65535:2",
          "X FDC2 M640 da=90 motor=01 st3=38 msr_end=80 cc=74:1,64:316"]
    fc = parse(synth([("CAL", CAL_OK), ("FDC2", f2)]), "FDC2.TXT")
    ftxt, fexp = fdc2(fc)
    fj = "\n".join(ftxt)
    fe = dict((e[0], str(e[1])) for e in fexp)
    check("FDC2: grammar clean", fc.flags == [])
    check("FDC2: TC before EOT, R+1 is the RTL's and the datasheet's, not NP2kai's",
          "r          04" in fj and "NP2kai 01 (R forced to 1) x | RTL 04 = | datasheet 04 =" in fj)
    check("FDC2: the empty unit's READ DATA deferred to SENSE INTERRUPT STATUS (RTL)",
          fe.get("FDC2.NRRD.91.sis") == "4900,80" and "RTL 4900,80 =" in fj)
    check("FDC2: the reset poll at 1.029 ms", "t_irq = 1.029 ms" in fj and
          "datasheet C000,C100,C200,C300,80 x" in fj)
    check("FDC2: the 640K RDY window", "0xCC bit 4 window = 1.029 ms" in fj and
          fe.get("FDC2.M640.90.m01.cc") == "74:1,64:316")
    o4 = ["STATE OPNA4 imr_s=75 st188=00", "ROW OPNA4 BA_000",
          "X OPNA4 BA_000 i=0 reads=30 pit=75 bpit=0",
          "T OPNA4 BA_000 trials=8 start_pit=70/76/80 reads=28/30/33 burst_pit=0/0/0",
          "T OPNA4 BA_008 trials=8 start_pit=72/90/110 reads=28/40/60 burst_pit=600/610/620",
          "T OPNA4 BA_064 trials=8 start_pit=72/90/140 reads=28/40/60 burst_pit=4000/4100/4200",
          "T OPNA4 BB_000 trials=8 start_pit=101/105/700 reads=42/44/300 burst_pit=0/0/0",
          "X OPNA4 RMAP_C r00=" + "00" * 14 + "FFFF", "X OPNA4 RMAP_C r20=" + "2021FF232425262728FF2A2B2C2D2E2F",
          "X OPNA4 RD29_O v29=1F pre=FF post=FF",
          "X OPNA4 S3A_A0 seen=1 st188=01 st18C=09", "X OPNA4 S3A_B0 seen=1 st188=08 st18C=00",
          "RESTORE OPNA4 IMR_S was=75 now=75 kind=readback OK"]
    a2 = ["STATE AUDIT2 imr_m=7D imr_s=75 p128=91 pit_order=0",
          "X AUDIT2 CALIRR cfg=81 mode=N first=1 samples=90000 ones=89900 rises=0 falls=0 r128=EE e=",
          "X AUDIT2 CALIRR cfg=81 mode=R first=0 samples=90000 ones=300 rises=3 falls=3 r128=81 "
          "e=+1000,-1002,+10600,-10602,+20200,-20202",
          "X AUDIT2 CALIRR cfg=80 mode=N first=0 samples=90000 ones=45000 rises=6 falls=6 r128=EE "
          "e=+100,-2500,+4900,-7300",
          "X AUDIT2 CALIRR cfg=80 mode=R first=0 samples=90000 ones=45000 rises=6 falls=6 r128=90 "
          "e=+100,-2500,+4900,-7300",
          "X AUDIT2 WO0009 ax=FF5A r=C33C i0=75 i1=75 x1=3C x2=C3",
          "X AUDIT2 WO000A ax=5AFF r=C33C i0=75 i1=FF x1=5A x2=C3",
          "X AUDIT2 WO006C b0=00 b1=FF ax=FF70 a0=70 a1=FF",
          "X AUDIT2 W0072 b0=FF b1=FF w1=00FF w2=00FF d=- b2=FF",
          "X AUDIT2 T007C n=1024 b=2400 w=4850",
          "X AUDIT2 T0060 n=1024 b=2400 w=2410", "X AUDIT2 T000A n=1024 b=2400 w=4800"]
    oc = parse(synth([("CAL", CAL_OK), ("OPNA4", o4), ("AUDIT2", a2)]), "XE10U.TXT")
    otxt, oexp = opna4(oc)
    oe = dict((e[0], str(e[1])) for e in oexp)
    a2txt, a2exp = audit2(oc)
    a2e = dict((e[0], str(e[1])) for e in a2exp)
    check("OPNA4/AUDIT2: grammar clean", oc.flags == [])
    check("OPNA4: a burst row held against its run's control, one count of slack",
          oe.get("OPNA4.BA_000.vs_control") == "control" and oe.get("OPNA4.BA_064.vs_control") == "later"
          and oe.get("OPNA4.BA_008.vs_control") == "as-control")
    check("OPNA4: 0x188 bits 6:2 against the previous 0x18A/0x18C read",
          oe.get("OPNA4.S3A.st188_latch") == "1/2")
    check("OPNA4: the read map classes and RD29/S3A rows",
          oe.get("OPNA4.RMAP_C.r29") == "FF" and oe.get("OPNA4.RMAP_C.r22") == "FF" and
          any(t.startswith("RMAP_C (extension closed): 00: 00-0D; FF: 0E-0F 22 29; sel: 20-21 23-28 2A-2F")
              for t in otxt) and oe.get("OPNA4.RD29_O.1F.post") == "FF" and oe.get("OPNA4.S3A_B0.st18C") == "00")
    check("OPNA4: burst us per write", abs(float(oe.get("OPNA4.BA_064.us_per_write", "0")) - 26.1) < 0.2)
    check("AUDIT2: a line held until 0x128 is read",
          a2e.get("AUDIT2.CALIRR.81.verdict") == "held-until-read")
    check("AUDIT2: a line that falls by itself", a2e.get("AUDIT2.CALIRR.80.verdict") == "falls-by-itself")
    check("AUDIT2: word OUT 09 dropped (NP2kai), 0A split",
          a2e.get("AUDIT2.WO0009.shape") == "dropped" and a2e.get("AUDIT2.WO000A.shape") == "split")
    check("AUDIT2: 0x6C took the low byte", a2e.get("AUDIT2.WO006C.low") == "low-landed")
    check("AUDIT2: in ax,7Ch two cycles, in ax,60h one",
          a2e.get("AUDIT2.T007C.cycles") == "two-cycles" and a2e.get("AUDIT2.T0060.cycles") == "one-cycle")
    check("AUDIT2: 0x72 word read AH=00 is NP2kai's minus_term", a2e.get("AUDIT2.W0072.class") == "AH=00")
    ms = ["STATE MISAL as_found bda054C=4F bda054D=50 p31=FF adelay=614",
          "P MISAL RASTER_G frames=8 art=43560 hi=792 to=0"]
    for tag, ns in (("RMW_W0_O", 256.0), ("RMW_W1_O", 384.0), ("RMW_W2_O", 256.0),
                    ("RMW_W3_O", 512.0), ("RMW_SW1_O", 450.0), ("RMW_BL0_O", 20 * 260.0),
                    ("RMW_BL1_O", 20 * 390.0), ("RMW_W0_A", 300.0)):
        ms.append(rrow("MISAL", tag, 50 if "BL" in tag else 1024, 0, ns, 20.0))
    ms.append(rrow("MISAL", "RMW_W3_V", 4096, 0, 512.0, 20.0))
    ms.append("I MISAL sync_to=0")
    mc = parse(synth([("CAL", CAL_OK), ("MISAL", ms)]), "XE10V.TXT")
    mtxt, mexp = misal(mc)
    me = dict((e[0], str(e[1])) for e in mexp)
    def near_(k, want, tol):
        try:
            return abs(float(me.get(k, "nan")) - want) <= tol
        except ValueError:
            return False
    check("MISAL: W1/W0 and W3/W0 in periods", near_("MISAL.RMW.O.w1_over_w0", 1.5, 0.02) and
          near_("MISAL.RMW.O.w3_over_w0", 2.0, 0.02))
    check("MISAL: the odd-DI string row against the W1/W3 mean",
          any(t.startswith("RMW O: SW1 ") and "against the W1/W3 mean 44" in t for t in mtxt))
    check("MISAL: Rusty's row per word", near_("MISAL.RMW.O.bl1_ns_per_word", 390.0, 4.0) and
          near_("MISAL.RMW.O.bl0_ns_per_word", 260.0, 4.0))
    check("MISAL: the raster row (5445 ticks/frame, 8 VSYNC lines)",
          me.get("MISAL.RASTER_G.frame_ticks") == "5445.0" and me.get("MISAL.RASTER_G.vsync_lines") == "8.00")
    check("MISAL: a _V window past the blank is flagged, the others are not",
          [f[1] for f in mc.flags] == ["PAST-BLANK"])
    m2 = []
    for tag, n, ns in (("RLWH_0", 4096, 10.0), ("RLWH_1", 4096, 20.0), ("GRW_0_A", 512, 500.0),
                       ("GRW_3_A", 512, 1000.0), ("IOOW_4", 1024, 800.0), ("IOOW_3", 1024, 1600.0)):
        m2.append(rrow("MISAL2", tag, n, 0, ns, 5.0))
    c2 = parse(synth([("CAL", CAL_OK), ("MISAL2", m2)]), "XE10W.TXT")
    t2, e2 = misal2(c2)
    d2 = dict((e[0], float(e[1])) for e in e2)
    check("MISAL2: ratios to the base offset (RAM, GVRAM by phase, word OUT base K=4)",
          abs(d2.get("MISAL2.RLWH.-.k1_over_k0", 0) - 2.0) < 0.35 and
          abs(d2.get("MISAL2.GRW.A.k3_over_k0", 0) - 2.0) < 0.05 and
          abs(d2.get("MISAL2.IOOW.-.k3_over_k4", 0) - 2.0) < 0.05 and c2.flags == [])
    rl = ["P RDLAT RASTER_24 frames=8 art=43560 hi=792 to=0",
          "P RDLAT RASTER_31 frames=8 art=35078 hi=160 to=0",
          "P RDLAT RASTER_48 frames=8 art=43560 hi=160 to=0"]
    for k in (0, 2, 4, 8, 16, 32, 64):
        c = 20.0 + 10.0 * k
        rl.append(rrow("RDLAT", "GRW_24A", 512, k, c + 700.0, c))
        rl.append(rrow("RDLAT", "GRW_24V", 512, k, c + 650.0, c))
        rl.append(rrow("RDLAT", "GW_31A", 512, k, max(650.0, c + 40.0), c))
    rl.append(rrow("RDLAT", "XCR_31V", 512, 0, 2500.0, 20.0))
    rl.append(rrow("RDLAT", "XCR_31V", 512, 2, 2520.0, 40.0))
    rl.append("I RDLAT sync_to=0")
    rc = parse(synth([("CAL", CAL_OK), ("RDLAT", rl)]), "XE10X.TXT")
    rtxt, rexp = rdlat(rc)
    re_ = dict((e[0], str(e[1])) for e in rexp)
    check("RDLAT: the work adds to a latency read (hidden ~0)",
          re_.get("RDLAT.GRW.24A.shape") == "LATENCY" and abs(float(re_.get("RDLAT.GRW.24A.hidden_ns", "99"))) < 8)
    check("RDLAT: the work hides in a rate access up to its period",
          re_.get("RDLAT.GW.31A.shape") == "RATE" and abs(float(re_.get("RDLAT.GW.31A.hidden_ns", "0")) - 590) < 10)
    check("RDLAT: the raster penalty A over V", abs(float(re_.get("RDLAT.GRW.24.a_over_v", "0")) - 720 / 670) < 0.02)
    check("RDLAT: a mode not set and a window past the 31 kHz blank are flagged",
          sorted(set(f[1] for f in rc.flags) - {"PLATEAU-NOT-FLAT", "KNEE-NOT-FOUND", "NO-PLATEAU"}) ==
          ["MODE-NOT-SET", "PAST-BLANK"] and any("RASTER_48" in f[2] for f in rc.flags if f[1] == "MODE-NOT-SET"))
    pk = []
    for rd in (1, 2, 3):
        pk += [rrow("PKAB", "PKW_0_M%d" % rd, 512, 0, 145.0, 13.0, shell="BDFC"),
               rrow("PKAB", "PKW_R%d" % rd, 512, 0, 183.0, 13.0, shell="BDFC"),
               rrow("PKAB", "PKW1ST_FA%d" % rd, 512, 0, 145.0, 13.0, shell="BDFC"),
               rrow("PKAB", "PKWAFT_FA%d" % rd, 512, 0, 183.0, 13.0, shell="BDFC"),
               rrow("PKAB", "PKWLATE_FA%d" % rd, 512, 0, 183.0, 13.0, shell="BDFC"),
               rrow("PKAB", "PKW_C%d" % rd, 512, 0, 183.0, 13.0, shell="BDFC"),
               rrow("PKAB", "PKW_N%d" % rd, 512, 0, 183.0, 13.0, shell="BDFC"),
               rrow("PKAB", "PKW_D%d" % rd, 512, 0, 183.0, 13.0, shell="BDFC"),
               rrow("PKAB", "RLWH_C%d" % rd, 4096, 0, 10.0, 5.0),
               rrow("PKAB", "RLWH_N%d" % rd, 4096, 0, 60.0, 5.0),
               rrow("PKAB", "GRW_C%d" % rd, 512, 0, 700.0, 13.0),
               rrow("PKAB", "GRS_C%d" % rd, 512, 0, 690.0, 13.0)]
    pk.append("STATE PKAB row=PKW_0_M1 q04=01 q0A=01 since_pegc=467 dst=A800:00000000 al4=0")
    pk.append("STATE PKAB row=PKW_R1 q04=01 q0A=01 since_pegc=267140 dst=A800:00000000 al4=0")
    pc = parse(synth([("CAL", CAL_OK), ("PKAB", pk)]), "PKAB.TXT")
    vt = [t for t in pkab(pc)[0] if t.startswith("VERDICT")]
    check("PKAB: the sequence and the time since the 256-colour mode are named",
          any(t.startswith("VERDICT SEQUENCE") for t in vt) and
          any(t.startswith("VERDICT TIME SINCE") for t in vt) and
          any("not the L1 cache" in t for t in vt) and any("TOOK EFFECT" in t for t in vt) and
          any("NOT CACHED" in t for t in vt))
    check("PKAB: the drain pass leaves the write buffer untested; the STATE reads are named",
          any("write buffer UNTESTED" in t for t in vt) and not any("not the write buffer" in t for t in vt)
          and any(t.startswith("VERDICT SEQUENCE") and "STATE line" in t for t in vt))
    rp = [rrow("RDLAT", "GRW_24A", 512, 0, 700.0, 20.0)]
    rp2 = [rrow("RDLAT", "GRW_24A", 512, 0, 760.0, 20.0)]
    rc2 = parse(synth([("CAL", CAL_OK), ("RDLAT", rp), ("RDLAT", rp2)], args="/RDLAT /REP 2"), "REP.TXT")
    st, se = rep_spread(rc2)
    check("REP: the first pass is analysed, the spread flagged across passes",
          len([r for r in rc2.rows if r["kind"] == "R"]) == 1 and "REP-SPREAD" in codes(rc2) and
          abs(float(dict((e[0], e[1]) for e in se)["REP.RDLAT.GRW_24A.k0.spread"]) - 60 / 730) < 0.01)
    cl = [rrow("CELLS", "TCRWM_31A", 512, k, 1000.0 + 10.0 * k, 20.0 + 10.0 * k) for k in (0, 2, 4, 8, 16, 32, 64)]
    cl.append("X CELLS APER 43b=FB 43b_now=FF a20_masked=1 e0102_was=00 a8_wr=1357 f0_rb=1357 f0_wr=2468 a8_rb=2468")
    cc = parse(synth([("CAL", CAL_OK), ("CELLS", cl)]), "CELLS.TXT")
    ce = dict((e[0], e[1]) for e in cells(cc)[1])
    check("CELLS: a two-word 31 kHz read is LATENCY, the aperture proof read",
          ce.get("CELLS.TCRWM.31A.shape") == "LATENCY" and ce.get("CELLS.aperture_maps") == "yes")
    hb = "X K3M HBL port=0060 polls=2048 art=503 runs=" + "".join("1%d,3%d," % (38, 12) for _ in range(40))
    km = ["X K3M IDIV ax_in=B0F8 bl=1E de=0 ax=F880 flags=0046",
          "X K3M PIT case=C0056 st0=30 irr0=0 out_art=11 irr_art=11",
          "X K3M PIT case=C1256 st0=30 irr0=0 out_art=588 irr_art=588",
          "X K3M PIT case=L1234_56 st0=10 irr0=0 out_art=587 irr_art=588", hb]
    kc = parse(synth([("CAL", CAL_OK), ("K3M", km)]), "K3M.TXT")
    ke = dict((e[0], e[1]) for e in k3m(kc)[1])
    check("K3M: IDIV AX, the LSB-only write kept, the blank fraction",
          ke.get("K3M.IDIV.ax") == "F880" and ke.get("K3M.PIT.L1234_56") == "KEEPS" and
          abs(float(ke.get("K3M.HBL.0060.high_frac", "0")) - 0.24) < 0.01)
    def expect_has(c, prefix):
        return any(l.startswith(prefix) for l in expect_lines(c))
    def gvx(head, dump, site=None):
        pl = []
        for p in range(4):
            b = bytearray(0xFF for _ in range(16)) if p == 3 else bytearray(p * 0x40 + i for i in range(16))
            if p < 3:
                b[4:6] = bytes.fromhex(dump[p])
                if site:
                    b[site[0]:site[0] + 2] = bytes.fromhex(site[1][p])
            pl.append(b.hex().upper())
        return "X GVST %s p0=%s p1=%s p2=%s p3=%s" % (head, *pl)
    s8 = ("0809", "4849", "8889")
    gl = [gvx("PAT cfg=AF1", ("0000",) * 3), gvx("PAT cfg=G00A", ("0000",) * 3),
          gvx("PAT cfg=PW8", s8), gvx("PAT cfg=PRN1", ("0809", "4C4D", "8889")),
          gvx("PAT cfg=PFG0", ("0000", "0000", "FFFF")), gvx("PAT cfg=PEM", s8),
          gvx("PAT cfg=PWC", ("0C0D", "4C4D", "8C8D"), (12, s8)),
          gvx("PAT cfg=PWM", ("080D", "484D", "888D"), (12, ("080D", "484D", "888D"))),
          gvx("PAT cfg=PFG1", ("FFFF", "0000", "0000")), gvx("PAT cfg=PBG1", s8),
          gvx("EGC G00 k=0", s8), "I GVST pat_asfound=0000/0000/0000 pseed=0",
          "RESTORE GVST EGC_PAT0 was=0000 now=0000 kind=readback OK"]
    gc = parse(synth([("CAL", CAL_OK), ("GVST", gl)]), "GVST.TXT")
    gt = gvst(gc)[0]
    ge = dict((e[0], e[1]) for e in gvst(gc)[1])
    check("GVST PAT: as found zero, load on write, selected-plane read, FG-while-00 named",
          ge.get("GVST.PAT.asfound") == "ZERO" and ge.get("GVST.PAT.PW8") == "0809/4849/8889" and
          any("only the selected plane" in t for t in gt) and
          any(t.startswith("PAT PFG0") and "CHANGES" in t and "0000/0000/FFFF" in t for t in gt) and
          any(t.startswith("PAT PEM") and "keeps" in t for t in gt) and
          any(t.startswith("PAT PWC") and "the earlier register" in t for t in gt) and
          any(t.startswith("PAT PWM") and "AFTER the operation" in t for t in gt) and
          any(t.startswith("PAT PFG1") and "LOADS the register" in t for t in gt) and
          any(t.startswith("PAT PBG1") and "leaves the register" in t for t in gt) and
          ge.get("GVST.EGC.G00") == "0809/4849/8889" and gc.flags == [])
    gh = parse(synth([("CAL", CAL_OK), ("GVST", [
        gvx("PAT cfg=PPRS_OPE", ("0000", "4849", "8889")), gvx("PAT cfg=PPRS_SFT", s8),
        gvx("EGC G11B k=0", ("FFFF", "FFFF", "0000"))])]), "XE10H.TXT")
    ht, he = gvst(gh)
    he = dict((e[0], e[1]) for e in he)
    check("GVST (XE10H): a PPRS split row names its write, G11B reads BG 3 as taken",
          any(t.startswith("PAT PPRS_OPE") and "ope 0000 CHANGES" in t for t in ht) and
          any(t.startswith("PAT PPRS_SFT") and "4AC/4AE leave" in t for t in ht) and
          he.get("GVST.EGC.G11B") == "TAKEN" and gh.flags == [])
    gs = parse(synth([("CAL", CAL_OK), ("GVST", [gvx("PAT cfg=AF1", GV_SEED)])]), "GVST2.TXT")
    check("GVST PAT: the /PSEED seed is recognised as found",
          dict((e[0], e[1]) for e in gvst(gs)[1]).get("GVST.PAT.asfound") == "SEED")

    def drs(cfg, h1, h0, tr, art=13, port="0060", ph=0):
        return ["X RAST2 DRS cfg=%s w=%d port=%s ph=%d reads=4096 art=%d pit=%d tr=%d raw=4544 h1=%s h0=%s" % (
            cfg, w, port, ph, art, art * 8, tr, h1, h0) for w in range(3)]
    pr = []
    for n in range(17):
        pr += drs("N%02d" % n, "1:2047", "1:2048", 4095, art=13 + n // 4)
    pr += drs("D00", "-", "-", 0, art=26) + drs("S00", "1:2047", "1:2048", 4095)
    rc_ = parse(synth([("CAL", CAL_OK), ("RAST2", pr + ["X RAST2 H60_1 1:8191", "X RAST2 H60_0 1:8192"])]), "R2.TXT")
    re2 = dict((e[0], e[1]) for e in rast2(rc_)[1])
    check("RAST2 DRS: runs of 1 at every spacing and a constant double read -> READ-TRIGGERED",
          re2.get("RAST2.DRS.verdict") == "READ-TRIGGERED" and
          re2.get("RAST2.DRS.N00.p0060.ph0.class") == "PER-READ" and
          any(t.startswith("H60_1: 8191 runs, 1.000") for t in rast2(rc_)[0]))
    tm = []
    for n in range(17):
        k = 3 + (n > 8)
        tm += drs("N%02d" % n, "%d:1000" % k, "%d:1000" % k, 2000, art=13)
    tm += drs("D00", "2:1000", "2:1000", 2000, art=26)
    tc_ = parse(synth([("CAL", CAL_OK), ("RAST2", tm)]), "R2T.TXT")
    te = dict((e[0], e[1]) for e in rast2(tc_)[1])
    check("RAST2 DRS: run lengths that follow the spacing -> TIMED with a half period",
          te.get("RAST2.DRS.verdict") == "TIMED" and
          abs(float(te.get("RAST2.DRS.half_period_ns", "0")) - 3 * 13 * TICK_NS / 4096) < 1)
    al_ = []
    for n in range(17):
        al_ += drs("N%02d" % n, "1:900,5:50" if n % 2 else "2:700", "1:900,5:50" if n % 2 else "2:700", 1900)
    al_ += drs("D00", "1:1000", "1:1000", 2000, art=26) + drs("I00", "1:2047", "1:2048", 4095)
    ac_ = parse(synth([("CAL", CAL_OK), ("RAST2", al_)]), "R2A.TXT")
    ae = dict((e[0], e[1]) for e in rast2(ac_)[1])
    check("RAST2 DRS: run means that disagree across spacings -> ALIASED, no half period",
          ae.get("RAST2.DRS.verdict") == "ALIASED" and "RAST2.DRS.half_period_ns" not in ae and
          any("a read of 0x02 between: PER-READ" in t for t in rast2(ac_)[0]))
    check("expect: PKAB, CELLS, K3M and REP rows reach the .expect file",
          expect_has(pc, "PKAB.") and expect_has(cc, "CELLS.TCRWM.31A.shape LATENCY ") and
          expect_has(kc, "K3M.IDIV.ax F880 ") and expect_has(rc2, "REP.RDLAT.GRW_24A.k0.spread "))
    def ik(tag, t, seq, n1="0D0", s1="050", irr1="10", ent=0, tent="-", pts=None, n2=None, pre433="00"):
        return ("X IDEKI %s t=%d dev=A0 pre=10.00.00.%s.50 dr=0 irr1=%s pts=%s seq=%s ent=%d tent=%s "
                "eat=00.00.00 w433=00 n1=%s n2=%s x1=- x2=- st=50 err=00 s1=%s s2=%s late=- words=256 "
                "st0=50 irrf=10 clr=50 pdr=0 to=0" % (tag, t, pre433, irr1, pts or ",".join(["0D0"] * 12),
                                                      seq, ent, tent, n1, n2 or n1, s1, s1))
    held = ",".join(["0D0"] * 11 + ["158"])
    mach = [ik("EC_0M", t, "0D0@3,358@300", n1="358") for t in range(3)]
    mach += [ik("EC_0S", t, "0D0@3,058@300") for t in range(3)]
    mach += [ik("EC_0I", t, "0D0@3,058@300", n1="058", ent=1, tent="301") for t in range(3)]
    mach += [ik("EC_1M", t, "0D0@3,058@300", n1="058", n2="358") for t in range(3)]
    mach += [ik("EC_1I", t, "0D0@3,058@300", n1="358", ent=1, tent="3080") for t in range(3)]
    mach += [ik("U1_0M", t, "000@3", irr1="12") for t in range(3)]
    mach += [ik("RD_0M", t, "1D0@3,0D0@20,358@300", irr1="12", n1="358") for t in range(3)]
    mach += [ik("RD_0S", t, "0D0@3,158@300,058@301") for t in range(3)]
    mach += [ik("RD_1M", t, "1D0@3", irr1="12") for t in range(3)]
    core = [ik("EC_0M", t, "0D0@3,358@4", n1="358", s1="150") for t in range(3)]
    core += [ik("EC_0S", t, "0D0@3,158@4", pts=held) for t in range(3)]
    core += [ik("EC_1M", t, "0D0@3,058@4", n1="058") for t in range(3)]
    im = parse(synth([("CAL", CAL_OK), ("IDEKI", mach)], args="/IDEKI"), "IDEKI-M.TXT")
    ic = parse(synth([("CAL", CAL_OK), ("IDEKI", core)], args="/IDEKI"), "IDEKI-C.TXT")
    em, ec = dict((e[0], e[1]) for e in ideki(im)[1]), dict((e[0], e[1]) for e in ideki(ic)[1])
    check("IDEKI: INTRQ with no status read, hidden by 0x064E polling",
          em.get("IDEKI.EC_0M.intrq") == "yes" and em.get("IDEKI.EC.status_poll") == "HIDES" and
          em.get("IDEKI.EC_0M.t_irr_med") == 300 and em.get("IDEKI.EC_0M.t_notbusy_med") == 300)
    check("IDEKI: the INT entry in the window, nIEN holds INTRQ, pending at the clear (n2 too)",
          em.get("IDEKI.EC_0I.entry") == "yes" and em.get("IDEKI.EC_0I.entry_after") == "no" and
          em.get("IDEKI.EC_1M.intrq") == "no" and em.get("IDEKI.EC_1M.pend_at_nien_clear") == "yes" and
          em.get("IDEKI.EC_0M.irr_after_status") == "0")
    check("IDEKI: an entry after the window (the nIEN clear) is not an entry in it",
          em.get("IDEKI.EC_1I.entry") == "no" and em.get("IDEKI.EC_1I.entry_after") == "yes")
    check("IDEKI: an IRR still high before the command is undecided, not no; a later rise is INTRQ",
          em.get("IDEKI.U1_0M.intrq") == "undecided" and em.get("IDEKI.RD_0M.intrq") == "yes" and
          em.get("IDEKI.RD_0M.t_irr_med") == 300)
    check("IDEKI: IRR high before the command with nIEN set and no rise is line-high",
          em.get("IDEKI.RD_1M.intrq") == "line-high")
    check("IDEKI: polling sees the rise but the IRR is not held: WITHDRAWN, not SEES",
          em.get("IDEKI.RD.status_poll") == "WITHDRAWN")
    check("IDEKI: an IRR held through the polls is SEES, no pending at the nIEN clear",
          ec.get("IDEKI.EC.status_poll") == "SEES" and ec.get("IDEKI.EC_0M.irr_after_status") == "1" and
          ec.get("IDEKI.EC_1M.pend_at_nien_clear") == "no" and im.flags == [] and ic.flags == [] and
          expect_has(im, "IDEKI.EC.status_poll HIDES "))
    def arcwords(octant_dots):
        acc = {}
        for x, y in octant_dots:
            o = y * 80 + x // 8
            acc[o & ~1] = acc.get(o & ~1, 0) | ((0x80 >> (x % 8)) << (8 * (o & 1)))
        return " ".join("%04X:%04X" % (k, v) for k, v in sorted(acc.items()))
    oct0 = [(320 + 6 - gc_arc_s(6, i), 200 + i) for i in range(int(6 / 2 ** 0.5) + 1)]
    gr = ["X GDCRUN ARC5_0 st=04 to=0 csrr=00 00 F0 00 20",
          "X GDCRUN ARC5_0 D0 %s n=5" % arcwords(oct0),
          "X GDCRUN EAD00001_D6 st=04 to=0 csrr=FD FF FF FF FF",
          "X GDCRUN EAD7FFFE_D2 st=44 to=0 csrr=02 00 F8 FF FF",
          "X GDCRUN GCH_IDLE st=0C to=0 csrr=37 7A F0 00 01",
          "X GDCRUN GCH_IDLE D0 746C:0F00 n=1", "X GDCRUN GCH_IDLE D1 n=0", "X GDCRUN GCH_IDLE D2 n=0"]
    ge = dict((e[0], e[1]) for e in gdcrun(parse(synth([("CAL", CAL_OK), ("GDCRUN", gr)]), "GDCRUN.TXT"))[1])
    check("GDCRUN: an arc_s arc, a 20-bit EAD, the GCH plane counts",
          ge.get("GDCRUN.ARC.model") == "arc_s" and ge.get("GDCRUN.EAD.width") == "20-bit" and
          ge.get("GDCRUN.GCH_IDLE.words_BRG") == "1/0/0")
    gr[1] = "X GDCRUN ARC5_0 D0 %s n=5" % arcwords(oct0[:-1] + [(oct0[-1][0] - 1, oct0[-1][1])])
    gr[3] = "X GDCRUN EAD7FFFE_D2 st=44 to=0 csrr=02 00 F0 FF FF"
    gr[2] = "X GDCRUN EAD00001_D6 st=04 to=0 csrr=FD FF F7 FF FF"
    ge = dict((e[0], e[1]) for e in gdcrun(parse(synth([("CAL", CAL_OK), ("GDCRUN", gr)]), "GDCRUN2.TXT"))[1])
    check("GDCRUN: a dot off the arc and a 19-bit EAD are reported",
          ge.get("GDCRUN.ARC.model") == "differs" and ge.get("GDCRUN.EAD.width") == "19-bit")
    pr = ["X PEGCR WR 0102 v=FF b=01 w=0001 d=00000001",
          "X PEGCR APER e0102=FE a8_wr=1054 f0_rb=FFFF f0_wr=FFFF a8_rb=FFFF",
          "X PEGCR APER e0102=01 a8_wr=1357 f0_rb=1357 f0_wr=2468 a8_rb=2468",
          "X PEGCR DUMP W 0100 " + " ".join(["00"] * 32),
          "X PEGCR DUMP A16 0100 " + " ".join(["00"] * 32)]
    pe = dict((e[0], e[1]) for e in pegcr(parse(synth([("CAL", CAL_OK), ("PEGCR", pr)]), "PEGCR.TXT"))[1])
    check("PEGCR: E0102 read-back, the aperture gate, the block dump",
          pe.get("PEGCR.WR.0102.FF") == "01" and pe.get("PEGCR.APER.FE") == "closed" and
          pe.get("PEGCR.APER.01") == "open" and pe.get("PEGCR.DUMP.W") == "00")
    check("PEGCR: the A16 dump (256 colours off: plane E) is no block expectation",
          "PEGCR.DUMP.A16" not in pe)
    kr = ["X KBDK CMD96 st0=80 tx=82 b=FC s=87 t=4700",
          "X KBDK CMD9F st0=80 tx=106 b=FAA080 s=878787 t=4843,6691,8539"]
    ke = dict((e[0], e[1]) for e in kbdk(parse(synth([("CAL", CAL_OK), ("KBDK", kr)]), "KBDK.TXT"))[1])
    check("KBDK: answers, st0, TxRDY return and byte gap",
          ke.get("KBDK.CMD96.answer") == "FC" and ke.get("KBDK.CMD9F.answer") == "FAA080" and
          ke.get("KBDK.gap_pit") == "1848/1848" and ke.get("KBDK.tx_pit") == "82/106" and
          ke.get("KBDK.CMD96.st0") == "80")
    dr = ["X DMAK PORTS p0E05=70 p0029=00",
          "X DMAK WRAP m=0 k=1 bank=03 a_ok=512 carry_ok=2 wrap_ok=512 adr=0200 p23=03 st11=04",
          "X DMAK WRAP m=1 k=1 bank=03 a_ok=512 carry_ok=512 wrap_ok=2 adr=0200 p23=04 st11=04",
          "X DMAK STALL_IDLE_L0 it_mv=0 tk_mv=0 it_st=1000 tk_st=1000 t_first=- t_tc=-",
          "X DMAK STALL_DMA_L0 it_mv=60 tk_mv=100 it_st=80 tk_st=100 t_first=1 t_tc=2"]
    de = dict((e[0], e[1]) for e in dmak(parse(synth([("CAL", CAL_OK), ("DMAK", dr)]), "DMAK.TXT"))[1])
    check("DMAK: port reads, wrap against carry by mode, the CPU stall",
          de.get("DMAK.PORTS.p0E05") == "70" and de.get("DMAK.WRAP.m0.k1") == "WRAP" and
          de.get("DMAK.WRAP.m1.k1") == "CARRY" and de.get("DMAK.STALL.L0.move_slow_pct") == "25.0"
          and de.get("DMAK.STALL.L0.hook_pct") == "20.0")
    mr = ["X MPU2 RATE T100 ack=FEFE rst=FE n=96 oth=0 span=290548 d=3060",
          "X MPU2 DITH i=0 idle=0 n=17 oth=0 span=1 d=2983,1524,1521,1592,3002,1524,1521,1592",
          "X MPU2 DITH i=1 idle=0 n=17 oth=0 span=1 d=1542,1522,1588,2999,1527,1540,1567,3021"]
    me = dict((e[0], e[1]) for e in mpu2(parse(synth([("CAL", CAL_OK), ("MPU2", mr)]), "MPU2.TXT"))[1])
    check("MPU2: the clock-to-host interval and the dither rotation",
          me.get("MPU2.DITH.i0.rot") == "0" and me.get("MPU2.DITH.i1.rot") == "1" and
          me.get("MPU2.RATE.T100.ms") == "9.956")
    check("every report() section analyser is in SECTION_ANALYSERS",
          {n for n, _ in SECTION_ANALYSERS} == {"OPNA2", "OPNA3", "AUDIT", "FDC2", "OPNA4", "AUDIT2",
                                                "MISAL", "MISAL2", "RDLAT", "PKAB", "CELLS", "K3M",
                                                "OPNIRQ", "GVST", "RAST2", "IDEKI", "GDCRUN", "PEGCR",
                                                "KBDK", "DMAK", "MPU2", "XP45F", "XP63E", "XPIDE",
                                                "XPMB", "XPMBS", "XPCB", "XPCBS", "XPBANK",
                                                "XPMBPH", "BOOTRD", "KBDR", "M640", "ONSET",
                                                "PSTOP", "VSTEP", "HF1", "LF", "IRACE", "EGCF",
                                                "P43B", "PITX", "PECHO", "KLAMP", "VCODE"})

    def ir_x(tag, ev, own, late, s0f, s17, tp=1600, ti=1000, nil=False):
        return ("X IRACE %s n=%d ev=%d own=%d late=%d s0f=%d s17=%d f0f=0 f17=0 oth=0 multi=0 to=0 left=0 "
                "pre=0 bad=0 early=0 storm=0 tp=%d ti=%d nt=0 ovec=00 kdead=0 fl=- fs=- ipo=- ipl=- ips=-" % (
                    tag, 1 if nil else ev, ev, own, late, s0f, s17, tp, ti))
    irc = parse(synth([("CAL", CAL_OK), ("IRACE", [
        ir_x("WDS_K0", 500, 400, 0, 0, 3), ir_x("WDM_K0", 240, 200, 2, 0, 0), ir_x("MKS_K0", 500, 500, 0, 0, 0),
        ir_x("CTS_K0", 500, 500, 0, 0, 0), ir_x("CTM_K0", 240, 240, 0, 0, 0),
        ir_x("NIL_S", 0, 0, 0, 0, 0, nil=True)])]), "IRACE.TXT")
    ie = dict((e[0], e[1]) for e in irace(irc)[1])
    check("IRACE: spurious / own-vector / no-race verdicts, poll-only ends and the controls reach .expect",
          ie.get("IRACE.verdict.WDS") == "SPURIOUS" and ie.get("IRACE.verdict.WDM") == "OWN-VECTOR" and
          ie.get("IRACE.verdict.MKS") == "NO-RACE" and ie.get("IRACE.WDS_K0.ends") == "97/400/0/0/3" and
          ie.get("IRACE.control.CTS") == "OK" and ie.get("IRACE.control.NIL") == "OK" and not irc.flags)
    k13 = parse(synth([("CAL", CAL_OK), ("EGCF", [
        rrow("EGCF", "R8_04A%s%s" % (p, st), 1024, 0, ns + 300.0, 300.0) for st, ns in
        (("A", 9300.0), ("B", 9200.0), ("C", 6000.0), ("D", 9300.0), ("E", 6000.0), ("F", 6000.0), ("G", 6000.0))
        for p in "02468ACE"] + [rrow("EGCF", "KOOB_3", 1024, 0, 706.0, 300.0)]),
        ("P43B", ["X P43B RAW n=65536 first=FB clr=0 chg=0 run0=0 run1=65537 v=FB:65537",
                  "X P43B VS n=16384 c0=0 n0=15000 c1=0 n1=1384 oct=0/2048,0/2048,0/2048,0/2048,0/2048,0/2048,"
                  "0/2048,0/2048"]),
        ("PITX", ["X PITX PM3C1 cnt=0000 st=36 oc=100,1465,2830,4195 wr=- it=500",
                  "X PITX PBCD cnt=0999 st=37 oc=- wr=10,135,260 it=900",
                  "X PITX PRL0 c1=0F00 c2=0F00 st=70 c3=1000 st2=30",
                  "X PITX IRQ0CW pre=01 a=00 b=00 c=01 dpre=01 d=01"]),
        ("PECHO", ["X PECHO P0149 af=04 w00=00 w5A=5A wA5=A5 wFF=FF back=04",
                   "X PECHO P0436 af=04 w00=00 w5A=5A wA5=A5 wFF=FF back=04",
                   "X PECHO M37 c0=B8 c1=00 c2=B8"]),
        ("KLAMP", ["X KLAMP L60 st0=85 tx=10 b=FA04 s=8585 t=10,20",
                   "X KLAMP L71 st0=85 tx=10 b=FA s=85 t=10",
                   "X KLAMP L60 st0=85 tx=10 b=FA05 s=8585 t=10,20"])]), "XE10S.TXT")
    ke = {}
    for fn in (egcf, p43b, pitx, pecho, klamp):
        ke.update(dict((e[0], e[1]) for e in fn(k13)[1]))
    check("XE10S: EGCF slow states, P43B never clear, the PIT count-1 and BCD periods, PRL0, IRQ0CW, "
          "PECHO echo and mode word, KLAMP queries reach .expect",
          ke.get("EGCF.verdict") == "SLOW-IN-ABD" and abs(float(ke.get("EGCF.C.even_ns", "0")) - 6000.0) < 5 and
          ke.get("P43B.RAW.class") == "NEVER-CLEAR" and ke.get("P43B.VS.class") == "NEVER-CLEAR" and
          ke.get("PITX.PM3C1.out_counts") == "10920" and ke.get("PITX.PBCD.class") == "BCD" and
          ke.get("PITX.PRL0.class") == "STOPPED" and ke.get("PITX.IRQ0CW") == "01/00/00/01/01/01" and
          ke.get("PECHO.P0149") == "00,5A,A5,FF" and ke.get("PECHO.M37") == "B8/00/B8" and
          ke.get("KLAMP.asfound.query") == "FA04" and ke.get("KLAMP.71.query") == "FA05" and not k13.flags)
    c_tcr, r_tcr = vcode_tcr()
    vt = lambda tag, p, cp: "T VCODE %s trials=5 art=1/1/1 pit=%d/%d/%d ctl_art=1/1/1 ctl_pit=%d/%d/%d" % (
        tag, p, p + 3, p + 9, cp, cp, cp + 1)
    vc = parse(synth([("CAL", CAL_OK), ("VCODE", [
        "X VCODE SMC a=11 b=22", "X VCODE PAGE a=11 b=11", "X VCODE GDC a=33 b=44", "X VCODE GDCW w=9090",
        "X VCODE FANR a=55 b=66", "X VCODE FANE a=99 b=AA", "X VCODE PEGC a=77 b=77",
        "X VCODE TCR c=%s r=%s" % (c_tcr, r_tcr), vt("K7_RAM", 24, 10), vt("K7_A8", 260, 10),
        vt("L0_RAM", 63, 11), vt("L0_A8", 1984, 11), "X VCODE STR cx=0000 fl=0046"])]), "XE10J.TXT")
    ve = dict((e[0], e[1]) for e in vcode(vc)[1])
    check("VCODE: new and stale bytes per leg, the TCR rule, the window cost against RAM",
          ve.get("VCODE.SMC") == "NEW" and ve.get("VCODE.PAGE") == "STALE" and ve.get("VCODE.GDC") == "NEW" and
          ve.get("VCODE.PEGC") == "STALE" and ve.get("VCODE.TCR") == "MATCH" and
          ve.get("VCODE.K7_A8.us") == "101.3" and ve.get("VCODE.K7_A8.x_ram") == "19.2" and
          ve.get("VCODE.STR") == "0000/0046" and not vc.flags)
    import io as _io
    report(mc, _io.StringIO())
    expect_lines(mc)
    check("MISAL: report + expect_lines flag PAST-BLANK once", [f[1] for f in mc.flags] == ["PAST-BLANK"])
    bad = parse(synth([("CAL", CAL_OK), ("K3M", ["X K3M HBL port=0060 polls=2048 art=503 runs=1x,"]),
                       ("CELLS", cl)]), "BAD.TXT")
    buf = _io.StringIO()
    report(bad, buf)
    check("a malformed K3M row: GRAMMAR on that section, CELLS still decoded",
          any(f[1] == "GRAMMAR" and "k3m analyser" in f[2] for f in bad.flags) and
          "CELLS TCRWM" in buf.getvalue() and expect_has(bad, "CELLS.TCRWM.31A.shape"))
    b8 = parse(synth([("CAL", CAL_OK), ("CELLS", ["X CELLS B8 on_rb=A55A off_rb2=FFFF"])]), "B8.TXT")
    check("CELLS B8: a row without on_rb2 is incomplete, not 'no plane store lands'",
          any("row incomplete" in t for t in cells(b8)[0]) and
          not any("no plane store lands" in t for t in cells(b8)[0]))
    import os as _os
    import tempfile as _tf
    good = synth([("CAL", CAL_OK), ("CELLS", cl)])
    torn = synth([("CAL", CAL_OK), ("CELLS", cl)], done=False)
    with _tf.TemporaryDirectory() as td:
        pa, pb = _os.path.join(td, "A.TXT"), _os.path.join(td, "B.TXT")
        open(pa, "wb").write(good)
        open(pb, "wb").write(torn)
        import contextlib as _cl
        with _cl.redirect_stdout(_io.StringIO()):
            r_same = main([pa, pa])
            r_torn = main([pa, pb])
            r_opt = main([pa, pa, "--emit-expect", _os.path.join(td, "x.expect")])
    check("two captures: clean 0, a torn one 1, --emit-expect refused 2",
          (r_same, r_torn, r_opt) == (0, 1, 2))
    def oq(tag, smp, n, rise="-", n0="-"):
        return ["X OPNIRQ %s t=%d s=%s tf=1 rise=%s n0=%s hk=- n=%s hv=- bto=0 wa=- wb=-" % (
            tag, t, ",".join(smp), rise, n0, n) for t in (1, 2, 3)]
    b0 = "1.00.30.1F:00.00.00.00"
    hi, lo = "1.29.30.00:00.08.10.00", "1.29.30.00:00.08.00.00"
    chi, clo = "0.29.30.00:00.FF.10.00", "0.29.30.00:00.FF.00.00"
    core_q = (sum((oq("T" + v, [b0, "1.%s.15.1C:01.01.10.00" % v], 1) for v in
                   ("00", "01", "02", "03", "08", "1C", "1F")), []) +
              oq("R29", [b0, hi, chi, clo], 0, "-", 1) + oq("R03", [b0, lo, clo, clo], 1, "2", 0) +
              oq("RV08", [b0, hi, hi], 32) + oq("SE0", [b0, hi, lo], 0))
    mach_q = (sum((oq("T" + v, [b0, "1.%s.15.1C:01.01.%s.00" % (v, "10" if v in ("01", "03", "1F") else "00")],
                      1 if v in ("01", "03", "1F") else 0) for v in ("00", "01", "02", "03", "08", "1C", "1F")), []) +
              oq("R29", [b0, hi, clo, clo], 1, "3", 0) + oq("R08", [b0, hi, clo, clo], 0, "-", 0) +
              oq("RV08", [b0, hi, hi], 1) +
              oq("SE0", [b0, hi, hi], 1))
    vq = {}
    for nm, rows_ in (("core", core_q), ("mach", mach_q)):
        c = parse(synth([("CAL", CAL_OK), ("OPNIRQ", rows_)]), nm)
        vq[nm] = dict((e[0], e[1]) for e in opnirq(c)[1]) if not c.flags else {}
    check("OPNIRQ: the core rows read NO-GATE, HOLD, R03 LOW, RETURNS, ENABLE-GATES",
          [vq["core"].get("OPNIRQ.verdict." + k) for k in ("tagate", "brdy.R29", "brdy.R03", "brdyidle", "enable27")]
          == ["NO-GATE", "HOLD", "LOW", "RETURNS", "ENABLE-GATES"])
    check("OPNIRQ: gated, H1, cleared, flag-holds rows read so; n and line per tag reach .expect",
          [vq["mach"].get("OPNIRQ.verdict." + k) for k in ("tagate", "brdy.R29", "brdy.R08", "brdyidle", "enable27")]
          == ["GATE", "H1", "H1", "CLEARED", "FLAG-HOLDS"] and vq["mach"].get("OPNIRQ.T00.n") == "0/0/0" and
          vq["mach"].get("OPNIRQ.R29.line") == "0100")
    def xpx(caps):
        c = parse(synth([("CAL", CAL_OK)] + caps), "XP.TXT")
        return c, dict(l.split()[:2] for l in expect_lines(c))
    xmb = ["X XPMB AF i411=00,00", "X XPMB I00 v=52,92,D2,12,52,92,D2,12 ix=00",
           "X XPMB I21 v=01,01 ix=21", "X XPMB I82 v=01,01 ix=82",
           "RESTORE XPMB IDX_0411 was=00 now=00 kind=readback OK"]
    xcb = ["X XPCB AF i0b00=0069,0069", "X XPCB I0069 v=28,28 ix=0069", "X XPCB I0050 v=00,00 ix=0050"]
    xid = ["X XPIDE AUX p430=40,40 p435=00,00", "X XPIDE COLD f0=89,89",
           "X XPIDE FF t=1 f0=89,A9", "X XPIDE FF t=2 f0=89,A9", "X XPIDE FF4 t=1 f0=89,A9,89,A9",
           "X XPIDE FFEND t=1 f0=89,A9", "X XPIDE AUX2 p430=40,40 p435=00,00",
           "RESTORE XPIDE F1_THEN_F0_PAIR was=- now=- kind=self OK"]
    xs = ["X XPMBS AF i411=00,00", "X XPMBS S01 v=" + ",".join(["FF"] * 15)] + [
        "X XPMBS S%X0 v=%s" % (h, ",".join((["FF", "01"] if h == 2 else ["FF", "FF"]) + ["FF"] * 14))
        for h in range(1, 16)] + ["X XPMBS POST v=" + ",".join(["FF"] * 6 + ["FF", "00"] + ["FF"] * 14)]
    cm, em = xpx([("XP45F", ["X XP45F RD port=045F v=0B,0B,0B,0B"]), ("XPIDE", xid), ("XPMB", xmb),
                  ("XPCB", xcb), ("XPMBS", xs)])
    check("XPORT: a machine-like capture decodes clean", not cm.errors())
    check("XPORT: 045F, the IDE flip-flop, the 00h sequence, 69h",
          em.get("XP45F.045F") == "0B" and em.get("XPIDE.ff.verdict") == "FLIPFLOP" and
          em.get("XPIDE.primary") == "present" and em.get("XPIDE.secondary") == "absent" and
          em.get("XPIDE.FF4.bit5") == "0101" and em.get("XPMB.I00.seq") == "DOC-SEQUENCE" and
          em.get("XPMB.index_readback") == "yes" and em.get("XPCB.I0069") == "28" and
          any("INT41" in t and "present" in t for t in xpcb(cm)[0]))
    check("XPORT: the sweep's live index and a POST change",
          em.get("XPMBS.live") == "21=01" and em.get("XPMBS.post_changed") == "yes")
    cc, ec = xpx([("XP45F", ["X XP45F RD port=045F v=FF,FF,FF,FF"]),
                  ("XPIDE", [x.replace("A9", "89") for x in xid]),
                  ("XPMB", [x.replace("52,92,D2,12,52,92,D2,12", "FF,FF,FF,FF,FF,FF,FF,FF")
                            .replace("ix=21", "ix=FF").replace("ix=82", "ix=FF").replace("ix=00", "ix=FF")
                            for x in xmb])])
    check("XPORT: a core-like capture reads open, SAME, no index read-back",
          ec.get("XP45F.045F") == "FF" and ec.get("XPIDE.ff.verdict") == "SAME" and
          ec.get("XPMB.I00.seq") == "OPEN" and ec.get("XPMB.index_readback") == "no")
    check("XPORT: xp_mb_seq finds the phase", xp_mb_seq([0x92, 0xD2, 0x12, 0x52]) == 2 and
          xp_mb_seq([0x12, 0x12]) is None)
    # the unified session (XUNI): the committed Xe10 and core captures decode clean, and the
    # divergences docs/probes/XUNI-XE10-decode.txt reports come out of the analysers
    pdir = _os.path.join(_os.path.dirname(_os.path.abspath(__file__)), "..", "..", "..", "docs", "probes")
    xu = {}
    for side, pat in (("x", "XUNI-XE10-%s.TXT"), ("c", _os.path.join("core", "XUNI-CORE-6fe99a325s10-%s.TXT"))):
        for f in ("XPBANK", "XPMBPH", "BOOTC", "BOOTW", "KBDR", "ONSET", "PSTOP", "VSTEP", "HF1", "LF"):
            fp = _os.path.join(pdir, pat % f)
            if _os.path.exists(fp):
                c = parse(open(fp, "rb").read(), fp)
                xu[side, f] = (c, dict((e[0], e[1]) for _, fn in SECTION_ANALYSERS for e in fn(c)[1]))
    check("XUNI: the 20 committed captures are present", len(xu) == 20)
    check("XUNI: no GRAMMAR flag in any", all(not any(fl[1] == "GRAMMAR" for fl in c.flags)
                                             for c, _ in xu.values()))

    def xv(side, f, k):
        return xu.get((side, f), (None, {}))[1].get(k)
    check("XUNI XPBANK: 0x0430 reads 40 on the Xe10, 41 on the core, neither follows 0x0432",
          xv("x", "XPBANK", "XPBANK.p430") == "40" and xv("c", "XPBANK", "XPBANK.p430") == "41" and
          xv("x", "XPBANK", "XPBANK.p430_vs_0432") == "CONSTANT" ==
          xv("c", "XPBANK", "XPBANK.p430_vs_0432"))
    check("XUNI XPMBPH: an index write restarts 0x0413 on the Xe10, not on the core",
          xv("x", "XPMBPH", "XPMBPH.A") == "RESTART" == xv("x", "XPMBPH", "XPMBPH.S") and
          xv("c", "XPMBPH", "XPMBPH.A") == "CONTINUE" == xv("c", "XPMBPH", "XPMBPH.S"))
    check("XUNI BOOTRD: the first boot pass reads A468 08 A46A B0 0430 40 (core 00 B2 41)",
          [xv("x", "BOOTC", "BOOTRD.R1." + k) for k in ("a468", "a46a", "p430")] == ["08", "B0", "40"] and
          [xv("c", "BOOTC", "BOOTRD.R1." + k) for k in ("a468", "a46a", "p430")] == ["00", "B2", "41"])
    check("XUNI PSTOP/VSTEP: the read-backs B0 against B1, 01,00,01 against 81,81,81",
          xv("x", "PSTOP", "PSTOP.PDCMU.rb") == "B0" and xv("c", "PSTOP", "PSTOP.PDCMU.rb") == "B1" and
          xv("x", "VSTEP", "VSTEP.VS101.rb") == "01,00,01" and
          xv("c", "VSTEP", "VSTEP.VS101.rb") == "81,81,81")
    check("XUNI KBDR: the Xe10's 0x9C answers and delay, the core's 500/50 ms repeat",
          xv("x", "KBDR", "KBDR.P00.a9c") == "FA" and xv("x", "KBDR", "KBDR.P40.a9c") == "FC" and
          xv("x", "KBDR", "KBDR.P--.delay_ms") == "498.3" and
          xv("c", "KBDR", "KBDR.P00.delay_ms") == "500.0" and
          xv("c", "KBDR", "KBDR.P00.interval_ms") == "50.0")
    kg = parse(synth([("CAL", CAL_OK), ("KBDR", [
        "X KBDR P00 a9c=FA ap=FA try=12 n=6 b=1D,9D,1D,9D,1D,9D t=0,153600,153840,168960,169200,184320"])]),
        "KG.TXT")
    ke = dict((e[0], e[1]) for e in kbdr(kg)[1])
    check("KBDR (XE10G): try= kept, delay and interval from the breaks",
          ke.get("KBDR.P00.try") == "12" and ke.get("KBDR.P00.delay_ms") == "500.0" and
          ke.get("KBDR.P00.interval_ms") == "50.0")
    kb = parse(synth([("CAL", CAL_OK), ("KBDR", ["X KBDR P00 a9c=FA ap=FA n=3 b=1D,9D t=0,5"])]), "KB.TXT")
    kbdr(kb)
    check("KBDR: n= that disagrees with b=/t= is a GRAMMAR flag", any(f[1] == "GRAMMAR" for f in kb.flags))
    mg = parse(synth([("CAL", CAL_OK), ("M640", [
        "STATE M640 imr_s=75 p00BE=FE p00C8=80 p00CC=64",
        "X M640 RST w=98 sis=C000,C101,C202,C303,80 msr=80",
        "X M640 S18U0 w=18 sis=80 st3=28 stage=0 msr=80 cc=74:0,64:316",
        "X M640 S00U1 w=00 sis=80 st3=FF stage=3 msr=10 cc=-"])]), "M640.TXT")
    me6 = dict((e[0], e[1]) for e in m640(mg)[1])
    check("M640: a clean capture, ST3, the stage a failure stopped at, 0xCC's first value",
          not mg.errors() and me6.get("M640.S18U0.st3") == "28" and me6.get("M640.S18U0.cc") == "74" and
          me6.get("M640.S00U1.stage") == "3" and me6.get("M640.RST.sis") == "C000,C101,C202,C303,80" and
          any("RDY=1 T0=0 TS=1" in t for t in m640(mg)[0]))
    print("SELFTEST %s" % ("PASS" if not fails else "FAIL (%d)" % len(fails)))
    return 0 if not fails else 1


def check_source(path):
    """The build's forward-.equ guard (R14): GAS assembles an Intel-syntax operand naming a
    symbol that is not yet defined as a MEMORY operand, so `add si, SIZE` before
    `.equ SIZE, 10` silently becomes `add si, [10]`. Expand the .include tree in assembly
    order and fail on any use of an .equ name before its definition."""
    import os
    lines = []

    def expand(p):
        base = os.path.dirname(p)
        for n, raw in enumerate(open(p, encoding="ascii", errors="replace"), 1):
            m = re.match(r'\s*\.include\s+"([^"]+)"', raw)
            if m:
                expand(os.path.join(base, m.group(1)))
            else:
                lines.append((p, n, raw))
    expand(path)
    defs = {}
    for i, (_, _, raw) in enumerate(lines):
        m = re.match(r"\s*\.equ\s+(\w+)\s*,", raw)
        if m and m.group(1) not in defs:
            defs[m.group(1)] = i
    bad = 0
    in_comment = False
    for i, (p, n, raw) in enumerate(lines):
        code = raw
        if in_comment:
            if "*/" not in code:
                continue
            code = code.split("*/", 1)[1]
            in_comment = False
        code = re.sub(r"/\*.*?\*/", " ", code)
        if "/*" in code:
            code, in_comment = code.split("/*", 1)[0], True
        code = re.sub(r'"[^"]*"', " ", code)
        for w in set(re.findall(r"\b[A-Za-z_]\w*\b", code)):
            if w in defs and defs[w] > i:
                print("%s:%d: %s used before its .equ (line %s)" % (p, n, w, lines[defs[w]][1]))
                bad += 1
    print("check-source %s: %d .equ names, %s" % (path, len(defs),
                                                 "OK" if not bad else "%d forward uses" % bad))
    return 1 if bad else 0


def main(argv):
    args, opts = [], {"band": 10.0}
    it = iter(argv)
    for a in it:
        if a == "--selftest":
            return selftest()
        if a == "--stamp":
            return do_stamp(next(it))
        if a == "--check-source":
            return check_source(next(it))
        if a in ("--emit-expect", "--binary", "--band"):
            opts[a[2:]] = next(it)
        elif a == "--force":
            opts["force"] = True
        elif a.startswith("-"):
            print(__doc__)
            return 2
        else:
            args.append(a)
    if not args or len(args) > 2:
        print(__doc__)
        return 2
    if len(args) == 2 and ("emit-expect" in opts or "binary" in opts):
        print("--emit-expect and --binary take ONE capture (two captures are compared)")
        return 2
    caps = [parse(open(p, "rb").read(), p) for p in args]
    if len(caps) == 2:
        for c in caps:
            for f in c.errors():
                print("%s: line %d %s %s" % (c.name, *f))
        rc = compare(caps[0], caps[1], float(opts["band"]), opts.get("force", False))
        return rc if rc else (1 if any(c.errors() for c in caps) else 0)
    cap = caps[0]
    if "binary" in opts:
        _, sha, crc = stamp_fields(open(opts["binary"], "rb").read())
        h = cap.header or {}
        ok = h.get("sha", "").lower() == sha and h.get("crc", "").upper() == crc
        print("binary %s sha=%s crc=%s: %s" % (opts["binary"], sha, crc,
                                               "MATCHES the capture" if ok else "DOES NOT MATCH"))
        if not ok:
            cap.flag(0, "IMAGE-CORRUPT", "capture sha/crc differ from %s" % opts["binary"])
    report(cap)
    if "emit-expect" in opts:
        lines = expect_lines(cap)
        with open(opts["emit-expect"], "w") as f:
            f.write("# derived from %s by xe10t_decode.py; name value unit source method\n" %
                    cap.name.rsplit("/", 1)[-1])
            f.write("".join(l + "\n" for l in lines))
        print("wrote %d expect lines to %s" % (len(lines), opts["emit-expect"]))
    return 1 if cap.errors() else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
