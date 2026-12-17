#!/usr/bin/env python3
"""xuni_audio.py - the line-out steps of the unified session (XUNI, XE10E /ONSET /PSTOP /VSTEP /HF1
/LF, sec_aude.inc) measured from the session's recording.

Each capture is bracketed by XE10E's /MARK markers (MARKB/MARKE), which xauto_audio.py finds and
fits to the ARTIC clock; every row's t/on/off/m2..m4 then gives its window in the recording.

  ONSET  the PCM's onset after the FM key-on written next to it: 50 % (and 10 %) of the plateau of
         each tone's demodulated envelope (a 4 ms boxcar at 44.1 kHz, 12 ms at 4.13 kHz).
  PSTOP  the DC stream's onset step (dBFS) and its 1/e decay; at m2 the step, re the onset step,
         its delay after m2 and its 10-90 % time. STEP when it is within 20 dB of the onset step,
         NONE otherwise (the output held its value).
  VSTEP  each 0xA466 change at m2, m3, m4: the level change of the tone (dB) and its 10-90 % time
         (a one-period demodulation window: an instant step reads about 0.8 period).
  HF1    each tone's level re the REF row (FM 440.1 Hz), its 2nd and 3rd harmonic (dBc), the
         rate-1 PCM's images (k x 33075 -+ f) inside the recording, and each PCM row's roll-off re
         the lowest-frequency PCM row beside the zero-order hold's sinc at the row's rate.
  LF     FM at 2-100 Hz re the REF row; the SSG and PCM DC steps' 1/e decay (and the first-order
         corner it gives).
Levels are ratios inside one recording, so the recorder's gain cancels. The marker fit places a
row to about 1 ms (xauto_audio.scan's 10 ms frames), so a time against a row's write (PSTOP's
t_m2) carries that much; ONSET's PCM-against-FM time is inside one window and does not.

USAGE
  xuni_audio.py REC.wav CAPTURE.TXT [...]     every listed capture's ONSET/PSTOP/VSTEP/HF1/LF rows
  xuni_audio.py --selftest                    a synthetic recording with planted values

The recording is read in pieces (xauto_audio.Wav, memory-mapped, read-only).
"""
from __future__ import annotations

import math
import os
import sys
import tempfile
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import xauto_audio as xa  # noqa: E402

ART = xa.ARTIC_HZ
F_REF = 440.1                           # sec_aude.inc's FM channel 1 (block 4, F-NUM 1037)
# HF1's FM rows: tag -> (MULTI, block, F-NUM); LF's: tag -> (block, F-NUM) (sec_aude.inc)
HF1_FM = {"FM02K": (1, 6, 1182), "FM03K": (1, 6, 1772), "FM04K": (1, 7, 1182), "FM06K": (1, 7, 1772),
          "FM08K": (2, 7, 1182)}
LF_FM = {"FL002": (0, 76), "FL005": (0, 189), "FL010": (0, 378), "FL020": (0, 756),
         "FL050": (0, 1890), "FL100": (1, 1890)}
SECTIONS = ("ONSET", "PSTOP", "VSTEP", "HF1", "LF")


def db(v):
    return 20 * math.log10(max(abs(float(v)), 1e-12))


class Rec:
    """One capture's window on the recording."""

    def __init__(self, wav, al):
        self.wav, self.al, self.sr = wav, al, wav.sr

    def seg(self, a, b):
        """ARTIC a..b -> (channels, n) samples."""
        return self.wav.secs(self.al(a), self.al(b))

    def hz(self, f):
        """A machine frequency as the recording sees it."""
        return f / self.al.scale

    def idx(self, t, a):
        """The sample index of ARTIC a inside a segment that starts at ARTIC t."""
        return int(round((self.al(a) - self.al(t)) * self.sr))


