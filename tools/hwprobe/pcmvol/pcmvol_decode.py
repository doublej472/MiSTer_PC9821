#!/usr/bin/env python3
"""pcmvol_decode - check a PCMVOL transcript and measure its line-out recording.

PCMVOL (tools/hwprobe/pcmvol/pcmvol.s) plays a fixed table of 94 segments: the -86 PCM sine at
every 0xA466 attenuation, each step three times with A0 references between, one channel at a
time, smaller PCM words, other tone frequencies, bit 4, the other seven 0xA466 line selects with
the FM and the PCM playing, the FM reference and silence. The transcript gives each segment's
start on the ARTIC clock; the recording is aligned to it by the segments' own onsets.

USAGE
  pcmvol_decode.py --check PCMVOL.TXT             the transcript against the probe's table
  pcmvol_decode.py PCMVOL.TXT RECORDING           the per-step attenuation, L and R, with spread
  pcmvol_decode.py --selftest                     a synthetic transcript and recording

Levels are each tone's own amplitude: a flat-top-windowed single-frequency projection over the
middle of the tone (0.15 s to 0.80 s after its onset), so other tones and wideband noise barely
count and a small frequency error does not scallop. A step's attenuation is its level against
the mean of the two A0 references nearest it in time (drift between references cancels); its
uncertainty is the standard deviation of its three repeats.
"""

import math
import re
import subprocess
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
SRC = HERE / "pcmvol.s"
ARTIC_HZ = 307200.0
PCM_RATE = 44100.0
FM_HZ = 440.104
N_SEG = 94
SLOT = 430080
FEED_END = 276445
WIN = (0.15, 0.80)
FLATTOP = (0.21557895, 0.41663158, 0.277263158, 0.083578947, 0.006947368)

# SNDTEST SEG 2D's FM program (docs/probes/SNDTEST-XE10-PCM.TXT), the writes PCMVOL's fm_prog makes.
FM_PROG = ["22 00", "27 00", "28 00", "30 01", "34 01", "38 01", "3C 01", "40 00", "44 7F", "48 7F",
           "4C 7F", "50 1F", "54 1F", "58 1F", "5C 1F", "60 00", "64 00", "68 00", "6C 00", "70 00",
           "74 00", "78 00", "7C 00", "80 0F", "84 0F", "88 0F", "8C 0F", "90 00", "94 00", "98 00",
           "9C 00", "B0 07", "B4 C0", "A0 08", "A4 2A", "A0 08", "28 F0"]


def seg_table(src=SRC):
    """The probe's seg_tab: (kind, vol, stride, shift, ch, pre, post) per segment, and its label."""
    rows = []
    on = False
    for line in Path(src).read_text().splitlines():
        if line.startswith("seg_tab:"):
            on = True
            continue
        if line.startswith("seg_tab_end:"):
            break
        m = re.match(r"\s*\.byte\s+([^/]+?)\s*/\*\s*[0-9A-F]{2}\s+(.*?)\s*\*/", line)
        if on and m:
            v = [int(x, 0) for x in m.group(1).split(",")]
            rows.append(dict(kind=v[0], vol=v[1], stride=v[2], shift=v[3], ch=v[4], pre=v[5],
                             post=v[6], label=m.group(2)))
    return rows


def sine_table(src=SRC):
    text = Path(src).read_text()
    body = text[text.index("sine_tab:"):]
    words = [int(w, 16) for w in re.findall(r"0x([0-9a-fA-F]{4})", body)][:256]
    return [w - 0x10000 if w & 0x8000 else w for w in words]


# ---------------------------------------------------------------- the transcript

SEG_RE = re.compile(r"^SEG ([0-9A-F]{2}) t=([0-9A-F]{8}) kind=([0-9A-F]) vol=([0-9A-F]{2}) "
                    r"stride=([0-9A-F]{2}) shift=([0-9A-F]) ch=([0-9A-F]) pre=([0-9A-F]{2}) "
                    r"post=([0-9A-F]{2})$")
