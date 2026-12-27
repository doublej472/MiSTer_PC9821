# Run Xe10 probe rows from Linux over SSH instead of a DOS kit.

- Status: **WORK**
- Theme: tooling

The owner's decision: kit 16 is on hold. New Xe10 probe rows run on the machine under
[linux-pc98](https://github.com/awemorris/linux-pc98), driven over SSH, with the screen and the line out recorded
by HDMI capture. A row that needs DOS or the BIOS runs under MS-DOS on the same card, one boot at a time.

The setup is a BusyBox build of linux-pc98 (kernel 7.2) for a 486 with 32 MB: a polled PIO IDE driver for the CF,
the Networld EP-98X C-bus card for the network (its register layout follows FreeBSD stable/11
`sys/dev/ed/if_ed_cbus.c` `ed98_ioaddr_nw98x`), an SSH server, `/dev/mem`, `iopl` and `pio`. The MPU-401 card is
out of the machine while the network card is in.

What exists (`docs/dev/xe10-linux.md`):

- **The row runner**: `tools/xe10/xe10run.py` and `xe10conf.py` for port and VRAM rows, `tools/xe10/snd86/` for
  the -86 board with the line out recorded, `xe10core.py` for the same rows on the core.
- **DOS runs**: the image's `dosrun`/`dosres` (a boot-DOS-once flag, `WDOG.COM` watchdog, results fetched back,
  OUT archived before it is cleared, each warm reset preceded by an IDE quiesce and accounted in
  `A:\DOSRUN\RESETS.TXT` and `FAILS.TXT`).

What remains:

- **Interrupts-off sections.** The kernel emulates `iopl(3)`, so a user CLI or STI is a no-op
  (`arch/x86/kernel/traps.c` `fixup_iopl_exception`). Rows that need interrupts off (PIC, PIT, GDC FIFO and RESET
  timing, timing races) need a small kernel helper that saves the chip state, disables interrupts for a bounded
  sequence (ARTIC) and restores it, or run under DOS between `WDOG P` and `WDOG C`.
- **The console.** The text console writes text VRAM and the master GDC (`drivers/video/console/pc98con.c`).
  Rows that touch either one keep the console idle, or run on a kernel built without it.
- **Hang recovery.** A row that stops the machine, or a warm reset after which the BIOS does not find the card,
  still needs the owner's power cycle: a remotely switched supply with AC restore on would make every batch
  unattended. `FAILS.TXT` shows whether the IDE quiesce stopped the lost-card resets.
