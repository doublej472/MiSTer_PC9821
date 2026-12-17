# PIC ICW1 keeps the in-service register.

- Status: **UNVERIFIED (INFERRED)**
- Theme: interrupts

An ICW1 write leaves
the ISR as it was (`pc9821_pic.sv:162` "ICW1 keeps the ISR"), after NP2kai (`io/pic.c`, the
clear is under `#if 0`); QEMU's `pic_reset_common` clears it, and the 8259A datasheet's ICW1
sequence does not mention the ISR. The question is the reboot inside a handler: a 0x534 reboot
from inside an interrupt handler leaves its ISR bit set on the core until POST's ICW1, and the
core keeps it through the ICW1 too, so the level stays blocked until an EOI the new boot never
sends. Software: a reboot from a keyboard or timer handler (a DOS reset hotkey); none known
broken. **Xe10 test:** a picrot `IC` row: with IR0 in service (a PIT one-shot taken
with IF = 1, no EOI), write ICW1-ICW4 as the ITF does (BANK4@0x4BB1-0x4BC3) and read the ISR
(OCW3 0x0B). **Done when:** the row is captured and committed, and the ICW1 path follows it
with a fail-first case in `tb_pc9821_pic_cmd` (expected value from the row).
