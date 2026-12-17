#!/usr/bin/env python3
"""pcmvol2_decode - check a PCMVOL2 transcript and measure its line-out recording.

PCMVOL2 (tools/hwprobe/pcmvol/pcmvol.s built with --defsym V2=1, seg_tab2) plays each source alone
- the FM (SEG 2D's 440.104 Hz sine), the SSG (channel A square, TP 284), the rhythm (the snare
keyed every 100 ms) and the -86 PCM (689 Hz sine at A0) - after writing one 0xA466 byte (`pre`),
and writes `post` after it: select 000 swept over attenuations 1-F for the FM (ascending and
descending), the SSG and the rhythm, 08 and 0F for the PCM, and every other select at 8 and F
against every source, with a reference of the same source (pre 00) every few segments.

PCMVOL3 (the same source with --defsym V3=1, seg_tab3; its transcript says PCMVOL3) plays the
rhythm as found and after each candidate enable (kind 6: 1 register 0x29 <- 80, 2 0xA460 <- 01,
3 a write to register 0x2D), then select 000 and the other selects against the rhythm; this tool
reads either run, by the transcript's first line.

USAGE
  pcmvol2_decode.py --check PCMVOL2.TXT           the transcript against the probe's table
  pcmvol2_decode.py PCMVOL2.TXT RECORDING         each line select's effect on each source, L and R
  pcmvol2_decode.py --selftest                    a synthetic transcript and recording

Tone levels are pcmvol_decode's flat-top single-frequency projection over 0.15-0.80 s of the
tone (the SSG at its fundamental); the rhythm's level is the RMS over 0.15-0.75 s, six whole
100 ms hit periods, so it does not depend on where the window falls, taken over 20 Hz-20 kHz
(Hann-windowed FFT power): the line out's shift below 20 Hz when an attenuation switches is not
the rhythm. Each segment's attenuation
is its level against the mean of the two nearest references of the same source.
"""

import math
import re
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pcmvol_decode as v1  # noqa: E402

SRC = v1.SRC
ARTIC_HZ, PCM_RATE, FM_HZ, SLOT, FEED_END = v1.ARTIC_HZ, v1.PCM_RATE, v1.FM_HZ, v1.SLOT, v1.FEED_END
SSG_TP = 284
SSG_HZ = 124800.0 / SSG_TP
RH_PERIOD = 30720
RH_HITS = 10
RH_WIN = (0.15, 0.75)
NAMES = {0: "PCM", 1: "FM", 4: "SSG", 5: "RHY"}
SSG_PROG = ["07 BF", "00 1C", "01 01", "02 00", "03 00", "04 00", "05 00", "06 1F", "08 0F", "09 00",
            "0A 00", "07 BE"]
RHY_PROG = ["11 3F"] + [f"{r:02X} DF" for r in range(0x18, 0x1E)] + ["10 BF"]
RHY_HITS = ["10 82", "10 02"] * RH_HITS
LINES_ZERO = [f"A466 {s << 5:02X}" for s in range(8)]


def seg_table(src=SRC, name="seg_tab2"):
    rows, on = [], False
    for line in Path(src).read_text().splitlines():
        if line.startswith(name + ":"):
            on = True
            continue
        if line.startswith(name + "_end:"):
            break
        m = re.match(r"\s*\.byte\s+([^/]+?)\s*/\*\s*[0-9A-F]{2}\s+(.*?)\s*\*/", line)
        if on and m:
            v = [int(x, 0) for x in m.group(1).split(",")]
            rows.append(dict(kind=v[0], vol=v[1], stride=v[2], shift=v[3], ch=v[4], pre=v[5],
                             post=v[6], label=m.group(2)))
    return rows


def version(text):
    return 3 if text.lstrip().startswith("PCMVOL3") else 2


def table_for(text, src=SRC):
    return seg_table(src, "seg_tab3" if version(text) == 3 else "seg_tab2")


ACTS = {1: ("W", "29 80"), 2: ("P", "A460 01"), 3: ("W", "2D 00")}


