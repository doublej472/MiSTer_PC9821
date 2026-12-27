"""DACADC: does a write to the YM2608's DAC data register 0x0E (extended bank, 0x18C/0x18E) set EOS, and what do
0x0E and 0x0F read back, run from Linux. Silent.

NP2kai sets EOS when 0x10E is written (sound/adpcmc.c:143-145); the core has no such term. Status: 0x18C bit 2 EOS,
bit 3 BRDY, bit 4 ZERO (YM2608 Application Manual, the status register 1 flags of the ADPCM).

  SET   the ADPCM-B unit reset and idle (0x100 <- 01, 00), no START, 0x29 = 80 (every interrupt enable clear),
        0x110 <- 80 then 00 (the flags reset, nothing masked); 0x18C read (EOS clear).
  DACv  for v = 00 and FF: 0x10E <- v; 0x18C read at once, then after 2, 10 and 100 us; then 0x110 <- 80, 00
        and 0x18C read again. Twice each.
  ADCv  the same with 0x10F <- v.
  MASK  DAC FF again with 0x110 <- 04 (EOS masked), then 0x110 <- 00.
  READ  0x18C <- 0E, 0x18E read twice; 0x18C <- 0F, 0x18E read twice.
"""
import snd86lib as L

ROW = "DACADC"
TITLE = "YM2608 0x10E/0x10F: EOS after a DAC data write, and the two registers read back"
RECORD = False
MIN_ATT = 15
SECONDS = 4


def stat(s, delays=(0, 2, 10, 100)):
    last = 0
    for d in delays:
        if d - last:
            s.delay(d - last)
        s.inp(0x18C)
        last = d


def flags_reset(s, mask=0x00):
    s.opx(0x10, 0x80)
    s.opx(0x10, mask)
    s.inp(0x18C)


def build():
    s = L.Script(TITLE, record=False)
    s.out(0xA460, 0x01)
    s.case("SET")
    for r, v in ((0x00, 0x01), (0x00, 0x00)):
        s.opx(r, v)
    flags_reset(s)
    for reg, tag in ((0x0E, "DAC"), (0x0F, "ADC")):
        for v in (0x00, 0xFF):
            s.case(f"{tag}{v:02X}")
            for _ in range(2):
                s.opx(reg, v)
                stat(s)
                flags_reset(s)
    s.case("MASK")
    flags_reset(s, 0x04)
    s.opx(0x0E, 0xFF)
    stat(s)
    flags_reset(s, 0x00)
    s.case("READ")
    for reg in (0x0E, 0x0F):
        s.opxr(reg)
        s.opxr(reg)
    flags_reset(s)
    return s


def analyse(ctx):
    for cid, name, _ in ctx.cases:
        vals = []
        for e in ctx.case_events(cid):
            if e.op == "in":
                vals.append(e.rest.split()[1].lstrip("="))
            elif e.op in ("opnr", "opxr"):
                vals.append("r" + e.rest.split()[-1].lstrip("="))
            elif e.op == "opx":
                vals.append(f"w{e.rest.split()[0]}<-{e.rest.split()[1]}")
        ctx.p(f"DACADC {name} " + " ".join(vals))
