"""snd86lib - build snd86 scripts for the PC-9801-86 in the reference Xe10 (imported, not run).

A script module in tools/xe10/snd86/scripts/ defines ROW (the probe name, LNX-XE10-SND-<ROW>.TXT), TITLE, RECORD
(the run needs the line-out recording), FIRST (snd86 -f: the YM2608 untouched before the script), MIN_ATT (the
snd86 -a cap), SECONDS (an estimate of the run time), build() -> Script and analyse(ctx) -> [lines] (ctx is
snd86_audio.Context).

Register facts: YM2608 Application Manual; the -86's ports: NP2kai cbus/pcm86io.c, docs/dev/pc9821-port-status.md.
"""

import math

FM_HZ = 7987200 / 144.0          # the FM sample rate at /6, 55466.67 Hz
SSG_HZ = 7987200 / 4.0           # the SSG clock at /6 (tone f = SSG_HZ / 16 / TP)
PCM_RATES = (44100.0, 33075.0, 22050.0, 16537.5, 11025.0, 8268.75, 5512.5, 4134.375)
FMT_BPF = {0: 2, 1: 2, 2: 2, 3: 4, 4: 1, 5: 1, 6: 1, 7: 2}

# 0xA46A formats: bit 6 8-bit, bit 5 left, bit 4 right (NP2kai pcm86io.c pcm86bits; the core's frame_l/frame_r)
F16ST, F16L, F16R, F8ST, F8L, F8R = 0xB0, 0xA0, 0x90, 0xF0, 0xE0, 0xD0

RHY = {"BD": 0x01, "SD": 0x02, "TOP": 0x04, "HH": 0x08, "TOM": 0x10, "RIM": 0x20}
RHY_REG = {"BD": 0x18, "SD": 0x19, "TOP": 0x1A, "HH": 0x1B, "TOM": 0x1C, "RIM": 0x1D}


def fnum_for(hz, block=None):
    """(fnum, block) of an FM tone at /6: f = fnum * 2^(block-1) * FM_HZ / 2^20."""
    for b in ([block] if block is not None else range(8)):
        fn = round(hz * (1 << 20) / (FM_HZ * (1 << b) / 2))
        if fn < 2048:
            return fn, b
    raise ValueError(hz)


def fm_hz(fnum, block, div=6):
    return fnum * (1 << block) / 2 * (7987200 / (24 * div)) / (1 << 20)


