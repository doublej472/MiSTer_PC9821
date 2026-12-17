#!/usr/bin/env python3
"""rhyen_decode - check a RHYEN transcript and read its line-out recording.

RHYEN (tools/hwprobe/rhyen/rhyen.s) runs the scripts its seg_list names, one 1.6 s slot each: the
2756 Hz PCM marker, a silence, two passes of the tests and their references, an FM reference and
a silence. Every write is logged with its ARTIC time from the slot start, so each window below is
placed from the logged write, not from the table.

USAGE
  rhyen_decode.py --check RHYEN.TXT          the transcript against the probe's scripts
  rhyen_decode.py RHYEN.TXT RECORDING        per-segment L/R levels and the verdicts Q1-Q4
  rhyen_decode.py --selftest                 synthetic transcripts and recordings of four models

THE QUESTIONS AND THEIR SEGMENTS (pan: 0x18-0x1D and 0xB4 bit 7 L, bit 6 R)
  Q1  b_pan: SD pan L written open, R written closed, keyed after reopening: L = the closed
      write was lost ("drop"), R = it was kept ("stored"). b_tl: TL 3F open, 1F closed (-24 dB):
      the level of the TL-3F reference = "drop", of the TL-1F reference = "stored".
  Q2  c_cycle: TL 1F and pan L, a close/open cycle, keyed without rewriting: "kept" (L at the
      TL-1F level), "TL reset" (L, 15 dB or more below it), "pan reset" (silent).
      d_close: the cymbal keyed open, closed 60 ms in, reopened 200 ms later: while closed it
      "continues" or is "cut"; after reopening its tail "resumes" (the chip kept playing, only
      the output was muted) or stays "silent" (keyed off); a later key "sounds" or not.
  Q3  c_key: the cymbal keyed while closed, the extension opened 100 ms later: its tail sounds
      ("mute": the key was kept and ran) or not ("drop").
  Q4  e_store: FM channel 1 pan L open, R closed, played open: "drop" / "stored". e_closed: pan
      L, played closed: "pan" (L only) or "mono" (both); e_cw: R written closed, played closed.
      f_off against f_on, by shape (sides and level): does 0x29 bit 7 change what the key F4
      plays at all ("no-gate" makes f_store inconclusive); f_store: 0x29 <- 00 open, 80 closed,
      the key F4 played open: shaped like f_off = "drop", like f_on = "stored". An f_off on
      channel 1's side alone at e_l's level is read as channel 1 keyed through the 3-channel
      key alias (0x29 bit 7 clear: the key's channel bit 2 does not count, YM2608-LLE
      fmopna_impl.c:940-944), an inference the report labels as such.

LEVELS. The recording is band-limited to 20 Hz-20 kHz first (the whole take, in the frequency
domain), so a sub-20 Hz shift from the volume IC does not read as signal. A drum's level is the
RMS over [key - 10 ms, key + 90 ms] (SD, power-averaged over the segment's hits) or over the
named window (the cymbal); an FM tone's is the flat-top single-frequency projection over 0.15-
0.85 s after its key-on. Each test is judged against the references of its own pass.
"""

import math
import re
import subprocess
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
SRC = HERE / "rhyen.s"
ARTIC_HZ = 307200.0
SLOT = 491520
PCM_RATE = 44100.0
MARK_HZ = PCM_RATE * 16 / 256
FM_HZ = 440.104
FLATTOP = (0.21557895, 0.41663158, 0.277263158, 0.083578947, 0.006947368)
FM_WIN = (0.15, 0.85)
SD_WIN = (-0.010, 0.090)
BAND = (20.0, 20000.0)

DROP_SET = set(range(0x10, 0x20)) | {0x22, 0x29, 0xB4, 0xB5, 0xB6, 0xB7}
ALL_OFF = [("W", 0x28, 0x00), ("W", 0x28, 0x04), ("W", 0x07, 0xBF), ("W", 0x08, 0x00),
           ("W", 0x09, 0x00), ("W", 0x0A, 0x00), ("W", 0x10, 0xFF), ("W", 0x27, 0x00)]
LINES_ZERO = [("P", 0xA466, s << 5) for s in range(8)]


def ticks(ms):
    return ms * 3072 // 10


def fm_prog(bank, pan):
    b = "X" if bank else "W"

    def q(r, v):
        return [(b, r + 4 * k, v) for k in range(4)]
    return ([("W", 0x22, 0), ("W", 0x27, 0), ("W", 0x28, 4 * bank)] + q(0x30, 1) +
            [(b, 0x40, 0x00), (b, 0x44, 0x7F), (b, 0x48, 0x7F), (b, 0x4C, 0x7F)] + q(0x50, 0x1F) +
            q(0x60, 0) + q(0x70, 0) + q(0x80, 0x0F) + q(0x90, 0) +
            [(b, 0xB0, 0x07), (b, 0xB4, pan), (b, 0xA0, 0x08), (b, 0xA4, 0x2A), (b, 0xA0, 0x08)])


def pcm_mark(fmt):
    return [("P", 0xA468, 0), ("P", 0xA468, 8), ("P", 0xA468, 0), ("P", 0xA46A, fmt),
            ("P", 0xA466, 0xA0), ("P", 0xA468, 0x80), ("P", 0xA468, 0), ("P", 0xA468, 8),
            ("P", 0xA468, 0)]


# ---------------------------------------------------------------- the probe's scripts

MACROS = {
    "OPEN_EXT": [("OPP", ["0x01"])],
    "CLOSE_EXT": [("OPW", ["0x0B", "0x00"]), ("OPP", ["0x00"])],
    "HEAD": [("OPEN_EXT", []), ("OPSUB", ["0", "0"])],
    "TAIL": [("OPAT", ["1400"]), ("OPEN_EXT", []), ("OPSUB", ["0", "0"]), ("OPEND", [])],
}


def num(s):
    s = s.strip()
    m = re.fullmatch(r"\(0x80 \| (\S+)\)", s)
    return 0x80 | int(m.group(1), 0) if m else int(s, 0)


