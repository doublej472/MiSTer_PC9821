#!/usr/bin/env python3
"""Decode an snd86 capture: align its line-out recording to the run log by the markers, then run the script's own
analysis.

    python3 tools/xe10/snd86/snd86_audio.py docs/probes/LNX-XE10-SND-<ROW>.TXT [--wav PATH] [--write]

The capture (tools/xe10/snd86/snd86run.py) names its script module and its recording (`I audio wav=...`); --wav
overrides the path. --write puts the result in docs/probes/LNX-XE10-SND-<ROW>-decode.txt beside the capture.

Alignment. Every case starts with a marker (snd86.c, `mark`): a 1000 Hz burst of 100 ms, 50 ms of silence, the
case number's 8 bits at 2000 Hz (20 ms each, MSB first). The first marker is found as the first 1000 Hz burst in
the recording; each later one is searched for within 60 ms of where the fit so far puts it, its bits checked. A
straight line maps the log's clock (CLOCK_MONOTONIC on the Xe10) to the recording's; a case's own marker then
corrects that case's offset. The fit starts from the marker whose ID and spacing best match the log, so a recording
that hides its first markers still aligns. Levels are dBFS of the recording, where a full-scale sine reads 0 dBFS
(RMS * sqrt 2). The WAV is 16-, 24- or 32-bit PCM.

Wraps. A FIFO that runs empty while playing can wrap on the Xe10 and replay its RAM (snd86.c, "The wrap"). A log
made before snd86 stopped the PCM at a wrap shows it as a drain that took whole laps of 65536 bytes past the FIFO's
32768, or timed out; such a row is cut at the end of its own data, src_end + 32768 bytes, and the decode lists it
(WRAP). A drain the tool stopped on time (`time`, a wrap it could not see) is cut the same way.
"""

import argparse
import hashlib
import importlib.util
import math
import os
import re
import sys
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))


# ---- the capture ----

def parse_capture(path):
    head, script, log = {}, [], []
    sect = None
    with open(path) as f:
        for line in f.read().splitlines():
            if line.startswith("BEGIN:SCRIPT"):
                sect = "s"
                continue
            if line.startswith("END:SCRIPT"):
                sect = None
                continue
            if line.startswith("BEGIN:RUN"):
                sect = "r"
                continue
            if line.startswith("END:RUN"):
                sect = None
                continue
            if sect == "s":
                m = re.match(r"S (\d+) (.*)$", line)
                if m:
                    script.append(m.group(2))
            elif sect == "r":
                log.append(line)
            elif line.startswith("LNX-XE10-SND") or line.startswith("LNX-CORE-SND"):
                for k, v in re.findall(r"(\w+)=(\S+)", line):
                    head[k] = v
            elif line.startswith("I audio "):
                for k, v in re.findall(r"(\w+)=(\S+)", line):
                    head["audio_" + k] = v
    return head, script, log


class Ev:
    """one `L` line of the run log"""

    def __init__(self, line):
        p = line.split(" ", 5)
        self.line = int(p[1])
        self.t = int(p[2])
        self.art = None if p[3] == "-" else int(p[3])
        self.op = p[4]
        self.rest = p[5] if len(p) > 5 else ""
        self.kv = dict(re.findall(r"(\w+)=([0-9A-Fa-fx,:/.\-]+)", self.rest))

    def __repr__(self):
        return f"L{self.line}@{self.t} {self.op} {self.rest}"


# ---- signal helpers ----

def dbfs(x):
    """a level as dBFS of a sine: RMS * sqrt 2 against 1.0"""
    r = float(np.sqrt(np.mean(np.square(x)))) if len(x) else 0.0
    return 20 * math.log10(r * math.sqrt(2)) if r > 0 else -999.0


def peak_db(x, q=99.99):
    p = float(np.percentile(np.abs(x), q)) if len(x) else 0.0
    return 20 * math.log10(p) if p > 0 else -999.0