def is_ref(r):
    if r["kind"] == 6 or r["pre"] != 0:
        return False
    if r["kind"] == 0:
        return r["vol"] == 0xA0 and r["stride"] == 4 and r["ch"] == 3
    return True


def parse(text):
    d = v1.parse(text)
    d["done"] = any(l.rstrip("\r") == f"PCMVOL{version(text)} DONE" for l in text.splitlines())
    setup_p, sect = [], None
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        if line.startswith("BEGIN:"):
            sect = line[6:]
        elif sect == "SETUP" and line.startswith("  P "):
            setup_p.append(line[4:])
    d["setup_p"] = setup_p
    d["restore"] = d["restore"][len(setup_p):]
    return d


def pcm_writes(r, fmt):
    body = v1.pcm_writes(dict(r, kind=0), fmt) if r["kind"] == 0 else []
    if r["kind"] == 6 and ACTS[r["vol"]][0] == "P":
        body = [ACTS[r["vol"]][1]]
    return [f"A466 {r['pre']:02X}"] + body + [f"A466 {r['post']:02X}"]


def check(text, src=SRC):
    tab = table_for(text, src)
    d = parse(text)
    bad = []
    if not d["done"]:
        bad.append(f"no PCMVOL{version(text)} DONE line")
    if d["setup"] is None:
        return bad + ["no SETUP line"]
    if d["setup_p"] != LINES_ZERO:
        bad.append(f"SETUP writes {d['setup_p']}, expected every line at 0: {LINES_ZERO}")
    fmt = int(d["setup"].get("fmt", "00"), 16)
    if fmt & 0x70 != 0x30:
        bad.append(f"the DAC format byte {fmt:02X} is not 16-bit stereo")
    segs = d["segs"]
    if len(segs) != len(tab):
        bad.append(f"{len(segs)} segments, the table has {len(tab)}")
    for i, (s, r) in enumerate(zip(segs, tab)):
        tag = f"SEG {i:02X}"
        for k in ("kind", "vol", "stride", "shift", "ch", "pre", "post"):
            if s[k] != r[k]:
                bad.append(f"{tag}: {k}={s[k]:02X}, the table says {r[k]:02X}")
        prog = {1: v1.FM_PROG, 4: SSG_PROG, 5: RHY_PROG + RHY_HITS}.get(r["kind"])
        if r["kind"] == 6 and ACTS[r["vol"]][0] == "W":
            prog = [ACTS[r["vol"]][1]]
        if prog and s["W"][:len(prog)] != prog:
            bad.append(f"{tag}: the {NAMES.get(r['kind'])} program is not the probe's")
        if r["kind"] != 1 and "28 F0" in s["W"]:
            bad.append(f"{tag}: an FM key-on outside an FM segment")
        if s["P"] != pcm_writes(r, fmt):
            bad.append(f"{tag}: 0xA466/PCM writes {s['P']}, expected {pcm_writes(r, fmt)}")
        led, end = s["led"], s["end"]
        if led is None or end is None:
            bad.append(f"{tag}: no LED or ENDSEG line")
            continue
        if abs(end - SLOT) > 15360:
            bad.append(f"{tag}: the slot is {end / ARTIC_HZ:.3f} s")
        if r["kind"] == 6:
            continue
        if r["kind"] in (1, 4, 5):
            if abs(led["off"] - led["on"] - 307200) > 3072:
                bad.append(f"{tag}: sound held {(led['off'] - led['on']) / ARTIC_HZ:.3f} s, designed 1.000 s")
            continue
        if led["empty"] != 0:
            bad.append(f"{tag}: {led['empty']} polls found the FIFO empty while playing")
        if led["drain"] == 0xFFFFFF:
            bad.append(f"{tag}: the FIFO never read empty after the feed")
        if abs(led["off"] - FEED_END) > 3072:
            bad.append(f"{tag}: the feed ended at {led['off'] / ARTIC_HZ:.3f} s")
        if r["kind"] == 0:
            if not led["on"] < 0.15 * ARTIC_HZ:
                bad.append(f"{tag}: playback started {led['on'] / ARTIC_HZ:.3f} s into the segment")
            want = PCM_RATE * (FEED_END - led["on"]) / ARTIC_HZ + 4096 + 256
            if abs(led["frames"] - want) > 400:
                bad.append(f"{tag}: {led['frames']} frames written, about {want:.0f} expected")
    imr = next((x for x in d["restore"] if x.startswith("RESTORE imr")), None)
    if imr is None or imr.split("=")[1].split()[:1] != imr.split("=")[1].split()[1:2]:
        bad.append(f"the IMR replay is missing or did not read back: {imr}")
    a46a, a468 = d["setup"].get("a46a"), d["setup"].get("a468")
    want = ["A468 00", "A468 08", "A468 00", f"A46A {a46a}", f"A468 {a468}"] + LINES_ZERO
    if version(text) == 3:
        want.append(f"A460 {int(d['setup'].get('a460', '00'), 16) & 3:02X}")
    got = [x for x in d["restore"] if not x.startswith("RESTORE")]
    if got != want:
        bad.append(f"RESTORE writes {got}, expected {want}")
    return bad