LED_RE = re.compile(r"^  LED on=([0-9A-F]{6}) off=([0-9A-F]{6}) frames=([0-9A-F]{6}) "
                    r"full=([0-9A-F]{6}) empty=([0-9A-F]{6}) drain=([0-9A-F]{6}) bound=([0-9A-F]{6})$")
END_RE = re.compile(r"^  ENDSEG art=([0-9A-F]{6}) bio=([0-9A-F]{4})$")


def parse(text):
    segs, cur, setup, restore, done, sect = [], None, None, [], False, None
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        if line.startswith("BEGIN:"):
            sect = line[6:]
            continue
        if line.startswith("SETUP "):
            setup = dict(re.findall(r"([a-z0-9-]+(?:\(sel FF\))?)=([0-9A-F]{2})", line))
        m = SEG_RE.match(line)
        if m:
            g = m.groups()
            cur = dict(n=int(g[0], 16), t=int(g[1], 16), kind=int(g[2], 16), vol=int(g[3], 16),
                       stride=int(g[4], 16), shift=int(g[5], 16), ch=int(g[6], 16),
                       pre=int(g[7], 16), post=int(g[8], 16), W=[], P=[], led=None, end=None)
            segs.append(cur)
            continue
        if line.startswith("  W ") and cur is not None and sect == "SEGMENTS":
            cur["W"].append(line[4:])
        elif line.startswith("  P "):
            (cur["P"] if sect == "SEGMENTS" and cur is not None else restore).append(line[4:])
        m = LED_RE.match(line)
        if m and cur is not None:
            k = ("on", "off", "frames", "full", "empty", "drain", "bound")
            cur["led"] = {a: int(b, 16) for a, b in zip(k, m.groups())}
        m = END_RE.match(line)
        if m and cur is not None:
            cur["end"] = int(m.group(1), 16)
        if line.startswith("RESTORE imr(saved,now)="):
            restore.append(line)
        if line == "PCMVOL DONE":
            done = True
    return dict(segs=segs, setup=setup, restore=restore, done=done)


def bio_note(text):
    """A note when every ENDSEG's bio field is 0000: the 0040:006C word is the IBM-PC BIOS tick
    count, which the PC-98 BIOS does not keep, so the field checks nothing (None otherwise)."""
    bios = [int(m.group(2), 16) for m in (END_RE.match(ln.rstrip("\r")) for ln in text.splitlines()) if m]
    if bios and not any(bios):
        return (f"NOTE: all {len(bios)} ENDSEG bio fields read 0000 (the IBM-PC tick word at 0040:006C, "
                "not a PC-98 counter): the slot length is checked against the ARTIC alone")
    return None


def pcm_writes(row, fmt):
    open_ = ["A468 00", "A468 08", "A468 00", f"A46A {fmt:02X}", f"A466 {row['vol']:02X}"]
    close = ["A468 00", "A468 08", "A468 00"]
    if row["kind"] == 3:
        return [f"A466 {row['pre']:02X}"] + open_ + close + [f"A466 {row['post']:02X}"]
    return open_ + close


