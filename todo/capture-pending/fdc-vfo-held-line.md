# The floppy VFO timer's held request stops Star Cruiser

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Star Cruiser (the 1.2 MB floppy set) stays on its first logo. The BIOS triggers the VFO timer (0x94
bits 0 and 2) after its own disk reads; the game then installs its own IRQ11 handler, which only
acknowledges the interrupt controllers and never writes 0x94. When the timer expires, the request
line stays high, so no later disk command gives a new IRQ11 edge and the game's loader waits for
ever. Two core runs show the cause: the disk as it is stays on the logo at every CPU Speed tried,
and a copy whose handler also writes 0x18 to 0x94 (timer interrupt masked) reaches the title and the
intro on the same bitstream. Builds without the timer run the unchanged disk.

The held line is the machine's: `docs/probes/XE10T-XE10-FDC2A.TXT` `VFO ... rises=1 irr_end=18`, and
the DMA rows after it complete with `t_irq_art=-` until `RST_M` writes 0x98;
`docs/probes/KIT2-XE10-FD0.TXT` row `FDVFO`, the request still up after the SENSE INTERRUPT STATUS drain. Nothing captured shows what releases it
other than a write to 0x94, nor whether this game runs on the machine.

**Done when:** the unchanged disk is started on the Xe10. If it freezes on the logo, the core
matches the machine: the compatibility row says so, and a compatibility option is an owner decision.
If it runs, something else releases the line there: add a row after `VFO` that issues a command with
the line held and reads the slave IRR after each step (command byte, result read, slave EOI), and
make the model and `tb_pc9821_fdc_vfo` follow it.
