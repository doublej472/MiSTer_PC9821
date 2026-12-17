# Metajo SP from its own FreeDOS(98) hard-disk image stops after the R-FORCE logo.

- Status: **WORK**
- Theme: reverification

Booted from the image it ships on (Anex86 `.hdi`, 4096-byte header, 17 sectors x 4 heads,
CONFIG.SYS
`files=20 / fcbs=1 / buffers=10 / lastdrive=c / stacks=0 / device=txmsd.sys / shell=run.exe / dos=high`;
the image's readme asks for more than 640 KB of memory), the game shows the R-FORCE logo and
then a black screen with a text cursor; NP2kai reaches the title menu with the same image. A
`--dbg-cpu` capture puts the CPU from about 80 s in the vendor shell's stop loop (`jmp $` after
a call with 0x7F, 0); NP2kai loads the menu program and streams PC-9801-86 PCM data at that
point, where the core takes IRQ0 at about 14 kHz. The same game's files run from an NEC MS-DOS
6.20 boot (`docs/user/compatibility.md`, "Metajo SP"). **What the stop loop is** (disassembly of
the files on the image; no capture holds it yet): the shell `RUN.EXE` (MS C run-time, 5708
bytes) does `chdir("\metajo")`, spawns the TSRs `macache.com`, `rfmouse.com`, `pcp.com`,
`pcml.com` each with the argument `/s`, then `spawnl(P_WAIT, "load.exe", "load.exe", NULL)` and
ignores the result: the `jmp $` is the tail after `LOAD.EXE` has RETURNED, so the stop is not a
hang inside the shell. `LOAD.EXE` (a small assembly launcher) does, in order: open/close its
marker file; INT 21h AH=4Ah shrink to itself, then AH=48h of BX=0x8530 paragraphs (about 532 KB;
on failure it prints "not enough memory", CF set); hook INT 24h/41h/42h; then a loop of
AH=4Bh/4Dh that runs `MAIN.EXE`, `MENU.EXE`, `OPENING.EXE`, `ENDING.EXE`, `CONFIG.EXE`,
`MUSICLIB.EXE` (ES:BX of the 4B00 call = the 0x8530-paragraph block, offset 0) and picks the
next program from the returned code. It leaves the loop when AH from 4Dh is non-zero (not a
normal termination), when AL is 0xFF, or when the 4B00 call fails (prints "cannot execute");
every exit does INT 18h AH=0Ch (text on) and AH=11h (cursor on), flushes the keyboard and ends
with INT 21h AH=4Ch. The black screen with a cursor is that exit. Which of the three exits runs
on the core, and which DOS call gives the reason, is unknown; the messages are printed with
AH=09h and may be invisible because the game had left the text plane off. **Affected:** only
this image's FreeDOS(98) boot; the MS-DOS 6.20 boot of the same files runs to the title menu. No
other title is known to use FreeDOS(98). **Test (core first, on copies of the image, never the
library file):** strip the 4096-byte header to a raw image (or `tools/images/pc98_hdd_convert.py`),
edit the copy's `CONFIG.SYS` to `shell=command.com` (FreeCOM(98) is on the image), boot it on
the core and run by hand from the prompt in `\METAJO`: (a) the four TSRs with `/s`, (b)
`LOAD.EXE`, watching for a message at once; (c) the memory the shell reports before `LOAD.EXE`
against the 0x8530 paragraphs it asks for; (d) `OPENING.EXE`/`MENU.EXE` singly. A `--dbg-cpu`
capture on the failing boot gives `LOAD.EXE`'s segment (a real-mode CS), then
`--dbg-trig pc:<CS>:021F` (`docs/dev/debug-instruments.md`, `--dbg-trig`) freezes the trace at the
shared exit and shows the path into it (offsets are the file's, org 0x100 plus the 0x102 entry,
as in the disassembly). The same steps run under NP2kai give the reference answers.
**Outcomes:** the 4Ah/48h allocation fails on the core and not in NP2kai -> compare the memory
size the core's BIOS data publishes (the BIOS work-area memory-size bits FreeDOS(98) reads) with
NP2kai's `bios` for the same machine and fix the core's value or the pack's; a spawned program
ends with AH != 0 or AL = 0xFF -> that program faulted: read its last instructions from the
trace, decide CPU (z486 fork, fork-first), device or timing; the 4B00 call fails -> FreeDOS's
exec path, find the faulting INT 21h with the trace. If the core matches NP2kai in every step
but the full boot still stops, the difference is timing (the IRQ0 rate above is the first
suspect: the PCM TSRs program the 86 board's timer path). A real Xe10 booting the same image
from a CF copy would show whether it is an emulator-only image (the readme names Anex86,
T98-Next and np2qn, not hardware); that capture is optional and the owner decides it (the real
machine already ran the MS-DOS boot, `docs/probes/KIT2-XE10-RUNLOG.TXT`). **Done when:** the
exit path and the DOS call that sends `LOAD.EXE` there are found and compared with NP2kai's, and
either the core is fixed with a fail-first bench (expected values from NP2kai's run of the same
call, or from a real Xe10 capture if one is taken) so the image reaches the title menu, or the
difference is shown to be the image's own (an emulator-only dependency), recorded in
`docs/user/troubleshooting.md` and this item deleted.