def check(text, src=SRC):
    """Every way the transcript can disagree with the probe's table; [] when it agrees."""
    tab = seg_table(src)
    d = parse(text)
    bad = []
    if not d["done"]:
        bad.append("no PCMVOL DONE line")
    if d["setup"] is None:
        return bad + ["no SETUP line"]
    fmt = int(d["setup"].get("fmt", "00"), 16)
    if fmt & 0x70 != 0x30:
        bad.append(f"the DAC format byte {fmt:02X} is not 16-bit stereo")
    segs = d["segs"]
    if len(segs) != len(tab):
        bad.append(f"{len(segs)} segments, the table has {len(tab)}")
    for i, (s, r) in enumerate(zip(segs, tab)):
        tag = f"SEG {i:02X}"
        if s["n"] != i:
            bad.append(f"{tag}: numbered {s['n']:02X}")
        for k in ("kind", "vol", "stride", "shift", "ch", "pre", "post"):
            if s[k] != r[k]:
                bad.append(f"{tag}: {k}={s[k]:02X}, the table says {r[k]:02X}")
        if r["kind"] != 0:
            if s["W"][:len(FM_PROG)] != FM_PROG:
                bad.append(f"{tag}: the FM program is not SEG 2D's")
        elif any(w == "28 F0" for w in s["W"]):
            bad.append(f"{tag}: an FM key-on in a PCM-only segment")
        led, end = s["led"], s["end"]
        if led is None or end is None:
            bad.append(f"{tag}: no LED or ENDSEG line")
            continue
        if abs(end - SLOT) > 15360:
            bad.append(f"{tag}: the slot is {end / ARTIC_HZ:.3f} s, designed {SLOT / ARTIC_HZ:.3f} s")
        if i + 1 < len(segs):
            gap = segs[i + 1]["t"] - s["t"] - end
            if not 0 <= gap < 30720:
                bad.append(f"{tag}: the next segment starts {gap / ARTIC_HZ * 1000:.1f} ms after ENDSEG")
        if r["kind"] == 1:
            if s["P"]:
                bad.append(f"{tag}: PCM writes in an FM-only segment")
            if abs(led["off"] - led["on"] - 307200) > 3072:
                bad.append(f"{tag}: FM held {(led['off'] - led['on']) / ARTIC_HZ:.3f} s, designed 1.000 s")
            continue
        if s["P"] != pcm_writes(r, fmt):
            bad.append(f"{tag}: PCM writes {s['P']}, expected {pcm_writes(r, fmt)}")
        if led["empty"] != 0:
            bad.append(f"{tag}: {led['empty']} polls found the FIFO empty while playing (an underrun)")
        if led["drain"] == 0xFFFFFF:
            bad.append(f"{tag}: the FIFO never read empty after the feed")
        if not led["on"] < 0.15 * ARTIC_HZ:
            bad.append(f"{tag}: playback started {led['on'] / ARTIC_HZ:.3f} s into the segment")
        if abs(led["off"] - FEED_END) > 3072:
            bad.append(f"{tag}: the feed ended at {led['off'] / ARTIC_HZ:.3f} s")
        want = PCM_RATE * (FEED_END - led["on"]) / ARTIC_HZ + 4096 + 256
        if abs(led["frames"] - want) > 400:
            bad.append(f"{tag}: {led['frames']} frames written, about {want:.0f} expected")
    rs = d["restore"]
    imr = next((x for x in rs if x.startswith("RESTORE imr")), None)
    if imr is None or imr.split("=")[1].split()[:1] != imr.split("=")[1].split()[1:2]:
        bad.append(f"the IMR replay is missing or did not read back: {imr}")
    a46a, a468 = d["setup"].get("a46a"), d["setup"].get("a468")
    want = ["A468 00", "A468 08", "A468 00", f"A46A {a46a}", f"A468 {a468}", "A466 A0"]
    if [x for x in rs if not x.startswith("RESTORE")] != want:
        bad.append(f"RESTORE writes {rs}, expected {want}")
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
    p = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-acodec", "pcm_f32le",
                        "-"], capture_output=True)
    if p.returncode != 0:
        sys.exit(f"ffmpeg failed on {path}")
    return np.frombuffer(p.stdout, dtype="<f4").reshape(-1, 2).T.astype(np.float64), sr


def db(v):
    return 20.0 * math.log10(max(float(v), 1e-12))


def tone(x, sr, a, b, f):
    i0, i1 = int(round(a * sr)), int(round(b * sr))
    seg = x[i0:i1]
    n = len(seg)
    k = np.arange(n)
    w = sum(c * (-1) ** j * np.cos(2 * np.pi * j * k / (n - 1)) for j, c in enumerate(FLATTOP))
    ph = 2 * np.pi * f * k / sr
    re_, im = np.dot(seg * w, np.cos(ph)), np.dot(seg * w, np.sin(ph))
    return 2.0 * math.hypot(re_, im) / np.sum(w)


def envelope(x, sr, ms=5.0):
    n = int(sr * ms / 1000)
    m = len(x[0]) // n
    e = np.sqrt((x[:, :m * n].reshape(2, m, n) ** 2).mean(axis=2)).max(axis=0)
    return e, n


