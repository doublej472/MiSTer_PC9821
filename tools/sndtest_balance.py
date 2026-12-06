#!/usr/bin/env python3
"""sndtest_balance - the paired SNDTEST board-balance table, from the recordings.

Measures the -86 board's SSG:FM summing ratio (the SSG leaves the die on the mono ANALOG pin,
`o_analog = volume_lut[vol_a/b/c]`, fmopna_impl.c:2438-2441; FM+ADPCM leave as the YM3016 DAC word).
The within-side ratio SSG(max)/FM(max) from one recording is immune to the recorders' gains. Finds the
steady-state plateaus (tools/sndtest_plateaus.py), classifies SINE or SQUARE from the 3rd harmonic and
takes SSG(max) and FM(max) from the SNDTEST volume/TL sweeps by class. The SSWP/FSWP frequency sweeps
and the SEG 07/SEG 01 pair are independent cross-checks.

The PC-9801-86 PCM rows (SEG 2D-33): PCM86(max)/FM(max) is the 689.0625 Hz PCM sine at 0xA466 = A0
(SEG 2E) against the 440.104 Hz FM sine at TL 0 just before it (SEG 2D), both inside one recording;
SEG 33 repeats the FM reference after the PCM rows, SEG 2F/30/31 are the 0xA466 steps A1/A4/A8
against A0 (NP2kai's linear law, vol5/15: -0.60/-2.69/-6.62 dB), and SEG 32 plays both at once
(each tone's level there against its own solo row is the summing check). Levels are each tone's own
amplitude (a single-bin DFT on the plateau), so the other tone and the noise do not count.

USAGE
  python3 tools/sndtest_balance.py REC [REC ...]   # the recordings (WAV/FLAC; not in the repo)
  python3 tools/sndtest_balance.py --channel L REC # one channel (L or R) instead of the mono mix
  python3 tools/sndtest_balance.py --selftest      # the PCM86 rows on a synthetic recording

"""

import subprocess
import sys
import numpy as np

SR = 48000
BLOCK_MS = 20
MIN_S = 0.8
TOL_DB = 1.5
TONES = (100.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 10000.0)
FSWP_HZ = {100: 100.082, 250: 250.098, 500: 500.195, 1000: 1000.391,
           2000: 2000.781, 4000: 4001.562, 8000: 8003.125, 10000: 10000.521}
FM_REF_HZ = 440.104
PCM_HZ = 44100.0 / 64
PCM_VOLS = (0xA0, 0xA1, 0xA4, 0xA8)
SSWP_HZ = {100: 100.000, 250: 250.100, 500: 499.200, 1000: 998.400,
           2000: 2012.903, 4000: 4025.806, 8000: 7800.000, 10000: 10400.000}

DEFAULT_RECS = ()
CHANNEL = None


def load(path):
    mix = ["-ac", "1"] if CHANNEL is None else ["-af", f"pan=mono|c0={'c0' if CHANNEL == 'L' else 'c1'}"]
    p = subprocess.run(["ffmpeg", "-v", "error", "-i", path] + mix +
                       ["-ar", str(SR), "-f", "s16le", "-"], capture_output=True)
    if p.returncode != 0:
        sys.exit(f"ffmpeg failed on {path}: {p.stderr.decode()[:200]}")
    return np.frombuffer(p.stdout, dtype="<i2").astype(np.float64) / 32768.0


def db(v):
    return 20.0 * np.log10(max(float(v), 1e-12))


def level(x, a, b, frac=0.6):
    seg = x[int(a * SR):int(b * SR)]
    n = len(seg)
    m = int(n * (1.0 - frac) / 2)
    return db(np.sqrt((seg[m:n - m] ** 2).mean()))


def dominant(x, a, b):
    n = int((b - a) * SR)
    seg = x[int(a * SR):int(a * SR) + n]
    w = np.hanning(n)
    F = np.abs(np.fft.rfft(seg * w))
    f = np.fft.rfftfreq(n, 1 / SR)
    m = f > 50.0
    i = np.argmax(F[m])
    return float(f[m][i]), db(F[m][i] / (np.sum(w) / 2))


