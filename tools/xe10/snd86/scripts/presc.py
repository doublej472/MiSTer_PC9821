"""PRESC: do the ADPCM-A (rhythm) and ADPCM-B rates follow the YM2608 prescaler? (todo/audio/ym2608-prescaler-adpcm.md)

The die runs every unit from the prescaled clock (YM2608-LLE `prescaler_latch`), ymfm clocks both ADPCM engines once
per FM sample; the core keeps them at their /6 rates. The XAUD PRESC rows (docs/probes/XAUD-XE10-decode.txt) timed
only Timer A. Settings (docs/dev/opna-vendoring.md "Prescaler"; 0x2F then 0x2E stops the chip until a reset, and
snd86 refuses a 0x2E that does not follow 0x2D): /6 = 2F 2D, /3 = 2F 2D 2E, /2 = 2F; the order /6, /3, /2, /6.

Per divider, after a marker each:
  TA    Timer A at 256 counts (0x24 <- C0, 0x25 <- 00), 8 trials: the 0x27 <- 15 write to status bit 0 (silent).
  EOS   the ADPCM-B played from memory (0x100 <- A0; the -86 has no sample RAM, the address still runs), start 0,
        stop 8, delta-N 0x4000, level 0: the start write to the EOS flag (0x18C bit 2), 2 trials (silent).
  BRDY  the ADPCM-B fed by the CPU, level 0: 48 rounds of (wait BRDY, 0x108 <- 08, 0x110 <- 80), the feed whose
        BRDY period is the chip's byte take (docs/probes/ADPCMB2-steps-XE10.txt "cons write, then flag reset",
        44.31 ARTIC ticks at /6) (silent).
  RHY   BD (1.2 s), RIM (0.6 s), HH (0.8 s), each keyed alone at full level: their length and pitch.
  FM    channel 1 at F-number 1040 block 4 (440.1 Hz at /6), 0.6 s; SSG A at TP 284 (439.4 Hz at /6), 0.6 s.
A unit that follows the divider runs 2x at /3 and 3x at /2: its periods and lengths shrink by those factors.
"""
import snd86lib as L

ROW = "PRESC"
TITLE = "the YM2608 prescaler (0x2D-0x2F) against Timer A, the ADPCM-B (EOS, BRDY) and the rhythm"
RECORD = True
MIN_ATT = 4
SECONDS = 45
DIVS = (("D6", (0x2F, 0x2D)), ("D3", (0x2F, 0x2D, 0x2E)), ("D2", (0x2F,)), ("D6B", (0x2F, 0x2D)))
DRUMS = (("BD", 1200), ("RIM", 600), ("HH", 800))


def block(s, tag, sels):
    for v in sels:
        s.opn(v, 0x00)
    s.case(f"TA_{tag}")
    for _ in range(8):
        s.opn(0x27, 0x30)
        s.opn(0x24, 0xC0)
        s.opn(0x25, 0x00)
        s.opn(0x27, 0x15)
        s.wait(0x188, 0x01, 0x01, 100000, "TA")
        s.opn(0x27, 0x30)
    s.case(f"EOS_{tag}")
    for _ in range(2):
        s.adpb_setup(level=0x00)
        s.opx(0x04, 0x08)
        s.opx(0x05, 0x00)
        s.opx(0x10, 0x80)
        s.opx(0x10, 0x00)
        s.opx(0x00, 0xA0)
        s.wait(0x18C, 0x04, 0x04, 2000000, "EOS")
        s.adpb_stop()
    s.case(f"BRDY_{tag}")
    s.adpb_setup(level=0x00)
    s.adpb_start()
    for _ in range(48):
        s.wait(0x18C, 0x08, 0x08, 5000, "BRDY")
        s.opx(0x08, 0x08)
        s.opx(0x10, 0x80)
    s.adpb_stop()
    for d, ms in DRUMS:
        s.case(f"RHY_{d}_{tag}")
        s.row(f"RHY_{d}_{tag}")
        s.rhythm(d)
        s.delay(ms * 1000)
        s.endrow(f"RHY_{d}_{tag}")
        s.rhythm_dump()
    s.case(f"FM_{tag}")
    s.fm_voice(0, 1040, 4, tl=(0x10, 0x7F, 0x7F, 0x7F))
    s.key(0, 0x1)
    s.hold_row(f"FM_{tag}", 600)
    s.keyoff(0)
    s.case(f"SSG_{tag}")
    s.ssg_tone(0, 284, 12)
    s.ssg_mix(0x01)
    s.hold_row(f"SSG_{tag}", 600)
    s.ssg_off()


