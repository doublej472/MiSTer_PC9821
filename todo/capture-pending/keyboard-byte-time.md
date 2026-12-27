# Keyboard: the transmitter status after a command, and the answer bytes' pace.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

**Part 1: the answers are paced as the Xe10's, erring faster, after this release, under a device-timing option
to be added** (`todo/owner-decisions/trade-rows-raised.md`, question 3). The pace is the keyboard's own timing,
outside the CPU IO port timing option; until that option exists the answers keep their current pace in both
modes. The target: the first byte 1.89 ms after the write and 750 us between bytes, the low end of each row. It ships with option (d) of
`todo/interrupts/keyboard-fifo-overrun.md`. Part 2 is the open capture. If the Xe10's key bytes come faster than the
core's 781 us, the core is the slower one and follows the capture.

Measured on the Xe10 (`docs/probes/XAUTO2-XE10-KBDK.TXT:28-64`, two runs, PIT counts at 2.4576 MHz):

| | Xe10 | core |
|---|---|---|
| 0x43 right after a 0x41 write | 80 (`st0=80`) | the same |
| TxRDY returns | 80-158 counts later (33-64 us) | 34 us later |
| write to first answer byte | 4638-4946 counts (1.89-2.01 ms) | unpaced |
| between answer bytes | 1844-1920 counts (750-781 us) | unpaced |

The core's TxE returns with TxRDY; the captures time TxRDY only. Key bytes are paced at 781 us (`XFER_TICK_CYCLES`),
which agrees with the measured gap; the link itself is 19200 bps with 11-bit frames, 573 us a byte. The answer
bytes themselves match. 0x95 and 0x96 differ by design, so that the Windows keys work. Affected software: none
known. The ITF's identity burst (0x00, then 0x9F, reading FA A0 80) must keep working.

1. **Core:** pace the answers and the first byte as above, with fail-first rows in `tb_pc9821_kbd_pace`.
2. **Xe10, a person at the keyboard:** eight keys pressed at once and held for 1 s, with the PIT time of each
   byte, confirm the pace of key bytes.

**Done when:** part 1 is in; part 2's capture is in `docs/probes/`, and the core's key-byte pace is no slower than it (if it
must change, with a bench in the style of `tb_pc9821_kbd_pace`).