def tone(x, fs, f0=None, fmin=20.0, fmax=20000.0):
    """(frequency, dBFS) of the strongest tone (or the one near f0): a windowed FFT peak, refined by parabolic
    interpolation of the log magnitude, then a least-squares fit of a sine at that frequency for the level"""
    n = len(x)
    if n < 256:
        return float("nan"), -999.0
    w = np.hanning(n)
    nfft = 1 << (int(math.log2(n)) + 2)
    sp = np.abs(np.fft.rfft(x * w, nfft))
    fr = np.arange(len(sp)) * fs / nfft
    lo, hi = (f0 * 0.8, f0 * 1.2) if f0 else (fmin, fmax)
    band = (fr >= lo) & (fr <= min(hi, fs / 2 - 1))
    if not band.any():
        return float("nan"), -999.0
    k = int(np.argmax(np.where(band, sp, 0)))
    if 0 < k < len(sp) - 1:
        a, b, c = (math.log(max(sp[j], 1e-30)) for j in (k - 1, k, k + 1))
        d = 0.5 * (a - c) / (a - 2 * b + c) if (a - 2 * b + c) != 0 else 0.0
    else:
        d = 0.0
    f = (k + d) * fs / nfft
    t = np.arange(n) / fs
    m = np.stack([np.sin(2 * np.pi * f * t), np.cos(2 * np.pi * f * t), np.ones(n)], axis=1)
    coef, *_ = np.linalg.lstsq(m, x, rcond=None)
    amp = math.hypot(coef[0], coef[1])
    return f, (20 * math.log10(amp) if amp > 0 else -999.0)


def freq_precise(x, fs, f0):
    """a tone's frequency by the phase slope of a quadrature demodulation at f0 (good to a few ppm over 1 s)"""
    n = len(x)
    t = np.arange(n) / fs
    z = x * np.exp(-2j * np.pi * f0 * t)
    k = max(1, int(fs / f0 * 4))
    zc = np.convolve(z, np.ones(k) / k, mode="valid")
    ph = np.unwrap(np.angle(zc))
    tt = t[: len(ph)]
    if len(tt) < 16:
        return float("nan")
    slope = np.polyfit(tt, ph, 1)[0]
    return f0 + slope / (2 * np.pi)


def harmonics(x, fs, f, n=5):
    """the levels (dBFS) of the fundamental and harmonics 2..n by least squares"""
    t = np.arange(len(x)) / fs
    cols = []
    for k in range(1, n + 1):
        cols += [np.sin(2 * np.pi * k * f * t), np.cos(2 * np.pi * k * f * t)]
    cols.append(np.ones(len(x)))
    coef, *_ = np.linalg.lstsq(np.stack(cols, axis=1), x, rcond=None)
    out = []
    for k in range(n):
        a = math.hypot(coef[2 * k], coef[2 * k + 1])
        out.append(20 * math.log10(a) if a > 0 else -999.0)
    return out


def comp_fit(x, fs, comps):
    """least squares of a sum of periodic components: comps = [(f, nharm)], each with harmonics 1..nharm.
    Returns (model, [amplitude of each component's fundamental, dBFS])"""
    t = np.arange(len(x)) / fs
    cols, idx = [], []
    for f, nh in comps:
        idx.append(len(cols))
        for k in range(1, nh + 1):
            cols += [np.sin(2 * np.pi * k * f * t), np.cos(2 * np.pi * k * f * t)]
    cols.append(np.ones(len(x)))
    m = np.stack(cols, axis=1)
    coef, *_ = np.linalg.lstsq(m, x, rcond=None)
    model = m[:, :-1] @ coef[:-1]
    amps = [20 * math.log10(max(math.hypot(coef[i], coef[i + 1]), 1e-12)) for i in idx]
    return model, amps


def compression(x, fs, comps):
    """a sum row against its linear model: (measured peak, model peak, residual re model, dB)"""
    model, amps = comp_fit(x, fs, comps)
    xm = x - x.mean()
    mp = float(np.max(np.abs(model)))
    pk = float(np.percentile(np.abs(x), 99.995))     # against the capture's full scale, DC included
    res = float(np.sqrt(np.mean((xm - model) ** 2)) / max(np.sqrt(np.mean(model ** 2)), 1e-12))
    return 20 * math.log10(max(pk, 1e-12)), 20 * math.log10(max(mp, 1e-12)), 20 * math.log10(max(res, 1e-12)), amps