def harmonic(x, a, b, f):
    n = int((b - a) * SR)
    seg = x[int(a * SR):int(a * SR) + n]
    w = seg * np.hanning(n)
    k = np.arange(n)
    c = np.cos(2 * np.pi * f * k / SR)
    s = np.sin(2 * np.pi * f * k / SR)
    return db(2.0 * np.hypot(np.dot(w, c), np.dot(w, s)) / np.sum(np.hanning(n)))


def plateaus(x):
    D = int(SR * BLOCK_MS / 1000)
    n = len(x) // D
    rms = np.sqrt((x[:n * D].reshape(n, D) ** 2).mean(axis=1))
    lv = np.array([db(v) for v in rms])
    out, i = [], 0
    while i < n:
        j = i
        while j + 1 < n and abs(lv[j + 1] - lv[i]) < TOL_DB:
            j += 1
        if (j - i + 1) * BLOCK_MS / 1000.0 >= MIN_S and lv[i] > -70.0:
            out.append((i * BLOCK_MS / 1000.0, (j + 1) * BLOCK_MS / 1000.0))
            i = j + 1
        else:
            i += 1
    return out


def np2_pcm_db(a466):
    return 20.0 * np.log10(((~a466) & 15) / 15.0)


def pcm_rows(x, recs):
    """The SEG 2D-33 rows: each plateau's 440.104 Hz and 689.0625 Hz amplitudes, classified."""
    rows = []
    for r in recs:
        a = harmonic(x, r["a"], r["b"], FM_REF_HZ)
        p = harmonic(x, r["a"], r["b"], PCM_HZ)
        if p > a + 20.0 and abs(r["f0"] - PCM_HZ) < 0.01 * PCM_HZ:
            kind = "PCM"
        elif a > p + 20.0 and abs(r["f0"] - FM_REF_HZ) < 0.01 * FM_REF_HZ:
            kind = "FM"
        elif abs(a - p) < 20.0:
            kind = "SUM"
        else:
            continue
        rows.append(dict(r, fm=a, pcm=p, cls=kind))
    first = next((i for i, r in enumerate(rows) if r["cls"] == "PCM"), None)
    if first is None:
        return None
    pcm = [r for r in rows[first:] if r["cls"] == "PCM"][:len(PCM_VOLS)]
    ref = next((r for r in reversed(rows[:first]) if r["cls"] == "FM"), None)
    tail = rows[rows.index(pcm[-1]) + 1:]
    summ = next((r for r in tail if r["cls"] == "SUM"), None)
    ref2 = next((r for r in tail if r["cls"] == "FM"), None)
    return dict(ref=ref, pcm=pcm, sum=summ, ref2=ref2)


def analyse(path):
    return analyse_x(load(path), path)


def analyse_x(x, path):
    recs = []
    for a, b in plateaus(x):
        f0, a1 = dominant(x, a, b)
        h3 = harmonic(x, a, b, 3.0 * f0)
        kind = "SQ" if (h3 - a1) > -20.0 else "si"
        recs.append(dict(a=a, b=b, f0=f0, lvl=level(x, a, b), kind=kind, h3=h3 - a1))
    near = [r for r in recs if 430.0 < r["f0"] < 450.0]
    fm_pitch = sorted([r for r in near if r["kind"] == "si"], key=lambda r: r["a"])
    ssg_pitch = sorted([r for r in near if r["kind"] == "SQ"], key=lambda r: r["a"])
    sw = [r for r in recs
          if any(abs(r["f0"] - f) < 0.02 * f for f in list(FSWP_HZ.values()) + list(SSWP_HZ.values()))]
    sw = sorted(sw, key=lambda r: r["a"])
    def sweep(rows, table):
        out = {}
        for r in rows:
            hit = [k for k, f in table.items() if abs(r["f0"] - f) < 0.02 * f]
            if len(hit) == 1:
                out.setdefault(hit[0], []).append(r["lvl"])
        return {t: sum(v) / len(v) for t, v in out.items()}
    fm_sw, ssg_sw = sw[:8], sw[8:16]
    return dict(path=path, fm=fm_pitch[:6], ssg=ssg_pitch, pcm86=pcm_rows(x, recs),
                fswp=sweep(fm_sw, FSWP_HZ), sswp=sweep(ssg_sw, SSWP_HZ),
                fswp_rows=fm_sw, sswp_rows=ssg_sw, dur=len(x) / SR)


