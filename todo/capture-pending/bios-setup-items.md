# Does SETUP's memory switch "keep" hold a changed memory switch 5 across a RESET?

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Every other SETUP row has run on the machine and is recorded in `docs/dev/bios-setup.md`.

With "initialise", the ITF restores switch 5 (0xA3FF2) to 01 at the next POST. With "keep" and the RESET
button the cell also read 01 (`docs/probes/MEMSW-XE10-P6KEPT.TXT`: `48 05 04 00 01 40 00 81`), but the output
that would prove A1 had been written before the RESET was not kept. The core re-seeds switch 5 from the OSD
Boot order at every reset, so a guest's value never survives; the other cells do. Affected: a DOS
memory-switch editor that changes the boot device; none known.

**Xe10 test:** SETUP memory switch = keep.

1. `tools/hwprobe/xe10kit/A/RUNP6A.BAT`. Keep all its output: `P6SET.TXT` must read `was=01 wrote=A1 now=A1`,
   and `CFGS1.TXT` must show port 0x31 = 6B and 0x871E = 9E.
2. Press RESET, then run `RUNP6B.BAT`; keep `P6KEPT.TXT` (i=4 is switch 5) and `CFGS1B.TXT`. It restores 01.
3. Repeat with `RBOOT /S` (the 0x534 reboot) in place of RESET.

A1 afterwards means "keep" holds the cell: the core must carry it across the reset when port 0x31 bit 4 is
clear. 01 means the core is right. A difference between the two resets means the hold depends on the reset
class.

**Done when:** the outputs are committed, and `tb_pc9821_msw_hold` writes A1 with hold asked, resets, and
expects the captured value (failing first if it is A1).
