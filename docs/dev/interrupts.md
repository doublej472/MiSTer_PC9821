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
| master IR2, GDC VSYNC | masked and unmasked, at the 0x64 write | unmasked: `KIT13-XE10-VSYNC.TXT` `VD drop ... irr_eoi=85/81`; masked: withdrawn too, `KIT15-XE10-VSYNC4.TXT` VW200/VN200 |
| master IR6, INT2 (MPU-PC98) | masked and unmasked, filtered | masked: `MPUTEST-XE10.TXT` `IRQ imr=757D before=1001 pend=9841 after=9801 ack=FE` |
| master IR7, the cascade | masked and unmasked | `XE10T-XE10-AUDIT.TXT` CASC rows |
| slave IRQ9, IDE | masked and unmasked, at the 0x064E status read | unmasked (slave IMR FD): `KIT13-XE10-IRACE1.TXT` `WDS_K0 ... own=0 late=61` against the alternate-status control `CTS_K0 ... own=512`; `IRQWD.TXT` `IRQ9 ... latch_irr=12 postack_irr=10` reads the IRR only after the IDENTIFY drain; masked: NP2kai `pic_resetirq` |
| slave IRQ10, 640 KB floppy window | none | not measured (the `/FDC2 /M640` run's RST640 row would show it) |
| slave IRQ11, 1 MB floppy | masked | `XE10T-XE10-FDC.TXT` `I FDC irq11_taken=0` |
| slave IRQ12, 86 board OPNA | masked and unmasked, filtered | `XE10T-XE10-OPNA2.TXT` FR_TMRA/FR_TMRB; unmasked: `XE10T-XE10-AUDIT.TXT` CASC_DEV |
| slave IRQ15, calendar | masked | `XE10T-XE10-AUDIT.TXT` CASC_CTL |

**The race with the acknowledge.** INTR falls a few clocks after a withdraw, so the CPU can already have taken the
interrupt. For 63 clocks `pc9821_pic` answers such an INTA with the withdrawn request's vector (`late_oh`), not the
spurious 0x0F; INTR and the IRR read drop at once. Without it a driver that polls a status port with interrupts on
takes 0x0F at most phases of its loop (`tb_pc9821_irq_poll_race`). The Xe10 does the same for slave IRQ9 withdrawn by
the 0x064E poll: the own vector after the poll in 15-17% of events, 0x0F in under 0.2% (`docs/probes/KIT13-XE10-IRACE1.TXT`,
WDS rows). A request masked by an IMR write, and a master line withdrawn, are not measured
(`todo/interrupts/intr-fall-delay.md`).

**IR0.** A handler that keeps interrupts off for 1.6 or 1.8 periods takes every second tick, because
the pending request is lost when OUT0 falls (`tb_pc9821_pit_irq_reprogram`). A channel-0 control word
with a request pending clears it only through that fall: control 30h clears it, control 36h with OUT
high leaves it (`docs/probes/KIT13-XE10-PITX.TXT`, IRQ0CW `a=00 ... d=01`). NP2kai clears it on every
channel-0 write. The bench rows are `todo/capture-pending/irq0-control-word.md`.

**IR1.** Reading the data port lowers the line. A request left latched after a polled read would
dispatch the byte the program already took.

**IR2.** The CRTC raises the request at the end of the armed VSYNC pulse, 8 lines (about 100 ARTIC ticks) after
0xA0 bit 5 rises, and an arm written inside the pulse fires at its end (`KIT14-XE10-VSYNC3.TXT` VG, VH). It holds
the request until the next 0x64 write. With no write, an edge that arrives while IR2 is in service is delivered at
the EOI (`KIT13-XE10-VSYNC.TXT` `VC hold`). NP2kai and MAME raise IR2 at the pulse's start.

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

- A slave in service does not block further slave requests, but still blocks the master levels ranked below
  the cascade, after a rotate too (MAME `pic8259.cpp`, NP2kai `io/pic.c`; `tb_pc9821_pic_ref`). The ITF programs the master in
  special fully nested mode (ICW4 = 0x1D, `BANK4@0x4BB1-0x4BC3`), and the option-ROM disk handler omits
  the master EOI while another slave request is in service.
- ICW1 clears the in-service register, as QEMU does (`D3-XE10-PIR1.TXT`, row IC; NP2kai keeps it).
- ICW1's LTIM makes a request follow its line: a line still high after the EOI requests again
  (`D3-XE10-PIR5.TXT`, row LT).
- The OCW3 poll command (P = 1) answers the next command-port read as an acknowledge: 80 plus the level,
  which then enters service, or 07 with nothing pending. An OCW3 without P cancels it (`D3-XE10-PICP.TXT`,
  rows PL1-PL3).
- Special mask mode lets a masked level's in-service bit stop blocking (`D3-XE10-PICP.TXT`, rows SM, SM0). In
  AEOI mode an acknowledge sets no in-service bit (`D3-XE10-PIR3.TXT`, row AE).
- AEOI rotation follows ao486 `rtl/soc/pic/pic.v`. NP2kai models no AEOI.
- OCW2 rotate-in-AEOI set and clear (R/SL/EOI = 100 and 000) ignore the L bits (8259A data sheet;
  QEMU and MAME agree).

## PIT channel 1 is the beeper; the 0x3FD9 alias

**Channel 1 is the beeper tone**, not the serial clock. The ITF's beep routine (`BANK4@0x4B2B`) writes
control 0x76 and divisor 0x04CD, which is 2000 Hz from 2.4576 MHz. QEMU gates it by system-PPI port C
bit 3. An 8255 mode word written to 0x37 clears port C, bit 3 included (`KIT13-XE10-PECHO.TXT` M37).
NP2kai also drives its beeper from channel 1, though a label there says "rs-232c".

**The PIT answers at two port sets**: 0x71/0x73/0x75/0x77 and 0x3FD9/0x3FDB/0x3FDD/0x3FDF (channels
0, 1, 2 and control; QEMU and NP2kai agree). The alias must decode. The ITF runs its timer self-test
through it and halts with "TIMER ERROR" if it reads 0xFF.