RH_BAND = (20.0, 20000.0)


def rms(x, sr, a, b, band=RH_BAND):
    """The RMS of x over a..b seconds within the audio band, from Hann-windowed FFT power."""
    seg = x[int(round(a * sr)):int(round(b * sr))]
    w = np.hanning(len(seg))
    p = np.abs(np.fft.rfft((seg - seg.mean()) * w)) ** 2
    f = np.fft.rfftfreq(len(seg), 1 / sr)
    return float(np.sqrt(2 * p[(f >= band[0]) & (f <= band[1])].sum() / (len(seg) * np.sum(w ** 2))))


def analyse(d, x, sr, tab=None):
    tab = tab or seg_table()
    sched = v1.schedule(d)
    env, n = v1.envelope(x, sr)
    loud = env.max()
    mark_hz = PCM_RATE * tab[0]["stride"] / 256
    t, first = 0.0, None
    while first is None:
        o = v1.onset(env, n, sr, t, len(env) * n / sr, loud * 0.1)
        if o is None:
            sys.exit("SEG 00's 2756 Hz marker not found in the recording")
        if max(v1.tone(x[c], sr, o + 0.1, o + 0.6, mark_hz) for c in (0, 1)) > 0.5 * loud:
            first = o
        t = o + 0.2
    a, b = first - sched[0], 1.0
    pts = [(sched[0], first)]
    for i, r in enumerate(tab):
        if i == 0 or not is_ref(r):
            continue
        guess = a + b * sched[i]
        o = v1.onset(env, n, sr, guess - 0.15, guess + 0.15, loud * 0.01)
        if o is None:
            continue
        pts.append((sched[i], o))
        ts, os_ = np.array(pts).T
        if len(pts) > 2:
            b, a = np.polyfit(ts, os_, 1)
        else:
            a = os_[-1] - b * ts[-1]
    ts, os_ = np.array(pts).T
    resid = float(np.max(np.abs(os_ - (a + b * ts))))
    rows = []
    for i, (r, t0) in enumerate(zip(tab, sched)):
        o = a + b * t0
        row = dict(r, i=i)
        if r["kind"] == 6:
            rows.append(dict(row, levL=0.0, levR=0.0))
            continue
        for c, ch in ((0, "L"), (1, "R")):
            if r["kind"] == 5 or (r["kind"] == 0 and r["ch"] == 0):
                row["rhy" + ch] = rms(x[c], sr, o + RH_WIN[0] * b, o + RH_WIN[1] * b)
            lo, hi = o + v1.WIN[0] * b, o + v1.WIN[1] * b
            f = {1: FM_HZ, 4: SSG_HZ}.get(r["kind"], PCM_RATE * r["stride"] / 256)
            row["lev" + ch] = row["rhy" + ch] if r["kind"] == 5 else v1.tone(x[c], sr, lo, hi, f)
            row["fl" + ch] = {k: v1.tone(x[c], sr, lo, hi, f) for k, f in
                              (("FM", FM_HZ), ("SSG", SSG_HZ), ("PCM", PCM_RATE * 4 / 256))}
        rows.append(row)
    out = dict(ppm=(b - 1) * 1e6, resid=resid, nref=len(pts), att={}, floor={}, refs={},
               rhy_seq=[(r["label"], v1.db(r["levL"]), v1.db(r["levR"])) for r in rows
                        if r["kind"] == 5 and is_ref(r) or r["kind"] == 6])
    for kind in (0, 1, 4, 5):
        refi = [j for j, r in enumerate(rows) if r["kind"] == kind and is_ref(r)]
        if not refi:
            continue
        out["refs"][kind] = {ch: [v1.db(rows[j]["lev" + ch]) for j in refi] for ch in "LR"}
        for r in rows:
            if r["kind"] != kind or is_ref(r) or (kind == 0 and r["ch"] != 3):
                continue
            i = r["i"]
            before = [j for j in refi if j < i]
            after = [j for j in refi if j > i]
            near = ([before[-1]] if before else []) + ([after[0]] if after else [])
            key = (kind, r["pre"])
            for ch in "LR":
                ref = float(np.mean([v1.db(rows[j]["lev" + ch]) for j in near]))
                out["att"].setdefault(key, {}).setdefault(ch, []).append(v1.db(r["lev" + ch]) - ref)
                out["att"][key].setdefault("abs" + ch, []).append(v1.db(r["lev" + ch]))
    sil = [r for r in rows if r["kind"] == 0 and r["ch"] == 0]
    for ch in "LR":
        out["floor"][ch] = dict(RHY=max(v1.db(r["rhy" + ch]) for r in sil),
                                **{k: max(v1.db(r["fl" + ch][k]) for r in sil) for k in ("FM", "SSG", "PCM")})
    return out