def expand(name, args):
    if name in MACROS:
        out = []
        for n, a in MACROS[name]:
            out += expand(n, a)
        return out
    if name == "HIT":
        b = int(args[0], 0)
        return [("w", "W", 0x10, 0x80 | b), ("dly", ticks(1)), ("w", "W", 0x10, b)]
    if name == "OPW":
        return [("w", "W", num(args[0]), num(args[1]))]
    if name == "OPX":
        return [("w", "X", num(args[0]), num(args[1]))]
    if name == "OPP":
        return [("w", "P", 0xA460, num(args[0]))]
    if name == "OPAT":
        return [("at", ticks(int(args[0])))]
    if name == "OPDLY":
        return [("dly", ticks(int(args[0])))]
    if name == "OPSUB":
        return [("sub", int(args[0], 0), int(args[1], 0))]
    if name == "OPEND":
        return [("end",)]
    raise ValueError(f"unknown script op {name}")


def load_table(src=SRC):
    """{script name: [ops]} and the run: [(script name, number)] in order."""
    lines = Path(src).read_text().splitlines()
    scripts, cur, on = {}, None, False
    for line in lines:
        code = re.sub(r"/\*.*?\*/", "", line).strip()
        if code == "scripts:":
            on = True
            continue
        if code == "scripts_end:":
            break
        if not on or not code:
            continue
        m = re.fullmatch(r"(scr_\w+):", code)
        if m:
            cur = m.group(1)[4:]
            scripts[cur] = []
            continue
        parts = code.split(None, 1)
        args = [a.strip() for a in parts[1].split(",")] if len(parts) > 1 else []
        scripts[cur] += expand(parts[0], args)
    macro, run, where = [], [], None
    for line in lines:
        code = re.sub(r"/\*.*?\*/", "", line).strip()
        if code == ".macro PASS":
            where = macro
            continue
        if code == ".endm" and where is macro:
            where = None
            continue
        if code == "seg_list:":
            where = run
            continue
        if code == "seg_list_end:":
            break
        if where is None:
            continue
        if code == "PASS":
            where += macro
            continue
        m = re.fullmatch(r"\.word\s+scr_(\w+)", code)
        if m:
            where.append([m.group(1), None])
        m = re.fullmatch(r"\.byte\s+(\w+),\s*0", code)
        if m and where:
            where[-1][1] = int(m.group(1), 0)
    return scripts, [tuple(r) for r in run]


def script_writes(ops, fmt):
    """The writes a script logs, each with its timing rule: (type, reg, val, at, dly)."""
    out, at, dly = [], None, None
    for op in ops:
        if op[0] == "at":
            at = op[1]
        elif op[0] == "dly":
            dly = op[1]
        elif op[0] in ("w", "sub"):
            ws = ([op[1:]] if op[0] == "w" else
                  ALL_OFF if op[1] == 0 else fm_prog(op[1] - 1, op[2]) if op[1] in (1, 2) else pcm_mark(fmt))
            for k, w in enumerate(ws):
                out.append((w[0], w[1], w[2], at if k == 0 else None, dly if k == 0 else None))
                at = dly = None
    return out


# ---------------------------------------------------------------- the transcript

SEG_RE = re.compile(r"^SEG ([0-9A-F]{2}) t=([0-9A-F]{8}) s=([0-9A-F]{2})$")
WX_RE = re.compile(r"^  ([WX]) ([0-9A-F]{2}) ([0-9A-F]{2}) @([0-9A-F]{6})$")
P_RE = re.compile(r"^  P ([0-9A-F]{4}) ([0-9A-F]{2}) @([0-9A-F]{6})$")
PCM_RE = re.compile(r"^  PCM frames=([0-9A-F]{6}) empty=([0-9A-F]{6}) drain=([0-9A-F]{6})$")
END_RE = re.compile(r"^  ENDSEG art=([0-9A-F]{6}) bio=([0-9A-F]{4})$")


def bio_note(text):
    """A note when every ENDSEG's bio field is 0000: the 0040:006C word is the IBM-PC BIOS tick
    count, which the PC-98 BIOS does not keep, so the field checks nothing (None otherwise)."""
    bios = [int(m.group(2), 16) for m in (END_RE.match(ln.rstrip("\r")) for ln in text.splitlines()) if m]
    if bios and not any(bios):
        return (f"NOTE: all {len(bios)} ENDSEG bio fields read 0000 (the IBM-PC tick word at 0040:006C, "
                "not a PC-98 counter): the slot length is checked against the ARTIC alone")
    return None


def parse(text):
    d = dict(setup=None, setup_w=[], segs=[], restore_w=[], restore=None, done=False, lost=0)
    sect, cur = None, None
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        if line.startswith("BEGIN:"):
            sect = line[6:]
            continue
        if line == "RHYEN DONE":
            d["done"] = True
        if line.startswith("SETUP "):
            d["setup"] = dict(re.findall(r"([a-z0-9-]+(?:\(sel FF\))?)=([0-9A-F]{2})", line))
        if line.startswith("RESTORE imr(saved,now)="):
            d["restore"] = line
        if line.startswith("  LOGLOST"):
            d["lost"] += 1
        m = SEG_RE.match(line)
        if m:
            cur = dict(n=int(m.group(1), 16), t=int(m.group(2), 16), s=int(m.group(3), 16), w=[],
                       pcm=None, end=None)
            d["segs"].append(cur)
            continue
        w = None
        m = WX_RE.match(line)
        if m:
            w = (m.group(1), int(m.group(2), 16), int(m.group(3), 16), int(m.group(4), 16))
        m = P_RE.match(line)
        if m:
            w = ("P", int(m.group(1), 16), int(m.group(2), 16), int(m.group(3), 16))
        if w:
            {"SETUP": d["setup_w"], "RESTORE": d["restore_w"]}.get(
                sect, cur["w"] if cur is not None else d["setup_w"]).append(w)
        m = PCM_RE.match(line)
        if m and cur is not None:
            cur["pcm"] = [int(g, 16) for g in m.groups()]
        m = END_RE.match(line)
        if m and cur is not None:
            cur["end"] = int(m.group(1), 16)
    return d