def envelope(x, fs, f0=None, ms=2.0):
    """the magnitude envelope: of the band at f0 (quadrature demodulation) or of |x|, a moving average of ms"""
    k = max(1, int(fs * ms / 1000))
    if f0:
        t = np.arange(len(x)) / fs
        z = x * np.exp(-2j * np.pi * f0 * t)
        return 2 * np.abs(np.convolve(z, np.ones(k) / k, mode="same"))
    return np.convolve(np.abs(x), np.ones(k) / k, mode="same")


def runs(mask):
    """(start, end) index pairs of the True runs"""
    d = np.diff(np.concatenate([[0], mask.astype(np.int8), [0]]))
    return list(zip(np.flatnonzero(d == 1), np.flatnonzero(d == -1)))


# ---- the recording and its alignment ----

class Context:
    def __init__(self, capture, wav_path=None):
        self.capture = capture
        self.head, self.script, raw = parse_capture(capture)
        self.ev = [Ev(l) for l in raw if l.startswith("L ")]
        self.raw = raw
        self.out = []
        self.cases = []          # (cid, name, t_us)
        self.rows = []           # (name, cid, t0_us, t1_us)
        self.wraps = self._wraps()
        cur, open_rows = None, {}
        for e in self.ev:
            if e.op == "note" and e.rest.startswith("case "):
                _, cid, name = e.rest.split(" ", 2)
                cur = int(cid)
                self.cases.append((cur, name, e.t))
            elif e.op == "note" and e.rest.startswith("row "):
                open_rows[e.rest[4:]] = (cur, e.t)
            elif e.op == "note" and e.rest.startswith("end "):
                nm = e.rest[4:]
                if nm in open_rows:
                    cid, t0 = open_rows.pop(nm)
                    t1 = e.t
                    for w, cut, _ in self.wraps:
                        if t0 <= w.t <= e.t:
                            t1 = min(t1, int(cut))
                    self.rows.append((nm, cid, t0, t1))
        self.marks = {int(e.rest.split()[0]): e for e in self.ev if e.op == "mark"}
        self.case_mark = {}
        last_mark = None
        for e in self.ev:
            if e.op == "mark":
                last_mark = e
            if e.op == "note" and e.rest.startswith("case ") and last_mark is not None:
                self.case_mark[int(e.rest.split()[1])] = last_mark
        self.x = None
        wav_path = wav_path or self.head.get("audio_wav")
        if wav_path and os.path.exists(wav_path):
            self.load(wav_path)
            self.align()

    # ---- the PCM's end ----
    RATE_HZ = (44100, 33075, 22050, 16537.5, 11025, 8268.75, 5512.5, 4134.375)
    FMT_BPF = (2, 2, 2, 4, 1, 1, 1, 2)                 # 0xA46A bits 6:4 (snd86.c fmt_bpf)

    def byte_rate(self, line):
        """the PCM's bytes per second at a script line: the last 0xA468 start and 0xA46A format before it"""
        rate, fmt = None, 0xB0
        for op in self.script[:line - 1]:
            p = op.split()
            if len(p) == 3 and p[0] == "out" and p[1].upper() == "0XA468" and int(p[2], 0) & 0x80:
                rate = int(p[2], 0) & 7
            elif len(p) == 3 and p[0] == "out" and p[1].upper() == "0XA46A":
                fmt = int(p[2], 0)
        if rate is None:
            return None
        return self.RATE_HZ[rate] * self.FMT_BPF[(fmt >> 4) & 7]

    def _wraps(self):
        """the drains that wrapped: [(event, cut_us, laps)]; cut_us is where the source's own data ended"""
        out = []
        for e in self.ev:
            if e.op != "pcmdrain":
                continue
            src = int(e.kv.get("src_end", "0"))
            end = int(e.kv.get("wrap", e.kv.get("time", e.kv.get("empty", "0"))))
            br = self.byte_rate(e.line)
            if not src or not br:
                continue
            fifo = 32768 / br * 1e6
            laps = (end - src - fifo) / (65536 / br * 1e6)
            if "wrap" in e.kv:
                out.append((e, end, 0.0))
            elif "time" in e.kv:
                out.append((e, min(end, src + fifo), 0.0))
            elif laps > 0.25 and ("TIMEOUT" in e.rest or abs(laps - round(laps)) < 0.05):
                out.append((e, src + fifo, laps))
        return out

    # ---- output ----
    def p(self, *a):
        self.out.append(" ".join(str(x) for x in a))

    # ---- log access ----
    def events(self, op=None, after=None, before=None):
        return [e for e in self.ev if (op is None or e.op == op) and (after is None or e.t >= after)
                and (before is None or e.t <= before)]

    def case_span(self, cid):
        ts = [t for c, _, t in self.cases]
        ids = [c for c, _, _ in self.cases]
        i = ids.index(cid)
        t1 = ts[i + 1] if i + 1 < len(ts) else (self.ev[-1].t + 1 if self.ev else ts[i] + 1)
        return ts[i], t1

    def case_events(self, cid, op=None):
        t0, t1 = self.case_span(cid)
        return [e for e in self.events(op) if t0 <= e.t < t1]

    def case_by_name(self, name):
        return [c for c in self.cases if c[1] == name]

    # ---- audio ----
    def load(self, path):
        with wave.open(path, "rb") as w:
            self.fs = w.getframerate()
            ch = w.getnchannels()
            sw = w.getsampwidth()
            data = w.readframes(w.getnframes())
        if sw == 3:
            b = np.frombuffer(data, dtype=np.uint8).reshape(-1, 3).astype(np.int32)
            v = ((b[:, 0] | (b[:, 1] << 8) | (b[:, 2] << 16)) << 8) >> 8
        elif sw in (2, 4):
            v = np.frombuffer(data, dtype="<i2" if sw == 2 else "<i4").astype(np.int64)
        else:
            raise SystemExit(f"{path}: {8 * sw}-bit, expected 16-, 24- or 32-bit")
        full = float(1 << (8 * sw - 1))
        v = v.reshape(-1, ch)[:, :2]
        a = v.astype(np.float64) / full
        if ch == 1:
            a = np.repeat(a, 2, axis=1)
        self.x = a
        self.rail = np.abs(v) >= full - 1
        if ch == 1:
            self.rail = np.repeat(self.rail, 2, axis=1)
        self.wav = path
        with open(path, "rb") as f:
            self.wav_sha = hashlib.sha256(f.read()).hexdigest()[:16]

    def mono(self):
        return self.x.mean(axis=1)

    def _fall(self, env, b, top):
        """the falling half crossing near index b, interpolated"""
        half = top / 2
        j = b - int(0.01 * self.fs)
        while j < len(env) - 1 and env[j + 1] > half:
            j += 1
        if env[j] != env[j + 1]:
            return j + (env[j] - half) / (env[j] - env[j + 1])
        return float(j)

    def _bits(self, i0, top):
        fs = self.fs
        e2 = self._env2
        v = 0
        for b in range(8):
            c = int(i0 + (0.150 + 0.020 * b + 0.010) * fs)
            if c + int(0.004 * fs) > len(e2):
                return -1
            lvl = float(np.median(e2[c - int(0.004 * fs):c + int(0.004 * fs)]))
            v = (v << 1) | (1 if lvl > top * 0.3 else 0)
        return v

    def align(self):
        """the markers: candidates are 1000 Hz bursts of 80-120 ms followed by 40 ms well below them; their bits
        are read; the start is the candidate whose ID and spacing best match the log's markers; then each
        marker is searched within 60 ms of the running fit"""
        self.fit = None
        self.mark_rec = {}
        if not self.marks:
            return
        fs = self.fs
        m = self.mono()
        env = envelope(m, fs, 1000.0, ms=2.0)
        self._env2 = envelope(m, fs, 2000.0, ms=2.0)
        # a burst is where the 1000 Hz band is most of the signal (a sine's mean |x| is 2/pi of its amplitude), so
        # a tone that plays through most of the recording does not raise the threshold above the markers
        whole = envelope(m, fs, None, ms=2.0) * (math.pi / 2)
        cands = []
        for a, b in runs((env > 10 ** (-66 / 20)) & (env > 0.7 * whole)):
            # the burst's end: a sound before it may run into it, so the burst is timed by its falling edge
            if b - a < 0.08 * fs:
                continue
            top = float(np.median(env[b - int(0.09 * fs):b - int(0.01 * fs)]))
            q = env[b + int(0.005 * fs):b + int(0.045 * fs)]
            body = env[b - int(0.095 * fs):b - int(0.005 * fs)]
            if not len(q) or float(q.max()) >= top * 0.1 or float(body.min()) < top * 0.7:
                continue
            fall = self._fall(env, b, top)
            on = fall - 0.100 * fs
            cands.append((on / fs, self._bits(on, top), top))
        order = sorted(self.marks.values(), key=lambda e: e.t)
        ids = [int(e.rest.split()[0]) & 0xFF for e in order]
        best, start, j0 = -1, None, 0
        for j, (e0, i0) in enumerate(zip(order, ids)):
            for k, (tc, bits, top) in enumerate(cands):
                if bits != i0:
                    continue
                score = 0
                for e, i in zip(order, ids):
                    tp = tc + (e.t - e0.t) * 1e-6
                    score += any(abs(c[0] - tp) < 0.06 and c[1] == i for c in cands)
                if score > best:
                    best, start, j0 = score, k, j
            if best == len(order):
                break
        if start is None:
            self.p(f"ALIGN no marker found ({len(cands)} candidate bursts)")
            self.x = None
            return
        found = [(order[j0].t, cands[start][0], ids[j0], cands[start][1], cands[start][2])]
        a, b = cands[start][0] - order[j0].t * 1e-6, 1e-6
        rest = sorted((k for k in range(len(order)) if k != j0), key=lambda k: abs(order[k].t - order[j0].t))
        for e, i in ((order[k], ids[k]) for k in rest):
            tp = a + b * e.t
            near = [c for c in cands if abs(c[0] - tp) < 0.06]
            if not near:
                self.p(f"ALIGN marker {i} missing near {tp:.3f} s")
                continue
            c = min(near, key=lambda c: abs(c[0] - tp))
            found.append((e.t, c[0], i, c[1], c[2]))
            tl = np.array([f[0] for f in found], dtype=float)
            tr = np.array([f[1] for f in found])
            if len(found) >= 2 and tl.max() - tl.min() > 1e6:
                b, a = np.polyfit(tl, tr, 1)
        found.sort()
        tl = np.array([f[0] for f in found], dtype=float)
        tr = np.array([f[1] for f in found])
        if len(found) >= 2:
            b, a = np.polyfit(tl, tr, 1)
        self.fit = (a, b)
        res = tr - (a + b * tl)
        bad = [f[2] for f in found if f[3] != f[2]]
        for f, r in zip(found, res):
            self.mark_rec[f[2]] = (f[1], r, f[4])
        self.case_rec = {cid: self.mark_rec[e_id] for cid, e in self.case_mark.items()
                         if (e_id := int(e.rest.split()[0]) & 0xFF) in self.mark_rec}
        self.p(f"ALIGN markers={len(found)}/{len(order)} drift_ppm={(b * 1e6 - 1) * 1e6:+.1f} "
               f"first_s={tr[0]:.4f} resid_ms_max={1000 * float(np.max(np.abs(res))):.2f} "
               f"id_mismatch={','.join(map(str, bad)) or 'none'} marker_dbfs={20 * math.log10(max(found[0][4], 1e-9)):.2f}")

    def rec(self, t_us, cid=None):
        """the recording time (s) of a log time, with the case's own marker correction"""
        a, b = self.fit
        r = a + b * t_us
        if cid is not None and cid in self.case_rec:
            r += self.case_rec[cid][1]
        return r

    def seg(self, t0_us, t1_us, cid=None, ch=None):
        i0 = max(0, int(self.rec(t0_us, cid) * self.fs))
        i1 = min(len(self.x), int(self.rec(t1_us, cid) * self.fs))
        s = self.x[i0:max(i0, i1)]
        return s if ch is None else s[:, ch]

    def rails(self, t0_us, t1_us, cid=None):
        i0 = max(0, int(self.rec(t0_us, cid) * self.fs))
        i1 = min(len(self.x), int(self.rec(t1_us, cid) * self.fs))
        return int(self.rail[i0:i1].any(axis=1).sum())

    def row_seg(self, name, settle_ms=150, trim_ms=50, ch=None):
        for nm, cid, t0, t1 in self.rows:
            if nm == name:
                return self.seg(t0 + settle_ms * 1000, t1 - trim_ms * 1000, cid, ch)
        return None

    def row_span(self, name):
        for nm, cid, t0, t1 in self.rows:
            if nm == name:
                return cid, t0, t1
        return None

    # ---- standard measures of a row ----
    def level_row(self, name, f0=None, settle_ms=150, trim_ms=50):
        """`name L=dBFS R=dBFS f=Hz peak=dBFS rails=n` of a row (the tone near f0, else the band level)"""
        sp = self.row_span(name)
        if sp is None:
            return None
        cid, t0, t1 = sp
        s = self.seg(t0 + settle_ms * 1000, t1 - trim_ms * 1000, cid)
        if len(s) < 512:
            return None
        res = {"name": name}
        for k, c in (("L", 0), ("R", 1)):
            if f0:
                f, lv = tone(s[:, c], self.fs, f0)
                res[k] = lv
                res["f" + k] = f
            else:
                res[k] = dbfs(s[:, c] - s[:, c].mean())
        res["peak"] = peak_db(s)
        res["rails"] = self.rails(t0 + settle_ms * 1000, t1 - trim_ms * 1000, cid)
        return res


