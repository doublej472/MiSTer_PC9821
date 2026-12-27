# Machine settings the OSD cannot yet offer: the DMA clock and the mouse interface mode.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The SETUP map is in `docs/dev/bios-setup.md`. Two items have an unknown effect. Labels (b) and (c) are kept
from it.

- **(b) Mouse interface mode:** 0x861E bit 5, a hidden item (BANK4@0x4AA4), expected at 0x7FDB bit 6. MAME
  returns that DIP bit on the PC-9801VM (`pc9801.cpp:1645-1648`). The core ignores the bit, and with port B an
  input returns NP2kai's 40 (`io/mouseif.c:279-286`).
- **(c) DMA clock:** 0x861E bit 4; BANK4@0x4B54 writes 04 (compatible) or 05 (fast) to 0xF4. The core reads
  0xF4 as FC and ignores writes. NP2kai has no 0xF4.

Every Xe10 capture reads 0xF4 = FC and 0x7FDB = FF, after POST, with neither item changed
(`docs/probes/XE10CFG-XE10-CFG0.TXT`). No software is known to depend on either.

**Xe10 test:** a section `/DMAMOUSE` in `xe10cfg`, core first.

1. Read 0xF4 and 0x7FDB.
2. With SETUP's DMA clock at fast, then compatible, read 0xF4 and 0x861E. Then `out 0xF4,4` and `out 0xF4,5`,
   reading 0xF4, 0xF6 and 0xF0 after each, restored.
3. Flip 0x861E bit 5 (bit 7 is its odd parity) there and in the CG mirror (code 0x0156 row 2), reboot, read
   0x7FDB at the first prompt; restore both and reboot.
4. Interrupts off: mode words 92, 82 and 9B to 0x7FDF (bit 1 set = port B input), reading 0x7FDB after each;
   restore the mode word.

**Kit 15 step 8** (`docs/probes/KIT15-XE10-DMAMS2.TXT`), steps 2 (the writes) and 4 without SETUP:
`out 0xF4,5` reads FD and `out 0xF4,4` FC (`:28-30`), so bit 0 reads back the last write; the mode words 92, 82
and 9B all read 0x7FDB = FF (`:32`). The core now does both (`tb_pc9821_iobus`, `tb_pc9821_mouse`,
`tb_pc9821_readback_sysports`). 0x861E reads 76 there, the owner's SETUP (floppy mode 1M), and F7 on the core's
OSD default; not a difference. Open: what the DMA clock bit does to transfers, and step 3 (the 0x861E bit 5 flip),
which needs SETUP.

**Kit 14 step 2:** test step 1 only. 0xF4 reads FC and 0x7FDB FF, four reads each, on the Xe10
(`docs/probes/KIT14-XE10-DMAMS.TXT:26`) and the core. Steps 2-4 need SETUP and stay open.

**Done when:** the capture is committed as `docs/probes/XE10CFG-XE10-DMAMOUSE*.TXT`, `tb_pc9821_mouse` and
`tb_pc9821_readback_sysports` replay it fail-first, and `docs/dev/bios-setup.md` states the behaviour. An item
with no effect is closed as such.