DRUM_ROWS = ("BD il=1F", "BD il=17", "SD il=1F", "SD il=17", "TOP il=1F", "TOP il=17",
             "HH il=1F", "HH il=17", "TOM il=1F", "TOM il=17", "RIM il=1F", "RIM il=17")


def transients(x, thr_db=-15.0, win_ms=5.0, gap_s=0.3):
    W = int(SR * win_ms / 1000.0)
    n = len(x) // W
    env = np.abs(x[:n * W].reshape(n, W)).max(axis=1)
    lv = np.array([db(v) for v in env])
    out, i = [], 0
    while i < n:
        if lv[i] > thr_db:
            j = i
            while j + 1 < n and lv[j + 1] > thr_db:
                j += 1
            k = i + int(np.argmax(lv[i:j + 1]))
            out.append((k * W / SR, float(lv[k])))
            i = j + 1
        else:
            i += 1
    merged = []
    for t, v in out:
        if merged and t - merged[-1][0] < gap_s:
            if v > merged[-1][1]:
                merged[-1] = (t, v)
        else:
            merged.append((t, v))
    return merged


def drums(path):
    hits = transients(load(path))
    if len(hits) != 2 * len(DRUM_ROWS):
        print(f"    note: {path} has {len(hits)} transients above the threshold, "
              f"expected {2*len(DRUM_ROWS)} (a machine with no rhythm loaded has none)")
    rows = {}
    for i, name in enumerate(DRUM_ROWS):
        pair = hits[2 * i:2 * i + 2]
        rows[name] = [v for _t, v in pair]
    return rows


def report_pcm(rows):
    print("\n## the PC-9801-86 PCM against the FM (SEG 2D-33; tone amplitudes, dB)")
    print("   PCM86/FM = the 689 Hz PCM sine at 0xA466=A0 over SEG 2D's 440 Hz FM sine at TL 0")
    print(f"{'recording':<40} {'PCM86/FM':>9} {'vs ref2':>8} {'FM ref':>8} {'PCM A0':>8} "
          f"{'ref2-ref':>8}")
    for d in rows:
        p = d.get("pcm86")
        if not p or not p["ref"] or not p["pcm"]:
            print(f"{d['path']:<40} no PCM86 rows (a transcript before SEG 2D, or no PCM heard)")
            continue
        fm, a0 = p["ref"]["fm"], p["pcm"][0]["pcm"]
        r2 = p["ref2"]["fm"] if p["ref2"] else float("nan")
        print(f"{d['path']:<40} {a0 - fm:>+9.2f} {a0 - r2:>+8.2f} {fm:>8.2f} {a0:>8.2f} "
              f"{r2 - fm:>+8.2f}")
    print("\n## the 0xA466 volume steps against A0 (NP2kai's linear law in brackets)")
    print(f"{'recording':<40} " + " ".join(f"{'%02X' % v:>14}" for v in PCM_VOLS[1:]))
    for d in rows:
        p = d.get("pcm86")
        if not p or not p["pcm"]:
            continue
        base = p["pcm"][0]["pcm"]
        print(f"{d['path']:<40} " + " ".join(
            f"{r['pcm'] - base:+6.2f} ({np2_pcm_db(v):+5.2f})"
            for v, r in zip(PCM_VOLS[1:], p["pcm"][1:])))
        if len(p["pcm"]) != len(PCM_VOLS):
            print(f"    !! {len(p['pcm'])} PCM rows found, expected {len(PCM_VOLS)}")
    print("\n## SEG 32, FM and PCM together: each tone against its own solo row (0 = linear sum)")
    for d in rows:
        p = d.get("pcm86")
        if not p or not p["sum"] or not p["ref"] or not p["pcm"]:
            continue
        s = p["sum"]
        print(f"  {d['path']:<40} FM {s['fm'] - p['ref']['fm']:+6.2f}  "
              f"PCM {s['pcm'] - p['pcm'][0]['pcm']:+6.2f}")