def load_module(path):
    spec = importlib.util.spec_from_file_location(os.path.splitext(os.path.basename(path))[0], path)
    mod = importlib.util.module_from_spec(spec)
    sys.path.insert(0, HERE)
    spec.loader.exec_module(mod)
    return mod


def decode(capture, wav=None):
    ctx = Context(capture, wav)
    mod = load_module(os.path.join(REPO, ctx.head["script"]))
    lines = [f"# snd86_audio.py {os.path.relpath(os.path.abspath(capture), REPO)}"
             + (f" wav sha256={ctx.wav_sha}... (not committed)" if ctx.x is not None else " (no recording)")]
    lines += ctx.out
    ctx.out = []
    for e, cut, laps in ctx.wraps:
        case = next((n for c, n, t in reversed(ctx.cases) if t <= e.t), "-")
        lines.append(f"WRAP case={case} line={e.line} src_end={e.kv.get('src_end')} "
                     + (f"stopped={e.kv['wrap']}" if "wrap" in e.kv else
                        f"stopped_on_time={e.kv['time']}" if "time" in e.kv else f"laps={laps:.2f}")
                     + f" v={e.kv.get('v')} (rows cut at src_end + 32768 bytes, {cut / 1e6:.4f} s)")
    if getattr(mod, "RECORD", False) and ctx.x is None:
        lines.append("NOTE no recording: only the log's rows are decoded")
    mod.analyse(ctx)
    return lines + ctx.out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("capture")
    ap.add_argument("--wav")
    ap.add_argument("--write", action="store_true")
    a = ap.parse_args()
    lines = decode(a.capture, a.wav)
    text = "\n".join(lines) + "\n"
    if a.write:
        out = re.sub(r"\.TXT$", "", a.capture) + "-decode.txt"
        with open(out, "w") as f:
            f.write(text)
        print(out)
    else:
        sys.stdout.write(text)


if __name__ == "__main__":
    main()