def onset(env, n, sr, a, b, thr):
    i0, i1 = max(0, int(a * sr / n)), min(len(env), int(b * sr / n))
    hit = np.nonzero(env[i0:i1] > thr)[0]
    return None if len(hit) == 0 else (i0 + hit[0]) * n / sr


def schedule(d):
    """Each segment's tone onset in ARTIC seconds from the first segment's start."""
    return [(s["t"] + s["led"]["on"]) / ARTIC_HZ for s in d["segs"]]


def measure(d, x, sr, tab=None):
    tab = tab or seg_table()
    sched = schedule(d)
    env, n = envelope(x, sr)
    loud = env.max()
    mark_hz = PCM_RATE * tab[0]["stride"] / 256
    # the first onset whose tone is SEG 00's (2756 Hz at A0, full scale)
    t, first = 0.0, None
    while first is None:
        o = onset(env, n, sr, t, len(env) * n / sr, loud * 0.1)
        if o is None:
            sys.exit("SEG 00's 2756 Hz marker not found in the recording")
        c = max(range(2), key=lambda k: tone(x[k], sr, o + 0.1, o + 0.6, mark_hz))
        if tone(x[c], sr, o + 0.1, o + 0.6, mark_hz) > 0.5 * loud:
            first = o
        t = o + 0.2
    a, b = first - sched[0], 1.0
    refs = [i for i, r in enumerate(tab)
            if r["kind"] == 0 and r["vol"] == 0xA0 and r["stride"] == 4 and r["shift"] == 0 and r["ch"] == 3]
    pts = [(sched[0], first)]
    for i in refs:
        guess = a + b * sched[i]
        o = onset(env, n, sr, guess - 0.15, guess + 0.15, loud * 0.1)
        if o is None:
            continue
        pts.append((sched[i], o))
        ts, os_ = np.array(pts).T
        b, a = np.polyfit(ts, os_, 1)
    ts, os_ = np.array(pts).T
    resid = os_ - (a + b * ts)
    rows = []
    for i, (r, t0) in enumerate(zip(tab, sched)):
        o = a + b * t0
        lo, hi = o + WIN[0] * b, o + WIN[1] * b
        f = PCM_RATE * r["stride"] / 256 if r["kind"] != 1 else None
        row = dict(r, i=i, t=o)
        for c, name in ((0, "L"), (1, "R")):
            if f:
                row["pcm" + name] = tone(x[c], sr, lo, hi, f)
            row["fm" + name] = tone(x[c], sr, lo, hi, FM_HZ)
            for fs in (1, 4, 16):
                row[f"n{fs}{name}"] = tone(x[c], sr, lo, hi, PCM_RATE * fs / 256)
        rows.append(row)
    return dict(rows=rows, a=a, b=b, ppm=(b - 1) * 1e6, resid=float(np.max(np.abs(resid))),
                nref=len(pts))