def check(text, src=SRC):
    scripts, run = load_table(src)
    d = parse(text)
    bad = []
    if not d["done"]:
        bad.append("no RHYEN DONE line")
    if d["setup"] is None:
        return bad + ["no SETUP line"]
    if d["lost"]:
        bad.append(f"{d['lost']} LOGLOST lines: the write log overflowed")
    fmt = int(d["setup"].get("fmt", "00"), 16)
    if [w[:3] for w in d["setup_w"]] != LINES_ZERO + ALL_OFF:
        bad.append("SETUP writes are not every 0xA466 line at 0 and every source off")
    segs = d["segs"]
    if len(segs) != len(run):
        bad.append(f"{len(segs)} segments, seg_list has {len(run)}")
    for i, (s, (name, sid)) in enumerate(zip(segs, run)):
        tag = f"SEG {i:02X} ({name})"
        if s["n"] != i or s["s"] != sid:
            bad.append(f"{tag}: numbered {s['n']:02X} s={s['s']:02X}, expected {i:02X} s={sid:02X}")
        want = script_writes(scripts[name], fmt)
        got = s["w"]
        if [w[:3] for w in got] != [w[:3] for w in want]:
            k = next((k for k, (a, b) in enumerate(zip(got, want)) if a[:3] != b[:3]),
                     min(len(got), len(want)))
            bad.append(f"{tag}: write {k} is {got[k][:3] if k < len(got) else None}, the script says "
                       f"{want[k][:3] if k < len(want) else None}")
            continue
        for k, (g, w) in enumerate(zip(got, want)):
            if k and g[3] < got[k - 1][3]:
                bad.append(f"{tag}: write {k} is logged before the one ahead of it")
            if w[3] is not None and not w[3] <= g[3] <= w[3] + 1536:
                bad.append(f"{tag}: write {k} at {g[3] / ARTIC_HZ * 1000:.1f} ms, due at "
                           f"{w[3] / ARTIC_HZ * 1000:.1f} ms")
            if w[4] is not None and not w[4] <= g[3] - got[k - 1][3] <= w[4] + 1536:
                bad.append(f"{tag}: write {k} {(g[3] - got[k - 1][3]) / ARTIC_HZ * 1000:.2f} ms after "
                           f"the one before, the script waits {w[4] / ARTIC_HZ * 1000:.2f} ms")
        if s["end"] is None:
            bad.append(f"{tag}: no ENDSEG line")
            continue
        if not SLOT <= s["end"] <= SLOT + 15360:
            bad.append(f"{tag}: the slot is {s['end'] / ARTIC_HZ:.3f} s, designed {SLOT / ARTIC_HZ:.3f} s")
        if i + 1 < len(segs):
            gap = segs[i + 1]["t"] - s["t"] - s["end"]
            if not 0 <= gap < 30720:
                bad.append(f"{tag}: the next segment starts {gap / ARTIC_HZ * 1000:.1f} ms after ENDSEG")
        if name == "mark":
            if s["pcm"] is None or s["pcm"][1] != 0 or s["pcm"][2] == 0xFFFFFF:
                bad.append(f"{tag}: the marker's PCM feed underran or never drained: {s['pcm']}")
    a460 = int(d["setup"].get("a460", "00"), 16)
    want = ([("P", 0xA460, 1)] + ALL_OFF + [("W", 0x29, 0), ("P", 0xA468, 0), ("P", 0xA468, 8),
                                             ("P", 0xA468, 0), ("P", 0xA46A, int(d["setup"].get("a46a", "00"), 16)),
                                             ("P", 0xA468, int(d["setup"].get("a468", "00"), 16))]
            + LINES_ZERO + [("P", 0xA460, a460 & 3)])
    if [w[:3] for w in d["restore_w"]] != want:
        bad.append("RESTORE writes are not the probe's put-back sequence")
    imr = d["restore"]
    if imr is None or imr.split("=")[1].split()[:1] != imr.split("=")[1].split()[1:2]:
        bad.append(f"the IMR replay is missing or did not read back: {imr}")
    return bad


# ---------------------------------------------------------------- the recording

def load(path):
    p = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries",
                        "stream=sample_rate,channels", "-of", "csv=p=0", path],
                       capture_output=True, text=True)
    if p.returncode != 0:
        sys.exit(f"ffprobe failed on {path}")
    sr, ch = (int(v) for v in p.stdout.strip().split(",")[:2])
    if ch != 2:
        sys.exit(f"{path}: {ch} channels; the measurement needs the stereo line out")
    p = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-acodec", "pcm_f32le", "-"],
                       capture_output=True)
    if p.returncode != 0:
        sys.exit(f"ffmpeg failed on {path}")
    return np.frombuffer(p.stdout, dtype="<f4").reshape(-1, 2).T.astype(np.float64), sr


def bandlimit(x, sr, band=BAND):
    """The take through 20 Hz-20 kHz, flat between them, with raised-cosine skirts down to 10 Hz
    and up to 22 kHz (a brick wall's 1/t ringing would put a hit's onset ahead of its key)."""
    n = x.shape[1]
    f = np.fft.rfftfreq(n, 1.0 / sr)
    lo, hi = band
    h = np.clip((f - lo / 2) / (lo / 2), 0, 1)
    h = np.where(f > hi, np.clip(1 - (f - hi) / 2000.0, 0, 1), h)
    h = 0.5 - 0.5 * np.cos(np.pi * h)
    return np.fft.irfft(np.fft.rfft(x, axis=1) * h, n=n, axis=1)


def db(v):
    return 20.0 * math.log10(max(float(v), 1e-12))


def rms(x, sr, a, b):
    seg = x[max(0, int(round(a * sr))):max(0, int(round(b * sr)))]
    return float(np.sqrt(np.mean(seg ** 2))) if len(seg) else 0.0


def tone(x, sr, a, b, f):
    seg = x[int(round(a * sr)):int(round(b * sr))]
    n = len(seg)
    k = np.arange(n)
    w = sum(c * (-1) ** j * np.cos(2 * np.pi * j * k / (n - 1)) for j, c in enumerate(FLATTOP))
    ph = 2 * np.pi * f * k / sr
    return 2.0 * math.hypot(np.dot(seg * w, np.cos(ph)), np.dot(seg * w, np.sin(ph))) / np.sum(w)