def build():
    s = L.Script(TITLE)
    s.silence()
    s.op("onto", "cont")
    for tag, sels in DIVS:
        block(s, tag, sels)
    s.opn(0x2F, 0x00)
    s.opn(0x2D, 0x00)
    return s


def med(v):
    v = sorted(v)
    return v[len(v) // 2] if v else float("nan")


def analyse(ctx):
    import math
    import numpy as np
    import snd86_audio as A
    res = {}
    for tag, _ in DIVS:
        ta = [int(e.kv["ticks"]) for c in ctx.case_by_name(f"TA_{tag}") for e in ctx.case_events(c[0], "wait")
              if " ok " in f" {e.rest} "]
        eos = [(int(e.kv["ticks"]), e.rest.split()[1]) for c in ctx.case_by_name(f"EOS_{tag}")
               for e in ctx.case_events(c[0], "wait")]
        br = [e for c in ctx.case_by_name(f"BRDY_{tag}") for e in ctx.case_events(c[0], "wait")]
        per = [b.art - a.art for a, b in zip(br, br[1:]) if a.art is not None and b.art is not None]
        first = sum(1 for e in br if e.kv.get("n") == "1")
        res[tag] = (med(ta), med([t for t, ok in eos if ok == "ok"]), med(per))
        ctx.p(f"PRESC {tag} TA ticks_med={med(ta)} n={len(ta)} | EOS ticks={','.join(f'{t}{"" if ok == "ok" else "!"}' for t, ok in eos)}"
              f" | BRDY period_med={med(per)} n={len(per)} first_poll={first}/{len(br)}")
    base = res.get("D6")
    if base:
        for tag in ("D3", "D2", "D6B"):
            if tag not in res:
                continue
            r = [res[tag][k] / base[k] if base[k] and not math.isnan(base[k]) and base[k] > 0 else float("nan")
                 for k in range(3)]
            ctx.p(f"PRESC {tag} ratio_vs_D6 TA={r[0]:.3f} EOS={r[1]:.3f} BRDY={r[2]:.3f} "
                  f"(follows the divider: D3 0.500, D2 0.333; fixed: 1.000)")
    if ctx.x is None:
        return
    # the drums against D6B, the /6 block after every prescaler change (D6 is the first one after the run's start)
    for d, _ in DRUMS:
        base = None
        for tag in ("D6B", "D6", "D3", "D2"):
            sp = ctx.row_span(f"RHY_{d}_{tag}")
            if not sp:
                continue
            cid, t0, t1 = sp
            x = ctx.seg(t0, t1, cid).mean(axis=1)
            e = A.envelope(x, ctx.fs, None, 0.5)
            pk = float(e.max()) if len(e) else 0
            if not pk:
                continue
            on = int(np.flatnonzero(e > pk * 0.1)[0])
            d20 = (int(np.flatnonzero(e > pk * 0.1)[-1]) - on) / ctx.fs
            d30 = (int(np.flatnonzero(e > pk * 0.0316)[-1]) - on) / ctx.fs
            y = x[on:on + int(0.2 * ctx.fs)]
            sp_ = np.abs(np.fft.rfft(y * np.hanning(len(y)), 1 << 18))
            fr = np.fft.rfftfreq(1 << 18, 1 / ctx.fs)
            band = (fr > 30) & (fr < 3000)
            fpk = float(fr[band][np.argmax(sp_[band])])
            if base is None:
                base = (d20, d30)
            ctx.p(f"PRESC RHY_{d}_{tag} dur_20db_ms={1000 * d20:.1f} dur_30db_ms={1000 * d30:.1f} "
                  f"lowpeak_hz={fpk:.0f} peak={A.peak_db(x, 100):.2f} ratio_vs_D6B={d20 / base[0]:.3f},"
                  f"{d30 / base[1]:.3f} (follows the divider: D3 0.500, D2 0.333)")
    for kind, f0 in (("FM", L.fm_hz(1040, 4)), ("SSG", L.SSG_HZ / 16 / 284)):
        for tag, _ in DIVS:
            x = ctx.row_seg(f"{kind}_{tag}", settle_ms=100, trim_ms=50)
            if x is None or len(x) < 4096:
                continue
            f, lv = A.tone(x.mean(axis=1), ctx.fs, None, 100, 8000)
            ctx.p(f"PRESC {kind}_{tag} f={f:.2f} ratio={f / f0:.3f} dbfs={lv:.2f}")