def analyse(d, x, sr, tab=None):
    """The tables, as data: steps[v][ch] = list of attenuations (dB), and the side results."""
    m = measure(d, x, sr, tab)
    rows = m["rows"]
    isref = [r["kind"] == 0 and r["vol"] == 0xA0 and r["stride"] == 4 and r["shift"] == 0 and r["ch"] == 3
             for r in rows]
    refi = [i for i, v in enumerate(isref) if v]

    def ref_level(i, ch):
        before = [j for j in refi if j < i]
        after = [j for j in refi if j > i]
        near = ([before[-1]] if before else []) + ([after[0]] if after else [])
        return float(np.mean([db(rows[j]["pcm" + ch]) for j in near]))

    out = dict(align=m, steps={}, refs={}, floor={}, chan={}, amp={}, freq={}, bit4={}, lines={})
    for ch in "LR":
        lv = [db(rows[j]["pcm" + ch]) for j in refi]
        out["refs"][ch] = (min(lv), max(lv), float(np.mean(lv)))
        sil = [r for r in rows if r["kind"] == 0 and r["ch"] == 0]
        out["floor"][ch] = {fs: max(db(r[f"n{fs}{ch}"]) for r in sil) for fs in (1, 4, 16)}
        fm = [db(r["fm" + ch]) for r in rows if r["kind"] == 1]
        out.setdefault("fm", {})[ch] = (min(fm), max(fm))
        out.setdefault("pcmfm", {})[ch] = out["refs"][ch][2] - float(np.mean(fm))
    for r in rows:
        i = r["i"]
        if r["kind"] != 0 or r["ch"] == 0 or r["vol"] & 0xF0 != 0xA0:
            continue
        v = r["vol"] & 15
        for ch in "LR":
            lev = db(r["pcm" + ch])
            if r["stride"] == 4 and r["shift"] == 0 and r["ch"] == 3 and not isref[i]:
                out["steps"].setdefault(v, {}).setdefault(ch, []).append(lev - ref_level(i, ch))
                out["steps"][v].setdefault("abs" + ch, []).append(lev)
    for ch in "LR":
        out["steps"].setdefault(0, {})[ch] = [db(rows[j]["pcm" + ch]) - out["refs"][ch][2] for j in refi]
    for r in rows:
        i, v = r["i"], r["vol"]
        if r["kind"] == 0 and r["ch"] in (1, 2):
            on, off = ("L", "R") if r["ch"] == 1 else ("R", "L")
            out["chan"][(r["ch"], v)] = dict(level=db(r["pcm" + on]) - ref_level(i, on),
                                             xtalk=db(r["pcm" + off]) - db(r["pcm" + on]))
        if r["kind"] == 0 and r["shift"]:
            out["amp"][(v, r["shift"])] = {ch: db(r["pcm" + ch]) - ref_level(i, ch) for ch in "LR"}
        if r["kind"] == 0 and r["stride"] != 4 and i != 0:
            out["freq"][(r["stride"], v)] = {ch: db(r["pcm" + ch]) for ch in "LR"}
        if r["kind"] == 0 and v & 0xF0 == 0xB0:
            out["bit4"][v] = {ch: db(r["pcm" + ch]) - ref_level(i, ch) - float(np.mean(out["steps"][v & 15][ch]))
                              for ch in "LR"}
    ctl = [r for r in rows if r["kind"] == 2]
    for r in rows:
        if r["kind"] == 3:
            out["lines"][r["pre"] >> 5] = {
                ch: (db(r["fm" + ch]) - float(np.mean([db(c["fm" + ch]) for c in ctl])),
                     db(r["pcm" + ch]) - float(np.mean([db(c["pcm" + ch]) for c in ctl])))
                for ch in "LR"}
    return out


def np2_db(v):
    return db((15 - v) / 15.0) if v < 15 else float("-inf")


