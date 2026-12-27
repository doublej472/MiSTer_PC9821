"""ONSET: the 86-PCM's start against an FM key-on written with it, at every rate index, and the FIFO drain time at
rate 7 (XUNI's ONSET rows measured rates 0 and 7 only, docs/probes/XUNI-XE10-decode.txt).

  ONSET_Rr  r = 0..7, 8 trials each: FM channel 1 at 2000 Hz (ALG 7, slot 1 at TL 10, AR 31: a key-on sounds at
            once) keyed off; the PCM (B0, 0xA466 A4) prefilled with 300 ms of a 1000 Hz sine at -12 dBFS; after a
            rising edge of 0xA466 bit 0 (the sample clock) and a delay of t/8 of a sample period (trial t), the FM
            key-on (0x188 <- 28, 0x18A <- F0) and at once 0xA468 <- 80|r. The recording gives each tone's onset;
            the PCM's minus the FM's is the row.
  DRAIN7    rate 7, B0: 4096, 8192 and 16384 bytes prefilled, started, 0xA466 bit 6 awaited: the drain time
            against bytes / (4 x 4134.375).
"""
import snd86lib as L

ROW = "ONSET"
TITLE = "86-PCM start against an FM key-on at rates 0-7 (start swept across the sample clock), drain time at rate 7"
RECORD = True
MIN_ATT = 4
SECONDS = 120
FM_HZ, PCM_HZ = 2000, 1000


def build():
    s = L.Script(TITLE)
    s.silence()
    s.op("onto", "cont")
    fn, blk = L.fnum_for(FM_HZ)
    s.fm_voice(0, fn, blk, tl=(0x10, 0x7F, 0x7F, 0x7F))
    for rate in range(8):
        nm = f"ONSET_R{rate}"
        s.case(nm)
        per_us = 1e6 / L.PCM_RATES[rate]
        for t in range(8):
            s.keyoff(0)
            s.pcm_setup(L.F16ST, rate, 4)
            s.pcm_sine(PCM_HZ, -12, 300, L.F16ST, rate)
            s.op("pcmfill")
            s.op("feed", "off")
            s.delay(50000)
            s.op("cli")
            s.wait(0xA466, 0x01, 0x00, 2000, "LOW")
            s.wait(0xA466, 0x01, 0x01, 2000, "RISE")
            d = int(per_us * t / 8)
            if d:
                s.delay(d)
            s.note(f"go {rate} {t}")
            s.key(0, 0x1)
            s.pcm_start(rate)
            s.op("sti")
            s.op("feed", "on")
            s.delay(300000)
            s.keyoff(0)
            s.pcm_stop(rate)
            s.op("pcmsrc", "none")
            s.delay(200000)
    s.case("DRAIN7")
    for n in (4096, 8192, 16384):
        s.pcm_setup(L.F16ST, 7, 4)
        s.op("pcmsrc", "bytes", n, "0x00")
        s.op("pcmfill")
        s.op("pcmsrc", "none")
        s.note(f"drain {n}")
        s.pcm_start(7)
        s.wait(0xA466, 0x40, 0x40, 3000000, f"EMPTY{n}")
        s.pcm_stop(7)
    s.fm_off()
    return s


def analyse(ctx):
    for cid, name, _ in ctx.cases:
        if name == "DRAIN7":
            for e in ctx.case_events(cid, "wait"):
                n = int(e.rest.split()[-1][5:])
                ctx.p(f"ONSET DRAIN7 bytes={n} us={e.kv.get('us')} expect_us={n / (4 * L.PCM_RATES[7]) * 1e6:.0f}")
    if ctx.x is None:
        return
    import numpy as np
    import snd86_audio as A
    for cid, name, _ in ctx.cases:
        if not name.startswith("ONSET_"):
            continue
        out = []
        for e in ctx.case_events(cid, "note"):
            if not e.rest.startswith("go "):
                continue
            x = ctx.seg(e.t - 5000, e.t + 60000, cid).mean(axis=1)
            if len(x) < 512:
                continue
            ons = []
            for f in (FM_HZ, PCM_HZ):
                env = A.envelope(x, ctx.fs, f, 0.5)
                top = float(np.max(env))
                hit = np.flatnonzero(env >= 0.5 * top) if top > 0 else []
                ons.append(1000.0 * hit[0] / ctx.fs - 5.0 if len(hit) else float("nan"))
            out.append(f"{ons[1] - ons[0]:.2f}")
        ctx.p(f"ONSET {name} pcm_minus_fm_ms=" + ",".join(out))
