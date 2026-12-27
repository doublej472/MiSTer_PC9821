# GDCADDR of the graphics GDC conformance suite at a 5 MHz GDC clock: the
# 2.5 MHz row file (tools/xe10/rows/gdcconf.py) with its clock steps, 0x6A <- 82, 84, set to 83, 85 instead (0x9A0
# index 9 reads 03 at 5 MHz, docs/probes/LNX-XE10-GDCPITCH.TXT). The dumped words are the 2.5 MHz CSV's; compare
# the capture with LNX-XE10-CONF_GDCADDR.TXT.
from gdcconf import clock25, suite

C25 = clock25()
C5 = ["outb 0x6A 0x07", "outb 0x6A 0x83", "outb 0x6A 0x85", "outb 0x6A 0x06"]
_s = suite("GDCADDR")
STEPS = []
i = 0
while i < len(_s):
    if _s[i:i + 4] == C25:
        STEPS += C5
        i += 4
    else:
        STEPS.append(_s[i])
        i += 1
STEPS[0] = STEPS[0] + " (5 MHz GDC clock)"
STEPS += ["outb 0x9A0 0x09", "inb 0x9A0"]
