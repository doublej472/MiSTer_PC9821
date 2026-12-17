# PIC special mask mode, automatic EOI and level-triggered mode.

- Status: **UNVERIFIED (INFERRED)**
- Theme: interrupts

`pc9821_pic.sv` implements special mask mode as QEMU does (`isr_eff = smm ? (isr & ~imr) : isr`,
`pc9821_pic.sv:58` `wire    [7:0] isr_eff = smm ? (isr & ~imr) : isr;`), automatic EOI with the
rotate-on-AEOI flag, and ignores ICW1's LTIM bit (level-triggered mode). The references
disagree on the details (QEMU, NP2kai and ao486 differ on how SMM masks the priority, whether
AEOI rotates, and what LTIM changes), and no capture covers any of them on the Xe10's integrated
PIC. Software: none known uses SMM, AEOI or LTIM on a PC-98 (the ITF programs ICW4 = 0x1D/0x09,
no AEOI). **Xe10 test:** picrot `SM` and `AE` rows (the harness of `todo/interrupts/pic-poll.md`'s
PL rows):
SMM set with IR0 in service and IR2 requested under IMR bit 0 set (is IR2 delivered?), AEOI set
through ICW4 and a delivered IR0 (is the ISR bit set after INTA?), and an ICW1 with LTIM set and
a held IR line (does the IRR follow the level?). `tb_pc9821_pic` programs edge mode (ICW1
0x12), so an LTIM implementation is judged only by the `tb_pc9821_pic_cmd` rows. **Done when:** the
rows are committed, and each
mode follows its row with a fail-first case in `tb_pc9821_pic_cmd` (expected values from the
rows, the reference the core keeps named where a row agrees).
