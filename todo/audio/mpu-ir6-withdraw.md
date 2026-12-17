# The MPU's IR6 withdrawn while unmasked.

- Status: **CAPTURE-PENDING**
- Theme: audio

The master PIC withdraws
IR6's request on the card's line fall whether IR6 is masked or not
(`.WD_UNMASKED(8'hC3)`, `src/pc9821/interrupts/pc9821_interrupts.sv:66` `.WD_UNMASKED(8'hC3), .WD_FILTER(8'h42)) master (`),
following NP2kai: `mpu98ii_i0` calls `pic_resetirq(mpu98.irqnum)` whenever a read leaves
nothing queued (`cbus/mpu98ii.c:1101-1106`), and `pic_resetirq` clears the IRR bit with no look
at the IMR (`io/pic.c:267-275`). Star Cruiser 2's NMD.COM needs it: it polls each command's ACK
with interrupts off (0x14F1) while IR6 is unmasked, and its IR6 handler (0xB59) waits with
IF = 0 for a byte, so a request left latched hangs the game on its "LA音源の初期化データを転送中です"
screen (`tests/pc9821/tb_pc9821_mpu_irq_unmasked.sv`). Measured only masked:
`docs/probes/MPUTEST-XE10.TXT` `IRQ imr=757D before=1001 pend=9841 after=9801 ack=FE` (IRR bit 6
set with the ACK pending, clear after the ACK read; the probe sets both IMRs to FF first,
`tools/hwprobe/mputest/mputest.s` `irq_check`). MAME only forwards the card's line level
(`bus/pc98_cbus/mpu_pc98.cpp:33-36`, `int_w(2, state)`). **Xe10 test:** extend `mputest` (the
`irq_check` of `tools/hwprobe/mputest/mputest.s`, run with `/NOPLAY`, `README` row "IRQ") with a
second pass, an `IRQU` row of the same fields: master IMR = 0xBF (only IR6 open), slave 0xFF,
IF = 0; IRR read (before); write 0x94 to base+2; wait DSR; IRR read (pend); read the ACK from
base; IRR read at once (after) and again after about 100 us (after2); drain; if IRR bit 6 is
still set, a stub handler on vector 0Eh that sends a non-specific EOI (0x20 to port 0x00) and a
short STI window removes it before the as-found masks are restored (no stale request may be
left for DOS). Run it on the Xe10 and on the core with the same binary. Reading: `after` bit 6
= 0 confirms the RTL; `after` bit 6 = 1 (and the stub fires once) means the machine holds the
request when unmasked, NP2kai and the core diverge from it, and the choice between the machine
and Star Cruiser 2 is the owner's. **Done when:** the `IRQU` capture is committed under
`docs/probes/` (Xe10) and `docs/probes/core/` (core), `tools/hwprobe/mputest/mputest_decode.py`
decodes the row (`--selftest`), and `docs/dev/interrupts.md`'s IR6 row and
`tb_pc9821_mpu_irq_unmasked`'s expected value quote its `after` field.