def report(o, name):
    al = o["align"]
    print(f"## {name}")
    print(f"   alignment: {al['nref']} onsets, recorder clock {al['ppm']:+.0f} ppm against the ARTIC, "
          f"worst onset residual {al['resid'] * 1000:.1f} ms")
    for ch in "LR":
        lo, hi, mean = o["refs"][ch]
        print(f"   {ch}: A0 references {mean:.2f} dBFS (spread {hi - lo:.3f} dB), FM reference "
              f"{o['fm'][ch][0]:.2f}..{o['fm'][ch][1]:.2f} dBFS, PCM86(A0)/FM {o['pcmfm'][ch]:+.2f} dB, "
              f"floor at 689 Hz {o['floor'][ch][4]:.1f} dBFS")
    print("\n## the 0xA466 steps (select 101): attenuation against the nearest A0 references, dB")
    print("   mean +- sd (n) per channel; model = the L/R mean, the level both channels are modelled at "
          "(an L/R difference is analog component tolerance, docs/dev/policies.md); tol = the larger of "
          "half |L-R| and the repeats' sd; margin = the step's level over the silence floor; "
          "NP2kai's linear law in brackets")
    print(f"{'byte':<6}{'L':>22}{'R':>22}{'L-R':>8}{'model':>9}{'tol':>7}{'margin':>8}{'NP2kai':>9}")
    for v in range(16):
        s = o["steps"].get(v)
        if not s:
            continue
        cells = []
        for ch in "LR":
            a = np.array(s[ch])
            sd = float(a.std(ddof=1)) if len(a) > 1 else float("nan")
            cells.append(f"{a.mean():+8.3f} +- {sd:5.3f} ({len(a)})")
        lr = float(np.mean(s["L"]) - np.mean(s["R"]))
        model = float((np.mean(s["L"]) + np.mean(s["R"])) / 2)
        sds = [float(np.std(s[ch], ddof=1)) for ch in "LR" if len(s[ch]) > 1]
        tol = max([abs(lr) / 2] + sds)
        margin = (min(min(s.get("absL", [0])), min(s.get("absR", [0]))) -
                  max(o["floor"]["L"][4], o["floor"]["R"][4])) if v else float("nan")
        print(f"A{v:X}    {cells[0]:>22}{cells[1]:>22}{lr:>+8.3f}{model:>+9.3f}{tol:>7.3f}{margin:>8.1f}"
              f"{np2_db(v):>+9.2f}")
    print("\n## one channel at a time (level against both-channel A0 refs; crosstalk = muted side vs driven)")
    for (ch, v), r in sorted(o["chan"].items()):
        print(f"   {'L' if ch == 1 else 'R'} only, {v:02X}: level {r['level']:+.3f} dB, crosstalk {r['xtalk']:+.1f} dB")
    print("\n## the PCM word at -12.04 / -24.08 dB (shift 2 / 4), against the A0 references")
    for (v, sh), r in sorted(o["amp"].items()):
        print(f"   {v:02X} >>{sh}: L {r['L']:+.3f} R {r['R']:+.3f} dB")
    print("\n## other frequencies: each step against the same frequency's A0 (689 Hz law in brackets)")
    for (st, v), r in sorted(o["freq"].items()):
        base = o["freq"].get((st, 0xA0))
        if not base or v == 0xA0:
            continue
        law = o["steps"].get(v & 15, {})
        ref = f"{np.mean(law['L']):+.3f}" if law else "--"
        print(f"   {PCM_RATE * st / 256:8.2f} Hz {v:02X}: L {r['L'] - base['L']:+.3f} "
              f"R {r['R'] - base['R']:+.3f} dB ({ref})")
    print("\n## bit 4 (B0/B8): the level against the same attenuation with bit 4 clear (0 = bit 4 ignored)")
    for v, r in sorted(o["bit4"].items()):
        print(f"   {v:02X}: L {r['L']:+.3f} R {r['R']:+.3f} dB")
    print("\n## the other 0xA466 line selects at attenuation F, FM and PCM playing (dB against the controls)")
    for s, r in sorted(o["lines"].items()):
        print(f"   select {s} ({s << 5 | 15:02X}): FM L {r['L'][0]:+.2f} R {r['R'][0]:+.2f}   "
              f"PCM L {r['L'][1]:+.2f} R {r['R'][1]:+.2f}")


# ---------------------------------------------------------------- selftest

def synth_transcript(tab, setup="01", on=6000, mutate=None):
    L = ["PCMVOL v1", "BEGIN:SETUP",
         f"SETUP chip-id(sel FF)={setup} a460=40 a466=40 a468=00 a46a=32 fmt=32", "END:SETUP",
         "BEGIN:SEGMENTS"]
    t = 0
    for i, r in enumerate(tab):
        L.append(f"SEG {i:02X} t={t:08X} kind={r['kind']:X} vol={r['vol']:02X} stride={r['stride']:02X} "
                 f"shift={r['shift']:X} ch={r['ch']:X} pre={r['pre']:02X} post={r['post']:02X}")
        if r["kind"]:
            L += ["  W " + w for w in FM_PROG]
        if r["kind"] != 1:
            L += ["  P " + p for p in pcm_writes(r, 0x32)]
            fr = int(PCM_RATE * (FEED_END - on) / ARTIC_HZ) + 4096 + 256
            L.append(f"  LED on={on:06X} off={FEED_END + 40:06X} frames={fr:06X} full=000010 "
                     f"empty=000000 drain=0130A0 bound=7FF000")
        else:
            L.append(f"  LED on={on:06X} off={on + 307210:06X} frames=000000 full=000000 "
                     f"empty=000000 drain=FFFFFF bound=000000")
        if r["kind"]:
            L += ["  W 28 00"]
        end = SLOT + 3 + (i % 5)
        L.append(f"  ENDSEG art={end:06X} bio=0000")
        t += end + 400
    L += ["END:SEGMENTS", "BEGIN:RESTORE", "  P A468 00", "  P A468 08", "  P A468 00", "  P A46A 32",
          "  P A468 00", "  P A466 A0", "RESTORE imr(saved,now)=7F 7F a468=00 a46a=32", "END:RESTORE",
          "PCMVOL DONE"]
    text = "\r\n".join(L) + "\r\n"
    if mutate:
        text = mutate(text)
    return text