def demod(x, sr, f, win_s):
    """The tone at f's amplitude envelope: complex demodulation, a boxcar of win_s."""
    k = np.arange(len(x))
    z = x * np.exp(-2j * np.pi * f * k / sr)
    w = max(1, int(win_s * sr))
    c = np.cumsum(np.concatenate([[0], z]))
    return 2 * np.abs((c[w:] - c[:-w]) / w), w


def null_win(target, df):
    """The boxcar nearest target that holds whole periods of df, the other tone's offset: the
    other tone then leaves nothing in the envelope (at 4.13 kHz the FM note is 182 Hz from the PCM
    tone, and a plain 4 ms box passes a third of it)."""
    return max(1, round(target * df)) / df


def onset_time(env, w, sr, thr):
    """The first time env reaches thr of its plateau (the median of its second half), at the
    centre of the averaging window."""
    plat = np.median(env[len(env) // 2:])
    return (int(np.argmax(env >= thr * plat)) + w / 2) / sr


def ref_level(rec, rows):
    vals = []
    for tag, kv in rows:
        if tag == "REF":
            t, on, off = int(kv["t"]), int(kv["on"]), int(kv["off"])
            x = rec.seg(t + on + 0.1 * ART, t + off - 0.1 * ART).mean(0)
            vals.append(db(xa.tone(x, rec.sr, rec.hz(F_REF))))
    return float(np.mean(vals)) if vals else None


def onset(rec, rows, out):
    seen = {}
    for tag, kv in rows:
        if not tag.startswith("ON"):
            continue
        n = seen[tag] = seen.get(tag, 0) + 1
        t, on = int(kv["t"]), int(kv["on"])
        fpcm = xa.PCM_FS[int(tag[2:])] * 0x10 / 256
        x = rec.seg(t + on - 0.05 * ART, t + on + 0.4 * ART).mean(0)
        df = abs(fpcm - F_REF)
        efm, wf = demod(x, rec.sr, rec.hz(F_REF), null_win(0.004, df))
        epc, wp = demod(x, rec.sr, rec.hz(fpcm), null_win(0.004 if fpcm > 1000 else 0.012, df))
        fm50, pc50 = (onset_time(e, w, rec.sr, 0.5) for e, w in ((efm, wf), (epc, wp)))
        fm10, pc10 = (onset_time(e, w, rec.sr, 0.1) for e, w in ((efm, wf), (epc, wp)))
        k = "ONSET.%s.%d" % (tag, n)
        out[k + ".pcm_fm50_ms"] = 1e3 * (pc50 - fm50)
        out[k + ".pcm_fm10_ms"] = 1e3 * (pc10 - fm10)
        print(f"ONSET {tag} fpcm={fpcm:.1f} fm50={1e3 * (fm50 - 0.05):.2f}ms pcm50={1e3 * (pc50 - 0.05):.2f}ms "
              f"pcm-fm50={1e3 * (pc50 - fm50):.2f}ms pcm-fm10={1e3 * (pc10 - fm10):.2f}ms (after the row's on=)")


LEAD = 0.005                            # the marker fit places a row within about 1 ms


def dc_step(y, i0, i1, sr):
    """The extreme from LEAD before i0 to 50 ms after it, and the time its decay takes to 1/e
    (before i1)."""
    a = max(0, i0 - int(LEAD * sr))
    s = y[a:i0 + int(0.05 * sr)]
    k = a + int(np.argmax(np.abs(s)))
    pk = y[k]
    j = int(np.argmax(np.abs(y[k:i1]) <= abs(pk) / math.e))
    return pk, (j / sr if j > 0 else float("nan")), k


def pstop(rec, rows, out):
    sr = rec.sr
    for tag, kv in rows:
        if not tag.startswith("PDC"):
            continue
        t, on, m2, off = int(kv["t"]), int(kv["on"]), int(kv["m2"]), int(kv["off"])
        xm = rec.seg(t, t + off + 0.5 * ART).mean(0)
        i_on, i_m2 = rec.idx(t, t + on), rec.idx(t, t + m2)
        y = xm - np.median(xm[:max(10, i_on - int(0.01 * sr))])
        step_on, tau, _ = dc_step(y, i_on, i_m2, sr)
        a2 = i_m2 - int(LEAD * sr)
        pre = np.mean(y[a2 - int(0.005 * sr):a2 - int(0.0005 * sr)])
        s2 = y[a2:i_m2 + int(0.3 * sr)]
        k2 = int(np.argmax(np.abs(s2 - pre)))
        step_m2 = s2[k2] - pre
        d = s2[:k2 + 1] - pre
        if step_m2:
            i10 = int(np.argmax(np.abs(d) >= 0.1 * abs(step_m2)))
            rise = (int(np.argmax(np.abs(d) >= 0.9 * abs(step_m2))) - i10) / sr
            i10 -= i_m2 - a2
        else:
            i10, rise = 0, float("nan")
        rel = db(step_m2) - db(step_on)
        k = "PSTOP." + tag
        out.update({k + ".step_on_dbfs": db(step_on), k + ".tau_on_ms": tau * 1e3, k + ".m2_re_on_db": rel,
                    k + ".m2_ms": 1e3 * i10 / sr, k + ".m2_rise_ms": rise * 1e3,
                    k + ".m2": "STEP" if rel > -20 else "NONE"})
        print(f"PSTOP {tag} step_on={db(step_on):.2f}dBFS sign={'+' if step_on > 0 else '-'} tau_on={tau * 1e3:.1f}ms "
              f"at_m2_level={db(pre):.2f}dBFS step_m2={db(step_m2):.2f}dBFS "
              f"({rel:+.2f}dB re step_on, sign={'+' if step_m2 > 0 else '-'}) "
              f"t_m2={1e3 * i10 / sr:.2f}ms rise10-90={rise * 1e3:.2f}ms -> {out[k + '.m2']}")


def vstep(rec, rows, out):
    sr = rec.sr
    for tag, kv in rows:
        if not tag.startswith("VS"):
            continue
        t = int(kv["t"])
        f = rec.hz(xa.PCM_RATE * 4 / 256 if tag == "VS101" else F_REF)
        for i, mk in enumerate((int(kv["m2"]), int(kv["m3"]), int(kv["m4"]))):
            x = rec.seg(t + mk - 0.2 * ART, t + mk + 0.2 * ART).mean(0)
            e, _ = demod(x, sr, f, 1.0 / f)
            a0, a1 = np.median(e[:int(0.15 * sr)]), np.median(e[-int(0.15 * sr):])
            dd, tot = e - a0, a1 - a0
            i10 = int(np.argmax(np.abs(dd) >= 0.1 * abs(tot)))
            tr = (int(np.argmax(np.abs(dd) >= 0.9 * abs(tot))) - i10) / sr
            k = "VSTEP.%s.m%d" % (tag, i + 2)
            out[k + ".change_db"] = db(a1) - db(a0)
            out[k + ".t1090_ms"] = tr * 1e3
            print(f"VSTEP {tag} m{i + 2} before={db(a0):.2f} after={db(a1):.2f} change={db(a1) - db(a0):+.3f}dB "
                  f"t10-90={tr * 1e3:.2f}ms (one period {1e3 / f:.2f}ms) at={1e3 * (i10 / sr - 0.2):.2f}ms re mark")


def hf1(rec, rows, out):
    sr = rec.sr
    ref = ref_level(rec, rows)
    pcm = []
    for tag, kv in rows:
        if tag == "REF":
            continue
        t, on, off = int(kv["t"]), int(kv["on"]), int(kv["off"])
        x = rec.seg(t + on + 0.1 * ART, t + off - 0.05 * ART).mean(0)
        if tag in HF1_FM:
            mul, blk, fn = HF1_FM[tag]
            f, kind = mul * xa.fm_hz(blk, fn), "fm"
        elif tag.startswith("ST"):
            f, kind = xa.ssg_hz(int(tag[2:])), "ssg"
        else:
            r = int(tag[1])
            f, kind = xa.PCM_FS[r] * int(tag[3:], 16) / 256, "pcm%d" % r
        pk = xa.peaks(x, sr, 1, rec.hz(f) * 0.97, rec.hz(f) * 1.03)
        fr = xa.refine_freq(x, sr, pk[0][0]) if pk else rec.hz(f)
        lv = db(xa.tone(x, sr, fr))
        h2, h3 = db(xa.tone(x, sr, 2 * fr)) - lv, db(xa.tone(x, sr, 3 * fr)) - lv
        k = "HF1." + tag
        out.update({k + ".lvl_db": lv - ref, k + ".h2_dbc": h2, k + ".h3_dbc": h3})
        line = f"HF1 {tag} {kind} f={f:.1f} lvl={lv - ref:+.2f}dB(reREF) h2={h2:.1f}dBc h3={h3:.1f}dBc"
        if kind == "pcm1":
            fs = rec.hz(xa.PCM_FS[1])
            for kk in (1, 2):
                for sg in (-1, 1):
                    fi = kk * fs + sg * fr
                    if 50 < fi < 0.45 * sr:
                        out[k + ".img%d%s_dbc" % (kk, "-+"[sg > 0])] = db(xa.tone(x, sr, fi)) - lv
                        line += f" img{kk}{'-+'[sg > 0]}={db(xa.tone(x, sr, fi)) - lv:.1f}@{fi:.0f}"
        if kind.startswith("pcm"):
            pcm.append((f, tag, lv - ref, xa.PCM_FS[int(kind[3])]))
        print(line)
    if pcm:
        f0, t0, l0, _ = min(pcm)
        for f, tag, lv, fs in sorted(pcm, key=lambda p: (p[3], p[0])):
            u = math.pi * f / fs
            out["HF1.%s.rolloff_db" % tag] = lv - l0
            print(f"HF1 {tag} rolloff re {t0} ({f0:.0f} Hz) {lv - l0:+.2f}dB; zero-order hold at "
                  f"{fs:.0f} Hz {db(math.sin(u) / u):+.2f}dB")


def lf(rec, rows, out):
    sr = rec.sr
    ref = ref_level(rec, rows)
    for tag, kv in rows:
        t, on, off = int(kv["t"]), int(kv["on"]), int(kv["off"])
        if tag in LF_FM:
            f = xa.fm_hz(*LF_FM[tag])
            x = rec.seg(t + on + 0.5 * ART, t + off - 0.05 * ART).mean(0)
            nper = int(len(x) * f / sr)
            x = x[:int(nper * sr / f)] if nper >= 2 else x
            out["LF.%s.lvl_db" % tag] = db(xa.tone(x, sr, rec.hz(f))) - ref
            print(f"LF {tag} f={f:.2f}Hz lvl={out['LF.%s.lvl_db' % tag]:+.2f}dB(reREF 440 Hz) periods={nper}")
        elif tag in ("SDC", "PDCON"):
            m2 = int(kv["m2"]) if tag == "SDC" else on
            m3 = int(kv["m3"]) if tag == "SDC" else off
            x = rec.seg(t, t + m3 + 1.5 * ART).mean(0)
            i_m2, i_m3 = rec.idx(t, t + m2), rec.idx(t, t + m3)
            y = x - np.median(x[max(0, i_m2 - int(0.2 * sr)):i_m2 - int(0.01 * sr)])
            w = int(0.001 * sr)                 # a 1 ms moving average: the SSG's own ripple
            yc = np.convolve(y, np.ones(w) / w, mode="same")
            pk, tau, _ = dc_step(yc, i_m2, i_m3, sr)
            if tau == tau and tau > 0:          # the average's own loss at a decaying step's peak
                pk /= tau * sr / w * (1 - math.exp(-w / (tau * sr)))
            fc = 1 / (2 * math.pi * tau) if tau == tau and tau > 0 else float("nan")
            b3 = i_m3 - int(LEAD * sr)
            s2 = yc[b3:i_m3 + int(0.05 * sr)]
            k2 = int(np.argmax(np.abs(s2 - yc[b3 - 1])))
            out.update({"LF.%s.step_dbfs" % tag: db(pk), "LF.%s.tau_ms" % tag: tau * 1e3,
                        "LF.%s.fc_hz" % tag: fc})
            print(f"LF {tag} step={db(pk):.2f}dBFS sign={'+' if pk > 0 else '-'} tau={tau * 1e3:.1f}ms -> fc={fc:.2f}Hz "
                  f"off_step={db(s2[k2] - yc[b3 - 1]):.2f}dBFS")


MEASURE = {"ONSET": onset, "PSTOP": pstop, "VSTEP": vstep, "HF1": hf1, "LF": lf}


def measure(wav, markers, text):
    """One capture's sections -> {key: value}; the lines are printed."""
    cap = xa.parse_capture(text)
    al, why = xa.align_capture(cap, markers)
    out = {}
    secs = [s for s in SECTIONS if s in cap["sections"]]
    for s in secs:
        print(f"{s} alignment: {why}")
        if al is None:
            out[s + ".align"] = "FAILED"
            continue
        MEASURE[s](Rec(wav, al), cap["sections"][s]["rows"], out)
    if not secs:
        print("no ONSET/PSTOP/VSTEP/HF1/LF section in this capture")
    return out


# ---------------------------------------------------------------- selftest

def selftest():
    """A synthetic recording (48 kHz, the recorder -260 ppm against the ARTIC) carrying every
    section's tones, steps and decays with known values, and its capture; the measures must give
    the planted values back."""
    sr, ppm = 48000, -260e-6
    rng = np.random.default_rng(3)
    x = rng.normal(0, 1e-5, (2, int(36 * sr)))
    T = int(ART)

    def at(a):
        return 0.5 + a / ART * (1 + ppm)

    def tone(a0, a1, f, amp, h2=None):
        i0, i1 = int(round(at(a0) * sr)), int(round(at(a1) * sr))
        k = np.arange(i1 - i0) / sr
        y = amp * np.sin(2 * np.pi * f / (1 + ppm) * k)
        if h2 is not None:
            y += amp * 10 ** (h2 / 20) * np.sin(2 * np.pi * 2 * f / (1 + ppm) * k)
        x[:, i0:i1] += y

    def dc(a0, a1, amp, tau):
        """A step of amp at a0 and back at a1 through a first-order high-pass of tau."""
        for a, s in ((a0, amp), (a1, -amp)):
            i0 = int(round(at(a) * sr))
            k = np.arange(x.shape[1] - i0) / sr
            x[:, i0:] += s * np.exp(-k / tau)

    def amp_steps(a0, a1, f, amp, marks, dbs):
        i0, i1 = int(round(at(a0) * sr)), int(round(at(a1) * sr))
        k = np.arange(i1 - i0)
        g = np.full(i1 - i0, amp)
        for m, d in zip(marks, dbs):
            j = int(round(at(m) * sr)) - i0
            g[j:] *= 10 ** (d / 20)
        x[:, i0:i1] += g * np.sin(2 * np.pi * f / (1 + ppm) * k / sr)

    lines = ["XE10T v1 sha=0 crc=0 imgcrc=0 size=0 build=gas-xe10e args= /SYNTH tag=-"]
    sec = []

    def row(s, tag, t, on, off, **kw):
        sec.append("X %s %s t=%d on=%d off=%d end=%d %s" % (
            s, tag, t, on, off, off + 15600, " ".join("%s=%d" % i for i in kw.items())))

    def close(s):
        lines.extend(["BEGIN:" + s] + sec + ["END:%s rows=%d sum=0000" % (s, len(sec))])
        sec.clear()

    A = 0.05
    tb = int(0.3 * T)
    sec.append("X MARKB MARK t=%d id=45 kind=B sym=49152 on=36864 code=0" % tb)
    close("MARKB")
    xa.synth_marker(x, sr, at(tb), 0xB, 45)
    # ONSET: the PCM 1.30 ms (ON0) and 11.00 ms (ON7) after the FM key-on
    plant_on = {"ON0": 1.30, "ON7": 11.00}
    t = 3 * T
    row("ONSET", "REF", t, 900, T)
    tone(t + 900, t + T, F_REF, A)
    for tag in ("ON0", "ON7"):
        t += int(1.5 * T)
        on = int(0.02 * T)
        row("ONSET", tag, t, on, int(0.98 * T))
        tone(t + on, t + int(0.98 * T), F_REF, A)
        fp = xa.PCM_FS[int(tag[2])] * 16 / 256
        tone(t + on + int(plant_on[tag] * 1e-3 * T), t + int(0.98 * T), fp, 3 * A)
    close("ONSET")
    # PSTOP: a -18.7 dBFS DC step (tau 5.2 ms); PDCST steps back at m2, PDCUN holds (a -50 dB residue)
    t = int(7.5 * T)
    row("PSTOP", "REF", t, 900, T)
    tone(t + 900, t + T, F_REF, A)
    dcamp = 10 ** (-18.7 / 20)
    for tag, back in (("PDCST", True), ("PDCUN", False)):
        t += int(1.5 * T) if tag == "PDCST" else int(2.5 * T)
        on, m2, off = int(0.02 * T), T, int(1.5 * T)
        row("PSTOP", tag, t, on, off, m2=m2)
        dc(t + on, t + m2 if back else t + 40 * T, dcamp, 0.0052)
        if not back:                    # a residue 50 dB under the onset step (the Xe10 reads -52)
            dc(t + m2, t + 40 * T, dcamp * 10 ** (-50 / 20), 0.0052)
    close("PSTOP")
    # VSTEP: -5.42, -10.14, +15.55 dB at m2, m3, m4 under the 689 Hz PCM tone
    plant_vs = (-5.42, -10.14, 15.55)
    t = 14 * T
    row("VSTEP", "REF", t, 900, T)
    tone(t + 900, t + T, F_REF, A)
    t = int(15.5 * T)
    marks = (int(0.6 * T), int(1.2 * T), int(1.8 * T))
    row("VSTEP", "VS101", t, 2000, int(2.4 * T), m2=marks[0], m3=marks[1], m4=marks[2])
    amp_steps(t + 2000, t + int(2.4 * T), xa.PCM_RATE * 4 / 256, 3 * A, [t + m for m in marks], plant_vs)
    close("VSTEP")
    # HF1: the rate-1 PCM at 0.5 and 8.3 kHz (+15.29, +14.58 dB re REF, h2 -43 and -45 dBc), FM 4 kHz
    t = int(18.5 * T)
    row("HF1", "REF", t, 900, T)
    tone(t + 900, t + T, F_REF, A)
    plant_hf = {"P1S04": (15.29, -43.0), "P1S40": (14.58, -45.0), "FM04K": (-0.12, -60.0)}
    for tag, (lv, h2) in plant_hf.items():
        t += int(1.3 * T)
        row("HF1", tag, t, 2000, T)
        f = xa.fm_hz(*HF1_FM[tag][1:]) * HF1_FM[tag][0] if tag in HF1_FM else 33075.0 * int(tag[3:], 16) / 256
        tone(t + 2000, t + T, f, A * 10 ** (lv / 20), h2)
    close("HF1")
    # LF: 10 Hz FM at -7.33 dB re REF; the SSG DC step (tau 4.7 ms)
    t = int(23.5 * T)
    row("LF", "REF", t, 900, T)
    tone(t + 900, t + T, F_REF, A)
    t = 25 * T
    row("LF", "FL010", t, 900, 3 * T)
    tone(t + 900, t + 3 * T, xa.fm_hz(*LF_FM["FL010"]), A * 10 ** (-7.33 / 20))
    t = int(28.5 * T)
    row("LF", "SDC", t, 10, 2 * T, m2=int(0.3 * T), m3=int(1.5 * T))
    dc(t + int(0.3 * T), t + int(1.5 * T), 10 ** (-35.2 / 20), 0.0047)
    close("LF")
    te = int(32.5 * T)
    sec.append("X MARKE MARK t=%d id=45 kind=E sym=49152 on=36864 code=0" % te)
    close("MARKE")
    xa.synth_marker(x, sr, at(te), 0xE, 45)

    bad = []
    with tempfile.TemporaryDirectory() as td:
        p = os.path.join(td, "SYN.wav")
        xa.write_wav(p, x, sr, bits=32)
        wav = xa.Wav(p)
        mk = xa.scan(wav)
        r = measure(wav, mk, "\r\n".join(lines) + "\r\n")
        nomk = measure(wav, mk, "\r\n".join(lines).replace("id=45", "id=46") + "\r\n")

    def near(k, want, tol):
        v = r.get(k)
        ok = isinstance(v, float) and abs(v - want) <= tol
        print("  %-34s %-10s want %s +- %s %s" % (k, "-" if v is None else "%.3f" % v if isinstance(v, float)
                                                  else v, want, tol, "ok" if ok else "FAIL"))
        if not ok:
            bad.append(k)
    print("-- planted against measured")
    for tag, d in plant_on.items():
        near("ONSET.%s.1.pcm_fm50_ms" % tag, d, 0.15 if tag == "ON0" else 0.6)
    near("PSTOP.PDCST.step_on_dbfs", -18.7, 0.1)
    near("PSTOP.PDCST.tau_on_ms", 5.2, 0.15)
    near("PSTOP.PDCST.m2_re_on_db", 0.0, 0.2)
    near("PSTOP.PDCST.m2_rise_ms", 0.0, 0.1)
    for k, want in (("PSTOP.PDCST.m2", "STEP"), ("PSTOP.PDCUN.m2", "NONE")):
        print("  %-34s %-10s want %s %s" % (k, r.get(k), want, "ok" if r.get(k) == want else "FAIL"))
        if r.get(k) != want:
            bad.append(k)
    for i, d in enumerate(plant_vs):
        near("VSTEP.VS101.m%d.change_db" % (i + 2), d, 0.05)
    for tag, (lv, h2) in plant_hf.items():
        near("HF1.%s.lvl_db" % tag, lv, 0.05)
        near("HF1.%s.h2_dbc" % tag, h2, 0.5)
    near("HF1.P1S40.rolloff_db", 14.58 - 15.29, 0.05)
    near("LF.FL010.lvl_db", -7.33, 0.05)
    near("LF.SDC.step_dbfs", -35.2, 0.15)
    near("LF.SDC.tau_ms", 4.7, 0.15)
    ok = nomk.get("ONSET.align") == "FAILED"
    print("  a capture whose marker id is not in the recording: %s" % ("not measured, ok" if ok else "FAIL"))
    if not ok:
        bad.append("align")
    print("SELFTEST %s" % ("PASS" if not bad else "FAIL (%d)" % len(bad)))
    return 1 if bad else 0


def main(argv):
    if argv[:1] == ["--selftest"]:
        return selftest()
    if len(argv) < 2 or argv[0].startswith("-"):
        print(__doc__)
        return 2
    wav = xa.Wav(argv[0])
    markers = xa.scan(wav)
    for p in argv[1:]:
        print(f"== {p}")
        measure(wav, markers, Path(p).read_text(encoding="ascii", errors="replace"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
