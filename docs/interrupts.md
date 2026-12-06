# Interrupts: the 8259 pair, request withdraw and the PIT alias

External evidence behind `src/pc9821/interrupts/`. The RTL carries the behaviour; this file
carries the captures and references. Captures are under [`probes/`](probes/README.md).

## Request withdraw (`WD_MASK`, `WD_UNMASKED`, `WD_FILTER`)

The real 8259 pair does not hold every request in its edge latch: for some lines the IRR bit
follows the device line. `WD_MASK` names the lines whose latched request clears on the device
line's falling edge while the line is masked, `WD_UNMASKED` the lines that clear whether masked
or not, `WD_FILTER` the lines whose withdraw waits for a second low cycle.

| line | withdraw | evidence |
|---|---|---|
| master IRQ0, PIT OUT0 | masked and unmasked | `IRQWD.TXT`: with IRQ0 masked the master IRR bit 0 follows PIT channel-0 OUT (2826 falls, 2826 rises, mode 3). NP2kai clears IRR0 on every channel-0 write (`io/pit.c` `pit_o71`, `pit_o77`). |
| master IRQ1, keyboard | masked and unmasked, filtered | `IRQWD.TXT` `IRQ1 ... postack_irr=01`: the acking data-port read lowers the line. A request left latched after a polled read dispatches the consumed byte: an `85:xx` (RXRDY clear) INT 09h in the KBIRQ probe. |
| master IRQ2, GDC VSYNC | holds | `VSYNC.TXT`, the in-service measurement. |
| master IR6, INT2 (MPU-PC98) | masked and unmasked, filtered | `MPUTEST-XE10.TXT` `IRQ imr=757D before=1001 pend=9841 after=9801 ack=FE`: IRR 01 -> 41 when the ACK arrives with IR6 masked, back to 01 once the ACK is read. Unmasked is not measured on the Xe10 (todo item 310); it follows NP2kai, whose `pic_resetirq` clears the IRR bit whatever the IMR (`io/pic.c:267-275`, called from `cbus/mpu98ii.c:1101-1106`). Star Cruiser 2's NMD.COM needs it: it polls each ACK with interrupts off, and a request left latched enters its IR6 handler, which waits with IF = 0 for a byte that never comes. |
| master IR7, the cascade | masked and unmasked | `XE10T-XE10-AUDIT.TXT` CASC rows (OPNA timer flag on IRQ12, IR7 open on the master): masking IRQ12 at the slave (`m_on=80 m_off=00 m_off2=00`) or resetting the flag (CASC_DEV `m_on=80 m_off=00`) clears master IRR bit 7 at once, and STI delivers nothing (`n14=0 n17=0 n0f=0`). |
| slave IRQ9, IDE | masked | `IRQWD.TXT` `IRQ9  IDE 0x64E ack trig=01 latch_irr=12 postack_irr=10`. |
| slave IRQ10, 640 KB window | none (not measured) | the `/FDC2 /M640` run's RST640 row would show it. |
| slave IRQ11, 1 MB FDC | masked | `XE10T-XE10-FDC.TXT` `I FDC irq11_taken=0`: IR11 held masked through RECALIBRATE, SEEK, READ ID and READ DATA, drained with SENSE INTERRUPT STATUS, no interrupt on restoring the IMR. |
| slave IRQ12, 86 board OPNA | masked and unmasked, filtered | `XE10T-XE10-OPNA2.TXT` FR_TMRA/FR_TMRB `irr0=10 irr1=00 irrn=1`, 32/32 trials, 12.21 us median after the 0x27 reset write (IRQWD's IRQ12 row, `latch_irr=10 postack_irr=10`, read the IRR before that drop). Unmasked: `XE10T-XE10-AUDIT.TXT` CASC_DEV `s_irr=90 ... s_irr1=80`, INT 14h never taken (`n14=0`). |
| slave IRQ15, calendar | masked | `XE10T-XE10-AUDIT.TXT` CASC_CTL `s_irr=90 ... s_irr1=00` (IR7 masked). |

IRQ12 is the shared INT5 line, which `pc9821_irq_share` and `pc9821_pcm86` drop for one cycle to
give an event under a held line its own rising edge. IRQ1 is filtered for the same reason: while a
byte waits unread, `pc9821_kbd` drops its line for one cycle every transfer tick to re-poke the
request (NP2kai `io/serial.c` `keyboard_callback`, `pic_setirq(1)` per tick). NP2kai has no such
gap: a second event while a request is pending only sets the IRR bit again (`io/pic.c:262`
`pi[1].irr |= bit;`). Unfiltered, an acknowledge on the cycle after the dip found no request and
read the spurious 0x0F (`tb_pc9821_kbd_pic_dip`). IR6 is filtered for the same reason: while a byte waits unread, `pc9821_mpu` drops its line for
one cycle on each further byte queued or read (NP2kai raises the IRQ on every enqueue,
`cbus/mpu98ii.c:1054-1059`), and never for two cycles in a row (`tb_pc9821_mpu_irq_unmasked`).

## Priority, ICW and OCW behaviour: references

- The ITF programs the master with ICW4 = 0x1D (SFNM, buffered, master) and the slave with 0x09
  (BANK4@0x4BB1-0x4BC3); the option-ROM disk ISR omits the master EOI while another slave request
  is in service, which needs the cascade input exempt from the priority block.
- ICW1 does not clear the ISR in NP2kai (`io/pic.c:326-337`, under `#if 0`); QEMU does.
- AEOI rotation follows ao486 `rtl/soc/pic/pic.v`; NP2kai models no AEOI.
- The rotate-in-AEOI set and clear (OCW2 R/SL/EOI = 100 and 000) ignore the L bits: the 8259A
  data sheet's OCW2 table, QEMU `hw/intc/i8259.c` (`cmd = val >> 5`), MAME `pic8259.cpp`
  (`switch (data & 0xe0)`).

## PIT channel 1 is the beeper; the 0x3FD9 alias

The ITF's beep routine (BANK4@0x4B2B) writes control 0x76 (channel 1, LSB then MSB, mode 3) and
divisor 0x04CD (2.4576 MHz / 1229 = 2000 Hz) through the 0x3FDF/0x3FDB alias. QEMU gates channel 1
by system-PPI port-C bit 3 (`hw/i386/pc98.c`); NP2kai calls `beep_hzset` from the channel-1 write
(`sound/beepc.c`, `io/pit.c`, which labels 0x75 "rs-232c").

The PIT answers at 0x71/0x73/0x75/0x77 and at the odd ports 0x3FD9..0x3FDF (QEMU `i8254-pc98.c:472`;
NP2kai `pit.c:539-545` binds 0x3FD9 ch0, 0x3FDB ch1, 0x3FDD ch2, 0x3FDF control). The ITF runs its
TIMER self-test through the alias: control writes at BANK4@0x4A6C/0x4B2D/0x51CE, channel-1 counts
at 0x4A72/0x4B3F/0x51E2, a read of 0x3FDB at BANK4@0x373; an undecoded alias reads 0xFF and the
self-test halts with "TIMER ERROR".