def cell(o, kind, pre):
    s = o["att"].get((kind, pre))
    if not s:
        return None
    L, R = float(np.mean(s["L"])), float(np.mean(s["R"]))
    sd = max([float(np.std(s[ch], ddof=1)) for ch in "LR" if len(s[ch]) > 1] or [0.0])
    fkey = NAMES[kind]
    margin = min(min(s["absL"]) - o["floor"]["L"][fkey], min(s["absR"]) - o["floor"]["R"][fkey])
    return dict(L=L, R=R, model=(L + R) / 2, tol=max(abs(L - R) / 2, sd), n=len(s["L"]), margin=margin)


def report(o, name):
    print(f"## {name}")
    print(f"   alignment: {o['nref']} onsets, recorder clock {o['ppm']:+.0f} ppm against the ARTIC, "
          f"worst onset residual {o['resid'] * 1000:.1f} ms")
    for k, r in sorted(o["refs"].items()):
        print(f"   {NAMES[k]:<3} references: L {np.mean(r['L']):.2f} dBFS (spread {np.ptp(r['L']):.3f}), "
              f"R {np.mean(r['R']):.2f} dBFS (spread {np.ptp(r['R']):.3f})")
    if any("ACT" in lab for lab, _l, _r in o["rhy_seq"]):
        print("\n## the rhythm references in order, and each candidate enable (dBFS, 20 Hz-20 kHz RMS)")
        for lab, L, R in o["rhy_seq"]:
            print(f"   {lab:<44}" + ("" if "ACT" in lab else f"L {L:8.2f}  R {R:8.2f}"))
    print("\n## select 000 (0xA466 <- 0v): each source against its own references, dB")
    print("   model = the L/R mean; tol = the larger of half |L-R| and the repeats' sd (FM: two passes); "
          "margin = over the silence floor at that source's frequency (RHY: 20 Hz-20 kHz RMS)")
    print(f"{'byte':<6}" + "".join(f"{n:>34}" for n in ("FM L / R / model (n) margin",
                                                        "SSG L / R / model margin",
                                                        "RHY L / R / model margin")))
    for v in range(1, 16):
        cells = []
        for kind in (1, 4, 5):
            c = cell(o, kind, v)
            cells.append("--" if c is None else
                         f"{c['L']:+8.3f} {c['R']:+8.3f} {c['model']:+8.3f} ({c['n']}) {c['margin']:5.1f}")
        print(f"0{v:X}    " + "".join(f"{x:>34}" for x in cells))
    for v in (8, 15):
        c = cell(o, 0, v)
        if c:
            print(f"   PCM at 0{v:X}: L {c['L']:+.3f} R {c['R']:+.3f} dB")
    print("\n## the other selects at attenuation 8 and F: the L/R mean against each source's references, dB")
    print(f"{'byte':<6}{'FM':>10}{'SSG':>10}{'RHY':>10}{'PCM':>10}{'max |L-R|':>11}")
    for s in range(1, 8):
        for v in (8, 15):
            pre = s << 5 | v
            cs = [cell(o, k, pre) for k in (1, 4, 5, 0)]
            lr = max([abs(c["L"] - c["R"]) for c in cs if c] or [0.0])
            print(f"{pre:02X}    " + "".join("        --" if c is None else f"{c['model']:+10.3f}" for c in cs)
                  + f"{lr:11.3f}")


