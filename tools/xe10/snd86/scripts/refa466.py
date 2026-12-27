"""REFA466: the 0xA466 volume steps on the capture path. Select 101 (bits 7:5) attenuates the PCM, select 000
the YM2608, FM and SSG alike (docs/probes/PCMVOL-steps-XE10.txt, PCMVOL2-steps-XE10-B1.txt; the core's att and
att_opna). Low levels throughout, so no step can reach the path's clip.

Rows, 1 s each after a marker: the PCM, 1000 Hz at -12 dBFS, at 0xA466 = A0..AF; FM channel 1 (440.1 Hz, slot 1
at TL 0) at 0xA466 = 00..0F; the SSG A at volume 15 (TP 284) at 0xA466 = 00, 04, 08, 0C. 0xA466 = 00 and A0 at
the end (the cleanup's values).
"""
import snd86lib as L

ROW = "REFA466"
TITLE = "0xA466 volume steps: select 101 (PCM) A0..AF, select 000 (YM2608) 00..0F on FM and SSG"
RECORD = True
MIN_ATT = 0
SECONDS = 60


def build():
    s = L.Script(TITLE)
    s.silence()
    for att in range(16):
        s.case(f"PCM_A{att:X}")
        s.pcm_row(f"PCM_A{att:X}", 1000, -12, 1000, L.F16ST, 0, att)
    s.fm_voice(0, 1040, 4)
    for att in range(16):
        s.case(f"FM_0{att:X}")
        s.out(0xA466, att)
        s.key(0, 0x1)
        s.delay(20000)
        s.hold_row(f"FM_0{att:X}", 1000)
        s.keyoff(0)
        s.delay(50000)
    s.out(0xA466, 0x00)
    for att in (0, 4, 8, 12):
        s.case(f"SSG_0{att:X}")
        s.out(0xA466, att)
        s.ssg_tone(0, 284, 15)
        s.ssg_mix(0x01)
        s.hold_row(f"SSG_0{att:X}", 1000)
        s.ssg_off()
    s.out(0xA466, 0x00)
    return s


def analyse(ctx):
    if ctx.x is None:
        return
    for kind, f0, rng in (("PCM_A", 1000.0, range(16)), ("FM_0", L.fm_hz(1040, 4), range(16)),
                          ("SSG_0", L.SSG_HZ / 16 / 284, (0, 4, 8, 12))):
        base, prev = None, None
        for att in rng:
            r = ctx.level_row(f"{kind}{att:X}", f0)
            if not r:
                continue
            lv = (r["L"] + r["R"]) / 2
            base = lv if base is None else base
            ctx.p(f"REFA466 {kind}{att:X} dbfs={lv:.2f} re_0={lv - base:+.2f}"
                  + ("" if prev is None else f" step={lv - prev:+.2f}") + f" rails={r['rails']}")
            prev = lv