def selftest():
    rng = np.random.default_rng(1)
    t = np.arange(int(1.5 * SR)) / SR
    gap = np.zeros(int(0.5 * SR))
    fm_amp, pcm_db0 = 0.08, 7.5
    pcm_amp = fm_amp * 10 ** (pcm_db0 / 20.0)
    law = (0.0, -1.5, -4.0, -9.0)
    parts = [gap]
    for k in range(6):
        parts += [fm_amp * 10 ** (-6.02 * k / 20) * np.sin(2 * np.pi * FM_REF_HZ * t), gap]
    parts += [fm_amp * np.sin(2 * np.pi * FM_REF_HZ * t), gap]
    for g in law:
        parts += [pcm_amp * 10 ** (g / 20) * np.sin(2 * np.pi * PCM_HZ * t + 0.3), gap]
    parts += [fm_amp * np.sin(2 * np.pi * FM_REF_HZ * t)
              + pcm_amp * np.sin(2 * np.pi * PCM_HZ * t), gap]
    parts += [fm_amp * np.sin(2 * np.pi * FM_REF_HZ * t), gap]
    x = np.concatenate(parts) + 1e-5 * rng.standard_normal(sum(len(q) for q in parts))
    d = analyse_x(x, "synthetic")
    p = d["pcm86"]
    fails = []
    if not p or not p["ref"] or len(p["pcm"]) != 4 or not p["sum"] or not p["ref2"]:
        fails.append(f"rows not found: {p}")
    else:
        got = p["pcm"][0]["pcm"] - p["ref"]["fm"]
        if abs(got - pcm_db0) > 0.05:
            fails.append(f"PCM86/FM {got:+.3f} dB, synthesized {pcm_db0:+.3f}")
        for g, r in zip(law[1:], p["pcm"][1:]):
            st = r["pcm"] - p["pcm"][0]["pcm"]
            if abs(st - g) > 0.05:
                fails.append(f"volume step {st:+.3f} dB, synthesized {g:+.3f}")
        for name, v in (("sum FM", p["sum"]["fm"] - p["ref"]["fm"]),
                        ("sum PCM", p["sum"]["pcm"] - p["pcm"][0]["pcm"]),
                        ("ref2", p["ref2"]["fm"] - p["ref"]["fm"])):
            if abs(v) > 0.05:
                fails.append(f"{name} {v:+.3f} dB, synthesized 0")
    if len(d["fm"]) != 6:
        fails.append(f"FM TL sweep rows {len(d['fm'])}, expected 6 (the references must not join it)")
    for f in fails:
        print("SELFTEST FAIL: " + f)
    print("selftest: " + ("FAIL" if fails else "PASS"))
    return 1 if fails else 0


