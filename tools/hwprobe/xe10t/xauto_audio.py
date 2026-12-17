#!/usr/bin/env python3
"""xauto_audio.py - the XAUTO session's line-out recording: find the step markers, cut the
recording per step, and measure XE10A's audio sections against their captures.

The recorder runs for the whole unattended session (hours, one WAV). Every audio step is bracketed
by XE10A's markers (`/MARK=nn`, or `/MARKB=nn` and `/MARKE=nn` around another probe): two FM
sines at once, one of a low and one of a high group of four, 120 ms on and 40 ms off, six symbols
`A 5 K D1 D0 C`, then a second copy `5 A K D1 D0 C` (sec_audk.inc), so either copy alone places
the marker. The scan projects every 10 ms frame (60 ms Hann) onto
the eight tones, keeps frames whose two strongest tones carry most of the frame's energy, joins
runs of one symbol into events and accepts a message only with its sync, a kind B/E, two decimal
digits and the check nibble, so hours of other sound do not make markers.

USAGE
  xauto_audio.py --scan REC.wav                   the markers (time, kind, id) and the B..E steps
  xauto_audio.py --split REC.wav OUTDIR           one WAV per step (1 s before B to 1 s after E)
  xauto_audio.py REC.wav CAPTURE.TXT [...]        each XE10A capture's sections measured
  xauto_audio.py --compare A.txt B.txt            two reports of this tool (core vs machine), key by key
  xauto_audio.py --sweepn REC.wav SWEEPN.TXT ID   XE10U /OPNA3 /SWEEP /NOBUSY between markers ID:
                                                  which rhythm write each trial's hits kept
  xauto_audio.py --ssgsteps REC.wav CAPTURE.TXT   XE10A /ENVS: the level of each of the 32 SSG
                                                  envelope steps (shapes 9, 0, B)
  xauto_audio.py [--env STEPS.txt] REC.wav XE10B.TXT [...]
                                                  XE10B (the line-out session): FRESH, SSGLAW (with
                                                  --env, the --ssgsteps output of an AUDENV capture:
                                                  each fixed volume v against envelope level 2v+1),
                                                  A460, HF, HEADRM; LEAVE and PRESC as text
  xauto_audio.py --text CAPTURE.TXT [...]         XE10B's text-only sections (PRESC, LEAVE)
  xauto_audio.py --gen-inc [OUT]                  write sec_audkt.inc (marker tones, sine, ADPCM-B stream)
  xauto_audio.py --selftest                       synthetic recordings and captures

The recording is a RIFF WAVE file (PCM 16/24/32-bit or float, any rate, stereo); a capture is the
XE10A /O file of that step. Every level is a ratio inside the one recording, so the recorder's
gain cancels. Times on a capture's rows are ARTIC ticks (307200 Hz); the B and E markers' onsets
fit the recorder's clock to the ARTIC's.
"""
from __future__ import annotations

import math
import os
import re
import struct
import sys
import tempfile
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
INC = HERE / "sec_audkt.inc"
SRC = HERE / "sec_audk.inc"
ARTIC_HZ = 307200.0
OPNA_CLK = 7987200.0
FM_K = OPNA_CLK / 144 / 2 ** 21
PCM_RATE = 44100.0

MK_LOW = (560.0, 640.0, 740.0, 820.0)
MK_HIGH = (1090.0, 1200.0, 1320.0, 1550.0)
MK_SYM = 49152 / ARTIC_HZ
MK_ON = 36864 / ARTIC_HZ
MK_KIND = {0xB: "B", 0xE: "E"}

AD_AMP = 8192
AD_PERIOD = 16
AD_FS = OPNA_CLK / 144 * 0x4000 / 65536
AD_HZ = AD_FS / AD_PERIOD
STEP_MIN, STEP_MAX = 127, 24576
STEP_SCALE = (57, 57, 57, 57, 77, 102, 128, 153)
# YM2608 Application Manual, LFO FREQ CONTROL (register 0x22 bits 2:0), Hz
LFO_HZ = (3.98, 5.56, 6.02, 6.37, 6.88, 9.63, 48.1, 72.2)
FLATTOP = (0.21557895, 0.41663158, 0.277263158, 0.083578947, 0.006947368)


# ---------------------------------------------------------------- the generated tables

def fm_reg(f):
    """(block, fnum) with the F-NUM in 1024..2047 for the frequency nearest f."""
    for blk in range(8):
        fn = round(f / (FM_K * 2 ** blk))
        if fn < 2048:
            return blk, fn
    raise ValueError(f)


def fm_hz(blk, fn):
    return fn * 2 ** blk * FM_K


def mk_tones():
    return [fm_hz(*fm_reg(f)) for f in MK_LOW + MK_HIGH]


def sine_table():
    return [int(round(32767 * math.sin(2 * math.pi * k / 256))) for k in range(256)]


