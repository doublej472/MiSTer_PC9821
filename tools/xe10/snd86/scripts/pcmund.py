"""PCMUND: which 0xA46A bits a write during playback takes (none, on the Xe10: tb_pc9821_pcm86 holds the rows).

Known: 31 written over B0 while playing reads back B0 with no step in the sound (docs/probes/XUNI-XE10-PSTOP.TXT,
PDCMU): the mute bit is not taken then. Unmeasured: the format bits 6:4 and bits 2:1.

Each case plays a 1000 Hz sine at -12 dBFS in the case's first format at rate 2, 0xA466 A4, for 2.0 s, the feed
generating that first format throughout. At 0.8 s it writes the new value and reads 0xA46A back at once and 10,
100 ms later; at 1.4 s it writes the first value back and reads again. If the board takes the new format, the
recording changes at 0.8 s: one channel stops (A0, 90), the pitch halves (A0, 90: two bytes a frame from a
four-byte stream), or the samples garble (F0, 8-bit). Cases (first -> new): B0->31 (the known row), B0->A0,
B0->90, B0->F0, B0->B6 (bits 2:1), B0->B1 (the mute bit with bit 7), A0->B0; and B0->A0 written while stopped,
then played (the control: a write while stopped is taken).
"""
import snd86lib as L

ROW = "PCMUND"
TITLE = "0xA46A writes during playback: the format bits 6:4, bits 2:1 and the mute bit, read back and heard"
RECORD = True
MIN_ATT = 4
SECONDS = 40
CASES = ((0xB0, 0x31), (0xB0, 0xA0), (0xB0, 0x90), (0xB0, 0xF0), (0xB0, 0xB6), (0xB0, 0xB1), (0xA0, 0xB0))
RATE = 2


def readback(s):
    s.inp(0xA46A)
    s.delay(10000)
    s.inp(0xA46A)
    s.delay(90000)
    s.inp(0xA46A)


def build():
    s = L.Script(TITLE)
    s.silence()
    for first, new in CASES:
        nm = f"U_{first:02X}_{new:02X}"
        s.case(nm)
        s.pcm_setup(first, RATE, 4)
        s.inp(0xA46A)
        s.pcm_sine(1000, -12, 2000, first, RATE)
        s.op("pcmfill")
        s.row(nm + "_A")
        s.op("anchor")
        s.pcm_start(RATE)
        s.op("at", 800000)
        s.endrow(nm + "_A")
        s.note("write")
        s.out(0xA46A, new)
        s.row(nm + "_B")
        readback(s)
        s.op("at", 1400000)
        s.endrow(nm + "_B")
        s.note("back")
        s.out(0xA46A, first)
        s.row(nm + "_C")
        readback(s)
        s.op("pcmdrain", 3000000)
        s.endrow(nm + "_C")
        s.pcm_stop(RATE)
        s.op("pcmsrc", "none")
    s.case("STOPPED_B0_A0")
    s.pcm_setup(0xB0, RATE, 4)
    s.out(0xA46A, 0xA0)
    s.inp(0xA46A)
    s.pcm_sine(1000, -12, 1000, 0xB0, RATE)
    s.op("pcmfill")
    s.row("STOPPED_B0_A0_B")
    s.pcm_start(RATE)
    s.op("pcmdrain", 4000000)
    s.endrow("STOPPED_B0_A0_B")
    s.pcm_stop(RATE)
    s.op("pcmsrc", "none")
    return s


def analyse(ctx):
    import snd86_audio as A
    for cid, name, _ in ctx.cases:
        rb = [e.rest.split()[1][1:] for e in ctx.case_events(cid, "in")]
        ctx.p(f"PCMUND {name} a46a_readback={','.join(rb)}")
    if ctx.x is None:
        return
    for cid, name, _ in ctx.cases:
        parts = []
        for ph in ("A", "B", "C"):
            sp = ctx.row_span(f"{name}_{ph}")
            if not sp:
                continue
            c, t0, t1 = sp
            x = ctx.seg(t0 + 100000, t1 - 30000, c)
            if len(x) < 2048:
                continue
            fl, ll = A.tone(x[:, 0], ctx.fs, None, 200, 4000)
            fr, lr = A.tone(x[:, 1], ctx.fs, None, 200, 4000)
            parts.append(f"{ph}: L {fl:.0f}Hz {ll:.1f} R {fr:.0f}Hz {lr:.1f}")
        ctx.p(f"PCMUND {name} " + " | ".join(parts))
