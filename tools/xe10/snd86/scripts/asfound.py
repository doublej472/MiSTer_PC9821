"""ASFOUND: the -86's ports as found after a power-on, before any YM2608 access (snd86 -f).

Run first after a cold power-on and the Linux boot, before any other script: todo/audio/opna-busy-write-loss.md
points 2 (the first 0x18A read: 00 on the Xe10 in DOS, docs/probes/KIT1-XE10-OPNA.TXT:8; SSG register 7 as found
00, :16) and 1's baseline (bits 6-2 of 0x188 before any read), and step 1 of todo/audio/pcm86-record-mute.md
(the idle 0xA46C byte: EE, 00 and FF in earlier boots). Silent.

1. 0xA460 read; 0xA460 <- 00 (extension closed); +2, +0, +4, +6 twice each, with ARTIC stamps.
2. 0xA460 <- 01 (open); the same reads.
3. Only now a select: SSG register 7, the chip ID (0xFF), registers 0x0E and 0x0F.
4. The PCM ports idle: 0xA466, 0xA468, 0xA46A, then 0xA46C eight times; 0xA468 <- 00, 08, 00 and again.
"""
import snd86lib as L

ROW = "ASFOUND"
TITLE = "the -86 ports as found: first reads after a power-on (no YM2608 access before)"
RECORD = False
FIRST = True
MIN_ATT = 15
SECONDS = 3


def build():
    s = _Bare(TITLE)
    s.case("RAW")
    s.inp(0xA460)
    for ext in (0x00, 0x01):
        s.out(0xA460, ext)
        s.note(f"row EXT{ext}")
        for _ in range(2):
            for p in (0x18A, 0x188, 0x18C, 0x18E):
                s.inp(p)
        s.note(f"end EXT{ext}")
    s.case("SELECT")
    s.opnr(0x07)
    s.opnr(0xFF)
    s.opnr(0x0E)
    s.opnr(0x0F)
    s.inp(0x188)
    s.case("PCMIDLE")
    for p in (0xA466, 0xA468, 0xA46A):
        s.inp(p)
    for _ in range(8):
        s.inp(0xA46C)
    for v in (0x00, 0x08, 0x00):
        s.out(0xA468, v)
    for _ in range(8):
        s.inp(0xA466)
        s.inp(0xA468)
        s.inp(0xA46C)
    return s


class _Bare(L.Script):
    """no preamble: nothing may touch the YM2608 before the raw reads"""

    def __init__(self, title):
        self.lines, self.record, self.mark_id, self.cases = [], False, 0, []
        self.op("title", title)


def analyse(ctx):
    def ins(cid):
        return [(e.rest.split()[0], e.rest.split()[1][1:]) for e in ctx.case_events(cid, "in")]
    for cid, name, _ in ctx.cases:
        if name == "RAW":
            r = ins(cid)
            ctx.p(f"ASFOUND a460={r[0][1]}")
            ctx.p("ASFOUND EXT0 " + " ".join(f"{p[1:]}={v}" for p, v in r[1:9]))
            ctx.p("ASFOUND EXT1 " + " ".join(f"{p[1:]}={v}" for p, v in r[9:17]))
            first18a = r[1][1]
            ctx.p(f"ASFOUND FIRST18A v={first18a} kit1=00 core=0F verdict="
                  f"{'kit1' if first18a == '00' else 'core' if first18a == '0F' else 'other'}")
        elif name == "SELECT":
            rr = {e.rest.split()[0]: e.rest.split()[1][1:] for e in ctx.case_events(cid, "opnr")}
            ctx.p(f"ASFOUND SELECT r07={rr.get('07')} id={rr.get('FF')} r0E={rr.get('0E')} r0F={rr.get('0F')}"
                  f" (kit1: r07=00 id=01)")
        elif name == "PCMIDLE":
            r = ins(cid)
            ctx.p("ASFOUND PCM " + " ".join(f"{p}={v}" for p, v in r[:3]) + " a46c=" + ",".join(v for _, v in r[3:11]))
            ctx.p("ASFOUND PCM after 00,08,00: " + " ".join(f"{p}={v}" for p, v in r[11:]))