def main():
    global CHANNEL
    if "--selftest" in sys.argv:
        sys.exit(selftest())
    argv = sys.argv[1:]
    if "--channel" in argv:
        i = argv.index("--channel")
        if i + 1 >= len(argv) or argv[i + 1] not in ("L", "R"):
            sys.exit("--channel takes L or R")
        CHANNEL = argv[i + 1]
        argv = argv[:i] + argv[i + 2:]
    args = [a for a in argv if a != "--drums"]
    if not args:
        sys.exit("usage: sndtest_balance.py [--drums] REC [REC ...]  (SNDTEST recordings, WAV/FLAC)")
    if "--drums" in sys.argv:
        for r in (args or list(DEFAULT_RECS)):
            d = drums(r)
            print(f"\n## {r}: rhythm hit PEAKS (dBFS), the only transients in the file")
            for name in DRUM_ROWS:
                print(f"  {name:<10} " + " ".join(f"{v:7.1f}" for v in d[name]))
        return
    recs = args or list(DEFAULT_RECS)
    rows = []
    for r in recs:
        rows.append(analyse(r))

    print("## SSG(max)/FM(max), the board's SSG:FM summing ratio (dB)")
    print("   each ratio is taken INSIDE one recording, so the recorders' gains cancel")
    print(f"{'recording':<40} {'SSG07/FM01':>11} {'SSWP/FSWP':>11} {'SSG07':>8} {'FM01':>8}")
    for d in rows:
        head = d["ssg"][0]["lvl"] - d["fm"][0]["lvl"] if d["ssg"] and d["fm"] else float("nan")
        sw = (d["sswp"][100] - d["fswp"][100]
              if 100 in d["sswp"] and 100 in d["fswp"] else float("nan"))
        print(f"{d['path']:<40} {head:>+11.2f} {sw:>+11.2f} "
              f"{d['ssg'][0]['lvl']:>8.2f} {d['fm'][0]['lvl']:>8.2f}")
        if len(d["fswp_rows"]) != 8 or len(d["sswp_rows"]) != 8:
            print(f"    !! section split is {len(d['fswp_rows'])}/{len(d['sswp_rows'])}, expected 8/8")

    print("\n## the FM TL sweep (SNDTEST SEG 01..06, nominal -6.02 dB per TL step)")
    print(f"{'recording':<40} " + " ".join(f"TL{t:<2d}" for t in (0, 8, 16, 24, 32, 48)))
    for d in rows:
        v = [p["lvl"] for p in d["fm"]]
        print(f"{d['path']:<40} " + " ".join(f"{x:7.2f}" for x in v))
    print("   steps:")
    for d in rows:
        v = [p["lvl"] for p in d["fm"]]
        print(f"{d['path']:<40} " + " ".join(f"{v[i+1]-v[i]:+7.2f}" for i in range(len(v) - 1)))

    print("\n## the SSG volume sweep (SNDTEST SEG 07,08,09,0A; die table -8.07/-11.45/-11.66 dB)")
    print(f"{'recording':<40} " + " ".join(f"{n:>7}" for n in ("vol15", "vol12", "vol08", "vol04")))
    for d in rows:
        v = [p["lvl"] for p in d["ssg"]]
        print(f"{d['path']:<40} " + " ".join(f"{x:7.2f}" for x in v))
    for d in rows:
        v = [p["lvl"] for p in d["ssg"]]
        print(f"{d['path']:<40} " + " ".join(f"{v[i+1]-v[i]:+7.2f}" for i in range(len(v) - 1)))

    print("\n## the frequency sweeps, dBFS relative to each side's own 100 Hz row")
    print(f"{'recording':<40} {'side':<5} " + " ".join(f"{t:>7.0f}" for t in TONES))
    for d in rows:
        for name, sw in (("FM", d["fswp"]), ("SSG", d["sswp"])):
            if 100 not in sw:
                continue
            base = sw[100]
            print(f"{d['path']:<40} {name:<5} "
                  + " ".join(f"{sw[t] - base:+7.2f}" if t in sw else f"{'--':>7}"
                             for t in TONES))

    print("\n## the 3rd-harmonic test behind the SINE/SQUARE split (dB below the fundamental)")
    print("   a pure OPN FM carrier is a sine (~-80 dB); an SSG square is -9.5 dB")
    for d in rows:
        print(f"  {d['path']:<40} FM vol-sweep rows: "
              + " ".join(f"{p['h3']:+6.1f}" for p in d["fm"])
              + " | SSG vol-sweep rows: "
              + " ".join(f"{p['h3']:+6.1f}" for p in d["ssg"]))
        print(f"  {'':<40} FSWP rows:        "
              + " ".join(f"{p['h3']:+6.1f}" for p in d["fswp_rows"])
              + " | SSWP rows:        "
              + " ".join((f"{p['h3']:+6.1f}" if p["h3"] > -40.0 else f"{'n/a':>6}")
                         for p in d["sswp_rows"]))

    print("\n## the FM TL00 reference, three ways (a correct answer must not depend on which)")
    for d in rows:
        a = d["fm"][0]["lvl"] if d["fm"] else float("nan")
        b = d["fswp"].get(100, float("nan"))
        print(f"  {d['path']:<40} SEG01={a:7.2f}  FSWP100={b:7.2f}  delta={a-b:+5.2f}")

    report_pcm(rows)


if __name__ == "__main__":
    main()