def envelope(x, sr, ms=5.0):
    """5 ms RMS of the take less its causal 10 ms running mean (a slow shift drops out, and
    nothing moves ahead of an onset as it would through a zero-phase filter)."""
    L = int(sr * 0.010)
    c = np.cumsum(np.pad(x, ((0, 0), (L, 0))), axis=1)
    x = x - (c[:, L:] - c[:, :-L]) / L
    n = int(sr * ms / 1000)
    m = len(x[0]) // n
    return np.sqrt((x[:, :m * n].reshape(2, m, n) ** 2).mean(axis=2)).max(axis=0), n


def onset(env, n, sr, a, b, thr):
    i0, i1 = max(0, int(a * sr / n)), min(len(env), int(b * sr / n))
    hit = np.nonzero(env[i0:i1] > thr)[0]
    return None if len(hit) == 0 else (i0 + hit[0]) * n / sr


def events(seg):
    """The segment's writes as (type, reg, val, seconds from the run start)."""
    return [(w[0], w[1], w[2], (seg["t"] + w[3]) / ARTIC_HZ) for w in seg["w"]]


def keys(seg, bits):
    return [t for ty, r, v, t in events(seg) if ty == "W" and r == 0x10 and v == bits]


def fm_key(seg):
    return next(t for ty, r, v, t in events(seg) if ty == "W" and r == 0x28 and v in (0xF0, 0xF4))


def a460(seg, v):
    return [t for ty, r, val, t in events(seg) if ty == "P" and r == 0xA460 and val == v]


ALIGN = {"fmref": "fm", "e_l": "fm", "e_r": "fm", "f_on": "fm", "sd_both": "sd", "sd_l": "sd", "sd_r": "sd"}


def align(d, run, x, sr):
    """The recording time of ARTIC second s is a + b * s."""
    env, n = envelope(x, sr)
    loud = env.max()
    mark = next(t for ty, r, v, t in events(d["segs"][0]) if ty == "P" and r == 0xA468 and v == 0x80)
    t, first = 0.0, None
    while first is None:
        o = onset(env, n, sr, t, len(env) * n / sr, loud * 0.1)
        if o is None:
            sys.exit("SEG 00's 2756 Hz marker not found in the recording")
        if max(tone(x[c], sr, o + 0.1, o + 0.6, MARK_HZ) for c in (0, 1)) > 0.5 * loud:
            first = o
        t = o + 0.2
    pts = [(mark, first)]
    a, b = first - mark, 1.0
    for s, (name, _sid) in zip(d["segs"], run):
        kind = ALIGN.get(name)
        if not kind:
            continue
        for k in ([fm_key(s)] if kind == "fm" else keys(s, 0x02)):
            guess = a + b * k
            o = onset(env, n, sr, guess - 0.15, guess + 0.15, loud * 0.01)
            if o is None:
                continue
            pts.append((k, o))
            ts, os_ = np.array(pts).T
            if len(pts) > 2:
                b, a = np.polyfit(ts, os_, 1)
            else:
                a = os_[-1] - b * ts[-1]
    ts, os_ = np.array(pts).T
    return a, b, len(pts), float(np.max(np.abs(os_ - (a + b * ts))))


def measure(d, run, x, sr):
    a, b, npts, resid = align(d, run, x, sr)
    x = bandlimit(x, sr)

    def lv(t0, t1, kind="rms"):
        lo, hi = a + b * t0, a + b * t1
        if kind == "fm":
            return [db(tone(x[c], sr, lo, hi, FM_HZ)) for c in (0, 1)]
        return [db(rms(x[c], sr, lo, hi)) for c in (0, 1)]

    rows = []
    for i, (s, (name, _sid)) in enumerate(zip(d["segs"], run)):
        row = dict(i=i, name=name, seg=s)
        t0 = s["t"] / ARTIC_HZ
        if name == "floor":
            row["L"], row["R"] = lv(t0 + 0.2, t0 + 1.2)
            row["fm"] = lv(t0 + 0.25, t0 + 0.95, "fm")
        elif name in ("fmref", "e_l", "e_r", "e_closed", "e_store", "e_cw", "f_on", "f_off", "f_store"):
            k = fm_key(s)
            row["L"], row["R"] = lv(k + FM_WIN[0], k + FM_WIN[1], "fm")
        elif name.startswith(("sd_", "b_", "c_cycle")):
            p = [[10 ** (v / 10) for v in lv(k + SD_WIN[0], k + SD_WIN[1])] for k in keys(s, 0x02)]
            row["L"], row["R"] = (10 * math.log10(max(np.mean([q[c] for q in p]), 1e-24)) for c in (0, 1))
        elif name in ("top_ref", "c_key", "d_close"):
            row["key"] = keys(s, 0x04)
            row["close"] = a460(s, 0x00)
            row["open"] = [t for t in a460(s, 0x01) if t > row["key"][0]]
        rows.append(row)
    return dict(rows=rows, a=a, b=b, ppm=(b - 1) * 1e6, npts=npts, resid=resid, lv=lv)


def rel_class(level, ref, floor):
    if level <= floor + 6 or level - ref <= -35:
        return "silent"
    return "same" if level - ref >= -6 else "partial"


def rekey_class(level, ref, floor):
    """a later key without rewriting: sounds / silent, or partial (6-35 dB under the reference)"""
    return {"same": "sounds", "silent": "silent"}.get(rel_class(level, ref, floor), "partial")


def side(L, R, fl):
    if L <= fl[0] + 15 and R <= fl[1] + 15:
        return "silent"
    if L - R >= 20:
        return "L"
    if R - L >= 20:
        return "R"
    return "LR" if abs(L - R) <= 6 else "unclear"


def pmean(*v):
    return 10 * math.log10(np.mean([10 ** (u / 10) for u in v]))