# ---------------------------------------------------------------- selftest

def synth_transcript(tab, on=6000, ver=2):
    L = [f"PCMVOL{ver} v1", "BEGIN:SETUP", "SETUP chip-id(sel FF)=01 a460=40 a466=40 a468=00 a46a=32 fmt=32"]
    L += ["  P " + p for p in LINES_ZERO] + ["END:SETUP", "BEGIN:SEGMENTS"]
    t = 0
    for i, r in enumerate(tab):
        L.append(f"SEG {i:02X} t={t:08X} kind={r['kind']:X} vol={r['vol']:02X} stride={r['stride']:02X} "
                 f"shift={r['shift']:X} ch={r['ch']:X} pre={r['pre']:02X} post={r['post']:02X}")
        L.append(f"  P A466 {r['pre']:02X}")
        L += ["  W " + w for w in {1: v1.FM_PROG, 4: SSG_PROG, 5: RHY_PROG + RHY_HITS}.get(r["kind"], [])]
        if r["kind"] == 6:
            L.append(("  W " if ACTS[r["vol"]][0] == "W" else "  P ") + ACTS[r["vol"]][1])
            L.append("  LED on=FFFFFF off=FFFFFF frames=000000 full=000000 empty=000000 drain=FFFFFF "
                     "bound=000000")
        elif r["kind"] == 0:
            L += ["  P " + p for p in v1.pcm_writes(dict(r, kind=0), 0x32)]
            fr = int(PCM_RATE * (FEED_END - on) / ARTIC_HZ) + 4096 + 256
            L.append(f"  LED on={on:06X} off={FEED_END + 40:06X} frames={fr:06X} full=000010 "
                     f"empty=000000 drain=0130A0 bound=7FF000")
        else:
            L.append(f"  LED on={on:06X} off={on + 307210:06X} frames=000000 full=000000 "
                     f"empty=000000 drain=FFFFFF bound=000000")
        L.append(f"  P A466 {r['post']:02X}")
        end = SLOT + 3 + (i % 5)
        L.append(f"  ENDSEG art={end:06X} bio=0000")
        t += end + 400
    L += ["END:SEGMENTS", "BEGIN:RESTORE", "  P A468 00", "  P A468 08", "  P A468 00", "  P A46A 32",
          "  P A468 00"] + ["  P " + p for p in LINES_ZERO] + (["  W 29 00", "  P A460 00"] if ver == 3 else [])
    L += ["RESTORE imr(saved,now)=7F 7F a468=00 a46a=32", "END:RESTORE", f"PCMVOL{ver} DONE"]
    return "\r\n".join(L) + "\r\n"


LAW0 = [0.0, -1.0, -2.2, -3.6, -5.4, -7.5, -9.9, -12.6, -15.5, -18.6, -21.9, -25.2, -28.6, -37.1, -65.0, -84.4]
PLANT = {(1, None): LAW0, (4, None): LAW0, (5, 0x6F): -20.0, (0, 0x8F): -6.0}


