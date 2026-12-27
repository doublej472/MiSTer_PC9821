# todo/capture-pending/beeper-level.md, the strap row: 0x7FDD (the bus-mouse strap), 0x31 and 0x00BE read with the
# software-DIP bank select 0x8F1F at 80, then C0, then 80 again. The machine's banks read 3E (A) and 80 (B)
# (docs/probes/XE10CFG-XE10-CFG0.TXT); 0x7FDD read F8 under A and FB under B. 0x8F1F reads back nothing, so the
# row ends at 80, the value XE10A /BEEP put back as the default (docs/probes/XAUTO2-XE10-AUDBEEP.TXT:97).
# No software-DIP byte is written.
STEPS = ["title beeper bank straps: 0x7FDD, 0x31, 0x00BE and the 0x871E/0x8F1E bytes under 0x8F1F = 80 and C0"]
STEPS += ["echo AF", "inb 0x7FDD", "inb 0x31", "inb 0xBE", "inb 0x871E", "inb 0x8F1E"]
for v in (0x80, 0xC0, 0x80, 0xC0):
    STEPS += [f"echo BANK{v:02X}", f"outb 0x8F1F 0x{v:02X}", "inb 0x7FDD", "inb 0x7FDD", "inb 0x31", "inb 0xBE",
              "inb 0x871E", "inb 0x8F1E"]
STEPS += ["echo RESTORE", "outb 0x8F1F 0x80", "inb 0x7FDD", "inb 0x31", "inb 0xBE"]
