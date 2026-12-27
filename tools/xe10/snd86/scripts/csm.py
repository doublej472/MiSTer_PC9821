"""CSM: the YM2608's CSM mode (0x27 bits 7:6 = 10) on the Xe10 (todo/audio/opna-csm.md).

The die model (YM2608-LLE fmopna_impl.c:962-987, :1523, :1636, :1662) differs from the core in three ways; this
script makes each one audible. Channel 3 is ALG 7 with slot 1 only (TL tl, AR 31, D1R 0, SL 0), every slot's
F-number at 1000.4 Hz (F-number 1182, block 5: 0xA2/A6 and the per-slot 0xA8-AA/AC-AE), pan L+R.

  CNT  Timer A at NA 000 (1024 counts, 18.5 ms at /6) loaded in CSM mode (0x27 <- 85), the first overflow
       polled (status bit 0, its time logged), held to 8.5 periods, stopped (0x27 <- 80, then 30). RR 15, so each
       key-on is a short pulse. The die keys at the load and at each overflow: 9 pulses; the core 8. 3 trials,
       then 3 at NA 200 (512 counts).
  REL  NA 3FF (one count) in CSM for 300 ms (rows REL*_RUN), then stopped with 0x27 <- 80 (CSM kept, *_STOP,
       500 ms), then 0x27 <- 00 (*_NORM, 300 ms), then the key off. With D1R 0 a key that stays on holds the
       tone; the die releases at the stop. Variants: stopped straight to 00 (REL00), NA 3F0 (RELF0).
  TLF  one CSM key at the load (and one at the overflow) with TL 00, 10, 20 and RR 8, against a normal 0x28 key
       on/off with the same TL: the pulse's peak follows TL when TL acts at the output; the die folds TL into
       the envelope at a CSM key-on and takes TL as 0 at the output.
"""
import snd86lib as L

ROW = "CSM"
TITLE = "CSM mode: the key-on at the timer load, the release after a stop at NA 3FF, the TL fold"
RECORD = True
MIN_ATT = 4
SECONDS = 40
FN, BLK = 1182, 5


def ch3_voice(s, tl, rr):
    s.fm_voice(2, FN, BLK, tl=(tl, 0x7F, 0x7F, 0x7F), rr=rr)
    for hi, lo in ((0xAC, 0xA8), (0xAD, 0xA9), (0xAE, 0xAA)):
        s.opn(hi, (BLK << 3) | (FN >> 8))
        s.opn(lo, FN & 0xFF)


def timer_a(s, na):
    s.opn(0x27, 0x30)
    s.opn(0x24, na >> 2)
    s.opn(0x25, na & 3)


def build():
    s = L.Script(TITLE)
    s.silence()
    s.op("onto", "cont")
    for na, tag in ((0x000, "000"), (0x200, "200")):
        period_us = (1024 - na) * 144 / 7.9872  # one count is one FM sample at /6, 18.03 us
        for k in range(3):
            nm = f"CNT{tag}_{k}"
            s.case(nm)
            ch3_voice(s, 0x00, 15)
            timer_a(s, na)
            s.row(nm)
            s.delay(50000)
            s.op("anchor")
            s.note("load")
            s.opn(0x27, 0x85)
            s.wait(0x188, 0x01, 0x01, 50000, "OVF1")
            s.op("at", int(period_us * 8.5))
            s.opn(0x27, 0x80)
            s.note("stop")
            s.opn(0x27, 0x30)
            s.delay(100000)
            s.endrow(nm)
            s.keyoff(2)
    for na, stop, tag in ((0x3FF, 0x80, "REL"), (0x3FF, 0x00, "REL00"), (0x3F0, 0x80, "RELF0")):
        s.case(tag)
        ch3_voice(s, 0x00, 15)
        timer_a(s, na)
        s.opn(0x27, 0x85)
        s.hold_row(f"{tag}_RUN", 300)
        s.opn(0x27, stop)
        s.hold_row(f"{tag}_STOP", 500)
        s.opn(0x27, 0x00)
        s.hold_row(f"{tag}_NORM", 300)
        s.keyoff(2)
        s.opn(0x27, 0x30)
        s.delay(200000)
    for tl in (0x00, 0x10, 0x20):
        nm = f"TLF{tl:02X}"
        s.case(nm)
        ch3_voice(s, tl, 8)
        timer_a(s, 0x000)
        s.row(nm + "_CSM")
        s.delay(50000)
        s.note("load")
        s.opn(0x27, 0x85)
        s.wait(0x188, 0x01, 0x01, 50000, "OVF1")
        s.opn(0x27, 0x80)
        s.opn(0x27, 0x30)
        s.delay(400000)
        s.endrow(nm + "_CSM")
        s.keyoff(2)
        s.delay(100000)
        s.row(nm + "_KEY")
        s.delay(50000)
        s.note("key")
        s.opn(0x28, 0x12)
        s.delay(2000)
        s.opn(0x28, 0x02)
        s.delay(400000)
        s.endrow(nm + "_KEY")
    s.opn(0x27, 0x30)
    return s


def pulses(ctx, x, min_gap_s=0.004, rel_db=-30):
    """onsets (s from the segment start) and peaks (dBFS) of the tone pulses in a segment"""
    import numpy as np
    import snd86_audio as A
    e = A.envelope(x, ctx.fs, L.fm_hz(FN, BLK), ms=1.0)
    if not len(e) or e.max() <= 0:
        return [], []
    thr = e.max() * 10 ** (rel_db / 20)
    on, pk = [], []
    for a, b in A.runs(e > thr):
        if on and (a / ctx.fs - on[-1]) < min_gap_s:
            continue
        on.append(a / ctx.fs)
        pk.append(20 * np.log10(max(float(e[a:b].max()), 1e-12)))
    return on, pk


def analyse(ctx):
    import snd86_audio as A
    for c, nm, _ in ctx.cases:
        for e in ctx.case_events(c, "wait"):
            ctx.p(f"CSM {nm} {e.rest}")
    if ctx.x is None:
        return
    for nm, cid, t0, t1 in ctx.rows:
        x = ctx.seg(t0, t1, cid).mean(axis=1)
        if nm.startswith("CNT"):
            ev = [e for e in ctx.events("note", t0, t1) if e.rest in ("load", "stop")]
            ld = next((e.t for e in ev if e.rest == "load"), None)
            st = next((e.t for e in ev if e.rest == "stop"), None)
            on, pk = pulses(ctx, x)
            rel = [round((o - (ctx.rec(ld, cid) - ctx.rec(t0, cid))) * 1000, 1) for o in on] if ld else []
            n_in = sum(1 for o in on if ld and st and ctx.rec(ld, cid) - 0.002 <= ctx.rec(t0, cid) + o
                       <= ctx.rec(st, cid) + 0.002)
            ctx.p(f"CSM {nm} pulses={n_in} (die 9, core 8) onsets_ms_from_load={','.join(map(str, rel))}")
        elif nm.startswith("REL"):
            f, lv = A.tone(x, ctx.fs, L.fm_hz(FN, BLK))
            ctx.p(f"CSM {nm} tone_dbfs={lv:.2f} (a held key: the level of _RUN; released: the floor)")
        elif nm.startswith("TLF"):
            on, pk = pulses(ctx, x, rel_db=-40)
            ctx.p(f"CSM {nm} pulses={len(on)} peaks_dbfs={','.join(f'{p:.2f}' for p in pk)}")