def planted(kind, pre):
    s, v = pre >> 5, pre & 15
    if s == 0 and (kind, None) in PLANT:
        return PLANT[(kind, None)][v]
    return PLANT.get((kind, pre), 0.0)


def synth_recording(d, tab, sr=48000, ppm=-250.0, start=2.7, lr=(0.0, -0.1), seed=3, rhy_enable=None,
                    rhy_lf=None):
    rng = np.random.default_rng(seed)
    sched = v1.schedule(d)
    dur = start + (sched[-1] + 1.5) * (1 + ppm * 1e-6)
    x = np.zeros((2, int(dur * sr)))
    burst = rng.standard_normal(int(0.06 * sr)) * np.exp(-np.arange(int(0.06 * sr)) / (0.015 * sr))
    lev = {0: 10 ** (-3 / 20), 1: 10 ** (-18.3 / 20), 4: 10 ** (-27 / 20), 5: 10 ** (-12 / 20)}
    rhy_on = rhy_enable is None
    for r, t0 in zip(tab, sched):
        if r["kind"] == 6:
            rhy_on = rhy_on or r["vol"] == rhy_enable
            continue
        o = start + t0 * (1 + ppm * 1e-6)
        i0, i1 = int(o * sr), int((o + 0.95) * sr)
        tt = np.arange(i1 - i0) / sr
        g = lev[r["kind"]] * 10 ** (planted(r["kind"], r["pre"]) / 20)
        if r["kind"] == 5 and not rhy_on:
            g = 0.0
        if r["kind"] == 0:
            f = PCM_RATE * r["stride"] / 256
            sig = (g if r["ch"] else 0.0) * np.sin(2 * np.pi * f * tt)
        elif r["kind"] == 1:
            sig = g * np.sin(2 * np.pi * FM_HZ * tt + 0.3)
        elif r["kind"] == 4:
            sig = g * np.sign(np.sin(2 * np.pi * SSG_HZ * tt))
        else:
            sig = np.zeros(i1 - i0)
            for k in range(RH_HITS):
                j = int(round((k * RH_PERIOD + 307) / ARTIC_HZ * (1 + ppm * 1e-6) * sr))
                m = min(len(burst), len(sig) - j)
                if m > 0:
                    sig[j:j + m] += g * burst[:m]
            if rhy_lf is not None and r["pre"] >> 5 == 0 and r["pre"] & 15:
                sig += 10 ** (rhy_lf / 20) * np.sin(2 * np.pi * 2.0 * tt + 0.7)
        for c in (0, 1):
            x[c, i0:i1] += sig * 10 ** (lr[c] / 20)
    x += 10 ** (-100 / 20) * rng.standard_normal(x.shape)
    return x, sr


