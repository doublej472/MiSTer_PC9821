"""CAL: where the capture path (the HDMI scaler's audio ADC) clips, against the -86's own levels. Runs first of
the recorded scripts: todo/audio/pcm86-headroom.md is meaningful only below that point.

Rows (each after a marker; 0xA466 is the PCM's select 101, docs/dev/pc9821-port-status.md):
  FLOOR    2 s, every source off: the path's noise floor.
  PA15-PA0 the PCM, a 1000 Hz sine at full scale (16-bit stereo, rate index 0), 0xA466 = AF rising to A0, 1 s
           each: the attenuation steps and, at the louder steps, the first one whose peaks reach the capture's
           rails or whose third harmonic rises (the ADC's clip).
  PD-24..PD0  0xA466 = A0, the sine at -24, -18, -12, -9, -6, -4, -3, -2, -1, 0 dBFS: the path's linearity
           against the PCM's own digital level.
  H*       the XAUD HEADRM stimuli (docs/probes/XAUD-XE10-decode.txt, HEADRM; tools/hwprobe/xe10t/sec_audl.inc):
           six FM channels alike (ALG 7, slot 1 at TL 0, 440.1 Hz, keyed back to back), SSG A (TP 350, volume 15),
           the PCM 689.06 Hz (44100/64) full scale at A0. Rows HREF (one FM channel), HS, HP, HF6, HPF1, HPF2,
           HPF4, HPF6, HPF6S. On the board's line out every one is linear up to HPF6S, +6.37 dB above HP; a row
           that compresses here is compressed by the capture path.
  AGC      3 s silence, then HP's PCM for 3 s at A0, then at -20 dBFS for 2 s: a level that creeps shows an AGC.
"""
import snd86lib as L

ROW = "CAL"
TITLE = "capture-path calibration: PCM full scale at 0xA466 AF..A0, digital steps, the HEADRM sums"
RECORD = True
MIN_ATT = 0
SECONDS = 75
PF = 44100 / 64            # the HEADRM PCM tone
SSG_TP = 350


def headrm_voices(s):
    for c in range(6):
        s.fm_voice(c, 1040, 4)
    s.ssg_tone(0, SSG_TP, 0)
    s.ssg_mix(0x01)


def headrm_rows(s, prefix="H"):
    """the HEADRM rows; returns the row names with their components ('p', 'f<n>', 's')"""
    rows = [("REF", 1, False, False), ("S", 0, True, False), ("P", 0, False, True), ("F6", 6, False, False),
            ("PF1", 1, False, True), ("PF2", 2, False, True), ("PF4", 4, False, True), ("PF6", 6, False, True),
            ("PF6S", 6, True, True)]
    for tag, nf, ssg, pcm in rows:
        name = prefix + tag
        s.case(name)

        def on(nf=nf, ssg=ssg):
            s.keys(range(nf), 0x1)
            if ssg:
                s.opn(0x08, 15)

        def off():
            s.fm_off()
            s.opn(0x08, 0)
        if pcm:
            s.pcm_row(name, PF, 0, 2000, L.F16ST, 0, 0, before=on, after=off)
        else:
            on()
            s.delay(20000)
            s.hold_row(name, 2000)
            off()
        s.delay(100000)
    return rows


def build():
    s = L.Script(TITLE)
    s.silence()
    s.case("FLOOR")
    s.hold_row("FLOOR", 2000)
    for att in range(15, -1, -1):
        s.case(f"PA{att}")
        s.pcm_row(f"PA{att}", 1000, 0, 1000, L.F16ST, 0, att)
    for d in (-24, -18, -12, -9, -6, -4, -3, -2, -1, 0):
        s.case(f"PD{d}")
        s.pcm_row(f"PD{d}", 1000, d, 1000, L.F16ST, 0, 0)
    headrm_voices(s)
    headrm_rows(s)
    s.case("AGC")
    s.hold_row("AGCSIL", 3000)
    s.pcm_row("AGCHI", PF, 0, 3000, L.F16ST, 0, 0)
    s.pcm_row("AGCLO", PF, -20, 2000, L.F16ST, 0, 0)
    s.silence()
    return s


def tones(ctx):
    """the measured frequencies of the HEADRM components, from their solo rows"""
    import snd86_audio as A
    f = {}
    for row, f0 in (("HREF", L.fm_hz(1040, 4)), ("HP", PF), ("HS", L.SSG_HZ / 16 / SSG_TP)):
        x = ctx.row_seg(row)
        f[row] = A.freq_precise(x.mean(axis=1), ctx.fs, f0) if x is not None and len(x) > 4096 else f0
    return f