def verdicts(m):
    """One verdict dict per pass, with the numbers behind each."""
    rows, lv = m["rows"], m["lv"]
    floors = [r for r in rows if r["name"] == "floor"]
    fl = (max(r["L"] for r in floors), max(r["R"] for r in floors))
    flfm = (max(r["fm"][0] for r in floors), max(r["fm"][1] for r in floors))
    fl_m = pmean(*fl)
    passes, cur = [], None
    for r in rows:
        if r["name"] == "fmref" and r["i"] > 0 and r["i"] < len(rows) - 1:
            cur = {}
            passes.append(cur)
        if cur is not None:
            cur.setdefault(r["name"], []).append(r)
    out = []
    for p in passes:
        v, why = {}, {}
        g = lambda n, k=0: p[n][k]  # noqa: E731
        sdb = (pmean(*(r["L"] for r in p["sd_both"])), pmean(*(r["R"] for r in p["sd_both"])))
        sd_m, tl1f_m = pmean(*sdb), pmean(g("sd_tl1f")["L"], g("sd_tl1f")["R"])
        # Q1
        r = g("b_pan")
        v["q1_pan"] = {"L": "drop", "R": "stored", "silent": "silent"}.get(side(r["L"], r["R"], fl), "unclear")
        why["q1_pan"] = f"L {r['L']:.1f} R {r['R']:.1f} dBFS (SD-L ref L {g('sd_l')['L']:.1f}, SD-R ref R {g('sd_r')['R']:.1f})"
        r = g("b_tl")
        bm = pmean(r["L"], r["R"])
        step = sd_m - tl1f_m
        if bm <= fl_m + 6 or bm - sd_m <= -35:
            v["q1_tl"] = "silent"
        elif step >= 12 and abs(bm - sd_m) <= 3:
            v["q1_tl"] = "drop"
        elif step >= 12 and abs(bm - tl1f_m) <= 3:
            v["q1_tl"] = "stored"
        else:
            v["q1_tl"] = "unclear"
        why["q1_tl"] = f"{bm - sd_m:+.1f} dB against TL 3F, {bm - tl1f_m:+.1f} against TL 1F (the TL step {step:.1f} dB)"
        # Q2: the close/open cycle
        r, t1 = g("c_cycle"), g("sd_tl1f")
        sd_ = side(r["L"], r["R"], fl)
        if sd_ == "silent":
            v["q2_cycle"] = "pan reset"
        elif sd_ == "L" and abs(r["L"] - t1["L"]) <= 3:
            v["q2_cycle"] = "kept"
        elif sd_ == "L" and r["L"] - t1["L"] <= -15:
            v["q2_cycle"] = "TL reset"
        else:
            v["q2_cycle"] = "unclear"
        why["q2_cycle"] = f"{sd_}, L {r['L'] - t1['L']:+.1f} dB against the TL-1F reference"
        # the cymbal: windows relative to the key, against the pass's references at the same offsets
        refs = p["top_ref"]

        def topcmp(row, k, w0, w1):
            lev = pmean(*lv(k + w0, k + w1))
            ref = pmean(*(pmean(*lv(rr["key"][0] + w0, rr["key"][0] + w1)) for rr in refs))
            return lev, ref

        r = g("d_close")
        k1, c, o, k2 = r["key"][0], r["close"][0], r["open"][0], r["key"][1]
        lev, ref = topcmp(r, k1, c - k1 + 0.020, o - k1 - 0.010)
        v["q2_closed"] = {"same": "continues", "silent": "cut"}.get(rel_class(lev, ref, fl_m), "partial")
        why["q2_closed"] = f"{lev - ref:+.1f} dB against the reference ({lev:.1f} dBFS)"
        lev, ref = topcmp(r, k1, o - k1 + 0.020, o - k1 + 0.380)
        v["q2_reopen"] = {"same": "resumes", "silent": "silent"}.get(rel_class(lev, ref, fl_m), "partial")
        why["q2_reopen"] = f"{lev - ref:+.1f} dB against the reference ({lev:.1f} dBFS)"
        lev2 = pmean(*lv(k2, k2 + 0.300))
        ref2 = pmean(*(pmean(*lv(rr["key"][0], rr["key"][0] + 0.300)) for rr in refs))
        v["q2_rekey"] = rekey_class(lev2, ref2, fl_m)
        why["q2_rekey"] = f"{lev2 - ref2:+.1f} dB"
        # Q3
        r = g("c_key")
        k1, o, k2 = r["key"][0], r["open"][0], r["key"][1]
        lev, ref = topcmp(r, k1, o - k1 + 0.020, o - k1 + 0.400)
        v["q3"] = {"same": "mute", "silent": "drop"}.get(rel_class(lev, ref, fl_m), "partial")
        why["q3"] = f"{lev - ref:+.1f} dB against the reference ({lev:.1f} dBFS)"
        lev2 = pmean(*lv(k2, k2 + 0.300))
        v["q3_rekey"] = rekey_class(lev2, ref2, fl_m)
        why["q3_rekey"] = f"{lev2 - ref2:+.1f} dB"
        # Q4
        r = g("e_store")
        v["q4_pan"] = {"L": "drop", "R": "stored"}.get(side(r["L"], r["R"], flfm), "unclear")
        why["q4_pan"] = f"L {r['L']:.1f} R {r['R']:.1f} dBFS"
        r = g("e_closed")
        v["q4_closed_fm"] = {"L": "pan", "LR": "mono", "silent": "silent"}.get(side(r["L"], r["R"], flfm), "unclear")
        why["q4_closed_fm"] = f"L {r['L']:.1f} R {r['R']:.1f} dBFS (pan-L ref L {g('e_l')['L']:.1f})"
        r = g("e_cw")
        v["q4_cw"] = side(r["L"], r["R"], flfm)
        why["q4_cw"] = f"L {r['L']:.1f} R {r['R']:.1f} dBFS"
        fon, foff, fst = g("f_on"), g("f_off"), g("f_store")
        shp = {k: side(r["L"], r["R"], flfm) for k, r in (("on", fon), ("off", foff), ("st", fst))}

        def same(a, b, sa, sb):
            """The same sides, and within 3 dB on every side that carries the tone."""
            carry = {"L": "L", "R": "R", "silent": ""}.get(sa, "LR")
            return sa == sb and all(abs(a[c] - b[c]) <= 3 for c in carry)
        if same(fon, foff, shp["on"], shp["off"]):
            v["q4_29"] = "no-gate"
        elif same(fst, foff, shp["st"], shp["off"]):
            v["q4_29"] = "drop"
        elif same(fst, fon, shp["st"], shp["on"]):
            v["q4_29"] = "stored"
        else:
            v["q4_29"] = "unclear"
        why["q4_29"] = (f"0x29=80 {shp['on']} (L {fon['L']:.1f} R {fon['R']:.1f}), 0x29=00 {shp['off']} "
                        f"(L {foff['L']:.1f} R {foff['R']:.1f}), 80 written closed {shp['st']} "
                        f"(L {fst['L']:.1f} R {fst['R']:.1f}) dBFS")
        el = g("e_l")
        v["q4_alias"] = shp["off"] == "L" and abs(foff["L"] - el["L"]) <= 0.5
        why["q4_alias"] = f"0x29=00 L {foff['L']:.2f}, channel 1 pan L (e_l) L {el['L']:.2f} dBFS"
        out.append((v, why))
    return out, fl, flfm


