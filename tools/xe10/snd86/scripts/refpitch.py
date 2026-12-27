"""REFPITCH: reference frequencies. The FM from known F-numbers (f = fnum * 2^(block-1) * 7987200 / 144 / 2^20,
YM2608 Application Manual), the SSG from a known tone period (f = 7987200 / 4 / 16 / TP), and the PCM at a known
rate index, each 2 s after its own marker.

The PCM runs on the -86's PCM clock, the FM and SSG on the YM2608's 7.9872 MHz crystal, the recording on the
scaler's clock: the analysis reports each tone against its nominal frequency and against the PCM, so the clocks'
ratio comes out whatever the recording's clock is.
"""
import snd86lib as L

ROW = "REFPITCH"
TITLE = "reference frequencies: FM from known F-numbers, SSG from a known TP, PCM at known rates"
RECORD = True
MIN_ATT = 4
SECONDS = 25
FM_ROWS = ((1040, 4), (1182, 5), (618, 6))
SSG_ROWS = (284, 125)
PCM_ROWS = ((1000.0, 0), (1000.0, 2), (441.0, 7))


def nominal(name):
    k, a, b = name.split("_")
    if k == "FM":
        return L.fm_hz(int(a), int(b))
    if k == "SSG":
        return L.SSG_HZ / 16 / int(a)
    return float(a)


def build():
    s = L.Script(TITLE)
    s.silence()
    for fn, blk in FM_ROWS:
        name = f"FM_{fn}_{blk}"
        s.case(name)
        s.fm_voice(0, fn, blk, tl=(0x10, 0x7F, 0x7F, 0x7F))
        s.key(0, 0x1)
        s.delay(20000)
        s.hold_row(name, 2000)
        s.keyoff(0)
        s.delay(100000)
    for tp in SSG_ROWS:
        name = f"SSG_{tp}_0"
        s.case(name)
        s.ssg_tone(0, tp, 12)
        s.ssg_mix(0x01)
        s.hold_row(name, 2000)
        s.ssg_off()
        s.delay(100000)
    for hz, rate in PCM_ROWS:
        name = f"PCM_{hz:g}_{rate}"
        s.case(name)
        s.pcm_row(name, hz, -12, 2000, L.F16ST, rate, 4)
    return s


def analyse(ctx):
    import snd86_audio as A
    if ctx.x is None:
        return
    meas = {}
    for nm, cid, t0, t1 in ctx.rows:
        x = ctx.row_seg(nm, settle_ms=200, trim_ms=100)
        if x is None or len(x) < 8192:
            continue
        f0 = nominal(nm)
        m = x.mean(axis=1)
        f1, lv = A.tone(m, ctx.fs, f0)
        f = A.freq_precise(m, ctx.fs, f1)
        meas[nm] = f
        ctx.p(f"REFPITCH {nm} nominal={f0:.4f} meas={f:.4f} ppm={(f / f0 - 1) * 1e6:+.0f} dbfs={lv:.2f}")
    pcm = [meas[k] / nominal(k) for k in meas if k.startswith("PCM_")]
    opn = [meas[k] / nominal(k) for k in meas if not k.startswith("PCM_")]
    if pcm and opn:
        r = (sum(opn) / len(opn)) / (sum(pcm) / len(pcm))
        ctx.p(f"REFPITCH CLOCKS ym2608_vs_pcm_ppm={(r - 1) * 1e6:+.0f} (the YM2608 crystal against the PCM clock, "
              f"independent of the recording's clock)")
