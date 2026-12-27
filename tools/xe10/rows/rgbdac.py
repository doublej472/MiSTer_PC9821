# todo/video/analog-rgb-dac.md: the analog output's level per palette step, and digital and text white beside analog
# 15, grabbed through the capture input (`grab`, XE10_GRAB_CMD). tools/xe10/rows/rgbdac_decode.py reads the grabs.
# The 256-colour ramp is not in this row.
# GVRAM page 0 holds 16 vertical bars, 40 dots each, bar i in colour i (plane bit k = bit k of i: B, R, G, I). The
# 16-colour analog palette (0x6A <- 01; 0xA8 index, 0xAA green, 0xAC red, 0xAE blue, 4 bits each; NP2kai io/gdc.c
# gdc_oaa) is set per screen: GREY (i, i, i), RED, GREEN, BLUE (that gun at i, the others 0). DIGITAL: 0x6A <- 00 and
# the digital palette packed as NP2kai's defdegpal (io/gdc.c:56; 0xA8 colours 3/7, 0xAA 1/5, 0xAC 2/6, 0xAE 0/4), so
# bar i shows digital colour i & 7. Text row 24 holds 80 reverse-video spaces in white (attribute E5) over the bars,
# for the text white. Each screen is grabbed twice, a 100-read no-op poll apart, as GREY_A and GREY_B etc.
# Put back: the default analog palette (NP2kai io/gdc.c:140-151), 16 colours, GVRAM page 0 cleared (restore_state),
# text row 24 blank with attribute E1.
from egc_common import PLANES, plain
from gdcconf import IDLE, gdc_reset, restore_state, save_state

DEF_ANA = [((c & 4) and 0xF, (c & 2) and 0xF, (c & 1) and 0xF) for c in range(8)]
DEF_ANA += [((c & 4) and 0xA, (c & 2) and 0xA, (c & 1) and 0xA) for c in range(8)]
DEF_ANA[8] = (7, 7, 7)                       # (g, r, b), NP2kai io/gdc.c:149-151


def palette(entries):
    out = []
    for i, (g, r, b) in enumerate(entries):
        out += [f"outb 0xA8 0x{i:02X}", f"outb 0xAA 0x{g:02X}", f"outb 0xAC 0x{r:02X}", f"outb 0xAE 0x{b:02X}"]
    return out


def grab(name):
    return [f"grab {name}_A", "poll 0x60 0x00 0x01 100", f"grab {name}_B"]


STEPS = ["title analog RGB levels: 16 bars per gun at palette 0-15, digital and text white beside analog 15 (grabs)"]
STEPS += save_state() + plain() + ["poll " + IDLE] + gdc_reset() + ["poll " + IDLE, "outb 0xA4 0x00"]
for p in range(4):
    pat = " ".join("0xFF" if ((c // 5) >> p) & 1 else "0x00" for c in range(80))
    STEPS += [f"fill 0x{PLANES[p]:X} 32000 {pat}"]
STEPS += ["fill 0xA0F00 160 0x20 0x00", "fill 0xA2F00 160 0xE5 0x00"]
for name, gun in (("GREY", None), ("RED", 1), ("GREEN", 0), ("BLUE", 2)):
    ent = [(i, i, i) if gun is None else tuple(i if k == gun else 0 for k in range(3)) for i in range(16)]
    STEPS += [f"echo SCREEN {name}"] + palette(ent) + grab(name)
STEPS += ["echo SCREEN DIGITAL", "outb 0x6A 0x00", "outb 0xA8 0x37", "outb 0xAA 0x15", "outb 0xAC 0x26",
          "outb 0xAE 0x04"] + grab("DIGITAL")
STEPS += ["echo RESTORE", "outb 0x6A 0x01"] + palette(DEF_ANA)
STEPS += ["fill 0xA0F00 160 0x20 0x00", "fill 0xA2F00 160 0xE1 0x00"] + restore_state()