QUESTIONS = [
    ("q1_pan", "Q1 rhythm pan (0x19) written while closed"),
    ("q1_tl", "Q1 rhythm total level (0x11) written while closed"),
    ("q2_cycle", "Q2 a close/open cycle and the rhythm registers"),
    ("q2_closed", "Q2 a sounding cymbal while closed"),
    ("q2_reopen", "Q2 its tail after reopening"),
    ("q2_rekey", "Q2 a later key without rewriting"),
    ("q3", "Q3 a cymbal keyed while closed, after opening"),
    ("q3_rekey", "Q3 a later key without rewriting"),
    ("q4_pan", "Q4 FM ch1 0xB4 written while closed"),
    ("q4_closed_fm", "Q4 FM ch1 played closed with pan L"),
    ("q4_cw", "Q4 FM ch1 pan R written closed, played closed"),
    ("q4_29", "Q4 0x29 bit 7 written while closed (channel 4)"),
]

# What each model predicts. DROP: base-bank writes to 0x10-0x1F (and the other selects that read
# FF closed) are lost while closed, every drum keyed off when bit 0 drops (NP2kai
# extendchannel), the closed FM mono, channel 4 silent with 0x29 bit 7 clear. MUTE: every write
# kept, only the rhythm output silenced while closed, the chip playing on, the closed FM honouring
# pan. RESET: DROP, and the drop of bit 0 also clears the rhythm registers. GATE: the writes DROP
# loses are lost, nothing else changes at the close (no key-off, no mute, the FM keeps its pan),
# and with 0x29 bit 7 clear a key F4 keys channel 1 (the 3-channel key alias).
MODELS = {
    "drop": dict(q1_pan="drop", q1_tl="drop", q2_cycle="kept", q2_closed="cut", q2_reopen="silent",
                 q2_rekey="sounds", q3="drop", q3_rekey="sounds", q4_pan="drop", q4_closed_fm="mono",
                 q4_cw="LR", q4_29="drop"),
    "mute": dict(q1_pan="stored", q1_tl="stored", q2_cycle="kept", q2_closed="cut", q2_reopen="resumes",
                 q2_rekey="sounds", q3="mute", q3_rekey="sounds", q4_pan="stored", q4_closed_fm="pan",
                 q4_cw="R", q4_29="stored"),
    "reset": dict(q1_pan="silent", q1_tl="silent", q2_cycle="pan reset", q2_closed="cut",
                  q2_reopen="silent", q2_rekey="silent", q3="drop", q3_rekey="silent", q4_pan="drop",
                  q4_closed_fm="mono", q4_cw="LR", q4_29="drop"),
    "gate": dict(q1_pan="drop", q1_tl="drop", q2_cycle="kept", q2_closed="continues",
                 q2_reopen="resumes", q2_rekey="sounds", q3="drop", q3_rekey="sounds", q4_pan="drop",
                 q4_closed_fm="pan", q4_cw="L", q4_29="drop"),
}


def mismatches(v, model):
    return [k for k, want in MODELS[model].items() if v.get(k) != want]


def report(d, run, x, sr, name):
    m = measure(d, run, x, sr)
    print(f"## {name}")
    print(f"   alignment: {m['npts']} onsets, recorder clock {m['ppm']:+.0f} ppm against the ARTIC, "
          f"worst onset residual {m['resid'] * 1000:.1f} ms; band {BAND[0]:.0f} Hz-{BAND[1] / 1000:.0f} kHz")
    print("\n## per segment (dBFS; drums: band RMS, SD power-averaged over its hits; FM: 440 Hz)")
    for r in m["rows"]:
        if "L" in r:
            print(f"   SEG {r['i']:02X} {r['name']:<9} L {r['L']:8.2f}  R {r['R']:8.2f}")
        elif "key" in r:
            k = r["key"][0]
            w = [(0.0, 0.06), (0.08, 0.25), (0.28, 0.64)]
            cells = "  ".join(f"key+[{a * 1000:.0f},{b * 1000:.0f}] ms L {m['lv'](k + a, k + b)[0]:7.2f} "
                              f"R {m['lv'](k + a, k + b)[1]:7.2f}" for a, b in w)
            print(f"   SEG {r['i']:02X} {r['name']:<9} {cells}")
        else:
            print(f"   SEG {r['i']:02X} {r['name']}")
    vs, fl, flfm = verdicts(m)
    print(f"\n   floor: band RMS L {fl[0]:.1f} R {fl[1]:.1f} dBFS; at 440 Hz L {flfm[0]:.1f} R {flfm[1]:.1f} dBFS")
    print("\n## verdicts, per pass")
    for key, label in QUESTIONS:
        cells = [f"{v[key]} ({why[key]})" for v, why in vs]
        agree = len({v[key] for v, _w in vs}) == 1
        print(f"   {label}: " + (vs[0][0][key] if agree else "PASSES DISAGREE"))
        for i, c in enumerate(cells):
            print(f"      pass {i + 1}: {c}")
    print("\n## the models")
    for model in MODELS:
        mm = sorted({k for v, _w in vs for k in mismatches(v, model)})
        print(f"   {model}: " + ("every verdict matches" if not mm else "differs at " + ", ".join(mm)))
    if any(v["q4_29"] == "no-gate" for v, _w in vs):
        print("   (0x29 bit 7 did not change what the key F4 plays, so f_store says nothing about 0x29 writes)")
    if all(v["q4_alias"] for v, _w in vs):
        print("   (inference: with 0x29 bit 7 clear the key F4 played channel 1 - its side alone, at channel 1's "
              "own level: " + "; ".join(w["q4_alias"] for _v, w in vs) + ")")
    return vs


