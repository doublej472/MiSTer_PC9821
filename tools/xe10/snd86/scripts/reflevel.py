"""REFLEVEL: the level ratios of the -86's sources on the capture path, each against the FM reference REF (one FM
channel, ALG 7, slot 1 at TL 0, 440.1 Hz: the XAUD BREF, docs/probes/XAUD-XE10-decode.txt) taken between them.

Rows, 1.5 s each after a marker: REF; SSG A at volume 15 (TP 284); each drum alone at total level 3F and its
level 1F (BD SD TOP HH TOM RIM: the drums are measured by their peak and their energy over the row); the PCM, a
1000 Hz sine at -12 dBFS at A0 (12 dB is added back: the PCM row stays below the path's clip whatever CAL finds);
the ADPCM-B fed by the CPU, a full-scale 866.67 Hz square (nibbles 7 x 8 then F x 8 at delta-N 0x4000: the
decoder sits at its clamp) at level FF. REF again at the end. Known on the line out: the PCM full scale at A0 is
+15.3 dB above REF (XAUD HEADRM ALONE pcm_re_fm=15.30), the SSG at 15 -9.6 dB re its own reference (SSGLAW).
"""
import snd86lib as L

ROW = "REFLEVEL"
TITLE = "level ratios: FM, SSG, the six drums, PCM and ADPCM-B against one FM channel"
RECORD = True
MIN_ATT = 0
SECONDS = 40
DRUMS = ("BD", "SD", "TOP", "HH", "TOM", "RIM")


def ref_row(s, name):
    s.case(name)
    s.fm_voice(0, 1040, 4)
    s.key(0, 0x1)
    s.delay(20000)
    s.hold_row(name, 1500)
    s.keyoff(0)
    s.delay(100000)


def build():
    s = L.Script(TITLE)
    s.silence()
    ref_row(s, "REF1")
    s.case("SSG15")
    s.ssg_tone(0, 284, 15)
    s.ssg_mix(0x01)
    s.hold_row("SSG15", 1500)
    s.ssg_off()
    for d in DRUMS:
        s.case(f"RHY_{d}")
        s.row(f"RHY_{d}")
        s.rhythm(d)
        s.delay(1500000)
        s.endrow(f"RHY_{d}")
        s.rhythm_dump()
    ref_row(s, "REF2")
    s.case("PCM")
    s.pcm_row("PCM", 1000, -12, 1500, L.F16ST, 0, 0)
    s.case("ADPB")
    s.adpb_setup(level=0xFF)
    s.op("adpsrc", 24000, *(["0x77"] * 4 + ["0xFF"] * 4))
    s.adpb_start()
    s.op("adpfeed", 200000)
    s.row("ADPB")
    s.op("adpfeed", 1700000)
    s.endrow("ADPB")
    s.adpb_stop()
    s.op("adpsrc", 0, "0x00")
    ref_row(s, "REF3")
    return s


def analyse(ctx):
    import snd86_audio as A
    if ctx.x is None:
        return
    refs = []
    for nm in ("REF1", "REF2", "REF3"):
        r = ctx.level_row(nm, L.fm_hz(1040, 4))
        if r:
            refs.append((r["L"] + r["R"]) / 2)
            ctx.p(f"REFLEVEL {nm} L={r['L']:.2f} R={r['R']:.2f} peak={r['peak']:.2f}")
    if not refs:
        return
    ref = sum(refs) / len(refs)
    ctx.p(f"REFLEVEL REF mean={ref:.2f} spread={max(refs) - min(refs):.2f}")
    r = ctx.level_row("SSG15", L.SSG_HZ / 16 / 284)
    if r:
        ctx.p(f"REFLEVEL SSG15 fund_L={r['L']:.2f} fund_R={r['R']:.2f} re_ref={(r['L'] + r['R']) / 2 - ref:+.2f} "
              f"peak={r['peak']:.2f}")
    for d in DRUMS:
        sp = ctx.row_span(f"RHY_{d}")
        if not sp:
            continue
        cid, t0, t1 = sp
        x = ctx.seg(t0, t1, cid)
        m = x.mean(axis=1)
        e = A.envelope(m, ctx.fs, None, 2.0)
        pk = float(e.max())
        on = A.runs(e > pk * 0.01)
        dur = (on[-1][1] - on[0][0]) / ctx.fs if on else 0
        ctx.p(f"REFLEVEL RHY_{d} peak={A.peak_db(x, 100):.2f} peak_re_ref={A.peak_db(x, 100) - ref:+.2f} "
              f"energy_db={10 * __import__('math').log10(max(float((m ** 2).sum()) / ctx.fs, 1e-20)):.2f} "
              f"dur_40db_s={dur:.3f} L_R_db={A.dbfs(x[:, 0]) - A.dbfs(x[:, 1]):+.2f}")
    r = ctx.level_row("PCM", 1000.0)
    if r:
        ctx.p(f"REFLEVEL PCM_m12 L={r['L']:.2f} R={r['R']:.2f} fs_re_ref={(r['L'] + r['R']) / 2 + 12 - ref:+.2f} "
              f"(line out: +15.30)")
    sp = ctx.row_span("ADPB")
    if sp:
        cid, t0, t1 = sp
        x = ctx.seg(t0 + 100000, t1 - 50000, cid)
        if len(x) > 4096:
            f, lv = A.tone(x.mean(axis=1), ctx.fs, 13866.67 / 16)
            ctx.p(f"REFLEVEL ADPB f={f:.2f} fund={lv:.2f} re_ref={lv - ref:+.2f} peak={A.peak_db(x):.2f} "
                  f"rails={ctx.rails(t0 + 100000, t1 - 50000, cid)}")
