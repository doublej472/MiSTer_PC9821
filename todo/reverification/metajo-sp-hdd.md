# Metajo SP from its own FreeDOS(98) hard-disk image stops after the R-FORCE logo.

- Status: **WORK**
- Theme: reverification

From the image it ships on (Anex86 `.hdi`, 4096-byte header, 17 sectors x 4 heads; CONFIG.SYS
`files=20 / fcbs=1 / buffers=10 / lastdrive=c / stacks=0 / device=txmsd.sys / shell=run.exe / dos=high`) the
game shows the logo, then a black screen with a cursor. NP2kai reaches the title menu. The same files run from
MS-DOS 6.20 (`docs/user/compatibility.md`, "Metajo SP"). Only this FreeDOS(98) boot is affected.

**What stops** (from disassembly and a `--dbg-cpu` capture): `RUN.EXE` sits in its final `jmp $` after
`LOAD.EXE` has returned. `RUN.EXE` first starts `macache.com`, `rfmouse.com`, `pcp.com` and `pcml.com` with
`/s`. `LOAD.EXE` shrinks itself (INT 21h AH=4Ah), allocates 0x8530 paragraphs (about 532 KB, "not enough
memory" on failure), then runs `MAIN`, `MENU`, `OPENING`, `ENDING`, `CONFIG` and `MUSICLIB.EXE` in a loop
(AH=4Bh, 4Dh). It returns if a program ends abnormally (AH not 0), ends with AL = FF, or cannot start. Each
exit shows the text plane and the cursor, as seen. Which exit runs is unknown; its message may have been
invisible. At that point the core takes IRQ0 at about 14 kHz, where NP2kai streams -86 PCM.

**Test** (on the core and in NP2kai, on a copy of the image): remove the 4096-byte header or use
`tools/images/pc98_hdd_convert.py`, set `shell=command.com`, boot, and from `\METAJO`:

1. run the four TSRs with `/s`; 2. note the free memory, then run `LOAD.EXE` and read its message; 3. run
   `OPENING.EXE` and `MENU.EXE` alone.

Then, on the failing boot, find `LOAD.EXE`'s segment with `--dbg-cpu` and freeze the trace at its shared exit
with `--dbg-trig pc:<CS>:021F` (`docs/dev/debug-instruments.md`).

- The allocation fails only on the core: compare the memory size in the BIOS data with NP2kai's.
- A program ends abnormally: read its last instructions from the trace.
- The start fails: follow the failing INT 21h.
- Every step matches but the full boot stops: timing, the IRQ0 rate first.

**Done when:** the exit and the DOS call that leads there are known and compared with NP2kai, and either the
core is fixed with a fail-first bench so that the image reaches the menu, or the difference is shown to be the
image's own and is in `docs/user/troubleshooting.md`.
