# The BIOS SETUP items on the machine.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

**CAPTURE-PENDING** (one row left). The kit has run every step on the machine (`docs/probes/XE10CFG-XE10-*.TXT`, `FDMODE-XE10-*.TXT`,
`MEMSW-XE10-P6KEPT.TXT`, `SNDTEST-XE10-SND.TXT`; the as-found SETUP pages are transcribed in
`docs/dev/bios-setup.md`). Settled: port 0x31 bit 7/4/3 follow SETUP's GDC clock, memory switch and
text lines (F3 -> 6B) and 0x871E bit 5 follows the memory switch (3E -> 9E); the floppy disk
mode survives POST (0x861E 76/F7/75/F4 -> port 0x00BE FF/FB/F0/F4, and the 640K modes re-equip
the drives as 640 KB units, 0x55C/0x55D 03/01 -> 00/31); Sound "used" turns on a codec that
answers at 0x0F40-0x0F48 and 0xA460 = 73 with or without the PC-9801-86 board, and hides the -86
board's OPNA (0x188/0x18A read FF, `sndtest` silent), so the core's -86 board and no codec are
the machine with Sound "not used"; text lines 20 sets port 0x31 bit 3, and DOS still shows 25
lines (observed on the machine). The configuration record read through the `0xA4000` window (all
`00` in every state with the battery dead) is `todo/capture-pending/software-dip-store.md`.

**Open row: does memory switch "keep" hold a non-default memory switch 5 across a RESET?** On
the machine, `XE10CFG /MSW5 A1` writes 0xA3FF2 (0x68 <- 0x0D, store, 0x68 <- 0x0C, as the ITF
does at `BANK4@0x5BA0-0x5BDC`) and the write sticks (`XE10CFG-XE10-P6INIT.TXT`:
`was=01 wrote=A1 now=A1`). With memory switch = initialise the ITF puts 01 back at the next POST
(`P6INITR.TXT` after the 0x534 reboot: `was=01`). With memory switch = keep, GDC clock 5 MHz and
text lines 20 and the RESET button (`RUNP6A.BAT` -> RESET -> `RUNP6B.BAT`) the cell reads 01
(`MEMSW-XE10-P6KEPT.TXT`: cells `48 05 04 00 01 40 00 81`; the as-found cells in
`XE10CFG-XE10-CFG0.TXT` are `48 05 0C 00 01 40 00 81`, so switch 3 changed 0C -> 04 and the
ITF's init did not run). But the step's `P6SET.TXT` (the `/MSW5 A1` output) was not kept
(`docs/probes/README.md`), so whether A1 was written before the RESET is unknown: 01 after means
either "keep" does not hold switch 5 or A1 never went in. What the core does:
`pc9821_text_mem.sv` re-seeds 0xA3FF2 (the `msw_seed_en` block, high nibble from the OSD Boot
order via `msw_fdd_nib`, low nibble `MSW_FDD_INIT` = 01) on every `rst_n`, so a guest value
written to switch 5 never survives a reset, in "keep" either; the other cells keep what the
guest wrote. `tb_pc9821_msw_hold` pins only the OSD-seeded nibble and port 0x31. Software
affected: none known (a DOS-side memory-switch editor, if one changes the boot device or FDD
class nibble, is the case; no title found that does). **Xe10 test** (extend nothing; both
programs exist): `tools/hwprobe/xe10kit/A/RUNP6A.BAT` and `RUNP6B.BAT` with SETUP memory switch
= keep. Run RUNP6A and keep ALL its output: `P6SET.TXT` must read
`MSW5 A3FF2 was=01 wrote=A1 now=A1`; also confirm `CFGS1.TXT` shows port 0x31 = 6B and 0x871E =
9E (keep is really set). Press RESET, then RUNP6B; keep `P6KEPT.TXT` (`switch cells`, i=4 is
A3FF2) and `CFGS1B.TXT`. Then repeat once with `RBOOT /S` instead of the RESET button (the 0x534
software reboot; `RUNRB1.BAT` writes A1 the same way) so the reset class is recorded. Results:
i=4 = A1 -> "keep" holds switch 5 over a RESET (and the cells beside it): the core must carry
the guest's written 0xA3FF2 across `rst_n` when `msw_keep` (port 0x31 bit 4 clear) and seed only
when initialising; i=4 = 01 with `P6SET` proving A1 was written -> the machine rewrites switch 5
in keep too and the core already matches (record the row in `docs/dev/bios-setup.md`); A1 after the
RESET button but 01 after the 0x534 reboot (or the reverse) -> the hold depends on the reset
class, and the core's reset split follows it. Restore with `XE10CFG /MSW5 01` (`RUNP6B.BAT`
does). **Done when:** the P6 steps are re-run with `P6SET.TXT` kept and committed under
`docs/probes/`, and `tb_pc9821_msw_hold` gains a step that, with hold asked, writes 0xA3FF2 = A1
under 0x68 = 0x0D, resets the machine and reads the cell: it expects the capture's value (A1 if
kept, 01 if not), FAILS on the tree before a fix if the capture says A1 (the `msw_seed_en`
re-seed overwrites it), and the seed is made conditional on the hold if so.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/io_sdip.txt: io_sdip.txt (target list includes PC-9821Xe10) documents the software DIP switch bytes 0x841E-0x8F1E: each port has a FRONT and BACK bank, selected on Xe10-class machines by 'out 8F1Fh,80h' (front) / 'out 8F1Fh,C0h' (back).
