"""HEADRM: the -86's analog sum above +6.37 dB (todo/audio/pcm86-headroom.md). Meaningful only below the capture
path's clip, which CAL measures: run CAL first and read its `CAL CLIP` and `CAL H*` rows.

The XAUD HEADRM stimuli (scripts/cal.py headrm_rows: six FM channels alike, ALG 7, slot 1 at TL 0, 440.1 Hz,
keyed back to back; SSG A TP 350 at 15; the PCM 689.06 Hz full scale at A0) repeat the known rows P, F6, PF6,
PF6S (+6.37 dB on the line out, linear). Beyond them one source at a time:
  F6Xt / PF6SXt  each FM channel's slot 2 added at TL t (same F-number and MUL, keyed with slot 1, so in phase):
                 the FM sum grows by 20 log10(1 + 10^(-0.75 t / 20)): t = 24, 16, 12, 8, 4, 0 add about 1, 2, 3,
                 4.6, 6.6 and 9.7 dB over F6; the PF6S sums go from about +6.6 to +9.7 dB above P.
  B / PF6SB      the ADPCM-B fed by the CPU, a full-scale 866.67 Hz square (nibbles 7 x 8, F x 8) at level FF,
                 alone and on PF6S; PF6SX0B on the loudest FM sum.
Each row 2 s after its marker. Each X row is also run without the PCM (F6Xt), so the YM2608's own clamp, which acts
before the analog sum, is told apart from the board's. The decode fits each sum row with its components' measured
frequencies and harmonics and compares the measured peak with the linear model's: `comp_db` below 0 is
compression; `rails` counts samples at the capture's full scale (the capture path, not the board).
"""
import snd86lib as L
import importlib.util
import os

_spec = importlib.util.spec_from_file_location("cal", os.path.join(os.path.dirname(os.path.abspath(__file__)), "cal.py"))
cal = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cal)

ROW = "HEADRM"
TITLE = "the -86 analog sum beyond PF6S: FM slot 2 added in steps, the ADPCM-B square, against the linear model"
RECORD = True
MIN_ATT = 0
SECONDS = 90
XT = (24, 16, 12, 8, 4, 0)


def voices(s, t2):
    for c in range(6):
        s.fm_voice(c, 1040, 4, tl=(0, t2, 0x7F, 0x7F))


def build():
    s = L.Script(TITLE)
    s.silence()
    cal.headrm_voices(s)
    base = [("REF", 1, False, False), ("S", 0, True, False), ("P", 0, False, True), ("F6", 6, False, False),
            ("PF6", 6, False, True), ("PF6S", 6, True, True)]
    for tag, nf, ssg, pcm in base:
        _row(s, tag, nf, ssg, pcm, slots=0x1)
    for t in XT:
        voices(s, t)
        _row(s, f"F6X{t}", 6, False, False, slots=0x3)
        _row(s, f"PF6SX{t}", 6, True, True, slots=0x3)
    voices(s, 0x7F)
    _row(s, "B", 0, False, False, adpb=True)
    _row(s, "PF6SB", 6, True, True, adpb=True)
    voices(s, 0)
    _row(s, "PF6SX0B", 6, True, True, slots=0x3, adpb=True)
    s.silence()
    return s


def _row(s, tag, nf, ssg, pcm, slots=0x1, adpb=False):
    name = "H" + tag
    s.case(name)

    def on():
        s.keys(range(nf), slots)
        if ssg:
            s.opn(0x08, 15)
        if adpb:
            s.adpb_setup(level=0xFF)
            s.op("adpsrc", 40000, *(["0x77"] * 4 + ["0xFF"] * 4))
            s.adpb_start()
            s.op("adpfeed", 100000)

    def off():
        s.fm_off()
        s.opn(0x08, 0)
        if adpb:
            s.adpb_stop()
            s.op("adpsrc", 0, "0x00")
    if pcm:
        s.pcm_row(name, cal.PF, 0, 2000, L.F16ST, 0, 0, before=on, after=off)
    else:
        on()
        s.delay(20000)
        s.hold_row(name, 2000)
        off()
    s.delay(100000)


def analyse(ctx):
    if ctx.x is None:
        return
    import math
    rows = [("REF", 1, False, False), ("S", 0, True, False), ("P", 0, False, True), ("F6", 6, False, False),
            ("PF6", 6, False, True), ("PF6S", 6, True, True)]
    for t in XT:
        rows += [(f"F6X{t}", 6, False, False), (f"PF6SX{t}", 6, True, True)]
    cal.sum_rows(ctx, "H", rows)
    for t in XT:
        g = 20 * math.log10(1 + 10 ** (-0.75 * t / 20))
        ctx.p(f"HEADRM X{t} fm_gain_pred_db={g:+.2f}")
    import snd86_audio as A
    f = cal.tones(ctx)
    fb = 13866.67 / 16
    xb = ctx.row_seg("HB")
    if xb is not None and len(xb) > 4096:
        fb = A.freq_precise(xb.mean(axis=1), ctx.fs, fb)
    for tag, comps in (("B", [(fb, 15)]),
                       ("PF6SB", [(f["HP"], 3), (f["HREF"], 3), (f["HS"], 15), (fb, 15)]),
                       ("PF6SX0B", [(f["HP"], 3), (f["HREF"], 3), (f["HS"], 15), (fb, 15)])):
        x = ctx.row_seg("H" + tag)
        if x is None or len(x) < 4096:
            continue
        out = [A.compression(x[:, c], ctx.fs, comps) for c in (0, 1)]
        cid, t0, t1 = ctx.row_span("H" + tag)
        ctx.p(f"HEADRM H{tag} peak_dbfs={max(o[0] for o in out):.2f} model_dbfs={max(o[1] for o in out):.2f} "
              f"comp_db={max(o[0] - o[1] for o in out):+.2f} resid_db={max(o[2] for o in out):.1f} "
              f"rails={ctx.rails(t0 + 150000, t1 - 50000, cid)}")