class Script:
    def __init__(self, title, record=True):
        self.lines = []
        self.record = record
        self.mark_id = 0
        self.cases = []
        self.op("title", title)
        if record:
            self.op("markcfg", 6, -18)
        self.out(0xA460, 0x01)          # the extension open (restored as found at the end)
        self.opn(0x29, 0x80)            # channels 4-6 on, every interrupt enable clear
        self.opn(0x27, 0x30)

    # ---- the text ----
    def op(self, *args):
        """one script line; ints print in decimal (use h() for hex)"""
        self.lines.append(" ".join(str(a) for a in args))

    def text(self):
        return "\n".join(self.lines) + "\n"

    def note(self, text):
        self.op("note", text)

    def case(self, name):
        """A case: the marker (recorded scripts), then `note case ID NAME`; analyses cut the recording by these."""
        self.mark_id += 1
        cid = self.mark_id
        self.cases.append((cid, name))
        if self.record:
            self.op("mark", cid & 0xFF)
        self.note(f"case {cid} {name}")
        return cid

    def row(self, name):
        self.note(f"row {name}")

    def endrow(self, name):
        self.note(f"end {name}")

    # ---- ports ----
    def out(self, p, v):
        self.op("out", h(p), h(v))

    def inp(self, p):
        self.op("in", h(p))

    def opn(self, r, v):
        self.op("opn", h(r), h(v))

    def opx(self, r, v):
        self.op("opx", h(r), h(v))

    def opnr(self, r):
        self.op("opnr", h(r))

    def opxr(self, r):
        self.op("opxr", h(r))

    def wait(self, port, mask, val, tmo, tag=""):
        self.op("wait", h(port), h(mask), h(val), int(tmo), *([tag] if tag else []))

    def wr(self, ch, r, v):
        """an FM channel register: ch 0-2 in the base bank, 3-5 in the extended bank, r = the channel 0 address"""
        (self.opx if ch >= 3 else self.opn)(r + ch % 3, v)

    def delay(self, us):
        self.op("delay", int(us))

    def busywait(self, tmo=2000, tag="busy"):
        self.wait(0x188, 0x80, 0x00, tmo, tag)

    # ---- FM ----
    SLOT = (0x00, 0x08, 0x04, 0x0C)     # slots 1-4: register offsets

    def fm_voice(self, ch, fnum, block, tl=(0, 0x7F, 0x7F, 0x7F), mul=1, rr=15, ar=31, alg=7, pan=0xC0,
                 fb=0, d1r=0, sl=0):
        """ALG 7 (every slot to the output), each slot at its own TL; AR, D1R 0, SL 0: a held key sustains"""
        for k, off in enumerate(self.SLOT):
            self.wr(ch, 0x30 + off, mul & 15)
            self.wr(ch, 0x40 + off, tl[k])
            self.wr(ch, 0x50 + off, ar & 31)
            self.wr(ch, 0x60 + off, d1r)
            self.wr(ch, 0x70 + off, 0)
            self.wr(ch, 0x80 + off, ((sl & 15) << 4) | (rr & 15))
            self.wr(ch, 0x90 + off, 0)
        self.wr(ch, 0xB0, ((fb & 7) << 3) | (alg & 7))
        self.wr(ch, 0xB4, pan)
        self.wr(ch, 0xA4, (block << 3) | (fnum >> 8))
        self.wr(ch, 0xA0, fnum & 0xFF)

    @staticmethod
    def kc(ch):
        return ch if ch < 3 else ch + 1

    def key(self, ch, slots=0xF):
        self.opn(0x28, (slots << 4) | self.kc(ch))

    def keyoff(self, ch):
        self.opn(0x28, self.kc(ch))

    def keys(self, chans, slots=0xF):
        for c in chans:
            self.key(c, slots)

    def fm_off(self, chans=range(6)):
        for c in chans:
            self.keyoff(c)

    # ---- SSG ----
    def ssg_tone(self, ch, tp, vol):
        self.opn(0x00 + 2 * ch, tp & 0xFF)
        self.opn(0x01 + 2 * ch, (tp >> 8) & 0x0F)
        self.opn(0x08 + ch, vol & 15)

    def ssg_mix(self, tone_mask):
        """register 7: tone on for the channels of tone_mask (bit 0 A), noise off (bits 7:6 kept as found)"""
        self.opn(0x07, 0x3F & ~tone_mask & 0x07 | 0x38)

    def ssg_off(self):
        for c in range(3):
            self.opn(0x08 + c, 0)
        self.opn(0x07, 0x3F)

    # ---- rhythm ----
    def rhythm(self, drum, level=0x1F, pan=0xC0, rtl=0x3F):
        self.opn(0x11, rtl)
        self.opn(RHY_REG[drum], pan | (level & 0x1F))
        self.delay(30)                  # a pending drum level waits up to one 9 us turn (docs/dev/pc9821-port-status.md)
        self.opn(0x10, RHY[drum])

    def rhythm_dump(self):
        self.opn(0x10, 0xBF)

    # ---- ADPCM-B fed by the CPU (tools/hwprobe/adpcmb2/adpcmb2.s ad_setup) ----
    def adpb_setup(self, level=0xFF, delta=0x4000, pan=0xC0):
        for r, v in ((0x00, 0x01), (0x00, 0x00), (0x10, 0x80), (0x10, 0x00), (0x01, pan), (0x02, 0x00),
                     (0x03, 0x00), (0x04, 0xFF), (0x05, 0xFF), (0x0C, 0xFF), (0x0D, 0xFF), (0x09, delta & 0xFF),
                     (0x0A, delta >> 8), (0x0B, level), (0x08, 0x08)):
            self.opx(r, v)

    def adpb_start(self):
        self.opx(0x00, 0x80)

    def adpb_stop(self):
        self.opx(0x00, 0x01)
        self.opx(0x00, 0x00)
        self.opx(0x10, 0x80)
        self.opx(0x10, 0x00)

    # ---- the -86 PCM ----
    def pcm_stop(self, rate=0):
        """0xA468 <- 00, 08, 00 with the rate (tools/hwprobe/xe10t/sec_audk.inc au_pcmstop)"""
        for v in (0x00, 0x08, 0x00):
            self.out(0xA468, v | (rate & 7))

    def pcm_vol(self, att):
        self.out(0xA466, 0xA0 | (att & 15))

    def pcm_setup(self, fmt, rate, att):
        self.pcm_stop(rate)
        self.out(0xA46A, fmt)
        self.pcm_vol(att)

    def pcm_start(self, rate):
        self.out(0xA468, 0x80 | (rate & 7))

    def pcm_sine(self, hz, dbfs, ms, fmt, rate):
        self.op("pcmsrc", "sine", f"{hz:g}", f"{dbfs:g}", int(ms), h(fmt), rate)

    def pcm_play_sine(self, hz, dbfs, ms, fmt=F16ST, rate=0, att=0, tail_us=50000):
        """stop, set up, prefill, start, play to the end, stop"""
        self.pcm_setup(fmt, rate, att)
        self.pcm_sine(hz, dbfs, ms, fmt, rate)
        self.op("pcmfill")
        self.pcm_start(rate)
        self.op("pcmdrain", int(ms * 1000 + 2000000))
        self.delay(tail_us)
        self.pcm_stop(rate)
        self.op("pcmsrc", "none")

    def pcm_row(self, name, hz, dbfs, ms, fmt=F16ST, rate=0, att=0, before=None, after=None):
        """a PCM row: set up, prefill, `row`, start, play to the end, `end`, stop. before/after: callables run
        just before the start and just after the end (other sources)"""
        self.pcm_setup(fmt, rate, att)
        self.pcm_sine(hz, dbfs, ms, fmt, rate)
        self.op("pcmfill")
        if before:
            before()
        self.row(name)
        self.pcm_start(rate)
        self.op("pcmdrain", int(ms * 1000 + 2000000))
        self.endrow(name)
        if after:
            after()
        self.pcm_stop(rate)
        self.op("pcmsrc", "none")

    def hold_row(self, name, ms):
        """a row of what already plays, ms long"""
        self.row(name)
        self.delay(ms * 1000)
        self.endrow(name)

    def silence(self):
        self.fm_off()
        self.ssg_off()
        self.rhythm_dump()


def h(v):
    return f"0x{v:02X}"


def db(x):
    return 20 * math.log10(x) if x > 0 else -999.0