LAW = [0.0, -0.93, -1.95, -3.10, -5.44, -6.9, -8.5, -10.3, -15.54, -17.8, -20.4, -23.5, -27.0,
       -31.5, -37.0, -44.0]


def synth_recording(d, tab, sr=48000, ppm=80.0, start=3.2, rate_ppm=40.0, lr=(0.0, -0.12),
                    drift=0.05, xtalk=-55.0, seed=7):
    rng = np.random.default_rng(seed)
    sched = schedule(d)
    dur = start + (sched[-1] + 1.5) * (1 + ppm * 1e-6)
    x = np.zeros((2, int(dur * sr)), dtype=np.float64)
    a0 = 10 ** (-3.2 / 20)
    fm = a0 * 10 ** (-15.31 / 20)
    k = (1 + rate_ppm * 1e-6)
    total = sched[-1]
    for r, t0 in zip(tab, sched):
        o = start + t0 * (1 + ppm * 1e-6)
        i0, i1 = int(o * sr), int((o + 0.95) * sr)
        tt = np.arange(i1 - i0) / sr
        g = 10 ** (drift * (t0 / total) / 20)
        if r["kind"] != 1:
            f = PCM_RATE * r["stride"] / 256 * k
            v = r["vol"]
            att = LAW[v & 15] if v & 0xE0 == 0xA0 else 0.0
            sig = a0 * g * 10 ** (att / 20) * 2.0 ** (-r["shift"]) * np.sin(2 * np.pi * f * tt)
            line_pcm = 10 ** (-30 / 20) if r["kind"] == 3 and r["pre"] >> 5 == 4 else 1.0
            sig = sig * line_pcm
            for c in (0, 1):
                on = (r["ch"] >> c) & 1
                other = (r["ch"] >> (1 - c)) & 1
                x[c, i0:i1] += sig * 10 ** (lr[c] / 20) * (on + (other * 10 ** (xtalk / 20) if not on else 0))
        if r["kind"]:
            line_fm = 10 ** (-20 / 20) if r["kind"] == 3 and r["pre"] >> 5 == 0 else 1.0
            sig = fm * g * line_fm * np.sin(2 * np.pi * FM_HZ * tt + 0.4)
            x[0, i0:i1] += sig
            x[1, i0:i1] += sig * 10 ** (lr[1] / 20)
    x += 10 ** (-90 / 20) * rng.standard_normal(x.shape)
    return x, sr