def sum_rows(ctx, prefix, rows, extra=()):
    """each sum row: its peak against the linear model of its components (ctx rows prefix+tag)"""
    import snd86_audio as A
    f = tones(ctx) if prefix == "H" else None
    fm, fp, fsg = f["HREF"], f["HP"], f["HS"]
    p_pk = None
    for tag, nf, ssg, pcm in list(rows) + list(extra):
        x = ctx.row_seg(prefix + tag)
        if x is None or len(x) < 4096:
            continue
        comps = ([(fp, 3)] if pcm else []) + ([(fm, 3)] if nf else []) + ([(fsg, 15)] if ssg else [])
        out = []
        for c in (0, 1):
            pk, mp, res, amps = A.compression(x[:, c], ctx.fs, comps)
            out.append((pk, mp, res))
        pk = max(o[0] for o in out)
        if tag == "P":
            p_pk = pk
        cid, t0, t1 = ctx.row_span(prefix + tag)
        rails = ctx.rails(t0 + 150000, t1 - 50000, cid)
        ctx.p(f"{ctx.head['row']} {prefix}{tag} peak_dbfs={pk:.2f} model_dbfs={max(o[1] for o in out):.2f} "
              f"comp_db={max(o[0] - o[1] for o in out):+.2f} resid_db={max(o[2] for o in out):.1f} rails={rails}"
              + (f" re_p={pk - p_pk:+.2f}" if p_pk is not None else ""))


def analyse(ctx):
    import snd86_audio as A
    if ctx.x is None:
        return
    r = ctx.level_row("FLOOR")
    if r:
        ctx.p(f"CAL FLOOR L={r['L']:.2f} R={r['R']:.2f} peak={r['peak']:.2f}")
    prev, ref = None, None
    clip_att = None
    for att in range(15, -1, -1):
        x = ctx.row_seg(f"PA{att}")
        if x is None or len(x) < 4096:
            continue
        m = x.mean(axis=1)
        f, lv = A.tone(m, ctx.fs, 1000.0)
        h = A.harmonics(m, ctx.fs, f, 5)
        cid, t0, t1 = ctx.row_span(f"PA{att}")
        rails = ctx.rails(t0 + 150000, t1 - 50000, cid)
        pk = A.peak_db(x)
        step = "" if prev is None or prev < -90 or lv < -90 else f" step={lv - prev:+.2f}"
        thd = max(h[1:]) - h[0]
        ctx.p(f"CAL PA{att} a466=A{att:X} fund_dbfs={lv:.2f} peak_dbfs={pk:.2f} h2={h[1] - h[0]:.1f} "
              f"h3={h[2] - h[0]:.1f} rails={rails}{step}")
        if clip_att is None and lv > -60 and (rails > 0 or thd > -40):
            clip_att = att
        prev = lv
        if att == 0:
            ref = (lv, pk)
    if ref:
        ctx.p(f"CAL CLIP first_clipped_att={'A%X' % clip_att if clip_att is not None else 'none'} "
              f"pcm_fs_A0_peak_dbfs={ref[1]:.2f} headroom_re_p_db={-ref[1]:.2f} (the capture's rails above "
              f"the PCM's full scale at A0)")
    for d in (-24, -18, -12, -9, -6, -4, -3, -2, -1, 0):
        x = ctx.row_seg(f"PD{d}")
        if x is None or len(x) < 4096:
            continue
        m = x.mean(axis=1)
        f, lv = A.tone(m, ctx.fs, 1000.0)
        h = A.harmonics(m, ctx.fs, f, 5)
        ctx.p(f"CAL PD{d} fund_dbfs={lv:.2f} gain_db={lv - d:.2f} h3={h[2] - h[0]:.1f} peak_dbfs={A.peak_db(x):.2f}")
    rows = [("REF", 1, False, False), ("S", 0, True, False), ("P", 0, False, True), ("F6", 6, False, False),
            ("PF1", 1, False, True), ("PF2", 2, False, True), ("PF4", 4, False, True), ("PF6", 6, False, True),
            ("PF6S", 6, True, True)]
    sum_rows(ctx, "H", rows)
    ctx.p("CAL HEADRM board (XAUD-XE10-decode.txt, line out): PF1 +1.37 PF2 +2.55 PF4 +4.53 PF6 +6.13 "
          "PF6S +6.37 dB re P, all linear")
    for name in ("AGCHI",):
        x = ctx.row_seg(name, settle_ms=50, trim_ms=50)
        if x is None:
            continue
        n = int(0.25 * ctx.fs)
        lv = [A.dbfs(x[i:i + n].mean(axis=1)) for i in range(0, len(x) - n, n)]
        ctx.p(f"CAL AGC {name} quarter_s_dbfs=" + ",".join(f"{v:.2f}" for v in lv)
              + f" spread={max(lv) - min(lv):.2f}")
