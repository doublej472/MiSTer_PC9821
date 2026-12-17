# Interrupts: the 8259 pair, request withdraw and the PIT alias

How the Xe10's interrupt controllers and timer behave beyond a plain 8259 and 8253, with the capture
behind each rule. The RTL is in `src/pc9821/interrupts/`. Capture names are files in
[`docs/probes/`](../probes/README.md).

## Request withdraw (`WD_MASK`, `WD_UNMASKED`, `WD_FILTER`)

The 8259 pair does not hold every request until it is served. For some lines the latched request
clears when the device drops its line. Three parameters of `pc9821_pic` name those lines:

- `WD_MASK`: the request clears on the falling edge while the line is masked.
- `WD_UNMASKED`: it clears whether the line is masked or not.
- `WD_FILTER`: the clear waits for a second low cycle.

| line | withdraw | measured in |
|---|---|---|
| master IR0, PIT channel 0 | masked and unmasked | `IRQWD.TXT`; `XE10T-XE10-AUDIT.TXT` `IRQ0WD_U` |
| master IR1, keyboard | masked and unmasked, filtered | `IRQWD.TXT` `IRQ1 ... postack_irr=01` |
| master IR2, GDC VSYNC | none, holds | `VSYNC.TXT` |
| master IR6, INT2 (MPU-PC98) | masked and unmasked, filtered | masked: `MPUTEST-XE10.TXT` `IRQ imr=757D before=1001 pend=9841 after=9801 ack=FE` |
| master IR7, the cascade | masked and unmasked | `XE10T-XE10-AUDIT.TXT` CASC rows |
| slave IRQ9, IDE | masked | `IRQWD.TXT` `IRQ9` |
| slave IRQ10, 640 KB floppy window | none | not measured (the `/FDC2 /M640` run's RST640 row would show it) |
| slave IRQ11, 1 MB floppy | masked | `XE10T-XE10-FDC.TXT` `I FDC irq11_taken=0` |
| slave IRQ12, 86 board OPNA | masked and unmasked, filtered | `XE10T-XE10-OPNA2.TXT` FR_TMRA/FR_TMRB; unmasked: `XE10T-XE10-AUDIT.TXT` CASC_DEV |
| slave IRQ15, calendar | masked | `XE10T-XE10-AUDIT.TXT` CASC_CTL |

**IR0.** A handler that keeps interrupts off for 1.6 or 1.8 periods takes every second tick, because
the pending request is lost when OUT0 falls (`tb_pc9821_pit_irq_reprogram`). Not measured: a channel-0
control word written with a request pending (`todo/capture-pending/irq0-control-word.md`). NP2kai
clears the request on every channel-0 write.

**IR1.** Reading the data port lowers the line. A request left latched after a polled read would
dispatch the byte the program already took.

**IR6.** The unmasked withdraw is not measured on the Xe10 (`todo/audio/mpu-ir6-withdraw.md`); it
follows NP2kai's `pic_resetirq`. Star Cruiser 2's MIDI driver needs it. It polls each ACK with
interrupts off, and a request left latched hangs it in its own handler.

**IR7.** Masking IRQ12 at the slave, or resetting the device's flag, clears the master's request at
once. The CPU then takes no interrupt at all.

**Why three lines are filtered.** These devices drop their line for one cycle to give a new event its
own rising edge. That dip must not withdraw the request. Without the filter, an acknowledge on the
next cycle reads the spurious vector 0x0F.

| line | who makes the dip | when | bench |
|---|---|---|---|
| IR1 | `pc9821_kbd` | every transfer tick while a byte waits unread | `tb_pc9821_kbd_pic_dip` |
| IR6 | `pc9821_mpu` | each further byte queued or read while one waits; never two cycles in a row | `tb_pc9821_mpu_irq_unmasked` |
| IRQ12 | `pc9821_irq_share`, `pc9821_pcm86` | an event under a held line (the shared INT5) | |

## Priority, ICW and OCW behaviour: references

- The cascade input is exempt from the in-service priority block. The ITF programs the master in
  special fully nested mode (ICW4 = 0x1D, `BANK4@0x4BB1-0x4BC3`), and the option-ROM disk handler omits
  the master EOI while another slave request is in service.
- ICW1 does not clear the in-service register (NP2kai; QEMU does clear it).
- AEOI rotation follows ao486 `rtl/soc/pic/pic.v`. NP2kai models no AEOI.
- OCW2 rotate-in-AEOI set and clear (R/SL/EOI = 100 and 000) ignore the L bits (8259A data sheet;
  QEMU and MAME agree).

## PIT channel 1 is the beeper; the 0x3FD9 alias

**Channel 1 is the beeper tone**, not the serial clock. The ITF's beep routine (`BANK4@0x4B2B`) writes
control 0x76 and divisor 0x04CD, which is 2000 Hz from 2.4576 MHz. QEMU gates it by system-PPI port C
bit 3. NP2kai also drives its beeper from channel 1, though a label there says "rs-232c".

**The PIT answers at two port sets**: 0x71/0x73/0x75/0x77 and 0x3FD9/0x3FDB/0x3FDD/0x3FDF (channels
0, 1, 2 and control; QEMU and NP2kai agree). The alias must decode. The ITF runs its timer self-test
through it and halts with "TIMER ERROR" if it reads 0xFF.