def selftest():
    fails = []
    tab = seg_table()
    if len(tab) != N_SEG:
        fails.append(f"seg_tab has {len(tab)} rows, expected {N_SEG}")
    sine = sine_table()
    want = [round(32767 * math.sin(2 * math.pi * k / 256)) for k in range(256)]
    if sine != want:
        fails.append("sine_tab is not round(32767 sin(2 pi k / 256))")
    vols = {r["vol"] & 15 for r in tab if r["kind"] == 0 and r["stride"] == 4 and r["ch"] == 3
            and r["shift"] == 0 and r["vol"] & 0xF0 == 0xA0}
    if vols != set(range(16)):
        fails.append(f"the sweep misses steps: {sorted(set(range(16)) - vols)}")
    good = synth_transcript(tab)
    if check(good):
        fails.append("check() rejects a well-formed transcript: " + "; ".join(check(good)[:3]))
    if bio_note(good) is None or bio_note(good.replace("bio=0000", "bio=0019")) is not None:
        fails.append("bio_note does not single out a bio field that never moves")
    for name, mut in (("a wrong 0xA466 byte", lambda s: s.replace("vol=A7 ", "vol=A6 ", 1)),
                      ("no DONE line", lambda s: s.replace("PCMVOL DONE", "")),
                      ("an underrun", lambda s: s.replace("empty=000000 drain=0130A0", "empty=000003 drain=0130A0", 1)),
                      ("a short slot", lambda s: s.replace(f"ENDSEG art={SLOT + 3:06X}", "ENDSEG art=040000", 1)),
                      ("a PCM write out of order", lambda s: s.replace("  P A466 A5\r\n  P A468 00", "  P A468 00\r\n  P A466 A5", 1)),
                      ("a different FM program", lambda s: s.replace("  W A4 2A", "  W A4 22", 1))):
        if not check(mut(good)):
            fails.append(f"check() accepts {name}")
    d = parse(good)
    x, sr = synth_recording(d, tab)
    o = analyse(d, x, sr, tab)
    if abs(o["align"]["ppm"] - 80.0) > 5:
        fails.append(f"recorder clock {o['align']['ppm']:+.1f} ppm, planted +80")
    for v in range(1, 16):
        for ch in "LR":
            got = float(np.mean(o["steps"][v][ch]))
            if abs(got - LAW[v]) > 0.02:
                fails.append(f"A{v:X} {ch}: {got:+.3f} dB, planted {LAW[v]:+.3f}")
            if len(o["steps"][v][ch]) != 3:
                fails.append(f"A{v:X} {ch}: {len(o['steps'][v][ch])} repeats, the table has 3")
    for ch, want_db in (("L", 15.31), ("R", 15.31)):
        if abs(o["pcmfm"][ch] - want_db) > 0.05:
            fails.append(f"PCM86/FM {ch} {o['pcmfm'][ch]:+.2f}, planted {want_db:+.2f}")
    for (ch, v), r in o["chan"].items():
        if abs(r["xtalk"] - (-55.0)) > 1.0:
            fails.append(f"crosstalk {r['xtalk']:+.1f} dB, planted -55")
        if abs(r["level"] - LAW[v & 15]) > 0.03:
            fails.append(f"one-channel level {r['level']:+.3f} at {v:02X}, planted {LAW[v & 15]:+.3f}")
    for (v, sh), r in o["amp"].items():
        want_db = LAW[v & 15] + db(2.0 ** -sh)
        if abs(r["L"] - want_db) > 0.05:
            fails.append(f"{v:02X}>>{sh}: {r['L']:+.3f} dB, planted {want_db:+.3f}")
    for (st, v), r in o["freq"].items():
        base = o["freq"][(st, 0xA0)]
        if abs(r["L"] - base["L"] - LAW[v & 15]) > 0.03:
            fails.append(f"stride {st} {v:02X}: {r['L'] - base['L']:+.3f}, planted {LAW[v & 15]:+.3f}")
    if abs(o["lines"][0]["L"][0] + 20.0) > 0.1 or abs(o["lines"][4]["L"][1] + 30.0) > 0.1:
        fails.append(f"line selects: {o['lines']}")
    if any(abs(r["L"][0]) > 0.05 or abs(r["L"][1]) > 0.05 for s, r in o["lines"].items() if s not in (0, 4)):
        fails.append("a line select with no planted effect moved a level")
    for v, r in o["bit4"].items():
        if abs(r["L"]) > 0.03:
            fails.append(f"bit 4 {v:02X}: {r['L']:+.3f}, planted 0")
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
        print(f"{len(parse(text)['segs'])} segments: " + ("FAIL" if bad else "the transcript matches the table"))
        return 1 if bad else 0
    if len(argv) == 2:
        text = Path(argv[0]).read_bytes().decode("ascii", "replace")
        bad = check(text)
        for b in bad:
            print("CHECK FAIL: " + b)
        if bio_note(text):
            print(bio_note(text))
        x, sr = load(argv[1])
        report(analyse(parse(text), x, sr), Path(argv[1]).name)
        return 1 if bad else 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
