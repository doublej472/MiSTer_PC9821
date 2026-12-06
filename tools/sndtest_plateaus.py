#!/usr/bin/env python3
"""sndtest_plateaus - find each SNDTEST segment's steady-state content directly from the recording.

Finds constant-level plateaus (a run of >= `--min-s` seconds whose 20 ms RMS stays within `--tol-db`),
reports each one's level and dominant frequency, and classifies SINE vs SQUARE from the 3rd harmonic
(an OPN FM carrier with ALG 7 and no modulator is a pure sine, 3f ~ -80..-130 dB; an SSG square is
-9.5 dB). No transcript timeline is used.

USAGE
  python3 tools/sndtest_plateaus.py REC [REC...] [--min-s 0.8] [--tol-db 1.5]

"""

import argparse
import subprocess
import sys
import numpy as np

SR = 48000
BLOCK_MS = 20


def load(path):
    p = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", "1",
                        "-ar", str(SR), "-f", "s16le", "-"], capture_output=True)
    if p.returncode != 0:
        sys.exit(f"ffmpeg failed on {path}: {p.stderr.decode()[:200]}")
    return np.frombuffer(p.stdout, dtype="<i2").astype(np.float64) / 32768.0


def db(v):
    return 20.0 * np.log10(max(float(v), 1e-12))


def tone(seg, f):
    n = len(seg)
    w = seg * np.hanning(n)
    k = np.arange(n)
    c = np.cos(2 * np.pi * f * k / SR)
    s = np.sin(2 * np.pi * f * k / SR)
    return db(2.0 * np.hypot(np.dot(w, c), np.dot(w, s)) / np.sum(np.hanning(n)))


def dominant(seg):
    w = seg * np.hanning(len(seg))
    F = np.abs(np.fft.rfft(w))
    f = np.fft.rfftfreq(len(seg), 1 / SR)
    m = f > 50.0
    i = np.argmax(F[m])
    return float(f[m][i]), db(F[m][i] / (np.sum(np.hanning(len(seg))) / 2))


def plateaus(x, min_s, tol_db):
    D = int(SR * BLOCK_MS / 1000)
    n = len(x) // D
    rms = np.sqrt((x[:n * D].reshape(n, D) ** 2).mean(axis=1))
    lv = np.array([db(v) for v in rms])
    out, i = [], 0
    while i < n:
        j = i
        while j + 1 < n and abs(lv[j + 1] - lv[i]) < tol_db:
            j += 1
        if (j - i + 1) * BLOCK_MS / 1000.0 >= min_s and lv[i] > -70.0:
            out.append((i * BLOCK_MS / 1000.0, (j + 1) * BLOCK_MS / 1000.0,
                        float(np.median(lv[i:j + 1]))))
            i = j + 1
        else:
            i += 1
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("recs", nargs="+")
    ap.add_argument("--min-s", type=float, default=0.8)
    ap.add_argument("--tol-db", type=float, default=1.5)
    a = ap.parse_args()

    for rec in a.recs:
        x = load(rec)
        print(f"\n## {rec}  ({len(x)/SR:.3f} s)")
        for s, e, lvl in plateaus(x, a.min_s, a.tol_db):
            seg = x[int(s * SR):int(e * SR)]
            f0, a1 = dominant(seg)
            a3 = tone(seg, 3.0 * f0)
            kind = "SQUARE" if (a3 - a1) > -20.0 else "sine"
            print(f"  {s:7.2f}-{e:7.2f}  {e-s:5.2f} s  {lvl:7.1f} dBFS  "
                  f"f0={f0:8.1f} Hz 3f-1f={a3-a1:+7.1f} dB  {kind}")


if __name__ == "__main__":
    main()