# ---------------------------------------------------------------- selftest

def synth_transcript(scripts, run, a460=0x40, fmt=0xB0):
    def fmt_w(w, t):
        return (f"  P {w[1]:04X} {w[2]:02X} @{t:06X}" if w[0] == "P" else f"  {w[0]} {w[1]:02X} {w[2]:02X} @{t:06X}")
    L = ["RHYEN v1", "BEGIN:SETUP",
         f"SETUP chip-id(sel FF)=01 a460={a460:02X} a466=40 a468=00 a46a={fmt:02X} fmt={fmt:02X}"]
    L += [fmt_w(w, 100 + 12 * k) for k, w in enumerate(LINES_ZERO + ALL_OFF)]
    L += ["END:SETUP", "BEGIN:SEGMENTS"]
    T = 0
    for i, (name, sid) in enumerate(run):
        L.append(f"SEG {i:02X} t={T:08X} s={sid:02X}")
        t, prev = 900, None
        for w in script_writes(scripts[name], fmt):
            if w[3] is not None:
                t = max(t, w[3] + 3)
            if w[4] is not None:
                t = prev + w[4] + 9
            if name == "mark" and w[:3] == ("P", 0xA468, 0x80):
                t += 9000
            if name == "mark" and w[:3] == ("P", 0xA468, 0) and prev is not None and prev > 9000:
                t = max(t, 399400)
            L.append(fmt_w(w, t))
            prev = t
            t += 12
        if name == "mark":
            L.append("  PCM frames=00B000 empty=000000 drain=0618A0")
        end = SLOT + 5 + i % 7
        L.append(f"  ENDSEG art={end:06X} bio=0000")
        T += end + 2500
    L += ["END:SEGMENTS", "BEGIN:RESTORE"]
    rw = ([("P", 0xA460, 1)] + ALL_OFF + [("W", 0x29, 0), ("P", 0xA468, 0), ("P", 0xA468, 8),
                                          ("P", 0xA468, 0), ("P", 0xA46A, fmt), ("P", 0xA468, 0)]
          + LINES_ZERO + [("P", 0xA460, a460 & 3)])
    L += [fmt_w(w, 50 + 12 * k) for k, w in enumerate(rw)]
    L += [f"RESTORE imr(saved,now)=7F 7F a460={a460 & 3:02X} a468=00 a46a={fmt:02X}", "END:RESTORE", "RHYEN DONE"]
    return "\r\n".join(L) + "\r\n"


DRUM_LEN = {1: 0x280 * 2 / 18500.0, 2: 0x1740 * 2 / 18500.0}   # SD (0x10 bit 1), TOP (bit 2), seconds
DRUM_TAU = {1: 0.020, 2: 0.250}


def synth_recording(d, model, sr=48000, ppm=-250.0, start=2.3, seed=7):
    """A line-out recording of the transcript on a chip that follows `model` (MODELS)."""
    rng = np.random.default_rng(seed)
    drop = model in ("drop", "reset")
    wdrop = drop or model == "gate"
    ev = sorted((e for s in d["segs"] for e in events(s)), key=lambda e: e[3])
    n = int((start + (ev[-1][3] + 2.0) * (1 + ppm * 1e-6)) * sr)
    rhy, rest = np.zeros((2, n)), np.zeros((2, n))

    def at(t):
        return min(n, int(round((start + t * (1 + ppm * 1e-6)) * sr)))

    st = dict(open=False, tl=0, pan=[0] * 6, b4=[0xC0, 0xC0], r29=0)
    voices, done, tones, closed, t_close = {}, [], [], [], 0.0
    for ty, reg, val, t in ev:
        if ty == "P" and reg == 0xA468 and val == 0x80:
            tones.append([MARK_HZ, t, t + 1.0, 10 ** (-3 / 20), 10 ** (-3 / 20), None])
        if ty == "P" and reg == 0xA460:
            new = bool(val & 1)
            if st["open"] and not new:
                t_close = t
                if drop:
                    done += [dict(vo, end=min(vo["end"], t)) for vo in voices.values()]
                    voices = {}
                if model == "reset":
                    st["tl"], st["pan"] = 0, [0] * 6
            if not st["open"] and new:
                closed.append((t_close, t))
            st["open"] = new
            continue
        if ty == "X" and reg == 0xB4:
            st["b4"][1] = val
        if ty != "W" or (not st["open"] and wdrop and reg in DROP_SET):
            continue
        if reg == 0x10:
            for b in range(6):
                if not val & (1 << b):
                    continue
                if b in voices:
                    done.append(dict(voices.pop(b), end=t))
                if not val & 0x80:
                    p = st["pan"][b]
                    g = 10 ** (-(0.75 * (63 - st["tl"]) + 0.75 * (31 - (p & 0x1F)) + 12) / 20)
                    voices[b] = dict(b=b, t0=t, end=t + DRUM_LEN.get(b, 0.05),
                                     gL=g if p & 0x80 else 0.0, gR=g if p & 0x40 else 0.0)
        elif reg == 0x11:
            st["tl"] = val & 0x3F
        elif 0x18 <= reg <= 0x1D:
            st["pan"][reg - 0x18] = val
        elif reg == 0xB4:
            st["b4"][0] = val
        elif reg == 0x29:
            st["r29"] = val
        elif reg == 0x28:
            ch = val & 7
            if model == "gate" and not st["r29"] & 0x80:
                ch &= 3
            if val & 0xF0:
                pan = st["b4"][1 if ch == 4 else 0]
                g = 0.0 if ch == 4 and not st["r29"] & 0x80 else 10 ** (-18 / 20)
                gL, gR = (g if pan & 0x80 else 0.0), (g if pan & 0x40 else 0.0)
                if not st["open"] and drop:
                    gL = gR = g
                tones.append([FM_HZ, t, None, gL, gR, ch])
            else:
                for tn in tones:
                    if tn[5] == ch and tn[2] is None:
                        tn[2] = t
    done += list(voices.values())
    if not st["open"]:
        closed.append((t_close, ev[-1][3] + 2.0))
    for vo in done:
        i0, i1 = at(vo["t0"]), at(min(vo["end"], vo["t0"] + DRUM_LEN.get(vo["b"], 0.05)))
        tt = np.arange(i1 - i0) / sr
        w = rng.standard_normal(i1 - i0) * np.exp(-tt / DRUM_TAU.get(vo["b"], 0.02))
        rhy[0, i0:i1] += vo["gL"] * w
        rhy[1, i0:i1] += vo["gR"] * w
    if model == "mute":
        for c0, c1 in closed:
            rhy[:, at(c0):at(c1)] = 0.0
    for f, t0, t1, gL, gR, _ch in tones:
        i0, i1 = at(t0), at(t1 if t1 is not None else t0 + 1.0)
        sig = np.sin(2 * np.pi * f * np.arange(i1 - i0) / sr + 0.4)
        rest[0, i0:i1] += gL * sig
        rest[1, i0:i1] += gR * sig
    x = rhy + rest
    # a sub-20 Hz shift at every 0xA460 write (a slow -40 dBFS bump), then the noise floor
    for ty, reg, _v, t in ev:
        if ty == "P" and reg == 0xA460:
            i0 = at(t)
            tt = np.arange(min(int(1.5 * sr), n - i0)) / sr
            x[:, i0:i0 + len(tt)] += 0.01 * np.where(tt < 0.1, (1 - np.cos(np.pi * tt / 0.1)) / 2,
                                                       np.exp(-(tt - 0.1) / 0.4))
    x += 10 ** (-100 / 20) * rng.standard_normal(x.shape)
    return x, sr