def selftest():
    fails = []
    tab = seg_table()
    srcs = {(r["kind"], r["pre"]) for r in tab}
    for kind in (1, 4, 5):
        if not all((kind, v) in srcs for v in range(1, 16)):
            fails.append(f"{NAMES[kind]}: the select-0 sweep misses a step")
        if not all((kind, s << 5 | v) in srcs for s in range(1, 8) for v in (8, 15)):
            fails.append(f"{NAMES[kind]}: a select at 8 or F is missing")
    if not all((0, s << 5 | 15) in srcs for s in (0, 1, 2, 3, 4, 6, 7)):
        fails.append("PCM: a select at F is missing")
    good = synth_transcript(tab)
    if check(good):
        fails.append("check() rejects a well-formed transcript: " + "; ".join(check(good)[:3]))
    for name, mut in (("a wrong pre byte", lambda s: s.replace("  P A466 05\r\n", "  P A466 06\r\n", 1)),
                      ("no DONE line", lambda s: s.replace("PCMVOL2 DONE", "")),
                      ("a line left set at the end", lambda s: s.replace("  P A466 E0\r\nRESTORE", "RESTORE", 1)),
                      ("a different SSG period", lambda s: s.replace("  W 00 1C", "  W 00 1D", 1)),
                      ("a short rhythm run", lambda s: s.replace("  W 10 82\r\n  W 10 02\r\n", "", 1)),
                      ("an underrun", lambda s: s.replace("empty=000000 drain=0130A0", "empty=000002 drain=0130A0", 1)),
                      ("an 8-bit DAC format", lambda s: s.replace("fmt=32", "fmt=62", 1)),
                      ("a late PCM start", lambda s: re.sub(r"  LED on=001770 (off=\w+ frames=\w+ full=000010)",
                                                            r"  LED on=00C000 \1", s, count=1)),
                      ("a short PCM feed", lambda s: re.sub(r"(  LED on=001770 off=\w+ frames=)\w+( full=000010)",
                                                            r"\g<1>004000\2", s, count=1))):
        if not check(mut(good)):
            fails.append(f"check() accepts {name}")
    d = parse(good)
    x, sr = synth_recording(d, tab)
    o = analyse(d, x, sr, tab)
    if abs(o["ppm"] + 250.0) > 5:
        fails.append(f"recorder clock {o['ppm']:+.1f} ppm, planted -250")
    for (kind, pre), s in o["att"].items():
        want = planted(kind, pre)
        got = float(np.mean(s["L"]))
        tol = 0.05 if want > -60 else 0.5
        if abs(got - want) > tol:
            fails.append(f"{NAMES[kind]} pre {pre:02X}: {got:+.3f} dB, planted {want:+.3f}")
    if len(o["att"].get((1, 8), {}).get("L", [])) != 2:
        fails.append("the FM select-0 sweep is not two passes")
    # PCMVOL3: the rhythm silent until 0xA460 <- 01, select 000 on it on LAW0, each select-000
    # step carrying a 2 Hz shift at -55 dBFS (a shift under the band, which a broadband RMS reads
    # as a floor near -34 dB)
    tab3 = seg_table(SRC, "seg_tab3")
    PLANT[(5, None)] = LAW0
    good3 = synth_transcript(tab3, ver=3)
    if check(good3):
        fails.append("check() rejects a well-formed PCMVOL3 transcript: " + "; ".join(check(good3)[:3]))
    if not check(good3.replace("  P A460 01\r\n", "", 1)):
        fails.append("check() accepts a PCMVOL3 run without its 0xA460 write")
    if not check(good3.replace("  W 29 00\r\n", "", 1).replace("PCMVOL3 DONE", "PCMVOL2 DONE")):
        fails.append("check() accepts a PCMVOL3 transcript read as PCMVOL2")
    d3 = parse(good3)
    x3, sr3 = synth_recording(d3, tab3, rhy_enable=2, rhy_lf=-55.0)
    o3 = analyse(d3, x3, sr3, tab3)
    seq = o3["rhy_seq"]
    before = [L for lab, L, _R in seq if "as found" in lab or "after 2D" in lab or "after 29" in lab]
    after = [L for lab, L, _R in seq if "after A460" in lab]
    if not before or not after or max(before) > after[0] - 40:
        fails.append(f"PCMVOL3: the rhythm's enable is not the A460 step: {seq[:8]}")
    for v in range(1, 15):
        got = float(np.mean(o3["att"][(5, v)]["L"]))
        if abs(got - LAW0[v]) > (0.1 if v < 13 else 0.5):
            fails.append(f"PCMVOL3 RHY 0{v:X}: {got:+.3f}, planted {LAW0[v]:+.3f}")
    del PLANT[(5, None)]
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
        if v1.bio_note(text):
            print(v1.bio_note(text))
        print(f"{len(parse(text)['segs'])} segments: " + ("FAIL" if bad else "the transcript matches the table"))
        return 1 if bad else 0
    if len(argv) == 2:
        text = Path(argv[0]).read_bytes().decode("ascii", "replace")
        bad = check(text)
        for b in bad:
            print("CHECK FAIL: " + b)
        if v1.bio_note(text):
            print(v1.bio_note(text))
        x, sr = v1.load(argv[1])
        report(analyse(parse(text), x, sr, table_for(text)), Path(argv[1]).name)
        return 1 if bad else 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