def adpcm_step(acc, step, n):
    """One nibble through the ADPCM-B decoder (ymfm adpcm_b_channel::clock, as
    tools/hwprobe/adpcmb/adpcmb_decode.py adpcm_step)."""
    d = (2 * (n & 7) + 1) * step // 8
    acc = max(-32768, min(32767, acc - d if n & 8 else acc + d))
    return acc, max(STEP_MIN, min(STEP_MAX, step * STEP_SCALE[n & 7] // 64))


def adpcm_stream():
    """(bytes, loop start byte): a greedy encoding of the 866.67 Hz sine from the decoder's reset
    state until the state (acc, step, phase) repeats; the bytes from the loop start repeat."""
    acc, step, nib, seen = 0, STEP_MIN, [], {}
    k = 0
    while True:
        key = (acc, step, k % AD_PERIOD)
        if k % 2 == 0 and key in seen and seen[key] % 2 == 0:
            s0 = seen[key]
            break
        seen.setdefault(key, k)
        want = AD_AMP * math.sin(2 * math.pi * k / AD_PERIOD)
        n = min(range(16), key=lambda c: (abs(adpcm_step(acc, step, c)[0] - want), c))
        acc, step = adpcm_step(acc, step, n)
        nib.append(n)
        k += 1
    nib = nib[:k]
    data = bytes((nib[i] << 4) | nib[i + 1] for i in range(0, k, 2))
    return data, s0 // 2


def adpcm_decode(data, start=(0, STEP_MIN)):
    acc, step = start
    out = []
    for b in data:
        for n in (b >> 4, b & 15):
            acc, step = adpcm_step(acc, step, n)
            out.append(acc)
    return np.array(out, float)


def gen_inc():
    def rows(vals, per, fmt):
        return "\n".join("    .%s   %s" % (fmt[0], ", ".join(fmt[1] % v for v in vals[i:i + per]))
                         for i in range(0, len(vals), per))
    regs = [fm_reg(f) for f in MK_LOW + MK_HIGH]
    data, loop = adpcm_stream()
    hz = " ".join("%.2f" % fm_hz(b, f) for b, f in regs)
    t = ["/* sec_audkt.inc - written by tools/hwprobe/xe10t/xauto_audio.py --gen-inc; regenerate, do not edit. */",
         "    .equ AB_LEN, %d" % len(data),
         "    .equ AB_LOOP, %d" % loop,
         "/* the marker tones, low group then high group: %s Hz */" % hz,
         "mk_hi:", rows([(b << 3) | (f >> 8) for b, f in regs], 8, ("byte", "0x%02X")),
         "mk_lo:", rows([f & 0xFF for b, f in regs], 8, ("byte", "0x%02X")),
         "au_sine:", rows([v & 0xFFFF for v in sine_table()], 8, ("word", "0x%04X")),
         "/* an 866.67 Hz ADPCM-B sine (amplitude %d), the bytes from AB_LOOP repeat */" % AD_AMP,
         "ab_data:", rows(list(data), 12, ("byte", "0x%02X")), ""]
    return "\n".join(t)


# ---------------------------------------------------------------- WAV

class Wav:
    """A RIFF WAVE file read in pieces (memory-mapped)."""

    def __init__(self, path):
        self.path = path
        with open(path, "rb") as f:
            head = f.read(12)
            if len(head) < 12 or head[:4] not in (b"RIFF", b"RF64") or head[8:12] != b"WAVE":
                raise SystemExit(f"{path}: not a RIFF WAVE file (convert it: ffmpeg -i IN -c:a pcm_s24le OUT.wav)")
            fmt = None
            ds64 = None
            while True:
                ch = f.read(8)
                if len(ch) < 8:
                    raise SystemExit(f"{path}: no data chunk")
                cid, size = ch[:4], struct.unpack("<I", ch[4:])[0]
                if cid == b"ds64":
                    body = f.read(size + (size & 1))
                    ds64 = struct.unpack("<Q", body[8:16])[0]
                elif cid == b"fmt ":
                    body = f.read(size + (size & 1))
                    tag, ch_n, sr, _, align, bits = struct.unpack("<HHIIHH", body[:16])
                    if tag == 0xFFFE:
                        tag = struct.unpack("<H", body[24:26])[0]
                    fmt = (tag, ch_n, sr, align, bits)
                elif cid == b"data":
                    self.off = f.tell()
                    self.size = ds64 if (size == 0xFFFFFFFF and ds64) else size
                    break
                else:
                    f.seek(size + (size & 1), 1)
        if fmt is None:
            raise SystemExit(f"{path}: no fmt chunk")
        self.tag, self.ch, self.sr, self.align, self.bits = fmt
        if self.tag not in (1, 3) or (self.tag == 3 and self.bits not in (32, 64)) or \
                (self.tag == 1 and self.bits not in (16, 24, 32)):
            raise SystemExit(f"{path}: format {self.tag}/{self.bits}-bit is not read here")
        self.n = self.size // self.align
        self.raw = np.memmap(path, dtype=np.uint8, mode="r", offset=self.off, shape=(self.n * self.align,))

    def read(self, i0, i1):
        """Frames [i0, i1) as float64 (channels, n), full scale 1.0."""
        i0, i1 = max(0, i0), min(self.n, i1)
        if i1 <= i0:
            return np.zeros((self.ch, 0))
        b = np.asarray(self.raw[i0 * self.align:i1 * self.align])
        if self.tag == 3:
            x = b.view("<f4" if self.bits == 32 else "<f8").astype(np.float64)
        elif self.bits == 16:
            x = b.view("<i2") / 32768.0
        elif self.bits == 32:
            x = b.view("<i4") / 2147483648.0
        else:
            t = b.reshape(-1, 3).astype(np.int32)
            v = t[:, 0] | (t[:, 1] << 8) | (t[:, 2] << 16)
            x = np.where(v & 0x800000, v - 0x1000000, v) / 8388608.0
        return x.reshape(-1, self.ch).T

    def secs(self, a, b):
        return self.read(int(round(a * self.sr)), int(round(b * self.sr)))


def write_wav(path, x, sr, bits=16):
    """x: (channels, n) float in -1..1."""
    ch, n = x.shape
    y = np.clip(x.T.reshape(-1), -1, 1)
    if bits == 16:
        data, tag = (y * 32767).round().astype("<i2").tobytes(), 1
    elif bits == 24:
        v = (y * 8388607).round().astype("<i4")
        data, tag = np.stack([v & 255, (v >> 8) & 255, (v >> 16) & 255], 1).astype(np.uint8).tobytes(), 1
    else:
        data, tag = y.astype("<f4").tobytes(), 3
    align = ch * bits // 8
    with open(path, "wb") as f:
        f.write(b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVE")
        f.write(b"fmt " + struct.pack("<IHHIIHH", 16, tag, ch, sr, sr * align, align, bits))
        f.write(b"data" + struct.pack("<I", len(data)) + data)


# ---------------------------------------------------------------- markers

def mk_check(k, d1, d0):
    return (k + 3 * d1 + 7 * d0 + 5) & 15


def mk_symbols(kind, ident, copy=1):
    d1, d0 = divmod(ident, 10)
    sync = [0xA, 0x5] if copy == 1 else [0x5, 0xA]
    return sync + [kind, d1, d0, mk_check(kind, d1, d0)]


def scan_frames(x, sr, t0, tones):
    """Per 10 ms frame: (time of the frame centre, symbol or -1, rms)."""
    w = int(round(0.060 * sr))
    hop = int(round(0.010 * sr))
    if len(x) < w:
        return []
    win = np.hanning(w)
    k = np.arange(w) / sr
    basis = win[:, None] * np.exp(-2j * np.pi * k[:, None] * np.array(tones)[None, :])
    c = (win.sum() ** 2) / (2 * (win ** 2).sum())
    fr = np.lib.stride_tricks.sliding_window_view(x, w)[::hop]
    p = np.abs(fr @ basis) ** 2
    e = ((fr * win) ** 2).sum(axis=1) + 1e-30
    frac = p / (e[:, None] * c)
    lo, hi = frac[:, :4], frac[:, 4:]
    lo_i, hi_i = lo.argmax(1), hi.argmax(1)
    lo_s, hi_s = np.sort(lo, 1), np.sort(hi, 1)
    rms = np.sqrt(e / (win ** 2).sum())
    ok = ((lo_s[:, -1] > 0.2) & (hi_s[:, -1] > 0.2) & (lo_s[:, -1] + hi_s[:, -1] > 0.7) &
          (lo_s[:, -2] < 0.05) & (hi_s[:, -2] < 0.05) & (rms > 1e-4))
    sym = np.where(ok, lo_i * 4 + hi_i, -1)
    times = t0 + (np.arange(len(fr)) * hop + w / 2) / sr
    return list(zip(times, sym, rms))


def events(frames):
    """Runs of one symbol of at least 50 ms: (start time, end time, symbol)."""
    out = []
    run = None
    for t, s, _ in frames:
        if run and s == run[2] and t - run[1] < 0.015:
            run[1] = t
            continue
        if run and run[1] - run[0] >= 0.04:
            out.append(tuple(run))
        run = [t, t, s] if s >= 0 else None
    if run and run[1] - run[0] >= 0.04:
        out.append(tuple(run))
    return out


def parse_messages(ev):
    """Valid messages: (time of the first copy's first symbol's run middle, kind, id, copy)."""
    msgs = []
    for i, (a, b, s) in enumerate(ev):
        if s not in (0xA, 0x5):
            continue
        mid = (a + b) / 2
        got = [s]
        for k in range(1, 6):
            want = mid + k * MK_SYM
            near = [e for e in ev[i + 1:i + 12] if abs((e[0] + e[1]) / 2 - want) < 0.04]
            if not near:
                break
            got.append(near[0][2])
        if len(got) < 6:
            continue
        s0, s1, kind, d1, d0, c = got
        copy = {(0xA, 0x5): 1, (0x5, 0xA): 2}.get((s0, s1))
        if copy is None or kind not in MK_KIND or d1 > 9 or d0 > 9 or c != mk_check(kind, d1, d0):
            continue
        msgs.append((float(mid - (copy - 1) * 7 * MK_SYM), MK_KIND[int(kind)], int(d1 * 10 + d0), copy))
    return msgs


def onset(x, sr, t_mid):
    """The first symbol's key-on: the 1 ms envelope's first crossing of half its level, searched
    from 100 ms before the run's middle."""
    a = max(0, int((t_mid - 0.10) * sr))
    b = int(t_mid * sr)
    seg = x[a:b]
    n = max(1, int(sr / 1000))
    m = len(seg) // n
    if m < 5:
        return t_mid - MK_ON / 2
    env = np.sqrt((seg[:m * n].reshape(m, n) ** 2).mean(1))
    ref = np.median(env[-20:])
    hit = np.nonzero(env > 0.5 * ref)[0]
    if len(hit) == 0:
        return t_mid - MK_ON / 2
    j = hit[0]
    frac = 0.0
    if j > 0 and env[j] > env[j - 1]:
        frac = (0.5 * ref - env[j - 1]) / (env[j] - env[j - 1])
    return (a + (j - 1 + frac) * n + n / 2) / sr


def scan(wav, block=30.0):
    """Every marker in the recording: dicts t (key-on of the first symbol, s), kind, id, copies."""
    tones = mk_tones()
    sr = wav.sr
    frames = []
    t = 0.0
    total = wav.n / sr
    while t < total:
        t0 = max(0.0, t - 0.03)         # half a 60 ms frame early: the frame grid runs on across blocks
        x = wav.secs(t0, t + block + 0.1).mean(0)
        fr = scan_frames(x, sr, t0, tones)
        frames.extend(f for f in fr if t <= f[0] < t + block and f[1] >= 0)
        t += block
    ev = events(frames)
    out = []
    for mid, kind, ident, copy in parse_messages(ev):
        prev = out[-1] if out else None
        if prev and prev["kind"] == kind and prev["id"] == ident and abs(mid - prev["mid"]) < 0.05:
            prev["copies"] += 1
            continue
        out.append(dict(kind=kind, id=ident, mid=mid, copies=1, copy=copy))
    for m in out:
        c = (m.pop("copy") - 1) * 7 * MK_SYM
        x = wav.secs(m["mid"] + c - 0.2, m["mid"] + c + 0.05).mean(0)
        m["t"] = onset(x, sr, 0.2) + m["mid"] - 0.2
    return out


def steps(markers):
    """B..E pairs by id, in time order: (B marker, E marker or None)."""
    out = []
    used = set()
    for i, m in enumerate(markers):
        if m["kind"] != "B":
            continue
        e = next((j for j in range(i + 1, len(markers)) if markers[j]["kind"] == "E"
                  and markers[j]["id"] == m["id"] and j not in used), None)
        if e is not None:
            nb = next((j for j in range(i + 1, e) if markers[j]["kind"] == "B"
                       and markers[j]["id"] == m["id"]), None)
            if nb is not None:
                e = None
        if e is not None:
            used.add(e)
        out.append((m, markers[e] if e is not None else None))
    return out


def hms(t):
    return "%d:%02d:%06.3f" % (t // 3600, (t % 3600) // 60, t % 60)


def do_scan(path):
    wav = Wav(path)
    mk = scan(wav)
    print(f"# {path}: {wav.sr} Hz, {wav.ch} ch, {wav.bits}-bit, {wav.n / wav.sr:.1f} s")
    print(f"## markers ({len(mk)})")
    for m in mk:
        print(f"   {hms(m['t'])}  {m['kind']} id={m['id']:02d} copies={m['copies']}")
    print("## steps")
    for b, e in steps(mk):
        if e:
            print(f"   id={b['id']:02d}  {hms(b['t'])} .. {hms(e['t'])}  {e['t'] - b['t']:.2f} s")
        else:
            print(f"   id={b['id']:02d}  {hms(b['t'])} .. (no end marker)")
    return 0


def do_split(path, outdir):
    wav = Wav(path)
    os.makedirs(outdir, exist_ok=True)
    for b, e in steps(scan(wav)):
        a = b["t"] - 1.0
        z = (e["t"] if e else b["t"] + 60.0) + 4.0
        name = os.path.join(outdir, "STEP%02d_%07.1f.wav" % (b["id"], b["t"]))
        write_wav(name, wav.secs(a, z), wav.sr, 24)
        print(f"{name}: {a:.3f} .. {z:.3f} s")
    return 0


# ---------------------------------------------------------------- the capture

def parse_capture(text):
    """{'args', 'sections': {name: {'state': {...}, 'rows': [(tag, kv)], 'restore': [..]}}}"""
    cap = {"args": "", "sections": {}, "order": []}
    cur = None
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        if line.startswith("XE10T v"):
            m = re.search(r" args=(.*) tag=", line)
            cap["args"] = m.group(1) if m else ""
        elif line.startswith("BEGIN:"):
            cur = {"state": {}, "rows": [], "restore": [], "other": []}
            cap["sections"][line[6:]] = cur
            cap["order"].append(line[6:])
        elif line.startswith("END:"):
            cur = None
        elif cur is not None:
            t = line.split()
            if not t:
                continue
            kv = dict(x.split("=", 1) for x in t if "=" in x)
            if t[0] == "X" and len(t) > 2:
                cur["rows"].append((t[2], kv))
            elif t[0] == "STATE":
                cur["state"].update(kv)
            elif t[0] == "RESTORE":
                cur["restore"].append(line)
            else:
                cur["other"].append(line)
    return cap


def num(kv, k, default=None):
    v = kv.get(k)
    if v is None:
        return default
    v = int(v)
    return None if v == 0xFFFFFFFF else v


class Align:
    """ARTIC ticks of the capture -> seconds in the recording."""

    def __init__(self, t_art, t_wav, t_art2=None, t_wav2=None):
        self.a0, self.w0 = t_art, t_wav
        self.scale = 1.0
        if t_art2 is not None and t_wav2 is not None and t_art2 != t_art:
            self.scale = (t_wav2 - t_wav) / ((t_art2 - t_art) / ARTIC_HZ)

    def __call__(self, ticks):
        return self.w0 + (ticks - self.a0) / ARTIC_HZ * self.scale


def align_capture(cap, markers):
    b = cap["sections"].get("MARKB")
    e = cap["sections"].get("MARKE")
    rb = next((kv for tag, kv in b["rows"] if tag == "MARK"), None) if b else None
    re_ = next((kv for tag, kv in e["rows"] if tag == "MARK"), None) if e else None
    if rb is None:
        return None, "no MARKB row in the capture"
    ident = int(rb["id"])
    tb = int(rb["t"])
    te = int(re_["t"]) if re_ else None
    best = None
    for mb, me in steps(markers):
        if mb["id"] != ident:
            continue
        if te is not None and me is not None:
            err = abs((me["t"] - mb["t"]) - (te - tb) / ARTIC_HZ)
        else:
            err = 1.0
        if best is None or err < best[0]:
            best = (err, mb, me)
    if best is None:
        return None, f"marker id {ident} not found in the recording"
    err, mb, me = best
    if te is not None and me is not None and err > 0.5:
        return None, f"marker id {ident}: B..E lasts {me['t'] - mb['t']:.2f} s, the capture says {(te - tb) / ARTIC_HZ:.2f} s"
    al = Align(tb, mb["t"], te, me["t"] if me else None)
    return al, "id %02d at %s, recorder %+.0f ppm" % (ident, hms(mb["t"]), (al.scale - 1) * 1e6)


# ---------------------------------------------------------------- measures

def db(v):
    return 20.0 * math.log10(max(float(v), 1e-12))


def tone(x, sr, f):
    """A flat-top windowed projection: the amplitude of the sine at f (full scale 1.0)."""
    n = len(x)
    if n < 16:
        return 0.0
    k = np.arange(n)
    w = sum(c * (-1) ** j * np.cos(2 * np.pi * j * k / (n - 1)) for j, c in enumerate(FLATTOP))
    ph = 2 * np.pi * f * k / sr
    return 2.0 * math.hypot(np.dot(x * w, np.cos(ph)), np.dot(x * w, np.sin(ph))) / np.sum(w)


def peaks(x, sr, n=2, fmin=50.0, fmax=None):
    """The n strongest spectral peaks: (Hz, amplitude), Hann + parabolic interpolation."""
    if len(x) < 64:
        return []
    w = np.hanning(len(x))
    sp = np.abs(np.fft.rfft(x * w)) * 2 / w.sum()
    f = np.fft.rfftfreq(len(x), 1 / sr)
    lo = np.searchsorted(f, fmin)
    hi = len(f) - 1 if fmax is None else np.searchsorted(f, fmax)
    out = []
    s = sp.copy()
    for _ in range(n):
        if hi <= lo + 2:
            break
        i = lo + int(np.argmax(s[lo:hi]))
        a, b, c = (np.log(max(s[j], 1e-15)) for j in (i - 1, i, i + 1))
        d = 0.5 * (a - c) / (a - 2 * b + c) if (a - 2 * b + c) != 0 else 0.0
        out.append((f[i] + d * (f[1] - f[0]), float(np.exp(b - 0.25 * (a - c) * d))))
        s[max(0, i - 6):i + 7] = 0
    return out


def rms(x):
    return float(np.sqrt(np.mean(x ** 2))) if len(x) else 0.0


def envelope(x, sr, ms=2.0):
    n = max(1, int(sr * ms / 1000))
    m = len(x) // n
    return np.sqrt((x[:m * n].reshape(m, n) ** 2).mean(1)), n / sr


class Rec:
    """The recording around one step, read once."""

    def __init__(self, wav, al, t_first, t_last):
        self.sr = wav.sr
        self.al = al
        self.a = al(t_first) - 1.0
        self.x = wav.secs(self.a, al(t_last) + 3.0)

    def win(self, t0, t1, c=None):
        a = int(round((self.al(t0) - self.a) * self.sr))
        b = int(round((self.al(t1) - self.a) * self.sr))
        a, b = max(0, a), max(0, min(self.x.shape[1], b))
        return self.x[:, a:b] if c is None else self.x[c, a:b]


S = int(ARTIC_HZ)


def ms(v):
    return int(v * ARTIC_HZ / 1000)


# ---- K9.2: PCMFMT

def pcm_bytes():
    sn = sine_table()
    out = []
    for j in range(64):
        l, r = sn[(4 * j) & 255] >> 2, sn[(8 * j) & 255] >> 2
        out += [(l >> 8) & 255, l & 255, (r >> 8) & 255, r & 255]
    return out


def pcm_model(dac):
    """One period (L, R) at 44100 Hz, full scale 1.0, of the K9.2 byte stream under the core's
    format table (src/pcm86/pc9821_pcm86.sv frame_bytes and frame_l/frame_r, NP2kai cbus/pcm86io.c)."""
    fmt = (dac >> 4) & 7
    nb = {0: 2, 1: 2, 2: 2, 3: 4, 4: 1, 5: 1, 6: 1, 7: 2}[fmt]
    b = pcm_bytes()
    L, R = [], []

    def s16(v):
        return v - 0x10000 if v & 0x8000 else v
    for i in range(256 // math.gcd(256, nb)):
        q = [b[(i * nb + k) % 256] for k in range(nb)]
        acc = 0
        for v in q:
            acc = (acc << 8) | v
        lo16, hi16, b0, b1 = acc & 0xFFFF, (acc >> 16) & 0xFFFF, acc & 255, (acc >> 8) & 255
        l = r = 0
        if fmt == 1:
            r = s16(lo16)
        elif fmt == 2:
            l = s16(lo16)
        elif fmt == 3:
            l, r = s16(hi16), s16(lo16)
        elif fmt == 5:
            r = s16(b0 << 8)
        elif fmt == 6:
            l = s16(b0 << 8)
        elif fmt == 7:
            l, r = s16(b1 << 8), s16(b0 << 8)
        L.append(l / 32768.0)
        R.append(r / 32768.0)
    return np.array(L), np.array(R)


PCM_FMAX = 8000.0


def harmonics(period, fmax=PCM_FMAX):
    """(Hz, amplitude, phase) of a 44100 Hz period's harmonics in 50..fmax Hz."""
    p = len(period)
    xf = np.fft.rfft(period) / p
    out = []
    for k in range(1, len(xf)):
        f = k * PCM_RATE / p
        if f > fmax:
            break
        a = 2 * abs(xf[k]) if 2 * k != p else abs(xf[k])
        if f >= 50 and a > 1e-6:
            out.append((f, a, float(np.angle(xf[k]))))
    return out


def an_pcmfmt(sec, rec, out):
    rows = sec["rows"]
    meas = {}
    for tag, kv in rows:
        t = int(kv["t"])
        on, off = num(kv, "on"), num(kv, "off")
        if on is None or off is None:
            continue
        x = rec.win(t + on + ms(100), t + off - ms(50))
        meas[tag] = (kv, x)
    ref = meas.get("F30") or next((meas[k] for k in meas if k.startswith("F3")), None)
    if ref is None:
        out.append("PCMFMT no reference row (F30)")
        return
    g = [db(tone(ref[1][c], rec.sr, PCM_RATE * (4, 8)[c] / 256)) - db(8191 / 32768) for c in (0, 1)]
    out.append("PCMFMT ref=F30 gainL=%.2f gainR=%.2f" % tuple(g))
    by_code = {}
    for tag, (kv, x) in meas.items():
        if not tag.startswith("F"):
            continue
        v = int(tag[1:], 16)
        rb = int(kv.get("rb", tag[1:]), 16)
        ml, mr = pcm_model(rb)
        res = []
        ok = True
        for c, (name, model) in enumerate((("L", ml), ("R", mr))):
            pk = peaks(x[c], rec.sr, 1, 50.0, PCM_FMAX)
            mf, ma = pk[0] if pk else (0.0, 0.0)
            mdb = db(ma) - g[c]
            hs = harmonics(model)
            pp = [max(hs, key=lambda h: h[1])[:2]] if hs else []
            if not pp or pp[0][1] < 1e-4:
                pf, pdb = 0.0, -200.0
                good = mdb < -45.0
            else:
                pf, pa = pp[0]
                pdb = db(pa)
                lev = db(tone(x[c], rec.sr, pf)) - g[c]
                near = min(hs, key=lambda h: abs(h[0] - mf))
                good = abs(lev - pdb) < 3.0 and abs(near[0] - mf) < 3.0 and db(near[1]) > pdb - 3.0
            ok &= good
            res.append("%sf=%.1f %sdb=%.1f %spf=%.1f %spdb=%.1f" % (name, mf, name, mdb, name, pf, name, pdb))
        verdict = "match" if ok else "DIFF"
        by_code.setdefault((v >> 4) & 7, []).append(ok)
        out.append("PCMFMT %s rb=%02X wr=%s full=%s empty=%s %s verdict=%s" %
                   (tag, rb, kv.get("wr"), kv.get("full"), kv.get("empty"), " ".join(res), verdict))
    for code in sorted(by_code):
        r = by_code[code]
        out.append("PCMFMT code=%d match=%d/%d" % (code, sum(r), len(r)))
    sg = {}
    for tag in ("SG7F", "SGFF"):
        if tag in meas:
            kv, x = meas[tag]
            sg[tag] = db(tone(x[0], rec.sr, PCM_RATE / 64))
    if len(sg) == 2:
        d = sg["SG7F"] - sg["SGFF"]
        kind = "signed" if d > 20 else "unsigned" if d < -20 else "unclear"
        out.append("PCMFMT SIGN l7f=%.1f lff=%.1f diff=%.1f verdict=%s" % (sg["SG7F"], sg["SGFF"], d, kind))


# ---- K9.10: ADPB

# sec_audk.inc ADPB: the byte S1 and S2 write after the stream (S0 and S3 end on a stream byte)
AB_LASTBYTE = {"S1": 0x08, "S2": 0x3B}


def ab_byte(data, loop, i):
    """The i-th byte ab_one writes: ab_data, then from its loop start again (sec_audk.inc ab_one)."""
    return data[i] if i < len(data) else data[loop + (i - len(data)) % (len(data) - loop)]


def adpb_model(nbytes, last=None, after=0.001, resume=0):
    """The decoder (adpcm_step) fed the stream's first nbytes bytes (then `last`, when given) and
    then starved, under three starve behaviours: `replay` decodes the last byte again at the
    sample rate, `hold` keeps its state, `zero` restarts from the reset state (0, STEP_MIN).
    -> {stop: the output at the stop / AD_AMP, replay: the replayed output `after` s later / AD_AMP,
    and with resume=n bytes after a 0.6 s starve (S3): resume_<mode>, the resumed 866.67 Hz tone
    against the fed one, dB}."""
    data, loop = adpcm_stream()
    seq = [ab_byte(data, loop, i) for i in range(nbytes)] + ([last] if last is not None else [])
    acc, step = 0, STEP_MIN
    out = []
    for b in seq:
        for n in (b >> 4, b & 15):
            acc, step = adpcm_step(acc, step, n)
            out.append(acc)
    res = {"stop": acc / AD_AMP}
    gap = int(round(0.6 * AD_FS / 2)) if resume else max(1, int(round(after * AD_FS / 2)))
    states = {"hold": (acc, step), "zero": (0, STEP_MIN)}
    a, s_ = acc, step
    for k in range(gap):
        for n in (seq[-1] >> 4, seq[-1] & 15):
            a, s_ = adpcm_step(a, s_, n)
        if k == max(0, int(round(after * AD_FS / 2)) - 1):
            res["replay"] = a / AD_AMP
    states["replay"] = (a, s_)
    if resume:
        fed = tone(np.array(out[-4000:], float), AD_FS, AD_HZ)
        nxt = bytes(ab_byte(data, loop, i) for i in range(nbytes, nbytes + resume))
        for mode, st in states.items():
            dec = adpcm_decode(nxt, st)
            res["resume_" + mode] = db(tone(dec[len(dec) // 4:], AD_FS, AD_HZ)) - db(fed)
    return res


def adpb_edge(x, sr, t_fe):
    """The stop edge near sample t_fe of x (the feed's tone, then the starved output): the edge e
    (0.05 ms grid, -2..+3 ms around t_fe) that least-squares fits a sine at AD_HZ plus a constant
    before it and a straight line after it. -> (e, the constant before, the line's value at e,
    the amplitude of the sine)."""
    w0, w1 = int(t_fe - 0.020 * sr), int(t_fe + 0.010 * sr)
    if w0 < 0 or w1 > len(x):
        return None
    y = x[w0:w1]
    k = np.arange(len(y))
    best = None
    for e in range(int(t_fe - 0.002 * sr) - w0, int(t_fe + 0.003 * sr) - w0, max(1, int(sr * 5e-5))):
        pre, post = k < e, k >= e
        ph = 2 * np.pi * AD_HZ * k[pre] / sr
        a = np.stack([np.sin(ph), np.cos(ph), np.ones(pre.sum())], 1)
        ca, ra = np.linalg.lstsq(a, y[pre], rcond=None)[:2]
        b = np.stack([np.ones(post.sum()), (k[post] - e) / sr], 1)
        cb, rb = np.linalg.lstsq(b, y[post], rcond=None)[:2]
        err = float((ra[0] if len(ra) else 0.0) + (rb[0] if len(rb) else 0.0))
        if best is None or err < best[0]:
            best = (err, w0 + e, ca[2], cb[0], math.hypot(ca[0], ca[1]))
    return best[1:] if best else None


def adpb_settle(x, sr, e, base, step, span=0.4):
    """The starved output after the edge e on the AC-coupled line out: the first zero crossing of
    (output - base) in 1 ms means (ms after e) and the extremum after it as a signed ratio of the
    step (the coupling's overshoot)."""
    n = max(1, int(sr / 1000))
    y = x[e:e + int(span * sr)] - base
    m = y[:len(y) // n * n].reshape(-1, n).mean(1)
    if not len(m) or step == 0:
        return None, None
    z = np.nonzero(np.sign(m) != np.sign(step))[0]
    if not len(z):
        return None, None
    tail = m[z[0]:]
    ext = tail[int(np.argmax(np.abs(tail)))]
    return float(z[0]), float(ext / step)


def an_adpb(sec, rec, out):
    data, loop = adpcm_stream()
    for tag, kv in sec["rows"]:
        t = int(kv["t"])
        fe, st, rs, re_ = num(kv, "fe"), num(kv, "st"), num(kv, "rs"), num(kv, "re")
        feed = rec.win(t + ms(150), t + fe - ms(50)).mean(0)
        lev = tone(feed, rec.sr, AD_HZ)
        band = rms(feed) * math.sqrt(2)
        starve_a = (re_ if re_ is not None else fe) + ms(20)
        starve = rec.win(t + starve_a, t + st - ms(20)).mean(0)
        s_rms = db(rms(starve) * math.sqrt(2)) - db(lev)
        s_866 = db(tone(starve, rec.sr, AD_HZ)) - db(lev)
        s_hi = db(tone(starve, rec.sr, AD_FS / 2)) - db(lev)
        pk = peaks(starve, rec.sr, 1, 40.0, 9000.0)
        pf = pk[0][0] if pk else 0.0
        if s_rms < -50:
            cls = "silent"
        elif s_866 > -10:
            cls = "tone866"
        elif s_hi > -50 and abs(pf - AD_FS / 2) < 30:
            cls = "tone%.0f" % (AD_FS / 2)
        else:
            cls = "other"
        rd = kv.get("rd", "")
        bits = "".join("B" if int(rd[i:i + 2], 16) & 8 else "-" for i in range(0, len(rd), 2))
        eos = "".join("E" if int(rd[i:i + 2], 16) & 4 else "-" for i in range(0, len(rd), 2))
        line = ("ADPB %s n=%s tmo=%s feed866=%.1f tone_vs_all=%.1f starve_rms=%.1f starve866=%.1f "
                "starve%.0f=%.1f starve_peak=%.1f class=%s brdy=%s eos=%s" %
                (tag, kv.get("n"), kv.get("tmo"), db(lev), db(lev) - db(band), s_rms, s_866,
                 AD_FS / 2, s_hi, pf, cls, bits, eos))
        # the stop edge: the signed step against the tone's amplitude, then how it settles
        w0 = t + fe - ms(60)
        xs = rec.win(w0, t + fe + ms(500)).mean(0)
        ed = adpb_edge(xs, rec.sr, (rec.al(t + fe) - rec.al(w0)) * rec.sr) if lev > 0 else None
        step = None
        if ed:
            e, base, post, _ = ed
            step = (post - base) / lev
            tz, over = adpb_settle(xs, rec.sr, e, base, post - base)
            sm = np.convolve(xs[e:], np.ones(max(1, int(rec.sr / 1000))) / max(1, int(rec.sr / 1000)), "same")
            resid = db(rms((xs[e:] - sm)[int(0.02 * rec.sr):]) * math.sqrt(2)) - db(lev)
            line += " step=%+.2f zero_ms=%s over=%s resid=%.1f" % (
                step, "-" if tz is None else "%.0f" % tz, "-" if over is None else "%+.2f" % over, resid)
        # the decoder models at the same point: replay of the last byte, hold, zero
        n = num(kv, "n")
        if n is not None and tag in ("S0", "S1", "S2"):
            last = AB_LASTBYTE.get(tag)
            m = adpb_model(n - (1 if last is not None else 0), last)
            line += " model_replay=%+.2f model_hold=%+.2f model_zero=+0.00" % (m["replay"], m["stop"])
        out.append(line)
        if rs is not None and re_ is not None:
            mid = rec.win(t + fe + ms(20), t + rs - ms(20)).mean(0)
            res = rec.win(t + rs + ms(150), t + re_ - ms(50)).mean(0)
            r866 = db(tone(res, rec.sr, AD_HZ)) - db(lev)
            out[-1] += " gap_rms=%.1f resume866=%.1f" % (db(rms(mid) * math.sqrt(2)) - db(lev), r866)
            if step is not None:
                # the stop's byte is not logged: every phase of the stream's loop, the one whose
                # replayed output 1 ms after the stop is nearest the measured step
                ph = min(range(len(data), len(data) + (len(data) - loop)),
                         key=lambda i: abs(adpb_model(i)["replay"] - step))
                m = adpb_model(ph, resume=2000)
                out[-1] += (" model_replay=%+.2f resume_replay=%.1f resume_hold=%.1f resume_zero=%.1f" %
                            (m["replay"], m["resume_replay"], m["resume_hold"], m["resume_zero"]))


# ---- K9.13: ENVF, ENVS

def first_cross(env, dt, thr, start=0):
    hit = np.nonzero(env[start:] >= thr)[0]
    return None if len(hit) == 0 else (start + hit[0]) * dt


def last_above(env, dt, thr, start):
    seg = env[start:]
    below = np.nonzero(seg < thr)[0]
    return None if len(below) == 0 else (start + below[0]) * dt


def mod_rate(sig, dt, fmin, fmax):
    if len(sig) < 16:
        return 0.0, 0.0
    s = sig - np.mean(sig)
    n = 1 << int(math.ceil(math.log2(len(s) * 8)))
    sp = np.abs(np.fft.rfft(s * np.hanning(len(s)), n))
    f = np.fft.rfftfreq(n, dt)
    lo, hi = np.searchsorted(f, fmin), np.searchsorted(f, fmax)
    if hi <= lo:
        return 0.0, 0.0
    i = lo + int(np.argmax(sp[lo:hi]))
    d = 0.0
    if 0 < i < len(sp) - 1:             # parabolic interpolation of the log magnitude, as peaks()
        a, b, c = (math.log(max(float(sp[j]), 1e-15)) for j in (i - 1, i, i + 1))
        d = 0.5 * (a - c) / (a - 2 * b + c) if (a - 2 * b + c) != 0 else 0.0
    return float(f[i] + d * (f[1] - f[0])), float(np.percentile(sig, 95) - np.percentile(sig, 5))


def fmt_opt(v, f="%.3f"):
    return "-" if v is None else f % v


def tone_env(x, sr, f0, bw=150.0, step=0.001):
    """The amplitude of the tone at f0 through time: x shifted down by f0 and band-limited to
    +-bw Hz (an ideal FFT low-pass), sampled every `step` s. A hum or a harmonic further than bw
    from f0 does not ripple it, so an LFO depth reads as the tone's own."""
    if len(x) < 64:
        return np.zeros(0), step
    k = np.arange(len(x))
    z = x * np.exp(-2j * np.pi * f0 * k / sr)
    Z = np.fft.fft(z)
    f = np.fft.fftfreq(len(z), 1 / sr)
    Z[np.abs(f) > bw] = 0
    a = 2 * np.abs(np.fft.ifft(Z))
    n = max(1, int(round(step * sr)))
    return a[::n], n / sr


def lfo_depth(edb, dt, fmin=1.0, fmax=100.0):
    """(rate Hz, depth dB) of a dB envelope after a straight-line detrend: the spectral peak
    and the 95th-5th percentile spread."""
    if len(edb) < 16:
        return 0.0, 0.0
    k = np.arange(len(edb))
    r = edb - np.polyval(np.polyfit(k, edb, 1), k)
    rate, _ = mod_rate(r, dt, fmin, fmax)
    return rate, float(np.percentile(r, 95) - np.percentile(r, 5))


def lfo_index(tag):
    """The 0x22 rate a segment set (the digit in AM3/PM7/OAM3/OPM7; 3 for OAS*, OPS3, OAMN, OAMK)."""
    m = re.match(r"^(?:AM|PM|OAM|OPM)(\d)$", tag)
    return int(m.group(1)) if m else 3


DRUM_RE = re.compile(r"^(G|H|L|C)(BD|SD|TOP|HH|TOM|RIM)(\d*|17|0F|T37)$")


def drum_summary(name, drums, out):
    """G/H/L/C drum rows against each other: the G trials' spread, H and C against the G mean,
    the level ladder's steps. The pan tells the preset (L only, level 0) from the written
    (L+R, level 1F) value."""
    g = {}
    for tag, v in drums.items():
        m = DRUM_RE.match(tag)
        if m.group(1) == "G":
            g.setdefault(m.group(2), []).append(v)
    for d, vs in g.items():
        a = np.array(vs)
        out.append("%s G%s trials=%d L=%.2f R=%.2f spread=%.2f" % (
            name, d, len(vs), a[:, 0].mean(), a[:, 1].mean(),
            float(max(np.ptp(a[:, 0]), np.ptp(a[:, 1])))))
    for tag, (l_, r_, fl) in drums.items():
        m = DRUM_RE.match(tag)
        if m.group(1) == "G" or m.group(2) not in g:
            continue
        a = np.array(g[m.group(2)])
        gl, gr = a[:, 0].mean(), a[:, 1].mean()
        dl, dr_ = l_ - gl, r_ - gr
        if max(l_, r_) < fl + 10:
            cls = "silent"
        elif abs(dl) < 3 and abs(dr_) < 3:
            cls = "as_G"
        elif r_ < l_ - 15:
            cls = "L_only"
        else:
            cls = "other"
        out.append("%s %s vs_G dL=%.2f dR=%.2f class=%s" % (name, tag, dl, dr_, cls))


def an_env(name, sec, rec, out, ref_peak):
    drums = {}
    for tag, kv in sec["rows"]:
        t = int(kv["t"])
        on, off, end = num(kv, "on"), num(kv, "off"), num(kv, "end")
        if on is None:
            continue
        # 0xA460 bit 0 clear at the segment's end: the Xe10 dropped its 0x10-0x1F, 0x22 and
        # 0xB4-0xB7 writes (sec_audk.inc ENVF/ENVS), so no LFO rate or drum is measured there
        closed = "a460" in kv and not int(kv["a460"], 16) & 1
        x = rec.win(t + on - ms(20), t + end).mean(0)
        env, dt = envelope(x, rec.sr)
        i_on = int(round(0.020 / dt))
        edb = 20 * np.log10(np.maximum(env, 1e-9))
        pk = float(edb[i_on:].max()) if len(edb) > i_on else -200.0
        ip = i_on + int(np.argmax(edb[i_on:])) if len(edb) > i_on else 0
        rel = pk - ref_peak
        offt = None if off is None else (off - on) / ARTIC_HZ
        i_off = None if offt is None else i_on + int(round(offt / dt))
        f = ["peak=%.2f" % rel, "t_peak=%.3f" % ((ip - i_on) * dt)]
        if tag.startswith(("FREF", "AR", "DR", "SL", "SR", "RR", "KS", "BREF")):
            a3 = first_cross(edb, dt, pk - 3.0, i_on)
            f.append("attack3=%s" % fmt_opt(None if a3 is None else a3 - i_on * dt))
            for tt in (0.1, 0.25, 0.5, 1.0):
                j = i_on + int(round(tt / dt))
                if (i_off is None or j < i_off) and j < len(edb):
                    f.append("l%03d=%.2f" % (tt * 1000, edb[j] - pk))
            if i_off is not None and i_off < len(edb):
                lvl = edb[max(i_on, i_off - 3):i_off].mean()
                r20 = last_above(edb, dt, lvl - 20, i_off)
                r40 = last_above(edb, dt, lvl - 40, i_off)
                f.append("rel20=%s rel40=%s" % (fmt_opt(None if r20 is None else r20 - i_off * dt),
                                                fmt_opt(None if r40 is None else r40 - i_off * dt)))
        if re.match(r"^(AM\d|OAM\d|OAS\d|OAMN)$", tag):
            y = rec.win(t + on + ms(200), t + (off or end) - ms(50)).mean(0)
            ev_, edt = tone_env(y, rec.sr, fm_hz(4, 1040))
            rate, depth = lfo_depth(20 * np.log10(np.maximum(ev_, 1e-9)), edt)
            f.append("rate=%s depth=%.2f res=%.2f lfo_hz=%.2f" % (
                "-" if closed else "%.3f" % rate, depth, rec.sr / max(len(y), 1), LFO_HZ[lfo_index(tag)]))
        if tag == "OAMK":
            m2 = num(kv, "m2")
            sw = (m2 - on) if m2 is not None else ms(500)
            for k, a, b in (("a", ms(100), sw - ms(20)), ("b", sw + ms(100), (off or end) - on - ms(50))):
                y = rec.win(t + on + a, t + on + b).mean(0)
                ev_, edt = tone_env(y, rec.sr, fm_hz(4, 1040))
                rate, depth = lfo_depth(20 * np.log10(np.maximum(ev_, 1e-9)), edt)
                f.append("rate_%s=%.2f depth_%s=%.2f" % (k, rate, k, depth))
            f.append("lfo_hz=%.2f" % LFO_HZ[3])
        if re.match(r"^(PM\d|OPM\d|OPS3)$", tag):
            y = rec.win(t + on + ms(200), t + (off or end) - ms(50)).mean(0)
            zc = np.nonzero((y[:-1] < 0) & (y[1:] >= 0))[0]
            if len(zc) > 8:
                tz = zc + (-y[zc]) / (y[zc + 1] - y[zc])
                inst = rec.sr / np.diff(tz)
                tm = (tz[1:] + tz[:-1]) / 2 / rec.sr
                grid = np.arange(tm[0], tm[-1], 0.002)
                fi = np.interp(grid, tm, inst)
                cents = 1200 * np.log2(fi / np.median(fi))
                rate, depth = mod_rate(cents, 0.002, 1.0, 100.0)
                f.append("rate=%s depth_cents=%.1f res=%.2f lfo_hz=%.2f" % (
                    "-" if closed else "%.3f" % rate, depth, rec.sr / max(len(y), 1),
                    LFO_HZ[lfo_index(tag)]))
        if tag.startswith("E") and len(tag) == 3:
            seg = env[i_on:i_off] if i_off else env[i_on:]
            if len(seg) > 50:
                s = seg - seg.mean()
                ac = np.correlate(s, s, "full")[len(s) - 1:]
                lag0 = int(0.01 / dt)
                if ac[0] > 0 and len(ac) > lag0 + 2:
                    j = lag0 + int(np.argmax(ac[lag0:]))
                    f.append("period=%.4f acf=%.2f" % (j * dt, ac[j] / ac[0]))
                n3 = int(0.03 / dt)
                f.append("first=%.2f last=%.2f" % (db(seg[:n3].mean()) - ref_peak, db(seg[-n3:].mean()) - ref_peak))
        if tag.startswith("N"):
            y = rec.win(t + on + ms(50), t + (off or end) - ms(50)).mean(0)
            sp = np.abs(np.fft.rfft(y * np.hanning(len(y)))) ** 2 if len(y) > 64 else np.zeros(2)
            fr = np.fft.rfftfreq(len(y), 1 / rec.sr) if len(y) > 64 else np.zeros(2)
            cen = float((sp * fr).sum() / max(sp.sum(), 1e-30))
            f.append("centroid=%.0f rms=%.2f" % (cen, db(rms(y) * math.sqrt(2)) - ref_peak))
        if re.match(r"^D(BD|SD|TOP|HH|TOM|RIM)$", tag):
            d20 = last_above(edb, dt, pk - 20, ip)
            d40 = last_above(edb, dt, pk - 40, ip)
            o30 = first_cross(edb, dt, pk - 30, 0)
            f.append("onset=%s dur20=%s dur40=%s" % (fmt_opt(None if o30 is None else o30 - i_on * dt),
                                                     fmt_opt(None if d20 is None or o30 is None else d20 - o30),
                                                     fmt_opt(None if d40 is None or o30 is None else d40 - o30)))
        md = DRUM_RE.match(tag)
        if md:
            y = rec.win(t + on - ms(20), t + end)
            ch = []
            for c in (0, 1):
                e_c, _ = envelope(y[c], rec.sr)
                ch.append(db(e_c[i_on:].max()) - ref_peak if len(e_c) > i_on else -200.0)
            pre = rec.win(t + on - ms(60), t + on - ms(10)).mean(0)
            fl = db(rms(pre) * math.sqrt(2)) - ref_peak
            d20 = last_above(edb, dt, pk - 20, ip)
            o20 = first_cross(edb, dt, pk - 20, i_on)
            f.append("L=%.2f R=%.2f floor=%.2f onset=%s dur20=%s" % (
                ch[0], ch[1], fl, fmt_opt(None if o20 is None else o20 - i_on * dt),
                fmt_opt(None if d20 is None or o20 is None else d20 - o20)))
            drums[tag] = (ch[0], ch[1], fl)
        if tag in ("DENSE", "ODENSE"):
            y = rec.win(t + on, t + (off or end), None)
            a = np.abs(y)
            p = float(a.max()) if a.size else 0.0
            f.append("peak_dbfs=%.2f clip_frac=%.5f crest=%.2f" %
                     (db(p), float((a >= 0.98 * p).mean()) if p else 0.0, db(p) - db(rms(y.reshape(-1)))))
        if closed:
            f.append("closed=1")
        out.append("%s %s %s" % (name, tag, " ".join(f)))
    if drums:
        drum_summary(name, drums, out)


# ---- K9.14: BEEP

# the mains hum in the Xe10 recordings: the strongest peak of 15 of their 20 P rows at 119.78-120.46
# Hz, the second harmonic of 60 Hz (docs/probes/XAUTO{,2}-XE10-AUDBEEP-decode.txt P rows' peak_f)
HUM_HZ = 60.0


def tone_floor(x, sr, f):
    """The noise a tone() projection at f reads in this window: the median of the projections at
    f +- 6..15 of its 4-bin flat-top main lobes (same window, same noise bandwidth), so a tone at
    f does not raise it."""
    df = 4.0 * sr / max(len(x), 1)
    vals = [tone(x, sr, f + s * k * df) for k in range(6, 16) for s in (-1, 1) if f + s * k * df > 10]
    return float(np.median(vals)) if vals else 0.0


def an_beep(sec, rec, out):
    """Each beeper row's level at the expected frequency against that window's own floor (the
    same projection beside it); P rows at clk/div, the strongest peak reported apart; heard when
    the level clears the floor by 10 dB. A P row at a multiple of HUM_HZ takes the 2 kHz rows'
    level at its frequency as the floor when that is higher (hum=1). c35on/c35off: system port C after the on and the off
    (bit 3 clear = the buzzer on)."""
    strap = int(sec["state"].get("strap0501", "00"), 16)
    clk = 1996800.0 if strap & 0x80 else 2457600.0
    ref = None
    ab_x = [rec.win(int(kv["t"]) + num(kv, "on") + ms(100), int(kv["t"]) + num(kv, "off") - ms(50))
            for tag, kv in sec["rows"] if re.match(r"^[AB][0-9A-F]$", tag)]
    n_p = min((len(y[0]) for y in ab_x), default=0)
    ab_x = [y[:, :n_p] for y in ab_x]
    for tag, kv in sec["rows"]:
        t = int(kv["t"])
        on, off = num(kv, "on"), num(kv, "off")
        if tag == "BREF":
            y = rec.win(t + on + ms(150), t + off - ms(50)).mean(0)
            lv = db(tone(y, rec.sr, fm_hz(4, 1040)))
            ref = lv if ref is None else ref
            out.append("BEEP BREF fm=%.2f" % (lv - ref))
            continue
        if ref is None:
            continue
        x = rec.win(t + on + ms(100), t + off - ms(50))
        fexp = clk / int(kv["div"]) if tag.startswith("P") else clk / (998 if strap & 0x80 else 1229)
        lv = [db(tone(x[c], rec.sr, fexp)) - ref for c in (0, 1)]
        fl = max(db(tone_floor(x[c], rec.sr, fexp)) for c in (0, 1)) - ref
        port = ""
        if "c35on" in kv:
            c_on, c_off = int(kv["c35on"], 16), int(kv["c35off"], 16)
            port = " c35on=%02X c35off=%02X buzzer=%s/%s" % (
                c_on, c_off, "on" if not c_on & 8 else "OFF", "off" if c_off & 8 else "ON")
        hum = ""
        if tag.startswith("P") and abs(fexp - HUM_HZ * round(fexp / HUM_HZ)) < 4.0 * rec.sr / x.shape[1]:
            # f_exp on a mains harmonic: the floor is that frequency in the 2 kHz rows' windows
            # (the same length, the beeper elsewhere), the median over them
            hv = [max(tone(y[c], rec.sr, fexp) for c in (0, 1)) for y in ab_x]
            if hv:
                fl = max(fl, db(float(np.median(hv))) - ref)
                hum = " hum=1"
        heard = "yes" if max(lv) > fl + 10 else "no"
        if tag.startswith("P"):
            pk = peaks(x.mean(0), rec.sr, 1, 20.0, min(rec.sr / 2 - 100, 20000.0))
            mf, ma = pk[0] if pk else (0.0, 0.0)
            out.append("BEEP %s div=%04X f_exp=%.2f L=%.2f R=%.2f floor=%.2f%s heard=%s peak_f=%.2f "
                       "peak=%.2f%s" % (tag, int(kv["div"]), fexp, lv[0], lv[1], fl, hum, heard, mf,
                                        db(ma) - ref, port))
            continue
        if "wr" not in kv:
            out.append("BEEP %s L=%.2f R=%.2f floor=%.2f heard=%s%s" % (tag, lv[0], lv[1], fl, heard, port))
            continue
        wr, rb = int(kv["wr"], 16), int(kv["rb"], 16)
        out.append("BEEP %s wr=%02X rb=%02X back=%s vol=%d L=%.2f R=%.2f floor=%.2f heard=%s%s" %
                   (tag, wr, rb, kv.get("back"), (rb >> 2) & 3, lv[0], lv[1], fl, heard, port))


# ---------------------------------------------------------------- XE10B: the line-out session

F_REF = fm_hz(4, 1040)                  # sec_audk.inc ev_bref / sec_audl.inc lv_ref: 440.1 Hz


def ssg_hz(tp):
    """The YM2608 SSG tone: the master clock / 4 / 16 / TP (sndtest.s TP 284 = 439.4 Hz)."""
    return OPNA_CLK / 4 / 16 / tp


F_PCM = PCM_RATE * 4 / 256              # the 256-entry sine at stride 4: 689.06 Hz
F_SSG_A = ssg_hz(284)
F_SSG_H = ssg_hz(350)                   # A460 and HEADRM's SSG: 356.6 Hz
# the 0xA468 bits 2:0 rates, 44100 Hz / 1, 4/3, 2, 8/3, 4, 16/3, 8, 32/3 (index 6 measured as 44100/8:
# docs/probes/XAUTO2-XE10-PCMK.TXT DRAIN): nominal only, the HF rows measure f0 and derive fs from it
PCM_FS = (44100.0, 33075.0, 22050.0, 16537.5, 11025.0, 8268.75, 5512.5, 4134.375)
# sec_audl.inc FMHF: tag -> (MULTI, block, F-NUM)
HF_FM = {"FM01K": (1, 5, 1182), "FM05K": (1, 7, 1477), "FM08K": (2, 7, 1182), "FM10K": (2, 7, 1477),
         "FM12K": (3, 7, 1182), "FM14K": (3, 7, 1379), "FM16K": (4, 7, 1182), "FM18K": (4, 7, 1329),
         "FM20K": (4, 7, 1477)}
HR_COMP = {"REF": (0, 1, 0), "F2": (0, 2, 0), "F4": (0, 4, 0), "F6": (0, 6, 0), "P": (1, 0, 0),
           "S": (0, 0, 1), "PF1": (1, 1, 0), "PF2": (1, 2, 0), "PF4": (1, 4, 0), "PF6": (1, 6, 0),
           "PF6S": (1, 6, 1)}           # (PCM, FM channels, SSG)


def lv_amp(rec, t0, t1, f, search=0.0):
    """Per-channel amplitude of the tone at f (Hz of the machine's clock) in [t0, t1) ARTIC."""
    x = rec.win(t0, t1)
    if x.shape[1] < 64:
        return [0.0] * x.shape[0]
    fr = f / rec.al.scale
    if search:
        pk = peaks(x.mean(0), rec.sr, 1, fr * (1 - search), fr * (1 + search))
        if pk:
            fr = pk[0][0]
    return [tone(x[c], rec.sr, fr) for c in range(x.shape[0])]


def refine_freq(x, sr, f, it=3):
    """f refined by the phase advance of the tone between the two halves of x (Hann each)."""
    n = len(x) // 2
    if n < 64:
        return f
    w = np.hanning(n)
    k = np.arange(2 * n)
    for _ in range(it):
        e = np.exp(-2j * np.pi * f * k / sr)
        z1 = np.dot(x[:n] * w, e[:n])
        z2 = np.dot(x[n:2 * n] * w, e[n:])
        f += float(np.angle(z2 / z1)) / (2 * np.pi * n / sr)
    return f


def dbm(a):
    """The mean of the channels' levels in dB."""
    return float(np.mean([db(v) for v in a]))


def lv_win(kv, a="on", b="off", lead=150, tail=50):
    t = int(kv["t"])
    return t + num(kv, a) + ms(lead), t + num(kv, b) - ms(tail)


def ref_curve(rows, rec):
    """The REF rows' FM level against time: a function t -> dB (linear between the REFs)."""
    pts = []
    for tag, kv in rows:
        if tag == "REF" and num(kv, "on") is not None:
            a, b = lv_win(kv)
            pts.append((int(kv["t"]), dbm(lv_amp(rec, a, b, F_REF, 0.002))))
    if not pts:
        return None, []
    ts, vs = zip(*pts)
    return (lambda t: float(np.interp(t, ts, vs))), list(vs)


def mean_sd(v):
    v = list(v)
    if not v:
        return float("nan"), float("nan")
    return float(np.mean(v)), float(np.std(v, ddof=1)) if len(v) > 1 else 0.0


def load_envsteps(path):
    """`--env` file (xauto_audio.py --ssgsteps output): level k (0-31) -> dB re level 31, the
    mean over its ENVS rows."""
    acc = {}
    for line in Path(path).read_text().splitlines():
        if not line.startswith("ENVS "):
            continue
        for m in re.finditer(r"\bL(\d+)=(-?\d+(?:\.\d+)?)", line):
            acc.setdefault(int(m.group(1)), []).append(float(m.group(2)))
    return {k: float(np.mean(v)) for k, v in acc.items()}


def an_ssglaw(sec, rec, out, env=None):
    rows = sec["rows"]
    ref, refs = ref_curve(rows, rec)
    if ref is None:
        out.append("SSGLAW no REF row")
        return
    out.append("SSGLAW REF n=%d spread=%.3f" % (len(refs), max(refs) - min(refs)))
    per, floors, seen = {}, [], {}
    for tag, kv in rows:
        if not re.match(r"^[ABC]\d\d$", tag):
            continue
        a, b = lv_win(kv, lead=100)
        lv = lv_amp(rec, a, b, F_SSG_A, 0.002)
        t = int(kv["t"])
        rel = dbm(lv) - ref(t)
        end = t + num(kv, "end")
        fl = dbm(lv_amp(rec, end + ms(20), end + ms(230), F_SSG_A)) - ref(t)
        seen[tag] = seen.get(tag, 0) + 1
        per.setdefault(tag, []).append(rel)
        floors.append(fl)
        out.append("SSGLAW %s.%d L=%.2f R=%.2f re_ref=%.3f floor=%.2f" %
                   (tag, seen[tag], db(lv[0]) - ref(t), db(lv[1]) - ref(t), rel, fl))
    if "A15" not in per:
        out.append("SSGLAW no A15 row")
        return
    top, _ = mean_sd(per["A15"])
    floor = float(np.median(floors))
    out.append("SSGLAW A15 re_ref=%.3f floor=%.2f (the law below is dB re A15, mean +- sd of the repeats)" % (top, floor))
    worst = 0.0
    for v in range(15, -1, -1):
        tag = "A%02d" % v
        if tag not in per:
            continue
        m, sd = mean_sd(per[tag])
        d = m - top
        line = "SSGLAW LAW%02d n=%d db=%.3f sd=%.3f margin=%.1f" % (v, len(per[tag]), d, sd, m - floor)
        if env and env.get(2 * v + 1, -200.0) > -150:
            e = env[2 * v + 1]
            line += " env%02d=%.3f dev=%.3f" % (2 * v + 1, e, d - e)
            if m - floor > 10 and e > -50:
                worst = max(worst, abs(d - e))
        out.append(line)
    for ch in "BC":
        tag = ch + "15"
        if tag in per:
            m, sd = mean_sd(per[tag])
            out.append("SSGLAW BAL%s n=%d db=%.3f sd=%.3f" % (ch, len(per[tag]), m - top, sd))
    if env:
        out.append("SSGLAW ENVLAW worst_dev=%.3f verdict=%s" %
                   (worst, "match" if worst <= 0.3 else "DIFF"))


def a460_marks(kv):
    """An XE10B built before sec_audl.inc's lv_mkn table was spaced to the dword marker slots
    printed the third marker as `m4=` and the fourth under a key read from past the table (bytes,
    then `=`); recover m3 and m4 from such a row. Returns (kv, legacy)."""
    if "m3" in kv or "m4" not in kv:
        return kv, False
    junk = [v for k, v in kv.items() if not re.match(r"^[A-Za-z0-9_]+$", k)
            and re.match(r"^=?\d+$", v)]
    if len(junk) != 1:
        return kv, False
    fixed = dict(kv)
    fixed["m3"], fixed["m4"] = kv["m4"], junk[0].lstrip("=")
    return fixed, True


def an_a460(sec, rec, out):
    rows = sec["rows"]
    srcs = (("fm", F_REF), ("ssg", F_SSG_H), ("pcm", F_PCM))
    acc, seen = {}, {}
    for tag, kv in rows:
        if tag not in ("A460W", "A460C"):
            continue
        t = int(kv["t"])
        kv, legacy = a460_marks(kv)
        rel = [num(kv, k) for k in ("on", "m2", "m3", "m4", "off")]
        if None in rel:
            out.append("A460 %s SKIP t=%d: no on/m2/m3/m4/off times" % (tag, t))
            continue
        if legacy:
            out.append("A460 %s t=%d: m3/m4 read from the mislabelled row (XE10B before the "
                       "lv_mkn fix: m3 printed as m4, m4 under a garbage key)" % (tag, t))
        mk = [t + v for v in rel]
        wins = [(mk[i] + ms(150), mk[i + 1] - ms(50)) for i in range(4)]
        seen[tag] = seen.get(tag, 0) + 1
        f = []
        for name, hz in srcs:
            lv = [dbm(lv_amp(rec, a, b, hz, 0.002)) for a, b in wins]
            d = [v - lv[0] for v in lv[1:]]
            acc.setdefault((tag, name), []).append(d)
            f.append("%s=%s" % (name, "/".join("%.2f" % x for x in d)))
        out.append("A460 %s.%d rb=%s %s" % (tag, seen[tag], kv.get("rb", "-"), " ".join(f)))
    for name, _ in srcs:
        if (("A460W", name) not in acc) or (("A460C", name) not in acc):
            continue
        w = np.mean(acc[("A460W", name)], 0)
        c = np.mean(acc[("A460C", name)], 0)
        cls = []
        for k, wr in enumerate(("02", "03", "AF")):
            d = w[k] - c[k]
            cls.append("%s:%s" % (wr, "cut" if d < -20 else "kept" if abs(d) < 0.5 else "%+.2f" % d))
        out.append("A460 %s W=%s C=%s verdict=%s" % (name.upper(), "/".join("%.2f" % x for x in w),
                                                     "/".join("%.2f" % x for x in c), ",".join(cls)))


def hf_freq(tag):
    if tag in HF_FM:
        mul, blk, fn = HF_FM[tag]
        return "fm", mul * fm_hz(blk, fn)
    m = re.match(r"^ST(\d{3})$", tag)
    if m:
        return "ssg", ssg_hz(int(m.group(1)))
    m = re.match(r"^P(\d)S([0-9A-F]{2})$", tag)
    if m:
        return "pcm%s" % m.group(1), PCM_FS[int(m.group(1))] * int(m.group(2), 16) / 256
    return None, None


def an_hf(sec, rec, out):
    rows = sec["rows"]
    ref, _ = ref_curve(rows, rec)
    if ref is None:
        out.append("HF no REF row")
        return
    lv, extra = {}, {}
    for tag, kv in rows:
        kind, f = hf_freq(tag)
        if kind is None:
            continue
        a, b = lv_win(kv)
        t = int(kv["t"])
        x = rec.win(a, b).mean(0)
        fr = f / rec.al.scale
        pk = peaks(x, rec.sr, 1, fr * 0.97, fr * 1.03) if kind.startswith("pcm") else \
            peaks(x, rec.sr, 1, fr * 0.995, fr * 1.005)
        if pk:
            fr = refine_freq(x, rec.sr, pk[0][0])
        fund = dbm(lv_amp(rec, a, b, fr * rec.al.scale, 0.0))
        lv.setdefault(tag, []).append(fund - ref(t))
        if kind in ("pcm4", "pcm5", "pcm6", "pcm7"):
            stride = int(tag[3:], 16)
            f0 = fr * rec.al.scale
            fs = f0 * 256 / stride
            imgs = []
            k = 1
            while k * fs - f0 < min(20000.0, rec.sr / 2 * 0.95):
                for sgn, nm in ((-1, "-"), (1, "+")):
                    fi = k * fs + sgn * f0
                    if 50 < fi < min(20000.0, rec.sr / 2 * 0.95):
                        imgs.append(("img%d%s" % (k, nm), fi, dbm(lv_amp(rec, a, b, fi, 0.001)) - fund))
                k += 1
            extra.setdefault(tag, []).append((fs, f0, imgs))
    base = {"fm": "FM01K", "ssg": "ST125", "pcm0": "P0S04"}
    for tag in sorted(lv, key=lambda g: (hf_freq(g)[0], hf_freq(g)[1])):
        kind, f = hf_freq(tag)
        b = base.get(kind, "P0S04")
        if b not in lv:
            continue
        m, sd = mean_sd(np.array(lv[tag]) - np.mean(lv[b]))
        line = "HF %s f=%.1f db=%.3f sd=%.3f n=%d re=%s" % (tag, f, m, sd, len(lv[tag]), b)
        if tag in extra:
            fs = np.mean([e[0] for e in extra[tag]])
            f0 = np.mean([e[1] for e in extra[tag]])
            line += " fs=%.2f f0=%.2f" % (fs, f0)
            names = [n for n, _, _ in extra[tag][0][2]]
            for i, n in enumerate(names):
                vals = [e[2][i][2] for e in extra[tag] if len(e[2]) > i]
                line += " %s=%.2f@%.0f" % (n, float(np.mean(vals)), extra[tag][0][2][i][1])
        out.append(line)


def an_headrm(sec, rec, out):
    rows = sec["rows"]
    meas = {}
    for tag, kv in rows:
        if tag not in HR_COMP:
            continue
        a, b = lv_win(kv)
        x = rec.win(a, b)
        p, n, s = HR_COMP[tag]
        fr = 1 / rec.al.scale
        sr = rec.sr
        r = {"peak": float(np.abs(x).max()) if x.size else 0.0,
             "rclip": float((np.abs(x) >= 0.999).mean()) if x.size else 0.0,
             "pcm": [tone(x[c], sr, F_PCM * fr) for c in range(2)],
             "fm": [tone(x[c], sr, F_REF * fr) for c in range(2)],
             "ssg": [tone(x[c], sr, F_SSG_H * fr) for c in range(2)],
             "im": max(dbm([tone(x[c], sr, fi * fr) for c in range(2)])
                       for fi in (2 * F_REF - F_PCM, 2 * F_PCM - F_REF)),
             "h3": dbm([tone(x[c], sr, 3 * F_REF * fr) for c in range(2)])}
        meas.setdefault(tag, []).append(r)
    if not all(k in meas for k in ("REF", "P", "S")):
        out.append("HEADRM needs the REF, P and S rows")
        return

    def avg(tag, key):
        return float(np.mean([np.mean(r[key]) for r in meas[tag]]))
    a_p, a_f, a_s = avg("P", "pcm"), avg("REF", "fm"), avg("S", "ssg")
    pk = {k: avg(k, "peak") for k in ("P", "REF", "S")}
    out.append("HEADRM ALONE pcm_peak_dbfs=%.2f fm1_peak_dbfs=%.2f ssg_peak_dbfs=%.2f pcm_re_fm=%.2f" %
               (db(pk["P"]), db(pk["REF"]), db(pk["S"]), db(a_p) - db(a_f)))
    order = sorted(meas, key=lambda g: HR_COMP[g][0] * pk["P"] + HR_COMP[g][1] * pk["REF"] + HR_COMP[g][2] * pk["S"])
    first_bad, last_good = None, None
    for tag in order:
        p, n, s = HR_COMP[tag]
        pred = p * pk["P"] + n * pk["REF"] + s * pk["S"]
        f = ["n=%d" % len(meas[tag]), "peak_dbfs=%.2f" % db(avg(tag, "peak")),
             "pred_dbfs=%.2f" % db(pred), "pred_re_p=%.2f" % (db(pred) - db(pk["P"]))]
        comp = []
        if p:
            c = db(avg(tag, "pcm")) - db(a_p)
            f.append("pcm=%.3f" % c)
            comp.append(c < -0.3)
        if n:
            c = db(avg(tag, "fm")) - db(n * a_f)
            f.append("fm=%.3f" % c)
            comp.append(c < -0.5)
        if s:
            c = db(avg(tag, "ssg")) - db(a_s)
            f.append("ssg=%.3f" % c)
        main = max(a_p if p else 0.0, n * a_f)
        im = float(np.mean([r["im"] for r in meas[tag]])) - db(main)
        h3 = float(np.mean([r["h3"] for r in meas[tag]])) - db(n * a_f) if n else None
        if p and n:
            f.append("imd3=%.1f" % im)
            comp.append(im > -45)
        if n and not p:
            f.append("h3=%.1f" % h3)
        rc = max(r["rclip"] for r in meas[tag])
        verdict = "RECCLIP" if rc > 1e-4 else ("COMPRESSED" if any(comp) else "linear")
        f.append("rclip=%.5f verdict=%s" % (rc, verdict))
        out.append("HEADRM %s %s" % (tag, " ".join(f)))
        if verdict == "linear" and first_bad is None:
            last_good = (tag, db(pred) - db(pk["P"]))
        elif verdict == "COMPRESSED" and first_bad is None:
            first_bad = (tag, db(pred) - db(pk["P"]))
    bads = [avg(t, "peak") for t in meas if any(r["rclip"] <= 1e-4 for r in meas[t])
            and t in [o.split()[1] for o in out if o.startswith("HEADRM ") and o.endswith("COMPRESSED")]]
    if any(r["rclip"] > 1e-4 for v in meas.values() for r in v):
        out.append("HEADRM RECORDER CLIPPED: the RECCLIP rows say nothing about the board (lower the gain)")
    out.append("HEADRM CEILING last_linear=%s first_compressed=%s ceiling_re_p=%s (pred_re_p: the predicted "
               "peak, ceiling_re_p: the highest measured peak of a compressed row, in dB re the PCM alone)" %
               ("%s@%.2f" % last_good if last_good else "-", "%s@%.2f" % first_bad if first_bad else "none",
                "%.2f" % (db(max(bads)) - db(pk["P"])) if bads else "-"))


def band_db(x, sr, f0, lo=1000.0, hi=15000.0):
    """Spectral power in lo..hi Hz outside +-30 Hz of every harmonic of f0, in dB."""
    if len(x) < 256:
        return -200.0
    sp = np.abs(np.fft.rfft(x * np.hanning(len(x)))) ** 2
    fr = np.fft.rfftfreq(len(x), 1 / sr)
    m = (fr >= lo) & (fr <= hi)
    h = np.abs(fr / f0 - np.round(fr / f0)) * f0
    m &= h > 30
    return 10 * math.log10(max(float(sp[m].sum()), 1e-30))


def an_fresh(sec, rec, out):
    st = sec["state"]
    out.append("FRESH STATE " + " ".join("%s=%s" % (k, st[k]) for k in
                                         ("f_st188", "f_a460", "f_a466", "f_a468", "f_a46a", "f_ssg") if k in st))
    if "f_ssg" in st and len(st["f_ssg"]) >= 16:
        out.append("FRESH REGS r06=%s r07=%s" % (st["f_ssg"][12:14], st["f_ssg"][14:16]))
    rows = sec["rows"]
    ssg, pcm, floors = {}, {}, []
    for tag, kv in rows:
        if num(kv, "on") is None:
            continue
        a, b = lv_win(kv, lead=100)
        t = int(kv["t"])
        if tag in ("R7", "S7T", "S7N"):
            x = rec.win(a, b).mean(0)
            ssg[tag] = (dbm(lv_amp(rec, a, b, F_SSG_A, 0.002)),
                        band_db(x, rec.sr, F_SSG_A / rec.al.scale))
        elif tag.startswith("PA"):
            pcm.setdefault(tag, []).append(dbm(lv_amp(rec, a, b, F_PCM, 0.002)))
            end = t + num(kv, "end")
            floors.append(dbm(lv_amp(rec, end + ms(20), end + ms(230), F_PCM)))
    if all(k in ssg for k in ("R7", "S7T", "S7N")):
        (fr7, br7), (ft, bt), (fn, bn) = ssg["R7"], ssg["S7T"], ssg["S7N"]
        if fr7 < ft - 40 and br7 < bt + 6:
            cls = "silent"
        elif abs(br7 - bn) < abs(br7 - bt):
            cls = "tone+noise"
        else:
            cls = "tone"
        out.append("FRESH R7 fund=%.2f band=%.2f (re S7T) S7N_fund=%.2f S7N_band=%.2f class=%s" %
                   (fr7 - ft, br7 - bt, fn - ft, bn - bt, cls))
    if "PAF" in pcm and "PA0" in pcm and "PA8" in pcm:
        p0 = float(np.mean(pcm["PA0"]))
        af, a8 = pcm["PAF"][0] - p0, float(np.mean(pcm["PA8"])) - p0
        fl = float(np.median(floors)) - p0 if floors else -200.0
        cand = {"A0": 0.0, "A8": a8, "mute": fl}
        cls = min(cand, key=lambda k: abs(cand[k] - af))
        out.append("FRESH PAF db=%.3f (re PA0) PA8=%.3f floor=%.2f PA0_spread=%.3f class=%s" %
                   (af, a8, fl, max(pcm["PA0"]) - min(pcm["PA0"]), cls))


def an_text(cap, out):
    """The sections that need no recording: LEAVE, PRESC."""
    if "LEAVE" in cap["sections"]:
        for tag, kv in cap["sections"]["LEAVE"]["rows"]:
            out.append("LEAVE a466=%s r07was=%s r07=%s" % (kv.get("a466"), kv.get("r07was"), kv.get("r07")))
    if "PRESC" in cap["sections"]:
        rows = cap["sections"]["PRESC"]["rows"]
        per = {tag: (int(kv["sum"]) / max(1, int(kv["n"]) - int(kv.get("tmo", 0))), kv) for tag, kv in rows}
        af = per.get("AF", (None,))[0]
        for tag, (p, kv) in per.items():
            ratio = p / af if af else float("nan")
            out.append("PRESC %s period=%.1f min=%s max=%s tmo=%s ratio=%.4f div=%.2f" %
                       (tag, p, kv.get("min"), kv.get("max"), kv.get("tmo"), ratio, 6 * ratio))


def analyse(wav, markers, path, env=None):
    text = Path(path).read_text(encoding="ascii", errors="replace")
    cap = parse_capture(text)
    out = [f"# {path}: args={cap['args'].strip()}"]
    an_text(cap, out)
    if not any(s in cap["sections"] for s in ("MARKB", "MARKE")):
        return out
    al, why = align_capture(cap, markers)
    out.append(f"# alignment: {why}")
    if al is None:
        return out
    ts = [int(kv["t"]) for s in cap["sections"].values() for _, kv in s["rows"] if "t" in kv]
    rec = Rec(wav, al, min(ts), max(ts) + 3 * S)
    ref_peak = None
    for name in cap["order"]:
        sec = cap["sections"][name]
        for r in sec["restore"]:
            if " FAIL" in r:
                out.append("RESTORE-FAIL " + r)
        for r in sec["other"]:
            if r.startswith(("TIMEOUT", "WATCHDOG", "SKIP")):
                out.append(r)
        if name == "PCMFMT":
            an_pcmfmt(sec, rec, out)
        elif name == "ADPB":
            an_adpb(sec, rec, out)
        elif name in ("ENVF", "ENVS"):
            if ref_peak is None:
                fr = next((kv for tag, kv in sec["rows"] if tag == "FREF"), None)
                if fr is not None:
                    t, on = int(fr["t"]), int(fr["on"])
                    fenv, _ = envelope(rec.win(t + on, t + on + ms(400)).mean(0), rec.sr)
                    ref_peak = db(fenv.max())
                else:
                    ref_peak = 0.0
            an_env(name, sec, rec, out, ref_peak)
        elif name == "BEEP":
            an_beep(sec, rec, out)
        elif name == "FRESH":
            an_fresh(sec, rec, out)
        elif name == "SSGLAW":
            an_ssglaw(sec, rec, out, env)
        elif name == "A460":
            an_a460(sec, rec, out)
        elif name == "HF":
            an_hf(sec, rec, out)
        elif name == "HEADRM":
            an_headrm(sec, rec, out)
    return out


def do_analyse(wavpath, caps, env=None):
    if wavpath is None:                 # text only (PRESC, LEAVE)
        for c in caps:
            cap = parse_capture(Path(c).read_text(encoding="ascii", errors="replace"))
            out = [f"# {c}: args={cap['args'].strip()}"]
            an_text(cap, out)
            print("\n".join(out))
        return 0
    wav = Wav(wavpath)
    markers = scan(wav)
    envd = load_envsteps(env) if env else None
    for c in caps:
        for line in analyse(wav, markers, c, envd):
            print(line)
    return 0


def do_compare(a, b):
    def load(p):
        d = {}
        for line in Path(p).read_text().splitlines():
            t = line.split()
            if len(t) < 2 or line.startswith("#"):
                continue
            kv = {}
            for x in t[2:]:
                if "=" in x:
                    k, v = x.split("=", 1)
                    try:
                        kv[k] = float(v)
                    except ValueError:
                        kv[k] = v
            d[(t[0], t[1])] = kv
        return d
    da, db_ = load(a), load(b)
    for key in da:
        if key not in db_:
            print(f"{key[0]} {key[1]} only in {a}")
            continue
        diffs = []
        for k, v in da[key].items():
            w = db_[key].get(k)
            if isinstance(v, float) and isinstance(w, float):
                diffs.append(f"{k}={w - v:+.3f}")
            elif v != w:
                diffs.append(f"{k}:{v}->{w}")
        print(f"{key[0]} {key[1]} " + " ".join(diffs))
    return 0


# ---- /OPNA3 /SWEEP /NOBUSY (XE10U, between XE10A /MARKB=ID and /MARKE=ID)

def onsets(x, sr, lo, hi, rise=18.0):
    """Hit onsets (s, from lo) in x[:, lo:hi]: a 5 ms frame at least `rise` dB above the
    median frame, after 100 ms below it."""
    y = x[:, lo:hi].mean(0)
    n = int(sr * 0.005)
    m = len(y) // n
    if m < 4:
        return []
    e = 20 * np.log10(np.maximum(np.sqrt((y[:m * n].reshape(m, n) ** 2).mean(1)), 1e-9))
    thr = float(np.median(e)) + rise
    out, quiet = [], 0
    for i, v in enumerate(e):
        if v >= thr:
            if quiet >= 20:
                out.append(i * n / sr)
            quiet = 0
        else:
            quiet += 1
    return out


def sweepn_rows(cap):
    rows = []
    for sec in cap["sections"].values():
        rows += [kv for tag, kv in sec["rows"] if tag == "SWEEPN" and "t" in kv]
    return rows


def an_sweepn(wav, markers, path, ident):
    """Per trial: the bass drum's and the snare's peak per channel (dB re the ref=1 hits) and
    which writes they show. ARTIC times on the rows are fitted to the hits' onsets."""
    cap = parse_capture(Path(path).read_text(encoding="ascii", errors="replace"))
    rows = sweepn_rows(cap)
    out = [f"# {path}: {len(rows)} SWEEPN rows"]
    st = [(b, e) for b, e in steps(markers) if b["id"] == ident and e is not None]
    if not rows or not st:
        out.append("# no SWEEPN rows" if not rows else f"# no B..E marker pair with id {ident}")
        return out
    b, e = st[0]
    a0 = b["t"] + 2.7
    x = wav.secs(a0, e["t"])
    sr = wav.sr
    det = onsets(x, sr, 0, x.shape[1])
    exp_t = [int(kv["t"]) / ARTIC_HZ for kv in rows]
    exp_all = sorted(exp_t + [t + int(kv["sd"]) / ARTIC_HZ for t, kv in zip(exp_t, rows) if "sd" in kv])
    best = None
    for d in det[:12]:
        off = d - exp_t[0]
        hit = sum(1 for t in exp_all if any(abs(t + off - q) < 0.03 for q in det))
        if best is None or hit > best[0]:
            best = (hit, off)
    if best is None:
        out.append("# no hits found between the markers")
        return out
    off = best[1]
    pairs = [(t, min(det, key=lambda q: abs(q - t - off))) for t in exp_t]
    pairs = [(t, q) for t, q in pairs if abs(q - t - off) < 0.03]
    if len(pairs) >= 2:
        k, c = np.polyfit([p[0] for p in pairs], [p[1] for p in pairs], 1)
    else:
        k, c = 1.0, off
    out.append("# fit: %d/%d expected hits found, offset %.3f s after the B marker's end, "
               "recorder %+.0f ppm" % (best[0], len(exp_all), c, (k - 1) * 1e6))

    def level(t, ch):
        i = int(round((k * t + c) * sr))
        seg = x[ch, max(0, i + int(0.005 * sr)):i + int(0.15 * sr)]
        if len(seg) < 64:
            return -200.0
        env, _ = envelope(seg, sr)
        return db(env.max())

    def floor_at(t):
        i = int(round((k * t + c) * sr))
        seg = x[:, max(0, i - int(0.045 * sr)):i - int(0.005 * sr)]
        return db(rms(seg.reshape(-1)) * math.sqrt(2)) if seg.size else -200.0

    meas = []
    for t, kv in zip(exp_t, rows):
        tsd = t + int(kv.get("sd", "76800")) / ARTIC_HZ
        meas.append((kv, level(t, 0), level(t, 1), level(tsd, 0), level(tsd, 1), floor_at(t)))
    r1 = [m for m in meas if m[0].get("ref") == "1"]
    r2 = [m for m in meas if m[0].get("ref") == "2"]
    if not r1:
        out.append("# no ref=1 trials: levels are not classified")
        return out
    ref = [float(np.mean([m[j] for m in r1])) for j in (1, 2, 3, 4)]
    lost = float(np.mean([m[1] for m in r2])) if r2 else ref[0] - 23.25
    fl = float(np.median([m[5] for m in meas]))
    out.append("SWEEPN REF bdL=%.2f bdR=%.2f sdR=%.2f lostL=%.2f floor=%.2f (dBFS)" % (
        ref[0], ref[1], ref[3], lost, fl))
    for kv, bl, br, sl, sr_, _ in meas:
        if br > ref[1] - 6 and bl > ref[0] - 6:
            bd = "LR"
        elif br < fl + 10 and abs(bl - lost) < 6:
            bd = "Lq"
        elif bl < ref[0] - 15 and br > ref[1] - 6:
            bd = "R"
        else:
            bd = "?"
        if sr_ > ref[3] - 6:   # L loud too: the 0x18 data (DF, L+R) went to 0x19, the 5F lost
            sd = "LR" if sl > ref[3] - 6 else "kept"
        else:
            sd = "silent" if sr_ < fl + 10 and sl < fl + 10 else "?"
        key = "ref=%s" % kv["ref"] if "ref" in kv else "gap_us=%s pit=%s b19=%s" % (
            kv.get("gap_us", "?"), kv.get("pit", "?"), kv.get("b19", "?"))
        out.append("SWEEPN step=%s trial=%s %s bdL=%.2f bdR=%.2f sdL=%.2f sdR=%.2f bd=%s sd=%s" % (
            kv.get("step", "?"), kv.get("trial", "?"), key, bl - ref[0], br - ref[1],
            sl - ref[3], sr_ - ref[3], bd, sd))
    return out


def do_sweepn(wavpath, cap, ident):
    wav = Wav(wavpath)
    for line in an_sweepn(wav, scan(wav), cap, int(ident)):
        print(line)
    return 0


# ---------------------------------------------------------------- the SSG envelope staircase

SSG_EP = 0x0800                         # sec_audk.inc: the decaying shapes run at EP 0800
SSG_STEP_S = 256 * SSG_EP * 4 / OPNA_CLK / 32   # one of the 32 envelope steps (YM2608 SSG at clk/4)
SSG_TAGS = ("E9S", "E0S", "EBS")       # shapes 9, 0 and B: one decay from level 31 to 0, then silence


def ssg_levels(x, sr, step_s=SSG_STEP_S, nsteps=32):
    """The level of each envelope step of a decaying SSG tone, dB re the first step: the tone is
    demodulated at its own frequency (two-period boxcar, 0.5 ms hop) and each step is the median
    over its middle half, the steps counted from the first frame within 3 dB of the peak."""
    pk = peaks(x[:int(0.05 * sr)], sr, 1, 100, 8000)
    if not pk:
        return None, []
    f0 = pk[0][0]
    tt = np.arange(len(x)) / sr
    z = x * np.exp(-2j * np.pi * f0 * tt)
    w = max(1, int(sr / f0 * 2))
    a = 2 * np.abs(np.convolve(z, np.ones(w) / w, mode="same"))
    hop = max(1, int(sr * 0.0005))
    edb = 20 * np.log10(np.maximum(a[::hop], 1e-9))
    top = edb[:int(0.03 / 0.0005)].max()
    i0 = int(np.argmax(edb > top - 3))
    lv = []
    for k in range(nsteps):
        c0 = i0 + int((k + 0.25) * step_s / 0.0005)
        c1 = i0 + int((k + 0.75) * step_s / 0.0005)
        if c1 >= len(edb):
            break
        lv.append(float(np.median(edb[c0:c1])))
    return f0, [v - lv[0] for v in lv] if lv else []


def an_ssgsteps(wav, markers, path):
    cap = parse_capture(Path(path).read_text(encoding="ascii", errors="replace"))
    out = [f"# {path}: args={cap['args'].strip()}"]
    al, why = align_capture(cap, markers)
    out.append(f"# alignment: {why}; step {SSG_STEP_S * 1e3:.3f} ms (EP {SSG_EP:04X}), "
               "levels in dB re level 31, the median over each step's middle half")
    if al is None:
        return out
    rows = dict(cap["sections"].get("ENVS", {}).get("rows", []))
    ts = [int(kv["t"]) for _, kv in rows.items()]
    if not ts:
        out.append("# no ENVS rows")
        return out
    rec = Rec(wav, al, min(ts), max(ts) + 3 * S)
    for tag in SSG_TAGS:
        if tag not in rows:
            continue
        kv = rows[tag]
        t = int(kv["t"])
        f0, lv = ssg_levels(rec.win(t + int(kv["on"]) - ms(5), t + int(kv["off"])).mean(0), rec.sr)
        out.append("ENVS %s f0=%s " % (tag, "%.1f" % f0 if f0 else "-") +
                   " ".join("L%d=%.2f" % (31 - k, v) for k, v in enumerate(lv)))
    return out


def do_ssgsteps(wavpath, caps):
    wav = Wav(wavpath)
    markers = scan(wav)
    for c in caps:
        for line in an_ssgsteps(wav, markers, c):
            print(line)
    return 0


def ssgsteps_selftest(bad):
    """A synthetic 998 Hz staircase at known levels per step must come back within 0.15 dB."""
    sr = 48000
    rng = np.random.default_rng(11)
    want = [-1.5 * k - (0.3 if k % 4 == 1 else 0.0) for k in range(30)]
    n_step = int(round(SSG_STEP_S * sr))
    sig = []
    for k in range(32):
        amp = 0.5 * 10 ** (want[k] / 20) if k < 30 else 0.0
        sig.append(np.full(n_step, amp))
    env = np.concatenate([np.zeros(int(0.005 * sr))] + sig + [np.zeros(int(0.05 * sr))])
    tt = np.arange(len(env)) / sr
    x = env * np.sin(2 * np.pi * 998.0 * tt) + rng.normal(0, 1e-5, len(env))
    f0, lv = ssg_levels(x, sr)
    if f0 is None or abs(f0 - 998.0) > 2:
        bad.append(f"ssg_levels: f0={f0}")
    elif len(lv) < 30 or max(abs(a - b) for a, b in zip(lv[:30], want)) > 0.15:
        bad.append("ssg_levels: %s" % " ".join("%.2f" % v for v in lv[:30]))
    elif lv[31] > -40:
        bad.append(f"ssg_levels: the silent step reads {lv[31]:.1f} dB")


def sweepn_selftest(bad):
    """A synthetic XE10U /SWEEP /NOBUSY between markers 12: references, a step that loses the
    0x18 write, one that keeps both, one that loses the 0x19 write."""
    sr = 48000
    rng = np.random.default_rng(11)
    x = rng.normal(0, 3e-4, (2, int(40 * sr)))
    synth_marker(x, sr, 1.0, 0xB, 12)
    t0 = 6.0                     # the sweep's ARTIC origin in the recording (s)
    ppm = -250e-6
    cases = [("ref=1", (1, 1), 1), ("ref=1", (1, 1), 1), ("ref=2", (10 ** (-23.25 / 20), 0), 0),
             ("s1", (10 ** (-23.25 / 20), 0), 1), ("s2", (1, 1), 1), ("s3", (1, 1), 0),
             ("s4", (10 ** (-23.25 / 20), 0), 2)]
    cap = ["XE10T v1 sha=0 crc=0 imgcrc=0 size=0 build=gas-xe10u args= /OPNA3 /SWEEP /NOBUSY tag=-",
           "BEGIN:OPNA3", "I OPNA3 SWEEPN_PLAN ratio_x1000=8000 from=1 to=3 trials=1 gaps_us=0,7,8"]
    t = 1000
    for i, (nm, (gl, gr), sdk) in enumerate(cases):
        tb = t0 + t / ARTIC_HZ * (1 + ppm)
        n = int(0.12 * sr)
        k = np.arange(n) / sr
        burst = rng.normal(0, 1, n) * np.exp(-k / 0.04)
        a = int(tb * sr)
        x[0, a:a + n] += 0.2 * gl * burst
        x[1, a:a + n] += 0.2 * gr * burst
        if sdk:
            a2 = int((tb + 0.25 * (1 + ppm)) * sr)
            x[1, a2:a2 + n] += 0.15 * burst
            if sdk == 2:        # the snare L+R: the 0x18 data landed on 0x19
                x[0, a2:a2 + n] += 0.15 * burst
        if nm.startswith("ref"):
            cap.append(f"X OPNA3 SWEEPN step=0 trial={i + 1} {nm} t={t} sd=76800 keys=2")
        else:
            cap.append(f"X OPNA3 SWEEPN step={nm[1]} trial=1 gap_us=0 tgt=0 pit=15 n5f=0 tries=1 "
                       f"fit=1 p18=1 b19=83 pa=1 pa_pit=10 t={t} sd=76800 keys=2")
        t += int(0.55 * ARTIC_HZ) + 200
    cap += ["END:OPNA3 rows=0 sum=0000"]
    synth_marker(x, sr, t0 + t / ARTIC_HZ + 1.0, 0xE, 12)
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "n.wav")
        write_wav(p, x, sr, 24)
        cp = os.path.join(d, "SWEEPN.TXT")
        Path(cp).write_text("\r\n".join(cap) + "\r\n")
        w = Wav(p)
        out = an_sweepn(w, scan(w), cp, 12)
    got = [(re.search(r"step=(\d)", l).group(1), re.search(r"bd=(\S+)", l).group(1),
            re.search(r"sd=(\S+)", l).group(1)) for l in out if l.startswith("SWEEPN step=")]
    want = [("0", "LR", "kept"), ("0", "LR", "kept"), ("0", "Lq", "silent"),
            ("1", "Lq", "kept"), ("2", "LR", "kept"), ("3", "LR", "silent"), ("4", "Lq", "LR")]
    if got != want:
        bad.append("SWEEPN classes %s, expected %s (%s)" % (got, want, "; ".join(out[:3])))


SRC_L = HERE / "sec_audl.inc"


def lv_source_check(bad):
    """The decoder's tables are the ones sec_audl.inc plays."""
    src = SRC_L.read_text()
    fm = {m.group(1).upper(): tuple(int(v) for v in m.group(2, 3, 4))
          for m in re.finditer(r"^\s*FMHF (\w+), (\d+), (\d+), (\d+)", src, re.M)}
    if fm != HF_FM:
        bad.append(f"HF_FM {HF_FM} is not sec_audl.inc's FMHF {fm}")
    for m in re.finditer(r"^\s*PCMH p(\d)s([0-9a-f]{2}), 0x([0-9A-F]{2}), (\d)", src, re.M):
        if m.group(1) != m.group(4) or m.group(2).upper() != m.group(3):
            bad.append(f"PCMH {m.group(0).strip()}: the tag does not name its stride and rate")
    for m in re.finditer(r"^\s*SSGV st(\d{3}), 0, 15, (\d+)", src, re.M):
        if int(m.group(1)) != int(m.group(2)):
            bad.append(f"SSGV st{m.group(1)}: the tag does not name its TP")
    known = set(HR_COMP) | set(HF_FM) | {"R7", "PAF", "PA0", "PA8", "S7T", "S7N", "A460W", "A460C"}
    for tg in re.findall(r"^\s*EVSEG (\w+),", src, re.M):
        if tg not in known and not re.match(r"^([ABC]\d\d|ST\d{3}|P\dS[0-9A-F]{2})$", tg) and hf_freq(tg)[0] is None:
            bad.append(f"sec_audl.inc segment tag {tg} has no analysis")
    if not re.search(r"^\s*SSGV a(\d\d), 0, \1\b", src, re.M):
        bad.append("sec_audl.inc: no SSGV aNN row whose volume is its tag")
    for m in re.finditer(r"^\s*SSGV a(\d\d), 0, (\d+)\s*$", src, re.M):
        if int(m.group(1)) != int(m.group(2)):
            bad.append(f"SSGV a{m.group(1)} plays volume {m.group(2)}")


def lv_synth(mut=None):
    """A synthetic XE10B capture (FRESH, SSGLAW, A460, HF, HEADRM between markers 32) and its
    recording, with known levels. mut: None, or a mutant of the machine ('law08': fixed volume 8
    0.5 dB off envelope level 17; 'a460': bit 1 does not cut the FM; 'ceiling': no clip)."""
    sr = 48000
    ppm = -180e-6
    rng = np.random.default_rng(5)
    g = 0.04                                    # the REF (one FM channel at TL 0)
    a_p = g * 10  
    a_p = g * 10 ** (15.31 / 20)                # the PCM full scale
    s15 = g * 0.30                              # the SSG square at volume 15
    env = {k: (-1.6 * (31 - k) - 0.02 * (31 - k) ** 1.5 if k > 1 else -200.0) for k in range(32)}
    law = {v: env[2 * v + 1] for v in range(16)}
    if mut == "law08":
        law[8] += 0.5
    ceil = 1e9 if mut == "ceiling" else (a_p + 3 * g)
    resp = lambda f: -3.0 * (f / 20000.0) ** 2
    img = {4: (-18.0, -21.0), 5: (-15.0, -17.5), 6: (-12.0, -13.0), 7: (-9.0, -10.0)}
    t0 = 4.0
    rows, cap_rows = [], []

    def at(art):
        return t0 + art / ARTIC_HZ * (1 + ppm)
    dur = 120.0
    x = rng.normal(0, 2e-5, (2, int(dur * sr)))

    def put(art0, art1, fn):
        a, b = int(round(at(art0) * sr)), int(round(at(art1) * sr))
        k = np.arange(b - a) / sr / (1 + ppm)          # the machine's seconds
        x[:, a:b] += fn(k)

    def sine(amp, f):
        return lambda k: amp * np.sin(2 * np.pi * f * k)

    def square(amp, f):
        return lambda k: amp * np.sign(np.sin(2 * np.pi * f * k + 0.1))

    art = 2 * S
    t_b = art
    synth_marker(x, sr, at(t_b), 0xB, 32)
    art += 3 * S
    secs = []

    def row(sec, tag, fn, on=0, off=1000, end=1050, marks=None, extra=""):
        nonlocal art
        t = art
        put(t + ms(on), t + ms(off), fn)
        mk = ""
        for k, v in (marks or {}).items():
            mk += " %s=%d" % (k, ms(v))
        secs.append((sec, "X %s %s t=%d on=%d off=%d end=%d%s%s a460=40" %
                     (sec, tag, t, ms(on), ms(off), ms(end), mk, extra)))
        art += ms(end) + ms(250) + 100

    # FRESH: R7 like S7N (tone and noise), PAF at A8's level
    def gated(amp, f):
        def fn(k):
            n = np.repeat(rng.integers(0, 2, len(k) // 40 + 1), 40)[:len(k)]
            return amp * np.sign(np.sin(2 * np.pi * f * k + 0.1)) * n
        return fn
    a8 = -9.0
    row("FRESH", "R7", gated(s15, F_SSG_A))
    row("FRESH", "PAF", sine(a_p * 10 ** (a8 / 20), F_PCM))
    row("FRESH", "PA0", sine(a_p, F_PCM))
    row("FRESH", "PA8", sine(a_p * 10 ** (a8 / 20), F_PCM))
    row("FRESH", "REF", sine(g, F_REF))
    row("FRESH", "S7T", square(s15, F_SSG_A))
    row("FRESH", "S7N", gated(s15, F_SSG_A))
    row("FRESH", "PA0", sine(a_p, F_PCM))
    row("FRESH", "REF", sine(g, F_REF))
    # SSGLAW: REF, A15..A00, the balance block, a repeat of 08 and 15, REF
    row("SSGLAW", "REF", sine(g, F_REF))
    for v in list(range(15, -1, -1)) + [15, 8]:
        amp = s15 * 10 ** (law[v] / 20) if v else 0.0
        row("SSGLAW", "A%02d" % v, square(amp, F_SSG_A))
    row("SSGLAW", "B15", square(s15 * 10 ** (-0.2 / 20), F_SSG_A))
    row("SSGLAW", "C15", square(s15 * 10 ** (0.1 / 20), F_SSG_A))
    row("SSGLAW", "REF", sine(g, F_REF))
    # A460: bit 1 cuts the FM (mutant: it does not)
    for tag in ("A460C", "A460W"):
        def fn(k, tag=tag):
            fmg = np.ones_like(k)
            if tag == "A460W" and mut != "a460":
                fmg[(k >= 1.0) & (k < 3.0)] = 1e-3
            drift = 10 ** (-0.8 * k / 4 / 20)          # a slow common drift the C rows remove
            return drift * (g * fmg * np.sin(2 * np.pi * F_REF * k) + square(s15, F_SSG_H)(k)
                            + sine(a_p / 2, F_PCM)(k))
        row("A460", tag, fn, 0, 4000, 4050, {"m2": 1000, "m3": 2000, "m4": 3000},
            " rb=42,43,40" if tag == "A460W" else "")
    # HF: a few FM, SSG and PCM rows, and the low-rate PCM with its images
    row("HF", "REF", sine(g, F_REF))
    for tag in ("FM01K", "FM10K", "FM20K", "ST125", "ST010", "P0S04", "P0S70", "P4S10", "P7S10"):
        kind, f = hf_freq(tag)
        if kind == "fm":
            fn = sine(g * 10 ** (resp(f) / 20), f)
        elif kind == "ssg":
            fn = sine(s15 * 4 / math.pi * 10 ** (resp(f) / 20), f)
        elif kind == "pcm0":
            fn = sine(a_p * 10 ** (resp(f) / 20), f)
        else:
            r = int(tag[1])
            fs = PCM_FS[r] * (1 + 40e-6)
            f0 = fs / 16

            def fn(k, fs=fs, f0=f0, r=r):
                y = a_p * np.sin(2 * np.pi * f0 * k)
                kk = 1
                while kk * fs - f0 < 20000:
                    for sgn, lvd in ((-1, img[r][0]), (1, img[r][1])):
                        fi = kk * fs + sgn * f0
                        if fi < 20000:
                            y = y + a_p * 10 ** ((lvd - 6 * (kk - 1)) / 20) * np.sin(2 * np.pi * fi * k)
                    kk += 1
                return y
        row("HF", tag, fn)
    row("HF", "REF", sine(g, F_REF))
    # HEADRM: the sum, clipped at the board's ceiling
    for tag in ("REF", "F2", "F4", "F6", "P", "S", "PF1", "PF2", "PF4", "PF6", "PF6S"):
        p, n, s_ = HR_COMP[tag]

        def fn(k, p=p, n=n, s_=s_):
            y = p * a_p * np.sin(2 * np.pi * F_PCM * k) + n * g * np.sin(2 * np.pi * F_REF * k) \
                + s_ * s15 * np.sign(np.sin(2 * np.pi * F_SSG_H * k + 0.1))
            return np.clip(y, -ceil, ceil)
        row("HEADRM", tag, fn)
    t_e = art + S
    synth_marker(x, sr, at(t_e), 0xE, 32)
    cap = ["XE10T v1 sha=0 crc=0 imgcrc=0 size=0 build=gas-xe10b args= /FRESH /SSGLAW /A460 /HF /HEADRM "
           "/MARK=32 tag=-",
           "BEGIN:FRESH", "STATE FRESH f_st188=00 f_a460=40 f_a466=41 f_a468=08 f_a46a=B0 "
           "f_ssg=00000000000000000000000000000000"]
    cur = "FRESH"
    for sec, line in secs:
        if sec != cur:
            cap += ["END:%s rows=0 sum=0000" % cur, "BEGIN:%s" % sec]
            cur = sec
        cap.append(line)
    cap += ["END:%s rows=0 sum=0000" % cur,
            "BEGIN:MARKB", f"X MARKB MARK t={t_b} id=32 kind=B sym=49152 on=36864 code=0", "END:MARKB rows=1 sum=0",
            "BEGIN:MARKE", f"X MARKE MARK t={t_e} id=32 kind=E sym=49152 on=36864 code=0", "END:MARKE rows=1 sum=0",
            "BEGIN:LEAVE", f"X LEAVE LEAVE t={t_e + S} a466=A8 r07was=00 r07=38", "END:LEAVE rows=1 sum=0",
            "XE10T DONE sections=7 sum=0"]
    envtxt = "ENVS E9S f0=998.0 " + " ".join("L%d=%.2f" % (k, env[k]) for k in range(31, -1, -1))
    return x[:, :int((at(t_e) + 4) * sr)], sr, cap, envtxt, law, resp, img, a8


def lv_selftest(bad):
    lv_source_check(bad)

    def run(mut):
        x, sr, cap, envtxt, law, resp, img, a8 = lv_synth(mut)
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "r.wav")
            write_wav(p, x, sr, 24)
            cp = os.path.join(d, "XE10B.TXT")
            Path(cp).write_text("\r\n".join(cap) + "\r\n")
            ep = os.path.join(d, "ENV.txt")
            Path(ep).write_text(envtxt + "\n")
            w = Wav(p)
            out = analyse(w, scan(w), cp, load_envsteps(ep))
        return out, law, resp, img, a8

    def field(out, prefix, key):
        for line in out:
            if line.startswith(prefix):
                m = re.search(r"\b%s=([^ ]+)" % re.escape(key), line)
                if m:
                    return m.group(1)
        return None
    out, law, resp, img, a8 = run(None)
    txt = "\n".join(out)
    if "alignment: id 32" not in txt:
        bad.append("XE10B: no alignment: " + "; ".join(out[:3]))
        return
    for v in (14, 12, 8, 4, 2):
        got = field(out, "SSGLAW LAW%02d " % v, "db")
        if got is None or abs(float(got) - law[v]) > 0.05:
            bad.append(f"SSGLAW LAW{v:02d} db={got}, synthesised {law[v]:.3f}")
    if field(out, "SSGLAW ENVLAW", "verdict") != "match":
        bad.append("SSGLAW ENVLAW: " + str(field(out, "SSGLAW ENVLAW", "worst_dev")))
    bb, bc = field(out, "SSGLAW BALB", "db"), field(out, "SSGLAW BALC", "db")
    if bb is None or abs(float(bb) + 0.2) > 0.05 or bc is None or abs(float(bc) - 0.1) > 0.05:
        bad.append(f"SSGLAW balance B={bb} C={bc}")
    if field(out, "A460 FM ", "verdict") != "02:cut,03:cut,AF:kept":
        bad.append("A460 FM: " + str(field(out, "A460 FM ", "verdict")))
    for src in ("SSG", "PCM"):
        if field(out, f"A460 {src} ", "verdict") != "02:kept,03:kept,AF:kept":
            bad.append(f"A460 {src}: " + str(field(out, f"A460 {src} ", "verdict")))
    for tag, want in (("FM10K", resp(hf_freq("FM10K")[1]) - resp(hf_freq("FM01K")[1])),
                      ("FM20K", resp(hf_freq("FM20K")[1]) - resp(hf_freq("FM01K")[1])),
                      ("ST010", resp(hf_freq("ST010")[1]) - resp(hf_freq("ST125")[1])),
                      ("P0S70", resp(hf_freq("P0S70")[1]) - resp(hf_freq("P0S04")[1])),
                      ("P4S10", 0.0)):
        got = field(out, f"HF {tag} ", "db")
        if got is None or abs(float(got) - want) > 0.1:
            bad.append(f"HF {tag} db={got}, synthesised {want:.3f}")
    for r in (4, 7):
        for nm, lvd in (("img1-", img[r][0]), ("img1+", img[r][1])):
            got = field(out, f"HF P{r}S10 ", nm)
            if got is None or abs(float(got.split("@")[0]) - lvd) > 0.2:
                bad.append(f"HF P{r}S10 {nm}={got}, synthesised {lvd}")
    fs = field(out, "HF P7S10 ", "fs")
    if fs is None or abs(float(fs) - PCM_FS[7] * (1 + 40e-6)) > 0.5:
        bad.append(f"HF P7S10 fs={fs}")
    ceil = field(out, "HEADRM CEILING", "first_compressed")
    if ceil is None or not ceil.startswith("PF4@"):
        bad.append(f"HEADRM first_compressed={ceil} (the synthetic ceiling lies between PF2 and PF4)")
    if not (field(out, "HEADRM CEILING", "last_linear") or "").startswith("PF2@"):
        bad.append("HEADRM last_linear=%s" % field(out, "HEADRM CEILING", "last_linear"))
    if field(out, "HEADRM F6 ", "verdict") != "linear":
        bad.append("HEADRM F6: " + str(field(out, "HEADRM F6 ", "verdict")))
    if field(out, "FRESH R7", "class") != "tone+noise":
        bad.append("FRESH R7: " + next((l for l in out if l.startswith("FRESH R7")), "missing"))
    if field(out, "FRESH PAF", "class") != "A8" or abs(float(field(out, "FRESH PAF", "db")) - a8) > 0.05:
        bad.append("FRESH PAF: " + next((l for l in out if l.startswith("FRESH PAF")), "missing"))
    if field(out, "LEAVE", "r07") != "38":
        bad.append("LEAVE: " + next((l for l in out if l.startswith("LEAVE")), "missing"))
    # the mutants of the machine must change the verdicts
    out, *_ = run("law08")
    if field(out, "SSGLAW ENVLAW", "verdict") != "DIFF" or abs(float(field(out, "SSGLAW LAW08 ", "dev")) - 0.5) > 0.05:
        bad.append("SSGLAW: a fixed volume 8 0.5 dB off envelope level 17 was not caught: "
                   + next((l for l in out if l.startswith("SSGLAW LAW08")), "missing"))
    out, *_ = run("a460")
    if field(out, "A460 FM ", "verdict") != "02:kept,03:kept,AF:kept":
        bad.append("A460: an uncut FM read as " + str(field(out, "A460 FM ", "verdict")))
    out, *_ = run("ceiling")
    if field(out, "HEADRM CEILING", "first_compressed") != "none":
        bad.append("HEADRM: no ceiling read as " + str(field(out, "HEADRM CEILING", "first_compressed")))
    # PRESC, text only
    cap = parse_capture("\r\n".join([
        "XE10T v1 sha=0 crc=0 imgcrc=0 size=0 build=gas-xe10b args= /PRESC tag=-", "BEGIN:PRESC",
        "X PRESC AF t=1 n=8 min=1418 max=1420 sum=11352 tmo=0",
        "X PRESC P2E t=2 n=8 min=709 max=711 sum=5676 tmo=0",
        "X PRESC P2F t=3 n=8 min=472 max=474 sum=3784 tmo=0", "END:PRESC rows=3 sum=0"]))
    o = []
    an_text(cap, o)
    d = {l.split()[1]: float(re.search(r"div=(\S+)", l).group(1)) for l in o}
    if abs(d.get("AF", 0) - 6) > 0.01 or abs(d.get("P2E", 0) - 3) > 0.01 or abs(d.get("P2F", 0) - 2) > 0.01:
        bad.append(f"PRESC divisors {d}")


# ---------------------------------------------------------------- selftest

def synth_marker(x, sr, t, kind, ident, amp=0.08, skip=()):
    regs = [fm_reg(f) for f in MK_LOW + MK_HIGH]
    hz = [fm_hz(b, f) for b, f in regs]
    syms = mk_symbols(kind, ident)
    syms2 = mk_symbols(kind, ident, 2)
    for i in range(13):
        if i == 6:
            continue
        s = (syms if i < 6 else syms2)[i if i < 6 else i - 7]
        if i in skip:
            continue
        a = int(round((t + i * MK_SYM) * sr))
        n = int(round(MK_ON * sr))
        k = np.arange(n) / sr
        ramp = np.minimum(1, np.minimum(k, (n - 1) / sr - k) / 0.002)
        y = amp * ramp * (np.sin(2 * np.pi * hz[s >> 2] * k) + np.sin(2 * np.pi * hz[4 + (s & 3)] * k))
        x[:, a:a + n] += y


def selftest():
    bad = []
    # the generated include is current
    if not INC.exists() or INC.read_text() != gen_inc():
        bad.append("sec_audkt.inc is not what --gen-inc writes")
    hz = mk_tones()
    if max(abs(a - b) for a, b in zip(hz, MK_LOW + MK_HIGH)) > 1.0:
        bad.append("a marker tone is more than 1 Hz from its F-NUM")
    if min(abs(a - b) for i, a in enumerate(hz) for b in hz[i + 1:]) < 60:
        bad.append("two marker tones closer than 60 Hz")
    data, loop = adpcm_stream()
    dec = adpcm_decode(data)
    cyc = dec[loop * 2:]
    sp = np.abs(np.fft.rfft(cyc))
    fund = len(cyc) // AD_PERIOD
    if int(np.argmax(sp)) != fund or db(sp[fund]) - db(math.sqrt(max((sp ** 2).sum() - sp[fund] ** 2, 1e-30))) < 25:
        bad.append("the ADPCM-B stream's loop is not a clean 866.67 Hz sine")
    # the section names and tags the decoder handles are the ones sec_audk.inc emits
    src = SRC.read_text()
    tags = re.findall(r"^\s*EVSEG (\w+),", src, re.M)
    for tg in tags:
        if not (tg.startswith(("FREF", "AR", "DR", "SL", "SR", "RR", "KS", "AM", "PM", "E", "N", "D", "BREF"))
                or re.match(r"^(OAM\d|OPM\d|OAS\d|OPS3|OAMN|OAMK|ODENSE)$", tg) or DRUM_RE.match(tg)):
            bad.append(f"segment tag {tg} has no analysis")
    if not {"AM0", "DENSE", "OAM0", "OAMK", "GBD1", "HBD", "LBD17", "CBD", "ODENSE"} <= set(tags):
        bad.append("the ENVF/ENVS tables lost a segment the decoder names")

    sr = 48000
    ppm = 350e-6
    dur = 95.0
    rng = np.random.default_rng(7)
    x = rng.normal(0, 3e-4, (2, int(dur * sr)))
    tt = np.arange(x.shape[1]) / sr
    # distractors: test tones, a chord near the marker tones, noise bursts, a drum-like decay
    x[0, int(1 * sr):int(2 * sr)] += 0.2 * np.sin(2 * np.pi * 689.06 * tt[:sr])
    x[1, int(1 * sr):int(2 * sr)] += 0.2 * np.sin(2 * np.pi * 1378.1 * tt[:sr])
    seg = slice(int(2.2 * sr), int(2.7 * sr))
    x[:, seg] += 0.1 * (np.sin(2 * np.pi * 640 * tt[seg]) + np.sin(2 * np.pi * 1200 * tt[seg]))
    x[:, int(80 * sr):int(81 * sr)] += rng.normal(0, 0.1, (2, sr))

    def at(art):            # ARTIC ticks of the synthetic capture -> recording seconds
        return 4.0 + art / ARTIC_HZ * (1 + ppm)

    rows = {}
    t_b = 92160
    synth_marker(x, sr, at(t_b), 0xB, 21)
    # PCMFMT rows: F30 (16-bit stereo), F20 (16-bit L only), F70 (8-bit stereo), SG7F
    art = 3 * S
    pf = []
    for v in (0x30, 0x20, 0x70, 0x00):
        n = int(0.5 * sr)
        a = int(at(art + 2000) * sr)
        k = np.arange(n) / sr
        for c, per in enumerate(pcm_model(v)):
            for f, amp, ph in harmonics(per, 20000.0):
                x[c, a:a + n] += 0.5 * amp * np.cos(2 * np.pi * f * k + ph)
        pf.append(("F%02X" % v, art, 2000, 2000 + int(0.5 * ARTIC_HZ)))
        art += int(0.7 * ARTIC_HZ)
    a = int(at(art + 2000) * sr)
    n = int(1.0 * sr)
    sq = np.where((np.arange(n) * PCM_RATE / sr).astype(int) % 64 < 32, 127 / 128, -1.0)
    x[0, a:a + n] += 0.5 * sq
    pf.append(("SG7F", art, 2000, 2000 + S))
    art += int(1.3 * ARTIC_HZ)
    a = int(at(art + 2000) * sr)
    sq = np.where((np.arange(n) * PCM_RATE / sr).astype(int) % 64 < 32, -1 / 128, 0.0)
    x[0, a:a + n] += 0.5 * sq
    pf.append(("SGFF", art, 2000, 2000 + S))
    art += int(1.3 * ARTIC_HZ)
    # ENVF: FREF, AR08 (a slow attack), AM3 (6.02 Hz AM, 11.8 dB), RR03
    ev = []
    fm = fm_hz(4, 1040)
    for tag, hold, total in (("FREF", 0.5, 0.8), ("AR08", 1.5, 1.8), ("AM3", 1.5, 1.8), ("RR03", 0.3, 1.8),
                             ("OAM3", 1.0, 1.3), ("OAMK", 1.0, 1.3), ("GBD1", 0.9, 0.95),
                             ("GBD2", 0.9, 0.95), ("HBD", 0.9, 0.95), ("LBD17", 0.9, 0.95)):
        a = int(at(art + 1000) * sr)
        n = int(total * sr)
        k = np.arange(n) / sr
        env = np.where(k < hold, 1.0, 0.0)
        extra = ""
        if tag == "AR08":
            env = np.where(k < hold, np.minimum(1, k / 0.4), 0.0)
        if tag in ("AM3", "OAM3"):
            env = np.where(k < hold, 10 ** (-11.8 / 20 * (0.5 - 0.5 * np.cos(2 * np.pi * LFO_HZ[3] * k))), 0.0)
        if tag == "OAMK":       # flat for 0.5 s, then AMS 3 (5.9 dB here)
            am = np.where(k < 0.5, 0.0, 5.9 * (0.5 - 0.5 * np.cos(2 * np.pi * LFO_HZ[3] * (k - 0.5))))
            env = np.where(k < hold, 10 ** (-am / 20), 0.0)
            extra = " m2=%d" % (1000 + int(0.5 * ARTIC_HZ))
        if tag == "RR03":
            env = np.where(k < hold, 1.0, 10 ** (-(k - hold) * 30 / 20))
        if tag[0] in "GHL":     # a drum: a decaying noise burst; HBD the preset, L only at -23.25 dB
            burst = rng.normal(0, 1, n) * np.exp(-k / 0.08) * (k < hold)
            gl, gr = {"H": (10 ** (-23.25 / 20), 0.0), "L": (0.5, 0.5)}.get(tag[0], (1.0, 1.0))
            x[0, a:a + n] += 0.1 * gl * burst
            x[1, a:a + n] += 0.1 * gr * burst
        else:
            x[:, a:a + n] += 0.1 * env * np.sin(2 * np.pi * fm * k)
        if tag == "OAM3":       # 120 Hz hum at -14 dB of the tone: rejected by the tone envelope
            x[:, a:a + n] += 0.02 * np.sin(2 * np.pi * 120 * k)
        ev.append((tag, art, 1000, 1000 + int(hold * ARTIC_HZ), 1000 + int(total * ARTIC_HZ), extra))
        art += int((total + 0.3) * ARTIC_HZ)
    # ADPB S1: 1 s tone, then silence
    a = int(at(art + 500) * sr)
    n = sr
    x[:, a:a + n] += 0.15 * np.sin(2 * np.pi * AD_HZ * np.arange(n) / sr)
    ad = ("S1", art, 500 + S, 500 + 2 * S)
    art += int(2.4 * ARTIC_HZ)
    # BEEP: BREF, Q (silent: port C bit 3 stayed set), A0 (silent), AC (heard), P0400
    bp = []
    for tag in ("BREF", "Q", "A0", "AC", "P0400"):
        a = int(at(art + 1000) * sr)
        n = int(0.7 * sr)
        k = np.arange(n) / sr
        if tag == "BREF":
            x[:, a:a + n] += 0.1 * np.sin(2 * np.pi * fm * k)
        elif tag == "AC":
            x[:, a:a + n] += 0.05 * np.sign(np.sin(2 * np.pi * 2457600 / 1229 * k))
        elif tag == "P0400":
            x[:, a:a + n] += 0.05 * np.sin(2 * np.pi * 2457600 / 0x400 * k)
        bp.append((tag, art, 1000, 1000 + int(0.7 * ARTIC_HZ)))
        art += int(1.0 * ARTIC_HZ)
    t_e = art + 92160
    synth_marker(x, sr, at(t_e), 0xE, 21)
    # a second step whose begin marker lost two symbols of its first copy, and a lone E
    synth_marker(x, sr, 82.0, 0xB, 7, skip=(0, 1, 2, 3, 4, 5))
    synth_marker(x, sr, 88.0, 0xE, 7, skip=(9, 10))
    synth_marker(x, sr, 91.5, 0xE, 99)

    cap = ["XE10T v1 sha=0000000000000000 crc=00000000 imgcrc=00000000 size=0 build=gas-xe10a "
           "args= /PCMFMT /ADPB /ENVF /BEEP /MARK=21 tag=-",
           "BEGIN:MARKB", f"X MARKB MARK t={t_b} id=21 kind=B sym=49152 on=36864 code=A5B11{mk_check(0xB, 2, 1):X}",
           "END:MARKB rows=1 sum=0000", "BEGIN:PCMFMT"]
    for tag, t, on, off in pf:
        cap.append(f"X PCMFMT {tag} t={t} on={on} off={off} rb={tag[1:] if tag[0] == 'F' else '60'} wr=1 full=0 empty=0")
    cap += ["END:PCMFMT rows=0 sum=0000", "BEGIN:ADPB",
            f"X ADPB {ad[0]} t={ad[1]} fe={ad[2]} st={ad[3]} rs=4294967295 re=4294967295 n=6933 tmo=0 "
            "rd=" + "08" * 20, "END:ADPB rows=1 sum=0000", "BEGIN:ENVF"]
    for tag, t, on, off, end, extra in ev:
        cap.append(f"X ENVF {tag} t={t} on={on} off={off} end={end}{extra} a460=41")
    cap += ["END:ENVF rows=0 sum=0000", "BEGIN:BEEP", "STATE BEEP p871e_a=3E p871e_b=80 strap0501=00"]
    for tag, t, on, off in bp:
        extra = " wr=3C rb=3C back=3E" if tag[0] == "A" else " div=1024" if tag[0] == "P" else ""
        extra += " c35on=FF c35off=FF" if tag == "Q" else " c35on=F1 c35off=F9" if tag != "BREF" else ""
        cap.append(f"X BEEP {tag} t={t} on={on} off={off}{extra}")
    cap += ["END:BEEP rows=0 sum=0000", "BEGIN:MARKE",
            f"X MARKE MARK t={t_e} id=21 kind=E sym=49152 on=36864 code=0", "END:MARKE rows=1 sum=0000",
            "XE10T DONE sections=5 sum=00000000"]

    with tempfile.TemporaryDirectory() as d:
        results = {}
        for bits in (16, 24, 32):
            p = os.path.join(d, f"rec{bits}.wav")
            write_wav(p, x, sr, bits)
            w = Wav(p)
            y = w.secs(10.0, 10.1)
            if np.max(np.abs(y - x[:, int(10 * sr):int(10 * sr) + y.shape[1]])) > (2e-4 if bits == 16 else 1e-5):
                bad.append(f"the {bits}-bit WAV does not read back")
            results[bits] = w
        w = results[24]
        mk = scan(w)
        want = [("B", 21, at(t_b)), ("E", 21, at(t_e)), ("B", 7, 82.0), ("E", 7, 88.0), ("E", 99, 91.5)]
        got = [(m["kind"], m["id"]) for m in mk]
        if got != [(k, i) for k, i, _ in want]:
            bad.append(f"markers {got}, expected {[(k, i) for k, i, _ in want]}")
        else:
            for m, (_, _, t) in zip(mk, want):
                if abs(m["t"] - t) > 0.003:
                    bad.append(f"marker {m['kind']}{m['id']} at {m['t']:.4f} s, synthesised at {t:.4f}")
        st = steps(mk)
        if [(b["id"], e is not None) for b, e in st] != [(21, True), (7, True)]:
            bad.append(f"steps {[(b['id'], e is not None) for b, e in st]}")
        cp = os.path.join(d, "XE10A.TXT")
        Path(cp).write_text("\r\n".join(cap) + "\r\n")
        out = analyse(w, mk, cp)
        text = "\n".join(out)

        def field(prefix, key):
            for line in out:
                if line.startswith(prefix):
                    m = re.search(r"\b%s=([^ ]+)" % re.escape(key), line)
                    if m:
                        return m.group(1)
            return None
        m = re.search(r"recorder ([+-]\d+) ppm", text)
        if not m or abs(int(m.group(1)) - ppm * 1e6) > 30:
            bad.append(f"recorder clock: {m.group(1) if m else None} ppm, synthesised {ppm * 1e6:.0f}")
        for tag in ("F30", "F20", "F70", "F00"):
            if field(f"PCMFMT {tag} ", "verdict") != "match":
                bad.append(f"PCMFMT {tag}: " + next((l for l in out if l.startswith(f"PCMFMT {tag} ")), "missing"))
        if field("PCMFMT SIGN", "verdict") != "signed":
            bad.append("PCMFMT SIGN: " + next((l for l in out if l.startswith("PCMFMT SIGN")), "missing"))
        if field("ADPB S1", "class") != "silent":
            bad.append("ADPB S1: " + next((l for l in out if l.startswith("ADPB S1")), "missing"))
        r = field("ENVF AM3", "rate")
        dp = field("ENVF AM3", "depth")
        if r is None or abs(float(r) - LFO_HZ[3]) > 0.3 or abs(float(dp) - 11.8) > 1.5:
            bad.append(f"ENVF AM3 rate={r} depth={dp}")
        r = field("ENVF OAM3", "rate")
        dp = field("ENVF OAM3", "depth")
        if r is None or abs(float(r) - LFO_HZ[3]) > 0.3 or abs(float(dp) - 11.8) > 1.0:
            bad.append(f"ENVF OAM3 (with hum) rate={r} depth={dp}")
        da, db_b = field("ENVF OAMK", "depth_a"), field("ENVF OAMK", "depth_b")
        if da is None or float(da) > 1.0 or db_b is None or abs(float(db_b) - 5.9) > 1.0:
            bad.append(f"ENVF OAMK depth_a={da} depth_b={db_b}")
        gl_, gr_ = field("ENVF GBD1 ", "L"), field("ENVF GBD1 ", "R")
        if gl_ is None or abs(float(gl_) - float(gr_)) > 1.5:
            bad.append(f"ENVF GBD1 L={gl_} R={gr_}")
        if field("ENVF HBD vs_G", "class") != "L_only":
            bad.append("ENVF HBD: " + next((l for l in out if l.startswith("ENVF HBD vs_G")), "missing"))
        dl = field("ENVF LBD17 vs_G", "dL")
        if dl is None or abs(float(dl) + 6.0) > 1.0:
            bad.append(f"ENVF LBD17 dL={dl}")
        if field("ENVF GBD trials", "trials") is None and not any(l.startswith("ENVF GBD trials=2") for l in out):
            bad.append("ENVF GBD: no G summary")
        a3 = field("ENVF AR08", "attack3")
        if a3 is None or a3 == "-" or abs(float(a3) - 0.4 * 10 ** (-3 / 20)) > 0.02:
            bad.append(f"ENVF AR08 attack3={a3}")
        r40 = field("ENVF RR03", "rel40")
        if r40 is None or r40 == "-" or abs(float(r40) - 40 / 30) > 0.03:
            bad.append(f"ENVF RR03 rel40={r40}")
        if field("BEEP A0", "heard") != "no" or field("BEEP AC", "heard") != "yes":
            bad.append("BEEP heard: A0 %s AC %s" % (field("BEEP A0", "heard"), field("BEEP AC", "heard")))
        f4 = field("BEEP P0400", "peak_f")
        if f4 is None or abs(float(f4) - 2400.0) > 2 or field("BEEP P0400", "heard") != "yes":
            bad.append(f"BEEP P0400 peak_f={f4} heard={field('BEEP P0400', 'heard')}")
        if field("BEEP Q", "heard") != "no" or field("BEEP Q", "buzzer") != "OFF/off":
            bad.append("BEEP Q: " + next((l for l in out if l.startswith("BEEP Q")), "missing"))
    sweepn_selftest(bad)
    ssgsteps_selftest(bad)
    lv_selftest(bad)
    for b in bad:
        print("SELFTEST FAIL:", b)
    print("xauto_audio selftest: %s" % ("FAIL" if bad else "OK"))
    return 1 if bad else 0


def main(argv):
    if argv[:1] == ["--selftest"]:
        return selftest()
    if argv[:1] == ["--gen-inc"]:
        out = argv[1] if len(argv) > 1 else str(INC)
        Path(out).write_text(gen_inc())
        print(f"wrote {out}")
        return 0
    if argv[:1] == ["--scan"] and len(argv) == 2:
        return do_scan(argv[1])
    if argv[:1] == ["--split"] and len(argv) == 3:
        return do_split(argv[1], argv[2])
    if argv[:1] == ["--sweepn"] and len(argv) == 4:
        return do_sweepn(argv[1], argv[2], argv[3])
    if argv[:1] == ["--ssgsteps"] and len(argv) >= 3:
        return do_ssgsteps(argv[1], argv[2:])
    if argv[:1] == ["--compare"] and len(argv) == 3:
        return do_compare(argv[1], argv[2])
    if argv[:1] == ["--text"] and len(argv) >= 2:
        return do_analyse(None, argv[1:])
    env = None
    if argv[:1] == ["--env"] and len(argv) >= 2:
        env, argv = argv[1], argv[2:]
    if len(argv) >= 2 and not argv[0].startswith("--"):
        return do_analyse(argv[0], argv[1:], env)
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