def selftest():
    fails = []
    scripts, run = load_table()
    if len(run) != 47 or run[0][0] != "mark" or run[-1][0] != "fmref":
        fails.append(f"seg_list: {len(run)} segments, from {run[0]} to {run[-1]}")
    for need in ("b_pan", "b_tl", "c_cycle", "c_key", "d_close", "e_store", "e_closed", "e_cw", "f_store"):
        if sum(1 for n, _s in run if n == need) != 2:
            fails.append(f"{need} does not run once in each pass")
    good = synth_transcript(scripts, run)
    if check(good):
        fails.append("check() rejects a well-formed transcript: " + "; ".join(check(good)[:3]))
    if [rekey_class(lv, -20.0, -90.0) for lv in (-20.0, -40.0, -80.0)] != ["sounds", "partial", "silent"]:
        fails.append("a re-key 20 dB under its reference is not 'partial'")
    first_close = good.index("  P A460 00", good.index("BEGIN:SEGMENTS"))
    for name, mut in (
            ("no DONE line", lambda s: s.replace("RHYEN DONE", "")),
            ("a wrong rhythm pan", lambda s: s.replace("  W 19 5F", "  W 19 DF", 1)),
            ("a missing close", lambda s: s[:first_close] + s[first_close:].replace("  P A460 00 ", "  P A460 01 ", 1)),
            ("a late write", lambda s: re.sub(r"(  W 10 82 @)([0-9A-F]{6})", lambda mm: mm.group(1) + f"{int(mm.group(2), 16) + 3000:06X}", s, count=1)),
            ("a log overflow", lambda s: s.replace("  ENDSEG", "  LOGLOST 0001\r\n  ENDSEG", 1)),
            ("0xA460 not put back", lambda s: s.replace("  P A460 00 @", "  P A460 02 @", s.count("  P A460 00 @"))),
            ("an underrun", lambda s: s.replace("empty=000000", "empty=000003"))):
        if not check(mut(good)):
            fails.append(f"check() accepts {name}")
    d = parse(good)
    results = {}
    for model in MODELS:
        x, sr = synth_recording(d, model)
        m = measure(d, run, x, sr)
        if abs(m["ppm"] + 250) > 25 or m["resid"] > 0.006:
            fails.append(f"{model}: recorder clock {m['ppm']:+.1f} ppm (planted -250), worst residual {m['resid'] * 1000:.1f} ms")
        vs, fl, _flfm = verdicts(m)
        if max(fl) > -80:
            fails.append(f"{model}: the band-limited floor reads {max(fl):.1f} dBFS (the sub-20 Hz bump leaks)")
        if len(vs) != 2:
            fails.append(f"{model}: {len(vs)} passes found, the run has 2")
        for i, (v, why) in enumerate(vs):
            mm = mismatches(v, model)
            if mm:
                fails.append(f"{model} pass {i + 1}: classified wrongly at " +
                             ", ".join(f"{k}={v[k]} ({why[k]})" for k in mm))
        if any(v["q4_alias"] != (model == "gate") for v, _w in vs):
            fails.append(f"{model}: the key-alias reading is " + ", ".join(str(v["q4_alias"]) for v, _w in vs))
        results[model] = vs
    for model, vs in results.items():
        for other in MODELS:
            if other != model and not any(mismatches(v, other) for v, _w in vs):
                fails.append(f"a {model} recording also passes as the {other} model")
    for f in fails:
        print("SELFTEST FAIL: " + f)
    print("selftest: " + ("FAIL" if fails else "PASS"))
    return 1 if fails else 0


def main(argv):
    if argv[:1] == ["--selftest"]:
        return selftest()
    if argv[:1] == ["--check"] and len(argv) == 2:
        text = Path(argv[1]).read_bytes().decode("ascii", "replace")
        bad = check(text)
        for b in bad:
            print("CHECK FAIL: " + b)
        if bio_note(text):
            print(bio_note(text))
        print(f"{len(parse(text)['segs'])} segments: " + ("FAIL" if bad else "the transcript matches the scripts"))
        return 1 if bad else 0
    if len(argv) == 2:
        text = Path(argv[0]).read_bytes().decode("ascii", "replace")
        bad = check(text)
        for b in bad:
            print("CHECK FAIL: " + b)
        if bio_note(text):
            print(bio_note(text))
        _scripts, run = load_table()
        x, sr = load(argv[1])
        report(parse(text), run, x, sr, Path(argv[1]).name)
        return 1 if bad else 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
