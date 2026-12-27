# The floppy VFO timer's held request stops Star Cruiser.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Star Cruiser (1.2 MB floppies) stays on its first logo. The BIOS starts the VFO timer (0x94 bits 0 and 2)
after its own reads. The game then installs an IRQ11 handler that never writes 0x94. When the timer expires
the request line stays high, so no later command gives an IRQ11 edge and the loader waits for ever. A copy
whose handler also writes 18 to 0x94 reaches the title and the intro on the same build.

The held line is the machine's: `VFO ... rises=1 irr_end=18`, with later DMA rows showing no interrupt until
`RST_M` writes 98 (`docs/probes/XE10T-XE10-FDC2A.TXT`), and still up after SENSE INTERRUPT STATUS (`FDVFO`,
`docs/probes/KIT2-XE10-FD0.TXT`). Whether anything but a write to 0x94 releases it, and whether this game runs
on an Xe10, is unknown.

**Done when:** the unchanged disk has been started on the Xe10. If it freezes there, the compatibility list
says so, and an option to avoid it is the maintainer's decision. If it runs, a row after `VFO` issues a
command with the line held and reads the slave IRR after each step (command byte, result read, slave EOI), and
the core and `tb_pc9821_fdc_vfo` follow it.
