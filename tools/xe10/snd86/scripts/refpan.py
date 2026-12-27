"""REFPAN: which recorded channel each pan setting reaches, and how far the other one is down.

Rows, 1.2 s each after a marker: FM channel 1 (440.1 Hz, TL 0) with 0xB4 = 80, 40, C0, 00 (bits 7:6, YM2608
Application Manual: 7 left, 6 right); the BD drum with 0x18 = 9F, 5F, DF; the ADPCM-B (the REFLEVEL square)
with 0x101 = 80, 40, C0; the PCM (1000 Hz, -12 dBFS, A0) as 0xA46A = A0 (left only), 90 (right only), B0
(both) (NP2kai cbus/pcm86io.c pcm86bits; the core's frame_l/frame_r). The SSG has no pan. The -86's FM pan
wiring against the Speak Board's is noted in docs/dev/pc9821-port-status.md ("The Speak Board").
"""
import snd86lib as L

ROW = "REFPAN"
TITLE = "pan: FM 0xB4, rhythm 0x18, ADPCM-B 0x101 bits 7:6 and the PCM's 0xA46A channels, by recorded channel"
RECORD = True
MIN_ATT = 0
SECONDS = 30


def build():
    s = L.Script(TITLE)
    s.silence()
    for pan in (0x80, 0x40, 0xC0, 0x00):
        nm = f"FM_{pan:02X}"
        s.case(nm)
        s.fm_voice(0, 1040, 4, pan=pan)
        s.key(0, 0x1)
        s.delay(20000)
        s.hold_row(nm, 1200)
        s.keyoff(0)
        s.delay(100000)
    for pan in (0x80, 0x40, 0xC0):
        nm = f"BD_{pan:02X}"
        s.case(nm)
        s.row(nm)
        s.rhythm("BD", pan=pan)
        s.delay(800000)
        s.endrow(nm)
        s.rhythm_dump()
    for pan in (0x80, 0x40, 0xC0):
        nm = f"ADPB_{pan:02X}"
        s.case(nm)
        s.adpb_setup(level=0x80, pan=pan)
        s.op("adpsrc", 24000, *(["0x77"] * 4 + ["0xFF"] * 4))
        s.adpb_start()
        s.op("adpfeed", 150000)
        s.row(nm)
        s.op("adpfeed", 1000000)
        s.endrow(nm)
        s.adpb_stop()
        s.op("adpsrc", 0, "0x00")
    for fmt in (L.F16L, L.F16R, L.F16ST):
        nm = f"PCM_{fmt:02X}"
        s.case(nm)
        s.pcm_row(nm, 1000, -12, 1200, fmt, 0, 0)
    return s


def analyse(ctx):
    import snd86_audio as A
    if ctx.x is None:
        return
    for nm, cid, t0, t1 in ctx.rows:
        # a drum is over in tens of ms: its row is read from the key-on
        x = ctx.seg(t0, t0 + 300000, cid) if nm.startswith("BD") else ctx.seg(t0 + 100000, t1 - 50000, cid)
        if len(x) < 2048:
            continue
        if nm.startswith("FM"):
            lv = [A.tone(x[:, c], ctx.fs, L.fm_hz(1040, 4))[1] for c in (0, 1)]
        elif nm.startswith("PCM"):
            lv = [A.tone(x[:, c], ctx.fs, 1000.0)[1] for c in (0, 1)]
        elif nm.startswith("ADPB"):
            lv = [A.tone(x[:, c], ctx.fs, 13866.67 / 16)[1] for c in (0, 1)]
        else:
            lv = [A.dbfs(x[:, c] - x[:, c].mean()) for c in (0, 1)]
        side = "L" if lv[0] > lv[1] + 20 else "R" if lv[1] > lv[0] + 20 else "LR" if abs(lv[0] - lv[1]) < 3 else "?"
        if max(lv) < -70:
            side = "none"
        ctx.p(f"REFPAN {nm} L={lv[0]:.2f} R={lv[1]:.2f} L-R={lv[0] - lv[1]:+.2f} heard={side}")
