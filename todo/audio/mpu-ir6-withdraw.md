# The MPU's IR6 withdrawn while unmasked.

- Status: **CAPTURE-PENDING**
- Theme: audio

When the MPU's line falls, the core's master PIC drops a pending IR6 whether or not it is masked
(`WD_UNMASKED(8'hC3)` in `pc9821_interrupts.sv`). This follows NP2kai, which clears the IRR bit whenever a
read leaves nothing queued (`cbus/mpu98ii.c:1101-1106`, `io/pic.c:267-275`). Star Cruiser 2's NMD.COM needs
it: it polls each ACK with IF = 0 while IR6 is unmasked, and a request left latched hangs its
"LA音源の初期化データを転送中です" screen (`tb_pc9821_mpu_irq_unmasked`). The Xe10 is measured only with IR6 masked:
`IRQ imr=757D before=1001 pend=9841 after=9801 ack=FE` (`docs/probes/MPUTEST-XE10.TXT`). MAME forwards the
line level only (`mpu_pc98.cpp:33-36`).

**Batch D3:** the Xe10 had no MIDI card fitted: `MPUTEST /NOPLAY /IRQU` found none
(`docs/probes/D3-XE10-MPUU.TXT:37` `NOTFOUND`). The row needs an MPU-PC98II-class card in the machine.

**Xe10 test:** `MPUTEST /NOPLAY /IRQU`, row `IRQU` (`tools/hwprobe/mputest/mputest.s` `irq_check_u`), the fields of
`IRQ` plus `after2`, `end` and `stub`.

1. Master IMR = BF, slave FF, IF = 0; read the IRR (before).
2. Write 0x94 to base+2, wait for DSR, read the IRR (pend).
3. Read the ACK, then the IRR at once (after) and about 100 us later (after2).
4. If bit 6 is still set, remove it before restoring the masks: a stub on vector 0Eh that sends EOI 20, and a
   short STI.

`after` bit 6 = 0 confirms the core. Bit 6 = 1 means the machine holds the request; the choice between the
machine and Star Cruiser 2 is then the maintainer's.

**Done when:** both captures are committed, `mputest_decode.py` decodes `IRQU`, and `docs/dev/interrupts.md`
and `tb_pc9821_mpu_irq_unmasked` quote its `after` field.
